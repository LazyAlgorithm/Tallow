using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// A Road Network in the Scene view and the Inspector: new roads (drawn as curves), the settings of a junction that was
/// clicked, and Shape Terrain.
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
		ImGui.SameLine();
		if (ImGui.Button("Shape Terrain"))
		{
			let terrain = mScene.FindComponent<VoxelTerrain>();
			if (terrain == null)
				Log.Warning("Shape Terrain: the scene has no Voxel Terrain.");
			else
			{
				terrain.BeginEditRecord();
				roads.ShapeTerrain(terrain);
				PushTerrainUndo(terrain, terrain.EndEditRecord());
			}
		}
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Fits the scene's Voxel Terrain to the roads: level ground, banks, and tunnels through hills. Undo puts the ground back; moving a road afterwards does not.");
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
