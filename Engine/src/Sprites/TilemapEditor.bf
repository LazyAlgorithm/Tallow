using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9b: what the pointer does on the tilemap canvas.
enum TilemapEditorTool : uint8
{
	/// Drag to paint the brush.
	Paint,
	/// Drag to empty cells.
	Erase,
	/// Drag out a rectangle and release to paint (or empty) it.
	Rectangle,
	/// Paint the connected region under the pointer.
	Fill,
	/// Make the tile under the pointer the brush.
	Pick
}

extension TilemapEditorTool
{
	public StringView Name
	{
		get
		{
			switch (this)
			{
			case .Paint: return "Paint";
			case .Erase: return "Erase";
			case .Rectangle: return "Rectangle";
			case .Fill: return "Fill";
			case .Pick: return "Pick";
			}
		}
	}
}

/// A sheet whose picture was read again: the new text waits for Save.
class TilePendingSheet
{
	/// Relative to the project.
	public String path = new .() ~ delete _;
	/// The file's text when it was read, so a file changed since is not overwritten.
	public String disk = new .() ~ delete _;
	public String next = new .() ~ delete _;
}

/// A tile set being edited, with the sheets reimported for it.
class TileSetDoc
{
	/// Relative to the project.
	public String path = new .() ~ delete _;
	public TileSet set = new .() ~ delete _;
	/// The file's text as last read or written; empty for a set never saved.
	public String saved = new .() ~ delete _;
	/// IDs below this may be in a saved file, so they are never handed out again.
	public uint32 savedNextId = 1;
	public List<TilePendingSheet> sheets = new .() ~ DeleteContainerAndItems!(_);
	public bool dirty;
	/// `SpriteAssets.Revision` when the file was last compared.
	public int revision;

	public TilePendingSheet Pending(StringView sheetPath)
	{
		for (let sheet in sheets)
			if (sheet.path == sheetPath) return sheet;
		return null;
	}

	public void UpdateDirty() => dirty = !sheets.IsEmpty || set.ToText(.. scope .()) != saved;
}

extension TileSet
{
	/// After an undo: an ID that may be on disk but is not in this snapshot stays, as a removed tile, so references to it
	/// keep resolving; and no such ID is handed out again.
	public void KeepIds(TileSet current, uint32 savedNextId)
	{
		for (let list in List<Tile>[2](current.tiles, current.retired))
			for (let tile in list)
				if (tile.id < savedNextId && Find(tile.id) == null && FindRetired(tile.id) == null)
				{
					let gone = new Tile();
					gone.id = tile.id; gone.name.Set(tile.name); gone.sheet.Set(tile.sheet); gone.regionId = tile.regionId;
					gone.regionName.Set(tile.regionName); gone.hash = tile.hash; gone.draw = tile.draw;
					gone.collision.CopyFrom(tile.collision);
					InsertById(retired, gone);
				}
		nextId = Math.Max(nextId, savedNextId);
	}
}

/// D9b: the Tilemap Editor's state and commands without UI: one `.ttilemap`, the tile sets it draws from, painting and
/// auto-tiling, layers, tile collision and terrain rules, undo, and bringing references up to date after source pictures
/// change. The window (Editor/src/Tools/TilemapEditorWindow.bf) calls only this; scripts (`TilemapEditorScript.bf`) and
/// `--tilemap-editor-test` drive it headless. See docs/2d-suite/evidence/d9/tilemap-editor.md.
///
/// Every command and every pointer stroke is one undo step. Nothing is written until `Save`. All asset paths are
/// relative to the project.
class TilemapEditorSession
{
	public const int MaxUndo = 128;
	/// Undo snapshots are whole asset texts; the oldest go when they pass this.
	public const int MaxUndoBytes = 64 * 1024 * 1024;
	/// Canvas view pixels per cell.
	public const float MinZoom = 2, MaxZoom = 256;

	class Step
	{
		/// The tile set the text belongs to; empty for the map.
		public String target = new .() ~ delete _;
		public String text = new .() ~ delete _;
	}

	public TileGrid grid = new .() ~ delete _;
	/// The `.ttilemap`; empty when no map is open.
	public String path = new .() ~ delete _;
	/// The tile sets the map draws from and any opened beside them.
	public List<TileSetDoc> docs = new .() ~ DeleteContainerAndItems!(_);
	/// The tile set that tile and terrain commands change; empty: none.
	public String activeSet = new .() ~ delete _;
	/// The layer that painting changes.
	public int layer;
	public TilemapEditorTool tool = .Paint;
	/// The brush: a tile (`brushTile`) or a terrain (`brushTerrain`) of `brushSet`; empty `brushSet`: none.
	public String brushSet = new .() ~ delete _;
	public String brushTerrain = new .() ~ delete _;
	public uint32 brushTile;
	/// What the last import, source update or reference refresh found.
	public List<String> messages = new .() ~ DeleteContainerAndItems!(_);
	/// The last command's message or problem.
	public String status = new .() ~ delete _;

	/// Changes with every change; the window rebuilds its fields from it.
	public int Revision { get; private set; }

	List<Step> mUndo = new .() ~ DeleteContainerAndItems!(_);
	List<Step> mRedo = new .() ~ DeleteContainerAndItems!(_);
	/// The map file's text as last read or written; empty for a map never saved.
	String mSaved = new .() ~ delete _;
	bool mMapDirty;
	/// The terrain of each palette reference, for the running operation.
	Dictionary<uint16, TileTerrain> mMembers = new .() ~ delete _;

	// A pointer stroke.
	bool mDragging, mDragErase;
	TilemapEditorTool mDragTool;
	int32 mStartX, mStartY, mLastX, mLastY;
	String mDragBefore = new .() ~ delete _;
	/// Cells this stroke painted with a tile brush, which auto-tiling leaves alone.
	HashSet<int64> mKept = new .() ~ delete _;

	public int UndoCount => mUndo.Count;
	public int RedoCount => mRedo.Count;
	public bool IsOpen => !path.IsEmpty;
	public bool IsMapDirty => mMapDirty;
	public bool IsDragging => mDragging;

	public bool IsDirty
	{
		get
		{
			if (mMapDirty) return true;
			for (let doc in docs)
				if (doc.dirty) return true;
			return false;
		}
	}

	public TileSetDoc ActiveDoc => activeSet.IsEmpty ? null : FindDoc(activeSet);

	// ---- view (cells, +Y up) ----

	public float zoom = 32;
	/// The cell point shown at the centre of the view.
	public float centerX, centerY;

	/// A cell's height over its width: cells are drawn `zoom` pixels wide and `zoom * Aspect` high.
	public float Aspect => grid.cellSize.y / grid.cellSize.x;

