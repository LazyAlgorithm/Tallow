using System;
using System.Collections;

namespace Tallow;

/// D9a: draws and collides the tiles of a `.ttilemap` (`TileGrid`) in the object's local XY plane, in 16 x 16 cell
/// chunks. Cell (x, y) covers [x, x+1] x [y, y+1] cell sizes from the object's position; coordinates may be negative.
///
/// Each object works on its own copy of the file: SetTile and ClearTile change only that copy and only rebuild the
/// edited chunks, and Stop drops the changes. Tiles are drawn unlit, sorted with sprites by layer and order. Tile
/// collision becomes static 2D bodies that report this GameObject in contacts and queries. See
/// docs/2d-suite/evidence/d9/tilemap-runtime.md.
[Component, HandleData]
struct TilemapData
{
	[HideInInspector]
	public int32 schemaVersion = 1;
	/// The .ttilemap file, relative to the project. Empty starts with one empty layer for SetTile.
	public SharedString map = default;
	/// A cooked .tatlas to draw from; tiles it does not hold draw from their sheet pictures. Tightly packed sheet
	/// regions can bleed at tile edges under linear filtering or multisampling; an atlas with extrusion does not.
	public SharedString atlas = default;
	/// Multiplies every tile (and each layer's own colour).
	public Color color = .White;
	/// Added to each layer's sorting layer.
	public int32 sortingLayer = 0;
	/// Added to each layer's order within its sorting layer.
	public int32 sortingOrder = 0;
	/// Whether the tiles' collision shapes exist in the 2D physics world.
	public bool collision = true;
	/// The pictures' sampling, or the .import options' own.
	public SpriteFilter textureFilter = .Inherit;
}

[Component, HandleFields]
struct Tilemap : ComponentHandle<TilemapData>
{
	/// This object's working copy and chunk caches.
	public TilemapInstance Instance
	{
		get
		{
			CheckValid();
			return Scene.Tilemaps.Get(GameObject);
		}
	}

	/// The tile ID in a cell (0: empty); `tileSet`, when given, receives its tile set path.
	public uint32 GetTile(int32 layer, int32 x, int32 y, String tileSet = null)
	{
		let grid = Instance.grid;
		let tile = grid.TileOf(grid.Get(layer, x, y));
		tileSet?.Set(tile != null ? (StringView)tile.set : "");
		return tile != null ? tile.id : 0;
	}

	/// Puts a tile of a tile set (path relative to the project) in a cell. False when the layer, cell or tile does not
	/// exist. Collision follows on the next physics update. In a network session the server changes it for everyone; a
	/// client asks the server, so there the tile changes a moment later.
	public bool SetTile(int32 layer, int32 x, int32 y, StringView tileSet, uint32 id)
	{
		if (NetworkSync.RouteTile(GameObject, layer, x, y, tileSet, id))
			return true;
		let instance = Instance;
		let old = instance.grid.Get(layer, x, y);
		if (!instance.SetTile(layer, x, y, tileSet, id))
			return false;
		if (instance.grid.Get(layer, x, y) != old)
			NetworkSync.TileChanged(GameObject, layer, x, y, tileSet, id);
		return true;
	}

	/// Empties a cell. True when it held a tile.
	public bool ClearTile(int32 layer, int32 x, int32 y)
	{
		if (NetworkSync.RouteTile(GameObject, layer, x, y, "", 0))
			return GetTile(layer, x, y) != 0;
		if (!Instance.SetCell(layer, x, y, 0))
			return false;
		NetworkSync.TileChanged(GameObject, layer, x, y, "", 0);
		return true;
	}

	/// The cell holding a world position (projected on the tilemap's local XY).
	public void WorldToCell(Vector3 world, out int32 x, out int32 y)
	{
		let size = Instance.grid.cellSize;
		let local = Transform.InverseTransformPoint(world);
		x = (int32)Math.Floor(local.x / size.x);
		y = (int32)Math.Floor(local.y / size.y);
	}

