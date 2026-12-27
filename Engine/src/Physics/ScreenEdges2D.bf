using System;
using System.Collections;

namespace Tallow;

/// Walls around what the camera sees, so 2D bodies stay on screen. Put it on the camera or an object under it (else
/// it follows the game's view camera) and switch it off to let bodies leave. The walls follow the camera and the
/// size of the picture. Orthographic cameras only.
// shortcut: the walls stay level when the camera rolls; turn them with it when a game rotates its 2D camera.
[Component, HandleFields]
struct ScreenEdges2D : ComponentHandle<ScreenEdges2DData>
{
}

/// A Screen Edges 2D's settings.
[Component, HandleData]
struct ScreenEdges2DData
{
	public float friction = 0.5f, bounciness = 0;

	public this() { }
}

/// Makes and moves the walls' static 2D bodies.
class ScreenEdges2DSystem
{
	/// Thick, so that a body left outside by a shrinking window is pushed back in rather than out.
	const float HalfThickness = 50;

	struct Walls
	{
		public Vector2 center, half;
		public float friction, bounciness;
		public uint32[4] bodies;
	}

	/// The size of the picture the game is drawn into when it is not the window (the editor's Game view); else zero.
	public static Vector2 PictureSize;

	Scene mScene;
	Dictionary<uint64, Walls> mWalls = new .() ~ delete _;
	/// The 2D world generation the bodies belong to.
	uint64 mWorld;

	public this(Scene scene) { mScene = scene; }

	/// Forgets the walls, destroying those of the current world.
	public void Clear()
	{
		if (mWorld == mScene.Bodies2D.WorldGeneration)
			for (var walls in mWalls.Values)
				Destroy(ref walls);
		mWalls.Clear();
	}

	void Destroy(ref Walls walls)
	{
		for (let body in walls.bodies)
		{
			if (body == 0)
				continue;
			mScene.Bodies2D.UnbindAuxiliary(body);
			mScene.Physics2D?.DestroyBody(body);
		}
	}

	/// What an orthographic camera sees on the XY plane when drawn into a width x height window.
	public static bool VisibleRect(Camera camera, int32 width, int32 height, out Vector2 center, out Vector2 half)
	{
		center = default;
		half = default;
		if (!camera.orthographic || width <= 0 || height <= 0)
			return false;
		let data = camera.GetViewportCameraData(width, height);
		center = .(data.position.x, data.position.y);
		// The projection includes the extra visible space around a pixel-perfect reference frame.
		half = .(1.0f / data.projection.m[0], 1.0f / data.projection.m[5]);
		return half.x > 0 && half.y > 0;
	}

	static Camera CameraOf(GameObject gameObject)
	{
		for (var transform = gameObject.Transform; transform != null; transform = transform.Parent)
		{
			let camera = Tallow.GameObject.ComponentOn<Camera>(transform.GameObject);
			if (camera)
				return camera;
		}
		return gameObject.Scene.ViewCamera;
	}

	/// Called before each planar step.
	public void SynchronizePhysics()
	{
		if (mScene.Physics2D == null || mScene.World.IsDeferred)
			return;
		if (mWorld != mScene.Bodies2D.WorldGeneration)
		{
			mWalls.Clear();
			mWorld = mScene.Bodies2D.WorldGeneration;
		}
		let components = mScene.Components<ScreenEdges2D>(.. scope .());
		if (components.IsEmpty && mWalls.IsEmpty)
			return;
		components.Sort(scope (a, b) => a.GameObject.Id <=> b.GameObject.Id);
		// A headless run has no window; it is taken to be 16:9.
		let width = PictureSize.x > 0 ? (int32)PictureSize.x : Gfx.Width > 0 ? Gfx.Width : 1280;
		let height = PictureSize.y > 0 ? (int32)PictureSize.y : Gfx.Height > 0 ? Gfx.Height : 720;
		let live = scope HashSet<uint64>();
		for (let component in components)
		{
			let gameObject = component.GameObject;
			if (gameObject == null || gameObject.IsDestroyed || !gameObject.ActiveInHierarchy || !component.enabled)
				continue;
			let camera = CameraOf(gameObject);
			Walls wanted = .();
			if (!camera || !VisibleRect(camera, width, height, out wanted.center, out wanted.half))
				continue;
			wanted.friction = component.Data.friction;
			wanted.bounciness = component.Data.bounciness;
			let id = gameObject.Entity.id;
			live.Add(id);
			if (mWalls.TryGetValue(id, var walls))
			{
				if (walls.center == wanted.center && walls.half == wanted.half && walls.friction == wanted.friction &&
					walls.bounciness == wanted.bounciness)
					continue;
				// Made anew, which also wakes the bodies resting on them.
				Destroy(ref walls);
			}
			Create(gameObject, ref wanted);
			mWalls[id] = wanted;
		}
		let gone = scope List<uint64>();
		for (let id in mWalls.Keys)
			if (!live.Contains(id))
				gone.Add(id);
		for (let id in gone)
		{
			var walls = mWalls[id];
			Destroy(ref walls);
			mWalls.Remove(id);
		}
	}

	void Create(GameObject gameObject, ref Walls walls)
	{
		const float t = HalfThickness;
		let c = walls.center;
		let h = walls.half;
		// Left, right, bottom, top; the sides reach past the corners.
		Vector2[4] centers = .(.(c.x - h.x - t, c.y), .(c.x + h.x + t, c.y), .(c.x, c.y - h.y - t), .(c.x, c.y + h.y + t));
		Vector2[4] halves = .(.(t, h.y + t), .(t, h.y + t), .(h.x + t, t), .(h.x + t, t));
		PhysicsBodySettings2D settings = .();
		settings.friction = walls.friction;
		settings.restitution = walls.bounciness;
		for (int i < 4)
		{
			PhysicsBodyDesc2D desc = .();
			desc.pose.position = centers[i];
			desc.halfExtents = halves[i];
			let body = mScene.Physics2D.CreateConfiguredBody(desc, .Zero, settings);
			if (body != 0 && mScene.Bodies2D.BindAuxiliary(gameObject, body, (uint64)i))
				walls.bodies[i] = body;
			else
			{
				if (body != 0)
					mScene.Physics2D.DestroyBody(body);
				Log.Warning(scope $"Screen Edges 2D '{gameObject.Name}': the 2D physics world refused a wall.");
			}
		}
	}
}
