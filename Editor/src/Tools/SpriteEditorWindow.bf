using System;
using System.IO;
using System.Collections;
using Bgfx;
using Tallow;

namespace Tallow.Editor;

/// The Sprite Editor tab (D9.5): edits a `.tsprites` sheet and packs it into a `.tatlas` (Engine/src/Sprites). Tools and
/// slicing on the left; the picture with its regions (or a packed atlas page) in the middle; the picked region, region
/// list, removed regions, animations, atlas and problems on the right. Every command goes through
/// `SpriteEditorSession`, which `--sprite-editor-test` drives headless. Opened from the Project panel (double-click a
/// `.tsprites` or `.tatlas`, "Edit Sprites" on a picture) or Window > Sprite Editor.
extension EditorApp
{
	enum SpritePathAction { None, ImportPicture, OpenSheet, OpenAtlas }
	enum SpriteUnsavedAction { None, OpenSheet, ImportPicture, CloseSheet, CloseWindow }

	SpriteEditorSession mSprite ~ delete _;
	bool mShowSprite;
	bool mDockSprite;
	bool mSpriteFocus;
	bool mSpriteFocused;
	int64 mSpriteFocusAfter = 5;
	int mSpriteFitFrames = 30; // refits while a newly docked tab settles to its size
	bool mSpritePanning;
	ImGui.Vec2 mSpriteLastMouse;
	ImagePoint mSpriteCursor;
	bool mSpriteCursorOn;
	bgfx.TextureHandle mSpriteTexture = .() { idx = uint16.MaxValue };
	int mSpriteTexRevision = -1;
	bool mSpriteViewAtlas;
	int32 mSpriteAtlasPage;
	bgfx.TextureHandle mSpriteAtlasTexture = .() { idx = uint16.MaxValue };
	int mSpriteAtlasTexRevision = -1;
	int32 mSpriteAtlasTexPage = -1;
	// edit fields, refilled from the session while no widget is held
	uint32 mSpriteEditId;
	String mSpriteName = new .() ~ delete _;
	int32[4] mSpriteRect, mSpriteBorder;
	float[2] mSpritePivot;
	float mSpritePpu;
	SpriteSlicing mSpriteSlicing = new .() ~ delete _;
	int mSpriteSlicingRevision = -1;
	bool mSpriteByCount;
	String mSpriteClip = new .() ~ delete _;
	String mSpriteClipName = new .() ~ delete _;
	String mSpriteNewClip = new .() ~ delete _;
	List<float> mSpriteDurations = new .() ~ delete _;
	bool mSpritePlaying = true;
	double mSpriteClipTime;
	SpriteAtlasSettings mSpriteAtlasEdit = new .() ~ delete _;
	// dialogs
	bool mSpriteOpenPath, mSpriteOpenUnsaved;
	SpritePathAction mSpritePathAction;
	String mSpritePathText = new .() ~ delete _;
	SpriteUnsavedAction mSpriteUnsavedAction;
	String mSpritePendingPath = new .() ~ delete _;

	SpriteEditorSession SpriteSession => mSprite ?? (mSprite = new .());

	void ShowSpriteEditor()
	{
		mShowSprite = true;
		mDockSprite = true;
		mSpriteFocus = true;
	}

	void SpriteLog(bool ok, String error)
	{
		if (!ok) Log.Error(error);
	}

	/// Opens a `.tsprites` (a full path). With unsaved changes in the open one, asks first.
	void OpenSpriteSheet(StringView path)
	{
		let s = SpriteSession;
		ShowSpriteEditor();
		if (s.IsOpen && s.path == path) return;
		if (AskSpriteUnsaved(.OpenSheet, path)) return;
		let error = scope String();
		SpriteLog(s.Open(path, error), error);
		OnSpriteSheetOpened();
	}

	/// A picture's sheet: `<name>.tsprites` beside it, sliced by alpha when it does not exist yet.
	void ImportSpritePicture(StringView path)
	{
		let s = SpriteSession;
		ShowSpriteEditor();
		if (s.IsOpen && s.path == SpriteEditorSession.SheetPath(path, .. scope .())) return;
		if (AskSpriteUnsaved(.ImportPicture, path)) return;
		let error = scope String();
		SpriteLog(s.Import(path, error), error);
		OnSpriteSheetOpened();
	}

	void OnSpriteSheetOpened()
	{
		mSpriteFitFrames = 30;
		mSpriteViewAtlas = false;
		mSpriteSlicingRevision = -1;
		mSpriteClip.Clear();
	}

	/// Opens a `.tatlas`, and its first sheet when none is open.
	void OpenSpriteAtlas(StringView path)
	{
		let s = SpriteSession;
		ShowSpriteEditor();
		if (s.atlasPath != path)
		{
			let error = scope String();
			if (!s.OpenAtlas(path, error)) { Log.Error(error); return; }
			mSpriteAtlasPage = 0;
		}
		if (!s.IsOpen && !s.atlas.sheets.IsEmpty)
		{
			let first = scope String();
			let folder = Path.GetDirectoryPath(s.atlasPath, .. scope .());
			first.AppendF("{}/{}", folder, s.atlas.sheets[0]);
			OpenSpriteSheet(first);
		}
		mSpriteViewAtlas = s.cooked != null;
	}

	/// True when the open sheet has unsaved changes: the action waits for Save / Discard / Cancel.
	bool AskSpriteUnsaved(SpriteUnsavedAction action, StringView path)
	{
		if (mSprite == null || !mSprite.IsDirty) return false;
		mSpriteUnsavedAction = action;
		mSpritePendingPath.Set(path);
		mSpriteOpenUnsaved = true;
		ShowSpriteEditor();
		return true;
	}

	/// Runs the waiting action once the sheet was saved or its changes may go.
	void RunSpriteUnsavedAction()
	{
		let action = mSpriteUnsavedAction;
		mSpriteUnsavedAction = .None;
		mSprite.Close();
		OnSpriteSheetOpened();
		switch (action)
		{
		case .OpenSheet: OpenSpriteSheet(scope String(mSpritePendingPath));
		case .ImportPicture: ImportSpritePicture(scope String(mSpritePendingPath));
		case .CloseWindow: mShowSprite = false;
		default:
		}
	}

