using System;
using System.IO;
using System.Diagnostics;
using System.Collections;

namespace Tallow;

/// D6b gate (part of `--image2d-test`): every paint/canvas tool is one undo step whose undo restores the exact prior
/// document and selection and whose redo restores the exact result; known pixel answers per tool; a multilayer tool
/// sequence undone to the start, redone, saved, reopened and exported with pixel equality.
static class ImageToolsTest
{
	static int sFailed;
	static String sDir = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D6b image-tools: {what}"); }
	}

	static bool Same(Span<uint8> a, Span<uint8> b) => ImageDocument.SameBytes(a, b);

	static uint8[4] Px(ImageLayer layer, int32 x, int32 y)
	{
		uint8[4] color = default;
		if (x - layer.x < 0 || y - layer.y < 0 || x - layer.x >= layer.width || y - layer.y >= layer.height) return color;
		Internal.MemCpy(&color[0], layer.pixels.Ptr + ((y - layer.y) * layer.width + x - layer.x) * 4, 4);
		return color;
	}

	static bool Eq(uint8[4] a, uint8[4] b) => a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3];
	static uint8 Sel(ImageDocument doc, int32 x, int32 y) => doc.selection == null ? 255 : doc.selection[y * doc.width + x];
	static bool SameRect(ImageRect a, ImageRect b) => a.x == b.x && a.y == b.y && a.width == b.width && a.height == b.height;

	/// The whole editable state: serialized document plus the (unsaved) selection.
	static void Snap(ImageDocument doc, List<uint8> outBytes)
	{
		outBytes.Clear();
		doc.Serialize(outBytes);
		// Layer IDs are never reused (D6a), so undoing an add keeps `nextLayerId`; leave it (and the CRC over it) out.
		Internal.MemSet(outBytes.Ptr + 16, 0, 4);
		outBytes.Count -= 4;
		outBytes.Add(doc.selection == null ? 0 : 1);
		if (doc.selection != null) outBytes.AddRange(doc.selection);
	}

	/// Runs one tool and checks it recorded exactly one undo step that undoes and redoes exactly.
	static void Tool(ImageDocument doc, StringView what, delegate void() action, List<List<uint8>> trail = null)
	{
		let before = scope List<uint8>(); Snap(doc, before);
		let undo = doc.History.UndoCount;
		action();
		let after = scope List<uint8>(); Snap(doc, after);
		Check(doc.History.UndoCount == undo + 1 && doc.History.RedoCount == 0, scope $"{what}: one undo step (got {doc.History.UndoCount - undo})");
		Check(!Same(before, after), scope $"{what}: changed the document");
		let probe = scope List<uint8>();
		doc.History.Undo(doc); Snap(doc, probe);
		Check(Same(probe, before), scope $"{what}: undo restores the exact prior state");
		doc.History.Redo(doc); Snap(doc, probe);
		Check(Same(probe, after), scope $"{what}: redo restores the exact result");
		if (trail != null) trail.Add(new List<uint8>()..AddRange(after));
	}

	static void Selection()
	{
		let doc = scope ImageDocument(16, 16);
		Tool(doc, "select rect", scope () => doc.SelectRect(.(2, 2, 4, 4)));
		Check(Sel(doc, 2, 2) == 255 && Sel(doc, 5, 5) == 255 && Sel(doc, 1, 1) == 0 && Sel(doc, 6, 2) == 0 &&
			SameRect(doc.SelectionBounds(), .(2, 2, 4, 4)), "rect selection");
		Tool(doc, "select add", scope () => doc.SelectRect(.(10, 10, 2, 2), .Add));
		Check(SameRect(doc.SelectionBounds(), .(2, 2, 10, 10)) && Sel(doc, 8, 8) == 0, "add selection");
		Tool(doc, "select subtract", scope () => doc.SelectRect(.(3, 3, 1, 1), .Subtract));
		Check(Sel(doc, 3, 3) == 0 && Sel(doc, 2, 2) == 255, "subtract selection");
		Tool(doc, "select intersect", scope () => doc.SelectRect(.(0, 0, 4, 4), .Intersect));
		Check(SameRect(doc.SelectionBounds(), .(2, 2, 2, 2)) && Sel(doc, 3, 3) == 0 && Sel(doc, 10, 10) == 0, "intersect selection");
		Tool(doc, "invert selection", scope () => doc.InvertSelection());
		Check(Sel(doc, 0, 0) == 255 && Sel(doc, 2, 2) == 0 && Sel(doc, 3, 3) == 255, "invert selection");
		Tool(doc, "select ellipse", scope () => doc.SelectShape(.Ellipse, .(0, 0, 16, 16)));
		bool partial = false;
		for (int32 x < 16) if (Sel(doc, x, 2) > 0 && Sel(doc, x, 2) < 255) partial = true;
		Check(Sel(doc, 8, 8) == 255 && Sel(doc, 0, 0) == 0 && partial, "ellipse selection is antialiased");
		let undo = doc.History.UndoCount;
		doc.SelectShape(.Ellipse, .(0, 0, 16, 16));
		Check(doc.History.UndoCount == undo, "re-selecting the same area records nothing");
		Tool(doc, "deselect", scope () => doc.Deselect());
		Check(doc.selection == null && SameRect(doc.SelectionBounds(), doc.CanvasRect), "deselect");
		let layer = doc.AddRasterLayer("alpha source");
		doc.FillRect(layer, .(4, 5, 3, 2), .(1, 2, 3, 200));
		Tool(doc, "select layer alpha", scope () => doc.SelectLayerAlpha(layer));
		Check(Sel(doc, 4, 5) == 200 && Sel(doc, 3, 5) == 0 && SameRect(doc.SelectionBounds(), .(4, 5, 3, 2)), "select by layer alpha");
	}

	static void Paint()
	{
		let doc = scope ImageDocument(32, 32);
		let layer = doc.AddRasterLayer("paint");
		ImagePoint[2] stroke = .(.(8, 16), .(24, 16));
		Tool(doc, "hard brush", scope () => doc.BrushStroke(layer, stroke, .(3), .(255, 0, 0, 255)));
		Check(Eq(Px(layer, 16, 16), .(255, 0, 0, 255)) && Px(layer, 16, 17)[3] == 255 && Px(layer, 16, 20)[3] == 0 &&
			Px(layer, 16, 10)[3] == 0, "hard brush covers its radius only");

		let soft = doc.AddRasterLayer("soft");
		var brush = ImageBrush(4, 0.5f, 0.5f);
		brush.spacing = 0.1f;
		Tool(doc, "soft brush", scope () => doc.BrushStroke(soft, stroke, brush, .(0, 0, 255, 255)));
		uint8 most = 0;
		for (let i < soft.pixels.Count / 4) most = Math.Max(most, soft.pixels[i * 4 + 3]);
		Check(most == 128 && Px(soft, 16, 16)[3] == 128 && Px(soft, 16, 19)[3] < 128 && Px(soft, 16, 19)[3] > 0,
			scope $"soft brush falls off and dabs do not build up past opacity (max {most})");

		Tool(doc, "eraser", scope () => doc.EraseStroke(layer, ImagePoint[1](.(16, 16)), .(2)));
		Check(Px(layer, 16, 16)[3] == 0 && Px(layer, 16, 16)[0] == 255 && Px(layer, 10, 16)[3] == 255, "eraser clears alpha, keeps colour");

		var locked = ImageBrush(6);
		locked.preserveAlpha = true;
		Tool(doc, "alpha-locked brush", scope () => doc.BrushStroke(layer, ImagePoint[1](.(10, 16)), locked, .(0, 255, 0, 255)));
		Check(Eq(Px(layer, 10, 16), .(0, 255, 0, 255)) && Px(layer, 10, 11)[3] == 0, "alpha-locked brush recolours without adding alpha");

		Tool(doc, "select left half", scope () => doc.SelectRect(.(0, 0, 16, 32)));
		Tool(doc, "brush in selection", scope () => doc.BrushStroke(layer, ImagePoint[2](.(4, 4), .(28, 4)), .(2), .(9, 9, 9, 255)));
		Check(Px(layer, 10, 4)[3] == 255 && Px(layer, 20, 4)[3] == 0, "brush is clipped to the selection");
		Tool(doc, "deselect", scope () => doc.Deselect());

		let shapes = doc.AddRasterLayer("shapes");
		Tool(doc, "line", scope () => doc.DrawLine(shapes, .(2, 26.5f), .(28, 26.5f), 1, .(10, 20, 30, 255)));
		Check(Eq(Px(shapes, 10, 26), .(10, 20, 30, 255)) && Px(shapes, 10, 25)[3] == 0 && Px(shapes, 10, 27)[3] == 0, "1px line");
		Tool(doc, "rect outline", scope () => doc.DrawShape(shapes, .Rectangle, .(2, 2, 8, 8), false, 1, .(0, 0, 0, 255)));
		Check(Px(shapes, 2, 2)[3] == 255 && Px(shapes, 9, 5)[3] == 255 && Px(shapes, 5, 5)[3] == 0 && Px(shapes, 10, 5)[3] == 0, "rect outline");
		Tool(doc, "filled ellipse", scope () => doc.DrawShape(shapes, .Ellipse, .(14, 2, 10, 10), true, 0, .(200, 0, 200, 255)));
		Check(Px(shapes, 19, 7)[3] == 255 && Px(shapes, 14, 2)[3] == 0 && Px(shapes, 14, 7)[3] > 0, "filled ellipse");

		// Bucket fill inside the rect outline, then everything transparent outside it.
		Tool(doc, "bucket contiguous", scope () => doc.FloodFill(shapes, 5, 5, .(0, 128, 0, 255)));
		Check(Eq(Px(shapes, 5, 5), .(0, 128, 0, 255)) && Eq(Px(shapes, 3, 3), .(0, 128, 0, 255)) && Px(shapes, 2, 2)[1] == 0 &&
			Px(shapes, 12, 12)[3] == 0, "contiguous fill stays inside the outline");
		Tool(doc, "bucket global", scope () => doc.FloodFill(shapes, 30, 30, .(255, 255, 0, 255), 0, false));
		Check(Eq(Px(shapes, 12, 12), .(255, 255, 0, 255)) && Eq(Px(shapes, 5, 5), .(0, 128, 0, 255)) && Px(shapes, 19, 7)[0] == 200,
			"non-contiguous fill takes every matching pixel");
		let tol = doc.AddRasterLayer("tolerance");
		doc.FillRect(tol, .(0, 0, 4, 1), .(100, 100, 100, 255));
		doc.FillRect(tol, .(4, 0, 4, 1), .(108, 100, 100, 255));
		doc.FillRect(tol, .(8, 0, 4, 1), .(120, 100, 100, 255));
		doc.FillRect(tol, .(0, 1, 32, 1), .(0, 0, 0, 255));
		Tool(doc, "bucket tolerance", scope () => doc.FloodFill(tol, 0, 0, .(1, 1, 1, 255), 10));
		Check(Eq(Px(tol, 6, 0), .(1, 1, 1, 255)) && Px(tol, 9, 0)[0] == 120, "fill tolerance");
		Tool(doc, "select for fill", scope () => doc.SelectRect(.(20, 20, 3, 2)));
		Tool(doc, "fill selection", scope () => doc.FillSelection(tol, .(7, 7, 7, 255)));
		Check(Eq(Px(tol, 21, 21), .(7, 7, 7, 255)) && Px(tol, 23, 21)[3] == 0, "fill selection");

		// Alpha editing inside the selection.
		Tool(doc, "alpha set", scope () => doc.AdjustAlpha(tol, .Set, 0.5f));
		Check(Px(tol, 21, 21)[3] == 128 && Px(tol, 21, 21)[0] == 7, "alpha set keeps colour");
		Tool(doc, "alpha multiply", scope () => doc.AdjustAlpha(tol, .Multiply, 0.5f));
		Check(Px(tol, 21, 21)[3] == 64, "alpha multiply");
		Tool(doc, "deselect", scope () => doc.Deselect());

		uint8[4] picked;
		Check(doc.PickColor(10, 26, shapes, out picked) && Eq(picked, .(10, 20, 30, 255)), "pick from layer");
		Check(doc.PickColor(10, 26, null, out picked) && Eq(picked, doc.CompositePixel(10, 26)), "pick from composite");
		let flat = scope List<uint8>();
		doc.Composite(flat);
		bool allMatch = true;
		for (int32 y < 32) for (int32 x < 32)
		{
			var c = doc.CompositePixel(x, y);
			if (!Same(Span<uint8>(&c[0], 4), Span<uint8>(flat.Ptr + (y * 32 + x) * 4, 4))) allMatch = false;
		}
		Check(allMatch, "CompositePixel matches Composite everywhere");
		Check(!doc.PickColor(-1, 3, null, out picked) && !doc.PickColor(3, 32, shapes, out picked), "pick off canvas refused");

		// No-op tools record nothing.
		let undo = doc.History.UndoCount;
		doc.BrushStroke(layer, ImagePoint[1](.(-50, -50)), .(2), .(1, 1, 1, 255));
		doc.FloodFill(shapes, 40, 40, .(1, 1, 1, 255));
		doc.FillRect(shapes, .(2, 2, 1, 1), Px(shapes, 2, 2));
		Check(doc.History.UndoCount == undo, "off-canvas and unchanged tools record nothing");
	}

	static void Palette()
	{
		let palette = scope ImagePalette();
		palette.Add(.(255, 0, 0, 255)); palette.Add(.(0, 255, 0, 128)); palette.Add(.(255, 0, 0, 255));
		palette.foreground = .(1, 2, 3, 4);
		palette.SwapForegroundBackground();
		Check(palette.colors.Count == 2 && Eq(palette.background, .(1, 2, 3, 4)) && Eq(palette.foreground, .(255, 255, 255, 255)), "palette edit");
		let path = scope String()..AppendF("{}/swatches.tpal", sDir);
		let error = scope String();
		Check(palette.Save(path, error), scope $"palette save {error}");
		let loaded = scope ImagePalette();
		Check(loaded.Load(path, error) && loaded.colors.Count == 2 && Eq(loaded.colors[1], .(0, 255, 0, 128)) &&
			Eq(loaded.background, .(1, 2, 3, 4)), scope $"palette reload {error}");
		Check(!loaded.Parse("TPAL 1\nZZ\n", error) && loaded.colors.Count == 2, "malformed palette refused, unchanged");
		Check(palette.Remove(.(255, 0, 0, 255)) && palette.colors.Count == 1, "palette remove");
	}

	static void Transform()
	{
		let doc = scope ImageDocument(16, 16);
		let layer = doc.AddRasterLayer("transform");
		for (int32 y < 3) for (int32 x < 4) doc.FillRect(layer, .(2 + x, 2 + y, 1, 1), .((uint8)(x * 40 + 10), (uint8)(y * 60 + 5), 77, 255));
		let corner = Px(layer, 2, 2);
		let far = Px(layer, 5, 4);
		Tool(doc, "select block", scope () => doc.SelectRect(.(2, 2, 4, 3)));
		Tool(doc, "move selection", scope () => doc.MoveSelection(layer, 5, 6));
		Check(Eq(Px(layer, 7, 8), corner) && Eq(Px(layer, 10, 10), far) && Px(layer, 2, 2)[3] == 0 && Px(layer, 5, 4)[3] == 0 &&
			SameRect(doc.SelectionBounds(), .(7, 8, 4, 3)), "move takes pixels and selection");
		Tool(doc, "flip horizontal", scope () => doc.FlipSelection(layer, true));
		Check(Eq(Px(layer, 10, 8), corner) && Eq(Px(layer, 7, 10), far) && SameRect(doc.SelectionBounds(), .(7, 8, 4, 3)), "flip horizontal");
		Tool(doc, "flip vertical", scope () => doc.FlipSelection(layer, false));
		Check(Eq(Px(layer, 10, 10), corner) && Eq(Px(layer, 7, 8), far), "flip vertical");

		// Four quarter turns of a square selection return the exact pixels.
		let square = doc.AddRasterLayer("square");
		for (int32 y < 4) for (int32 x < 4) doc.FillRect(square, .(x, 12 + y, 1, 1), .((uint8)(x * 50), (uint8)(y * 50), 9, 255));
		Tool(doc, "select square", scope () => doc.SelectRect(.(0, 12, 4, 4)));
		let start = scope List<uint8>()..AddRange(square.pixels);
		let topRight = Px(square, 3, 12);
		Tool(doc, "rotate cw", scope () => doc.RotateSelection90(square, true));
		Check(Eq(Px(square, 3, 15), topRight), "quarter turn clockwise moves top-right to bottom-right");
		for (int i < 3) doc.RotateSelection90(square, true);
		Check(Same(square.pixels, start), "four quarter turns are exact");
		Tool(doc, "rotate ccw", scope () => doc.RotateSelection90(square, false));
		Check(Eq(Px(square, 0, 12), topRight), "quarter turn counter-clockwise");

		Tool(doc, "select pixel", scope () => doc.SelectRect(.(0, 12, 2, 2)));
		let source = Px(square, 1, 13);
		Tool(doc, "scale 2x", scope () => doc.ScaleSelection(square, 2, 2));
		Check(Eq(Px(square, 2, 14), source) && Eq(Px(square, 3, 15), source) && SameRect(doc.SelectionBounds(), .(0, 12, 4, 4)),
			"nearest 2x scale");
		Tool(doc, "deselect", scope () => doc.Deselect());

		// With nothing selected, move is the non-destructive layer offset.
		Tool(doc, "move whole layer", scope () => doc.MoveSelection(layer, -3, 1));
		Check(layer.x == -3 && layer.y == 1 && Eq(Px(layer, 7, 11), corner), "unselected move changes the layer offset");
		// A partly transparent selection lifts partially.
		let soft = scope List<uint8>();
		for (int i < 256) soft.Add(128);
		Tool(doc, "soft select", scope () => doc.SelectMask(soft));
		Check(doc.selection != null && doc.selection[0] == 128, "mask selection");
	}

	static void Canvas()
	{
		let doc = scope ImageDocument(24, 20);
		let a = doc.AddRasterLayer("a");
		let b = doc.AddRasterLayer("b");
		for (int32 y < 20) for (int32 x < 24) doc.FillRect(a, .(x, y, 1, 1), .((uint8)(x * 10), (uint8)(y * 12), 50, 255));
		doc.FillRect(b, .(5, 5, 6, 6), .(0, 0, 255, 128));
		doc.guides.Add(.() { vertical = true, position = 8 });
		doc.guides.Add(.() { vertical = false, position = 6 });
		let before = scope List<uint8>();
		doc.Composite(before);
		Tool(doc, "crop", scope () => doc.Crop(.(4, 3, 10, 9)));
		let after = scope List<uint8>();
		doc.Composite(after);
		bool sub = doc.width == 10 && doc.height == 9;
		for (int32 y < 9) for (int32 x < 10)
			if (sub && !Same(Span<uint8>(after.Ptr + (y * 10 + x) * 4, 4), Span<uint8>(before.Ptr + ((y + 3) * 24 + x + 4) * 4, 4))) sub = false;
		Check(sub && a.x == -4 && a.y == -3 && a.width == 24 && doc.guides[0].position == 4 && doc.guides[1].position == 3,
			"crop composites to the sub-rectangle, keeps layer pixels and shifts guides");
		doc.History.Undo(doc);
		Tool(doc, "select for crop", scope () => doc.SelectRect(.(6, 6, 3, 2)));
		Tool(doc, "crop to selection", scope () => doc.CropToSelection());
		Check(doc.width == 3 && doc.height == 2 && doc.selection == null, "crop to selection clears it");
		doc.History.Undo(doc); doc.History.Undo(doc);
		Check(doc.width == 24 && doc.height == 20 && a.x == 0 && doc.selection == null, "undo crop and selection");
		Tool(doc, "grow canvas", scope () => doc.ResizeCanvas(40, 30, 8, 5));
		Check(doc.width == 40 && a.x == 8 && a.y == 5 && a.width == 24, "grow canvas moves content");
		// Painting where no layer pixels exist grows the layer, in the same undo step.
		Tool(doc, "paint grows layer", scope () => doc.FloodFill(a, 1, 1, .(3, 3, 3, 255)));
		Check(a.x == 0 && a.y == 0 && a.width == 40 && a.height == 30 && Eq(Px(a, 1, 1), .(3, 3, 3, 255)) && Px(a, 8, 5)[0] == 0,
			"fill outside a layer grows it");
		doc.History.Undo(doc);
		Check(a.x == 8 && a.width == 24 && a.pixels.Count == 24 * 20 * 4, "undo restores the layer size");
		doc.History.Redo(doc);
		Check(!doc.ResizeCanvas(0, 5) && !doc.ResizeCanvas(ImageDocument.MaxSide + 1, 5), "invalid canvas size refused");
	}

	/// A multilayer document edited with every tool, undone to the start, redone, saved, reopened and exported.
	static void Sequence()
	{
		let path = scope String()..AppendF("{}/tools.timage", sDir);
		let png = scope String()..AppendF("{}/tools.png", sDir);
		let error = scope String();
		let trail = scope List<List<uint8>>();
		defer { ClearAndDeleteItems!(trail); }
		let doc = scope ImageDocument(64, 48);
		let start = scope List<uint8>();
		Snap(doc, start);
		ImageLayer back = null, mid = null, top = null;
		Tool(doc, "seq add back", scope [&] () => { back = doc.AddRasterLayer("back"); }, trail);
		Tool(doc, "seq fill back", scope () => doc.FloodFill(back, 0, 0, .(30, 40, 50, 255)), trail);
		Tool(doc, "seq add mid", scope [&] () => { mid = doc.AddRasterLayer("mid"); }, trail);
		Tool(doc, "seq brush", scope () => doc.BrushStroke(mid, ImagePoint[3](.(5, 5), .(40, 30), .(60, 10)), .(4, 0.5f, 0.9f), .(250, 120, 0, 255)), trail);
		Tool(doc, "seq ellipse", scope () => doc.DrawShape(mid, .Ellipse, .(20, 10, 24, 20), false, 2, .(0, 200, 255, 220)), trail);
		Tool(doc, "seq add top", scope [&] () => { top = doc.AddRasterLayer("top"); }, trail);
		Tool(doc, "seq line", scope () => doc.DrawLine(top, .(0, 47), .(63, 0), 3, .(255, 255, 255, 180)), trail);
		Tool(doc, "seq top blend", scope () => doc.SetLayerProperties(top.id, .() { visible = true, opacity = 0.8f, blend = .Screen }), trail);
		Tool(doc, "seq select", scope () => doc.SelectShape(.Ellipse, .(10, 8, 30, 30)), trail);
		Tool(doc, "seq move", scope () => doc.MoveSelection(mid, 7, -3), trail);
		Tool(doc, "seq rotate", scope () => doc.RotateSelection90(mid, true), trail);
		Tool(doc, "seq alpha", scope () => doc.AdjustAlpha(mid, .Multiply, 0.6f), trail);
		Tool(doc, "seq erase", scope () => doc.EraseStroke(back, ImagePoint[2](.(0, 20), .(63, 20)), .(5, 0.3f)), trail);
		Tool(doc, "seq deselect", scope () => doc.Deselect(), trail);
		Tool(doc, "seq rect", scope () => doc.DrawShape(top, .Rectangle, .(48, 30, 12, 12), true, 0, .(255, 0, 64, 255)), trail);
		Tool(doc, "seq reorder", scope () => doc.MoveLayer(top.id, 0), trail);
		Tool(doc, "seq resize", scope () => doc.ResizeCanvas(80, 56, 6, 4), trail);
		Tool(doc, "seq bucket", scope () => doc.FloodFill(back, 1, 1, .(90, 90, 90, 255), 0, false), trail);
		Tool(doc, "seq crop", scope () => doc.Crop(.(2, 1, 72, 50)), trail);

		let probe = scope List<uint8>();
		bool undoOk = true, redoOk = true;
		for (int i = trail.Count - 1; i >= 0; i--)
		{
			Snap(doc, probe);
			if (!Same(probe, trail[i])) undoOk = false;
			doc.History.Undo(doc);
		}
		Snap(doc, probe);
		Check(undoOk && Same(probe, start) && !doc.History.CanUndo, scope $"undo all {trail.Count} tool steps back to the empty document");
		for (int i < trail.Count)
		{
			doc.History.Redo(doc);
			Snap(doc, probe);
			if (!Same(probe, trail[i])) redoOk = false;
		}
		Check(redoOk && !doc.History.CanRedo, "redo every tool step exactly");

		let flat = scope List<uint8>();
		doc.Composite(flat);
		Check(doc.Save(path, error), scope $"save tool document {error}");
		Check(doc.ExportPng(png, error), scope $"export tool document {error}");
		let reopened = scope ImageDocument();
		Check(reopened.Load(path, error), scope $"reopen tool document {error}");
		let again = scope List<uint8>();
		reopened.Composite(again);
		int32 w = 0, h = 0;
		let decoded = Native.tn_image_load(StringView(png).ToScopeCStr!(), &w, &h);
		Check(decoded != null && w == doc.width && h == doc.height && Same(Span<uint8>(decoded, w * h * 4), again) && Same(flat, again),
			"reopened composite equals the edited composite and the exported PNG");
		if (decoded != null) Native.tn_image_free(decoded);
	}

	/// Tool cost on the D6 reference canvas size (2048x2048).
	static void Performance()
	{
		let watch = scope Stopwatch(true);
		let doc = scope ImageDocument(2048, 2048);
		let layer = doc.AddRasterLayer("big");
		doc.FloodFill(layer, 0, 0, .(20, 30, 40, 255));
		let fillMs = watch.ElapsedMilliseconds;
		doc.BrushStroke(layer, ImagePoint[3](.(10, 10), .(2000, 1000), .(100, 2040)), .(24, 0.5f), .(255, 0, 0, 255));
		let brushMs = watch.ElapsedMilliseconds - fillMs;
		doc.SelectRect(.(256, 256, 1024, 1024));
		let selectMs = watch.ElapsedMilliseconds - fillMs - brushMs;
		doc.MoveSelection(layer, 300, 200);
		let moveMs = watch.ElapsedMilliseconds - fillMs - brushMs - selectMs;
		Check(doc.History.UndoCount == 5, "reference-size tool steps");
		Console.WriteLine(scope $"D6b reference-canvas tools 2048x2048: fill {fillMs} ms, brush stroke {brushMs} ms, select {selectMs} ms, move 1024x1024 {moveMs} ms, history {doc.History.Bytes / (1024 * 1024)} MiB");
	}

	public static int Run(StringView dir)
	{
		sFailed = 0;
		sDir.Set(dir);
		Selection(); Paint(); Palette(); Transform(); Canvas(); Sequence(); Performance();
		Console.WriteLine(scope $"D6b image-tools RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