	/// The world position of a cell's centre.
	public Vector3 CellToWorld(int32 x, int32 y)
	{
		let size = Instance.grid.cellSize;
		return Transform.TransformPoint(.((x + 0.5f) * size.x, (y + 0.5f) * size.y, 0));
	}
}

/// D9b: picking and framing tilemaps in the editor's Scene view.
static class TilemapPicking
{
	/// Distance along a ray to a cell that a visible layer fills, on the object's local XY plane; -1 on a miss.
	public static float Pick(GameObject gameObject, Ray ray)
	{
		if (gameObject == null || gameObject.IsDestroyed)
			return -1;
		let tilemap = Tallow.GameObject.ComponentOn<Tilemap>(gameObject);
		if (!tilemap)
			return -1;
		let grid = tilemap.Instance.grid;
		let toLocal = gameObject.Transform.WorldToLocal;
		let localOrigin = toLocal.TransformPoint(ray.origin);
		let localEnd = toLocal.TransformPoint(ray.origin + ray.direction);
		let localRay = Ray(localOrigin, (localEnd - localOrigin).Normalized);
		if (Math.Abs(localRay.direction.z) < 1.0e-9f)
			return -1;
		let t = -localRay.origin.z / localRay.direction.z;
		if (t < 0)
			return -1;
		let point = localRay.GetPoint(t);
		let column = Math.Floor(point.x / grid.cellSize.x), row = Math.Floor(point.y / grid.cellSize.y);
		if (!(Math.Abs(column) <= TileGrid.MaxCoordinate && Math.Abs(row) <= TileGrid.MaxCoordinate))
			return -1;
		for (int layer < grid.layers.Count)
			if (grid.layers[layer].visible && grid.Get(layer, (int32)column, (int32)row) != 0)
				return (gameObject.Transform.LocalToWorld.TransformPoint(point) - ray.origin).Length;
		return -1;
	}

	/// The world box round the cells of every layer; empty without cells. Tiles drawn larger than their cell may reach
	/// outside it.
	public static Bounds WorldBounds(GameObject gameObject)
	{
		var bounds = Bounds.Empty;
		if (gameObject == null || gameObject.IsDestroyed)
			return bounds;
		let tilemap = Tallow.GameObject.ComponentOn<Tilemap>(gameObject);
		if (!tilemap)
			return bounds;
		let grid = tilemap.Instance.grid;
		let size = grid.cellSize;
		let m = gameObject.Transform.LocalToWorld;
		for (let layer in grid.layers)
			if (layer.Bounds(let x0, let y0, let x1, let y1))
				for (int corner < 4)
					bounds.Encapsulate(m.TransformPoint(Vector3(((corner & 1) != 0 ? x1 + 1 : x0) * size.x,
						((corner & 2) != 0 ? y1 + 1 : y0) * size.y, 0)));
		return bounds;
	}
}

/// Consecutive pieces of a chunk drawn from one picture.
struct TilemapRun
{
	/// The picture, as Assets names it; null for an atlas page (`texture`).
	public String picture;
	public Bgfx.bgfx.TextureHandle texture;
	public int32 start, count;
}

/// A maximal horizontal run of cells with the same collision over the same height band.
struct TileSpan
{
	public TileMaterial material;
	public int32 y, x0, x1;
	/// The band within the cell, 0 (bottom) to 1 (top).
	public float low, high;
}

struct TileMaterial : IHashable
{
	public bool isTrigger;
	public uint32 membership, mask;
	public float friction, bounciness;

	public int GetHashCode() => (int)((membership * 31 + mask) * 31 + (isTrigger ? 1U : 0U)) * 31 +
		friction.GetHashCode() * 17 + bounciness.GetHashCode();

	public static int Compare(Self a, Self b)
	{
		if (a.isTrigger != b.isTrigger) return a.isTrigger ? 1 : -1;
		if (a.membership != b.membership) return a.membership <=> b.membership;
		if (a.mask != b.mask) return a.mask <=> b.mask;
		if (a.friction != b.friction) return a.friction <=> b.friction;
		return a.bounciness <=> b.bounciness;
	}
}