	/// Ctrl+Z / Ctrl+Y while the Sprite Editor has focus. True when it took the key.
	bool SpriteUndo(bool redo)
	{
		if (!mShowSprite || !mSpriteFocused || mSprite == null) return false;
		if (redo) mSprite.Redo(); else mSprite.Undo();
		return true;
	}

	void DrawSpriteEditor()
	{
		if (!mShowSprite)
		{
			mSpriteFocused = false;
			return;
		}
		if (mDockSprite && mAssetCenterDock != 0)
		{
			ImGui.SetNextWindowDockID(mAssetCenterDock);
			mDockSprite = false;
		}
		if (mSpriteFocus && Time.FrameCount > mSpriteFocusAfter)
		{
			ImGui.SetNextWindowFocus();
			mSpriteFocus = false;
		}
		let s = SpriteSession;
		bool open = true;
		let title = scope String();
		if (s.IsOpen) Path.GetFileName(s.path, title);
		else title.Append("No sheet");
		if (s.IsDirty) title.Append('*');
		title.Append(" - Sprite Editor###Sprite Editor");
		let visible = ImGui.Begin(title, &open, ImGui.WindowFlags.MenuBar);
		mSpriteFocused = visible && ImGui.IsWindowFocused(ImGui.HoveredFlags.ChildWindows);
		if (visible)
		{
			// a drag on the picture holds the canvas, but the fields should follow it
			if (!ImGui.IsAnyItemActive() || s.Dragging) SyncSpriteFields(s);
			DrawSpriteMenu(s);
			let height = ImGui.GetContentRegionAvail().y - ImGui.GetFrameHeight() - 4;
			ImGui.BeginChild("spritetools", .(210, height), 1);
			DrawSpriteTools(s);
			ImGui.EndChild();
			ImGui.SameLine();
			let panelWidth = 320.0f;
			let viewWidth = Math.Max(ImGui.GetContentRegionAvail().x - panelWidth - 8, 120);
			ImGui.BeginChild("spritecanvas", .(viewWidth, height), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse);
			DrawSpriteCanvas(s);
			ImGui.EndChild();
			ImGui.SameLine();
			ImGui.BeginChild("spritepanels", .(0, height), 1);
			DrawSpritePanels(s);
			ImGui.EndChild();
			DrawSpriteStatus(s);
			DrawSpriteShortcuts(s);
		}
		DrawSpriteDialogs(s);
		ImGui.End();
		if (!open && !AskSpriteUnsaved(.CloseWindow, ""))
			mShowSprite = false;
	}

	void SyncSpriteFields(SpriteEditorSession s)
	{
		mSpriteEditId = s.selected;
		if (let region = s.Selected)
		{
			mSpriteName.Set(region.name);
			mSpriteRect = .(region.rect.x, region.rect.y, region.rect.width, region.rect.height);
			mSpriteBorder = .(region.border.left, region.border.bottom, region.border.right, region.border.top);
			mSpritePivot = .(region.pivot.x, region.pivot.y);
		}
		mSpritePpu = s.sheet.pixelsPerUnit;
		// the slicing fields keep what was typed until the sheet changes
		if (mSpriteSlicingRevision != s.Revision)
		{
			mSpriteSlicingRevision = s.Revision;
			mSpriteSlicing.CopyFrom(s.sheet.slicing);
			mSpriteByCount = mSpriteSlicing.columns > 0 || mSpriteSlicing.rows > 0;
		}
		if (s.sheet.FindClip(mSpriteClip) == null)
		{
			mSpriteClip.Clear();
			if (!s.sheet.clips.IsEmpty) mSpriteClip.Set(s.sheet.clips[0].name);
		}
		mSpriteClipName.Set(mSpriteClip);
		mSpriteDurations.Clear();
		if (let clip = s.sheet.FindClip(mSpriteClip))
			for (let frame in clip.frames) mSpriteDurations.Add(frame.duration);
		mSpriteAtlasEdit.CopyFrom(s.atlas.settings);
	}

	void OpenSpritePath(SpritePathAction action)
	{
		mSpritePathAction = action;
		mSpritePathText.Clear();
		if (Project.Current != null)
		{
			mSpritePathText.Set(Assets.ProjectPath);
			mSpritePathText.Append('/');
			// a file picked in the Project panel is the natural starting point
			if (!mSelectedAsset.IsEmpty) mSpritePathText.Set(mSelectedAsset);
		}
		mSpriteOpenPath = true;
	}

	/// `<folder of the sheet>/<sheet>.tatlas`: opened if it exists, else started with this sheet.
	void NewSpriteAtlas(SpriteEditorSession s)
	{
		let path = scope String(s.path);
		if (path.EndsWith(".tsprites")) path.RemoveFromEnd(".tsprites".Length);
		path.Append(".tatlas");
		let error = scope String();
		if (!s.OpenAtlas(path, error) || !s.AddSheetToAtlas(error)) Log.Error(error);
		mSpriteAtlasPage = 0;
	}

