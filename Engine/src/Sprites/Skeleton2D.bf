using System;
using System.Collections;

namespace Tallow;

/// A Skeleton2D's settings, in its entity; Skeleton2D is the handle.
[Component, HandleData]
struct Skeleton2DData
{
	[HideInInspector]
	public int32 schemaVersion = 1;
	/// A 2D rig (.trig2d), relative to the project.
	public SharedString rig = default;
	/// The skin shown; empty shows the rig's default skin. An attachment the skin lacks comes from the default skin.
	public SharedString skin = default;
	/// Multiplies every slot's colour. An alpha below 1 makes it see-through.
	public Color color = .White;
	/// The sorting layer's rank (0 is the default layer, lower draws first).
	public int32 sortingLayer = 0;
	/// Draw order within the sorting layer, then by camera depth. Signed. The rig's slots keep their own order.
	public int32 sortingOrder = 0;
	/// When the object's position is quantized to the camera's pixel grid.
	public SpriteSnapMode pixelSnapping = .Inherit;
	/// The pictures' sampling, or the .import options' own.
	public SpriteFilter textureFilter = .Inherit;

	// What NetworkSync last saw of these settings.
	LookSeen mSeen = default;

	public this() { }
}

/// D11a: the skeletal motions a skeleton shows together, each with its seconds into playback and its weight.
class Motion2DLayers
{
	public class Layer
	{
		/// A .tmotion2d relative to the project.
		public String reference = new .() ~ delete _;
		public Animation2DLoop mode;
		public double time;
		public float weight;
	}

	/// Kept and reused beyond Count.
	List<Layer> mLayers = new .() ~ DeleteContainerAndItems!(_);
	public int Count { get; private set; }

	public Layer this[int index] => mLayers[index];

	public void Clear() => Count = 0;

	public void Add(StringView reference, Animation2DLoop mode, double time, float weight)
	{
		if (Count == mLayers.Count)
			mLayers.Add(new .());
		let layer = mLayers[Count++];
		layer.reference.Set(reference);
		layer.mode = mode;
		layer.time = time;
		layer.weight = weight;
	}

	public void Set(Motion2DLayers other)
	{
		Clear();
		if (other == null)
			return;
		for (int i < other.Count)
			Add(other[i].reference, other[i].mode, other[i].time, other[i].weight);
	}

	/// The weighted mix of these motions over a freshly reset pose; `layerPose` is scratch.
	void Mix(Rig2D rig, Rig2DPose into, Rig2DPose layerPose)
	{
		float total = 0;
		for (int i < Count)
		{
			let layer = this[i];
			let motion = Animation2DClip.Get(layer.reference)?.motion;
			if (motion == null || !(layer.weight > 0))
				continue;
			let time = motion.SampleTime(layer.mode, layer.time);
			let first = total == 0;
			total += layer.weight;
			if (first)
			{
				motion.ApplyPose(rig, into, time);
				continue;
			}
			layerPose.Reset(rig);
			motion.ApplyPose(rig, layerPose, time);
			into.Blend(layerPose, layer.weight / total);
		}
	}

	/// Mixes `current`, during a fade with the share `1 - fade` of `previous`, over a freshly reset pose. Bone locals,
	/// IK targets and constraint weights only: draw order follows `Leading` and the constraints are not solved.
	/// `fadePose` and `layerPose` are scratch.
	public static void Blend(Rig2D rig, Motion2DLayers current, Motion2DLayers previous, float fade, Rig2DPose into,
		Rig2DPose fadePose, Rig2DPose layerPose)
	{
		if (previous.Count > 0)
		{
			previous.Mix(rig, into, layerPose);
			fadePose.Reset(rig);
			current.Mix(rig, fadePose, layerPose);
			into.Blend(fadePose, fade);
		}
		else
			current.Mix(rig, into, layerPose);
	}

