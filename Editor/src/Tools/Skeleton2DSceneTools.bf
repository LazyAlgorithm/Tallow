using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The selected Skeleton2D in the Scene view while the 2D Rigging tab is open (D11a): its bones and IK points are
/// drawn over the scene and clicking one picks it in the tab. In pose and animation mode, when the object uses the rig
/// being posed, it shows the tab's pose and dragging a bone or an IK point poses or keys it. The pose is only the
/// component's runtime state: the scene is not changed, and the state is dropped when the tab closes, the selection
/// changes or Play starts.
extension EditorApp
{
	/// The object showing the tab's pose; 0 for none.
	uint32 mSkelSceneObject;
	Skeleton2DDrag mSkelSceneDrag;
	bool mSkelSceneDragged;
	ImGui.Vec2 mSkelSceneAt;
	Vector2 mSkelSceneGrab;
	Rig2DPose mSkelScenePose = new .() ~ delete _;

	/// The selected object when it holds a skeleton the tab can work on in the Scene view.
	GameObject Skeleton2DSceneSelected(GameObject selected)
	{
		if (!mShowSkel || mPlay != .Edit || selected == null || SceneHidden(selected) ||
			(IsolatedObject != 0 && selected.Id != IsolatedObject))
			return null;
		let skeleton = selected.GetComponent<Skeleton2D>();
		return (skeleton && skeleton.enabled && skeleton.Rig != null) ? selected : null;
	}

	/// The object shows the rig being posed.
	bool Skeleton2DScenePosed(GameObject selected) => mSkelMode != .Rig && Skeleton2DPosable &&
		selected.GetComponent<Skeleton2D>().rig.View == mSkelMotion.rigPath;

	/// Gives the object that showed the tab's pose its own back.
	void ClearSkeleton2DScenePose()
	{
		if (mSkelSceneObject == 0) return;
		let posed = mScene.FindById(mSkelSceneObject);
		mSkelSceneObject = 0;
		mSkelSceneDrag = .None;
		if (posed == null) return;
		let skeleton = posed.GetComponent<Skeleton2D>();
		if (skeleton) skeleton.Runtime.Reset();
	}

	/// Once a frame: shows the tab's pose on the selected skeleton, as the stage shows it.
	void SyncSkeleton2DScene()
	{
		let selected = Skeleton2DSceneSelected(Selected);
		if (selected == null || !Skeleton2DScenePosed(selected))
		{
			// Playing has its own state; only an edit-time object is given its pose back.
			if (mPlay == .Edit) ClearSkeleton2DScenePose();
			else mSkelSceneObject = 0;
			return;
		}
		if (mSkelSceneObject != selected.Id)
			ClearSkeleton2DScenePose();
		let motion = mSkelMotion;
		if (!motion.Evaluate(motion.Time, mSkelScenePose, true, false)) return;
		mSkelSceneObject = selected.Id;
		let runtime = selected.GetComponent<Skeleton2D>().Runtime;
		runtime.Reset();
		let rig = motion.Rig;
		for (int32 i < (int32)rig.bones.Count)
		{
			let pose = mSkelScenePose.local[i];
			StringView name = rig.bones[i].name;
			runtime.SetBonePosition(name, .(pose.x, pose.y));
			runtime.SetBoneRotation(name, pose.rotation);
			runtime.SetBoneScale(name, .(pose.scaleX, pose.scaleY));
		}
		for (int32 i < (int32)rig.constraints.Count)
		{
			StringView name = rig.constraints[i].name;
			if (let point = mSkelScenePose.targets[i])
				runtime.SetIKTarget(name, point);
			runtime.SetConstraintWeight(name, mSkelScenePose.weights[i]);
		}
		for (int32 i < (int32)rig.slots.Count)
		{
			let attachment = motion.Attachment(i, motion.Time);
			runtime.SetAttachment(rig.slots[i].name, attachment == null ? "" : (StringView)attachment.name);
		}
		for (int32 place < (int32)mSkelScenePose.order.Count)
			runtime.MoveSlot(rig.slots[mSkelScenePose.order[place]].name, place);
	}

	/// A rig-space point of the object's skeleton in the world.
	static Vector3 Skeleton2DWorld(GameObject gameObject, Rig2D rig, Vector2 point)
	{
		let metres = 1.0f / rig.pixelsPerUnit;
		return gameObject.Transform.LocalToWorld.TransformPoint(.(point.x * metres, point.y * metres, 0));
	}

