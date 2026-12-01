using System.ComponentModel;
using System.Numerics;

namespace Tallow;

/// <summary>
/// Marks an ECS data struct for registration. Script-derived gameplay classes
/// are discovered by inheritance; this attribute is optional on legacy
/// scripts for backwards compatibility.
/// </summary>
[AttributeUsage(AttributeTargets.Class | AttributeTargets.Struct)]
public sealed class ComponentAttribute : Attribute { }

/// <summary>
/// Build-generated trusted C# component registration contract shared by the
/// JIT editor and the future statically linked NativeAOT player. Scripts are
/// created through direct constructors, not reflection over game assemblies.
/// </summary>
public interface IGameplayComponentRegistry
{
    /// <summary>The full names of every script class the game has.</summary>
    global::System.Collections.Generic.IReadOnlyList<string> ComponentNames { get; }
    /// <summary>A new script of the class with this full name; null when there is none.</summary>
    Script? Create(string fullName);
    /// <summary>Former full names ([FormerlyNamed]) and the script each now names.</summary>
    global::System.Collections.Generic.IReadOnlyDictionary<string, string> FormerNames =>
        new global::System.Collections.Generic.Dictionary<string, string>();
}

/// <summary>
/// The full name (namespace and class) this script had before it was renamed or moved to another namespace.
/// Scenes, prefabs and built games that still name it the old way get this class, and the editor updates the
/// scenes it opens. Repeat it for each earlier name.
/// </summary>
[AttributeUsage(AttributeTargets.Class, AllowMultiple = true, Inherited = false)]
public sealed class FormerlyNamedAttribute(string fullName) : Attribute
{
    /// <summary>The earlier full name (namespace and class).</summary>
    public string FullName { get; } = fullName;
}

/// <summary>
/// Kept in save games: SaveSystem writes the field's value when the game saves and puts it back when that save
/// is loaded (then <see cref="Script.OnLoaded"/> runs). Saved under the field's name, so a renamed field starts
/// from its default. Types: those the Inspector shows (numbers, bool, string, enums, vectors, references).
/// </summary>
[AttributeUsage(AttributeTargets.Field)]
public sealed class SavedAttribute : Attribute { }

/// <summary>Marks state the networking bridge must replicate.</summary>
[AttributeUsage(AttributeTargets.Field | AttributeTargets.Property)]
public sealed class SyncAttribute : Attribute { }

/// <summary>
/// On a <c>Vector3</c> field of ECS data (a <c>[Component]</c> struct): where a bare entity is. It is shared as
/// <see cref="SyncAttribute"/> is, and the server sends the entity only to clients whose player is near it (and to its
/// owner). One per struct.
/// </summary>
[AttributeUsage(AttributeTargets.Field)]
public sealed class SyncPositionAttribute : Attribute { }

/// <summary>
/// Save a private gameplay field and show it in the Inspector. Public fields
/// are serialized and displayed by default. Values are applied before Awake.
/// </summary>
[AttributeUsage(AttributeTargets.Field)]
public sealed class ShowInInspectorAttribute : Attribute { }

/// <summary>
/// Keep a serialized C# field hidden in the Inspector, like Beef's
/// HideInInspector. Also explicitly serializes a private field.
/// </summary>
[AttributeUsage(AttributeTargets.Field)]
public sealed class HideInInspectorAttribute : Attribute { }

/// <summary>
/// Gives a persisted field a stable identity across C# member renames.
/// Optional: the default identity is derived from the declaring component
/// and field name. NativeAOT exporters will consume source-generated IDs,
/// not use reflection to locate serialized fields at runtime.
/// Keep this ID constant when renaming a field; use a new ID for a new field.
/// </summary>
[AttributeUsage(AttributeTargets.Field)]
public sealed class SerializedFieldIdAttribute(string id) : Attribute
{
    /// <summary>The field's lasting ID, written in scenes and prefabs instead of its name.</summary>
    public string Id { get; } = id;
}

/// <summary>Controls a numeric field's Inspector range.</summary>
[AttributeUsage(AttributeTargets.Field | AttributeTargets.Property)]
public sealed class RangeAttribute(float minimum, float maximum) : Attribute
{
    /// <summary>The smallest value the Inspector allows.</summary>
    public float Minimum { get; } = minimum;
    /// <summary>The largest value the Inspector allows.</summary>
    public float Maximum { get; } = maximum;
}

/// <summary>
/// Makes a string field (or a list or array of strings) an asset path the Inspector picks: a drop target for the
/// Project panel and a list of the project's files of that kind. <c>[Asset(AssetKind.Prefab)] public string Enemy;</c>
/// </summary>
[AttributeUsage(AttributeTargets.Field)]
public sealed class AssetAttribute(string kind) : Attribute
{
    /// <summary>One of <see cref="AssetKind"/>'s names.</summary>
    public string Kind { get; } = kind;
}

/// <summary>The kinds of asset an <see cref="AssetAttribute"/> field takes.</summary>
public static class AssetKind
{
    /// <summary>A .tprefab.</summary>
    public const string Prefab = "prefab";
    /// <summary>A model file (or a built-in mesh such as "cube").</summary>
    public const string Mesh = "mesh";
    /// <summary>A model file (glTF, FBX, OBJ...).</summary>
    public const string Model = "model";
    /// <summary>An image.</summary>
    public const string Texture = "texture";
    /// <summary>A sound (WAV, OGG, MP3...).</summary>
    public const string AudioClip = "audioClip";
    /// <summary>A .tmat.</summary>
    public const string Material = "material";
    /// <summary>A .tscene.</summary>
    public const string Scene = "scene";
    /// <summary>A .tui document.</summary>
    public const string Document = "document";
    /// <summary>A .tdialogue.</summary>
    public const string Dialogue = "dialogue";
    /// <summary>A .tsequence.</summary>
    public const string Sequence = "sequence";
    /// <summary>A .tbt behaviour tree.</summary>
    public const string BehaviorTree = "tree";
    /// <summary>A .tcontroller animation controller.</summary>
    public const string AnimationController = "controller";
}

/// <summary>Buttons automatically collected and transmitted by the network input system.</summary>
[EditorBrowsable(EditorBrowsableState.Never)]
public enum InputButton
{
    Jump, Sprint, Crouch, Fire, Use, Reload, Ability1, Ability2,
    Custom1, Custom2, Custom3, Custom4, Custom5, Custom6, Custom7, Custom8
}

/// <summary>
/// The local or server-replayed controls for one gameplay tick.
/// Look.X is yaw and Look.Y is pitch, both in degrees.
/// </summary>
public readonly record struct TickInput(
    Vector2 Move, Vector2 Look, uint Buttons, uint PreviousButtons = 0)
{
    private readonly TickActions _actions;
    private readonly TickActions _previousActions;
    private readonly Vector2 _previousMove;
    private const int StandardButtonSlot = 64;
    private const int StandardMoveSlot = StandardButtonSlot + (int)InputButton.Custom8 + 1;

    internal TickInput(Vector2 move, Vector2 look, uint buttons, uint previousButtons,
        TickActions actions, TickActions previousActions, Vector2 previousMove) : this(move, look, buttons, previousButtons)
    {
        _actions = actions;
        _previousActions = previousActions;
        _previousMove = previousMove;
    }

    /// <summary>Where the player looks, left and right, in degrees (Look.X).</summary>
    public float Yaw => Look.X;
    /// <summary>Where the player looks, up and down, in degrees (Look.Y).</summary>
    public float Pitch => Look.Y;

    /// <summary>Whether the button is down this tick.</summary>
    [EditorBrowsable(EditorBrowsableState.Never)]
    public bool Held(InputButton button) => (Buttons & (1u << (int)button)) != 0;
    /// <summary>Whether the button went down this tick (it was up the tick before).</summary>
    [EditorBrowsable(EditorBrowsableState.Never)]
    public bool Pressed(InputButton button) =>
        (Buttons & (1u << (int)button)) != 0 && (PreviousButtons & (1u << (int)button)) == 0;
    /// <summary>Whether the button came up this tick (it was down the tick before).</summary>
    [EditorBrowsable(EditorBrowsableState.Never)]
    public bool Released(InputButton button) =>
        (Buttons & (1u << (int)button)) == 0 && (PreviousButtons & (1u << (int)button)) != 0;

    private static float ValueAt(TickActions sample, Vector2 move, uint buttons, int slot)
    {
        if (slot == StandardMoveSlot)
            return MathF.Min(move.Length(), 1f);
        if (slot >= StandardButtonSlot)
            return (buttons & (1u << (slot - StandardButtonSlot))) != 0 ? 1f : 0f;
        return sample.Value(slot);
    }

    /// <summary>The sampled value of an action. Use a name such as "Jump", "Aim" or "Player/Aim".</summary>
    public float Value(string action) => ValueAt(_actions, Move, Buttons, CSharpInputActions.NetworkSlot(action));

    /// <summary>The sampled direction of a vector action, including standard Move.</summary>
    public Vector2 Vector(string action)
    {
        int slot = CSharpInputActions.NetworkSlot(action);
        if (slot != StandardMoveSlot)
            return _actions.Vector(slot);
        return Move.LengthSquared() > 1f ? Vector2.Normalize(Move) : Move;
    }

    /// <summary>Whether the named action is above half strength this tick.</summary>
    public bool Held(string action) => Value(action) > 0.5f;

    /// <summary>Whether the named action crossed above half strength this tick.</summary>
    public bool Pressed(string action)
    {
        int slot = CSharpInputActions.NetworkSlot(action);
        return ValueAt(_actions, Move, Buttons, slot) > 0.5f &&
            ValueAt(_previousActions, _previousMove, PreviousButtons, slot) <= 0.5f;
    }

    /// <summary>Whether the named action dropped to half strength or below this tick.</summary>
    public bool Released(string action)
    {
        int slot = CSharpInputActions.NetworkSlot(action);
        return ValueAt(_actions, Move, Buttons, slot) <= 0.5f &&
            ValueAt(_previousActions, _previousMove, PreviousButtons, slot) > 0.5f;
    }

    /// <summary>Whether Jump is held this tick (Held(InputButton.Jump)).</summary>
    [EditorBrowsable(EditorBrowsableState.Never)]
    public bool Jump => Held(InputButton.Jump);
    /// <summary>Whether Sprint is held this tick (Held(InputButton.Sprint)).</summary>
    [EditorBrowsable(EditorBrowsableState.Never)]
    public bool Sprint => Held(InputButton.Sprint);
    /// <summary>Whether Crouch is held this tick (Held(InputButton.Crouch)).</summary>
    [EditorBrowsable(EditorBrowsableState.Never)]
    public bool Crouch => Held(InputButton.Crouch);
    /// <summary>Whether Fire is held this tick (Held(InputButton.Fire)).</summary>
    [EditorBrowsable(EditorBrowsableState.Never)]
    public bool Fire => Held(InputButton.Fire);
    /// <summary>Whether Use is held this tick (Held(InputButton.Use)).</summary>
    [EditorBrowsable(EditorBrowsableState.Never)]
    public bool Use => Held(InputButton.Use);

    /// <summary>The rotation of where the player looks (yaw, then pitch; no roll).</summary>
    public Quaternion LookRotation =>
        Quaternion.CreateFromYawPitchRoll(Yaw * (MathF.PI / 180), Pitch * (MathF.PI / 180), 0);

/// <summary>Move turned by the player's yaw into a world direction on the ground (Y is 0), at most 1 long.</summary>
    public Vector3 MoveDirection
    {
        get
        {
            Vector3 direction = Vector3.Transform(
                new Vector3(Move.X, 0, Move.Y),
                Quaternion.CreateFromAxisAngle(Vector3.UnitY, Yaw * (MathF.PI / 180)));
            return direction.LengthSquared() > 1 ? Vector3.Normalize(direction) : direction;
        }
    }
}

