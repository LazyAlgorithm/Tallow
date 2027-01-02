using System;
using System.Collections;

namespace Tallow;

/// When an Animator2D's clock moves: each frame by the frame's time, or each fixed tick (before physics) by the fixed
/// step, so frames and events line up with the simulation whatever the frame rate.
enum Animator2DUpdate { Frame, Fixed }

/// What Component.OnAnimationEvent is told. The texts are only valid during the call.
struct AnimationEvent
{
	public StringView name;
	public float value;
	/// The clip and the frame (from 0) that carries the event; the frame is -1 for a skeletal clip.
	public StringView clip;
	public int32 frame;
}

/// An Animator2D's settings, in its entity; Animator2D is the handle.
[Component, HandleData]
struct Animator2DData
{
	[HideInInspector]
	public int32 schemaVersion = 1;
	/// Clips separated by semicolons, relative to the project: `Clips/walk.tanim2d` (called "walk") or a sheet's
	/// animation `Art/hero.tsprites#run` (called "run").
	public SharedString clips = default;
	/// The clip played at the start; empty plays the first of Clips. Not used with a Controller.
	public SharedString defaultClip = default;
	/// Playback speed; 0 pauses. Negative speeds play as 0.
	public float speed = 1.0f;
	/// An Animator Controller (.tcontroller) whose Base Layer picks the clip. State and blend motion clips are the
	/// names above, or clip paths.
	public SharedString controller = default;
	public Animator2DUpdate update = .Frame;

	public this() { }
}

/// D10: plays frame clips on this object's SpriteRenderer and skeletal clips (D11a) on its Skeleton2D, directly (Play)
/// or by an Animator Controller's states, parameters and transitions, and calls OnAnimationEvent on the object's
/// components. See docs/2d-suite/evidence/d10/runtime.md and d11a/animation.md.
[Component, HandleFields]
struct Animator2D : ComponentHandle<Animator2DData>
{
	/// What the animator keeps between updates, made the first time it is asked for.
	public Animator2DState Runtime
	{
		get
		{
			CheckValid();
			let state = ComponentState<Animator2DState>.Make(mGameObject.Scene.World, mGameObject.Entity);
			state.[Friend]mGameObject = mGameObject;
			return state;
		}
	}

	// Each member is documented on Animator2DState.
	public AnimatorController Controller => Runtime.Controller;
	public StringView CurrentState => Runtime.CurrentState;
	public int32 CurrentStateIndex => Runtime.CurrentStateIndex;
	public StringView CurrentClip => Runtime.CurrentClip;
	public int32 CurrentFrame => Runtime.CurrentFrame;
	public float StateTime => Runtime.StateTime;
	public float NormalizedTime => Runtime.NormalizedTime;
	public bool IsInTransition => Runtime.IsInTransition;
	public bool IsFinished => Runtime.IsFinished;
	public void SetFloat(StringView name, float value) => Runtime.SetFloat(name, value);
	public void SetInteger(StringView name, int32 value) => Runtime.SetFloat(name, (float)value);
	public void SetBool(StringView name, bool value) => Runtime.SetFloat(name, value ? 1 : 0);
	public void SetTrigger(StringView name) => Runtime.SetFloat(name, 1);
	public void ResetTrigger(StringView name) => Runtime.SetFloat(name, 0);
	public float GetFloat(StringView name) => Runtime.GetFloat(name);
	public int32 GetInteger(StringView name) => (int32)Math.Round(Runtime.GetFloat(name));
	public bool GetBool(StringView name) => Runtime.GetFloat(name) != 0;
	public bool HasClip(StringView name) => Runtime.HasClip(name);
	public void Play(StringView name) => Runtime.Play(name);
	public void CrossFade(StringView stateName, float seconds = 0.15f) => Runtime.CrossFade(stateName, seconds);
	public void Seek(float normalizedTime) => Runtime.Seek(normalizedTime);

