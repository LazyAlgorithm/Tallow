using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.4: a tile set asset (`.ttileset`): tiles with stable IDs that draw sprite sheet regions and carry collision
/// metadata. The tilemap (D9a) stores tile IDs only. See docs/2d-suite/evidence/d9/tile-set.md.
///
/// Tile IDs are per tile set, start at 1 and are never reused; 0 means an empty cell. A removed tile is kept as a
/// retired record, so a saved reference to it can say what is missing and be redirected (`Remap`).
enum TileDrawMode : uint8
{
	/// The region fills the cell exactly; its pivot and pixels per unit are not used.
	Cell,
	/// The region keeps its natural size (pixels per unit), with its pivot at the cell's centre.
	Sprite
}

enum TileCollisionMode : uint8
{
	None,
	/// The whole cell.
	Full,
	/// The tile's own polygons and edge chains.
	Shapes
}

/// One collision outline in cell coordinates: (0, 0) the cell's bottom-left corner, (1, 1) its top-right.
class TileShape
{
	/// Polygon (convex: every point is a hull corner) or EdgeChain (an open strip).
	public PhysicsShape2D shape = .Polygon;
	public List<Vector2> points = new .() ~ delete _;

	public this() { }
	public this(PhysicsShape2D shape, params Span<Vector2> points)
	{
		this.shape = shape;
		this.points.AddRange(points);
	}

	/// The points in metres from the cell's centre, as `Collider2DData.points` takes them. False when there are more
	/// than the provider's capacity.
	public bool Points(Vector2 cellSize, out PhysicsPoints2D result)
	{
		result = default;
		if (points.Count > PhysicsPoints2D.Capacity) return false;
		result.count = (int32)points.Count;
		for (int i < points.Count)
			result.points[i] = .((points[i].x - 0.5f) * cellSize.x, (points[i].y - 0.5f) * cellSize.y);
		return true;
	}
}

class TileCollision
{
	public const int MaxShapes = 16;

	public TileCollisionMode mode = .None;
	/// In `Shapes` mode only; empty otherwise.
	public List<TileShape> shapes = new .() ~ DeleteContainerAndItems!(_);
	/// As on Collider2D.
	public bool isTrigger;
	public uint32 membership = 1, mask = uint32.MaxValue;
	public float friction = 0.5f, bounciness;

	public void CopyFrom(TileCollision other)
	{
		if (other == this) return;
		mode = other.mode; isTrigger = other.isTrigger; membership = other.membership; mask = other.mask;
		friction = other.friction; bounciness = other.bounciness;
		ClearAndDeleteItems!(shapes);
		for (let shape in other.shapes)
		{
			let copy = new TileShape();
			copy.shape = shape.shape;
			copy.points.AddRange(shape.points);
			shapes.Add(copy);
		}
	}

	static bool ValidShape(TileShape shape, String error)
	{
		if (shape.shape != .Polygon && shape.shape != .EdgeChain)
		{
			error.Append("A tile shape is a polygon or an edge chain.");
			return false;
		}
		for (let point in shape.points)
			if (!(point.x >= 0 && point.x <= 1 && point.y >= 0 && point.y <= 1))
			{
				error.Append("Tile shape points must stay inside the cell (0..1).");
				return false;
			}
		PhysicsPoints2D points;
		if (!shape.Points(.(1, 1), out points) || !PhysicsAuthoring2D.ValidPoints(shape.shape, points))
		{
			error.AppendF("A {} needs {}..{} points {}.", shape.shape == .Polygon ? "polygon" : "chain", shape.shape == .Polygon ? 3 : 2,
				PhysicsPoints2D.Capacity, shape.shape == .Polygon ? "that are not all on one line" : "without repeated neighbours");
			return false;
		}
		if (shape.shape == .Polygon)
		{
			// The provider builds the hull: refuse points it would silently drop.
			let hull = scope List<Vector2>();
			PhysicsAuthoring2D.Hull(points, hull);
			if (hull.Count != points.count)
			{
				error.Append("A tile polygon must be convex, with every point a corner; split it into several polygons.");
				return false;
			}
		}
		return true;
	}

