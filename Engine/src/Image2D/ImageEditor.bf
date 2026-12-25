using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// The canvas tools of the image editor window (D6d).
enum ImageEditorTool : uint8
{
	case SelectRect, SelectEllipse, Move, Brush, Eraser, Fill, Line, Rectangle, Ellipse, Picker,
		// vector layer tools (D7c)
		SelectObject, EditPoints, Pen, ShapeRectangle, ShapeEllipse, ShapePolygon, ShapeLine,
		// normal-map tools (D8d, `ImageNormalEditor.bf`)
		NormalBrush, NormalEmboss, NormalBlur,
		// `ImageEditing.bf`
		Lasso, MagicWand, Crop, Gradient, Count;

	public StringView Name
	{
		get
		{
			switch (this)
			{
			case .SelectRect: return "Rectangle Select";
			case .SelectEllipse: return "Ellipse Select";
			case .Move: return "Move";
			case .Brush: return "Brush";
			case .Eraser: return "Eraser";
			case .Fill: return "Fill";
			case .Line: return "Line";
			case .Rectangle: return "Rectangle";
			case .Ellipse: return "Ellipse";
			case .Picker: return "Colour Picker";
			case .SelectObject: return "Select Object";
			case .EditPoints: return "Edit Points";
			case .Pen: return "Pen";
			case .ShapeRectangle: return "Rectangle Shape";
			case .ShapeEllipse: return "Ellipse Shape";
			case .ShapePolygon: return "Polygon / Star";
			case .ShapeLine: return "Line Shape";
			case .NormalBrush: return "Normal Brush";
			case .NormalEmboss: return "Emboss";
			case .NormalBlur: return "Normal Blur";
			case .Lasso: return "Lasso";
			case .MagicWand: return "Magic Wand";
			case .Crop: return "Crop";
			case .Gradient: return "Gradient";
			default: return "";
			}
		}
	}

	/// Tools that change pixels of the active layer (refused on a vector layer).
	public bool Paints => this == .Brush || this == .Eraser || this == .Fill || this == .Line || this == .Rectangle || this == .Ellipse || this == .Gradient || this.IsNormal;

	/// Tools that make a pixel selection.
	public bool IsSelect => this == .SelectRect || this == .SelectEllipse || this == .Lasso || this == .MagicWand;

	/// Tools that paint or reshape the normals of a raster layer (D8d).
	public bool IsNormal => this == .NormalBrush || this == .NormalEmboss || this == .NormalBlur;

	/// Tools whose drag collects a stroke of points.
	public bool IsStroke => this == .Brush || this == .Eraser || this.IsNormal;

	/// Tools that edit the drawing of a vector layer (D7c, `ImageVectorEditor.bf`).
	public bool IsVector => this == .SelectObject || this == .EditPoints || this == .Pen || this.IsShape;

	public bool IsShape => this == .ShapeRectangle || this == .ShapeEllipse || this == .ShapePolygon || this == .ShapeLine;
}

/// Guide add/remove/move: the whole guide list before and after (guides are few).
class ImageGuideEdit : ImageEdit
{
	List<ImageGuide> mBefore = new .() ~ delete _;
	List<ImageGuide> mAfter = new .() ~ delete _;
	public this(Span<ImageGuide> before, Span<ImageGuide> after) { mBefore.AddRange(before); mAfter.AddRange(after); }
	static void Set(ImageDocument document, List<ImageGuide> from) { document.guides.Clear(); document.guides.AddRange(from); }
	public override void Undo(ImageDocument document) => Set(document, mBefore);
	public override void Redo(ImageDocument document) => Set(document, mAfter);
	public override int Bytes => 32 + (mBefore.Count + mAfter.Count) * sizeof(ImageGuide);
}

class ImageLayerRenameEdit : ImageEdit
{
	uint32 mLayerId;
	String mBefore = new .() ~ delete _;
	String mAfter = new .() ~ delete _;
	public this(uint32 layerId, StringView before, StringView after) { mLayerId = layerId; mBefore.Set(before); mAfter.Set(after); }
	public override void Undo(ImageDocument document) => document.Find(mLayerId).name.Set(mBefore);
	public override void Redo(ImageDocument document) => document.Find(mLayerId).name.Set(mAfter);
	public override int Bytes => 32 + mBefore.Length + mAfter.Length;
}

