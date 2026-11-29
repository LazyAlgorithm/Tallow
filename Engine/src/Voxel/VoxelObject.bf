using System;
using System.Collections;

namespace Tallow;

[Reflect(.All)]
enum VoxelShape : int32
{
	Sphere,
	Box,
	Cylinder,
	/// The shape of a model (the Mesh field): a statue, a crate, a pillar, a wall.
	Mesh
}

/// A VoxelObject's settings, in its entity (VoxelObject is the handle).
[Component, HandleData]
struct VoxelObjectData
{
	/// The starting shape, carved and built on afterwards.
	public VoxelShape shape = .Sphere;
	/// Shape Mesh: the model to make destructible. It keeps its own size; Size is not used.
	public String mesh = new .();
	/// Grid cells along each axis (8 to 48). Higher is smoother and slower to re-mesh.
	public int32 resolution = 24;
	/// Edge length of the grid in local units.
	public float size = 4.0f;
	/// Shape Box: its width, height and depth (a wall, a slab, a block), in local units. Zero: a cube of Size. The
	/// grid then covers the longest side, so a thin side gets fewer cells: Resolution counts along the longest.
	public Vector3 boxSize = default;
	/// The voxels' colour.
	public Color color = .FromBytes(150, 146, 140);
	/// Color of surfaces exposed by carving. With an inside made from the outside's material, its tint.
	public Color interiorColor = .FromBytes(96, 82, 70);
	/// The material (.tmat) of surfaces exposed by carving: the wood inside a painted crate, the concrete inside a
	/// plastered wall. Empty: an inside made from the Mesh Renderer's material, or plain Interior Color without one.
	public String interiorMaterial = new .();
	/// How many times the inside's texture repeats in each unit of the object's own space.
	public float interiorTiling = 1;
	/// Detach pieces that are no longer connected to the largest part (play mode only).
	public bool breakOffPieces = true;
	/// Loose pieces with fewer solid samples than this simply vanish.
	public int32 minimumPieceSize = 6;
	/// Anchored objects stay fixed in place (cliffs, walls) and only cut-off pieces fall: the part still on the
	/// object's base stays, whatever its size, so nothing is left hanging in the air.
	/// Otherwise the whole object becomes a physics body the first time it is carved.
	public bool anchored = false;
	/// Pieces that break off are debris: they rest on the ground, but characters walk through them and rays (shots)
	/// pass through them. Off, they block like any other body.
	public bool debrisPieces = false;
	/// With a palette material (tallowengine.com/docs/materials): the palette entry of the outside, and of surfaces exposed by
	/// carving. -1 uses Color and Interior Color as they are.
	[Range(-1, 255)] public int32 paletteEntry = -1;
	[Range(-1, 255)] public int32 interiorPaletteEntry = -1;
	/// Seconds before a piece that broke off is removed (by the server in multiplayer). 0 keeps pieces for good.
	public float pieceLifetime = 0;
	/// When this piece is removed (Time.Time), or 0.

	public this() { }
}

/// A destructible object built from a small marching-cubes grid. Carve() removes material in
/// real time; pieces that are cut loose break off and fall as their own physics objects.
///
/// Almost any object can be one. Set Shape to Mesh and name a model: the model is filled in as solid material (it
/// must be closed, like a real object, for the engine to tell its inside from its outside) and keeps its own colours
/// and texture coordinates on the outside. The outside is drawn with the Mesh Renderer's material; the surfaces that
/// carving exposes are drawn with Interior Material, or, with none, with an inside made from the outside's material
/// (the same texture carried through the solid, tinted by Interior Color and rougher).
///
/// What you get is the model re-made from a grid of Resolution cells: parts thinner than a cell are lost and sharp
/// edges are softened, so raise Resolution for fine models and keep thin sheets as ordinary meshes.
///
/// Collision: with a MeshCollider and no Rigidbody the object has exact (static) triangle
/// collision. Jolt cannot simulate moving triangle meshes, so what moves (an object that is not Anchored, and the
/// pieces that break off) collides as boxes over its grid: a hole carved through it stays open. To begin with, a
/// moving piece is one convex hull round its surface, until it is carved itself.
///
/// A handle (ComponentHandle): its settings are VoxelObjectData's fields, what it keeps between frames its VoxelObjectState.
/// VoxelObject.FrameAll (from Scene.RunOnFrames) does what OnRegister and OnFrame did; OnRemove what OnUnregister did.
[Component, HandleFields]
struct VoxelObject : ComponentHandle<VoxelObjectData>
{
	/// What it keeps between frames, made the first time it is asked for.
	public VoxelObjectState Runtime
	{
		get
		{
			CheckValid();
			let state = ComponentState<VoxelObjectState>.Make(mGameObject.Scene.World, mGameObject.Entity);
			if (state.[Friend]mGameObject == null)
			{
				state.[Friend]mGameObject = mGameObject;
				// What OnRegister did first: the untouched shape, unless SpawnPiece is about to give it a grid. Code
				// that adds one sets its fields before its first use, so the shape is theirs.
				if (!VoxelObjectState.[Friend]sMakingPiece)
					state.Fill();
			}
			return state;
		}
	}

	// The API, unchanged: each member is documented on VoxelObjectState.
	public float RemoveAt { get => Runtime.RemoveAt; set => Runtime.RemoveAt = value; }
	/// Builds it again if its settings changed (what the Inspector does; code that changes a shape calls it too).
	public void OnValidate() => Runtime.OnValidate();
	public bool IsEmpty => Runtime.IsEmpty;
	public float GridSize => Runtime.GridSize;
	/// The volume of its own remaining mesh, in cubic world units.
	public float OwnVolume => Runtime.OwnVolume;
	/// The volume it had before any carving, in cubic world units.
	public float OriginalVolume => Runtime.OriginalVolume;
	/// Its own volume plus every piece that broke off and is still there, in cubic world units.
	public float RemainingVolume => Runtime.RemainingVolume;
	/// What is left, 0 (all gone) to 1 (untouched). Loose pieces count as still there.
	public float RemainingFraction => Runtime.RemainingFraction;
	/// What has been carved away, 0 (untouched) to 1 (all gone). Loose pieces count as still there.
	public float RemovedFraction => Runtime.RemovedFraction;
	public void ResetShape() => Runtime.ResetShape();
	public void Fill() => Runtime.Fill();
	public void Rebuild() => Runtime.Rebuild();
	public bool Carve(Vector3 worldPoint, float radius) => Runtime.Carve(worldPoint, radius);
	public bool CarveLocal(Vector3 objectPoint, float radius) => Runtime.CarveLocal(objectPoint, radius);
	/// A ray against the voxel grid itself, not the collider (so it stays right the frame it is carved, and in the
	/// editor). True with where it hit, in world space.
	public bool Raycast(Ray worldRay, float maxDistance, out Vector3 point) => Runtime.Raycast(worldRay, maxDistance, out point);