	public bool Validate(String error)
	{
		if (mode == .Shapes ? shapes.IsEmpty || shapes.Count > MaxShapes : !shapes.IsEmpty)
		{
			error.AppendF("Shape collision takes 1..{} shapes; other modes take none.", MaxShapes);
			return false;
		}
		if (!friction.IsFinite || friction < 0 || !(bounciness >= 0 && bounciness <= 1))
		{
			error.Append("Friction must be 0 or more and bounciness 0..1.");
			return false;
		}
		for (let shape in shapes)
			if (!ValidShape(shape, error)) return false;
		return true;
	}
}

class Tile
{
	public uint32 id;
	public String name = new .() ~ delete _;
	/// A `.tsprites` path relative to the tile set's folder.
	public String sheet = new .() ~ delete _;
	/// The region's stable ID in that sheet, and the name it had at the last import.
	public uint32 regionId;
	public String regionName = new .() ~ delete _;
	/// The region's pixel hash at the last import (0: unknown).
	public uint64 hash;
	public TileDrawMode draw = .Cell;
	public TileCollision collision = new .() ~ delete _;
	/// Retired tiles only: the ID that replaces this one (0: none chosen).
	public uint32 redirect;
}

class TileResolution
{
	public SpriteRefStatus status;
	/// The tile to use; null when Removed or Unknown. Borrowed from the tile set.
	public Tile tile;
	/// When unresolved, a live tile that probably replaces it (by name); 0: none.
	public uint32 suggestion;
	/// Empty when Ok.
	public String message = new .() ~ delete _;
}

/// What an import or refresh found.
class TileImportReport
{
	public int added;
	/// Tiles whose region was renamed or redirected, now updated.
	public int renamed, remapped;
	/// Tiles whose region has different pixels than at the last import.
	public int changed;
	/// Tiles whose region (or whole sheet) is missing; left as they were.
	public int unresolved;
	public List<String> messages = new .() ~ DeleteContainerAndItems!(_);

	public void Clear()
	{
		added = renamed = remapped = changed = unresolved = 0;
		ClearAndDeleteItems!(messages);
	}
}

class TileSet
{
	public const int32 FormatMajor = 1;
	/// 1.1 adds auto-tiling terrains; a set without any is still written as 1.0.
	public const int32 FormatMinor = 1;
	public const int MaxTiles = 16384;
	/// Live and retired records together.
	public const int MaxRecords = 65536;
	public const float MaxCellSize = 10000;

	/// The size of one grid cell in metres.
	public Vector2 cellSize = .(1, 1);
	public uint32 nextId = 1;
	/// In ID order.
	public List<Tile> tiles = new .() ~ DeleteContainerAndItems!(_);
	/// In ID order.
	public List<Tile> retired = new .() ~ DeleteContainerAndItems!(_);
	/// Auto-tiling rules (D9b), in file order.
	public List<TileTerrain> terrains = new .() ~ DeleteContainerAndItems!(_);

	static Tile Search(List<Tile> list, uint32 id)
	{
		int low = 0, high = list.Count - 1;
		while (low <= high)
		{
			let middle = (low + high) / 2;
			if (list[middle].id == id) return list[middle];
			if (list[middle].id < id) low = middle + 1; else high = middle - 1;
		}
		return null;
	}

	static void InsertById(List<Tile> list, Tile tile)
	{
		int at = list.Count;
		while (at > 0 && list[at - 1].id > tile.id) at--;
		list.Insert(at, tile);
	}

	public Tile Find(uint32 id) => Search(tiles, id);
	public Tile FindRetired(uint32 id) => Search(retired, id);

	public Tile FindName(StringView name)
	{
		for (let tile in tiles)
			if (tile.name == name) return tile;
		return null;
	}

	static bool ValidCell(Vector2 size) => size.x > 0 && size.y > 0 && size.x <= MaxCellSize && size.y <= MaxCellSize;