	static ProfilerMarker sUpdateMarker = .("Animators2D", .Animation);

	/// Starts animators that have not started and moves those with this update mode `seconds` on.
	public static void UpdateAll(Scene scene, Animator2DUpdate mode, float seconds)
	{
		if (!scene.IsPlaying)
			return;
		using (sUpdateMarker.Sample())
		for (let animator in scene.Components<Animator2D>(.. scope .()))
		{
			// An earlier animator's event can remove or destroy a later one.
			if (!animator || animator.GameObject.IsDestroyed || !animator.GameObject.ActiveInHierarchy || animator.update != mode)
				continue;
			animator.Runtime.[Friend]Tick(seconds);
		}
	}

	/// When play stops: renderers get their authored picture back and animators start again next time.
	public static void StopAll(Scene scene)
	{
		for (let (entity, state) in ComponentState<Animator2DState>.In(scene.World, .. scope .()))
			state.[Friend]Stop();
	}

	static void OnRemove(void* world, uint64 entity) => ComponentState<Animator2DState>.Release(world, entity);
}

/// What an Animator2D keeps between updates. Its settings are read from the entity each time.
class Animator2DState
{
	class Pending
	{
		public String name = new .() ~ delete _;
		public String clip = new .() ~ delete _;
		public float value;
		public int32 frame;
	}

	/// The most transitions one update follows, so states that hand over at once cannot loop forever.
	const int MaxTransitionsPerUpdate = 16;

	GameObject mGameObject;
	/// Settings used instead of an object's (Animator2DPreview): no renderer is changed and no component called.
	Animator2DData* mDetached;
	bool mStarted, mTicked;
	AnimatorController mController;
	String mControllerPath = new .() ~ delete _;
	int32 mControllerRevision = -1;
	List<float> mParameters = new .() ~ delete _;
	List<float> mWeights = new .() ~ delete _;
	int32 mState = -1;
	/// Seconds the current state's clock has run.
	double mStateTime;
	double mFade, mFadeDuration;
	/// The playing clip as Animation2DClip.Get names it (the cache may be dropped between updates).
	String mClip = new .() ~ delete _;
	String mClipName = new .() ~ delete _;
	Animation2DCursor mCursor;
	List<Animation2DFired> mFired = new .() ~ delete _;
	List<Pending> mPending = new .() ~ DeleteContainerAndItems!(_);
	bool mHasBase, mWarnedRenderer, mWarnedSkeleton;
	SpriteRendererData mBase;
	/// What Apply hands a Skeleton2D, and the skeletal motions a fade leaves (their times follow mOutPasses).
	Motion2DLayers mLayers = new .() ~ delete _;
	Motion2DLayers mOutgoing = new .() ~ delete _;
	/// Passes the fading motions have run, and how many they run per second at speed 1.
	double mOutPasses, mOutRate;
	bool mDrivesSkeleton;
	/// Server: the client that owns this object plays its animations (NetworkSync2D).
	public bool OwnerPlays;
	/// Whether it is writing its frames to the Sprite Renderer.
	public bool DrivesSprite => mHasBase;

	ref Animator2DData Settings
	{
		[Inline]
		get
		{
			if (mDetached != null)
				return ref *mDetached;
			return ref *mGameObject.GetComponent<Animator2DData>();
		}
	}

	StringView ObjectName => mDetached != null ? "preview" : (StringView)mGameObject.Name;

