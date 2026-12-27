using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// Drawing a Curve Path in the Scene view: Draw adds a point where the ground is clicked, points and their handles are
/// dragged, and the Inspector has the picked point's settings and Shape Terrain.
extension EditorApp
{
	/// Draw is on: clicks add points at the end.
	bool mCurveDraw;
	/// The point picked (-1 none), of this object.
	int32 mCurvePoint = -1;
	uint32 mCurveObject;
	/// What is being dragged: 0 nothing, 1 the point, 2 its handle on the leaving side, 3 on the arriving side.
	int32 mCurveDrag;
	/// Where the mouse was when the drag last moved something: a click alone moves nothing.
	Vector2 mCurveMouse;

	/// The point picked on the selected object's curve, or null.
	CurvePath PickedCurve(GameObject selected)
	{
		let path = selected?.GetComponent<CurvePath>();
		if (path == null || mCurveObject != selected.Id || mCurvePoint >= path.Points.Count)
		{
			mCurvePoint = -1;
			mCurveDrag = 0;
			// Draw is for the curve it was turned on for.
			if (path == null || mCurveObject != selected.Id)
				mCurveDraw = false;
			mCurveObject = path != null ? selected.Id : 0;
		}
		return path;
	}

	void DrawCurveTools(CurvePath path)
	{
		PickedCurve(path.GameObject);
		ImGui.Spacing();
		ImGui.SeparatorText("Curve Tools");
		if (ToolButton("Draw", mCurveDraw, 90))
			mCurveDraw = !mCurveDraw;
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Click the ground (or anything else) in the Scene view to add points to the end.");
		ImGui.SameLine();
		ImGui.BeginDisabled(path.ground == .None || path.Points.Count < 2 || mPlay != .Edit);
		if (ImGui.Button("Shape Terrain"))
		{
			let terrain = mScene.FindComponent<VoxelTerrain>();
			if (terrain == null)
				Log.Warning("Shape Terrain: the scene has no Voxel Terrain.");
			else
			{
				terrain.BeginEditRecord();
				path.ShapeTerrain(terrain);
				PushTerrainUndo(terrain, terrain.EndEditRecord());
			}
		}
		ImGui.EndDisabled();
		if (ImGui.IsItemHovered(1 << 10) /* AllowWhenDisabled */)
			ImGui.SetTooltip(path.ground == .None ? "Choose a path, a tunnel or both in Ground first." : "Makes the path or tunnel in the scene's Voxel Terrain. Undo puts the ground back; moving the curve afterwards does not.");
		ImGui.TextDisabled(scope $"{path.Points.Count} points, {path.Length:0.0} m");
		if (mCurvePoint < 0)
		{
			ImGui.TextWrapped("In the Scene view: drag a point to move it along the ground, with Shift to raise or lower it. Ctrl+click the curve to add a point there. Delete removes the picked point.");
			return;
		}
		var point = path.Points[mCurvePoint];
		bool changed = false;
		ImGui.Text(scope $"Point {mCurvePoint + 1}");
		if (BeginPropertyTable("curvepoint"))
		{
			BeginProperty("Position");
			changed |= ImGui.DragFloat3("##position", ref point.position, 0.05f);
			BeginProperty("Corner");
			changed |= ImGui.Checkbox("##corner", ref point.corner);
			if (!point.corner)
			{
				BeginProperty("Own Handle");
				bool own = point.handle != .Zero;
				if (ImGui.Checkbox("##own", ref own))
				{
					changed = true;
					// Starts as the curve is there now, so ticking it moves nothing much.
					point.handle = own ? CurveMath.At(path.Samples, path.IsLoop, CurveMath.Nearest(path.Samples, point.position)).forward * Math.Max(path.Length / Math.Max(path.Points.Count - 1, 1) / 3, 0.1f) : .Zero;
				}
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("Off: the bend is worked out from the points either side. On: drag the two ends in the Scene view.");
			}
			BeginProperty("Roll");
			changed |= ImGui.DragFloat("##roll", ref point.roll, 0.5f);
			BeginProperty("Width");
			changed |= ImGui.DragFloat("##width", ref point.width, 0.01f, 0, 100);
			ImGui.EndTable();
		}
		if (changed)
		{
			path.Points[mCurvePoint] = point;
			path.PointsChanged();
			MarkDirty();
		}
		if (ImGui.Button("Remove Point"))
			RemoveCurvePoint(path.GameObject);
	}

