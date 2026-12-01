using System;
using System.Collections;
using System.Reflection;

namespace Tallow;

/// Put [Component] on every component class. It keeps the type, its constructor and its fields
/// in the reflection data so the class can be created by name when a scene loads, listed in
/// the Add Component menu, and edited in the Inspector. Beef does not inherit attributes, so
/// each subclass needs its own. On a struct it marks an ECS data component.
[AttributeUsage(.Class | .Struct, .AlwaysIncludeTarget | .ReflectAttribute, ReflectUser = .All, AlwaysIncludeUser = .AssumeInstantiated | .IncludeAllMethods)]
struct ComponentAttribute : Attribute
{
}

/// Save a supported private field and expose it in the Inspector.
[AttributeUsage(.Field, .ReflectAttribute)]
struct ShowInInspectorAttribute : Attribute
{
}

/// Keep a public field out of the Inspector (it is still saved).
[AttributeUsage(.Field, .ReflectAttribute)]
struct HideInInspectorAttribute : Attribute
{
}

/// Show a field under the Inspector's closed Advanced foldout: an optional override whose default suits most games.
[AttributeUsage(.Field, .ReflectAttribute)]
struct AdvancedAttribute : Attribute
{
}

/// Draw a text field in the Inspector as a box of several lines (Enter starts a new one) instead of one line.
[AttributeUsage(.Field, .ReflectAttribute)]
struct MultilineAttribute : Attribute
{
}

/// Keep a public field out of scene files and the Inspector.
[AttributeUsage(.Field, .ReflectAttribute)]
struct NonSerializedAttribute : Attribute
{
}

/// Show an integer field as a choice of the project's layers (Project Settings), by name, with "None" for -1:
///   [Layer] public int32 viewmodelLayer = -1;
[AttributeUsage(.Field, .ReflectAttribute)]
struct LayerAttribute : Attribute
{
}

/// Show a numeric field as a slider.
[AttributeUsage(.Field, .ReflectAttribute)]
struct RangeAttribute : Attribute
{
	/// The slider's lowest value.
	public float min;
	/// The slider's highest value.
	public float max;

	/// A slider from min to max.
	public this(float min, float max)
	{
		this.min = min;
		this.max = max;
	}
}

/// Base class for everything attached to a GameObject.
///
/// Lifecycle while the scene is playing: Awake, OnEnable, Start (before the first Update),
/// then FixedUpdate at Time.TickRate, EarlyUpdate, Update and LateUpdate (per frame, or per network tick on an
/// object with a Network Identity), the Local versions of those per frame, and OnDisable / OnDestroy.
/// Public fields of supported types are saved with the scene and shown in the Inspector.
[Component]
abstract class Component
{
	GameObject mGameObject;
	bool mEnabled = true;
	bool mAwake;
	bool mStarted;
	bool mRegistered;
	/// In OnUnregister as part of a batch of objects going, which the scene clears out of its lists in one pass.
	bool mLeavingTogether;
	/// The Profiler's marker slot for its type (ProfilerComponents), -1 until it is first timed.
	int32 mProfileSlot = -1;
	/// Which per-frame callbacks this component's class overrides (ScriptCallbacks), set when it joins a scene.
	ScriptCallbacks mCallbacks;

	/// The object this component is on.
	public GameObject GameObject { [Inline] get => mGameObject; }
	/// The transform of the object this component is on.
	public Transform Transform { [Inline] get => mGameObject.Transform; }
	/// The scene the component's object is in.
	public Scene Scene { [Inline] get => mGameObject.Scene; }
	/// Whether Awake has run (it runs when play starts, or when the component is added while playing).
	public bool IsAwake => mAwake;

	/// Whether the component runs. Switching it while playing calls OnEnable or OnDisable.
	public bool Enabled
	{
		get => mEnabled;
		set
		{
			if (mEnabled == value)
				return;
			mEnabled = value;
			if (mAwake && mGameObject.Scene.IsPlaying)
			{
				if (value)
					OnEnable();
				else
					OnDisable();
			}
			if (mGameObject?.Scene?.Network != null)
				NetworkSync.EnabledChanged(this);
		}
	}

