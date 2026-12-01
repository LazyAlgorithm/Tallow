using System;
using System.IO;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The Tilemap Editor tab (D9b): paints a `.ttilemap` and edits the tile sets it draws from (Engine/src/Sprites).
/// Tools, layers and map settings on the left; the map in the middle; the palette, the picked tile with its collision,
/// terrain rules and references on the right. Every command goes through `TilemapEditorSession`, which
/// `--tilemap-editor-test` drives headless. Opened from the Project panel (double-click a `.ttilemap` or `.ttileset`)
/// or Window > Tilemap Editor.
extension EditorApp
{
	enum TilemapPathAction { None, NewMap, OpenMap, NewTileSet, OpenTileSet, ImportSheet }
	enum TilemapUnsavedAction { None, NewMap, OpenMap, CloseMap, CloseWindow }

	/// What the canvas and the palette draw a tile as.
	struct TilemapLook
	{
		public bool valid;
		public uint16 texture;
		public ImGui.Vec2 uv0, uv1;
		/// The picture's place in cells, from the cell's centre, +Y up.
		public Vector2 min, size;
	}

	/// The most tiles (and collision outlines) one frame draws, within what one draw list holds.
	const int TilemapDrawLimit = 12000;
	static TilemapEditorTool[5] sTilemapTools = .(.Paint, .Erase, .Rectangle, .Fill, .Pick);

	TilemapEditorSession mTilemap ~ delete _;
	bool mShowTilemap;
	bool mDockTilemap;
	bool mTilemapFocus;
	bool mTilemapFocused;
	int64 mTilemapFocusAfter = 5;
	int mTilemapFitFrames = 30; // refits while a newly docked tab settles to its size
	bool mTilemapPanning;
	int32 mTilemapButton = -1; // the mouse button of the running stroke
	ImGui.Vec2 mTilemapLastMouse;
	int32 mTilemapCursorX, mTilemapCursorY;
	bool mTilemapCursorOn;
	bool mTilemapGridLines = true, mTilemapShowCollision;
	// the pictures tiles draw from, and the looks worked out from them
	Dictionary<String, SpriteSheet> mTilemapSheets = new .() ~ DeleteDictionaryAndKeysAndValues!(_);
	Dictionary<int64, TilemapLook> mTilemapTileLooks = new .() ~ delete _;
	Dictionary<uint16, TilemapLook> mTilemapCellLooks = new .() ~ delete _;
	int mTilemapSheetStamp, mTilemapLookStamp;
	// the picked tile and terrain of the active tile set
	uint32 mTilemapTile;
	String mTilemapTerrain = new .() ~ delete _;
	// edit fields, refilled from the session while no widget is held
	String mTilemapLayerName = new .() ~ delete _;
	String mTilemapNewLayer = new .() ~ delete _;
	String mTilemapNewTerrain = new .() ~ delete _;
	String mTilemapTileName = new .() ~ delete _;
	TileCollision mTilemapCollision = new .() ~ delete _;
	List<Vector2> mTilemapOutline = new .() ~ delete _;
	int32 mTilemapSortingLayer, mTilemapSortingOrder;
	Color mTilemapLayerColor;
	float[2] mTilemapCell, mTilemapSetCell;
	List<String> mTilemapProblems = new .() ~ DeleteContainerAndItems!(_);
	bool mTilemapChecked;
	// dialogs
	bool mTilemapOpenPath, mTilemapOpenUnsaved;
	TilemapPathAction mTilemapPathAction;
	String mTilemapPathText = new .() ~ delete _;
	TilemapUnsavedAction mTilemapUnsavedAction;
	String mTilemapPendingPath = new .() ~ delete _;

	TilemapEditorSession TilemapSession => mTilemap ?? (mTilemap = new .());

	void ShowTilemapEditor()
	{
		mShowTilemap = true;
		mDockTilemap = true;
		mTilemapFocus = true;
	}

	void TilemapLog(bool ok, String error)
	{
		if (!ok) Log.Error(error);
	}

	/// Opens a `.ttilemap`. With unsaved changes in the open one, asks first.
	void OpenTilemap(StringView path)
	{
		let s = TilemapSession;
		ShowTilemapEditor();
		let name = scope String();
		let error = scope String();
		if (!s.AssetName(path, ".ttilemap", name, error)) { Log.Error(error); return; }
		if (s.path == name) return;
		if (AskTilemapUnsaved(.OpenMap, name)) return;
		TilemapLog(s.Open(name, error), error);
		OnTilemapOpened();
	}

	/// Opens a `.ttileset` beside the open map and makes it the palette.
	void OpenTilemapTileSet(StringView path)
	{
		ShowTilemapEditor();
		let error = scope String();
		TilemapLog(TilemapSession.OpenTileSet(path, error), error);
		mTilemapTile = 0;
		mTilemapTerrain.Clear();
	}

	void OnTilemapOpened()
	{
		mTilemapFitFrames = 30;
		mTilemapButton = -1;
		mTilemapTile = 0;
		mTilemapTerrain.Clear();
		mTilemapOutline.Clear();
		ClearAndDeleteItems!(mTilemapProblems);
		mTilemapChecked = false;
	}

	/// True when something is unsaved: the action waits for Save / Discard / Cancel.
	bool AskTilemapUnsaved(TilemapUnsavedAction action, StringView path)
	{
		if (mTilemap == null || !mTilemap.IsDirty) return false;
		mTilemapUnsavedAction = action;
		mTilemapPendingPath.Set(path);
		mTilemapOpenUnsaved = true;
		ShowTilemapEditor();
		return true;
	}

	/// Runs the waiting action once everything was saved or the changes may go.
	void RunTilemapUnsavedAction()
	{
		let action = mTilemapUnsavedAction;
		mTilemapUnsavedAction = .None;
		mTilemap.Close();
		OnTilemapOpened();
		switch (action)
		{
		case .NewMap: OpenTilemapPath(.NewMap);
		case .OpenMap:
			if (mTilemapPendingPath.IsEmpty) OpenTilemapPath(.OpenMap);
			else OpenTilemap(scope String(mTilemapPendingPath));
		case .CloseWindow: mShowTilemap = false;
		default:
		}
	}

	/// Saves the session. A sheet it reimported must not be open with changes in the Sprite Editor, which reads it again.
	bool SaveTilemap(String error)
	{
		let s = TilemapSession;
		let sprite = scope String();
		if (mSprite != null && mSprite.IsOpen) Assets.MakeRelative(mSprite.path, sprite);
		bool shared = false;
		for (let doc in s.docs)
			if (!sprite.IsEmpty && doc.Pending(sprite) != null)
				shared = true;
		if (shared && mSprite.IsDirty)
		{
			error.Set(scope $"{sprite} has unsaved changes in the Sprite Editor; save or close it there first.");
			return false;
		}
		if (!s.Save(error)) return false;
		if (shared)
		{
			let full = scope String(mSprite.path);
			mSprite.Close();
			SpriteLog(mSprite.Open(full, error), error);
			OnSpriteSheetOpened();
		}
		return true;
	}

	/// An object at the origin that draws a map.
	GameObject MakeTilemapObject(StringView relative)
	{
		mSelectedId = 0;
		let name = scope String();
		Path.GetFileNameWithoutExtension(relative, name);
		let made = CreateObject(name);
		made.Transform.Position = .Zero;
		var tilemap = made.AddComponent<Tilemap>();
		tilemap.map = relative;
		return made;
	}

