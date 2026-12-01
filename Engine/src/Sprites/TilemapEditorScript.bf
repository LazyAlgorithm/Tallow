using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9b: the Tilemap Editor's commands as text, one a line, for headless use (`--tilemap-script <file>`). Names and paths
/// are quoted, paths are relative to the project, cells are signed with +Y up, and `#` starts a comment line. The first
/// failing command stops the script, and a script that ends with unsaved changes fails. Commands are listed in
/// docs/2d-suite/evidence/d9/tilemap-editor.md.
extension TilemapEditorSession
{
	static bool Malformed(String error)
	{
		error.Set("The command is malformed.");
		return false;
	}

	void Report(List<String> output)
	{
		for (let message in messages) output.Add(new String(message));
		output.Add(new String(status));
	}

	/// A layer by index or quoted name; -1 with `error` set when there is none.
	int ReadLayer(SpriteSheet.Line line, String error)
	{
		let word = line.Word();
		var index = -1;
		if (word.Length >= 2 && word[0] == '"')
			index = FindLayer(word.Substring(1, word.Length - 2));
		else if (int32.Parse(word) case .Ok(let value))
			index = value >= 0 && value < grid.layers.Count ? value : -1;
		if (index < 0) error.Set(scope $"There is no layer {word}.");
		return index;
	}

	static bool ReadPoints(SpriteSheet.Line line, TileShape shape)
	{
		while (line.More)
		{
			let x = line.Float();
			let y = line.Float();
			shape.points.Add(.(x, y));
		}
		return line.Done && !shape.points.IsEmpty;
	}

	/// The collision of a live tile of the active set, to change and set again.
	TileCollision ReadCollision(uint32 id, String error)
	{
		let tile = ActiveDoc?.set.Find(id);
		if (tile == null)
		{
			error.Set(scope $"The active tile set has no tile {id}.");
			return null;
		}
		let copy = new TileCollision();
		copy.CopyFrom(tile.collision);
		return copy;
	}

	void List(List<String> output)
	{
		if (IsOpen)
		{
			output.Add(new $"map {path} cell {grid.cellSize.x} {grid.cellSize.y} cells {grid.CellCount}");
			for (int i < grid.layers.Count)
			{
				let entry = grid.layers[i];
				var count = 0;
				for (let chunk in entry.chunks.Values) count += chunk.used;
				let row = new $"layer {i} \"{entry.name}\" sort {entry.sortingLayer} {entry.sortingOrder} visible {entry.visible ? 1 : 0} collision {entry.collision ? 1 : 0} cells {count}";
				if (entry.Bounds(let x0, let y0, let x1, let y1))
					row.AppendF(" box {} {} {} {}", x0, y0, x1, y1);
				output.Add(row);
			}
			let counts = scope int[grid.palette.Count + 1];
			grid.CountRefs(counts);
			for (int i < grid.palette.Count)
				output.Add(new $"uses \"{grid.palette[i].set}\" {grid.palette[i].id} \"{grid.palette[i].name}\" cells {counts[i + 1]}");
		}
		if (let doc = ActiveDoc)
		{
			output.Add(new $"tileset {doc.path}");
			for (let tile in doc.set.tiles)
			{
				StringView collision = "none";
				if (tile.collision.mode == .Full) collision = "full";
				if (tile.collision.mode == .Shapes) collision = "shapes";
				let terrain = doc.set.TerrainOf(tile.id);
				StringView terrainName = "";
				if (terrain != null) terrainName = terrain.name;
				output.Add(new $"tile {tile.id} \"{tile.name}\" collision {collision} terrain \"{terrainName}\"");
			}
			for (let tile in doc.set.retired)
				output.Add(new $"removed {tile.id} \"{tile.name}\" redirect {tile.redirect}");
			for (let terrain in doc.set.terrains)
			{
				let row = new $"terrain \"{terrain.name}\" {terrain.mode == .Blob ? "blob" : "edges"}";
				for (let rule in terrain.rules) row.AppendF(" {}:{}", rule.mask, rule.tile);
				output.Add(row);
			}
		}
	}

	/// The tile IDs of a rectangle of the active layer, top row first, `.` for empty cells.
	bool Show(int32 x0, int32 y0, int32 x1, int32 y1, List<String> output, String error)
	{
		if (!IsOpen || x1 < x0 || y1 < y0 || (int64)x1 - x0 >= 256 || (int64)y1 - y0 >= 256)
		{
			error.Set("'show' needs an open map and a rectangle of at most 256 x 256 cells.");
			return false;
		}
		for (int32 y = y1; y >= y0; y--)
		{
			let row = new $"row {y}:";
			for (int32 x = x0; x <= x1; x++)
				if (let entry = grid.TileOf(grid.Get(layer, x, y)))
					row.AppendF(" {}", entry.id);
				else
					row.Append(" .");
			output.Add(row);
		}
		return true;
	}

