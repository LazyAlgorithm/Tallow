using System;
using System.Collections;

namespace Tallow;

/// Who goes first where roads meet.
[Reflect(.All)]
enum JunctionControl : int32
{
	/// Worked out from the roads: lights where a wide road crosses, stop signs on the side road of a T, else on all.
	Automatic,
	/// No signs at all.
	None,
	/// The side roads give way.
	GiveWay,
	/// Stop signs on the side roads.
	StopSideRoads,
	/// Stop signs on every road.
	StopAllWays,
	TrafficLights,
	Roundabout
}

/// What one junction is set to. Junctions are found, not placed, so a setting belongs to the one nearest its position.
struct JunctionRule
{
	public Vector3 position;
	public JunctionControl control;
	public bool crossings = true;
	/// The roundabout's island, in metres from its middle; 0 works it out.
	public float island;
	/// Seconds of green and of yellow for each direction.
	public float green = 12;
	public float yellow = 3;

	public this() { this = default; crossings = true; green = 12; yellow = 3; }
}

/// What a driver arriving at a junction sees.
[Reflect(.All)]
enum RoadSignal : int32
{
	/// Nothing to stop for.
	Free,
	GiveWay,
	Stop,
	Red,
	Yellow,
	Green
}

/// How a road network is built; Road Network's own settings, without the component.
struct RoadSettings
{
	public float laneWidth = 3.5f;
	public float cornerRadius = 5;
	/// Roads that cross with less than this between them meet in a junction; with more, one is a bridge over the other.
	public float joinHeight = 3;
	/// A road this far above the ground is a bridge, and one this far below it a tunnel.
	public float bridgeHeight = 3;
	public float tunnelDepth = 8;
	public float tunnelHeight = 6;
	public bool driveOnLeft = false;
	public bool streetLights = false;
	public bool buildings = false;
	public int32 maxFloors = 12;
	/// For junctions with no setting of their own.
	public JunctionControl control = .Automatic;
	public int32 seed = 1;
	public Color asphalt = .FromBytes(62, 63, 68);
	public Color paint = .FromBytes(225, 225, 220);
	public Color pavement = .FromBytes(150, 148, 143);
	public Color cement = .FromBytes(172, 170, 164);

	public this() { }
}

/// A place beside a road with room for a building: its middle on the ground, facing the road.
[CRepr]
struct RoadLot
{
	public Vector3 position;
	/// Towards the road.
	public Vector3 forward;
	/// Across (along the road) and deep.
	public Vector2 size;
	/// The lowest ground under it.
	public float ground;
	/// 0 at the edge of the network, 1 in its middle.
	public float central;
}

/// Turns lines into roads: finds where they meet, pass over each other, the ground or a hill, and makes the meshes. It
/// knows nothing of scenes: positions are the network's own.
class RoadBuilder
{
	const float Kerb = 0.15f;
	const float DeckDepth = 0.9f;
	const float Parapet = 1.0f;
	const float ParapetWidth = 0.25f;
	/// Rows across the road are this far apart, which is also the length of a painted dash.
	const float Row = 3;
	const float Tile = 128;

	/// One road: its line, and how wide it is.
	public class Line
	{
		public List<Vector3> points = new .() ~ delete _;
		/// Metres from the start, seen from above.
		public List<float> along = new .() ~ delete _;
		public bool loop;
		public int32 lanes = 2;
		public bool oneWay;
		public float pavement = 2;
		public float half;
		public float Outer => half + pavement;
		public float Length => along.IsEmpty ? 0 : along.Back;
	}

	/// Where a road touches a junction.
	struct Touch
	{
		public int32 line;
		public float s;
	}

	public class Junction
	{
		public Vector3 center;
		public List<Arm> arms = new .() ~ delete _;
		/// How far its pavement reaches from the middle.
		public float radius;
		/// The ground to level under it, from the middle: as far as the middles of its corners.
		public float bed;
		public bool raised;
		/// Its roads meet too flat or too close together to make a clean shape of: one should be moved.
		public bool tangled;
		/// Its own setting, or the network's; `own` is which of the rules it took (-1 none).
		public JunctionRule rule = .();
		public int32 own = -1;
		/// What Automatic came to.
		public JunctionControl control;
		/// A roundabout: its island and the outside of the road round it, from the middle.
		public float island, ring;
		/// Traffic lights: how many turns they take.
		public int32 groups;
	}

	/// One road leaving a junction.
	public class Arm
	{
		public Junction junction;
		public int32 line;
		public float s;
		/// 1: leaves the way the road was drawn, -1: against it.
		public int32 sign;
		public float cut;
		/// What it would stop at with all the room in the world.
		public float wanted;
		/// The touch it starts from.
		public int32 touch;
		/// The touch the road comes from, for one that arrives (-1 its beginning).
		public int32 previous = -1;
		/// The road just stops at its other end.
		public bool ends;
		public float room;
		public float angle;
		/// What its arriving traffic meets (Red: traffic lights), and whose turn it takes.
		public RoadSignal sign_;
		public int32 group;
	}

	/// A length of road between two junctions or ends.
	public class Stretch
	{
		public int32 line;
		public float from, to;
		public Arm start, end;
		/// For each row from `from` on: on a bridge, and in a tunnel.
		public List<float> rows = new .() ~ delete _;
		public List<bool> raised = new .() ~ delete _;
		public List<bool> covered = new .() ~ delete _;
	}

	public class Part
	{
		public List<MeshVertex> vertices = new .() ~ delete _;
		public List<uint32> indices = new .() ~ delete _;
	}

	public RoadSettings settings;
	public List<JunctionRule> rules = new .() ~ delete _;
	/// The height of the ground, or NaN where there is none.
	public delegate float(float x, float z) ground ~ delete _;
	public List<Line> lines = new .() ~ DeleteContainerAndItems!(_);
	public List<Junction> junctions = new .() ~ DeleteContainerAndItems!(_);
	public List<Stretch> stretches = new .() ~ DeleteContainerAndItems!(_);
	public List<RoadLot> lots = new .() ~ delete _;
	/// The meshes, a square of the map each.
	public Dictionary<int64, Part> parts = new .() ~ DeleteDictionaryAndValues!(_);
	public int32 bridges, tunnels;
	/// The lamps of the traffic lights: which junction and turn, 0 red 1 yellow 2 green, and where they are and face.
	public List<(int32 junction, int32 group, int32 lamp, Vector3 position, Vector3 forward)> lamps = new .() ~ delete _;

	List<Arm> mArms = new .() ~ DeleteContainerAndItems!(_);
	/// Where one road passes over another: the upper road, how far along it, and how far each way the gap reaches.
	struct Over
	{
		public int32 line;
		public float s;
		public float reach;
	}
	List<Over> mOvers = new .() ~ delete _;
	/// Segments by the square they are in.
	Dictionary<int64, List<(int32 line, int32 segment)>> mGrid = new .() ~ DeleteDictionaryAndValues!(_);
	const float GridSize = 16;

	/// Adds a road. Its points are close together already (a curve's samples).
	public void AddLine(Span<Vector3> points, bool loop, int32 lanes, bool oneWay, float pavement)
	{
		let line = new Line();
		for (let p in points)
		{
			if (!p.x.IsFinite || !p.y.IsFinite || !p.z.IsFinite || Math.Abs(p.x) > 1e6f || Math.Abs(p.z) > 1e6f)
				continue;
			if (!line.points.IsEmpty && Flat(p - line.points.Back).Length < 0.05f)
				continue;
			line.along.Add(line.points.IsEmpty ? 0 : line.along.Back + Flat(p - line.points.Back).Length);
			line.points.Add(p);
		}
		if (line.points.Count < 2 || line.Length < 1)
		{
			delete line;
			return;
		}
		line.loop = loop && line.points.Count > 3;
		line.lanes = Math.Clamp(lanes, 1, 12);
		line.oneWay = oneWay || lanes == 1;
		line.pavement = Math.Clamp(pavement, 0, 20);
		line.half = line.lanes * Math.Clamp(settings.laneWidth, 1, 20) * 0.5f + (line.pavement > 0 ? 0.2f : 0.6f);
		lines.Add(line);
	}

	public void Build()
	{
		FillGrid();
		FindJunctions();
		LevelJunctions();
		CutStretches();
		for (let stretch in stretches)
			FindBridges(stretch);
		for (let stretch in stretches)
			BuildStretch(stretch);
		for (let junction in junctions)
			BuildJunction(junction);
		FindLots();
		if (settings.buildings)
		{
			for (let lot in lots)
				BuildHouse(lot);
		}
	}

	// ---- lines ----

	static Vector3 Flat(Vector3 v) => .(v.x, 0, v.z);
	static float Turn(Vector3 a, Vector3 b) => a.x * b.z - a.z * b.x;

	float Wrap(Line line, float s)
	{
		if (line.loop)
			return s - Math.Floor(s / line.Length) * line.Length;
		return Math.Clamp(s, 0, line.Length);
	}

	/// The place a distance along a road, and which way it goes there (level). Bends are smooth: the way turns evenly
	/// between the middles of the line's segments.
	Vector3 At(Line line, float s, out Vector3 way)
	{
		let d = Wrap(line, s);
		int low = 0, high = line.along.Count - 1;
		while (high - low > 1)
		{
			let middle = (low + high) / 2;
			if (line.along[middle] <= d)
				low = middle;
			else
				high = middle;
		}
		let t = (d - line.along[low]) / Math.Max(line.along[high] - line.along[low], 1e-6f);
		Vector3 WayAt(int i)
		{
			let last = line.points.Count - 1;
			var before = i - 1, after = i + 1;
			if (line.loop && (i == 0 || i == last))
			{
				before = last - 1;
				after = 1;
				return Flat((line.points[last] - line.points[before]).Normalized + (line.points[after] - line.points[0]).Normalized).Normalized;
			}
			before = Math.Max(before, 0);
			after = Math.Min(after, last);
			return Flat(line.points[after] - line.points[before]).Normalized;
		}
		way = Vector3.Lerp(WayAt(low), WayAt(high), t).Normalized;
		return Vector3.Lerp(line.points[low], line.points[high], t);
	}