	void DrawSpriteMenu(SpriteEditorSession s)
	{
		if (!ImGui.BeginMenuBar()) return;
		let error = scope String();
		if (ImGui.BeginMenu("File"))
		{
			if (ImGui.MenuItem("Import Picture...")) OpenSpritePath(.ImportPicture);
			if (ImGui.MenuItem("Open Sheet...")) OpenSpritePath(.OpenSheet);
			if (ImGui.MenuItem("Save", "Ctrl+S", false, s.IsOpen)) SpriteLog(s.Save(error), error);
			if (ImGui.MenuItem("Reimport Picture", null, false, s.IsOpen)) SpriteLog(s.Reimport(error), error);
			ImGui.Separator();
			if (ImGui.MenuItem("Open Atlas...")) OpenSpritePath(.OpenAtlas);
			if (ImGui.MenuItem("Atlas for This Sheet", null, false, s.IsOpen && !s.HasAtlas)) NewSpriteAtlas(s);
			ImGui.Separator();
			if (ImGui.MenuItem("Close Sheet", null, false, s.IsOpen) && !AskSpriteUnsaved(.CloseSheet, ""))
			{
				s.Close();
				OnSpriteSheetOpened();
			}
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Edit"))
		{
			if (ImGui.MenuItem("Undo", "Ctrl+Z", false, s.UndoCount > 0)) s.Undo();
			if (ImGui.MenuItem("Redo", "Ctrl+Y", false, s.RedoCount > 0)) s.Redo();
			ImGui.Separator();
			if (ImGui.MenuItem("Remove Region", "Delete", false, s.selected != 0)) SpriteLog(s.Remove(s.selected, error), error);
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("View"))
		{
			if (ImGui.MenuItem("Fit", "Ctrl+0")) mSpriteFitFrames = 1;
			if (ImGui.MenuItem("Picture", null, !mSpriteViewAtlas)) mSpriteViewAtlas = false;
			if (ImGui.MenuItem("Atlas Page", null, mSpriteViewAtlas, s.cooked != null)) mSpriteViewAtlas = true;
			ImGui.EndMenu();
		}
		ImGui.EndMenuBar();
	}

	static readonly SpriteEditorTool[?] sSpriteTools = .(.Select, .Create, .Pivot, .Border);
	static readonly char8*[?] sSpriteToolKeys = .("V", "N", "P", "B");

	void DrawSpriteTools(SpriteEditorSession s)
	{
		ImGui.SeparatorText("Tools");
		for (int i < sSpriteTools.Count)
		{
			let tool = sSpriteTools[i];
			if (ImGui.Selectable(scope $"{tool.Name} ({StringView(sSpriteToolKeys[i])})", s.tool == tool))
			{
				s.CancelDrag();
				s.tool = tool;
				mSpriteViewAtlas = false;
			}
		}
		if (!s.IsOpen)
		{
			ImGui.Separator();
			if (ImGui.Button("Import Picture...", .(-1, 0))) OpenSpritePath(.ImportPicture);
			if (ImGui.Button("Open Sheet...", .(-1, 0))) OpenSpritePath(.OpenSheet);
			return;
		}
		let error = scope String();
		ImGui.SeparatorText("Slicing");
		ImGui.PushID("slicing");
		let sl = mSpriteSlicing;
		for (let mode in Enum.GetValues<SpriteSliceMode>())
		{
			if (mode != .Manual) ImGui.SameLine();
			if (ImGui.RadioButton(mode.ToString(.. scope .()), sl.mode == mode)) sl.mode = mode;
		}
		void Number(char8* label, ref int32 value)
		{
			ImGui.SetNextItemWidth(110);
			ImGui.DragInt(label, ref value, 0.25f, 0, SpriteSheet.MaxImageSize);
		}
		if (sl.mode == .Grid)
		{
			if (ImGui.RadioButton("Cell size", !mSpriteByCount)) { mSpriteByCount = false; sl.columns = sl.rows = 0; if (sl.cellWidth == 0) sl.cellWidth = sl.cellHeight = 32; }
			ImGui.SameLine();
			if (ImGui.RadioButton("Count", mSpriteByCount)) { mSpriteByCount = true; sl.cellWidth = sl.cellHeight = 0; if (sl.columns == 0) sl.columns = sl.rows = 4; }
			if (mSpriteByCount) { Number("Columns", ref sl.columns); Number("Rows", ref sl.rows); }
			else { Number("Cell width", ref sl.cellWidth); Number("Cell height", ref sl.cellHeight); }
			Number("Offset X", ref sl.offsetX); Number("Offset Y", ref sl.offsetY);
			Number("Spacing X", ref sl.spacingX); Number("Spacing Y", ref sl.spacingY);
			ImGui.Checkbox("Skip empty cells", ref sl.skipEmpty);
		}
		else if (sl.mode == .Auto)
		{
			Number("Merge distance", ref sl.mergeDistance);
			Number("Minimum size", ref sl.minSize);
		}
		else ImGui.TextWrapped("Regions are cut by hand with the New Region tool.");
		if (sl.mode != .Manual)
		{
			ImGui.SetNextItemWidth(110);
			ImGui.DragInt("Alpha above", ref sl.alphaThreshold, 0.25f, 0, 254);
			ImGui.SetNextItemWidth(110);
			ImGui.InputText("Prefix", sl.prefix, 0, "picture name");
			ImGui.SetNextItemWidth(110);
			ImGui.DragFloat2("Pivot", &sl.pivot.x, 0.01f);
		}
		if (ImGui.Button("Apply Slicing", .(-1, 0))) SpriteLog(s.Slice(sl, error), error);
		if (ImGui.Button("Reimport Picture", .(-1, 0))) SpriteLog(s.Reimport(error), error);
		ImGui.PopID();

		ImGui.SeparatorText("Sheet");
		ImGui.TextDisabled(scope $"{s.sheet.source}  {s.sheet.width}x{s.sheet.height}");
		ImGui.SetNextItemWidth(110);
		ImGui.DragFloat("Pixels/unit", ref mSpritePpu, 0.5f, 0.001f, 100000, "%.4g");
		if (ImGui.IsItemDeactivatedAfterEdit()) SpriteLog(s.SetPixelsPerUnit(mSpritePpu, error), error);
		if (ImGui.Button("Save", .(-1, 0))) SpriteLog(s.Save(error), error);

		ImGui.SeparatorText("View");
		ImGui.TextDisabled(scope $"{(int)Math.Round(s.zoom * 100)}%");
		ImGui.SameLine();
		if (ImGui.SmallButton("Fit")) mSpriteFitFrames = 1;
		ImGui.TextWrapped("Wheel zooms; middle drag or Space + drag pans.");
	}

	static void DestroySpriteTexture(ref bgfx.TextureHandle texture)
	{
		if (texture.Valid) bgfx.destroy_texture(texture);
		texture.idx = uint16.MaxValue;
	}

	void UploadSpriteTextures(SpriteEditorSession s)
	{
		EnsureImageChecker();
		if (mSpriteTexRevision != s.PictureRevision)
		{
			mSpriteTexRevision = s.PictureRevision;
			DestroySpriteTexture(ref mSpriteTexture);
			if (s.HasPicture)
				mSpriteTexture = bgfx.create_texture_2d((uint16)s.pictureWidth, (uint16)s.pictureHeight, false, 1, .RGBA8, Gfx.SamplerPointClamp,
					bgfx.copy(s.pixels.Ptr, (uint32)s.pixels.Count), 0);
		}
		let cooked = s.cooked;
		if (cooked == null || cooked.pages.IsEmpty) { mSpriteViewAtlas = false; return; }
		mSpriteAtlasPage = Math.Clamp(mSpriteAtlasPage, 0, (int32)cooked.pages.Count - 1);
		if (mSpriteAtlasTexRevision == s.AtlasRevision && mSpriteAtlasTexPage == mSpriteAtlasPage) return;
		mSpriteAtlasTexRevision = s.AtlasRevision;
		mSpriteAtlasTexPage = mSpriteAtlasPage;
		DestroySpriteTexture(ref mSpriteAtlasTexture);
		let page = cooked.pages[mSpriteAtlasPage];
		mSpriteAtlasTexture = bgfx.create_texture_2d((uint16)page.width, (uint16)page.height, false, 1, .RGBA8, Gfx.SamplerPointClamp,
			bgfx.copy(page.pixels.CArray(), (uint32)page.pixels.Count), 0);
	}

	void DrawSpriteCanvas(SpriteEditorSession s)
	{
		UploadSpriteTextures(s);
		if (s.cooked != null)
		{
			if (ImGui.RadioButton("Picture", !mSpriteViewAtlas)) mSpriteViewAtlas = false;
			ImGui.SameLine();
			if (ImGui.RadioButton("Atlas page", mSpriteViewAtlas)) mSpriteViewAtlas = true;
			if (mSpriteViewAtlas && s.cooked.pages.Count > 1)
			{
				for (int32 i < (int32)s.cooked.pages.Count)
				{
					ImGui.SameLine();
					ImGui.PushID(i);
					if (ImGui.Selectable(scope $"{i + 1}", mSpriteAtlasPage == i, 0, .(20, 0))) mSpriteAtlasPage = i;
					ImGui.PopID();
				}
			}
		}
		let origin = ImGui.GetCursorScreenPos();
		var size = ImGui.GetContentRegionAvail();
		size.x = Math.Max(size.x, 32); size.y = Math.Max(size.y, 32);
		ImGui.InvisibleButton("canvas", size);
		let hovered = ImGui.IsItemHovered();
		let mouse = ImGui.GetMousePos();
		ImGui.PushClipRect(origin, .(origin.x + size.x, origin.y + size.y));
		ImGui.DrawRectFilled(origin, .(origin.x + size.x, origin.y + size.y), .(0.11f, 0.11f, 0.12f, 1));
		mSpriteCursorOn = false;
		if (mSpriteViewAtlas && s.cooked != null) DrawSpriteAtlasPage(s, origin, size, hovered, mouse);
		else if (s.IsOpen) DrawSpritePicture(s, origin, size, hovered, mouse);
		else ImGui.DrawText(.(origin.x + 12, origin.y + 12), .(0.7f, 0.7f, 0.7f, 1), "Import a picture or open a .tsprites sheet.");
		ImGui.PopClipRect();
	}

	void DrawSpritePicture(SpriteEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size, bool hovered, ImGui.Vec2 mouse)
	{
		let width = s.HasPicture ? s.pictureWidth : s.sheet.width, height = s.HasPicture ? s.pictureHeight : s.sheet.height;
		if (mSpriteFitFrames > 0) { s.Fit(width, height, size.x, size.y); mSpriteFitFrames--; }
		let local = ImGui.Vec2(mouse.x - origin.x, mouse.y - origin.y);
		let point = s.ViewToPicture(local.x, local.y, size.x, size.y);
		mSpriteCursor = point;
		mSpriteCursorOn = hovered;

		// pan: middle drag, or Space + left drag
		let space = ImGui.IsKeyDown(ImGui.Key.Space) && (!ImGui.IsAnyItemActive() || mSpritePanning || hovered);
		if (hovered && (ImGui.IsMouseClicked(2) || (space && ImGui.IsMouseClicked(0)))) { mSpritePanning = true; mSpriteLastMouse = mouse; }
		if (mSpritePanning)
		{
			s.Pan(mouse.x - mSpriteLastMouse.x, mouse.y - mSpriteLastMouse.y);
			mSpriteLastMouse = mouse;
			if (!ImGui.IsMouseDown(2) && !ImGui.IsMouseDown(0)) mSpritePanning = false;
		}
		else if (hovered && ImGui.IsMouseClicked(0))
			s.PointerDown(point);
		if (s.Dragging && !mSpritePanning)
		{
			if (ImGui.IsMouseDown(0)) s.PointerMove(point);
			else s.PointerUp(point);
		}
		if (hovered && Input.MouseWheel != 0)
			s.ZoomAt(Input.MouseWheel > 0 ? 1.25f : 0.8f, local.x, local.y, size.x, size.y);

		ImGui.Vec2 At(float x, float y)
		{
			let view = s.PictureToView(x, y, size.x, size.y);
			return .(origin.x + view.x, origin.y + view.y);
		}
		let tl = At(0, 0), br = At(width, height);
		ImGui.DrawImage(mImageChecker.idx, tl, br, .(0, 0), .((br.x - tl.x) / 16, (br.y - tl.y) / 16), true);
		if (mSpriteTexture.Valid) ImGui.DrawImage(mSpriteTexture.idx, tl, br, .White, false);
		ImGui.DrawRect(.(tl.x - 1, tl.y - 1), .(br.x + 1, br.y + 1), .(0, 0, 0, 0.8f));

		// regions, the picked one last
		let sheetHeight = s.sheet.height;
		SpriteRegion picked = s.Selected;
		for (let region in s.sheet.regions)
		{
			if (region == picked) continue;
			let r = region.rect;
			let a = At(r.x, sheetHeight - (r.y + r.height)), b = At(r.x + r.width, sheetHeight - r.y);
			ImGui.DrawRect(a, b, region.manual ? Color(1, 0.62f, 0.25f, 0.9f) : Color(0.3f, 0.85f, 1, 0.85f));
			let label = scope $"{region.id}";
			let text = ImGui.CalcStringSize(label);
			if (b.x - a.x > text.x + 6 && b.y - a.y > text.y + 4)
			{
				ImGui.DrawRectFilled(.(a.x + 1, a.y + 1), .(a.x + text.x + 5, a.y + text.y + 1), .(0, 0, 0, 0.6f));
				ImGui.DrawText(.(a.x + 3, a.y + 1), .(1, 1, 1, 0.9f), label);
			}
		}
		if (picked != null)
		{
			SpriteRect r; Vector2 pivot; SpriteBorder border;
			s.Shown(picked, out r, out pivot, out border);
			float x0 = r.x, x1 = r.x + r.width, y0 = sheetHeight - (r.y + r.height), y1 = sheetHeight - r.y;
			// nine-slice guides
			if (!border.IsZero || s.tool == .Border)
			{
				let guide = Color(0.35f, 1, 0.45f, 0.95f);
				for (let x in float[2](x0 + border.left, x1 - border.right)) ImGui.DrawLine(At(x, y0), At(x, y1), guide);
				for (let y in float[2](y0 + border.top, y1 - border.bottom)) ImGui.DrawLine(At(x0, y), At(x1, y), guide);
			}
			ImGui.DrawRect(At(x0, y0), At(x1, y1), .(1, 0.95f, 0.2f, 1), 0, 2);
			if (s.tool == .Select)
				for (int hy < 3)
					for (int hx < 3)
					{
						if (hx == 1 && hy == 1) continue;
						let h = At(x0 + (x1 - x0) * hx * 0.5f, y0 + (y1 - y0) * hy * 0.5f);
						ImGui.DrawRectFilled(.(h.x - 3.5f, h.y - 3.5f), .(h.x + 3.5f, h.y + 3.5f), .(1, 0.95f, 0.2f, 1));
					}
			let p = At(x0 + pivot.x * r.width, y1 - pivot.y * r.height);
			ImGui.DrawLine(.(p.x - 9, p.y), .(p.x + 9, p.y), .(1, 0.25f, 0.75f, 1), 2);
			ImGui.DrawLine(.(p.x, p.y - 9), .(p.x, p.y + 9), .(1, 0.25f, 0.75f, 1), 2);
			ImGui.DrawCircle(p, 5, .(1, 1, 1, 0.9f), 1.5f);
		}
		let cut = s.NewRect;
		if (cut.width > 0 && cut.height > 0)
			ImGui.DrawRect(At(cut.x, sheetHeight - (cut.y + cut.height)), At(cut.x + cut.width, sheetHeight - cut.y), .(1, 1, 1, 1), 0, 2);
	}

	/// The packed page, fitted to the view; hovering names a region, clicking picks it when it is the open sheet's.
	void DrawSpriteAtlasPage(SpriteEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size, bool hovered, ImGui.Vec2 mouse)
	{
		let cooked = s.cooked;
		if (mSpriteAtlasPage >= cooked.pages.Count || !mSpriteAtlasTexture.Valid) return;
		let page = cooked.pages[mSpriteAtlasPage];
		var scale = Math.Min((size.x - 32) / page.width, (size.y - 32) / page.height);
		scale = Math.Max(scale >= 1 ? (float)Math.Floor(scale) : scale, 0.01f);
		let tl = ImGui.Vec2((float)Math.Floor(origin.x + (size.x - page.width * scale) * 0.5f), (float)Math.Floor(origin.y + (size.y - page.height * scale) * 0.5f));
		let br = ImGui.Vec2(tl.x + page.width * scale, tl.y + page.height * scale);
		ImGui.DrawImage(mImageChecker.idx, tl, br, .(0, 0), .((br.x - tl.x) / 16, (br.y - tl.y) / 16), true);
		ImGui.DrawImage(mSpriteAtlasTexture.idx, tl, br, .White, false);
		ImGui.DrawRect(.(tl.x - 1, tl.y - 1), .(br.x + 1, br.y + 1), .(0, 0, 0, 0.8f));
		let openName = scope String();
		let isListed = s.IsOpen && s.AtlasName(s.path, openName);
		for (let entry in cooked.entries)
		{
			if (entry.page != mSpriteAtlasPage) continue;
			let r = entry.rect;
			let a = ImGui.Vec2(tl.x + r.x * scale, tl.y + (page.height - (r.y + r.height)) * scale);
			let b = ImGui.Vec2(tl.x + (r.x + r.width) * scale, tl.y + (page.height - r.y) * scale);
			let ours = isListed && cooked.sheets[entry.sheet].path == openName;
			let picked = ours && entry.id == s.selected;
			ImGui.DrawRect(a, b, picked ? Color(1, 0.95f, 0.2f, 1) : Color(0.3f, 0.85f, 1, 0.7f), 0, picked ? 2 : 1);
			if (hovered && mouse.x >= a.x && mouse.x < b.x && mouse.y >= a.y && mouse.y < b.y)
			{
				ImGui.SetTooltip(scope $"{cooked.sheets[entry.sheet].path}\n#{entry.id} {entry.name}{entry.rotated ? " (rotated)" : ""}\n{r.x}, {r.y}  {r.width}x{r.height}");
				if (ours && ImGui.IsMouseClicked(0)) s.Select(entry.id);
			}
		}
		ImGui.DrawText(.(tl.x, br.y + 4), .(0.7f, 0.7f, 0.7f, 1), scope $"{page.width}x{page.height}  page {mSpriteAtlasPage + 1}/{cooked.pages.Count}");
	}

	static void SpriteRegionLabel(SpriteSheet sheet, uint32 id, String outLabel)
	{
		if (let region = sheet.Find(id)) outLabel.AppendF("#{} {}", id, region.name);
		else if (let gone = sheet.FindRetired(id)) outLabel.AppendF("#{} {} (removed)", id, gone.name);
		else outLabel.AppendF("#{} (unknown)", id);
	}

	/// A combo of the live regions. Returns the picked ID, or `current`.
	static uint32 SpriteRegionCombo(SpriteSheet sheet, char8* label, uint32 current, bool allowNone)
	{
		var result = current;
		let preview = scope String();
		if (current == 0) preview.Append("(none)");
		else SpriteRegionLabel(sheet, current, preview);
		if (ImGui.BeginCombo(label, preview))
		{
			if (allowNone && ImGui.Selectable("(none)", current == 0)) result = 0;
			for (let region in sheet.regions)
				if (ImGui.Selectable(scope $"#{region.id} {region.name}", region.id == current)) result = region.id;
			ImGui.EndCombo();
		}
		return result;
	}

	void DrawSpritePanels(SpriteEditorSession s)
	{
		if (s.IsOpen)
		{
			if (ImGui.CollapsingHeader("Region", ImGui.TreeFlags.DefaultOpen)) DrawSpriteRegion(s);
			if (ImGui.CollapsingHeader(scope $"Regions ({s.sheet.regions.Count})###regions", ImGui.TreeFlags.DefaultOpen)) DrawSpriteRegionList(s);
			if (!s.sheet.retired.IsEmpty && ImGui.CollapsingHeader(scope $"Removed ({s.sheet.retired.Count})###removed", ImGui.TreeFlags.DefaultOpen))
				DrawSpriteRemoved(s);
			if (ImGui.CollapsingHeader(scope $"Animations ({s.sheet.clips.Count})###clips", ImGui.TreeFlags.DefaultOpen)) DrawSpriteClips(s);
		}
		if (ImGui.CollapsingHeader("Atlas", ImGui.TreeFlags.DefaultOpen)) DrawSpriteAtlasPanel(s);
		let problems = scope List<String>();
		defer { ClearAndDeleteItems!(problems); }
		s.Diagnose(problems);
		let count = problems.Count + (s.IsOpen ? s.report.messages.Count : 0);
		if (count > 0 && ImGui.CollapsingHeader(scope $"Problems ({count})###problems", ImGui.TreeFlags.DefaultOpen))
		{
			for (let message in problems) ImGui.TextWrapped(message);
			if (s.IsOpen)
				for (let message in s.report.messages) ImGui.TextWrapped(message);
		}
	}

	void DrawSpriteRegion(SpriteEditorSession s)
	{
		// the fields' region, which stays the old one for the frame a click elsewhere ends an edit
		let region = s.sheet.Find(mSpriteEditId);
		if (region == null)
		{
			ImGui.TextDisabled("Pick a region on the picture or in the list.");
			return;
		}
		let id = mSpriteEditId;
		let error = scope String();
		ImGui.PushID("region");
		ImGui.TextDisabled(scope $"ID {id}  {region.manual ? "cut by hand" : "sliced"}");
		ImGui.SetNextItemWidth(-70);
		ImGui.InputText("Name", mSpriteName);
		if (ImGui.IsItemDeactivatedAfterEdit()) SpriteLog(s.Rename(id, mSpriteName, error), error);
		bool apply = false;
		void IntField(char8* label, ref int32 value)
		{
			ImGui.SetNextItemWidth(90);
			ImGui.DragInt(label, ref value, 0.25f, 0, SpriteSheet.MaxImageSize);
			if (ImGui.IsItemDeactivatedAfterEdit()) apply = true;
		}
		IntField("X", ref mSpriteRect[0]); ImGui.SameLine(160); IntField("Y", ref mSpriteRect[1]);
		IntField("W", ref mSpriteRect[2]); ImGui.SameLine(160); IntField("H", ref mSpriteRect[3]);
		if (apply) SpriteLog(s.SetRect(id, .(mSpriteRect[0], mSpriteRect[1], mSpriteRect[2], mSpriteRect[3]), error), error);
		ImGui.SetNextItemWidth(-70);
		ImGui.DragFloat2("Pivot", &mSpritePivot[0], 0.01f);
		if (ImGui.IsItemDeactivatedAfterEdit()) SpriteLog(s.SetPivot(id, .(mSpritePivot[0], mSpritePivot[1]), error), error);
		void Preset(char8* label, float x, float y)
		{
			if (ImGui.SmallButton(label)) SpriteLog(s.SetPivot(id, .(x, y), error), error);
		}
		Preset("Center", 0.5f, 0.5f); ImGui.SameLine(); Preset("Bottom", 0.5f, 0); ImGui.SameLine(); Preset("Bottom left", 0, 0); ImGui.SameLine(); Preset("Top left", 0, 1);
		ImGui.TextDisabled("Nine-slice border");
		apply = false;
		IntField("Left", ref mSpriteBorder[0]); ImGui.SameLine(160); IntField("Right", ref mSpriteBorder[2]);
		IntField("Bottom", ref mSpriteBorder[1]); ImGui.SameLine(160); IntField("Top", ref mSpriteBorder[3]);
		if (apply) SpriteLog(s.SetBorder(id, .(mSpriteBorder[0], mSpriteBorder[1], mSpriteBorder[2], mSpriteBorder[3]), error), error);
		if (ImGui.Button("Remove Region")) SpriteLog(s.Remove(id, error), error);
		ImGui.PopID();
	}

	void DrawSpriteRegionList(SpriteEditorSession s)
	{
		let rows = Math.Clamp(s.sheet.regions.Count, 1, 8);
		ImGui.BeginChild("regionlist", .(0, rows * ImGui.GetFrameHeight() + 8), 1);
		for (let region in s.sheet.regions)
		{
			ImGui.PushID((int32)region.id);
			if (ImGui.Selectable(scope $"#{region.id} {region.name}  {region.rect.width}x{region.rect.height}", region.id == s.selected))
				s.Select(region.id);
			ImGui.PopID();
		}
		ImGui.EndChild();
	}

	void DrawSpriteRemoved(SpriteEditorSession s)
	{
		ImGui.TextWrapped("References to a removed region use its replacement.");
		let error = scope String();
		// a command changes the list, so it runs after the loop
		uint32 restore = 0, remapFrom = 0, remapTo = 0;
		for (let gone in s.sheet.retired)
		{
			ImGui.PushID((int32)gone.id);
			ImGui.Text(scope $"#{gone.id} {gone.name}");
			ImGui.SameLine();
			if (ImGui.SmallButton("Restore")) restore = gone.id;
			ImGui.SetNextItemWidth(-90);
			let chosen = SpriteRegionCombo(s.sheet, "Replace##to", gone.redirect, true);
			if (chosen != gone.redirect) { remapFrom = gone.id; remapTo = chosen; }
			if (gone.redirect == 0)
			{
				let suggestion = s.Suggestion(gone.id);
				if (suggestion != 0 && ImGui.SmallButton(scope $"Use #{suggestion} {s.sheet.Find(suggestion).name}")) { remapFrom = gone.id; remapTo = suggestion; }
			}
			ImGui.PopID();
		}
		if (restore != 0) SpriteLog(s.RestoreRegion(restore, error), error);
		else if (remapFrom != 0) SpriteLog(s.Remap(remapFrom, remapTo, error), error);
	}

	void DrawSpriteClips(SpriteEditorSession s)
	{
		let error = scope String();
		ImGui.PushID("clips");
		defer ImGui.PopID();
		ImGui.SetNextItemWidth(-90);
		ImGui.InputText("##newclip", mSpriteNewClip, 0, "new animation name");
		ImGui.SameLine();
		ImGui.BeginDisabled(s.sheet.regions.IsEmpty);
		if (ImGui.Button("Add"))
		{
			let first = s.selected != 0 ? s.selected : s.sheet.regions[0].id;
			if (s.AddClip(mSpriteNewClip, first, error))
			{
				mSpriteClip.Set(mSpriteNewClip);
				mSpriteNewClip.Clear();
				mSpriteClipTime = 0;
			}
			else Log.Error(error);
		}
		ImGui.EndDisabled();
		for (let each in s.sheet.clips)
			if (ImGui.Selectable(scope $"{each.name}  {each.frames.Count} frame(s){each.loop ? ", loops" : ""}", each.name == mSpriteClip))
			{
				mSpriteClip.Set(each.name);
				mSpriteClipTime = 0;
			}
		var clip = s.sheet.FindClip(mSpriteClip);
		if (clip == null || mSpriteDurations.Count != clip.frames.Count) return;
		ImGui.Separator();
		let name = scope String(clip.name);
		ImGui.SetNextItemWidth(-70);
		ImGui.InputText("Name##clip", mSpriteClipName);
		if (ImGui.IsItemDeactivatedAfterEdit() && mSpriteClipName != name)
		{
			if (s.RenameClip(name, mSpriteClipName, error)) mSpriteClip.Set(mSpriteClipName);
			else Log.Error(error);
			return;
		}
		var loop = clip.loop;
		if (ImGui.Checkbox("Loop", ref loop)) { SpriteLog(s.SetClipLoop(name, loop, error), error); return; }
		ImGui.SameLine();
		ImGui.Checkbox("Play", ref mSpritePlaying);
		ImGui.SameLine();
		if (ImGui.SmallButton("Restart")) mSpriteClipTime = 0;
		ImGui.SameLine();
		if (ImGui.SmallButton("Delete animation")) { SpriteLog(s.RemoveClip(name, error), error); return; }

		if (mSpritePlaying) mSpriteClipTime += Time.UnscaledDeltaTime;
		let shown = SpriteEditorSession.FrameAt(clip, mSpriteClipTime);
		if (shown >= 0) DrawSpriteFrame(s, clip.frames[shown].region, 96);

		for (int i < clip.frames.Count)
		{
			let frame = clip.frames[i];
			ImGui.PushID((int32)i);
			defer ImGui.PopID();
			ImGui.TextDisabled(scope $"{(i == shown ? ">" : " ")}{i + 1}");
			ImGui.SameLine(28);
			ImGui.SetNextItemWidth(120);
			let chosen = SpriteRegionCombo(s.sheet, "##frame", frame.region, false);
			// any change redraws from the new list next frame
			if (chosen != frame.region) { SpriteLog(s.SetFrame(name, i, chosen, frame.duration, error), error); return; }
			ImGui.SameLine();
			ImGui.SetNextItemWidth(56);
			ImGui.DragFloat("##seconds", ref mSpriteDurations[i], 0.005f, 0.001f, 60, "%.3fs");
			if (ImGui.IsItemDeactivatedAfterEdit()) { SpriteLog(s.SetFrame(name, i, frame.region, mSpriteDurations[i], error), error); return; }
			ImGui.SameLine();
			if (ImGui.SmallButton("^") && i > 0) { SpriteLog(s.MoveFrame(name, i, i - 1, error), error); return; }
			ImGui.SameLine();
			if (ImGui.SmallButton("v") && i + 1 < clip.frames.Count) { SpriteLog(s.MoveFrame(name, i, i + 1, error), error); return; }
			ImGui.SameLine();
			if (ImGui.SmallButton("x")) { SpriteLog(s.RemoveFrame(name, i, error), error); return; }
		}
		ImGui.BeginDisabled(s.selected == 0);
		if (ImGui.Button("Add Picked Region as Frame"))
			SpriteLog(s.AddFrame(name, s.selected, clip.frames.IsEmpty ? SpriteEditorSession.DefaultFrameSeconds : clip.frames.Back.duration, error), error);
		ImGui.EndDisabled();
	}

	/// One region drawn into a square of `side`.
	void DrawSpriteFrame(SpriteEditorSession s, uint32 id, float side)
	{
		let region = s.sheet.Find(id);
		if (region == null || !mSpriteTexture.Valid || !region.rect.Inside(s.pictureWidth, s.pictureHeight))
		{
			ImGui.TextDisabled("(no picture for this frame)");
			return;
		}
		let r = region.rect;
		let scale = side / Math.Max(r.width, r.height);
		let at = ImGui.GetCursorScreenPos();
		ImGui.Dummy(.(side, side));
		let min = ImGui.Vec2(at.x + (side - r.width * scale) * 0.5f, at.y + (side - r.height * scale) * 0.5f);
		let max = ImGui.Vec2(min.x + r.width * scale, min.y + r.height * scale);
		ImGui.DrawRectFilled(at, .(at.x + side, at.y + side), .(0.11f, 0.11f, 0.12f, 1));
		float w = s.pictureWidth, h = s.pictureHeight;
		ImGui.DrawImage(mSpriteTexture.idx, min, max, .(r.x / w, (h - r.y - r.height) / h), .((r.x + r.width) / w, (h - r.y) / h), false);
	}

	void DrawSpriteAtlasPanel(SpriteEditorSession s)
	{
		let error = scope String();
		ImGui.PushID("atlas");
		defer ImGui.PopID();
		if (!s.HasAtlas)
		{
			ImGui.BeginDisabled(!s.IsOpen);
			if (ImGui.Button("Atlas for This Sheet")) NewSpriteAtlas(s);
			ImGui.EndDisabled();
			ImGui.SameLine();
			if (ImGui.Button("Open Atlas...")) OpenSpritePath(.OpenAtlas);
			return;
		}
		ImGui.TextDisabled(scope $"{Path.GetFileName(s.atlasPath, .. scope .())}{s.IsAtlasDirty ? "*" : ""}");
		let e = mSpriteAtlasEdit;
		bool apply = false;
		ImGui.SetNextItemWidth(100);
		if (ImGui.BeginCombo("Page size", scope $"{e.maxSize}"))
		{
			for (var side = SpriteAtlasSettings.MinPageSize; side <= SpriteAtlasSettings.MaxPageSize; side *= 2)
				if (ImGui.Selectable(scope $"{side}", e.maxSize == side)) { e.maxSize = side; apply = true; }
			ImGui.EndCombo();
		}
		void Number(char8* label, ref int32 value, int32 max)
		{
			ImGui.SetNextItemWidth(100);
			ImGui.DragInt(label, ref value, 0.1f, 0, max);
			if (ImGui.IsItemDeactivatedAfterEdit()) apply = true;
		}
		Number("Padding", ref e.padding, SpriteAtlasSettings.MaxPadding);
		Number("Extrude", ref e.extrude, SpriteAtlasSettings.MaxExtrude);
		Number("Mip levels", ref e.mipLevels, SpriteAtlasSettings.MaxMipLevels);
		var rotate = e.rotation == .Allow;
		if (ImGui.Checkbox("Allow rotation", ref rotate)) { e.rotation = rotate ? .Allow : .Never; apply = true; }
		if (ImGui.Checkbox("Trim clear borders", ref e.trim)) apply = true;
		if (e.trim) Number("Alpha above##trim", ref e.alphaThreshold, 254);
		if (apply) SpriteLog(s.SetAtlasSettings(e, error), error);

		ImGui.TextDisabled("Sheets");
		String remove = null;
		for (let listed in s.atlas.sheets)
		{
			ImGui.PushID(listed.CStr());
			if (ImGui.SmallButton("x")) remove = listed;
			ImGui.SameLine();
			ImGui.Text(listed);
			ImGui.PopID();
		}
		if (remove != null) SpriteLog(s.RemoveSheetFromAtlas(remove, error), error);
		if (s.IsOpen && !s.InAtlas && ImGui.Button("Add This Sheet")) SpriteLog(s.AddSheetToAtlas(error), error);
		if (ImGui.Button("Save and Pack"))
		{
			if (s.Pack(error))
			{
				mSpriteViewAtlas = true;
				for (let message in s.atlasReport.messages) Log.Info(message);
			}
			else Log.Error(error);
		}
		ImGui.SameLine();
		if (ImGui.Button("Save##atlas")) SpriteLog(s.SaveAtlas(error), error);
		ImGui.SameLine();
		if (ImGui.Button(s.IsAtlasDirty ? "Discard" : "Close")) { s.CloseAtlas(); mSpriteViewAtlas = false; return; }
		if (s.cooked != null)
			ImGui.TextDisabled(scope $"Packed: {s.cooked.entries.Count} regions, {s.cooked.pages.Count} page(s)");
		for (let message in s.atlasReport.messages) ImGui.TextWrapped(message);
	}

	void DrawSpriteStatus(SpriteEditorSession s)
	{
		let text = scope String();
		if (s.IsOpen)
			text.AppendF("{}x{}  {}%  {} regions  undo {}/{}", s.sheet.width, s.sheet.height, (int)Math.Round(s.zoom * 100), s.sheet.regions.Count,
				s.UndoCount, s.UndoCount + s.RedoCount);
		if (mSpriteCursorOn) text.AppendF("  ({}, {})", (int)Math.Floor(mSpriteCursor.x), s.sheet.height - 1 - (int)Math.Floor(mSpriteCursor.y));
		if (!s.status.IsEmpty) text.AppendF("   {}", s.status);
		ImGui.TextDisabled(text);
	}

	void DrawSpriteShortcuts(SpriteEditorSession s)
	{
		if (!mSpriteFocused || ImGui.IsAnyItemActive() && !s.Dragging) return;
		let error = scope String();
		if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
		{
			if (ImGui.IsKeyPressed(ImGui.Key.S) && s.IsOpen) SpriteLog(s.Save(error), error);
			if (ImGui.IsKeyPressed(ImGui.Key.Zero)) mSpriteFitFrames = 1;
			return;
		}
		if (ImGui.IsKeyPressed(ImGui.Key.Escape)) s.CancelDrag();
		if (ImGui.IsKeyPressed(ImGui.Key.Delete) && s.selected != 0) SpriteLog(s.Remove(s.selected, error), error);
		for (int i < sSpriteTools.Count)
			if (ImGui.IsKeyPressed(i == 0 ? ImGui.Key.V : i == 1 ? ImGui.Key.N : i == 2 ? ImGui.Key.P : ImGui.Key.B))
			{
				s.CancelDrag();
				s.tool = sSpriteTools[i];
			}
	}

	void DrawSpriteDialogs(SpriteEditorSession s)
	{
		if (mSpriteOpenPath) { ImGui.OpenPopup("Sprite File"); mSpriteOpenPath = false; }
		if (mSpriteOpenUnsaved) { ImGui.OpenPopup("Unsaved Sprite Sheet"); mSpriteOpenUnsaved = false; }
		let error = scope String();

		if (ImGui.BeginPopupModal("Sprite File", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			char8* prompt;
			switch (mSpritePathAction)
			{
			case .ImportPicture: prompt = "Picture to cut into sprites (PNG, JPG, TGA, BMP):";
			case .OpenAtlas: prompt = "Atlas to open or create (.tatlas):";
			default: prompt = "Sprite sheet to open (.tsprites):";
			}
			ImGui.Text(StringView(prompt));
			ImGui.SetNextItemWidth(520);
			let enter = ImGui.InputText("##path", mSpritePathText, ImGui.InputFlags.EnterReturnsTrue);
			if (ImGui.Button("OK") || enter)
			{
				let full = scope String();
				Assets.ResolvePath(mSpritePathText, full);
				let action = mSpritePathAction;
				mSpritePathAction = .None;
				ImGui.CloseCurrentPopup();
				switch (action)
				{
				case .ImportPicture: ImportSpritePicture(full);
				case .OpenSheet: OpenSpriteSheet(full);
				case .OpenAtlas: OpenSpriteAtlas(full);
				default:
				}
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel")) { mSpritePathAction = .None; ImGui.CloseCurrentPopup(); }
			ImGui.EndPopup();
		}

		if (ImGui.BeginPopupModal("Unsaved Sprite Sheet", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.Text(scope $"{Path.GetFileName(s.path, .. scope .())} has unsaved changes.");
			if (ImGui.Button("Save"))
			{
				if (s.Save(error)) RunSpriteUnsavedAction();
				else Log.Error(error);
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Discard"))
			{
				RunSpriteUnsavedAction();
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel"))
			{
				mSpriteUnsavedAction = .None;
				ImGui.CloseCurrentPopup();
			}
			ImGui.EndPopup();
		}
	}
}