/// One collision body's identity, by value: an unchanged one keeps its body across edits.
struct TileColliderKey : IHashable
{
	public TileMaterial material;
	/// Cells covered; x1 and y1 are one past the last.
	public int32 x0, y0, x1, y1;
	/// A box's bottom within its bottom row and top within its top row, 0 to 1.
	public float low, high;
	/// 0 for a box; else identifies a tile's polygon or chain.
	public uint64 shape;

	/// The same number for the same collider on every machine (NetworkManager.SharedName).
	public uint64 Place
	{
		get
		{
			uint64 hash = 14695981039346656037UL;
			void Add(int value) { hash = (hash ^ (uint64)value) * 1099511628211UL; }
			Add(x0); Add(y0); Add(x1); Add(y1);
			Add((int)shape);
			Add(low.GetHashCode()); Add(high.GetHashCode());
			Add(material.GetHashCode());
			return hash;
		}
	}

	public int GetHashCode() => (((material.GetHashCode() * 31 + x0) * 31 + y0) * 31 + x1) * 31 + y1 + (int)shape +
		low.GetHashCode() * 7 + high.GetHashCode() * 13;
}

/// A polygon or chain of one cell, which is not merged with its neighbours.
class TileCellShape
{
	public TileColliderKey key;
	public PhysicsShape2D shape;
	/// Metres about the cell centre.
	public List<Vector2> points = new .() ~ delete _;
}

/// What one chunk of one layer draws and collides as, rebuilt only after its cells change.
class TilemapChunk
{
	public bool drawDirty = true, collisionDirty = true;
	public List<SpritePiece> pieces = new .() ~ delete _;
	public List<TilemapRun> runs = new .() ~ delete _;
	/// Local XY bounds of the pieces.
	public Vector2 min, max;
	public List<TileSpan> spans = new .() ~ delete _;
	public List<TileCellShape> shapes = new .() ~ DeleteContainerAndItems!(_);
	List<String> mPictures = new .() ~ DeleteContainerAndItems!(_);

	public String Picture(StringView path)
	{
		for (let picture in mPictures)
			if (picture == path)
				return picture;
		return mPictures.Add(.. new String(path));
	}

	public void ClearDraw()
	{
		pieces.Clear();
		runs.Clear();
		ClearAndDeleteItems!(mPictures);
	}
}

/// One Tilemap component's working copy, chunk caches and collision bodies.
class TilemapInstance
{
	struct Resolved
	{
		/// Borrowed from the tile set cache; null when the reference does not resolve.
		public Tile tile;
		public SpriteSource source;
	}

	public Entity entity;
	public TileGrid grid = new .() ~ delete _;
	/// Per layer, by chunk key. A chunk emptied by edits stays, drawing and colliding as nothing.
	public List<Dictionary<int64, TilemapChunk>> layers = new .() ~ { ClearLayers(); delete _; };
	/// The collision bodies in the scene's 2D world.
	public Dictionary<TileColliderKey, uint32> bodies = new .() ~ delete _;
	/// Chunk caches rebuilt, and bodies made and destroyed, since the instance was made.
	public int DrawBuilds { get; private set; }
	public int CollisionBuilds { get; private set; }
	public int BodiesCreated;
	public int BodiesDestroyed;
	/// Cells have been edited since the file was loaded.
	public bool Edited { get; private set; }
	/// The bodies no longer match the cells.
	public bool CollisionChanged = true;
	/// The object's matrix the bodies were made with.
	public Matrix4 bodyMatrix;

	String mPath = new .() ~ delete _;
	String mAtlas = new .() ~ delete _;
	Dictionary<uint16, Resolved> mResolved = new .() ~ delete _;
	int mRevision = -1;

	void ClearLayers()
	{
		for (let layer in layers)
			DeleteDictionaryAndValues!(layer);
		layers.Clear();
	}

	/// Follows the component's file and atlas and the asset caches. Edited cells outlive a change to cached assets, not
	/// a change of file.
	public void Refresh(StringView path, StringView atlas)
	{
		let pathChanged = mRevision < 0 || mPath != path;
		let stale = mRevision != SpriteAssets.Revision;
		if (pathChanged || (stale && !Edited))
		{
			mPath.Set(path);
			Load();
		}
		else if (stale)
			Reset();
		if (mAtlas != atlas)
		{
			mAtlas.Set(atlas);
			for (let layer in layers)
				for (let chunk in layer.Values)
					chunk.drawDirty = true;
		}
		mRevision = SpriteAssets.Revision;
	}