	/// A place on a road, some way to the right of its middle.
	public Vector3 Beside(Line line, float s, float right)
	{
		let p = At(line, s, let way);
		return p + RightOf(way) * right;
	}

	static Vector3 RightOf(Vector3 way) => Vector3.Cross(.Up, way);

	static int64 Key(int32 x, int32 z) => ((int64)x << 32) | (int64)(uint32)z;
	static int32 Square(float value, float size) => (int32)Math.Floor(value / size);

	void FillGrid()
	{
		for (int32 l < (int32)lines.Count)
		{
			let line = lines[l];
			for (int32 i < (int32)line.points.Count - 1)
			{
				let a = line.points[i], b = line.points[i + 1];
				for (int32 z = Square(Math.Min(a.z, b.z), GridSize); z <= Square(Math.Max(a.z, b.z), GridSize); z++)
				{
					for (int32 x = Square(Math.Min(a.x, b.x), GridSize); x <= Square(Math.Max(a.x, b.x), GridSize); x++)
					{
						List<(int32 line, int32 segment)> list;
						if (!mGrid.TryGetValue(Key(x, z), out list))
							mGrid[Key(x, z)] = list = new .();
						list.Add((l, i));
					}
				}
			}
		}
	}

	/// Calls `found` with the nearest place of each road segment within reach of a point.
	void Around(Vector3 point, float reach, delegate void(int32 line, float s, Vector3 place, float away) found)
	{
		let seen = scope HashSet<int64>();
		for (int32 z = Square(point.z - reach, GridSize); z <= Square(point.z + reach, GridSize); z++)
		{
			for (int32 x = Square(point.x - reach, GridSize); x <= Square(point.x + reach, GridSize); x++)
			{
				if (!mGrid.TryGetValue(Key(x, z), let list))
					continue;
				for (let entry in list)
				{
					if (!seen.Add(Key(entry.line, entry.segment)))
						continue;
					let line = lines[entry.line];
					let a = line.points[entry.segment], way = line.points[entry.segment + 1] - a;
					let flat = Flat(way);
					let t = Mathf.Clamp01(Vector3.Dot(Flat(point - a), flat) / Math.Max(flat.LengthSquared, 1e-9f));
					let place = a + way * t;
					let away = Flat(place - point).Length;
					if (away <= reach)
						found(entry.line, Mathf.Lerp(line.along[entry.segment], line.along[entry.segment + 1], t), place, away);
				}
			}
		}
	}

	// ---- junctions ----

	void FindJunctions()
	{
		let links = scope List<(Touch a, Touch b)>();
		// Where two roads cross, seen from above.
		for (let square in mGrid)
		{
			let list = square.value;
			for (int i < list.Count)
			{
				for (int j = i + 1; j < list.Count; j++)
				{
					let one = list[i], two = list[j];
					let first = lines[one.line], second = lines[two.line];
					if (one.line == two.line)
					{
						let apart = Math.Abs(one.segment - two.segment);
						if (apart <= 1 || (first.loop && apart >= first.points.Count - 2))
							continue;
					}
					let a = first.points[one.segment], u = first.points[one.segment + 1] - a;
					let b = second.points[two.segment], v = second.points[two.segment + 1] - b;
					let turn = Turn(u, v);
					if (Math.Abs(turn) < 1e-6f)
						continue;
					let t = Turn(b - a, v) / turn, w = Turn(b - a, u) / turn;
					if (t < 0 || t > 1 || w < 0 || w > 1)
						continue;
					let p = a + u * t, q = b + v * w;
					// Segments that share several squares count in the one they cross in.
					if (Key(Square(p.x, GridSize), Square(p.z, GridSize)) != square.key)
						continue;
					let s = Mathf.Lerp(first.along[one.segment], first.along[one.segment + 1], t);
					let r = Mathf.Lerp(second.along[two.segment], second.along[two.segment + 1], w);
					if (Math.Abs(p.y - q.y) <= settings.joinHeight)
					{
						links.Add((.() { line = one.line, s = s }, .() { line = two.line, s = r }));
						continue;
					}
					// The gap: across the lower road, with room for the upper one's own width at a slant.
					let upper = p.y > q.y;
					let over = upper ? first : second, under = upper ? second : first;
					let sine = Math.Max(Math.Abs(turn) / Math.Max(Flat(u).Length * Flat(v).Length, 1e-6f), 0.25f);
					let slant = Math.Sqrt(Math.Max(1 - sine * sine, 0)) / sine;
					mOvers.Add(.() { line = upper ? one.line : two.line, s = upper ? s : r, reach = (under.Outer + 2) / sine + over.Outer * (1 + slant) });
				}
			}
		}
		// Ends that stop on, or just short of, another road (or another end).
		for (int32 l < (int32)lines.Count)
		{
			let line = lines[l];
			if (line.loop)
				continue;
			for (int end < 2)
			{
				let s = end == 0 ? 0 : line.Length;
				let p = end == 0 ? line.points[0] : line.points.Back;
				float best = float.MaxValue;
				Touch to = default;
				Around(p, 40, scope [&] (other, at, place, away) =>
					{
						let reach = lines[other].Outer + 3;
						if (away > reach || away >= best || Math.Abs(place.y - p.y) > settings.joinHeight)
							return;
						// Not the road's own beginning, unless it comes back to itself.
						if (other == l && Math.Abs(at - s) < reach * 2 + 6)
							return;
						best = away;
						to = .() { line = other, s = at };
					});
				if (best < float.MaxValue)
					links.Add((.() { line = l, s = s }, to));
			}
			// A sharp corner is a junction of two arms, or the inside of the bend would fold over itself.
			for (int i = 1; i < line.points.Count - 1; i++)
			{
				let before = Flat(line.points[i] - line.points[i - 1]).Normalized, after = Flat(line.points[i + 1] - line.points[i]).Normalized;
				if (Vector3.Dot(before, after) < 0.9f)
					links.Add((.() { line = l, s = line.along[i] }, .() { line = l, s = line.along[i] }));
			}
		}

		// Touches near each other on one road are the same junction.
		let touches = scope List<Touch>();
		let group = scope List<int32>();
		int32 Find(int32 i)
		{
			var at = i;
			while (group[at] != at)
				at = group[at] = group[group[at]];
			return at;
		}
		for (let link in links)
		{
			let first = (int32)touches.Count;
			touches.Add(link.a);
			touches.Add(link.b);
			group.Add(first);
			group.Add(first);
		}
		// How far each touch keeps other junctions off: across the widest road there.
		let width = scope List<float>();
		for (int i < touches.Count)
			width.Add(lines[touches[i ^ 1].line].half + 1);
		let order = scope List<int32>();
		for (int32 i < (int32)touches.Count)
			order.Add(i);
		order.Sort(scope (a, b) =>
			{
				let byLine = touches[a].line <=> touches[b].line;
				return byLine != 0 ? byLine : (touches[a].s != touches[b].s ? touches[a].s <=> touches[b].s : a <=> b);
			});
		bool Near(int32 a, int32 b)
		{
			let line = lines[touches[a].line];
			var gap = Math.Abs(touches[a].s - touches[b].s);
			if (line.loop)
				gap = Math.Min(gap, line.Length - gap);
			return gap <= width[a] + width[b];
		}
		for (int i < order.Count)
		{
			for (int j = i + 1; j < order.Count && touches[order[i]].line == touches[order[j]].line; j++)
			{
				if (Near(order[i], order[j]))
					group[Find(order[j])] = Find(order[i]);
				else
					break;
			}
			let line = lines[touches[order[i]].line];
			if (line.loop && (i == 0 || touches[order[i - 1]].line != touches[order[i]].line))
			{
				// The last on a loop may be beside its first.
				int last = i;
				while (last + 1 < order.Count && touches[order[last + 1]].line == touches[order[i]].line)
					last++;
				if (last != i && Near(order[i], order[last]))
					group[Find(order[last])] = Find(order[i]);
			}
		}

		// Junctions too close together for their corners to fit are one junction, which may then be too close to the next.
		for (int round < 8)
		{
			PlaceJunctions(touches, order, scope => Find);
			bool joined = false;
			let last = scope Dictionary<int32, Arm>();
			for (let arm in mArms)
			{
				if (arm.sign > 0)
					last[arm.touch] = arm;
			}
			for (let arm in mArms)
			{
				if (arm.sign > 0 || arm.previous < 0)
					continue;
				if (!last.TryGetValue(arm.previous, let from))
					continue;
				if (from.junction != arm.junction && arm.room < 45 && from.wanted + arm.wanted + 1 > arm.room)
				{
					let a = Find(arm.touch), b = Find(from.touch);
					joined |= a != b;
					group[a] = b;
				}
			}
			if (!joined)
				break;
		}
		for (let junction in junctions)
			Control(junction);
	}