	/// What OnFrame did, in edit mode as well as play (from Scene.RunOnFrames). One not built yet (just added, copied
	/// or read) is built whether or not it is switched on, as OnRegister built it.
	public static void FrameAll(Scene scene)
	{
		for (let component in scene.FindComponents<VoxelObject>(.. scope .()))
		{
			let state = component.Runtime;
			if (component.IsActiveAndEnabled || !state.[Friend]mRegistered)
				state.Frame();
		}
	}

	/// After the Inspector changes a field or a scene is read.
	static void OnValidate(GameObject gameObject) => gameObject.GetComponent<VoxelObject>().Runtime.OnValidate();

	/// Built as soon as it is added, as OnRegister did (not a piece SpawnPiece is about to fill in).
	static void OnAdded(GameObject gameObject)
	{
		if (gameObject.Scene == null || VoxelObjectState.[Friend]sMakingPiece)
			return;
		let state = gameObject.GetComponent<VoxelObject>().Runtime;
		state.[Friend]mRegistered = true;
		state.Rebuild();
	}

	static void OnRemove(void* world, uint64 entity)
	{
		// As OnUnregister did: the renderer lets go of its mesh (unless the whole object is going, IsGoing: the renderer may be gone).
		if (let state = ComponentState<VoxelObjectState>.Get((World)Internal.UnsafeCastToObject(world), Entity(entity)))
		{
			let owner = state.[Friend]mGameObject;
			if (owner != null && !owner.IsGoing)
				state.Unregister();
		}
		ComponentState<VoxelObjectState>.Release(world, entity);
		HandleComponents.FreeLists(world, entity, typeof(VoxelObject));
	}
}

/// What a VoxelObject keeps between frames. Its settings are read from the entity each time.
[DataFields(typeof(VoxelObjectData), "Settings")]
class VoxelObjectState
{
	GameObject mGameObject;

	public GameObject GameObject => mGameObject;
	public Transform Transform => mGameObject.Transform;
	public Scene Scene => mGameObject.Scene;
	public VoxelObject Handle => mGameObject.GetComponent<VoxelObject>();
	T GetComponent<T>() where T : Component => mGameObject.GetComponent<T>();
	T GetComponent<T>() where T : struct, IComponentHandle => mGameObject.GetComponent<T>();
	bool HasComponent<T>() where T : struct, IComponentHandle => mGameObject.HasComponent<T>();
	ref VoxelObjectData Settings
	{
		[Inline]
		get => ref *mGameObject.GetComponent<VoxelObjectData>();
	}

	float mRemoveAt;
	/// When this piece that broke off is due to be removed (Time.Time), or 0 if it stays. Set it to now to remove it
	/// sooner (by the server in multiplayer), for instance to keep the number of pieces down.
	public float RemoveAt
	{
		get => mRemoveAt;
		set => mRemoveAt = value;
	}

	/// What a model's surface looks like near each sample of the grid (its colour and texture coordinates), read
	/// from the model once and shared with the pieces that break off.
	class Surface
	{
		public uint32[] colors ~ delete _;
		public Vector2[] uvs ~ delete _;
		public int32 users = 1;
	}

	int8[] mDensity ~ delete _;
	bool[] mCarved ~ delete _;
	Mesh mMesh ~ delete _;
	Surface mSurface ~ ReleaseSurface(_);
	/// Shape Mesh: the grid's edge length and where its middle is, in the object's own space.
	float mMeshSize;
	Vector3 mCenter;
	/// The outside and the inside as two parts of the mesh, each with its material, when either has one.
	List<MeshRenderer.Part> mParts = new .() ~ { for (let part in _) delete part.mesh; DeleteContainerAndItems!(_); };
	Material mDerivedInterior ~ delete _;
	Material mDerivedFrom;
	int32 mDerivedRevision = -1;
	int32 mSamples;
	int32 mBuiltHash;
	bool mCustom;
	/// Built once since it was added (what OnRegister did).
	bool mRegistered;

	public bool IsEmpty => mMesh == null || mMesh.Indices.Count == 0;
	int Index(int x, int y, int z) => x + y * mSamples + z * mSamples * mSamples;
	/// The grid's edge length: Size, or for a model whatever holds it.
	public float GridSize
	{
		get
		{
			if (shape == .Mesh && mMeshSize > 0)
				return mMeshSize;
			if (HasBoxSize)
			{
				// The longest side spans the grid less the empty margin a built-in shape keeps (1.5 cells a side).
				let cells = (float)Math.Max(8, Math.Min(resolution, 48));
				return Math.Max(boxSize.x, Math.Max(boxSize.y, boxSize.z)) * cells / (cells - 3);
			}
			return size;
		}
	}

	bool HasBoxSize => shape == .Box && boxSize.x > 0 && boxSize.y > 0 && boxSize.z > 0;
	float CellSize => GridSize / (mSamples - 1);

	static void ReleaseSurface(Surface surface)
	{
		if (surface != null && --surface.users <= 0)
			delete surface;
	}

	int32 ShapeHash
	{
		get
		{
			var hash = (int32)shape ^ resolution * 31 ^ (int32)(size * 1000) * 7;
			if (HasBoxSize)
				hash = hash * 16777619 ^ (int32)(boxSize.x * 1000) ^ (int32)(boxSize.y * 1000) * 3 ^ (int32)(boxSize.z * 1000) * 5;
			if (shape == .Mesh)
			{
				for (let c in mesh.RawChars)
					hash = hash * 16777619 ^ (int32)c;
			}
			return hash;
		}
	}

	int32 LookHash
	{
		get
		{
			var hash = ShapeHash ^ (int32)color.ToABGR() * 3 ^ (int32)interiorColor.ToABGR() * 5 ^ (int32)(interiorTiling * 1000) * 11 ^ (paletteEntry + 2) * 13 ^ (interiorPaletteEntry + 2) * 17;
			for (let c in interiorMaterial.RawChars)
				hash = hash * 16777619 ^ (int32)c;
			return hash;
		}
	}

	/// What OnUnregister did (the handle's OnRemove).
	public void Unregister()
	{
		let renderer = GetComponent<MeshRenderer>();
		if (renderer && renderer.RuntimeMesh == mMesh)
			renderer.RuntimeMesh = null;
		if (renderer && renderer.RuntimeParts == mParts)
			renderer.RuntimeParts = null;
	}

	public void OnValidate()
	{
		if (LookHash == mBuiltHash)
			return;
		if (!mCustom && (mDensity == null || ShapeHash != mShapeHash))
			Fill();
		Rebuild();
	}

	int32 mShapeHash;
	bool mAttachPending;
	static bool sMakingPiece;
	/// Ids of the pieces that broke off this object, so a reset can clean them up.
	List<uint32> mPieces = new .() ~ delete _;
	/// The enclosed volume of this object's own mesh, in the object's own units (before its scale).
	float mOwnVolume;
	/// The volume it had before any carving, in its own units; -1 until the first build.
	float mOriginalVolume = -1;