extension ImageDocument
{
	public bool SetGuides(Span<ImageGuide> after)
	{
		if (after.Length == guides.Count)
		{
			bool same = true;
			for (int i < after.Length)
				if (after[i].vertical != guides[i].vertical || after[i].position != guides[i].position) { same = false; break; }
			if (same) return false;
		}
		let edit = new ImageGuideEdit(guides, after);
		guides.Clear(); guides.AddRange(after);
		History.Push(this, edit);
		return true;
	}

	public bool RenameLayer(uint32 id, StringView name)
	{
		let layer = Find(id);
		if (layer == null || name.IsEmpty || layer.name == name) return false;
		History.Push(this, new ImageLayerRenameEdit(id, layer.name, name));
		layer.name.Set(name);
		return true;
	}
}

/// What the image editor window edits and every command its panels run, without any UI, so the panels can be tested
/// headless (D6d). Owns one document, its file path, the active layer, the tool settings, the colours, the view
/// (zoom and pan) and the drag in progress. `Revision` changes whenever the picture or the document changes, so the
/// window re-uploads its canvas texture only then.
class ImageEditorSession
{
	public ImageDocument document = new .() ~ delete _;
	/// The `.timage` file; empty for a new document not saved yet.
	public String path = new .() ~ delete _;
	public uint32 activeLayerId;
	public ImageEditorTool tool = .Brush;
	public ImageBrush brush = .(4, 0.8f);
	public float lineWidth = 2;
	public bool shapeFilled;
	public int32 fillTolerance;
	public bool fillContiguous = true;
	/// Picker reads the composite (true) or the active layer only.
	public bool pickMerged = true;
	public ImageSelectionMode selectionMode = .Replace;
	public ImagePalette palette = new .() ~ delete _;
	public bool showGuides = true;
	public bool snapToGuides = true;
	/// Screen pixels per canvas pixel.
	public float zoom = 1;
	/// The canvas point shown at the centre of the view.
	public float centerX, centerY;
	int mRevision = 1;
	public int Revision => mRevision;
	/// The last command's message or problem, shown in the status bar.
	public String status = new .() ~ delete _;

	// drag in progress (canvas units)
	bool mDragging;
	public bool Dragging => mDragging;
	public List<ImagePoint> strokePoints = new .() ~ delete _;
	public ImagePoint dragStart, dragEnd;

	// a layer property slider being dragged: the properties before it started
	uint32 mPreviewLayer;
	ImageLayerProperties mPreviewBefore;

	public const float MinZoom = 1.0f / 32, MaxZoom = 64;

	public this()
	{
		palette.colors.Add(.(0, 0, 0, 255)); palette.colors.Add(.(255, 255, 255, 255));
		palette.colors.Add(.(230, 57, 70, 255)); palette.colors.Add(.(244, 162, 97, 255));
		palette.colors.Add(.(233, 196, 106, 255)); palette.colors.Add(.(42, 157, 143, 255));
		palette.colors.Add(.(38, 70, 83, 255)); palette.colors.Add(.(69, 123, 157, 255));
		New(256, 256);
	}

	public ImageLayer ActiveLayer => document.Find(activeLayerId);
	public bool IsUntitled => path.IsEmpty;
	public void Touch() { mRevision++; mDirtyAll = true; }

	public void DisplayName(String outName)
	{
		if (path.IsEmpty) outName.Append("Untitled");
		else Path.GetFileName(path, outName);
		if (document.IsDirty) outName.Append(" *");
	}

	void Replace(ImageDocument next, StringView nextPath)
	{
		CancelDrag();
		cropRect = default; mHasLastPoint = false; mLivePush = 0;
		ResetVectorState();
		ResetNormalState();
		delete document;
		document = next;
		path.Set(nextPath);
		activeLayerId = document.layers.IsEmpty ? 0 : document.layers.Back.id;
		MatchToolToLayer();
		centerX = document.width * 0.5f; centerY = document.height * 0.5f;
		Touch();
	}

	// ---- file commands ----

	/// A new document with one transparent raster layer; nothing to undo and nothing unsaved.
	public bool New(int32 width, int32 height, uint8[4] fill = .(0, 0, 0, 0))
	{
		if (width <= 0 || height <= 0 || width > ImageDocument.MaxSide || height > ImageDocument.MaxSide)
		{
			status.Set(scope $"Canvas sides must be 1..{ImageDocument.MaxSide}.");
			return false;
		}
		let next = new ImageDocument(width, height);
		let layer = next.AddRasterLayer("Layer 1");
		if (fill[3] != 0) next.FillRect(layer, next.CanvasRect, fill);
		next.History.Reset();
		Replace(next, "");
		status.Set(scope $"New {width}x{height} image.");
		return true;
	}

