using System;
using System.Collections;

namespace Tallow;

/// Road networks for C# (Managed/Tallow.API/Roads.cs). -1 (or false) without a Road Network. A call that fills a buffer
/// returns how many floats it has: call again with a bigger one when that is more than it was given.
[CSharpExpose]
static class CSharpRoads
{
	static RoadNetwork Of(uint64 session, uint64 entity) => CSharpRuntime.PhysicsObject(session, entity)?.GetComponent<RoadNetwork>();

	[CSharpExpose]
	public static bool Rebuild(uint64 session, uint64 entity)
	{
		let roads = Of(session, entity);
		roads?.Refresh();
		return roads != null;
	}

	/// 1 done, 0 nothing to do.
	[CSharpExpose]
	public static int32 ShapeTerrain(uint64 session, uint64 entity, uint64 terrain)
	{
		let roads = Of(session, entity);
		if (roads == null)
			return -1;
		let on = (terrain == 0) ? null : CSharpRuntime.PhysicsObject(session, terrain)?.GetComponent<VoxelTerrain>();
		if (terrain != 0 && on == null)
			return 0;
		return roads.ShapeTerrain(on) ? 1 : 0;
	}

	/// Eleven floats a junction: its number, position, radius, roads, control in force, then its own crossings, island,
	/// green and yellow.
	[CSharpExpose]
	public static int32 Junctions(uint64 session, uint64 entity, Span<float> buffer)
	{
		let roads = Of(session, entity);
		if (roads == null)
			return -1;
		let list = roads.Built.junctions;
		int count = 0;
		for (int i < list.Count)
		{
			let j = list[i];
			if (j.arms.Count < 2)
				continue;
			let p = roads.Transform.TransformPoint(j.center);
			for (let value in float[11](i, p.x, p.y, p.z, j.radius, j.arms.Count, (int32)j.control, j.rule.crossings ? 1 : 0, j.rule.island, j.rule.green, j.rule.yellow))
			{
				if (count < buffer.Length)
					buffer[count] = value;
				count++;
			}
		}
		return (int32)count;
	}

	/// Sets the junction nearest a place; false when there is none within its edge and `reach`.
	[CSharpExpose]
	public static bool SetJunction(uint64 session, uint64 entity, float x, float y, float z, float reach, int32 control, bool crossings, float island, float green, float yellow)
	{
		let roads = Of(session, entity);
		if (roads == null || control < 0 || control > (int32)JunctionControl.Roundabout || !island.IsFinite || !green.IsFinite || !yellow.IsFinite)
			return false;
		let index = roads.NearestJunction(.(x, y, z), reach);
		if (index < 0)
			return false;
		JunctionRule rule = .();
		rule.control = (JunctionControl)control;
		rule.crossings = crossings;
		rule.island = island;
		rule.green = green;
		rule.yellow = yellow;
		roads.SetJunction(index, rule);
		return true;
	}

	[CSharpExpose]
	public static int32 Signal(uint64 session, uint64 entity, float x, float y, float z, float wayX, float wayY, float wayZ)
	{
		let roads = Of(session, entity);
		return (roads == null) ? -1 : (int32)roads.SignalAt(.(x, y, z), .(wayX, wayY, wayZ));
	}

	/// Ten floats a place for a building: position, forward, width, depth, the lowest ground under it, how central.
	[CSharpExpose]
	public static int32 Lots(uint64 session, uint64 entity, Span<float> buffer)
	{
		let roads = Of(session, entity);
		if (roads == null)
			return -1;
		int count = 0;
		for (let lot in roads.Built.lots)
		{
			let p = roads.Transform.TransformPoint(lot.position), way = roads.Transform.LocalToWorld.TransformDirection(lot.forward);
			let low = roads.Transform.TransformPoint(.(lot.position.x, lot.ground, lot.position.z)).y;
			for (let value in float[10](p.x, p.y, p.z, way.x, way.y, way.z, lot.size.x, lot.size.y, low, lot.central))
			{
				if (count < buffer.Length)
					buffer[count] = value;
				count++;
			}
		}
		return (int32)count;
	}
}