	public bool SetCellSize(Vector2 size, String error)
	{
		if (!ValidCell(size)) { error.AppendF("The cell size must be positive and at most {} metres.", MaxCellSize); return false; }
		cellSize = size;
		return true;
	}

	bool CheckName(StringView name, Tile owner, String error)
	{
		if (!SpriteSheet.IsValidName(name)) { error.AppendF("'{}' is not a usable tile name.", name); return false; }
		let other = FindName(name);
		if (other != null && other != owner) { error.AppendF("Tile name '{}' is already used by tile {}.", name, other.id); return false; }
		return true;
	}

	static bool CheckSource(StringView sheet, SpriteRegion region, String error)
	{
		if (!SpriteSheet.IsValidSource(sheet)) { error.AppendF("'{}' is not a path inside the tile set's folder.", sheet); return false; }
		if (region == null || region.id == 0) { error.Append("A tile needs a sprite region."); return false; }
		return true;
	}

	Tile Require(uint32 id, String error)
	{
		let tile = Find(id);
		if (tile == null) error.AppendF("There is no tile {}.", id);
		return tile;
	}

	static void Point(Tile tile, SpriteRegion region)
	{
		tile.regionId = region.id;
		tile.regionName.Set(region.name);
		tile.hash = region.hash;
	}

	bool Full => tiles.Count >= MaxTiles || tiles.Count + retired.Count >= MaxRecords || nextId == uint32.MaxValue;

	Tile Create(StringView sheet, SpriteRegion region, StringView name)
	{
		let tile = new Tile();
		tile.id = nextId++;
		tile.name.Set(name);
		tile.sheet.Set(sheet);
		Point(tile, region);
		tiles.Add(tile);
		return tile;
	}

	/// Adds a tile drawing `region` of the sheet at `sheet` (relative to the tile set's folder) and returns its new ID.
	public Result<uint32> AddTile(StringView sheet, SpriteRegion region, StringView name, String error)
	{
		if (Full) { error.Append("The tile set is full."); return .Err; }
		if (!CheckSource(sheet, region, error) || !CheckName(name, null, error)) return .Err;
		return Create(sheet, region, name).id;
	}

	/// The ID stays; references that saved the old name resolve as Renamed.
	public bool Rename(uint32 id, StringView name, String error)
	{
		let tile = Require(id, error);
		if (tile == null || !CheckName(name, tile, error)) return false;
		tile.name.Set(name);
		return true;
	}

	/// Points a tile at another region; its ID, name and collision stay.
	public bool SetRegion(uint32 id, StringView sheet, SpriteRegion region, String error)
	{
		let tile = Require(id, error);
		if (tile == null || !CheckSource(sheet, region, error)) return false;
		tile.sheet.Set(sheet);
		Point(tile, region);
		return true;
	}

	public bool SetDrawMode(uint32 id, TileDrawMode draw, String error)
	{
		let tile = Require(id, error);
		if (tile == null) return false;
		tile.draw = draw;
		return true;
	}

	/// Replaces a tile's collision with a copy of `collision`; invalid collision changes nothing.
	public bool SetCollision(uint32 id, TileCollision collision, String error)
	{
		let tile = Require(id, error);
		if (tile == null || !collision.Validate(error)) return false;
		tile.collision.CopyFrom(collision);
		return true;
	}

	/// Retires a tile. Importing does not add its region again (`Restore` undoes this).
	public bool Remove(uint32 id, String error)
	{
		let tile = Require(id, error);
		if (tile == null) return false;
		tiles.Remove(tile);
		tile.redirect = 0;
		InsertById(retired, tile);
		return true;
	}

	/// Brings a removed tile back under its old ID.
	public bool Restore(uint32 id, String error)
	{
		let tile = FindRetired(id);
		if (tile == null) { error.AppendF("Tile {} is not a removed tile.", id); return false; }
		if (tiles.Count >= MaxTiles) { error.Append("The tile set is full."); return false; }
		if (!CheckName(tile.name, null, error)) return false;
		retired.Remove(tile);
		tile.redirect = 0;
		InsertById(tiles, tile);
		return true;
	}

