using System;
using System.Collections;

namespace Tallow;

/// How a Curve Path under a Road Network is built. Without one it is a two lane road with pavements.
[Component]
class Road : Component
{
	/// Lanes in all, both ways together.
	[Range(1, 12)]
	public int32 lanes = 2;
	/// Traffic goes only the way the path was drawn.
	public bool oneWay = false;
	/// Metres of pavement on each side. 0: none, as on a motorway or a country road.
	[Range(0, 20)]
	public float pavement = 2;
}

/// Makes roads out of every Curve Path under it. Where paths meet there is a junction, where one passes over another or
/// high over the ground a bridge, and deep under a hill a tunnel: all worked out from the paths, and again whenever one
/// changes. The scene's Voxel Terrain is fitted to the roads as well, for as long as they are there.
[Component]
class RoadNetwork : Component
{
	[Range(2, 10)]
	public float laneWidth = 3.5f;
	/// How round the corners of junctions are, in metres.
	[Range(0.5f, 30)]
	public float cornerRadius = 5;
	/// Roads that cross with less than this between their heights meet in a junction. With more, one is a bridge.
	[Range(0.5f, 20)]
	public float joinHeight = 3;
	/// A road this far above the ground is on a bridge; lower ones lie on raised ground.
	[Range(0.5f, 50)]
	public float bridgeHeight = 3;
	/// A road this far below the ground is in a tunnel; higher ones lie in a cutting.
	[Range(4, 200)]
	public float tunnelDepth = 9;
	/// From a tunnel's floor to its roof.
	[Range(3, 30)]
	public float tunnelHeight = 6;
	/// Traffic keeps to the left.
	public bool driveOnLeft = false;
	/// Who goes first at junctions that have no setting of their own.
	public JunctionControl junctionControl = .Automatic;
	/// Lamp posts along the pavements (without lights in them).
	public bool streetLights = true;
	/// Plain buildings along every road with a pavement, taller towards the middle.
	public bool buildings = false;
	/// The most floors a building has.
	[Range(1, 100)]
	public int32 maxFloors = 12;
	/// Another number gives other buildings.
	public int32 seed = 1;
	public Color asphaltColor = .FromBytes(62, 63, 68);
	public Color paintColor = .FromBytes(225, 225, 220);
	public Color pavementColor = .FromBytes(150, 148, 143);
	public Color concreteColor = .FromBytes(172, 170, 164);
	/// Gives the roads collision.
	public bool generateColliders = true;
	/// Fits the ground to the roads: level beds, banks and cuttings, and tunnels through hills. The ground itself is not
	/// changed: move a road and the ground follows, take it away and the ground is as it was. In a running
	/// game the ground stays as it is when a road is destroyed, and digging in a road works.
	public bool shapeTerrain = true;
	/// Metres over which the ground beside a road goes back to what it was.
	[Range(1, 64)]
	public float groundBlend = 8;
	/// The junctions with settings of their own: "x y z control crossings island green yellow" each, separated by ';'.
	[HideInInspector]
	public String junctions = new .() ~ delete _;

	RoadBuilder mBuilder ~ delete _;
	List<JunctionRule> mRules = new .() ~ delete _;
	String mRead = new .() ~ delete _;
	int64 mKey;
	bool mBuilt;
	/// Holds what is made; not saved.
	GameObject mHolder;
	Dictionary<int64, Mesh> mMeshes = new .() ~ DeleteDictionaryAndValues!(_);
	Dictionary<int64, GameObject> mTiles = new .() ~ delete _;

	/// One junction's lamps that are lit now.
	class Lit
	{
		public int32 junction;
		public uint32 state = uint32.MaxValue;
		public Mesh mesh = new .() ~ delete _;
		public GameObject object;
	}
	List<Lit> mLit = new .() ~ DeleteContainerAndItems!(_);
	/// Heights already asked for: the ground is slow to read where it is not loaded.
	Dictionary<int64, float> mHeights = new .() ~ delete _;

	/// What was found and made: junctions, stretches of road, places for buildings.
	public RoadBuilder Built
	{
		get
		{
			if (mBuilder == null || Key() != mKey)
				Rebuild();
			return mBuilder;
		}
	}

