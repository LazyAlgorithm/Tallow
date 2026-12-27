using System;
using System.Collections;

namespace Tallow;

/// `--road-test`: junctions, bridges and tunnels found from lines, and the meshes made of them, with no window.
static class RoadTest
{
	static int sFailed;

	static void Check(bool ok, StringView what)
	{
		if (!ok)
			sFailed++;
		Console.WriteLine(scope $"{ok ? "ok  " : "FAIL"} {what}");
	}

	static void Straight(RoadBuilder b, Vector3 from, Vector3 to, int32 lanes = 2, bool oneWay = false)
	{
		let points = scope List<Vector3>();
		let count = Math.Max((int)Math.Ceiling((to - from).Length), 1);
		for (int i <= count)
			points.Add(Vector3.Lerp(from, to, i / (float)count));
		b.AddLine(points, false, lanes, oneWay, 2);
	}

	static RoadBuilder Flat(JunctionControl control = .Automatic)
	{
		let b = new RoadBuilder();
		b.settings = .();
		b.settings.control = control;
		b.ground = new (x, z) => 0;
		return b;
	}

	static int Meeting(RoadBuilder b)
	{
		int count = 0;
		for (let j in b.junctions)
			count += (j.arms.Count > 1) ? 1 : 0;
		return count;
	}

	/// Drops a point on to every bit of every road: how many places have no road surface, or two in the same place.
	static void Probe(RoadBuilder b, out int holes, out int doubled, out int probes)
	{
		holes = doubled = probes = 0;
		// Triangles that face up, by square.
		let grid = scope Dictionary<int64, List<(Vector3 a, Vector3 b, Vector3 c)>>();
		defer { for (let list in grid.Values) delete list; }
		for (let part in b.parts.Values)
		{
			for (int i = 0; i < part.indices.Count; i += 3)
			{
				let p = part.vertices[(int)part.indices[i]].position, q = part.vertices[(int)part.indices[i + 1]].position, r = part.vertices[(int)part.indices[i + 2]].position;
				if (Vector3.Cross(q - p, r - p).Normalized.y < 0.7f)
					continue;
				for (int x = (int)Math.Floor(Math.Min(Math.Min(p.x, q.x), r.x) / 4); x <= (int)Math.Floor(Math.Max(Math.Max(p.x, q.x), r.x) / 4); x++)
				{
					for (int z = (int)Math.Floor(Math.Min(Math.Min(p.z, q.z), r.z) / 4); z <= (int)Math.Floor(Math.Max(Math.Max(p.z, q.z), r.z) / 4); z++)
					{
						let key = ((int64)x << 32) | (int64)(uint32)(int32)z;
						List<(Vector3 a, Vector3 b, Vector3 c)> list;
						if (!grid.TryGetValue(key, out list))
							grid[key] = list = new .();
						list.Add((p, q, r));
					}
				}
			}
		}
		for (let line in b.lines)
		{
			for (int i = 1; i < line.points.Count - 2; i++)
			{
				let way = (line.points[i + 1] - line.points[i - 1]).Normalized;
				let right = Vector3.Cross(.Up, way).Normalized;
				for (float across = -0.87f; across < 0.9f; across += 0.29f)
				{
					let at = line.points[i] + right * (across * line.half) + .(0.0137f, 0, 0.0171f);
					probes++;
					let heights = scope List<float>();
					if (grid.TryGetValue(((int64)(int)Math.Floor(at.x / 4) << 32) | (int64)(uint32)(int32)Math.Floor(at.z / 4), let list))
					{
						for (let t in list)
						{
							let whole = Turn(t.b - t.a, t.c - t.a);
							let u = Turn(at - t.a, t.c - t.a) / whole, v = Turn(t.b - t.a, at - t.a) / whole;
							if (u < 0 || v < 0 || u + v > 1)
								continue;
							let y = t.a.y + (t.b.y - t.a.y) * u + (t.c.y - t.a.y) * v;
							// (Not the tops of pillars, under the deck.)
							if (y - at.y > -0.7f && y - at.y < 1.2f)
								heights.Add(y);
						}
					}
					if (heights.IsEmpty)
					{
						if (holes++ < 4)
							Console.WriteLine(scope $"     nothing at {at.x:0.0}, {at.z:0.0}");
					}
					heights.Sort();
					for (int n = 1; n < heights.Count; n++)
					{
						if (heights[n] - heights[n - 1] < 0.02f)
						{
							if (doubled++ % 200 < 1)
								Console.WriteLine(scope $"     twice at {at.x:0.0}, {at.z:0.0}");
							break;
						}
					}
				}
			}
		}
	}

