using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.4 headless gate (`--tileset-test`): the `.ttileset` model and format, per-tile collision, stable tile IDs
/// across sheet reimports with diagnostics for renamed, edited and removed regions, and loose and packed reads.
static class TileSetTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D9.4 tileset: {what}"); }
	}

	/// A top-row-first RGBA8 strip of 8x8 cells; each non-zero shade fills its cell with distinct pixels.
	static bool Slice(SpriteSheet sheet, params Span<int> shades)
	{
		let width = (int32)shades.Length * 8;
		let pixels = scope uint8[(int)width * 8 * 4];
		for (int cell < shades.Length)
			if (shades[cell] != 0)
				for (int row < 8)
					for (int column < 8)
					{
						let at = (row * width + cell * 8 + column) * 4;
						pixels[at] = (uint8)shades[cell]; pixels[at + 1] = (uint8)column; pixels[at + 2] = (uint8)row; pixels[at + 3] = 255;
					}
		return SpriteSlicer.Apply(sheet, pixels, width, 8, "ground", scope .(), scope .());
	}

	static SpriteSheet NewSheet()
	{
		let sheet = new SpriteSheet();
		sheet.source.Set("ground.png");
		sheet.pixelsPerUnit = 8;
		sheet.slicing.mode = .Grid;
		sheet.slicing.cellWidth = 8; sheet.slicing.cellHeight = 8;
		return sheet;
	}

	static bool Is(TileSet set, uint32 id, StringView name, uint32 regionId)
	{
		let tile = set.Find(id);
		return tile != null && tile.name == name && tile.regionId == regionId;
	}

	static void Model()
	{
		let error = scope String();
		let sheet = NewSheet();
		defer delete sheet;
		Check(Slice(sheet, 1, 2, 3), "slice the sheet");
		let set = scope TileSet();
		Check(set.AddTile("art/ground.tsprites", sheet.Find(1), "grass", error) case .Ok(1), scope $"add a tile {error}");
		Check(set.AddTile("art/ground.tsprites", sheet.Find(2), "dirt", error) case .Ok(2), "add a second tile");
		Check(set.AddTile("art/ground.tsprites", sheet.Find(1), "grass", error) case .Err, "duplicate names are refused");
		Check(set.AddTile("../ground.tsprites", sheet.Find(1), "out", error) case .Err, "sheets stay inside the folder");
		Check(set.AddTile("art/ground.tsprites", null, "none", error) case .Err, "a tile needs a region");
		Check(set.AddTile("art/ground.tsprites", sheet.Find(1), "bad\"name", error) case .Err, "unsaveable names are refused");
		let tile = set.Find(1);
		Check(tile.regionName == "ground_0" && tile.hash == sheet.Find(1).hash && tile.hash != 0 && tile.draw == .Cell &&
			tile.collision.mode == .None, "a new tile records its region and has no collision");
		Check(!set.Rename(2, "grass", error) && set.Rename(2, "mud", error) && set.Find(2).name == "mud", "rename keeps the ID");
		Check(set.SetRegion(2, "art/ground.tsprites", sheet.Find(3), error) && Is(set, 2, "mud", 3), "re-point a tile");
		Check(set.SetDrawMode(2, .Sprite, error) && !set.SetDrawMode(9, .Sprite, error), "set the draw mode");
		Check(!set.SetCellSize(.(0, 1), error) && !set.SetCellSize(.(float.NaN, 1), error) && !set.SetCellSize(.(1, 20000), error) &&
			set.SetCellSize(.(0.5f, 0.25f), error), "cell sizes are positive and bounded");

		let resolution = scope TileResolution();
		set.Resolve(1, "grass", resolution);
		Check(resolution.status == .Ok && resolution.tile.id == 1 && resolution.message.IsEmpty, "an unchanged reference resolves silently");
		set.Resolve(2, "dirt", resolution);
		Check(resolution.status == .Renamed && resolution.tile.id == 2 && resolution.message.Contains("'mud'"), "a renamed tile says so");
		Check(set.Remove(1, error) && set.Find(1) == null && set.FindRetired(1) != null, "remove retires");
		set.Resolve(1, "grass", resolution);
		Check(resolution.status == .Removed && resolution.tile == null && resolution.suggestion == 0 && resolution.message.Contains("Remap"),
			"a removed tile says how to resolve it");
		Check(set.AddTile("art/ground.tsprites", sheet.Find(1), "grass", error) case .Ok(3), "IDs are never reused");
		set.Resolve(1, "grass", resolution);
		Check(resolution.suggestion == 3, "a removed tile suggests its namesake");
		set.Resolve(40, "mud", resolution);
		Check(resolution.status == .Unknown && resolution.tile == null && resolution.suggestion == 2, "an unknown ID suggests by name");
		Check(!set.Restore(1, error), "restore refuses a taken name");
		Check(!set.Remap(2, 3, error) && !set.Remap(1, 40, error) && set.Remap(1, 3, error), "remap a removed ID to a live one");
		set.Resolve(1, "grass", resolution);
		Check(resolution.status == .Remapped && resolution.tile.id == 3 && !resolution.message.IsEmpty, "the reference now resolves");
		Check(set.Remove(3, error) && set.Remap(3, 2, error) && set.Follow(1)?.id == 2, "redirects chain");
		Check(set.Restore(1, error) && set.Find(1).name == "grass" && set.nextId == 4, "restore brings the ID back");
	}

	static void Collision()
	{
		let error = scope String();
		let sheet = NewSheet();
		defer delete sheet;
		Slice(sheet, 1);
		let set = scope TileSet();
		set.AddTile("ground.tsprites", sheet.Find(1), "slope", error).IgnoreError();
		let collision = scope TileCollision();
		collision.mode = .Shapes;
		Check(!set.SetCollision(1, collision, error), "shape mode needs a shape");
		collision.shapes.Add(new TileShape(.Polygon, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)));
		collision.shapes.Add(new TileShape(.EdgeChain, Vector2(0, 0.5f), Vector2(0.5f, 0.5f), Vector2(1, 1)));
		collision.membership = 4; collision.mask = 3; collision.isTrigger = true; collision.friction = 0.25f; collision.bounciness = 1;
		Check(set.SetCollision(1, collision, error), scope $"a polygon and a chain {error}");
		let saved = set.Find(1).collision;
		Check(saved != collision && saved.shapes.Count == 2 && saved.shapes[0] != collision.shapes[0] && saved.membership == 4 &&
			saved.mask == 3 && saved.isTrigger, "the tile keeps its own copy");
		let before = set.ToText(.. scope .());
		void Refused(TileShape shape, StringView what)
		{
			let bad = scope TileCollision();
			bad.mode = .Shapes;
			bad.shapes.Add(shape);
			error.Clear();
			Check(!set.SetCollision(1, bad, error) && !error.IsEmpty && set.ToText(.. scope .()) == before, scope $"refuse {what}");
		}
		Refused(new .(.Polygon, Vector2(0, 0), Vector2(1, 0)), "a two-point polygon");
		Refused(new .(.Polygon, Vector2(0, 0), Vector2(0.5f, 0.5f), Vector2(1, 1)), "a flat polygon");
		Refused(new .(.Polygon, Vector2(0, 0), Vector2(1, 0), Vector2(0.5f, 0.25f), Vector2(0.5f, 1)), "a concave polygon");
		Refused(new .(.Polygon, Vector2(0, 0), Vector2(1.5f, 0), Vector2(1, 1)), "a point outside the cell");
		Refused(new .(.Polygon, Vector2(0, 0), Vector2(float.NaN, 0), Vector2(1, 1)), "a point that is no number");
		Refused(new .(.EdgeChain, Vector2(0, 0), Vector2(0, 0)), "a repeated chain point");
		Refused(new .(.Box, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)), "a primitive shape");
		let invalid = scope TileCollision();
		invalid.mode = .Full; invalid.bounciness = 2;
		Check(!set.SetCollision(1, invalid, error), "bounciness over 1 is refused");
		invalid.bounciness = 0; invalid.friction = -1;
		Check(!set.SetCollision(1, invalid, error), "negative friction is refused");
		invalid.friction = 0; invalid.shapes.Add(new .(.EdgeChain, Vector2(0, 0), Vector2(1, 0)));
		Check(!set.SetCollision(1, invalid, error), "full collision takes no shapes");

		PhysicsPoints2D points;
		Check(saved.shapes[0].Points(.(2, 4), out points) && points.count == 3 && points.points[0] == .(-1, -2) && points.points[2] == .(1, 2) &&
			PhysicsAuthoring2D.ValidPoints(.Polygon, points), "cell points become metres about the cell centre");
		Check(saved.shapes[1].Points(.(0.01f, 0.01f), out points) && PhysicsAuthoring2D.ValidPoints(.EdgeChain, points),
			"small cells keep valid geometry");
	}

	static void Format(StringView folder)
	{
		let error = scope String();
		let sheet = NewSheet();
		defer delete sheet;
		Slice(sheet, 1, 2, 3);
		let set = scope TileSet();
		set.SetCellSize(.(0.1f, 1.0f / 3), error);
		set.AddTile("art/ground sheet.tsprites", sheet.Find(1), "grass top", error).IgnoreError();
		set.AddTile("art/ground sheet.tsprites", sheet.Find(2), "slope", error).IgnoreError();
		set.AddTile("art/ground sheet.tsprites", sheet.Find(3), "old", error).IgnoreError();
		let collision = scope TileCollision();
		collision.mode = .Shapes;
		collision.shapes.Add(new TileShape(.Polygon, Vector2(0, 0), Vector2(1, 0), Vector2(1, 1.0f / 3)));
		collision.shapes.Add(new TileShape(.EdgeChain, Vector2(0, 1), Vector2(1, 1)));
		collision.membership = 0x80000000; collision.mask = 5; collision.friction = 0.1f; collision.bounciness = 0.2f;
		set.SetCollision(2, collision, error);
		collision.mode = .Full; collision.isTrigger = true; ClearAndDeleteItems!(collision.shapes);
		set.SetCollision(1, collision, error);
		set.SetDrawMode(1, .Sprite, error);
		collision.mode = .Shapes; collision.shapes.Add(new .(.EdgeChain, Vector2(0, 0), Vector2(1, 0)));
		set.SetCollision(3, collision, error);
		set.Remove(3, error);
		set.Remap(3, 1, error);

		let a = set.ToText(.. scope .());
		let loaded = scope TileSet();
		Check(loaded.Parse(a, error), scope $"parse the written text {error}");
		let b = loaded.ToText(.. scope .());
		Check(a == b, "the round trip is byte identical");
		let slope = loaded.Find(2);
		Check(loaded.cellSize == .(0.1f, 1.0f / 3) && loaded.nextId == 4 && loaded.tiles.Count == 2 && loaded.retired.Count == 1 &&
			slope.collision.shapes.Count == 2 && slope.collision.shapes[0].points[2] == .(1, 1.0f / 3) && slope.collision.membership == 0x80000000 &&
			loaded.Find(1).draw == .Sprite && loaded.Find(1).collision.isTrigger && loaded.FindRetired(3).redirect == 1 &&
			loaded.FindRetired(3).collision.shapes.Count == 1 && loaded.Find(1).sheet == "art/ground sheet.tsprites",
			"everything survives");

		void Refused(StringView text, StringView what)
		{
			let message = scope String();
			Check(!loaded.Parse(text, message) && !message.IsEmpty && loaded.ToText(.. scope .()) == b, scope $"refuse {what}");
		}
		void Edited(StringView from, StringView to, StringView what)
		{
			let text = scope String(a);
			let at = text.IndexOf(from);
			Check(at >= 0, scope $"fixture text for {what}");
			if (at < 0) return;
			text.Remove(at, from.Length);
			text.Insert(at, to);
			Refused(text, what);
		}
		Edited("ttileset 1 0", "ttileset 2 0", "future major");
		Edited("ttileset 1 0", "ttileset 1 2", "future minor");
		Edited("ttileset 1 0", "tileset 1 0", "wrong header");
		Edited("cell ", "cell -", "negative cell");
		Edited("next 4", "next 3", "ID at or above next");
		Edited("tile 2 ", "tile 1 ", "duplicate ID");
		Edited("\"slope\"", "\"grass top\"", "duplicate name");
		Edited("art/ground sheet.tsprites", "/etc/ground.tsprites", "absolute sheet");
		Edited("region 2 ", "region 0 ", "region 0");
		Edited("draw sprite", "draw stretched", "unknown draw mode");
		Edited("collision full 0", "collision full 1", "shapes on full collision");
		Edited("collision shapes 2", "collision shapes 3", "missing shape");
		Edited("collision shapes 2", "collision shapes 1", "extra shape");
		Edited("shape polygon 3", "shape polygon 4", "short shape");
		Edited("shape polygon", "shape circle", "unknown shape");
		Edited("shape chain 2 0 1 1 1", "shape chain 2 0 1 0 1", "invalid shape geometry");
		Edited(" redirect 1", " redirect 3", "self redirect");
		Edited(" redirect 1", " redirect 9", "redirect to nothing");
		Edited("end\n", "", "truncated file");
		Edited("end\n", "end\nend\n", "text after the end");
		Edited("tile 2 ", "wobble 2 ", "unknown line");
		Refused(a.Substring(0, a.IndexOf("next")), "truncated header");
		Check(loaded.Parse(scope String(a)..Replace("\n", "\r\n"), error) && loaded.ToText(.. scope .()) == b, "CRLF text loads");

		let path = scope $"{folder}/format.ttileset";
		let reread = scope TileSet();
		Check(set.Save(path, error) && reread.Load(path, error) && reread.ToText(.. scope .()) == a, scope $"save and load {error}");
		let empty = scope TileSet();
		Check(empty.Parse(empty.ToText(.. scope .()), error), "an empty tile set round trips");
	}

	static void Reimport()
	{
		let error = scope String();
		let report = scope TileImportReport();
		let sheet = NewSheet();
		defer delete sheet;
		Slice(sheet, 1, 2, 3, 4);
		sheet.Rename(2, "blink", error);
		let set = scope TileSet();
		Check(set.Import("ground.tsprites", sheet, report, error) && report.added == 4 && Is(set, 1, "ground_0", 1) && Is(set, 4, "ground_3", 4) &&
			report.messages.IsEmpty, scope $"import makes one tile a region {error}");
		set.Rename(1, "grass", error); set.Rename(3, "wall", error);
		let collision = scope TileCollision();
		collision.mode = .Shapes;
		collision.shapes.Add(new TileShape(.Polygon, Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)));
		set.SetCollision(3, collision, error);
		set.Remove(4, error);
		let before = set.ToText(.. scope .());
		Check(set.Import("ground.tsprites", sheet, report, error) && report.added == 0 && report.messages.IsEmpty &&
			set.ToText(.. scope .()) == before, "importing again changes nothing, and a removed tile stays removed");

		// The picture is repacked: frames move, "blink" is gone and a new frame appears.
		Check(Slice(sheet, 3, 1, 0, 4, 9), "reslice the sheet");
		sheet.Rename(1, "turf", error);
		Check(set.Import("ground.tsprites", sheet, report, error) && report.added == 1 && report.renamed == 1 && report.unresolved == 1 &&
			report.changed == 0 && report.remapped == 0, scope $"reimport ({report.added}/{report.renamed}/{report.unresolved}/{report.changed})");
		let fresh = sheet.Find(5);
		Check(fresh != null && Is(set, 1, "grass", 1) && Is(set, 2, "blink", 2) && Is(set, 3, "wall", 3) && set.Find(1).regionName == "turf" &&
			Is(set, 5, fresh.name, 5) && set.Find(3).collision.shapes.Count == 1, "tile IDs, names and collision survive; new IDs are new");
		Check(report.messages.Count == 2 && report.messages[0].Contains("'turf'") && report.messages[1].Contains("'blink'") &&
			report.messages[1].Contains("Tile 2"), "the rename and the removal are diagnosed");
		set.Import("ground.tsprites", sheet, report, error);
		Check(report.added == 0 && report.renamed == 0 && report.unresolved == 1, "a rename is taken over once; a removal stays reported");

		Check(sheet.Remap(2, 5, error), "remap the removed region");
		set.Refresh("ground.tsprites", sheet, report..Clear());
		Check(report.remapped == 1 && report.unresolved == 0 && Is(set, 2, "blink", 5) && set.Find(2).regionName == fresh.name &&
			set.Find(2).hash == fresh.hash, "a redirected region is taken over");

		// Edited pixels in place.
		Check(Slice(sheet, 7, 1, 0, 4, 9), "edit a frame");
		set.Refresh("ground.tsprites", sheet, report..Clear());
		Check(report.changed == 1 && report.messages.Count == 1 && report.messages[0].Contains("'wall'") &&
			report.messages[0].Contains("collision shapes") && Is(set, 3, "wall", 3), scope $"changed pixels are diagnosed ({report.changed})");
		set.Refresh("ground.tsprites", sheet, report..Clear());
		Check(report.changed == 0 && report.messages.IsEmpty, "changed pixels are reported once");
		set.Refresh("other.tsprites", sheet, report..Clear());
		Check(report.messages.IsEmpty, "other sheets' tiles are left alone");

		// A hand re-cut has no pixel hash until the next import.
		let recorded = set.Find(3).hash;
		Check(sheet.SetRect(3, .(0, 0, 4, 4), error), "re-cut a region by hand");
		set.Refresh("ground.tsprites", sheet, report..Clear());
		Check(report.changed == 0 && set.Find(3).hash == recorded && recorded != 0, "a hand re-cut keeps the recorded hash");
		Check(Slice(sheet, 7, 1, 0, 4, 9), "import after the re-cut");
		set.Refresh("ground.tsprites", sheet, report..Clear());
		Check(report.changed == 1 && set.Find(3).hash == sheet.Find(3).hash, "and the next import reports the change");

		// A suffixed name stays within the limit and keeps whole characters.
		let long = scope String();
		long.Append('a', SpriteSheet.MaxNameLength - 3);
		long.Append("é!");
		let longSheet = NewSheet();
		defer delete longSheet;
		Slice(longSheet, 1);
		Check(longSheet.Rename(1, long, error), scope $"a name at the limit {error}");
		let longSet = scope TileSet();
		longSet.Import("a.tsprites", longSheet, report, error);
		longSet.Import("b.tsprites", longSheet, report, error);
		let cut = scope String();
		cut.Append('a', SpriteSheet.MaxNameLength - 3);
		cut.Append("_2");
		Check(longSet.FindName(cut) != null && scope TileSet().Parse(longSet.ToText(.. scope .()), error), "long names are cut cleanly");

		// Name collisions with a second sheet whose regions share names.
		Check(set.Import("more/ground.tsprites", sheet, report, error) && report.added == sheet.regions.Count && set.FindName("turf") != null &&
			set.FindName("ground_3") != null, scope $"a second sheet imports {report.added}");
		Check(set.Import("third.tsprites", sheet, report, error) && set.FindName("turf_2") != null && set.FindName("ground_3_2") != null,
			"taken names get a suffix");
		Check(scope TileSet().Parse(set.ToText(.. scope .()), error), scope $"the result loads {error}");
		Check(!set.Import("../ground.tsprites", sheet, report, error), "import refuses an outside path");
	}

	static void Files(StringView folder)
	{
		let error = scope String();
		let report = scope TileImportReport();
		let sheet = NewSheet();
		defer delete sheet;
		Slice(sheet, 1, 2);
		let sheetPath = scope $"{folder}/files.tsprites";
		let path = scope $"{folder}/files.ttileset";
		let set = scope TileSet();
		Check(sheet.Save(sheetPath, error) && set.Import("files.tsprites", sheet, report, error), scope $"write the inputs {error}");
		let collision = scope TileCollision();
		collision.mode = .Full;
		set.SetCollision(2, collision, error);
		set.SetDrawMode(2, .Sprite, error);
		Check(set.Save(path, error), scope $"save {error}");
		let messages = scope List<String>();
		defer { ClearAndDeleteItems!(messages); }
		set.Diagnose(path, messages);
		Check(messages.IsEmpty, "a fresh tile set has nothing to report");

		SpriteAssets.Invalidate();
		let text = scope String();
		var status = TileAssets.Resolve(path, 1, "ground_0", var tile, var source, text);
		Check(status == .Ok && tile.id == 1 && source.valid && source.rect == .(0, 0, 8, 8) && source.imageWidth == 16 && text.IsEmpty,
			scope $"resolve a tile to its picture {text}");
		Check(TileAssets.Resolve(path, 0, "", out tile, out source) == .Ok && tile == null && !source.valid, "tile 0 is an empty cell");
		Check(TileAssets.Resolve(path, 9, "", out tile, out source, text) == .Unknown && tile == null && !text.IsEmpty, "an unknown tile");
		Check(TileAssets.Resolve(scope $"{folder}/none.ttileset", 1, "", out tile, out source, text) == .Unknown && tile == null &&
			text.Contains("none.ttileset"), "a missing tile set is diagnosed");
		Vector2 min, size;
		TileAssets.Resolve(path, 2, "", out tile, out source);
		TileAssets.Quad(.(2, 3), .Cell, source, out min, out size);
		Check(min == .(-1, -1.5f) && size == .(2, 3), "a cell tile fills the cell");
		TileAssets.Quad(.(2, 3), tile.draw, source, out min, out size);
		Check(min == .(-0.5f, -0.5f) && size == .(1, 1), "a sprite tile keeps its size and pivot");

		// The sheet loses a region behind the tile set's back.
		Check(Slice(sheet, 1, 0) && sheet.Save(sheetPath, error), scope $"reimport the sheet {error}");
		ClearAndDeleteItems!(messages);
		let before = set.ToText(.. scope .());
		set.Diagnose(path, messages);
		Check(messages.Count == 1 && messages[0].Contains("Tile 2") && messages[0].Contains("removed") && set.ToText(.. scope .()) == before,
			"diagnose reports the removal and changes nothing");
		status = TileAssets.Resolve(path, 2, "ground_1", out tile, out source, text);
		Check(status == .Ok && tile != null && tile.collision.mode == .Full && !source.valid && text.Contains("removed"),
			"a tile without its picture keeps its collision and says why");
		set.RefreshAll(path, report);
		Check(report.unresolved == 1 && set.Find(2).regionId == 2, "refresh leaves an unresolved tile as it is");
		File.Delete(sheetPath).IgnoreError();
		set.RefreshAll(path, report);
		Check(report.unresolved == 2 && report.messages.Count == 1 && report.messages[0].Contains("files.tsprites"),
			"a missing sheet is one message");
	}

	/// The tile set and its sheet, read from a mounted pack.
	static void Packed(StringView folder)
	{
		if (AssetPack.Mounted)
		{
			Console.WriteLine("D9.4 tileset packed checks SKIP: packs are already mounted");
			return;
		}
		let error = scope String();
		let sheet = NewSheet();
		defer delete sheet;
		Slice(sheet, 1, 2);
		let set = scope TileSet();
		Check(sheet.Save(scope $"{folder}/packed.tsprites", error) && set.Import("packed.tsprites", sheet, scope .(), error) &&
			set.Save(scope $"{folder}/packed.ttileset", error), scope $"write the inputs {error}");
		let names = StringView[2]("packed.ttileset", "packed.tsprites");
		let contents = scope List<List<uint8>>();
		defer { ClearAndDeleteItems!(contents); }
		let files = scope List<(StringView name, Span<uint8> data)>();
		for (let name in names)
		{
			let data = new List<uint8>();
			contents.Add(data);
			Check(File.ReadAll(scope $"{folder}/{name}", data) case .Ok, scope $"read {name}");
			files.Add((name, Span<uint8>(data.Ptr, data.Count)));
		}
		let pack = scope $"{folder}/tiles.tpak";
		Check(PackFile.Write(pack, files) case .Ok, "write the pack");
		// Nothing exists loose under this folder.
		let root = scope $"{folder}/packed-root";
		Check(AssetPack.Mount(pack, root), "mount the pack");
		defer { AssetPack.UnmountAll(); SpriteAssets.Invalidate(); }
		SpriteAssets.Invalidate();
		let path = scope $"{root}/packed.ttileset";
		let loaded = scope TileSet();
		Check(loaded.Load(path, error) && loaded.ToText(.. scope .()) == set.ToText(.. scope .()), scope $"load the packed tile set {error}");
		let messages = scope List<String>();
		defer { ClearAndDeleteItems!(messages); }
		loaded.Diagnose(path, messages);
		Check(messages.IsEmpty, "the packed sheet resolves every tile");
		Check(TileAssets.Resolve(path, 2, "ground_1", let tile, let source) == .Ok && tile != null && source.valid && source.rect == .(8, 0, 8, 8),
			"resolve a packed tile");
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d9-tiles-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		Model(); Collision(); Format(folder); Reimport(); Files(folder); Packed(folder);
		SpriteAssets.Invalidate();
		for (let entry in Directory.EnumerateFiles(folder)) File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		Directory.Delete(folder).IgnoreError();
		Console.WriteLine(scope $"D9.4 tileset {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