	/// Makes the junctions of groups of touches, and the arms that leave them.
	void PlaceJunctions(List<Touch> touches, List<int32> order, delegate int32(int32) Find)
	{
		ClearAndDeleteItems!(junctions);
		ClearAndDeleteItems!(mArms);
		let byGroup = scope Dictionary<int32, Junction>();
		let counts = scope Dictionary<int32, int32>();
		for (let i in order)
		{
			let root = Find(i);
			Junction junction;
			if (!byGroup.TryGetValue(root, out junction))
			{
				junctions.Add(byGroup[root] = junction = new Junction());
				counts[root] = 0;
			}
			junction.center += At(lines[touches[i].line], touches[i].s, ?);
			counts[root]++;
		}
		for (let entry in byGroup)
			entry.value.center = entry.value.center / counts[entry.key];
		TakeRules();

		// Each road's touches of one junction in a row are one crossing of it: an arm out of either side.
		for (int i = 0; i < order.Count;)
		{
			let l = touches[order[i]].line;
			let line = lines[l];
			let runs = scope List<(Junction junction, float from, float to, int32 first, int32 last)>();
			for (; i < order.Count && touches[order[i]].line == l; i++)
			{
				let junction = byGroup[Find(order[i])];
				let s = touches[order[i]].s;
				if (!runs.IsEmpty && runs.Back.junction == junction && s - runs.Back.to <= 40)
				{
					runs[runs.Count - 1].to = s;
					runs[runs.Count - 1].last = order[i];
				}
				else
					runs.Add((junction, s, s, order[i], order[i]));
			}
			if (line.loop && runs.Count > 1 && runs[0].junction == runs.Back.junction && runs[0].from + line.Length - runs.Back.to <= 40)
			{
				runs[0].from = runs.Back.from - line.Length;
				runs[0].first = runs.Back.first;
				runs.PopBack();
			}
			for (let run in runs)
			{
				let next = runs[(@run.Index + 1) % runs.Count];
				let previous = runs[(@run.Index + runs.Count - 1) % runs.Count];
				float after = (@run.Index + 1 < runs.Count) ? next.from - run.to : (line.loop ? next.from + line.Length - run.to : line.Length - run.to);
				float before = (@run.Index > 0) ? run.from - previous.to : (line.loop ? run.from + line.Length - previous.to : run.from);
				void AddArm(float s, int32 sign, float room, int32 touch, int32 previousTouch, bool ends)
				{
					if (room < 1)
						return;
					let arm = new Arm();
					arm.junction = run.junction;
					arm.line = l;
					arm.s = s;
					arm.sign = sign;
					arm.room = room;
					arm.touch = touch;
					arm.previous = previousTouch;
					arm.ends = ends;
					mArms.Add(arm);
					run.junction.arms.Add(arm);
				}
				AddArm(run.from, -1, before, run.first, (@run.Index > 0 || line.loop) ? previous.last : -1, !line.loop && @run.Index == 0);
				AddArm(run.to, 1, after, run.last, -1, !line.loop && @run.Index == runs.Count - 1);
			}
		}
		for (let junction in junctions)
			SizeJunction(junction);
		// What is left of a road past the junction it ends in is not worth an arm.
		for (let junction in junctions)
		{
			let before = junction.arms.Count;
			for (int i = junction.arms.Count - 1; i >= 0; i--)
			{
				let arm = junction.arms[i];
				if (arm.ends && arm.room < arm.cut + 2 && junction.arms.Count > 1)
					junction.arms.RemoveAt(i);
			}
			if (junction.arms.Count != before)
				SizeJunction(junction);
		}
	}

	/// Gives each rule to the junction nearest it, each junction one rule.
	void TakeRules()
	{
		for (let junction in junctions)
			junction.rule.control = settings.control;
		for (int32 r < (int32)rules.Count)
		{
			Junction best = null;
			float near = 25;
			for (let junction in junctions)
			{
				let away = (junction.center - rules[r].position).Length;
				if (junction.own < 0 && away < near)
				{
					near = away;
					best = junction;
				}
			}
			if (best == null)
				continue;
			best.own = r;
			best.rule = rules[r];
			if (best.rule.control == .Automatic)
				best.rule.control = settings.control;
		}
	}

	/// How far two arms are from facing each other (0: straight across).
	static float Bend(Arm a, Arm b) => Math.Abs(Mathf.PI - Between(a, b));

	/// Whether traffic arrives by an arm.
	bool Arrives(Arm arm) => !lines[arm.line].oneWay || arm.sign < 0;

	/// Decides who goes first.
	void Control(Junction junction)
	{
		let arms = junction.arms;
		junction.control = junction.rule.control;
		if (arms.Count < 3 && junction.control != .Roundabout)
		{
			junction.control = .None;
			return;
		}
		int32 widest = 0;
		for (let arm in arms)
			widest = Math.Max(widest, lines[arm.line].lanes);
		if (junction.control == .Automatic)
			junction.control = widest >= (arms.Count > 3 ? 3 : 4) ? .TrafficLights : (arms.Count == 3 ? .StopSideRoads : .StopAllWays);
		// The main road: the widest two arms that carry straight on.
		Arm first = null, second = null;
		float best = float.MinValue;
		for (let a in arms)
		{
			for (let b in arms)
			{
				if (a == b || Bend(a, b) > 0.8f)
					continue;
				let score = (lines[a.line].lanes + lines[b.line].lanes) - Bend(a, b) + (a.line == b.line ? 0.5f : 0);
				if (score > best)
				{
					best = score;
					first = a;
					second = b;
				}
			}
		}
		for (let arm in arms)
		{
			arm.group = -1;
			let side = arm != first && arm != second;
			switch (junction.control)
			{
			case .GiveWay: arm.sign_ = side ? .GiveWay : .Free;
			case .StopSideRoads: arm.sign_ = side ? .Stop : .Free;
			case .StopAllWays: arm.sign_ = .Stop;
			case .TrafficLights: arm.sign_ = .Red;
			case .Roundabout: arm.sign_ = .GiveWay;
			default: arm.sign_ = .Free;
			}
			if (!Arrives(arm))
				arm.sign_ = .Free;
		}
		if (junction.control != .TrafficLights)
			return;
		// Arms that face each other have green together.
		for (let arm in arms)
		{
			if (arm.group >= 0 || arm.sign_ != .Red)
				continue;
			arm.group = junction.groups++;
			Arm facing = null;
			for (let other in arms)
			{
				if (other.group < 0 && other.sign_ == .Red && Bend(arm, other) < 0.8f && (facing == null || Bend(arm, other) < Bend(arm, facing)))
					facing = other;
			}
			if (facing != null)
				facing.group = arm.group;
		}
	}

	/// What a turn of a junction's traffic lights shows at a time (seconds of the shared clock).
	public static RoadSignal SignalOf(JunctionRule rule, int32 groups, int32 group, double seconds)
	{
		if (groups <= 0 || group < 0)
			return .Free;
		// Everyone waits a second and a half between turns, for the junction to clear.
		let green = (double)Math.Clamp(rule.green, 1, 600), yellow = (double)Math.Clamp(rule.yellow, 0.5f, 30), turn = green + yellow + 1.5;
		let whole = turn * Math.Max(groups, 2);
		let at = seconds - Math.Floor(seconds / whole) * whole - turn * group;
		return at < 0 || at >= green + yellow ? .Red : (at < green ? .Green : .Yellow);
	}

	/// The arm's cross-section a distance out: its middle, and which way it leaves.
	Vector3 Out(Arm arm, float distance, out Vector3 way)
	{
		let place = At(lines[arm.line], arm.s + arm.sign * distance, out way);
		way = way * arm.sign;
		return place;
	}

	/// Where the edges of two neighbouring arms meet, each `a` and `b` metres from its own middle; how far that is along
	/// each arm. False when they (almost) face each other, or meet behind.
	bool EdgesMeet(Arm one, Arm two, float a, float b, float reach, out Vector3 meet, out float along, out float across)
	{
		let p = Out(one, reach, let u) - RightOf(u) * a;
		let q = Out(two, reach, let v) + RightOf(v) * b;
		meet = (p + q) * 0.5f;
		along = across = 0;
		let turn = Turn(u, v);
		if (Math.Abs(turn) < 0.17f)
			return false;
		along = Turn(q - p, v) / turn;
		across = Turn(q - p, u) / turn;
		meet = p + u * along;
		along += reach;
		across += reach;
		return true;
	}

	/// The turn from one arm to the next, anticlockwise seen from above (0 to 2 pi).
	static float Between(Arm one, Arm two)
	{
		let turn = two.angle - one.angle;
		return turn > 1e-4f ? turn : turn + Mathf.PI * 2;
	}

	static void Stop(Arm arm)
	{
		arm.cut = Math.Min(Math.Min(arm.wanted, 45), arm.room * (arm.ends ? 0.95f : 0.48f));
	}

	/// Works out how far each arm has to stop from the middle for its neighbours' corners to fit.
	void SizeJunction(Junction junction)
	{
		let arms = junction.arms;
		float widest = 1;
		for (let arm in arms)
			widest = Math.Max(widest, lines[arm.line].half);
		for (let arm in arms)
		{
			let p = Out(arm, Math.Min(widest * 2, arm.room), ?) - junction.center;
			// Anticlockwise from X, seen from above (Z up the page).
			arm.angle = Math.Atan2(p.z, p.x);
			arm.cut = Math.Min(widest, arm.room * 0.45f);
		}
		arms.Sort(scope (a, b) => a.angle <=> b.angle);
		if (arms.Count < 2)
			return;
		let wanted = scope List<float>();
		for (int pass < 3)
		{
			wanted.Clear();
			for (let arm in arms)
				wanted.Add(arms.Count > 2 ? 2 : 1);
			for (int i < arms.Count)
			{
				let j = (i + 1) % arms.Count;
				let one = arms[i], two = arms[j];
				let turn = Between(one, two);
				if (turn > Mathf.PI * 0.97f)
					continue;
				let first = lines[one.line], second = lines[two.line];
				let reach = Math.Min(one.cut, two.cut);
				let round = Math.Min(Math.Max(settings.cornerRadius, 0.5f) / Math.Tan(Math.Max(turn, 0.35f) * 0.5f), 14);
				if (EdgesMeet(one, two, first.half, second.half, reach, ?, let a, let b))
				{
					wanted[i] = Math.Max(wanted[i], a + round);
					wanted[j] = Math.Max(wanted[j], b + round);
				}
				if (EdgesMeet(one, two, first.Outer, second.Outer, reach, ?, let c, let d))
				{
					wanted[i] = Math.Max(wanted[i], c + 0.5f);
					wanted[j] = Math.Max(wanted[j], d + 0.5f);
				}
			}
			for (int i < arms.Count)
			{
				arms[i].wanted = wanted[i];
				Stop(arms[i]);
			}
		}
		// Where roads leave from different places in a wide junction: further out, until each is clear of the next as seen
		// from the middle, for the surface is a fan from there.
		for (int step < 24)
		{
			for (let arm in arms)
			{
				let p = Out(arm, arm.cut, ?) - junction.center;
				arm.angle = Math.Atan2(p.z, p.x);
			}
			arms.Sort(scope (a, b) => a.angle <=> b.angle);
			bool clear = true;
			for (int i < arms.Count)
			{
				let one = arms[i], two = arms[(i + 1) % arms.Count];
				let p = Flat(Out(one, one.cut, let u) - junction.center), q = Flat(Out(two, two.cut, let v) - junction.center);
				bool behind = Vector3.Dot(p, u) < 0.3f;
				bool across = Between(one, two) < Mathf.PI && Turn(p - RightOf(u) * lines[one.line].Outer, q + RightOf(v) * lines[two.line].Outer) < 0;
				if (!behind && !across)
					continue;
				clear = false;
				one.wanted += 1.5f;
				Stop(one);
				if (across)
				{
					two.wanted += 1.5f;
					Stop(two);
				}
			}
			if (clear)
				break;
		}
		junction.ring = 0;
		if (junction.rule.control == .Roundabout)
			SizeRoundabout(junction);
		junction.radius = 0;
		for (let arm in arms)
			junction.radius = Math.Max(junction.radius, Math.Sqrt(arm.cut * arm.cut + lines[arm.line].Outer * lines[arm.line].Outer));
	}