	/// Where the pointer is on the skeleton's plane, in rig units.
	bool Skeleton2DSceneRay(GameObject gameObject, ImGui.Vec2 mouse, ImGui.Vec2 size, out Vector2 point)
	{
		point = default;
		let ray = mSceneCamera.ViewportPointToRay(mouse.x / size.x, mouse.y / size.y);
		if (Math.Abs(ray.direction.z) < 1.0e-9f) return false;
		let t = (gameObject.Transform.Position.z - ray.origin.z) / ray.direction.z;
		if (t < 0) return false;
		point = gameObject.GetComponent<Skeleton2D>().WorldToRig(ray.GetPoint(t));
		return true;
	}

	static float Skeleton2DSegmentDistance(Vector2 point, Vector2 a, Vector2 b)
	{
		let along = b - a;
		let length = along.x * along.x + along.y * along.y;
		let t = length > 0 ? Math.Clamp(((point.x - a.x) * along.x + (point.y - a.y) * along.y) / length, 0, 1) : 0;
		return (point - Vector2(a.x + along.x * t, a.y + along.y * t)).Length;
	}

	/// The Scene view while a bone or IK point is pointed at or dragged. True: it owns the mouse.
	bool UpdateSkeleton2DSceneTools(GameObject selected, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		let gameObject = Skeleton2DSceneSelected(selected);
		if (gameObject == null || (mSkelSceneDrag != .None && mSkelSceneObject != gameObject.Id))
		{
			if (mSkelSceneDrag != .None && mSkelMotion != null) mSkelMotion.EndGesture();
			mSkelSceneDrag = .None;
			if (gameObject == null) return false;
		}
		let skeleton = gameObject.GetComponent<Skeleton2D>();
		let at = ImGui.GetMousePos();
		let mouse = ImGui.Vec2(at.x - origin.x, at.y - origin.y);
		let error = scope String();
		if (mSkelSceneDrag != .None)
		{
			let motion = mSkelMotion;
			if (!ImGui.IsMouseDown(0) || !Skeleton2DScenePosed(gameObject))
			{
				motion.EndGesture();
				mSkelSceneDrag = .None;
				return true;
			}
			if (!mSkelSceneDragged && Math.Abs(mouse.x - mSkelSceneAt.x) + Math.Abs(mouse.y - mSkelSceneAt.y) <= 3) return true;
			if (!Skeleton2DSceneRay(gameObject, mouse, size, let point)) return true;
			if (!mSkelSceneDragged) motion.BeginGesture();
			mSkelSceneDragged = true;
			let to = Vector2(point.x + mSkelSceneGrab.x, point.y + mSkelSceneGrab.y);
			bool ok;
			if (mSkelSceneDrag == .Target) ok = motion.SetTarget(mSkelDragName, to, error);
			else if (mSkelTool == .Move) ok = motion.MoveBone(mSkelDragName, to, error);
			else ok = motion.AimBone(mSkelDragName, point, error);
			Skeleton2DResult(ok, error);
			return true;
		}
		if (!mSceneHovered || mFlying) return false;
		let rig = skeleton.Runtime.Evaluate();
		if (rig == null) return false;
		let pose = skeleton.Runtime.Pose;
		let viewProjection = mSceneCamera.projection * mSceneCamera.view;
		let pointer = Vector2(mouse.x, mouse.y);
		let posed = Skeleton2DScenePosed(gameObject);

		// IK points win over the bones they sit on.
		int32 target = -1, bone = -1;
		Vector2 reached = default;
		float best = 10;
		if (posed)
			for (int32 i < (int32)rig.constraints.Count)
			{
				if (rig.constraints[i].kind != .IK) continue;
				let reach = Skeleton2DReach(rig, pose, i);
				if (SceneScreenPoint(viewProjection, Skeleton2DWorld(gameObject, rig, reach), let seen) && (seen - pointer).Length < best)
				{
					best = (seen - pointer).Length;
					target = i;
					reached = reach;
				}
			}
		if (target < 0)
		{
			best = 8;
			for (int32 i < (int32)rig.bones.Count)
			{
				if (!SceneScreenPoint(viewProjection, Skeleton2DWorld(gameObject, rig, Skeleton2DBoneOrigin(pose, i)), let head))
					continue;
				if (!SceneScreenPoint(viewProjection, Skeleton2DWorld(gameObject, rig, pose.world[i].Point(.(rig.bones[i].length, 0))), let tail))
					continue;
				let distance = Skeleton2DSegmentDistance(pointer, head, tail);
				// A later bone (a child) wins a tie.
				if (distance <= best)
				{
					best = distance;
					bone = i;
				}
			}
		}
		if (target < 0 && bone < 0) return false;
		if (!ImGui.IsMouseClicked(0)) return true;
		if (target >= 0)
			mSkelConstraint.Set(rig.constraints[target].name);
		else
			mSkelBone.Set(rig.bones[bone].name);
		if (!posed) return true;
		if (!Skeleton2DSceneRay(gameObject, mouse, size, let point)) return true;
		let held = target >= 0 ? reached : Skeleton2DBoneOrigin(pose, bone);
		mSkelSceneGrab = .(held.x - point.x, held.y - point.y);
		mSkelDragName.Set(target >= 0 ? mSkelConstraint : mSkelBone);
		mSkelSceneDrag = target >= 0 ? .Target : .Bone;
		mSkelSceneObject = gameObject.Id;
		mSkelSceneDragged = false;
		mSkelSceneAt = mouse;
		return true;
	}