	/// Runs one command. `output` receives what `list`, `show`, `diagnose` and the reference commands print.
	public bool Execute(StringView text, List<String> output, String error)
	{
		error.Clear();
		let line = scope SpriteSheet.Line();
		if (!line.Split(text)) { error.Set("Unterminated quoted text."); return false; }
		if (line.tokens.IsEmpty || line.tokens[0].StartsWith('#')) return true;
		let command = line.Word();
		switch (command)
		{
		case "new", "open", "tileset-new", "tileset", "import-sheet":
			let file = line.Quoted();
			if (!line.Done) return Malformed(error);
			switch (command)
			{
			case "new": return New(file, error);
			case "open":
				if (!Open(file, error)) return false;
				for (let message in messages) output.Add(new String(message));
				return true;
			case "tileset-new": return NewTileSet(file, error);
			case "tileset": return OpenTileSet(file, error);
			default:
				if (!ImportSheet(file, error)) return false;
				for (let message in messages) output.Add(new String(message));
				return true;
			}
		case "save", "close", "refresh", "undo", "redo", "list", "diagnose":
			if (!line.Done) return Malformed(error);
			switch (command)
			{
			case "save": return Save(error);
			case "close": Close(); return true;
			case "refresh":
				if (!RefreshReferences(error)) return false;
				Report(output);
				return true;
			case "undo", "redo":
				if (command == "undo" ? Undo() : Redo()) return true;
				error.Set(status);
				return false;
			case "list": List(output); return true;
			default: Diagnose(output); return true;
			}
		case "update-sources":
			let importNew = line.More;
			if (importNew) line.Expect("import");
			if (!line.Done) return Malformed(error);
			if (!UpdateSources(importNew, error)) return false;
			Report(output);
			return true;
		case "replace":
			let fromSet = line.Quoted();
			let fromId = line.UInt();
			let toSet = line.Quoted();
			let toId = line.UInt();
			return line.Done ? ReplaceTile(fromSet, fromId, toSet, toId, error) : Malformed(error);
		case "cell", "tileset-cell":
			let size = Vector2(line.Float(), line.Float());
			if (!line.Done) return Malformed(error);
			return command == "cell" ? SetCellSize(size, error) : SetTileSetCellSize(size, error);
		case "layer-add":
			let name = line.Quoted();
			return line.Done ? AddLayer(name, error) : Malformed(error);
		case "layer", "layer-remove":
			let index = ReadLayer(line, error);
			if (index < 0) return false;
			if (!line.Done) return Malformed(error);
			return command == "layer" ? SelectLayer(index, error) : RemoveLayer(index, error);
		case "layer-rename":
			let index = ReadLayer(line, error);
			if (index < 0) return false;
			let name = line.Quoted();
			return line.Done ? RenameLayer(index, name, error) : Malformed(error);
		case "layer-move":
			let index = ReadLayer(line, error);
			if (index < 0) return false;
			let to = line.Int();
			return line.Done ? MoveLayer(index, to, error) : Malformed(error);
		case "layer-set":
			let index = ReadLayer(line, error);
			if (index < 0) return false;
			let target = grid.layers[index];
			var sortingLayer = target.sortingLayer, sortingOrder = target.sortingOrder;
			var visible = target.visible, collision = target.collision;
			var color = target.color;
			while (line.More)
			{
				switch (line.Word())
				{
				case "sort": sortingLayer = line.Int(); sortingOrder = line.Int();
				case "visible": visible = line.Flag();
				case "collision": collision = line.Flag();
				case "color": color.r = line.Float(); color.g = line.Float(); color.b = line.Float(); color.a = line.Float();
				default: return Malformed(error);
				}
			}
			return line.Done ? SetLayer(index, sortingLayer, sortingOrder, visible, collision, color, error) : Malformed(error);
		case "brush":
			let kind = line.Word();
			let value = line.Word();
			if (!line.Done || (kind != "tile" && kind != "terrain")) return Malformed(error);
			let doc = ActiveDoc;
			if (doc == null) { error.Set("Open a tile set first."); return false; }
			let quoted = value.Length >= 2 && value[0] == '"';
			let name = quoted ? value.Substring(1, value.Length - 2) : value;
			if (kind == "terrain")
				return quoted ? SetBrushTerrain(doc.path, name, error) : Malformed(error);
			if (quoted)
			{
				let tile = doc.set.FindName(name);
				if (tile == null) { error.Set(scope $"The active tile set has no tile '{name}'."); return false; }
				return SetBrushTile(doc.path, tile.id, error);
			}
			if (uint32.Parse(value) case .Ok(let id))
				return SetBrushTile(doc.path, id, error);
			return Malformed(error);
		case "paint", "erase":
			let cells = scope List<(int32 x, int32 y)>();
			while (line.More)
			{
				let x = line.Int();
				let y = line.Int();
				cells.Add((x, y));
			}
			if (!line.Done || cells.IsEmpty) return Malformed(error);
			return PaintCells(cells, command == "erase", error);
		case "rect", "erase-rect", "autotile", "show":
			let x0 = line.Int(), y0 = line.Int(), x1 = line.Int(), y1 = line.Int();
			if (!line.Done) return Malformed(error);
			if (command == "autotile") return Autotile(x0, y0, x1, y1, error);
			if (command == "show") return Show(x0, y0, x1, y1, output, error);
			return Rectangle(x0, y0, x1, y1, command == "erase-rect", error);
		case "fill", "erase-fill", "pick":
			let x = line.Int(), y = line.Int();
			if (!line.Done) return Malformed(error);
			return command == "pick" ? PickAt(x, y, error) : Fill(x, y, command == "erase-fill", error);
		case "tile-rename":
			let id = line.UInt();
			let name = line.Quoted();
			return line.Done ? RenameTile(id, name, error) : Malformed(error);
		case "tile-draw":
			let id = line.UInt();
			let mode = line.Word();
			if (!line.Done || (mode != "cell" && mode != "sprite")) return Malformed(error);
			return SetTileDraw(id, mode == "sprite" ? .Sprite : .Cell, error);
		case "tile-remove", "tile-restore":
			let id = line.UInt();
			if (!line.Done) return Malformed(error);
			return command == "tile-remove" ? RemoveTile(id, error) : RestoreTile(id, error);
		case "tile-remap":
			let removed = line.UInt(), replacement = line.UInt();
			return line.Done ? RemapTile(removed, replacement, error) : Malformed(error);
		case "collision", "collision-add":
			let id = line.UInt();
			let kind = line.Word();
			let value = ReadCollision(id, error);
			if (value == null) return false;
			defer delete value;
			if (command == "collision" && (kind == "none" || kind == "full"))
			{
				ClearAndDeleteItems!(value.shapes);
				value.mode = kind == "full" ? .Full : .None;
				return line.Done ? SetTileCollision(id, value, error) : Malformed(error);
			}
			if (kind != "polygon" && kind != "chain") return Malformed(error);
			if (command == "collision" || value.mode != .Shapes)
				ClearAndDeleteItems!(value.shapes);
			value.mode = .Shapes;
			let shape = new TileShape();
			shape.shape = kind == "chain" ? .EdgeChain : .Polygon;
			value.shapes.Add(shape);
			return ReadPoints(line, shape) ? SetTileCollision(id, value, error) : Malformed(error);
		case "physics":
			let id = line.UInt();
			let value = ReadCollision(id, error);
			if (value == null) return false;
			defer delete value;
			while (line.More)
			{
				switch (line.Word())
				{
				case "trigger": value.isTrigger = line.Flag();
				case "layers": value.membership = line.UInt(); value.mask = line.UInt();
				case "friction": value.friction = line.Float();
				case "bounce": value.bounciness = line.Float();
				default: return Malformed(error);
				}
			}
			return line.Done ? SetTileCollision(id, value, error) : Malformed(error);
		case "terrain-add":
			let name = line.Quoted();
			let mode = line.Word();
			if (!line.Done || (mode != "edges" && mode != "blob")) return Malformed(error);
			return AddTerrain(name, mode == "blob" ? .Blob : .Edges, error);
		case "terrain-remove":
			let name = line.Quoted();
			return line.Done ? RemoveTerrain(name, error) : Malformed(error);
		case "rule", "unrule":
			let name = line.Quoted();
			let mask = line.Int();
			let tile = command == "rule" ? line.UInt() : 0;
			if (!line.Done || mask < 0 || mask > 255) return Malformed(error);
			return command == "rule" ? SetRule(name, (uint8)mask, tile, error) : ClearRule(name, (uint8)mask, error);
		default:
			error.AppendF("Unknown command '{}'.", command);
			return false;
		}
	}

