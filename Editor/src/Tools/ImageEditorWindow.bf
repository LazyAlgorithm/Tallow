using System;
using System.IO;
using System.Collections;
using Bgfx;
using Tallow;

namespace Tallow.Editor;

/// The Image Editor tab (D6d): edits a layered `.timage` document (Engine/src/Image2D). Tool palette, colours and
/// palette on the left; the canvas with zoom/pan, guides and the drag preview in the middle; layers, guides and export
/// settings on the right, and the lit preview beside the canvas. Every command goes through `ImageEditorSession`,
/// which `--image2d-test` drives headless. Opened from the Project panel (double-click a `.timage`, "Edit in Image
/// Editor" / "Import as Image Layer" on a picture, + > Image) or Window > Image Editor. Vector layer tools and panels
/// are in `ImageEditorVector.bf`, normal-map ones in `ImageEditorNormal.bf`.
extension EditorApp
{
	enum ImagePathAction { None, SaveAs, ImportLayer, OpenPicture, OpenDocument, PreviewColor }
	enum ImageUnsavedAction { None, New, OpenDocument, OpenPicture, Close }

	ImageEditorSession mImage ~ delete _;
	bool mShowImage;
	bool mDockImage;
	bool mImageFocus;
	bool mImageFocused;
	int64 mImageFocusAfter = 5;
	bool mImageFitPending;
	int mImageFitFrames; // refits while a newly docked tab settles to its size
	bgfx.TextureHandle mImageTexture = .() { idx = uint16.MaxValue };
	bgfx.TextureHandle mImageChecker = .() { idx = uint16.MaxValue };
	int32 mImageTexWidth, mImageTexHeight;
	int mImageTexRevision = -1;
	List<uint8> mImageFlat = new .() ~ delete _;
	bool mImagePanning;
	ImGui.Vec2 mImageLastMouse;
	ImagePoint mImageCursor;
	bool mImageCursorOn;
	// dialogs
	int32 mImageNewWidth = 256, mImageNewHeight = 256;
	bool mImageNewOpaque;
	int32 mImageResizeWidth, mImageResizeHeight;
	int32 mImageAnchor = 4; // 3x3 grid, 4 = centre
	bool mImageOpenNew, mImageOpenResize, mImageOpenExport, mImageOpenPath, mImageOpenUnsaved;
	ImagePathAction mImagePathAction;
	String mImagePathText = new .() ~ delete _;
	ImageUnsavedAction mImageUnsavedAction;
	String mImagePendingPath = new .() ~ delete _;
	ImageExportSettings mImageExportEdit = new .() ~ delete _;
	String mImageLayerName = new .() ~ delete _;
	uint32 mImageLayerNameId;
	int mImageGuideDrag = -1;
	float mImageGuideValue;
	float mImageAlphaValue = 0.5f;

	ImageEditorSession ImageSession => mImage ?? (mImage = new .());

	void ShowImageEditor()
	{
		mShowImage = true;
		mDockImage = true;
		mImageFocus = true;
	}

	/// Opens a `.timage` (a full path). With unsaved changes in the open one, asks first.
	void OpenImageDocument(StringView path)
	{
		if (AskImageUnsaved(.OpenDocument, path)) return;
		let error = scope String();
		if (!ImageSession.Open(path, error)) Log.Error(error);
		mImageFitPending = true;
		ShowImageEditor();
	}

	/// A picture (PNG/JPG/TGA/BMP) as a new one-layer document saved beside it as `<name>.timage`; the picture is kept.
	void OpenImageFromPicture(StringView path)
	{
		if (AskImageUnsaved(.OpenPicture, path)) return;
		let error = scope String(), warning = scope String();
		if (!ImageSession.OpenRaster(path, error, warning)) Log.Error(error);
		mImageFitPending = true;
		ShowImageEditor();
	}

	void ImportImageLayer(StringView path)
	{
		let error = scope String(), warning = scope String();
		if (!ImageSession.ImportLayer(path, error, warning)) Log.Error(error);
		ShowImageEditor();
	}

	/// A new `.timage` in the Project panel's folder (+ > Image), opened at once.
	void CreateImageAsset(StringView path)
	{
		if (File.Exists(path)) { Log.Error(scope $"{path} already exists."); return; }
		let session = scope ImageEditorSession();
		let error = scope String();
		if (!session.SaveAs(path, error)) { Log.Error(error); return; }
		OpenImageDocument(path);
	}

	/// True when the open document has unsaved changes: the action waits for Save / Discard / Cancel.
	bool AskImageUnsaved(ImageUnsavedAction action, StringView path)
	{
		if (mImage == null || !mImage.document.IsDirty) return false;
		mImageUnsavedAction = action;
		mImagePendingPath.Set(path);
		mImageOpenUnsaved = true;
		ShowImageEditor();
		return true;
	}

	void RunImageUnsavedAction()
	{
		let action = mImageUnsavedAction;
		mImageUnsavedAction = .None;
		mImage.document.History.MarkSaved(); // discarded or saved: the pending action may replace it now
		switch (action)
		{
		case .New: mImage.New(mImageNewWidth, mImageNewHeight, mImageNewOpaque ? mImage.palette.background : .(0, 0, 0, 0)); mImageFitPending = true;
		case .OpenDocument: OpenImageDocument(scope String(mImagePendingPath));
		case .OpenPicture: OpenImageFromPicture(scope String(mImagePendingPath));
		case .Close: mShowImage = false;
		default:
		}
	}

	/// Ctrl+Z / Ctrl+Y while the Image Editor has focus. True when it took the key.
	bool ImageUndo(bool redo)
	{
		if (!mShowImage || !mImageFocused || mImage == null) return false;
		if (redo) mImage.Redo(); else mImage.Undo();
		return true;
	}

	static Color ToColor(uint8[4] c) => .(c[0] / 255.0f, c[1] / 255.0f, c[2] / 255.0f, c[3] / 255.0f);
	static uint8[4] ToBytes(Color c) => .((uint8)Math.Round(Math.Clamp(c.r, 0, 1) * 255), (uint8)Math.Round(Math.Clamp(c.g, 0, 1) * 255),
		(uint8)Math.Round(Math.Clamp(c.b, 0, 1) * 255), (uint8)Math.Round(Math.Clamp(c.a, 0, 1) * 255));