	/// A ring large enough for its roads to join it apart from each other, as far as they are long enough for it.
	void SizeRoundabout(Junction junction)
	{
		let arms = junction.arms;
		int32 widest = 1;
		float room = float.MaxValue, walk = 0;
		for (let arm in arms)
		{
			let line = lines[arm.line];
			widest = Math.Max(widest, line.oneWay ? line.lanes : (line.lanes + 1) / 2);
			room = Math.Min(room, arm.room * (arm.ends ? 0.9f : 0.46f));
			walk = Math.Max(walk, line.pavement);
		}
		let road = Math.Min(widest, 3) * Math.Clamp(settings.laneWidth, 1, 20) + 2;
		let round = Math.Clamp(settings.cornerRadius, 1, 8);
		var ring = (junction.rule.island > 0 ? Math.Clamp(junction.rule.island, 1, 60) : 7) + road;
		for (; ring < 70; ring += 1)
		{
			bool fits = true;
			for (int i < arms.Count)
			{
				let next = arms[(i + 1) % arms.Count];
				float Half(Arm arm) => Math.Asin(Math.Min(lines[arm.line].Outer / ring, 1));
				fits &= Between(arms[i], next) > Half(arms[i]) + Half(next) + 2 / ring;
			}
			if (fits)
				break;
		}
		ring = Math.Max(Math.Min(ring, room - 1), 3);
		junction.ring = ring;
		junction.island = Math.Max(ring - road, 1);
		for (let arm in arms)
			arm.cut = Math.Min(ring + round, Math.Max(room, 1));
	}

	/// Brings the roads to one height where they meet, easing back to their own over the next stretch.
	void LevelJunctions()
	{
		for (int32 l < (int32)lines.Count)
		{
			let line = lines[l];
			let mine = scope List<Arm>();
			for (let junction in junctions)
			{
				for (let arm in junction.arms)
				{
					if (arm.line == l)
						mine.Add(arm);
				}
			}
			if (mine.IsEmpty)
				continue;
			// All from the heights as they were drawn.
			for (int i < line.points.Count)
			{
				float left = 1, total = 0, sum = 0;
				for (let arm in mine)
				{
					var out_ = (line.along[i] - arm.s) * arm.sign;
					if (line.loop)
						out_ -= Math.Floor(out_ / line.Length + 0.5f) * line.Length;
					// Behind the arm is the junction's own middle.
					if (out_ < -arm.cut * 2 - 1)
						continue;
					let ease = Math.Clamp(arm.room - arm.cut, 4, 40);
					let weight = 1 - Mathf.SmoothStep(0, 1, Mathf.Clamp01((out_ - arm.cut) / ease));
					left *= 1 - weight;
					total += weight * weight;
					sum += weight * weight * arm.junction.center.y;
				}
				if (total > 1e-6f)
					line.points[i].y = Mathf.Lerp(line.points[i].y, sum / total, 1 - left);
			}
		}
	}

	// ---- stretches ----

	void CutStretches()
	{
		for (int32 l < (int32)lines.Count)
		{
			let line = lines[l];
			let leaving = scope List<Arm>(), arriving = scope List<Arm>();
			for (let junction in junctions)
			{
				for (let arm in junction.arms)
				{
					if (arm.line == l)
						(arm.sign > 0 ? leaving : arriving).Add(arm);
				}
			}
			void Add(float from, float to, Arm start, Arm end)
			{
				if (to - from < 0.05f)
					return;
				let stretch = new Stretch();
				stretch.line = l;
				stretch.from = from;
				stretch.to = to;
				stretch.start = start;
				stretch.end = end;
				stretches.Add(stretch);
			}
			if (leaving.IsEmpty && arriving.IsEmpty)
			{
				// A road dropped by the junction it is wholly inside of is not there at all.
				bool touched = false;
				for (let arm in mArms)
					touched |= arm.line == l;
				if (!touched)
					Add(0, line.Length, null, null);
				continue;
			}
			for (let arm in leaving)
			{
				Arm next = null;
				float gap = float.MaxValue;
				for (let other in arriving)
				{
					var away = other.s - arm.s;
					if (line.loop && away <= 0.01f)
						away += line.Length;
					if (away > 0 && away < gap)
					{
						gap = away;
						next = other;
					}
				}
				Add(arm.s + arm.cut, next != null ? arm.s + gap - next.cut : line.Length, arm, next);
			}
			for (let arm in arriving)
			{
				if (arm.ends)
					Add(0, arm.s - arm.cut, null, arm);
			}
		}
	}

	bool IsRaised(Vector3 p)
	{
		let height = ground(p.x, p.z);
		return !height.IsNaN && p.y - height > settings.bridgeHeight;
	}

	void FindBridges(Stretch stretch)
	{
		let line = lines[stretch.line];
		stretch.rows.Add(stretch.from);
		for (float s = (Math.Floor(stretch.from / Row) + 1) * Row; s < stretch.to - 0.3f; s += Row)
		{
			if (s > stretch.from + 0.3f)
				stretch.rows.Add(s);
		}
		stretch.rows.Add(stretch.to);
		let lengths = stretch.rows.Count - 1;
		let deep = scope List<bool>();
		for (int i < lengths)
		{
			let s = (stretch.rows[i] + stretch.rows[i + 1]) * 0.5f;
			let p = At(line, s, ?);
			let height = ground(p.x, p.z);
			var raised = !height.IsNaN && p.y - height > settings.bridgeHeight;
			for (let over in mOvers)
			{
				if (over.line != stretch.line)
					continue;
				var away = Math.Abs(s - over.s);
				if (line.loop)
					away = Math.Min(away - Math.Floor(away / line.Length) * line.Length, line.Length - (away - Math.Floor(away / line.Length) * line.Length));
				raised |= away < over.reach + Row;
			}
			stretch.raised.Add(raised);
			stretch.covered.Add(!height.IsNaN && !raised && height - p.y > settings.tunnelHeight + 0.5f);
			deep.Add(!height.IsNaN && !raised && height - p.y > settings.tunnelDepth);
		}
		// Two bridges almost touching are one, and a cover too thin to be a tunnel anywhere is a cutting.
		void Runs(List<bool> list, bool value, delegate void(int from, int to) each)
		{
			for (int i = 0; i < list.Count;)
			{
				int end = i;
				while (end + 1 < list.Count && list[end + 1] == list[i])
					end++;
				if (list[i] == value)
					each(i, end);
				i = end + 1;
			}
		}
		Runs(stretch.raised, false, scope (from, to) =>
			{
				if (from > 0 && to < lengths - 1 && stretch.rows[to + 1] - stretch.rows[from] < 12)
				{
					for (int i = from; i <= to; i++)
						stretch.raised[i] = true;
				}
			});
		Runs(stretch.covered, true, scope (from, to) =>
			{
				bool any = false;
				for (int i = from; i <= to; i++)
					any |= deep[i];
				for (int i = from; i <= to && !any; i++)
					stretch.covered[i] = false;
			});
		Runs(stretch.raised, true, scope [&] (from, to) => { bridges++; });
		Runs(stretch.covered, true, scope [&] (from, to) => { tunnels++; });
	}

	// ---- meshes ----

	Part PartAt(Vector3 p)
	{
		let key = Key(Square(p.x, Tile), Square(p.z, Tile));
		Part part;
		if (!parts.TryGetValue(key, out part))
			parts[key] = part = new Part();
		return part;
	}

	/// A flat piece, its corners in order round it, facing `normal`.
	void Face(Part part, Vector3 normal, Color color, params Span<Vector3> corners)
	{
		let start = (uint32)part.vertices.Count;
		let shade = color.ToABGR();
		let along = Math.Abs(normal.y) > 0.7f;
		for (let p in corners)
			part.vertices.Add(.(p, normal, shade, along ? Vector2(p.x, p.z) * 0.25f : Vector2(p.x + p.z, p.y) * 0.25f));
		for (int i = 1; i + 1 < corners.Length; i++)
		{
			let a = corners[0], b = corners[i], c = corners[i + 1];
			let turned = Vector3.Dot(Vector3.Cross(b - a, c - a), normal) < 0;
			part.indices.Add(start);
			part.indices.Add(start + (uint32)(turned ? i + 1 : i));
			part.indices.Add(start + (uint32)(turned ? i : i + 1));
		}
	}