	/// Resolves a removed tile's references to a live replacement. 0 clears the choice.
	public bool Remap(uint32 removedId, uint32 replacementId, String error)
	{
		let gone = FindRetired(removedId);
		if (gone == null) { error.AppendF("Tile {} is not a removed tile.", removedId); return false; }
		if (replacementId != 0 && Require(replacementId, error) == null) return false;
		gone.redirect = replacementId;
		return true;
	}

	/// The live tile an ID stands for, following redirects; null when there is none.
	public Tile Follow(uint32 id)
	{
		var current = id;
		for (int i <= retired.Count)
		{
			if (let tile = Find(current)) return tile;
			let gone = FindRetired(current);
			if (gone == null || gone.redirect == 0) return null;
			current = gone.redirect;
		}
		return null;
	}

	/// Resolves a saved reference: the tile ID, and the name it had when the reference was made (may be empty).
	public void Resolve(uint32 id, StringView savedName, TileResolution result)
	{
		result.status = .Ok;
		result.tile = Find(id);
		result.suggestion = 0;
		result.message.Clear();
		if (result.tile != null)
		{
			if (!savedName.IsEmpty && result.tile.name != savedName)
			{
				result.status = .Renamed;
				result.message.AppendF("Tile {} was renamed from '{}' to '{}'.", id, savedName, result.tile.name);
			}
			return;
		}
		let gone = FindRetired(id);
		if (gone != null)
			result.tile = Follow(id);
		if (result.tile != null)
		{
			result.status = .Remapped;
			result.message.AppendF("Tile {} '{}' was removed and now uses tile {} '{}'.", id, gone.name, result.tile.id, result.tile.name);
			return;
		}
		result.status = gone != null ? .Removed : .Unknown;
		var candidate = savedName.IsEmpty ? null : FindName(savedName);
		if (gone != null)
		{
			if (candidate == null) candidate = FindName(gone.name);
			result.message.AppendF("Tile {} '{}' was removed from the tile set.", id, gone.name);
		}
		else
			result.message.AppendF("The tile set has no tile {} '{}'.", id, savedName);
		if (candidate != null)
		{
			result.suggestion = candidate.id;
			result.message.AppendF(" Tile {} '{}' looks like its replacement.", candidate.id, candidate.name);
		}
		result.message.Append(gone != null ? " Remap it to a replacement or restore it." : " Choose another tile.");
	}

	/// How a tile's region reference stands against its loaded sheet. `region` is what it draws (null when Removed or
	/// Unknown); `changed` says its pixels differ from the last import.
	static SpriteRefStatus Check(Tile tile, SpriteSheet sheet, SpriteResolution resolution, out bool changed, String message)
	{
		sheet.Resolve(tile.regionId, tile.regionName, resolution);
		let region = resolution.region;
		// A redirected reference is a different picture by choice; only the same region can have been edited.
		changed = region != null && region.id == tile.regionId && tile.hash != 0 && region.hash != 0 && region.hash != tile.hash;
		if (!resolution.message.IsEmpty)
			message.AppendF("Tile {} '{}': {}", tile.id, tile.name, resolution.message);
		if (changed)
		{
			if (!message.IsEmpty) message.Append(' ');
			message.AppendF("Tile {} '{}': the pixels of region {} '{}' changed", tile.id, tile.name, region.id, region.name);
			message.Append(tile.collision.mode == .Shapes ? "; check its collision shapes." : ".");
		}
		if (region != null && !region.rect.Inside(sheet.width, sheet.height))
		{
			if (!message.IsEmpty) message.Append(' ');
			message.AppendF("Tile {} '{}': region {} is outside its picture.", tile.id, tile.name, region.id);
		}
		return resolution.status;
	}