	/// The motion that decides attachments and draw order, which cannot be mixed: the heaviest of the playing ones, or
	/// of the fading ones until a fade is half done.
	public static Motion2D Leading(Motion2DLayers current, Motion2DLayers previous, float fade, out float time)
	{
		time = 0;
		let layers = previous.Count > 0 && fade < 0.5f ? previous : current;
		Motion2D leading = null;
		float most = 0;
		for (int i < layers.Count)
		{
			let layer = layers[i];
			if (!(layer.weight > most))
				continue;
			let motion = Animation2DClip.Get(layer.reference)?.motion;
			if (motion == null)
				continue;
			leading = motion;
			most = layer.weight;
			time = motion.SampleTime(layer.mode, layer.time);
		}
		return leading;
	}
}

/// D11: draws a 2D skeletal rig in the object's XY plane (rig units / the rig's pixels per unit = metres), unlit, and
/// lets scripts pose it, steer its IK, swap skins and attachments and reorder its slots. An Animator2D playing
/// `.tmotion2d` clips animates it, and a script's changes override the animation. See
/// docs/2d-suite/evidence/d11/runtime.md and d11a/animation.md.
[Component, HandleFields]
struct Skeleton2D : ComponentHandle<Skeleton2DData>
{
	/// What the skeleton keeps between calls, made the first time it is asked for.
	public Skeleton2DState Runtime
	{
		get
		{
			CheckValid();
			let state = ComponentState<Skeleton2DState>.Make(mGameObject.Scene.World, mGameObject.Entity);
			state.[Friend]mGameObject = mGameObject;
			return state;
		}
	}

	// Each member is documented on Skeleton2DState.
	public Rig2D Rig => Runtime.Rig;
	public bool SetBonePosition(StringView bone, Vector2 position) => Runtime.SetBonePosition(bone, position);
	public bool SetBoneRotation(StringView bone, float degrees) => Runtime.SetBoneRotation(bone, degrees);
	public bool SetBoneScale(StringView bone, Vector2 scale) => Runtime.SetBoneScale(bone, scale);
	public bool ResetBone(StringView bone) => Runtime.ResetBone(bone);
	public bool SetIKTarget(StringView constraint, Vector2 point) => Runtime.SetIKTarget(constraint, point);
	public bool ClearIKTarget(StringView constraint) => Runtime.ClearIKTarget(constraint);
	public bool SetConstraintWeight(StringView constraint, float weight) => Runtime.SetConstraintWeight(constraint, weight);
	public void ResetPose() => Runtime.ResetPose();
	public bool SetAttachment(StringView slot, StringView attachment) => Runtime.SetAttachment(slot, attachment);
	public bool ResetAttachment(StringView slot) => Runtime.ResetAttachment(slot);
	public bool MoveSlot(StringView slot, int32 index) => Runtime.MoveSlot(slot, index);
	public void ResetDrawOrder() => Runtime.ResetDrawOrder();
	public Rig2D Evaluate() => Runtime.Evaluate();
	public bool BonePosition(StringView bone, out Vector2 position) => Runtime.BonePosition(bone, out position);
	public bool BoneWorldPosition(StringView bone, out Vector3 position) => Runtime.BoneWorldPosition(bone, out position);
	public Vector2 WorldToRig(Vector3 world) => Runtime.WorldToRig(world);
	/// The world box of the posed attachments shown; invalid when nothing is.
	public Bounds WorldBounds => Runtime.WorldBounds;

	/// When play stops: poses, skins' attachment changes and draw order go back to what is authored.
	public static void StopAll(Scene scene)
	{
		for (let (entity, state) in ComponentState<Skeleton2DState>.In(scene.World, .. scope .()))
			state.Reset();
	}

	static void OnRemove(void* world, uint64 entity) => ComponentState<Skeleton2DState>.Release(world, entity);
}

/// What a Skeleton2D keeps between calls: the motions an animator plays and the changes scripts made to the pose. The
/// changes are kept by name, so they hold across a skin change or a reload of the rig; a name the rig no longer has
/// does nothing.
class Skeleton2DState
{
	struct BoneChange
	{
		public Vector2? position;
		public float? rotation;
		public Vector2? scale;
	}

	class SlotMove
	{
		public String slot = new .() ~ delete _;
		public int32 index;
	}

