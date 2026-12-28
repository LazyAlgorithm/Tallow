using System;
using System.Collections;

namespace Tallow;

/// What a Curve Path draws along itself.
[Reflect(.All)]
enum CurveMeshShape : int32
{
	/// Nothing: the curve is only a line to follow or to place things along.
	None,
	/// A flat strip, its top on the curve, as thick as Thickness.
	Road,
	/// A round pipe, as wide as Width.
	Pipe,
	/// Upright, standing on the curve: Thickness across and Width high.
	Wall
}

/// What a Curve Path does to the ground under it.
[Reflect(.All)]
enum CurveGround : int32
{
	/// The ground is left alone.
	None,
	/// A level path at the curve's height, the ground beside it sloping back over Path Blend.
	Path,
	/// A tunnel with a flat floor on the curve.
	Tunnel,
	/// A path that becomes a tunnel where the ground is more than Tunnel Depth above it.
	PathAndTunnel
}

/// A curve through points placed in the Scene view (or from code): roads, rivers, rails, fences, pipes, a camera's or a
/// platform's way. It needs no terrain. It can draw a road, pipe or wall along itself with the Mesh Renderer on the same
/// object, and lay a path, a tunnel, or both over a Voxel Terrain for as long as it is there (Ground).
[Component]
class CurvePath : Component
{
	/// The points, in the object's own space: "x y z, handle x y z, roll, width, corner" each, separated by ';'.
	[HideInInspector]
	public String points = new .() ~ delete _;
	/// Joins the last point to the first.
	public bool closed = false;
	/// Keeps it level from side to side, as a road is. Off: it turns as little as possible, for loops and pipes that
	/// go straight up.
	public bool upright = true;
	/// Metres between the places the curve is worked out at: smaller follows tight bends more closely.
	[Range(0.05f, 20)]
	public float spacing = 1;
	/// What is drawn along it.
	public CurveMeshShape mesh = .None;
	/// Metres across. A point's own width multiplies it.
	public float width = 4;
	/// How thick the road or wall is.
	public float thickness = 0.2f;
	/// Metres of curve one repeat of the texture covers.
	public float textureLength = 4;
	/// Gives what is drawn collision, so that things can stand and drive on it.
	public bool generateCollider = true;
	/// What it does to the scene's Voxel Terrain. The ground itself is not changed: it follows as the curve is moved, and
	/// is as it was when the curve goes. In a running game it stays when the curve is destroyed.
	public CurveGround ground = .None;
	/// Metres over which the ground beside a path goes back to what it was.
	[Range(0, 64)]
	public float pathBlend = 4;
	/// What is painted on the path or in the tunnel. Automatic: nothing.
	public TerrainLayer groundLayer = .Dirt;
	/// From a tunnel's floor to its roof.
	[Range(1, 64)]
	public float tunnelHeight = 5;
	/// Path And Tunnel: how far above the curve the ground has to be for a tunnel.
	[Range(1, 200)]
	public float tunnelDepth = 8;

	List<CurvePoint> mPoints = new .() ~ delete _;
	String mRead = new .() ~ delete _;
	List<CurveSample> mSamples = new .() ~ delete _;
	bool mSampled;
	int32 mVersion;
	/// Drawn on the first frame rather than while the scene loads, when the object's other components may be missing.
	bool mToDraw;
	Mesh mMesh ~ delete _;

	/// The points, in the object's own space. After changing them call PointsChanged.
	public List<CurvePoint> Points
	{
		get
		{
			if (mRead != points)
				ReadPoints();
			return mPoints;
		}
	}

	/// The curve as samples close together, in the object's own space.
	public List<CurveSample> Samples
	{
		get
		{
			let list = Points;
			if (!mSampled)
			{
				CurveMath.Sample(list, closed, upright, spacing, mSamples);
				mSampled = true;
			}
			return mSamples;
		}
	}

	/// Another number whenever the curve has changed.
	public int32 Version
	{
		get
		{
			if (mRead != points)
				ReadPoints();
			return mVersion;
		}
	}

	public bool IsLoop => closed && Points.Count > 2;
	/// How long it is, in metres of the object's own space.
	public float Length => Samples.IsEmpty ? 0 : Samples.Back.distance;