	/// A box standing up: its middle at the bottom, half its size to its right and forward.
	void Box(Part part, Vector3 bottom, Vector3 forward, float halfX, float halfZ, float height, Color color, bool under = false)
	{
		let right = RightOf(forward) * halfX, ahead = forward * halfZ, up = Vector3(0, height, 0);
		Vector3[4] c = .(bottom - right - ahead, bottom + right - ahead, bottom + right + ahead, bottom - right + ahead);
		Vector3[4] n = .(-forward, RightOf(forward), forward, -RightOf(forward));
		for (int i < 4)
			Face(part, n[i], color, c[i], c[(i + 1) % 4], c[(i + 1) % 4] + up, c[i] + up);
		Face(part, .Up, color, c[0] + up, c[1] + up, c[2] + up, c[3] + up);
		if (under)
			Face(part, -Vector3.Up, color, c[0], c[1], c[2], c[3]);
	}

	/// A line painted along a road.
	struct Stripe
	{
		public float from, to;
		public bool dashed;
	}

	void Stripes(Line line, List<Stripe> stripes)
	{
		let lane = Math.Clamp(settings.laneWidth, 1, 20);
		let left = -line.lanes * lane * 0.5f;
		if (line.pavement <= 0)
			stripes.Add(.() { from = left - 0.1f, to = left + 0.05f });
		for (int i = 1; i < line.lanes; i++)
		{
			let x = left + i * lane;
			if (!line.oneWay && line.lanes >= 4 && i == line.lanes / 2)
			{
				// Two ways with several lanes each: never cross.
				stripes.Add(.() { from = x - 0.2f, to = x - 0.08f });
				stripes.Add(.() { from = x + 0.08f, to = x + 0.2f });
			}
			else
				stripes.Add(.() { from = x - 0.07f, to = x + 0.07f, dashed = true });
		}
		if (line.pavement <= 0)
			stripes.Add(.() { from = -left - 0.05f, to = -left + 0.1f });
	}

	/// How far down the side of a road that is not a bridge goes.
	float Foot(Vector3 p)
	{
		let height = ground(p.x, p.z);
		return height.IsNaN ? -0.6f : Math.Clamp(height - p.y - 0.4f, -settings.bridgeHeight - 2, -0.6f);
	}

	void BuildStretch(Stretch stretch)
	{
		let line = lines[stretch.line];
		let stripes = scope List<Stripe>();
		Stripes(line, stripes);
		// Where a crossing and a stop line are painted, from each end.
		let roomy = stretch.to - stretch.from > 14;
		bool Crosses(Arm arm) => arm != null && arm.junction.arms.Count > 2 && arm.junction.rule.crossings && line.pavement > 0 && roomy;
		bool Stops(Arm arm) => arm != null && arm.sign_ != .Free && roomy;
		float LineAt(Arm arm) => Crosses(arm) ? 4.5f : 0.5f;
		let cuts = scope List<float>();
		cuts.AddRange(stretch.rows);
		if (Crosses(stretch.start))
			cuts.AddRange(float[?](stretch.from + 0.5f, stretch.from + 3.5f));
		if (Crosses(stretch.end))
			cuts.AddRange(float[?](stretch.to - 0.5f, stretch.to - 3.5f));
		if (Stops(stretch.start))
			cuts.AddRange(float[?](stretch.from + LineAt(stretch.start), stretch.from + LineAt(stretch.start) + 0.4f));
		if (Stops(stretch.end))
			cuts.AddRange(float[?](stretch.to - LineAt(stretch.end), stretch.to - LineAt(stretch.end) - 0.4f));
		cuts.Sort();
		int row = 0;
		for (int i = 0; i + 1 < cuts.Count; i++)
		{
			let s = cuts[i], e = cuts[i + 1];
			if (e - s < 0.001f)
				continue;
			let middle = (s + e) * 0.5f;
			while (row + 1 < stretch.raised.Count && stretch.rows[row + 1] <= middle)
				row++;
			let a = At(line, s, let wayA), b = At(line, e, let wayB);
			let rightA = RightOf(wayA), rightB = RightOf(wayB);
			let part = PartAt(a);
			void Strip(float from, float to, float y, Color color) =>
				Face(part, .Up, color, a + rightA * from + .(0, y, 0), a + rightA * to + .(0, y, 0), b + rightB * to + .(0, y, 0), b + rightB * from + .(0, y, 0));
			void Side(float x, float low, float high, float facing, Color color) =>
				Face(part, ((rightA + rightB) * facing).Normalized, color, a + rightA * x + .(0, low, 0), a + rightA * x + .(0, high, 0), b + rightB * x + .(0, high, 0), b + rightB * x + .(0, low, 0));

			// The surface: paint and asphalt side by side in one plane, so that neither flickers through the other.
			let fromStart = middle - stretch.from, toEnd = stretch.to - middle;
			let nearStart = fromStart < toEnd;
			let arm = nearStart ? stretch.start : stretch.end;
			let distance = nearStart ? fromStart : toEnd;
			let crossing = Crosses(arm) && distance < 4.5f;
			if (crossing && distance > 0.5f && distance < 3.5f)
			{
				let count = Math.Max((int)(line.half * 2 / 0.5f) | 1, 3);
				for (int n < count)
					Strip(-line.half + line.half * 2 * n / count, -line.half + line.half * 2 * (n + 1) / count, 0, (n % 2 == 1) ? settings.paint : settings.asphalt);
			}
			else if (Stops(arm) && distance > LineAt(arm) && distance < LineAt(arm) + 0.4f)
			{
				// Across the lanes that arrive at the junction: solid to stop at, broken to give way at.
				bool left = nearStart != settings.driveOnLeft;
				let center = line.oneWay ? (left ? line.half : -line.half) : (line.lanes / 2 - line.lanes * 0.5f) * Math.Clamp(settings.laneWidth, 1, 20);
				let from = left ? -line.half : center, to = left ? center : line.half;
				Strip(-line.half, from, 0, settings.asphalt);
				let count = arm.sign_ == .GiveWay ? Math.Max((int)((to - from) / 0.5f) | 1, 3) : 1;
				for (int n < count)
					Strip(from + (to - from) * n / count, from + (to - from) * (n + 1) / count, 0, (n % 2 == 0) ? settings.paint : settings.asphalt);
				Strip(to, line.half, 0, settings.asphalt);
			}
			else
			{
				float x = -line.half;
				for (let stripe in stripes)
				{
					Strip(x, stripe.from, 0, settings.asphalt);
					let painted = !stripe.dashed || (((int)Math.Floor(middle / Row) % 3 + 3) % 3 == 0 && !crossing);
					Strip(stripe.from, stripe.to, 0, painted ? settings.paint : settings.asphalt);
					x = stripe.to;
				}
				Strip(x, line.half, 0, settings.asphalt);
			}

			let raised = stretch.raised[row];
			let walk = line.pavement > 0 ? Kerb : 0;
			for (int side = -1; side <= 1; side += 2)
			{
				let inner = line.half * side, outer = line.Outer * side;
				if (line.pavement > 0)
				{
					Side(inner, 0, Kerb, -side, settings.pavement);
					Strip(inner, outer, Kerb, settings.pavement);
				}
				if (raised)
				{
					let edge = outer + ParapetWidth * side;
					Side(outer, walk, Parapet, -side, settings.cement);
					Strip(outer, edge, Parapet, settings.cement);
					Side(edge, -DeckDepth, Parapet, side, settings.cement);
				}
				else
				{
					// Down to the ground, where the road is a little above it.
					let c = a + rightA * outer, d = b + rightB * outer;
					Face(part, ((rightA + rightB) * side).Normalized, settings.cement, c + .(0, Foot(c), 0), c + .(0, walk, 0), d + .(0, walk, 0), d + .(0, Foot(d), 0));
				}
			}
			if (raised)
			{
				let edge = line.Outer + ParapetWidth;
				Face(part, -Vector3.Up, settings.cement, a - rightA * edge - .(0, DeckDepth, 0), a + rightA * edge - .(0, DeckDepth, 0), b + rightB * edge - .(0, DeckDepth, 0), b - rightB * edge - .(0, DeckDepth, 0));
			}
			if (stretch.covered[row])
				Lining(part, line, a, rightA, b, rightB);
			// The ends of a bridge's deck and parapets, and of a road that just stops.
			bool Same(int way) => row + way >= 0 && row + way < stretch.raised.Count && stretch.raised[row + way] == raised && stretch.covered[row + way] == stretch.covered[row];
			for (int end < 2)
			{
				let p = end == 0 ? a : b, right = end == 0 ? rightA : rightB;
				let facing = end == 0 ? -wayA : wayB;
				if (Math.Abs((end == 0 ? s : e) - (end == 0 ? stretch.rows[row] : stretch.rows[row + 1])) > 0.01f || Same(end == 0 ? -1 : 1))
					continue;
				let last = end == 0 ? row == 0 : row == stretch.raised.Count - 1;
				let meets = last && (end == 0 ? stretch.start : stretch.end) != null;
				if (stretch.covered[row])
					Portal(part, line, p, right, facing);
				if (meets)
					continue;
				if (!raised && !last && stretch.raised[row + (end == 0 ? -1 : 1)])
				{
					// The end of the embankment, seen from under the bridge.
					let c = p - right * line.Outer, d = p + right * line.Outer;
					Face(part, facing, settings.cement, c + .(0, Foot(c), 0), c, d, d + .(0, Foot(d), 0));
				}
				let edge = line.Outer + (raised ? ParapetWidth : 0);
				void Plate(float from, float to, float low, float high, Vector3 normal) =>
					Face(part, normal, settings.cement, p + right * from + .(0, low, 0), p + right * from + .(0, high, 0), p + right * to + .(0, high, 0), p + right * to + .(0, low, 0));
				if (raised || last)
					Plate(-edge, edge, raised ? -DeckDepth : -0.6f, 0, facing);
				if (last && line.pavement > 0)
				{
					Plate(-line.Outer, -line.half, 0, Kerb, facing);
					Plate(line.half, line.Outer, 0, Kerb, facing);
				}
				if (raised)
				{
					Plate(-edge, -line.Outer, 0, Parapet, facing);
					Plate(line.Outer, edge, 0, Parapet, facing);
				}
				if (raised && last)
				{
					// Nobody drives off a bridge that is not finished.
					let wall = p - facing * ParapetWidth;
					Box(part, wall + facing * (ParapetWidth * 0.5f), facing, line.Outer, ParapetWidth * 0.5f, Parapet, settings.cement);
				}
			}
		}
		Pillars(stretch);
		if (settings.streetLights)
			Lamps(stretch);
		if (Stops(stretch.start))
			Sign(stretch.start, LineAt(stretch.start));
		if (Stops(stretch.end))
			Sign(stretch.end, LineAt(stretch.end));
	}