	GameObject mGameObject;
	Dictionary<String, BoneChange> mBones = new .() ~ DeleteDictionaryAndKeys!(_);
	Dictionary<String, Vector2> mTargets = new .() ~ DeleteDictionaryAndKeys!(_);
	Dictionary<String, float> mWeights = new .() ~ DeleteDictionaryAndKeys!(_);
	Dictionary<String, String> mAttachments = new .() ~ DeleteDictionaryAndKeysAndValues!(_);
	/// Applied in order.
	List<SlotMove> mMoves = new .() ~ DeleteContainerAndItems!(_);
	Rig2DPose mPose = new .() ~ delete _;
	Motion2DLayers mCurrent = new .() ~ delete _;
	/// The motions fading out, and how far the fade to the current ones is.
	Motion2DLayers mPrevious = new .() ~ delete _;
	float mFade = 1;
	Rig2DPose mFadePose = new .() ~ delete _;
	Rig2DPose mLayerPose = new .() ~ delete _;

	ref Skeleton2DData Settings
	{
		[Inline]
		get => ref *mGameObject.GetComponent<Skeleton2DData>();
	}

	/// The rig, or null when it cannot be loaded. Valid only until the asset caches are next dropped.
	public Rig2D Rig => Rig2D.Get(Settings.rig.View);

	/// The pose the last Evaluate resolved.
	public Rig2DPose Pose => mPose;

	/// The motions playing, and those fading out.
	public Motion2DLayers Animation => mCurrent;
	public Motion2DLayers FadingAnimation => mPrevious;
	/// 0 to 1 from the fading motions to the playing ones; 1 without a fade.
	public float AnimationFade => mPrevious.Count > 0 ? mFade : 1;

	/// Sets what Evaluate shows (Animator2D does this each update): `current` blended by weight, and during a fade the
	/// share `1 - fade` of `previous`.
	public void SetAnimation(Motion2DLayers current, Motion2DLayers previous = null, float fade = 1)
	{
		mCurrent.Set(current);
		mPrevious.Set(fade < 1 ? previous : null);
		mFade = Math.Clamp(fade, 0, 1);
	}

	public void ClearAnimation() => SetAnimation(null);

	/// Resolves the pose from the setup pose, the animation, the changes made (which override it) and the constraints.
	/// Null (the pose is stale) without a rig.
	public Rig2D Evaluate()
	{
		let rig = Rig;
		if (rig == null)
			return null;
		let skin = Settings.skin.View;
		if (!skin.IsEmpty && rig.FindSkin(skin) == null)
			SpriteAssets.Warn(scope $"{mGameObject.Name}: {Settings.rig.View} has no skin '{skin}'; the default skin is shown.");
		mPose.Reset(rig);
		Motion2DLayers.Blend(rig, mCurrent, mPrevious, mFade, mPose, mFadePose, mLayerPose);
		for (let (name, change) in mBones)
		{
			let bone = rig.FindBone(name);
			if (bone < 0)
				continue;
			var pose = ref mPose.local[bone];
			if (change.position != null)
			{
				pose.x = change.position.Value.x;
				pose.y = change.position.Value.y;
			}
			if (change.rotation != null)
				pose.rotation = change.rotation.Value;
			if (change.scale != null)
			{
				pose.scaleX = change.scale.Value.x;
				pose.scaleY = change.scale.Value.y;
			}
		}
		for (let (name, point) in mTargets)
		{
			let constraint = rig.FindConstraint(name);
			if (constraint >= 0)
				mPose.targets[constraint] = point;
		}
		for (let (name, weight) in mWeights)
		{
			let constraint = rig.FindConstraint(name);
			if (constraint >= 0)
				mPose.weights[constraint] = weight;
		}
		if (let motion = Motion2DLayers.Leading(mCurrent, mPrevious, mFade, let time))
			motion.ApplyOrder(rig, mPose, time);
		for (let move in mMoves)
		{
			let slot = rig.FindSlot(move.slot);
			if (slot >= 0)
				mPose.MoveSlot(slot, move.index);
		}
		mPose.Solve(rig);
		return rig;
	}