	public Vector2 ViewToCell(float vx, float vy, float viewWidth, float viewHeight) =>
		.(centerX + (vx - viewWidth * 0.5f) / zoom, centerY - (vy - viewHeight * 0.5f) / (zoom * Aspect));

	public Vector2 CellToView(float x, float y, float viewWidth, float viewHeight) =>
		.((x - centerX) * zoom + viewWidth * 0.5f, (centerY - y) * zoom * Aspect + viewHeight * 0.5f);

	public void ZoomAt(float factor, float vx, float vy, float viewWidth, float viewHeight)
	{
		let before = ViewToCell(vx, vy, viewWidth, viewHeight);
		zoom = Math.Clamp(zoom * factor, MinZoom, MaxZoom);
		let after = ViewToCell(vx, vy, viewWidth, viewHeight);
		centerX += before.x - after.x; centerY += before.y - after.y;
	}

	public void Pan(float dx, float dy) { centerX -= dx / zoom; centerY += dy / (zoom * Aspect); }

	/// The inclusive box around every layer's cells; false when the map is empty.
	public bool Bounds(out int32 minX, out int32 minY, out int32 maxX, out int32 maxY)
	{
		minX = minY = int32.MaxValue;
		maxX = maxY = int32.MinValue;
		for (let entry in grid.layers)
			if (entry.Bounds(let x0, let y0, let x1, let y1))
			{
				minX = Math.Min(minX, x0); minY = Math.Min(minY, y0);
				maxX = Math.Max(maxX, x1); maxY = Math.Max(maxY, y1);
			}
		return minX <= maxX;
	}

	/// Shows all cells, or the cells around the origin of an empty map.
	public void Fit(float viewWidth, float viewHeight)
	{
		if (!Bounds(var minX, var minY, var maxX, var maxY))
		{
			minX = minY = -8;
			maxX = maxY = 7;
		}
		let width = maxX - minX + 1, height = maxY - minY + 1;
		zoom = Math.Clamp(Math.Min((viewWidth - 32) / width, (viewHeight - 32) / (height * Aspect)), MinZoom, MaxZoom);
		centerX = minX + width * 0.5f;
		centerY = minY + height * 0.5f;
	}

	// ---- helpers ----

	bool Fail(String error, StringView message)
	{
		error.Set(message);
		status.Set(message);
		return false;
	}

	bool Report(bool ok, String error)
	{
		if (!ok) status.Set(error);
		return ok;
	}

	bool RequireOpen(String error) => IsOpen || Fail(error, "Open or create a tilemap first.");

	bool RequireLayer(String error)
	{
		if (!RequireOpen(error)) return false;
		return (layer >= 0 && layer < grid.layers.Count) || Fail(error, "The tilemap has no such layer.");
	}

	bool RequireSaved(String error) => !IsDirty || Fail(error, "There are unsaved tilemap or tile set changes; save or close them first.");

	/// The project-relative name of an asset: `file` may also be a full path inside the project.
	public bool AssetName(StringView file, StringView fileType, String outName, String error)
	{
		let name = scope String();
		if (Path.IsPathRooted(file))
			Assets.MakeRelative(file, name);
		else
			name.Set(file);
		name.Replace('\\', '/');
		if (!SpriteSheet.IsValidSource(name) || Path.IsPathRooted(name))
			return Fail(error, scope $"'{file}' is not a file inside the project.");
		if (!name.EndsWith(fileType))
			return Fail(error, scope $"'{file}' is not a {fileType} file.");
		outName.Set(name);
		return true;
	}

	static bool ReadAsset(StringView name, String text)
	{
		text.Clear();
		return AssetPack.ReadAllText(Assets.ResolvePath(name, .. scope .()), text) case .Ok;
	}

	static bool AssetExists(StringView name) => AssetPack.Exists(Assets.ResolvePath(name, .. scope .()));

	void ClearMessages() => ClearAndDeleteItems!(messages);
	void Message(StringView text) => messages.Add(new String(text));

	public TileSetDoc FindDoc(StringView name)
	{
		for (let doc in docs)
			if (doc.path == name) return doc;
		return null;
	}

	void DropSteps(StringView target)
	{
		for (let steps in List<Step>[2](mUndo, mRedo))
			for (int i = steps.Count - 1; i >= 0; i--)
				if (steps[i].target == target)
				{
					delete steps[i];
					steps.RemoveAt(i);
				}
	}

	/// The session's copy of a tile set, loaded on first use. A copy without changes follows its file.
	public TileSetDoc Doc(StringView name, String error = null)
	{
		let doc = FindDoc(name);
		let text = scope String();
		if (doc != null)
		{
			if (doc.revision != SpriteAssets.Revision && !doc.dirty)
			{
				doc.revision = SpriteAssets.Revision;
				if (ReadAsset(name, text) && text != doc.saved && doc.set.Parse(text, scope .()))
				{
					doc.saved.Set(text);
					doc.savedNextId = doc.set.nextId;
					DropSteps(doc.path);
					mMembers.Clear();
				}
			}
			return doc;
		}
		if (!ReadAsset(name, text))
		{
			error?.Set(scope $"Could not read {name}.");
			return null;
		}
		let loaded = new TileSetDoc();
		let problem = scope String();
		if (!loaded.set.Parse(text, problem))
		{
			delete loaded;
			error?.Set(scope $"{name}: {problem}");
			return null;
		}
		loaded.path.Set(name);
		loaded.saved.Set(text);
		loaded.savedNextId = loaded.set.nextId;
		loaded.revision = SpriteAssets.Revision;
		docs.Add(loaded);
		return loaded;
	}

	/// Loads or follows the tile sets the palette names, before an operation reads them.
	void SyncDocs()
	{
		for (let entry in grid.palette)
			Doc(entry.set);
		for (let doc in docs)
			Doc(doc.path);
		mMembers.Clear();
	}

	/// Recomputes the dirty state after a change.
	void Touch()
	{
		Revision++;
		mMembers.Clear();
		mMapDirty = IsOpen && grid.ToText(.. scope .()) != mSaved;
		layer = Math.Clamp(layer, 0, Math.Max(grid.layers.Count - 1, 0));
	}

	// ---- undo ----

	static void Trim(List<Step> steps)
	{
		int bytes = 0;
		for (let step in steps) bytes += step.text.Length;
		while (steps.Count > 1 && (steps.Count > MaxUndo || bytes > MaxUndoBytes))
		{
			bytes -= steps[0].text.Length;
			delete steps[0];
			steps.RemoveAt(0);
		}
	}