	/// A flat many-sided plate facing a way, its middle at a place.
	void Disc(Part part, Vector3 middle, Vector3 facing, float radius, int sides, float turn, Color color)
	{
		let right = RightOf(facing);
		let corners = scope Vector3[sides];
		for (int i < sides)
		{
			let angle = turn + Mathf.PI * 2 * i / sides;
			corners[i] = middle + right * (Math.Cos(angle) * radius) + .(0, Math.Sin(angle) * radius, 0);
		}
		Face(part, facing, color, params corners);
	}

	/// The sign or traffic light beside a stop line, facing whoever arrives.
	void Sign(Arm arm, float line_)
	{
		let line = lines[arm.line];
		let p = Out(arm, arm.cut + line_, let way);
		// Traffic arrives on the right hand side of the road as it sees it.
		let across = RightOf(way) * (settings.driveOnLeft ? 1 : -1);
		let foot = p + across * (line.pavement > 0.8f ? line.half + 0.5f : line.Outer + 0.6f);
		let part = PartAt(p);
		let metal = Color.FromBytes(70, 74, 80);
		if (arm.sign_ == .Red)
		{
			let index = (int32)junctions.IndexOf(arm.junction);
			void Head(Vector3 bottom)
			{
				Box(part, bottom, way, 0.2f, 0.14f, 1.15f, .FromBytes(34, 36, 38), true);
				for (int32 lamp < 3)
				{
					let at = bottom + .(0, 0.95f - lamp * 0.37f, 0) + way * 0.16f;
					Disc(part, at, way, 0.14f, 10, 0, lamp == 0 ? .FromBytes(70, 22, 18) : (lamp == 1 ? .FromBytes(74, 56, 16) : .FromBytes(16, 58, 30)));
					lamps.Add((index, arm.group, lamp, at + way * 0.03f, way));
				}
			}
			let reach = line.half * (line.oneWay ? 1 : 0.5f) + 0.5f;
			Box(part, foot - .(0, 0.6f, 0), way, 0.1f, 0.1f, 7, metal);
			Box(part, foot - across * (reach * 0.5f) + .(0, 6.2f, 0), way, reach * 0.5f, 0.06f, 0.12f, metal, true);
			Head(foot - across * reach + .(0, 5.2f, 0));
			Head(foot + way * 0.24f + .(0, 2.4f, 0));
			return;
		}
		Box(part, foot - .(0, 0.6f, 0), way, 0.04f, 0.04f, 3.2f, metal);
		let middle = foot + .(0, 2.35f, 0) + way * 0.06f;
		let red = Color.FromBytes(190, 30, 34), white = Color.FromBytes(240, 240, 238);
		if (arm.sign_ == .GiveWay)
		{
			// A triangle on its point.
			Disc(part, middle, way, 0.5f, 3, -Mathf.PI / 2, red);
			Disc(part, middle, -way, 0.5f, 3, -Mathf.PI / 2, metal);
			Disc(part, middle + way * 0.02f, way, 0.3f, 3, -Mathf.PI / 2, white);
			return;
		}
		Disc(part, middle, way, 0.42f, 8, Mathf.PI / 8, white);
		Disc(part, middle, -way, 0.42f, 8, Mathf.PI / 8, metal);
		Disc(part, middle + way * 0.02f, way, 0.38f, 8, Mathf.PI / 8, red);
		// S T O P, three squares by five each, from the top left as the driver sees it.
		let letters = uint16[4](0b111100111001111, 0b111010010010010, 0b111101101101111, 0b111101111100100);
		let reading = -RightOf(way);
		const float Dot = 0.04f;
		for (int letter < 4)
		{
			for (int bit < 15)
			{
				if (((letters[letter] >> (14 - bit)) & 1) == 0)
					continue;
				let at = middle + way * 0.04f + reading * ((letter * 4 + bit % 3 - 7) * Dot) + .(0, (2 - bit / 3) * Dot, 0);
				let x = reading * (Dot * 0.5f), y = Vector3(0, Dot * 0.5f, 0);
				Face(part, way, white, at - x - y, at + x - y, at + x + y, at - x + y);
			}
		}
	}

	/// Points of a tunnel's inside, from the floor on the left over the top to the floor on the right.
	void Arch(Line line, float grow, List<Vector2> arch)
	{
		let radius = line.Outer + 0.2f + grow, height = settings.tunnelHeight - 0.4f + grow;
		// As the tunnel cut in the terrain: straight walls as far as there is room, then an arch.
		let wall = Math.Max(height - radius, 0);
		arch.Add(.(-radius, -0.3f));
		for (int i <= 12)
		{
			let angle = Mathf.PI * i / 12;
			arch.Add(.(-Math.Cos(angle) * radius, wall + Math.Sin(angle) * (height - wall)));
		}
		arch.Add(.(radius, -0.3f));
	}

	void Lining(Part part, Line line, Vector3 a, Vector3 rightA, Vector3 b, Vector3 rightB)
	{
		let arch = scope List<Vector2>();
		Arch(line, 0, arch);
		for (int i = 0; i + 1 < arch.Count; i++)
		{
			let p = arch[i], q = arch[i + 1];
			if ((q - p).Length < 1e-4f)
				continue;
			let inward = -(rightA * (p.x + q.x) + Vector3(0, i == 0 || i == arch.Count - 2 ? 0 : Math.Max(p.y + q.y, 0), 0)).Normalized;
			Face(part, inward, settings.cement, a + rightA * p.x + .(0, p.y, 0), a + rightA * q.x + .(0, q.y, 0), b + rightB * q.x + .(0, q.y, 0), b + rightB * p.x + .(0, p.y, 0));
		}
	}

	/// The face round a tunnel's mouth.
	void Portal(Part part, Line line, Vector3 p, Vector3 right, Vector3 facing)
	{
		let inner = scope List<Vector2>(), outer = scope List<Vector2>();
		Arch(line, 0, inner);
		Arch(line, 1.2f, outer);
		for (int i = 0; i + 1 < inner.Count; i++)
			Face(part, facing, settings.cement, p + right * inner[i].x + .(0, inner[i].y, 0), p + right * outer[i].x + .(0, outer[i].y, 0),
				p + right * outer[i + 1].x + .(0, outer[i + 1].y, 0), p + right * inner[i + 1].x + .(0, inner[i + 1].y, 0));
	}

	/// Whether a pillar at a place would stand on a road lower down.
	bool OnRoadBelow(Vector3 p, float margin)
	{
		bool on = false;
		Around(p, 40, scope [&] (l, s, place, away) =>
			{
				if (away < lines[l].Outer + margin && place.y < p.y - 1.5f)
					on = true;
			});
		return on;
	}

	void Pillar(Vector3 deck, Vector3 way, float spread)
	{
		let part = PartAt(deck);
		let top = deck.y - DeckDepth;
		let two = spread > 5;
		for (int side = two ? -1 : 0; side <= 1; side += two ? 2 : 2)
		{
			let p = deck + RightOf(way) * (side * spread * 0.55f);
			let height = ground(p.x, p.z);
			let bottom = (height.IsNaN ? deck.y - 20 : height) - 1.5f;
			if (top - bottom > 0.5f)
				Box(part, .(p.x, bottom, p.z), way, 0.6f, 0.6f, top - bottom, settings.cement);
		}
		// The beam across the top of them.
		if (two)
			Box(part, .(deck.x, top - 0.7f, deck.z), way, spread * 0.75f, 0.7f, 0.7f, settings.cement, true);
	}

	void Pillars(Stretch stretch)
	{
		let line = lines[stretch.line];
		for (int i = 0; i < stretch.raised.Count;)
		{
			if (!stretch.raised[i])
			{
				i++;
				continue;
			}
			int end = i;
			while (end + 1 < stretch.raised.Count && stretch.raised[end + 1])
				end++;
			let from = stretch.rows[i], to = stretch.rows[end + 1];
			i = end + 1;
			let spans = (int)Math.Ceiling((to - from) / 22);
			for (int n = 1; n < spans; n++)
			{
				// Beside its place when a road runs under it.
				for (let shift in float[?](0, 3, -3, 6, -6, 9, -9))
				{
					let s = from + (to - from) * n / spans + shift;
					let p = At(line, s, let way);
					if (s < from || s > to || OnRoadBelow(p, line.Outer * 0.75f + 1))
						continue;
					let height = ground(p.x, p.z);
					if (height.IsNaN || p.y - height > DeckDepth + 1)
						Pillar(p, way, line.Outer);
					break;
				}
			}
		}
	}

	void Lamps(Stretch stretch)
	{
		let line = lines[stretch.line];
		int side = 1;
		for (float s = stretch.from + 8; s < stretch.to - 6; s += 26)
		{
			int row = 0;
			while (row + 1 < stretch.raised.Count && stretch.rows[row + 1] <= s)
				row++;
			if (stretch.covered[row])
				continue;
			let p = At(line, s, let way);
			let across = RightOf(way) * side;
			let foot = p + across * (line.pavement > 0.6f ? line.half + 0.35f : line.Outer + 0.5f);
			let part = PartAt(p);
			let metal = Color.FromBytes(70, 74, 80);
			Box(part, foot - .(0, 0.6f, 0), way, 0.08f, 0.08f, 7.6f, metal);
			Box(part, foot - across * 0.9f + .(0, 6.9f, 0), way, 0.9f, 0.05f, 0.1f, metal, true);
			Box(part, foot - across * 1.7f + .(0, 6.8f, 0), way, 0.35f, 0.14f, 0.12f, .FromBytes(250, 240, 205), true);
			side = -side;
		}
	}