	/// The volume of this object's own remaining mesh, in cubic world units.
	public float OwnVolume => mOwnVolume * ScaleCubed;
	/// The volume it had before any carving, in cubic world units.
	public float OriginalVolume => mOriginalVolume > 0 ? mOriginalVolume * ScaleCubed : 0;
	/// Everything still there: this object plus every piece that broke off, and their pieces, in cubic world units.
	public float RemainingVolume => TotalLocalVolume() * ScaleCubed;
	/// What is left, 0 (all gone) to 1 (untouched). Loose pieces count as still there.
	public float RemainingFraction => mOriginalVolume > 0
		? Math.Clamp(TotalLocalVolume() / mOriginalVolume, 0, 1) : 1;
	/// What has been carved away, 0 (untouched) to 1 (all gone). Loose pieces count as still there.
	public float RemovedFraction => 1 - RemainingFraction;

	/// The object's uniform scale, cubed, to turn its own volume into world volume.
	float ScaleCubed
	{
		get
		{
			float scale = Transform.LocalToWorld.Right.Length;
			return scale * scale * scale;
		}
	}

	/// This object's mesh plus every piece that broke off it (and pieces of those), in its own units.
	float TotalLocalVolume()
	{
		float total = mOwnVolume;
		let scene = mGameObject.Scene;
		if (scene == null)
			return total;
		for (let id in mPieces)
		{
			let piece = scene.FindById(id);
			if (piece == null || piece.IsDestroyed)
				continue;
			let voxels = piece.GetComponent<VoxelObject>();
			if (!voxels.IsValid)
				continue;
			total += voxels.Runtime.TotalLocalVolume();
		}
		return total;
	}

	/// The enclosed volume of the current mesh, from its triangles (object units).
	float MeasureVolume()
	{
		if (mMesh == null || mMesh.Indices.Count < 3)
			return 0;
		double sum = 0;
		let vertices = mMesh.Vertices;
		let indices = mMesh.Indices;
		for (int i = 0; i + 2 < indices.Count; i += 3)
		{
			let a = vertices[(int)indices[i]].position;
			let b = vertices[(int)indices[i + 1]].position;
			let c = vertices[(int)indices[i + 2]].position;
			sum += Vector3.Dot(a, Vector3.Cross(b, c));
		}
		return (float)Math.Abs(sum / 6.0);
	}

	static bool Finite(Vector3 v) => v.x.IsFinite && v.y.IsFinite && v.z.IsFinite;

	/// The signed density at a point of the object's own space, interpolated between the grid's samples (more than
	/// zero is solid); false outside the grid.
	bool SampleDensity(Vector3 point, out float density)
	{
		density = 0;
		if (mDensity == null)
			return false;
		let cell = CellSize;
		let offset = Vector3(GridSize * 0.5f) - mCenter;
		let grid = (point + offset) / cell;
		let last = mSamples - 1;
		if (grid.x < 0 || grid.y < 0 || grid.z < 0 || grid.x > last || grid.y > last || grid.z > last)
			return false;
		let x = Math.Min((int)grid.x, last - 1), y = Math.Min((int)grid.y, last - 1), z = Math.Min((int)grid.z, last - 1);
		let tx = grid.x - x, ty = grid.y - y, tz = grid.z - z;
		float S(int ix, int iy, int iz) => (float)mDensity[Index(ix, iy, iz)];
		let c00 = S(x, y, z) + (S(x + 1, y, z) - S(x, y, z)) * tx;
		let c10 = S(x, y + 1, z) + (S(x + 1, y + 1, z) - S(x, y + 1, z)) * tx;
		let c01 = S(x, y, z + 1) + (S(x + 1, y, z + 1) - S(x, y, z + 1)) * tx;
		let c11 = S(x, y + 1, z + 1) + (S(x + 1, y + 1, z + 1) - S(x, y + 1, z + 1)) * tx;
		let c0 = c00 + (c10 - c00) * ty;
		let c1 = c01 + (c11 - c01) * ty;
		density = c0 + (c1 - c0) * tz;
		return true;
	}

	/// A ray against the voxel grid itself, not the collider: true and where it hits, in world space, within
	/// maxDistance (world units). It stays right the frame the object is carved and works in the editor, where a
	/// collider may still be waiting to be rebuilt.
	public bool Raycast(Ray worldRay, float maxDistance, out Vector3 point)
	{
		point = default;
		if (mDensity == null || !maxDistance.IsFinite || maxDistance <= 0 ||
			!Finite(worldRay.origin) || !Finite(worldRay.direction))
			return false;
		let toLocal = Transform.WorldToLocal;
		let origin = toLocal.TransformPoint(worldRay.origin);
		let direction = toLocal.TransformDirection(worldRay.direction);
		if (direction.LengthSquared < 1.0e-12f)
			return false;
		let unit = direction.Normalized;
		// The ray walks in the object's own units; maxDistance is in world ones.
		let scale = Transform.LocalToWorld.Right.Length;
		let localMax = maxDistance / Math.Max(scale, 1.0e-4f);
		let step = CellSize * 0.5f;
		float previous = 0;
		bool started = false;
		float t = 0;
		while (true)
		{
			let at = Math.Min(t, localMax);
			float density;
			if (!SampleDensity(origin + unit * at, out density))
				started = false;
			else if (density > 0)
			{
				if (!started)
					return false; // The ray starts inside the object.
				// Bisect between the last empty sample and this solid one.
				float lo = previous, hi = at;
				for (int i < 6)
				{
					let mid = (lo + hi) * 0.5f;
					float d;
					if (SampleDensity(origin + unit * mid, out d) && d > 0)
						hi = mid;
					else
						lo = mid;
				}
				point = Transform.TransformPoint(origin + unit * hi);
				return true;
			}
			else
			{
				previous = at;
				started = true;
			}
			if (at >= localMax)
				break;
			t += step;
		}
		return false;
	}

	/// Restores the untouched shape and removes every piece that broke off (and pieces of those pieces).
	public void ResetShape()
	{
		DestroyPieces();
		Fill();
		Rebuild();
	}

	void DestroyPieces()
	{
		for (let id in mPieces)
		{
			let piece = Scene.FindById(id);
			if (piece == null || piece.IsDestroyed)
				continue;
			let other = piece.GetComponent<VoxelObject>();
			if (other.IsValid)
				other.Runtime.DestroyPieces();
			Scene.Destroy(piece);
		}
		mPieces.Clear();
	}

	public void Frame()
	{
		// Built here when OnAdded did not build it (a piece, or one read from a scene before it joined it), unless
		// code has built it already. Its grid was filled when its state was made.
		if (!mRegistered)
		{
			mRegistered = true;
			if (mMesh == null)
			{
				if (!mCustom && mDensity == null)
					Fill();
				Rebuild();
			}
		}
		if (mRemoveAt > 0 && Time.Time >= mRemoveAt && !NetworkSync.IsClientOf(Scene))
		{
			mRemoveAt = 0;
			DestroyPieces();
			Scene.Destroy(GameObject);
			return;
		}
		if (!mAttachPending)
			return;
		mAttachPending = false;
		var renderer = GetComponent<MeshRenderer>();
		if (!renderer)
		{
			renderer = GameObject.AddComponent<MeshRenderer>();
			renderer.roughness = 0.9f;
		}
		renderer.RuntimeMesh = mMesh;
		renderer.RuntimeParts = mParts.Count > 0 ? mParts : null;
		GetComponent<Collider>()?.Refresh();
	}