	static float Turn(Vector3 a, Vector3 b) => a.x * b.z - a.z * b.x;

	static void Whole(RoadBuilder b, StringView what)
	{
		Probe(b, let holes, let doubled, let probes);
		bool sound = true;
		for (let part in b.parts.Values)
		{
			for (let v in part.vertices)
				sound &= v.position.x.IsFinite && v.position.y.IsFinite && v.position.z.IsFinite && v.normal.LengthSquared.IsFinite;
		}
		// A few beside the rounded outside of a corner are not road.
		Check(holes * 10000 <= probes && doubled == 0 && sound, scope $"{what}: a surface everywhere, once ({probes} places, {holes} without, {doubled} twice)");
	}

	/// The components, in a scene with hills.
	static void OnTerrain()
	{
		let scene = scope Scene();
		let terrain = scene.CreateGameObject("Terrain").AddComponent<VoxelTerrain>();
		terrain.mode = .Endless;
		terrain.generateColliders = false;
		terrain.farDistance = 0;
		terrain.minChunkY = -2;
		terrain.maxChunkY = 3;
		VoxelTerrain.ViewerPosition = .(5000, 0, 5000);
		terrain.OnValidate();
		terrain.SetGenerator(new (x, y, z) => 4 + Math.Sin(x * 0.05f) * 2 + Math.Cos(z * 0.04f) * 2 + 26 * Math.Exp(-((x - 90) * (x - 90) + z * z) / 900) - y);
		let roads = scene.CreateGameObject("Roads").AddComponent<RoadNetwork>();
		CurvePath Draw(Vector3 from, Vector3 to)
		{
			let path = scene.CreateGameObject("Road", roads.Transform).AddComponent<CurvePath>();
			path.mesh = .None;
			path.Points.Add(.(from));
			path.Points.Add(.(to));
			path.PointsChanged();
			return path;
		}
		Draw(.(-60, 5, 0), .(160, 5, 0));
		let side = Draw(.(0, 5, -60), .(0, 4, 60));
		Check(roads.Built.junctions.Count == 1 && roads.Built.tunnels == 1, "a network finds a junction and a tunnel from its paths");
		Check(roads.ShapeTerrain(), "the ground is shaped to it");
		let covered = roads.Covered(terrain, let looked);
		// At a tunnel's mouth there may be a little ground over the road.
		Check(looked > 200 && covered * 50 < looked, scope $"no ground sticks out of the roads ({covered} of {looked} places)");
		float roof;
		Check(terrain.HeightAt(.(90, 0, 0), out roof) && roof > 25, "the hill is still over the tunnel");

		JunctionRule rule = .();
		rule.control = .Roundabout;
		rule.crossings = false;
		roads.SetJunction(0, rule);
		Check(roads.Built.junctions[0].control == .Roundabout && !roads.junctions.IsEmpty, "a junction is set");
		for (int step < 10)
		{
			side.Transform.Position = .(-3 * (step + 1), 0, 0);
			roads.Rebuild();
		}
		Check(roads.Built.junctions[0].control == .Roundabout && Math.Abs(roads.Built.junctions[0].center.x + 30) < 0.5f, "and keeps its setting as its roads are moved");
		roads.SetJunction(0, rule, true);
		Check(roads.junctions.IsEmpty && roads.Built.junctions[0].control == .StopAllWays, "until it is taken away");
		roads.junctions.Set("nan 0 0 5 1 0 12 3;1 2;;x y z;0 0 0 99 1 0 1 1");
		roads.Rebuild();
		Check(roads.Built.junctions[0].own < 0, "a damaged setting is left out");
	}