	/// Runs a whole script. Stops at the first failure, naming its line.
	public bool RunScript(StringView text, List<String> output, String error)
	{
		int number = 0;
		for (let raw in text.Split('\n'))
		{
			number++;
			let problem = scope String();
			if (!Execute(raw, output, problem))
			{
				error.Set(scope $"line {number}: {problem}");
				return false;
			}
		}
		if (IsDirty) { error.Set("The script ended with unsaved tilemap or tile set changes: add 'save'."); return false; }
		return true;
	}

	/// `--tilemap-script <file>`: runs it in a new session. Returns the process exit code.
	public static int RunScriptFile(StringView file)
	{
		let text = scope String();
		if (!(File.ReadAllText(file, text) case .Ok))
		{
			Console.Error.WriteLine(scope $"tilemap-script: could not read {file}.");
			return 1;
		}
		if (Assets.ProjectPath.IsEmpty)
		{
			Console.Error.WriteLine("tilemap-script: needs a loaded project: run with --game --project <folder> --headless.");
			return 1;
		}
		let session = scope TilemapEditorSession();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let error = scope String();
		let ok = session.RunScript(text, output, error);
		for (let row in output) Console.WriteLine(scope $"tilemap-script: {row}");
		if (!ok) Console.Error.WriteLine(scope $"tilemap-script: {file}: {error}");
		else Console.WriteLine("tilemap-script: done");
		return ok ? 0 : 1;
	}
}