	/// Brings the tiles that use the sheet at `sheetPath` up to date: renamed and redirected regions are taken over,
	/// changed pixels are reported once, and tiles with a missing region are reported and left as they are. Tile IDs,
	/// names and collision never change. Adds to `report`. A region with no pixel hash (re-cut by hand) keeps the
	/// tile's old hash, so the next import still reports the change.
	public void Refresh(StringView sheetPath, SpriteSheet sheet, TileImportReport report)
	{
		let resolution = scope SpriteResolution();
		for (let tile in tiles)
		{
			if (tile.sheet != sheetPath) continue;
			let message = scope String();
			let status = Check(tile, sheet, resolution, let changed, message);
			if (!message.IsEmpty) report.messages.Add(new String(message));
			if (changed) report.changed++;
			switch (status)
			{
			case .Renamed: report.renamed++;
			case .Remapped: report.remapped++;
			case .Removed, .Unknown: report.unresolved++;
			default:
			}
			if (let region = resolution.region)
			{
				let previous = region.id == tile.regionId ? tile.hash : 0;
				Point(tile, region);
				if (region.hash == 0)
					tile.hash = previous;
			}
		}
	}

	/// `Refresh`, then a new tile (named after the region) for every live region of the sheet that no tile, removed
	/// ones included, has used. Deterministic: new IDs follow region ID order. Too many tiles changes nothing.
	public bool Import(StringView sheetPath, SpriteSheet sheet, TileImportReport report, String error)
	{
		report.Clear();
		if (!SpriteSheet.IsValidSource(sheetPath)) { error.AppendF("'{}' is not a path inside the tile set's folder.", sheetPath); return false; }
		let used = scope HashSet<uint32>();
		for (let list in scope List<Tile>[](tiles, retired))
			for (let tile in list)
			{
				if (tile.sheet != sheetPath) continue;
				used.Add(tile.regionId);
				if (let region = sheet.Follow(tile.regionId))
					used.Add(region.id);
			}
		let fresh = scope List<SpriteRegion>();
		for (let region in sheet.regions)
			if (!used.Contains(region.id)) fresh.Add(region);
		if (tiles.Count + fresh.Count > MaxTiles || tiles.Count + retired.Count + fresh.Count > MaxRecords ||
			(uint64)nextId + (uint64)fresh.Count >= uint32.MaxValue)
		{
			error.AppendF("The {} new regions do not fit in the tile set.", fresh.Count);
			return false;
		}
		Refresh(sheetPath, sheet, report);
		let names = scope HashSet<StringView>();
		for (let tile in tiles)
			names.Add(tile.name);
		for (let region in fresh)
		{
			let name = scope String(region.name);
			for (int n = 2; names.Contains(name); n++)
			{
				name.Set(region.name);
				let suffix = scope $"_{n}";
				if (name.Length + suffix.Length > SpriteSheet.MaxNameLength)
				{
					// Cut at a character boundary.
					var length = SpriteSheet.MaxNameLength - suffix.Length;
					while (length > 0 && ((uint8)name[length] & 0xC0) == 0x80) length--;
					name.RemoveToEnd(length);
				}
				name.Append(suffix);
			}
			let tile = Create(sheetPath, region, name);
			names.Add(tile.name);
			report.added++;
		}
		return true;
	}

	/// Where the sheet at `sheet` is, for a tile set saved at `assetPath`.
	public static void SheetPath(StringView assetPath, StringView sheet, String outPath)
	{
		let slash = assetPath.LastIndexOf('/');
		if (slash >= 0)
			outPath.Append(assetPath.Substring(0, slash + 1));
		outPath.Append(sheet);
	}

	/// The sheets the live tiles use, loaded loose or packed; a sheet that cannot be read maps to null and adds a
	/// message. The caller deletes the values.
	void LoadSheets(StringView assetPath, Dictionary<StringView, SpriteSheet> sheets, List<String> order, List<String> outMessages,
		delegate bool(StringView, String) pending = null)
	{
		for (let tile in tiles)
		{
			if (sheets.ContainsKey(tile.sheet)) continue;
			let sheet = new SpriteSheet();
			let error = scope String();
			let path = SheetPath(assetPath, tile.sheet, .. scope .());
			order.Add(tile.sheet);
			let text = scope String();
			let newer = pending != null && pending(tile.sheet, text);
			if (newer ? sheet.Parse(text, error) : sheet.Load(path, error))
				sheets[tile.sheet] = sheet;
			else
			{
				delete sheet;
				sheets[tile.sheet] = null;
				outMessages.Add(new $"Sheet {tile.sheet}: {error}");
			}
		}
	}