	public AnimatorController Controller { get { EnsureStarted(); return mController; } }
	/// The controller state playing, or "" without a controller.
	public StringView CurrentState => mController != null && mState >= 0 && mState < mController.states.Count ? (StringView)mController.states[mState].name : "";
	public int32 CurrentStateIndex => mState;
	/// The name of the clip showing, or "".
	public StringView CurrentClip => mClipName;
	/// The frame showing, from 0; -1 without a clip.
	public int32 CurrentFrame
	{
		get
		{
			let clip = Clip;
			return clip != null && mCursor.step < clip.Steps(Mode(clip)) ? clip.FrameAt(mCursor.step) : -1;
		}
	}
	/// Seconds the current state (or directly played clip) has run, scaled by speed.
	public float StateTime => (float)(mController != null ? mStateTime : mCursor.elapsed);
	/// 0 at the clip's start, 1 after one pass, more once it has repeated.
	public float NormalizedTime
	{
		get
		{
			let clip = Clip;
			return (float)(mCursor.elapsed / (clip != null ? clip.Length(Mode(clip)) : 1.0));
		}
	}
	/// True for a transition's duration after entering its state, or a direct CrossFade between skeletal clips. Between
	/// skeletal clips the pose blends; a sprite changes at once (frames are not blended). A controller's further
	/// transitions wait until it ends.
	public bool IsInTransition => mFade < mFadeDuration - Animation2DCursor.Epsilon;
	/// True once a clip that does not repeat has shown its last frame for its whole duration.
	public bool IsFinished => mCursor.finished;

	Animation2DClip Clip => mClip.IsEmpty ? null : Animation2DClip.Get(mClip);

	Animation2DLoop Mode(Animation2DClip clip)
	{
		if (mController != null && mState >= 0 && mState < mController.states.Count && !mController.states[mState].loop)
			return .Once;
		return clip.loop;
	}

	/// The reference in Clips that a name stands for, or the text itself when it names a clip asset.
	bool FindReference(StringView name, String outReference)
	{
		if (name.IsEmpty)
			return false;
		for (var entry in Settings.clips.View.Split(';'))
		{
			entry.Trim();
			if (entry.IsEmpty)
				continue;
			let called = scope String();
			let hash = entry.IndexOf('#');
			if (hash >= 0)
				called.Append(entry.Substring(hash + 1));
			else
				Animation2DClip.NameOf(entry, called);
			if (entry == name || called == name)
			{
				outReference.Set(entry);
				return true;
			}
		}
		if (!Animation2DClip.IsReference(name))
			return false;
		outReference.Set(name);
		return true;
	}

	public bool HasClip(StringView name)
	{
		let reference = scope String();
		return FindReference(name, reference) && Animation2DClip.Get(reference) != null;
	}

	/// Shows a clip from its first frame. False (with a warning) when there is none of that name.
	bool Begin(StringView name)
	{
		let reference = scope String();
		let clip = FindReference(name, reference) ? Animation2DClip.Get(reference) : null;
		mCursor = default;
		mClip.Clear();
		mClipName.Clear();
		if (clip == null)
		{
			if (!name.IsEmpty)
				SpriteAssets.Warn(scope $"Animator2D on '{ObjectName}' has no clip '{name}'.");
			return false;
		}
		mClip.Set(reference);
		mClipName.Set(clip.name);
		mFired.Clear();
		mCursor.Start(clip, mFired);
		Collect(clip);
		return true;
	}

	void Collect(Animation2DClip clip)
	{
		for (let fired in mFired)
		{
			let pending = new Pending();
			if (clip.motion != null)
			{
				let source = clip.motion.events[fired.event];
				pending.name.Set(source.name);
				pending.value = source.value;
			}
			else
			{
				let source = clip.frames[fired.frame].events[fired.event];
				pending.name.Set(source.name);
				pending.value = source.value;
			}
			pending.clip.Set(clip.name);
			pending.frame = fired.frame;
			mPending.Add(pending);
		}
		mFired.Clear();
	}

	/// Plays a clip by name from its start; the clip already playing carries on unless it has finished. With a
	/// controller, enters the state of that name at once. The first frame's events arrive at the next update.
	public void Play(StringView name) => CrossFade(name, 0);