// Matches the native NetActions layout. Each axis occupies one signed byte in a 32-bit word.
[System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
internal struct TickActions
{
    private const int FirstAxis = 32;
    private const int FirstVector = 48;
    private const int AxisCount = 16;

    private uint _buttons, _axes0, _axes1, _axes2, _axes3;

    private readonly float Axis(int index)
    {
        uint word = (index / 4) switch
        {
            0 => _axes0,
            1 => _axes1,
            2 => _axes2,
            _ => _axes3
        };
        return MathF.Max(unchecked((sbyte)(word >> (index % 4 * 8))) / 127f, -1f);
    }

    internal readonly float Value(int slot)
    {
        if (slot < 0)
            return 0f;
        if (slot < FirstAxis)
            return (_buttons & (1u << slot)) != 0 ? 1f : 0f;
        return slot < FirstVector ? Axis(slot - FirstAxis) : Vector(slot).Length();
    }

    internal readonly Vector2 Vector(int slot)
    {
        int index = slot - FirstVector;
        if (index < 0 || index >= AxisCount - 1)
            return Vector2.Zero;
        var direction = new Vector2(Axis(index), Axis(index + 1));
        return direction.LengthSquared() > 1f ? Vector2.Normalize(direction) : direction;
    }
}

/// <summary>
/// Public component lookup marker shared by C# Script objects and native
/// session-checked component handles. Gameplay never sees Beef pointers.
/// </summary>
public interface IComponent
{
    /// <summary>The object this component belongs to (every handle and Script carries one).</summary>
    GameObject GameObject { get; }
}

/// <summary>A validated reference to an engine-owned scene entity, not a native pointer.</summary>
public readonly partial record struct GameObject(ulong SceneId, ulong Id)
{
    /// <summary>Whether the object still exists. False once it is destroyed (at once, though its OnDestroy runs at
    /// the end of the frame) or its scene is unloaded.</summary>
    public bool IsValid => Engine.Bridge.IsAlive(this);

    private static bool CheckedActiveState(int state)
    {
        if (state < 0)
            throw new ObjectDisposedException(nameof(GameObject),
                "The native scene GameObject is no longer alive.");
        return state != 0;
    }

    /// <summary>Whether this object is switched on, ignoring parent state.</summary>
    public bool ActiveSelf =>
        CheckedActiveState(CSharpSceneObjects.ActiveSelfState(SceneId, Id));

    /// <summary>Whether this object and every parent in its hierarchy are active.</summary>
    public bool ActiveInHierarchy =>
        CheckedActiveState(CSharpSceneObjects.ActiveHierarchyState(SceneId, Id));

    /// <summary>
    /// Activates/deactivates the native GameObject and its descendant
    /// hierarchy, invoking the usual component and networking callbacks.
    /// </summary>
    public void SetActive(bool active)
    {
        if (!CSharpSceneObjects.SetActive(SceneId, Id, active))
            throw new ObjectDisposedException(nameof(GameObject),
                "The native scene GameObject is no longer alive.");
    }

    /// <summary>The object's position, rotation, scale and parent.</summary>
    public Transform Transform => new(this);
    /// <summary>The scene session containing this object; no native pointer is held.</summary>
    public Scene Scene => new(SceneId);

    private static ObjectDisposedException Stale() =>
        new(nameof(GameObject), "The native scene GameObject is no longer alive.");

    /// <summary>The object's name, as shown in the Hierarchy.</summary>
    public string Name
    {
        get
        {
            Span<byte> buffer = stackalloc byte[256];
            int length = CSharpSceneObjects.CopyName(SceneId, Id, buffer);
            if (length < 0)
                throw Stale();
            if (length > buffer.Length)
            {
                buffer = new byte[length];
                length = Math.Min(length, CSharpSceneObjects.CopyName(SceneId, Id, buffer));
                if (length < 0)
                    throw Stale();
            }
            return global::System.Text.Encoding.UTF8.GetString(buffer[..length]);
        }
    }

    /// <summary>"Name" (#id), or "#id (gone)" once the object has been destroyed. Never lists the properties as a
    /// record's ToString would: those lead back to the object (Entity.GameObject...) without end.</summary>
    public override string ToString()
    {
        if (SceneId == 0 || Id == 0)
            return "no GameObject";
        Span<byte> buffer = stackalloc byte[256];
        int length = CSharpSceneObjects.CopyName(SceneId, Id, buffer);
        if (length < 0)
            return $"#{Id} (gone)";
        string name = global::System.Text.Encoding.UTF8.GetString(buffer[..Math.Min(length, buffer.Length)]);
        return $"\"{name}\" (#{Id})";
    }

    /// <summary>
    /// Renames the object. (GameObject is a value handle, so this is a method:
    /// C# does not allow assigning a property through another property.)
    /// </summary>
    public void SetName(string name)
    {
        ArgumentException.ThrowIfNullOrEmpty(name);
        if (!CSharpSceneObjects.SetName(SceneId, Id, name))
            throw IsValid ? new ArgumentException(
                "Names are at most 256 bytes of single-line text.", nameof(name)) : Stale();
    }

    /// <summary>The object this one is under in the hierarchy, or null at the top.</summary>
    public GameObject? Parent
    {
        get
        {
            ulong parent = CSharpSceneObjects.GetParent(SceneId, Id);
            return parent != 0 ? new GameObject(SceneId, parent) : null;
        }
    }

    /// <summary>
    /// Moves this object under another, or to the top of the scene with
    /// null. Returns false when that would make it its own descendant.
    /// </summary>
    public bool SetParent(GameObject? parent, bool keepWorldPose = true)
    {
        if (parent is { } target && target.SceneId != SceneId)
            return false;
        return CSharpSceneObjects.SetParent(SceneId, Id, parent?.Id ?? 0, keepWorldPose);
    }

    /// <summary>How many objects are directly under this one.</summary>
    public int ChildCount
    {
        get
        {
            int count = CSharpSceneObjects.GetChildCount(SceneId, Id);
            return count >= 0 ? count : throw Stale();
        }
    }

    /// <summary>The child at an index, in Hierarchy order; null when out of range.</summary>
    public GameObject? GetChild(int index)
    {
        ulong child = CSharpSceneObjects.GetChild(SceneId, Id, index);
        return child != 0 ? new GameObject(SceneId, child) : null;
    }

    /// <summary>The first direct child with that name, or null.</summary>
    public GameObject? FindChild(string name)
    {
        ArgumentNullException.ThrowIfNull(name);
        for (int i = 0; GetChild(i) is { } child; i++)
            if (child.Name == name)
                return child;
        return null;
    }

    /// <summary>Whether the object has the tag.</summary>
    public bool HasTag(string tag) => CSharpSceneObjects.HasTag(SceneId, Id, tag);
    /// <summary>Adds a tag to the object. False if it already had it.</summary>
    public bool AddTag(string tag) => CSharpSceneObjects.AddTag(SceneId, Id, tag);
    /// <summary>Removes a tag from the object. False if it did not have it.</summary>
    public bool RemoveTag(string tag) => CSharpSceneObjects.RemoveTag(SceneId, Id, tag);

    /// <summary>The physics layer, 0 to 31 (named in Project Settings).</summary>
    public int Layer
    {
        get
        {
            int layer = CSharpSceneObjects.GetLayer(SceneId, Id);
            return layer >= 0 ? layer : throw Stale();
        }
    }

    /// <summary>Moves the object to another physics layer, 0 to 31.</summary>
    public void SetLayer(int layer)
    {
        if (!CSharpSceneObjects.SetLayer(SceneId, Id, layer))
            throw IsValid ? new ArgumentOutOfRangeException(nameof(layer)) : Stale();
    }

    /// <summary>Whether the object has a Network Identity (is replicated).</summary>
    public bool IsNetworked => CSharpSceneObjects.HasNetworkIdentity(SceneId, Id);

    /// <summary>
    /// The client that owns this networked object; 0 is the server (and
    /// every object without a Network Identity).
    /// </summary>
    public int OwnerClientId
    {
        get
        {
            int owner = CSharpSceneObjects.OwnerClientId(SceneId, Id);
            return owner >= 0 ? owner : throw Stale();
        }
    }
    /// <summary>
    /// Resolve a C# behaviour or a supported native/ECS-backed component
    /// through one API. Native value handles remain lightweight and validate
    /// the owning scene on use; no native object or Jolt pointer crosses.
    /// 
    /// When missing, C# script/Transform lookups return null, while native
    /// struct handles return default (IsValid == false). Prefer
    /// TryGetComponent if absence is possible.
    /// </summary>
    public T? GetComponent<T>() where T : IComponent =>
        TryGetComponent<T>(out var found) ? found : default;

    /// <summary>
    /// Resolve a component with a consistent missing-component result for
    /// both managed classes and native value handles. This avoids relying on
    /// null checks for value-type Rigidbody, SoftBody, Joint, etc.
    /// </summary>
    public bool TryGetComponent<T>(out T component) where T : IComponent
    {
        Type requested = typeof(T);
        if (ComponentLookup<T>.IsScript)
        {
            if (Engine.Bridge.GetManagedComponent(this, requested) is T script)
            {
                component = script;
                return true;
            }
        }
        else if (requested == typeof(Transform))
        {
            if (IsValid)
            {
                component = (T)(object)Transform;
                return true;
            }
        }
        else if (requested == typeof(Rigidbody))
        {
            if (GetRigidbody() is { } rigidbody)
            {
                component = (T)(object)rigidbody;
                return true;
            }
        }
        else if (requested == typeof(SoftBody))
        {
            if (GetSoftBody() is { } body)
            {
                component = (T)(object)body;
                return true;
            }
        }
        else if (requested == typeof(CharacterController))
        {
            if (GetCharacterController() is { } controller)
            {
                component = (T)(object)controller;
                return true;
            }
        }
        else if (requested == typeof(Joint))
        {
            if (GetJoint() is { } joint)
            {
                component = (T)(object)joint;
                return true;
            }
        }
        else if (requested == typeof(VoxelObject) || requested == typeof(CharacterMotor) || requested == typeof(VoxelTerrain))
        {
            object handle = requested == typeof(VoxelObject) ? new VoxelObject(this)
                : requested == typeof(CharacterMotor) ? new CharacterMotor(this) : new VoxelTerrain(this);
            bool valid = handle switch
            {
                VoxelObject voxels => voxels.IsValid,
                CharacterMotor motor => motor.IsValid,
                _ => VoxelTerrain.Find(new Scene(SceneId)) is { } terrain && terrain.GameObject == this,
            };
            if (valid)
            {
                component = (T)handle;
                return true;
            }
        }
        else if (requested == typeof(UIDocument))
        {
            var document = new UIDocument(this);
            if (document.IsValid)
            {
                component = (T)(object)document;
                return true;
            }
        }
        else if (requested == typeof(Animator))
        {
            if (GetAnimator() is { } animator)
            {
                component = (T)(object)animator;
                return true;
            }
        }
        else if (requested == typeof(ColliderHandle))
        {
            // One collider for GetComponent; indexed GetCollider(index) is
            // still available when multiple shapes share a GameObject.
            if (GetCollider() is { } collider)
            {
                component = (T)(object)collider;
                return true;
            }
        }
        else if (NativeComponentTypes.TryGet(requested, out string native, out var make))
        {
            if (CSharpNativeComponents.Has(SceneId, Id, native))
            {
                component = ComponentLookup<T>.Make(this, make);
                return true;
            }
        }
        else
        {
            throw new NotSupportedException(
                $"Component lookup has no native handle mapping for {requested.FullName}.");
        }
        component = default!;
        return false;
    }

    /// <summary>
    /// Attach a new trusted C# behaviour through Tallow's native scene and
    /// return precisely that new instance, even if siblings share its type.
    /// The Scene manages Awake/OnEnable/Start and eventual destruction.
    /// A built-in component (Light, MeshRenderer, Rigidbody...) is added
    /// with its default values, or the one already there is returned; a Box
    /// Collider starts fitted to the meshes the object draws.
    /// </summary>
    public T AddComponent<T>() where T : IComponent => (T)AddComponent(typeof(T));

    /// <summary>
    /// <see cref="AddComponent{T}"/> for a type known only at run time (a Script class or a built-in component
    /// handle). Needs no generic code made at run time, so it also works in a NativeAOT export.
    /// </summary>
    public IComponent AddComponent(Type type)
    {
        ArgumentNullException.ThrowIfNull(type);
        if (!typeof(IComponent).IsAssignableFrom(type))
            throw new ArgumentException($"{type.FullName} is not a component.", nameof(type));
        if (!typeof(Script).IsAssignableFrom(type))
        {
            if (!NativeComponentTypes.TryGet(type, out string native, out var make))
                throw new NotSupportedException($"{type.FullName} cannot be added from C#.");
            if (!CSharpNativeComponents.Add(SceneId, Id, native))
                throw new InvalidOperationException($"Tallow could not add {native} to {this}.");
            return make(this);
        }
        if (type.IsAbstract || type.ContainsGenericParameters ||
            type.FullName is not string fullName)
            throw new ArgumentException("C# components must be concrete, non-generic Script types.");

        int instance = CSharpComponents.Add(SceneId, Id, fullName);
        if (instance <= 0)
            throw new InvalidOperationException(
                $"Tallow could not add {fullName} to the native scene object.");
        return Engine.Bridge.GetManagedInstance(this, instance) is { } added && type.IsInstanceOfType(added) ? (IComponent)added :
            throw new InvalidOperationException(
                $"Tallow failed to resolve newly attached C# component {fullName}.");
    }

    /// <summary>Destroys the object, its components and its children. It is invalid at once; OnDisable and
    /// OnDestroy run at the end of the frame, and it gets no more updates in this one.</summary>
    public void Destroy() => Engine.Bridge.Destroy(this);

    /// <summary>Number of native class colliders attached to this object.</summary>
    public int ColliderCount => Physics.GetColliderCount(SceneId, Id);

    /// <summary>
    /// Read a collider by attachment order, including stacked colliders
    /// of the same type. Returns null for invalid indices.
    /// </summary>
    /// <summary>This object's Animator, or null.</summary>
    public Animator? GetAnimator()
    {
        var animator = new Animator(this);
        return animator.IsValid ? animator : null;
    }

    /// <summary>The component on this object or the nearest one below it (depth first), or null/default.</summary>
    public T? GetComponentInChildren<T>() where T : IComponent
    {
        if (TryGetComponent(out T found))
            return found;
        for (int i = 0; i < ChildCount; i++)
        {
            if (GetChild(i) is { } child && child.GetComponentInChildren<T>() is { } inChild &&
                !EqualityComparer<T>.Default.Equals(inChild, default!))
                return inChild;
        }
        return default;
    }

    /// <summary>
    /// Every component of type T on this object, in the order they were added: all its scripts of that type (or
    /// deriving from it), or the one built-in component. Empty when there is none.
    /// </summary>
    public T[] GetComponents<T>() where T : IComponent
    {
        var found = new List<T>();
        GetComponents(found);
        return found.ToArray();
    }

    /// <summary>Adds every component of type T on this object to results (no array made).</summary>
    public void GetComponents<T>(List<T> results) where T : IComponent
    {
        if (ComponentLookup<T>.IsScript)
        {
            var scripts = new List<Script>();
            Engine.Bridge.GetManagedComponents(this, typeof(T), scripts);
            foreach (Script script in scripts)
                if (script is T typed)
                    results.Add(typed);
        }
        else if (TryGetComponent(out T one))
            results.Add(one);
    }

    /// <summary>The component on this object or the nearest parent that has one, or null/default.</summary>
    public T? GetComponentInParent<T>() where T : IComponent
    {
        for (GameObject? at = this; at is { } current; at = current.Parent)
            if (current.TryGetComponent(out T found))
                return found;
        return default;
    }

    /// <summary>Every component of type T on this object and all below it (depth first).</summary>
    public T[] GetComponentsInChildren<T>() where T : IComponent
    {
        var found = new List<T>();
        AddComponentsInChildren(found);
        return found.ToArray();
    }

    private void AddComponentsInChildren<T>(List<T> results) where T : IComponent
    {
        GetComponents(results);
        for (int i = 0; i < ChildCount; i++)
            GetChild(i)?.AddComponentsInChildren(results);
    }

    /// <summary>
    /// Takes the first component of type T off this object. A script (OnDisable and OnDestroy run) or a component
    /// such as a Light or MeshRenderer goes at the end of the frame, as Destroy does; physics and other data
    /// components (Rigidbody, colliders) go at once. False when there is none. The Transform cannot be removed.
    /// </summary>
    public bool RemoveComponent<T>() where T : IComponent
    {
        if (ComponentLookup<T>.IsScript)
            return GetComponent<T>() is Script script && RemoveComponent(script);
        if (typeof(T) == typeof(Transform))
            throw new InvalidOperationException("An object's Transform cannot be removed.");
        if (!NativeComponentTypes.TryGet(typeof(T), out string native, out _))
            throw new NotSupportedException($"{typeof(T).FullName} cannot be removed from C#.");
        return CSharpNativeComponents.Remove(SceneId, Id, native);
    }

    /// <summary>Takes this script off this object at the end of the frame (OnDisable and OnDestroy run then).</summary>
    public bool RemoveComponent(Script script)
    {
        ArgumentNullException.ThrowIfNull(script);
        return script.GameObject == this && script.NativeInstanceId > 0 &&
            CSharpSceneObjects.RemoveScript(SceneId, Id, script.NativeInstanceId);
    }

    /// <summary>
    /// A transient object is not saved with the scene or shared by a
    /// network session (fired balls, effects).
    /// </summary>
    public bool Transient
    {
        get => CSharpSceneObjects.GetTransient(SceneId, Id);
        set => CSharpSceneObjects.SetTransient(SceneId, Id, value);
    }

    /// <summary>The object's collider at that index (an object can have several), or null when there is none.</summary>
    public ColliderHandle? GetCollider(int index = 0) =>
        Physics.GetColliderKind(SceneId, Id, index) >= 0 ?
            new ColliderHandle(this, index) : null;

    /// <summary>Retrieve an existing ECS-backed native Joint handle.</summary>
    public Joint? GetJoint() =>
        Physics.HasJoint(SceneId, Id) ? new Joint(this) : null;

    /// <summary>Retrieve the ECS-backed native Jolt character controller.</summary>
    public CharacterController? GetCharacterController() =>
        Physics.HasCharacterController(SceneId, Id) ? new CharacterController(this) : null;

    /// <summary>Retrieve the existing native ECS-backed Rigidbody handle.</summary>
    public Rigidbody? GetRigidbody() =>
        Physics.HasRigidbody(SceneId, Id) ? new Rigidbody(this) : null;

    /// <summary>Retrieve the existing native Jolt soft-body component.</summary>
    public SoftBody? GetSoftBody() =>
        Physics.HasSoftBody(SceneId, Id) ? new SoftBody(this) : null;
}

/// <summary>
/// Point and distance from a single native Jolt cast. A richer hit record
/// (surface normal and hit GameObject) is planned once struct ABI generation
/// is available; those fields are intentionally not fabricated here.
/// </summary>
public readonly record struct PhysicsContact(Vector3 Point, float Distance);

/// <summary>
/// A full physics hit: where, the surface's normal there, how far along the query, the object and body, and for
/// overlaps how deep. HitObject is null for a body without a live GameObject; Normal is null only when the surface
/// had none to give (a degenerate triangle).
/// </summary>
public readonly record struct PhysicsHit(
    Vector3 Point, Vector3? Normal, float Distance,
    GameObject? HitObject, float PenetrationDepth, uint BodyId)
{
    /// <summary>Which part of a Compound Collider was hit (its boxes, then cylinders, then hulls, in the order added);
    /// -1 for other shapes.</summary>
    public int Part { get; init; } = -1;

    /// <summary>Which triangle of a Mesh Collider's mesh was hit (its first index is 3 times this); -1 for other
    /// shapes.</summary>
    public int Triangle { get; init; } = -1;

    /// <summary>What the hit object is made of: the Surface its collider names ("Metal", "Wood"), or "" when it names
    /// none. For footsteps, bullet holes and impact sounds.</summary>
    public string Surface => HitObject is GameObject obj ?
        ActionText.Read(buffer => CSharpPhysicsQueries.Surface(obj.SceneId, obj.Id, buffer)) ?? "" : "";

    internal static PhysicsHit? FromNative(ulong session, PhysicsQueryHit hit)
    {
        if ((hit.Flags & 1) == 0)
            return null;
        Vector3? normal = (hit.Flags & 2) != 0 ?
            new Vector3(hit.NormalX, hit.NormalY, hit.NormalZ) : null;
        GameObject? obj = (hit.Flags & 4) != 0 && hit.EntityId != 0 ?
            new GameObject(session, hit.EntityId) : null;
        return new PhysicsHit(new Vector3(hit.PointX, hit.PointY, hit.PointZ),
            normal, hit.Distance, obj, hit.PenetrationDepth, hit.BodyId) { Part = hit.Part, Triangle = hit.Triangle };
    }
}

/// <summary>
/// Generation-aware Flecs entity reference. Unlike GameObject, bare ECS
/// entities do not require a scene GameObject or Transform.
/// </summary>
public readonly partial record struct EcsEntity(ulong SessionId, ulong Id)
{
    /// <summary>Whether the entity still exists in its scene's ECS world.</summary>
    public bool IsAlive => Id != 0 && Ecs.IsAlive(SessionId, Id);

    /// <summary>
    /// Delete only an unlinked local Flecs entity. Scene-backed GameObjects
    /// and replicated entities are protected by the native engine. This
    /// returns false if the scene has ended or the entity was already deleted.
    /// </summary>
    public bool DestroyLocal() => Id != 0 && Ecs.DeleteLocalEntity(SessionId, Id);

    /// <summary>
    /// Opaque Flecs component write. Schema IDs
    /// and exact binary layouts must match a preceding successful scene
    /// registration. For gameplay use prefer generated typed data adapters
    /// once those are available. Never supply managed object references.
    /// </summary>
    public bool SetLocalData(ulong schemaId, Span<byte> bytes) =>
        Id != 0 && Ecs.SetLocalData(SessionId, Id, schemaId, bytes);

    /// <summary>
    /// Read an existing local-only opaque data component into the caller's
    /// exact-sized buffer. Returns false for a missing component, stale
    /// entity, invalid layout or networked scene.
    /// </summary>
    public bool TryCopyLocalData(ulong schemaId, Span<byte> destination) =>
        Id != 0 && Ecs.CopyLocalData(SessionId, Id, schemaId, destination);

    /// <summary>Whether the entity has the local-only data component with that schema ID.</summary>
    public bool HasLocalData(ulong schemaId) =>
        Id != 0 && Ecs.HasLocalData(SessionId, Id, schemaId);
}

/// <summary>
/// A reference to the active scene session. Its ID is checked by Beef for
/// every operation, so stale handles cannot access a subsequently opened scene.
/// </summary>
public readonly partial record struct Scene(ulong SessionId)
{
    /// <summary>
    /// Wrap a Flecs entity ID; it is not the same as GameObject.Id.
    /// </summary>
    public EcsEntity GetEcsEntity(ulong flecsEntityId) => new(SessionId, flecsEntityId);

    /// <summary>
    /// Create a bare Flecs entity (no GameObject). On a server, one given <c>[Component]</c> data with
    /// <c>[Sync]</c> fields is sent to every client, which gets an entity of its own with the same data and
    /// keeps it up to date; deleting it on the server deletes it there. A client's own stay on that client.
    /// </summary>
    public EcsEntity CreateLocalEcsEntity()
    {
        ulong id = Ecs.CreateLocalEntity(SessionId);
        return id != 0 ? new(SessionId, id) :
            throw new InvalidOperationException(
                "Cannot create an ECS entity outside a playing scene.");
    }

    /// <summary>
    /// Bulk-create bare local-only ECS entities. Returned IDs are Flecs
    /// entities, not GameObject IDs; wrap them using GetEcsEntity when needed.
    /// The output buffer must be no larger than 65536 items.
    /// </summary>
    public int CreateLocalEcsEntities(Span<ulong> entityIds) =>
        Ecs.CreateLocalEntities(SessionId, entityIds);

    /// <summary>
    /// Registration of opaque packed Flecs data (EcsEntity.Set does this for you).
    /// A stable schema ID and matching field layout are required; native
    /// code validates length, size, alignment, entity ownership and session.
    /// True means the registration was accepted (including a compatible previous registration).
    /// </summary>
    public bool RegisterLocalEcsData(ulong schemaId, int size, int alignment) =>
        Ecs.RegisterLocalData(SessionId, schemaId, size, alignment) != 0;

    /// <summary>Count Flecs entities with this registered schema.</summary>
    public int CountLocalEcsData(ulong schemaId) =>
        Ecs.CountLocalData(SessionId, schemaId);

    /// <summary>
    /// Copy a page of packed native ECS data in one call. Bytes hold whole,
    /// sequential records of the registered component's size. Query ordering
    /// can change following ECS structural modifications.
    /// </summary>
    public int CopyLocalEcsDataPage(ulong schemaId, int offset,
        Span<ulong> entityIds, Span<byte> bytes) =>
        Ecs.CopyLocalDataPage(SessionId, schemaId, offset, entityIds, bytes);

    /// <summary>Count enabled native Flecs Rigidbody data components.</summary>
    public int RigidbodyEntityCount => Ecs.CountRigidbodies(SessionId);

    /// <summary>
    /// Copy one page of native Rigidbody masses in a single generated ABI
    /// call. IDs are Flecs entities, not GameObjects. Copy capacity is the
    /// shorter span; keep ECS structural membership stable between pages.
    /// </summary>
    public int CopyRigidbodyMasses(int offset, Span<ulong> entityIds,
        Span<float> masses) =>
        Ecs.CopyRigidbodyMasses(SessionId, offset, entityIds, masses);

    /// <summary>
    /// Full native Jolt ray hit: point, surface normal, distance, object, body, compound part and mesh triangle.
    /// </summary>
    public PhysicsHit? RaycastHit(Vector3 origin, Vector3 direction,
        float maxDistance, uint layerMask = uint.MaxValue) =>
        PhysicsHit.FromNative(SessionId,
            Physics.RaycastDetails(SessionId, origin, direction, maxDistance, layerMask));

    /// <summary>
    /// Full swept-sphere Jolt hit including normal, body ID and penetration.
    /// </summary>
    public PhysicsHit? SphereCastHit(Vector3 origin, float radius,
        Vector3 direction, float maxDistance, uint layerMask = uint.MaxValue) =>
        PhysicsHit.FromNative(SessionId,
            Physics.SphereCastDetails(SessionId, origin, radius,
                direction, maxDistance, layerMask));

    /// <summary>A sphere sweep that leaves out one body (<see cref="Rigidbody.BodyId"/>, e.g. a character's own).</summary>
    public PhysicsHit? SphereCastHit(Vector3 origin, float radius, Vector3 direction, float maxDistance,
        uint layerMask, uint ignoreBody) =>
        PhysicsHit.FromNative(SessionId,
            Physics.SphereCastIgnoring(SessionId, origin, radius, direction, maxDistance, layerMask, ignoreBody));

    /// <summary>
    /// A capsule sweep. <paramref name="point1"/> and <paramref name="point2"/> are the centres of its end
    /// half-spheres, not its outer tips.
    /// </summary>
    public PhysicsHit? CapsuleCastHit(Vector3 point1, Vector3 point2, float radius, Vector3 direction,
        float maxDistance, uint layerMask = uint.MaxValue, uint ignoreBody = uint.MaxValue) =>
        PhysicsHit.FromNative(SessionId,
            Physics.CapsuleCastDetails(SessionId, point1, point2, radius, direction, maxDistance, layerMask, ignoreBody));

    /// <summary>A box sweep. <paramref name="size"/> is its full width, height and depth.</summary>
    public PhysicsHit? BoxCastHit(Vector3 center, Vector3 size, Quaternion orientation, Vector3 direction,
        float maxDistance, uint layerMask = uint.MaxValue, uint ignoreBody = uint.MaxValue) =>
        PhysicsHit.FromNative(SessionId,
            Physics.BoxCastDetails(SessionId, center, size, orientation, direction, maxDistance, layerMask, ignoreBody));

    /// <summary>Whether anything is inside the sphere (cheaper than listing what).</summary>
    public bool CheckSphere(Vector3 center, float radius, uint layerMask = uint.MaxValue, uint ignoreBody = uint.MaxValue) =>
        Physics.CheckShape(SessionId, 0, center, default, radius, default, Quaternion.Identity, layerMask, ignoreBody);

    /// <summary>Whether anything is inside the capsule (its end half-spheres centred on the two points).</summary>
    public bool CheckCapsule(Vector3 point1, Vector3 point2, float radius, uint layerMask = uint.MaxValue,
        uint ignoreBody = uint.MaxValue) =>
        Physics.CheckShape(SessionId, 1, point1, point2, radius, default, Quaternion.Identity, layerMask, ignoreBody);

    /// <summary>Whether anything is inside the box (full size, turned by the orientation).</summary>
    public bool CheckBox(Vector3 center, Vector3 size, Quaternion orientation, uint layerMask = uint.MaxValue,
        uint ignoreBody = uint.MaxValue) =>
        Physics.CheckShape(SessionId, 2, center, default, 0, size, orientation, layerMask, ignoreBody);

    /// <summary>The objects touching the sphere, each once.</summary>
    public GameObject[] OverlapSphere(Vector3 center, float radius, uint layerMask = uint.MaxValue,
        uint ignoreBody = uint.MaxValue) => Overlap(0, center, default, radius, default, Quaternion.Identity, layerMask, ignoreBody);

    /// <summary>The objects touching the capsule, each once.</summary>
    public GameObject[] OverlapCapsule(Vector3 point1, Vector3 point2, float radius, uint layerMask = uint.MaxValue,
        uint ignoreBody = uint.MaxValue) => Overlap(1, point1, point2, radius, default, Quaternion.Identity, layerMask, ignoreBody);

    /// <summary>The objects touching the box, each once.</summary>
    public GameObject[] OverlapBox(Vector3 center, Vector3 size, Quaternion orientation, uint layerMask = uint.MaxValue,
        uint ignoreBody = uint.MaxValue) => Overlap(2, center, default, 0, size, orientation, layerMask, ignoreBody);

    private GameObject[] Overlap(int shape, Vector3 point1, Vector3 point2, float radius, Vector3 size,
        Quaternion orientation, uint layerMask, uint ignoreBody)
    {
        Span<ulong> ids = stackalloc ulong[64];
        int count = Physics.OverlapShape(SessionId, shape, point1, point2, radius, size, orientation, layerMask, ignoreBody, ids);
        if (count > ids.Length)
        {
            ids = new ulong[count];
            count = Math.Min(count, Physics.OverlapShape(SessionId, shape, point1, point2, radius, size, orientation,
                layerMask, ignoreBody, ids));
        }
        var objects = new GameObject[count];
        for (int i = 0; i < count; i++)
            objects[i] = new GameObject(SessionId, ids[i]);
        return objects;
    }

    /// <summary>Closest Jolt ray contact, or null when nothing was hit.</summary>
    public PhysicsContact? Raycast(Vector3 origin, Vector3 direction,
        float maxDistance, uint layerMask = uint.MaxValue)
    {
        Vector4 result = Physics.RaycastContact(SessionId, origin,
            direction, maxDistance, layerMask);
        return result.W < 0 ? null :
            new PhysicsContact(new Vector3(result.X, result.Y, result.Z), result.W);
    }

    /// <summary>Native Jolt swept sphere contact, including initial overlaps.</summary>
    public PhysicsContact? SphereCast(Vector3 origin, float radius,
        Vector3 direction, float maxDistance, uint layerMask = uint.MaxValue)
    {
        Vector4 result = Physics.SphereCastContact(SessionId, origin,
            radius, direction, maxDistance, layerMask);
        return result.W < 0 ? null :
            new PhysicsContact(new Vector3(result.X, result.Y, result.Z), result.W);
    }

    /// <summary>Distance to the nearest Jolt hit, or -1 if no hit.</summary>
    public float RaycastDistance(Vector3 origin, Vector3 direction,
        float maxDistance, uint layerMask = uint.MaxValue) =>
        Physics.RaycastDistance(SessionId, origin, direction, maxDistance, layerMask);

    /// <summary>Makes an empty object (a Transform only) at the origin of this scene.</summary>
    public GameObject CreateGameObject(string name)
    {
        ArgumentNullException.ThrowIfNull(name);
        ulong id = Engine.Bridge.CreateSceneObject(SessionId, name);
        return id != 0 ? new GameObject(SessionId, id) :
            throw new InvalidOperationException(
                "The scene is no longer active or the native object could not be created.");
    }

    /// <summary>Find the first object with this name (linear scene search).</summary>
    public GameObject? Find(string name)
    {
        ArgumentNullException.ThrowIfNull(name);
        ulong id = Engine.Bridge.FindSceneObject(SessionId, name);
        return id == 0 ? null : new GameObject(SessionId, id);
    }

    /// <summary>
    /// Instantiate a prefab with the native network ownership rules. A
    /// replicated prefab can return null on clients until the server spawns it.
    /// </summary>
    public GameObject? InstantiatePrefab(string path)
    {
        ArgumentNullException.ThrowIfNull(path);
        ulong id = Engine.Bridge.InstantiatePrefab(SessionId, path);
        return id == 0 ? null : new GameObject(SessionId, id);
    }

    /// <summary>Instantiates a prefab at a world position and rotation.</summary>
    public GameObject? InstantiatePrefab(string path, Vector3 position, Quaternion rotation)
    {
        ArgumentNullException.ThrowIfNull(path);
        ulong id = CSharpSceneObjects.InstantiatePrefabAt(SessionId, path, position, rotation);
        return id == 0 ? null : new GameObject(SessionId, id);
    }

    /// <summary>The first active object with that tag, or null.</summary>
    public GameObject? FindWithTag(string tag)
    {
        ArgumentNullException.ThrowIfNull(tag);
        ulong id = CSharpSceneObjects.FindWithTag(SessionId, tag);
        return id == 0 ? null : new GameObject(SessionId, id);
    }

    /// <summary>Every object with that tag, active or not.</summary>
    public GameObject[] FindAllWithTag(string tag)
    {
        ArgumentNullException.ThrowIfNull(tag);
        Span<ulong> ids = stackalloc ulong[64];
        int count = CSharpSceneObjects.FindAllWithTag(SessionId, tag, ids);
        if (count > ids.Length)
        {
            ids = new ulong[count];
            count = Math.Min(count, CSharpSceneObjects.FindAllWithTag(SessionId, tag, ids));
        }
        var found = new GameObject[Math.Max(count, 0)];
        for (int i = 0; i < found.Length; i++)
            found[i] = new GameObject(SessionId, ids[i]);
        return found;
    }

    /// <summary>
    /// The first component of this type in the scene, or default. It looks through every object, so keep
    /// what it finds rather than calling it every tick. C# scripts are matched by their full managed type
    /// name ("Task_Master.Ball"); built-in components by their native name ("Tallow.Light").
    /// </summary>
    public T? FindComponent<T>() where T : IComponent
    {
        string? name = ComponentLookupName(typeof(T));
        if (name is null)
            return default;
        ulong id = CSharpSceneObjects.FindWithComponent(SessionId, name);
        return id == 0 ? default : new GameObject(SessionId, id).GetComponent<T>();
    }

    /// <summary>
    /// Every object with a component of this type, active or not. It looks through every object, so keep what it
    /// gives you rather than calling it every tick. C# scripts are matched by their full managed type name
    /// ("Task_Master.Ball"); built-in components by their native name ("Tallow.Light").
    /// </summary>
    public GameObject[] FindComponents<T>() where T : IComponent
    {
        string? name = ComponentLookupName(typeof(T));
        if (name is null)
            return [];
        Span<ulong> ids = stackalloc ulong[64];
        int count = CSharpSceneObjects.FindAllWithComponent(SessionId, name, ids);
        if (count > ids.Length)
        {
            ids = new ulong[count];
            count = Math.Min(count, CSharpSceneObjects.FindAllWithComponent(SessionId, name, ids));
        }
        var found = new GameObject[Math.Max(count, 0)];
        for (int i = 0; i < found.Length; i++)
            found[i] = new GameObject(SessionId, ids[i]);
        return found;
    }

    private static string? ComponentLookupName(Type type)
    {
        if (NativeComponentTypes.TryGet(type, out string native, out _))
            return native;
        return typeof(Script).IsAssignableFrom(type) ? type.FullName : null;
    }

    /// <summary>Whether a network session (hosting or joined) is running.</summary>
    public bool IsNetworked => CSharpSceneObjects.NetworkRole(SessionId) != 0;
    /// <summary>True on the server or host, and in a game with no network session.</summary>
    public bool IsServer => CSharpSceneObjects.NetworkRole(SessionId) != 2;

    /// <summary>True while ticks are being run again after a correction from the server: an <c>Update</c> can run
    /// more than once for one tick on the player's machine, so do one-off things (sounds, spawning) inside
    /// <c>if (Scene.IsServer)</c> or <c>if (!Scene.IsReplaying)</c>.</summary>
    public bool IsReplaying => CSharpSceneObjects.NetworkReplaying(SessionId);
    /// <summary>True on a machine that joined someone else's session.</summary>
    public bool IsClient => CSharpSceneObjects.NetworkRole(SessionId) == 2;
    /// <summary>This machine's client id in the session; 0 on the server or offline.</summary>
    public int LocalClientId => CSharpSceneObjects.LocalClientId(SessionId);
}

/// <summary>Native prefab instantiation; networking authority remains in Beef.</summary>
public static class Prefab
{
    /// <summary>Makes a copy of the prefab at path (relative to the project's src folder) in the scene, where the
    /// prefab placed it. Null if the prefab cannot be loaded.</summary>
    public static GameObject? Instantiate(Scene scene, string path) =>
        scene.InstantiatePrefab(path);

    /// <summary>Makes a copy of the prefab at path (relative to the project's src folder) in the scene, at the
    /// given position and rotation. Null if the prefab cannot be loaded.</summary>
    public static GameObject? Instantiate(Scene scene, string path,
        Vector3 position, Quaternion rotation) =>
        scene.InstantiatePrefab(path, position, rotation);
}

/// <summary>
/// The native Transform channels. These are passed by value through the trusted
/// host; gameplay scripts should use Transform properties instead.
/// </summary>
public enum TransformChannel
{
    LocalPosition = 1,
    Rotation = 2,
    LocalRotation = 3,
    LocalScale = 4,
    WorldScale = 5,
    EulerAngles = 6,
    LocalEulerAngles = 7,
    Forward = 8,
    Right = 9,
    Up = 10,
    LookAt = 11,
    TransformPoint = 12,
    InverseTransformPoint = 13,
    /// <summary>Write only: rotate in local space by X/Y/Z degrees (one call instead of a read and a write).</summary>
    Rotate = 14
}

/// <summary>
/// The same world/local position, rotation, scale and directional properties as
/// Beef's Transform. All hierarchy math is performed by the native engine.
/// </summary>
public sealed partial class Transform(GameObject gameObject) : IComponent
{
    /// <summary>The object this transform belongs to.</summary>
    public GameObject GameObject => gameObject;

    /// <summary>The parent's transform, or null at the top of the scene.</summary>
    public Transform? Parent => gameObject.Parent?.Transform;

    /// <summary>Makes this transform a child of parent (null: no parent). With keepWorldPose the object stays where
    /// it is in the world; without it its local position, rotation and scale are kept. False if that would make a
    /// loop.</summary>
    public bool SetParent(Transform? parent, bool keepWorldPose = true) =>
        gameObject.SetParent(parent?.GameObject, keepWorldPose);

    /// <summary>How many children this transform has.</summary>
    public int ChildCount => gameObject.ChildCount;

    /// <summary>The child at index (0 to ChildCount - 1), or null.</summary>
    public Transform? GetChild(int index) => gameObject.GetChild(index)?.Transform;

    private Vector4 Read(TransformChannel channel) =>
        Engine.Bridge.GetTransform(gameObject, channel);

    private void Write(TransformChannel channel, Vector4 value) =>
        Engine.Bridge.SetTransform(gameObject, channel, value);

    private Vector3 ReadVector(TransformChannel channel)
    {
        Vector4 value = Read(channel);
        return new Vector3(value.X, value.Y, value.Z);
    }

    private void WriteVector(TransformChannel channel, Vector3 value) =>
        Write(channel, new Vector4(value, 0));

    private Quaternion ReadQuaternion(TransformChannel channel)
    {
        Vector4 value = Read(channel);
        return new Quaternion(value.X, value.Y, value.Z, value.W);
    }

    private void WriteQuaternion(TransformChannel channel, Quaternion value) =>
        Write(channel, new Vector4(value.X, value.Y, value.Z, value.W));

/// <summary>Where the object is in the world.</summary>
    public Vector3 Position
    {
        get => Engine.Bridge.GetPosition(gameObject);
        set => Engine.Bridge.SetPosition(gameObject, value);
    }

/// <summary>Where the object is relative to its parent (the world's when it has none).</summary>
    public Vector3 LocalPosition
    {
        get => ReadVector(TransformChannel.LocalPosition);
        set => WriteVector(TransformChannel.LocalPosition, value);
    }

/// <summary>The object's rotation in the world.</summary>
    public Quaternion Rotation
    {
        get => ReadQuaternion(TransformChannel.Rotation);
        set => WriteQuaternion(TransformChannel.Rotation, value);
    }

/// <summary>The object's rotation relative to its parent.</summary>
    public Quaternion LocalRotation
    {
        get => ReadQuaternion(TransformChannel.LocalRotation);
        set => WriteQuaternion(TransformChannel.LocalRotation, value);
    }

/// <summary>The object's own scale, relative to its parent.</summary>
    public Vector3 LocalScale
    {
        get => ReadVector(TransformChannel.LocalScale);
        set => WriteVector(TransformChannel.LocalScale, value);
    }

    /// <summary>The object's scale in the world, its parents' scale included.</summary>
    public Vector3 WorldScale => ReadVector(TransformChannel.WorldScale);

/// <summary>The world rotation as angles in degrees (x pitch, y yaw, z roll).</summary>
    public Vector3 EulerAngles
    {
        get => ReadVector(TransformChannel.EulerAngles);
        set => WriteVector(TransformChannel.EulerAngles, value);
    }

/// <summary>The rotation relative to the parent as angles in degrees.</summary>
    public Vector3 LocalEulerAngles
    {
        get => ReadVector(TransformChannel.LocalEulerAngles);
        set => WriteVector(TransformChannel.LocalEulerAngles, value);
    }

    /// <summary>The object's forward direction (local +Z) in the world.</summary>
    public Vector3 Forward => ReadVector(TransformChannel.Forward);
    /// <summary>The object's right direction (local +X) in the world.</summary>
    public Vector3 Right => ReadVector(TransformChannel.Right);
    /// <summary>The object's up direction (local +Y) in the world.</summary>
    public Vector3 Up => ReadVector(TransformChannel.Up);

    /// <summary>Sets the world position and rotation together.</summary>
    public void SetPositionAndRotation(Vector3 position, Quaternion rotation)
    {
        Position = position;
        Rotation = rotation;
    }

    /// <summary>Moves the object by delta, in world space.</summary>
    public void Translate(Vector3 delta) => Position += delta;

    /// <summary>Rotate in local space, with X/Y/Z angles in degrees.</summary>
    public void Rotate(Vector3 eulerDegrees) => WriteVector(TransformChannel.Rotate, eulerDegrees);

    /// <summary>Face a world-space point using Tallow's native LookAt.</summary>
    public void LookAt(Vector3 target) => WriteVector(TransformChannel.LookAt, target);

    /// <summary>Convert a point in local space to world space (including parents and scale).</summary>
    public Vector3 TransformPoint(Vector3 localPoint) =>
        Engine.Bridge.TransformPoint(gameObject, localPoint, inverse: false);

    /// <summary>Convert a world-space point back into this object's local space.</summary>
    public Vector3 InverseTransformPoint(Vector3 worldPoint) =>
        Engine.Bridge.TransformPoint(gameObject, worldPoint, inverse: true);

    /// <summary>A direction in local space turned into world space (rotation only: scale and position do not apply).</summary>
    public Vector3 TransformDirection(Vector3 localDirection) => Vector3.Transform(localDirection, Rotation);

    /// <summary>A world-space direction turned into this object's local space (rotation only).</summary>
    public Vector3 InverseTransformDirection(Vector3 worldDirection) =>
        Vector3.Transform(worldDirection, Quaternion.Conjugate(Rotation));

    /// <summary>Turns the object by degrees about an axis through a world point (its position and rotation both change).</summary>
    public void RotateAround(Vector3 point, Vector3 axis, float degrees)
    {
        if (axis.LengthSquared() < 1e-12f)
            return;
        Quaternion turn = Quaternion.CreateFromAxisAngle(Vector3.Normalize(axis), degrees * (MathF.PI / 180f));
        Position = point + Vector3.Transform(Position - point, turn);
        Rotation = Quaternion.Normalize(turn * Rotation);
    }
}

/// <summary>
/// The trusted engine-to-managed boundary. A real implementation must marshal
/// calls into Tallow's existing scene/ECS/physics/network systems. Do not treat
/// this interface as complete gameplay parity.
/// </summary>
public interface IEngineBridge
{
    /// <summary>Whether the object still exists.</summary>
    bool IsAlive(GameObject gameObject);
    /// <summary>The object's world position.</summary>
    Vector3 GetPosition(GameObject gameObject);
    /// <summary>Moves the object in the world.</summary>
    void SetPosition(GameObject gameObject, Vector3 position);
    /// <summary>One of the object's transform values (vectors in x, y, z).</summary>
    Vector4 GetTransform(GameObject gameObject, TransformChannel channel);
    /// <summary>Sets one of the object's transform values.</summary>
    void SetTransform(GameObject gameObject, TransformChannel channel, Vector4 value);
    /// <summary>A point from the object's space to the world's (inverse: the other way).</summary>
    Vector3 TransformPoint(GameObject gameObject, Vector3 point, bool inverse);
    /// <summary>The object's first script of scriptType (or deriving from it); null when it has none.</summary>
    Script? GetManagedComponent(GameObject gameObject, Type scriptType);
    /// <summary>Every script of scriptType (or deriving from it) on the object, in the order they were added.</summary>
    void GetManagedComponents(GameObject gameObject, Type scriptType, List<Script> output)
    {
        if (GetManagedComponent(gameObject, scriptType) is { } one)
            output.Add(one);
    }
    /// <summary>The script with this instance ID on the object; null when it is gone.</summary>
    Script? GetManagedInstance(GameObject gameObject, int instanceId);
    /// <summary>Destroys the object: invalid at once, OnDisable and OnDestroy at the end of the frame.</summary>
    void Destroy(GameObject gameObject);
    /// <summary>Whether this machine controls the object (its owner, or the server for unowned ones).</summary>
    bool IsMine(GameObject gameObject);
    /// <summary>Makes an empty object in a scene: its id.</summary>
    ulong CreateSceneObject(ulong sceneSession, string name);
    /// <summary>The first object of this name in a scene: its id, 0 when there is none.</summary>
    ulong FindSceneObject(ulong sceneSession, string name);
    /// <summary>Makes a copy of a prefab in a scene: its id, 0 when the prefab cannot be read.</summary>
    ulong InstantiatePrefab(ulong sceneSession, string path);
}

/// <summary>Ends lag compensation when disposed (<see cref="Script.LagCompensated"/>).</summary>
public readonly struct LagCompensationScope(ulong session, bool active) : IDisposable
{
    /// <summary>Whether anything was put back (false with no session, on a client, for the host's own player).</summary>
    public bool Active => active;

    /// <summary>Puts the other objects back where they are now.</summary>
    public void Dispose()
    {
        if (active)
            CSharpNetwork.EndLagCompensation(session);
    }
}

/// <summary>
/// An object's state for one tick of client prediction (see <see cref="Script.CapturePredictionState"/>): where it
/// is, how it moves, and two spare vectors for a script's own simulation state.
/// </summary>
public struct PredictionState
{
    /// <summary>Where the object is (world space).</summary>
    public Vector3 Position;
    /// <summary>Which way the object faces (world space).</summary>
    public Quaternion Rotation;
    /// <summary>A Rigidbody's or CharacterController's velocity.</summary>
    public Vector3 LinearVelocity;
    /// <summary>A Rigidbody's spin; a CharacterController keeps its time in the air in X.</summary>
    public Vector3 AngularVelocity;
    /// <summary>Spare: for a script's own state.</summary>
    public Vector4 Extra0;
    /// <summary>Spare: for a script's own state.</summary>
    public Vector4 Extra1;
    /// <summary>Whether a Rigidbody gave the position and velocities (its velocities are then real).</summary>
    public bool FromBody;

    /// <summary>The 22-float layout the engine passes.</summary>
    internal static PredictionState Read(ReadOnlySpan<float> v) => new()
    {
        Position = new Vector3(v[0], v[1], v[2]),
        Rotation = new Quaternion(v[3], v[4], v[5], v[6]),
        LinearVelocity = new Vector3(v[7], v[8], v[9]),
        AngularVelocity = new Vector3(v[10], v[11], v[12]),
        Extra0 = new Vector4(v[13], v[14], v[15], v[16]),
        Extra1 = new Vector4(v[17], v[18], v[19], v[20]),
        FromBody = v[21] != 0,
    };

    internal readonly void Write(Span<float> v)
    {
        v[0] = Position.X; v[1] = Position.Y; v[2] = Position.Z;
        v[3] = Rotation.X; v[4] = Rotation.Y; v[5] = Rotation.Z; v[6] = Rotation.W;
        v[7] = LinearVelocity.X; v[8] = LinearVelocity.Y; v[9] = LinearVelocity.Z;
        v[10] = AngularVelocity.X; v[11] = AngularVelocity.Y; v[12] = AngularVelocity.Z;
        v[13] = Extra0.X; v[14] = Extra0.Y; v[15] = Extra0.Z; v[16] = Extra0.W;
        v[17] = Extra1.X; v[18] = Extra1.Y; v[19] = Extra1.Z; v[20] = Extra1.W;
    }
}

/// <summary>The bridge every Tallow.API call goes through to the native engine. Games use the API types
/// (GameObject, Scene, Script...), not this.</summary>
public static class Engine
{
    private sealed class UnboundBridge : IEngineBridge
    {
        private static InvalidOperationException Missing() =>
            new("Tallow's native C# engine bridge has not been initialized.");

        public bool IsAlive(GameObject gameObject) => throw Missing();
        public Vector3 GetPosition(GameObject gameObject) => throw Missing();
        public void SetPosition(GameObject gameObject, Vector3 position) => throw Missing();
        public Vector4 GetTransform(GameObject gameObject, TransformChannel channel) => throw Missing();
        public void SetTransform(GameObject gameObject, TransformChannel channel, Vector4 value) => throw Missing();
        public Vector3 TransformPoint(GameObject gameObject, Vector3 point, bool inverse) => throw Missing();
        public Script? GetManagedComponent(GameObject gameObject, Type scriptType) => throw Missing();
        public Script? GetManagedInstance(GameObject gameObject, int instanceId) => throw Missing();
        public void Destroy(GameObject gameObject) => throw Missing();
        public bool IsMine(GameObject gameObject) => throw Missing();
        public ulong CreateSceneObject(ulong sceneSession, string name) => throw Missing();
        public ulong FindSceneObject(ulong sceneSession, string name) => throw Missing();
        public ulong InstantiatePrefab(ulong sceneSession, string path) => throw Missing();
    }

    /// <summary>The engine bridge the host set up (one that throws before then).</summary>
    public static IEngineBridge Bridge { get; private set; } = new UnboundBridge();

    /// <summary>For the trusted native host and integration tests only: internal, so a game script cannot put
    /// itself between every other script and the engine.</summary>
    internal static void Bind(IEngineBridge bridge) =>
        Bridge = bridge ?? throw new ArgumentNullException(nameof(bridge));
}

/// <summary>
/// Familiar Unity-like gameplay callbacks. Tallow owns the component lifetime;
/// managed allocations are reclaimed by .NET GC.
/// </summary>
public abstract class Script : IComponent
{
    /// <summary>The object this script is on.</summary>
    public GameObject GameObject { get; private set; }

    // The CLR ID of the specific native-owned component. It is NOT a Flecs
    // entity ID or GameObject.Id and is intentionally not a user API.
    internal int NativeInstanceId { get; private set; }
    private Transform? _transform;
    /// <summary>The object's position, rotation, scale and parent.</summary>
    public Transform Transform => _transform ??= new Transform(GameObject);
    /// <summary>Whether this machine controls the object: always offline; in a network session, the machine of the
    /// player who owns it (the server for objects nobody owns).</summary>
    public bool IsMine => Engine.Bridge.IsMine(GameObject);
    /// <summary>The scene the object is in.</summary>
    public Scene Scene => GameObject.Scene;

    /// <summary>
    /// Server, inside Update(TickInput, ...) of a player's object: until <see cref="EndLagCompensation"/>, every
    /// other networked object is put back where this player saw it when they gave these controls, so a ray cast for
    /// a shot is judged against what they aimed at. Find out what was hit, end, then deal the damage. False (nothing
    /// done) with no session, on a client and for the host's own player. Prefer <see cref="LagCompensated"/>.
    /// </summary>
    public bool BeginLagCompensation() => CSharpNetwork.BeginLagCompensation(GameObject.SceneId, GameObject.Id);

    /// <summary>Puts everything back where it really is. Safe when nothing was moved.</summary>
    public void EndLagCompensation() => CSharpNetwork.EndLagCompensation(GameObject.SceneId);

    /// <summary>
    /// Lag compensation for a using block: <c>using (LagCompensated()) { hit = Scene.RaycastHit(...); }</c>.
    /// </summary>
    public LagCompensationScope LagCompensated() => new(GameObject.SceneId, BeginLagCompensation());

    /// <summary>The server tick lag compensation went back to, or -1 when it is not in effect.</summary>
    public double LagCompensationTick => CSharpNetwork.LagCompensationTick(GameObject.SceneId);

    /// <summary>
    /// Calls one of this script's <see cref="RpcAttribute"/> methods: here and on every client
    /// (<see cref="RpcTarget.Everyone"/>), or on the server (<see cref="RpcTarget.Server"/>). The server may call
    /// any; a client only on an object it owns, and an Everyone call then runs on it when the server sends it
    /// back. Without a session it runs here at once. Use <c>nameof(Method)</c>.
    /// </summary>
    protected void Rpc(string method, params object?[] arguments)
    {
        RpcMethods.Entry entry = RpcMethods.Find(GetType(), method) ??
            throw new ArgumentException($"{GetType().Name}.{method} is not an [Rpc] method.", nameof(method));
        string encoded = RpcMethods.Encode(entry, arguments ?? []);
        int result = CSharpNetwork.SendRpc(GameObject.SceneId, GameObject.Id, RequireNativeInstance(),
            (int)entry.Target, method, encoded);
        if (result < 0)
            throw new InvalidOperationException(
                $"{method}: only the server, or the client that owns this object, can call its RPCs.");
        if (result > 0)
            RpcMethods.Run(this, entry, RpcMethods.Decode(entry, encoded, GameObject.SceneId), 0);
    }

    /// <summary>Inside an [Rpc] method: the client id of the machine that called it (0 for the server or this
    /// machine without a session).</summary>
    protected static int RpcSender => RpcMethods.CurrentSender;

    private int RequireNativeInstance() =>
        NativeInstanceId > 0 ? NativeInstanceId :
            throw new InvalidOperationException(
                "This Script is not attached to a live native Tallow component.");

    private static bool CheckedState(int state)
    {
        if (state < 0)
            throw new ObjectDisposedException(nameof(Script),
                "The native C# component or its scene is no longer alive.");
        return state != 0;
    }

    /// <summary>
    /// Controls the native Component.Enabled flag. Switching it while playing
    /// invokes the usual OnEnable/OnDisable and networking notifications.
    /// </summary>
    public bool Enabled
    {
        get => CheckedState(CSharpComponents.EnabledState(
            GameObject.SceneId, GameObject.Id, RequireNativeInstance()));
        set
        {
            if (!CSharpComponents.SetEnabled(
                    GameObject.SceneId, GameObject.Id, RequireNativeInstance(), value))
                throw new ObjectDisposedException(nameof(Script),
                    "The native C# component or its scene is no longer alive.");
        }
    }

    /// <summary>Native-enabled component on an active hierarchy object.</summary>
    public bool IsActiveAndEnabled => CheckedState(CSharpComponents.ActiveState(
        GameObject.SceneId, GameObject.Id, RequireNativeInstance()));

    /// <summary>
    /// Find a managed script or a native/ECS component through the same API.
    /// </summary>
    public T? GetComponent<T>() where T : IComponent => GameObject.GetComponent<T>();

    /// <summary>Find a component, returning false when it is not attached.</summary>
    public bool TryGetComponent<T>(out T component) where T : IComponent =>
        GameObject.TryGetComponent(out component);

    /// <summary>Add and return another managed gameplay component.</summary>
    public T AddComponent<T>() where T : IComponent => GameObject.AddComponent<T>();

    /// <summary>Add a component whose type is known only at run time (see <see cref="GameObject.AddComponent(Type)"/>).</summary>
    public IComponent AddComponent(Type type) => GameObject.AddComponent(type);

    /// <summary>The object's collider at that index, or null.</summary>
    public ColliderHandle? GetCollider(int index = 0) => GameObject.GetCollider(index);
    /// <summary>The first component of type T on this object or any of its children (depth first), or null.</summary>
    public T? GetComponentInChildren<T>() where T : IComponent => GameObject.GetComponentInChildren<T>();
    /// <summary>Every component of type T on this object.</summary>
    public T[] GetComponents<T>() where T : IComponent => GameObject.GetComponents<T>();
    /// <summary>The first component of type T on this object or a parent of it, nearest first, or null.</summary>
    public T? GetComponentInParent<T>() where T : IComponent => GameObject.GetComponentInParent<T>();
    /// <summary>Every component of type T on this object and all its children.</summary>
    public T[] GetComponentsInChildren<T>() where T : IComponent => GameObject.GetComponentsInChildren<T>();
    /// <summary>Removes the object's first component of type T (a script at the end of the frame, a built-in one at
    /// once). False if it has none.</summary>
    public bool RemoveComponent<T>() where T : IComponent => GameObject.RemoveComponent<T>();
    /// <summary>The object's Animator, or null.</summary>
    public Animator? GetAnimator() => GameObject.GetAnimator();
    /// <summary>How many colliders the object has.</summary>
    public int ColliderCount => GameObject.ColliderCount;
    /// <summary>The object's joint, or null.</summary>
    public Joint? GetJoint() => GameObject.GetJoint();
    /// <summary>The object's CharacterController, or null.</summary>
    public CharacterController? GetCharacterController() => GameObject.GetCharacterController();
    /// <summary>The object's Rigidbody, or null.</summary>
    public Rigidbody? GetRigidbody() => GameObject.GetRigidbody();
    /// <summary>The object's soft body, or null.</summary>
    public SoftBody? GetSoftBody() => GameObject.GetSoftBody();

    /// <summary>Called by Tallow's lifecycle dispatcher, not by gameplay scripts.</summary>
    public void Attach(GameObject gameObject)
    {
        GameObject = gameObject;
        NativeInstanceId = 0;
        _transform = new Transform(gameObject);
    }

    internal void AttachNative(GameObject gameObject, int instanceId)
    {
        Attach(gameObject);
        NativeInstanceId = instanceId;
    }

    internal void InvalidateNative()
    {
        NativeInstanceId = 0;
        _destroyed?.Cancel();
    }

    private CancellationTokenSource? _destroyed;

    /// <summary>Cancelled when this script is destroyed (its object destroyed, the scene unloaded, Play
    /// stopped). <see cref="Wait"/> and <see cref="NextFrame"/> use it already; pass it to Task.Delay and other
    /// async work so it ends with the script.</summary>
    public CancellationToken Destroyed
    {
        get
        {
            if (_destroyed == null)
            {
                _destroyed = new CancellationTokenSource();
                if (NativeInstanceId == 0)
                    _destroyed.Cancel();
            }
            return _destroyed.Token;
        }
    }

    /// <summary><c>await NextFrame();</c> carries on next frame, after LateUpdate. Ends (cancelled) if the
    /// script is destroyed first.</summary>
    protected Task NextFrame() => GameThread.Delay(0f, Destroyed, GetType().FullName);

    /// <summary><c>await Wait(2f);</c> carries on after that many seconds of game time (slowed and paused with
    /// it), after LateUpdate. Ends (cancelled) if the script is destroyed first. Task.Delay waits real time.</summary>
    protected Task Wait(float seconds) => GameThread.Delay(seconds, Destroyed, GetType().FullName);

    /// <summary>Once, when the script comes to life: after its object is made or its scene loads, with its
    /// Inspector fields already set, before OnEnable and Start. Other scripts on the object exist but may not have
    /// had their Awake yet.</summary>
    public virtual void Awake() { }
    /// <summary>When the script becomes active: after Awake, and each time it or its object is enabled again.</summary>
    public virtual void OnEnable() { }
    /// <summary>Once, before the script's first update. Every script loaded with it (the same scene or prefab)
    /// has had Awake by then, so it is the place to find other objects and components.</summary>
    public virtual void Start() { }
    /// <summary>At the fixed tick rate, with physics: the place for forces.</summary>
    public virtual void FixedUpdate(float deltaTime) { }
    /// <summary>Runs before <see cref="Update"/>, when it does and with the same controls: once per network tick on
    /// an object with a Network Identity (before any of its scripts' Update, and again when a correction replays
    /// the tick), otherwise once a frame before every Update.</summary>
    public virtual void EarlyUpdate(TickInput input, float deltaTime) { }
    /// <summary>The object's gameplay step. On an object with a Network Identity: once per network tick, with the
    /// controls of the player who controls it, on the server and (predicted, replayed after corrections) on that
    /// player's machine. Everywhere else: once a frame, with this machine's controls.</summary>
    public virtual void Update(TickInput input, float deltaTime) { }
    /// <summary>Runs after <see cref="Update"/>, when it does and with the same controls: once per network tick on
    /// an object with a Network Identity (after all of its scripts' Update, and again when a correction replays the
    /// tick), otherwise once a frame after every Update.</summary>
    public virtual void LateUpdate(TickInput input, float deltaTime) { }
    /// <summary>Once a frame before every Update, on this machine only: never networked, never replayed.</summary>
    public virtual void LocalEarlyUpdate(float deltaTime) { }
    /// <summary>Once a frame, on this machine only: never networked, never replayed. For effects, UI and anything
    /// only the local player sees.</summary>
    public virtual void LocalUpdate(float deltaTime) { }
    /// <summary>Once a frame after every Update and LateUpdate, on this machine only: the place for a camera that
    /// follows something (it follows where things are drawn, every frame).</summary>
    public virtual void LocalLateUpdate(float deltaTime) { }
    /// <summary>When the script stops being active: disabled, its object deactivated, or before OnDestroy.</summary>
    public virtual void OnDisable() { }
    /// <summary>Once, at the end of the frame its object (or the script) was destroyed, or when its scene unloads
    /// or Play stops.</summary>
    public virtual void OnDestroy() { }
    /// <summary>Once a frame, on this machine only, to draw immediate-mode UI with the GUI class.</summary>
    public virtual void OnGUI() { }
    /// <summary>This object's body began touching another's, after the physics step of a tick. Called once per
    /// pair of objects, on both. Runs on every machine that simulates the tick: check
    /// <see cref="Scene.IsServer"/> before changing authoritative state.</summary>
    public virtual void OnCollisionEnter(Collision collision) { }
    /// <summary>Every physics step after <see cref="OnCollisionEnter"/> while the two still touch and either is
    /// awake (not while both sleep).</summary>
    public virtual void OnCollisionStay(Collision collision) { }
    /// <summary>The two stopped touching. <c>collision.GameObject</c> is not valid when the other was destroyed.</summary>
    public virtual void OnCollisionExit(Collision collision) { }
    /// <summary>Something entered this object's trigger collider, or this object entered another's trigger.</summary>
    public virtual void OnTriggerEnter(GameObject other) { }
    /// <summary>This object's CharacterController ran into something while moving (the ground it walks on too),
    /// once per thing per move. Not called during network prediction replays.</summary>
    public virtual void OnControllerHit(ControllerHit hit) { }
    /// <summary>Every physics step while <paramref name="other"/> is inside the trigger and awake.</summary>
    public virtual void OnTriggerStay(GameObject other) { }
    /// <summary>It left the trigger. <paramref name="other"/> is not valid when it was destroyed.</summary>
    public virtual void OnTriggerExit(GameObject other) { }
    /// <summary>This object's planar body began touching another's, after the 2D physics step of a tick. Called
    /// once per pair of objects, on both. A script can implement 2D callbacks, 3D callbacks or both; each family
    /// fires only for contacts in its own physics dimension.</summary>
    public virtual void OnCollisionEnter2D(Collision2D collision) { }
    /// <summary>Every 2D step after <see cref="OnCollisionEnter2D"/> while the two still touch and either is
    /// awake (not while both sleep).</summary>
    public virtual void OnCollisionStay2D(Collision2D collision) { }
    /// <summary>The two stopped touching. <c>collision.GameObject</c> is not valid when the other was destroyed.</summary>
    public virtual void OnCollisionExit2D(Collision2D collision) { }
    /// <summary>Something entered this object's planar trigger collider, or this object entered another's.</summary>
    public virtual void OnTriggerEnter2D(GameObject other) { }
    /// <summary>Every 2D step while <paramref name="other"/> is inside the planar trigger and awake.</summary>
    public virtual void OnTriggerStay2D(GameObject other) { }
    /// <summary>It left the planar trigger. <paramref name="other"/> is not valid when it was destroyed.</summary>
    public virtual void OnTriggerExit2D(GameObject other) { }
    /// <summary>The <see cref="Animator2D"/> on this object entered a frame that carries an event, or reached a
    /// skeletal clip's event. Events arrive in order, after the picture or pose is applied.</summary>
    public virtual void OnAnimationEvent(AnimationEvent animationEvent) { }
    /// <summary>A field was changed in the Inspector during Play (or by the scene loader).</summary>
    public virtual void OnValidate() { }
    /// <summary>After a hot reload during Play, in the new code, once every script moved to it with its fields:
    /// awaits of the old code cannot carry on (an async method's state belongs to the code it was compiled from),
    /// so start async loops and other waits again here. Awake, OnEnable and Start do not run again.</summary>
    public virtual void OnReload() { }
    /// <summary>Draw helpers in the editor's Scene view with <see cref="Gizmos"/>, every frame during Play.
    /// <paramref name="selected"/> is true when this object is selected.</summary>
    public virtual void OnDrawGizmos(bool selected) { }
    /// <summary>The game is about to be saved: bring <see cref="SavedAttribute"/> fields up to date.</summary>
    public virtual void OnSaving() { }
    /// <summary>A save was just loaded and the <see cref="SavedAttribute"/> fields were put back: rebuild
    /// anything made from them.</summary>
    public virtual void OnLoaded() { }
    /// <summary>Called on every machine when <see cref="SendNetworkEvent"/> is used on this script.</summary>
    public virtual void OnNetworkEvent(string name, float value) { }
    /// <summary>Server: a client connected (its player, if the session spawns one, already exists:
    /// <see cref="Network.PlayerObject"/>).</summary>
    public virtual void OnClientJoined(int clientId) { }
    /// <summary>Server: a client disconnected (the objects it owned are gone).</summary>
    public virtual void OnClientLeft(int clientId) { }

    /// <summary>
    /// Client prediction: the object's state is being saved for a tick (to compare with the server and to rewind to).
    /// A script that moves its object itself and keeps simulation state of its own (a dash timer, a mode) stores it
    /// in <see cref="PredictionState.Extra0"/> / <see cref="PredictionState.Extra1"/>, and puts it back in
    /// <see cref="RestorePredictionState"/>. Leave the other fields to a Rigidbody or CharacterController on the
    /// object (<see cref="PredictionState.FromBody"/> says when a Rigidbody filled them).
    /// </summary>
    public virtual void CapturePredictionState(ref PredictionState state) { }
    /// <summary>Before a saved state is put back (rewinding to replay): switch modes the state needs first.</summary>
    public virtual void PreparePredictionState(in PredictionState state) { }
    /// <summary>After a saved state was put back (rewinding to replay): restore what Capture stored.</summary>
    public virtual void RestorePredictionState(in PredictionState state) { }

    /// <summary>An Event key of a sequence playing on this object's Sequence Player (its name and value).</summary>
    public virtual void OnSequenceEvent(string name, float value) { }

    /// <summary>The sequence on this object's Sequence Player played to its end (not when it was stopped): give
    /// the player their controls back.</summary>
    public virtual void OnSequenceFinished() { }

    /// <summary>An event step of the conversation on this object's Dialogue Runner (its name and value).</summary>
    public virtual void OnDialogueEvent(string name, float value) { }

    /// <summary>The conversation on this object's Dialogue Runner ended (it ran out, or was stopped): give the
    /// player their controls back.</summary>
    public virtual void OnDialogueEnded() { }

    /// <summary>A Send Event node of the tree on this object's Behavior Tree Runner.</summary>
    public virtual void OnTreeEvent(string name) { }

    /// <summary>
    /// The scene's world state changed (<see cref="Scene.SetWorldState(int)"/> or by name):
    /// the state before and the state now, as indexes (<see cref="WorldStates.Name(int)"/> gives their names). World
    /// states are not shared over the network: in multiplayer, change them on every peer (an RPC to all).
    /// </summary>
    public virtual void OnWorldStateChanged(int from, int to) { }

    /// <summary>
    /// Tells this script on every machine that something happened (a sound, an effect): calls
    /// <see cref="OnNetworkEvent"/> there. Allowed from the server, or from the client that owns the object;
    /// without a session it simply calls it here. The name is at most 64 characters. For calls with
    /// arguments, use an <see cref="RpcAttribute"/> method.
    /// </summary>
    public void SendNetworkEvent(string name, float value = 0f)
    {
        ArgumentNullException.ThrowIfNull(name);
        if (CSharpNetwork.SendEvent(GameObject.SceneId, GameObject.Id, RequireNativeInstance(), name, value) < 0)
            throw new InvalidOperationException($"SendNetworkEvent({name}): this script is not running.");
    }
}