	/// Opens a `.timage` (interrupted-save recovery runs first). On failure the open document is unchanged.
	public bool Open(StringView file, String error)
	{
		let next = new ImageDocument();
		if (!next.Load(file, error)) { delete next; status.Set(error); return false; }
		Replace(next, file);
		status.Set(scope $"Opened {file}.");
		return true;
	}

	/// A new document the size of a picture, holding it as its one layer exactly (the picture is only read). The
	/// document is not saved; `path` becomes `<picture stem>.timage` beside it so Save writes there.
	public bool OpenRaster(StringView picture, String error, String warning = null)
	{
		let next = new ImageDocument(1, 1);
		let name = Path.GetFileNameWithoutExtension(picture, .. scope .());
		if (next.ImportRaster(picture, name, error, -1, warning) case .Err) { delete next; status.Set(error); return false; }
		next.width = next.layers[0].width; next.height = next.layers[0].height;
		next.History.Reset();
		next.History.MarkSaved();
		let target = scope String();
		let folder = Path.GetDirectoryPath(picture, .. scope .());
		if (!folder.IsEmpty) target.AppendF("{}/", folder);
		target.AppendF("{}{}", name, ImageDocument.Extension);
		Replace(next, target);
		status.Set(scope $"Editing {picture} as {target} (not saved yet).");
		return true;
	}

	public bool Save(String error) => path.IsEmpty ? Fail(error, "Choose where to save the image first (Save As).") : SaveAs(path, error);

	public bool SaveAs(StringView file, String error)
	{
		CancelDrag();
		var target = scope String(file);
		if (!target.EndsWith(ImageDocument.Extension)) target.Append(ImageDocument.Extension);
		if (!document.Save(target, error)) { status.Set(error); return false; }
		path.Set(target);
		Touch();
		status.Set(scope $"Saved {target}.");
		return true;
	}

	/// Adds a picture as a new raster layer above the active one: one undo step.
	public bool ImportLayer(StringView picture, String error, String warning = null)
	{
		let index = document.IndexOf(activeLayerId) + 1;
		let name = Path.GetFileNameWithoutExtension(picture, .. scope .());
		switch (document.ImportRaster(picture, name, error, index <= 0 ? -1 : index, warning))
		{
		case .Ok(let layer): activeLayerId = layer.id; Touch(); status.Set(scope $"Imported {picture}."); return true;
		case .Err: status.Set(error); return false;
		}
	}

	/// Replaces the export settings (one undo step when they differ).
	public bool SetExportSettings(ImageExportSettings settings)
	{
		if (!document.SetExportSettings(settings)) return false;
		Touch();
		return true;
	}

	/// Exports with the document's settings; the document must have been saved somewhere (its path decides where).
	public bool Export(String error, String outWritten = null, String warning = null)
	{
		CancelDrag();
		if (path.IsEmpty) return Fail(error, "Save the image before exporting; the export goes beside it.");
		let written = scope String();
		if (!document.Export(path, error, written, warning)) { status.Set(error); return false; }
		outWritten?.Set(written);
		status.Set(scope $"Exported {written}.");
		return true;
	}

	bool Fail(String error, StringView message)
	{
		error.Append(message);
		status.Set(message);
		return false;
	}

	// ---- history ----

	public bool Undo()
	{
		if (Transforming) { CancelTransform(); return true; }
		CancelDrag();
		if (!document.History.Undo(document)) return false;
		FixActiveLayer(); SyncVectorSelection(); Touch();
		return true;
	}

	public bool Redo()
	{
		CancelDrag();
		if (!document.History.Redo(document)) return false;
		FixActiveLayer(); SyncVectorSelection(); Touch();
		return true;
	}

	void FixActiveLayer()
	{
		if (document.Find(activeLayerId) == null)
			activeLayerId = document.layers.IsEmpty ? 0 : document.layers.Back.id;
	}

	// ---- layer panel ----