	void DrawImageEditor()
	{
		if (!mShowImage)
		{
			mImageFocused = false;
			return;
		}
		if (mDockImage && mAssetCenterDock != 0)
		{
			ImGui.SetNextWindowDockID(mAssetCenterDock);
			mDockImage = false;
		}
		if (mImageFocus && Time.FrameCount > mImageFocusAfter)
		{
			ImGui.SetNextWindowFocus();
			mImageFocus = false;
		}
		let s = ImageSession;
		// a style preview is recorded once its widget is released, even if the widget has gone away
		if (!ImGui.IsAnyItemActive()) s.CommitVectorStyle();
		bool open = true;
		let title = scope String();
		s.DisplayName(title);
		title.Append(" - Image Editor###Image Editor");
		let visible = ImGui.Begin(title, &open, ImGui.WindowFlags.MenuBar);
		mImageFocused = visible && ImGui.IsWindowFocused(ImGui.HoveredFlags.ChildWindows);
		if (visible)
		{
			DrawImageMenu(s);
			let height = ImGui.GetContentRegionAvail().y - ImGui.GetFrameHeight() - 4;
			ImGui.BeginChild("imagetools", .(190, height), 1);
			DrawImageTools(s);
			ImGui.EndChild();
			ImGui.SameLine();
			let panelWidth = 260.0f;
			if (mImagePreviewShown != s.PreviewMode)
			{
				mImagePreviewShown = s.PreviewMode;
				mImagePreviewOpenPanels = s.PreviewMode != .Off;
				mImageFitPending = true;
			}
			var viewWidth = Math.Max(ImGui.GetContentRegionAvail().x - panelWidth - 8, 120);
			if (s.PreviewMode == .SideBySide) viewWidth = (viewWidth - 8) * 0.5f;
			if (s.PreviewMode != .Lit)
			{
				ImGui.BeginChild("imagecanvas", .(viewWidth, height), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse);
				DrawImageCanvas(s);
				ImGui.EndChild();
				ImGui.SameLine();
			}
			else mImageCursorOn = false;
			if (s.PreviewMode != .Off)
			{
				ImGui.BeginChild("imagepreview", .(viewWidth, height), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse);
				DrawImagePreview(s);
				ImGui.EndChild();
				ImGui.SameLine();
			}
			ImGui.BeginChild("imagelayers", .(0, height), 1);
			DrawImageLayers(s);
			ImGui.EndChild();
			DrawImageStatus(s);
			DrawImageShortcuts(s);
		}
		DrawImageDialogs(s);
		ImGui.End();
		if (!open && !AskImageUnsaved(.Close, ""))
			mShowImage = false;
	}

