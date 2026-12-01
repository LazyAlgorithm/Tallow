using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9b headless gate (`--tilemap-editor-test`): terrains and the 1.1 tile set format, painting, erase, fill, rectangle
/// and pick tools, auto-tiling, layers, collision metadata, undo, saving, source picture changes that keep references,
/// scene and prefab references, and the script commands.
static class TilemapEditorTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D9b tilemap editor: {what}"); }
	}

	const String Set = "Tiles/ground.ttileset", Sheet = "Tiles/ground.tsprites", Map = "Maps/level.ttilemap";
	/// Tiles 1 to 16 are the edges terrain: tile 1 + (north 1, east 2, south 4, west 8). 17 is plain stone, 18 to 20 a blob.
	const uint32 Stone = 17, WaterAll = 18, WaterNone = 19, WaterEast = 20;
	const int32 TileSize = 8, Columns = 8;

	static String sFolder;
	static void Absolute(StringView name, String path) => path.AppendF("{}/{}", sFolder, name);

	/// A picture of 8 x 8 texel tiles: `slots[i]` names the tile drawn in slot i (0: transparent).
	static bool WritePicture(Span<int32> slots, int32 columns)
	{
		let rows = (int32)slots.Length / columns;
		let width = columns * TileSize, height = rows * TileSize;
		let pixels = scope uint8[width * height * 4];
		for (int32 y < height)
			for (int32 x < width)
			{
				let tile = slots[(y / TileSize) * columns + x / TileSize];
				if (tile == 0) continue;
				let at = (y * width + x) * 4;
				pixels[at] = (uint8)(tile * 7); pixels[at + 1] = (uint8)(x % TileSize * 20); pixels[at + 2] = (uint8)(y % TileSize * 20);
				pixels[at + 3] = 255;
			}
		return Native.tn_image_write_png(Absolute("Tiles/ground.png", .. scope .()).CStr(), pixels.CArray(), width, height);
	}

	static bool WriteSheet()
	{
		int32[24] slots = default;
		for (int32 i < 24) slots[i] = i + 1;
		if (!WritePicture(slots, Columns)) return false;
		let sheet = scope SpriteSheet();
		sheet.source.Set("ground.png");
		sheet.pixelsPerUnit = TileSize;
		sheet.slicing.mode = .Grid;
		sheet.slicing.cellWidth = TileSize; sheet.slicing.cellHeight = TileSize;
		let error = scope String();
		return SpriteSlicer.Reimport(sheet, Absolute(Sheet, .. scope .()), scope .(), error) &&
			sheet.Save(Absolute(Sheet, .. scope .()), error);
	}

	static uint8 EdgeMask(int k) => (uint8)(((k & 1) != 0 ? TileNeighbors.N : 0) | ((k & 2) != 0 ? TileNeighbors.E : 0) |
		((k & 4) != 0 ? TileNeighbors.S : 0) | ((k & 8) != 0 ? TileNeighbors.W : 0));

	static uint32 At(TilemapEditorSession session, int32 x, int32 y, int layer = 0)
	{
		let entry = session.grid.TileOf(session.grid.Get(layer, x, y));
		return entry != null ? entry.id : 0;
	}

	static void ReadFile(StringView name, String text)
	{
		text.Clear();
		File.ReadAllText(Absolute(name, .. scope .()), text).IgnoreError();
	}

	/// One cell painted or erased as its own step.
	static bool Cell(TilemapEditorSession s, int32 x, int32 y, bool erase, String error)
	{
		(int32 x, int32 y)[1] cells = .((x, y));
		return s.PaintCells(cells, erase, error);
	}

	static void Terrains()
	{
		let masks = scope List<uint8>();
		TileNeighbors.Masks(.Edges, masks);
		Check(masks.Count == 16, scope $"16 edge masks {masks.Count}");
		TileNeighbors.Masks(.Blob, masks);
		Check(masks.Count == 47, scope $"47 blob masks {masks.Count}");
		Check(TileNeighbors.Normalize(.Blob, TileNeighbors.NE | TileNeighbors.N) == TileNeighbors.N &&
			TileNeighbors.Normalize(.Blob, TileNeighbors.NE | TileNeighbors.N | TileNeighbors.E) == 7 &&
			TileNeighbors.Normalize(.Edges, 255) == TileNeighbors.EdgeBits, "corners need both edges");
		let terrain = scope TileTerrain();
		terrain.mode = .Blob;
		terrain.Set(0, 1);
		terrain.Set(TileNeighbors.EdgeBits, 2);
		terrain.Set(255, 3);
		Check(terrain.Pick(255) == 3 && terrain.Pick(0) == 1 && terrain.Pick(TileNeighbors.EdgeBits | TileNeighbors.NE) == 2 &&
			terrain.Pick(TileNeighbors.N) == 1, "the nearest rule: edges first, then corners");
		Check(terrain.Pick(255, scope (id) => id != 3) == 2 && terrain.Pick(0, scope (id) => false) == 0, "unusable rules are skipped");
	}

	static void Authoring(TilemapEditorSession s)
	{
		let error = scope String();
		Check(!s.New("../out.ttilemap", error) && !s.New("Maps/level.txt", error), "paths stay in the project");
		Check(s.NewTileSet(Set, error) && s.IsDirty, scope $"new tile set {error}");
		Check(!s.ImportSheet("Maps/none.tsprites", error), "a sheet outside the set's folder is refused");
		Check(s.ImportSheet(Sheet, error) && s.ActiveDoc.set.tiles.Count == 24, scope $"import the sheet {error}");
		Check(s.AddTerrain("grass", .Edges, error) && !s.AddTerrain("grass", .Blob, error), "terrain names are unique");
		bool rules = true;
		for (int k < 16)
			rules &= s.SetRule("grass", EdgeMask(k), (uint32)(k + 1), error);
		Check(rules, scope $"sixteen rules {error}");
		Check(s.AddTerrain("water", .Blob, error) && s.SetRule("water", 255, WaterAll, error) && s.SetRule("water", 0, WaterNone, error) &&
			s.SetRule("water", TileNeighbors.E, WaterEast, error), scope $"blob rules {error}");
		let undo = s.UndoCount;
		Check(!s.SetRule("grass", TileNeighbors.NE, 1, error) && !s.SetRule("grass", 0, 999, error) && !s.SetRule("water", 1, 3, error) &&
			!s.SetRule("none", 0, 1, error) && !s.ClearRule("water", 1, error) && s.UndoCount == undo, "bad rules are refused");
		let full = scope TileCollision();
		full.mode = .Full;
		let slab = scope TileCollision();
		slab.mode = .Shapes;
		slab.shapes.Add(new TileShape(.Polygon, .(0, 0), .(1, 0), .(1, 0.5f), .(0, 0.5f)));
		let bad = scope TileCollision();
		bad.mode = .Shapes;
		Check(s.SetTileCollision(Stone, full, error) && s.SetTileCollision(16, slab, error) && !s.SetTileCollision(1, bad, error),
			scope $"tile collision {error}");
		Check(s.RenameTile(Stone, "stone", error) && s.SetTileDraw(Stone, .Sprite, error) && s.SetTileDraw(Stone, .Cell, error), "tile properties");
		Check(s.Save(error) && !s.IsDirty, scope $"save the tile set {error}");
		let text = ReadFile(Set, .. scope .());
		let parsed = scope TileSet();
		Check(text.StartsWith("ttileset 1 1\n") && parsed.Parse(text, error) && parsed.ToText(.. scope .()) == text &&
			parsed.terrains.Count == 2 && parsed.FindTerrain("grass").rules.Count == 16, scope $"terrains round trip {error}");
		let kept = parsed.ToText(.. scope .());
		void Refused(StringView from, StringView to, StringView what)
		{
			let edited = scope String(text);
			Check(edited.Contains(from), scope $"fixture text for {what}");
			edited.Replace(from, to);
			Check(!parsed.Parse(edited, error) && parsed.ToText(.. scope .()) == kept, scope $"refuse {what}");
		}
		Refused("ttileset 1 1", "ttileset 1 0", "terrains in a 1.0 set");
		Refused("\"grass\" edges 16", "\"grass\" edges 17", "a missing rule");
		Refused("\"grass\" edges", "\"grass\" corners", "an unknown mode");
		Refused("terrain \"water\"", "terrain \"grass\"", "a repeated terrain");
		Refused("rule 255 18", "rule 255 1", "a tile in two terrains");
		Refused("rule 255 18", "rule 2 18", "an impossible mask");
		Refused("rule 255 18", "rule 0 18", "a repeated mask");
		Refused("rule 255 18", "rule 255 99", "an unknown tile");
		Check(s.RemoveTerrain("water", error) && s.RemoveTerrain("grass", error) &&
			s.ActiveDoc.set.ToText(.. scope .()).StartsWith("ttileset 1 0\n"), "a set without terrains stays 1.0");
		Check(s.Undo() && s.Undo() && s.ActiveDoc.set.terrains.Count == 2 && !s.IsDirty, "undo restores the terrains");
	}

	static void Painting(TilemapEditorSession s)
	{
		let error = scope String();
		Check(s.New(Map, error) && s.IsDirty && s.OpenTileSet(Set, error), scope $"new map {error}");
		Check(!Cell(s, 0, 0, false, error) && s.UndoCount == 0, "painting needs a brush");
		Check(s.SetBrushTile(Set, Stone, error) && !s.SetBrushTile(Set, 99, error), "tile brush");

		// A stroke interpolates and is one step.
		s.tool = .Paint;
		Check(s.PointerDown(-3, -2, false, error) && s.PointerMove(2, 1, error) && s.PointerUp(2, 1, error) && s.grid.CellCount == 6 &&
			s.UndoCount == 1 && At(s, -3, -2) == Stone && At(s, 2, 1) == Stone, scope $"a line stroke {s.grid.CellCount} {error}");
		Check(s.Undo() && s.grid.CellCount == 0 && s.Redo() && s.grid.CellCount == 6, "undo and redo the stroke");
		Check(s.PointerDown(5, 5, false, error) && s.grid.CellCount == 7, "the stroke shows while dragging");
		s.CancelDrag();
		Check(s.grid.CellCount == 6 && s.UndoCount == 1, "cancel puts it back");
		s.tool = .Erase;
		Check(s.PointerDown(-3, -2, false, error) && s.PointerUp(2, 1, error) && s.grid.CellCount == 0 && s.UndoCount == 2, "erase stroke");

		// Rectangle: nothing until release.
		s.tool = .Rectangle;
		Check(s.PointerDown(4, 4, false, error) && s.PointerMove(0, 0, error) && s.grid.CellCount == 0, "rectangle drag");
		let dragging = s.DragRect(let x0, let y0, let x1, let y1);
		Check(dragging && x0 == 0 && y0 == 0 && x1 == 4 && y1 == 4, "rectangle preview");
		Check(s.PointerUp(0, 0, error) && s.grid.CellCount == 25, "rectangle paint");
		Check(s.Rectangle(1, 1, 3, 3, true, error) && s.grid.CellCount == 16, "rectangle erase");
		Check(!s.Rectangle(0, 0, 5000, 5000, false, error) && !s.Rectangle(0, 0, TileGrid.MaxCoordinate + 1, 0, false, error) &&
			s.grid.CellCount == 16, "huge and out of range rectangles are refused");

		// Fill: the hole, the ring, and nothing outside the layer's box.
		Check(s.SetBrushTile(Set, 21, error) && s.Fill(2, 2, false, error) && s.grid.CellCount == 25 && At(s, 1, 1) == 21 && At(s, 0, 0) == Stone,
			scope $"fill the hole {error}");
		Check(s.Fill(0, 0, false, error) && At(s, 4, 4) == 21 && s.grid.CellCount == 25, "fill replaces a connected tile");
		let steps = s.UndoCount;
		Check(s.Fill(0, 0, false, error) && s.UndoCount == steps, "filling with the same tile is no step");
		Check(!s.Fill(10, 10, false, error), "empty space outside the tiles is not filled");
		s.tool = .Fill;
		Check(s.PointerDown(2, 2, true, error) && s.grid.CellCount == 0, "fill erase");
		Check(s.Undo() && At(s, 2, 2) == 21, "undo fill erase");

		// Pick.
		s.tool = .Pick;
		Check(s.SetBrushTile(Set, Stone, error) && s.PointerDown(2, 2, false, error) && s.brushTile == 21 && !s.PointerDown(9, 9, false, error),
			"pick");
		Check(s.Rectangle(-20, -20, 20, 20, true, error) && s.grid.CellCount == 0, "clear");
	}

	/// The IDs of the 3 x 3 square at the origin, top row first.
	static void Square(TilemapEditorSession s, String text)
	{
		text.Clear();
		for (int32 y = 2; y >= 0; y--)
			for (int32 x < 3)
				text.AppendF("{} ", At(s, x, y));
	}

	static void AutoTiling(TilemapEditorSession s)
	{
		let error = scope String();
		let text = scope String();
		Check(s.SetBrushTerrain(Set, "grass", error) && !s.SetBrushTerrain(Set, "lava", error), "terrain brush");
		Check(Cell(s, 0, 0, false, error) && At(s, 0, 0) == 1, "a lone cell");
		let before = s.UndoCount;
		Check(s.Rectangle(0, 0, 2, 2, false, error) && s.UndoCount == before + 1, "a terrain rectangle");
		Square(s, text);
		Check(text == "7 15 13 8 16 14 4 12 10 ", scope $"3 x 3 picks edges and corners: {text}");
		// Cell by cell in another order gives the same tiles.
		Check(s.Rectangle(0, 0, 2, 2, true, error), "clear");
		(int32, int32)[?] order = .((1, 1), (2, 2), (0, 0), (2, 0), (0, 2), (1, 0), (0, 1), (2, 1), (1, 2));
		for (let cell in order)
			Cell(s, cell.0, cell.1, false, error);
		Check(Square(s, .. scope .()) == text, "painting order does not matter");
		Check(Cell(s, 1, 1, true, error) && At(s, 0, 1) == 6 && At(s, 1, 2) == 11 && At(s, 2, 2) == 13,
			scope $"erasing retiles the neighbours {Square(s, .. scope .())}");
		Check(s.SetBrushTile(Set, Stone, error) && Cell(s, 1, 1, false, error) && At(s, 1, 1) == Stone &&
			At(s, 0, 1) == 6, "another tile is not part of the terrain");
		// A terrain tile placed by hand stays; its neighbours see a member.
		Check(s.SetBrushTile(Set, 1, error) && Cell(s, 1, 1, false, error) && At(s, 1, 1) == 1 &&
			At(s, 0, 1) == 8 && At(s, 1, 2) == 15, scope $"a hand placed tile stays {Square(s, .. scope .())}");
		Check(s.Autotile(0, 0, 2, 2, error) && At(s, 1, 1) == 16, "autotile re-picks");
		// A rule change applies to unsaved tile sets.
		// Tile 16 stays in the terrain through another rule, so autotile can move its cell to the new tile.
		Check(s.SetRule("grass", EdgeMask(0), 16, error) && s.SetRule("grass", EdgeMask(15), 22, error) && s.IsDirty &&
			s.Autotile(0, 0, 2, 2, error) && At(s, 1, 1) == 22, scope $"a changed rule {At(s, 1, 1)} {error}");
		Check(s.Undo() && At(s, 1, 1) == 16 && s.Undo() && s.Undo() && s.ActiveDoc.set.TerrainOf(22) == null,
			"undo spans map and tile set");
		// A tile no rule names any more is a plain tile until painted over.
		Check(s.SetRule("grass", EdgeMask(15), 22, error) && s.Autotile(0, 0, 2, 2, error) && At(s, 1, 1) == 16, "a tile without rules leaves the terrain");
		Check(s.Undo() && s.Undo() && s.ActiveDoc.set.TerrainOf(22) == null, "undo both");
		// Fill follows the terrain, whatever its tiles look like.
		Check(s.SetBrushTile(Set, Stone, error) && s.Fill(0, 0, false, error) && s.grid.CellCount == 9 && At(s, 2, 2) == Stone &&
			At(s, 1, 1) == Stone && s.Undo(), "fill a terrain region");
		Check(s.SetBrushTerrain(Set, "water", error) && s.Rectangle(6, 0, 8, 2, false, error) && At(s, 7, 1) == WaterAll &&
			At(s, 2, 1) == 14, scope $"a second terrain {At(s, 7, 1)}");
		Check(s.Rectangle(10, 0, 11, 0, false, error) && At(s, 10, 0) == WaterEast && At(s, 11, 0) == WaterNone, "missing rules fall back");
		Check(s.Rectangle(6, 0, 11, 0, true, error) && s.Rectangle(6, 1, 8, 2, true, error) && s.grid.CellCount == 9, "clear the water");
	}

	static void Layers(TilemapEditorSession s)
	{
		let error = scope String();
		Check(s.AddLayer("Decor", error) && s.layer == 1 && s.grid.layers[1].sortingOrder == 1 && !s.AddLayer("Decor", error) &&
			!s.AddLayer("", error), "add layers");
		Check(s.SetBrushTile(Set, Stone, error) && s.Rectangle(0, 5, 3, 5, false, error) && At(s, 0, 5, 1) == Stone && At(s, 0, 5, 0) == 0,
			"paint the active layer");
		Check(s.RenameLayer(1, "Props", error) && !s.RenameLayer(1, "Ground", error) && s.FindLayer("Props") == 1, "rename");
		Check(s.SetLayer(1, 2, -3, false, false, .(1, 0.5f, 0.25f, 1), error) && s.grid.layers[1].sortingLayer == 2 &&
			!s.grid.layers[1].visible && !s.grid.layers[1].collision, "layer settings");
		Check(s.MoveLayer(1, 0, error) && s.layer == 0 && s.grid.layers[0].name == "Props" && !s.MoveLayer(0, 2, error) &&
			s.MoveLayer(0, 1, error), "move");
		let cells = s.grid.CellCount;
		Check(s.RemoveLayer(1, error) && s.grid.CellCount == cells - 4 && s.layer == 0 && !s.RemoveLayer(0, error), "remove a layer, keep one");
		Check(s.Undo() && s.grid.CellCount == cells && s.grid.layers[1].name == "Props", "undo restores the layer's cells");
		Check(s.SetCellSize(.(0.5f, 0.5f), error) && !s.SetCellSize(.(0, 1), error) && s.SetCellSize(.(1, 1), error), "cell size");
		Check(s.SelectLayer(0, error) && !s.SelectLayer(2, error), "select");
		Check(s.MoveLayer(1, 0, error) && s.layer == 1 && s.Undo() && s.layer == 0 && s.Redo() && s.layer == 1 && s.Undo(),
			"the picked layer follows moves");
	}

	static void Saving(TilemapEditorSession s)
	{
		let error = scope String();
		Check(!s.Open(Map, error) && s.Save(error) && !s.IsDirty, scope $"save {error}");
		let text = ReadFile(Map, .. scope .());
		let other = scope TilemapEditorSession();
		Check(other.Open(Map, error) && other.grid.ToText(.. scope .()) == text && other.docs.Count == 1 && !other.IsDirty &&
			other.ActiveDoc != null, scope $"reopen {error}");
		Check(!other.New(Map, error), "new refuses an existing file");
		// A file changed since it was read is not overwritten.
		Check(other.SetBrushTile(Set, Stone, error) && Cell(other, 20, 20, false, error), "edit");
		let changed = scope String(text);
		changed.Replace("cell 1 1", "cell 2 2");
		File.WriteAllText(Absolute(Map, .. scope .()), changed).IgnoreError();
		Check(!other.Save(error) && ReadFile(Map, .. scope .()) == changed && other.IsDirty, "conflicting saves are refused");
		File.WriteAllText(Absolute(Map, .. scope .()), text).IgnoreError();

		// Undo never frees a tile ID that reached disk.
		let sheet = scope SpriteSheet();
		Check(sheet.Load(Absolute(Sheet, .. scope .()), error), "load the sheet");
		Check(s.NewTileSet("Tiles/second.ttileset", error) && s.ImportSheet(Sheet, error) && s.Save(error) && s.Undo() &&
			s.ActiveDoc.set.tiles.IsEmpty && s.ActiveDoc.set.retired.Count == 24 && s.ActiveDoc.set.nextId == 25 && s.IsDirty &&
			s.Redo() && s.ActiveDoc.set.tiles.Count == 24 && !s.IsDirty, scope $"saved IDs survive undo {error}");
	}

	/// Where tile `id` of the set draws from, as the runtime resolves it.
	static SpriteRect Rect(uint32 id)
	{
		TileAssets.Resolve(Set, id, default, ?, let source);
		return source.valid ? .((int32)source.rect.x, (int32)source.rect.y, (int32)source.rect.width, (int32)source.rect.height) : default;
	}

	static bool Mentions(List<String> messages, StringView part)
	{
		for (let message in messages)
			if (message.Contains(part)) return true;
		return false;
	}

	static void Sources()
	{
		let error = scope String();
		let s = scope TilemapEditorSession();
		Check(s.Open(Map, error), "open");
		let problems = scope List<String>();
		defer { ClearAndDeleteItems!(problems); }
		s.Diagnose(problems);
		Check(problems.IsEmpty, scope $"a clean project has no problems {(problems.IsEmpty ? "" : problems[0])}");
		let map = ReadFile(Map, .. scope .()), set = ReadFile(Set, .. scope .()), sheetText = ReadFile(Sheet, .. scope .());
		let stoneBefore = Rect(Stone);

		// The artist swaps two tiles, repaints one and adds one.
		int32[32] slots = default;
		for (int32 i < 24) slots[i] = i + 1;
		slots[16] = 18; slots[17] = 17; slots[20] = 30; slots[24] = 31;
		Check(WritePicture(slots, Columns), "repaint the picture");
		SpriteAssets.Invalidate();
		s.Diagnose(problems);
		Check(Mentions(problems, "picture changed"), "diagnose sees the changed picture");
		Check(s.UpdateSources(false, error) && s.IsDirty && s.FindDoc(Set).sheets.Count == 1, scope $"update sources {error}");
		Check(ReadFile(Map, .. scope .()) == map && ReadFile(Set, .. scope .()) == set && ReadFile(Sheet, .. scope .()) == sheetText,
			"nothing is written before save");
		ClearAndDeleteItems!(problems);
		s.Diagnose(problems);
		Check(!Mentions(problems, "picture changed since it was imported"), "the pending sheet is current");
		Check(s.Save(error) && !s.IsDirty && s.FindDoc(Set).sheets.IsEmpty && ReadFile(Sheet, .. scope .()) != sheetText, scope $"save {error}");
		Check(ReadFile(Map, .. scope .()) == map, "cells and tile IDs are unchanged");
		let stone = Rect(Stone), moved = Rect(18);
		Check(stone.width == TileSize && stone.x != stoneBefore.x && moved.x == stoneBefore.x &&
			moved.y == stoneBefore.y + TileSize && stone.y == moved.y,
			scope $"moved pictures keep their tile IDs {stoneBefore.x} {stone.x} {moved.x}");
		let doc = s.FindDoc(Set);
		Check(doc.set.tiles.Count == 24 && doc.set.Find(Stone).collision.mode == .Full && doc.set.FindTerrain("grass").rules.Count == 16,
			"collision and rules are kept");
		Check(s.UpdateSources(true, error) && doc.set.tiles.Count == 25 && doc.set.Find(25) != null && s.Save(error), scope $"import new regions {error}");

		// Tiles disappear from the picture: references are kept and reported until the author chooses.
		slots[0] = 0; slots[16 + 1] = 0;
		Check(WritePicture(slots, Columns) && s.UpdateSources(false, error), scope $"remove pictures {error}");
		Check(Mentions(s.messages, "region 17 'ground_16' was removed") && At(s, 1, 1) != 0, scope $"missing tiles are reported {s.messages.Count}");
		Check(s.Save(error) && ReadFile(Map, .. scope .()) == map, "cells that cannot resolve are kept");

		// Rename, remove and remap: the map follows.
		Check(s.SelectLayer(0, error) && At(s, 1, 1) == 16, "the centre cell");
		Check(s.RenameTile(16, "centre", error) && s.RefreshReferences(error) && s.Save(error) &&
			ReadFile(Map, .. scope .()).Contains("16 \"centre\""), scope $"a rename updates the map {error}");
		Check(s.RemoveTile(16, error) && s.RefreshReferences(error) && Mentions(s.messages, "unresolved") && At(s, 1, 1) == 16,
			"a removed tile is kept");
		ClearAndDeleteItems!(problems);
		s.Diagnose(problems);
		Check(Mentions(problems, "removed"), "and diagnosed");
		Check(s.RemapTile(16, 22, error) && s.RefreshReferences(error) && At(s, 1, 1) == 22 && s.messages.Count >= 1 && s.Save(error),
			scope $"a remap moves the cells {At(s, 1, 1)} {error}");
		let count = s.grid.CellCount;
		Check(s.ReplaceTile(Set, 22, "Tiles/second.ttileset", 3, error) && At(s, 1, 1) == 3 && s.grid.CellCount == count &&
			!s.ReplaceTile(Set, 22, Set, Stone, error), scope $"replace a tile across sets {error}");
		Check(s.grid.TileOf(s.grid.Get(0, 1, 1)).set == "Tiles/second.ttileset" && s.Undo() && At(s, 1, 1) == 22, "and undo it");

		// A sheet changed behind a pending update is not overwritten.
		slots[20] = 40;
		Check(WritePicture(slots, Columns) && s.UpdateSources(false, error) && s.IsDirty, "another repaint");
		let current = ReadFile(Sheet, .. scope .());
		let edited = scope String(current);
		edited.Replace("ppu 8", "ppu 16");
		File.WriteAllText(Absolute(Sheet, .. scope .()), edited).IgnoreError();
		Check(!s.Save(error) && ReadFile(Sheet, .. scope .()) == edited, "a changed sheet blocks the save");
		File.WriteAllText(Absolute(Sheet, .. scope .()), current).IgnoreError();
		Check(s.Save(error), scope $"save after all {error}");
	}

	static void References()
	{
		let error = scope String();
		let scene = scope Scene();
		let actor = scene.CreateGameObject("level");
		var tilemap = actor.AddComponent<Tilemap>();
		tilemap.map = Map;
		let cells = tilemap.Instance.grid.CellCount;
		let saved = SceneSerializer.Save(scene, .. scope .());
		let other = scope Scene();
		Check(saved.Contains(Map) && SceneSerializer.Load(other, saved), "a scene saves the map reference");
		let prefab = Absolute("level.tprefab", .. scope .());
		Check(Prefab.Save(actor, prefab), "save a prefab");
		let copy = Prefab.Create(other, prefab);
		Check(copy != null && copy.GetComponent<Tilemap>().IsValid && copy.GetComponent<Tilemap>().Instance.grid.CellCount == cells && cells > 0,
			"the prefab draws the same map");
		// Saving in the editor reaches placed tilemaps.
		let s = scope TilemapEditorSession();
		Check(s.Open(Map, error) && s.SetBrushTile(Set, Stone, error) && Cell(s, 30, 30, false, error) &&
			s.Save(error), scope $"edit the map {error}");
		let instance = tilemap.Instance;
		instance.Refresh(Map, "");
		Check(instance.grid.CellCount == cells + 1, scope $"placed tilemaps follow {instance.grid.CellCount} {cells}");
		let centre = tilemap.CellToWorld(30, 30);
		let distance = TilemapPicking.Pick(actor, Ray(centre - Vector3(0, 0, 10), Vector3(0, 0, 1)));
		Check(Math.Abs(distance - 10) < 0.001f && TilemapPicking.Pick(actor, Ray(tilemap.CellToWorld(60, 60) - Vector3(0, 0, 10),
			Vector3(0, 0, 1))) < 0 && TilemapPicking.Pick(actor, Ray(centre - Vector3(0, 0, 10), Vector3(1, 0, 0))) < 0,
			scope $"the Scene view picks filled cells {distance}");
		let bounds = TilemapPicking.WorldBounds(actor);
		Check(bounds.IsValid && bounds.min.x <= centre.x && bounds.max.x >= centre.x && bounds.min.y <= centre.y && bounds.max.y >= centre.y,
			"and frames them");
		Prefab.ClearCache();
	}

	static void Script()
	{
		const String commands = """
			# a script
			tileset-new "Tiles/script.ttileset"
			import-sheet "Tiles/ground.tsprites"
			terrain-add "ground" edges
			rule "ground" 0 2
			rule "ground" 68 3
			rule "ground" 4 4
			rule "ground" 64 5
			collision 3 polygon 0 0 1 0 1 1
			collision-add 3 chain 0 0 1 0
			collision 4 full
			physics 4 trigger 1 layers 2 3 friction 0.25 bounce 0.5
			tile-rename 4 "door"
			save
			new "Maps/script.ttilemap"
			tileset "Tiles/script.ttileset"
			cell 0.5 0.5
			brush terrain "ground"
			rect 0 0 4 0
			layer-add "Top"
			layer-set "Top" sort 1 2 visible 1 collision 0 color 1 1 1 0.5
			brush tile "door"
			paint 0 1 2 1
			erase 2 1
			fill 0 1
			pick 0 1
			layer "Ground"
			layer-rename "Top" "Above"
			layer-move "Above" 0
			undo
			redo
			autotile 0 0 4 0
			show 0 0 4 0
			list
			diagnose
			save
			""";
		let error = scope String();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let s = scope TilemapEditorSession();
		Check(s.RunScript(commands, output, error), scope $"the script runs {error}");
		Check(Mentions(output, "row 0: 4 3 3 3 5"), "show prints the autotiled row");
		let map = ReadFile("Maps/script.ttilemap", .. scope .()), set = ReadFile("Tiles/script.ttileset", .. scope .());
		File.Delete(Absolute("Maps/script.ttilemap", .. scope .())).IgnoreError();
		File.Delete(Absolute("Tiles/script.ttileset", .. scope .())).IgnoreError();
		SpriteAssets.Invalidate();
		ClearAndDeleteItems!(output);
		let again = scope TilemapEditorSession();
		Check(again.RunScript(commands, output, error) && ReadFile("Maps/script.ttilemap", .. scope .()) == map &&
			ReadFile("Tiles/script.ttileset", .. scope .()) == set, scope $"replaying writes the same bytes {error}");
		let failing = scope TilemapEditorSession();
		Check(!failing.RunScript("open \"Maps/script.ttilemap\"\nbogus", output, error) && error.StartsWith("line 2:"), scope $"failing line {error}");
		Check(!failing.RunScript("cell 3 3", output, error) && error.Contains("unsaved"), "unsaved changes fail");
		for (let command in StringView[?]("paint 1", "rect 0 0 1", "layer 7", "brush tile", "rule \"ground\" 300 1", "collision 4 polygon",
			"physics 99 trigger 1", "update-sources now", "tile-draw 4 big"))
			Check(!failing.Execute(command, output, error) && !error.IsEmpty, scope $"refuse '{command}'");
	}

	static void View()
	{
		let s = scope TilemapEditorSession();
		s.zoom = 16; s.centerX = 2; s.centerY = 3;
		let at = s.CellToView(4, 5, 200, 100);
		let back = s.ViewToCell(at.x, at.y, 200, 100);
		Check(at == .(132, 18) && back == .(4, 5), scope $"view mapping {at.x} {at.y}");
		s.ZoomAt(2, 132, 18, 200, 100);
		Check(s.CellToView(4, 5, 200, 100) == at && s.zoom == 32, "zooming keeps the point");
		s.Pan(32, 32);
		Check(s.CellToView(4, 5, 200, 100) == .(164, 50), "pan follows the pointer");
		s.grid.cellSize = .(1, 0.5f);
		let flat = s.CellToView(4, 5, 200, 100);
		let again = s.ViewToCell(flat.x, flat.y, 200, 100);
		Check(Math.Abs(again.x - 4) < 0.001f && Math.Abs(again.y - 5) < 0.001f, scope $"cells keep their proportion {again.x} {again.y}");
		let high = s.CellToView(4, 7, 200, 100);
		Check(Math.Abs(flat.y - high.y - 2 * s.zoom * 0.5f) < 0.001f, "half as high");
	}

	static void Remove(StringView folder)
	{
		Directory.DelTree(folder).IgnoreError();
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d9b-tilemap-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(scope $"{folder}/Tiles").IgnoreError();
		Directory.CreateDirectory(scope $"{folder}/Maps").IgnoreError();
		sFolder = folder;
		let project = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();
		Terrains();
		View();
		Check(WriteSheet(), "write the picture and sheet");
		{
			let session = scope TilemapEditorSession();
			Authoring(session);
			Painting(session);
			AutoTiling(session);
			Layers(session);
			Saving(session);
		}
		Sources();
		References();
		Script();
		Assets.ProjectPath.Set(project);
		SpriteAssets.Invalidate();
		Remove(folder);
		Console.WriteLine(scope $"D9b tilemap editor {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