	/// Ctrl+Z / Ctrl+Y while the Tilemap Editor has focus. True when it took the key.
	bool TilemapUndo(bool redo)
	{
		if (!mShowTilemap || !mTilemapFocused || mTilemap == null) return false;
		if (redo) mTilemap.Redo(); else mTilemap.Undo();
		return true;
	}

	void DrawTilemapEditor()
	{
		if (!mShowTilemap)
		{
			mTilemapFocused = false;
			return;
		}
		if (mDockTilemap && mAssetCenterDock != 0)
		{
			ImGui.SetNextWindowDockID(mAssetCenterDock);
			mDockTilemap = false;
		}
		if (mTilemapFocus && Time.FrameCount > mTilemapFocusAfter)
		{
			ImGui.SetNextWindowFocus();
			mTilemapFocus = false;
		}
		let s = TilemapSession;
		bool open = true;
		let title = scope String();
		if (s.IsOpen) Path.GetFileName(s.path, title);
		else title.Append("No tilemap");
		if (s.IsDirty) title.Append('*');
		title.Append(" - Tilemap Editor###Tilemap Editor");
		let visible = ImGui.Begin(title, &open, ImGui.WindowFlags.MenuBar);
		mTilemapFocused = visible && ImGui.IsWindowFocused(ImGui.HoveredFlags.ChildWindows);
		if (visible)
		{
			RefreshTilemapLooks(s);
			if (!ImGui.IsAnyItemActive() || s.IsDragging) SyncTilemapFields(s);
			DrawTilemapMenu(s);
			let height = ImGui.GetContentRegionAvail().y - ImGui.GetFrameHeight() - 4;
			ImGui.BeginChild("tilemaptools", .(220, height), 1);
			DrawTilemapTools(s);
			ImGui.EndChild();
			ImGui.SameLine();
			let panelWidth = 340.0f;
			let viewWidth = Math.Max(ImGui.GetContentRegionAvail().x - panelWidth - 8, 120);
			ImGui.BeginChild("tilemapcanvas", .(viewWidth, height), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse);
			DrawTilemapCanvas(s);
			ImGui.EndChild();
			ImGui.SameLine();
			ImGui.BeginChild("tilemappanels", .(0, height), 1);
			// a command above may have dropped what the looks were worked out from
			RefreshTilemapLooks(s);
			DrawTilemapPanels(s);
			ImGui.EndChild();
			DrawTilemapStatus(s);
			DrawTilemapShortcuts(s);
		}
		else
			s.CancelDrag();
		DrawTilemapDialogs(s);
		ImGui.End();
		if (!open && !AskTilemapUnsaved(.CloseWindow, ""))
			mShowTilemap = false;
	}

	void SyncTilemapFields(TilemapEditorSession s)
	{
		if (s.layer >= 0 && s.layer < s.grid.layers.Count)
		{
			let layer = s.grid.layers[s.layer];
			mTilemapLayerName.Set(layer.name);
			mTilemapSortingLayer = layer.sortingLayer;
			mTilemapSortingOrder = layer.sortingOrder;
			mTilemapLayerColor = layer.color;
		}
		mTilemapCell = .(s.grid.cellSize.x, s.grid.cellSize.y);
		let doc = s.ActiveDoc;
		if (doc == null)
		{
			mTilemapTile = 0;
			mTilemapTerrain.Clear();
			return;
		}
		mTilemapSetCell = .(doc.set.cellSize.x, doc.set.cellSize.y);
		if (doc.set.Find(mTilemapTile) == null) mTilemapTile = 0;
		if (let tile = doc.set.Find(mTilemapTile))
		{
			mTilemapTileName.Set(tile.name);
			mTilemapCollision.CopyFrom(tile.collision);
		}
		if (doc.set.FindTerrain(mTilemapTerrain) == null)
		{
			mTilemapTerrain.Clear();
			if (!doc.set.terrains.IsEmpty) mTilemapTerrain.Set(doc.set.terrains[0].name);
		}
	}

	// ---- how tiles look ----

	/// Drops the cached pictures and looks when what they came from changed.
	void RefreshTilemapLooks(TilemapEditorSession s)
	{
		var sheets = SpriteAssets.Revision * 31 + s.docs.Count;
		for (let doc in s.docs)
		{
			sheets = sheets * 31 + doc.path.GetHashCode();
			for (let pending in doc.sheets)
				sheets = sheets * 31 + pending.next.GetHashCode();
		}
		if (sheets != mTilemapSheetStamp)
		{
			mTilemapSheetStamp = sheets;
			for (let (key, sheet) in mTilemapSheets)
			{
				delete key;
				delete sheet;
			}
			mTilemapSheets.Clear();
			mTilemapLookStamp = 0;
		}
		let looks = (sheets * 31 + s.Revision) * 31 + (int)Assets.TextureVersion;
		if (looks != mTilemapLookStamp)
		{
			mTilemapLookStamp = looks;
			mTilemapTileLooks.Clear();
			mTilemapCellLooks.Clear();
		}
	}

	/// The sheet as the session knows it, read once; null when it cannot be read.
	SpriteSheet TilemapSheet(TilemapEditorSession s, TileSetDoc doc, StringView path)
	{
		let key = scope $"{s.docs.IndexOf(doc)}:{path}";
		if (mTilemapSheets.TryGetValueAlt(key, let cached)) return cached;
		var sheet = new SpriteSheet();
		if (!TilemapEditorSession.LoadSheet(doc, path, sheet, scope .()))
			DeleteAndNullify!(sheet);
		mTilemapSheets[new String(key)] = sheet;
		return sheet;
	}

	TilemapLook TilemapTileLook(TilemapEditorSession s, TileSetDoc doc, uint32 id)
	{
		let key = ((int64)s.docs.IndexOf(doc) << 32) | id;
		if (mTilemapTileLooks.TryGetValue(key, let cached)) return cached;
		TilemapLook look = default;
		if (let tile = doc.set.Live(id))
		{
			let path = TileSet.SheetPath(doc.path, tile.sheet, .. scope .());
			if (let sheet = TilemapSheet(s, doc, path))
			{
				let resolution = scope SpriteResolution();
				sheet.Resolve(tile.regionId, tile.regionName, resolution);
				if (let region = resolution.region)
					if (region.rect.Inside(sheet.width, sheet.height))
					{
						SpriteSource source = default;
						source.valid = true;
						source.rect = region.rect;
						source.pivot = region.pivot;
						source.pixelsPerUnit = sheet.pixelsPerUnit;
						let cell = s.IsOpen ? s.grid.cellSize : doc.set.cellSize;
						TileAssets.Quad(cell, tile.draw, source, let min, let size);
						look.min = .(min.x / cell.x, min.y / cell.y);
						look.size = .(size.x / cell.x, size.y / cell.y);
						let r = region.rect;
						float w = sheet.width, h = sheet.height;
						// half a texel in, so a smoothly filtered picture does not show the region beside it
						look.uv0 = .((r.x + 0.5f) / w, (h - r.y - r.height + 0.5f) / h);
						look.uv1 = .((r.x + r.width - 0.5f) / w, (h - r.y - 0.5f) / h);
						let texture = Assets.GetTexture(sheet.SourcePath(path, .. scope .()));
						look.texture = texture.idx;
						look.valid = texture.Valid;
					}
			}
		}
		mTilemapTileLooks[key] = look;
		return look;
	}

