using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// Drag handles on the selected 2D collider's outline: the centre, a box's corners, a circle's rim,
/// a capsule's caps and sides or each polygon/edge-chain point. They edit the authored Collider2DData in place, on the same
/// selection, snapping (Ctrl inverts it, as for the transform gizmo) and undo workflow: a whole
/// drag marks the scene dirty once and becomes one step when the mouse is let go.
extension EditorApp
{
	/// The handle being dragged (None: not dragging) and the object it belongs to.
	PhysicsColliderHandle2DKind mCollider2DHandle;
	/// The dragged point of a polygon/edge chain (Vertex handles only).
	int32 mCollider2DIndex = -1;
	uint32 mCollider2DObject;

	/// The Scene view while a collider handle is pointed at or dragged. True: the handle owns the
	/// mouse, so the click does not pick and the transform gizmo leaves it alone.
	bool UpdateCollider2DHandles(GameObject selected, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		if (mPlay != .Edit || selected == null ||
			(mCollider2DHandle != .None && (!ImGui.IsMouseDown(0) || mCollider2DObject != selected.Id)))
			mCollider2DHandle = .None;
		if (mPlay != .Edit || selected == null)
			return false;
		let collider = selected.GetComponent<Collider2D>();
		List<PhysicsColliderHandle2D> handles = scope .();
		if (!collider || !PhysicsAuthoring2D.Handles(collider.Data, handles))
			return false;
		let at = ImGui.GetMousePos();
		let mouse = ImGui.Vec2(at.x - origin.x, at.y - origin.y);
		if (mCollider2DHandle == .None)
		{
			if (!mSceneHovered || mFlying)
				return false;
			let hit = NearestCollider2DHandle(selected, handles, mouse);
			if (hit.kind == .None)
				return false;
			if (!ImGui.IsMouseClicked(0))
				return true;
			mCollider2DHandle = hit.kind;
			mCollider2DIndex = hit.index;
			mCollider2DObject = selected.Id;
		}
		// The dragged point on the collider's own plane, written in object-local metres.
		let ray = mSceneCamera.ViewportPointToRay(mouse.x / size.x, mouse.y / size.y);
		if (Math.Abs(ray.direction.z) < 1.0e-9f)
			return true;
		let t = (selected.Transform.Position.z - ray.origin.z) / ray.direction.z;
		if (t < 0)
			return true;
		let local = selected.Transform.WorldToLocal.TransformPoint(ray.GetPoint(t));
		if (PhysicsAuthoring2D.ApplyHandle(ref collider.Data, mCollider2DHandle, mCollider2DIndex, Vector2(local.x, local.y), SnapActive ? mSnapMove : 0))
			MarkDirty();
		return true;
	}

	/// The handle under a point (pixels from the view's corner) within reach, or None.
	PhysicsColliderHandle2D NearestCollider2DHandle(GameObject selected, List<PhysicsColliderHandle2D> handles, ImGui.Vec2 mouse)
	{
		let viewProjection = mSceneCamera.projection * mSceneCamera.view;
		let toWorld = selected.Transform.LocalToWorld;
		PhysicsColliderHandle2D best = .();
		float bestDistance = 10;
		for (let handle in handles)
		{
			Vector2 seen;
			if (!SceneScreenPoint(viewProjection, toWorld.TransformPoint(Vector3(handle.local.x, handle.local.y, 0)), out seen))
				continue;
			let distance = (seen - Vector2(mouse.x, mouse.y)).Length;
			if (distance < bestDistance)
			{
				bestDistance = distance;
				best = handle;
			}
		}
		return best;
	}

	/// The selected collider's handles, drawn over the scene with the other gizmos so sprites
	/// never hide them.
	void BuildCollider2DHandles(GameObject selected)
	{
		if (mPlay != .Edit || selected == null)
			return;
		let collider = selected.GetComponent<Collider2D>();
		List<PhysicsColliderHandle2D> handles = scope .();
		if (!collider || !collider.enabled || SceneHidden(selected) ||
			(IsolatedObject != 0 && selected.Id != IsolatedObject) || !PhysicsAuthoring2D.Handles(collider.Data, handles))
			return;
		let toWorld = selected.Transform.LocalToWorld;
		for (let handle in handles)
		{
			let position = toWorld.TransformPoint(Vector3(handle.local.x, handle.local.y, 0));
			// Six pixels across at any distance, so a handle stays the same size while zooming.
			let height = Math.Max(mSceneSize.y, 1);
			let perPixel = mSceneCamera.orthographic
				? 2 * mSceneCamera.orthographicSize / height
				: 2 * (position - mSceneCamera.position).Length * Math.Tan(Math.PI_f / 6) / height;
			var color = Color(1, 0.9f, 0.3f, 0.9f);
			if (mCollider2DHandle == handle.kind && mCollider2DIndex == handle.index && mCollider2DObject == selected.Id)
				color = Color(1, 1, 1, 1);
			Gizmos.OnTopLines.Circle(position, .Forward, 6 * perPixel, color);
		}
	}
}