	void Load()
	{
		delete grid;
		grid = new TileGrid();
		Edited = false;
		if (mPath.IsEmpty)
			grid.AddLayer("Default");
		else
		{
			let error = scope String();
			if (!grid.Load(Assets.ResolvePath(mPath, .. scope .()), error))
				SpriteAssets.Warn(scope $"{mPath}: {error}");
		}
		Reset();
	}

	void Reset()
	{
		ClearLayers();
		mResolved.Clear();
		for (let layer in grid.layers)
		{
			let chunks = new Dictionary<int64, TilemapChunk>();
			for (let key in layer.chunks.Keys)
				chunks[key] = new TilemapChunk();
			layers.Add(chunks);
		}
		CollisionChanged = true;
	}

	public bool SetTile(int32 layer, int32 x, int32 y, StringView tileSet, uint32 id)
	{
		TileAssets.Resolve(tileSet, id, default, let tile, ?);
		if (tile == null || layer < 0 || layer >= grid.layers.Count)
			return false;
		// A removed tile that redirects is stored as what it resolved to.
		let reference = grid.Ref(tileSet, tile.id, tile.name);
		if (reference == 0)
			return false;
		if (grid.Get(layer, x, y) == reference)
			return true;
		return SetCell(layer, x, y, reference);
	}

	/// Sets a cell to a palette reference (0: empty) and marks its chunk. True when it changed.
	public bool SetCell(int32 layer, int32 x, int32 y, uint16 reference)
	{
		if (!grid.Set(layer, x, y, reference))
			return false;
		Edited = true;
		let key = TileGrid.ChunkKey(x >> TileGrid.ChunkShift, y >> TileGrid.ChunkShift);
		if (!layers[layer].TryGetValue(key, var chunk))
		{
			chunk = new TilemapChunk();
			layers[layer][key] = chunk;
		}
		chunk.drawDirty = true;
		chunk.collisionDirty = true;
		CollisionChanged = true;
		return true;
	}

	Resolved Resolve(uint16 reference)
	{
		if (mResolved.TryGetValue(reference, let cached))
			return cached;
		Resolved result = default;
		if (let entry = grid.TileOf(reference))
			TileAssets.Resolve(entry.set, entry.id, entry.name, out result.tile, out result.source);
		mResolved[reference] = result;
		return result;
	}

	/// Rebuilds the draw data of every edited chunk.
	public void RebuildDraw()
	{
		for (int layer < layers.Count)
			for (let (key, chunk) in layers[layer])
				if (chunk.drawDirty)
					BuildDraw(layer, key, chunk);
	}