	/// With a controller: enters a Base Layer state by name, holding off other transitions for `seconds`, during which
	/// skeletal motions blend. Without one: Play, blending over `seconds` when both clips are skeletal.
	public void CrossFade(StringView stateName, float seconds = 0.15f)
	{
		if (!EnsureStarted())
			return;
		if (mController == null)
		{
			let reference = scope String();
			if (!FindReference(stateName, reference) || Animation2DClip.Get(reference) == null)
			{
				SpriteAssets.Warn(scope $"Animator2D on '{ObjectName}' has no clip '{stateName}'.");
				return;
			}
			if (reference == mClip && !mCursor.finished)
				return;
			let fade = Math.Max(seconds, 0);
			LeaveForFade(fade);
			Begin(stateName);
			StartFade(fade);
			// The editor's preview has no object to share.
			if (mDetached == null)
				NetworkSync.Animator2DChanged(mGameObject, 2, 0, (float)fade, stateName);
			Apply();
			return;
		}
		SyncController();
		let index = mController.FindState(stateName);
		if (index < 0 || mController.states[index].layer != 0)
		{
			SpriteAssets.Warn(scope $"Animator2D on '{ObjectName}' has no state '{stateName}'.");
			return;
		}
		EnterState(index, Math.Max(seconds, 0));
		TellState(seconds);
		Apply();
	}

	/// A state entered by a script or a transition is shared; the first one every machine enters by itself.
	void TellState(double fade)
	{
		if (mDetached == null)
			NetworkSync.Animator2DChanged(mGameObject, 1, mState, (float)Math.Max(fade, 0));
	}

	/// What Animator2DChanged sent, on another machine.
	public void ApplyRemote(int32 kind, int32 index, float value, StringView clip)
	{
		if (!EnsureStarted())
			return;
		if (kind == 2)
		{
			if (mController == null)
				CrossFade(clip, Math.Clamp(value, 0, 10));
			return;
		}
		if (mController == null)
			return;
		SyncController();
		if (kind == 0 && index >= 0 && index < mParameters.Count)
			mParameters[index] = value;
		else if (kind == 1 && index >= 0 && index < mController.states.Count && mController.states[index].layer == 0)
		{
			EnterState(index, Math.Clamp(value, 0, 10));
			Apply();
		}
	}

	/// Moves the playing clip to a time (1 is one pass) without firing events.
	public void Seek(float normalizedTime)
	{
		if (!EnsureStarted())
			return;
		let clip = Clip;
		if (clip == null || !normalizedTime.IsFinite)
			return;
		let mode = Mode(clip);
		mCursor.Seek(clip, mode, normalizedTime * clip.Length(mode));
		mStateTime = mCursor.elapsed;
		Apply();
	}

	/// Sets a controller parameter (a trigger stays set until a transition uses it). Unknown names are ignored.
	public void SetFloat(StringView name, float value)
	{
		let index = Parameter(name);
		if (index < 0 || mParameters[index] == value)
			return;
		mParameters[index] = value;
		if (mDetached == null)
			NetworkSync.Animator2DChanged(mGameObject, 0, index, value);
	}

	public float GetFloat(StringView name)
	{
		let index = Parameter(name);
		return index >= 0 ? mParameters[index] : 0;
	}

	int32 Parameter(StringView name)
	{
		if (!EnsureStarted() || mController == null)
			return -1;
		SyncController();
		let index = mController.FindParameter(name);
		return index < mParameters.Count ? index : -1;
	}

	void SyncController()
	{
		if (mController == null || mControllerRevision == mController.Revision)
			return;
		mControllerRevision = mController.Revision;
		while (mParameters.Count < mController.parameters.Count)
			mParameters.Add(mController.parameters[mParameters.Count].defaultValue);
		while (mParameters.Count > mController.parameters.Count)
			mParameters.PopBack();
		if (mState >= mController.states.Count)
			mState = -1;
	}