	/// The attachment a slot of this rig shows now (the skin's, else the default skin's), or null. A script's choice
	/// overrides the animation's.
	public Rig2DAttachment Attachment(Rig2D rig, int32 slot)
	{
		let data = rig.slots[slot];
		StringView name = data.attachment;
		if (let motion = Motion2DLayers.Leading(mCurrent, mPrevious, mFade, let time))
		{
			if (motion.AttachmentAt(data.name, time, let keyed))
				name = keyed;
		}
		if (mAttachments.TryGetValueAlt(StringView(data.name), let chosen))
			name = chosen;
		return rig.FindAttachment(rig.FindSkin(Settings.skin.View), slot, name);
	}

	bool Change(StringView bone, out BoneChange* change)
	{
		change = null;
		let rig = Rig;
		if (rig == null || rig.FindBone(bone) < 0)
			return false;
		if (mBones.TryAddAlt(bone, let key, out change))
		{
			*key = new String(bone);
			*change = default;
		}
		return true;
	}

	/// Replaces a bone's local position, in rig units from its parent. False for an unknown bone or a bad number.
	public bool SetBonePosition(StringView bone, Vector2 position)
	{
		if (!position.x.IsFinite || !position.y.IsFinite)
			return false;
		if (!Change(bone, let change))
			return false;
		change.position = position;
		return true;
	}

	/// Replaces a bone's local rotation, in degrees counterclockwise. Constraints still apply.
	public bool SetBoneRotation(StringView bone, float degrees)
	{
		if (!degrees.IsFinite)
			return false;
		if (!Change(bone, let change))
			return false;
		change.rotation = degrees;
		return true;
	}

	/// Replaces a bone's local scale.
	public bool SetBoneScale(StringView bone, Vector2 scale)
	{
		if (!scale.x.IsFinite || !scale.y.IsFinite)
			return false;
		if (!Change(bone, let change))
			return false;
		change.scale = scale;
		return true;
	}

	/// Gives a bone its setup position, rotation and scale back. False when it had not been changed.
	public bool ResetBone(StringView bone)
	{
		if (!(mBones.GetAndRemoveAlt(bone) case .Ok(let pair)))
			return false;
		delete pair.key;
		return true;
	}

	bool IsKind(StringView constraint, bool ikOnly)
	{
		let rig = Rig;
		if (rig == null)
			return false;
		let index = rig.FindConstraint(constraint);
		return index >= 0 && (!ikOnly || rig.constraints[index].kind == .IK);
	}

	static void Set<T>(Dictionary<String, T> values, StringView name, T value)
	{
		if (values.TryAddAlt(name, let key, let slot))
			*key = new String(name);
		*slot = value;
	}

	static bool Remove<T>(Dictionary<String, T> values, StringView name)
	{
		if (!(values.GetAndRemoveAlt(name) case .Ok(let pair)))
			return false;
		delete pair.key;
		return true;
	}

	/// Makes an IK constraint reach for a point in rig units (see WorldToRig) instead of its target bone.
	public bool SetIKTarget(StringView constraint, Vector2 point)
	{
		if (!point.x.IsFinite || !point.y.IsFinite || !IsKind(constraint, true))
			return false;
		Set(mTargets, constraint, point);
		return true;
	}

	/// Lets an IK constraint follow its target bone again. False when no point had been set.
	public bool ClearIKTarget(StringView constraint) => Remove(mTargets, constraint);

	/// Scales a constraint's effect, 0 (off) to 1 (as authored); clamped.
	public bool SetConstraintWeight(StringView constraint, float weight)
	{
		if (!weight.IsFinite || !IsKind(constraint, false))
			return false;
		Set(mWeights, constraint, Math.Clamp(weight, 0, 1));
		return true;
	}

	/// Drops every bone change, IK point and constraint weight. Attachments and draw order are kept.
	public void ResetPose()
	{
		for (let key in mBones.Keys)
			delete key;
		mBones.Clear();
		for (let key in mTargets.Keys)
			delete key;
		mTargets.Clear();
		for (let key in mWeights.Keys)
			delete key;
		mWeights.Clear();
	}