	/// Resets the grid to the untouched shape.
	public void Fill()
	{
		// A fresh start: the volumes are measured when it is rebuilt.
		mOriginalVolume = -1;
		mOwnVolume = 0;
		mSamples = Math.Max(8, Math.Min(resolution, 48)) + 1;
		delete mDensity;
		delete mCarved;
		let count = mSamples * mSamples * mSamples;
		mDensity = new int8[count];
		mCarved = new bool[count];
		mShapeHash = ShapeHash;
		ReleaseSurface(mSurface);
		mSurface = null;
		mMeshSize = 0;
		mCenter = .Zero;
		if (shape == .Mesh)
		{
			if (FillFromMesh())
				return;
			// No model, or one that could not be read: an empty grid, and nothing drawn.
			for (int i < count)
				mDensity[i] = -127;
			return;
		}
		let half = (mSamples - 1) * 0.5f;
		// Leave a one-cell empty margin so the surface is closed on every side.
		let radius = half - 1.5f;
		// A box of its own size: its half sides in cells (the longest is exactly the radius).
		let boxCells = HasBoxSize ? boxSize * 0.5f / CellSize : Vector3(radius);
		for (int z < mSamples)
		{
			for (int y < mSamples)
			{
				for (int x < mSamples)
				{
					let p = Vector3(x - half, y - half, z - half);
					float d;
					switch (shape)
					{
					case .Box: d = Math.Min(boxCells.x - Mathf.Abs(p.x), Math.Min(boxCells.y - Mathf.Abs(p.y), boxCells.z - Mathf.Abs(p.z)));
					case .Cylinder: d = Math.Min(radius - Math.Sqrt(p.x * p.x + p.z * p.z), radius - Mathf.Abs(p.y));
					default: d = radius - p.Length;
					}
					mDensity[Index(x, y, z)] = (int8)Mathf.Clamp(d * 32.0f, -127, 127);
				}
			}
		}
	}

	/// The point of a triangle nearest to a point, as the weights of its three corners.
	static Vector3 Nearest(Vector3 p, Vector3 a, Vector3 b, Vector3 c)
	{
		let ab = b - a, ac = c - a, ap = p - a;
		let d1 = Vector3.Dot(ab, ap), d2 = Vector3.Dot(ac, ap);
		if (d1 <= 0 && d2 <= 0)
			return .(1, 0, 0);
		let bp = p - b;
		let d3 = Vector3.Dot(ab, bp), d4 = Vector3.Dot(ac, bp);
		if (d3 >= 0 && d4 <= d3)
			return .(0, 1, 0);
		let vc = d1 * d4 - d3 * d2;
		if (vc <= 0 && d1 >= 0 && d3 <= 0)
		{
			let v = d1 / Math.Max(d1 - d3, 1.0e-12f);
			return .(1 - v, v, 0);
		}
		let cp = p - c;
		let d5 = Vector3.Dot(ab, cp), d6 = Vector3.Dot(ac, cp);
		if (d6 >= 0 && d5 <= d6)
			return .(0, 0, 1);
		let vb = d5 * d2 - d1 * d6;
		if (vb <= 0 && d2 >= 0 && d6 <= 0)
		{
			let w = d2 / Math.Max(d2 - d6, 1.0e-12f);
			return .(1 - w, 0, w);
		}
		let va = d3 * d6 - d5 * d4;
		if (va <= 0 && (d4 - d3) >= 0 && (d5 - d6) >= 0)
		{
			let w = (d4 - d3) / Math.Max((d4 - d3) + (d5 - d6), 1.0e-12f);
			return .(0, 1 - w, w);
		}
		let denominator = 1.0f / Math.Max(va + vb + vc, 1.0e-12f);
		let v = vb * denominator, w = vc * denominator;
		return .(1 - v - w, v, w);
	}

	/// Fills the grid from the model: solid inside it, with the distance to its surface near the surface (which is
	/// what makes the re-made surface follow the model and not the grid), and the model's colour and texture
	/// coordinates noted at each sample near it. False when there is no model to use.
	bool FillFromMesh()
	{
		if (mesh.IsEmpty)
			return false;
		let model = Assets.GetMesh(mesh);
		if (model == null || model.Vertices.Count < 3 || model.Indices.Count < 3)
			return false;
		var bounds = Bounds.Empty;
		for (let v in model.Vertices)
			bounds.Encapsulate(v.position);
		let extents = bounds.Extents;
		let longest = Math.Max(Math.Max(extents.x, extents.y), extents.z) * 2;
		if (longest <= 0)
			return false;
		let cells = mSamples - 1;
		// A cell and a half of air round the model, so that its surface is closed on every side.
		mMeshSize = longest / (cells - 3) * cells;
		mCenter = bounds.Center;
		let cell = mMeshSize / cells;
		let origin = mCenter - Vector3(mMeshSize * 0.5f);
		let count = mSamples * mSamples * mSamples;
		float[] distance = new float[count];
		defer delete distance;
		int32[] nearest = new int32[count];
		defer delete nearest;
		for (int i < count)
		{
			distance[i] = float.MaxValue;
			nearest[i] = -1;
		}
		// Where each row of samples along X passes through the model's surface: inside is after an odd number.
		List<float>[] rows = new List<float>[mSamples * mSamples];
		defer
		{
			for (let row in rows)
				delete row;
			delete rows;
		}
		for (int t < model.Indices.Count / 3)
		{
			Triangle(model, t, let a, let b, let c);
			CrossRows(a, b, c, origin, cell, rows);
			NearestSamples((int32)t, a, b, c, origin, cell, distance, nearest);
		}
		mSurface = new Surface();
		mSurface.colors = new uint32[count];
		mSurface.uvs = new Vector2[count];
		for (int z < mSamples)
		{
			for (int y < mSamples)
			{
				let row = rows[y + z * mSamples];
				if (row != null)
					row.Sort();
				int crossed = 0;
				for (int x < mSamples)
				{
					let px = origin.x + x * cell;
					while (row != null && crossed < row.Count && row[crossed] < px)
						crossed++;
					let inside = (crossed & 1) == 1;
					let index = Index(x, y, z);
					let away = distance[index] < float.MaxValue ? Math.Sqrt(distance[index]) / cell : 4.0f;
					mDensity[index] = (int8)Mathf.Clamp((inside ? away : -away) * 32.0f, -127, 127);
					// Exactly on the surface counts as outside, like everywhere else.
					if (inside && mDensity[index] <= 0)
						mDensity[index] = 1;
					mSurface.colors[index] = 0xFFFFFFFF;
					if (nearest[index] >= 0)
						TakeSurface(model, nearest[index], origin + Vector3(x, y, z) * cell, out mSurface.colors[index], out mSurface.uvs[index]);
				}
			}
		}
		return true;
	}