	/// Starts on first use while the scene plays. False in edit mode, where animators leave renderers alone.
	bool EnsureStarted()
	{
		if (mStarted)
			return true;
		if (mDetached == null && !mGameObject.Scene.IsPlaying)
			return false;
		mStarted = true;
		LoadController();
		if (mController == null)
		{
			StringView name = Settings.defaultClip.View;
			if (name.IsEmpty)
			{
				for (var entry in Settings.clips.View.Split(';'))
				{
					entry.Trim();
					name = entry;
					if (!name.IsEmpty)
						break;
				}
			}
			Begin(name);
		}
		else
		{
			let first = mController.DefaultStateOf(0);
			if (first >= 0)
				EnterState(first, 0);
		}
		Apply();
		return true;
	}

	void LoadController()
	{
		mControllerPath.Set(Settings.controller.View);
		mController = AnimatorController.Load(mControllerPath);
		mControllerRevision = -1;
		mParameters.Clear();
		mState = -1;
		mStateTime = mFade = mFadeDuration = 0;
		mOutgoing.Clear();
		SyncController();
	}

	void Tick(float seconds)
	{
		if (!EnsureStarted())
			return;
		if (Settings.controller.View != mControllerPath)
		{
			LoadController();
			if (mController != null && mController.DefaultStateOf(0) >= 0)
				EnterState(mController.DefaultStateOf(0), 0);
		}
		// The first frame shows for its whole duration from the first update, however early a script started it.
		let time = mTicked ? (double)Math.Max(seconds, 0) : 0;
		mTicked = true;
		if (mController != null)
			UpdateController(time);
		else if (let clip = Clip)
		{
			mFired.Clear();
			mCursor.Advance(clip, clip.loop, time * Math.Max(Settings.speed, 0), mFired);
			Collect(clip);
			FadeOn(time);
		}
		Apply();
		Dispatch();
	}

	/// Moves the state machine on, splitting the time at each exit time and transition end, so what happens does not
	/// depend on how the time is divided into updates.
	void UpdateController(double seconds)
	{
		SyncController();
		if (mState < 0 || mController.states[mState].layer != 0)
		{
			let first = mController.DefaultStateOf(0);
			if (first < 0)
				return;
			EnterState(first, 0);
		}
		// Only the machine that decides (the server, or the owner) moves between states; the others follow it.
		let decides = mDetached != null || NetworkSync.DrivesAnimator(mGameObject);
		var remaining = seconds;
		for (int transitions = 0; transitions < MaxTransitionsPerUpdate;)
		{
			SelectMotion();
			let fading = IsInTransition;
			if (!fading && decides && TakeTransition())
			{
				transitions++;
				continue;
			}
			if (!(remaining > 0))
				return;
			let rate = (double)Math.Max(Settings.speed, 0) * Math.Max(mController.states[mState].speed, 0);
			let clip = Clip;
			let mode = clip != null ? Mode(clip) : Animation2DLoop.Loop;
			let length = clip != null ? clip.Length(mode) : 1.0;
			// Real seconds until something can change the state.
			double until = double.MaxValue;
			if (fading)
				until = mFadeDuration - mFade;
			else if (rate > 0 && decides)
			{
				for (let transition in mController.transitions)
				{
					if (!Leaves(transition) || !transition.hasExitTime || !AllHold(transition))
						continue;
					let at = transition.exitTime * length;
					if (mode == .Once && at > length + Animation2DCursor.Epsilon)
						continue;
					let wait = (at - mCursor.elapsed) / rate;
					if (wait > 0)
						until = Math.Min(until, wait);
				}
			}
			let reaches = remaining >= until - Animation2DCursor.Epsilon;
			let step = reaches ? until : remaining;
			if (clip != null)
			{
				mFired.Clear();
				// At an exit time the next state takes over, so the old clip does not enter its next frame.
				mCursor.Advance(clip, mode, step * rate, mFired, reaches && !fading);
				Collect(clip);
			}
			else
				mCursor.elapsed += step * rate;
			mStateTime += step * rate;
			FadeOn(step);
			if (!reaches)
				return;
			remaining = Math.Max(remaining - step, 0);
			transitions++;
		}
	}

