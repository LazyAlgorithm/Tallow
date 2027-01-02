using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// A Road Network in the Scene view and the Inspector: new roads (drawn as curves), the settings of a junction that was
/// clicked.
extension EditorApp
{
	/// The junction picked, by where it is: its number changes with the roads.
	Vector3? mRoadJunction;
	uint32 mRoadObject;

	/// Adds a road to a network, ready to be drawn.
	GameObject NewRoad(RoadNetwork roads)
	{
		mSelectedId = 0;
		let made = CreateObject("Road");
		made.Transform.SetParent(roads.Transform, false);
		made.Transform.LocalPosition = .Zero;
		let path = made.AddComponent<CurvePath>();
		path.mesh = .None;
		path.spacing = 1;
		made.AddComponent<Road>();
		mCurveObject = made.Id;
		mCurvePoint = -1;
		mCurveDraw = true;
		return made;
	}

	/// Stops drawing a road. One with fewer than two points is no road yet, and goes.
	void EndRoad(GameObject road, RoadNetwork roads)
	{
		mCurveDraw = false;
		mCurveDrag = 0;
		mCurvePoint = -1;
		if (road.GetComponent<CurvePath>().Points.Count > 1)
			return;
		mScene.Destroy(road);
		mSelectedId = roads.GameObject.Id;
		MarkDirty();
	}

	/// Ends the road being drawn, if there is one, and starts the next in the same network.
	void NextRoad(GameObject selected, RoadNetwork roads)
	{
		// One that has no points yet is the next road already.
		if (let path = selected.GetComponent<CurvePath>())
		{
			if (path.Points.IsEmpty)
			{
				mCurveObject = selected.Id;
				mCurveDraw = true;
				return;
			}
			EndRoad(selected, roads);
		}
		mSelectedId = NewRoad(roads).Id;
		MarkDirty();
	}

	/// The network of the selected road or network, when its buttons show in the Scene view.
	RoadNetwork RoadBarNetwork(GameObject selected)
	{
		if (selected == null || mPlay != .Edit)
			return null;
		if (let roads = selected.GetComponent<RoadNetwork>())
			return roads;
		return selected.GetComponent<CurvePath>() != null ? RoadNetwork.Of(selected) : null;
	}

	static void RoadBarPlace(ImGui.Vec2 origin, ImGui.Vec2 size, out ImGui.Vec2 from, out ImGui.Vec2 to)
	{
		let width = 250, height = ImGui.GetFrameHeight() + 12;
		from = .(origin.x + (size.x - width) * 0.5f, origin.y + size.y - height - 12);
		to = .(from.x + width, from.y + height);
	}

	/// The mouse is on the buttons: a click there is not for the scene.
	bool RoadBarHovered(GameObject selected, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		// A point being dragged goes on under them.
		if (RoadBarNetwork(selected) == null || mCurveDrag != 0)
			return false;
		RoadBarPlace(origin, size, let from, let to);
		let mouse = ImGui.GetMousePos();
		return mouse.x >= from.x && mouse.x < to.x && mouse.y >= from.y && mouse.y < to.y;
	}

	/// End Road and New Road, at the bottom of the Scene view. Enter and Escape end the road being drawn too.
	void DrawRoadBar(GameObject selected, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		let roads = RoadBarNetwork(selected);
		if (roads == null || Selected != selected)
			return;
		let isRoad = selected.GetComponent<RoadNetwork>() == null;
		let drawing = isRoad && mCurveDraw && mCurveObject == selected.Id;
		RoadBarPlace(origin, size, let from, let to);
		ImGui.DrawRectFilled(from, to, .(0, 0, 0, 0.55f));
		ImGui.SetCursorScreenPos(.(from.x + 6, from.y + 6));
		ImGui.BeginDisabled(!isRoad);
		bool end = false;
		if (ImGui.Button(drawing ? "End Road" : "Draw Road", .(115, 0)))
		{
			if (drawing)
				end = true;
			else
			{
				mCurveObject = selected.Id;
				mCurveDraw = true;
			}
		}
		ImGui.EndDisabled();
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip(drawing ? "Stop adding points (Enter or Escape)." : "Click the ground to add points to the end of this road.");
		ImGui.SameLine();
		let next = ImGui.Button("New Road", .(115, 0));
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Ends this road and starts another in the same network. Click on a road to start or end there.");
		let typing = (ImGui.tn_imgui_capture_flags() & 4) != 0;
		if (drawing && mSceneHovered && !typing && (ImGui.IsKeyPressed(ImGui.Key.Enter) || ImGui.IsKeyPressed(ImGui.Key.KeypadEnter) || ImGui.IsKeyPressed(ImGui.Key.Escape)))
			end = true;
		if (next)
			NextRoad(selected, roads);
		else if (end)
			EndRoad(selected, roads);
	}

