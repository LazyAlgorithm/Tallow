using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9a headless gate (`--tilemap-test`): the `.ttilemap` format, chunked drawing and culling, edited-chunk rebuilds,
/// merged collision across chunk seams, negative coordinates and empty cells, contacts and lifetimes.
static class TilemapTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D9a tilemap: {what}"); }
	}

	const String Set = "ground.ttileset";
	/// Tile IDs: a frictionless full tile, a full trigger, a half-height slab, a slope, and one without collision.
	const uint32 Full = 1, Trigger = 2, Slab = 3, Slope = 4, Decor = 5;

	static bool WriteInputs()
	{
		let error = scope String();
		let sheet = scope SpriteSheet();
		sheet.source.Set("ground.png");
		sheet.pixelsPerUnit = 8;
		sheet.slicing.mode = .Grid;
		sheet.slicing.cellWidth = 8; sheet.slicing.cellHeight = 8;
		let pixels = scope uint8[40 * 8 * 4];
		for (int i < 40 * 8)
		{
			pixels[i * 4] = (uint8)(40 + (i % 40) / 8 * 40); pixels[i * 4 + 1] = (uint8)(i % 8); pixels[i * 4 + 2] = (uint8)(i / 40); pixels[i * 4 + 3] = 255;
		}
		if (!SpriteSlicer.Apply(sheet, pixels, 40, 8, "ground", scope .(), scope .()) || !sheet.Save(Absolute("ground.tsprites", .. scope .()), error))
			return false;
		let set = scope TileSet();
		if (!set.Import("ground.tsprites", sheet, scope .(), error))
			return false;
		bool ok = true;
		for (uint32 id in uint32[4](Full, Trigger, Slab, Slope))
		{
			let collision = scope TileCollision();
			collision.friction = 0;
			if (id == Slab || id == Slope)
			{
				collision.mode = .Shapes;
				let shape = new TileShape();
				shape.shape = .Polygon;
				shape.points.Add(.(0, 0));
				shape.points.Add(.(1, 0));
				if (id == Slab) { shape.points.Add(.(1, 0.5f)); shape.points.Add(.(0, 0.5f)); }
				else shape.points.Add(.(1, 1));
				collision.shapes.Add(shape);
			}
			else
				collision.mode = .Full;
			collision.isTrigger = id == Trigger;
			ok &= set.SetCollision(id, collision, error);
		}
		return ok && set.Save(Absolute(Set, .. scope .()), error);
	}

	static String sFolder;
	static void Absolute(StringView name, String path) => path.AppendF("{}/{}", sFolder, name);

	static void Run(TileGrid grid, int layer, int32 x0, int32 x1, int32 y, uint32 id)
	{
		let reference = grid.Ref(Set, id, scope $"ground_{id - 1}");
		for (int32 x = x0; x <= x1; x++)
			grid.Set(layer, x, y, reference);
	}

	/// A floor two chunks either side of zero with a two-cell hole at x 5, 6; a slab ledge, a slope and a trigger
	/// across chunk edges; and an undrawn-collision layer.
	static bool WriteLevel()
	{
		let grid = scope TileGrid();
		grid.AddLayer("Ground");
		let decor = grid.AddLayer("Decor");
		decor.sortingOrder = 1;
		decor.collision = false;
		Run(grid, 0, -40, 4, -1, Full);
		Run(grid, 0, 7, 39, -1, Full);
		Run(grid, 0, -20, -13, 4, Slab);
		Run(grid, 0, 20, 20, 0, Slope);
		Run(grid, 0, -34, -31, 8, Trigger);
		Run(grid, 1, -1, 0, 2, Full);
		Run(grid, 1, 200, 200, 200, Decor);
		let error = scope String();
		return grid.Save(Absolute("level.ttilemap", .. scope .()), error);
	}

	static void Format()
	{
		let error = scope String();
		let grid = scope TileGrid();
		grid.cellSize = .(0.5f, 2);
		grid.AddLayer("A");
		grid.AddLayer("B");
		let a = grid.Ref("art/a.ttileset", 7, "seven"), b = grid.Ref("art/a.ttileset", 9, "nine");
		Check(a == 1 && b == 2 && grid.Ref("art/a.ttileset", 7, "renamed") == a, "a tile has one palette reference");
		Check(grid.Ref("/abs.ttileset", 1, "x") == 0 && grid.Ref("art/a.ttileset", 0, "x") == 0, "bad references are refused");
		for (int32 x = -18; x <= 1; x++)
			grid.Set(0, x, -17, a);
		Check(grid.Set(0, -1, -1, b) && grid.Set(0, 0, 0, a) && grid.Set(1, -TileGrid.MaxCoordinate, TileGrid.MaxCoordinate, a), "set cells");
		Check(!grid.Set(0, TileGrid.MaxCoordinate + 1, 0, a) && !grid.Set(2, 0, 0, a) && !grid.Set(0, 0, 0, 3) && !grid.Set(0, 0, 0, a),
			"out-of-range and unchanged sets are refused");
		Check(grid.Get(0, -1, -1) == b && grid.Get(0, -18, -17) == a && grid.Get(0, -19, -17) == 0 && grid.Get(0, 1, 1) == 0 &&
			grid.Get(1, -TileGrid.MaxCoordinate, TileGrid.MaxCoordinate) == a, "read cells at negative coordinates and empty cells");
		Check(grid.layers[0].chunks.ContainsKey(TileGrid.ChunkKey(-2, -2)) && grid.layers[0].chunks.ContainsKey(TileGrid.ChunkKey(-1, -1)),
			"negative cells fall in negative chunks");
		TileGrid.ChunkCoord(TileGrid.ChunkKey(-3, -5), let cx, let cy);
		Check(cx == -3 && cy == -5, "chunk keys keep signs");
		let text = grid.ToText(.. scope .());
		Check(text.Contains("run -18 -17 20 1\nrun -1 -1 1 2\nrun 0 0 1 1\n"), scope $"runs cross chunk edges and ascend\n{text}");
		let loaded = scope TileGrid();
		Check(loaded.Parse(text, error) && loaded.ToText(.. scope .()) == text && loaded.CellCount == grid.CellCount, scope $"round trip {error}");
		let count = grid.layers[0].chunks.Count;
		Check(grid.Set(0, -1, -1, 0) && grid.layers[0].chunks.Count == count - 1 && grid.Get(0, -1, -1) == 0, "emptying a chunk drops it");

		const String head = "ttilemap 1 0\ncell 1 1\ntile 1 \"a.ttileset\" 1 \"a\"\nlayer \"A\" sort 0 0 visible 1 collision 1 color 1 1 1 1\n";
		Check(loaded.Parse(scope $"{head}run 0 0 2 1\nrun 2 0 1 1\nend\n", error), scope $"the sample loads {error}");
		let kept = loaded.ToText(.. scope .());
		StringView[?] bad = .("run 0 0 2 1\nrun 1 0 1 1\nend\n", "run 0 1 1 1\nrun 0 0 1 1\nend\n", "run 0 0 1 2\nend\n", "run 0 0 0 1\nend\n",
			"run 0 0 2000000000 1\nend\n", "run 1000000 0 2 1\nend\n", "run 0 0 1 1\n", "tile 2 \"a.ttileset\" 2 \"b\"\nend\n", "end\nrun 0 0 1 1\n",
			"blob\nend\n");
		for (let tail in bad)
			Check(!loaded.Parse(scope $"{head}{tail}", error) && loaded.ToText(.. scope .()) == kept, scope $"refuse {tail}");
		Check(!loaded.Parse("ttilemap 2 0\ncell 1 1\nend\n", error) && !loaded.Parse("ttileset 1 0\n", error) &&
			!loaded.Parse("ttilemap 1 0\ncell 0 1\nend\n", error), "refuse other versions, headers and cell sizes");
		let path = Absolute("format.ttilemap", .. scope .());
		Check(grid.Save(path, error) && loaded.Load(path, error) && loaded.ToText(.. scope .()) == grid.ToText(.. scope .()), scope $"save and load {error}");
	}

	static int Gather(Scene scene, float x, float y, float halfSize)
	{
		let view = scope RenderView(10);
		CameraData camera = .();
		camera.view = Matrix4.LookAt(.(x, y, 0), .(x, y, 1), .(0, 1, 0));
		camera.projection = Matrix4.Ortho(-halfSize, halfSize, -halfSize, halfSize, 0.1f, 100, false);
		SpritePass.Gather(scene, camera, Frustum(camera.projection * camera.view, false), view);
		return SpritePass.VertexCount / 6;
	}

	static Tilemap Place(Scene scene, out GameObject actor)
	{
		actor = scene.CreateGameObject("tilemap");
		actor.Transform.Position = .(0, 0, 5);
		var tilemap = actor.AddComponent<Tilemap>();
		tilemap.map = "level.ttilemap";
		return tilemap;
	}

	static void Drawing()
	{
		let scene = scope Scene();
		let tilemap = Place(scene, let actor);
		let instance = tilemap.Instance;
		let cells = instance.grid.CellCount;
		// 45 + 33 floor, 8 slabs, 1 slope, 4 triggers, 3 decor.
		Check(cells == 94, scope $"the level loads {cells}");
		Check(Gather(scene, 0, 0, 300) == cells, scope $"every cell is a quad {SpritePass.VertexCount / 6}");
		let chunks = SpritePass.TileChunkCount;
		Check(chunks == 13 && SpritePass.TileChunksInView == chunks, scope $"chunks {chunks}, in view {SpritePass.TileChunksInView}");
		Check(instance.DrawBuilds == chunks, "each chunk is built once");
		// Cells x -2..1 around the origin: floor in chunks x -1 and 0, decor above.
		let near = Gather(scene, 0, 0.5f, 2);
		Check(SpritePass.TileChunksInView == 4 && near > 0 && near < cells, scope $"chunks out of view are culled {SpritePass.TileChunksInView} {near}");
		Check(instance.DrawBuilds == chunks, "gathering again rebuilds nothing");
		Check(Gather(scene, 500, 500, 2) == 0 && SpritePass.TileChunksInView == 0, "nothing in view");
		// The quads sit exactly on their cells, negative ones included; the hole stays empty.
		Gather(scene, 0, 0, 300);
		var low = Vector2(float.MaxValue, float.MaxValue), high = Vector2(float.MinValue, float.MinValue);
		bool inHole = false, aligned = true;
		for (int32 quad = 0; quad < SpritePass.VertexCount; quad += 6)
		{
			let a = SpritePass.VertexPositionAt(quad), c = SpritePass.VertexPositionAt(quad + 2);
			low = .(Math.Min(low.x, a.x), Math.Min(low.y, a.y));
			high = .(Math.Max(high.x, c.x), Math.Max(high.y, c.y));
			aligned &= a.x == Math.Floor(a.x) && a.y == Math.Floor(a.y) && c.x - a.x == 1 && c.y - a.y == 1 && a.z == 5;
			inHole |= a.y == -1 && (a.x == 5 || a.x == 6);
		}
		Check(aligned && !inHole && low == .(-40, -1) && high == .(201, 201), scope $"cell quads {low.x} {low.y} {high.x} {high.y}");
		bool ordered = true;
		for (int32 i = 1; i < SpritePass.GatheredCount; i++)
		{
			let a = SpritePass.SortKeyAt(i - 1), b = SpritePass.SortKeyAt(i);
			ordered &= a.order < b.order || (a.order == b.order && a.slot < b.slot);
		}
		Check(ordered && SpritePass.SortKeyAt(SpritePass.GatheredCount - 1).order == 1, "layers and chunks keep their order");

		// Edits rebuild only the edited chunk.
		let before = instance.DrawBuilds;
		let set = scope String();
		Check(tilemap.SetTile(0, -17, -2, Set, Decor) && tilemap.GetTile(0, -17, -2, set) == Decor && set == Set, "set a tile");
		Check(Gather(scene, 0, 0, 300) == cells + 1 && instance.DrawBuilds == before + 1, scope $"one chunk rebuilt {instance.DrawBuilds - before}");
		Check(tilemap.ClearTile(0, -17, -2) && !tilemap.ClearTile(0, -17, -2) && Gather(scene, 0, 0, 300) == cells && instance.DrawBuilds == before + 2,
			"clear it again");
		Check(!tilemap.SetTile(0, 0, 0, Set, 99) && !tilemap.SetTile(5, 0, 0, Set, Full) && !tilemap.SetTile(0, 0, 0, "none.ttileset", Full),
			"unknown tiles and layers are refused");
		tilemap.WorldToCell(.(-0.25f, -16.5f, 0), let cx, let cy);
		Check(cx == -1 && cy == -17 && tilemap.CellToWorld(-1, -17) == .(-0.5f, -16.5f, 5), "world and cell positions");
		// Saved assets reload an unedited copy, and keep an edited one.
		SpriteAssets.Invalidate();
		Check(tilemap.Instance.Edited && tilemap.GetTile(0, 0, -1) == Full, "edits outlive an asset change");

		let saved = SceneSerializer.Save(scene, .. scope .());
		Check(saved.Contains("component Tallow.Tilemap") && saved.Contains("level.ttilemap"), "the component saves");
		let other = scope Scene();
		Check(SceneSerializer.Load(other, saved), "the scene loads");
		Check(Gather(other, 0, 0, 300) == cells, "a loaded scene draws the file");
		actor.SetActive(false);
		Check(Gather(scene, 0, 0, 300) == 0, "an inactive tilemap draws nothing");
	}

	static uint32 Hit(Scene scene, Vector2 from, Vector2 direction, float distance, out Vector2 point, bool triggers = false)
	{
		point = .Zero;
		PhysicsQueryHit2D hit = .();
		if (!scene.Physics2D.RaycastHit(from, direction, distance, uint32.MaxValue, 0, triggers, out hit))
			return 0;
		point = hit.point;
		return hit.body;
	}

	static uint32 Below(Scene scene, float x, out float y)
	{
		let body = Hit(scene, .(x, 2), .(0, -1), 20, var point);
		y = point.y;
		return body;
	}

	static GameObject Box(Scene scene, StringView name, Vector2 position)
	{
		let actor = scene.CreateGameObject(name);
		actor.Transform.Position = .(position.x, position.y, 5);
		var body = actor.AddComponent<Rigidbody2D>();
		body.freezeRotation = true;
		var collider = actor.AddComponent<Collider2D>();
		collider.halfExtents = .(0.4f, 0.4f);
		collider.friction = 0;
		return actor;
	}

	static uint32 BodyOf(Scene scene, GameObject actor)
	{
		let binding = scene.World.Get<PhysicsBodyBinding2D>(actor.Entity);
		return binding != null ? binding.reference.body : 0;
	}

	static PhysicsPose2D Pose(Scene scene, GameObject actor)
	{
		PhysicsPose2D pose = default;
		scene.Physics2D.GetPose(BodyOf(scene, actor), out pose);
		return pose;
	}

	/// Whether a contact or trigger between the two objects began or continues.
	static bool Touching(Scene scene, GameObject a, GameObject b)
	{
		for (int i < scene.Contacts2D.TransitionCount)
		{
			let t = scene.World.Get<PhysicsContactTransition2D>(scene.Contacts2D.TransitionAt(i));
			if (t.phase != .Exit && ((t.entities.a == a.Entity && t.entities.b == b.Entity) || (t.entities.a == b.Entity && t.entities.b == a.Entity)))
				return true;
		}
		return false;
	}

	static void Collision()
	{
		let scene = scope Scene();
		var tilemap = Place(scene, let actor);
		scene.StartPlay();
		if (scene.Physics2D == null) { Console.WriteLine("D9a tilemap collision SKIP: no 2D physics provider"); return; }
		scene.FixedUpdate();
		let instance = tilemap.Instance;
		// Floor left and right of the hole, slab ledge, slope, trigger row. The decor layer has no collision.
		Check(instance.bodies.Count == 5 && instance.BodiesCreated == 5, scope $"merged bodies {instance.bodies.Count}");
		let left = Below(scene, -39.5f, var y);
		let right = Below(scene, 39.5f, var rightY);
		Check(left != 0 && right != 0 && left != right && y == 0 && rightY == 0, "the floor's ends");
		bool seamless = true;
		for (float x in float[?](-32.001f, -32, -31.999f, -16, -0.001f, 0, 0.001f, 4.999f))
			seamless &= Below(scene, x, out y) == left && Math.Abs(y) < 1e-4f;
		for (float x in float[?](7.001f, 15.999f, 16, 16.001f, 32))
			seamless &= Below(scene, x, out y) == right && Math.Abs(y) < 1e-4f;
		Check(seamless, "one body across chunk edges, at negative and positive cells");
		Check(Below(scene, 5.001f, out y) == 0 && Below(scene, 6, out y) == 0 && Below(scene, 6.999f, out y) == 0 && Below(scene, -40.5f, out y) == 0,
			"empty cells have no collision");
		Vector2 point;
		Check(Hit(scene, .(0, 5), .(0, -1), 4, out point) == 0, "a layer without collision is passed through");
		Check(Hit(scene, .(-17, 6), .(0, -1), 3, out point) != 0 && Math.Abs(point.y - 4.5f) < 1e-4f, "a half-height slab");
		let slab = Hit(scene, .(-19.5f, 6), .(0, -1), 3, out point);
		Check(slab != 0 && Hit(scene, .(-12.5f, 6), .(0, -1), 3, out point) == slab, "slabs merge across a chunk edge");
		Check(Hit(scene, .(20.25f, 3), .(0, -1), 5, out point) != 0 && Math.Abs(point.y - 0.25f) < 1e-3f, scope $"the slope's outline {point.y}");
		Check(Hit(scene, .(-32, 12), .(0, -1), 3.5f, out point) == 0 && Hit(scene, .(-32, 12), .(0, -1), 3.5f, out point, true) != 0,
			"a trigger tile is a sensor");
		Entity entity = .Null;
		Check(scene.Bodies2D.TryResolve(left, out entity) && entity == actor.Entity, "queries report the tilemap object");

		// Slide across every chunk edge from x -38 to the hole without catching.
		let slider = Box(scene, "slider", .(-38, 0.41f));
		scene.FixedUpdate();
		for (int i < 30)
			scene.FixedUpdate();
		Check(Math.Abs(Pose(scene, slider).position.y - 0.4f) < 0.02f && Touching(scene, slider, actor), "the slider rests on the floor");
		scene.Physics2D.SetVelocity(BodyOf(scene, slider), .() { linear = .(12, 0) });
		float lowest = float.MaxValue, highest = float.MinValue, slowest = float.MaxValue;
		int steps = 0;
		while (Pose(scene, slider).position.x < 3 && steps < 600)
		{
			scene.FixedUpdate();
			steps++;
			let height = Pose(scene, slider).position.y;
			lowest = Math.Min(lowest, height); highest = Math.Max(highest, height);
			PhysicsVelocity2D velocity = default;
			scene.Physics2D.GetVelocity(BodyOf(scene, slider), out velocity);
			slowest = Math.Min(slowest, velocity.linear.x);
		}
		Check(Pose(scene, slider).position.x >= 3 && highest - lowest < 0.02f && slowest > 11.9f,
			scope $"slides over seams: x {Pose(scene, slider).position.x}, y {lowest}..{highest}, speed {slowest}");
		scene.Physics2D.SetVelocity(BodyOf(scene, slider), default);
		let faller = Box(scene, "faller", .(6, 1));
		let negative = Box(scene, "negative", .(-16, 2));
		let ghost = Box(scene, "ghost", .(-32, 9.5f));
		bool triggered = false;
		for (int i < 180)
		{
			scene.FixedUpdate();
			triggered |= Touching(scene, ghost, actor);
		}
		Check(Pose(scene, faller).position.y < -5, "a body falls through empty cells");
		Check(Math.Abs(Pose(scene, negative).position.y - 0.4f) < 0.02f, "a body rests on a chunk edge at negative cells");
		Check(triggered && Math.Abs(Pose(scene, ghost).position.y - 0.4f) < 0.02f, scope $"a trigger reports and lets a body through {Pose(scene, ghost).position.y}");

		// Editing a chunk rebuilds it and replaces only the changed body.
		var builds = instance.CollisionBuilds;
		var created = instance.BodiesCreated, destroyed = instance.BodiesDestroyed;
		Check(tilemap.ClearTile(0, -16, -1), "cut the floor");
		scene.FixedUpdate();
		Check(instance.CollisionBuilds == builds + 1 && instance.BodiesDestroyed == destroyed + 1 && instance.BodiesCreated == created + 2,
			scope $"one chunk and one body replaced: {instance.CollisionBuilds - builds} {instance.BodiesDestroyed - destroyed} {instance.BodiesCreated - created}");
		Check(Below(scene, -15.5f, out y) == 0 && Below(scene, -16.5f, out y) != 0 && Below(scene, -14.5f, out y) != 0 && Below(scene, 8, out y) == right,
			"the cut is solid either side, and the other floor kept its body");
		for (int i < 90)
		{
			scene.Physics2D.SetVelocity(BodyOf(scene, negative), .() { linear = .(8 * (-15.5f - Pose(scene, negative).position.x), -4) });
			scene.FixedUpdate();
		}
		Check(Pose(scene, negative).position.y < -0.5f, scope $"the body drops into the cut {Pose(scene, negative).position.y}");
		builds = instance.CollisionBuilds; created = instance.BodiesCreated; destroyed = instance.BodiesDestroyed;
		Check(tilemap.SetTile(0, -16, -1, Set, Full), "fill it");
		scene.FixedUpdate();
		Check(instance.CollisionBuilds == builds + 1 && instance.BodiesDestroyed == destroyed + 2 && instance.BodiesCreated == created + 1 &&
			instance.bodies.Count == 5, "the floor merges again");
		builds = instance.CollisionBuilds; created = instance.BodiesCreated;
		scene.FixedUpdate();
		Check(instance.CollisionBuilds == builds && instance.BodiesCreated == created, "an unchanged tick rebuilds nothing");

		// Switching off, moving and removing.
		tilemap.collision = false;
		scene.FixedUpdate();
		Check(instance.bodies.IsEmpty && Below(scene, -39.5f, out y) == 0, "collision off");
		tilemap.collision = true;
		tilemap.ClearTile(0, -40, -1);
		scene.FixedUpdate();
		Check(instance.bodies.Count == 5 && Below(scene, -38.5f, out y) != 0, "collision on");
		tilemap.enabled = false;
		scene.FixedUpdate();
		Check(instance.bodies.IsEmpty, "a switched-off component has no bodies");
		tilemap.enabled = true;
		actor.Transform.Position = .(0, -2, 5);
		scene.FixedUpdate();
		Check(Below(scene, 8, out y) != 0 && y == -2 && tilemap.GetTile(0, -40, -1) == 0, "bodies follow the object and edits remain");
		actor.Transform.Position = .(0, 0, 5);
		scene.FixedUpdate();
		Check(Below(scene, 8, out y) != 0 && y == 0, "a moved tilemap remakes its bodies");
		let probe = Below(scene, 8, out y);
		scene.Destroy(actor);
		scene.FixedUpdate();
		scene.FixedUpdate();
		Check(Below(scene, 8, out y) == 0 && scene.Physics2D.BodyStatus(probe) < 0, "destroying the object removes its bodies");

		tilemap = Place(scene, let second);
		scene.FixedUpdate();
		Check(Below(scene, 8, out y) != 0, "a tilemap added while playing collides");
		tilemap.ClearTile(0, 8, -1);
		scene.StopPlay();
		Check(tilemap.GetTile(0, 8, -1) == Full && second != null, "Stop drops edits");
		scene.StartPlay();
		scene.FixedUpdate();
		Check(Below(scene, 8.5f, out y) != 0 && tilemap.Instance.bodies.Count == 5, "play again");
		scene.Clear();
		Check(scene.IsPlaying && Below(scene, 8.5f, out y) == 0, "Clear while playing removes tile bodies");
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d9a-tilemap-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		sFolder = folder;
		let project = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(folder);
		Format();
		SpriteAssets.Invalidate();
		Check(WriteInputs() && WriteLevel(), "write the sheet, tile set and level");
		Drawing();
		Collision();
		Assets.ProjectPath.Set(project);
		SpriteAssets.Invalidate();
		for (let entry in Directory.EnumerateFiles(folder)) File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		Directory.Delete(folder).IgnoreError();
		Console.WriteLine(scope $"D9a tilemap {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