	/// What it has made, for whoever draws a road over it to look past.
	public GameObject Holder => mHolder;

	/// The network a path belongs to, or null.
	public static RoadNetwork Of(GameObject object)
	{
		for (var at = object?.Transform; at != null; at = at.Parent)
		{
			let network = at.GameObject.GetComponent<RoadNetwork>();
			if (network != null)
				return network;
		}
		return null;
	}

	void Paths(Transform under, List<CurvePath> paths)
	{
		for (let child in under.Children)
		{
			if (child.GameObject.Transient || child.GameObject.IsDestroyed || !child.GameObject.ActiveSelf)
				continue;
			let path = child.GameObject.GetComponent<CurvePath>();
			if (path != null && path.Enabled)
				paths.Add(path);
			Paths(child, paths);
		}
	}

	/// Changes whenever anything the roads are made from does.
	int64 Key()
	{
		int64 key = 17;
		void Mix(int64 value) { key = (key ^ value) &* 0x100000001B3; }
		void MixFloat(float value) { var bits = value; Mix(*(int32*)&bits); }
		let paths = scope List<CurvePath>();
		Paths(Transform, paths);
		var toWorld = Transform.LocalToWorld;
		for (int i < 16)
			MixFloat(((float*)&toWorld)[i]);
		for (let path in paths)
		{
			Mix((int)path.GameObject.Id);
			Mix(path.Version);
			var matrix = path.Transform.LocalToWorld;
			for (int i < 16)
				MixFloat(((float*)&matrix)[i]);
			let road = path.GameObject.GetComponent<Road>();
			if (road != null)
			{
				Mix(road.lanes);
				Mix(road.oneWay ? 3 : 5);
				MixFloat(road.pavement);
			}
		}
		for (let value in float[?](laneWidth, cornerRadius, joinHeight, bridgeHeight, tunnelDepth, tunnelHeight, seed, maxFloors, (int32)junctionControl,
			(driveOnLeft ? 1 : 0) + (streetLights ? 2 : 0) + (buildings ? 4 : 0) + (generateColliders ? 8 : 0) + (shapeTerrain ? 16 : 0), groundBlend))
			MixFloat(value);
		for (let color in Color[?](asphaltColor, paintColor, pavementColor, concreteColor))
			Mix((int)color.ToABGR());
		Mix(junctions.GetHashCode());
		let terrain = Scene.FindComponent<VoxelTerrain>();
		if (terrain != null)
		{
			Mix(terrain.GeneratorVersion + 1);
			Mix(terrain.ShapeVersion);
			var place = terrain.Transform.LocalToWorld;
			for (int i < 16)
				MixFloat(((float*)&place)[i]);
		}
		return key;
	}

	void ReadRules()
	{
		mRead.Set(junctions);
		mRules.Clear();
		for (let part in junctions.Split(';'))
		{
			float[8] v = default;
			int count = 0;
			for (let word in part.Split(' ', .RemoveEmptyEntries))
			{
				let value = SceneSerializer.ParseFloat(word);
				if (count == 8 || !value.IsFinite)
				{
					count = 0;
					break;
				}
				v[count++] = value;
			}
			if (count < 8 || v[3] < 0 || v[3] > (int32)JunctionControl.Roundabout)
				continue;
			JunctionRule rule = .();
			rule.position = .(v[0], v[1], v[2]);
			rule.control = (JunctionControl)(int32)v[3];
			rule.crossings = v[4] != 0;
			rule.island = v[5];
			rule.green = v[6];
			rule.yellow = v[7];
			mRules.Add(rule);
		}
	}

	void WriteRules()
	{
		junctions.Clear();
		for (let rule in mRules)
		{
			if (!junctions.IsEmpty)
				junctions.Append(';');
			for (let value in float[8](rule.position.x, rule.position.y, rule.position.z, (int32)rule.control, rule.crossings ? 1 : 0, rule.island, rule.green, rule.yellow))
			{
				if (!junctions.IsEmpty && !junctions.EndsWith(';'))
					junctions.Append(' ');
				value.ToString(junctions);
			}
		}
		mRead.Set(junctions);
	}

