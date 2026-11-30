using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D7c gate (part of `--image2d-test`): the vector tools and panel commands of the image editor window run headless on
/// `ImageEditorSession`. Every shape, pen, selection, point, style, group and transform edit driven as the window drives
/// it is exactly one undo step and changes the rasterized canvas; the undo walk restores both composite and vector
/// source, then save/reopen. Cancelled and no-op input, raster and unreadable layers, grid/guide/anchor snapping on an
/// offset layer and slider previews are checked. `--image2d-vector-sample <path>` saves the screenshot document.
static class ImageVectorEditorTest
{
	public static String SamplePath = new .() ~ delete _;
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D7c vector-editor: {what}"); }
	}

	/// What each undo step must bring back.
	class State
	{
		public List<uint8> composite = new .() ~ delete _;
		public String sources = new .() ~ delete _;
	}

	static State Capture(ImageEditorSession s)
	{
		let state = new State();
		s.document.Composite(state.composite);
		for (let layer in s.document.layers)
			if (layer.kind == .Vector) state.sources.AppendF("{}:{}|", layer.id, layer.vectorSource);
		return state;
	}

	static bool Same(State a, State b) => ImageDocument.SameBytes(a.composite, b.composite) && a.sources == b.sources;

	static void Step(ImageEditorSession s, List<State> states, StringView what, delegate void() command, bool changesPixels = true)
	{
		let before = s.document.History.UndoCount;
		let revision = s.Revision;
		command();
		Check(s.document.History.UndoCount == before + 1, scope $"{what} is one undo step ({s.document.History.UndoCount - before}) {s.status}");
		Check(s.Revision != revision, scope $"{what} bumps the revision");
		let state = Capture(s);
		if (changesPixels) Check(!ImageDocument.SameBytes(state.composite, states.Back.composite), scope $"{what} changes the composite");
		states.Add(state);
	}

	static void NoStep(ImageEditorSession s, StringView what, delegate void() command)
	{
		let before = Capture(s);
		defer delete before;
		let count = s.document.History.UndoCount;
		command();
		Check(s.document.History.UndoCount == count && !s.Dragging, scope $"{what} records nothing");
		let after = Capture(s);
		defer delete after;
		Check(Same(before, after), scope $"{what} leaves the picture as it was");
	}

	static void Drag(ImageEditorSession s, ImageEditorTool tool, float x0, float y0, float x1, float y1, int steps = 5)
	{
		s.SelectTool(tool);
		s.PointerDown(.(x0, y0));
		for (int k = 1; k < steps; k++)
			s.PointerMove(.(x0 + (x1 - x0) * k / steps, y0 + (y1 - y0) * k / steps));
		s.PointerUp(.(x1, y1));
	}

	static void Click(ImageEditorSession s, ImageEditorTool tool, float x, float y) { s.SelectTool(tool); s.PointerDown(.(x, y)); s.PointerUp(.(x, y)); }

	static bool Near(Vector2 a, float x, float y, float tolerance = 0.01f) => Math.Abs(a.x - x) <= tolerance && Math.Abs(a.y - y) <= tolerance;

	static bool Bounds(ImageEditorSession s, uint32 id, float x0, float y0, float x1, float y1, float tolerance = 0.01f)
	{
		let drawing = s.ActiveDrawing;
		if (drawing == null) return false;
		if (!drawing.Bounds(id, let min, let max)) return false;
		return Near(min, x0, y0, tolerance) && Near(max, x1, y1, tolerance);
	}

	static Vector2 Anchor(ImageEditorSession s, uint32 id, int index)
	{
		let drawing = s.ActiveDrawing;
		return drawing.WorldTransform(id).Apply(drawing.Find(id).points[index].position);
	}

	static uint32 Selected(ImageEditorSession s) => s.vectorSelection.Count == 1 ? s.vectorSelection[0] : 0;

	static void Setup(ImageEditorSession s)
	{
		s.zoom = 4;
		s.snapToGrid = false;
		s.snapToPoints = false;
	}

	/// Shapes, selection, grouping and transforms on one vector layer; returns the layer.
	static void Objects(ImageEditorSession s, List<State> states)
	{
		Check(s.New(96, 64), "new 96x64");
		Setup(s);
		states.Add(Capture(s));
		Step(s, states, "add vector layer", scope () => { s.AddVectorLayer(); }, false);
		Check(s.ActiveLayer.kind == .Vector && s.ActiveDrawing != null && s.ActiveDrawing.nodes.IsEmpty, "new vector layer is an empty readable drawing");
		s.MatchToolToLayer();
		Check(s.tool == .SelectObject, "vector layer switches to a vector tool");

		Step(s, states, "rectangle shape", scope () => Drag(s, .ShapeRectangle, 8, 8, 32, 28));
		let rect = Selected(s);
		Check(rect != 0 && Bounds(s, rect, 8, 8, 32, 28), "rectangle spans the drag and is selected");
		Check(s.document.CompositePixel(20, 18) == s.vectorStyle.fillColor, "rectangle fill reaches the canvas");
		Step(s, states, "ellipse shape", scope () => Drag(s, .ShapeEllipse, 64, 32, 40, 8));
		let ellipse = Selected(s);
		Check(Bounds(s, ellipse, 40, 8, 64, 32), "ellipse spans a backwards drag");
		s.polygonSides = 6;
		Step(s, states, "polygon shape", scope () => Drag(s, .ShapePolygon, 80, 20, 80, 32));
		let polygon = Selected(s);
		Check(s.ActiveDrawing.Find(polygon).points.Count == 6 && Near(Anchor(s, polygon, 0), 80, 8), "hexagon is centred on the press");
		s.starRatio = 0.5f; s.polygonSides = 5;
		Step(s, states, "star shape", scope () => Drag(s, .ShapePolygon, 20, 48, 20, 60));
		let star = Selected(s);
		Check(s.ActiveDrawing.Find(star).points.Count == 10 && s.ActiveDrawing.Find(star).name.StartsWith("Star"), "star has two points per tip");
		Step(s, states, "line shape", scope () => Drag(s, .ShapeLine, 40, 40, 70, 56));
		let line = Selected(s);
		Check(!s.ActiveDrawing.Find(line).closed && !s.ActiveDrawing.Find(line).style.fill && s.vectorStyle.fill, "line is open and stroked only");
		NoStep(s, "a click with a shape tool", scope () => Click(s, .ShapeRectangle, 50, 50));
		NoStep(s, "a flat rectangle", scope () => Drag(s, .ShapeRectangle, 50, 50, 60, 50));

		// selection
		NoStep(s, "selecting an object", scope () => Click(s, .SelectObject, 20, 18));
		Check(Selected(s) == rect, "click selects the object under the pointer");
		NoStep(s, "clicking empty canvas", scope () => Click(s, .SelectObject, 2, 62));
		Check(s.vectorSelection.IsEmpty, "empty click clears the selection");
		Step(s, states, "move object", scope () => Drag(s, .SelectObject, 20, 18, 24, 22));
		Check(Selected(s) == rect && Bounds(s, rect, 12, 12, 36, 32), "drag moves the object by the pointer delta");
		Click(s, .SelectObject, 24, 22);
		s.extendSelection = true;
		Click(s, .SelectObject, 52, 20);
		Check(s.vectorSelection.Count == 2, "shift adds to the selection");
		Click(s, .SelectObject, 52, 20);
		Check(Selected(s) == rect, "shift removes from the selection");
		Click(s, .SelectObject, 52, 20);
		s.extendSelection = false;
		Step(s, states, "group", scope () => { s.GroupSelection(); }, false);
		let group = Selected(s);
		Check(group != 0 && s.ActiveDrawing.Find(group).kind == .Group && s.ActiveDrawing.Find(group).children.Count == 2, "group holds both and is selected");
		Check(ImageDocument.SameBytes(states.Back.composite, states[states.Count - 2].composite), "grouping neighbours keeps the picture");
		s.vectorSelection.Clear();
		Click(s, .SelectObject, 24, 22);
		Check(Selected(s) == group, "click selects the group");
		s.editModifier = true;
		s.vectorSelection.Clear();
		Click(s, .SelectObject, 24, 22);
		Check(Selected(s) == rect, "ctrl click selects the path inside it");
		s.editModifier = false;

		// transforms of a group and of a path inside it
		s.SelectNode(group);
		Check(Bounds(s, group, 12, 8, 64, 32), "group bounds");
		Step(s, states, "rotate group", scope () => { s.RotateSelection(90); });
		Check(Bounds(s, group, 26, -6, 50, 46), "rotation keeps the bounds centre");
		s.editModifier = true;
		// the rectangle now spans x 26..46, y -6..18
		s.vectorSelection.Clear();
		Step(s, states, "move a path inside a rotated group", scope () => Drag(s, .SelectObject, 40, 6, 36, 9));
		Check(Selected(s) == rect && Bounds(s, rect, 22, -3, 42, 21), "nested move follows the pointer");
		s.editModifier = false;
		s.SelectNode(group);
		Check(s.SelectionBounds(let low, let high), "selection bounds");
		let centre = (low + high) * 0.5f;
		Step(s, states, "scale", scope () => { s.ScaleSelection(1.25f, 1.25f); });
		Check(s.SelectionBounds(let big, let bigHigh) && Near((big + bigHigh) * 0.5f, centre.x, centre.y, 0.05f) &&
			Math.Abs((bigHigh.x - big.x) - (high.x - low.x) * 1.25f) < 0.05f, "scale about the centre");
		Step(s, states, "flip", scope () => { s.ScaleSelection(-1, 1); });
		NoStep(s, "zero scale", scope () => { Check(!s.ScaleSelection(0, 1), "zero scale refused"); });
		Step(s, states, "translate", scope () => { s.TranslateSelection(0, 6); });
		Step(s, states, "ungroup", scope () => { s.UngroupSelection(); }, false);
		Check(ImageDocument.SameBytes(states.Back.composite, states[states.Count - 2].composite), "ungroup keeps the picture");
		Check(s.vectorSelection.Count == 2 && s.ActiveDrawing.Find(group) == null, "children are selected");
		NoStep(s, "ungroup without a group", scope () => { Check(!s.UngroupSelection(), "ungroup refused"); });
		NoStep(s, "group of nothing", scope () => { s.vectorSelection.Clear(); Check(!s.GroupSelection(), "group refused"); });

		// style panel
		s.SelectNode(polygon);
		Step(s, states, "fill off", scope () => { s.SetVectorStyle(scope (style) => { style.fill = false; }); });
		Check(!s.ShownStyle.fill && s.ActiveDrawing.Find(star).style.fill, "style applies to the selection only");
		NoStep(s, "same style again", scope () => { s.SetVectorStyle(scope (style) => { style.fill = false; }); });
		Step(s, states, "stroke width slider", scope () =>
			{
				let undo = s.document.History.UndoCount;
				for (let width in float[3](3, 4, 5))
					s.PreviewVectorStyle(scope (style) => { style.strokeWidth = width; });
				Check(s.document.History.UndoCount == undo && s.ShownStyle.strokeWidth == 5, "slider preview shows without a step");
				s.CommitVectorStyle();
			});
		Step(s, states, "join", scope () => { s.SetVectorStyle(scope (style) => { style.join = .Round; }); });
		Step(s, states, "stroke colour", scope () => { s.SetVectorStyle(scope (style) => { style.strokeColor = .(230, 57, 70, 255); }); });
		s.SelectNode(line);
		Step(s, states, "cap", scope () => { s.SetVectorStyle(scope (style) => { style.cap = .Round; style.strokeWidth = 6; }); });
		NoStep(s, "a style with nothing selected", scope () =>
			{
				s.vectorSelection.Clear();
				s.SetVectorStyle(scope (style) => { style.strokeWidth = 2; style.cap = .Butt; style.join = .Miter; style.fill = true; });
			});
		Check(s.vectorStyle.fill && s.vectorStyle.strokeWidth == 2, "it sets the style of new paths");

		s.SelectNode(star);
		Step(s, states, "delete object", scope () => { s.DeleteVectorSelected(); });
		Check(s.ActiveDrawing.Find(star) == null && s.vectorSelection.IsEmpty, "deleted and deselected");
	}

	/// Anchor, handle and pen editing on a second vector layer.
	static void Points(ImageEditorSession s, List<State> states)
	{
		Step(s, states, "add second vector layer", scope () => { s.AddVectorLayer(); }, false);
		Check(s.vectorSelection.IsEmpty && s.selectedPoint == -1, "a new layer has no selection");
		s.vectorStyle.strokeWidth = 3;
		Step(s, states, "line to edit", scope () => Drag(s, .ShapeLine, 40, 40, 70, 56));
		let line = Selected(s);
		s.vectorSelection.Clear();
		NoStep(s, "selecting an anchor", scope () => Click(s, .EditPoints, 70, 56));
		Check(Selected(s) == line && s.selectedPoint == 1, "anchor and path selected");
		Step(s, states, "drag anchor", scope () => Drag(s, .EditPoints, 70, 56, 76, 50));
		Check(Near(Anchor(s, line, 1), 76, 50), "anchor lands at the pointer");
		s.editModifier = true;
		Step(s, states, "insert point on the curve", scope () => Click(s, .EditPoints, 58, 45), false);
		s.editModifier = false;
		Check(s.ActiveDrawing.Find(line).points.Count == 3 && s.selectedPoint == 1 && Near(Anchor(s, line, 1), 58, 45, 0.1f), "inserted anchor selected");
		Step(s, states, "drag inserted anchor", scope () => Drag(s, .EditPoints, 58, 45, 52, 58));
		Check(s.ActiveDrawing.Find(line).points[1].kind == .Smooth, "a split point is smooth");
		Step(s, states, "corner point", scope () => { s.SetSelectedPointKind(.Corner); }, false);
		Step(s, states, "smooth point", scope () => { s.SetSelectedPointKind(.Smooth); }, false);
		NoStep(s, "same point kind", scope () => { s.SetSelectedPointKind(.Smooth); });
		let point = s.ActiveDrawing.Find(line).points[1];
		let end = Anchor(s, line, 1) + point.handleOut;
		Step(s, states, "drag handle", scope () => Drag(s, .EditPoints, end.x, end.y, end.x + 2, end.y - 14));
		let bent = s.ActiveDrawing.Find(line).points[1];
		Check(Near(bent.position + bent.handleOut, end.x + 2, end.y - 14, 0.05f), "handle end follows the pointer");
		Check(Math.Abs(bent.handleIn.x * bent.handleOut.y - bent.handleIn.y * bent.handleOut.x) < 0.05f, "smooth handles stay in line");
		Step(s, states, "split after the selected anchor", scope () => { s.InsertPointAfterSelected(); }, false);
		Check(s.ActiveDrawing.Find(line).points.Count == 4 && s.selectedPoint == 2, "split selects the new anchor");
		Step(s, states, "point position field", scope () => { s.SetSelectedPointPosition(.(70, 62)); });
		Step(s, states, "close path", scope () => { s.SetSelectedClosed(true); });
		NoStep(s, "closing a closed path", scope () => { s.SetSelectedClosed(true); });
		Step(s, states, "delete point", scope () => { s.DeleteVectorSelected(); });
		Check(s.ActiveDrawing.Find(line).points.Count == 3 && Selected(s) == line && s.selectedPoint >= 0, "path stays selected");
		s.editModifier = true;
		Step(s, states, "pull handles from an anchor", scope () => Drag(s, .EditPoints, 40, 40, 52, 36));
		s.editModifier = false;
		let pulled = s.ActiveDrawing.Find(line).points[0];
		Check(pulled.kind == .Symmetric && Near(pulled.handleOut, 12, -4) && Near(pulled.handleIn, -12, 4), "symmetric handles");

		// a corner without handles gets a pair along its neighbours when made smooth
		Step(s, states, "rectangle to smooth", scope () => Drag(s, .ShapeRectangle, 60, 6, 76, 22));
		let square = Selected(s);
		s.SelectPoint(square, 1);
		Step(s, states, "smooth a bare corner", scope () => { s.SetSelectedPointKind(.Smooth); });
		let corner = s.ActiveDrawing.Find(square).points[1];
		Check(corner.kind == .Smooth && Near(corner.handleOut, 16.0f / 6, 16.0f / 6) && Near(corner.handleIn, -16.0f / 6, -16.0f / 6), "smoothing gives handles");

		// pen
		Step(s, states, "pen first point", scope () => Click(s, .Pen, 8, 6), false);
		let pen = s.penPath;
		Check(pen != 0 && Selected(s) == pen, "pen path started");
		Step(s, states, "pen corner", scope () => Click(s, .Pen, 34, 6));
		Step(s, states, "pen smooth point", scope () => Drag(s, .Pen, 34, 28, 26, 28));
		let smooth = s.ActiveDrawing.Find(pen).points[2];
		Check(smooth.kind == .Symmetric && Near(smooth.handleOut, -8, 0) && Near(smooth.handleIn, 8, 0), "pen drag pulls handles");
		Check(s.Undo() && s.penPath == pen && s.ActiveDrawing.Find(pen).points.Count == 2, "undo keeps the pen on its path");
		Check(s.Redo() && s.ActiveDrawing.Find(pen).points.Count == 3, "redo");
		Step(s, states, "pen close", scope () => Click(s, .Pen, 8.5f, 6.2f));
		Check(s.ActiveDrawing.Find(pen).closed && s.ActiveDrawing.Find(pen).points.Count == 3 && s.penPath == 0, "clicking the first anchor closes");
		Step(s, states, "pen new path", scope () => Click(s, .Pen, 80, 10), false);
		let second = s.penPath;
		NoStep(s, "finishing the pen", scope () => s.FinishPen());
		Check(second != 0 && second != pen && s.penPath == 0, "a new path after closing");
		Step(s, states, "pen after finish", scope () => Click(s, .Pen, 90, 30), false);
		let third = s.penPath;
		Check(third != second, "finish ends the path");
		s.SelectTool(.EditPoints);
		Check(s.penPath == 0, "leaving the pen ends its path");
		s.SelectPoint(third, 0);
		Step(s, states, "deleting a lone point removes its path", scope () => { s.DeleteVectorSelected(); }, false);
		Check(s.ActiveDrawing.Find(third) == null, "path removed");
	}

	static void CancelAndRefusals(ImageEditorSession s, List<State> states)
	{
		NoStep(s, "cancelled shape", scope () =>
			{
				s.SelectTool(.ShapeEllipse);
				s.PointerDown(.(10, 40)); s.PointerMove(.(30, 60));
				let live = Capture(s);
				Check(!Same(live, states.Back), "shape preview shows on the canvas");
				delete live;
				s.CancelDrag();
			});
		NoStep(s, "cancelled pen point", scope () =>
			{
				s.SelectTool(.Pen);
				s.PointerDown(.(10, 40));
				s.CancelDrag();
			});
		Check(s.penPath == 0 || s.ActiveDrawing.Find(s.penPath) != null, "no dangling pen path");
		NoStep(s, "drag that returns to its start", scope () =>
			{
				s.SelectTool(.SelectObject);
				let pen = s.ActiveDrawing.nodes.Back.id;
				let at = Anchor(s, pen, 0);
				s.PointerDown(.(at.x, at.y)); s.PointerMove(.(at.x + 9, at.y)); s.PointerUp(.(at.x, at.y));
			});
		NoStep(s, "undo during a drag cancels it first", scope () =>
			{
				s.SelectTool(.ShapeRectangle);
				s.PointerDown(.(10, 40)); s.PointerMove(.(30, 60));
				s.Undo(); s.Redo();
			});
		// raster layer
		let vector = s.activeLayerId;
		s.activeLayerId = s.document.layers[0].id;
		NoStep(s, "vector tool on a raster layer", scope () => Drag(s, .Pen, 4, 4, 20, 20));
		Check(s.status.Contains("raster") && s.ActiveDrawing == null, "raster layer refusal says why");
		NoStep(s, "vector command on a raster layer", scope () => { Check(!s.TranslateSelection(1, 1) && !s.DeleteNodes(), "refused"); });
		s.MatchToolToLayer();
		Check(s.tool == .Brush, "raster layer switches back to the brush");
		s.activeLayerId = vector;
		// a source this engine cannot read stays untouched
		let foreign = scope ImageEditorSession();
		foreign.New(32, 32);
		foreign.document.AddVectorLayer("Foreign", "M 0 0 L 10 10");
		foreign.activeLayerId = foreign.document.layers.Back.id;
		NoStep(foreign, "vector tool on an unreadable layer", scope () => Drag(foreign, .ShapeRectangle, 4, 4, 20, 20));
		Check(foreign.status.Contains("cannot be edited") && foreign.ActiveLayer.vectorSource == "M 0 0 L 10 10", "unreadable source kept");
		s.SyncVectorSelection();
	}

	/// Grid, guide and anchor snapping on a layer offset from the canvas.
	static void Snapping()
	{
		let s = scope ImageEditorSession();
		s.New(96, 64);
		Setup(s);
		s.AddVectorLayer();
		s.ActiveLayer.x = 3; s.ActiveLayer.y = 5;
		s.snapToGrid = true; s.gridSize = 8;
		Click(s, .Pen, 17.4f, 9.2f);
		let path = s.penPath;
		Check(path != 0 && Near(Anchor(s, path, 0), 13, 3), "grid snaps to canvas pixels on an offset layer");
		Click(s, .Pen, 36, 28);
		Check(Near(Anchor(s, path, 1), 33, 23), "outside the reach nothing snaps");
		s.snapToGrid = false;
		s.AddGuide(true, 50); s.AddGuide(false, 40);
		Click(s, .Pen, 49, 41);
		Check(Near(Anchor(s, path, 2), 47, 35), "guides snap");
		s.snapToGuides = false;
		Click(s, .Pen, 61, 41);
		Check(Near(Anchor(s, path, 3), 58, 36), "guide snapping off");
		s.FinishPen();
		s.snapToGuides = true;
		s.snapToPoints = true;
		Click(s, .Pen, 17, 9);
		Check(Near(Anchor(s, s.penPath, 0), 13, 3), "anchors snap to anchors");
		s.FinishPen();
		s.snapToPoints = false;
		// moving an object snaps its top left corner to the grid
		Drag(s, .ShapeRectangle, 70, 12, 82, 24);
		let rect = Selected(s);
		s.snapToGrid = true; s.snapToGuides = false;
		Drag(s, .SelectObject, 76, 18, 79, 21);
		Check(Bounds(s, rect, 69, 11, 81, 23), "moved corner lands on the grid (canvas 72, 16)");
	}

	static void UndoWalk(ImageEditorSession s, List<State> states)
	{
		for (int i = states.Count - 1; i > 0; i--)
		{
			Check(s.Undo(), "undo step available");
			let state = Capture(s);
			Check(Same(state, states[i - 1]), scope $"undo of step {i} restores picture and drawing");
			delete state;
		}
		Check(!s.Undo(), "history matches the steps");
		while (s.Redo()) {}
		let state = Capture(s);
		Check(Same(state, states.Back), "redo all");
		delete state;
	}

	/// The windowed screenshot document: one painted background and one vector layer.
	static bool SaveSample(StringView path, String error)
	{
		let s = scope ImageEditorSession();
		s.New(160, 112);
		s.palette.foreground = .(240, 236, 220, 255);
		Click(s, .Fill, 1, 1);
		s.RenameLayer(s.activeLayerId, "Background");
		Setup(s);
		s.AddVectorLayer();
		s.RenameLayer(s.activeLayerId, "Badge");
		s.vectorStyle.fillColor = .(233, 196, 106, 255); s.vectorStyle.strokeWidth = 3; s.vectorStyle.join = .Round;
		s.polygonSides = 8; s.starRatio = 0.72f;
		Drag(s, .ShapePolygon, 48, 52, 48, 12);
		s.vectorStyle.fillColor = .(42, 157, 143, 255);
		Drag(s, .ShapeEllipse, 28, 32, 68, 72);
		s.cornerRadius = 8; s.vectorStyle.fillColor = .(244, 162, 97, 200);
		Drag(s, .ShapeRectangle, 96, 18, 144, 52);
		// a curved blade drawn with the pen
		s.vectorStyle.fillColor = .(69, 123, 157, 255); s.vectorStyle.strokeWidth = 2;
		Click(s, .Pen, 92, 92);
		Drag(s, .Pen, 116, 68, 132, 66);
		Drag(s, .Pen, 148, 94, 144, 106);
		Drag(s, .Pen, 118, 88, 106, 86);
		Click(s, .Pen, 92, 92);
		return s.SaveAs(path, error);
	}

	public static int Run(StringView dir)
	{
		sFailed = 0; sChecks = 0;
		let s = scope ImageEditorSession();
		let states = new List<State>();
		defer { DeleteContainerAndItems!(states); }
		Objects(s, states);
		Points(s, states);
		CancelAndRefusals(s, states);
		UndoWalk(s, states);
		let file = scope String()..AppendF("{}/vector-editor", dir);
		let error = scope String();
		Check(s.SaveAs(file, error) && !s.document.IsDirty, scope $"save ({error})");
		let reopened = scope ImageEditorSession();
		Check(reopened.Open(s.path, error..Clear()), scope $"reopen ({error})");
		let state = Capture(reopened);
		Check(Same(state, states.Back), "reopened drawing and picture match");
		delete state;
		Snapping();
		if (!SamplePath.IsEmpty)
			Check(SaveSample(SamplePath, error..Clear()), scope $"vector sample saved to {SamplePath} ({error})");
		Console.WriteLine(scope $"D7c vector-editor: {states.Count - 1} undo steps, {sChecks} checks");
		Console.WriteLine(scope $"D7c vector-editor RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