	void DrawImageMenu(ImageEditorSession s)
	{
		if (!ImGui.BeginMenuBar()) return;
		let error = scope String();
		if (ImGui.BeginMenu("File"))
		{
			if (ImGui.MenuItem("New...")) mImageOpenNew = true;
			if (ImGui.MenuItem("Open...")) OpenImagePath(.OpenDocument, "");
			if (ImGui.MenuItem("Open Picture as Image...")) OpenImagePath(.OpenPicture, "");
			if (ImGui.MenuItem("Save", "Ctrl+S"))
			{
				if (s.IsUntitled) OpenImagePath(.SaveAs, "");
				else if (!s.Save(error)) Log.Error(error);
			}
			if (ImGui.MenuItem("Save As...")) OpenImagePath(.SaveAs, s.path);
			ImGui.Separator();
			if (ImGui.MenuItem("Import Picture as Layer...")) OpenImagePath(.ImportLayer, "");
			if (ImGui.MenuItem("Export", "Ctrl+E", false, !s.IsUntitled))
			{
				let written = scope String(), warning = scope String();
				if (!s.Export(error, written, warning)) Log.Error(error);
				else if (!warning.IsEmpty) Log.Warning(warning);
			}
			if (ImGui.MenuItem("Export Settings...")) OpenImageExport(s);
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Edit"))
		{
			if (ImGui.MenuItem("Undo", "Ctrl+Z", false, s.document.History.CanUndo)) s.Undo();
			if (ImGui.MenuItem("Redo", "Ctrl+Y", false, s.document.History.CanRedo)) s.Redo();
			ImGui.Separator();
			if (ImGui.MenuItem("Select All", "Ctrl+A")) { if (s.tool.IsVector) s.SelectAllNodes(); else s.SelectAll(); }
			if (ImGui.MenuItem("Deselect", "Ctrl+D")) s.Deselect();
			if (ImGui.MenuItem("Invert Selection", "Ctrl+I")) s.InvertSelection();
			if (ImGui.MenuItem("Fill Selection with Foreground")) s.FillSelection();
			if (ImGui.MenuItem("Fill Selection with Background")) s.FillSelection(true);
			ImGui.Separator();
			if (ImGui.MenuItem("Flip Horizontal")) s.FlipActive(true);
			if (ImGui.MenuItem("Flip Vertical")) s.FlipActive(false);
			if (ImGui.MenuItem("Rotate 90 Clockwise")) s.RotateActive(true);
			if (ImGui.MenuItem("Rotate 90 Counter-clockwise")) s.RotateActive(false);
			if (ImGui.MenuItem("Scale 200%")) s.ScaleActive(2, 2);
			if (ImGui.MenuItem("Scale 50%")) s.ScaleActive(0.5f, 0.5f);
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Image"))
		{
			if (ImGui.MenuItem("Canvas Size..."))
			{
				mImageResizeWidth = s.document.width; mImageResizeHeight = s.document.height;
				mImageOpenResize = true;
			}
			if (ImGui.MenuItem("Crop to Selection", null, false, s.document.selection != null)) s.CropToSelection();
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("View"))
		{
			if (ImGui.MenuItem("Zoom In", "+")) s.ZoomStep(true, 800, 600);
			if (ImGui.MenuItem("Zoom Out", "-")) s.ZoomStep(false, 800, 600);
			if (ImGui.MenuItem("Actual Size", "Ctrl+1")) s.ActualSize();
			if (ImGui.MenuItem("Fit", "Ctrl+0")) mImageFitPending = true;
			ImGui.Separator();
			if (ImGui.MenuItem("Show Guides", null, s.showGuides)) s.showGuides = !s.showGuides;
			if (ImGui.MenuItem("Snap to Guides", null, s.snapToGuides)) s.snapToGuides = !s.snapToGuides;
			if (ImGui.MenuItem("Snap to Grid (vector)", null, s.snapToGrid)) s.snapToGrid = !s.snapToGrid;
			if (ImGui.MenuItem("Snap to Anchors (vector)", null, s.snapToPoints)) s.snapToPoints = !s.snapToPoints;
			if (ImGui.MenuItem("Add Vertical Guide")) s.AddGuide(true, s.document.width * 0.5f);
			if (ImGui.MenuItem("Add Horizontal Guide")) s.AddGuide(false, s.document.height * 0.5f);
			ImGui.Separator();
			if (ImGui.MenuItem("No Lit Preview", null, s.PreviewMode == .Off)) s.SetPreviewMode(.Off);
			if (ImGui.MenuItem("Side-by-side Lit Preview", null, s.PreviewMode == .SideBySide)) s.SetPreviewMode(.SideBySide);
			if (ImGui.MenuItem("Lit Preview Only", null, s.PreviewMode == .Lit)) s.SetPreviewMode(.Lit);
			ImGui.EndMenu();
		}
		ImGui.EndMenuBar();
	}

	void OpenImagePath(ImagePathAction action, StringView initial)
	{
		mImagePathAction = action;
		mImagePathText.Set(initial);
		if (mImagePathText.IsEmpty && Project.Current != null)
		{
			mImagePathText.Set(Assets.ProjectPath);
			mImagePathText.Append('/');
			// a picture or document picked in the Project panel is the natural starting point
			if (!mSelectedAsset.IsEmpty && action != .SaveAs)
				mImagePathText.Set(mSelectedAsset);
		}
		mImageOpenPath = true;
	}

	void OpenImageExport(ImageEditorSession s)
	{
		mImageExportEdit.CopyFrom(s.document.exportSettings);
		mImageOpenExport = true;
	}

	static readonly ImageEditorTool[?] sImageTools = .(.SelectRect, .SelectEllipse, .Move, .Brush, .Eraser, .Fill, .Line, .Rectangle, .Ellipse, .Picker);
	static readonly char8*[?] sImageToolKeys = .("M", "", "V", "B", "E", "G", "L", "U", "", "I");

	void DrawImageTools(ImageEditorSession s)
	{
		ImGui.SeparatorText("Tools");
		for (int i < sImageTools.Count)
		{
			let tool = sImageTools[i];
			let label = scope String(tool.Name);
			if (*sImageToolKeys[i] != 0) label.AppendF(" ({})", StringView(sImageToolKeys[i]));
			if (ImGui.Selectable(label, s.tool == tool)) s.SelectTool(tool);
		}
		DrawImageVectorToolList(s);
		DrawImageNormalToolList(s);
		ImGui.SeparatorText("Options");
		ImGui.PushID("opts");
		switch (s.tool)
		{
		case .Brush, .Eraser:
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##radius", ref s.brush.radius, 0.5f, 128, "radius %.1f");
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##hard", ref s.brush.hardness, 0, 1, "hardness %.2f");
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##opacity", ref s.brush.opacity, 0.01f, 1, "opacity %.2f");
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##spacing", ref s.brush.spacing, 0.05f, 2, "spacing %.2f");
			if (s.tool == .Brush) ImGui.Checkbox("Lock alpha", ref s.brush.preserveAlpha);
		case .Line, .Rectangle, .Ellipse:
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##width", ref s.lineWidth, 0.5f, 64, "width %.1f");
			if (s.tool != .Line) ImGui.Checkbox("Filled", ref s.shapeFilled);
		case .Fill:
			ImGui.SetNextItemWidth(-1); ImGui.DragInt("##tol", ref s.fillTolerance, 1, 0, 255);
			ImGui.Checkbox("Contiguous", ref s.fillContiguous);
		case .SelectRect, .SelectEllipse:
			for (let mode in Enum.GetValues<ImageSelectionMode>())
				if (ImGui.RadioButton(mode.ToString(.. scope .()), s.selectionMode == mode)) s.selectionMode = mode;
		case .Picker:
			ImGui.Checkbox("Sample all layers", ref s.pickMerged);
		case .Move:
			ImGui.TextWrapped("Drags the selection; with nothing selected it moves the whole layer.");
		default:
			if (s.tool.IsVector) DrawImageVectorOptions(s);
			else if (s.tool.IsNormal) DrawImageNormalOptions(s);
		}
		ImGui.PopID();

		ImGui.SeparatorText("Colour");
		var fg = ToColor(s.palette.foreground), bg = ToColor(s.palette.background);
		if (ImGui.ColorEdit4("Foreground", ref fg, ImGui.ColorFlags.AlphaBar | ImGui.ColorFlags.NoInputs)) s.palette.foreground = ToBytes(fg);
		if (ImGui.ColorEdit4("Background", ref bg, ImGui.ColorFlags.AlphaBar | ImGui.ColorFlags.NoInputs)) s.palette.background = ToBytes(bg);
		if (ImGui.SmallButton("Swap (X)")) s.SwapColors();
		ImGui.SameLine();
		if (ImGui.SmallButton("+ Palette")) s.AddForegroundToPalette();
		let cell = 18.0f;
		let perRow = Math.Max(1, (int)((ImGui.GetContentRegionAvail().x + 4) / (cell + 4)));
		int removeAt = -1;
		for (int i < s.palette.colors.Count)
		{
			if (i % perRow != 0) ImGui.SameLine(0, 4);
			ImGui.PushID((int32)i);
			let at = ImGui.GetCursorScreenPos();
			if (ImGui.InvisibleButton("sw", .(cell, cell))) s.palette.foreground = s.palette.colors[i];
			if (ImGui.IsItemClicked(1)) s.palette.background = s.palette.colors[i];
			if (ImGui.IsItemHovered()) ImGui.SetTooltip("Click: foreground. Right-click: background. Middle-click: remove.");
			if (ImGui.IsItemHovered() && ImGui.IsMouseClicked(2)) removeAt = i;
			ImGui.DrawRectFilled(at, .(at.x + cell, at.y + cell), ToColor(s.palette.colors[i]), 2);
			ImGui.DrawRect(at, .(at.x + cell, at.y + cell), .(1, 1, 1, 0.3f), 2);
			ImGui.PopID();
		}
		if (removeAt >= 0) s.palette.colors.RemoveAt(removeAt);

		ImGui.SeparatorText("Alpha");
		ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##alpha", ref mImageAlphaValue, 0, 1, "%.2f");
		if (ImGui.SmallButton("Set")) s.AdjustAlpha(.Set, mImageAlphaValue);
		ImGui.SameLine();
		if (ImGui.SmallButton("Multiply")) s.AdjustAlpha(.Multiply, mImageAlphaValue);
	}

	/// The 2x2 transparency checker behind pictures, also used by the Sprite Editor.
	void EnsureImageChecker()
	{
		if (mImageChecker.Valid) return;
		uint8[16] checker = .(200, 200, 200, 255, 150, 150, 150, 255, 150, 150, 150, 255, 200, 200, 200, 255);
		mImageChecker = bgfx.create_texture_2d(2, 2, false, 1, .RGBA8, Gfx.SamplerPoint, bgfx.copy(&checker[0], 16), 0);
	}

	void UploadImageTexture(ImageEditorSession s)
	{
		EnsureImageChecker();
		let w = s.document.width, h = s.document.height;
		if (mImageTexture.Valid && (mImageTexWidth != w || mImageTexHeight != h))
		{
			bgfx.destroy_texture(mImageTexture);
			mImageTexture.idx = uint16.MaxValue;
		}
		if (!mImageTexture.Valid)
		{
			mImageTexture = bgfx.create_texture_2d((uint16)w, (uint16)h, false, 1, .RGBA8, Gfx.SamplerPointClamp, null, 0);
			mImageTexWidth = w; mImageTexHeight = h;
			mImageTexRevision = -1;
		}
		if (mImageTexRevision == s.Revision) return;
		mImageTexRevision = s.Revision;
		s.document.Composite(mImageFlat..Clear());
		bgfx.update_texture_2d(mImageTexture, 0, 0, 0, 0, (uint16)w, (uint16)h, bgfx.copy(mImageFlat.Ptr, (uint32)mImageFlat.Count), (uint16)(w * 4));
	}

	void DrawImageCanvas(ImageEditorSession s)
	{
		let origin = ImGui.GetCursorScreenPos();
		var size = ImGui.GetContentRegionAvail();
		size.x = Math.Max(size.x, 32); size.y = Math.Max(size.y, 32);
		if (mImageFitPending) { mImageFitFrames = 30; mImageFitPending = false; }
		if (mImageFitFrames > 0) { s.Fit(size.x, size.y); mImageFitFrames--; }
		UploadImageTexture(s);
		ImGui.InvisibleButton("canvas", size);
		let hovered = ImGui.IsItemHovered();
		let mouse = ImGui.GetMousePos();
		let local = ImGui.Vec2(mouse.x - origin.x, mouse.y - origin.y);
		let point = s.ViewToCanvas(local.x, local.y, size.x, size.y);
		mImageCursor = point;
		mImageCursorOn = hovered;

		// pan: middle drag, or Space + left drag
		let space = ImGui.IsKeyDown(ImGui.Key.Space) && !ImGui.IsAnyItemActive() || (ImGui.IsKeyDown(ImGui.Key.Space) && mImagePanning);
		if (hovered && (ImGui.IsMouseClicked(2) || (space && ImGui.IsMouseClicked(0)))) { mImagePanning = true; mImageLastMouse = mouse; }
		if (mImagePanning)
		{
			s.Pan(mouse.x - mImageLastMouse.x, mouse.y - mImageLastMouse.y);
			mImageLastMouse = mouse;
			if (!ImGui.IsMouseDown(2) && !ImGui.IsMouseDown(0)) mImagePanning = false;
		}
		else if (hovered && ImGui.IsMouseClicked(0))
		{
			s.extendSelection = ImGui.IsKeyDown(ImGui.Key.LeftShift);
			s.editModifier = ImGui.IsKeyDown(ImGui.Key.LeftCtrl);
			s.PointerDown(point);
		}
		if (s.Dragging && !mImagePanning)
		{
			if (ImGui.IsMouseDown(0)) s.PointerMove(point);
			else s.PointerUp(point);
		}
		if (hovered && Input.MouseWheel != 0)
			s.ZoomAt(Input.MouseWheel > 0 ? 1.25f : 0.8f, local.x, local.y, size.x, size.y);

		// picture
		ImGui.PushClipRect(origin, .(origin.x + size.x, origin.y + size.y));
		ImGui.DrawRectFilled(origin, .(origin.x + size.x, origin.y + size.y), .(0.11f, 0.11f, 0.12f, 1));
		let a = s.CanvasToView(0, 0, size.x, size.y), b = s.CanvasToView(s.document.width, s.document.height, size.x, size.y);
		let tl = ImGui.Vec2(origin.x + a.x, origin.y + a.y), br = ImGui.Vec2(origin.x + b.x, origin.y + b.y);
		ImGui.DrawImage(mImageChecker.idx, tl, br, .(0, 0), .((br.x - tl.x) / 16, (br.y - tl.y) / 16), true);
		ImGui.DrawImage(mImageTexture.idx, tl, br, .White, false);
		ImGui.DrawRect(.(tl.x - 1, tl.y - 1), .(br.x + 1, br.y + 1), .(0, 0, 0, 0.8f));
		// pixel grid when zoomed in far
		if (s.zoom >= 12)
		{
			let grid = Color(0, 0, 0, 0.18f);
			let x0 = Math.Max(0, (int32)s.ViewToCanvas(0, 0, size.x, size.y).x), x1 = Math.Min(s.document.width, (int32)s.ViewToCanvas(size.x, 0, size.x, size.y).x + 1);
			let y0 = Math.Max(0, (int32)s.ViewToCanvas(0, 0, size.x, size.y).y), y1 = Math.Min(s.document.height, (int32)s.ViewToCanvas(0, size.y, size.x, size.y).y + 1);
			for (int32 x = x0; x <= x1; x++) { let vx = origin.x + s.CanvasToView(x, 0, size.x, size.y).x; ImGui.DrawLine(.(vx, tl.y), .(vx, br.y), grid); }
			for (int32 y = y0; y <= y1; y++) { let vy = origin.y + s.CanvasToView(0, y, size.x, size.y).y; ImGui.DrawLine(.(tl.x, vy), .(br.x, vy), grid); }
		}
		// guides
		if (s.showGuides)
			for (let guide in s.document.guides)
			{
				let at = s.CanvasToView(guide.position, guide.position, size.x, size.y);
				if (guide.vertical) ImGui.DrawLine(.(origin.x + at.x, origin.y), .(origin.x + at.x, origin.y + size.y), .(0.2f, 0.85f, 1, 0.9f));
				else ImGui.DrawLine(.(origin.x, origin.y + at.y), .(origin.x + size.x, origin.y + at.y), .(0.2f, 0.85f, 1, 0.9f));
			}
		// selection bounds
		if (s.document.selection != null)
		{
			let r = s.document.SelectionBounds();
			if (!r.IsEmpty) DrawImageRect(s, origin, size, r, .(1, 1, 1, 0.95f), true);
		}
		DrawImageDragPreview(s, origin, size);
		DrawImageVectorOverlay(s, origin, size, hovered, mouse);
		// brush cursor
		if (hovered && s.tool.IsStroke)
			ImGui.DrawCircle(mouse, s.brush.radius * s.zoom, .(1, 1, 1, 0.7f));
		ImGui.PopClipRect();
	}

	void DrawImageRect(ImageEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size, ImageRect r, Color color, bool shadow)
	{
		let a = s.CanvasToView(r.x, r.y, size.x, size.y), b = s.CanvasToView(r.x + r.width, r.y + r.height, size.x, size.y);
		if (shadow) ImGui.DrawRect(.(origin.x + a.x + 1, origin.y + a.y + 1), .(origin.x + b.x + 1, origin.y + b.y + 1), .(0, 0, 0, 0.8f));
		ImGui.DrawRect(.(origin.x + a.x, origin.y + a.y), .(origin.x + b.x, origin.y + b.y), color);
	}

	void DrawImageEllipse(ImGui.Vec2 a, ImGui.Vec2 b, Color color, bool filled, float thickness)
	{
		let cx = (a.x + b.x) * 0.5f, cy = (a.y + b.y) * 0.5f, rx = Math.Abs(b.x - a.x) * 0.5f, ry = Math.Abs(b.y - a.y) * 0.5f;
		const int Segments = 48;
		ImGui.Vec2 previous = .(cx + rx, cy);
		for (int i = 1; i <= Segments; i++)
		{
			let t = i * Math.PI_f * 2 / Segments;
			let next = ImGui.Vec2(cx + Math.Cos(t) * rx, cy + Math.Sin(t) * ry);
			if (filled) ImGui.DrawTriangleFilled(.(cx, cy), previous, next, color);
			else ImGui.DrawLine(previous, next, color, thickness);
			previous = next;
		}
	}

	void DrawImageDragPreview(ImageEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		if (!s.Dragging) return;
		let color = ToColor(s.palette.foreground);
		let a = s.CanvasToView(s.dragStart.x, s.dragStart.y, size.x, size.y), b = s.CanvasToView(s.dragEnd.x, s.dragEnd.y, size.x, size.y);
		let va = ImGui.Vec2(origin.x + a.x, origin.y + a.y), vb = ImGui.Vec2(origin.x + b.x, origin.y + b.y);
		switch (s.tool)
		{
		case .SelectRect:
			DrawImageRect(s, origin, size, s.DragRect(), .(1, 1, 1, 0.95f), true);
		case .SelectEllipse:
			let r = s.DragRect();
			let ra = s.CanvasToView(r.x, r.y, size.x, size.y), rb = s.CanvasToView(r.x + r.width, r.y + r.height, size.x, size.y);
			DrawImageEllipse(.(origin.x + ra.x, origin.y + ra.y), .(origin.x + rb.x, origin.y + rb.y), .(1, 1, 1, 0.95f), false, 1);
		case .Line:
			ImGui.DrawLine(va, vb, color, Math.Max(1, s.lineWidth * s.zoom));
		case .Rectangle, .Ellipse:
			let r = s.DragRect();
			let ra = s.CanvasToView(r.x, r.y, size.x, size.y), rb = s.CanvasToView(r.x + r.width, r.y + r.height, size.x, size.y);
			let pa = ImGui.Vec2(origin.x + ra.x, origin.y + ra.y), pb = ImGui.Vec2(origin.x + rb.x, origin.y + rb.y);
			let thickness = Math.Max(1, s.lineWidth * s.zoom);
			if (s.tool == .Ellipse) DrawImageEllipse(pa, pb, color, s.shapeFilled, thickness);
			else if (s.shapeFilled) ImGui.DrawRectFilled(pa, pb, color);
			else ImGui.DrawRect(pa, pb, color, 0, thickness);
		case .Brush, .Eraser, .NormalBrush, .NormalEmboss, .NormalBlur:
			var strokeColor = s.tool == .Brush ? Color(color.r, color.g, color.b, color.a * s.brush.opacity) : Color(1, 1, 1, 0.5f);
			if (s.tool == .NormalBrush)
			{
				// the colour the stroke stores
				uint8[4] stored = ?;
				NormalMap.Encode(s.NormalDirection, s.ToolConvention, &stored[0]);
				stored[3] = (uint8)(Math.Clamp(s.brush.opacity, 0, 1) * 255);
				strokeColor = ToColor(stored);
			}
			let thickness = Math.Max(1, s.brush.radius * 2 * s.zoom);
			for (int i = 1; i < s.strokePoints.Count; i++)
			{
				let p = s.CanvasToView(s.strokePoints[i - 1].x, s.strokePoints[i - 1].y, size.x, size.y), q = s.CanvasToView(s.strokePoints[i].x, s.strokePoints[i].y, size.x, size.y);
				ImGui.DrawLine(.(origin.x + p.x, origin.y + p.y), .(origin.x + q.x, origin.y + q.y), strokeColor, thickness);
			}
			if (s.strokePoints.Count == 1) ImGui.DrawCircleFilled(va, thickness * 0.5f, strokeColor);
		case .Move:
			let layer = s.ActiveLayer;
			var r = s.document.selection != null ? s.document.SelectionBounds() : (layer?.Bounds ?? s.document.CanvasRect);
			r.x += (int32)Math.Round(s.dragEnd.x - s.dragStart.x); r.y += (int32)Math.Round(s.dragEnd.y - s.dragStart.y);
			DrawImageRect(s, origin, size, r, .(1, 0.8f, 0.2f, 0.95f), true);
		default:
		}
	}

	void DrawImageLayers(ImageEditorSession s)
	{
		ImGui.SeparatorText("Layers");
		if (ImGui.SmallButton("+")) { s.AddLayer(); s.MatchToolToLayer(); }
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("New raster layer above the selected one");
		ImGui.SameLine();
		if (ImGui.SmallButton("+ Vector")) { s.AddVectorLayer(); s.MatchToolToLayer(); }
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("New vector layer above the selected one");
		ImGui.SameLine();
		if (ImGui.SmallButton("-")) s.RemoveActiveLayer();
		ImGui.SameLine();
		if (ImGui.SmallButton("Up")) s.MoveLayer(s.activeLayerId, 1);
		ImGui.SameLine();
		if (ImGui.SmallButton("Down")) s.MoveLayer(s.activeLayerId, -1);
		// top of the stack first
		for (int i = s.document.layers.Count - 1; i >= 0; i--)
		{
			let layer = s.document.layers[i];
			ImGui.PushID((int32)layer.id);
			var visible = layer.visible;
			if (ImGui.Checkbox("##vis", ref visible)) s.SetVisible(layer.id, visible);
			ImGui.SameLine();
			let label = scope String(layer.name);
			if (layer.kind == .Vector) label.Append("  (vector)");
			if (layer.opacity < 1) label.AppendF("  {}%", (int)Math.Round(layer.opacity * 100));
			if (ImGui.Selectable(label, layer.id == s.activeLayerId))
			{
				s.CancelDrag();
				s.activeLayerId = layer.id;
				s.MatchToolToLayer();
			}
			ImGui.PopID();
		}
		let layer = s.ActiveLayer;
		if (layer != null)
		{
			ImGui.Separator();
			if (mImageLayerNameId != layer.id || !ImGui.IsAnyItemActive()) { mImageLayerName.Set(layer.name); mImageLayerNameId = layer.id; }
			ImGui.SetNextItemWidth(-1);
			ImGui.InputText("##name", mImageLayerName);
			if (ImGui.IsItemDeactivatedAfterEdit()) s.RenameLayer(layer.id, mImageLayerName);
			var opacity = layer.opacity;
			ImGui.SetNextItemWidth(-1);
			if (ImGui.SliderFloat("##layeropacity", ref opacity, 0, 1, "opacity %.2f")) s.PreviewOpacity(layer.id, opacity);
			if (ImGui.IsItemDeactivated()) s.CommitOpacity();
			ImGui.SetNextItemWidth(-1);
			if (ImGui.BeginCombo("##blend", layer.blend.ToString(.. scope .())))
			{
				for (int b < (int)ImageBlendMode.Count)
					if (ImGui.Selectable(((ImageBlendMode)b).ToString(.. scope .()), (int)layer.blend == b)) s.SetBlend(layer.id, (ImageBlendMode)b);
				ImGui.EndCombo();
			}
			ImGui.TextDisabled(layer.kind == .Vector ? scope String()..AppendF("vector, offset {},{}", layer.x, layer.y)
				: scope String()..AppendF("{}x{} at {},{}", layer.width, layer.height, layer.x, layer.y));
		}

		DrawImageVectorPanel(s);
		DrawImageNormalPanels(s);

		ImGui.SeparatorText("Guides");
		if (ImGui.SmallButton("+ Vertical")) s.AddGuide(true, s.document.width * 0.5f);
		ImGui.SameLine();
		if (ImGui.SmallButton("+ Horizontal")) s.AddGuide(false, s.document.height * 0.5f);
		int removeGuide = -1;
		for (int i < s.document.guides.Count)
		{
			ImGui.PushID((int32)i);
			if (ImGui.SmallButton("x")) removeGuide = i;
			ImGui.SameLine();
			var value = mImageGuideDrag == i ? mImageGuideValue : s.document.guides[i].position;
			ImGui.SetNextItemWidth(-1);
			if (ImGui.DragFloat(s.document.guides[i].vertical ? "##v" : "##h", ref value, 0.5f, -16384, 16384, s.document.guides[i].vertical ? "x %.1f" : "y %.1f"))
			{
				mImageGuideDrag = (int)i; mImageGuideValue = value;
			}
			if (ImGui.IsItemDeactivated() && mImageGuideDrag == i)
			{
				s.MoveGuide(i, mImageGuideValue);
				mImageGuideDrag = -1;
			}
			ImGui.PopID();
		}
		if (removeGuide >= 0) s.RemoveGuide(removeGuide);

		ImGui.SeparatorText("Export");
		let target = scope String();
		if (!s.IsUntitled) s.document.ExportPath(s.path, target);
		ImGui.TextWrapped(s.IsUntitled ? "Save the image to export it." : scope String()..AppendF("{} -> {}", s.document.exportSettings.format.Key, Path.GetFileName(target, .. scope .())));
		ImGui.BeginDisabled(s.IsUntitled);
		if (ImGui.SmallButton("Export"))
		{
			let error = scope String(), warning = scope String();
			if (!s.Export(error, null, warning)) Log.Error(error);
			else if (!warning.IsEmpty) Log.Warning(warning);
		}
		ImGui.EndDisabled();
		ImGui.SameLine();
		if (ImGui.SmallButton("Settings...")) OpenImageExport(s);
	}

	void DrawImageStatus(ImageEditorSession s)
	{
		let text = scope String();
		text.AppendF("{}x{}  {}%  {} layers  undo {}/{}", s.document.width, s.document.height, (int)Math.Round(s.zoom * 100), s.document.layers.Count,
			s.document.History.UndoCount, s.document.History.UndoCount + s.document.History.RedoCount);
		if (mImageCursorOn) text.AppendF("  ({}, {})", (int)Math.Floor(mImageCursor.x), (int)Math.Floor(mImageCursor.y));
		if (!s.status.IsEmpty) text.AppendF("   {}", s.status);
		ImGui.TextDisabled(text);
	}

	void DrawImageShortcuts(ImageEditorSession s)
	{
		if (!mImageFocused || ImGui.IsAnyItemActive() && !s.Dragging) return;
		let ctrl = ImGui.IsKeyDown(ImGui.Key.LeftCtrl);
		let error = scope String();
		if (ctrl)
		{
			if (ImGui.IsKeyPressed(ImGui.Key.S)) { if (s.IsUntitled) OpenImagePath(.SaveAs, ""); else if (!s.Save(error)) Log.Error(error); }
			if (ImGui.IsKeyPressed(ImGui.Key.E) && !s.IsUntitled && !s.Export(error)) Log.Error(error);
			if (ImGui.IsKeyPressed(ImGui.Key.A)) { if (s.tool.IsVector) s.SelectAllNodes(); else s.SelectAll(); }
			if (ImGui.IsKeyPressed(ImGui.Key.D)) s.Deselect();
			if (ImGui.IsKeyPressed(ImGui.Key.I)) s.InvertSelection();
			if (ImGui.IsKeyPressed(ImGui.Key.Zero)) mImageFitPending = true;
			if (ImGui.IsKeyPressed(ImGui.Key.One)) s.ActualSize();
			return;
		}
		if (ImGui.IsKeyPressed(ImGui.Key.M)) s.SelectTool(s.tool == .SelectRect ? .SelectEllipse : .SelectRect);
		if (ImGui.IsKeyPressed(ImGui.Key.V)) s.SelectTool(.Move);
		if (ImGui.IsKeyPressed(ImGui.Key.B)) s.SelectTool(.Brush);
		if (ImGui.IsKeyPressed(ImGui.Key.E)) s.SelectTool(.Eraser);
		if (ImGui.IsKeyPressed(ImGui.Key.G)) s.SelectTool(.Fill);
		if (ImGui.IsKeyPressed(ImGui.Key.L)) s.SelectTool(.Line);
		if (ImGui.IsKeyPressed(ImGui.Key.U)) s.SelectTool(s.tool == .Rectangle ? .Ellipse : .Rectangle);
		if (ImGui.IsKeyPressed(ImGui.Key.I)) s.SelectTool(.Picker);
		if (ImGui.IsKeyPressed(ImGui.Key.X)) s.SwapColors();
		for (int i < sImageNormalTools.Count)
			if (ImGui.IsKeyPressed(i == 0 ? ImGui.Key.J : i == 1 ? ImGui.Key.K : ImGui.Key.H)) s.SelectTool(sImageNormalTools[i]);
		if (ImGui.IsKeyPressed(ImGui.Key.LeftBracket, true)) s.brush.radius = Math.Max(0.5f, s.brush.radius / 1.25f);
		if (ImGui.IsKeyPressed(ImGui.Key.RightBracket, true)) s.brush.radius = Math.Min(128, s.brush.radius * 1.25f);
		if (ImGui.IsKeyPressed(ImGui.Key.Equal) || ImGui.IsKeyPressed(ImGui.Key.KeypadAdd)) s.ZoomStep(true, 800, 600);
		if (ImGui.IsKeyPressed(ImGui.Key.Minus) || ImGui.IsKeyPressed(ImGui.Key.KeypadSubtract)) s.ZoomStep(false, 800, 600);
		if (ImGui.IsKeyPressed(ImGui.Key.Escape)) s.CancelDrag();
		DrawImageVectorShortcuts(s);
	}

	void DrawImageDialogs(ImageEditorSession s)
	{
		if (mImageOpenNew) { ImGui.OpenPopup("New Image"); mImageOpenNew = false; }
		if (mImageOpenResize) { ImGui.OpenPopup("Canvas Size"); mImageOpenResize = false; }
		if (mImageOpenExport) { ImGui.OpenPopup("Export Settings"); mImageOpenExport = false; }
		if (mImageOpenPath) { ImGui.OpenPopup("Image File"); mImageOpenPath = false; }
		if (mImageOpenUnsaved) { ImGui.OpenPopup("Unsaved Image"); mImageOpenUnsaved = false; }
		let error = scope String();

		if (ImGui.BeginPopupModal("New Image", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.InputInt("Width", ref mImageNewWidth);
			ImGui.InputInt("Height", ref mImageNewHeight);
			ImGui.Checkbox("Fill with the background colour", ref mImageNewOpaque);
			if (ImGui.Button("Create"))
			{
				if (!AskImageUnsaved(.New, ""))
				{
					s.New(mImageNewWidth, mImageNewHeight, mImageNewOpaque ? s.palette.background : .(0, 0, 0, 0));
					mImageFitPending = true;
				}
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel")) ImGui.CloseCurrentPopup();
			ImGui.EndPopup();
		}

		if (ImGui.BeginPopupModal("Canvas Size", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.InputInt("Width", ref mImageResizeWidth);
			ImGui.InputInt("Height", ref mImageResizeHeight);
			ImGui.Text("Anchor");
			for (int32 i < 9)
			{
				if (i % 3 != 0) ImGui.SameLine();
				ImGui.PushID(i);
				if (ImGui.RadioButton("##a", mImageAnchor == i)) mImageAnchor = i;
				ImGui.PopID();
			}
			ImGui.TextDisabled("Content outside the canvas is kept, so undo or a larger canvas brings it back.");
			if (ImGui.Button("Apply"))
			{
				if (!s.ResizeCanvas(mImageResizeWidth, mImageResizeHeight, (mImageAnchor % 3) * 0.5f, (mImageAnchor / 3) * 0.5f))
					s.status.Set(scope $"Canvas sides must be 1..{ImageDocument.MaxSide}.");
				mImageFitPending = true;
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel")) ImGui.CloseCurrentPopup();
			ImGui.EndPopup();
		}

		if (ImGui.BeginPopupModal("Export Settings", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			let e = mImageExportEdit;
			if (ImGui.BeginCombo("Format", e.format.Key.ToScopeCStr!()))
			{
				for (int f < 4)
					if (ImGui.Selectable(((ImageExportFormat)f).Key.ToScopeCStr!(), (int)e.format == f)) e.format = (ImageExportFormat)f;
				ImGui.EndCombo();
			}
			ImGui.InputText("Destination", e.path, 0, "beside the image, same name");
			if (ImGui.DragFloat("Scale", ref e.scale, 0.01f, ImageExportSettings.MinScale, ImageExportSettings.MaxScale, "%.4gx"))
				e.scale = Math.Clamp(e.scale, ImageExportSettings.MinScale, ImageExportSettings.MaxScale);
			if (s.document.ScaledSize(e.scale, let scaledWidth, let scaledHeight, scope .()))
				ImGui.TextDisabled(scope String()..AppendF("{} x {} pixels", scaledWidth, scaledHeight));
			else ImGui.TextDisabled("Too large to export at this scale.");
			if (e.format == .Jpg) ImGui.DragInt("JPEG quality", ref e.jpegQuality, 1, 1, 100);
			ImGui.Checkbox("Write texture import settings (.import)", ref e.writeImport);
			ImGui.BeginDisabled(!e.writeImport);
			var nearest = e.texture.Filter == .Nearest;
			if (ImGui.Checkbox("Nearest filter (pixel art)", ref nearest)) e.texture.Filter = nearest ? .Nearest : .Default;
			if (ImGui.BeginCombo("Wrap", e.texture.Wrap.ToString(.. scope .())))
			{
				for (int w < 3)
					if (ImGui.Selectable(((TextureWrap)w).ToString(.. scope .()), (int)e.texture.Wrap == w)) e.texture.Wrap = (TextureWrap)w;
				ImGui.EndCombo();
			}
			ImGui.Checkbox("Mipmaps", ref e.texture.Mipmaps);
			ImGui.Checkbox("Compress in builds", ref e.texture.Compression);
			ImGui.Checkbox("Full resolution", ref e.texture.FullResolution);
			ImGui.Checkbox("Virtual texture", ref e.texture.Virtual);
			ImGui.EndDisabled();
			if (!s.IsUntitled)
			{
				let saved = scope ImageExportSettings();
				saved.CopyFrom(s.document.exportSettings);
				s.document.exportSettings.CopyFrom(e);
				let target = s.document.ExportPath(s.path, .. scope .());
				s.document.exportSettings.CopyFrom(saved);
				ImGui.TextDisabled(scope String()..AppendF("Writes {}", target));
			}
			if (ImGui.Button("Apply"))
			{
				s.SetExportSettings(e);
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			ImGui.BeginDisabled(s.IsUntitled);
			if (ImGui.Button("Apply and Export"))
			{
				s.SetExportSettings(e);
				let warning = scope String();
				if (!s.Export(error, null, warning)) Log.Error(error);
				else if (!warning.IsEmpty) Log.Warning(warning);
				ImGui.CloseCurrentPopup();
			}
			ImGui.EndDisabled();
			ImGui.SameLine();
			if (ImGui.Button("Cancel")) ImGui.CloseCurrentPopup();
			ImGui.EndPopup();
		}

		if (ImGui.BeginPopupModal("Image File", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			char8* prompt;
			switch (mImagePathAction)
			{
			case .SaveAs: prompt = "Save the image as (.timage):";
			case .ImportLayer: prompt = "Picture to add as a layer (PNG, JPG, TGA, BMP):";
			case .OpenPicture: prompt = "Picture to edit as a new image (the picture is kept):";
			case .PreviewColor: prompt = "Colour picture for the lit preview (only read):";
			default: prompt = "Image document to open (.timage):";
			}
			ImGui.Text(StringView(prompt));
			ImGui.SetNextItemWidth(520);
			let enter = ImGui.InputText("##path", mImagePathText, ImGui.InputFlags.EnterReturnsTrue);
			if (ImGui.Button("OK") || enter)
			{
				let full = scope String();
				Assets.ResolvePath(mImagePathText, full);
				switch (mImagePathAction)
				{
				case .SaveAs: if (!s.SaveAs(full, error)) Log.Error(error);
				case .ImportLayer: ImportImageLayer(full);
				case .OpenPicture: OpenImageFromPicture(full);
				case .PreviewColor: if (!s.LoadPreviewAlbedo(full, error)) Log.Error(error);
				case .OpenDocument: OpenImageDocument(full);
				default:
				}
				mImagePathAction = .None;
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel")) { mImagePathAction = .None; ImGui.CloseCurrentPopup(); }
			ImGui.EndPopup();
		}

		if (ImGui.BeginPopupModal("Unsaved Image", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.Text(scope String()..AppendF("{} has unsaved changes.", s.IsUntitled ? "The new image" : Path.GetFileName(s.path, .. scope .())));
			if (!s.IsUntitled && ImGui.Button("Save"))
			{
				if (s.Save(error)) RunImageUnsavedAction();
				else Log.Error(error);
				ImGui.CloseCurrentPopup();
			}
			if (!s.IsUntitled) ImGui.SameLine();
			if (ImGui.Button("Discard"))
			{
				RunImageUnsavedAction();
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel"))
			{
				mImageUnsavedAction = .None;
				ImGui.CloseCurrentPopup();
			}
			ImGui.EndPopup();
		}
	}
}