	/// The selected skeleton's bones and IK points, over the scene's picture: its sprites are drawn after the scene's
	/// line batches and would hide gizmo lines.
	void DrawSkeleton2DSceneOverlay(GameObject selected, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		let gameObject = Skeleton2DSceneSelected(selected);
		if (gameObject == null) return;
		let runtime = gameObject.GetComponent<Skeleton2D>().Runtime;
		let rig = runtime.Evaluate();
		if (rig == null) return;
		let pose = runtime.Pose;
		let viewProjection = mSceneCamera.projection * mSceneCamera.view;
		bool Seen(Vector2 point, out ImGui.Vec2 screen)
		{
			screen = default;
			if (!SceneScreenPoint(viewProjection, Skeleton2DWorld(gameObject, rig, point), let at)) return false;
			screen = .(origin.x + at.x, origin.y + at.y);
			return true;
		}
		ImGui.PushClipRect(origin, .(origin.x + size.x, origin.y + size.y));
		defer ImGui.PopClipRect();
		for (int32 i < (int32)rig.bones.Count)
		{
			let picked = rig.bones[i].name == mSkelBone;
			let color = picked ? Color(1, 0.82f, 0.2f, 1) : Color(0.92f, 0.94f, 1, 0.8f);
			let from = Skeleton2DBoneOrigin(pose, i);
			let tip = pose.world[i].Point(.(rig.bones[i].length, 0));
			if (!Seen(from, let head)) continue;
			// A kite from the origin to the tip, widest near the origin.
			let along = Vector2(tip.x - from.x, tip.y - from.y);
			let tailSeen = Seen(tip, let tail);
			let leftSeen = Seen(.(from.x + along.x * 0.18f - along.y * 0.09f, from.y + along.y * 0.18f + along.x * 0.09f), let left);
			let rightSeen = Seen(.(from.x + along.x * 0.18f + along.y * 0.09f, from.y + along.y * 0.18f - along.x * 0.09f), let right);
			if (tailSeen && leftSeen && rightSeen)
			{
				let thickness = picked ? 2.0f : 1.2f;
				ImGui.DrawLine(head, left, color, thickness);
				ImGui.DrawLine(left, tail, color, thickness);
				ImGui.DrawLine(tail, right, color, thickness);
				ImGui.DrawLine(right, head, color, thickness);
			}
			ImGui.DrawCircle(head, picked ? 5 : 3.5f, color, 1.5f);
		}
		for (int32 i < (int32)rig.constraints.Count)
		{
			if (rig.constraints[i].kind != .IK) continue;
			if (!Seen(Skeleton2DReach(rig, pose, i), let at)) continue;
			let color = rig.constraints[i].name == mSkelConstraint ? Color(1, 1, 1, 1) : Color(1, 0.35f, 0.75f, 1);
			ImGui.DrawCircle(at, 6, color, 1.5f);
			ImGui.DrawLine(.(at.x - 9, at.y), .(at.x + 9, at.y), color, 1.5f);
			ImGui.DrawLine(.(at.x, at.y - 9), .(at.x, at.y + 9), color, 1.5f);
		}
	}
}