	/// `Refresh` against every sheet the tiles use, for a tile set saved at `assetPath`. Does not save.
	public void RefreshAll(StringView assetPath, TileImportReport report)
	{
		report.Clear();
		let sheets = scope Dictionary<StringView, SpriteSheet>();
		defer { for (let entry in sheets) delete entry.value; }
		let order = scope List<String>();
		LoadSheets(assetPath, sheets, order, report.messages);
		for (let path in order)
		{
			if (let sheet = sheets[path])
				Refresh(path, sheet, report);
			else
				for (let tile in tiles)
					if (tile.sheet == path) report.unresolved++;
		}
	}

	/// Appends one line per problem that needs the author, for a tile set saved at `assetPath`: unreadable sheets, and
	/// tiles whose region was renamed, redirected, removed, edited or left outside its picture. Changes nothing.
	/// `pending` may supply the text of a sheet that is newer than its file.
	public void Diagnose(StringView assetPath, List<String> outMessages, delegate bool(StringView, String) pending = null)
	{
		let sheets = scope Dictionary<StringView, SpriteSheet>();
		defer { for (let entry in sheets) delete entry.value; }
		LoadSheets(assetPath, sheets, scope .(), outMessages, pending);
		let resolution = scope SpriteResolution();
		for (let tile in tiles)
			if (let sheet = sheets[tile.sheet])
			{
				let message = scope String();
				Check(tile, sheet, resolution, ?, message);
				if (!message.IsEmpty) outMessages.Add(new String(message));
			}
		for (let terrain in terrains)
			for (let rule in terrain.rules)
				if (Live(rule.tile) == null)
					outMessages.Add(new $"Terrain '{terrain.name}' mask {rule.mask}: tile {rule.tile} was removed; remap it or change the rule.");
	}

	static void Append(String outText, float value) => value.ToString(outText, "R", null);

	static void TileText(String outText, Tile tile)
	{
		let c = tile.collision;
		outText.AppendF("{} \"{}\" sheet \"{}\" region {} \"{}\" hash {} draw {} collision {} {} trigger {} layers {} {} material ",
			tile.id, tile.name, tile.sheet, tile.regionId, tile.regionName, tile.hash, tile.draw == .Sprite ? "sprite" : "cell",
			c.mode == .Full ? "full" : (c.mode == .Shapes ? "shapes" : "none"), c.shapes.Count, c.isTrigger ? 1 : 0, c.membership, c.mask);
		Append(outText, c.friction);
		outText.Append(' ');
		Append(outText, c.bounciness);
	}

	static void ShapeText(String outText, Tile tile)
	{
		for (let shape in tile.collision.shapes)
		{
			outText.AppendF("shape {} {}", shape.shape == .EdgeChain ? "chain" : "polygon", shape.points.Count);
			for (let point in shape.points)
			{
				outText.Append(' ');
				Append(outText, point.x);
				outText.Append(' ');
				Append(outText, point.y);
			}
			outText.Append('\n');
		}
	}

	/// Deterministic: the same tile set always gives the same bytes.
	public void ToText(String outText)
	{
		outText.AppendF("ttileset {} {}\ncell ", FormatMajor, terrains.IsEmpty ? 0 : FormatMinor);
		Append(outText, cellSize.x);
		outText.Append(' ');
		Append(outText, cellSize.y);
		outText.AppendF("\nnext {}\n", nextId);
		for (let tile in tiles)
		{
			outText.Append("tile ");
			TileText(outText, tile);
			outText.Append('\n');
			ShapeText(outText, tile);
		}
		for (let tile in retired)
		{
			outText.Append("retired ");
			TileText(outText, tile);
			outText.AppendF(" redirect {}\n", tile.redirect);
			ShapeText(outText, tile);
		}
		for (let terrain in terrains)
		{
			outText.AppendF("terrain \"{}\" {} {}\n", terrain.name, terrain.mode == .Blob ? "blob" : "edges", terrain.rules.Count);
			for (let rule in terrain.rules)
				outText.AppendF("rule {} {}\n", rule.mask, rule.tile);
		}
		outText.Append("end\n");
	}