	void BuildDraw(int layer, int64 key, TilemapChunk chunk)
	{
		chunk.drawDirty = false;
		DrawBuilds++;
		chunk.ClearDraw();
		chunk.min = .(float.MaxValue, float.MaxValue);
		chunk.max = .(float.MinValue, float.MinValue);
		if (!grid.layers[layer].chunks.TryGetValue(key, let cells))
			return;
		TileGrid.ChunkCoord(key, let chunkX, let chunkY);
		let cell = grid.cellSize;
		// Top row first, so a tall tile overlaps the one above it.
		for (int32 row = TileGrid.ChunkSize - 1; row >= 0; row--)
			for (int32 column < TileGrid.ChunkSize)
			{
				let reference = cells.cells[row * TileGrid.ChunkSize + column];
				if (reference == 0)
					continue;
				let resolved = Resolve(reference);
				if (resolved.tile == null || !resolved.source.valid)
					continue;
				var source = resolved.source;
				TileAssets.Quad(cell, resolved.tile.draw, source, let min, let size);
				if (size.x <= 0 || size.y <= 0)
					continue;
				let sheet = TileSet.SheetPath(grid.TileOf(reference).set, resolved.tile.sheet, .. scope .());
				Bgfx.bgfx.TextureHandle texture = default;
				Vector2 pageSize = .Zero;
				SpriteAtlasEntry entry = null;
				if (!mAtlas.IsEmpty)
					entry = SpriteAssets.AtlasEntry(mAtlas, sheet, source.id, out texture, out pageSize);
				String picture = null;
				if (entry == null)
					picture = chunk.Picture(SpriteAssets.PicturePath(sheet, .. scope .()));
				// The quad's low corner as a pivot, which is what SpritePieces places a region by.
				source.pivot = .(-min.x / size.x, -min.y / size.y);
				let start = (int32)chunk.pieces.Count;
				SpritePieces.Build(.(), source, size, entry, pageSize, chunk.pieces);
				let centre = Vector2((chunkX * TileGrid.ChunkSize + column + 0.5f) * cell.x, (chunkY * TileGrid.ChunkSize + row + 0.5f) * cell.y);
				for (int32 i = start; i < chunk.pieces.Count; i++)
				{
					var piece = ref chunk.pieces[i];
					for (int corner < 4)
					{
						piece.position[corner] = piece.position[corner] + centre;
						let p = piece.position[corner];
						chunk.min = .(Math.Min(chunk.min.x, p.x), Math.Min(chunk.min.y, p.y));
						chunk.max = .(Math.Max(chunk.max.x, p.x), Math.Max(chunk.max.y, p.y));
					}
				}
				let count = (int32)chunk.pieces.Count - start;
				if (count == 0)
					continue;
				if (!chunk.runs.IsEmpty)
				{
					var last = ref chunk.runs.Back;
					if (last.picture == (Object)picture && (picture != null || last.texture.idx == texture.idx))
					{
						last.count += count;
						continue;
					}
				}
				chunk.runs.Add(.() { picture = picture, texture = texture, start = start, count = count });
			}
	}

	/// Rebuilds the collision of every edited chunk.
	void RebuildCollision()
	{
		for (int layer < layers.Count)
			for (let (key, chunk) in layers[layer])
				if (chunk.collisionDirty)
					BuildCollision(layer, key, chunk);
	}

	void BuildCollision(int layer, int64 key, TilemapChunk chunk)
	{
		chunk.collisionDirty = false;
		CollisionBuilds++;
		chunk.spans.Clear();
		ClearAndDeleteItems!(chunk.shapes);
		if (!grid.layers[layer].collision)
			return;
		if (!grid.layers[layer].chunks.TryGetValue(key, let cells))
			return;
		TileGrid.ChunkCoord(key, let chunkX, let chunkY);
		for (int32 row < TileGrid.ChunkSize)
			for (int32 column < TileGrid.ChunkSize)
			{
				let reference = cells.cells[row * TileGrid.ChunkSize + column];
				if (reference == 0)
					continue;
				let tile = Resolve(reference).tile;
				if (tile == null || tile.collision.mode == .None)
					continue;
				let c = tile.collision;
				TileMaterial material = .() { isTrigger = c.isTrigger, membership = c.membership, mask = c.mask, friction = c.friction,
					bounciness = c.bounciness };
				let x = chunkX * TileGrid.ChunkSize + column, y = chunkY * TileGrid.ChunkSize + row;
				if (c.mode == .Full)
				{
					AddSpan(chunk, .() { material = material, y = y, x0 = x, x1 = x + 1, low = 0, high = 1 });
					continue;
				}
				for (let shape in c.shapes)
				{
					if (FullWidthBox(shape, let low, let high))
					{
						AddSpan(chunk, .() { material = material, y = y, x0 = x, x1 = x + 1, low = low, high = high });
						continue;
					}
					if (!shape.Points(grid.cellSize, let points))
						continue;
					let result = new TileCellShape();
					result.shape = shape.shape;
					uint64 hash = 14695981039346656037UL ^ (uint64)shape.shape.Underlying;
					for (int i < points.count)
					{
						let p = points.points[i];
						result.points.Add(p);
						var px = p.x, py = p.y;
						hash = (hash ^ *(uint32*)&px) &* 1099511628211UL;
						hash = (hash ^ *(uint32*)&py) &* 1099511628211UL;
					}
					result.key = .() { material = material, x0 = x, y0 = y, x1 = x + 1, y1 = y + 1, shape = hash | 1 };
					chunk.shapes.Add(result);
				}
			}
	}

