using System;
using System.Collections;

namespace Tallow;

/// D10: the picture a clip frame shows, for the editor's previews.
class Animation2DLook
{
	public bool valid;
	/// The picture, as Assets names it.
	public String picture = new .() ~ delete _;
	/// Texels, bottom-left origin, in the picture.
	public SpriteRect rect;
	public int32 imageWidth, imageHeight;
	/// The frame's own pivot, else the sheet region's, else the middle (a renderer's pivot is not known here).
	public Vector2 pivot;
	/// Why nothing can be shown, or a warning about the reference.
	public String message = new .() ~ delete _;

	static Dictionary<String, (int32 width, int32 height)> sSizes = new .() ~ DeleteDictionaryAndKeys!(_);
	static int sRevision;

	/// A picture's size in texels, read once until the sprite caches are dropped.
	static (int32 width, int32 height) PictureSize(StringView picture)
	{
		if (sRevision != SpriteAssets.Revision)
		{
			sRevision = SpriteAssets.Revision;
			for (let key in sSizes.Keys) delete key;
			sSizes.Clear();
		}
		if (sSizes.TryGetValueAlt(picture, let known))
			return known;
		int32 width = 0, height = 0;
		let data = Native.tn_image_load(Assets.ResolvePath(picture, .. scope .()).CStr(), &width, &height);
		if (data != null)
			Native.tn_image_free(data);
		else
			width = height = 0;
		sSizes[new String(picture)] = (width, height);
		return (width, height);
	}

	public void Clear()
	{
		valid = false;
		picture.Clear();
		message.Clear();
		rect = default;
		imageWidth = imageHeight = 0;
		pivot = .(0.5f, 0.5f);
	}

	/// Fills this from a frame; false when there is nothing to show.
	public bool Resolve(Animation2DFrame frame)
	{
		Clear();
		if (frame == null)
			return false;
		if (frame.image.IsEmpty)
		{
			SpriteRefStatus status = SpriteAssets.ResolveRegion(frame.sheet, frame.region, frame.regionName, let source, message);
			if (source.valid)
			{
				SpriteAssets.PicturePath(frame.sheet, picture);
				rect = source.rect;
				imageWidth = source.imageWidth;
				imageHeight = source.imageHeight;
				pivot = source.pivot;
				valid = true;
			}
			else if (message.IsEmpty)
				message.AppendF("{}: the region cannot be drawn ({}).", frame.sheet, status);
		}
		else
		{
			let size = PictureSize(frame.image);
			if (size.width > 0)
			{
				picture.Set(frame.image);
				imageWidth = size.width;
				imageHeight = size.height;
				rect = .(0, 0, size.width, size.height);
				valid = true;
			}
			else
				message.AppendF("Could not read the picture {}.", frame.image);
		}
		if (frame.hasPivot)
			pivot = frame.pivot;
		return valid;
	}
}

/// D10: an Animator2D run without a scene object, for the editor's state and blend preview. It is the runtime's own
/// state machine, so states, transitions, blend trees and events behave as in play; nothing in the scene changes.
class Animator2DPreview
{
	/// The most events kept.
	public const int MaxLog = 64;

	Animator2DData mData;
	Animator2DState mState ~ delete _;
	/// "clip:frame:name value", oldest first.
	public List<String> events = new .() ~ DeleteContainerAndItems!(_);
	/// Counts every event, also those dropped from `events`.
	public int EventCount { get; private set; }

	public bool IsRunning => mState != null;
	public AnimatorController Controller => mState?.Controller;
	public StringView CurrentState => mState != null ? mState.CurrentState : "";
	public int32 CurrentStateIndex => mState != null ? mState.CurrentStateIndex : -1;
	public StringView CurrentClip => mState != null ? mState.CurrentClip : "";
	public int32 CurrentFrame => mState != null ? mState.CurrentFrame : -1;
	public float StateTime => mState != null ? mState.StateTime : 0;
	public float NormalizedTime => mState != null ? mState.NormalizedTime : 0;
	public bool IsInTransition => mState != null && mState.IsInTransition;
	public bool IsFinished => mState != null && mState.IsFinished;

	/// The frame showing, or null. Only valid until the clip cache is next dropped.
	public Animation2DFrame Frame
	{
		get
		{
			if (mState == null)
				return null;
			let clip = mState.[Friend]Clip;
			let frame = CurrentFrame;
			return clip != null && frame >= 0 ? clip.frames[frame] : null;
		}
	}

	/// Whether the clip playing now is a skeletal motion.
	public bool IsSkeletal => mState != null && mState.[Friend]Clip != null && mState.[Friend]Clip.motion != null;

	Motion2DLayers mCurrent = new .() ~ delete _;
	Motion2DLayers mPrevious = new .() ~ delete _;
	Rig2DPose mFadePose = new .() ~ delete _;
	Rig2DPose mLayerPose = new .() ~ delete _;
	float mPoseFade = 1;

	/// D11a4: the pose a Skeleton2D of `rig` shows for the motions playing now, mixed and solved as the runtime does
	/// without any script change. False for a frame clip.
	public bool SkeletalPose(Rig2D rig, Rig2DPose into)
	{
		if (rig == null || !IsSkeletal)
			return false;
		mState.[Friend]CurrentLayers(mCurrent);
		mPrevious.Set(mState.[Friend]OutgoingLayers(out mPoseFade));
		into.Reset(rig);
		Motion2DLayers.Blend(rig, mCurrent, mPrevious, mPoseFade, into, mFadePose, mLayerPose);
		if (let motion = Motion2DLayers.Leading(mCurrent, mPrevious, mPoseFade, let time))
			motion.ApplyOrder(rig, into, time);
		into.Solve(rig);
		return true;
	}