	/// A Base Layer transition that can leave the current state.
	bool Leaves(AnimatorController.Transition transition) =>
		mController.LayerOf(transition) == 0 && (transition.from == mState || (transition.from == -1 && transition.to != mState)) &&
		transition.to >= 0 && transition.to < mController.states.Count && mController.states[transition.to].layer == 0 &&
		(transition.hasExitTime || !transition.conditions.IsEmpty);

	bool AllHold(AnimatorController.Transition transition)
	{
		for (let condition in transition.conditions)
		{
			if (condition.parameter < 0 || condition.parameter >= mParameters.Count || !condition.Holds(mParameters[condition.parameter]))
				return false;
		}
		return true;
	}

	bool TakeTransition()
	{
		let clip = Clip;
		let length = clip != null ? clip.Length(Mode(clip)) : 1.0;
		for (let transition in mController.transitions)
		{
			if (!Leaves(transition) || !AllHold(transition))
				continue;
			if (transition.hasExitTime && mCursor.elapsed < transition.exitTime * length - Animation2DCursor.Epsilon)
				continue;
			// A trigger is used up by the transition it fires.
			for (let condition in transition.conditions)
			{
				if (condition.parameter < mController.parameters.Count && mController.parameters[condition.parameter].type == .Trigger)
					mParameters[condition.parameter] = 0;
			}
			EnterState(transition.to, Math.Max(transition.duration, 0));
			TellState(transition.duration);
			return true;
		}
		return false;
	}

	/// Fills mWeights with a blend tree's weights at the parameters' values.
	void Weigh(AnimatorController.BlendTree blend)
	{
		float Value(int32 index) => index >= 0 && index < mParameters.Count ? mParameters[index] : 0;
		blend.Weights(Value(blend.parameterX), Value(blend.parameterY), mWeights);
	}

	/// The clip a state plays now: its own, or the blend tree's motion with the most weight (the first on a tie).
	StringView MotionOf(AnimatorController.State state)
	{
		let blend = state.blend;
		if (blend == null || blend.motions.IsEmpty)
			return state.clip;
		Weigh(blend);
		int best = 0;
		for (int i = 1; i < mWeights.Count; i++)
		{
			if (mWeights[i] > mWeights[best])
				best = i;
		}
		return blend.motions[best].clip;
	}

	/// The skeletal motions playing now: the clip, or every skeletal motion of the state's blend tree with weight, each
	/// at the same point of its pass. None for a frame clip.
	void CurrentLayers(Motion2DLayers into)
	{
		into.Clear();
		let clip = Clip;
		if (clip == null || clip.motion == null)
			return;
		let mode = Mode(clip);
		let blend = mController != null && mState >= 0 && mState < mController.states.Count ? mController.states[mState].blend : null;
		if (blend != null)
		{
			let passes = mCursor.elapsed / clip.Length(mode);
			Weigh(blend);
			let reference = scope String();
			for (int i < Math.Min(mWeights.Count, blend.motions.Count))
			{
				if (!(mWeights[i] > 0) || !FindReference(blend.motions[i].clip, reference))
					continue;
				let other = Animation2DClip.Get(reference);
				if (other == null || other.motion == null)
					continue;
				let otherMode = Mode(other);
				into.Add(reference, otherMode, reference == mClip ? mCursor.elapsed : passes * other.Length(otherMode), mWeights[i]);
			}
			if (into.Count > 0)
				return;
		}
		into.Add(mClip, mode, mCursor.elapsed, 1);
	}