	/// Sets a junction (by its place in Built.junctions). `reset` takes its own setting away again.
	public void SetJunction(int index, JunctionRule rule, bool reset = false)
	{
		let built = Built;
		if (index < 0 || index >= built.junctions.Count)
			return;
		let junction = built.junctions[index];
		if (reset)
		{
			if (junction.own >= 0)
				mRules.RemoveAt(junction.own);
		}
		else
		{
			var own = rule;
			own.position = junction.center;
			if (junction.own >= 0)
				mRules[junction.own] = own;
			else
				mRules.Add(own);
		}
		WriteRules();
		Rebuild();
	}

	/// The rule a junction has of its own, else one that says what the network says.
	public JunctionRule RuleOf(int index)
	{
		let junction = Built.junctions[index];
		if (junction.own >= 0)
			return mRules[junction.own];
		JunctionRule rule = .();
		rule.position = junction.center;
		return rule;
	}

	/// The junction nearest a world point and within `reach` metres of its edge, or -1.
	public int NearestJunction(Vector3 world, float reach = 10)
	{
		let built = Built;
		let at = Transform.InverseTransformPoint(world);
		int best = -1;
		float near = reach;
		for (int i < built.junctions.Count)
		{
			let junction = built.junctions[i];
			if (junction.arms.Count < 2)
				continue;
			let away = (junction.center - at).Length - junction.radius;
			if (away < near)
			{
				near = away;
				best = i;
			}
		}
		return best;
	}

	/// What a driver at a world point, going a way, meets at the next junction close ahead.
	public RoadSignal SignalAt(Vector3 world, Vector3 heading)
	{
		let index = NearestJunction(world, 25);
		if (index < 0)
			return .Free;
		let junction = mBuilder.junctions[index];
		let at = Transform.InverseTransformPoint(world), way = Transform.WorldToLocal.TransformDirection(heading);
		RoadBuilder.Arm best = null;
		float score = 0.3f;
		for (let arm in junction.arms)
		{
			// Coming in along it: on its side of the middle, and heading against the way it leaves.
			let leaves = Vector3(Math.Cos(arm.angle), 0, Math.Sin(arm.angle));
			let from = Vector3(at.x - junction.center.x, 0, at.z - junction.center.z).Normalized;
			let fits = Math.Min(Vector3.Dot(from, leaves), -Vector3.Dot(Vector3(way.x, 0, way.z).Normalized, leaves));
			if (fits > score)
			{
				score = fits;
				best = arm;
			}
		}
		if (best == null)
			return .Free;
		return best.sign_ == .Red ? RoadBuilder.SignalOf(junction.rule, junction.groups, best.group, Clouds.Seconds(Scene)) : best.sign_;
	}

	float Ground(float x, float z)
	{
		let terrain = Scene.FindComponent<VoxelTerrain>();
		if (terrain == null)
			return 0;
		// Near enough for deciding what is a bridge, and each place is read once.
		let gx = (int32)Math.Round(x / 2), gz = (int32)Math.Round(z / 2);
		let key = ((int64)gx << 32) | (int64)(uint32)gz;
		if (mHeights.TryGetValue(key, let known))
			return known;
		float height;
		float found = float.NaN;
		if (terrain.HeightAt(Transform.TransformPoint(.(gx * 2, 0, gz * 2)), out height, true))
			found = Transform.InverseTransformPoint(Transform.TransformPoint(.(gx * 2, 0, gz * 2)) * Vector3(1, 0, 1) + .(0, height, 0)).y;
		mHeights[key] = found;
		return found;
	}

	/// Reads the ground again and makes everything new.
	public void Refresh()
	{
		mHeights.Clear();
		Rebuild();
	}