	public ImageLayer AddLayer()
	{
		let index = document.IndexOf(activeLayerId) + 1;
		let layer = document.AddRasterLayer(scope $"Layer {document.nextLayerId}", index <= 0 ? -1 : index);
		activeLayerId = layer.id;
		Touch();
		return layer;
	}

	public bool RemoveActiveLayer()
	{
		let index = document.IndexOf(activeLayerId);
		if (index < 0 || !document.RemoveLayer(activeLayerId)) return false;
		activeLayerId = document.layers.IsEmpty ? 0 : document.layers[Math.Max(0, index - 1)].id;
		Touch();
		return true;
	}

	/// Moves a layer up (+1, towards the top of the stack) or down (-1).
	public bool MoveLayer(uint32 id, int by)
	{
		let index = document.IndexOf(id);
		if (index < 0 || !document.MoveLayer(id, index + by)) return false;
		Touch();
		return true;
	}

	public bool SetVisible(uint32 id, bool visible)
	{
		let layer = document.Find(id);
		if (layer == null || layer.visible == visible) return false;
		var props = layer.Properties; props.visible = visible;
		document.SetLayerProperties(id, props);
		Touch();
		return true;
	}

	public bool SetBlend(uint32 id, ImageBlendMode blend)
	{
		let layer = document.Find(id);
		if (layer == null || layer.blend == blend) return false;
		var props = layer.Properties; props.blend = blend;
		document.SetLayerProperties(id, props);
		Touch();
		return true;
	}

	/// Opacity while a slider is dragged: shown at once, recorded as one undo step by `CommitOpacity`.
	public void PreviewOpacity(uint32 id, float opacity)
	{
		let layer = document.Find(id);
		if (layer == null) return;
		if (mPreviewLayer != id) { CommitOpacity(); mPreviewLayer = id; mPreviewBefore = layer.Properties; }
		layer.opacity = Math.Clamp(opacity, 0, 1);
		Touch();
	}

	public bool CommitOpacity()
	{
		if (mPreviewLayer == 0) return false;
		let layer = document.Find(mPreviewLayer);
		let id = mPreviewLayer;
		mPreviewLayer = 0;
		if (layer == null) return false;
		let after = layer.Properties;
		layer.Properties = mPreviewBefore;
		if (after == mPreviewBefore) return false;
		document.SetLayerProperties(id, after);
		Touch();
		return true;
	}

	public bool SetOpacity(uint32 id, float opacity) { PreviewOpacity(id, opacity); return CommitOpacity(); }

	public bool RenameLayer(uint32 id, StringView name)
	{
		if (!document.RenameLayer(id, name)) return false;
		Touch();
		return true;
	}

	// ---- guides ----

	public bool AddGuide(bool vertical, float position)
	{
		let after = scope List<ImageGuide>()..AddRange(document.guides);
		after.Add(.() { vertical = vertical, position = position });
		document.SetGuides(after);
		Touch();
		return true;
	}

	public bool MoveGuide(int index, float position)
	{
		if (index < 0 || index >= document.guides.Count) return false;
		let after = scope List<ImageGuide>()..AddRange(document.guides);
		var guide = after[index]; guide.position = position; after[index] = guide;
		if (!document.SetGuides(after)) return false;
		Touch();
		return true;
	}

	public bool RemoveGuide(int index)
	{
		if (index < 0 || index >= document.guides.Count) return false;
		let after = scope List<ImageGuide>()..AddRange(document.guides);
		after.RemoveAt(index);
		document.SetGuides(after);
		Touch();
		return true;
	}

	/// A canvas point moved onto a guide closer than 6 screen pixels (with guides shown and snapping on).
	public ImagePoint Snap(ImagePoint p)
	{
		if (!showGuides || !snapToGuides) return p;
		var result = p;
		let reach = 6 / zoom;
		float bestX = reach, bestY = reach;
		for (let guide in document.guides)
		{
			if (guide.vertical && Math.Abs(guide.position - p.x) <= bestX) { bestX = Math.Abs(guide.position - p.x); result.x = guide.position; }
			if (!guide.vertical && Math.Abs(guide.position - p.y) <= bestY) { bestY = Math.Abs(guide.position - p.y); result.y = guide.position; }
		}
		return result;
	}

	// ---- selection / canvas / transform commands ----