	/// Takes the picked point away. False when none is picked (the Delete key is then for the object).
	bool RemoveCurvePoint(GameObject selected)
	{
		let path = PickedCurve(selected);
		if (path == null || mCurvePoint < 0 || mPlay != .Edit)
			return false;
		path.Points.RemoveAt(mCurvePoint);
		path.PointsChanged();
		mCurvePoint = -1;
		mCurveDrag = 0;
		MarkDirty();
		return true;
	}

	/// Points put on the ground: a road's stand this much over it, or its top and the ground would flicker through each other.
	static float CurveLift(CurvePath path) => path.mesh == .Road || RoadNetwork.Of(path.GameObject) != null ? 0.05f : 0;

	/// Where a point of a curve goes under the mouse. A road looks past what its network has made, or it would climb on
	/// itself, and takes hold of the middle of another road, to meet it.
	bool CurvePlace(CurvePath path, Ray ray, out Vector3 point, out Vector3 normal)
	{
		normal = .Up;
		let roads = RoadNetwork.Of(path.GameObject);
		if (roads != null && roads.Pick(ray, path, out point) != null)
			return true;
		if (!RaycastScene(ray, out point, out normal, roads?.Holder ?? path.GameObject))
			return false;
		point.y += CurveLift(path);
		return true;
	}