	/// Works the roads out from the paths and makes their meshes.
	public void Rebuild()
	{
		if (Scene == null)
			return;
		let terrain = Scene.FindComponent<VoxelTerrain>();
		let version = (terrain == null) ? -1 : ((int64)terrain.GeneratorVersion << 32) + terrain.ShapeVersion;
		if (version != mTerrainVersion)
		{
			mTerrainVersion = version;
			mHeights.Clear();
		}
		if (mRead != junctions)
			ReadRules();
		mKey = Key();
		mBuilt = true;
		delete mBuilder;
		mBuilder = new RoadBuilder();
		mBuilder.settings = Settings;
		mBuilder.rules.AddRange(mRules);
		mBuilder.ground = new => Ground;
		let paths = scope List<CurvePath>();
		Paths(Transform, paths);
		let toLocal = Transform.WorldToLocal;
		let points = scope List<Vector3>();
		for (let path in paths)
		{
			if (path.Points.Count < 2)
				continue;
			points.Clear();
			let toWorld = path.Transform.LocalToWorld;
			for (let sample in path.Samples)
				points.Add(toLocal.TransformPoint(toWorld.TransformPoint(sample.position)));
			let road = path.GameObject.GetComponent<Road>();
			mBuilder.AddLine(points, path.IsLoop, road?.lanes ?? 2, road?.oneWay ?? false, road?.pavement ?? 2);
		}
		mBuilder.Build();
		// A junction's settings go along with it as the roads that meet there are moved.
		bool moved = false;
		for (let junction in mBuilder.junctions)
		{
			if (junction.own < 0 || (mRules[junction.own].position - junction.center).Length < 0.01f)
				continue;
			mRules[junction.own].position = junction.center;
			moved = true;
		}
		if (moved)
		{
			WriteRules();
			mKey = Key();
		}
		Show();
		LayGround();
	}

	int64 mTerrainVersion = -2;

	RoadSettings Settings
	{
		get
		{
			RoadSettings s = .();
			s.laneWidth = laneWidth;
			s.cornerRadius = cornerRadius;
			s.joinHeight = joinHeight;
			s.bridgeHeight = bridgeHeight;
			s.tunnelDepth = tunnelDepth;
			s.tunnelHeight = tunnelHeight;
			s.driveOnLeft = driveOnLeft;
			s.streetLights = streetLights;
			s.buildings = buildings;
			s.maxFloors = maxFloors;
			s.seed = seed;
			s.control = junctionControl;
			s.asphalt = asphaltColor;
			s.paint = paintColor;
			s.pavement = pavementColor;
			s.cement = concreteColor;
			return s;
		}
	}

	GameObject MakeChild(StringView name, Transform under)
	{
		let made = Scene.CreateGameObject(name, under);
		made.Transient = true;
		return made;
	}

	/// Gives the meshes to objects, one for each square of the map, so that only those in view are drawn.
	void Show()
	{
		if (mHolder == null || mHolder.IsDestroyed)
		{
			mTiles.Clear();
			mHolder = MakeChild("Roads", Transform);
		}
		for (let entry in mTiles)
		{
			if (!mBuilder.parts.ContainsKey(entry.key))
				entry.value.SetActive(false);
		}
		for (let entry in mBuilder.parts)
		{
			Mesh mesh;
			if (!mMeshes.TryGetValue(entry.key, out mesh))
			{
				mMeshes[entry.key] = mesh = new Mesh();
				mesh.Name.Set("Roads");
				mesh.NoAutoLod = true;
			}
			Swap!(mesh.Vertices, entry.value.vertices);
			Swap!(mesh.Indices, entry.value.indices);
			mesh.Upload();
			GameObject tile;
			if (!mTiles.TryGetValue(entry.key, out tile))
			{
				mTiles[entry.key] = tile = MakeChild("RoadTile", mHolder.Transform);
				let renderer = tile.AddComponent<MeshRenderer>();
				renderer.mesh.Clear();
				renderer.roughness = 0.9f;
				renderer.RuntimeMesh = mesh;
			}
			tile.SetActive(true);
			var collider = tile.GetComponent<MeshCollider>();
			if (generateColliders && collider == null)
				collider = tile.AddComponent<MeshCollider>();
			if (generateColliders)
			{
				collider.CollisionMesh = mesh;
				collider.Refresh();
			}
			else if (collider != null)
				tile.RemoveComponent(collider);
		}
		// The lamps, put on a mesh of their own as they change.
		int count = 0;
		int32 last = -1;
		for (let lamp in mBuilder.lamps)
		{
			if (lamp.junction == last)
				continue;
			last = lamp.junction;
			bool had = false;
			for (int i < count)
				had |= mLit[i].junction == last;
			if (had)
				continue;
			if (count == mLit.Count)
				mLit.Add(new Lit());
			let lit = mLit[count++];
			lit.junction = last;
			lit.state = uint32.MaxValue;
		}
		while (mLit.Count > count)
		{
			let lit = mLit.PopBack();
			if (lit.object != null && !lit.object.IsDestroyed)
				Scene.Destroy(lit.object);
			delete lit;
		}
		LightLamps();
	}