	void ReadPoints()
	{
		mRead.Set(points);
		mPoints.Clear();
		mSampled = false;
		mVersion++;
		for (let part in points.Split(';'))
		{
			float[9] v = .(0, 0, 0, 0, 0, 0, 0, 1, 0);
			int count = 0;
			for (let word in part.Split(' ', .RemoveEmptyEntries))
			{
				let value = SceneSerializer.ParseFloat(word);
				if (count == 9 || !value.IsFinite)
				{
					count = 0;
					break;
				}
				v[count++] = value;
			}
			if (count < 3)
				continue;
			CurvePoint point = .(.(v[0], v[1], v[2]));
			point.handle = .(v[3], v[4], v[5]);
			point.roll = v[6];
			point.width = Math.Max(v[7], 0);
			point.corner = v[8] != 0;
			mPoints.Add(point);
		}
	}

	/// Keeps changed points in the field the scene saves, and draws the curve again.
	public void PointsChanged()
	{
		points.Clear();
		for (let p in mPoints)
		{
			if (!points.IsEmpty)
				points.Append(';');
			for (let value in float[9](p.position.x, p.position.y, p.position.z, p.handle.x, p.handle.y, p.handle.z, p.roll, p.width, p.corner ? 1 : 0))
			{
				if (!points.IsEmpty && !points.EndsWith(';'))
					points.Append(' ');
				value.ToString(points);
			}
		}
		mRead.Set(points);
		mSampled = false;
		mVersion++;
		Rebuild();
	}

	/// The place a distance along, in the world. (On a scaled object distances are its own, before scaling.)
	public CurveSample At(float distance)
	{
		var sample = CurveMath.At(Samples, IsLoop, distance);
		let toWorld = Transform.LocalToWorld;
		sample.position = toWorld.TransformPoint(sample.position);
		sample.forward = toWorld.TransformDirection(sample.forward).Normalized;
		sample.up = toWorld.TransformDirection(sample.up).Normalized;
		return sample;
	}

	/// How far along it the place nearest a world point is.
	public float Nearest(Vector3 world) => CurveMath.Nearest(Samples, Transform.InverseTransformPoint(world));

	/// Draws the road, pipe or wall again.
	public void Rebuild()
	{
		if (Scene == null)
			return;
		mToDraw = false;
		MeshRenderer renderer = GameObject.GetComponent<MeshRenderer>();
		if (mesh == .None || Points.Count < 2)
		{
			Undraw();
			return;
		}
		if (!renderer)
		{
			renderer = GameObject.AddComponent<MeshRenderer>();
			renderer.mesh.Clear();
			renderer.roughness = 0.9f;
		}
		if (mMesh == null)
		{
			mMesh = new Mesh();
			mMesh.Name.Set("Curve");
			mMesh.NoAutoLod = true;
		}
		let half = Math.Max(width, 0.01f) * 0.5f;
		let thick = Math.Max(thickness, 0);
		let outline = scope List<Vector2>();
		switch (mesh)
		{
		case .Pipe:
			for (int i < 16)
			{
				let angle = -i * Mathf.PI * 2 / 16;
				outline.Add(.(Math.Cos(angle) * half, Math.Sin(angle) * half));
			}
		case .Wall:
			let side = Math.Max(thick, 0.01f) * 0.5f;
			outline.Add(.(-side, 0));
			outline.Add(.(-side, half * 2));
			outline.Add(.(side, half * 2));
			outline.Add(.(side, 0));
		default:
			outline.Add(.(-half, 0));
			outline.Add(.(half, 0));
			if (thick > 0)
			{
				outline.Add(.(half, -thick));
				outline.Add(.(-half, -thick));
			}
		}
		CurveMath.Extrude(Samples, IsLoop, outline, outline.Count > 2, mesh == .Pipe, textureLength, mMesh.Vertices, mMesh.Indices);
		mMesh.Upload();
		renderer.RuntimeMesh = mMesh;
		var collider = GameObject.GetComponent<MeshCollider>();
		if (generateCollider)
		{
			if (collider == null)
				collider = GameObject.AddComponent<MeshCollider>();
			collider.CollisionMesh = mMesh;
			collider.Refresh();
		}
		else if (collider != null && mMesh != null && collider.CollisionMesh == mMesh)
			GameObject.RemoveComponent(collider);
	}