	/// Joins a span to the one on its left in the same row.
	static void AddSpan(TilemapChunk chunk, TileSpan span)
	{
		if (!chunk.spans.IsEmpty)
		{
			var last = ref chunk.spans.Back;
			if (last.y == span.y && last.x1 == span.x0 && last.low == span.low && last.high == span.high && last.material == span.material)
			{
				last.x1 = span.x1;
				return;
			}
		}
		chunk.spans.Add(span);
	}

	/// Whether a polygon is an axis-aligned box across the whole cell (a slab or half-height platform), which merges
	/// with its neighbours as a full tile does.
	static bool FullWidthBox(TileShape shape, out float low, out float high)
	{
		low = 1; high = 0;
		if (shape.shape != .Polygon || shape.points.Count != 4)
			return false;
		for (let p in shape.points)
		{
			low = Math.Min(low, p.y);
			high = Math.Max(high, p.y);
		}
		int corners = 0;
		for (let p in shape.points)
		{
			if ((p.x != 0 && p.x != 1) || (p.y != low && p.y != high))
				return false;
			corners |= 1 << ((p.x == 1 ? 1 : 0) + (p.y == high ? 2 : 0));
		}
		return high > low && corners == 15;
	}

	/// The colliders the cells call for, in a stable order: spans stitched across chunk edges (and layers), equal
	/// full-height ones stacked into rectangles, then the unmerged cell shapes. Every horizontal surface of full tiles
	/// is therefore one box edge, with no seam at a chunk boundary.
	public void Compose(List<TileColliderKey> keys, Dictionary<TileColliderKey, TileCellShape> shapes)
	{
		RebuildCollision();
		keys.Clear();
		shapes.Clear();
		let spans = scope List<TileSpan>();
		for (let layer in layers)
			for (let chunk in layer.Values)
			{
				spans.AddRange(chunk.spans);
				for (let shape in chunk.shapes)
					if (shapes.TryAdd(shape.key, shape))
						keys.Add(shape.key);
			}
		spans.Sort(scope (a, b) =>
			{
				var order = TileMaterial.Compare(a.material, b.material);
				if (order == 0) order = a.low <=> b.low;
				if (order == 0) order = a.high <=> b.high;
				if (order == 0) order = a.y <=> b.y;
				return order != 0 ? order : a.x0 <=> b.x0;
			});
		int count = 0;
		for (let span in spans)
		{
			if (count > 0)
			{
				var last = ref spans[count - 1];
				if (last.y == span.y && span.x0 <= last.x1 && last.low == span.low && last.high == span.high && last.material == span.material)
				{
					last.x1 = Math.Max(last.x1, span.x1);
					continue;
				}
			}
			spans[count++] = span;
		}
		spans.Count = count;
		// Same width and material next to each other in y.
		spans.Sort(scope (a, b) =>
			{
				var order = TileMaterial.Compare(a.material, b.material);
				if (order == 0) order = a.x0 <=> b.x0;
				if (order == 0) order = a.x1 <=> b.x1;
				if (order == 0) order = a.y <=> b.y;
				return order != 0 ? order : a.low <=> b.low;
			});
		TileColliderKey rect = default;
		bool open = false;
		for (let span in spans)
		{
			if (open && rect.high == 1 && span.low == 0 && span.y == rect.y1 && span.x0 == rect.x0 && span.x1 == rect.x1 &&
				span.material == rect.material)
			{
				rect.y1++;
				rect.high = span.high;
				continue;
			}
			if (open)
				keys.Add(rect);
			rect = .() { material = span.material, x0 = span.x0, y0 = span.y, x1 = span.x1, y1 = span.y + 1, low = span.low, high = span.high };
			open = true;
		}
		if (open)
			keys.Add(rect);
		keys.Sort(scope (a, b) =>
			{
				var order = a.y0 <=> b.y0;
				if (order == 0) order = a.x0 <=> b.x0;
				if (order == 0) order = a.low <=> b.low;
				if (order == 0) order = a.shape <=> b.shape;
				if (order == 0) order = a.x1 <=> b.x1;
				return order != 0 ? order : TileMaterial.Compare(a.material, b.material);
			});
	}
}