	static void Triangle(Mesh model, int t, out Vector3 a, out Vector3 b, out Vector3 c)
	{
		a = model.Vertices[(int)model.Indices[t * 3]].position;
		b = model.Vertices[(int)model.Indices[t * 3 + 1]].position;
		c = model.Vertices[(int)model.Indices[t * 3 + 2]].position;
	}

	/// Notes where each row of samples along X that the triangle crosses passes through it.
	void CrossRows(Vector3 a, Vector3 b, Vector3 c, Vector3 origin, float cell, List<float>[] rows)
	{
		let low = (Vector3.Min(a, Vector3.Min(b, c)) - origin) / cell;
		let high = (Vector3.Max(a, Vector3.Max(b, c)) - origin) / cell;
		for (int z = Math.Max((int)Math.Floor(low.z), 0); z <= Math.Min((int)Math.Ceiling(high.z), mSamples - 1); z++)
		{
			for (int y = Math.Max((int)Math.Floor(low.y), 0); y <= Math.Min((int)Math.Ceiling(high.y), mSamples - 1); y++)
			{
				// A hair off the grid, so that a row never runs exactly along an edge shared by two triangles.
				let py = origin.y + y * cell + cell * 0.00037f, pz = origin.z + z * cell + cell * 0.00053f;
				let e0 = (b.y - a.y) * (pz - a.z) - (b.z - a.z) * (py - a.y);
				let e1 = (c.y - b.y) * (pz - b.z) - (c.z - b.z) * (py - b.y);
				let e2 = (a.y - c.y) * (pz - c.z) - (a.z - c.z) * (py - c.y);
				if (!((e0 >= 0 && e1 >= 0 && e2 >= 0) || (e0 <= 0 && e1 <= 0 && e2 <= 0)))
					continue;
				let area = e0 + e1 + e2;
				if (Math.Abs(area) < 1.0e-12f)
					continue;
				let x = (a.x * e1 + b.x * e2 + c.x * e0) / area;
				let rowIndex = y + z * mSamples;
				if (rows[rowIndex] == null)
					rows[rowIndex] = new .();
				rows[rowIndex].Add(x);
			}
		}
	}

	/// For every sample within two cells of the triangle: the triangle, if it is the nearest so far, and how far
	/// away it is (squared).
	void NearestSamples(int32 t, Vector3 a, Vector3 b, Vector3 c, Vector3 origin, float cell, float[] distance, int32[] nearest)
	{
		const int reach = 2;
		let low = (Vector3.Min(a, Vector3.Min(b, c)) - origin) / cell;
		let high = (Vector3.Max(a, Vector3.Max(b, c)) - origin) / cell;
		for (int z = Math.Max((int)Math.Floor(low.z) - reach, 0); z <= Math.Min((int)Math.Ceiling(high.z) + reach, mSamples - 1); z++)
		{
			for (int y = Math.Max((int)Math.Floor(low.y) - reach, 0); y <= Math.Min((int)Math.Ceiling(high.y) + reach, mSamples - 1); y++)
			{
				for (int x = Math.Max((int)Math.Floor(low.x) - reach, 0); x <= Math.Min((int)Math.Ceiling(high.x) + reach, mSamples - 1); x++)
				{
					let p = origin + Vector3(x, y, z) * cell;
					let weights = Nearest(p, a, b, c);
					let away = (a * weights.x + b * weights.y + c * weights.z - p).LengthSquared;
					let index = Index(x, y, z);
					if (away < distance[index])
					{
						distance[index] = away;
						nearest[index] = t;
					}
				}
			}
		}
	}

	/// The model's colour and texture coordinates at the point of triangle t nearest a point.
	static void TakeSurface(Mesh model, int t, Vector3 point, out uint32 color, out Vector2 uv)
	{
		let va = model.Vertices[(int)model.Indices[t * 3]], vb = model.Vertices[(int)model.Indices[t * 3 + 1]], vc = model.Vertices[(int)model.Indices[t * 3 + 2]];
		let weights = Nearest(point, va.position, vb.position, vc.position);
		uv = va.uv * weights.x + vb.uv * weights.y + vc.uv * weights.z;
		color = 0;
		for (int channel < 4)
		{
			let shift = (uint32)channel * 8;
			let value = ((va.color >> shift) & 0xFF) * weights.x + ((vb.color >> shift) & 0xFF) * weights.y + ((vc.color >> shift) & 0xFF) * weights.z;
			color |= (uint32)Math.Clamp(Math.Round(value), 0, 255) << shift;
		}
	}

	/// Texture coordinates for a point with no model to take them from: the object's own space, seen along
	/// whichever axis the surface faces most.
	static Vector2 Project(Vector3 local, Vector3 normal, float tiling)
	{
		let ax = Math.Abs(normal.x), ay = Math.Abs(normal.y), az = Math.Abs(normal.z);
		if (ay >= ax && ay >= az)
			return .(local.x * tiling, local.z * tiling);
		if (ax >= az)
			return .(local.z * tiling, local.y * tiling);
		return .(local.x * tiling, local.y * tiling);
	}

	/// The material for carved surfaces: Interior Material, else one made from the outside's (the same texture,
	/// tinted by Interior Color and rougher), else none (plain Interior Color).
	Material InteriorMaterialFor(MeshRenderer renderer)
	{
		if (!interiorMaterial.IsEmpty)
		{
			let loaded = Material.Load(interiorMaterial);
			if (loaded != null)
				return loaded;
		}
		let outside = renderer ? renderer.ActiveMaterial : null;
		if (outside == null)
			return null;
		if (mDerivedInterior == null || mDerivedFrom != outside || mDerivedRevision != outside.Revision)
		{
			delete mDerivedInterior;
			mDerivedInterior = outside.Clone();
			mDerivedFrom = outside;
			mDerivedRevision = outside.Revision;
		}
		// Brighter than the tint alone would leave it: Interior Color is a dark colour meant to be seen on its own.
		let tint = interiorColor;
		mDerivedInterior.color = .(Math.Min(outside.color.r * tint.r * 1.8f, 1), Math.Min(outside.color.g * tint.g * 1.8f, 1), Math.Min(outside.color.b * tint.b * 1.8f, 1), outside.color.a);
		mDerivedInterior.roughness = Math.Min(outside.roughness + 0.25f, 1);
		mDerivedInterior.metallic = outside.metallic * 0.5f;
		return mDerivedInterior;
	}

	Vector3 Gradient(int x, int y, int z)
	{
		let x0 = Math.Max(x - 1, 0), x1 = Math.Min(x + 1, mSamples - 1);
		let y0 = Math.Max(y - 1, 0), y1 = Math.Min(y + 1, mSamples - 1);
		let z0 = Math.Max(z - 1, 0), z1 = Math.Min(z + 1, mSamples - 1);
		return .(
			(float)mDensity[Index(x0, y, z)] - mDensity[Index(x1, y, z)],
			(float)mDensity[Index(x, y0, z)] - mDensity[Index(x, y1, z)],
			(float)mDensity[Index(x, y, z0)] - mDensity[Index(x, y, z1)]);
	}