	/// Lights the lamps that are on now. Every machine in a session has the same clock, so they agree.
	void LightLamps()
	{
		if (mLit.IsEmpty || !Gfx.Initialized)
			return;
		let seconds = Clouds.Seconds(Scene);
		for (let lit in mLit)
		{
			let junction = mBuilder.junctions[lit.junction];
			uint32 state = 0;
			for (int32 g < junction.groups)
				state = state * 4 + (uint32)(RoadBuilder.SignalOf(junction.rule, junction.groups, g, seconds).Underlying - RoadSignal.Red.Underlying);
			if (state == lit.state)
				continue;
			lit.state = state;
			lit.mesh.Vertices.Clear();
			lit.mesh.Indices.Clear();
			lit.mesh.NoAutoLod = true;
			for (let lamp in mBuilder.lamps)
			{
				if (lamp.junction != lit.junction || RoadBuilder.SignalOf(junction.rule, junction.groups, lamp.group, seconds).Underlying - RoadSignal.Red.Underlying != lamp.lamp)
					continue;
				let color = (lamp.lamp == 0 ? Color.FromBytes(255, 50, 36) : (lamp.lamp == 1 ? Color.FromBytes(255, 180, 40) : Color.FromBytes(50, 255, 120))).ToABGR();
				let start = (uint32)lit.mesh.Vertices.Count;
				let right = Vector3.Cross(.Up, lamp.forward);
				for (int i < 10)
				{
					let angle = Mathf.PI * 2 * i / 10;
					lit.mesh.Vertices.Add(.(lamp.position + right * (Math.Cos(angle) * 0.15f) + .(0, Math.Sin(angle) * 0.15f, 0), lamp.forward, color, .Zero));
				}
				for (uint32 i = 1; i < 9; i++)
				{
					lit.mesh.Indices.Add(start);
					lit.mesh.Indices.Add(start + i);
					lit.mesh.Indices.Add(start + i + 1);
				}
			}
			lit.mesh.Upload();
			if (lit.object == null || lit.object.IsDestroyed)
			{
				lit.object = MakeChild("TrafficLights", mHolder.Transform);
				let renderer = lit.object.AddComponent<MeshRenderer>();
				renderer.mesh.Clear();
				renderer.RuntimeMesh = lit.mesh;
				renderer.emissive = .White;
				renderer.emissiveIntensity = 2.5f;
				renderer.emissiveFromColor = true;
			}
		}
	}

	/// The roads the ground was last laid for.
	List<uint32> mLaidRoads = new .() ~ delete _;

	/// Lays the roads' beds, banks and tunnels over the scene's terrain, or takes them away when there are none.
	public void LayGround()
	{
		let on = Scene.FindComponent<VoxelTerrain>();
		// Building them lays the ground too.
		if (on == null || (!mBuilt && shapeTerrain && Built != null))
			return;
		// Destroyed in a running game: its ground stays. One that is only moved or switched off takes its ground along.
		bool keep = false;
		for (let id in mLaidRoads)
		{
			let road = Scene.FindById(id);
			keep |= Scene.StaysAfter && (road == null || road.IsDestroyed);
		}
		mLaidRoads.Clear();
		let paths = scope List<CurvePath>();
		Paths(Transform, paths);
		for (let path in paths)
			mLaidRoads.Add(path.GameObject.Id);
		if (!shapeTerrain || mBuilder == null || mBuilder.stretches.IsEmpty)
		{
			on.RemoveLayer(this, keep);
			return;
		}
		let lines = scope List<List<Vector4>>();
		defer { ClearAndDeleteItems!(lines); }
		mBuilder.GroundLines(lines, 0.25f);
		for (let line in lines)
		{
			for (var p in ref line)
				p = .(Transform.TransformPoint(.(p.x, p.y, p.z)), p.w);
		}
		on.LayPaths(this, lines, groundBlend, (int32)TerrainLayer.Dirt, tunnelDepth, tunnelHeight + 0.25f, scope (p) =>
			{
				let at = Transform.InverseTransformPoint(on.Transform.TransformPoint(.(p.x, p.y, p.z)));
				return Ground(at.x, at.z) - at.y > tunnelDepth;
			}, keep);
	}