	/// Reads a `tile` or `retired` line; `shapes` receives the number of shape lines that follow.
	Tile ReadTile(SpriteSheet.Line line, bool isRetired, HashSet<uint32> ids, out int shapes)
	{
		let tile = new Tile();
		tile.id = line.UInt();
		let name = line.Quoted();
		tile.name.Set(name);
		line.Expect("sheet");
		let sheet = line.Quoted();
		tile.sheet.Set(sheet);
		line.Expect("region");
		tile.regionId = line.UInt();
		let regionName = line.Quoted();
		tile.regionName.Set(regionName);
		line.Expect("hash");
		tile.hash = line.UInt64();
		line.Expect("draw");
		let draw = line.Word();
		tile.draw = draw == "sprite" ? .Sprite : .Cell;
		line.Expect("collision");
		let mode = line.Word();
		let c = tile.collision;
		c.mode = mode == "full" ? .Full : (mode == "shapes" ? .Shapes : .None);
		shapes = line.Int();
		line.Expect("trigger");
		c.isTrigger = line.Flag();
		line.Expect("layers");
		c.membership = line.UInt(); c.mask = line.UInt();
		line.Expect("material");
		c.friction = line.Float(); c.bounciness = line.Float();
		if (isRetired)
		{
			line.Expect("redirect");
			tile.redirect = line.UInt();
		}
		if (!line.Done || tile.id == 0 || tile.id >= nextId || !SpriteSheet.IsValidName(name) || !SpriteSheet.IsValidSource(sheet) ||
			tile.regionId == 0 || !SpriteSheet.IsValidName(regionName) || (draw != "cell" && draw != "sprite") ||
			(mode != "none" && mode != "full" && mode != "shapes") ||
			(c.mode == .Shapes ? shapes < 1 || shapes > TileCollision.MaxShapes : shapes != 0) || !ids.Add(tile.id))
		{
			delete tile;
			return null;
		}
		InsertById(isRetired ? retired : tiles, tile);
		return tile;
	}

	static bool ReadShape(SpriteSheet.Line line, Tile tile)
	{
		let kind = line.Word();
		let count = line.Int();
		if ((kind != "polygon" && kind != "chain") || count < 0 || count > PhysicsPoints2D.Capacity)
			return false;
		let shape = new TileShape();
		shape.shape = kind == "chain" ? .EdgeChain : .Polygon;
		tile.collision.shapes.Add(shape);
		for (int i < count)
		{
			let x = line.Float();
			let y = line.Float();
			shape.points.Add(.(x, y));
		}
		return line.Done;
	}