	public static int Run()
	{
		sFailed = 0;
		{
			let b = scope List<RoadBuilder>();
			defer { ClearAndDeleteItems!(b); }

			var r = b.Add(.. Flat());
			Straight(r, .(-80, 0, 0), .(80, 0, 0));
			Straight(r, .(0, 0.5f, -80), .(0, 0.5f, 80));
			r.Build();
			Check(Meeting(r) == 1 && r.junctions[0].arms.Count == 4 && r.stretches.Count == 4 && r.bridges == 0, "two roads that cross meet in a junction of four");
			Check(r.junctions[0].control == .StopAllWays && r.junctions[0].arms[0].sign_ == .Stop, "narrow roads get stop signs");
			Whole(r, "a crossing");
			Check(r.lots.Count > 10, scope $"places for buildings along them ({r.lots.Count})");

			r = b.Add(.. Flat());
			Straight(r, .(-80, 0, 0), .(80, 0, 0));
			Straight(r, .(10, 0, 70), .(10, 0, 5));
			r.Build();
			Check(Meeting(r) == 1 && r.junctions[0].arms.Count == 3, "a road that ends just short of another joins it");
			int free = 0, stop = 0;
			for (let arm in r.junctions[0].arms)
			{
				free += (arm.sign_ == .Free) ? 1 : 0;
				stop += (arm.sign_ == .Stop) ? 1 : 0;
			}
			Check(free == 2 && stop == 1, "the side road of a T stops, the main road does not");
			Whole(r, "a T");

			r = b.Add(.. Flat());
			Straight(r, .(-80, 0, 0), .(0, 0, 0));
			Straight(r, .(1, 0, 0), .(40, 0, 60));
			r.Build();
			Check(Meeting(r) == 1 && r.junctions[0].control == .None, "two ends that touch are one road, with no signs");
			Whole(r, "a joined bend");

			r = b.Add(.. Flat());
			Straight(r, .(-120, 0, 0), .(120, 0, 0), 4);
			Straight(r, .(0, 7, -120), .(0, 7, 120));
			r.Build();
			Check(Meeting(r) == 0 && r.bridges >= 1, "seven metres over another road is a bridge");
			bool onRoad = false;
			for (let part in r.parts.Values)
			{
				for (let v in part.vertices)
					onRoad |= v.position.y < -1 && Math.Abs(v.position.z) < 7;
			}
			Check(!onRoad, "its pillars are not on the road below");
			Whole(r, "a bridge");

			// Every kind of junction, with roads at odd angles.
			for (let control in JunctionControl[?](.None, .GiveWay, .StopSideRoads, .StopAllWays, .TrafficLights, .Roundabout))
			{
				r = b.Add(.. Flat(control));
				Straight(r, .(-120, 0, 0), .(120, 0, 0), 4);
				Straight(r, .(-60, 1, -100), .(60, 0, 100));
				Straight(r, .(0, 0, 0), .(100, 0, -70), 1);
				r.Build();
				Check(Meeting(r) == 1 && r.junctions[0].control == control, scope $"{control}");
				Whole(r, scope $"  five roads, {control}");
				if (control == .TrafficLights)
				{
					let j = r.junctions[0];
					Check(j.groups == 2 && !r.lamps.IsEmpty, scope $"facing roads take turns together ({j.groups} turns)");
					bool safe = true, first = false, second = false;
					for (int i < 400)
					{
						let one = RoadBuilder.SignalOf(j.rule, j.groups, 0, i * 0.25 - 20), two = RoadBuilder.SignalOf(j.rule, j.groups, 1, i * 0.25 - 20);
						safe &= one == .Red || two == .Red;
						first |= one == .Green;
						second |= two == .Green;
					}
					Check(safe && first && second, "each gets green, never both at once");
				}
				if (control == .Roundabout)
					Check(r.junctions[0].island > 5 && r.junctions[0].ring > r.junctions[0].island + 5, "a road round an island");
			}

			// One junction set by itself.
			r = b.Add(.. Flat());
			Straight(r, .(-80, 0, 0), .(80, 0, 0));
			Straight(r, .(-40, 0, -80), .(-40, 0, 80));
			Straight(r, .(40, 0, -80), .(40, 0, 80));
			JunctionRule rule = .();
			rule.position = .(43, 0, 2);
			rule.control = .TrafficLights;
			r.rules.Add(rule);
			r.Build();
			int lit = 0;
			for (let j in r.junctions)
				lit += (j.control == .TrafficLights) ? ((j.center.x > 0) ? 1 : 10) : 0;
			Check(lit == 1, "a setting is for the junction nearest it, and no other");

			// Over a valley and through a hill.
			r = b.Add(.. new RoadBuilder());
			r.settings = .();
			r.ground = new (x, z) => (Math.Abs(x + 100) < 40) ? -20 : ((Math.Abs(x - 100) < 40) ? 25 : 0);
			Straight(r, .(-200, 0, 0), .(200, 0, 0));
			r.Build();
			Check(r.bridges == 1 && r.tunnels == 1, scope $"a bridge over the valley, a tunnel through the hill ({r.bridges}, {r.tunnels})");
			Whole(r, "a bridge and a tunnel");
			let lines = scope List<List<Vector4>>();
			r.GroundLines(lines, 0.25f);
			bool over = false;
			for (let line in lines)
			{
				for (let p in line)
					over |= Math.Abs(p.x + 100) < 38;
			}
			Check(!over && lines.Count == 2, "the ground under a bridge is left alone");
			ClearAndDeleteItems!(lines);

			// A city: a grid, a ring road and a diagonal, twice the same.
			uint32[2] sums = default;
			for (int turn < 2)
			{
				r = b.Add(.. Flat());
				r.settings.buildings = true;
				r.settings.streetLights = true;
				for (int i < 8)
				{
					Straight(r, .(-280, 0, i * 80 - 280), .(280, 0, i * 80 - 280), (i % 3 == 0) ? 4 : 2);
					Straight(r, .(i * 80 - 280, 0, -280), .(i * 80 - 280, 0, 280));
				}
				Straight(r, .(-270, 0, -260), .(275, 0, 265));
				let ring = scope List<Vector3>();
				for (int i <= 900)
					ring.Add(.(Math.Cos(Mathf.PI * i / 450) * 440, 0, Math.Sin(Mathf.PI * i / 450) * 440));
				r.AddLine(ring, true, 4, false, 2);
				Straight(r, .(280, 0, 40), .(440, 0, 40), 4);
				Straight(r, .(-440, 0, -40), .(-280, 0, -40), 4);
				Straight(r, .(40, 0, 280), .(40, 0, 440));
				Straight(r, .(-40, 0, -440), .(-40, 0, -280));
				let watch = scope System.Diagnostics.Stopwatch(true);
				r.Build();
				let took = watch.ElapsedMilliseconds;
				int triangles = 0;
				for (let part in r.parts.Values)
				{
					triangles += part.indices.Count / 3;
					for (let v in part.vertices)
						sums[turn] = sums[turn] * 31 + (uint32)(int32)(v.position.x * 100) + (uint32)(int32)(v.position.y * 100) * 7;
				}
				if (turn == 0)
				{
					Whole(r, "a city");
					int tangled = 0;
					for (let j in r.junctions)
						tangled += j.tangled ? 1 : 0;
					Check(tangled == 0, scope $"every junction has a clean shape ({tangled} tangled)");
					Console.WriteLine(scope $"     {Meeting(r)} junctions, {r.stretches.Count} streets, {r.lots.Count} buildings, {triangles} triangles in {took} ms");
				}
			}
			Check(sums[0] == sums[1], "the same roads make the same city every time");

			// Nonsense is survived: nothing, no length, not a number, one road on top of another.
			r = b.Add(.. Flat(.Roundabout));
			Straight(r, .(5, 0, 5), .(5, 0, 5));
			Straight(r, .(float.NaN, 0, 5), .(5, 0, 50));
			Straight(r, .(0, 0, 0), .(50, 0, 0));
			Straight(r, .(0, 0, 0), .(50, 0, 0));
			Straight(r, .(0, 0, 0.5f), .(50, 0, -0.5f), 12);
			Straight(r, .(1, 0, 0), .(3, 0, 1));
			r.Build();
			Check(true, "nonsense makes no crash");
		}
		OnTerrain();
		Console.WriteLine((sFailed == 0) ? "ROAD TEST PASSED" : scope:: $"ROAD TEST FAILED: {sFailed}");
		return (sFailed == 0) ? 0 : 1;
	}
}