	/// The Scene view while a curve is selected. True: the curve has the mouse.
	bool UpdateCurveHandles(GameObject selected, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		let path = PickedCurve(selected);
		if (path == null || mPlay != .Edit)
			return false;
		if (!ImGui.IsMouseDown(0))
			mCurveDrag = 0;
		let at = ImGui.GetMousePos();
		let mouse = Vector2(at.x - origin.x, at.y - origin.y);
		let ray = mSceneCamera.ViewportPointToRay(mouse.x / size.x, mouse.y / size.y);
		let toWorld = path.Transform.LocalToWorld;
		let toLocal = path.Transform.WorldToLocal;
		if (mCurveDrag != 0)
		{
			if ((mouse - mCurveMouse).Length > 2)
			{
				mCurveMouse = .(-1e6f, 0);
				DragCurve(path, ray);
			}
			return true;
		}
		if (!mSceneHovered || mFlying)
			return mCurveDraw;
		let viewProjection = mSceneCamera.projection * mSceneCamera.view;
		float best = 11;
		int32 hit = 0, index = -1;
		void Try(Vector3 local, int32 kind, int32 which)
		{
			if (!SceneScreenPoint(viewProjection, toWorld.TransformPoint(local), let seen))
				return;
			let away = (seen - mouse).Length;
			if (away >= best)
				return;
			best = away;
			hit = kind;
			index = which;
		}
		for (int32 i < (int32)path.Points.Count)
			Try(path.Points[i].position, 1, i);
		if (mCurvePoint >= 0 && path.Points[mCurvePoint].handle != .Zero && !path.Points[mCurvePoint].corner)
		{
			let point = path.Points[mCurvePoint];
			Try(point.position + point.handle, 2, mCurvePoint);
			Try(point.position - point.handle, 3, mCurvePoint);
		}
		let clicked = ImGui.IsMouseClicked(0);
		if (hit != 0)
		{
			if (clicked)
			{
				mCurvePoint = index;
				mCurveDrag = hit;
				mCurveMouse = mouse;
			}
			return true;
		}
		if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl) && path.Points.Count > 1)
		{
			// The place on the curve under the mouse.
			float near = 12;
			int place = -1;
			let samples = path.Samples;
			for (int i < samples.Count)
			{
				if (SceneScreenPoint(viewProjection, toWorld.TransformPoint(samples[i].position), let seen) && (seen - mouse).Length < near)
				{
					near = (seen - mouse).Length;
					place = i;
				}
			}
			if (place >= 0)
			{
				let local = samples[place].position;
				Gizmos.OnTopLines.Circle(toWorld.TransformPoint(local), .Up, 0.4f, .(1, 1, 1, 1));
				if (clicked)
				{
					// After the last point the curve has already passed there.
					int32 before = (int32)path.Points.Count;
					for (int32 i < (int32)path.Points.Count)
					{
						if (CurveMath.Nearest(samples, path.Points[i].position) > samples[place].distance)
						{
							before = i;
							break;
						}
					}
					path.Points.Insert(before, CurvePoint(local));
					path.PointsChanged();
					mCurvePoint = before;
					mCurveDrag = 1;
					mCurveMouse = mouse;
					MarkDirty();
				}
				return true;
			}
		}
		if (!mCurveDraw)
		{
			// A click beside it lets the point go, and picks whatever is there.
			if (clicked)
				mCurvePoint = -1;
			return false;
		}
		if (CurvePlace(path, ray, let point, let normal))
		{
			Gizmos.OnTopLines.Circle(point, normal, 0.4f, .(1, 1, 1, 1));
			if (!path.Points.IsEmpty)
				Gizmos.OnTopLines.Line(toWorld.TransformPoint(path.Points.Back.position), point, .(1, 1, 1, 0.5f));
			if (clicked)
			{
				path.Points.Add(.(toLocal.TransformPoint(point)));
				path.PointsChanged();
				mCurvePoint = (int32)path.Points.Count - 1;
				mCurveDrag = 1;
				mCurveMouse = mouse;
				MarkDirty();
			}
		}
		return true;
	}

	/// Moves what is held to under the mouse: over the ground, or straight up and down with Shift. (A handle moves level.)
	void DragCurve(CurvePath path, Ray ray)
	{
		if (mCurvePoint < 0)
			return;
		var point = path.Points[mCurvePoint];
		let toLocal = path.Transform.WorldToLocal;
		let held = path.Transform.LocalToWorld.TransformPoint(mCurveDrag == 1 ? point.position : point.position + point.handle * (mCurveDrag == 2 ? 1 : -1));
		Vector3 to = held;
		if (ImGui.IsKeyDown(ImGui.Key.LeftShift))
		{
			// On the upright plane through it that faces the view.
			var facing = Vector3(ray.direction.x, 0, ray.direction.z);
			if (facing.LengthSquared < 1e-6f)
				return;
			let t = Vector3.Dot(held - ray.origin, facing) / Vector3.Dot(ray.direction, facing);
			to = .(held.x, ray.GetPoint(t).y, held.z);
		}
		else if (mCurveDrag != 1 || !CurvePlace(path, ray, out to, ?))
		{
			if (Math.Abs(ray.direction.y) < 1e-5f)
				return;
			let t = (held.y - ray.origin.y) / ray.direction.y;
			if (t < 0 || t > 5000)
				return;
			to = ray.GetPoint(t);
		}
		if (mCurveDrag == 1 && SnapActive && mSnapMove > 0 && !ImGui.IsKeyDown(ImGui.Key.LeftShift))
			to = .(SnapValue(to.x, mSnapMove), to.y, SnapValue(to.z, mSnapMove));
		let local = toLocal.TransformPoint(to);
		if (mCurveDrag == 1)
			point.position = local;
		else
		{
			let handle = (local - point.position) * (mCurveDrag == 2 ? 1 : -1);
			if (handle.LengthSquared < 1e-4f)
				return;
			point.handle = handle;
		}
		path.Points[mCurvePoint] = point;
		path.PointsChanged();
		MarkDirty();
	}

	/// The points and handles, drawn over the scene.
	void BuildCurveHandles(GameObject selected)
	{
		if (mPlay != .Edit || selected == null || SceneHidden(selected))
			return;
		let path = PickedCurve(selected);
		if (path == null)
			return;
		let toWorld = path.Transform.LocalToWorld;
		void Dot(Vector3 local, float pixels, Color color)
		{
			let position = toWorld.TransformPoint(local);
			let height = Math.Max(mSceneSize.y, 1);
			let perPixel = mSceneCamera.orthographic
				? 2 * mSceneCamera.orthographicSize / height
				: 2 * (position - mSceneCamera.position).Length * Math.Tan(Math.PI_f / 6) / height;
			let facing = (mSceneCamera.position - position).Normalized;
			for (float ring = pixels; ring > 1; ring -= 1.5f)
				Gizmos.OnTopLines.Circle(position, facing, ring * perPixel, color);
		}
		for (int i < path.Points.Count)
		{
			let point = path.Points[i];
			let picked = i == mCurvePoint;
			Dot(point.position, picked ? 7 : 5, picked ? Color(1, 1, 1, 1) : Color(1, 0.75f, 0.2f, 1));
			if (!picked || point.handle == .Zero || point.corner)
				continue;
			Gizmos.OnTopLines.Line(toWorld.TransformPoint(point.position - point.handle), toWorld.TransformPoint(point.position + point.handle), .(0.5f, 0.9f, 1, 1));
			Dot(point.position + point.handle, 5, .(0.5f, 0.9f, 1, 1));
			Dot(point.position - point.handle, 5, .(0.5f, 0.9f, 1, 1));
		}
	}
}