	void BuildJunction(Junction junction)
	{
		let arms = junction.arms;
		if (arms.Count < 2)
			return;
		let part = PartAt(junction.center);
		// The edge all round it, anticlockwise: across each arm's mouth from its right to its left, then the corner to the
		// next arm. The pavement follows outside.
		let edge = scope List<Vector3>(), outside = scope List<Vector3>();
		let paved = scope List<bool>();
		junction.raised = IsRaised(junction.center);
		for (int i < arms.Count)
		{
			let arm = arms[i], next = arms[(i + 1) % arms.Count];
			let line = lines[arm.line], other = lines[next.line];
			let p = Out(arm, arm.cut, let way), q = Out(next, next.cut, let ahead);
			let right = RightOf(way), over = RightOf(ahead);
			// The mouth. The road that arrives there has the very same corners.
			edge.Add(p + right * line.half);
			outside.Add(p + right * line.Outer);
			paved.Add(false);
			let corner = outside.Count;
			if (junction.ring > 0)
			{
				RingCorner(p - right * line.half, q + over * other.half, line.half, other.half, 0, 0, edge);
				RingCorner(p - right * line.Outer, q + over * other.Outer, line.Outer, other.Outer, line.pavement, other.pavement, outside);
			}
			else
			{
				Corner(p - right * line.half, q + over * other.half, line.half, other.half, edge);
				Corner(p - right * line.Outer, q + over * other.Outer, line.Outer, other.Outer, outside);
			}
			while (paved.Count < edge.Count)
				paved.Add(true);
			junction.bed = Math.Max(junction.bed, Flat(outside[(corner + outside.Count) / 2] - junction.center).Length + 1);

			// Off one road on to the ring, round it, and off again.
			void RingCorner(Vector3 from, Vector3 to, float a, float b, float walkA, float walkB, List<Vector3> list)
			{
				float Angle(Arm which, float half, float side, float radius)
				{
					let at = Out(which, junction.ring, ?) - junction.center;
					return Math.Atan2(at.z, at.x) + side * Math.Asin(Math.Min(half / radius, 1));
				}
				let ringA = junction.ring + walkA, ringB = junction.ring + walkB;
				let leaves = Angle(arm, a, 1, ringA);
				var arrives = Angle(next, b, -1, ringB);
				while (arrives < leaves)
					arrives += Mathf.PI * 2;
				let ease = Math.Min(Math.Clamp(settings.cornerRadius, 1, 8) / junction.ring, (arrives - leaves) * 0.45f);
				Vector3 Ring(float angle, float radius, float t) => .(junction.center.x + Math.Cos(angle) * radius, Mathf.Lerp(from.y, to.y, t), junction.center.z + Math.Sin(angle) * radius);
				Vector3 Bend(Vector3 x, Vector3 y, Vector3 z, float t) => Vector3.Lerp(Vector3.Lerp(x, y, t), Vector3.Lerp(y, z, t), t);
				let first = Ring(leaves + ease, ringA, 0.2f), last = Ring(arrives - ease, ringB, 0.8f);
				for (int n < 6)
					list.Add(Bend(from, Ring(leaves, ringA, 0), first, n / 6.0f));
				for (int n < 14)
				{
					let t = n / 14.0f;
					list.Add(Ring(Mathf.Lerp(leaves + ease, arrives - ease, t), Mathf.Lerp(ringA, ringB, t), 0.2f + t * 0.6f));
				}
				for (int n < 6)
					list.Add(Bend(last, Ring(arrives, ringB, 1), to, n / 6.0f));
			}

			void Corner(Vector3 from, Vector3 to, float a, float b, List<Vector3> list)
			{
				// A curve that leaves along one road's edge and arrives along the other's.
				var control = (from + to) * 0.5f;
				let turn = Between(arm, next);
				if (turn > Mathf.PI * 1.5f)
				{
					// Round the outside of a sharp corner: wide enough to have the middle inside.
					let back = -Flat(way + ahead).Normalized * Math.Max(a, b);
					control = (junction.center + back) * 2 - (from + to) * 0.5f;
					control.y = (from.y + to.y) * 0.5f;
				}
				else if (EdgesMeet(arm, next, a, b, Math.Min(arm.cut, next.cut), let meet, ?, ?)
					&& Vector3.Dot(Flat(meet - from), way) < 0.01f && Vector3.Dot(Flat(meet - to), ahead) < 0.01f)
					control = .(meet.x, (from.y + to.y) * 0.5f, meet.z);
				for (int n < 9)
				{
					let t = n / 8.0f;
					list.Add(Vector3.Lerp(Vector3.Lerp(from, control, t), Vector3.Lerp(control, to, t), t));
				}
				// The last is the next arm's first.
				list.PopBack();
			}
		}
		var middle = Vector3.Zero;
		for (let p in edge)
			middle += p;
		middle = middle / edge.Count;
		if (junction.ring > 0)
		{
			middle = .(junction.center.x, middle.y, junction.center.z);
			Island(part, middle, junction.island);
		}
		junction.tangled = !Fill(part, edge, middle, 0, false, settings.asphalt);
		if (junction.raised)
			Fill(part, outside, middle, -DeckDepth, true, settings.cement);
		for (int i < edge.Count)
		{
			let j = (i + 1) % edge.Count;
			let a = edge[i], b = edge[j], c = outside[i], d = outside[j];
			if (!paved[i])
				continue;
			let outward = Flat(Vector3.Cross(b - a + d - c, .Up)).Normalized;
			let facing = Vector3.Dot(outward, a - middle) < 0 ? -outward : outward;
			let has = (c - a).Length > 0.05f || (d - b).Length > 0.05f;
			let walk = has ? Kerb : 0;
			let up = Vector3(0, walk, 0);
			if (has)
			{
				Face(part, -facing, settings.pavement, a, a + up, b + up, b);
				Face(part, .Up, settings.pavement, a + up, c + up, d + up, b + up);
			}
			if (junction.raised)
			{
				let high = Vector3(0, Parapet, 0), low = Vector3(0, DeckDepth, 0);
				let e = c + facing * ParapetWidth, f = d + facing * ParapetWidth;
				Face(part, -facing, settings.cement, c + up, c + high, d + high, d + up);
				Face(part, .Up, settings.cement, c + high, e + high, f + high, d + high);
				Face(part, facing, settings.cement, e - low, e + high, f + high, f - low);
				Face(part, -Vector3.Up, settings.cement, c - low, e - low, f - low, d - low);
			}
			else
				Face(part, facing, settings.cement, c + .(0, Foot(c), 0), c + up, d + up, d + .(0, Foot(d), 0));
		}
		if (junction.raised && !OnRoadBelow(junction.center, 2))
			Pillar(junction.center, .Forward, 3);
	}

	/// Fills an outline: a fan from the middle when all of it can be seen from there, else corner by corner. False when the
	/// outline crosses itself.
	bool Fill(Part part, List<Vector3> outline, Vector3 middle, float y, bool under, Color color)
	{
		let up = Vector3(0, y, 0), normal = under ? -Vector3.Up : Vector3.Up;
		bool star = true;
		for (int i < outline.Count)
			star &= Turn(outline[i] - middle, outline[(i + 1) % outline.Count] - middle) > -1e-3f;
		let left = scope List<Vector3>();
		for (let p in outline)
		{
			if (left.IsEmpty || Flat(p - left.Back).LengthSquared > 1e-6f)
				left.Add(p);
		}
		if (!star)
		{
			let whole = (int32)part.indices.Count;
			let first = (int32)part.vertices.Count;
			while (left.Count > 2)
			{
				int ear = -1;
				for (int i < left.Count)
				{
					let a = left[(i + left.Count - 1) % left.Count], b = left[i], c = left[(i + 1) % left.Count];
					let turn = Turn(b - a, c - b);
					if (turn < -1e-4f)
						continue;
					bool empty = true;
					for (let p in left)
					{
						if (p == a || p == b || p == c)
							continue;
						if (Turn(b - a, p - a) >= 0 && Turn(c - b, p - b) >= 0 && Turn(a - c, p - c) >= 0)
						{
							empty = false;
							break;
						}
					}
					if (empty)
					{
						ear = i;
						if (turn > 1e-4f)
							Face(part, normal, color, a + up, b + up, c + up);
						break;
					}
				}
				if (ear < 0)
					break;
				left.RemoveAt(ear);
			}
			if (left.Count <= 2)
				return true;
			part.indices.RemoveRange(whole, part.indices.Count - whole);
			part.vertices.RemoveRange(first, part.vertices.Count - first);
		}
		for (int i < outline.Count)
			Face(part, normal, color, middle + up, outline[i] + up, outline[(i + 1) % outline.Count] + up);
		return star;
	}

	/// What traffic goes round: a low paved rim that a lorry may cut across, and grass inside.
	void Island(Part part, Vector3 middle, float radius)
	{
		const int Sides = 40;
		let inner = radius > 3 ? radius - 1.5f : radius * 0.6f;
		for (int i < Sides)
		{
			Vector3 Rim(int n, float r, float y) => middle + .(Math.Cos(Mathf.PI * 2 * n / Sides) * r, y, Math.Sin(Mathf.PI * 2 * n / Sides) * r);
			let facing = Flat(Rim(i, 1, 0) + Rim(i + 1, 1, 0) - middle * 2).Normalized;
			Face(part, facing, settings.pavement, Rim(i, radius, 0), Rim(i, radius, 0.08f), Rim(i + 1, radius, 0.08f), Rim(i + 1, radius, 0));
			Face(part, .Up, settings.pavement, Rim(i, radius, 0.08f), Rim(i, inner, 0.08f), Rim(i + 1, inner, 0.08f), Rim(i + 1, radius, 0.08f));
			Face(part, facing, settings.cement, Rim(i, inner, 0.08f), Rim(i, inner, 0.35f), Rim(i + 1, inner, 0.35f), Rim(i + 1, inner, 0.08f));
			let slope = (facing * 0.25f + .Up).Normalized;
			Face(part, slope, .FromBytes(92, 118, 62), Rim(i, inner, 0.35f), middle + .(0, 0.35f + inner * 0.12f, 0), Rim(i + 1, inner, 0.35f));
		}
	}