	void DrawRoadTools(RoadNetwork roads)
	{
		if (mRoadObject != roads.GameObject.Id)
		{
			mRoadObject = roads.GameObject.Id;
			mRoadJunction = null;
		}
		ImGui.Spacing();
		ImGui.SeparatorText("Road Tools");
		ImGui.BeginDisabled(mPlay != .Edit);
		if (ImGui.Button("New Road"))
		{
			mSelectedId = NewRoad(roads).Id;
			MarkDirty();
			ImGui.EndDisabled();
			return;
		}
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Then click in the Scene view to draw it. Start or end on another road to join it.");
		ImGui.EndDisabled();

		let built = roads.Built;
		int meet = 0, tangled = 0;
		for (let junction in built.junctions)
		{
			meet += (junction.arms.Count > 2) ? 1 : 0;
			tangled += junction.tangled ? 1 : 0;
		}
		ImGui.TextDisabled(scope $"{built.lines.Count} roads, {meet} junctions, {built.bridges} bridges, {built.tunnels} tunnels");
		if (tangled > 0)
			ImGui.TextColored(.(1, 0.6f, 0.3f, 1), scope $"{tangled} junctions (red circles) have roads too close together: move one.");
		let index = mRoadJunction.HasValue ? roads.NearestJunction(mRoadJunction.Value, 1) : -1;
		if (index < 0)
		{
			ImGui.TextWrapped("Click a junction in the Scene view to set its lights, signs or roundabout. Click a road to change it.");
			return;
		}
		let junction = built.junctions[index];
		mRoadJunction = roads.Transform.TransformPoint(junction.center);
		ImGui.SeparatorText("Junction");
		var rule = roads.RuleOf(index);
		bool changed = false;
		ImGui.BeginDisabled(mPlay != .Edit);
		if (BeginPropertyTable("junction"))
		{
			BeginProperty("Control");
			if (ImGui.BeginCombo("##control", ControlName(rule.control)))
			{
				for (int32 i <= (int32)JunctionControl.Roundabout)
				{
					if (ImGui.Selectable(ControlName((JunctionControl)i), rule.control == (JunctionControl)i))
					{
						rule.control = (JunctionControl)i;
						changed = true;
					}
				}
				ImGui.EndCombo();
			}
			if (rule.control == .Automatic)
			{
				BeginProperty("Now");
				ImGui.TextDisabled(ControlName(junction.control));
			}
			BeginProperty("Crossings");
			changed |= ImGui.Checkbox("##crossings", ref rule.crossings);
			if (junction.control == .Roundabout)
			{
				BeginProperty("Island Radius");
				changed |= ImGui.DragFloat("##island", ref rule.island, 0.1f, 0, 60);
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("Metres. 0 works it out. It grows until its roads fit round it, and shrinks when they are short.");
			}
			if (junction.control == .TrafficLights)
			{
				BeginProperty("Green Seconds");
				changed |= ImGui.DragFloat("##green", ref rule.green, 0.1f, 1, 600);
				BeginProperty("Yellow Seconds");
				changed |= ImGui.DragFloat("##yellow", ref rule.yellow, 0.05f, 0.5f, 30);
			}
			ImGui.EndTable();
		}
		if (changed)
		{
			roads.SetJunction(index, rule);
			MarkDirty();
		}
		else if (junction.own >= 0 && ImGui.Button("Use the Network's Setting"))
		{
			roads.SetJunction(index, rule, true);
			MarkDirty();
		}
		ImGui.EndDisabled();
	}

	static char8* ControlName(JunctionControl control)
	{
		switch (control)
		{
		case .Automatic: return "Automatic";
		case .None: return "None";
		case .GiveWay: return "Give Way on Side Roads";
		case .StopSideRoads: return "Stop Signs on Side Roads";
		case .StopAllWays: return "Stop Signs on All Roads";
		case .TrafficLights: return "Traffic Lights";
		case .Roundabout: return "Roundabout";
		}
	}

	/// The Scene view while a network is selected: a click picks a junction, or the road under it.
	bool UpdateRoadTools(GameObject selected, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		let roads = selected?.GetComponent<RoadNetwork>();
		if (roads == null || mPlay != .Edit)
			return false;
		if (mRoadJunction.HasValue && mRoadObject == selected.Id)
		{
			let index = roads.NearestJunction(mRoadJunction.Value, 1);
			if (index >= 0)
			{
				let junction = roads.Built.junctions[index];
				for (int i < 4)
					Gizmos.OnTopLines.Circle(roads.Transform.TransformPoint(junction.center + .(0, 0.4f, 0)), .Up, junction.radius + i * 0.12f, .(1, 1, 1, 1));
			}
		}
		if (!mSceneHovered || mFlying || !ImGui.IsMouseClicked(0))
			return false;
		let at = ImGui.GetMousePos();
		let ray = mSceneCamera.ViewportPointToRay((at.x - origin.x) / size.x, (at.y - origin.y) / size.y);
		if (!RaycastScene(ray, let point, ?))
			return false;
		let index = roads.NearestJunction(point, 0);
		if (index >= 0)
		{
			mRoadObject = selected.Id;
			mRoadJunction = roads.Transform.TransformPoint(roads.Built.junctions[index].center);
			return true;
		}
		mRoadJunction = null;
		let path = roads.Pick(ray, null, ?);
		if (path == null)
			return false;
		mSelectedId = path.GameObject.Id;
		return true;
	}
}