/// A scene's tilemap instances and their static collision bodies.
class TilemapSystem
{
	Scene mScene;
	Dictionary<uint64, TilemapInstance> mInstances = new .() ~ DeleteDictionaryAndValues!(_);
	/// The 2D world generation the bodies belong to.
	uint64 mWorld;

	public this(Scene scene) { mScene = scene; }

	/// The instance of an object's Tilemap, made on first use and brought up to date; null without the component.
	public TilemapInstance Get(GameObject gameObject)
	{
		let tilemap = Tallow.GameObject.ComponentOn<Tilemap>(gameObject);
		if (!tilemap)
			return null;
		let entity = gameObject.Entity;
		if (!mInstances.TryGetValue(entity.id, var instance))
		{
			instance = new TilemapInstance();
			instance.entity = entity;
			mInstances[entity.id] = instance;
		}
		let data = tilemap.Data;
		instance.Refresh(data.map, data.atlas);
		return instance;
	}

	/// Drops every instance (with its edits) and its bodies.
	public void Clear()
	{
		for (let instance in mInstances.Values)
		{
			DestroyBodies(instance);
			delete instance;
		}
		mInstances.Clear();
	}

	void DestroyBody(TilemapInstance instance, uint32 body)
	{
		mScene.Bodies2D.UnbindAuxiliary(body);
		mScene.Physics2D?.DestroyBody(body);
		instance.BodiesDestroyed++;
	}

	void DestroyBodies(TilemapInstance instance)
	{
		// Bodies of an earlier world went with it.
		if (mWorld == mScene.Bodies2D.WorldGeneration)
		{
			let ids = scope List<uint32>();
			for (let body in instance.bodies.Values)
				ids.Add(body);
			ids.Sort();
			for (let body in ids)
				DestroyBody(instance, body);
		}
		instance.bodies.Clear();
		instance.CollisionChanged = true;
	}

	/// Makes the 2D bodies match the active tilemaps: only colliders that changed are destroyed or made. Called before
	/// each planar step.
	public void SynchronizePhysics()
	{
		if (mScene.Physics2D == null || mScene.World.IsDeferred)
			return;
		if (mWorld != mScene.Bodies2D.WorldGeneration)
		{
			for (let instance in mInstances.Values)
			{
				instance.bodies.Clear();
				instance.CollisionChanged = true;
			}
			mWorld = mScene.Bodies2D.WorldGeneration;
		}
		let tilemaps = mScene.Components<Tilemap>(.. scope .());
		if (tilemaps.IsEmpty && mInstances.IsEmpty)
			return;
		// The scene's query has no order; bodies are made in object order.
		tilemaps.Sort(scope (a, b) => a.GameObject.Id <=> b.GameObject.Id);
		let live = scope HashSet<uint64>();
		for (let tilemap in tilemaps)
		{
			let gameObject = tilemap.GameObject;
			if (gameObject == null || gameObject.IsDestroyed || !gameObject.ActiveInHierarchy || !tilemap.Data.collision)
				continue;
			let instance = Get(gameObject);
			live.Add(instance.entity.id);
			Synchronize(gameObject, instance);
		}
		let gone = scope List<uint64>();
		for (let (id, instance) in mInstances)
		{
			if (live.Contains(id))
				continue;
			DestroyBodies(instance);
			let link = mScene.World.IsAlive(instance.entity) ? mScene.World.Get<ObjectLink>(instance.entity) : null;
			// A switched-off or inactive tilemap keeps its edits; a removed one is forgotten.
			if (link == null || link.gameObject == null || link.gameObject.IsDestroyed || !link.gameObject.HasComponent<TilemapData>())
				gone.Add(id);
		}
		for (let id in gone)
		{
			delete mInstances[id];
			mInstances.Remove(id);
		}
	}