	TilemapLook TilemapCellLook(TilemapEditorSession s, uint16 reference)
	{
		if (mTilemapCellLooks.TryGetValue(reference, let cached)) return cached;
		TilemapLook look = default;
		if (let entry = s.grid.TileOf(reference))
			if (let doc = s.Doc(entry.set))
				look = TilemapTileLook(s, doc, entry.id);
		mTilemapCellLooks[reference] = look;
		return look;
	}

	/// A square picture of a tile at the layout cursor, as a button.
	bool DrawTilemapSwatch(TilemapEditorSession s, TileSetDoc doc, uint32 id, float side, bool picked)
	{
		let at = ImGui.GetCursorScreenPos();
		let pressed = ImGui.InvisibleButton("swatch", .(side, side));
		let end = ImGui.Vec2(at.x + side, at.y + side);
		ImGui.DrawRectFilled(at, end, .(0.18f, 0.19f, 0.22f, 1));
		TilemapLook look = default;
		if (id != 0) look = TilemapTileLook(s, doc, id);
		if (look.valid)
			ImGui.DrawImage(look.texture, .(at.x + 2, at.y + 2), .(end.x - 2, end.y - 2), look.uv0, look.uv1, Color.White);
		else if (id != 0)
			ImGui.DrawText(.(at.x + side * 0.4f, at.y + side * 0.25f), .(1, 0.4f, 0.8f, 1), "?");
		if (picked) ImGui.DrawRect(at, end, .(1, 0.8f, 0.2f, 1), 0, 2);
		else if (ImGui.IsItemHovered()) ImGui.DrawRect(at, end, .(0.8f, 0.8f, 0.8f, 1));
		return pressed;
	}

	// ---- menu and left side ----

	void OpenTilemapPath(TilemapPathAction action)
	{
		mTilemapPathAction = action;
		mTilemapPathText.Clear();
		// a file picked in the Project panel is the natural starting point
		StringView ending = action == .ImportSheet ? ".tsprites" : action == .OpenMap ? ".ttilemap" : action == .OpenTileSet ? ".ttileset" : "";
		if (!ending.IsEmpty && mSelectedAsset.EndsWith(ending))
			Assets.MakeRelative(mSelectedAsset, mTilemapPathText);
		mTilemapOpenPath = true;
	}