	public void SelectAll() { document.SelectRect(document.CanvasRect); Touch(); }
	public void Deselect() { document.Deselect(); Touch(); }
	public void InvertSelection() { document.InvertSelection(); Touch(); }
	public bool CropToSelection() { if (!document.CropToSelection()) return false; Touch(); return true; }

	/// Canvas size with the old content anchored by (ax, ay): 0 = left/top, 0.5 = centre, 1 = right/bottom.
	public bool ResizeCanvas(int32 newWidth, int32 newHeight, float ax = 0, float ay = 0)
	{
		let dx = (int32)Math.Round((newWidth - document.width) * ax), dy = (int32)Math.Round((newHeight - document.height) * ay);
		if (!document.ResizeCanvas(newWidth, newHeight, dx, dy)) return false;
		Touch();
		return true;
	}

	public bool FlipActive(bool horizontal) => Done(document.FlipSelection(RasterLayer(), horizontal));
	public bool RotateActive(bool clockwise) => Done(document.RotateSelection90(RasterLayer(), clockwise));
	public bool ScaleActive(float sx, float sy) => Done(document.ScaleSelection(RasterLayer(), sx, sy));
	public bool AdjustAlpha(ImageAlphaMode mode, float value)
	{
		let layer = RasterLayer();
		if (layer == null) return false;
		document.AdjustAlpha(layer, mode, value);
		Touch();
		return true;
	}
	public bool FillSelection(bool background = false)
	{
		let layer = RasterLayer();
		if (layer == null) return false;
		document.FillSelection(layer, background ? palette.background : palette.foreground);
		Touch();
		return true;
	}

	bool Done(bool ok) { if (ok) Touch(); return ok; }

	/// The active layer when it can be painted; otherwise null and a status message.
	ImageLayer RasterLayer()
	{
		let layer = ActiveLayer;
		if (layer == null) { status.Set("No layer is selected."); return null; }
		if (layer.kind != .Raster) { status.Set(scope $"{layer.name} is a vector layer; pick a raster layer to paint."); return null; }
		return layer;
	}

	// ---- colours ----

	public void SwapColors() => palette.SwapForegroundBackground();
	public void AddForegroundToPalette() => palette.Add(palette.foreground);

	// ---- view ----

	/// Canvas point under a view point (view relative to the view rectangle's top left).
	public ImagePoint ViewToCanvas(float vx, float vy, float viewWidth, float viewHeight) =>
		.(centerX + (vx - viewWidth * 0.5f) / zoom, centerY + (vy - viewHeight * 0.5f) / zoom);

	public ImagePoint CanvasToView(float cx, float cy, float viewWidth, float viewHeight) =>
		.((cx - centerX) * zoom + viewWidth * 0.5f, (cy - centerY) * zoom + viewHeight * 0.5f);

	/// Zooms by `factor` keeping the canvas point under the view point (vx, vy) where it is.
	public void ZoomAt(float factor, float vx, float vy, float viewWidth, float viewHeight)
	{
		let before = ViewToCanvas(vx, vy, viewWidth, viewHeight);
		zoom = Math.Clamp(zoom * factor, MinZoom, MaxZoom);
		let after = ViewToCanvas(vx, vy, viewWidth, viewHeight);
		centerX += before.x - after.x; centerY += before.y - after.y;
	}

	/// Next/previous step of 1/32 .. 64 in powers of two around the view centre.
	public void ZoomStep(bool zoomIn, float viewWidth, float viewHeight)
	{
		let level = Math.Round(Math.Log(zoom) / Math.Log(2.0f)) + (zoomIn ? 1 : -1);
		let target = Math.Clamp((float)Math.Pow(2.0f, level), MinZoom, MaxZoom);
		ZoomAt(target / zoom, viewWidth * 0.5f, viewHeight * 0.5f, viewWidth, viewHeight);
	}

	/// Pans by a drag of (dx, dy) screen pixels.
	public void Pan(float dx, float dy) { centerX -= dx / zoom; centerY -= dy / zoom; }

	public void ActualSize() { zoom = 1; centerX = document.width * 0.5f; centerY = document.height * 0.5f; }

	/// The largest zoom (power of two at 1 and above, free below) that shows the whole canvas with a margin.
	public void Fit(float viewWidth, float viewHeight)
	{
		let fit = Math.Min((viewWidth - 32) / document.width, (viewHeight - 32) / document.height);
		zoom = Math.Clamp(fit >= 1 ? (float)Math.Pow(2.0f, Math.Floor(Math.Log(fit) / Math.Log(2.0f))) : Math.Max(fit, MinZoom), MinZoom, MaxZoom);
		centerX = document.width * 0.5f; centerY = document.height * 0.5f;
	}

