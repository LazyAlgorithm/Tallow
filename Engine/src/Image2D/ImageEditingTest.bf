using System;
using System.Collections;

namespace Tallow;

/// Part of `--image2d-test`: the commands of `ImageEditing.bf`, driven through `ImageEditorSession` as the window does.
/// Every command is one undo step that undoes and redoes exactly, live previews leave what the recorded step leaves,
/// and the partly redrawn canvas always equals a full composite.
static class ImageEditingTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: image-editing: {what}"); }
	}

	static void Bytes(ImageEditorSession s, List<uint8> output)
	{
		s.document.Serialize(output..Clear());
		// not part of the undo history: the next layer ID (bytes 16-19) and the checksum over it
		output.RemoveRange(output.Count - 4, 4);
		output.RemoveRange(16, 4);
		if (s.document.selection != null) output.AddRange(s.document.selection);
	}

	/// `command` records `steps` undo steps; undoing them restores the document byte for byte, and so does redoing.
	static void Step(ImageEditorSession s, StringView what, delegate void() command, int steps = 1)
	{
		let before = scope List<uint8>(), after = scope List<uint8>(), now = scope List<uint8>();
		Bytes(s, before);
		let count = s.document.History.UndoCount;
		command();
		Check(s.document.History.UndoCount == count + steps, scope $"{what} is {steps} undo step(s) ({s.document.History.UndoCount - count}) {s.status}");
		Bytes(s, after);
		if (steps == 0) { Check(ImageDocument.SameBytes(before, after), scope $"{what} changes nothing"); return; }
		Check(!ImageDocument.SameBytes(before, after), scope $"{what} changes the document");
		let active = s.activeLayerId;
		for (int i < steps) s.document.History.Undo(s.document);
		Bytes(s, now);
		Check(ImageDocument.SameBytes(before, now), scope $"undo of {what} is exact");
		for (int i < steps) s.document.History.Redo(s.document);
		Bytes(s, now);
		Check(ImageDocument.SameBytes(after, now), scope $"redo of {what} is exact");
		s.activeLayerId = active;
	}

	static uint8[4] Pixel(ImageEditorSession s, int32 x, int32 y) => s.document.CompositePixel(x, y);
	static bool Near(uint8[4] c, int r, int g, int b, int a, int tolerance = 1) =>
		Math.Abs((int)c[0] - r) <= tolerance && Math.Abs((int)c[1] - g) <= tolerance && Math.Abs((int)c[2] - b) <= tolerance && Math.Abs((int)c[3] - a) <= tolerance;

	static void Drag(ImageEditorSession s, ImageEditorTool tool, float x0, float y0, float x1, float y1, bool shift = false, bool alt = false)
	{
		if (!s.Transforming) s.SelectTool(tool);
		// the window sets the keys every frame
		void Keys() { s.constrain = shift; s.fromCenter = alt; }
		Keys(); s.PointerDown(.(x0, y0));
		for (int k = 1; k < 5; k++) { Keys(); s.PointerMove(.(x0 + (x1 - x0) * k / 5, y0 + (y1 - y0) * k / 5)); }
		Keys(); s.PointerUp(.(x1, y1));
		s.constrain = s.fromCenter = false;
	}

	static void Fresh(ImageEditorSession s, uint8[4] fill)
	{
		s.New(64, 48, fill);
		s.zoom = 4; s.snapToPoints = false;
		s.selectionMode = .Replace;
	}

	static void Selections(ImageEditorSession s)
	{
		Fresh(s, .(255, 255, 255, 255));
		Step(s, "lasso", scope () =>
			{
				s.SelectTool(.Lasso);
				s.PointerDown(.(10, 10)); s.PointerMove(.(30, 10)); s.PointerMove(.(30, 30)); s.PointerUp(.(10, 30));
			});
		Check(s.document.SelectionAt(20, 20) == 1 && s.document.SelectionAt(5, 20) == 0 && s.document.SelectionAt(29, 29) == 1 && s.document.SelectionAt(30, 20) == 0,
			"lasso covers its square exactly");
		Step(s, "Alt marquee", scope () => Drag(s, .SelectRect, 15, 15, 20, 20, false, true));
		Check(s.document.SelectionAt(17, 17) == 0 && s.document.SelectionAt(25, 25) == 1, "Alt subtracts from the selection");
		Step(s, "Shift marquee", scope () => Drag(s, .SelectRect, 40, 10, 50, 14, true));
		Check(s.document.SelectionAt(45, 12) == 1 && s.document.SelectionAt(45, 18) == 0 && s.document.SelectionAt(25, 25) == 1, "Shift adds, without squaring the marquee");
		Step(s, "clear", scope () => { s.DeleteSelected(); });
		Check(Pixel(s, 25, 25)[3] == 0 && Pixel(s, 17, 17)[3] == 255, "Delete clears the selected pixels only");
		s.pickMerged = true; s.fillTolerance = 0; s.fillContiguous = true;
		Step(s, "wand", scope () => { s.SelectTool(.MagicWand); s.PointerDown(.(17, 17)); s.PointerUp(.(17, 17)); });
		Check(s.document.SelectionAt(17, 17) == 1 && s.document.SelectionAt(2, 2) == 0, "wand stays inside its island");
		s.fillContiguous = false;
		Step(s, "global wand", scope () => { s.PointerDown(.(17, 17)); s.PointerUp(.(17, 17)); });
		Check(s.document.SelectionAt(2, 2) == 1 && s.document.SelectionAt(25, 25) == 0, "wand without Contiguous takes every match");
		s.fillContiguous = true;
	}

	static void Painting(ImageEditorSession s)
	{
		Fresh(s, .(200, 200, 200, 255));
		s.palette.foreground = .(20, 60, 220, 180);
		s.brush = .(4, 0.4f, 0.7f);
		s.document.SelectRect(.(0, 0, 40, 48));
		// a canvas kept up to date only through TakeDirty
		let canvas = scope List<uint8>(), full = scope List<uint8>(), live = scope List<uint8>();
		s.document.Composite(canvas); s.TakeDirty();
		void Refresh() { s.document.CompositeScaled(canvas, 64, 48, null, -1, 0, s.TakeDirty()); }
		for (let tool in ImageEditorTool[2](.Brush, .Eraser))
		{
			let count = s.document.History.UndoCount;
			s.SelectTool(tool);
			s.PointerDown(.(5, 5));
			for (int k = 1; k < 12; k++) { s.PointerMove(.(5 + k * 4, 5 + (k * 7) % 30)); Refresh(); }
			s.document.Composite(full);
			Check(ImageDocument.SameBytes(canvas, full), scope $"{tool} redraws only what it painted, correctly");
			Check(s.LiveStroke && s.document.History.UndoCount == count, scope $"{tool} shows before it is recorded");
			live.Clear(); live.AddRange(full);
			let last = s.strokePoints.Back;
			s.PointerUp(last); Refresh();
			s.document.Composite(full);
			Check(ImageDocument.SameBytes(live, full) && ImageDocument.SameBytes(canvas, full), scope $"the recorded {tool} stroke is the one shown");
			Check(s.document.History.UndoCount == count + 1, scope $"{tool} stroke is one step");
		}
		Step(s, "cancelled stroke", scope () => { s.SelectTool(.Brush); s.PointerDown(.(9, 9)); s.PointerMove(.(30, 30)); s.CancelDrag(); }, 0);
		s.document.Deselect();
		s.palette.foreground = .(255, 0, 0, 255); s.brush = .(2);
		s.PointerDown(.(5, 40)); s.PointerUp(.(5, 40));
		Step(s, "Shift-click line", scope () => { s.constrain = true; s.PointerDown(.(55, 40)); s.PointerUp(.(55, 40)); s.constrain = false; });
		Check(Near(Pixel(s, 30, 40), 255, 0, 0, 255), "Shift-click joins the last stroke with a straight line");
		s.palette.foreground = .(0, 0, 0, 255); s.palette.background = .(255, 255, 255, 255);
		Step(s, "gradient", scope () => Drag(s, .Gradient, 0, 24, 64, 26, true));
		Check(Near(Pixel(s, 0, 5), 2, 2, 2, 255, 3) && Near(Pixel(s, 32, 45), 128, 128, 128, 255, 4) && Near(Pixel(s, 63, 5), 253, 253, 253, 255, 3), "Shift keeps the gradient level");
		Step(s, "undone gradient drag", scope () => { s.SelectTool(.Gradient); s.PointerDown(.(0, 0)); s.PointerMove(.(20, 20)); s.CancelDrag(); }, 0);
	}

	static void Adjustments(ImageEditorSession s)
	{
		Fresh(s, .(200, 100, 50, 255));
		Step(s, "invert", scope () => s.AdjustNow(.Invert));
		Check(Near(Pixel(s, 5, 5), 55, 155, 205, 255), "invert"); s.Undo();
		Step(s, "hue preview then keep", scope () =>
			{
				s.BeginAdjust(.HueSaturation);
				for (int k = 1; k <= 4; k++) { s.adjust.hue = k * 30; s.PreviewAdjust(); }
				s.EndAdjust(true);
			});
		Check(Near(Pixel(s, 5, 5), 50, 200, 100, 255), "hue +120 turns red to green"); s.Undo();
		Step(s, "adjustment cancel", scope () => { s.BeginAdjust(.Levels); s.adjust.black = 0.5f; s.PreviewAdjust(); s.EndAdjust(false); }, 0);
		Check(!s.document.History.CanRedo, "a cancelled preview cannot be redone");
		s.BeginAdjust(.Levels); s.adjust.black = 50 / 255.0f; s.adjust.white = 200 / 255.0f; s.PreviewAdjust(); s.EndAdjust(true);
		Check(Near(Pixel(s, 5, 5), 255, 85, 0, 255), "levels stretch the range"); s.Undo();
		s.BeginAdjust(.BrightnessContrast); s.adjust.brightness = 0.2f; s.PreviewAdjust(); s.EndAdjust(true);
		Check(Near(Pixel(s, 5, 5), 251, 151, 101, 255), "brightness"); s.Undo();
		s.document.SelectRect(.(0, 0, 32, 48)); s.palette.foreground = .(0, 0, 0, 255); s.FillSelection(); s.Deselect();
		s.BeginAdjust(.GaussianBlur); s.adjust.blur = 3; s.PreviewAdjust(); s.EndAdjust(true);
		Check(Near(Pixel(s, 0, 5), 0, 0, 0, 255) && Near(Pixel(s, 63, 5), 200, 100, 50, 255) && Near(Pixel(s, 31, 24), 88, 44, 22, 255, 14), "blur softens the edge and nothing far from it");
	}

	static void Layers(ImageEditorSession s)
	{
		Fresh(s, .(0, 0, 0, 0));
		s.document.FillRect(s.ActiveLayer, .(10, 10, 20, 10), .(255, 0, 0, 255));
		let first = s.activeLayerId;
		s.document.SelectRect(.(10, 10, 5, 10));
		Step(s, "copy + paste", scope () => { s.Copy(); s.Paste(); });
		Check(s.ActiveLayer.Bounds.width == 5 && s.ActiveLayer.x == 10 && s.document.selection == null && s.activeLayerId != first, "paste makes a layer in place");
		Step(s, "nudge", scope () => { s.SelectTool(.Move); s.Nudge(30, 0); });
		Check(Pixel(s, 42, 12)[0] == 255 && Pixel(s, 11, 12)[0] == 255, "nudge moves the pasted copy only");
		Step(s, "Alt-move", scope () => Drag(s, .Move, 42, 12, 42, 32, true, true));
		Check(s.document.layers.Count == 3 && Pixel(s, 42, 32)[0] == 255 && Pixel(s, 42, 12)[0] == 255 && s.document.IndexOf(s.activeLayerId) == 2, "Alt-drag copies the layer and picks the copy");
		let before = scope List<uint8>(), after = scope List<uint8>();
		s.document.Composite(before);
		Step(s, "merge down", scope () => { s.MergeDown(); });
		Step(s, "flatten", scope () => { s.FlattenImage(); });
		s.document.Composite(after);
		Check(s.document.layers.Count == 1 && ImageDocument.SameBytes(before, after), "merging keeps the picture");
		Step(s, "duplicate layer", scope () => { s.DuplicateActive(); });
		Check(s.document.layers.Count == 2 && s.ActiveLayer.name.EndsWith("copy"), "duplicate");
		s.RemoveActiveLayer();
		s.document.SelectRect(.(10, 10, 5, 5));
		Step(s, "layer via copy", scope () => { s.DuplicateActive(); });
		Check(s.ActiveLayer.Bounds.width == 5 && s.ActiveLayer.Bounds.height == 5, "Ctrl+J takes the selection");
		Step(s, "crop", scope () => { Drag(s, .Crop, 8, 8, 40, 24); Check(s.document.width == 64, "crop waits for Enter"); s.ApplyCrop(); });
		Check(s.document.width == 32 && s.document.height == 16 && Pixel(s, 2, 2)[0] == 255, "crop");
		// every blend mode stays in range and Normal-equivalent cases hold
		s.New(1, 1, .(128, 128, 128, 255));
		s.AddLayer(); s.document.FillRect(s.ActiveLayer, .(0, 0, 1, 1), .(64, 128, 255, 255));
		int[?] expected = .(64, 32, 160, 192, 64, 128, 64, 64, 96, 171, 0, 64, 128);
		for (int mode < (int)ImageBlendMode.Count)
		{
			s.SetBlend(s.activeLayerId, (ImageBlendMode)mode);
			Check(Math.Abs(Pixel(s, 0, 0)[0] - expected[mode]) <= 1, scope $"{(ImageBlendMode)mode} of 64 on 128 is {Pixel(s, 0, 0)[0]}");
		}
	}

	static void Transforms(ImageEditorSession s)
	{
		Fresh(s, .(0, 0, 0, 0));
		s.document.FillRect(s.ActiveLayer, .(10, 10, 10, 10), .(0, 255, 0, 255));
		Step(s, "free transform scale", scope () =>
			{
				Check(s.BeginTransform() && s.TransformBox.min.x == 10 && s.TransformBox.max.y == 20, "the box fits the visible pixels");
				Drag(s, .Move, 20, 20, 30, 40);
				s.CommitTransform();
			});
		Check(Pixel(s, 28, 38)[3] == 255 && Pixel(s, 32, 15)[3] == 0 && Pixel(s, 8, 8)[3] == 0, "the corner handle scales to where it was dropped");
		s.Undo();
		Step(s, "free transform, moved twice then turned", scope () =>
			{
				s.BeginTransform();
				Drag(s, .Move, 15, 15, 25, 15);
				Drag(s, .Move, 25, 15, 35, 25);
				Drag(s, .Move, 50, 25, 50, 26, true); // outside: rotates, Shift snaps back to 0
				s.CommitTransform();
			});
		Check(Near(Pixel(s, 30, 20), 0, 255, 0, 255) && Near(Pixel(s, 39, 29), 0, 255, 0, 255) && Pixel(s, 29, 20)[3] == 0, "moving stays on whole pixels");
		Step(s, "cancelled transform", scope () => { s.BeginTransform(); Drag(s, .Move, 40, 30, 50, 40); s.CancelTransform(); }, 0);
		s.BeginTransform(); Drag(s, .Move, 40, 30, 50, 40);
		let count = s.document.History.UndoCount;
		s.Undo();
		Check(!s.Transforming && s.document.History.UndoCount == count - 1, "undo during a transform only drops the transform");
	}

	static void Vectors(ImageEditorSession s)
	{
		Fresh(s, .(0, 0, 0, 0));
		s.AddVectorLayer();
		Vector2 min, max;
		Step(s, "square from the centre", scope () => Drag(s, .ShapeRectangle, 20, 20, 26, 23, true, true));
		s.SelectionBounds(out min, out max);
		Check(min.x == 14 && min.y == 14 && max.x == 26 && max.y == 26, "Shift+Alt draws a centred square");
		let square = s.vectorSelection[0];
		Step(s, "scale handle", scope () => Drag(s, .SelectObject, 26, 26, 32, 32));
		s.SelectionBounds(out min, out max);
		Check(min.x == 14 && Math.Abs(max.x - 32) < 0.01f && Math.Abs(max.y - 32) < 0.01f, "corner handle scales about the other corner");
		Step(s, "rotate handle", scope () => Drag(s, .SelectObject, 34, 34, 34, 12, true));
		s.SelectionBounds(out min, out max);
		Check(Math.Abs((max.x - min.x) - 18) < 0.01f && Math.Abs((min.x + max.x) * 0.5f - 23) < 0.01f, "Shift turns by a whole 90 degrees");
		Step(s, "Alt-drag object", scope () => Drag(s, .SelectObject, 23, 23, 43, 23, false, true));
		Check(s.ActiveDrawing.nodes.Count == 2 && s.vectorSelection.Count == 1 && s.vectorSelection[0] != square, "Alt-drag copies the object and selects the copy");
		let copy = s.vectorSelection[0];
		Step(s, "send to back", scope () => { s.Arrange(-1, true); });
		Check(s.ActiveDrawing.nodes[0].id == copy, "send to back");
		Step(s, "bring forward", scope () => { s.Arrange(1); });
		Check(s.ActiveDrawing.nodes[1].id == copy, "bring forward");
		Step(s, "bring forward at the front", scope () => { s.Arrange(1); }, 0);
		Step(s, "marquee", scope () => Drag(s, .SelectObject, 1, 1, 60, 40), 0);
		Check(s.vectorSelection.Count == 2, scope $"marquee selects what it touches ({s.vectorSelection.Count})");
		Step(s, "paste objects", scope () => { s.Copy(); s.Paste(); });
		Check(s.ActiveDrawing.nodes.Count == 4 && s.vectorSelection.Count == 2 && !s.vectorSelection.Contains(square), "pasted objects are selected");
		Step(s, "nudge objects", scope () => { s.Nudge(1, 0); });
		let before = scope List<uint8>(), after = scope List<uint8>();
		s.document.Composite(before);
		Step(s, "rasterize", scope () => { s.RasterizeActive(); });
		s.document.Composite(after);
		Check(ImageDocument.SameBytes(before, after) && s.ActiveLayer.kind == .Raster, "rasterizing keeps the picture");
		Step(s, "paste objects on a raster layer", scope () => { s.Paste(); });
		Check(s.ActiveLayer.kind == .Vector && s.ActiveDrawing.nodes.Count == 2, "objects pasted on a raster layer get their own vector layer");
	}

	public static int Run()
	{
		sFailed = sChecks = 0;
		let s = scope ImageEditorSession();
		Selections(s); Painting(s); Adjustments(s); Layers(s); Transforms(s); Vectors(s);
		Console.WriteLine(scope $"image-editing: {sChecks} checks, RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