	/// How many places on the roads the ground sticks out of, of those looked at (for the tests).
	public int Covered(VoxelTerrain terrain, out int looked)
	{
		int count = 0;
		looked = 0;
		for (let stretch in Built.stretches)
		{
			let line = mBuilder.lines[stretch.line];
			for (int i < stretch.raised.Count)
			{
				if (stretch.raised[i] || stretch.covered[i])
					continue;
				for (int side = -2; side <= 2; side++)
				{
					let at = Transform.TransformPoint(mBuilder.Beside(line, (stretch.rows[i] + stretch.rows[i + 1]) * 0.5f, side * 0.48f * line.Outer));
					if (!terrain.HeightAt(at, let height))
						continue;
					looked++;
					if (height > at.y)
						count++;
				}
			}
		}
		return count;
	}

	/// The place on a road's middle under a ray, for drawing a road that joins it. `except` is the road being drawn.
	public CurvePath Pick(Ray ray, CurvePath except, out Vector3 world)
	{
		world = default;
		CurvePath found = null;
		let paths = scope List<CurvePath>();
		Paths(Transform, paths);
		float near = float.MaxValue;
		for (let path in paths)
		{
			let road = path.GameObject.GetComponent<Road>();
			let reach = (road?.lanes ?? 2) * laneWidth * 0.5f + 1;
			let toWorld = path.Transform.LocalToWorld;
			let samples = path.Samples;
			for (int i < samples.Count)
			{
				// Its own beginning can be joined, to close a ring; the rest of it is not there.
				if (path == except && i > 0)
					break;
				let p = toWorld.TransformPoint(samples[i].position);
				if (Math.Abs(ray.direction.y) < 1e-4f)
					continue;
				let t = (p.y - ray.origin.y) / ray.direction.y;
				if (t <= 0)
					continue;
				let away = (ray.GetPoint(t) - p).Length;
				if (away > reach || t + away * 0.5f >= near)
					continue;
				near = t + away * 0.5f;
				world = p;
				found = path;
			}
		}
		return found;
	}

	public override void Start() => OnFrame();
	public override void OnFrame()
	{
		if (!mBuilt || Key() != mKey)
			Rebuild();
		else
		{
			LightLamps();
			// The terrain was made anew (undo does that), or this was switched off for a while.
			if (shapeTerrain && !mBuilder.stretches.IsEmpty)
			{
				let terrain = Scene.FindComponent<VoxelTerrain>();
				if (terrain != null && !terrain.HasLayer(this))
					LayGround();
			}
		}
	}

	public override void OnUnregister()
	{
		Scene.FindComponent<VoxelTerrain>()?.RemoveLayer(this, Scene.StaysAfter);
		if (mHolder != null && !mHolder.IsDestroyed)
			Scene.Destroy(mHolder);
		mHolder = null;
		mTiles.Clear();
		for (let lit in mLit)
			lit.object = null;
		ClearAndDeleteItems!(mLit);
		mBuilt = false;
	}

	public override void OnDrawGizmos(bool selected)
	{
		if (!selected || mBuilder == null)
			return;
		let toWorld = Transform.LocalToWorld;
		for (let junction in mBuilder.junctions)
		{
			if (junction.arms.Count > 1)
				Gizmos.OnTopLines.Circle(toWorld.TransformPoint(junction.center + .(0, 0.3f, 0)), .Up, junction.radius, junction.tangled ? Color(1, 0.2f, 0.15f, 1) : (junction.own >= 0 ? Color(1, 0.75f, 0.2f, 1) : Color(0.4f, 0.75f, 1, 0.8f)));
		}
	}
}