	// ---- canvas pointer (canvas coordinates) ----

	/// What the drag does to the selection (Shift adds, Alt subtracts, both intersect).
	ImageSelectionMode mDragMode;
	/// Shift and Alt chose the mode at the press, so they do not shape the marquee until released.
	bool mModeKeys;
	bool mCopyDrag;

	public void PointerDown(ImagePoint at)
	{
		if (Transforming)
		{
			mBoxStart = mTransformBox;
			mBoxPress = .(at.x, at.y);
			mBoxHandle = mTransformBox.Hit(mBoxPress, VectorReach / zoom);
			if (mBoxHandle == .None) mBoxHandle = .Rotate;
			mDragging = true;
			return;
		}
		CancelDrag();
		// vector tools snap in the drawing (grid, guides and anchors)
		if (tool.IsVector) { VectorPointerDown(at); return; }
		let p = Snap(at);
		// Alt picks a colour while painting, as in Photoshop
		if (fromCenter && (tool == .Brush || tool == .Fill || tool == .Gradient)) { Pick(p); return; }
		mModeKeys = tool.IsSelect && (constrain || fromCenter);
		mDragMode = !mModeKeys ? selectionMode : (constrain ? (fromCenter ? .Intersect : .Add) : .Subtract);
		mCopyDrag = tool == .Move && fromCenter && document.selection == null;
		switch (tool)
		{
		case .Fill:
			if (let layer = RasterLayer())
			{
				document.FloodFill(layer, (int32)Math.Floor(p.x), (int32)Math.Floor(p.y), palette.foreground, fillTolerance, fillContiguous);
				Touch();
			}
			return;
		case .MagicWand:
			document.SelectSimilar(pickMerged ? null : RasterLayer(), (int32)Math.Floor(p.x), (int32)Math.Floor(p.y), fillTolerance, fillContiguous, mDragMode);
			Touch();
			return;
		case .Picker:
			Pick(p);
			mDragging = true;
			return;
		default:
		}
		if (tool.Paints && RasterLayer() == null) return;
		if (tool == .Move && ActiveLayer == null) { status.Set("No layer is selected."); return; }
		mDragging = true;
		dragStart = dragEnd = p;
		strokePoints.Clear();
		// Shift-click paints a straight line from the end of the last stroke
		if ((tool == .Brush || tool == .Eraser) && constrain && mHasLastPoint) strokePoints.Add(mLastPoint);
		strokePoints.Add(p);
		if (tool == .Brush || tool == .Eraser)
		{
			BeginLiveStroke(ActiveLayer);
			if (LiveStroke) ExtendLiveStroke(strokePoints);
		}
	}

	public void PointerMove(ImagePoint at)
	{
		if (!Dragging) return;
		if (Transforming) { ShowTransform(mBoxStart.Drag(mBoxHandle, mBoxPress, .(at.x, at.y), constrain, fromCenter)); return; }
		if (mVectorDrag != .None) { VectorPointerMove(at); return; }
		if (mModeKeys)
		{
			if (!constrain && !fromCenter) mModeKeys = false;
			else constrain = fromCenter = false;
		}
		var p = Snap(at);
		if (constrain && (tool == .Line || tool == .Gradient)) p = Turn45(dragStart, p);
		dragEnd = p;
		switch (tool)
		{
		case .Picker: Pick(p);
		case .Move:
			var dx = (int32)Math.Round(p.x - dragStart.x), dy = (int32)Math.Round(p.y - dragStart.y);
			if (constrain) { if (Math.Abs(dx) >= Math.Abs(dy)) dy = 0; else dx = 0; }
			LiveStep(scope () =>
				{
					if (!mCopyDrag) { document.MoveSelection(ActiveLayer, dx, dy); return; }
					if (dx == 0 && dy == 0) return;
					document.History.BeginGroup();
					document.MoveSelection(document.InsertCopy(ActiveLayer, scope $"{ActiveLayer.name} copy", AboveActive), dx, dy);
					document.History.EndGroup(document);
				});
		case .Gradient:
			LiveStep(scope () => { document.DrawGradient(ActiveLayer, dragStart, dragEnd, palette.foreground, palette.background, gradientRadial); });
		default:
			if (!tool.IsStroke && tool != .Lasso) return;
			let last = strokePoints.Back;
			if ((last.x - p.x) * (last.x - p.x) + (last.y - p.y) * (last.y - p.y) < 0.25f) return;
			strokePoints.Add(p);
			if (LiveStroke) ExtendLiveStroke(.(&strokePoints[strokePoints.Count - 2], 2));
		}
	}