	void Synchronize(GameObject gameObject, TilemapInstance instance)
	{
		var matrix = gameObject.Transform.LocalToWorld;
		if (!instance.bodies.IsEmpty)
		{
			for (int i < 16)
				if (matrix.m[i] != instance.bodyMatrix.m[i])
				{
					DestroyBodies(instance);
					break;
				}
		}
		else if (!instance.CollisionChanged)
		{
			// Nothing could be made last time; a moved object may be able to.
			for (int i < 16)
				if (matrix.m[i] != instance.bodyMatrix.m[i])
					instance.CollisionChanged = true;
		}
		if (!instance.CollisionChanged)
			return;
		instance.CollisionChanged = false;
		instance.bodyMatrix = matrix;
		let keys = scope List<TileColliderKey>();
		let shapes = scope Dictionary<TileColliderKey, TileCellShape>();
		instance.Compose(keys, shapes);
		let wanted = scope HashSet<TileColliderKey>();
		for (let key in keys)
			wanted.Add(key);
		let stale = scope List<(TileColliderKey key, uint32 body)>();
		for (let (key, body) in instance.bodies)
			if (!wanted.Contains(key))
				stale.Add((key, body));
		stale.Sort(scope (a, b) => a.body <=> b.body);
		for (let entry in stale)
		{
			DestroyBody(instance, entry.body);
			instance.bodies.Remove(entry.key);
		}
		for (let key in keys)
		{
			if (instance.bodies.ContainsKey(key))
				continue;
			TileCellShape shape = null;
			if (key.shape != 0)
				shape = shapes[key];
			let body = CreateBody(gameObject, instance.grid.cellSize, key, shape);
			if (body != 0)
			{
				instance.bodies[key] = body;
				instance.BodiesCreated++;
			}
		}
	}

	uint32 CreateBody(GameObject gameObject, Vector2 cell, TileColliderKey key, TileCellShape shape)
	{
		Rigidbody2DData body = .();
		body.bodyType = .Static;
		Collider2DData collider = .();
		defer delete collider.points;
		if (shape == null)
		{
			let bottom = (key.y0 + key.low) * cell.y, top = (key.y1 - 1 + key.high) * cell.y;
			collider.center = .((key.x0 + key.x1) * 0.5f * cell.x, (bottom + top) * 0.5f);
			collider.halfExtents = .((key.x1 - key.x0) * 0.5f * cell.x, (top - bottom) * 0.5f);
		}
		else
		{
			collider.shape = shape.shape;
			collider.center = .((key.x0 + 0.5f) * cell.x, (key.y0 + 0.5f) * cell.y);
			collider.points.AddRange(shape.points);
		}
		collider.isTrigger = key.material.isTrigger;
		collider.membership = key.material.membership;
		collider.mask = key.material.mask;
		collider.friction = key.material.friction;
		collider.bounciness = key.material.bounciness;
		let error = PhysicsBodyPreparation2D.Prepare(gameObject.Transform, body, collider, let prepared);
		if (error != .None)
		{
			SpriteAssets.Warn(scope $"Tilemap '{gameObject.Name}' has no 2D collision at cell {key.x0}, {key.y0}: {error}.");
			return 0;
		}
		let world = mScene.Physics2D;
		let created = PhysicsAuthoring2D.IsPointShape(prepared.body.shape) ?
			world.CreateConfiguredPolygonBody(prepared.body, prepared.center, prepared.settings, prepared.localAngle) :
			world.CreateConfiguredBody(prepared.body, prepared.center, prepared.settings, prepared.localAngle);
		if (created != 0 && world.SetFrictionCombine(created, prepared.frictionCombine) &&
			world.SetRestitutionCombine(created, prepared.restitutionCombine) && mScene.Bodies2D.BindAuxiliary(gameObject, created, key.Place))
			return created;
		if (created != 0)
			world.DestroyBody(created);
		SpriteAssets.Warn(scope $"Tilemap '{gameObject.Name}': the 2D physics world refused a collider at cell {key.x0}, {key.y0}.");
		return 0;
	}
}