	/// Shows an attachment in a slot, or nothing for "". False for an unknown slot, or a name no skin has for it. The
	/// choice holds across skin changes: each skin shows its own attachment of that name.
	public bool SetAttachment(StringView slot, StringView attachment)
	{
		let rig = Rig;
		if (rig == null)
			return false;
		let index = rig.FindSlot(slot);
		if (index < 0)
			return false;
		bool known = attachment.IsEmpty;
		for (let skin in rig.skins)
			known |= skin.Find(index, attachment) != null;
		if (!known)
			return false;
		if (mAttachments.TryAddAlt(slot, let key, let value))
		{
			*key = new String(slot);
			*value = new String();
		}
		(*value).Set(attachment);
		return true;
	}

	/// Shows the slot's setup attachment again. False when it had not been changed.
	public bool ResetAttachment(StringView slot)
	{
		if (!(mAttachments.GetAndRemoveAlt(slot) case .Ok(let pair)))
			return false;
		delete pair.key;
		delete pair.value;
		return true;
	}

	/// Moves a slot to a place in the draw order (0 draws first, behind the rest; clamped). Moves apply in the order
	/// made; moving a slot again replaces its earlier move.
	public bool MoveSlot(StringView slot, int32 index)
	{
		let rig = Rig;
		if (rig == null || rig.FindSlot(slot) < 0)
			return false;
		for (int i < mMoves.Count)
		{
			if (mMoves[i].slot == slot)
			{
				delete mMoves[i];
				mMoves.RemoveAt(i);
				break;
			}
		}
		let move = new SlotMove();
		move.slot.Set(slot);
		move.index = index;
		mMoves.Add(move);
		return true;
	}

	/// The setup draw order again.
	public void ResetDrawOrder() => ClearAndDeleteItems!(mMoves);

	/// Everything back to what is authored.
	public void Reset()
	{
		ResetPose();
		for (let (key, value) in mAttachments)
		{
			delete key;
			delete value;
		}
		mAttachments.Clear();
		ResetDrawOrder();
		ClearAnimation();
	}

	/// A bone's posed origin (its pivot) in rig units.
	public bool BonePosition(StringView bone, out Vector2 position)
	{
		position = .Zero;
		let rig = Evaluate();
		let index = rig != null ? rig.FindBone(bone) : -1;
		if (index < 0)
			return false;
		position = .(mPose.world[index].tx, mPose.world[index].ty);
		return true;
	}

	/// A bone's posed origin in the scene.
	public bool BoneWorldPosition(StringView bone, out Vector3 position)
	{
		position = .Zero;
		if (!BonePosition(bone, let point))
			return false;
		let metres = 1.0f / Rig.pixelsPerUnit;
		position = mGameObject.Transform.LocalToWorld.TransformPoint(.(point.x * metres, point.y * metres, 0));
		return true;
	}

	/// A scene point as rig units on the skeleton's plane (for SetIKTarget). Zero without a rig.
	public Vector2 WorldToRig(Vector3 world)
	{
		let rig = Rig;
		if (rig == null)
			return .Zero;
		let local = mGameObject.Transform.InverseTransformPoint(world);
		return .(local.x * rig.pixelsPerUnit, local.y * rig.pixelsPerUnit);
	}

	public Bounds WorldBounds
	{
		get
		{
			var bounds = Bounds.Empty;
			let rig = Evaluate();
			if (rig == null)
				return bounds;
			let toWorld = mGameObject.Transform.LocalToWorld;
			let metres = 1.0f / rig.pixelsPerUnit;
			let positions = scope List<Vector2>();
			for (int32 slot < (int32)rig.slots.Count)
			{
				let attachment = Attachment(rig, slot);
				if (attachment == null)
					continue;
				positions.Clear();
				mPose.Skin(attachment, positions);
				for (let p in positions)
					bounds.Encapsulate(toWorld.TransformPoint(.(p.x * metres, p.y * metres, 0)));
			}
			return bounds;
		}
	}
}