	void Undraw()
	{
		if (mMesh == null)
			return;
		let renderer = GameObject.GetComponent<MeshRenderer>();
		if (renderer && renderer.RuntimeMesh == mMesh)
			renderer.RuntimeMesh = null;
		let collider = GameObject.GetComponent<MeshCollider>();
		if (collider != null && collider.CollisionMesh == mMesh)
		{
			collider.CollisionMesh = null;
			collider.Refresh();
		}
	}

	int64 mLaidKey;

	/// Changes whenever what it lays on the ground does. 0: nothing.
	int64 GroundKey(VoxelTerrain on)
	{
		if (on == null || ground == .None || Points.Count < 2)
			return 0;
		int64 key = Version;
		void Mix(float value) { var bits = value; key = (key ^ *(int32*)&bits) &* 0x100000001B3; }
		var mine = Transform.LocalToWorld, its = on.Transform.LocalToWorld;
		for (int i < 16)
		{
			Mix(((float*)&mine)[i]);
			Mix(((float*)&its)[i]);
		}
		for (let value in float[?]((int32)ground, (int32)groundLayer, (int32)mesh, width, thickness, pathBlend, tunnelHeight, tunnelDepth, spacing,
			(closed ? 1 : 0) + (upright ? 2 : 0), on.GeneratorVersion, on.ShapeVersion))
			Mix(value);
		return key == 0 ? 1 : key;
	}

	/// Lays its path or tunnel over the scene's terrain as Ground says, or takes it away.
	public void LayGround()
	{
		let on = Scene.FindComponent<VoxelTerrain>();
		mLaidKey = GroundKey(on);
		if (mLaidKey == 0)
		{
			on?.RemoveLayer(this);
			return;
		}
		let line = scope List<Vector4>();
		let toWorld = Transform.LocalToWorld;
		for (let sample in Samples)
			line.Add(.(toWorld.TransformPoint(sample.position), Math.Max(width * sample.width * 0.5f, 0.1f)));
		// A road lies on its bed: the ground stops just under its top, or the two would flicker through each other.
		if (mesh == .Road)
			for (var p in ref line)
				p.y -= Math.Min(Math.Max(thickness * 0.5f, 0.02f), 0.1f);
		if (ground == .Tunnel)
			on.LayTunnel(this, line, tunnelHeight, (int32)groundLayer);
		else
		{
			let lines = scope List<List<Vector4>>();
			lines.Add(line);
			on.LayPaths(this, lines, pathBlend, (int32)groundLayer, ground == .PathAndTunnel ? tunnelDepth : 0, tunnelHeight);
		}
	}

	public override void OnRegister() => mToDraw = true;
	public override void Start() => OnFrame();
	public override void OnFrame()
	{
		if (ground != .None || mLaidKey != 0)
		{
			let terrain = Scene.FindComponent<VoxelTerrain>();
			if (GroundKey(terrain) != mLaidKey || (mLaidKey != 0 && !terrain.HasLayer(this)))
				LayGround();
		}
		// The points change by themselves too: undo and the Inspector write the field.
		if (mToDraw || mRead != points)
			Rebuild();
	}
	public override void OnUnregister()
	{
		Undraw();
		Scene.FindComponent<VoxelTerrain>()?.RemoveLayer(this, Scene.StaysAfter);
		mLaidKey = 0;
	}

	public override void OnValidate()
	{
		mSampled = false;
		mVersion++;
		mToDraw = true;
	}

	/// The curve itself, and across it where it is selected.
	public override void OnDrawGizmos(bool selected)
	{
		let samples = Samples;
		let toWorld = Transform.LocalToWorld;
		let color = selected ? Color(1, 0.75f, 0.2f, 1) : Color(0.4f, 0.75f, 1, 0.8f);
		for (int i = 0; i + 1 < samples.Count; i++)
			Gizmos.Lines.Line(toWorld.TransformPoint(samples[i].position), toWorld.TransformPoint(samples[i + 1].position), color);
		if (!selected || (mesh == .None && ground == .None))
			return;
		for (int side = -1; side <= 1; side += 2)
		{
			for (int i = 0; i + 1 < samples.Count; i++)
			{
				Vector3 Edge(CurveSample s) => toWorld.TransformPoint(s.position + s.Right * (side * width * 0.5f * s.width * s.miter));
				Gizmos.Lines.Line(Edge(samples[i]), Edge(samples[i + 1]), .(1, 0.75f, 0.2f, 0.4f));
			}
		}
	}
}