	/// The attachment a slot shows in the pose the last SkeletalPose resolved, in `skin` ("" the default), or null.
	public Rig2DAttachment SkeletalAttachment(Rig2D rig, StringView skin, int32 slot)
	{
		let data = rig.slots[slot];
		StringView name = data.attachment;
		if (let motion = Motion2DLayers.Leading(mCurrent, mPrevious, mPoseFade, let time))
		{
			if (motion.AttachmentAt(data.name, time, let keyed))
				name = keyed;
		}
		return rig.FindAttachment(rig.FindSkin(skin), slot, name);
	}

	public void Stop()
	{
		DeleteAndNullify!(mState);
		mCurrent.Clear();
		mPrevious.Clear();
		mData = .();
		ClearAndDeleteItems!(events);
		EventCount = 0;
	}

	/// Starts over with an Animator2D's settings: a clip list, and a controller or "" to play clips directly.
	public bool Start(StringView clips, StringView controller, StringView defaultClip, String error)
	{
		error.Clear();
		Stop();
		mData.clips = .(clips);
		mData.controller = .(controller);
		mData.defaultClip = .(defaultClip);
		if (!controller.IsEmpty && AnimatorController.Load(controller) == null)
		{
			error.AppendF("Could not load the controller {}.", controller);
			return false;
		}
		mState = new Animator2DState();
		mState.[Friend]mDetached = &mData;
		Update(0);
		if (CurrentClip.IsEmpty)
		{
			error.Set(controller.IsEmpty ? "There is no clip to play: name .tanim2d files or sheet animations." :
				"The controller's first state has no clip among these.");
			// The state machine can still be looked at and moved to another state.
			return !controller.IsEmpty;
		}
		return true;
	}

	void Collect()
	{
		let before = events.Count;
		mState.[Friend]TakeEvents(events);
		EventCount += events.Count - before;
		while (events.Count > MaxLog)
		{
			delete events[0];
			events.RemoveAt(0);
		}
	}

	/// Moves the preview `seconds` on, as a frame update does. The first update shows the first frame.
	public void Update(float seconds)
	{
		if (mState == null)
			return;
		mState.[Friend]Tick(seconds);
		Collect();
	}

	public void SetSpeed(float speed) => mData.speed = speed;

	public float GetFloat(StringView name) => mState != null ? mState.GetFloat(name) : 0;

	public bool SetFloat(StringView name, float value)
	{
		let controller = Controller;
		if (controller == null || controller.FindParameter(name) < 0)
			return false;
		mState.SetFloat(name, value);
		return true;
	}

	/// With a controller: goes to a state. Without one: plays a clip. False when there is none of that name.
	public bool Play(StringView name, float fade = 0)
	{
		if (mState == null)
			return false;
		let controller = Controller;
		if (controller != null)
		{
			let index = controller.FindState(name);
			if (index < 0 || controller.states[index].layer != 0)
				return false;
		}
		else if (!mState.HasClip(name))
			return false;
		mState.CrossFade(name, fade);
		Collect();
		return true;
	}

	public void Seek(float normalizedTime)
	{
		if (mState != null)
			mState.Seek(normalizedTime);
	}

	/// The weight of each motion of the current state's blend tree at the parameters' values; empty without one.
	public void BlendWeights(List<float> weights)
	{
		weights.Clear();
		let controller = Controller;
		let index = CurrentStateIndex;
		if (controller == null || index < 0 || index >= controller.states.Count)
			return;
		let blend = controller.states[index].blend;
		if (blend == null)
			return;
		float Value(int32 parameter) => parameter >= 0 && parameter < controller.parameters.Count ?
			GetFloat(controller.parameters[parameter].name) : 0;
		blend.Weights(Value(blend.parameterX), Value(blend.parameterY), weights);
	}

	/// The Base Layer transitions that can leave the current state, one line each: where to, what each condition and
	/// exit time need, and whether it holds now.
	public void DescribeTransitions(List<String> output)
	{
		let controller = Controller;
		let index = CurrentStateIndex;
		if (controller == null || index < 0)
			return;
		for (let transition in controller.transitions)
		{
			if (!mState.[Friend]Leaves(transition))
				continue;
			let line = new String();
			line.AppendF("{} -> {}", transition.from < 0 ? "Any" : (StringView)controller.states[transition.from].name,
				controller.states[transition.to].name);
			bool ready = true;
			for (let condition in transition.conditions)
			{
				if (condition.parameter < 0 || condition.parameter >= controller.parameters.Count)
				{
					ready = false;
					line.Append(", unknown parameter");
					continue;
				}
				let parameter = controller.parameters[condition.parameter];
				let holds = condition.Holds(GetFloat(parameter.name));
				ready &= holds;
				line.AppendF(", {}", parameter.name);
				switch (condition.mode)
				{
				case .If: line.Append(parameter.type == .Trigger ? "" : " is true");
				case .IfNot: line.Append(" is false");
				case .Greater: line.AppendF(" > {}", condition.threshold);
				case .Less: line.AppendF(" < {}", condition.threshold);
				case .Equals: line.AppendF(" = {}", condition.threshold);
				case .NotEqual: line.AppendF(" != {}", condition.threshold);
				}
				line.Append(holds ? " (yes)" : " (no)");
			}
			if (transition.hasExitTime)
			{
				let clip = mState.[Friend]Clip;
				let length = clip != null ? clip.Length(mState.[Friend]Mode(clip)) : 1.0;
				let reached = mState.[Friend]mCursor.elapsed >= transition.exitTime * length - Animation2DCursor.Epsilon;
				ready &= reached;
				line.AppendF(", exit {} ({})", transition.exitTime, reached ? "yes" : "no");
			}
			if (ready)
				line.Append(IsInTransition ? " : waiting for the transition to end" : " : ready");
			output.Add(line);
		}
	}
}
