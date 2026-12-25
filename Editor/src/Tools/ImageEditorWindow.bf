using System;
using System.IO;
using System.Collections;
using Bgfx;
using Tallow;

namespace Tallow.Editor;

/// The Image Editor tab (D6d): edits a layered `.timage` document (Engine/src/Image2D), laid out and keyed like
/// Photoshop on a raster layer and like Illustrator on a vector layer. Options of the tool along the top; tools and
/// colours on the left; the canvas with zoom/pan, guides and the drag preview in the middle; layers, swatches, guides
/// and export settings on the right, and the lit preview beside the canvas. Every command goes through `ImageEditorSession`,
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
	(int32 w, int32 h) mImageFlatFor;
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
	bool mImageOpenAdjust;
	Color mImageModalDim;
	// layer thumbnails: one strip texture, a row per layer from the bottom
	const int32 ImageThumbSize = 32, ImageThumbCount = 64;
	bgfx.TextureHandle mImageThumbs = .() { idx = uint16.MaxValue };
	int mImageThumbRevision = -1;
	// the outline of the selection mask in canvas pixels, rebuilt when a step changes it
	List<ImageRect> mImageAnts = new .() ~ delete _;
	List<uint8> mImageAntsMask;
	int64 mImageAntsPushes;
	int mImageAntsUndo;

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
		let visible = ImGui.Begin(title, &open, ImGui.WindowFlags.MenuBar | ImGui.WindowFlags.NoNavInputs);
		mImageFocused = visible && ImGui.IsWindowFocused(ImGui.HoveredFlags.ChildWindows);
		if (visible)
		{
			DrawImageMenu(s);
			DrawImageOptions(s);
			let height = ImGui.GetContentRegionAvail().y - ImGui.GetFrameHeight() - 4;
			// Alt and the arrows are the tools' here, not ImGui's way into the menu bar and between buttons
			ImGui.BeginChild("imagetools", .(84, height), 1, ImGui.WindowFlags.NoNavInputs);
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
				ImGui.BeginChild("imagecanvas", .(viewWidth, height), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse | ImGui.WindowFlags.NoNavInputs);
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
			if (ImGui.MenuItem("Export", "Ctrl+Alt+Shift+W", false, !s.IsUntitled))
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
			if (ImGui.MenuItem("Cut", "Ctrl+X")) s.Cut();
			if (ImGui.MenuItem("Copy", "Ctrl+C")) s.Copy();
			if (ImGui.MenuItem("Copy Merged", "Ctrl+Shift+C")) s.Copy(true);
			if (ImGui.MenuItem("Paste", "Ctrl+V", false, s.CanPaste)) s.Paste();
			if (ImGui.MenuItem("Clear", "Del")) s.DeleteSelected();
			ImGui.Separator();
			if (ImGui.MenuItem("Fill with Foreground", "Alt+Backspace")) s.FillSelection();
			if (ImGui.MenuItem("Fill with Background", "Ctrl+Backspace")) s.FillSelection(true);
			ImGui.Separator();
			if (ImGui.MenuItem("Free Transform", "Ctrl+T")) s.BeginTransform();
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
			if (ImGui.MenuItem("Brightness/Contrast...")) OpenImageAdjust(s, .BrightnessContrast);
			if (ImGui.MenuItem("Levels...", "Ctrl+L")) OpenImageAdjust(s, .Levels);
			if (ImGui.MenuItem("Hue/Saturation...", "Ctrl+U")) OpenImageAdjust(s, .HueSaturation);
			if (ImGui.MenuItem("Desaturate", "Ctrl+Shift+U")) s.AdjustNow(.Desaturate);
			if (ImGui.MenuItem("Invert", "Ctrl+I")) s.AdjustNow(.Invert);
			ImGui.Separator();
			if (ImGui.MenuItem("Canvas Size..."))
			{
				mImageResizeWidth = s.document.width; mImageResizeHeight = s.document.height;
				mImageOpenResize = true;
			}
			if (ImGui.MenuItem("Crop to Selection", null, false, s.document.selection != null)) s.CropToSelection();
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Layer"))
		{
			let vector = s.ActiveLayer?.kind == .Vector;
			if (ImGui.MenuItem("New Layer", "Ctrl+Shift+N")) { s.AddLayer(); s.MatchToolToLayer(); }
			if (ImGui.MenuItem("New Vector Layer")) { s.AddVectorLayer(); s.MatchToolToLayer(); }
			if (ImGui.MenuItem("Duplicate", "Ctrl+J")) s.DuplicateActive();
			if (ImGui.MenuItem("Delete Layer")) s.RemoveActiveLayer();
			ImGui.Separator();
			if (ImGui.MenuItem("Rasterize", null, false, vector)) s.RasterizeActive();
			if (ImGui.MenuItem("Merge Down", "Ctrl+E")) s.MergeDown();
			if (ImGui.MenuItem("Flatten Image")) s.FlattenImage();
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Object", s.ActiveLayer?.kind == .Vector))
		{
			if (ImGui.MenuItem("Bring to Front", "Ctrl+Shift+]")) s.Arrange(1, true);
			if (ImGui.MenuItem("Bring Forward", "Ctrl+]")) s.Arrange(1);
			if (ImGui.MenuItem("Send Backward", "Ctrl+[")) s.Arrange(-1);
			if (ImGui.MenuItem("Send to Back", "Ctrl+Shift+[")) s.Arrange(-1, true);
			ImGui.Separator();
			if (ImGui.MenuItem("Group", "Ctrl+G")) s.GroupSelection();
			if (ImGui.MenuItem("Ungroup", "Ctrl+Shift+G")) s.UngroupSelection();
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Select"))
		{
			if (ImGui.MenuItem("All", "Ctrl+A")) { if (s.tool.IsVector) s.SelectAllNodes(); else s.SelectAll(); }
			if (ImGui.MenuItem("Deselect", "Ctrl+D")) DeselectImage(s);
			if (ImGui.MenuItem("Inverse", "Ctrl+Shift+I")) s.InvertSelection();
			if (ImGui.MenuItem("Layer Pixels", null, false, s.ActiveLayer?.kind == .Raster)) { s.document.SelectLayerAlpha(s.ActiveLayer); s.Touch(); }
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Filter"))
		{
			if (ImGui.MenuItem("Gaussian Blur...")) OpenImageAdjust(s, .GaussianBlur);
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("View"))
		{
			if (ImGui.MenuItem("Zoom In", "Ctrl++")) s.ZoomStep(true, 800, 600);
			if (ImGui.MenuItem("Zoom Out", "Ctrl+-")) s.ZoomStep(false, 800, 600);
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

	struct ImageToolButton
	{
		public ImageEditorTool tool;
		public StringView icon, key;
		public this(ImageEditorTool tool, StringView icon, StringView key) { this.tool = tool; this.icon = icon; this.key = key; }
	}

	/// Photoshop's tools, on a raster layer.
	static readonly ImageToolButton[?] sImageRasterTools = .(
		.(.Move, "\u{f047}", "V"), .(.SelectRect, "\u{f247}", "M"),
		.(.SelectEllipse, "\u{f1ce}", "M"), .(.Lasso, "\u{f0c4}", "L"),
		.(.MagicWand, "\u{f0d0}", "W"), .(.Crop, "\u{f125}", "C"),
		.(.Picker, "\u{f1fb}", "I"), .(.Brush, "\u{f1fc}", "B"),
		.(.Eraser, "\u{f12d}", "E"), .(.Fill, "\u{f043}", "G"),
		.(.Gradient, "\u{f042}", "G"), .(.Rectangle, "\u{f0c8}", "U"),
		.(.Ellipse, "\u{f111}", "U"), .(.Line, "\u{f068}", "U"),
		.(.NormalBrush, "\u{f185}", "J"), .(.NormalEmboss, "\u{f1b2}", "K"),
		.(.NormalBlur, "\u{f0c2}", "H"));
	/// Illustrator's, on a vector layer.
	static readonly ImageToolButton[?] sImageVectorTools = .(
		.(.SelectObject, "\u{f245}", "V"), .(.EditPoints, "\u{f248}", "A"),
		.(.Pen, "\u{f040}", "P"), .(.ShapeRectangle, "\u{f0c8}", "M"),
		.(.ShapeEllipse, "\u{f111}", "L"), .(.ShapePolygon, "\u{f005}", "Y"),
		.(.ShapeLine, "\u{f068}", "\\"), .(.Picker, "\u{f1fb}", "I"),
		.(.Move, "\u{f047}", ""), .(.Crop, "\u{f125}", ""));

	void DrawImageTools(ImageEditorSession s)
	{
		let vector = s.ActiveLayer?.kind == .Vector;
		let side = (ImGui.GetContentRegionAvail().x - 4) * 0.5f;
		for (int i < (vector ? sImageVectorTools.Count : sImageRasterTools.Count))
		{
			let button = vector ? sImageVectorTools[i] : sImageRasterTools[i];
			if (i % 2 != 0) ImGui.SameLine(0, 4);
			ImGui.PushID((int32)button.tool);
			let active = s.tool == button.tool;
			if (active) ImGui.PushStyleColor(ImGui.Col.Button, ImGui.GetStyleColor(ImGui.Col.HeaderActive));
			if (ImGui.Button(button.icon.ToScopeCStr!(), .(side, side))) s.SelectTool(button.tool);
			if (active) ImGui.PopStyleColor();
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip(button.key.IsEmpty ? scope String(button.tool.Name) : scope String()..AppendF("{} ({})", button.tool.Name, button.key));
			ImGui.PopID();
		}
		ImGui.Separator();
		// the foreground over the background, with swap and reset beside them
		let at = ImGui.GetCursorScreenPos();
		ImageColorWell("bgcolor", .(at.x + side * 0.7f, at.y + side * 0.7f), side, ref s.palette.background);
		ImageColorWell("fgcolor", at, side, ref s.palette.foreground);
		ImGui.SetCursorScreenPos(.(at.x, at.y + side * 1.7f + 6));
		if (ImGui.Button("X", .(side, 0))) s.SwapColors();
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("Swap foreground and background (X)");
		ImGui.SameLine(0, 4);
		if (ImGui.Button("D", .(side, 0))) s.DefaultColors();
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("Black and white (D)");
	}

	void ImageColorWell(char8* id, ImGui.Vec2 at, float side, ref uint8[4] value)
	{
		ImGui.SetCursorScreenPos(at);
		ImGui.PushStyleVar(ImGui.StyleVar.FramePadding, ImGui.Vec2(0, (side - ImGui.GetFontSize()) * 0.5f));
		ImGui.SetNextItemWidth(side);
		var color = ToColor(value);
		if (ImGui.ColorEdit4(id, ref color, ImGui.ColorFlags.AlphaBar | ImGui.ColorFlags.NoInputs | ImGui.ColorFlags.NoLabel)) value = ToBytes(color);
		ImGui.PopStyleVar();
	}

	/// The strip under the menu: what the current tool can be set to.
	void DrawImageOptions(ImageEditorSession s)
	{
		ImGui.BeginChild("imageoptions", .(0, ImGui.GetFrameHeight() + 16), 1, ImGui.WindowFlags.NoScrollbar);
		ImGui.AlignTextToFramePadding();
		void Slider(char8* id, ref float value, float min, float max, char8* format, float width = 130)
		{
			ImGui.SameLine();
			ImGui.SetNextItemWidth(width);
			ImGui.SliderFloat(id, ref value, min, max, format);
		}
		void Check(char8* label, ref bool value) { ImGui.SameLine(); ImGui.Checkbox(label, ref value); }
		if (s.Transforming)
		{
			ImGui.Text("Free Transform");
			Check("Smooth", ref s.smoothTransform);
			ImGui.SameLine(); if (ImGui.Button("Apply")) s.CommitTransform();
			ImGui.SameLine(); if (ImGui.Button("Cancel")) s.CancelTransform();
			ImGui.SameLine(); ImGui.TextDisabled("Drag a handle to scale, outside to rotate. Shift constrains, Alt scales from the centre. Enter applies, Esc cancels.");
			ImGui.EndChild();
			return;
		}
		ImGui.Text(s.tool.Name);
		switch (s.tool)
		{
		case .Brush, .Eraser:
			Slider("##radius", ref s.brush.radius, 0.5f, 128, "size %.1f");
			Slider("##hard", ref s.brush.hardness, 0, 1, "hardness %.2f");
			Slider("##opacity", ref s.brush.opacity, 0.01f, 1, "opacity %.2f");
			Slider("##spacing", ref s.brush.spacing, 0.05f, 2, "spacing %.2f");
			if (s.tool == .Brush) Check("Lock alpha", ref s.brush.preserveAlpha);
		case .Line, .Rectangle, .Ellipse:
			Slider("##width", ref s.lineWidth, 0.5f, 64, "width %.1f");
			if (s.tool != .Line) Check("Filled", ref s.shapeFilled);
		case .Fill, .MagicWand:
			ImGui.SameLine(); ImGui.SetNextItemWidth(90); ImGui.DragInt("Tolerance", ref s.fillTolerance, 1, 0, 255);
			Check("Contiguous", ref s.fillContiguous);
			if (s.tool == .MagicWand) { Check("Sample all layers", ref s.pickMerged); ImageSelectionModes(s); }
		case .SelectRect, .SelectEllipse, .Lasso:
			ImageSelectionModes(s);
			ImGui.SameLine(); ImGui.TextDisabled("Shift adds, Alt subtracts.");
		case .Gradient:
			Check("Radial", ref s.gradientRadial);
			ImGui.SameLine(); ImGui.TextDisabled("Foreground to background. Shift: 45 degree steps.");
		case .Picker:
			Check("Sample all layers", ref s.pickMerged);
		case .Move:
			ImGui.SameLine(); ImGui.TextDisabled("Drags the selected pixels, or the whole layer. Shift: one axis. Alt: copies the layer.");
		case .Crop:
			ImGui.SameLine();
			if (s.cropRect.IsEmpty) ImGui.TextDisabled("Drag the area to keep.");
			else
			{
				if (ImGui.Button("Crop")) { s.ApplyCrop(); mImageFitPending = true; }
				ImGui.SameLine(); if (ImGui.Button("Cancel")) s.cropRect = default;
				ImGui.SameLine(); ImGui.TextDisabled(scope String()..AppendF("{} x {}", s.cropRect.width, s.cropRect.height));
			}
		default:
			ImGui.SameLine();
			switch (s.tool)
			{
			case .SelectObject: ImGui.TextDisabled("Drag moves or marquee-selects; handles scale, outside a corner rotates. Alt copies, Shift adds or constrains, Ctrl picks inside a group.");
			case .EditPoints: ImGui.TextDisabled("Drag anchors and handles. Ctrl-click a curve to insert, Ctrl-drag an anchor for handles.");
			case .Pen: ImGui.TextDisabled("Click: corner. Drag: curve. Click the first point to close; Enter ends.");
			case .NormalBrush, .NormalEmboss, .NormalBlur: ImGui.TextDisabled("Settings under Tool, on the right.");
			default: ImGui.TextDisabled("Shift constrains, Alt draws from the centre. Settings under Tool, on the right.");
			}
		}
		ImGui.EndChild();
	}

	void ImageSelectionModes(ImageEditorSession s)
	{
		for (let mode in Enum.GetValues<ImageSelectionMode>())
		{
			ImGui.SameLine();
			if (ImGui.RadioButton(mode.ToString(.. scope .()), s.selectionMode == mode)) s.selectionMode = mode;
		}
	}

	/// Ctrl+D: nothing selected, objects or pixels.
	void DeselectImage(ImageEditorSession s)
	{
		if (s.tool.IsVector) { s.CancelDrag(); s.vectorSelection.Clear(); s.selectedPoint = -1; }
		else s.Deselect();
	}

	/// Opens an adjustment's dialog. The screen is not dimmed behind it: the colours of the live preview must be true.
	void OpenImageAdjust(ImageEditorSession s, ImageAdjustment kind)
	{
		if (!s.BeginAdjust(kind)) return;
		mImageOpenAdjust = true;
		mImageModalDim = ImGui.GetStyleColor(ImGui.Col.ModalWindowDimBg);
		ImGui.SetStyleColor(ImGui.Col.ModalWindowDimBg, .(0, 0, 0, 0));
	}

	void CloseImageAdjust(ImageEditorSession s, bool keep)
	{
		s.EndAdjust(keep);
		ImGui.SetStyleColor(ImGui.Col.ModalWindowDimBg, mImageModalDim);
		ImGui.CloseCurrentPopup();
	}

	void DrawImageSwatches(ImageEditorSession s)
	{
		if (!ImGui.CollapsingHeader("Swatches", ImGui.TreeFlags.DefaultOpen)) return;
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
		if (ImGui.SmallButton("+ Foreground")) s.AddForegroundToPalette();
	}

	void DrawImageAlpha(ImageEditorSession s)
	{
		if (!ImGui.CollapsingHeader("Alpha")) return;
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
		// a stroke redraws only the part it painted
		var dirty = s.TakeDirty();
		if (mImageFlat.Count != w * h * 4 || mImageFlatFor != (w, h)) dirty = s.document.CanvasRect;
		mImageFlatFor = (w, h);
		if (dirty.IsEmpty) return;
		s.document.CompositeScaled(mImageFlat, w, h, null, -1, 0, dirty);
		let pixels = bgfx.alloc((uint32)(dirty.width * dirty.height * 4));
		for (int32 y < dirty.height)
			Internal.MemCpy(pixels.data + y * dirty.width * 4, &mImageFlat[((dirty.y + y) * w + dirty.x) * 4], dirty.width * 4);
		bgfx.update_texture_2d(mImageTexture, 0, 0, (uint16)dirty.x, (uint16)dirty.y, (uint16)dirty.width, (uint16)dirty.height, pixels, (uint16)(dirty.width * 4));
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
		s.constrain = ImGui.IsKeyDown(ImGui.Key.LeftShift);
		s.fromCenter = ImGui.IsKeyDown(ImGui.Key.LeftAlt);
		if (!mImagePanning && hovered && ImGui.IsMouseClicked(0))
		{
			s.extendSelection = s.constrain;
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
		DrawImageAnts(s, origin, size);
		DrawImageDragPreview(s, origin, size);
		DrawImageVectorOverlay(s, origin, size, hovered, mouse);
		// brush cursor
		if (hovered && s.tool.IsStroke)
		{
			ImGui.DrawCircle(mouse, s.brush.radius * s.zoom + 1, .(0, 0, 0, 0.6f));
			ImGui.DrawCircle(mouse, s.brush.radius * s.zoom, .(1, 1, 1, 0.8f));
		}
		if (s.Transforming)
			DrawImageBox(s.TransformBox, scope (p) => { let v = s.CanvasToView(p.x, p.y, size.x, size.y); return .(origin.x + v.x, origin.y + v.y); });
		if (!s.cropRect.IsEmpty) DrawImageCrop(s, origin, size, s.cropRect);
		ImGui.PopClipRect();
	}

	/// The frame and eight handles of a transform box; `screen` maps the box's space to the screen.
	void DrawImageBox(ImageBox shape, delegate ImGui.Vec2(Vector2) screen)
	{
		var frame = shape;
		ImGui.Vec2 At(ImageBoxHandle handle) => screen(frame.transform.Apply(frame.At(handle)));
		ImageBoxHandle[4] corners = .(.TopLeft, .TopRight, .BottomRight, .BottomLeft);
		for (int i < 4) ImGui.DrawLine(At(corners[i]), At(corners[(i + 1) % 4]), .(0.25f, 0.6f, 1, 1), 1.5f);
		for (int h = (int)ImageBoxHandle.TopLeft; h <= (int)ImageBoxHandle.Left; h++)
		{
			let p = At((ImageBoxHandle)h);
			ImGui.DrawRectFilled(.(p.x - 4, p.y - 4), .(p.x + 4, p.y + 4), .(1, 1, 1, 1));
			ImGui.DrawRect(.(p.x - 4, p.y - 4), .(p.x + 4, p.y + 4), .(0.1f, 0.35f, 0.75f, 1));
		}
	}

	/// The crop frame with thirds, everything outside it darkened.
	void DrawImageCrop(ImageEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size, ImageRect r)
	{
		let a = s.CanvasToView(r.x, r.y, size.x, size.y), b = s.CanvasToView(r.x + r.width, r.y + r.height, size.x, size.y);
		let x0 = origin.x + a.x, y0 = origin.y + a.y, x1 = origin.x + b.x, y1 = origin.y + b.y;
		let right = origin.x + size.x, bottom = origin.y + size.y, shade = Color(0, 0, 0, 0.55f);
		if (y0 > origin.y) ImGui.DrawRectFilled(origin, .(right, y0), shade);
		if (y1 < bottom) ImGui.DrawRectFilled(.(origin.x, y1), .(right, bottom), shade);
		if (x0 > origin.x) ImGui.DrawRectFilled(.(origin.x, y0), .(x0, y1), shade);
		if (x1 < right) ImGui.DrawRectFilled(.(x1, y0), .(right, y1), shade);
		ImGui.DrawRect(.(x0, y0), .(x1, y1), .(1, 1, 1, 0.95f));
		for (int i = 1; i < 3; i++)
		{
			let x = x0 + (x1 - x0) * i / 3, y = y0 + (y1 - y0) * i / 3;
			ImGui.DrawLine(.(x, y0), .(x, y1), .(1, 1, 1, 0.3f)); ImGui.DrawLine(.(x0, y), .(x1, y), .(1, 1, 1, 0.3f));
		}
	}

	/// The outline of the selection (where coverage crosses one half) as runs of pixel edges.
	void UpdateImageAnts(ImageEditorSession s)
	{
		let mask = s.document.selection;
		let history = s.document.History;
		if (mask == mImageAntsMask && history.Pushes == mImageAntsPushes && history.UndoCount == mImageAntsUndo) return;
		mImageAntsMask = mask; mImageAntsPushes = history.Pushes; mImageAntsUndo = history.UndoCount;
		mImageAnts.Clear();
		if (mask == null) return;
		let w = s.document.width, h = s.document.height;
		bool On(int32 x, int32 y) => x >= 0 && y >= 0 && x < w && y < h && mask[y * w + x] >= 128;
		for (int32 y = 0; y <= h; y++)
			for (int32 x = 0, from = -1; x <= w; x++)
			{
				let edge = x < w && On(x, y) != On(x, y - 1);
				if (edge && from < 0) from = x;
				if (!edge && from >= 0) { mImageAnts.Add(.(from, y, x - from, 0)); from = -1; }
			}
		for (int32 x = 0; x <= w; x++)
			for (int32 y = 0, from = -1; y <= h; y++)
			{
				let edge = y < h && On(x, y) != On(x - 1, y);
				if (edge && from < 0) from = y;
				if (!edge && from >= 0) { mImageAnts.Add(.(x, from, 0, y - from)); from = -1; }
			}
	}

	/// Marching ants: white dashes moving along a black outline.
	void DrawImageAnts(ImageEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size)
	{
		UpdateImageAnts(s);
		if (mImageAnts.IsEmpty) return;
		// shortcut: an outline this ragged shows its bounds only, to keep the frame cheap
		if (mImageAnts.Count > 20000) { DrawImageRect(s, origin, size, s.document.SelectionBounds(), .(1, 1, 1, 0.95f), true); return; }
		const float Dash = 5;
		let phase = (float)((ImGui.GetTime() * 12) % (Dash * 2));
		for (let run in mImageAnts)
		{
			let a = s.CanvasToView(run.x, run.y, size.x, size.y), b = s.CanvasToView(run.x + run.width, run.y + run.height, size.x, size.y);
			let across = run.height == 0;
			let fixedAt = across ? a.y : a.x;
			let from = Math.Max(across ? a.x : a.y, 0), to = Math.Min(across ? b.x : b.y, across ? size.x : size.y);
			if (from >= to || fixedAt < 0 || fixedAt > (across ? size.y : size.x)) continue;
			ImGui.Vec2 Point(float along) => across ? .(origin.x + along, origin.y + fixedAt) : .(origin.x + fixedAt, origin.y + along);
			ImGui.DrawLine(Point(from), Point(to), .(0, 0, 0, 1));
			// one dash pattern over the whole view, so short runs join up
			let start = Math.Floor((from + fixedAt - phase) / (Dash * 2)) * Dash * 2 + phase - fixedAt;
			for (var at = start; at < to; at += Dash * 2)
				if (at + Dash > from) ImGui.DrawLine(Point(Math.Max(at, from)), Point(Math.Min(at + Dash, to)), .(1, 1, 1, 1));
		}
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
		if (!s.Dragging || s.Transforming || s.LiveStroke) return;
		let color = ToColor(s.palette.foreground);
		let a = s.CanvasToView(s.dragStart.x, s.dragStart.y, size.x, size.y), b = s.CanvasToView(s.dragEnd.x, s.dragEnd.y, size.x, size.y);
		let va = ImGui.Vec2(origin.x + a.x, origin.y + a.y), vb = ImGui.Vec2(origin.x + b.x, origin.y + b.y);
		switch (s.tool)
		{
		case .SelectRect:
			DrawImageRect(s, origin, size, s.DragRect(), .(1, 1, 1, 0.95f), true);
		case .Crop:
			DrawImageCrop(s, origin, size, s.DragRect());
		case .Lasso:
			for (int i < s.strokePoints.Count)
			{
				let from = s.strokePoints[i], to = s.strokePoints[(i + 1) % s.strokePoints.Count];
				let p = s.CanvasToView(from.x, from.y, size.x, size.y), q = s.CanvasToView(to.x, to.y, size.x, size.y);
				ImGui.DrawLine(.(origin.x + p.x, origin.y + p.y), .(origin.x + q.x, origin.y + q.y), .(1, 1, 1, i == s.strokePoints.Count - 1 ? 0.4f : 0.95f));
			}
		case .Gradient:
			ImGui.DrawLine(va, vb, .(1, 1, 1, 0.9f), 1.5f);
			ImGui.DrawCircle(va, 5, .(1, 1, 1, 0.9f)); ImGui.DrawCircle(vb, 5, .(1, 1, 1, 0.9f));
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
		default:
		}
	}

	void UploadImageThumbs(ImageEditorSession s)
	{
		if (!mImageThumbs.Valid)
		{
			mImageThumbs = bgfx.create_texture_2d((uint16)ImageThumbSize, (uint16)(ImageThumbSize * ImageThumbCount), false, 1, .RGBA8, Gfx.SamplerPointClamp, null, 0);
			mImageThumbRevision = -1;
		}
		if (mImageThumbRevision == s.Revision || s.Dragging) return;
		mImageThumbRevision = s.Revision;
		let pixels = scope List<uint8>();
		// shortcut: layers past the 64th show no thumbnail; grow the strip if anyone gets there
		for (int i < Math.Min(s.document.layers.Count, ImageThumbCount))
		{
			s.document.Thumbnail(s.document.layers[i], ImageThumbSize, pixels);
			bgfx.update_texture_2d(mImageThumbs, 0, 0, 0, (uint16)(i * ImageThumbSize), (uint16)ImageThumbSize, (uint16)ImageThumbSize, bgfx.copy(pixels.Ptr, (uint32)pixels.Count), (uint16)(ImageThumbSize * 4));
		}
	}

	void DrawImageLayers(ImageEditorSession s)
	{
		if (s.tool.IsShape || s.tool.IsNormal || s.tool.IsVector)
		{
			ImGui.SeparatorText("Tool");
			ImGui.PushID("opts");
			if (s.tool.IsVector) DrawImageVectorOptions(s); else DrawImageNormalOptions(s);
			ImGui.PopID();
		}
		ImGui.SeparatorText("Layers");
		let layer = s.ActiveLayer;
		if (layer != null)
		{
			ImGui.SetNextItemWidth(ImGui.GetContentRegionAvail().x * 0.5f - 4);
			if (ImGui.BeginCombo("##blend", layer.blend.ToString(.. scope .())))
			{
				for (int b < (int)ImageBlendMode.Count)
					if (ImGui.Selectable(((ImageBlendMode)b).ToString(.. scope .()), (int)layer.blend == b)) s.SetBlend(layer.id, (ImageBlendMode)b);
				ImGui.EndCombo();
			}
			ImGui.SameLine();
			var opacity = layer.opacity;
			ImGui.SetNextItemWidth(-1);
			if (ImGui.SliderFloat("##layeropacity", ref opacity, 0, 1, "opacity %.2f")) s.PreviewOpacity(layer.id, opacity);
			if (ImGui.IsItemDeactivated()) s.CommitOpacity();
		}
		UploadImageThumbs(s);
		// top of the stack first
		uint32 dragged = 0;
		int dropAt = -1;
		for (int i = s.document.layers.Count - 1; i >= 0; i--)
		{
			let row = s.document.layers[i];
			ImGui.PushID((int32)row.id);
			let eye = row.visible ? "\u{f06e}" : "\u{f070}";
			let at = ImGui.GetCursorScreenPos();
			if (ImGui.Button(eye, .(28, ImageThumbSize + 4))) s.SetVisible(row.id, !row.visible);
			ImGui.SameLine(0, 4);
			let label = scope String()..Append(' ', 14)..Append(row.name);
			if (row.kind == .Vector) label.Append("  (vector)");
			if (row.opacity < 1) label.AppendF("  {}%", (int)Math.Round(row.opacity * 100));
			label.Append("##row");
			if (ImGui.Selectable(label, row.id == s.activeLayerId, 0, .(0, ImageThumbSize + 4)))
			{
				s.CancelDrag();
				s.activeLayerId = row.id;
				s.MatchToolToLayer();
			}
			if (ImGui.BeginDragDropSource())
			{
				var id = row.id;
				ImGui.SetDragDropPayload("IMAGE_LAYER", &id, sizeof(uint32));
				ImGui.Text(row.name);
				ImGui.EndDragDropSource();
			}
			if (ImGui.BeginDragDropTarget())
			{
				let payload = ImGui.AcceptDragDropPayload("IMAGE_LAYER");
				if (payload != null) { dragged = *(uint32*)payload.data; dropAt = i; }
				ImGui.EndDragDropTarget();
			}
			if (i < ImageThumbCount)
			{
				let tl = ImGui.Vec2(at.x + 34, at.y + 2), br = ImGui.Vec2(at.x + 34 + ImageThumbSize, at.y + 2 + ImageThumbSize);
				ImGui.DrawImage(mImageChecker.idx, tl, br, .(0, 0), .(2, 2), true);
				ImGui.DrawImage(mImageThumbs.idx, tl, br, .(0, (float)i / ImageThumbCount), .(1, (float)(i + 1) / ImageThumbCount));
			}
			ImGui.PopID();
		}
		if (dropAt >= 0 && s.document.MoveLayer(dragged, dropAt)) s.Touch();
		if (ImGui.Button("\u{f067}")) { s.AddLayer(); s.MatchToolToLayer(); }
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("New raster layer above the selected one (Ctrl+Shift+N)");
		ImGui.SameLine(0, 4);
		if (ImGui.Button("\u{f1e0}")) { s.AddVectorLayer(); s.MatchToolToLayer(); }
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("New vector layer: Illustrator tools for shapes and paths");
		ImGui.SameLine(0, 4);
		if (ImGui.Button("\u{f24d}")) s.DuplicateActive();
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("Duplicate the layer, or the selection onto a new one (Ctrl+J)");
		ImGui.SameLine(0, 4);
		if (ImGui.Button("\u{f1f8}")) { s.RemoveActiveLayer(); s.MatchToolToLayer(); }
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("Delete the layer");
		// the commands above may have removed the layer
		if (let named = s.ActiveLayer)
		{
			if (mImageLayerNameId != named.id || !ImGui.IsAnyItemActive()) { mImageLayerName.Set(named.name); mImageLayerNameId = named.id; }
			ImGui.SetNextItemWidth(-1);
			ImGui.InputText("##name", mImageLayerName);
			if (ImGui.IsItemDeactivatedAfterEdit()) s.RenameLayer(named.id, mImageLayerName);
			ImGui.TextDisabled(named.kind == .Vector ? scope String()..AppendF("vector, offset {},{}", named.x, named.y)
				: scope String()..AppendF("{}x{} at {},{}", named.width, named.height, named.x, named.y));
		}

		DrawImageSwatches(s);
		if (s.ActiveLayer?.kind == .Raster) DrawImageAlpha(s);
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
		// a command in the middle of a drag would work on pixels that are not recorded yet
		if (s.Dragging)
		{
			if (ImGui.IsKeyPressed(ImGui.Key.Escape)) { if (s.Transforming) s.CancelTransform(); else s.CancelDrag(); }
			return;
		}
		let ctrl = ImGui.IsKeyDown(ImGui.Key.LeftCtrl), shift = ImGui.IsKeyDown(ImGui.Key.LeftShift), alt = ImGui.IsKeyDown(ImGui.Key.LeftAlt);
		let vector = s.ActiveLayer?.kind == .Vector;
		bool Pressed(int32 key, bool repeat_ = false) => ImGui.IsKeyPressed(key, repeat_);
		let enter = Pressed(ImGui.Key.Enter) || Pressed(ImGui.Key.KeypadEnter), escape = Pressed(ImGui.Key.Escape);
		if (s.Transforming)
		{
			if (enter) s.CommitTransform();
			else if (escape) s.CancelTransform();
			return;
		}
		if (!s.cropRect.IsEmpty)
		{
			if (enter) { s.ApplyCrop(); mImageFitPending = true; return; }
			if (escape) { s.cropRect = default; return; }
		}
		let error = scope String();
		if (ctrl)
		{
			if (Pressed(ImGui.Key.S)) { if (s.IsUntitled || shift) OpenImagePath(.SaveAs, s.path); else if (!s.Save(error)) Log.Error(error); }
			if (Pressed(ImGui.Key.W) && shift && alt && !s.IsUntitled && !s.Export(error)) Log.Error(error);
			if (Pressed(ImGui.Key.O)) OpenImagePath(.OpenDocument, "");
			if (Pressed(ImGui.Key.N)) { if (shift) { s.AddLayer(); s.MatchToolToLayer(); } else mImageOpenNew = true; }
			if (Pressed(ImGui.Key.A)) { if (s.tool.IsVector) s.SelectAllNodes(); else s.SelectAll(); }
			if (Pressed(ImGui.Key.D)) DeselectImage(s);
			if (Pressed(ImGui.Key.I)) { if (shift) s.InvertSelection(); else s.AdjustNow(.Invert); }
			if (Pressed(ImGui.Key.C)) s.Copy(shift);
			if (Pressed(ImGui.Key.X)) s.Cut();
			if (Pressed(ImGui.Key.V)) s.Paste();
			if (Pressed(ImGui.Key.T)) s.BeginTransform();
			if (Pressed(ImGui.Key.J)) s.DuplicateActive();
			if (Pressed(ImGui.Key.E)) s.MergeDown();
			if (Pressed(ImGui.Key.L)) OpenImageAdjust(s, .Levels);
			if (Pressed(ImGui.Key.U)) { if (shift) s.AdjustNow(.Desaturate); else OpenImageAdjust(s, .HueSaturation); }
			if (Pressed(ImGui.Key.G) && vector) { if (shift) s.UngroupSelection(); else s.GroupSelection(); }
			if (Pressed(ImGui.Key.Backspace)) s.FillSelection(true);
			let order = Pressed(ImGui.Key.RightBracket) ? 1 : (Pressed(ImGui.Key.LeftBracket) ? -1 : 0);
			if (order != 0) { if (vector) s.Arrange(order, shift); else s.MoveLayer(s.activeLayerId, order); }
			if (Pressed(ImGui.Key.Zero)) mImageFitPending = true;
			if (Pressed(ImGui.Key.One)) s.ActualSize();
			if (Pressed(ImGui.Key.Equal) || Pressed(ImGui.Key.KeypadAdd)) s.ZoomStep(true, 800, 600);
			if (Pressed(ImGui.Key.Minus) || Pressed(ImGui.Key.KeypadSubtract)) s.ZoomStep(false, 800, 600);
			return;
		}
		if (alt)
		{
			if (Pressed(ImGui.Key.Backspace)) s.FillSelection();
			return;
		}
		if (Pressed(ImGui.Key.I)) s.SelectTool(.Picker);
		if (Pressed(ImGui.Key.X)) s.SwapColors();
		if (Pressed(ImGui.Key.D)) s.DefaultColors();
		if (Pressed(ImGui.Key.Delete) || Pressed(ImGui.Key.Backspace)) s.DeleteSelected();
		if (Pressed(ImGui.Key.LeftBracket, true)) s.brush.radius = Math.Max(0.5f, s.brush.radius / 1.25f);
		if (Pressed(ImGui.Key.RightBracket, true)) s.brush.radius = Math.Min(128, s.brush.radius * 1.25f);
		if (Pressed(ImGui.Key.Equal) || Pressed(ImGui.Key.KeypadAdd)) s.ZoomStep(true, 800, 600);
		if (Pressed(ImGui.Key.Minus) || Pressed(ImGui.Key.KeypadSubtract)) s.ZoomStep(false, 800, 600);
		if (s.tool.IsVector || s.tool == .Move)
		{
			let step = shift ? 10 : 1;
			let dx = (Pressed(ImGui.Key.RightArrow, true) ? step : 0) - (Pressed(ImGui.Key.LeftArrow, true) ? step : 0);
			let dy = (Pressed(ImGui.Key.DownArrow, true) ? step : 0) - (Pressed(ImGui.Key.UpArrow, true) ? step : 0);
			if (dx != 0 || dy != 0) s.Nudge((int32)dx, (int32)dy);
		}
		if (vector) { DrawImageVectorShortcuts(s, enter || escape); return; }
		if (Pressed(ImGui.Key.V)) s.SelectTool(.Move);
		if (Pressed(ImGui.Key.M)) s.SelectTool(s.tool == .SelectRect ? .SelectEllipse : .SelectRect);
		if (Pressed(ImGui.Key.L)) s.SelectTool(.Lasso);
		if (Pressed(ImGui.Key.W)) s.SelectTool(.MagicWand);
		if (Pressed(ImGui.Key.C)) s.SelectTool(.Crop);
		if (Pressed(ImGui.Key.B)) s.SelectTool(.Brush);
		if (Pressed(ImGui.Key.E)) s.SelectTool(.Eraser);
		if (Pressed(ImGui.Key.G)) s.SelectTool(s.tool == .Fill ? .Gradient : .Fill);
		if (Pressed(ImGui.Key.U)) s.SelectTool(s.tool == .Rectangle ? .Ellipse : (s.tool == .Ellipse ? .Line : .Rectangle));
		if (Pressed(ImGui.Key.J)) s.SelectTool(.NormalBrush);
		if (Pressed(ImGui.Key.K)) s.SelectTool(.NormalEmboss);
		if (Pressed(ImGui.Key.H)) s.SelectTool(.NormalBlur);
		// digits set the brush opacity: 1 is 10%, 0 is 100%
		for (int32 digit < 10)
			if (Pressed(ImGui.Key.Zero + digit)) s.brush.opacity = digit == 0 ? 1 : digit * 0.1f;
	}

	void DrawImageDialogs(ImageEditorSession s)
	{
		if (mImageOpenNew) { ImGui.OpenPopup("New Image"); mImageOpenNew = false; }
		if (mImageOpenResize) { ImGui.OpenPopup("Canvas Size"); mImageOpenResize = false; }
		if (mImageOpenExport) { ImGui.OpenPopup("Export Settings"); mImageOpenExport = false; }
		if (mImageOpenPath) { ImGui.OpenPopup("Image File"); mImageOpenPath = false; }
		if (mImageOpenUnsaved) { ImGui.OpenPopup("Unsaved Image"); mImageOpenUnsaved = false; }
		if (mImageOpenAdjust) { ImGui.OpenPopup("Adjust"); mImageOpenAdjust = false; }
		let error = scope String();

		if (ImGui.BeginPopupModal("Adjust", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			bool changed = false;
			ImGui.PushItemWidth(280);
			switch (s.adjust.kind)
			{
			case .BrightnessContrast:
				ImGui.Text("Brightness/Contrast");
				changed |= ImGui.SliderFloat("Brightness", ref s.adjust.brightness, -1, 1, "%.2f");
				changed |= ImGui.SliderFloat("Contrast", ref s.adjust.contrast, -1, 1, "%.2f");
			case .HueSaturation:
				ImGui.Text("Hue/Saturation");
				changed |= ImGui.SliderFloat("Hue", ref s.adjust.hue, -180, 180, "%.0f");
				changed |= ImGui.SliderFloat("Saturation", ref s.adjust.saturation, -1, 1, "%.2f");
				changed |= ImGui.SliderFloat("Lightness", ref s.adjust.lightness, -1, 1, "%.2f");
			case .Levels:
				ImGui.Text("Levels");
				changed |= ImGui.SliderFloat("Black point", ref s.adjust.black, 0, 1, "%.2f");
				changed |= ImGui.SliderFloat("Midtones", ref s.adjust.gamma, 0.1f, 5, "%.2f");
				changed |= ImGui.SliderFloat("White point", ref s.adjust.white, 0, 1, "%.2f");
			default:
				ImGui.Text("Gaussian Blur");
				changed |= ImGui.SliderFloat("Radius", ref s.adjust.blur, 0.5f, 64, "%.1f px");
			}
			ImGui.PopItemWidth();
			if (changed) s.PreviewAdjust();
			if (ImGui.Button("OK") || ImGui.IsKeyPressed(ImGui.Key.Enter)) { s.PreviewAdjust(); CloseImageAdjust(s, true); }
			ImGui.SameLine();
			if (ImGui.Button("Cancel") || ImGui.IsKeyPressed(ImGui.Key.Escape)) CloseImageAdjust(s, false);
			ImGui.EndPopup();
		}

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