	/// Before the clip changes: remembers the skeletal motions a fade of `seconds` leaves. A fade interrupted by
	/// another leaves the motions it was going to; its older pose is dropped.
	void LeaveForFade(double seconds)
	{
		mOutgoing.Clear();
		mOutPasses = mOutRate = 0;
		let clip = Clip;
		if (!(seconds > 0) || clip == null || clip.motion == null)
			return;
		CurrentLayers(mOutgoing);
		let length = clip.Length(Mode(clip));
		mOutPasses = mCursor.elapsed / length;
		let stateSpeed = mController != null && mState >= 0 && mState < mController.states.Count ? Math.Max(mController.states[mState].speed, 0) : 1;
		mOutRate = stateSpeed / length;
	}

	/// After the clip changed. Without a controller only a fade between skeletal motions lasts.
	void StartFade(double seconds)
	{
		let clip = Clip;
		if (clip == null || clip.motion == null)
			mOutgoing.Clear();
		mFade = 0;
		mFadeDuration = mController != null || mOutgoing.Count > 0 ? seconds : 0;
	}

	/// Moves a fade on; the motions fading out keep playing while it lasts.
	void FadeOn(double seconds)
	{
		if (mFade < mFadeDuration)
			mOutPasses += Math.Min(seconds, mFadeDuration - mFade) * mOutRate * Math.Max(Settings.speed, 0);
		mFade += seconds;
	}

	void EnterState(int32 index, double fade)
	{
		LeaveForFade(fade);
		mState = index;
		mStateTime = 0;
		Begin(MotionOf(mController.states[index]));
		StartFade(fade);
	}

	/// Follows a blend tree to another motion at the same point of its pass, without firing events.
	void SelectMotion()
	{
		let state = mController.states[mState];
		if (state.blend == null)
			return;
		let reference = scope String();
		if (!FindReference(MotionOf(state), reference) || reference == mClip)
			return;
		let old = Clip;
		let passes = mCursor.elapsed / (old != null ? old.Length(Mode(old)) : 1.0);
		let clip = Animation2DClip.Get(reference);
		if (clip == null)
			return;
		mClip.Set(reference);
		mClipName.Set(clip.name);
		let mode = Mode(clip);
		mCursor.Seek(clip, mode, passes * clip.Length(mode));
	}

	/// Hands the motions playing to the object's Skeleton2D.
	void ApplyMotion()
	{
		if (!mGameObject.HasComponent<Skeleton2D>())
		{
			if (!mWarnedSkeleton)
				Log.Warning(scope $"Animator2D on '{ObjectName}' needs a Skeleton2D to show its skeletal clips.");
			mWarnedSkeleton = true;
			return;
		}
		CurrentLayers(mLayers);
		let outgoing = OutgoingLayers(let fade);
		mGameObject.GetComponent<Skeleton2D>().Runtime.SetAnimation(mLayers, outgoing, fade);
		mDrivesSkeleton = true;
	}

	/// The skeletal motions a running fade leaves, brought up to where they are now, and how far the fade is. Null
	/// (and 1) without such a fade.
	Motion2DLayers OutgoingLayers(out float fade)
	{
		fade = 1;
		if (!IsInTransition || mOutgoing.Count == 0)
			return null;
		for (int i < mOutgoing.Count)
		{
			let layer = mOutgoing[i];
			if (let clip = Animation2DClip.Get(layer.reference))
				layer.time = mOutPasses * clip.Length(layer.mode);
		}
		fade = (float)(mFade / mFadeDuration);
		return mOutgoing;
	}

	/// Gives a skeleton this animator was animating its unanimated pose back.
	void LeaveSkeleton()
	{
		if (mDrivesSkeleton && !mGameObject.IsDestroyed && mGameObject.HasComponent<Skeleton2D>())
			mGameObject.GetComponent<Skeleton2D>().Runtime.ClearAnimation();
		mDrivesSkeleton = false;
	}