	// ---- beside the roads ----

	/// The squares a lot of a size has to keep free, turned as it is.
	static bool Overlap(RoadLot a, RoadLot b)
	{
		let between = Flat(b.position - a.position);
		bool Apart(Vector3 axis)
		{
			float Half(RoadLot lot) => Math.Abs(Vector3.Dot(RightOf(lot.forward), axis)) * lot.size.x * 0.5f + Math.Abs(Vector3.Dot(lot.forward, axis)) * lot.size.y * 0.5f;
			return Math.Abs(Vector3.Dot(between, axis)) >= Half(a) + Half(b);
		}
		return !(Apart(a.forward) || Apart(RightOf(a.forward)) || Apart(b.forward) || Apart(RightOf(b.forward)));
	}

	/// The same number for the same place every time, on every machine.
	float Chance(int32 a, int32 b)
	{
		var h = (uint32)settings.seed * 0x9E3779B1 ^ (uint32)a * 0x85EBCA77 ^ (uint32)b * 0xC2B2AE3D;
		h ^= h >> 15;
		h *= 0x2C1B3C6D;
		h ^= h >> 12;
		h *= 0x297A2D39;
		h ^= h >> 15;
		return (h & 0xFFFFFF) / 16777216.0f;
	}

	/// Places for buildings along both sides of every road with a pavement, where nothing else is.
	void FindLots()
	{
		var low = Vector3(float.MaxValue), high = Vector3(float.MinValue);
		for (let line in lines)
		{
			for (let p in line.points)
			{
				low = .(Math.Min(low.x, p.x), 0, Math.Min(low.z, p.z));
				high = .(Math.Max(high.x, p.x), 0, Math.Max(high.z, p.z));
			}
		}
		let middle = (low + high) * 0.5f;
		let extent = Math.Max((high - low).Length * 0.5f, 1);
		let taken = scope Dictionary<int64, List<int32>>();
		defer { for (let list in taken.Values) delete list; }
		const float Around_ = 32;
		int32 number = 0;
		for (let stretch in stretches)
		{
			let line = lines[stretch.line];
			if (line.pavement <= 0)
				continue;
			for (int side = -1; side <= 1; side += 2)
			{
				float s = stretch.from + 1;
				while (true)
				{
					number++;
					RoadLot lot = default;
					lot.size = .(11 + Math.Floor(Chance(number, 1) * 11), 11 + Math.Floor(Chance(number, 2) * 8));
					if (s + lot.size.x > stretch.to - 1)
						break;
					let at = s + lot.size.x * 0.5f;
					let p = At(line, at, let way);
					lot.forward = RightOf(way) * -side;
					lot.position = p - lot.forward * (line.Outer + 1 + lot.size.y * 0.5f) + .(0, Kerb, 0);
					lot.central = 1 - Mathf.Clamp01(Flat(lot.position - middle).Length / extent);
					int row = 0;
					while (row + 1 < stretch.raised.Count && stretch.rows[row + 1] <= at)
						row++;
					if (!stretch.raised[row] && !stretch.covered[row] && Free(ref lot))
					{
						let index = (int32)lots.Count;
						lots.Add(lot);
						let reach = lot.size.Length * 0.5f;
						for (int32 z = Square(lot.position.z - reach, Around_); z <= Square(lot.position.z + reach, Around_); z++)
						{
							for (int32 x = Square(lot.position.x - reach, Around_); x <= Square(lot.position.x + reach, Around_); x++)
							{
								List<int32> list;
								if (!taken.TryGetValue(Key(x, z), out list))
									taken[Key(x, z)] = list = new .();
								list.Add(index);
							}
						}
						s += lot.size.x + 1.5f;
					}
					else
						s += 4;
				}
			}
		}

		bool Free(ref RoadLot lot)
		{
			let right = RightOf(lot.forward);
			lot.ground = float.MaxValue;
			float top = float.MinValue;
			bool free = true;
			for (int i < 25)
			{
				let p = lot.position + right * ((i % 5 - 2) * 0.25f * lot.size.x) + lot.forward * ((i / 5 - 2) * 0.25f * lot.size.y);
				if (i % 4 == 0)
				{
					let height = ground(p.x, p.z);
					if (height.IsNaN)
						return false;
					lot.ground = Math.Min(lot.ground, height);
					top = Math.Max(top, height);
				}
				Around(p, 30, scope [&] (l, s, place, away) =>
					{
						if (away < lines[l].Outer + 0.6f)
							free = false;
					});
				if (!free)
					return false;
			}
			// A cliff is no place to build.
			if (top - lot.position.y > 3 || lot.position.y - lot.ground > 8)
				return false;
			for (let junction in junctions)
			{
				if (Flat(junction.center - lot.position).Length < junction.radius * 0.8f + Math.Min(lot.size.x, lot.size.y) * 0.5f)
					return false;
			}
			let reach = lot.size.Length * 0.5f;
			for (int32 z = Square(lot.position.z - reach, Around_); z <= Square(lot.position.z + reach, Around_); z++)
			{
				for (int32 x = Square(lot.position.x - reach, Around_); x <= Square(lot.position.x + reach, Around_); x++)
				{
					if (!taken.TryGetValue(Key(x, z), let list))
						continue;
					for (let other in list)
					{
						if (Overlap(lot, lots[other]))
							return false;
					}
				}
			}
			return true;
		}
	}

	/// A plain building: walls with a band of windows for each floor, taller towards the middle of the city.
	void BuildHouse(RoadLot lot)
	{
		let id = (int32)Math.Floor(lot.position.x * 4), other = (int32)Math.Floor(lot.position.z * 4);
		let most = Math.Clamp(settings.maxFloors, 1, 100);
		let floors = Math.Clamp((int32)(1 + (lot.central * lot.central * 0.75f + 0.1f) * (0.4f + Chance(id, other)) * most), 1, most);
		Color[6] walls = .(.FromBytes(186, 172, 150), .FromBytes(160, 98, 78), .FromBytes(196, 194, 188), .FromBytes(122, 132, 142), .FromBytes(206, 186, 146), .FromBytes(142, 118, 100));
		let wall = walls[(int)(Chance(other, id) * 5.999f)];
		let glass = Color.FromBytes(58, 76, 92);
		const float Storey = 3.4f;
		let part = PartAt(lot.position);
		let forward = lot.forward, right = RightOf(forward);
		let x = right * (lot.size.x * 0.5f - 0.5f), z = forward * (lot.size.y * 0.5f);
		Vector3[4] corner = .(lot.position - x - z, lot.position + x - z, lot.position + x + z, lot.position - x + z);
		Vector3[4] normal = .(-forward, right, forward, -right);
		for (int side < 4)
		{
			let a = corner[side], b = corner[(side + 1) % 4], n = normal[side];
			let along = (b - a).Normalized * 0.7f;
			void Band(Vector3 p, Vector3 q, float low, float high, Color color) => Face(part, n, color, p + .(0, low, 0), p + .(0, high, 0), q + .(0, high, 0), q + .(0, low, 0));
			let top = floors * Storey + 0.6f;
			// Corners of plain wall, and the bands between them.
			Band(a, a + along, lot.ground - lot.position.y - 1, top, wall);
			Band(b - along, b, lot.ground - lot.position.y - 1, top, wall);
			let from = a + along, to = b - along;
			float at = lot.ground - lot.position.y - 1;
			for (int floor < floors)
			{
				let sill = floor * Storey + (floor == 0 ? 0.5f : 1.0f), head = floor * Storey + 2.7f;
				Band(from, to, at, sill, wall);
				Band(from, to, sill, head, glass);
				at = head;
			}
			Band(from, to, at, top, wall);
		}
		let roof = Vector3(0, floors * Storey + 0.6f, 0);
		Face(part, .Up, .FromBytes(112, 110, 108), corner[0] + roof, corner[1] + roof, corner[2] + roof, corner[3] + roof);
		if (floors > 3)
			Box(part, lot.position + roof + right * (lot.size.x * 0.15f), forward, 2, 1.5f, 2.4f, wall);
	}

	// ---- the ground ----

	/// The lengths of road that lie on or in the ground, for shaping it: points with half the width to level, each a little
	/// under the road. A bridge is left out as far as the ground may reach under it.
	public void GroundLines(List<List<Vector4>> output, float under)
	{
		for (let stretch in stretches)
		{
			let line = lines[stretch.line];
			let width = line.Outer + 0.5f;
			List<Vector4> current = null;
			void Put(Vector3 p)
			{
				if (current == null)
					output.Add(current = new .());
				current.Add(.(p.x, p.y - under, p.z, width));
			}
			for (int i < stretch.rows.Count)
			{
				let free = (i == 0 || !stretch.raised[i - 1]) && (i == stretch.raised.Count || !stretch.raised[i]);
				if (!free)
				{
					current = null;
					continue;
				}
				if (i == 0 && stretch.start != null && !stretch.start.junction.raised)
					Put(stretch.start.junction.center);
				Put(At(line, stretch.rows[i], ?));
				if (i == stretch.rows.Count - 1 && stretch.end != null && !stretch.end.junction.raised)
					Put(stretch.end.junction.center);
			}
		}
		for (let junction in junctions)
		{
			if (junction.raised || junction.arms.Count < 2)
				continue;
			let circle = new List<Vector4>();
			circle.Add(.(junction.center.x, junction.center.y - under, junction.center.z, Math.Max(junction.bed, 1)));
			output.Add(circle);
		}
	}
}