	/// Re-meshes the grid and refreshes the renderer and collider.
	public void Rebuild()
	{
		if (mDensity == null)
			return;
		mBuiltHash = LookHash;
		if (mMesh == null)
			mMesh = new Mesh();
		// Rebuilt on every carve: a clustered or simplified copy would show the shape from before the cut, then pop.
		mMesh.NoAutoLod = true;
		mMesh.Clear();
		let renderer = GetComponent<MeshRenderer>();
		// With a material inside, the inside's own colour comes from that material and its vertices stay white.
		let insideMaterial = InteriorMaterialFor(renderer);
		List<uint32> outsideIndices = scope .();
		List<uint32> insideIndices = scope .();
		mPaletteFlat = renderer ? (renderer.SharedMaterial?.IsPalette ?? false) : false;
		March(insideMaterial != null, outsideIndices, insideIndices);
		mMesh.Upload();
		MakeParts(insideMaterial, outsideIndices, insideIndices);
		// How much material is here: the first build after Fill is the original volume.
		mOwnVolume = MeasureVolume();
		if (mOriginalVolume < 0)
			mOriginalVolume = mOwnVolume;

		// The renderer may not exist yet while a scene or prefab is still loading this object's
		// components, so attaching (or creating) it is finished in OnFrame.
		if (renderer)
		{
			renderer.RuntimeMesh = mMesh;
			renderer.RuntimeParts = mParts.Count > 0 ? mParts : null;
		}
		else
			mAttachPending = true;
		RefreshCollision();
	}

	/// Marching cubes over the grid into mMesh. Triangles touching carved samples go in `inside`, the rest in
	/// `outside`, so that the two can be drawn with different materials.
	/// In palette mode each triangle gets vertices of its own in one colour, so palette entries never blend.
	bool mPaletteFlat;

	void March(bool insideHasMaterial, List<uint32> outside, List<uint32> inside)
	{
		let cells = mSamples - 1;
		let cell = CellSize;
		let offset = Vector3(GridSize * 0.5f) - mCenter;
		uint32 outer = mSurface != null ? (uint32)0xFFFFFFFF : color.ToABGR();
		uint32 inner = insideHasMaterial ? (uint32)0xFFFFFFFF : interiorColor.ToABGR();
		// A palette entry, matt, no glow or flags (include/palette.sh).
		if (mPaletteFlat && paletteEntry >= 0)
			outer = Color.FromBytes((uint8)Math.Min(paletteEntry, 255), 0, 24 << 3, 0).ToABGR();
		if (mPaletteFlat && interiorPaletteEntry >= 0)
			inner = Color.FromBytes((uint8)Math.Min(interiorPaletteEntry, 255), 0, 28 << 3, 0).ToABGR();
		uint32[12] edgeVertex = default;
		bool[12] edgeCarved = default;
		for (int z < cells)
		{
			for (int y < cells)
			{
				for (int x < cells)
				{
					int config = 0;
					for (int c < 8)
					{
						if (mDensity[Index(x + MarchingTables.Corners[c * 3], y + MarchingTables.Corners[c * 3 + 1], z + MarchingTables.Corners[c * 3 + 2])] <= 0)
							config |= 1 << c;
					}
					let edgeMask = MarchingTables.Edges[config];
					if (edgeMask == 0)
						continue;
					for (int e < 12)
					{
						if ((edgeMask & (1 << e)) == 0)
							continue;
						let a = e & 7;
						let b = MarchingTables.EdgeEnd[e];
						let ax = x + MarchingTables.Corners[a * 3], ay = y + MarchingTables.Corners[a * 3 + 1], az = z + MarchingTables.Corners[a * 3 + 2];
						let bx = x + MarchingTables.Corners[b * 3], by = y + MarchingTables.Corners[b * 3 + 1], bz = z + MarchingTables.Corners[b * 3 + 2];
						let da = (float)mDensity[Index(ax, ay, az)];
						let db = (float)mDensity[Index(bx, by, bz)];
						let t = Mathf.Abs(da - db) > 0.001f ? Mathf.Clamp01(da / (da - db)) : 0.5f;
						let local = Vector3(ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t) * cell - offset;
						let normal = Vector3.Lerp(Gradient(ax, ay, az), Gradient(bx, by, bz), t).Normalized;
						let carved = mCarved[Index(ax, ay, az)] || mCarved[Index(bx, by, bz)];
						edgeVertex[e] = (uint32)mMesh.Vertices.Count;
						edgeCarved[e] = carved;
						uint32 vertexColor = carved ? inner : outer;
						var uv = Project(local, normal, carved ? interiorTiling : 1);
						if (!carved && mSurface != null)
						{
							// The model's own colour and texture coordinates, from the end of the edge inside it.
							let solid = da > 0 ? Index(ax, ay, az) : Index(bx, by, bz);
							vertexColor = mSurface.colors[solid];
							uv = mSurface.uvs[solid];
						}
						mMesh.Vertices.Add(.(local, normal, vertexColor, uv));
					}
					// The table winds the other way from Tallow's front faces.
					let row = config * 16;
					for (int i = 0; MarchingTables.Triangles[row + i] != -1; i += 3)
					{
						let e0 = MarchingTables.Triangles[row + i], e1 = MarchingTables.Triangles[row + i + 2], e2 = MarchingTables.Triangles[row + i + 1];
						let carvedTriangle = edgeCarved[e0] || edgeCarved[e1] || edgeCarved[e2];
						let list = carvedTriangle ? inside : outside;
						if (mPaletteFlat)
						{
							// One colour for the whole triangle: the inside's, or the first corner's.
							let flat = carvedTriangle ? inner : mMesh.Vertices[(int)edgeVertex[e0]].color;
							for (let edge in int[3](e0, e1, e2))
							{
								var vertex = mMesh.Vertices[(int)edgeVertex[edge]];
								vertex.color = flat;
								let index = (uint32)mMesh.Vertices.Count;
								mMesh.Vertices.Add(vertex);
								mMesh.Indices.Add(index);
								list.Add(index);
							}
							continue;
						}
						for (let edge in int[3](e0, e1, e2))
						{
							mMesh.Indices.Add(edgeVertex[edge]);
							list.Add(edgeVertex[edge]);
						}
					}
				}
			}
		}
	}

	/// The outside and the inside as parts with a material each, when the inside has one and there is any inside.
	void MakeParts(Material insideMaterial, List<uint32> outside, List<uint32> inside)
	{
		for (let part in mParts)
			delete part.mesh;
		ClearAndDeleteItems!(mParts);
		if (insideMaterial == null || inside.Count == 0)
			return;
		for (int side < 2)
		{
			let indices = side == 0 ? outside : inside;
			if (indices.Count == 0)
				continue;
			let part = new MeshRenderer.Part();
			part.mesh = new Mesh();
			part.mesh.VertexSource = mMesh;
			part.mesh.Indices.AddRange(indices);
			part.mesh.UploadIndices();
			// The outside has no material of its own here: it takes the Mesh Renderer's.
			part.material = side == 0 ? null : insideMaterial;
			mParts.Add(part);
		}
	}