	/// Writes the frame showing onto the object's SpriteRenderer, or the motions playing onto its Skeleton2D.
	void Apply()
	{
		let clip = Clip;
		if (mDetached != null || clip == null)
			return;
		if (clip.motion != null)
		{
			ApplyMotion();
			return;
		}
		LeaveSkeleton();
		if (mCursor.step >= clip.Steps(Mode(clip)))
			return;
		if (!mGameObject.HasComponent<SpriteRenderer>())
		{
			if (!mWarnedRenderer)
				Log.Warning(scope $"Animator2D on '{ObjectName}' needs a SpriteRenderer to show its frames.");
			mWarnedRenderer = true;
			return;
		}
		ref SpriteRendererData data = ref *mGameObject.GetComponent<SpriteRendererData>();
		if (!mHasBase)
		{
			mBase = data;
			mHasBase = true;
		}
		let frame = clip.frames[clip.FrameAt(mCursor.step)];
		static void Put(ref SharedString target, StringView text)
		{
			if (target.View != text)
				target = .(text);
		}
		if (frame.image.IsEmpty)
		{
			data.texture = mBase.texture;
			data.region = mBase.region;
			data.sourceSize = mBase.sourceSize;
			Put(ref data.sheet, frame.sheet);
			data.regionId = (int32)frame.region;
			Put(ref data.regionName, frame.regionName);
			data.overridePivot = frame.hasPivot || mBase.overridePivot;
		}
		else
		{
			Put(ref data.texture, frame.image);
			data.region = .(0, 0, 0, 0);
			data.sourceSize = .Zero;
			data.sheet = default;
			data.regionId = 0;
			data.regionName = default;
			data.overridePivot = mBase.overridePivot;
		}
		data.pivot = frame.hasPivot ? frame.pivot : mBase.pivot;
	}

	void Stop()
	{
		if (mHasBase && !mGameObject.IsDestroyed && mGameObject.HasComponent<SpriteRenderer>())
		{
			ref SpriteRendererData data = ref *mGameObject.GetComponent<SpriteRendererData>();
			data.texture = mBase.texture;
			data.region = mBase.region;
			data.sourceSize = mBase.sourceSize;
			data.pivot = mBase.pivot;
			data.sheet = mBase.sheet;
			data.regionId = mBase.regionId;
			data.regionName = mBase.regionName;
			data.overridePivot = mBase.overridePivot;
		}
		if (mDetached == null)
			LeaveSkeleton();
		mOutgoing.Clear();
		mOutPasses = mOutRate = 0;
		OwnerPlays = false;
		mHasBase = mWarnedRenderer = mWarnedSkeleton = mStarted = mTicked = false;
		mController = null;
		mControllerPath.Clear();
		mParameters.Clear();
		mState = -1;
		mStateTime = mFade = mFadeDuration = 0;
		mClip.Clear();
		mClipName.Clear();
		mCursor = default;
		ClearAndDeleteItems!(mPending);
	}

	/// A preview's events since the last call, each "clip:frame:name value", appended in playback order.
	void TakeEvents(List<String> output)
	{
		for (let pending in mPending)
			output.Add(new $"{pending.clip}:{pending.frame}:{pending.name} {pending.value}");
		ClearAndDeleteItems!(mPending);
	}

	/// Calls OnAnimationEvent for the events passed, in order. A callback may play something else, or remove this
	/// component, so nothing of this state is touched once the calls begin.
	void Dispatch()
	{
		// A preview keeps them for TakeEvents.
		if (mPending.IsEmpty || mDetached != null)
			return;
		let events = scope List<Pending>();
		defer { ClearAndDeleteItems!(events); }
		events.AddRange(mPending);
		mPending.Clear();
		let gameObject = mGameObject;
		let components = scope List<Component>();
		for (let pending in events)
		{
			AnimationEvent info = .() { name = pending.name, value = pending.value, clip = pending.clip, frame = pending.frame };
			components.Clear();
			components.AddRange(gameObject.Components);
			for (let component in components)
			{
				if (gameObject.IsDestroyed || !gameObject.ActiveInHierarchy)
					return;
				if (gameObject.Components.Contains(component) && component.Enabled)
					component.OnAnimationEvent(info);
			}
		}
	}
}