	bool ParseInto(StringView text, String error)
	{
		let line = scope SpriteSheet.Line();
		let ids = scope HashSet<uint32>();
		let names = scope HashSet<StringView>();
		// The tile whose shape lines are being read, and how many are still due.
		Tile open = null;
		int due = 0, number = 0, header = 0;
		// Likewise the terrain whose rule lines are being read; each tile belongs to one terrain.
		TileTerrain terrain = null;
		int rulesDue = 0;
		int32 minor = 0;
		let members = scope Dictionary<uint32, TileTerrain>();
		bool ended = false;
		for (let raw in text.Split('\n'))
		{
			number++;
			if (!line.Split(raw)) { error.AppendF("Tile set line {}: unterminated text.", number); return false; }
			if (line.tokens.IsEmpty) continue;
			let key = line.Word();
			bool ok = !ended;
			if (header == 0)
			{
				let major = line.Int();
				minor = line.Int();
				if (key != "ttileset" || !line.Done) { error.Append("Not a tile set: the 'ttileset' header is missing."); return false; }
				if (major != FormatMajor || minor < 0 || minor > FormatMinor)
				{
					error.AppendF("Tile set format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
					return false;
				}
				header++;
				continue;
			}
			if (header == 1)
			{
				let x = line.Float(), y = line.Float();
				cellSize = .(x, y);
				ok = key == "cell" && line.Done && ValidCell(cellSize);
				header++;
			}
			else if (header == 2)
			{
				nextId = line.UInt();
				ok = key == "next" && line.Done && nextId >= 1;
				header++;
			}
			else if (!ok)
			{
			}
			else if (due > 0)
			{
				ok = key == "shape" && ReadShape(line, open);
				if (ok && --due == 0)
					ok = open.collision.Validate(scope .());
			}
			else if (rulesDue > 0)
			{
				let mask = line.Int();
				let id = line.UInt();
				ok = key == "rule" && line.Done && mask >= 0 && mask <= 255 && TileNeighbors.Normalize(terrain.mode, (uint8)mask) == (uint8)mask &&
					ids.Contains(id) && (terrain.rules.IsEmpty || terrain.rules.Back.mask < mask) &&
					(!members.TryGetValue(id, let owner) || owner == terrain);
				if (ok)
				{
					terrain.rules.Add(.((uint8)mask, id));
					members[id] = terrain;
					rulesDue--;
				}
			}
			else if (key == "terrain" && minor >= 1)
			{
				let name = line.Quoted();
				let mode = line.Word();
				rulesDue = line.Int();
				ok = line.Done && (mode == "edges" || mode == "blob") && rulesDue >= 0 && rulesDue <= 256 &&
					AddTerrain(name, mode == "blob" ? .Blob : .Edges, scope .());
				if (ok) terrain = terrains.Back;
			}
			else if ((key == "tile" || key == "retired") && terrain == null)
			{
				open = null;
				if (tiles.Count + retired.Count < MaxRecords)
					open = ReadTile(line, key == "retired", ids, out due);
				ok = open != null;
				// The view points into `text`, which outlives the parse.
				if (ok && key == "tile")
					ok = names.Add(line.tokens[2].Substring(1, line.tokens[2].Length - 2)) && tiles.Count <= MaxTiles;
				if (ok && due == 0)
					ok = open.collision.Validate(scope .());
			}
			else if (key == "end")
			{
				ok = line.Done;
				ended = true;
			}
			else
				ok = false;
			if (!ok) { error.AppendF("Tile set line {} is malformed.", number); return false; }
		}
		if (!ended || rulesDue > 0) { error.Append("The tile set is incomplete."); return false; }
		for (let tile in retired)
			if (tile.redirect != 0 && (tile.redirect == tile.id || !ids.Contains(tile.redirect)))
			{
				error.AppendF("Removed tile {} redirects to a tile that does not exist.", tile.id);
				return false;
			}
		return true;
	}

	/// Replaces this tile set with the parsed text; on failure nothing changes.
	public bool Parse(StringView text, String error)
	{
		let parsed = scope TileSet();
		if (!parsed.ParseInto(text, error)) return false;
		cellSize = parsed.cellSize;
		nextId = parsed.nextId;
		Swap!(tiles, parsed.tiles);
		Swap!(retired, parsed.retired);
		Swap!(terrains, parsed.terrains);
		return true;
	}

	/// Loose or packed.
	public bool Load(StringView path, String error)
	{
		let text = scope String();
		if (!(AssetPack.ReadAllText(path, text) case .Ok)) { error.AppendF("Could not read {}.", path); return false; }
		return Parse(text, error);
	}

	public bool Save(StringView path, String error)
	{
		let text = ToText(.. scope .());
		// Never write a file that would not load.
		if (!scope TileSet().Parse(text, error)) return false;
		if (!AtomicFile.Write(path, text, "tile set")) { error.AppendF("Could not write {}.", path); return false; }
		SpriteAssets.Invalidate();
		return true;
	}
}
