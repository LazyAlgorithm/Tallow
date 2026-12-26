using System.Diagnostics.CodeAnalysis;
using System.Numerics;
using System.Globalization;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Runtime.Loader;
using System.Text;
using Tallow;

namespace Tallow.ManagedRuntime;

/// <summary>
/// Trusted C# runtime for the native hostfxr bridge. It is not a mod loader:
/// native gameplay controls assembly paths and invokes the entrypoints.
/// </summary>
public static unsafe class NativeEntrypoints
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Callbacks
    {
        public nint Context;
        // The read-only handle and transform callbacks are short, never block and never call back into .NET, so they
        // skip the GC transition (about half the cost of a call). The setters keep it: a host may call back into
        // .NET from a transform write (detaching a script there, for example), which a suppressed
        // transition turns into a fatal error.
        public delegate* unmanaged[Cdecl, SuppressGCTransition]<nint, ulong, ulong, int> IsAlive;
        public delegate* unmanaged[Cdecl, SuppressGCTransition]<nint, ulong, ulong, float*, int> GetPosition;
        public delegate* unmanaged[Cdecl]<nint, ulong, ulong, float*, int> SetPosition;
        public delegate* unmanaged[Cdecl]<nint, ulong, ulong, void> Destroy;
        public delegate* unmanaged[Cdecl]<nint, ulong, ulong, int> IsMine;
        public delegate* unmanaged[Cdecl, SuppressGCTransition]<nint, ulong, ulong, int, float*, int> GetTransform;
        public delegate* unmanaged[Cdecl]<nint, ulong, ulong, int, float*, int> SetTransform;
        public delegate* unmanaged[Cdecl]<nint, byte*, nint> ResolveApi;
        public delegate* unmanaged[Cdecl]<nint, ulong, byte*, int, ulong> CreateSceneObject;
        public delegate* unmanaged[Cdecl]<nint, ulong, byte*, int, ulong> FindSceneObject;
        public delegate* unmanaged[Cdecl]<nint, ulong, byte*, int, ulong> InstantiatePrefab;
        public delegate* unmanaged[Cdecl]<nint, ulong, ulong, int, int, int> CanDispatch;
    }

    private sealed class NativeBridge(Callbacks callbacks) : IEngineBridge
    {
        private readonly Callbacks _callbacks = callbacks;

        public bool IsAlive(GameObject gameObject) =>
            _callbacks.IsAlive(_callbacks.Context, gameObject.SceneId, gameObject.Id) != 0;

        // Validate handles inside each native operation. This halves the
        // crossings for hot Transform reads/writes and avoids a TOCTOU check.
        private static void ThrowStale()
        {
            throw new ObjectDisposedException(nameof(GameObject),
                "The native scene entity was destroyed or its session ended.");
        }

        public Vector3 GetPosition(GameObject gameObject)
        {
            float* xyz = stackalloc float[3];
            if (_callbacks.GetPosition(_callbacks.Context,
                    gameObject.SceneId, gameObject.Id, xyz) == 0)
                ThrowStale();
            return new Vector3(xyz[0], xyz[1], xyz[2]);
        }

        public void SetPosition(GameObject gameObject, Vector3 position)
        {
            float* xyz = stackalloc float[3] { position.X, position.Y, position.Z };
            if (_callbacks.SetPosition(_callbacks.Context,
                    gameObject.SceneId, gameObject.Id, xyz) == 0)
                ThrowStale();
        }

        public Vector4 GetTransform(GameObject gameObject, TransformChannel channel)
        {
            float* values = stackalloc float[4];
            if (_callbacks.GetTransform(_callbacks.Context,
                    gameObject.SceneId, gameObject.Id, (int)channel, values) == 0)
                ThrowStale();
            return new Vector4(values[0], values[1], values[2], values[3]);
        }

        public void SetTransform(GameObject gameObject, TransformChannel channel, Vector4 value)
        {
            float* values = stackalloc float[4] { value.X, value.Y, value.Z, value.W };
            if (_callbacks.SetTransform(_callbacks.Context,
                    gameObject.SceneId, gameObject.Id, (int)channel, values) == 0)
                ThrowStale();
        }

        public Vector3 TransformPoint(GameObject gameObject, Vector3 point, bool inverse)
        {
            float* values = stackalloc float[4] { point.X, point.Y, point.Z, 0 };
            if (_callbacks.GetTransform(_callbacks.Context, gameObject.SceneId, gameObject.Id,
                    inverse ? (int)TransformChannel.InverseTransformPoint :
                              (int)TransformChannel.TransformPoint, values) == 0)
                ThrowStale();
            return new Vector3(values[0], values[1], values[2]);
        }

        public Script? GetManagedComponent(GameObject gameObject, Type scriptType)
        {
            if (!IsAlive(gameObject))
                return null;
            // Managed components share the native scene/entity identity. Never
            // expose scripts from an old scene session or an unrelated entity.
            // Indexed by native scene/entity handle: avoid scanning every managed
            // script in the game for each GetComponent<T>() call.
            if (sByGameObject.TryGetValue(gameObject, out List<Script>? scripts))
                foreach (Script script in scripts)
                    if (scriptType.IsInstanceOfType(script))
                        return script;
            return null;
        }

        public void GetManagedComponents(GameObject gameObject, Type scriptType, List<Script> output)
        {
            if (!IsAlive(gameObject) || !sByGameObject.TryGetValue(gameObject, out List<Script>? scripts))
                return;
            foreach (Script script in scripts)
                if (scriptType.IsInstanceOfType(script))
                    output.Add(script);
        }

        public Script? GetManagedInstance(GameObject gameObject, int instanceId)
        {
            // A script ID is only an opaque handle; it must match the current
            // scene/object as well as the managed instance table.
            if (instanceId > 0 && sInstances.TryGetValue(instanceId, out Script? script) &&
                script.GameObject == gameObject && IsAlive(gameObject))
                return script;
            return null;
        }

        public void Destroy(GameObject gameObject) =>
            _callbacks.Destroy(_callbacks.Context, gameObject.SceneId, gameObject.Id);

        public bool IsMine(GameObject gameObject) =>
            _callbacks.IsMine(_callbacks.Context, gameObject.SceneId, gameObject.Id) != 0;

        // These calls return opaque object IDs. The native scene validates
        // the session and keeps ownership; no managed code receives a pointer.
        private ulong CallScene(
            delegate* unmanaged[Cdecl]<nint, ulong, byte*, int, ulong> callback,
            ulong session, string value)
        {
            byte[] utf8 = Encoding.UTF8.GetBytes(value);
            if (utf8.Length is 0 or > 4096)
                return 0;
            fixed (byte* bytes = utf8)
                return callback(_callbacks.Context, session, bytes, utf8.Length);
        }

        public ulong CreateSceneObject(ulong session, string name) =>
            CallScene(_callbacks.CreateSceneObject, session, name);

        public ulong FindSceneObject(ulong session, string name) =>
            CallScene(_callbacks.FindSceneObject, session, name);

        public ulong InstantiatePrefab(ulong session, string path) =>
            CallScene(_callbacks.InstantiatePrefab, session, path);
    }

    // Rebound on each native Scene attachment; copied function pointers
    // remain valid for the trusted host's lifetime.
    private static Callbacks sNativeCallbacks;

    private static readonly HashSet<string> sTypes = new(StringComparer.Ordinal);
    // [FormerlyNamed] names of the loaded game's scripts, and each instance's registered name.
    private static readonly Dictionary<string, string> sFormerNames = new(StringComparer.Ordinal);
    private static readonly Dictionary<int, string> sNames = new();
    // Direct constructors shared with future AOT export. Clear this strong
    // reference BEFORE unloading the collectible development game assembly.
    private static IGameplayComponentRegistry? sRegistry;
    private static readonly ScriptTable sInstances = new();
    // Preserve attach order for multiple components and subclass lookups.
    private static readonly Dictionary<GameObject, List<Script>> sByGameObject = [];
    private static readonly HashSet<int> sEnabled = [];

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int InvokeRpc(int instance, byte* method, byte* arguments, int target, int sender)
    {
        try
        {
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown managed gameplay instance.");
            RpcMethods.RunFromNetwork(script,
                Marshal.PtrToStringUTF8((nint)method) ?? "",
                Marshal.PtrToStringUTF8((nint)arguments) ?? "", target, sender);
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// Once a frame after LateUpdate: game-time waits and await continuations (GameThread).
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int Pump(float deltaTime, NativeGcStats* stats)
    {
        try
        {
            try
            {
                GameThread.Pump(deltaTime);
            }
            finally
            {
                if (stats != null)
                {
                    stats->AllocatedBytes = GC.GetTotalAllocatedBytes();
                    stats->HeapBytes = GC.GetTotalMemory(false);
                    stats->Gen0 = GC.CollectionCount(0);
                    stats->Gen1 = GC.CollectionCount(1);
                    stats->Gen2 = GC.CollectionCount(2);
                    stats->PauseNanoseconds = (long)(GC.GetTotalPauseDuration().Ticks * 100);
                }
            }
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int NetworkEvent(int instance, byte* name, float value)
    {
        try
        {
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown managed gameplay instance.");
            script.OnNetworkEvent(Marshal.PtrToStringUTF8((nint)name) ?? "", value);
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>A script's prediction state hook: mode 0 CapturePredictionState (values are written back), 1
    /// PreparePredictionState, 2 RestorePredictionState; values are the 22 floats of PredictionState.</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int PredictionState(int instance, int mode, float* values)
    {
        try
        {
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown managed gameplay instance.");
            var span = new Span<float>(values, 22);
            Tallow.PredictionState state = Tallow.PredictionState.Read(span);
            switch (mode)
            {
                case 0:
                    script.CapturePredictionState(ref state);
                    state.Write(span);
                    break;
                case 1: script.PreparePredictionState(in state); break;
                case 2: script.RestorePredictionState(in state); break;
                default: throw new ArgumentOutOfRangeException(nameof(mode));
            }
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>A component's named event on a script of the same object: kind 0 OnSequenceEvent, 1 OnDialogueEvent,
    /// 2 OnTreeEvent, 7 OnAnimationEvent (name: frame, clip and event name separated by U+001F).</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int ComponentEvent(int instance, int kind, byte* name, float value)
    {
        try
        {
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown managed gameplay instance.");
            string text = Marshal.PtrToStringUTF8((nint)name) ?? "";
            switch (kind)
            {
                case 0: script.OnSequenceEvent(text, value); break;
                case 1: script.OnDialogueEvent(text, value); break;
                case 2: script.OnTreeEvent(text); break;
                case 3: script.OnClientJoined((int)value); break;
                case 4: script.OnClientLeft((int)value); break;
                case 5: script.OnDialogueEnded(); break;
                case 6: script.OnSequenceFinished(); break;
                case 7:
                    string[] parts = text.Split('\u001F', 3);
                    script.OnAnimationEvent(new AnimationEvent(parts[2], value, parts[1],
                        int.Parse(parts[0], System.Globalization.CultureInfo.InvariantCulture)));
                    break;
                default: throw new ArgumentOutOfRangeException(nameof(kind));
            }
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>A phase of a C# behaviour tree node (BehaviorNodes.Call): 1 running, 2 success, 3 failure.</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int BehaviorNode(int handle, int phase, byte* className, ulong session, ulong entity, byte* values, float deltaTime)
    {
        try
        {
            return BehaviorNodes.Call(handle, phase, Marshal.PtrToStringUTF8((nint)className) ?? "", session, entity,
                Marshal.PtrToStringUTF8((nint)values) ?? "", deltaTime);
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>A C# <see cref="TerrainGenerator"/>: op 0 fills a cube of samples (from worker threads), op 1 runs
    /// its Begin. 1 done, 0 nothing to do, -1 when it threw (reported).</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int TerrainGenerator(int op, int handle, float x, float y, float z, float step, int samples,
        float* points, float* density, byte* paint)
    {
        try
        {
            return TerrainGenerators.Call(op, handle, new System.Numerics.Vector3(x, y, z), step, samples, points, density, paint);
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>The game's <see cref="SaveStorage"/> (SaveGame.Storage): op 0 write, 1 read, 2 exists, 3 delete,
    /// 4 list. Exists answers 1 or 0, the others 0; -1 when the storage threw (reported).</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int SaveStorage(int op, int task, byte* slot, byte* data, int length)
    {
        try
        {
            return SaveGame.Dispatch(op, task, Marshal.PtrToStringUTF8((nint)slot) ?? "",
                data == null ? ReadOnlySpan<byte>.Empty : new ReadOnlySpan<byte>(data, length));
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>The team for a joining player from <see cref="Network.ChooseTeam"/>: the team (0 or more), or -1
    /// when there is no chooser or it threw (reported; the engine then shares players out itself).</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int ChooseTeam(int clientId)
    {
        try
        {
            return Network.InvokeTeamChooser(clientId);
        }
        catch (Exception exception)
        {
            Failure(exception);
            return -1;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int UiInvoke(int instance, byte* method, byte* elementId)
    {
        try
        {
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown managed gameplay instance.");
            string name = Marshal.PtrToStringUTF8((nint)method) ?? "";
            string id = Marshal.PtrToStringUTF8((nint)elementId) ?? "";
            // "\u0001": a behaviour tree's Call Method, which takes only methods without parameters; a bool result
            // decides success (2 is "called, and it said false").
            bool callOnly = id == "\u0001";
            // The build's table of the class's UI handlers (Tallow.Build): no reflection over game types. A class from
            // a package has none and is read the old way, base classes included.
            for (Type? owner = script.GetType(); owner != null && owner != typeof(Script); owner = owner.BaseType)
            {
                if (!ManagedUi.IsRegistered(owner))
                {
                    int reflected = ReflectedUiInvoke(script, owner, name, id, callOnly);
                    if (reflected != 0)
                        return reflected;
                    continue;
                }
                if (ManagedUi.Find(owner, name) is not { } handler)
                    continue;
                if (handler.NoArgument is { } noArgument)
                    return noArgument(script) is false ? 2 : 1;
                if (callOnly)
                    continue;
                if (handler.WithElement is { } withElement)
                {
                    withElement(script, new UIElement(script.GameObject, id));
                    return 1;
                }
                if (handler.WithString is { } withString)
                {
                    withString(script, id);
                    return 1;
                }
            }
            return 0;
        }
        catch (TargetInvocationException exception) when (exception.InnerException != null)
        {
            return Failure(exception.InnerException);
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    [UnconditionalSuppressMessage("AOT", "IL2070", Justification =
        "Only a class from a package (no game assembly described it) reaches this; package assemblies ship whole.")]
    [UnconditionalSuppressMessage("AOT", "IL2075", Justification =
        "Only a class from a package (no game assembly described it) reaches this; package assemblies ship whole.")]
    private static int ReflectedUiInvoke(Script script, Type owner, string name, string id, bool callOnly)
    {
        foreach (MethodInfo candidate in owner.GetMethods(BindingFlags.Instance | BindingFlags.Public |
            BindingFlags.NonPublic | BindingFlags.DeclaredOnly))
        {
            if (candidate.Name != name || candidate.IsGenericMethodDefinition)
                continue;
            ParameterInfo[] parameters = candidate.GetParameters();
            if (parameters.Length == 0)
            {
                object? result = candidate.Invoke(script, null);
                return result is false ? 2 : 1;
            }
            else if (callOnly)
                continue;
            else if (parameters.Length == 1 && parameters[0].ParameterType == typeof(UIElement))
                candidate.Invoke(script, [new UIElement(script.GameObject, id)]);
            else if (parameters.Length == 1 && parameters[0].ParameterType == typeof(string))
                candidate.Invoke(script, [id]);
            else
                continue;
            return 1;
        }
        return 0;
    }

    // Plain native layout, matching tn_csharp_gc_stats (40 bytes).
    [StructLayout(LayoutKind.Sequential)]
    public struct NativeGcStats
    {
        public long AllocatedBytes, HeapBytes;
        public int Gen0, Gen1, Gen2, Reserved;
        public long PauseNanoseconds;
    }

    // Plain native layout, matching tn_csharp_contact (48 bytes).
    [StructLayout(LayoutKind.Sequential)]
    public struct NativeContact
    {
        public int Kind, HasOther;
        public ulong Other;
        public float PointX, PointY, PointZ;
        public float NormalX, NormalY, NormalZ;
        public float RelativeSpeed, Reserved;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int Contact(int instance, NativeContact* contact)
    {
        try
        {
            if (contact == null)
                throw new ArgumentNullException(nameof(contact));
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown managed gameplay instance.");
            NativeContact value = *contact;
            GameObject other = value.HasOther != 0
                ? new GameObject(script.GameObject.SceneId, value.Other)
                : default;
            switch (value.Kind)
            {
            case 0:
            case 1:
            case 4:
                var collision = new Collision(other,
                    new Vector3(value.PointX, value.PointY, value.PointZ),
                    new Vector3(value.NormalX, value.NormalY, value.NormalZ),
                    value.RelativeSpeed);
                if (value.Kind == 0)
                    script.OnCollisionEnter(collision);
                else if (value.Kind == 4)
                    script.OnCollisionStay(collision);
                else
                    script.OnCollisionExit(collision);
                break;
            case 2:
                script.OnTriggerEnter(other);
                break;
            case 3:
                script.OnTriggerExit(other);
                break;
            case 5:
                script.OnTriggerStay(other);
                break;
            case 6:
                script.OnControllerHit(new ControllerHit(other,
                    new Vector3(value.PointX, value.PointY, value.PointZ),
                    new Vector3(value.NormalX, value.NormalY, value.NormalZ),
                    value.RelativeSpeed));
                break;
            case 7:
            case 8:
            case 11:
                var planar = new Collision2D(other,
                    new Vector2(value.PointX, value.PointY),
                    new Vector2(value.NormalX, value.NormalY),
                    value.RelativeSpeed);
                if (value.Kind == 7)
                    script.OnCollisionEnter2D(planar);
                else if (value.Kind == 11)
                    script.OnCollisionStay2D(planar);
                else
                    script.OnCollisionExit2D(planar);
                break;
            case 9:
                script.OnTriggerEnter2D(other);
                break;
            case 10:
                script.OnTriggerExit2D(other);
                break;
            case 12:
                script.OnTriggerStay2D(other);
                break;
            default:
                throw new ArgumentOutOfRangeException(nameof(contact));
            }
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    // Plain native layout, matching tn_csharp_tick_input.
    [StructLayout(LayoutKind.Sequential)]
    public struct NativeInput
    {
        public float MoveX, MoveZ, Yaw, Pitch;
        public uint Buttons, PreviousButtons;
        internal TickActions Actions, PreviousActions;
        internal float PreviousMoveX, PreviousMoveZ;

        internal readonly TickInput ToTick() => new(
            new Vector2(MoveX, MoveZ), new Vector2(Yaw, Pitch), Buttons, PreviousButtons,
            Actions, PreviousActions, new Vector2(PreviousMoveX, PreviousMoveZ));
    }

    // Native/managed ABI. No managed references or pointers.
    [StructLayout(LayoutKind.Sequential)]
    public struct NativeBatchInput
    {
        public int Instance;
        public NativeInput Input;
        public float DeltaTime;
    }

    // These event IDs are shared with the native header and the Beef adapter.
    private enum ScriptEvent
    {
        // The same numbers as CSharpRuntime.ManagedEvent in the engine.
        Awake, Enable, Start, FixedUpdate, LocalUpdate, LocalLateUpdate, Disable, Gui,
        LocalEarlyUpdate, Validate, DrawGizmos, Saving, Loaded, WorldStateChanged
    }
    // Trusted development gameplay gets a separate collectible context. The engine's
    // Tallow.API types stay in the host context so class inheritance works correctly.
    // AssemblyLoadContext does not sandbox third-party code; only engine-built game
    // assemblies are permitted here.
    private sealed class GameAssemblyContext(string root) :
        AssemblyLoadContext("Tallow.TrustedGame", isCollectible: true)
    {
        protected override Assembly? Load(AssemblyName name)
        {
            if (name.Name == typeof(Script).Assembly.GetName().Name)
                return typeof(Script).Assembly;
            // A reference names an assembly, never a path: nothing outside the game's own folders is loaded.
            if (name.Name is null || name.Name.Length == 0 || name.Name.Contains('/') || name.Name.Contains('\\') ||
                name.Name.Contains("..") || Path.IsPathRooted(name.Name) || name.Name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
                return null;
            string candidate = Path.Combine(root, name.Name, name.Name + ".dll");
            if (File.Exists(candidate))
                return LoadCopy(candidate);
            // A NuGet package's assembly: copied beside the game assemblies that use it (Tallow.Game's first,
            // which every assembly definition's packages reach).
            foreach (string folder in new[] { Path.Combine(root, "Tallow.Game") }.Concat(
                Directory.Exists(root) ? Directory.EnumerateDirectories(root).Order(StringComparer.Ordinal) : []))
            {
                string library = Path.Combine(folder, name.Name + ".dll");
                if (File.Exists(library))
                    return LoadCopy(library);
            }
            return null;
        }

        /// From a copy in memory, with its symbols: a file the runtime maps stays locked on Windows until the
        /// context is collected, and the next compile could not replace it.
        public Assembly LoadCopy(string path)
        {
            using var image = new MemoryStream(File.ReadAllBytes(path));
            string pdb = Path.ChangeExtension(path, ".pdb");
            using MemoryStream? symbols = File.Exists(pdb) ? new MemoryStream(File.ReadAllBytes(pdb)) : null;
            return LoadFromStream(image, symbols);
        }
    }

    private static GameAssemblyContext? sGameContext;
    private static string sLastError = "";

    // How often each distinct failure has happened, by its full text.
    private static readonly Dictionary<string, int> sErrorCounts = [];

    // A script that throws in Update fails every tick. Report each distinct
    // failure in full once, then only a periodic reminder of it, even when
    // other failures come in between.
    private static int Failure(Exception exception)
    {
        string text = exception.ToString();
        sLastError = text;
        if (sErrorCounts.TryGetValue(text, out int count))
        {
            sErrorCounts[text] = ++count;
            if (count % 600 == 0)
                Console.Error.WriteLine(
                    $"[Tallow C#] (repeated {count} times) {exception.GetType().Name}: {exception.Message}");
            return -1;
        }
        // Bounded: a game producing endless different errors still reports them.
        if (sErrorCounts.Count >= 512)
            sErrorCounts.Clear();
        sErrorCounts[text] = 1;
        Console.Error.WriteLine("[Tallow C#] " + text);
        return -1;
    }

    /// <summary>Every entrypoint the engine's host binds (native/tallow_dotnet_host.cpp), by name. A JIT host finds
    /// them by name through hostfxr; the browser and NativeAOT hosts are handed this table (WebHost, NativeHost).</summary>
    internal static (string Name, nint Pointer)[] Table() =>
    [
        ("Configure", (nint)(delegate* unmanaged[Cdecl]<nint, int>)&NativeEntrypoints.Configure),
        ("LoadGame", (nint)(delegate* unmanaged[Cdecl]<byte*, int>)&NativeEntrypoints.LoadGame),
        ("UnloadGame", (nint)(delegate* unmanaged[Cdecl]<int>)&NativeEntrypoints.UnloadGame),
        ("ReloadGame", (nint)(delegate* unmanaged[Cdecl]<byte*, int>)&NativeEntrypoints.ReloadGame),
        ("Attach", (nint)(delegate* unmanaged[Cdecl]<byte*, ulong, ulong, int>)&NativeEntrypoints.Attach),
        ("ApplyFields", (nint)(delegate* unmanaged[Cdecl]<int, byte*, int>)&NativeEntrypoints.ApplyFields),
        ("Tick", (nint)(delegate* unmanaged[Cdecl]<int, float, int>)&NativeEntrypoints.Tick),
        ("Dispatch", (nint)(delegate* unmanaged[Cdecl]<int, int, float, int>)&NativeEntrypoints.Dispatch),
        ("DispatchBatch", (nint)(delegate* unmanaged[Cdecl]<int*, int, int, float, int>)&NativeEntrypoints.DispatchBatch),
        ("DispatchCheckedBatch", (nint)(delegate* unmanaged[Cdecl]<int*, int, int, float, int>)&NativeEntrypoints.DispatchCheckedBatch),
        ("UpdateInput", (nint)(delegate* unmanaged[Cdecl]<int, NativeEntrypoints.NativeInput*, float, int>)&NativeEntrypoints.UpdateInput),
        ("TickPhase", (nint)(delegate* unmanaged[Cdecl]<int, int, NativeEntrypoints.NativeInput*, float, int>)&NativeEntrypoints.TickPhase),
        ("RunSystem", (nint)(delegate* unmanaged[Cdecl]<int, ulong, ulong, NativeEntrypoints.NativeInput*, float, int>)&NativeEntrypoints.RunSystem),
        ("UpdateInputBatch", (nint)(delegate* unmanaged[Cdecl]<NativeEntrypoints.NativeBatchInput*, int, int>)&NativeEntrypoints.UpdateInputBatch),
        ("Contact", (nint)(delegate* unmanaged[Cdecl]<int, NativeEntrypoints.NativeContact*, int>)&NativeEntrypoints.Contact),
        ("ReadFields", (nint)(delegate* unmanaged[Cdecl]<int, int, byte*, int, int>)&NativeEntrypoints.ReadFields),
        ("InvokeRpc", (nint)(delegate* unmanaged[Cdecl]<int, byte*, byte*, int, int, int>)&NativeEntrypoints.InvokeRpc),
        ("NetworkEvent", (nint)(delegate* unmanaged[Cdecl]<int, byte*, float, int>)&NativeEntrypoints.NetworkEvent),
        ("UiInvoke", (nint)(delegate* unmanaged[Cdecl]<int, byte*, byte*, int>)&NativeEntrypoints.UiInvoke),
        ("ChooseTeam", (nint)(delegate* unmanaged[Cdecl]<int, int>)&NativeEntrypoints.ChooseTeam),
        ("ComponentEvent", (nint)(delegate* unmanaged[Cdecl]<int, int, byte*, float, int>)&NativeEntrypoints.ComponentEvent),
        ("BehaviorNode", (nint)(delegate* unmanaged[Cdecl]<int, int, byte*, ulong, ulong, byte*, float, int>)&NativeEntrypoints.BehaviorNode),
        ("PredictionState", (nint)(delegate* unmanaged[Cdecl]<int, int, float*, int>)&NativeEntrypoints.PredictionState),
        ("TerrainGenerator", (nint)(delegate* unmanaged[Cdecl]<int, int, float, float, float, float, int, float*, float*, byte*, int>)&NativeEntrypoints.TerrainGenerator),
        ("SaveStorage", (nint)(delegate* unmanaged[Cdecl]<int, int, byte*, byte*, int, int>)&NativeEntrypoints.SaveStorage),
        ("Pump", (nint)(delegate* unmanaged[Cdecl]<float, NativeEntrypoints.NativeGcStats*, int>)&NativeEntrypoints.Pump),
        ("Detach", (nint)(delegate* unmanaged[Cdecl]<int, int>)&NativeEntrypoints.Detach),
        ("GetLastError", (nint)(delegate* unmanaged[Cdecl]<byte*, int, int>)&NativeEntrypoints.GetLastError),
        ("Shutdown", (nint)(delegate* unmanaged[Cdecl]<int>)&NativeEntrypoints.Shutdown),
    ];

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int Configure(nint callbacks)
    {
        try
        {
            if (callbacks == 0)
                throw new ArgumentNullException(nameof(callbacks));
            if (sizeof(NativeInput) != 72 || sizeof(NativeBatchInput) != 80)
                throw new InvalidOperationException(
                    "Native TickInput batch layout does not match the host ABI.");
            Callbacks* native = (Callbacks*)callbacks;
            if (native->IsAlive == null || native->GetPosition == null ||
                native->SetPosition == null || native->Destroy == null || native->IsMine == null ||
                native->GetTransform == null || native->SetTransform == null ||
                native->ResolveApi == null || native->CreateSceneObject == null ||
                native->FindSceneObject == null || native->InstantiatePrefab == null ||
                native->CanDispatch == null)
                throw new InvalidOperationException("Native scene callbacks are missing.");
            sNativeCallbacks = *native;
            Engine.Bind(new NativeBridge(*native));
            GeneratedNativeApi.Bind(native->Context, (nint)native->ResolveApi);
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int LoadGame(byte* trustedPath)
    {
        try
        {
            if (trustedPath == null || sGameContext != null || sTypes.Count != 0 || sInstances.Count != 0)
                throw new InvalidOperationException("A trusted game is already loaded, or no game path was provided.");
            string path = Marshal.PtrToStringUTF8((nint)trustedPath) ?? "";
            ReportRetainedGames();
            GameThread.Start();
            IGameplayComponentRegistry registry;
            if (OperatingSystem.IsBrowser())
                registry = WebHost.OpenGame();
            // NativeAOT: the game is compiled in; its module initializers already ran (the engine heard what they
            // registered when it bound, GeneratedNativeApi.WhenBound).
            else if (NativeHost.Registry is { } compiledIn)
                registry = compiledIn;
            else
                sGameContext = OpenGame(Path.GetFullPath(path), out registry);
            sRegistry = registry;
            AddTypes(registry, sTypes, sFormerNames);
            BehaviorNodes.Publish();
            FieldCodec.Reader ??= (target, saved) => FieldText(target, typeof(DataAsset), saved);
            FieldCodec.Applier ??= (target, text) => ApplyText(target, typeof(DataAsset), 0, text, everything: false);
            RunGameStarts();
            return sTypes.Count;
        }
        catch (Exception exception)
        {
            // Failed assembly activation must not leave a collectible game
            // context rooted or poison the next rebuild/Play attempt.
            sRegistry = null;
            EcsSystems.Clear();
            BehaviorNodes.Clear();
            GameStarts.Clear();
            DataAsset.ClearCache();
            DataAssetRegistry.Clear();
            ClearFieldTables();
            TerrainGenerators.Clear();
            SaveGame.ClearStorage();
            Network.ClearTeamChooser();
            sTypes.Clear();
            sFormerNames.Clear();
            lock (sCallbackMasks)
                sCallbackMasks.Clear();
            GameAssemblyContext? failed = sGameContext;
            sGameContext = null;
            failed?.Unload();
            return Failure(exception);
        }
    }

    // Game contexts unloaded at Stop or a reload. A collectible context goes once nothing references its code; one
    // still alive at the next load means something (a static event, a native callback, a thread) holds the old game.
    private static readonly List<WeakReference> sUnloadedContexts = [];
    private static bool sReportedRetained;

    /// <summary>The game's [GameStart] methods, once each; one that throws is logged and the rest still run.</summary>
    private static void RunGameStarts()
    {
        foreach ((string name, Exception error) in GameStarts.RunAll())
            Log.Error($"[GameStart] {name} threw {error.GetType().Name}: {error.Message}\n{error.StackTrace}");
    }

    private static void ReportRetainedGames()
    {
        if (sUnloadedContexts.Count == 0)
            return;
        sUnloadedContexts.RemoveAll(weak => !weak.IsAlive);
        for (int pass = 0; pass < 3 && sUnloadedContexts.Count > 0; pass++)
        {
            GC.Collect();
            GC.WaitForPendingFinalizers();
            sUnloadedContexts.RemoveAll(weak => !weak.IsAlive);
        }
        // Retained across a Play or two is normal while a frame still unwinds; more is a leak.
        if (sUnloadedContexts.Count > 1 && (!sReportedRetained || Environment.GetEnvironmentVariable("TALLOW_TRACE_UNLOAD") == "1"))
        {
            sReportedRetained = true;
            Console.Error.WriteLine($"[Tallow C#] warning: {sUnloadedContexts.Count} unloaded game assemblies are still in "
                + "memory: something still references their code (a static event, a running thread or timer).");
        }
    }


    /// <summary>A new context holding Tallow.Game (at path) and the assemblies it references, and its generated
    /// registry. Creating the registry runs the assembly's module initializer (its ECS schemas and systems).
    /// On failure the context is unloaded and the exception rethrown.</summary>
    private static GameAssemblyContext OpenGame(string path, out IGameplayComponentRegistry registry)
    {
        if (Path.GetFileName(path) != "Tallow.Game.dll" || !File.Exists(path))
            throw new FileNotFoundException("Only the trusted Tallow.Game assembly can be loaded.", path);
        string root = Directory.GetParent(Path.GetDirectoryName(path)!)!.FullName;
        GameAssemblyContext context = new(root);
        try
        {
            Assembly game = context.LoadCopy(path);
            foreach (AssemblyName dependency in game.GetReferencedAssemblies())
            {
                if (dependency.Name is null)
                    continue;
                string candidate = Path.Combine(root, dependency.Name, dependency.Name + ".dll");
                if (!File.Exists(candidate))
                    continue;
                // Its generated module initializer registers its ECS systems, behaviour nodes and [GameStart]
                // methods: run it now, not whenever one of its types is first used.
                Assembly loaded = context.LoadFromAssemblyName(dependency);
                System.Runtime.CompilerServices.RuntimeHelpers.RunModuleConstructor(loaded.ManifestModule.ModuleHandle);
            }

            registry = CreateRegistry(game);
            return context;
        }
        catch
        {
            context.Unload();
            throw;
        }
    }

    /// <summary>The game's generated registry. Only that known type is looked up in the trusted Tallow.Game
    /// assembly: no Assembly.GetTypes scan or arbitrary gameplay constructor reflection is needed.</summary>
    internal static IGameplayComponentRegistry CreateRegistry(Assembly game)
    {
        Type registryType = game.GetType(
            "Tallow.Generated.TallowGeneratedGameRegistry", throwOnError: false)
            ?? throw new InvalidOperationException(
                "C# game has no generated component registry. Rebuild it with the current Tallow editor.");
        if (Activator.CreateInstance(registryType) is not IGameplayComponentRegistry made)
            throw new InvalidOperationException("C# component registry ABI does not match Tallow.API.");
        return made;
    }

    private static void AddTypes(IGameplayComponentRegistry registry, HashSet<string> types, Dictionary<string, string> former)
    {
        foreach (string typeName in registry.ComponentNames)
        {
            if (string.IsNullOrWhiteSpace(typeName) || !types.Add(typeName))
                throw new InvalidOperationException(
                    "Generated C# component registry contains a duplicate or invalid name.");
        }
        foreach ((string old, string current) in registry.FormerNames)
        {
            if (!types.Contains(old) && types.Contains(current))
                former[old] = current;
        }
    }

    /// <summary>
    /// Hot reload while playing: loads the newly built Tallow.Game beside the running one and, only when that
    /// worked, moves every running script to its class in the new code under the same instance ID (natives keep
    /// pointing at it), with its field values copied as objects (ReloadMigrator): private, readonly and auto-property
    /// fields, collections, nested game classes and references to other scripts; not [NonSerialized] fields, nor
    /// delegates, tasks and timers of the old code. Awake/OnEnable/Start do not run again. A script whose class is gone
    /// (and is not a [FormerlyNamed] one) is dropped (OnDisable/OnDestroy run, in the old code). The old context is
    /// then unloaded: ECS systems are made again by the new assembly, the team chooser and pending awaits go.
    /// Returns how many scripts were kept, or -1 (the old code keeps running; its ECS systems were stopped).
    /// </summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int ReloadGame(byte* trustedPath)
    {
        int kept = ReloadGameCore(trustedPath, out WeakReference? previous);
        // Tests (TALLOW_RELOAD_UNLOAD_CHECK=1): the old code must be collectable once the reload returns.
        if (previous != null && Environment.GetEnvironmentVariable("TALLOW_RELOAD_UNLOAD_CHECK") == "1")
        {
            for (int pass = 0; pass < 10 && previous.IsAlive; pass++)
            {
                GC.Collect();
                GC.WaitForPendingFinalizers();
            }
            Console.WriteLine(previous.IsAlive ? "RELOAD FAIL the old code is still in memory after the reload"
                : "RELOAD PASS the old code unloads after the reload");
        }
        return kept;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static int ReloadGameCore(byte* trustedPath, out WeakReference? unloaded)
    {
        unloaded = null;
        try
        {
            if (NativeHost.Registry != null)
                throw new InvalidOperationException("A NativeAOT game is compiled into the player and cannot be reloaded.");
            if (trustedPath == null || sGameContext == null || sRegistry == null)
                throw new InvalidOperationException("No C# game is running to reload.");
            string path = Path.GetFullPath(Marshal.PtrToStringUTF8((nint)trustedPath) ?? "");
            var running = sInstances.All().ToList();
            var saved = new List<(int Id, Script Old)>(running.Count);
            foreach ((int id, Script script) in running)
                saved.Add((id, script));

            // The new assembly's module initializer registers its systems; the old ones must be gone first (the
            // native side removed its copies), as the chooser and the old code's awaits. The chooser comes back
            // below when it is a named method.
            Func<int, int>? chooser = Network.ChooseTeam;
            EcsSystems.Clear();
            BehaviorNodes.Forget();
            GameStarts.Clear();
            DataAsset.ClearCache();
            DataAssetRegistry.Clear();
            ClearFieldTables();
            TerrainGenerators.Clear();
            SaveGame.ClearStorage();
            Network.ClearTeamChooser();
            // The old code's awaits are set aside, not dropped yet: if the new code fails to load they carry on.
            GameThread.Detached waits = GameThread.Detach();
            GameAssemblyContext context;
            IGameplayComponentRegistry registry;
            var types = new HashSet<string>();
            var former = new Dictionary<string, string>();
            try
            {
                context = OpenGame(path, out registry);
                try
                {
                    AddTypes(registry, types, former);
                }
                catch
                {
                    context.Unload();
                    throw;
                }
            }
            catch
            {
                GameThread.Reattach(waits);
                throw;
            }

            GameAssemblyContext previous = sGameContext;
            sGameContext = context;
            sRegistry = registry;
            sTypes.Clear();
            sTypes.UnionWith(types);
            sFormerNames.Clear();
            foreach ((string old, string current) in former)
                sFormerNames[old] = current;
            lock (sCallbackMasks)
                sCallbackMasks.Clear();
            RpcMethods.Forget();
            sByGameObject.Clear();

            var moved = new List<(Script Old, Script Script)>(saved.Count);
            foreach ((int id, Script old) in saved)
            {
                string name = sNames.TryGetValue(id, out string? registered) ? registered : old.GetType().FullName ?? "";
                if (!types.Contains(name) && former.TryGetValue(name, out string? renamed))
                    name = renamed;
                Script? script = null;
                try
                {
                    script = types.Contains(name) ? registry.Create(name) : null;
                }
                catch (Exception exception)
                {
                    Failure(exception);
                }
                if (script == null)
                {
                    sInstances.Remove(id, out _);
                    // Its class is gone: it ends as a destroyed script would, in the code it was made by.
                    sNames.Remove(id);
                    try
                    {
                        if (sEnabled.Remove(id))
                            old.OnDisable();
                        old.OnDestroy();
                    }
                    catch (Exception exception)
                    {
                        Failure(exception);
                    }
                    finally { old.InvalidateNative(); }
                    continue;
                }
                GameObject owner = old.GameObject;
                script.AttachNative(owner, id);
                sInstances.Replace(id, script);
                sNames[id] = name;
                if (!sByGameObject.TryGetValue(owner, out List<Script>? scripts))
                    sByGameObject.Add(owner, scripts = []);
                scripts.Add(script);
                moved.Add((old, script));
            }
            // After every script exists again, so references between them find the new ones.
            var migrator = new ReloadMigrator(previous, context, moved.ToDictionary(pair => pair.Old, pair => pair.Script,
                (IEqualityComparer<Script>)ReferenceEqualityComparer.Instance));
            foreach ((Script old, Script script) in moved)
            {
                try
                {
                    migrator.CopyScript(old, script);
                }
                catch (Exception exception)
                {
                    Failure(exception);
                }
                old.InvalidateNative();
            }
            if (chooser != null)
            {
                if (migrator.Rebind(chooser, typeof(Func<int, int>)) is Func<int, int> rebound)
                    Network.ChooseTeam = rebound;
                else
                    Log.Warning("Hot reload: Network.ChooseTeam was a lambda or its method is gone; set it again " +
                        "(a named method is kept across reloads).");
            }
            if (migrator.Dropped.Count > 0)
                Log.Warning($"Hot reload: {migrator.Dropped.Count} field(s) started again at their initializers " +
                    $"(type changed or removed): {string.Join(", ", migrator.Dropped.Take(8))}" +
                    (migrator.Dropped.Count > 8 ? ", ..." : ""));
            GameThread.Drop(waits);
            ReportDroppedAwaits(waits, types);
            // In the new code, with every script moved: restart async loops (OnReload).
            foreach ((_, Script script) in moved)
            {
                try
                {
                    script.OnReload();
                }
                catch (Exception exception)
                {
                    Failure(exception);
                }
            }
            unloaded = new WeakReference(previous);
            sUnloadedContexts.Add(unloaded);
            previous.Unload();
            BehaviorNodes.Publish();
            RunGameStarts();
            return moved.Count;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>Names the scripts whose awaits a reload ended, once per class ("Spawner x2"); a class that is gone
    /// from the new code is left out (its script ended anyway).</summary>
    private static void ReportDroppedAwaits(GameThread.Detached waits, HashSet<string> types)
    {
        var counts = new SortedDictionary<string, int>(StringComparer.Ordinal);
        foreach (string owner in waits.Waiting)
        {
            if (owner.Length > 0 && !types.Contains(owner) && !sFormerNames.ContainsKey(owner))
                continue;
            string name = owner.Length == 0 ? "engine waits" : owner[(owner.LastIndexOf('.') + 1)..];
            counts[name] = counts.GetValueOrDefault(name) + 1;
        }
        int queued = waits.Queued;
        if (counts.Count == 0 && queued == 0)
            return;
        var parts = counts.Select(pair => pair.Value == 1 ? pair.Key : $"{pair.Key} x{pair.Value}").ToList();
        if (queued > 0)
            parts.Add($"{queued} other continuation{(queued == 1 ? "" : "s")}");
        Log.Warning($"Hot reload: awaits of the old code ended ({string.Join(", ", parts)}); override OnReload to " +
            "start them again. Real-time waits (Task.Delay, web requests) of the old code end too.");
    }

    // ECMA-335 FieldAttributes.NotSerialized is the 0x0080 metadata bit (FieldInfo.IsNotSerialized is obsolete).
    private const FieldAttributes NonSerializedBit = (FieldAttributes)0x0080;

    /// <summary>Field tables of types no game assembly described (a package's [Serializable] class): the one path
    /// that still reflects over fields. Game types have build-generated tables.</summary>
    private static readonly Dictionary<Type, ManagedField[]> sReflectedFields = new();

    private static bool IsReloadField(ManagedField field) => field.Set is not null && !field.NotSerialized;
    private static bool IsSavedField(ManagedField field) => field.Saved && field.Set is not null;
    private static bool IsSyncField(ManagedField field) => field.Sync && field.Set is not null;

    // The fields scenes and the Inspector may set (the same rule ApplyText applies).
    private static bool IsInspectorField(ManagedField field) =>
        field.Set is not null && !field.NotSerialized &&
        (field.IsPublic || field.ShowInInspector || field.HideInInspector);

    /// <summary>The fields a type declares itself, from the build's table or (for a type from a package) reflection,
    /// read once and kept until the game's code goes.</summary>
    private static ManagedField[] DeclaredFields(Type owner) =>
        ManagedFields.Fields(owner) ?? ReflectedFields(owner);

    /// <summary>Forgets the field tables of the game's code (it stops or reloads; the next load registers them).</summary>
    private static void ClearFieldTables()
    {
        ManagedFields.Clear();
        ManagedCallbacks.Clear();
        ManagedRpcs.Clear();
        ManagedUi.Clear();
        lock (sReflectedFields)
            sReflectedFields.Clear();
    }

    [UnconditionalSuppressMessage("AOT", "IL2070", Justification =
        "Only a type no game assembly registered (a package's [Serializable] class) reaches this; package assemblies ship whole.")]
    private static ManagedField[] ReflectedFields(Type owner)
    {
        lock (sReflectedFields)
        {
            if (sReflectedFields.TryGetValue(owner, out ManagedField[]? cached))
                return cached;
            FieldInfo[] fields = owner.GetFields(BindingFlags.Instance | BindingFlags.Public |
                BindingFlags.NonPublic | BindingFlags.DeclaredOnly);
            var made = new ManagedField[fields.Length];
            for (int i = 0; i < fields.Length; i++)
            {
                FieldInfo field = fields[i];
                made[i] = new ManagedField(field.Name, field.FieldType, field.GetValue,
                    field.IsInitOnly ? null : field.SetValue, field.IsPublic,
                    field.IsDefined(typeof(ShowInInspectorAttribute), inherit: true),
                    field.IsDefined(typeof(HideInInspectorAttribute), inherit: true),
                    field.IsDefined(typeof(SavedAttribute), inherit: true),
                    field.IsDefined(typeof(SyncAttribute), inherit: true),
                    (field.Attributes & NonSerializedBit) != 0,
                    field.IsDefined(typeof(CompilerGeneratedAttribute), inherit: false));
            }
            sReflectedFields[owner] = made;
            return made;
        }
    }

    /// <summary>A type's fields and its base classes' (derived first), as the Inspector's nested records and
    /// FormatItem see them (Type.GetFields returned declared and inherited fields).</summary>
    private static IEnumerable<ManagedField> AllFields(Type type)
    {
        for (Type? owner = type; owner != null && owner != typeof(object) && owner != typeof(ValueType);
             owner = owner.BaseType)
            foreach (ManagedField field in DeclaredFields(owner))
                yield return field;
    }

    /// <summary>A script's field by name, walking its class chain up to (not including) <paramref name="stop"/>.</summary>
    private static ManagedField? FindField(Type start, Type stop, string name)
    {
        for (Type? owner = start; owner != null && owner != stop; owner = owner.BaseType)
            foreach (ManagedField field in DeclaredFields(owner))
                if (field.Name == name)
                    return field;
        return null;
    }

    /// <summary>A nested record's field by name (its class chain, as Type.GetField found declared and inherited
    /// fields).</summary>
    private static ManagedField? FindIn(Type type, string name)
    {
        for (Type? owner = type; owner != null && owner != typeof(object) && owner != typeof(ValueType);
             owner = owner.BaseType)
            foreach (ManagedField field in DeclaredFields(owner))
                if (field.Name == name)
                    return field;
        return null;
    }

    /// <summary>A parameterless value of a type (the build registers one for every game class and struct).</summary>
    private static object CreateDefault(Type type) =>
        ManagedFields.TryCreate(type, out object made) ? made : CreateDefaultByReflection(type);

    [UnconditionalSuppressMessage("AOT", "IL2067", Justification =
        "Only a type no game assembly registered (a package's class) reaches this; package assemblies ship whole.")]
    private static object CreateDefaultByReflection(Type type) =>
        Activator.CreateInstance(type) ?? throw new InvalidOperationException($"No default value for {type.FullName}.");

    /// <summary>An empty List&lt;T&gt; for an Inspector field's element type.</summary>
    private static System.Collections.IList NewListFor(Type element)
    {
        if (ManagedFields.TryNewList(element, out System.Collections.IList list))
            return list;
        return NewListByReflection(element);
    }

    [UnconditionalSuppressMessage("AOT", "IL3050", Justification =
        "Only a package's element type reaches this; Tallow.AotRoots names game ones and the build registers their factories.")]
    private static System.Collections.IList NewListByReflection(Type element) =>
        (System.Collections.IList)Activator.CreateInstance(typeof(List<>).MakeGenericType(element))!;

    /// <summary>The component of a type on an object, as TryGetComponent&lt;T&gt; finds it, or null.</summary>
    private static object? FindComponent(GameObject owner, Type component)
    {
        if (ManagedFields.TryComponent(owner, component, out object? found))
            return found;
        return FindComponentByReflection(owner, component);
    }

    [UnconditionalSuppressMessage("AOT", "IL3050", Justification =
        "Only a package's component type reaches this; Tallow.AotRoots names game ones and the build registers their lookups.")]
    private static object? FindComponentByReflection(GameObject owner, Type component)
    {
        MethodInfo tryGet = typeof(GameObject).GetMethod(nameof(GameObject.TryGetComponent))!.MakeGenericMethod(component);
        object?[] arguments = [null];
        return tryGet.Invoke(owner, arguments) is true && arguments[0] is { } found ? found : null;
    }

    /// <summary>Whether a parameterless value of the type can be made (the Inspector makes one for a cleared [Serializable]
    /// field and for a list item).</summary>
    private static bool CanCreate(Type type) =>
        type.IsValueType || ManagedFields.ContainsCreate(type) || CanCreateByReflection(type);

    [UnconditionalSuppressMessage("AOT", "IL2070", Justification =
        "Only a type no game assembly registered (a package's class) reaches this; package assemblies ship whole.")]
    private static bool CanCreateByReflection(Type type) => type.GetConstructor(Type.EmptyTypes) != null;

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int Attach(byte* className, ulong sceneId, ulong entityId)
    {
        try
        {
            string name = Marshal.PtrToStringUTF8((nint)className) ?? "";
            // A scene that names a script the way it was called before ([FormerlyNamed]).
            if (!sTypes.Contains(name) && sFormerNames.TryGetValue(name, out string? current))
                name = current;
            if (!sTypes.Contains(name) || sRegistry is null)
                throw new TypeLoadException("Unknown trusted C# gameplay script: " + name);
            Script script = sRegistry.Create(name) ??
                throw new TypeLoadException("Generated C# factory did not create: " + name);
            int instance = sInstances.NextId();
            script.AttachNative(new GameObject(sceneId, entityId), instance);
            sInstances.Add(instance, script);
            sNames[instance] = name;
            if (!sByGameObject.TryGetValue(script.GameObject, out List<Script>? scripts))
            {
                scripts = [];
                sByGameObject.Add(script.GameObject, scripts);
            }
            scripts.Add(script);
            return instance;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    // Values come from trusted scene files; never evaluate expressions or
    // resolve arbitrary types while applying Inspector values.
    /// <summary>
    /// Live values for the editor during Play. Mode 0: the Inspector's fields
    /// ("name\tvalue" lines, in the same text the scene stores, so the normal
    /// widgets show them). Mode 1: every instance field of the script's own
    /// classes, read-only ("name\ttype\tvalue"). Writes UTF-8 with a NUL when
    /// it fits and returns the byte count needed (without the NUL).
    /// </summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int ReadFields(int instance, int mode, byte* buffer, int capacity)
    {
        try
        {
            // Mode 3 for an instance that is gone (hot reload dropped it): no name, and no error.
            if (!sInstances.TryGetValue(instance, out Script? script))
                return mode == 3 ? 0 : throw new InvalidOperationException("Unknown managed gameplay instance.");
            var text = new StringBuilder();
            var seen = new HashSet<string>();
            // Mode 3: the script's registered full name (differs from the scene's after a [FormerlyNamed] rename).
            if (mode == 3)
                text.Append(sNames.TryGetValue(instance, out string? registered) ? registered : "");
            for (Type? owner = mode == 3 ? null : script.GetType(); owner != null && owner != typeof(Script); owner = owner.BaseType)
            {
                foreach (ManagedField field in DeclaredFields(owner))
                {
                    // A derived class's field hides a base field of the same name, as in ApplyFields.
                    if (!seen.Add(field.Name) || field.CompilerGenerated)
                        continue;
                    object? value = field.Get(script);
                    if (mode == 0 || mode == 2 || mode == 4)
                    {
                        // Mode 2: the [Sync] fields the server shares (NetworkSync); mode 4: the [Saved] fields
                        // SaveSystem keeps. In the same text.
                        if (mode == 0 ? !IsInspectorField(field) : mode == 2 ? !IsSyncField(field) : !IsSavedField(field))
                            continue;
                        // An object reference is an id on this machine, in this run: never sent to others nor
                        // kept in a save (an object made while playing gets a new id when the save is loaded).
                        if (mode != 0 && IsReferenceField(field.FieldType))
                            continue;
                        string? encoded = FormatInspectorValue(field.FieldType, value);
                        if (encoded != null)
                            text.Append(field.Name).Append('\t').Append(encoded).Append('\n');
                        else if (value != null && IsNestedType(field.FieldType))
                            AppendNested(text, field.Name, value, 1);
                    }
                    else
                    {
                        string shown = DebugText(value);
                        text.Append(field.Name).Append('\t').Append(FriendlyTypeName(field.FieldType))
                            .Append('\t').Append(SingleLine(shown.Length > 200 ? shown[..200] + "..." : shown)).Append('\n');
                    }
                }
            }
            byte[] bytes = Encoding.UTF8.GetBytes(text.ToString());
            if (buffer != null && capacity > bytes.Length)
            {
                bytes.AsSpan().CopyTo(new Span<byte>(buffer, capacity));
                buffer[bytes.Length] = 0;
            }
            return bytes.Length;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>"name\tvalue" lines of an object's Inspector fields (saved false) or [Saved] fields (true), up to
    /// <paramref name="stop"/>: what a data asset's file and the player's copy hold. No object references.</summary>
    internal static string FieldText(object target, Type stop, bool saved)
    {
        var text = new StringBuilder();
        var seen = new HashSet<string>();
        for (Type? owner = target.GetType(); owner != null && owner != stop; owner = owner.BaseType)
        {
            foreach (ManagedField field in DeclaredFields(owner))
            {
                if (!seen.Add(field.Name) || field.CompilerGenerated ||
                    (saved ? !IsSavedField(field) : !IsInspectorField(field)) || IsReferenceField(field.FieldType))
                    continue;
                object? value = field.Get(target);
                string? encoded = FormatInspectorValue(field.FieldType, value);
                if (encoded != null)
                    text.Append(field.Name).Append('\t').Append(encoded).Append('\n');
                else if (value != null && IsNestedType(field.FieldType))
                    AppendNested(text, field.Name, value, 1);
            }
        }
        return text.ToString();
    }

    /// <summary>A struct or class marked [Serializable] (not a script): the Inspector shows and scenes keep its
    /// fields as "Field.Inner" rows.</summary>
    private static bool IsNestedType(Type type) =>
        (type.Attributes & TypeAttributes.Serializable) != 0 && !type.IsPrimitive && !type.IsEnum &&
        !typeof(Script).IsAssignableFrom(type) && type.Assembly != typeof(object).Assembly &&
        type.Assembly != typeof(Script).Assembly && CanCreate(type);

    /// <summary>The fields from top along "Outer.Inner..." (path[0] is top's name), or null when a step is not a
    /// nested Inspector field.</summary>
    private static ManagedField[]? NestedPath(ManagedField top, string[] path)
    {
        var chain = new ManagedField[path.Length];
        chain[0] = top;
        for (int i = 1; i < path.Length; i++)
        {
            Type owner = chain[i - 1].FieldType;
            if (i > 4 || !IsNestedType(owner))
                return null;
            ManagedField? inner = FindIn(owner, path[i]);
            if (inner is null || !IsInspectorField(inner))
                return null;
            chain[i] = inner;
        }
        return chain;
    }

    /// <summary>Sets the last field of a path, making a missing class on the way and writing each struct back.</summary>
    private static void SetPath(object owner, ManagedField[] chain, int index, object? value)
    {
        ManagedField field = chain[index];
        if (index == chain.Length - 1)
        {
            field.Set!(owner, value);
            return;
        }
        // A struct comes back boxed: change the box, then store it again.
        object child = field.Get(owner) ?? CreateDefault(field.FieldType);
        SetPath(child, chain, index + 1, value);
        field.Set!(owner, child);
    }

    /// <summary>A nested value's fields as "prefix.Inner\tvalue" lines.</summary>
    private static void AppendNested(StringBuilder text, string prefix, object value, int depth)
    {
        foreach (ManagedField inner in AllFields(value.GetType()))
        {
            if (!IsInspectorField(inner) || inner.CompilerGenerated)
                continue;
            object? innerValue = inner.Get(value);
            string? encoded = FormatInspectorValue(inner.FieldType, innerValue);
            if (encoded != null)
                text.Append(prefix).Append('.').Append(inner.Name).Append('\t').Append(encoded).Append('\n');
            else if (innerValue != null && depth < 4 && IsNestedType(inner.FieldType))
                AppendNested(text, prefix + "." + inner.Name, innerValue, depth + 1);
        }
    }

    /// <summary>A field the Inspector sets by dragging an object in: GameObject, Transform, a built-in
    /// component handle or a C# script (each also as nullable). Written "#id" (the object's id), "" for none.</summary>
    private static bool IsReferenceField(Type type)
    {
        Type inner = Nullable.GetUnderlyingType(type) ?? type;
        return inner == typeof(GameObject) || inner == typeof(Transform) || typeof(Script).IsAssignableFrom(inner) ||
            (inner.IsValueType && typeof(IComponent).IsAssignableFrom(inner));
    }

    // ParseInspectorValue's answer for a reference that is empty or names a missing object or component.
    private static readonly object ClearReference = new();

    private static object ParseReference(Type type, string encoded, ulong session)
    {
        if (encoded.Length == 0 || encoded == "#0")
            return ClearReference;
        if (encoded[0] != '#' || !ulong.TryParse(encoded.AsSpan(1), NumberStyles.None, CultureInfo.InvariantCulture, out ulong id))
            throw new FormatException("Inspector object references are written #id.");
        var target = new GameObject(session, id);
        if (!target.IsValid)
            return ClearReference;
        Type inner = Nullable.GetUnderlyingType(type) ?? type;
        if (inner == typeof(GameObject))
            return target;
        if (inner == typeof(Transform))
            return target.Transform;
        // A component on that object, as GetComponent<T> finds it (a script, or a built-in handle).
        return FindComponent(target, inner) ?? ClearReference;
    }

    private static string FormatReference(object? value) => value switch
    {
        null => "",
        GameObject g => g == default ? "" : "#" + g.Id.ToString(CultureInfo.InvariantCulture),
        Transform t => FormatReference(t.GameObject),
        Script s => FormatReference(s.GameObject),
        IComponent c => FormatReference(c.GameObject),
        _ => ""
    };

    // The inverse of ParseInspectorValue.
    private static string? FormatInspectorValue(Type type, object? value)
    {
        static string Number(float x) => x.ToString(CultureInfo.InvariantCulture);
        if (IsReferenceField(type))
            return FormatReference(value);
        return value switch
        {
            float x => Number(x),
            int x => x.ToString(CultureInfo.InvariantCulture),
            bool x => x ? "true" : "false",
            string x => SingleLine(x),
            null when type == typeof(string) => "",
            Enum x => x.ToString(),
            Vector2 v => $"{Number(v.X)},{Number(v.Y)}",
            Vector3 v => $"{Number(v.X)},{Number(v.Y)},{Number(v.Z)}",
            Vector4 v => $"{Number(v.X)},{Number(v.Y)},{Number(v.Z)},{Number(v.W)}",
            double x => x.ToString("R", CultureInfo.InvariantCulture),
            uint x => x.ToString(CultureInfo.InvariantCulture),
            long x => x.ToString(CultureInfo.InvariantCulture),
            Color c => $"{Number(c.R)},{Number(c.G)},{Number(c.B)},{Number(c.A)}",
            null when InspectorElementType(type) != null => "0",
            System.Collections.IList items when InspectorElementType(type) is { } element => FormatList(element, items),
            _ => null
        };
    }

    /// <summary>The element type of a list or array field the Inspector edits (List&lt;T&gt; or T[] of a value
    /// kind), or null.</summary>
    private static Type? InspectorElementType(Type type)
    {
        Type? element = type.IsArray && type.GetArrayRank() == 1 ? type.GetElementType() :
            type.IsGenericType && type.GetGenericTypeDefinition() == typeof(List<>) ? type.GetGenericArguments()[0] : null;
        return element != null && !IsReferenceField(element) && InspectorElementType(element) == null &&
            (IsNestedType(element) || FormatsDefault(element))
            ? element : null;
    }

    /// <summary>Whether FormatInspectorValue has a case for the type's default value, which the Inspector list editor
    /// uses to tell an editable element type from one it would show as blank (the old probe made a default instance
    /// of a value type, and passed "" for a class, which the string case formats).</summary>
    private static bool FormatsDefault(Type type)
    {
        if (!type.IsValueType)
            return true;
        return type == typeof(float) || type == typeof(int) || type == typeof(bool) || type == typeof(double) ||
            type == typeof(uint) || type == typeof(long) || type == typeof(Vector2) || type == typeof(Vector3) ||
            type == typeof(Vector4) || type == typeof(Color) || type.IsEnum;
    }

    /// <summary>A list item: its own value, or for a [Serializable] item type its value-kind fields as
    /// "Name=value" parts joined by ';' (';' and '\' escaped), the Inspector's "list:record" items.</summary>
    private static string FormatItem(Type element, object? item)
    {
        if (!IsNestedType(element))
            return FormatInspectorValue(element, item) ?? "";
        var text = new StringBuilder();
        if (item is null)
            return "";
        foreach (ManagedField inner in RecordFields(element))
        {
            string? encoded = FormatInspectorValue(inner.FieldType, inner.Get(item));
            if (encoded is null)
                continue;
            if (text.Length > 0)
                text.Append(';');
            Escape(text, inner.Name + "=" + encoded);
        }
        return text.ToString();
    }

    private static object? ParseItem(Type element, string encoded, ulong session)
    {
        if (!IsNestedType(element))
            return ParseInspectorValue(element, encoded, session);
        object item = CreateDefault(element);
        foreach (string part in SplitEscaped(encoded))
        {
            int equals = part.IndexOf('=');
            if (equals < 1)
                continue;
            ManagedField? inner = FindIn(element, part[..equals]);
            if (inner is null || !IsInspectorField(inner) || IsNestedType(inner.FieldType))
                continue; // A field renamed or removed since the scene was saved.
            object? parsed = ParseInspectorValue(inner.FieldType, part[(equals + 1)..], session);
            if (parsed == ClearReference)
                parsed = inner.FieldType.IsValueType && Nullable.GetUnderlyingType(inner.FieldType) is null
                    ? CreateDefault(inner.FieldType) : null;
            inner.Set!(item, parsed);
        }
        return item;
    }

    private static IEnumerable<ManagedField> RecordFields(Type element) =>
        AllFields(element).Where(inner => IsInspectorField(inner) && !inner.CompilerGenerated);

    private static void Escape(StringBuilder text, string value)
    {
        foreach (char c in value)
        {
            if (c is ';' or '\\')
                text.Append('\\');
            text.Append(c);
        }
    }

    /// <summary>Splits on ';', undoing Escape.</summary>
    private static List<string> SplitEscaped(string encoded)
    {
        var parts = new List<string>();
        var current = new StringBuilder();
        for (int i = 0; i < encoded.Length; i++)
        {
            char c = encoded[i];
            if (c == '\\' && i + 1 < encoded.Length)
                current.Append(encoded[++i]);
            else if (c == ';')
            {
                parts.Add(current.ToString());
                current.Clear();
            }
            else
                current.Append(c);
        }
        parts.Add(current.ToString());
        return parts;
    }

    /// <summary>"count;item;item...": ';' and '\' in an item are escaped with '\'.</summary>
    private static string FormatList(Type element, System.Collections.IList items)
    {
        var text = new StringBuilder(items.Count.ToString(CultureInfo.InvariantCulture));
        foreach (object? item in items)
        {
            text.Append(';');
            Escape(text, FormatItem(element, item));
        }
        return text.ToString();
    }

    private static object ParseList(Type type, Type element, string encoded, ulong session)
    {
        List<string> parts = SplitEscaped(encoded);
        int count = int.Parse(parts[0], CultureInfo.InvariantCulture);
        if (count < 0 || count != parts.Count - 1 || count > 100_000)
            throw new FormatException("The list's item count does not match its items.");
        System.Collections.IList list = NewListFor(element);
        for (int i = 0; i < count; i++)
        {
            object? item = ParseItem(element, parts[i + 1], session) ?? throw new FormatException("Unsupported list item.");
            list.Add(item == ClearReference ? null : item);
        }
        if (!type.IsArray)
            return list;
        Array array = Array.CreateInstance(element, count);
        list.CopyTo(array, 0);
        return array;
    }

    private static string DebugText(object? value)
    {
        const int maxItems = 16;
        switch (value)
        {
            case null: return "null";
            case string text: return "\"" + text + "\"";
            case float x: return x.ToString(CultureInfo.InvariantCulture);
            case double x: return x.ToString(CultureInfo.InvariantCulture);
            case System.Collections.ICollection items:
            {
                var parts = new List<string>();
                foreach (object? item in items)
                {
                    if (parts.Count == maxItems) { parts.Add("..."); break; }
                    parts.Add(item is System.Collections.ICollection ? "[...]" : DebugText(item));
                }
                return $"[{items.Count}] {string.Join(", ", parts)}";
            }
            default:
                try { return Convert.ToString(value, CultureInfo.InvariantCulture) ?? ""; }
                catch (Exception exception) { return "<" + exception.GetType().Name + ">"; }
        }
    }

    /// <summary>Text for one "name\tvalue" line. Never shortened: saves, [Sync], copies and UI bindings use it.</summary>
    private static string SingleLine(string text) =>
        text.Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' ').Replace('\0', ' ');

    private static string FriendlyTypeName(Type type)
    {
        if (Nullable.GetUnderlyingType(type) is { } inner)
            return FriendlyTypeName(inner) + "?";
        if (!type.IsGenericType)
            return type.Name switch
            {
                "Single" => "float", "Int32" => "int", "Boolean" => "bool", "String" => "string",
                "Double" => "double", "Int64" => "long", "UInt32" => "uint", "Byte" => "byte",
                _ => type.Name
            };
        string name = type.Name[..type.Name.IndexOf('`')];
        return name + "<" + string.Join(", ", type.GetGenericArguments().Select(FriendlyTypeName)) + ">";
    }

    private static object? ParseInspectorValue(Type type, string encoded, ulong session)
    {
        if (IsReferenceField(type))
            return ParseReference(type, encoded, session);
        if (type == typeof(float))
        {
            float number = float.Parse(encoded, CultureInfo.InvariantCulture);
            if (!float.IsFinite(number))
                throw new FormatException("Inspector float fields must be finite.");
            return number;
        }
        if (type == typeof(int))
            return int.Parse(encoded, CultureInfo.InvariantCulture);
        if (type == typeof(bool))
            return encoded == "1" || (encoded != "0" && bool.Parse(encoded));
        if (type == typeof(string))
        {
            if (encoded.IndexOfAny(['\t', '\r', '\n', '\0']) >= 0)
                throw new FormatException("Inspector string fields require single-line text.");
            return encoded;
        }
        if (type.IsEnum)
        {
            object parsed = Enum.Parse(type, encoded, ignoreCase: false);
            if (!Enum.IsDefined(type, parsed) &&
                !type.IsDefined(typeof(FlagsAttribute), inherit: false))
                throw new FormatException("Undefined C# Inspector enum value.");
            return parsed;
        }
        if (InspectorElementType(type) is { } element)
            return ParseList(type, element, encoded, session);
        if (type == typeof(double))
        {
            double number = double.Parse(encoded, CultureInfo.InvariantCulture);
            if (!double.IsFinite(number))
                throw new FormatException("Inspector double fields must be finite.");
            return number;
        }
        if (type == typeof(uint))
            return uint.Parse(encoded, CultureInfo.InvariantCulture);
        if (type == typeof(long))
            return long.Parse(encoded, CultureInfo.InvariantCulture);
        if (type == typeof(Color))
        {
            float[] parts = encoded.Split(',').Select(value => float.Parse(value, CultureInfo.InvariantCulture)).ToArray();
            if (parts.Length is < 3 or > 4 || parts.Any(x => !float.IsFinite(x)))
                throw new FormatException("Colour fields need 3 or 4 finite numbers.");
            return new Color(parts[0], parts[1], parts[2], parts.Length == 4 ? parts[3] : 1f);
        }
        if (type == typeof(Vector2) || type == typeof(Vector3) || type == typeof(Vector4))
        {
            string[] values = encoded.Split(',');
            int dimensions = type == typeof(Vector2) ? 2 : type == typeof(Vector3) ? 3 : 4;
            if (values.Length != dimensions)
                throw new FormatException("Vector component count does not match the C# field type.");
            float[] numbers = values.Select(value => float.Parse(value, CultureInfo.InvariantCulture)).ToArray();
            if (numbers.Any(float.IsNaN) || numbers.Any(float.IsInfinity))
                throw new FormatException("Vector fields require finite coordinates.");
            return dimensions switch
            {
                2 => new Vector2(numbers[0], numbers[1]),
                3 => new Vector3(numbers[0], numbers[1], numbers[2]),
                _ => new Vector4(numbers[0], numbers[1], numbers[2], numbers[3])
            };
        }
        return null;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int ApplyFields(int instance, byte* values)
    {
        try
        {
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown managed gameplay instance.");
            if (values == null)
                return 1;
            ApplyText(script, Marshal.PtrToStringUTF8((nint)values) ?? "", everything: false);
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>Sets fields from "name\tvalue" lines. Scene and prefab text (everything false) reaches only the
    /// fields opted in to it; hot reload's own snapshot (true) every field it saved.</summary>
    private static void ApplyText(Script script, string text, bool everything) =>
        ApplyText(script, typeof(Script), script.GameObject.SceneId, text, everything);

    /// <summary>ApplyText for any object whose fields the Inspector edits (a script, a data asset), up to
    /// <paramref name="stop"/>; references resolve in <paramref name="sceneId"/>.</summary>
    internal static void ApplyText(object script, Type stop, ulong sceneId, string text, bool everything)
    {
        {
            // Validate and parse the whole scene/prefab override set before
            // mutating the managed instance. A corrupt later field must not
            // partially apply earlier values before Awake or hot updates.
            var updates = new List<(ManagedField[] Path, object Value)>();
            foreach (string line in text.Split('\n', StringSplitOptions.RemoveEmptyEntries))
            {
                int separator = line.IndexOf('\t');
                if (separator < 1)
                    continue;
                // "Outer.Inner": a field of a [Serializable] struct or class field (the Inspector's nested rows).
                string[] path = line[..separator].Split('.');
                string name = path[0];
                string value = line[(separator + 1)..];
                // A private field of a base class is found too: the class chain is walked explicitly.
                ManagedField? field = FindField(script.GetType(), stop, name);
                if (field is null || !IsReloadField(field))
                    continue; // Allow scripts to rename/remove fields without breaking old scenes.
                // Do not allow a scene/prefab file to change arbitrary private
                // implementation state. The Roslyn catalog and managed loader
                // must agree on which fields have been opted into persistence.
                // [Sync] fields are opted in too: clients receive the server's values this way.
                if (!everything && !field.IsPublic && !field.ShowInInspector && !field.HideInInspector &&
                    !field.Sync && !field.Saved)
                    continue;
                ManagedField[]? chain = NestedPath(field, path);
                if (chain is null)
                    continue;
                ManagedField target = chain[^1];
                object? parsed = ParseInspectorValue(target.FieldType, value, sceneId);
                if (parsed != null)
                    updates.Add((chain, parsed));
            }
            foreach ((ManagedField[] chain, object parsed) in updates)
            {
                ManagedField target = chain[^1];
                // A cleared reference: null, or the empty handle for a non-nullable struct.
                object? assigned = parsed == ClearReference
                    ? (target.FieldType.IsValueType && Nullable.GetUnderlyingType(target.FieldType) is null
                        ? CreateDefault(target.FieldType) : null)
                    : parsed;
                SetPath(script, chain, 0, assigned);
            }
        }
    }

    private static void DispatchScript(int instance, Script script,
        ScriptEvent eventId, float deltaTime)
    {
        switch (eventId)
        {
            case ScriptEvent.Awake: script.Awake(); break;
            case ScriptEvent.Enable:
                if (sEnabled.Add(instance))
                    script.OnEnable();
                break;
            case ScriptEvent.Start: script.Start(); break;
            case ScriptEvent.FixedUpdate: script.FixedUpdate(deltaTime); break;
            case ScriptEvent.LocalUpdate: script.LocalUpdate(deltaTime); break;
            case ScriptEvent.LocalLateUpdate: script.LocalLateUpdate(deltaTime); break;
            case ScriptEvent.LocalEarlyUpdate: script.LocalEarlyUpdate(deltaTime); break;
            case ScriptEvent.Disable:
                if (sEnabled.Remove(instance))
                    script.OnDisable();
                break;
            case ScriptEvent.Gui: script.OnGUI(); break;
            case ScriptEvent.Validate: script.OnValidate(); break;
            case ScriptEvent.DrawGizmos: script.OnDrawGizmos(deltaTime != 0); break;
            case ScriptEvent.Saving: script.OnSaving(); break;
            case ScriptEvent.Loaded: script.OnLoaded(); break;
            case ScriptEvent.WorldStateChanged:
                script.OnWorldStateChanged((int)deltaTime / 64, (int)deltaTime % 64);
                break;
            default: throw new ArgumentOutOfRangeException(nameof(eventId), eventId,
                "Unknown managed gameplay event.");
        }
    }

    private static void DispatchOne(int instance, ScriptEvent eventId, float deltaTime)
    {
        if (!sInstances.TryGetValue(instance, out Script? script))
            throw new InvalidOperationException("Unknown managed gameplay instance.");
        DispatchScript(instance, script, eventId, deltaTime);
    }

    /// <summary>Dispatch's event id that asks which per-frame callbacks an instance's class overrides.</summary>
    private const int QueryCallbacks = 100;
    /// <summary>The bits for Update, EarlyUpdate and LateUpdate in that answer (the others are 1 &lt;&lt; ScriptEvent).</summary>
    private const int UpdateBit = 1 << 20, EarlyUpdateBit = 1 << 21, LateUpdateBit = 1 << 22;
    /// <summary>The bits for OnSequenceEvent, OnDialogueEvent and OnTreeEvent (ComponentEvent's kinds 0, 1, 2).</summary>
    private const int SequenceEventBit = 1 << 23, DialogueEventBit = 1 << 24, TreeEventBit = 1 << 25;
    /// <summary>The bit for the prediction state hooks (any of Capture, Prepare, Restore).</summary>
    private const int PredictionBit = 1 << 26;
    /// <summary>The bits for OnClientJoined and OnClientLeft (ComponentEvent kinds 3 and 4).</summary>
    private const int ClientJoinedBit = 1 << 27, ClientLeftBit = 1 << 28;
    /// <summary>The bit for OnDialogueEnded (ComponentEvent kind 5).</summary>
    private const int DialogueEndedBit = 1 << 29, SequenceFinishedBit = 1 << 30;
    private static readonly Dictionary<Type, int> sCallbackMasks = new();

    /// <summary>
    /// The per-frame callbacks a script class overrides: the engine skips the others, so a script with only
    /// Update costs one call a frame rather than one for each of EarlyUpdate, Update, LateUpdate, OnGUI, ....
    /// Awake, OnEnable, Start, OnDisable and the rare callbacks are always sent.
    /// </summary>
    /// <summary>The callbacks each name stands for (the build's generated list and this map must agree).</summary>
    private static readonly Dictionary<string, int> sCallbackBits = new(StringComparer.Ordinal)
    {
        [nameof(Script.EarlyUpdate)] = EarlyUpdateBit,
        [nameof(Script.Update)] = UpdateBit,
        [nameof(Script.LateUpdate)] = LateUpdateBit,
        [nameof(Script.FixedUpdate)] = 1 << (int)ScriptEvent.FixedUpdate,
        [nameof(Script.LocalEarlyUpdate)] = 1 << (int)ScriptEvent.LocalEarlyUpdate,
        [nameof(Script.LocalUpdate)] = 1 << (int)ScriptEvent.LocalUpdate,
        [nameof(Script.LocalLateUpdate)] = 1 << (int)ScriptEvent.LocalLateUpdate,
        [nameof(Script.OnGUI)] = 1 << (int)ScriptEvent.Gui,
        [nameof(Script.OnWorldStateChanged)] = 1 << (int)ScriptEvent.WorldStateChanged,
        [nameof(Script.OnSequenceEvent)] = SequenceEventBit,
        [nameof(Script.OnDialogueEvent)] = DialogueEventBit,
        [nameof(Script.OnTreeEvent)] = TreeEventBit,
        [nameof(Script.OnDialogueEnded)] = DialogueEndedBit,
        [nameof(Script.OnSequenceFinished)] = SequenceFinishedBit,
        [nameof(Script.OnClientJoined)] = ClientJoinedBit,
        [nameof(Script.OnClientLeft)] = ClientLeftBit,
        [nameof(Script.CapturePredictionState)] = PredictionBit,
        [nameof(Script.PreparePredictionState)] = PredictionBit,
        [nameof(Script.RestorePredictionState)] = PredictionBit,
    };

    private static int CallbackMask(Type type)
    {
        lock (sCallbackMasks)
        {
            if (sCallbackMasks.TryGetValue(type, out int cached))
                return cached;
            int mask = 0;
            if (ManagedCallbacks.Of(type) is { } names)
            {
                // The build's field of the class's overrides: no reflection over game types.
                foreach (string name in names)
                    if (sCallbackBits.TryGetValue(name, out int bit))
                        mask |= bit;
            }
            else
                mask = ReflectedCallbackMask(type);
            sCallbackMasks[type] = mask;
            return mask;
        }
    }

    [UnconditionalSuppressMessage("AOT", "IL2070", Justification =
        "Only a script type from a package (no game assembly described it) reaches this; package assemblies ship whole.")]
    private static int ReflectedCallbackMask(Type type)
    {
        int mask = 0;
        void Check(string name, Type[] parameters, int bit)
        {
            MethodInfo? method = type.GetMethod(name, BindingFlags.Public | BindingFlags.Instance, parameters);
            if (method == null || method.DeclaringType != typeof(Script))
                mask |= bit;
        }
        Check(nameof(Script.EarlyUpdate), [typeof(TickInput), typeof(float)], EarlyUpdateBit);
        Check(nameof(Script.Update), [typeof(TickInput), typeof(float)], UpdateBit);
        Check(nameof(Script.LateUpdate), [typeof(TickInput), typeof(float)], LateUpdateBit);
        Check(nameof(Script.FixedUpdate), [typeof(float)], 1 << (int)ScriptEvent.FixedUpdate);
        Check(nameof(Script.LocalEarlyUpdate), [typeof(float)], 1 << (int)ScriptEvent.LocalEarlyUpdate);
        Check(nameof(Script.LocalUpdate), [typeof(float)], 1 << (int)ScriptEvent.LocalUpdate);
        Check(nameof(Script.LocalLateUpdate), [typeof(float)], 1 << (int)ScriptEvent.LocalLateUpdate);
        Check(nameof(Script.OnGUI), Type.EmptyTypes, 1 << (int)ScriptEvent.Gui);
        Check(nameof(Script.OnWorldStateChanged), [typeof(int), typeof(int)], 1 << (int)ScriptEvent.WorldStateChanged);
        Check(nameof(Script.OnSequenceEvent), [typeof(string), typeof(float)], SequenceEventBit);
        Check(nameof(Script.OnDialogueEvent), [typeof(string), typeof(float)], DialogueEventBit);
        Check(nameof(Script.OnTreeEvent), [typeof(string)], TreeEventBit);
        Check(nameof(Script.OnDialogueEnded), Type.EmptyTypes, DialogueEndedBit);
        Check(nameof(Script.OnSequenceFinished), Type.EmptyTypes, SequenceFinishedBit);
        Check(nameof(Script.OnClientJoined), [typeof(int)], ClientJoinedBit);
        Check(nameof(Script.OnClientLeft), [typeof(int)], ClientLeftBit);
        Type byRef = typeof(PredictionState).MakeByRefType();
        Check(nameof(Script.CapturePredictionState), [byRef], PredictionBit);
        Check(nameof(Script.PreparePredictionState), [byRef], PredictionBit);
        Check(nameof(Script.RestorePredictionState), [byRef], PredictionBit);
        return mask;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int Dispatch(int instance, int eventId, float deltaTime)
    {
        try
        {
            if (eventId == QueryCallbacks)
            {
                if (!sInstances.TryGetValue(instance, out Script? queried))
                    throw new InvalidOperationException("Unknown managed gameplay instance.");
                // 2 + mask: a host that reduces results to 1 for success then reads as "unknown".
                return 2 + CallbackMask(queried.GetType());
            }
            DispatchOne(instance, (ScriptEvent)eventId, deltaTime);
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    // Contiguous batches can amortize the native-to-CLR transition without
    // changing public Script methods. Validate the full input before dispatch.
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int DispatchBatch(int* instances, int count, int eventId, float deltaTime)
    {
        try
        {
            // One script throwing must not stop the rest: each runs, the first failure is reported after.
            Exception? failure = null;
            if (count < 0 || count > 4096 || (count > 0 && instances == null))
                throw new ArgumentOutOfRangeException(nameof(count));
            for (int i = 0; i < count; i++)
                if (!sInstances.ContainsKey(instances[i]))
                    throw new InvalidOperationException("Unknown C# instance in lifecycle batch.");
            for (int i = 0; i < count; i++)
            {
                // An earlier callback may destroy a later component. Mirror
                // the input-batch path: only dispatch instances still attached
                // at the moment their turn arrives.
                if (sInstances.TryGetValue(instances[i], out Script? script))
                {
                    try { DispatchScript(instances[i], script, (ScriptEvent)eventId, deltaTime); }
                    catch (Exception exception) { failure ??= exception; }
                }
            }
            return failure is null ? count : Failure(failure);
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>
    /// Scheduler-only variant. Recheck native component registration,
    /// Start, Enabled and active hierarchy AFTER preceding managed callbacks.
    /// This matters when C# destroys/disables siblings during FixedUpdate.
    /// Lifecycle events other than Fixed/Late use the ordinary engine path.
    /// </summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int DispatchCheckedBatch(int* instances, int count,
        int eventId, float deltaTime)
    {
        try
        {
            // One script throwing must not stop the rest: each runs, the first failure is reported after.
            Exception? failure = null;
            if (count < 0 || count > 4096 || (count > 0 && instances == null))
                throw new ArgumentOutOfRangeException(nameof(count));
            ScriptEvent phase = (ScriptEvent)eventId;
            if (phase is not (ScriptEvent.FixedUpdate or ScriptEvent.LocalLateUpdate))
                throw new ArgumentOutOfRangeException(nameof(eventId),
                    "Checked batches only support native scene FixedUpdate/LocalLateUpdate.");
            if (sNativeCallbacks.CanDispatch == null)
                throw new InvalidOperationException("The native scheduler has not been bound.");
            for (int i = 0; i < count; i++)
                if (!sInstances.ContainsKey(instances[i]))
                    throw new InvalidOperationException("Unknown initial C# scheduler instance.");
            for (int i = 0; i < count; i++)
            {
                if (!sInstances.TryGetValue(instances[i], out Script? script))
                    continue; // Detached by an earlier script.
                GameObject owner = script.GameObject;
                if (sNativeCallbacks.CanDispatch(sNativeCallbacks.Context,
                        owner.SceneId, owner.Id, instances[i], eventId) > 0)
                {
                    try { DispatchScript(instances[i], script, phase, deltaTime); }
                    catch (Exception exception) { failure ??= exception; }
                }
            }
            return failure is null ? count : Failure(failure);
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    private static void RunInputScript(Script script, NativeInput input, float deltaTime)
    {
        script.Update(input.ToTick(), deltaTime);
    }

    /// <summary>A game's EcsSystem on one bare entity, or (entity 0) on every one with its data no client owns.</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int RunSystem(int index, ulong session, ulong entity, NativeInput* input, float deltaTime)
    {
        try
        {
            if (input == null)
                throw new ArgumentNullException(nameof(input));
            EcsSystems.Run(index, session, entity, input->ToTick(), deltaTime);
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>EarlyUpdate (0), Update (1) or LateUpdate (2) with a tick's controls.</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int TickPhase(int instance, int phase, NativeInput* input, float deltaTime)
    {
        try
        {
            if (input == null)
                throw new ArgumentNullException(nameof(input));
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown managed gameplay instance.");
            TickInput tick = input->ToTick();
            switch (phase)
            {
                case 0: script.EarlyUpdate(tick, deltaTime); break;
                case 1: script.Update(tick, deltaTime); break;
                case 2: script.LateUpdate(tick, deltaTime); break;
                default: throw new ArgumentOutOfRangeException(nameof(phase));
            }
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    private static void RunInputOne(int instance, NativeInput input, float deltaTime)
    {
        if (!sInstances.TryGetValue(instance, out Script? script))
            throw new InvalidOperationException("Unknown managed gameplay instance.");
        RunInputScript(script, input, deltaTime);
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int UpdateInput(int instance, NativeInput* input, float deltaTime)
    {
        try
        {
            if (input == null)
                throw new ArgumentNullException(nameof(input));
            RunInputOne(instance, *input, deltaTime);
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>
    /// One transition for a native-ordered input batch. Every entry has its
    /// own TickInput and previous buttons; no shared player input is assumed.
    /// This is a scheduling primitive, not automatic rollback/prediction.
    /// </summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int UpdateInputBatch(NativeBatchInput* items, int count)
    {
        try
        {
            // One script throwing must not stop the rest: each runs, the first failure is reported after.
            Exception? failure = null;
            if (count < 0 || count > 4096 || (count > 0 && items == null))
                throw new ArgumentOutOfRangeException(nameof(count));
            // Avoid partially dispatching a batch containing a stale instance.
            for (int i = 0; i < count; i++)
                if (!sInstances.ContainsKey(items[i].Instance))
                    throw new InvalidOperationException("Unknown managed gameplay instance in input batch.");
            for (int i = 0; i < count; i++)
            {
                // A prior Update could remove another script in the same
                // batch; preserve lifecycle safety by skipping detached IDs.
                if (sInstances.TryGetValue(items[i].Instance, out Script? script))
                {
                    try { RunInputScript(script, items[i].Input, items[i].DeltaTime); }
                    catch (Exception exception) { failure ??= exception; }
                }
            }
            return failure is null ? count : Failure(failure);
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int Tick(int instance, float deltaTime)
    {
        try
        {
            if (!sInstances.TryGetValue(instance, out Script? script))
                throw new InvalidOperationException("Unknown C# component instance.");
            var none = new TickInput(Vector2.Zero, Vector2.Zero, 0);
            script.LocalEarlyUpdate(deltaTime);
            script.EarlyUpdate(none, deltaTime);
            script.LocalUpdate(deltaTime);
            script.Update(none, deltaTime);
            script.LateUpdate(none, deltaTime);
            script.LocalLateUpdate(deltaTime);
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int Detach(int instance)
    {
        try
        {
            if (!sInstances.Remove(instance, out Script? script))
                return 0;
            sNames.Remove(instance);
            GameObject owner = script.GameObject;
            if (sByGameObject.TryGetValue(owner, out List<Script>? scripts))
            {
                scripts.Remove(script);
                if (scripts.Count == 0)
                    sByGameObject.Remove(owner);
            }
            try
            {
                if (sEnabled.Remove(instance))
                    script.OnDisable();
            }
            finally
            {
                try { script.OnDestroy(); }
                finally { script.InvalidateNative(); }
            }
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    /// <summary>The editor only: loads Tallow.Editor (the API of a game's editor scripts) from editorDll into this
    /// context, beside Tallow.API, and swaps function tables with it (Tallow.Editor.EditorHost.Configure). Reflection,
    /// so that a game never needs that assembly. 1 on success.</summary>
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int EditorConfigure(byte* editorDll, nint hostTable, nint managedTable)
    {
        try
        {
            string path = Path.GetFullPath(Marshal.PtrToStringUTF8((nint)editorDll) ?? "");
            AssemblyLoadContext context = AssemblyLoadContext.GetLoadContext(typeof(Script).Assembly) ?? AssemblyLoadContext.Default;
            Assembly editor = context.Assemblies.FirstOrDefault(assembly => assembly.GetName().Name == "Tallow.Editor")
                ?? context.LoadFromAssemblyPath(path);
            MethodInfo configure = editor.GetType("Tallow.Editor.EditorHost", true)!
                .GetMethod("Configure", BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic)
                ?? throw new MissingMethodException("Tallow.Editor.EditorHost.Configure");
            return (int)configure.Invoke(null, [hostTable, managedTable])!;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int GetLastError(byte* buffer, int length)
    {
        if (buffer == null || length < 1)
            return 0;
        byte[] utf8 = Encoding.UTF8.GetBytes(sLastError);
        int count = Math.Min(utf8.Length, length - 1);
        utf8.AsSpan(0, count).CopyTo(new Span<byte>(buffer, count));
        buffer[count] = 0;
        return count;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int UnloadGame()
    {
        try
        {
            if (sInstances.Count != 0)
                throw new InvalidOperationException(
                    "Detach all managed components before unloading the gameplay assembly.");
            sEnabled.Clear();
            sByGameObject.Clear();
            // Never retain a generated factory instance across ALC reloads.
            sRegistry = null;
            sTypes.Clear();
            sFormerNames.Clear();
            // Systems, behaviour nodes and the team chooser are the game's code: keeping them would run old code and
            // keep the context.
            EcsSystems.Clear();
            BehaviorNodes.Clear();
            GameStarts.Clear();
            DataAsset.ClearCache();
            DataAssetRegistry.Clear();
            ClearFieldTables();
            TerrainGenerators.Clear();
            SaveGame.ClearStorage();
            Network.ClearTeamChooser();
            // Continuations from the unloaded game must not run (they would also keep its context alive).
            GameThread.Stop();
            // Caches keyed by the game's types would keep its context loaded.
            RpcMethods.Forget();
            lock (sCallbackMasks)
                sCallbackMasks.Clear();
            GameAssemblyContext? previous = sGameContext;
            sGameContext = null;
            if (previous != null)
                sUnloadedContexts.Add(new WeakReference(previous));
            previous?.Unload();
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    public static int Shutdown()
    {
        try
        {
            foreach ((int instance, Script script) in sInstances.All().ToList())
            {
                try
                {
                    if (sEnabled.Contains(instance))
                        script.OnDisable();
                }
                finally { script.OnDestroy(); }
            }
            sEnabled.Clear();
            sInstances.Clear();
            sNames.Clear();
            sByGameObject.Clear();
            // Never retain a generated factory instance across ALC reloads.
            sRegistry = null;
            sTypes.Clear();
            sFormerNames.Clear();
            // Systems, behaviour nodes and the team chooser are the game's code: keeping them would run old code and
            // keep the context.
            EcsSystems.Clear();
            BehaviorNodes.Clear();
            GameStarts.Clear();
            DataAsset.ClearCache();
            DataAssetRegistry.Clear();
            ClearFieldTables();
            TerrainGenerators.Clear();
            SaveGame.ClearStorage();
            Network.ClearTeamChooser();
            // Continuations from the unloaded game must not run (they would also keep its context alive).
            GameThread.Stop();
            // Caches keyed by the game's types would keep its context loaded.
            RpcMethods.Forget();
            lock (sCallbackMasks)
                sCallbackMasks.Clear();
            GameAssemblyContext? previous = sGameContext;
            sGameContext = null;
            if (previous != null)
                sUnloadedContexts.Add(new WeakReference(previous));
            previous?.Unload();
            return 1;
        }
        catch (Exception exception)
        {
            return Failure(exception);
        }
    }
}