	/// Keeps collision in step with the surface: a Box Collider is fitted to it, a moving object's collision parts
	/// are made again from the grid, and the body or collider remade.
	void RefreshCollision()
	{
		let boxCollider = GetComponent<BoxCollider>();
		if (boxCollider != null && mMesh.Vertices.Count > 0)
		{
			boxCollider.center = mMesh.Bounds.Center;
			boxCollider.size = Vector3.Max(mMesh.Bounds.Extents * 2.0f, .(0.05f));
		}
		if (mUsesCompounds)
			RefreshCompound();
		let body = GetComponent<Rigidbody>();
		if (body.IsValid)
			body.RebuildBody();
		else
			GetComponent<Collider>()?.Refresh();
	}

	/// Removes material inside a sphere given in world space. Returns true if anything changed.
	///
	/// In multiplayer the carve happens on every machine. Called on a client it is sent to the server first and
	/// this returns false; the carve follows when the server passes it back.
	public bool Carve(Vector3 worldPoint, float radius)
	{
		if (mDensity == null)
			return false;
		if (NetworkSync.RouteCarve(Handle, worldPoint, radius))
			return false;
		return CarveLocal(Transform.InverseTransformPoint(worldPoint), radius);
	}

	/// Carve with the centre of the sphere given in the object's own space (the radius is still in world units).
	/// This is what a carve becomes on its way round a network session: every machine works from the same
	/// numbers, wherever exactly it has the object, so the result is the same on all of them. It is applied here
	/// and now, and not sent anywhere.
	public bool CarveLocal(Vector3 objectPoint, float radius)
	{
		if (mDensity == null)
			return false;
		let cell = CellSize;
		let scale = Transform.LocalToWorld.Right.Length;
		let localRadius = radius / Math.Max(scale, 1.0e-4f);
		let local = objectPoint - mCenter + Vector3(GridSize * 0.5f);
		let reach = localRadius + cell;
		let x0 = Math.Max(0, (int)Math.Floor((local.x - reach) / cell)), x1 = Math.Min(mSamples - 1, (int)Math.Ceiling((local.x + reach) / cell));
		let y0 = Math.Max(0, (int)Math.Floor((local.y - reach) / cell)), y1 = Math.Min(mSamples - 1, (int)Math.Ceiling((local.y + reach) / cell));
		let z0 = Math.Max(0, (int)Math.Floor((local.z - reach) / cell)), z1 = Math.Min(mSamples - 1, (int)Math.Ceiling((local.z + reach) / cell));
		bool changed = false;
		for (int z = z0; z <= z1; z++)
		{
			for (int y = y0; y <= y1; y++)
			{
				for (int x = x0; x <= x1; x++)
				{
					let distance = (Vector3(x, y, z) * cell - local).Length;
					// Signed distance to the carving sphere in cells, like the fill functions.
					let cut = (distance - localRadius) / cell * 32.0f;
					let index = Index(x, y, z);
					if (cut < mDensity[index])
					{
						if (mDensity[index] > -100)
							mCarved[index] = true;
						mDensity[index] = (int8)Mathf.Clamp(cut, -127, 127);
						changed = true;
					}
				}
			}
		}
		if (!changed)
			return false;
		if (breakOffPieces && Scene.IsPlaying)
			SplitLoosePieces();
		if (!anchored && Scene.IsPlaying)
			MakeDynamic();
		// What moves collides as parts that follow the grid, so a hole carved through it stays open.
		if (Scene.IsPlaying && HasComponent<Rigidbody>())
			UseCompoundCollision();
		Rebuild();
		if (IsEmpty && Scene.IsPlaying)
			Scene.Destroy(GameObject);
		return true;
	}

	/// Swaps static triangle collision for a body so what is left of the object can fall and roll.
	void MakeDynamic()
	{
		if (HasComponent<Rigidbody>())
			return;
		let staticCollider = GetComponent<MeshCollider>();
		if (staticCollider != null)
			GameObject.RemoveComponent(staticCollider);
		int32 solid = 0;
		for (let d in mDensity)
		{
			if (d > 0)
				solid++;
		}
		let body = GameObject.AddComponent<Rigidbody>();
		body.mass = Math.Max(0.5f, solid * 0.02f);
		// In multiplayer every machine carves at the same moment, so they all start sharing its motion from here.
		NetworkSync.EnsureShared(GameObject);
	}

	/// Whether its collision comes from the grid (set the first time it moves).
	bool mUsesCompounds;

	/// A body that collides as one convex hull round the whole thing fills whatever is carved out of it. This swaps
	/// that hull (pieces are made with one) for parts that follow the grid (RefreshCompound), so a hole carved
	/// through the object stays open.
	void UseCompoundCollision()
	{
		if (GetComponent<CompoundCollider>() == null)
		{
			let previous = GetComponent<Collider>();
			if (previous != null)
			{
				// The hull the engine wrapped round the surface gives way; a shape the game picked stays as it is.
				if (!(previous is ConvexCollider))
					return;
				let surfaceName = scope String(previous.surface);
				GameObject.RemoveComponent(previous);
				GameObject.AddComponent<CompoundCollider>().surface.Set(surfaceName);
			}
			else
				GameObject.AddComponent<CompoundCollider>();
		}
		mUsesCompounds = true;
		RefreshCompound();
	}

	/// Collision that follows what carving leaves: the grid cut into blocks (at most 8 a side), each block with
	/// solid material in it made a box round it. A block nothing is left in has no shape, which is what keeps a
	/// hole carved through the object open to whatever walks through it.
	void RefreshCompound()
	{
		let compound = GetComponent<CompoundCollider>();
		if (compound == null)
			return;
		compound.ClearBoxes();
		if (mDensity == null)
			return;
		let cells = mSamples - 1;
		let cell = CellSize;
		let offset = Vector3(GridSize * 0.5f) - mCenter;
		let block = Math.Max(1, (cells + 7) / 8);
		for (int z0 = 0; z0 < cells; z0 += block)
		{
			let z1 = Math.Min(z0 + block, cells);
			for (int y0 = 0; y0 < cells; y0 += block)
			{
				let y1 = Math.Min(y0 + block, cells);
				for (int x0 = 0; x0 < cells; x0 += block)
				{
					let x1 = Math.Min(x0 + block, cells);
					int lowX = int.MaxValue, lowY = int.MaxValue, lowZ = int.MaxValue;
					int highX = int.MinValue, highY = int.MinValue, highZ = int.MinValue;
					for (int z = z0; z <= z1; z++)
					{
						for (int y = y0; y <= y1; y++)
						{
							for (int x = x0; x <= x1; x++)
							{
								if (mDensity[Index(x, y, z)] <= 0)
									continue;
								lowX = Math.Min(lowX, x);
								highX = Math.Max(highX, x);
								lowY = Math.Min(lowY, y);
								highY = Math.Max(highY, y);
								lowZ = Math.Min(lowZ, z);
								highZ = Math.Max(highZ, z);
							}
						}
					}
					if (highX < lowX)
						continue;
					// A box round the block's solid samples, half a cell wider on every side: the surface lies
					// between them, half a cell out, and a block one sample thick still has volume to collide with.
					let center = Vector3(lowX + highX, lowY + highY, lowZ + highZ) * (cell * 0.5f) - offset;
					let size = Vector3(highX - lowX, highY - lowY, highZ - lowZ) * cell + Vector3(cell);
					compound.AddBox(center, size);
				}
			}
		}
	}