	/// Records the step that started from `before`; a command that changed nothing leaves no step.
	void Commit(StringView target, StringView before)
	{
		let doc = target.IsEmpty ? null : FindDoc(target);
		let now = scope String();
		if (doc != null)
			doc.set.ToText(now);
		else
			grid.ToText(now);
		doc?.UpdateDirty();
		if (now != before)
		{
			let step = new Step();
			step.target.Set(target);
			step.text.Set(before);
			mUndo.Add(step);
			ClearAndDeleteItems!(mRedo);
			Trim(mUndo);
		}
		Touch();
	}

	/// Runs a map command as one undo step. A command that fails changes nothing.
	bool EditMap(String error, delegate bool() command)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		CancelDrag();
		SyncDocs();
		let before = grid.ToText(.. scope .());
		if (!command())
		{
			grid.Parse(before, scope .());
			Touch();
			return Report(false, error);
		}
		Commit("", before);
		status.Clear();
		return true;
	}

	/// Runs a command on the active tile set as one undo step. A command that fails changes nothing.
	bool EditSet(String error, delegate bool(TileSet) command)
	{
		error.Clear();
		CancelDrag();
		let doc = activeSet.IsEmpty ? null : Doc(activeSet);
		if (doc == null) return Fail(error, "Open or create a tile set first.");
		let before = doc.set.ToText(.. scope .());
		let ok = command(doc.set);
		// A change that could not be saved must not be kept either.
		if (!ok || !scope TileSet().Parse(doc.set.ToText(.. scope .()), error))
		{
			doc.set.Parse(before, scope .());
			Touch();
			return Report(false, error);
		}
		Commit(doc.path, before);
		status.Clear();
		return true;
	}

	bool StepBack(List<Step> from, List<Step> to, StringView what)
	{
		CancelDrag();
		if (from.IsEmpty) { status.Set(scope $"Nothing to {what}."); return false; }
		let step = from.Back;
		let doc = step.target.IsEmpty ? null : FindDoc(step.target);
		if (!step.target.IsEmpty && doc == null) { status.Set(scope $"{step.target} is no longer open."); return false; }
		let now = new String();
		let error = scope String();
		bool ok;
		if (doc != null)
		{
			doc.set.ToText(now);
			let restored = scope TileSet();
			ok = restored.Parse(step.text, error);
			if (ok)
			{
				restored.KeepIds(doc.set, doc.savedNextId);
				ok = doc.set.Parse(restored.ToText(.. scope .()), error);
			}
			if (ok)
			{
				activeSet.Set(doc.path);
				doc.UpdateDirty();
			}
		}
		else
		{
			grid.ToText(now);
			// The picked layer stays picked when the step moves it.
			let selected = scope String();
			if (layer < grid.layers.Count) selected.Set(grid.layers[layer].name);
			ok = grid.Parse(step.text, error);
			if (ok && FindLayer(selected) >= 0) layer = FindLayer(selected);
		}
		if (!ok) { delete now; status.Set(error); return false; }
		step.text.Set(now);
		delete now;
		from.PopBack();
		to.Add(step);
		Touch();
		status.Set(scope $"{what} done.");
		return true;
	}

	public bool Undo() => StepBack(mUndo, mRedo, "undo");
	public bool Redo() => StepBack(mRedo, mUndo, "redo");

	// ---- files ----

	/// Closes the map and the tile sets, dropping unsaved changes.
	public void Close()
	{
		mDragging = false;
		delete grid;
		grid = new TileGrid();
		path.Clear();
		mSaved.Clear();
		ClearAndDeleteItems!(docs);
		activeSet.Clear();
		brushSet.Clear();
		brushTerrain.Clear();
		brushTile = 0;
		layer = 0;
		ClearAndDeleteItems!(mUndo);
		ClearAndDeleteItems!(mRedo);
		ClearMessages();
		status.Clear();
		Touch();
	}

	/// Starts a map with one layer at a path where there is no file yet; Save writes it.
	public bool New(StringView file, String error)
	{
		error.Clear();
		let name = scope String();
		if (!RequireSaved(error) || !AssetName(file, ".ttilemap", name, error)) return false;
		if (AssetExists(name)) return Fail(error, scope $"{name} exists already; open it.");
		Close();
		path.Set(name);
		grid.AddLayer("Ground");
		centerX = centerY = 0;
		Touch();
		status.Set(scope $"New tilemap {name}.");
		return true;
	}

	public bool Open(StringView file, String error)
	{
		error.Clear();
		let name = scope String();
		if (!RequireSaved(error) || !AssetName(file, ".ttilemap", name, error)) return false;
		let text = scope String();
		if (!ReadAsset(name, text)) return Fail(error, scope $"Could not read {name}.");
		let loaded = scope TileGrid();
		if (!loaded.Parse(text, error)) return Report(false, error);
		Close();
		grid.Parse(text, error);
		path.Set(name);
		mSaved.Set(text);
		for (let entry in grid.palette)
		{
			let problem = scope String();
			if (Doc(entry.set, problem) == null && !messages.Contains(problem))
				Message(problem);
			if (activeSet.IsEmpty && FindDoc(entry.set) != null)
				activeSet.Set(entry.set);
		}
		if (Bounds(let minX, let minY, let maxX, let maxY))
		{
			centerX = (minX + maxX + 1) * 0.5f;
			centerY = (minY + maxY + 1) * 0.5f;
		}
		Touch();
		status.Set(messages.IsEmpty ? scope $"Opened {name}." : scope String(messages[0]));
		return true;
	}

	/// Starts a tile set at a path where there is no file yet and makes it the active one.
	public bool NewTileSet(StringView file, String error)
	{
		error.Clear();
		CancelDrag();
		let name = scope String();
		if (!AssetName(file, ".ttileset", name, error)) return false;
		if (FindDoc(name) != null || AssetExists(name)) return Fail(error, scope $"{name} exists already; open it.");
		let doc = new TileSetDoc();
		doc.path.Set(name);
		if (IsOpen) doc.set.cellSize = grid.cellSize;
		doc.revision = SpriteAssets.Revision;
		doc.UpdateDirty();
		docs.Add(doc);
		activeSet.Set(name);
		Touch();
		status.Set(scope $"New tile set {name}.");
		return true;
	}

	public bool OpenTileSet(StringView file, String error)
	{
		error.Clear();
		CancelDrag();
		let name = scope String();
		if (!AssetName(file, ".ttileset", name, error)) return false;
		if (Doc(name, error) == null) return Report(false, error);
		activeSet.Set(name);
		Touch();
		status.Set(scope $"Tile set {name}.");
		return true;
	}

	/// A sheet as the session knows it: the reimported text when there is one.
	public static bool LoadSheet(TileSetDoc doc, StringView name, SpriteSheet sheet, String error)
	{
		if (let pending = doc.Pending(name))
			return sheet.Parse(pending.next, error);
		return sheet.Load(Assets.ResolvePath(name, .. scope .()), error);
	}

	/// The path of a sheet relative to the tile set's folder, which it must be inside.
	static bool SheetInSet(StringView setPath, StringView sheetName, String outRelative)
	{
		let folder = TileSet.SheetPath(setPath, "", .. scope .());
		if (!sheetName.StartsWith(folder)) return false;
		outRelative.Append(sheetName.Substring(folder.Length));
		return true;
	}

	/// Adds a tile for every region of a sheet the active tile set does not use yet, and brings the others up to date.
	public bool ImportSheet(StringView file, String error)
	{
		error.Clear();
		let name = scope String();
		if (!AssetName(file, ".tsprites", name, error)) return false;
		return EditSet(error, scope [&] (set) =>
			{
				let relative = scope String();
				if (!SheetInSet(activeSet, name, relative))
					return Fail(error, scope $"{name} is not inside the folder of the tile set {activeSet}.");
				let sheet = scope SpriteSheet();
				if (!LoadSheet(FindDoc(activeSet), name, sheet, error)) return false;
				let report = scope TileImportReport();
				if (!set.Import(relative, sheet, report, error)) return false;
				ClearMessages();
				for (let message in report.messages) Message(message);
				Message(scope $"Imported {name}: {report.added} added, {report.changed} changed, {report.unresolved} unresolved.");
				return true;
			});
	}

	/// True when `text` still is what is on disk (or, for a new file, there is no file).
	bool Unchanged(StringView name, StringView text, String error)
	{
		let now = scope String();
		if (text.IsEmpty)
			return !AssetExists(name) || Fail(error, scope $"{name} was created by something else; nothing was saved.");
		if (!ReadAsset(name, now))
			return Fail(error, scope $"{name} was moved or deleted; nothing was saved.");
		return now == text || Fail(error, scope $"{name} changed on disk since it was read; nothing was saved. Close and open it again.");
	}

	/// Writes the reimported sheets, the changed tile sets and the map, in that order, so nothing on disk ever refers to
	/// something not written. Refuses, writing nothing, when one of those files changed since it was read.
	public bool Save(String error)
	{
		error.Clear();
		CancelDrag();
		if (!IsOpen && docs.IsEmpty) return RequireOpen(error);
		for (let doc in docs)
		{
			if (!doc.dirty) continue;
			if (!Unchanged(doc.path, doc.saved, error)) return false;
			for (let pending in doc.sheets)
				if (!Unchanged(pending.path, pending.disk, error)) return false;
		}
		if (mMapDirty && !Unchanged(path, mSaved, error)) return false;
		int written = 0;
		for (let doc in docs)
		{
			if (!doc.dirty) continue;
			while (!doc.sheets.IsEmpty)
			{
				let pending = doc.sheets[0];
				let sheet = scope SpriteSheet();
				if (!sheet.Parse(pending.next, error) || !sheet.Save(Assets.ResolvePath(pending.path, .. scope .()), error))
					return Report(false, error);
				// Another tile set may have reimported the same sheet from the same file.
				for (let other in docs)
					if (other != doc)
						if (let same = other.Pending(pending.path))
							if (same.next == pending.next)
								same.disk.Set(pending.next);
				written++;
				doc.sheets.RemoveAt(0);
				delete pending;
			}
			let text = doc.set.ToText(.. scope .());
			if (text != doc.saved)
			{
				if (!doc.set.Save(Assets.ResolvePath(doc.path, .. scope .()), error)) return Report(false, error);
				doc.saved.Set(text);
				doc.savedNextId = Math.Max(doc.savedNextId, doc.set.nextId);
				written++;
			}
			doc.dirty = false;
		}
		if (mMapDirty)
		{
			grid.Compact();
			if (!grid.Save(Assets.ResolvePath(path, .. scope .()), error)) return Report(false, error);
			mSaved.Clear();
			grid.ToText(mSaved);
			written++;
		}
		for (let doc in docs)
			doc.revision = SpriteAssets.Revision;
		Touch();
		status.Set(written == 0 ? "Nothing to save." : scope $"Saved {written} file(s).");
		return true;
	}

	// ---- brush ----

	/// Paints with a tile; a removed tile that redirects picks its replacement.
	public bool SetBrushTile(StringView set, uint32 id, String error)
	{
		error.Clear();
		let doc = Doc(set, error);
		if (doc == null) return Report(false, error);
		let tile = doc.set.Live(id);
		if (tile == null) return Fail(error, scope $"{set} has no tile {id}.");
		brushSet.Set(doc.path);
		brushTile = tile.id;
		brushTerrain.Clear();
		activeSet.Set(doc.path);
		return true;
	}

	/// Paints with a terrain, whose rules choose each cell's tile.
	public bool SetBrushTerrain(StringView set, StringView name, String error)
	{
		error.Clear();
		let doc = Doc(set, error);
		if (doc == null) return Report(false, error);
		let terrain = doc.set.FindTerrain(name);
		if (terrain == null) return Fail(error, scope $"{set} has no terrain '{name}'.");
		brushTerrain.Set(name);
		brushSet.Set(doc.path);
		brushTile = 0;
		activeSet.Set(doc.path);
		return true;
	}

	/// The brush's palette reference (a terrain's is its all-neighbours tile) and its terrain, when it paints one.
	bool BrushRef(out uint16 reference, out TileTerrain terrain, String error)
	{
		reference = 0;
		terrain = null;
		if (brushSet.IsEmpty) return Fail(error, "Pick a tile or terrain to paint with.");
		let doc = Doc(brushSet, error);
		if (doc == null) return false;
		var id = brushTile;
		if (!brushTerrain.IsEmpty)
		{
			terrain = doc.set.FindTerrain(brushTerrain);
			if (terrain == null) return Fail(error, scope $"{brushSet} has no terrain '{brushTerrain}'.");
			id = Choose(doc.set, terrain, TileNeighbors.Normalize(terrain.mode, 255));
			if (id == 0) return Fail(error, scope $"Terrain '{brushTerrain}' has no usable rules.");
		}
		let tile = doc.set.Live(id);
		if (tile == null) return Fail(error, scope $"{brushSet} has no tile {id}.");
		reference = grid.Ref(doc.path, tile.id, tile.name);
		return reference != 0 || Fail(error, "The map's tile palette is full.");
	}

	static uint32 Choose(TileSet set, TileTerrain terrain, uint8 mask) => terrain.Pick(mask, scope (id) => set.Live(id) != null);

	// ---- auto-tiling ----

	/// The terrain a cell's tile belongs to; null for empty cells and plain tiles.
	TileTerrain Member(uint16 reference)
	{
		if (reference == 0) return null;
		if (mMembers.TryGetValue(reference, let cached)) return cached;
		TileTerrain result = null;
		if (let entry = grid.TileOf(reference))
			if (let doc = FindDoc(entry.set))
				result = doc.set.TerrainOf(entry.id);
		mMembers[reference] = result;
		return result;
	}

	/// Gives a terrain cell the tile its neighbours of the same terrain call for.
	bool Retile(int32 x, int32 y)
	{
		let terrain = Member(grid.Get(layer, x, y));
		if (terrain == null) return true;
		uint8 mask = 0;
		for (int i < 8)
		{
			let offset = TileNeighbors.Offsets[i];
			if (Member(grid.Get(layer, x + offset.x, y + offset.y)) == terrain)
				mask |= (uint8)(1 << i);
		}
		for (let doc in docs)
		{
			if (!doc.set.terrains.Contains(terrain)) continue;
			let id = Choose(doc.set, terrain, TileNeighbors.Normalize(terrain.mode, mask));
			if (id == 0) return true;
			let tile = doc.set.Live(id);
			let reference = grid.Ref(doc.path, tile.id, tile.name);
			if (reference == 0) return false;
			grid.Set(layer, x, y, reference);
			break;
		}
		return true;
	}

	/// Writes cells of the active layer with a palette reference (0 empties them) and re-picks the terrain cells that
	/// are affected: with a terrain brush the painted ones, and always the neighbours of cells that joined or left a
	/// terrain. Cells painted with a tile brush keep that tile.
	bool Write(List<(int32 x, int32 y)> cells, uint16 reference, bool terrainBrush, String error)
	{
		let changed = scope List<(int32 x, int32 y)>();
		let retile = scope List<(int32 x, int32 y)>();
		let queued = scope HashSet<int64>();
		for (let cell in cells)
		{
			if (!TileGrid.InRange(cell.x, cell.y))
				return Fail(error, scope $"Cell {cell.x} {cell.y} is out of range.");
			let old = grid.Get(layer, cell.x, cell.y);
			let before = Member(old);
			if (old != reference && !grid.Set(layer, cell.x, cell.y, reference))
				return Fail(error, scope $"A tilemap holds at most {TileGrid.MaxCells} cells.");
			if (before != Member(reference))
				changed.Add(cell);
			let key = TileGrid.ChunkKey(cell.x, cell.y);
			if (terrainBrush)
			{
				mKept.Remove(key);
				if (queued.Add(key)) retile.Add(cell);
			}
			else if (reference != 0)
				mKept.Add(key);
			else
				mKept.Remove(key);
		}
		for (let cell in changed)
			for (let offset in TileNeighbors.Offsets)
			{
				let x = cell.x + offset.x, y = cell.y + offset.y;
				let key = TileGrid.ChunkKey(x, y);
				if (TileGrid.InRange(x, y) && !mKept.Contains(key) && queued.Add(key))
					retile.Add((x, y));
			}
		for (let cell in retile)
			if (!Retile(cell.x, cell.y))
				return Fail(error, "The map's tile palette is full.");
		return true;
	}

	bool Apply(List<(int32 x, int32 y)> cells, bool erase, String error)
	{
		uint16 reference = 0;
		TileTerrain terrain = null;
		if (!erase && !BrushRef(out reference, out terrain, error)) return false;
		return Write(cells, reference, terrain != null, error);
	}

	static bool Area(ref int32 x0, ref int32 y0, ref int32 x1, ref int32 y1)
	{
		if (x0 > x1) Swap!(x0, x1);
		if (y0 > y1) Swap!(y0, y1);
		return TileGrid.InRange(x0, y0) && TileGrid.InRange(x1, y1) &&
			(int64)(x1 - x0 + 1) * (int64)(y1 - y0 + 1) <= TileGrid.MaxCells;
	}

	bool RectCells(int32 ax, int32 ay, int32 bx, int32 by, List<(int32 x, int32 y)> cells, String error)
	{
		var x0 = ax, y0 = ay, x1 = bx, y1 = by;
		if (!Area(ref x0, ref y0, ref x1, ref y1))
			return Fail(error, scope $"The rectangle must be in range and hold at most {TileGrid.MaxCells} cells.");
		for (int32 y = y0; y <= y1; y++)
			for (int32 x = x0; x <= x1; x++)
				cells.Add((x, y));
		return true;
	}

	/// The 4-connected region like the start cell: the same terrain, else the same tile. Empty space is only filled
	/// inside the box around the layer's cells.
	bool Region(int32 startX, int32 startY, List<(int32 x, int32 y)> cells, String error)
	{
		if (!TileGrid.InRange(startX, startY)) return Fail(error, "The cell is out of range.");
		let source = grid.Get(layer, startX, startY);
		let terrain = Member(source);
		int32 minX = -TileGrid.MaxCoordinate, minY = -TileGrid.MaxCoordinate, maxX = TileGrid.MaxCoordinate, maxY = TileGrid.MaxCoordinate;
		if (source == 0 && (!grid.layers[layer].Bounds(out minX, out minY, out maxX, out maxY) ||
			startX < minX || startX > maxX || startY < minY || startY > maxY))
			return Fail(error, "Empty space can only be filled inside the layer's tiles; use a rectangle.");
		let seen = scope HashSet<int64>();
		seen.Add(TileGrid.ChunkKey(startX, startY));
		cells.Add((startX, startY));
		for (int next = 0; next < cells.Count; next++)
		{
			let cell = cells[next];
			for (int side = 0; side < 8; side += 2)
			{
				let x = cell.x + TileNeighbors.Offsets[side].x, y = cell.y + TileNeighbors.Offsets[side].y;
				if (x < minX || x > maxX || y < minY || y > maxY) continue;
				let reference = grid.Get(layer, x, y);
				if (terrain != null ? Member(reference) != terrain : reference != source) continue;
				if (!seen.Add(TileGrid.ChunkKey(x, y))) continue;
				if (cells.Count >= TileGrid.MaxCells)
					return Fail(error, scope $"The region is larger than {TileGrid.MaxCells} cells.");
				cells.Add((x, y));
			}
		}
		return true;
	}

	// ---- painting commands (each one undo step, on the active layer) ----

	public bool PaintCells(Span<(int32 x, int32 y)> cells, bool erase, String error)
	{
		let list = scope List<(int32 x, int32 y)>();
		list.AddRange(cells);
		return EditMap(error, scope [&] () =>
			{
				mKept.Clear();
				return RequireLayer(error) && Apply(list, erase, error);
			});
	}

	public bool Rectangle(int32 x0, int32 y0, int32 x1, int32 y1, bool erase, String error) => EditMap(error, scope [&] () =>
		{
			mKept.Clear();
			let cells = scope List<(int32 x, int32 y)>();
			return RequireLayer(error) && RectCells(x0, y0, x1, y1, cells, error) && Apply(cells, erase, error);
		});

	public bool Fill(int32 x, int32 y, bool erase, String error) => EditMap(error, scope [&] () =>
		{
			mKept.Clear();
			let cells = scope List<(int32 x, int32 y)>();
			return RequireLayer(error) && Region(x, y, cells, error) && Apply(cells, erase, error);
		});

	/// Re-picks every terrain tile in a rectangle, e.g. after changing rules. A tile no rule names any more is no longer
	/// part of its terrain, so its cells stay until painted with the terrain again.
	public bool Autotile(int32 x0, int32 y0, int32 x1, int32 y1, String error) => EditMap(error, scope [&] () =>
		{
			let cells = scope List<(int32 x, int32 y)>();
			if (!RequireLayer(error) || !RectCells(x0, y0, x1, y1, cells, error)) return false;
			for (let cell in cells)
				if (!Retile(cell.x, cell.y))
					return Fail(error, "The map's tile palette is full.");
			return true;
		});

	/// Makes the tile in a cell of the active layer the brush.
	public bool PickAt(int32 x, int32 y, String error)
	{
		error.Clear();
		if (!RequireLayer(error)) return false;
		let entry = grid.TileOf(grid.Get(layer, x, y));
		if (entry == null) return Fail(error, "The cell is empty.");
		return SetBrushTile(scope String(entry.set), entry.id, error);
	}

	// ---- pointer, in cell coordinates ----

	/// Starts a stroke with the current tool; `erase` empties cells instead (the secondary button). A stroke is one undo
	/// step.
	public bool PointerDown(int32 x, int32 y, bool erase, String error)
	{
		error.Clear();
		CancelDrag();
		if (!RequireLayer(error)) return false;
		switch (tool)
		{
		case .Pick: return PickAt(x, y, error);
		case .Fill: return Fill(x, y, erase, error);
		default:
		}
		SyncDocs();
		mDragging = true;
		mDragTool = tool;
		mDragErase = erase || tool == .Erase;
		mStartX = mLastX = x;
		mStartY = mLastY = y;
		mDragBefore.Clear();
		grid.ToText(mDragBefore);
		mKept.Clear();
		if (mDragTool == .Rectangle) return true;
		return StrokeCells(x, y, error);
	}

	/// Paints the cells on the line from the last point to this one.
	bool StrokeCells(int32 x, int32 y, String error)
	{
		let cells = scope List<(int32 x, int32 y)>();
		var atX = (int64)mLastX, atY = (int64)mLastY;
		let dx = Math.Abs((int64)x - atX), dy = -Math.Abs((int64)y - atY);
		let sx = x > atX ? 1 : -1, sy = y > atY ? 1 : -1;
		var slack = dx + dy;
		if (!TileGrid.InRange(x, y) || dx > 4096 || -dy > 4096)
		{
			atX = x;
			atY = y;
		}
		while (true)
		{
			cells.Add(((int32)atX, (int32)atY));
			if (atX == x && atY == y) break;
			let twice = slack * 2;
			if (twice >= dy) { slack += dy; atX += sx; }
			if (twice <= dx) { slack += dx; atY += sy; }
		}
		mLastX = x;
		mLastY = y;
		if (!Apply(cells, mDragErase, error))
		{
			let problem = scope String(error);
			CancelDrag();
			return Fail(error, problem);
		}
		Revision++;
		mMapDirty = true;
		return true;
	}

	public bool PointerMove(int32 x, int32 y, String error)
	{
		error.Clear();
		if (!mDragging || (x == mLastX && y == mLastY)) return true;
		if (mDragTool != .Rectangle) return StrokeCells(x, y, error);
		mLastX = x;
		mLastY = y;
		return true;
	}

	public bool PointerUp(int32 x, int32 y, String error)
	{
		if (!PointerMove(x, y, error)) return false;
		if (!mDragging) return true;
		if (mDragTool == .Rectangle)
		{
			let cells = scope List<(int32 x, int32 y)>();
			if (!RectCells(mStartX, mStartY, mLastX, mLastY, cells, error) || !Apply(cells, mDragErase, error))
			{
				let problem = scope String(error);
				CancelDrag();
				return Fail(error, problem);
			}
		}
		mDragging = false;
		Commit("", mDragBefore);
		return true;
	}

	/// The rectangle being dragged out, as its corners.
	public bool DragRect(out int32 x0, out int32 y0, out int32 x1, out int32 y1)
	{
		x0 = Math.Min(mStartX, mLastX); y0 = Math.Min(mStartY, mLastY);
		x1 = Math.Max(mStartX, mLastX); y1 = Math.Max(mStartY, mLastY);
		return mDragging && mDragTool == .Rectangle;
	}

	/// Abandons a stroke, putting its cells back.
	public void CancelDrag()
	{
		if (!mDragging) return;
		mDragging = false;
		grid.Parse(mDragBefore, scope .());
		Touch();
	}

	// ---- map and layers ----

	public bool SetCellSize(Vector2 size, String error) => EditMap(error, scope [&] () =>
		{
			if (!TileGrid.ValidCellSize(size))
				return Fail(error, scope $"The cell size must be positive and at most {TileGrid.MaxCellSize} metres.");
			grid.cellSize = size;
			return true;
		});

	public int FindLayer(StringView name)
	{
		for (int i < grid.layers.Count)
			if (grid.layers[i].name == name) return i;
		return -1;
	}

	bool CheckLayer(int index, String error) => (index >= 0 && index < grid.layers.Count) || Fail(error, "The tilemap has no such layer.");

	bool CheckLayerName(StringView name, int owner, String error)
	{
		if (!SpriteSheet.IsValidName(name)) return Fail(error, scope $"'{name}' is not a usable layer name.");
		let other = FindLayer(name);
		return other < 0 || other == owner || Fail(error, scope $"There is already a layer '{name}'.");
	}

	public bool SelectLayer(int index, String error)
	{
		error.Clear();
		CancelDrag();
		if (!RequireOpen(error) || !CheckLayer(index, error)) return false;
		layer = index;
		return true;
	}

	/// Adds a layer above the others, sorted above them, and picks it.
	public bool AddLayer(StringView name, String error)
	{
		let chosen = scope String(name);
		return EditMap(error, scope [&] () =>
			{
				if (!CheckLayerName(chosen, -1, error)) return false;
				let below = grid.layers.IsEmpty ? null : grid.layers.Back;
				let added = grid.AddLayer(chosen);
				if (added == null) return Fail(error, scope $"A tilemap holds at most {TileGrid.MaxLayers} layers.");
				if (below != null)
				{
					added.sortingLayer = below.sortingLayer;
					added.sortingOrder = below.sortingOrder < int32.MaxValue ? below.sortingOrder + 1 : below.sortingOrder;
				}
				layer = grid.layers.Count - 1;
				return true;
			});
	}

	public bool RemoveLayer(int index, String error) => EditMap(error, scope [&] () =>
		{
			if (!CheckLayer(index, error)) return false;
			if (grid.layers.Count == 1) return Fail(error, "A tilemap keeps at least one layer.");
			grid.RemoveLayer(index);
			if (layer > index) layer--;
			return true;
		});

	public bool RenameLayer(int index, StringView name, String error)
	{
		let chosen = scope String(name);
		return EditMap(error, scope [&] () =>
			{
				if (!CheckLayer(index, error) || !CheckLayerName(chosen, index, error)) return false;
				grid.layers[index].name.Set(chosen);
				return true;
			});
	}

	/// Moves a layer in the list (the bottom one is drawn first among equal sorting values).
	public bool MoveLayer(int from, int to, String error) => EditMap(error, scope [&] () =>
		{
			if (!CheckLayer(from, error) || !CheckLayer(to, error)) return false;
			let selected = grid.layers[layer];
			let moved = grid.layers[from];
			grid.layers.RemoveAt(from);
			grid.layers.Insert(to, moved);
			layer = grid.layers.IndexOf(selected);
			return true;
		});

	public bool SetLayer(int index, int32 sortingLayer, int32 sortingOrder, bool visible, bool collision, Color color, String error) =>
		EditMap(error, scope [&] () =>
		{
			if (!CheckLayer(index, error)) return false;
			if (!color.r.IsFinite || !color.g.IsFinite || !color.b.IsFinite || !color.a.IsFinite)
				return Fail(error, "The layer colour must be finite.");
			let target = grid.layers[index];
			target.sortingLayer = sortingLayer;
			target.sortingOrder = sortingOrder;
			target.visible = visible;
			target.collision = collision;
			target.color = color;
			return true;
		});

	// ---- tiles of the active tile set (rules and collision) ----

	public bool SetTileSetCellSize(Vector2 size, String error) => EditSet(error, scope [&] (set) => set.SetCellSize(size, error));

	public bool RenameTile(uint32 id, StringView name, String error)
	{
		let chosen = scope String(name);
		return EditSet(error, scope [&] (set) => set.Rename(id, chosen, error));
	}

	public bool SetTileDraw(uint32 id, TileDrawMode draw, String error) => EditSet(error, scope [&] (set) => set.SetDrawMode(id, draw, error));

	public bool SetTileCollision(uint32 id, TileCollision collision, String error) =>
		EditSet(error, scope [&] (set) => set.SetCollision(id, collision, error));

	public bool RemoveTile(uint32 id, String error) => EditSet(error, scope [&] (set) => set.Remove(id, error));
	public bool RestoreTile(uint32 id, String error) => EditSet(error, scope [&] (set) => set.Restore(id, error));
	public bool RemapTile(uint32 removed, uint32 replacement, String error) =>
		EditSet(error, scope [&] (set) => set.Remap(removed, replacement, error));

	public bool AddTerrain(StringView name, TileTerrainMode mode, String error)
	{
		let chosen = scope String(name);
		return EditSet(error, scope [&] (set) => set.AddTerrain(chosen, mode, error));
	}

	public bool RemoveTerrain(StringView name, String error)
	{
		let chosen = scope String(name);
		if (!EditSet(error, scope [&] (set) => set.RemoveTerrain(chosen, error))) return false;
		if (brushSet == activeSet && brushTerrain == chosen)
		{
			brushSet.Clear();
			brushTerrain.Clear();
		}
		return true;
	}

	public bool SetRule(StringView terrain, uint8 mask, uint32 tile, String error)
	{
		let chosen = scope String(terrain);
		return EditSet(error, scope [&] (set) => set.SetRule(chosen, mask, tile, error));
	}

	public bool ClearRule(StringView terrain, uint8 mask, String error)
	{
		let chosen = scope String(terrain);
		return EditSet(error, scope [&] (set) => set.ClearRule(chosen, mask, error));
	}

	// ---- references ----

	/// Moves every cell showing one tile to another, in all layers.
	public bool ReplaceTile(StringView fromSet, uint32 fromId, StringView toSet, uint32 toId, String error)
	{
		let source = scope String(fromSet);
		let target = scope String(toSet);
		return EditMap(error, scope [&] () =>
			{
				let doc = Doc(target, error);
				if (doc == null) return false;
				let tile = doc.set.Live(toId);
				if (tile == null) return Fail(error, scope $"{target} has no tile {toId}.");
				let from = scope List<uint16>();
				for (int i < grid.palette.Count)
					if (grid.palette[i].id == fromId && grid.palette[i].set == source)
						from.Add((uint16)(i + 1));
				if (from.IsEmpty) return Fail(error, scope $"The map does not use tile {fromId} of {source}.");
				let to = grid.Ref(doc.path, tile.id, tile.name);
				if (to == 0) return Fail(error, "The map's tile palette is full.");
				for (let list in grid.layers)
					for (let chunk in list.chunks.Values)
						for (var reference in ref chunk.cells)
							if (from.Contains(reference))
								reference = to;
				grid.Compact();
				return true;
			});
	}

	/// Brings the map's tile references up to date with its tile sets: renamed tiles take their new names, removed ones
	/// with a replacement move to it, and entries that cannot be resolved stay as they are and are reported. Adds to
	/// `messages`.
	void RefreshPalette(String error)
	{
		let counts = scope int[grid.palette.Count + 1];
		grid.CountRefs(counts);
		let resolution = scope TileResolution();
		for (int i < grid.palette.Count)
		{
			let entry = grid.palette[i];
			if (counts[i + 1] == 0) continue;
			let problem = scope String();
			let doc = Doc(entry.set, problem);
			if (doc == null)
			{
				Message(scope $"{counts[i + 1]} cell(s) keep tile {entry.id} '{entry.name}': {problem}");
				continue;
			}
			doc.set.Resolve(entry.id, entry.name, resolution);
			if (resolution.tile == null)
			{
				Message(scope $"{counts[i + 1]} cell(s) keep an unresolved tile: {entry.set}: {resolution.message}");
				continue;
			}
			if (!resolution.message.IsEmpty)
				Message(scope $"{entry.set}: {resolution.message}");
			entry.id = resolution.tile.id;
			entry.name.Set(resolution.tile.name);
		}
		grid.Compact();
	}

	public bool RefreshReferences(String error) => EditMap(error, scope [&] () =>
		{
			ClearMessages();
			RefreshPalette(error);
			status.Clear();
			return true;
		});

	/// Whether reading the picture again would change what a sheet says about it.
	static bool Differs(SpriteSheet before, SpriteSheet after)
	{
		if (before.width != after.width || before.height != after.height || before.regions.Count != after.regions.Count)
			return true;
		for (let region in before.regions)
		{
			let now = after.Find(region.id);
			if (now == null || now.rect.x != region.rect.x || now.rect.y != region.rect.y || now.rect.width != region.rect.width ||
				now.rect.height != region.rect.height || (region.hash != 0 && now.hash != region.hash))
				return true;
		}
		return false;
	}

	/// The sheets the live tiles of a set use, as project paths with their paths inside the set.
	static void UsedSheets(TileSetDoc doc, List<(String name, StringView relative)> outSheets)
	{
		let seen = scope HashSet<StringView>();
		for (let tile in doc.set.tiles)
			if (seen.Add(tile.sheet))
				outSheets.Add((TileSet.SheetPath(doc.path, tile.sheet, .. new .()), tile.sheet));
	}

	/// After source pictures changed: reads them again into their sheets (keeping region IDs), brings every open tile set
	/// up to date (with `importNew`, adding tiles for new regions) and then the map's references. Tile IDs, cells,
	/// collision and rules are kept; what cannot be resolved is reported in `messages`. Nothing is written until `Save`.
	public bool UpdateSources(bool importNew, String error)
	{
		error.Clear();
		CancelDrag();
		if (!IsOpen && docs.IsEmpty) return RequireOpen(error);
		SyncDocs();
		ClearMessages();
		int reread = 0;
		for (let doc in docs)
		{
			let used = scope List<(String name, StringView relative)>();
			defer { for (let sheet in used) delete sheet.name; }
			UsedSheets(doc, used);
			let before = doc.set.ToText(.. scope .());
			// The views into tile sheet paths stay valid: refreshing never replaces a tile's sheet.
			for (let (name, relative) in used)
			{
				let sheet = scope SpriteSheet();
				let problem = scope String();
				let disk = scope String();
				var pending = doc.Pending(name);
				if (pending != null)
					disk.Set(pending.disk);
				else if (!ReadAsset(name, disk))
				{
					Message(scope $"Could not read the sheet {name}.");
					continue;
				}
				if (!sheet.Parse(pending != null ? pending.next : disk, problem))
				{
					Message(scope $"{name}: {problem}");
					continue;
				}
				let old = scope SpriteSheet();
				old.Parse(sheet.ToText(.. scope .()), scope .());
				let report = scope SpriteImportReport();
				if (!SpriteSlicer.Reimport(sheet, Assets.ResolvePath(name, .. scope .()), report, problem) ||
					!scope SpriteSheet().Parse(sheet.ToText(.. scope .()), problem))
				{
					Message(scope $"{name}: {problem}");
					continue;
				}
				if (Differs(old, sheet))
				{
					if (pending == null)
					{
						pending = new TilePendingSheet();
						pending.path.Set(name);
						pending.disk.Set(disk);
						doc.sheets.Add(pending);
					}
					pending.next.Clear();
					sheet.ToText(pending.next);
					reread++;
					Message(scope $"{name}: the picture changed ({report.kept} kept, {report.moved} moved, {report.changed} changed, {report.added} added, {report.removed} removed regions).");
				}
				else
					// Keep what the pending text already says.
					sheet.Parse(pending != null ? pending.next : disk, problem);
				let found = scope TileImportReport();
				if (importNew)
				{
					if (!doc.set.Import(relative, sheet, found, problem))
						Message(scope $"{doc.path}: {problem}");
				}
				else
					doc.set.Refresh(relative, sheet, found);
				for (let message in found.messages)
					Message(scope $"{doc.path}: {message}");
				if (found.added > 0)
					Message(scope $"{doc.path}: {found.added} tile(s) added.");
			}
			Commit(doc.path, before);
		}
		if (IsOpen)
		{
			SyncDocs();
			let before = grid.ToText(.. scope .());
			RefreshPalette(error);
			Commit("", before);
		}
		status.Set(scope $"Sources updated: {reread} sheet(s) changed.");
		return true;
	}

	/// Appends one line per problem that needs the author: tile sets that cannot be read, their tiles' and terrains'
	/// problems, pictures changed since import, and map cells that do not resolve. Changes nothing.
	public void Diagnose(List<String> outMessages)
	{
		SyncDocs();
		for (let doc in docs)
		{
			let found = scope List<String>();
			defer { ClearAndDeleteItems!(found); }
			doc.set.Diagnose(Assets.ResolvePath(doc.path, .. scope .()), found, scope (relative, text) =>
				{
					let pending = doc.Pending(TileSet.SheetPath(doc.path, relative, .. scope .()));
					if (pending == null) return false;
					text.Set(pending.next);
					return true;
				});
			for (let message in found)
				outMessages.Add(new $"{doc.path}: {message}");
			let used = scope List<(String name, StringView relative)>();
			defer { for (let sheet in used) delete sheet.name; }
			UsedSheets(doc, used);
			for (let (name, relative) in used)
			{
				let sheet = scope SpriteSheet();
				let now = scope SpriteSheet();
				if (!LoadSheet(doc, name, sheet, scope .()) || !LoadSheet(doc, name, now, scope .())) continue;
				let problem = scope String();
				if (!SpriteSlicer.Reimport(now, Assets.ResolvePath(name, .. scope .()), scope .(), problem))
					outMessages.Add(new $"{name}: {problem}");
				else if (Differs(sheet, now))
					outMessages.Add(new $"{name}: the picture changed since it was imported; update sources.");
			}
		}
		if (!IsOpen) return;
		let counts = scope int[grid.palette.Count + 1];
		grid.CountRefs(counts);
		let resolution = scope TileResolution();
		for (int i < grid.palette.Count)
		{
			let entry = grid.palette[i];
			if (counts[i + 1] == 0) continue;
			let problem = scope String();
			let doc = Doc(entry.set, problem);
			if (doc == null)
			{
				outMessages.Add(new $"{path}: {counts[i + 1]} cell(s): {problem}");
				continue;
			}
			doc.set.Resolve(entry.id, entry.name, resolution);
			if (resolution.status != .Ok)
				outMessages.Add(new $"{path}: {counts[i + 1]} cell(s): {resolution.message}");
		}
	}
}
