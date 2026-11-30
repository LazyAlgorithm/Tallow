using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D7a gate (part of `--image2d-test`): the vector source model. Text round trip (and through `.timage` save/reopen),
/// strict refusal, primitive geometry, handle constraints, shape-preserving point insertion, grouping/ungrouping and
/// transforms that keep drawing-space positions, exact curve bounds, snapping, and every document vector edit being one
/// exact undo step.
static class VectorDrawingTest
{
	static int sFailed;
	static String sDir = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D7a vector-model: {what}"); }
	}

	static bool Near(Vector2 a, Vector2 b, float epsilon = 1e-4f) => Math.Abs(a.x - b.x) <= epsilon && Math.Abs(a.y - b.y) <= epsilon;

	static void Text(VectorDrawing drawing, String output) { output.Clear(); drawing.Serialize(output); }

	/// A drawing that uses every feature of the format.
	static void Sample(VectorDrawing d)
	{
		let points = scope List<VectorPoint>();
		var style = VectorStyle.Default;
		style.fillColor = .(200, 30, 40, 255); style.stroke = true; style.strokeColor = .(0, 0, 0, 128);
		style.strokeWidth = 2.5f; style.join = .Round; style.cap = .Square; style.miterLimit = 10; style.fillRule = .EvenOdd;
		VectorDrawing.Rectangle(points, 10, 10, 100, 50, 8);
		let rect = d.AddPath("Rounded \"box\"\\ 1", points, true, style);
		VectorDrawing.Ellipse(points, 64, 64, 30, 20);
		let ellipse = d.AddPath("Ellipse", points, true, .Default);
		VectorDrawing.Polygon(points, 0, 0, 10, 5, 4);
		var strokeOnly = VectorStyle.Default;
		strokeOnly.fill = false; strokeOnly.stroke = true; strokeOnly.join = .Bevel; strokeOnly.cap = .Round;
		let star = d.AddPath("Star\nnext", points, true, strokeOnly);
		VectorDrawing.Line(points, .(0, 0), .(0.1f, 1e-6f));
		let line = d.AddPath("Line", points, false, strokeOnly);
		let group = d.Group(scope uint32[](ellipse.id, star.id), "Group");
		d.TransformNode(group.id, VectorAffine.Rotate(33.3f, .(64, 64)));
		d.TransformNode(star.id, VectorAffine.Translate(200, 100));
		let inner = d.Group(scope uint32[](star.id), "Inner");
		d.TransformNode(inner.id, VectorAffine.Scale(2, -0.5f, .(3, 4)));
		d.InsertPoint(ellipse.id, 1, 0.3f);
		d.SetPointKind(rect.id, 0, .Smooth);
		Check(rect != null && line != null, "sample paths created");
	}

	static void RoundTrip()
	{
		let d = scope VectorDrawing();
		Sample(d);
		let text = scope String(); Text(d, text);
		let back = scope VectorDrawing();
		let error = scope String();
		Check(back.Parse(text, error), scope $"sample parses back ({error})");
		let again = scope String(); Text(back, again);
		Check(again == text, "serialize(parse(serialize)) is identical");
		Check(back.nextId == d.nextId && back.nodes.Count == d.nodes.Count, "next id and top-level nodes kept");
		let star = back.Find(3);
		Check(star != null && star.name == "Star\nnext" && star.style.join == .Bevel && !star.style.fill, "escaped name and style kept");
		let rect = back.Find(1);
		Check(rect != null && rect.name == "Rounded \"box\"\\ 1" && rect.style.strokeWidth == 2.5f && rect.style.fillRule == .EvenOdd &&
			rect.style.strokeColor[3] == 128 && rect.points[0].kind == .Smooth, "rect style and point kind kept");
		let line = back.Find(4);
		Check(line != null && line.points[1].position.y == 1e-6f && line.points[1].position.x == 0.1f, "floats round-trip exactly");
		// Every drawing-space anchor identical.
		let a = scope List<Vector2>(), b = scope List<Vector2>();
		d.ForEachWorldPoint(scope [&] (id, i, p) => a.Add(p));
		back.ForEachWorldPoint(scope [&] (id, i, p) => b.Add(p));
		bool same = a.Count == b.Count;
		for (int i < Math.Min(a.Count, b.Count)) same &= a[i] == b[i];
		Check(same && a.Count > 20, "drawing-space anchors identical after round trip");
		// Empty text is an empty drawing; an empty drawing still serializes to a header.
		let empty = scope VectorDrawing();
		Check(empty.Parse("", error) && empty.nodes.Count == 0, "empty text parses");
		let header = scope String(); Text(empty, header);
		Check(header == "tvec 1\nnext 1\n", "empty drawing header");

		// Through the document: save, reopen, identical source.
		let doc = scope ImageDocument(128, 128);
		let layer = doc.AddVectorLayer("Vector", "");
		Check(doc.SetVectorSource(layer, text, error), "set vector source");
		let path = scope $"{sDir}/vector.timage";
		Check(doc.Save(path, error), scope $"save ({error})");
		let reopened = scope ImageDocument();
		Check(reopened.Load(path, error), scope $"reopen ({error})");
		let reread = scope VectorDrawing();
		Check(reopened.layers.Count == 1 && reopened.layers[0].vectorSource == text && reopened.ReadVector(reopened.layers[0], reread, error),
			"vector source identical after .timage save/reopen");
		// A vector layer still contributes no pixels before D7b.
		let pixels = scope List<uint8>();
		reopened.Composite(pixels);
		bool clear = true;
		for (let v in pixels) clear &= v == 0;
		Check(clear, "vector layer does not rasterize in Composite yet");
	}

	static void Refusals()
	{
		let error = scope String();
		let d = scope VectorDrawing();
		let good = scope String(); Sample(d); Text(d, good);
		let probe = scope VectorDrawing();
		Check(probe.Parse(good, error), "probe starts from the sample");
		(StringView text, StringView why)[?] cases = .(
			("path 1 \"x\" open\n", "missing header"),
			("tvec 2\nnext 1\n", "future version"),
			("tvec 0\nnext 1\n", "zero version"),
			("tvec 1\n", "missing next"),
			("tvec 1\nnext 2\nnext 2\n", "duplicate next"),
			("tvec 1\nnext 3\npath 1 \"a\" open\np corner 0 0 0 0 0 0\nend\npath 1 \"b\" open\np corner 0 0 0 0 0 0\nend\n", "duplicate id"),
			("tvec 1\nnext 2\npath 2 \"a\" open\np corner 0 0 0 0 0 0\nend\n", "id not below next"),
			("tvec 1\nnext 2\npath 0 \"a\" open\np corner 0 0 0 0 0 0\nend\n", "zero id"),
			("tvec 1\nnext 2\npath 1 \"a\" open\np corner 0 0 0 0 0 0\n", "unterminated path"),
			("tvec 1\nnext 2\nend\n", "stray end"),
			("tvec 1\nnext 2\npath 1 \"a\" open\nend\n", "path without points"),
			("tvec 1\nnext 2\npath 1 \"a\" open\np corner nan 0 0 0 0 0\nend\n", "NaN"),
			("tvec 1\nnext 2\npath 1 \"a\" open\np corner inf 0 0 0 0 0\nend\n", "infinity"),
			("tvec 1\nnext 2\npath 1 \"a\" open\np corner 1e30 0 0 0 0 0\nend\n", "out of range"),
			("tvec 1\nnext 2\npath 1 \"a\" open\np corner 0 0 0 0 0\nend\n", "short point"),
			("tvec 1\nnext 2\npath 1 \"a\" open\np corner 0 0 0 0 0 0 7\nend\n", "trailing token"),
			("tvec 1\nnext 2\npath 1 \"a\" open\np cusp 0 0 0 0 0 0\nend\n", "unknown point kind"),
			("tvec 1\nnext 2\npath 1 \"a\" open glow 1\np corner 0 0 0 0 0 0\nend\n", "unknown key"),
			("tvec 1\nnext 2\npath 1 \"a\" open width -1\np corner 0 0 0 0 0 0\nend\n", "negative width"),
			("tvec 1\nnext 2\npath 1 \"a\" open miter 0.5\np corner 0 0 0 0 0 0\nend\n", "miter below 1"),
			("tvec 1\nnext 2\npath 1 \"a\" open fill #12345\np corner 0 0 0 0 0 0\nend\n", "bad colour"),
			("tvec 1\nnext 2\npath 1 \"a\" open join sharp\np corner 0 0 0 0 0 0\nend\n", "bad join"),
			("tvec 1\nnext 2\npath 1 a open\np corner 0 0 0 0 0 0\nend\n", "unquoted name"),
			("tvec 1\nnext 2\npath 1 \"a open\np corner 0 0 0 0 0 0\nend\n", "unterminated name"),
			("tvec 1\nnext 2\npath 1 \"a\" sideways\np corner 0 0 0 0 0 0\nend\n", "open/closed missing"),
			("tvec 1\nnext 3\npath 1 \"a\" open\ngroup 2 \"g\"\nend\nend\n", "node inside a path"),
			("tvec 1\nnext 2\np corner 0 0 0 0 0 0\n", "point outside a path"),
			("tvec 1\nnext 2\ngroup 1 \"g\" fill none\nend\n", "style key on a group"),
			("tvec 1\nnext 2\ngroup 1 \"g\" transform 1 0 0 1 0\nend\n", "short transform"),
			("tvec 1\nnext 2\nsquiggle\n", "unknown keyword"));
		for (let c in cases)
		{
			error.Clear();
			Check(!probe.Parse(c.text, error) && !error.IsEmpty, scope $"refuses {c.why}");
		}
		let after = scope String(); Text(probe, after);
		Check(after == good, "refusals leave the drawing unchanged");
		// Nesting limit.
		let deep = scope String("tvec 1\nnext 100\n");
		for (int i < 70) deep.AppendF("group {} \"g\"\n", i + 1);
		for (int i < 70) deep.Append("end\n");
		Check(!probe.Parse(deep, error), "refuses nesting deeper than 64");
		let shallow = scope String("tvec 1\nnext 100\n");
		for (int i < 64) shallow.AppendF("group {} \"g\"\n", i + 1);
		for (int i < 64) shallow.Append("end\n");
		Check(probe.Parse(shallow, error), scope $"accepts nesting of 64 ({error})");
		Check(probe.Parse("tvec 1\r\nnext 2\r\n  path 1 \"a\" open\r\n\tp corner 1 2 0 0 0 0\r\n end\r\n", error) && probe.Find(1).points[0].position == Vector2(1, 2),
			"CRLF and indentation accepted");
	}

	static void Geometry()
	{
		let points = scope List<VectorPoint>();
		VectorDrawing.Rectangle(points, 10, 20, 30, 40);
		Check(points.Count == 4 && points[0].position == Vector2(10, 20) && points[2].position == Vector2(40, 60), "rectangle corners");
		VectorDrawing.Rectangle(points, 0, 0, 100, 50, 80);
		Check(points.Count == 8 && points[0].position == Vector2(25, 0) && points[2].position == Vector2(100, 25), "corner radius clamps to half the short side");
		let d = scope VectorDrawing();
		VectorDrawing.Ellipse(points, 50, 40, 20, 10);
		let ellipse = d.AddPath("e", points, true, .Default);
		Check(points[0].position == Vector2(70, 40) && points[1].position == Vector2(50, 50) && points[2].position == Vector2(30, 40) && points[3].position == Vector2(50, 30),
			"ellipse anchors on the axes");
		// Mid-arc radius within 0.03% of the circle.
		let circle = scope VectorDrawing();
		VectorDrawing.Ellipse(points, 0, 0, 100, 100);
		let c = circle.AddPath("c", points, true, .Default);
		float worst = 0;
		for (int s < 4)
		{
			c.Segment(s, let p0, let p1, let p2, let p3);
			for (int k = 1; k < 16; k++) worst = Math.Max(worst, Math.Abs(VectorDrawing.Evaluate(p0, p1, p2, p3, k / 16f).Length - 100));
		}
		Check(worst < 0.03f, scope $"circle approximation error {worst} < 0.03");
		Check(d.Bounds(ellipse.id, let min, let max) && Near(min, .(30, 30)) && Near(max, .(70, 50)), "ellipse bounds exact");
		VectorDrawing.Polygon(points, 0, 0, 10, 5, 4);
		Check(points.Count == 10 && Near(points[0].position, .(0, -10)) && Near(points[1].position, .(4 * Math.Sin(Math.PI_f / 5), -4 * Math.Cos(Math.PI_f / 5))),
			"star alternates outer/inner radius from the top");
		VectorDrawing.Polygon(points, 0, 0, 10, 2);
		Check(points.Count == 3, "polygon has at least three sides");

		// Curve bounds use extrema, not the control hull: a single arch.
		let arch = scope VectorDrawing();
		VectorPoint[2] archPoints = .(.(.(0, 0), .Zero, .(0, -40), .Corner), .(.(100, 0), .(0, -40), .Zero, .Corner));
		let a = arch.AddPath("arch", archPoints, false, .Default);
		Check(arch.Bounds(a.id, let amin, let amax) && Near(amin, .(0, -30)) && Near(amax, .(100, 0)), scope $"arch bounds -30 (got {amin.y})");

		// Handle constraints.
		VectorPoint[3] three = .(.(0, 0), .(.(50, 0), .(-10, 0), .(20, 0), .Smooth), .(100, 0));
		let h = arch.AddPath("h", three, false, .Default);
		arch.SetHandle(h.id, 1, true, .(0, 30));
		Check(Near(h.points[1].handleIn, .(0, -10)) && h.points[1].handleOut == Vector2(0, 30), "smooth keeps opposite handle collinear at its length");
		arch.SetPointKind(h.id, 1, .Symmetric);
		Check(h.points[1].handleIn == Vector2(0, -30), "symmetric mirrors the handle");
		arch.SetPointKind(h.id, 1, .Corner);
		arch.SetHandle(h.id, 1, false, .(5, 5));
		Check(h.points[1].handleOut == Vector2(0, 30) && h.points[1].handleIn == Vector2(5, 5), "corner handles are independent");
		arch.MovePoint(h.id, 1, .(60, 10));
		Check(h.points[1].position == Vector2(60, 10) && h.points[1].handleIn == Vector2(5, 5), "moving an anchor carries its handles");

		// Point insertion keeps the curve.
		let curve = scope VectorDrawing();
		VectorPoint[2] seg = .(.(.(0, 0), .Zero, .(30, -60), .Corner), .(.(100, 20), .(-10, -50), .Zero, .Corner));
		let s = curve.AddPath("s", seg, false, .Default);
		s.Segment(0, let q0, let q1, let q2, let q3);
		let t = 0.35f;
		Check(curve.InsertPoint(s.id, 0, t) == 1 && s.points.Count == 3 && s.points[1].kind == .Smooth, "insert point");
		float maxError = 0;
		for (int k <= 20)
		{
			let u = k / 20f;
			let original = VectorDrawing.Evaluate(q0, q1, q2, q3, u);
			Vector2 split;
			if (u <= t) { s.Segment(0, let a0, let a1, let a2, let a3); split = VectorDrawing.Evaluate(a0, a1, a2, a3, u / t); }
			else { s.Segment(1, let b0, let b1, let b2, let b3); split = VectorDrawing.Evaluate(b0, b1, b2, b3, (u - t) / (1 - t)); }
			maxError = Math.Max(maxError, (original - split).Length);
		}
		Check(maxError < 1e-3f, scope $"split curve matches the original (max error {maxError})");
		Check(curve.InsertPoint(s.id, 5, 0.5f) == -1 && curve.InsertPoint(s.id, 0, 1) == -1, "insert point refuses bad segment/t");
		Check(curve.RemovePoint(s.id, 1) && curve.RemovePoint(s.id, 0) && !curve.RemovePoint(s.id, 0), "a path keeps one point");
	}

	static void Structure()
	{
		let d = scope VectorDrawing();
		let points = scope List<VectorPoint>();
		VectorDrawing.Rectangle(points, 0, 0, 10, 10);
		let a = d.AddPath("a", points, true, .Default);
		VectorDrawing.Rectangle(points, 20, 0, 5, 5);
		let b = d.AddPath("b", points, true, .Default);
		VectorDrawing.Line(points, .(1, 2), .(3, 4));
		let c = d.AddPath("c", points, false, .Default);
		d.TransformNode(b.id, VectorAffine.Translate(3, 7));
		let before = scope List<Vector2>();
		d.ForEachWorldPoint(scope [&] (id, i, p) => before.Add(p));

		let g = d.Group(scope uint32[](c.id, a.id), "g");
		Check(g != null && d.nodes.Count == 2 && d.nodes[0] == b && d.nodes[1] == g && g.children[0] == a && g.children[1] == c,
			"group takes the topmost member's place and keeps order");
		Check(d.Group(scope uint32[](a.id, b.id), "x") == null, "group refuses members with different parents");
		Check(d.Group(scope uint32[](a.id, a.id), "x") == null, "group refuses duplicates");
		let world = scope List<Vector2>();
		d.ForEachWorldPoint(scope [&] (id, i, p) => world.Add(p));
		Check(world.Count == before.Count, "grouping keeps every point");

		// Transform the group, then ungroup: children keep their drawing-space positions.
		d.TransformNode(g.id, VectorAffine.Rotate(90, .(5, 5)));
		d.TransformNode(g.id, VectorAffine.Scale(2, 2, .(0, 0)));
		let grouped = scope List<Vector2>();
		d.ForEachWorldPoint(scope [&] (id, i, p) => grouped.Add(p));
		Check(Near(d.WorldTransform(a.id).Apply(.(0, 0)), .(20, 0)), "rotate 90 about (5,5) then scale 2 maps (0,0) to (20,0)");
		Check(d.Bounds(g.id, let gmin, let gmax) && Near(gmin, .(0, 0)) && Near(gmax, .(20, 20)), "group bounds in drawing space");
		let groupId = g.id;
		Check(d.Ungroup(groupId) && d.Find(groupId) == null && d.nodes.Count == 3 && d.nodes[1] == a && d.nodes[2] == c, "ungroup restores siblings in place");
		let ungrouped = scope List<Vector2>();
		d.ForEachWorldPoint(scope [&] (id, i, p) => ungrouped.Add(p));
		bool same = grouped.Count == ungrouped.Count;
		for (int i < Math.Min(grouped.Count, ungrouped.Count)) same &= grouped[i] == ungrouped[i];
		Check(same, "ungroup folds the group transform without moving anything (exact for quarter turns)");
		Check(!d.Ungroup(a.id), "ungroup refuses a path");
		let lineId = c.id;
		Check(d.Delete(lineId) && d.Find(lineId) == null && !d.Delete(lineId), "delete");
		let rotate = VectorAffine.Rotate(30, .(0, 0)) * VectorAffine.Rotate(-30, .(0, 0));
		Check(Near(rotate.Apply(.(100, 0)), .(100, 0)), "arbitrary rotation composes");
	}

	static void Snapping()
	{
		let d = scope VectorDrawing();
		let points = scope List<VectorPoint>();
		VectorDrawing.Rectangle(points, 10, 10, 40, 40);
		let r = d.AddPath("r", points, true, .Default);
		d.TransformNode(r.id, VectorAffine.Translate(100, 0));
		let guides = scope List<ImageGuide>();
		guides.Add(.() { vertical = true, position = 33 });
		guides.Add(.() { vertical = false, position = 71.5f });
		VectorSnapSettings all = .() { grid = 8, guides = true, points = true, threshold = 3 };

		var result = d.Snap(.(111.5f, 9), all, guides);
		Check(result.position == Vector2(110, 10) && result.x == .Point && result.y == .Point, "point snap uses drawing-space anchors");
		result = d.Snap(.(111.5f, 9), all, guides, r.id, 0);
		Check(result.position == Vector2(112, 8) && result.x == .Grid && result.y == .Grid, "dragged point is excluded; grid snaps per axis");
		result = d.Snap(.(34.5f, 70.5f), all, guides);
		Check(result.position == Vector2(33, 71.5f) && result.x == .Guide && result.y == .Guide, "guides beat a farther grid line");
		result = d.Snap(.(32.5f, 0), all, guides);
		Check(result.position.x == 33 && result.x == .Guide, "nearest wins (guide 0.5 vs grid 0.5 tie goes to guide)");
		result = d.Snap(.(36.6f, 50), all, guides);
		Check(result.position.x == 36.6f && result.x == .None, "nothing within the threshold");
		VectorSnapSettings off = .() { grid = 0, guides = false, points = false, threshold = 3 };
		result = d.Snap(.(111.5f, 9), off, guides);
		Check(result.position == Vector2(111.5f, 9) && result.x == .None && result.y == .None, "snapping off");
	}

	/// The document's serialized bytes, without the never-reused next layer ID and the CRC over it.
	static void Snap(ImageDocument doc, List<uint8> outBytes)
	{
		outBytes.Clear();
		doc.Serialize(outBytes);
		Internal.MemSet(outBytes.Ptr + 16, 0, 4);
		outBytes.Count -= 4;
	}

	static void Edit(ImageDocument doc, ImageLayer layer, StringView what, delegate bool(VectorDrawing) edit, List<List<uint8>> trail)
	{
		let before = scope List<uint8>(); Snap(doc, before);
		let undo = doc.History.UndoCount;
		let error = scope String();
		Check(doc.EditVector(layer, edit, error), scope $"{what}: applied ({error})");
		let after = scope List<uint8>(); Snap(doc, after);
		Check(doc.History.UndoCount == undo + 1 && doc.History.RedoCount == 0, scope $"{what}: one undo step");
		Check(!ImageDocument.SameBytes(before, after), scope $"{what}: changed the document");
		let probe = scope List<uint8>();
		doc.History.Undo(doc); Snap(doc, probe);
		Check(ImageDocument.SameBytes(probe, before), scope $"{what}: undo restores the exact prior state");
		doc.History.Redo(doc); Snap(doc, probe);
		Check(ImageDocument.SameBytes(probe, after), scope $"{what}: redo restores the exact result");
		trail.Add(new List<uint8>()..AddRange(after));
	}

	static void History()
	{
		let doc = scope ImageDocument(256, 256);
		doc.AddRasterLayer("paint");
		let layer = doc.AddVectorLayer("shapes", "");
		doc.History.Reset();
		let trail = scope List<List<uint8>>();
		defer { ClearAndDeleteItems!(trail); }
		let start = scope List<uint8>(); Snap(doc, start);
		let points = scope List<VectorPoint>();
		uint32 rectId = 0, ellipseId = 0, groupId = 0;

		Edit(doc, layer, "add rectangle", scope [&] (d) =>
		{
			VectorDrawing.Rectangle(points, 10, 10, 80, 40, 6);
			rectId = d.AddPath("rect", points, true, .Default).id;
			return true;
		}, trail);
		Edit(doc, layer, "add ellipse", scope [&] (d) =>
		{
			VectorDrawing.Ellipse(points, 120, 120, 40, 30);
			ellipseId = d.AddPath("ellipse", points, true, .Default).id;
			return true;
		}, trail);
		Edit(doc, layer, "style", scope [&] (d) =>
		{
			let node = d.Find(rectId);
			node.style.stroke = true; node.style.strokeWidth = 4; node.style.join = .Round; node.style.cap = .Round;
			return true;
		}, trail);
		Edit(doc, layer, "move point", scope [&] (d) => d.MovePoint(ellipseId, 0, .(170, 125)), trail);
		Edit(doc, layer, "drag handle", scope [&] (d) => d.SetHandle(ellipseId, 1, true, .(-30, 5)), trail);
		Edit(doc, layer, "insert point", scope [&] (d) => d.InsertPoint(ellipseId, 2, 0.5f) >= 0, trail);
		Edit(doc, layer, "group", scope [&] (d) => { groupId = d.Group(scope uint32[](rectId, ellipseId), "both").id; return true; }, trail);
		Edit(doc, layer, "rotate group", scope [&] (d) => d.TransformNode(groupId, VectorAffine.Rotate(15, .(128, 128))), trail);
		Edit(doc, layer, "ungroup", scope [&] (d) => d.Ungroup(groupId), trail);
		Edit(doc, layer, "delete", scope [&] (d) => d.Delete(rectId), trail);

		// No-op and cancelled edits record nothing; refusals leave the source alone.
		let error = scope String();
		let steps = doc.History.UndoCount;
		Check(doc.EditVector(layer, scope (d) => d.MovePoint(ellipseId, 0, d.Find(ellipseId).points[0].position), error) && doc.History.UndoCount == steps, "unchanged edit records nothing");
		error.Clear();
		Check(!doc.EditVector(layer, scope (d) => { d.Delete(ellipseId); return false; }, error) && doc.History.UndoCount == steps, "cancelled edit records nothing");
		let paint = doc.layers[0];
		error.Clear();
		Check(!doc.EditVector(paint, scope (d) => true, error) && !error.IsEmpty, "raster layer refused");
		let damaged = doc.AddVectorLayer("legacy", "M 0 0 L 10 10");
		let mid = doc.History.UndoCount;
		error.Clear();
		Check(!doc.EditVector(damaged, scope (d) => true, error) && damaged.vectorSource == "M 0 0 L 10 10" && doc.History.UndoCount == mid, "unparseable source refused and kept");
		error.Clear();
		Check(!doc.SetVectorSource(layer, "tvec 2\nnext 1\n", error) && doc.History.UndoCount == mid, "future-version source refused");
		doc.History.Undo(doc); // the legacy layer add

		// Undo everything back to the start, then redo the whole sequence.
		let probe = scope List<uint8>();
		bool exact = true;
		for (int i = trail.Count - 1; i >= 0; i--)
		{
			Snap(doc, probe); exact &= ImageDocument.SameBytes(probe, trail[i]);
			doc.History.Undo(doc);
		}
		Snap(doc, probe);
		Check(exact && ImageDocument.SameBytes(probe, start), "undo walks every step back to the start");
		for (let expected in trail) { doc.History.Redo(doc); Snap(doc, probe); exact &= ImageDocument.SameBytes(probe, expected); }
		Check(exact, "redo walks every step forward");

		// Save, reopen, re-save byte-identical.
		let path = scope $"{sDir}/vector-history.timage";
		Check(doc.Save(path, error), "save");
		let reopened = scope ImageDocument();
		Check(reopened.Load(path, error), "reopen");
		let x = scope List<uint8>(), y = scope List<uint8>();
		doc.Serialize(x); reopened.Serialize(y);
		Check(ImageDocument.SameBytes(x, y), "reopened document byte-identical");
		let drawing = scope VectorDrawing();
		Check(reopened.ReadVector(reopened.Find(layer.id), drawing, error) && drawing.nodes.Count == 1 && drawing.Find(ellipseId).points.Count == 5,
			"reopened drawing has the edited ellipse");
	}

	public static int Run(StringView dir)
	{
		sFailed = 0;
		sDir.Set(dir);
		RoundTrip(); Refusals(); Geometry(); Structure(); Snapping(); History();
		Console.WriteLine(scope $"D7a vector-model RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