	/// Flood-fills the solid samples; everything not connected to the part that stays becomes a new falling object.
	/// That part is the largest group or, for an anchored object, the largest group resting on its base.
	void SplitLoosePieces()
	{
		let count = mSamples * mSamples * mSamples;
		int32[] labels = new int32[count];
		defer delete labels;
		List<int32> sizes = scope .();
		sizes.Add(0);
		List<float> lowest = scope .();
		lowest.Add(0);
		let up = Transform.Rotation.Conjugate * Vector3.Up;
		List<int32> stack = scope .();
		let stepY = mSamples;
		let stepZ = mSamples * mSamples;
		for (int32 start = 0; start < (int32)count; start++)
		{
			if (mDensity[start] <= 0 || labels[start] != 0)
				continue;
			let label = (int32)sizes.Count;
			int32 members = 0;
			float low = float.MaxValue;
			labels[start] = label;
			stack.Add(start);
			while (stack.Count > 0)
			{
				let index = stack.PopBack();
				members++;
				let x = index % mSamples;
				let y = (index / mSamples) % mSamples;
				let z = index / stepZ;
				low = Math.Min(low, Vector3.Dot(Vector3(x, y, z), up));
				void Visit(int32 neighbor)
				{
					if (mDensity[neighbor] > 0 && labels[neighbor] == 0)
					{
						labels[neighbor] = label;
						stack.Add(neighbor);
					}
				}
				if (x > 0)
					Visit(index - 1);
				if (x < mSamples - 1)
					Visit(index + 1);
				if (y > 0)
					Visit(index - (int32)stepY);
				if (y < mSamples - 1)
					Visit(index + (int32)stepY);
				if (z > 0)
					Visit(index - (int32)stepZ);
				if (z < mSamples - 1)
					Visit(index + (int32)stepZ);
			}
			sizes.Add(members);
			lowest.Add(low);
		}
		if (sizes.Count <= 2)
			return;
		float floor = float.MaxValue;
		for (int32 i = 1; i < (int32)lowest.Count; i++)
			floor = Math.Min(floor, lowest[i]);
		int32 largest = 0;
		for (int32 i = 1; i < (int32)sizes.Count; i++)
		{
			if (anchored && lowest[i] > floor + 1.5f)
				continue;
			if (largest == 0 || sizes[i] > sizes[largest])
				largest = i;
		}
		for (int32 label = 1; label < (int32)sizes.Count; label++)
		{
			if (label == largest)
				continue;
			if (sizes[label] >= minimumPieceSize)
				SpawnPiece(labels, label, sizes[label]);
		}
		for (int i < count)
		{
			if (labels[i] != 0 && labels[i] != largest)
				mDensity[i] = -127;
		}
	}

	void SpawnPiece(int32[] labels, int32 label, int32 solid)
	{
		let piece = Scene.CreateGameObject("Fragment");
		piece.Transient = true;
		mPieces.Add(piece.Id);
		piece.Transform.SetPositionAndRotation(Transform.Position, Transform.Rotation);
		piece.Transform.LocalScale = Transform.LocalScale;
		// A piece is in the same world states (its own and those of every object above it) and on the same layer.
		piece.WorldStates = GameObject.EffectiveWorldStates;
		piece.Layer = GameObject.Layer;
		let source = GetComponent<MeshRenderer>();
		// Renderer first, so the piece's mesh is attached (and its collider can be built) immediately.
		let renderer = piece.AddComponent<MeshRenderer>();
		if (source)
		{
			renderer.roughness = source.roughness;
			renderer.metallic = source.metallic;
			renderer.color = source.color;
			renderer.flatShading = source.flatShading;
			renderer.texture.Set(source.texture);
			// The piece is made of the same stuff: same material outside, and so the same inside.
			renderer.material.Set(source.material);
		}
		sMakingPiece = true;
		let voxels = piece.AddComponent<VoxelObject>();
		// Its state is made now, without the untouched shape: SpawnPiece gives it its grid.
		let pieceState = voxels.Runtime;
		pieceState.mCustom = true;
		sMakingPiece = false;
		voxels.shape = shape;
		voxels.mesh.Set(mesh);
		voxels.resolution = resolution;
		voxels.size = size;
		voxels.boxSize = boxSize;
		voxels.color = color;
		voxels.interiorColor = interiorColor;
		voxels.paletteEntry = paletteEntry;
		voxels.interiorPaletteEntry = interiorPaletteEntry;
		voxels.interiorMaterial.Set(interiorMaterial);
		voxels.interiorTiling = interiorTiling;
		voxels.minimumPieceSize = minimumPieceSize;
		voxels.anchored = false;
		voxels.debrisPieces = debrisPieces;
		voxels.pieceLifetime = pieceLifetime;
		if (pieceLifetime > 0)
			pieceState.mRemoveAt = Time.Time + pieceLifetime;
		pieceState.mCustom = true;
		// A piece is the same grid with everything else taken out: the same place in the model, the same surface.
		pieceState.mMeshSize = mMeshSize;
		pieceState.mCenter = mCenter;
		pieceState.mShapeHash = pieceState.ShapeHash;
		if (mSurface != null)
		{
			ReleaseSurface(pieceState.mSurface);
			pieceState.mSurface = mSurface;
			mSurface.users++;
		}
		let count = mSamples * mSamples * mSamples;
		pieceState.mSamples = mSamples;
		pieceState.mDensity = new int8[count];
		pieceState.mCarved = new bool[count];
		for (int i < count)
		{
			// Neighbours of the piece keep their (negative) density so its surface stays where it was.
			pieceState.mDensity[i] = labels[i] == label ? mDensity[i] : (mDensity[i] > 0 ? (int8) - 127 : mDensity[i]);
			pieceState.mCarved[i] = mCarved[i];
		}
		voxels.Rebuild();
		piece.AddComponent<ConvexCollider>();
		let body = piece.AddComponent<Rigidbody>();
		body.mass = Math.Max(0.2f, solid * 0.02f);
		body.debris = debrisPieces;
		// In multiplayer every machine breaks this piece off at the same moment; from here its motion is shared and
		// it can be carved in turn.
		NetworkSync.ShareFragment(piece);
	}
}