	void DrawTilemapMenu(TilemapEditorSession s)
	{
		if (!ImGui.BeginMenuBar()) return;
		let error = scope String();
		if (ImGui.BeginMenu("File"))
		{
			if (ImGui.MenuItem("New Tilemap...") && !AskTilemapUnsaved(.NewMap, "")) OpenTilemapPath(.NewMap);
			if (ImGui.MenuItem("Open Tilemap...") && !AskTilemapUnsaved(.OpenMap, "")) OpenTilemapPath(.OpenMap);
			ImGui.Separator();
			if (ImGui.MenuItem("New Tile Set...")) OpenTilemapPath(.NewTileSet);
			if (ImGui.MenuItem("Open Tile Set...")) OpenTilemapPath(.OpenTileSet);
			if (ImGui.MenuItem("Import Sheet into Tile Set...", null, false, s.ActiveDoc != null)) OpenTilemapPath(.ImportSheet);
			ImGui.Separator();
			if (ImGui.MenuItem("Save", "Ctrl+S", false, s.IsOpen || !s.docs.IsEmpty)) TilemapLog(SaveTilemap(error), error);
			if (ImGui.MenuItem("Place in Scene", null, false, s.IsOpen))
			{
				if (AssetPack.Exists(Assets.ResolvePath(s.path, .. scope .()))) MakeTilemapObject(s.path);
				else Log.Info("Save the tilemap before placing it in the scene.");
			}
			ImGui.Separator();
			if (ImGui.MenuItem("Close", null, false, s.IsOpen || !s.docs.IsEmpty) && !AskTilemapUnsaved(.CloseMap, ""))
			{
				s.Close();
				OnTilemapOpened();
			}
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Edit"))
		{
			if (ImGui.MenuItem("Undo", "Ctrl+Z", false, s.UndoCount > 0)) s.Undo();
			if (ImGui.MenuItem("Redo", "Ctrl+Y", false, s.RedoCount > 0)) s.Redo();
			ImGui.Separator();
			if (ImGui.MenuItem("Update Sources", null, false, s.IsOpen || !s.docs.IsEmpty)) TilemapLog(s.UpdateSources(false, error), error);
			if (ImGui.MenuItem("Refresh References", null, false, s.IsOpen)) TilemapLog(s.RefreshReferences(error), error);
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("View"))
		{
			if (ImGui.MenuItem("Fit", "Ctrl+0", false, s.IsOpen)) mTilemapFitFrames = 1;
			if (ImGui.MenuItem("Grid", "G", mTilemapGridLines)) mTilemapGridLines = !mTilemapGridLines;
			if (ImGui.MenuItem("Collision", "C", mTilemapShowCollision)) mTilemapShowCollision = !mTilemapShowCollision;
			ImGui.EndMenu();
		}
		ImGui.EndMenuBar();
	}

	void DrawTilemapTools(TilemapEditorSession s)
	{
		let error = scope String();
		ImGui.SeparatorText("Tool");
		static char8*[5] sLabels = .("Paint (B)", "Erase (E)", "Rectangle (R)", "Fill (F)", "Pick (I)");
		for (int i < sTilemapTools.Count)
			if (ImGui.RadioButton(sLabels[i], s.tool == sTilemapTools[i]))
			{
				s.CancelDrag();
				s.tool = sTilemapTools[i];
			}
		ImGui.TextDisabled("Right button erases.");
		let brush = scope String();
		if (s.brushSet.IsEmpty) brush.Set("none");
		else if (!s.brushTerrain.IsEmpty) brush.AppendF("terrain {}", s.brushTerrain);
		else brush.AppendF("tile {} {}", s.brushTile, s.FindDoc(s.brushSet)?.set.Find(s.brushTile)?.name ?? "");
		ImGui.TextWrapped(scope $"Brush: {brush}");
		if (!s.IsOpen) return;

		ImGui.SeparatorText("Layers");
		// top of the list is drawn last
		for (int i = s.grid.layers.Count - 1; i >= 0; i--)
		{
			let layer = s.grid.layers[i];
			ImGui.PushID((int32)i);
			var shown = layer.visible;
			if (ImGui.Checkbox("##visible", ref shown))
				TilemapLog(s.SetLayer(i, layer.sortingLayer, layer.sortingOrder, shown, layer.collision, layer.color, error), error);
			ImGui.SameLine();
			if (i < s.grid.layers.Count && ImGui.Selectable(s.grid.layers[i].name, s.layer == i))
				TilemapLog(s.SelectLayer(i, error), error);
			ImGui.PopID();
		}
		if (ImGui.SmallButton("Up")) { if (s.layer + 1 < s.grid.layers.Count) TilemapLog(s.MoveLayer(s.layer, s.layer + 1, error), error); }
		ImGui.SameLine();
		if (ImGui.SmallButton("Down")) { if (s.layer > 0) TilemapLog(s.MoveLayer(s.layer, s.layer - 1, error), error); }
		ImGui.SameLine();
		if (ImGui.SmallButton("Remove")) TilemapLog(s.RemoveLayer(s.layer, error), error);
		ImGui.SetNextItemWidth(-48);
		let enter = ImGui.InputText("##newlayer", mTilemapNewLayer, ImGui.InputFlags.EnterReturnsTrue, "new layer");
		ImGui.SameLine();
		if ((ImGui.SmallButton("Add") || enter) && !mTilemapNewLayer.IsEmpty)
		{
			if (s.AddLayer(mTilemapNewLayer, error)) mTilemapNewLayer.Clear();
			else Log.Error(error);
		}

		if (s.layer >= 0 && s.layer < s.grid.layers.Count)
		{
			ImGui.SeparatorText("Layer");
			ImGui.SetNextItemWidth(-90);
			ImGui.InputText("Name", mTilemapLayerName);
			if (ImGui.IsItemDeactivatedAfterEdit() && mTilemapLayerName != s.grid.layers[s.layer].name)
				TilemapLog(s.RenameLayer(s.layer, mTilemapLayerName, error), error);
			bool apply = false;
			ImGui.SetNextItemWidth(-90);
			ImGui.DragInt("Sorting", ref mTilemapSortingLayer, 0.1f);
			apply |= ImGui.IsItemDeactivatedAfterEdit();
			ImGui.SetNextItemWidth(-90);
			ImGui.DragInt("Order", ref mTilemapSortingOrder, 0.1f);
			apply |= ImGui.IsItemDeactivatedAfterEdit();
			ImGui.SetNextItemWidth(-90);
			ImGui.ColorEdit4("Colour", ref mTilemapLayerColor);
			apply |= ImGui.IsItemDeactivatedAfterEdit();
			var collides = s.grid.layers[s.layer].collision;
			apply |= ImGui.Checkbox("Collision", ref collides);
			if (apply)
				TilemapLog(s.SetLayer(s.layer, mTilemapSortingLayer, mTilemapSortingOrder, s.grid.layers[s.layer].visible, collides,
					mTilemapLayerColor, error), error);
		}

		ImGui.SeparatorText("Map");
		ImGui.SetNextItemWidth(-90);
		ImGui.DragFloat2("Cell size", &mTilemapCell, 0.01f);
		if (ImGui.IsItemDeactivatedAfterEdit())
			TilemapLog(s.SetCellSize(.(mTilemapCell[0], mTilemapCell[1]), error), error);
		ImGui.TextDisabled(scope $"{s.grid.CellCount} cells, {s.grid.palette.Count} tiles used");
	}

	// ---- canvas ----

	void DrawTilemapCanvas(TilemapEditorSession s)
	{
		let origin = ImGui.GetCursorScreenPos();
		var size = ImGui.GetContentRegionAvail();
		size = .(Math.Max(size.x, 32), Math.Max(size.y, 32));
		ImGui.InvisibleButton("canvas", size);
		let hovered = ImGui.IsItemHovered();
		let mouse = ImGui.GetMousePos();
		let end = ImGui.Vec2(origin.x + size.x, origin.y + size.y);
		ImGui.PushClipRect(origin, end);
		defer ImGui.PopClipRect();
		ImGui.DrawRectFilled(origin, end, .(0.12f, 0.13f, 0.15f, 1));
		mTilemapCursorOn = false;
		if (!s.IsOpen)
		{
			ImGui.DrawText(.(origin.x + 12, origin.y + 12), .(0.7f, 0.7f, 0.7f, 1), "Create or open a .ttilemap (File menu).");
			return;
		}
		if (mTilemapFitFrames > 0)
		{
			s.Fit(size.x, size.y);
			mTilemapFitFrames--;
		}

		let local = Vector2(mouse.x - origin.x, mouse.y - origin.y);
		let space = ImGui.IsKeyDown(ImGui.Key.Space) && (!ImGui.IsAnyItemActive() || mTilemapPanning || hovered);
		if (hovered && mTilemapButton < 0 && (ImGui.IsMouseClicked(2) || space && ImGui.IsMouseClicked(0)))
			mTilemapPanning = true;
		if (mTilemapPanning)
		{
			if (!ImGui.IsMouseDown(0) && !ImGui.IsMouseDown(2)) mTilemapPanning = false;
			else s.Pan(mouse.x - mTilemapLastMouse.x, mouse.y - mTilemapLastMouse.y);
		}
		mTilemapLastMouse = mouse;
		if (hovered && Input.MouseWheel != 0 && mTilemapButton < 0)
			s.ZoomAt(Input.MouseWheel > 0 ? 1.25f : 0.8f, local.x, local.y, size.x, size.y);

		let at = s.ViewToCell(local.x, local.y, size.x, size.y);
		let limit = (float)TileGrid.MaxCoordinate;
		let cellX = (int32)Math.Floor(Math.Clamp(at.x, -limit, limit));
		let cellY = (int32)Math.Floor(Math.Clamp(at.y, -limit, limit));
		mTilemapCursorOn = hovered || mTilemapButton >= 0;
		mTilemapCursorX = cellX;
		mTilemapCursorY = cellY;

		let error = scope String();
		if (!mTilemapPanning && !space && hovered && mTilemapButton < 0 && (ImGui.IsMouseClicked(0) || ImGui.IsMouseClicked(1)))
		{
			let button = ImGui.IsMouseClicked(0) ? 0 : 1;
			TilemapLog(s.PointerDown(cellX, cellY, button == 1, error), error);
			if (s.IsDragging) mTilemapButton = (.)button;
		}
		else if (mTilemapButton >= 0)
		{
			if (!s.IsDragging)
				mTilemapButton = -1; // cancelled (Esc, undo, a refused cell)
			else if (ImGui.IsMouseDown(mTilemapButton))
				TilemapLog(s.PointerMove(cellX, cellY, error), error);
			else
			{
				TilemapLog(s.PointerUp(cellX, cellY, error), error);
				mTilemapButton = -1;
			}
		}
		// a stroke may have added a tile to the map's palette
		RefreshTilemapLooks(s);
		DrawTilemapCells(s, origin, size);
	}

	ImGui.Vec2 TilemapPoint(TilemapEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size, float x, float y)
	{
		let view = s.CellToView(x, y, size.x, size.y);
		return .(origin.x + view.x, origin.y + view.y);
	}

	void DrawTilemapCells(TilemapEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		let topLeft = s.ViewToCell(0, 0, size.x, size.y);
		let bottomRight = s.ViewToCell(size.x, size.y, size.x, size.y);
		// Tiles drawn at their own size may reach into view from a few cells away.
		const float Margin = 4;
		let low = Vector2(topLeft.x - Margin, bottomRight.y - Margin), high = Vector2(bottomRight.x + Margin, topLeft.y + Margin);

		let order = scope List<int>();
		for (int i < s.grid.layers.Count) order.Add(i);
		order.Sort(scope (a, b) =>
			{
				let first = s.grid.layers[a], second = s.grid.layers[b];
				var result = first.sortingLayer <=> second.sortingLayer;
				if (result == 0) result = first.sortingOrder <=> second.sortingOrder;
				return result != 0 ? result : a <=> b;
			});
		int drawn = 0;
		bool cut = false;
		let keys = scope List<int64>();
		for (let index in order)
		{
			let layer = s.grid.layers[index];
			if (!layer.visible) continue;
			keys.Clear();
			TileGrid.SortedKeys(layer.chunks, keys);
			// top rows first, as the runtime draws them
			for (int k = keys.Count - 1; k >= 0; k--)
			{
				TileGrid.ChunkCoord(keys[k], let chunkX, let chunkY);
				float baseX = chunkX * TileGrid.ChunkSize, baseY = chunkY * TileGrid.ChunkSize;
				if (baseX > high.x || baseY > high.y || baseX + TileGrid.ChunkSize < low.x || baseY + TileGrid.ChunkSize < low.y)
					continue;
				let chunk = layer.chunks[keys[k]];
				for (int32 row = TileGrid.ChunkSize - 1; row >= 0; row--)
					for (int32 column < TileGrid.ChunkSize)
					{
						let reference = chunk.cells[row * TileGrid.ChunkSize + column];
						if (reference == 0) continue;
						float x = baseX + column, y = baseY + row;
						if (x > high.x || y > high.y || x + 1 < low.x || y + 1 < low.y) continue;
						if (drawn >= TilemapDrawLimit) { cut = true; continue; }
						drawn++;
						let look = TilemapCellLook(s, reference);
						if (look.valid)
						{
							let left = x + 0.5f + look.min.x, bottom = y + 0.5f + look.min.y;
							ImGui.DrawImage(look.texture, TilemapPoint(s, origin, size, left, bottom + look.size.y),
								TilemapPoint(s, origin, size, left + look.size.x, bottom), look.uv0, look.uv1, layer.color);
						}
						else
							ImGui.DrawRectFilled(TilemapPoint(s, origin, size, x, y + 1), TilemapPoint(s, origin, size, x + 1, y),
								.(0.8f, 0.15f, 0.55f, 0.7f));
					}
			}
		}
		if (mTilemapGridLines && s.zoom * Math.Min(s.Aspect, 1) >= 6)
		{
			for (int x = (int)Math.Ceiling(topLeft.x); x <= (int)Math.Floor(bottomRight.x); x++)
			{
				let line = TilemapPoint(s, origin, size, x, 0).x;
				ImGui.DrawLine(.(line, origin.y), .(line, origin.y + size.y), .(1, 1, 1, x == 0 ? 0.35f : 0.08f));
			}
			for (int y = (int)Math.Ceiling(bottomRight.y); y <= (int)Math.Floor(topLeft.y); y++)
			{
				let line = TilemapPoint(s, origin, size, 0, y).y;
				ImGui.DrawLine(.(origin.x, line), .(origin.x + size.x, line), .(1, 1, 1, y == 0 ? 0.35f : 0.08f));
			}
		}
		if (mTilemapShowCollision)
			DrawTilemapCollision(s, origin, size, low, high);
		let outline = Color(1, 0.8f, 0.2f, 1);
		if (s.DragRect(let x0, let y0, let x1, let y1))
		{
			let a = TilemapPoint(s, origin, size, x0, y1 + 1), b = TilemapPoint(s, origin, size, x1 + 1, y0);
			ImGui.DrawRectFilled(a, b, .(1, 0.8f, 0.2f, 0.18f));
			ImGui.DrawRect(a, b, outline, 0, 2);
		}
		else if (mTilemapCursorOn)
			ImGui.DrawRect(TilemapPoint(s, origin, size, mTilemapCursorX, mTilemapCursorY + 1),
				TilemapPoint(s, origin, size, mTilemapCursorX + 1, mTilemapCursorY), outline);
		if (cut)
			ImGui.DrawText(.(origin.x + 8, origin.y + 8), .(1, 0.8f, 0.3f, 1), "Zoom in to see every tile.");
	}

	void DrawTilemapCollision(TilemapEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size, Vector2 low, Vector2 high)
	{
		let color = Color(0.3f, 1, 0.45f, 0.9f);
		int drawn = 0;
		for (let layer in s.grid.layers)
		{
			if (!layer.visible || !layer.collision) continue;
			for (let (key, chunk) in layer.chunks)
			{
				TileGrid.ChunkCoord(key, let chunkX, let chunkY);
				float baseX = chunkX * TileGrid.ChunkSize, baseY = chunkY * TileGrid.ChunkSize;
				if (baseX > high.x || baseY > high.y || baseX + TileGrid.ChunkSize < low.x || baseY + TileGrid.ChunkSize < low.y)
					continue;
				for (int i < TileGrid.ChunkArea)
				{
					let entry = s.grid.TileOf(chunk.cells[i]);
					if (entry == null || drawn >= TilemapDrawLimit) continue;
					let tile = s.FindDoc(entry.set)?.set.Live(entry.id);
					if (tile == null || tile.collision.mode == .None) continue;
					// whole cells: a float target would make this a fractional division
					int column = i % TileGrid.ChunkSize, row = i / TileGrid.ChunkSize;
					float x = baseX + column, y = baseY + row;
					if (x > high.x || y > high.y || x + 1 < low.x || y + 1 < low.y) continue;
					drawn++;
					if (tile.collision.mode == .Full)
					{
						ImGui.DrawRect(TilemapPoint(s, origin, size, x, y + 1), TilemapPoint(s, origin, size, x + 1, y), color);
						continue;
					}
					for (let shape in tile.collision.shapes)
						for (int p < shape.points.Count)
						{
							if (p + 1 == shape.points.Count && shape.shape != .Polygon) break;
							let a = shape.points[p], b = shape.points[(p + 1) % shape.points.Count];
							ImGui.DrawLine(TilemapPoint(s, origin, size, x + a.x, y + a.y), TilemapPoint(s, origin, size, x + b.x, y + b.y),
								color);
						}
				}
			}
		}
	}

	// ---- right side ----

	void DrawTilemapPanels(TilemapEditorSession s)
	{
		if (ImGui.CollapsingHeader("Palette", ImGui.TreeFlags.DefaultOpen)) DrawTilemapPalette(s);
		if (ImGui.CollapsingHeader("Tile", ImGui.TreeFlags.DefaultOpen)) DrawTilemapTilePanel(s);
		if (ImGui.CollapsingHeader("Auto-tiling")) DrawTilemapTerrains(s);
		if (ImGui.CollapsingHeader("Removed Tiles")) DrawTilemapRemoved(s);
		if (ImGui.CollapsingHeader("Sources and Problems", ImGui.TreeFlags.DefaultOpen)) DrawTilemapSources(s);
	}

	void DrawTilemapPalette(TilemapEditorSession s)
	{
		let error = scope String();
		var doc = s.ActiveDoc;
		ImGui.SetNextItemWidth(-1);
		if (ImGui.BeginCombo("##tileset", doc != null ? doc.path : "no tile set"))
		{
			for (let other in s.docs)
				if (ImGui.Selectable(scope $"{other.path}{other.dirty ? " *" : ""}", other == doc))
				{
					OpenTilemapTileSet(scope String(other.path));
					doc = s.ActiveDoc;
				}
			ImGui.EndCombo();
		}
		if (ImGui.SmallButton("New...")) OpenTilemapPath(.NewTileSet);
		ImGui.SameLine();
		if (ImGui.SmallButton("Open...")) OpenTilemapPath(.OpenTileSet);
		if (doc == null) return;
		ImGui.SameLine();
		if (ImGui.SmallButton("Import Sheet...")) OpenTilemapPath(.ImportSheet);
		ImGui.SetNextItemWidth(-90);
		ImGui.DragFloat2("Set cell", &mTilemapSetCell, 0.01f);
		if (ImGui.IsItemDeactivatedAfterEdit())
			TilemapLog(s.SetTileSetCellSize(.(mTilemapSetCell[0], mTilemapSetCell[1]), error), error);

		const float Side = 40;
		let columns = Math.Max(1, (int)((ImGui.GetContentRegionAvail().x + 4) / (Side + 8)));
		int column = 0;
		for (let tile in doc.set.tiles)
		{
			if (column > 0) ImGui.SameLine();
			column = (column + 1) % columns;
			ImGui.PushID((int32)tile.id);
			let isBrush = s.brushSet == doc.path && s.brushTerrain.IsEmpty && s.brushTile == tile.id;
			if (DrawTilemapSwatch(s, doc, tile.id, Side, isBrush || mTilemapTile == tile.id))
			{
				mTilemapTile = tile.id;
				mTilemapOutline.Clear();
				mTilemapTileName.Set(tile.name);
				mTilemapCollision.CopyFrom(tile.collision);
				TilemapLog(s.SetBrushTile(doc.path, tile.id, error), error);
				if (s.tool == .Erase || s.tool == .Pick) s.tool = .Paint;
			}
			if (ImGui.IsItemHovered())
			{
				let terrain = doc.set.TerrainOf(tile.id);
				ImGui.SetTooltip(scope $"#{tile.id} {tile.name}{terrain != null ? "\nterrain " : ""}{terrain != null ? (StringView)terrain.name : ""}");
			}
			ImGui.PopID();
		}
		if (doc.set.tiles.IsEmpty) ImGui.TextWrapped("No tiles: import a sheet saved in the tile set's folder.");
		if (!doc.set.terrains.IsEmpty) ImGui.SeparatorText("Terrain brushes");
		for (let terrain in doc.set.terrains)
			if (ImGui.Selectable(scope $"{terrain.name} ({terrain.rules.Count} rules)", s.brushSet == doc.path && s.brushTerrain == terrain.name))
			{
				mTilemapTerrain.Set(terrain.name);
				TilemapLog(s.SetBrushTerrain(doc.path, terrain.name, error), error);
				if (s.tool == .Erase || s.tool == .Pick) s.tool = .Paint;
			}
	}

	/// Sets the picked tile's collision to the edit buffer with these mode and shapes.
	void ApplyTilemapCollision(TilemapEditorSession s)
	{
		let error = scope String();
		if (!s.SetTileCollision(mTilemapTile, mTilemapCollision, error))
		{
			Log.Error(error);
			if (let tile = s.ActiveDoc?.set.Find(mTilemapTile)) mTilemapCollision.CopyFrom(tile.collision);
		}
	}

	void SetTilemapShape(TilemapEditorSession s, PhysicsShape2D shape, params Span<Vector2> points)
	{
		ClearAndDeleteItems!(mTilemapCollision.shapes);
		mTilemapCollision.mode = .Shapes;
		mTilemapCollision.shapes.Add(new TileShape(shape, params points));
		ApplyTilemapCollision(s);
	}

	void DrawTilemapTilePanel(TilemapEditorSession s)
	{
		let error = scope String();
		let doc = s.ActiveDoc;
		let tile = doc?.set.Find(mTilemapTile);
		if (tile == null)
		{
			ImGui.TextDisabled("Pick a tile in the palette.");
			return;
		}
		ImGui.TextDisabled(scope $"#{tile.id}  {tile.sheet}  region {tile.regionId} {tile.regionName}");
		// a command that fails reads the set again, so nothing below may hold on to `tile`
		let draw = tile.draw;
		ImGui.SetNextItemWidth(-90);
		ImGui.InputText("Name##tile", mTilemapTileName);
		if (ImGui.IsItemDeactivatedAfterEdit() && mTilemapTileName != tile.name)
			TilemapLog(s.RenameTile(mTilemapTile, mTilemapTileName, error), error);
		if (ImGui.RadioButton("Fill the cell", draw == .Cell)) TilemapLog(s.SetTileDraw(mTilemapTile, .Cell, error), error);
		ImGui.SameLine();
		if (ImGui.RadioButton("Natural size", draw == .Sprite)) TilemapLog(s.SetTileDraw(mTilemapTile, .Sprite, error), error);

		ImGui.SeparatorText("Collision");
		if (ImGui.RadioButton("None", mTilemapCollision.mode == .None))
		{
			ClearAndDeleteItems!(mTilemapCollision.shapes);
			mTilemapCollision.mode = .None;
			ApplyTilemapCollision(s);
		}
		ImGui.SameLine();
		if (ImGui.RadioButton("Full", mTilemapCollision.mode == .Full))
		{
			ClearAndDeleteItems!(mTilemapCollision.shapes);
			mTilemapCollision.mode = .Full;
			ApplyTilemapCollision(s);
		}
		ImGui.SameLine();
		ImGui.RadioButton("Shapes", mTilemapCollision.mode == .Shapes);
		if (ImGui.SmallButton("Bottom half")) SetTilemapShape(s, .Polygon, .(0, 0), .(1, 0), .(1, 0.5f), .(0, 0.5f));
		ImGui.SameLine();
		if (ImGui.SmallButton("Top half")) SetTilemapShape(s, .Polygon, .(0, 0.5f), .(1, 0.5f), .(1, 1), .(0, 1));
		ImGui.SameLine();
		if (ImGui.SmallButton("Slope /")) SetTilemapShape(s, .Polygon, .(0, 0), .(1, 0), .(1, 1));
		ImGui.SameLine();
		if (ImGui.SmallButton("Slope \\")) SetTilemapShape(s, .Polygon, .(0, 0), .(1, 0), .(0, 1));

		DrawTilemapOutline(s, doc);

		for (int i < mTilemapCollision.shapes.Count)
		{
			let shape = mTilemapCollision.shapes[i];
			ImGui.PushID((int32)i);
			ImGui.Text(scope $"{shape.shape == .Polygon ? "Polygon" : "Chain"}, {shape.points.Count} points");
			ImGui.SameLine();
			if (ImGui.SmallButton("Remove##shape"))
			{
				delete shape;
				mTilemapCollision.shapes.RemoveAt(i);
				if (mTilemapCollision.shapes.IsEmpty) mTilemapCollision.mode = .None;
				ApplyTilemapCollision(s);
				ImGui.PopID();
				break;
			}
			for (int p < shape.points.Count)
			{
				ImGui.PushID((int32)p);
				float[2] value = .(shape.points[p].x, shape.points[p].y);
				ImGui.SetNextItemWidth(-90);
				if (ImGui.DragFloat2("point", &value, 0.005f))
					shape.points[p] = .(Math.Clamp(value[0], 0, 1), Math.Clamp(value[1], 0, 1));
				let done = ImGui.IsItemDeactivatedAfterEdit();
				ImGui.PopID();
				if (done)
				{
					ApplyTilemapCollision(s);
					break;
				}
			}
			ImGui.PopID();
		}

		if (mTilemapCollision.mode == .None) return;
		bool apply = ImGui.Checkbox("Trigger", ref mTilemapCollision.isTrigger);
		var membership = (int32)mTilemapCollision.membership;
		var mask = (int32)mTilemapCollision.mask;
		ImGui.SetNextItemWidth(-90);
		if (ImGui.InputInt("Layers", ref membership)) mTilemapCollision.membership = (uint32)membership;
		apply |= ImGui.IsItemDeactivatedAfterEdit();
		ImGui.SetNextItemWidth(-90);
		if (ImGui.InputInt("Collides with", ref mask)) mTilemapCollision.mask = (uint32)mask;
		apply |= ImGui.IsItemDeactivatedAfterEdit();
		ImGui.SetNextItemWidth(-90);
		ImGui.DragFloat("Friction", ref mTilemapCollision.friction, 0.01f, 0, 10);
		apply |= ImGui.IsItemDeactivatedAfterEdit();
		ImGui.SetNextItemWidth(-90);
		ImGui.DragFloat("Bounciness", ref mTilemapCollision.bounciness, 0.01f, 0, 1);
		apply |= ImGui.IsItemDeactivatedAfterEdit();
		if (apply) ApplyTilemapCollision(s);
	}

	/// The tile's picture with its collision; clicks place the points of a new outline.
	void DrawTilemapOutline(TilemapEditorSession s, TileSetDoc doc)
	{
		let side = Math.Clamp(ImGui.GetContentRegionAvail().x - 8, 80, 200);
		let at = ImGui.GetCursorScreenPos();
		let end = ImGui.Vec2(at.x + side, at.y + side);
		let clicked = ImGui.InvisibleButton("outline", .(side, side));
		ImGui.DrawRectFilled(at, end, .(0.18f, 0.19f, 0.22f, 1));
		let look = TilemapTileLook(s, doc, mTilemapTile);
		if (look.valid) ImGui.DrawImage(look.texture, at, end, look.uv0, look.uv1, Color(1, 1, 1, 0.75f));
		ImGui.Vec2 Place(Vector2 p) => .(at.x + p.x * side, end.y - p.y * side);
		let solid = Color(0.3f, 1, 0.45f, 0.95f);
		if (mTilemapCollision.mode == .Full) ImGui.DrawRect(at, end, solid, 0, 2);
		for (let shape in mTilemapCollision.shapes)
			for (int p < shape.points.Count)
			{
				if (p + 1 == shape.points.Count && shape.shape != .Polygon) break;
				ImGui.DrawLine(Place(shape.points[p]), Place(shape.points[(p + 1) % shape.points.Count]), solid, 2);
			}
		let draft = Color(1, 0.8f, 0.2f, 1);
		for (int p < mTilemapOutline.Count)
		{
			let point = Place(mTilemapOutline[p]);
			ImGui.DrawRectFilled(.(point.x - 3, point.y - 3), .(point.x + 3, point.y + 3), draft);
			if (p > 0) ImGui.DrawLine(Place(mTilemapOutline[p - 1]), point, draft);
		}
		if (clicked)
		{
			// sixteenths of the cell
			let mouse = ImGui.GetMousePos();
			float Snap(float v) => Math.Clamp((float)Math.Round(v * 16) / 16, 0, 1);
			mTilemapOutline.Add(.(Snap((mouse.x - at.x) / side), Snap((end.y - mouse.y) / side)));
		}
		if (mTilemapOutline.IsEmpty)
		{
			ImGui.TextDisabled("Click the picture to outline a shape.");
			return;
		}
		int add = -1;
		if (ImGui.SmallButton("Add Polygon")) add = 0;
		ImGui.SameLine();
		if (ImGui.SmallButton("Add Chain")) add = 1;
		ImGui.SameLine();
		if (ImGui.SmallButton("Clear")) mTilemapOutline.Clear();
		if (add >= 0)
		{
			let copy = scope TileCollision();
			copy.CopyFrom(mTilemapCollision);
			copy.mode = .Shapes;
			let shape = new TileShape();
			shape.shape = add == 0 ? .Polygon : .EdgeChain;
			shape.points.AddRange(mTilemapOutline);
			copy.shapes.Add(shape);
			let error = scope String();
			if (s.SetTileCollision(mTilemapTile, copy, error))
			{
				mTilemapCollision.CopyFrom(copy);
				mTilemapOutline.Clear();
			}
			else
				Log.Error(error);
		}
		ImGui.Separator();
	}

	void DrawTilemapTerrains(TilemapEditorSession s)
	{
		let error = scope String();
		let doc = s.ActiveDoc;
		if (doc == null) { ImGui.TextDisabled("No tile set."); return; }
		ImGui.SetNextItemWidth(130);
		ImGui.InputText("##newterrain", mTilemapNewTerrain, 0, "new terrain");
		ImGui.SameLine();
		int add = -1;
		if (ImGui.SmallButton("+ Edges")) add = 0;
		ImGui.SameLine();
		if (ImGui.SmallButton("+ Blob")) add = 1;
		if (add >= 0 && !mTilemapNewTerrain.IsEmpty)
		{
			if (s.AddTerrain(mTilemapNewTerrain, add == 0 ? .Edges : .Blob, error))
			{
				mTilemapTerrain.Set(mTilemapNewTerrain);
				mTilemapNewTerrain.Clear();
			}
			else
				Log.Error(error);
		}
		var terrain = doc.set.FindTerrain(mTilemapTerrain);
		if (terrain == null) return;
		ImGui.SetNextItemWidth(-90);
		if (ImGui.BeginCombo("Terrain", terrain.name))
		{
			for (let other in doc.set.terrains)
				if (ImGui.Selectable(other.name, other == terrain))
				{
					mTilemapTerrain.Set(other.name);
					terrain = other;
				}
			ImGui.EndCombo();
		}
		if (ImGui.SmallButton("Remove Terrain"))
		{
			TilemapLog(s.RemoveTerrain(scope String(terrain.name), error), error);
			return;
		}
		ImGui.TextWrapped("Each square is a pattern of neighbouring cells. Click: use the picked tile for it. Right click: clear.");
		let masks = scope List<uint8>();
		TileNeighbors.Masks(terrain.mode, masks);
		const float Side = 48;
		let columns = Math.Max(1, (int)((ImGui.GetContentRegionAvail().x + 4) / (Side + 8)));
		int column = 0;
		for (let mask in masks)
		{
			if (column > 0) ImGui.SameLine();
			column = (column + 1) % columns;
			ImGui.PushID((int32)mask);
			let rule = terrain.IndexOf(mask);
			let tile = rule >= 0 ? terrain.rules[rule].tile : 0;
			let at = ImGui.GetCursorScreenPos();
			let pressed = DrawTilemapSwatch(s, doc, tile, Side, false);
			let cleared = ImGui.IsItemHovered() && ImGui.IsMouseClicked(1);
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip(tile != 0 ? scope $"mask {mask}: tile {tile}" : scope $"mask {mask}: no rule");
			// the neighbours that belong to the terrain, round the tile
			for (int bit < 8)
			{
				let (x, y) = TileNeighbors.Offsets[bit];
				if (terrain.mode == .Edges && x != 0 && y != 0) continue;
				let centre = ImGui.Vec2(at.x + Side * 0.5f + x * (Side * 0.5f - 5), at.y + Side * 0.5f - y * (Side * 0.5f - 5));
				let set = (mask & (1 << bit)) != 0;
				ImGui.DrawRectFilled(.(centre.x - 4, centre.y - 4), .(centre.x + 4, centre.y + 4),
					set ? Color(0.35f, 0.9f, 0.45f, 0.95f) : Color(0, 0, 0, 0.45f));
			}
			ImGui.PopID();
			if (pressed && mTilemapTile != 0)
			{
				TilemapLog(s.SetRule(scope String(terrain.name), mask, mTilemapTile, error), error);
				return;
			}
			if (cleared && tile != 0)
			{
				TilemapLog(s.ClearRule(scope String(terrain.name), mask, error), error);
				return;
			}
		}
	}

	void DrawTilemapRemoved(TilemapEditorSession s)
	{
		let error = scope String();
		let doc = s.ActiveDoc;
		if (doc == null) { ImGui.TextDisabled("No tile set."); return; }
		if (let tile = doc.set.Find(mTilemapTile))
		{
			let picked = tile.id;
			uint32 with = 0;
			ImGui.SetNextItemWidth(-130);
			if (ImGui.BeginCombo("Replace in map", scope $"#{picked} with..."))
			{
				for (let other in doc.set.tiles)
					if (other != tile && ImGui.Selectable(scope $"#{other.id} {other.name}", false))
						with = other.id;
				ImGui.EndCombo();
			}
			let remove = ImGui.SmallButton("Remove Picked Tile");
			if (with != 0) TilemapLog(s.ReplaceTile(doc.path, picked, doc.path, with, error), error);
			if (remove)
			{
				TilemapLog(s.RemoveTile(picked, error), error);
				return;
			}
		}
		if (doc.set.retired.IsEmpty) ImGui.TextDisabled("No removed tiles.");
		for (let gone in doc.set.retired)
		{
			ImGui.PushID((int32)gone.id);
			ImGui.Text(gone.redirect != 0 ? scope $"#{gone.id} {gone.name} -> #{gone.redirect}" : scope $"#{gone.id} {gone.name}");
			let restore = ImGui.SmallButton("Restore");
			bool replace = false;
			if (mTilemapTile != 0)
			{
				ImGui.SameLine();
				replace = ImGui.SmallButton(scope $"Replace with #{mTilemapTile}###remap");
			}
			ImGui.PopID();
			// either command rebuilds the lists
			if (restore) TilemapLog(s.RestoreTile(gone.id, error), error);
			else if (replace) TilemapLog(s.RemapTile(gone.id, mTilemapTile, error), error);
			if (restore || replace) break;
		}
	}

	void DrawTilemapSources(TilemapEditorSession s)
	{
		let error = scope String();
		let usable = s.IsOpen || !s.docs.IsEmpty;
		ImGui.BeginDisabled(!usable);
		if (ImGui.SmallButton("Update Sources")) TilemapLog(s.UpdateSources(false, error), error);
		ImGui.SameLine();
		if (ImGui.SmallButton("+ New Tiles")) TilemapLog(s.UpdateSources(true, error), error);
		ImGui.SameLine();
		if (ImGui.SmallButton("Check"))
		{
			ClearAndDeleteItems!(mTilemapProblems);
			s.Diagnose(mTilemapProblems);
			mTilemapChecked = true;
		}
		ImGui.EndDisabled();
		for (let message in s.messages) ImGui.TextWrapped(message);
		if (mTilemapChecked)
		{
			ImGui.SeparatorText("Problems");
			if (mTilemapProblems.IsEmpty) ImGui.TextDisabled("None found.");
			for (let message in mTilemapProblems) ImGui.TextWrapped(message);
		}
	}

	// ---- status, keys, dialogs ----

	void DrawTilemapStatus(TilemapEditorSession s)
	{
		let text = scope String();
		if (s.IsOpen && s.layer >= 0 && s.layer < s.grid.layers.Count)
			text.AppendF("layer {}  undo {}/{}", s.grid.layers[s.layer].name, s.UndoCount, s.UndoCount + s.RedoCount);
		if (mTilemapCursorOn) text.AppendF("  ({}, {})", mTilemapCursorX, mTilemapCursorY);
		if (!s.status.IsEmpty) text.AppendF("   {}", s.status);
		ImGui.TextDisabled(text);
	}

	void DrawTilemapShortcuts(TilemapEditorSession s)
	{
		if (!mTilemapFocused || ImGui.IsAnyItemActive() && !s.IsDragging) return;
		let error = scope String();
		if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
		{
			if (ImGui.IsKeyPressed(ImGui.Key.S) && (s.IsOpen || !s.docs.IsEmpty)) TilemapLog(SaveTilemap(error), error);
			if (ImGui.IsKeyPressed(ImGui.Key.Zero)) mTilemapFitFrames = 1;
			return;
		}
		if (ImGui.IsKeyPressed(ImGui.Key.Escape)) s.CancelDrag();
		if (ImGui.IsKeyPressed(ImGui.Key.G)) mTilemapGridLines = !mTilemapGridLines;
		if (ImGui.IsKeyPressed(ImGui.Key.C)) mTilemapShowCollision = !mTilemapShowCollision;
		for (int i < sTilemapTools.Count)
			if (ImGui.IsKeyPressed(i == 0 ? ImGui.Key.B : i == 1 ? ImGui.Key.E : i == 2 ? ImGui.Key.R : i == 3 ? ImGui.Key.F : ImGui.Key.I))
			{
				s.CancelDrag();
				s.tool = sTilemapTools[i];
			}
	}

	void DrawTilemapDialogs(TilemapEditorSession s)
	{
		if (mTilemapOpenPath) { ImGui.OpenPopup("Tilemap File"); mTilemapOpenPath = false; }
		if (mTilemapOpenUnsaved) { ImGui.OpenPopup("Unsaved Tilemap"); mTilemapOpenUnsaved = false; }
		let error = scope String();

		if (ImGui.BeginPopupModal("Tilemap File", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			char8* prompt;
			switch (mTilemapPathAction)
			{
			case .NewMap: prompt = "New tilemap, in the project (.ttilemap):";
			case .NewTileSet: prompt = "New tile set, in the project (.ttileset):";
			case .OpenTileSet: prompt = "Tile set to open (.ttileset):";
			case .ImportSheet: prompt = "Sprite sheet in the tile set's folder (.tsprites):";
			default: prompt = "Tilemap to open (.ttilemap):";
			}
			ImGui.Text(StringView(prompt));
			ImGui.SetNextItemWidth(520);
			let enter = ImGui.InputText("##path", mTilemapPathText, ImGui.InputFlags.EnterReturnsTrue);
			if (ImGui.Button("OK") || enter)
			{
				let path = scope String(mTilemapPathText);
				let action = mTilemapPathAction;
				mTilemapPathAction = .None;
				ImGui.CloseCurrentPopup();
				switch (action)
				{
				case .NewMap:
					TilemapLog(s.New(path, error), error);
					OnTilemapOpened();
				case .OpenMap: OpenTilemap(path);
				case .NewTileSet: TilemapLog(s.NewTileSet(path, error), error);
				case .OpenTileSet: OpenTilemapTileSet(path);
				case .ImportSheet: TilemapLog(s.ImportSheet(path, error), error);
				default:
				}
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel")) { mTilemapPathAction = .None; ImGui.CloseCurrentPopup(); }
			ImGui.EndPopup();
		}

		if (ImGui.BeginPopupModal("Unsaved Tilemap", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.Text("Save these changes?");
			if (s.IsMapDirty) ImGui.BulletText(scope String(s.path));
			for (let doc in s.docs)
				if (doc.dirty) ImGui.BulletText(scope String(doc.path));
			if (ImGui.Button("Save"))
			{
				if (SaveTilemap(error)) RunTilemapUnsavedAction();
				else Log.Error(error);
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Discard"))
			{
				RunTilemapUnsavedAction();
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel"))
			{
				mTilemapUnsavedAction = .None;
				ImGui.CloseCurrentPopup();
			}
			ImGui.EndPopup();
		}
	}
}