	/// True when this machine is in charge of the object: always when playing alone; in a network session, for the
	/// player this machine controls and, on the host, for everything nobody else does. A camera that follows "the
	/// player" follows the one that is mine.
	public bool IsMine => NetworkSync.IsMine(mGameObject);

	/// True when this component is enabled and its object is active in the hierarchy.
	public bool IsActiveAndEnabled => mEnabled && mGameObject.ActiveInHierarchy;

	/// The first component of a type on the same object, or null.
	public T GetComponent<T>() where T : Component => mGameObject.GetComponent<T>();
	/// The object's data component T, or null (GameObject.GetComponent).
	public T* GetComponent<T>() where T : struct => mGameObject.GetComponent<T>();
	/// The object's built-in component T (Light, AudioSource...); not valid (`if (source)` is false) if it has none.
	public T GetComponent<T>() where T : struct, IComponentHandle => mGameObject.GetComponent<T>();
	public bool HasComponent<T>() where T : struct, IComponentHandle => mGameObject.HasComponent<T>();

	// ---- gameplay callbacks (play mode only) ----
	/// Called once when play starts (or when the component is added while playing), before any Start.
	public virtual void Awake() { }
	/// Called when the component starts running: after Awake, and whenever it or its object is switched back on.
	public virtual void OnEnable() { }
	/// Called once, before the component's first Update.
	public virtual void Start() { }
	/// Called at the fixed tick rate (Time.FixedDeltaTime apart), with physics: the place for movement and forces.
	public virtual void FixedUpdate() { }
	/// The object's gameplay step. Write it once; the engine picks when it runs:
	/// - On an object with a Network Identity: once per network tick (deltaTime is Time.FixedDeltaTime), with the
	///   controls of the player who controls the object. It runs on the server and, predicted, on that player's
	///   machine, and runs again after a correction (see NetworkScript for the rules that keep that working).
	///   Objects no player controls (NetworkIdentity.playerControlled off) get empty controls.
	/// - Everywhere else: once a frame (deltaTime is Time.DeltaTime), with this machine's controls.
	/// Take controls from input rather than Input, and the script works the same in both.
	public virtual void Update(TickInput input, float deltaTime) { }
	/// Runs before Update, when Update does and with the same controls: once per network tick on an object with a
	/// Network Identity (before any of its components' Update, replayed with it), otherwise once a frame before
	/// every Update.
	public virtual void EarlyUpdate(TickInput input, float deltaTime) { }
	/// Runs after Update, when Update does and with the same controls: once per network tick on an object with a
	/// Network Identity (after all of its components' Update, replayed with it), otherwise once a frame after every
	/// Update.
	public virtual void LateUpdate(TickInput input, float deltaTime) { }
	/// Called once a frame while playing before every Update, on this machine only: never networked, never replayed.
	public virtual void LocalEarlyUpdate() { }
	/// Called once a frame while playing, on this machine only: never networked, never replayed. Engine components do
	/// their per-frame work here; game scripts put gameplay in Script.Update and keep this for effects, UI and other
	/// work that is only for the local player.
	public virtual void LocalUpdate() { }
	/// Called once a frame while playing after every Update and LateUpdate, on this machine only: the place for
	/// cameras that follow something (they then follow the drawn position, not each tick).
	public virtual void LocalLateUpdate() { }
	/// Called when the component stops running: switched off, its object switched off, or before OnDestroy.
	public virtual void OnDisable() { }
	/// Called when the component or its object is destroyed while playing.
	public virtual void OnDestroy() { }

