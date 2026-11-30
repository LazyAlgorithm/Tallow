using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D6d gate (part of `--image2d-test`): the image editor window's panel commands run headless on `ImageEditorSession`.
/// Every canvas tool and layer/guide/export command driven as the window drives it is exactly one undo step, and undoing
/// each step restores the composite it had before; undo-all/redo-all, the view (fit, zoom about the cursor, pan, guide
/// snapping), new/open/import from a picture without touching it, save/reopen and export-dialog settings with exported
/// pixels compared. `--image2d-sample <path>` also saves the multilayer document used for the windowed screenshot.
static class ImageEditorTest
{
	public static String SamplePath = new .() ~ delete _;
	static int sFailed, sChecks, sSteps;
	static String sDir = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D6d image-editor: {what}"); }
	}

	static mixin TempPath(StringView name) { scope:mixin String()..AppendF("{}/{}", sDir, name) }
	static bool Same(Span<uint8> a, Span<uint8> b) => ImageDocument.SameBytes(a, b);

	static void Drag(ImageEditorSession s, ImageEditorTool tool, float x0, float y0, float x1, float y1, int steps = 6)
	{
		s.tool = tool;
		s.PointerDown(.(x0, y0));
		for (int k = 1; k < steps; k++)
			s.PointerMove(.(x0 + (x1 - x0) * k / steps, y0 + (y1 - y0) * k / steps));
		s.PointerUp(.(x1, y1));
	}

	static void Click(ImageEditorSession s, ImageEditorTool tool, float x, float y) { s.tool = tool; s.PointerDown(.(x, y)); s.PointerUp(.(x, y)); }

	/// Runs `command`, checks it added exactly one undo step and changed the picture or the document, and keeps the
	/// composite after it for the undo walk.
	static void Step(ImageEditorSession s, List<List<uint8>> composites, StringView what, delegate void() command, bool changesPixels = true)
	{
		let before = s.document.History.UndoCount;
		let revision = s.Revision;
		command();
		Check(s.document.History.UndoCount == before + 1, scope $"{what} is one undo step ({s.document.History.UndoCount - before})");
		Check(s.Revision != revision, scope $"{what} bumps the revision");
		let flat = new List<uint8>();
		s.document.Composite(flat);
		if (changesPixels) Check(!Same(flat, composites.Back), scope $"{what} changes the composite");
		composites.Add(flat);
	}

	/// The sample: three raster layers painted with the canvas tools, plus layer, guide and export panel changes.
	static void Build(ImageEditorSession s, List<List<uint8>> composites)
	{
		Check(s.New(96, 64), "new 96x64");
		Check(s.document.History.UndoCount == 0 && !s.document.IsDirty && s.IsUntitled && s.document.layers.Count == 1, "new document is clean and untitled");
		composites.Add(s.document.Composite(.. new .()));
		let background = s.ActiveLayer.id;
		Step(s, composites, "rename layer", scope () => { s.RenameLayer(background, "Background"); }, false);
		s.palette.foreground = .(240, 236, 220, 255);
		Step(s, composites, "fill tool", scope () => Click(s, .Fill, 1, 1));
		Step(s, composites, "add layer", scope () => { s.AddLayer(); }, false);
		let shapes = s.activeLayerId;
		s.RenameLayer(shapes, "Shapes"); composites.Add(s.document.Composite(.. new .()));
		s.palette.foreground = .(230, 57, 70, 255); s.shapeFilled = true;
		Step(s, composites, "rectangle tool", scope () => Drag(s, .Rectangle, 8, 8, 40, 36));
		s.palette.foreground = .(42, 157, 143, 255); s.shapeFilled = false; s.lineWidth = 3;
		Step(s, composites, "ellipse tool", scope () => Drag(s, .Ellipse, 30, 14, 70, 50));
		Step(s, composites, "add second layer", scope () => { s.AddLayer(); }, false);
		let ink = s.activeLayerId;
		s.palette.foreground = .(38, 70, 83, 255); s.brush = .(3, 0.7f);
		Step(s, composites, "brush tool", scope () => Drag(s, .Brush, 10, 56, 86, 10, 12));
		s.palette.foreground = .(233, 196, 106, 255); s.lineWidth = 2;
		Step(s, composites, "line tool", scope () => Drag(s, .Line, 4, 4, 92, 60));
		s.brush = .(4, 1);
		Step(s, composites, "eraser tool", scope () => Drag(s, .Eraser, 40, 2, 40, 62));
		Step(s, composites, "rectangle select", scope () => Drag(s, .SelectRect, 50, 30, 80, 60), false);
		s.activeLayerId = shapes;
		Step(s, composites, "move tool moves the selection", scope () => Drag(s, .Move, 60, 40, 65, 37));
		Step(s, composites, "deselect", scope () => s.Deselect(), false);
		// ellipse select + fill selection with the background colour
		Step(s, composites, "ellipse select", scope () => Drag(s, .SelectEllipse, 70, 4, 92, 26), false);
		s.palette.background = .(69, 123, 157, 255);
		Step(s, composites, "fill selection", scope () => { s.FillSelection(true); });
		Step(s, composites, "deselect 2", scope () => s.Deselect(), false);
		// layer panel
		Step(s, composites, "opacity slider", scope () =>
			{
				let undo = s.document.History.UndoCount;
				s.PreviewOpacity(shapes, 0.9f); s.PreviewOpacity(shapes, 0.8f); s.PreviewOpacity(shapes, 0.75f);
				Check(s.document.History.UndoCount == undo && s.document.Find(shapes).opacity == 0.75f, "opacity preview shows without a step");
				s.CommitOpacity();
			});
		Step(s, composites, "blend mode", scope () => { s.SetBlend(ink, .Multiply); });
		Step(s, composites, "hide layer", scope () => { s.SetVisible(ink, false); });
		Step(s, composites, "show layer", scope () => { s.SetVisible(ink, true); });
		Step(s, composites, "layer down", scope () => { s.MoveLayer(ink, -1); });
		Step(s, composites, "layer up", scope () => { s.MoveLayer(ink, 1); });
		Check(s.document.layers.Back.id == ink && s.document.layers[0].id == background, "layer order restored");
		// guides
		Step(s, composites, "add vertical guide", scope () => { s.AddGuide(true, 48); }, false);
		Step(s, composites, "add horizontal guide", scope () => { s.AddGuide(false, 32); }, false);
		Step(s, composites, "move guide", scope () => { s.MoveGuide(0, 50); }, false);
		// export dialog
		let settings = scope ImageExportSettings();
		settings.CopyFrom(s.document.exportSettings);
		settings.format = .Tga; settings.path.Set("editor-export.tga"); settings.texture.Filter = .Nearest; settings.texture.Mipmaps = false;
		Step(s, composites, "export settings", scope () => { s.SetExportSettings(settings); }, false);
		Check(!s.SetExportSettings(settings), "unchanged export settings record nothing");
	}

	/// Undo one step at a time and compare with the composite before that step.
	static void UndoEachStep(ImageEditorSession s, List<List<uint8>> perStep)
	{
		let flat = scope List<uint8>();
		for (int i = perStep.Count - 1; i > 0; i--)
		{
			Check(s.Undo(), "undo step available");
			s.document.Composite(flat..Clear());
			Check(Same(flat, perStep[i - 1]), scope $"undo of step {i} restores the composite before it");
		}
		while (s.Redo()) {}
	}

	static void View(ImageEditorSession s)
	{
		s.Fit(800, 600);
		Check(s.zoom == 8 && s.centerX == 48 && s.centerY == 32, scope $"fit 96x64 into 800x600 is 8x centred ({s.zoom})");
		let c = s.ViewToCanvas(400, 300, 800, 600);
		Check(c.x == 48 && c.y == 32, "view centre is the canvas centre");
		let under = s.ViewToCanvas(100, 50, 800, 600);
		s.ZoomAt(2, 100, 50, 800, 600);
		let after = s.ViewToCanvas(100, 50, 800, 600);
		Check(s.zoom == 16 && Math.Abs(after.x - under.x) < 1e-3f && Math.Abs(after.y - under.y) < 1e-3f, "zoom keeps the point under the cursor");
		let v = s.CanvasToView(under.x, under.y, 800, 600);
		Check(Math.Abs(v.x - 100) < 1e-2f && Math.Abs(v.y - 50) < 1e-2f, "canvas/view mapping round trips");
		let cx = s.centerX;
		s.Pan(16, 0);
		Check(Math.Abs(s.centerX - (cx - 1)) < 1e-4f, "pan by 16 screen px at 16x moves one canvas pixel");
		s.ZoomStep(true, 800, 600); Check(s.zoom == 32, "zoom in step");
		s.ZoomStep(false, 800, 600); s.ZoomStep(false, 800, 600); Check(s.zoom == 8, "zoom out steps");
		for (int i < 20) s.ZoomStep(true, 800, 600);
		Check(s.zoom == ImageEditorSession.MaxZoom, "zoom clamps");
		s.ActualSize(); Check(s.zoom == 1 && s.centerX == 48, "actual size");
		// snapping to guide 0 (vertical at 50) within 6 screen px
		s.zoom = 4;
		Check(s.Snap(.(49.5f, 10)).x == 50 && s.Snap(.(40, 10)).x == 40, "snap to a near guide only");
		s.snapToGuides = false; Check(s.Snap(.(49.5f, 10)).x == 49.5f, "snap off"); s.snapToGuides = true;
	}

	static void PickerAndRefusals(ImageEditorSession s)
	{
		let undo = s.document.History.UndoCount;
		s.pickMerged = true;
		Click(s, .Picker, 2, 62);
		Check(s.palette.foreground == s.document.CompositePixel(2, 62) && s.document.History.UndoCount == undo, "picker takes the composite colour, no step");
		s.AddForegroundToPalette();
		Check(s.palette.colors.Contains(s.palette.foreground), "picked colour added to the palette");
		let fg = s.palette.foreground, bg = s.palette.background;
		s.SwapColors(); Check(s.palette.foreground == bg && s.palette.background == fg, "swap colours"); s.SwapColors();
		// a vector layer refuses paint tools
		let active = s.activeLayerId;
		s.document.AddVectorLayer("Vector", "M 0 0 L 10 10");
		s.activeLayerId = s.document.layers.Back.id;
		let count = s.document.History.UndoCount;
		Drag(s, .Brush, 2, 2, 20, 20);
		Click(s, .Fill, 3, 3);
		Check(s.document.History.UndoCount == count && s.status.Contains("vector"), "vector layer refuses paint tools");
		s.Undo();
		s.activeLayerId = active;
		Check(s.document.History.UndoCount == undo, "vector layer removed again");
	}

	static void Files(ImageEditorSession s)
	{
		let error = scope String();
		Check(!s.Export(error..Clear()) && !s.Save(error..Clear()), "untitled document cannot export or save without a path");
		Check(!s.New(0, 10) && !s.New(ImageDocument.MaxSide + 1, 1), "bad canvas sizes refused");
		Check(s.document.width == 96, "refused New keeps the document");
		Check(s.SaveAs(TempPath!("editor"), error..Clear()) && s.path.EndsWith("editor.timage") && !s.document.IsDirty, scope $"save as ({error})");
		let written = scope String();
		Check(s.Export(error..Clear(), written), scope $"export ({error})");
		Check(written.EndsWith("editor-export.tga") && File.Exists(written) && File.Exists(scope $"{written}.import"), "export uses the dialog settings and writes .import");
		let composite = s.document.Composite(.. scope .());
		let check = scope ImageDocument(1, 1);
		if (check.ImportRaster(written, "check", error..Clear()) case .Ok(let layer))
			Check(layer.width == 96 && layer.height == 64 && Same(layer.pixels, composite), "exported TGA reimports to the composite");
		else Check(false, scope $"reimport export ({error})");
		let importText = scope String();
		File.ReadAllText(scope $"{written}.import", importText).IgnoreError();
		let options = TextureOptions.Parse(importText);
		Check(options.Filter == .Nearest && !options.Mipmaps, ".import has the dialog's texture options");
		let exported = scope List<uint8>(); File.ReadAll(written, exported).IgnoreError();

		// reopen in a fresh session (the window's Open)
		let reopened = scope ImageEditorSession();
		Check(reopened.Open(s.path, error..Clear()), scope $"reopen ({error})");
		Check(Same(reopened.document.Composite(.. scope .()), composite), "reopened composite equals the saved one");
		Check(reopened.document.layers.Count == 3 && reopened.document.layers[0].name == "Background" && reopened.document.guides.Count == 2 &&
			reopened.document.exportSettings.format == .Tga && reopened.activeLayerId == reopened.document.layers.Back.id, "reopened layers, guides, settings, active layer");
		Check(reopened.Export(error..Clear()), "re-export from the reopened document");
		let again = scope List<uint8>(); File.ReadAll(written, again).IgnoreError();
		Check(Same(again, exported), "re-export is byte identical");
		let junk = TempPath!("junk.timage");
		File.WriteAllText(junk, "not an image").IgnoreError();
		Check(!reopened.Open(junk, error..Clear()) && reopened.path == s.path && reopened.document.layers.Count == 3, "failed open keeps the open document");

		// open a picture as a new document, and import it as a layer
		let picture = TempPath!("source.png");
		Check(s.document.ExportPng(picture, error..Clear()), "write source picture");
		let sourceBytes = scope List<uint8>(); File.ReadAll(picture, sourceBytes).IgnoreError();
		let fromPicture = scope ImageEditorSession();
		Check(fromPicture.OpenRaster(picture, error..Clear()), scope $"open picture ({error})");
		Check(fromPicture.document.width == 96 && fromPicture.document.height == 64 && fromPicture.document.layers.Count == 1 &&
			Same(fromPicture.document.layers[0].pixels, composite) && fromPicture.path.EndsWith("source.timage") &&
			!fromPicture.document.IsDirty && fromPicture.document.History.UndoCount == 0, "picture opens as an exact one-layer document");
		Check(fromPicture.Save(error..Clear()) && File.Exists(fromPicture.path), "picture document saves beside it");
		let undo = s.document.History.UndoCount;
		Check(s.ImportLayer(picture, error..Clear()) && s.document.History.UndoCount == undo + 1 && s.document.layers.Count == 4 &&
			s.ActiveLayer.name == "source", "import as layer is one step and becomes active");
		let after = scope List<uint8>(); File.ReadAll(picture, after).IgnoreError();
		Check(Same(after, sourceBytes), "source picture unchanged");
		Check(s.RemoveActiveLayer() && s.document.layers.Count == 3 && s.ActiveLayer != null, "remove layer selects the one below");
		s.Undo(); s.Undo();
		Check(s.document.layers.Count == 3 && Same(s.document.Composite(.. scope .()), composite) && s.ActiveLayer != null, "undo import and removal");
	}

	public static int Run(StringView dir)
	{
		sFailed = sChecks = 0;
		sDir.Set(dir);
		let s = scope ImageEditorSession();
		let composites = scope List<List<uint8>>();
		defer { ClearAndDeleteItems!(composites); }
		Build(s, composites);
		sSteps = s.document.History.UndoCount;
		// composites[0] is the new canvas; then one composite per undo step.
		Check(composites.Count == s.document.History.UndoCount + 1, scope $"step count {composites.Count - 1} vs history {s.document.History.UndoCount}");
		if (composites.Count == s.document.History.UndoCount + 1)
			UndoEachStep(s, composites);
		HistoryAll(s, composites[0]);
		View(s);
		PickerAndRefusals(s);
		if (!SamplePath.IsEmpty)
		{
			let sample = scope ImageEditorSession();
			let error = scope String();
			let sampleSteps = scope List<List<uint8>>();
			defer { ClearAndDeleteItems!(sampleSteps); }
			Build(sample, sampleSteps);
			Check(sample.SaveAs(SamplePath, error), scope $"sample saved to {SamplePath} ({error})");
		}
		Files(s);
		Console.WriteLine(scope $"D6d image-editor {sSteps} panel/tool steps, {sChecks} checks");
		Console.WriteLine(scope $"D6d image-editor RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}

	static void HistoryAll(ImageEditorSession s, List<uint8> blank)
	{
		let steps = s.document.History.UndoCount;
		let final = s.document.Composite(.. scope .());
		let flat = scope List<uint8>();
		int undone = 0;
		while (s.Undo()) undone++;
		s.document.Composite(flat);
		Check(undone == steps && Same(flat, blank) && s.document.layers.Count == 1 && s.document.guides.IsEmpty, "undo-all restores the new canvas");
		Check(!s.document.IsDirty, "undo-all is back at the clean new document");
		int redone = 0;
		while (s.Redo()) redone++;
		s.document.Composite(flat..Clear());
		Check(redone == steps && Same(flat, final) && s.document.layers.Count == 3 && s.document.guides.Count == 2, "redo-all restores the painted document");
	}
}