	/// Ends the drag and applies the tool as one undo step.
	public void PointerUp(ImagePoint at)
	{
		if (!Dragging) return;
		PointerMove(at);
		if (Transforming) { mDragging = false; return; }
		if (mVectorDrag != .None) { VectorPointerUp(); return; }
		mDragging = false;
		let layer = ActiveLayer;
		let color = palette.foreground;
		switch (tool)
		{
		case .SelectRect, .SelectEllipse:
			let rect = DragRect();
			if (rect.width <= 1 && rect.height <= 1 && mDragMode == .Replace) document.Deselect();
			else document.SelectShape(tool == .SelectRect ? ImageShape.Rectangle : ImageShape.Ellipse, rect, mDragMode);
		case .Lasso:
			if (strokePoints.Count >= 3) document.SelectPolygon(strokePoints, mDragMode);
			else if (mDragMode == .Replace) document.Deselect();
		case .Crop:
			cropRect = DragRect();
			if (cropRect.width <= 1 && cropRect.height <= 1) cropRect = default;
		case .Move:
			if (mCopyDrag && mLivePush != 0) activeLayerId = document.layers[AboveActive].id;
			KeepLive();
		case .Gradient:
			KeepLive();
		case .Brush, .Eraser:
			let live = LiveStroke;
			EndLiveStroke();
			if (tool == .Brush) document.BrushStroke(layer, strokePoints, brush, color);
			else document.EraseStroke(layer, strokePoints, brush);
			mLastPoint = strokePoints.Back;
			mHasLastPoint = true;
			strokePoints.Clear();
			if (live) { TouchRect(mStrokeRect); return; }
		case .NormalBrush:
			document.NormalBrushStroke(layer, strokePoints, brush, NormalDirection, ToolConvention);
		case .NormalEmboss:
			document.NormalEmbossStroke(layer, strokePoints, brush, embossDepth, ToolConvention);
		case .NormalBlur:
			document.NormalBlurStroke(layer, strokePoints, brush, normalBlurSigma, normalSettings.wrap);
		case .Line:
			document.DrawLine(layer, dragStart, dragEnd, lineWidth, color);
		case .Rectangle, .Ellipse:
			let rect = DragRect();
			if (!rect.IsEmpty) document.DrawShape(layer, tool == .Rectangle ? ImageShape.Rectangle : ImageShape.Ellipse, rect, shapeFilled, lineWidth, color);
		default:
		}
		strokePoints.Clear();
		Touch();
	}

	/// Drops the canvas drag in progress (a vector drag restores the drawing), and records any slider preview and
	/// Free Transform.
	public void CancelDrag()
	{
		if (LiveStroke) EndLiveStroke();
		if (mDragging && !Transforming && (tool == .Move || tool == .Gradient)) UndoLive();
		CommitTransform();
		KeepLive();
		if (mVectorDrag != .None) CancelVectorLive();
		else CommitVectorLive();
		mVectorDrag = .None;
		mDragging = false; strokePoints.Clear(); CommitOpacity();
	}

	/// The whole pixels the drag covers (start and end corners included).
	public ImageRect DragRect()
	{
		DragCorners(dragStart, dragEnd, let a, let b);
		let x0 = (int32)Math.Floor(Math.Min(a.x, b.x)), y0 = (int32)Math.Floor(Math.Min(a.y, b.y));
		let x1 = (int32)Math.Ceiling(Math.Max(a.x, b.x)), y1 = (int32)Math.Ceiling(Math.Max(a.y, b.y));
		return .(x0, y0, Math.Max(1, x1 - x0), Math.Max(1, y1 - y0));
	}

	void Pick(ImagePoint p)
	{
		uint8[4] color;
		if (document.PickColor((int32)Math.Floor(p.x), (int32)Math.Floor(p.y), pickMerged ? null : ActiveLayer, out color))
			palette.foreground = color;
	}
}