	// ---- engine callbacks (edit and play mode) ----
	/// Called when the component joins a scene, including in the editor. Engine components
	/// use it to add themselves to the scene's render / physics lists.
	public virtual void OnRegister() { }
	/// Called when the component leaves a scene, including in the editor: the counterpart of OnRegister.
	public virtual void OnUnregister() { }
	/// Engine hook: called at the very start of every frame in edit and play mode (streaming, procedural
	/// generation). Gameplay uses EarlyUpdate or LocalEarlyUpdate.
	public virtual void OnFrame() { }
	/// Draw in-game interface with the GUI class. Called every frame while playing.
	public virtual void OnGUI() { }
	/// This object's body began touching another's (after the physics step of a tick). Once per pair of objects.
	public virtual void OnCollisionEnter(Collision collision) { }
	/// Every physics step after Enter while the two still touch and either is awake (not while both sleep).
	public virtual void OnCollisionStay(Collision collision) { }
	/// The two stopped touching. collision.gameObject is null when the other object is gone.
	public virtual void OnCollisionExit(Collision collision) { }
	/// Something entered this object's trigger collider, or this object entered another's trigger.
	public virtual void OnTriggerEnter(GameObject other) { }
	/// A CharacterController on this object ran into something while moving (the ground it walks on too), once per
	/// thing per Move. Not during network prediction replays.
	public virtual void OnControllerHit(ControllerHit hit) { }
	/// Every physics step while it is inside and awake.
	public virtual void OnTriggerStay(GameObject other) { }
	/// It left (other is null when it was destroyed).
	public virtual void OnTriggerExit(GameObject other) { }
	/// This object's planar body began touching another's (after the 2D step of a tick). Once per pair of objects.
	public virtual void OnCollisionEnter2D(Collision2D collision) { }
	/// Every 2D step after Enter while the two still touch and either is awake (not while both sleep).
	public virtual void OnCollisionStay2D(Collision2D collision) { }
	/// The two stopped touching. collision.gameObject is null when the other object is gone.
	public virtual void OnCollisionExit2D(Collision2D collision) { }
	/// Something entered this object's planar trigger collider, or this object entered another's.
	public virtual void OnTriggerEnter2D(GameObject other) { }
	/// Every 2D step while it is inside and awake.
	public virtual void OnTriggerStay2D(GameObject other) { }
	/// It left the planar trigger (other is null when it was destroyed).
	public virtual void OnTriggerExit2D(GameObject other) { }
	/// An Animator2D on this object entered a frame that carries an event, or reached a skeletal clip's event (info's
	/// texts are only valid in the call).
	public virtual void OnAnimationEvent(AnimationEvent info) { }
	/// Called on every machine when SendNetworkEvent is used on this component (and at once, with no session).
	public virtual void OnNetworkEvent(StringView name, float value) { }
	/// Tells this component on every machine that something happened. Allowed from the server, or from the
	/// client that owns the object. Without a session it simply calls OnNetworkEvent here.
	public void SendNetworkEvent(StringView name, float value = 0) => NetworkSync.SendEvent(this, name, value);
	/// Called just before the scene is written to disk; save side files here.
	public virtual void OnBeforeSave() { }
	/// Writes or reads this component's [Saved] fields (SaveSystem). The compiler writes this for every component
	/// with a [Saved] field; override it, calling base, only to keep extra values by hand.
	public virtual void SaveFields(SaveIO io) { }
	/// Whether the component has [Saved] fields: written by the compiler with SaveFields.
	public virtual bool HasSavedFields => false;
	/// Whether SaveSystem.Load hands this component its saved values: a C# script takes them before it runs, too.
	public virtual bool AcceptsSavedFields => HasSavedFields;
	/// SaveSystem.Save is about to read this component's [Saved] fields: bring them up to date here.
	public virtual void OnSaving() { }
	/// SaveSystem.Load has just put this component's [Saved] fields back: rebuild anything made from them here.
	public virtual void OnLoaded() { }
	/// Called after a field was changed by the Inspector or the scene loader.
	public virtual void OnValidate() { }
	/// Draw editor-only helpers with DebugDraw.
	public virtual void OnDrawGizmos(bool selected) { }
}
