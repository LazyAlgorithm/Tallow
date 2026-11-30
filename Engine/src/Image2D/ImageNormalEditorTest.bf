using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D8d gate (part of `--image2d-test`): the image editor's normal-map tools, inspection and lit preview, run headless
/// on `ImageEditorSession` as the window drives them. `--image2d-normal-sample <path>` also saves the document used for
/// the windowed screenshot.
static class ImageNormalEditorTest
{
	public static String SamplePath = new .() ~ delete _;
	static int sFailed, sChecks, sSteps;
	static String sDir = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D8d normal-editor: {what}"); }
	}

	static bool Same(Span<uint8> a, Span<uint8> b) => ImageDocument.SameBytes(a, b);

	static bool Near(uint8* p, int r, int g, int b, int tolerance = 1)
	{
		let ok = Math.Abs(p[0] - r) <= tolerance && Math.Abs(p[1] - g) <= tolerance && Math.Abs(p[2] - b) <= tolerance;
		if (!ok) Console.WriteLine(scope $"  pixel {p[0]},{p[1]},{p[2]},{p[3]}, expected {r},{g},{b}");
		return ok;
	}

	static uint8* At(ImageLayer layer, int32 x, int32 y) => layer.pixels.Ptr + ((y - layer.y) * layer.width + x - layer.x) * 4;

	static void Drag(ImageEditorSession s, ImageEditorTool tool, float x0, float y0, float x1, float y1)
	{
		s.SelectTool(tool);
		s.PointerDown(.(x0, y0));
		for (int k = 1; k < 6; k++)
			s.PointerMove(.(x0 + (x1 - x0) * k / 6, y0 + (y1 - y0) * k / 6));
		s.PointerUp(.(x1, y1));
	}

	/// The command is one undo step; undo restores the composite and export keys, redo brings the result back.
	static void Step(ImageEditorSession s, StringView what, delegate void() command, bool changesPixels = true)
	{
		sSteps++;
		let before = s.document.Composite(.. scope .());
		let content = s.document.exportSettings.texture.Content;
		let green = s.document.exportSettings.texture.NormalY;
		let undo = s.document.History.UndoCount;
		let revision = s.Revision;
		command();
		Check(s.document.History.UndoCount == undo + 1, scope $"{what} is one undo step ({s.document.History.UndoCount - undo})");
		Check(s.Revision != revision, scope $"{what} bumps the revision");
		let after = s.document.Composite(.. scope .());
		if (changesPixels) Check(!Same(after, before), scope $"{what} changes the picture");
		let newContent = s.document.exportSettings.texture.Content;
		let newGreen = s.document.exportSettings.texture.NormalY;
		Check(s.Undo() && Same(s.document.Composite(.. scope .()), before) && s.document.exportSettings.texture.Content == content &&
			s.document.exportSettings.texture.NormalY == green, scope $"{what} undoes exactly");
		Check(s.Redo() && Same(s.document.Composite(.. scope .()), after) && s.document.exportSettings.texture.Content == newContent &&
			s.document.exportSettings.texture.NormalY == newGreen, scope $"{what} redoes exactly");
	}

	/// A 96x96 sprite: a round body with a darker band and a stud, on transparency.
	static void Sprite(ImageEditorSession s)
	{
		s.New(96, 96);
		s.RenameLayer(s.activeLayerId, "Sprite");
		s.shapeFilled = true;
		s.palette.foreground = .(214, 150, 74, 255);
		Drag(s, .Ellipse, 8, 8, 88, 88);
		s.palette.foreground = .(120, 78, 48, 255);
		Drag(s, .Rectangle, 18, 42, 78, 54);
		s.palette.foreground = .(240, 206, 120, 255);
		Drag(s, .Ellipse, 38, 16, 58, 36);
	}

	/// The sample: the sprite, a bevelled normal map above it with raised, dented and painted details.
	static void Author(ImageEditorSession s)
	{
		Sprite(s);
		s.normalSettings.source = .Alpha;
		s.normalSettings.bevel = 18;
		s.normalSettings.profile = .Round;
		s.normalSettings.strength = 14;
		s.NewNormalLayer();
		s.brush = .(5, 0.3f);
		s.embossDepth = 5;
		Drag(s, .NormalEmboss, 26, 64, 70, 64);
		s.embossDepth = -4;
		Drag(s, .NormalEmboss, 32, 76, 64, 76);
		s.brush = .(7, 0.8f);
		s.normalAzimuth = 90; s.normalTilt = 35;
		Drag(s, .NormalBrush, 30, 48, 66, 48);
	}

	static void Tools()
	{
		let s = scope ImageEditorSession();
		Sprite(s);
		let sprite = s.activeLayerId;
		s.normalSettings.source = .Alpha;
		s.normalSettings.bevel = 12;
		Check(s.NewNormalLayer() && s.activeLayerId == s.document.layers.Back.id && s.Undo(), "the new map is selected");
		s.activeLayerId = sprite;
		s.normalSourceId = 0;
		Step(s, "new normal layer", scope () => Check(s.NewNormalLayer(), "new normal layer"));
		let normals = s.document.layers.Back.id;
		Check(normals != sprite && s.normalSourceId == sprite, "the new map is on top, its source kept");
		// undo moved the selection off the removed layer
		s.activeLayerId = normals;
		Check(s.document.exportSettings.texture.Content == .Normal && s.document.exportSettings.texture.NormalY == .OpenGL, "export declares an OpenGL normal map");
		Check(s.ActiveNormalReport.IsValid && s.PreviewNormalLayer.id == normals, "inspection valid; preview picks the map");

		s.brush = .(6, 1);
		s.normalAzimuth = 90; s.normalTilt = 45;
		Step(s, "normal brush", scope () => Drag(s, .NormalBrush, 30, 48, 66, 48));
		Check(Near(At(s.ActiveLayer, 48, 48), 128, 218, 218, 0), "brush paints the chosen direction");
		s.normalTilt = 90;
		Check(s.NormalDirection.z == 0, "a full tilt is not behind the surface");
		s.normalTilt = 45;
		s.embossDepth = 6;
		Step(s, "emboss", scope () => Drag(s, .NormalEmboss, 20, 30, 76, 30));
		Step(s, "normal blur stroke", scope () => Drag(s, .NormalBlur, 30, 48, 66, 48));
		Step(s, "blur layer", scope () => Check(s.BlurActiveNormals(), "blur layer"));
		Step(s, "flip green", scope () => Check(s.FlipActiveGreen(), "flip"));
		Check(s.ToolConvention == .DirectX && s.document.exportSettings.texture.NormalY == .DirectX, "the declared green follows the flip");
		let text = scope String();
		s.DescribeNormals(text);
		Check(text.Contains("all valid") && text.Contains("DirectX green") && text.Contains("sprites read OpenGL") && !text.Contains("contradict"),
			scope $"inspection of a DirectX map: {text}");
		// painting follows the declared green, not the one chosen for new maps
		Check(s.normalSettings.convention == .OpenGL, "chosen green is still OpenGL");
		Step(s, "brush on a DirectX map", scope () => Drag(s, .NormalBrush, 30, 60, 66, 60));
		Check(Near(At(s.ActiveLayer, 48, 60), 128, 37, 218, 0), "DirectX green stored down");
		// a partial or combined write keeps the declared green too
		s.document.SelectRect(.(0, 0, 40, 40)); s.Touch();
		s.normalSourceId = sprite;
		Step(s, "generate into selection", scope () => Check(s.GenerateIntoActive(), "generate selection"));
		Check(s.document.exportSettings.texture.NormalY == .DirectX, "selection write keeps DirectX");
		s.Deselect();
		s.normalMode = .Combine;
		s.normalSettings.source = .Luminance;
		Step(s, "combine detail", scope () => Check(s.GenerateIntoActive(), "combine"));
		Check(s.document.exportSettings.texture.NormalY == .DirectX && s.ActiveNormalReport.IsValid, "combine keeps DirectX and valid normals");
		s.normalMode = .Replace;
		Step(s, "replace whole layer", scope () => Check(s.GenerateIntoActive(), "replace"));
		Check(s.document.exportSettings.texture.NormalY == .OpenGL, "a whole replacement takes the chosen green");
		Step(s, "declare DirectX", scope () => Check(s.DeclareNormalExport(.DirectX), "declare"), false);
		text.Clear(); s.DescribeNormals(text);
		Check(text.Contains("contradict"), scope $"wrong declaration reported: {text}");
		Check(s.Undo(), "undo declaration");
		// colour painted over normals is found and repaired
		s.palette.foreground = .(250, 20, 20, 255);
		Drag(s, .Brush, 40, 70, 60, 70);
		Check(!s.ActiveNormalReport.IsValid && s.PreviewNormalLayer.id == normals, "broken pixels reported; declared map still previewed");
		Step(s, "renormalize", scope () => Check(s.RenormalizeActive(), "renormalize"));
		Check(s.ActiveNormalReport.IsValid, "renormalized layer is valid");

		s.normalSourceId = 9999;
		Step(s, "generate with a vanished source", scope () => Check(s.GenerateIntoActive() && s.normalSourceId == 0, "stale source dropped"), false);

		// heights from the visible picture
		s.normalSourceId = ImageEditorSession.VisibleSource;
		let undo = s.document.History.UndoCount;
		Check(!s.GenerateIntoActive() && s.document.History.UndoCount == undo && !s.status.IsEmpty, "writing into a layer refuses the visible picture");
		Step(s, "new map from the picture", scope () => Check(s.NewNormalLayer(), "from picture"), false);
		// refusals record nothing
		s.normalSourceId = 0;
		s.normalSettings.strength = -1;
		let refused = s.document.History.UndoCount;
		Check(!s.NewNormalLayer() && !s.GenerateIntoActive() && s.document.History.UndoCount == refused, "bad strength refused");
		s.normalSettings.strength = 4;
		s.AddVectorLayer(); s.MatchToolToLayer();
		let vector = s.document.History.UndoCount;
		s.SelectTool(.NormalBrush);
		s.PointerDown(.(10, 10)); s.PointerUp(.(20, 20));
		Check(!s.BlurActiveNormals() && !s.FlipActiveGreen() && !s.RenormalizeActive() && !s.NewNormalLayer() &&
			s.document.History.UndoCount == vector, "vector layers refused");

		let path = scope String()..AppendF("{}/normal-editor.timage", sDir);
		let error = scope String();
		Check(s.SaveAs(path, error), scope $"save ({error})");
		let saved = s.document.Composite(.. scope .());
		s.SetPreviewLayers(normals, sprite);
		let reopened = scope ImageEditorSession();
		Check(reopened.Open(path, error..Clear()) && Same(reopened.document.Composite(.. scope .()), saved) &&
			reopened.PreviewNormalChoice == 0 && reopened.document.exportSettings.texture.Content == .Normal, "reopen keeps normals and keys");
		Check(s.Open(path, error..Clear()) && s.PreviewNormalChoice == 0 && s.PreviewAlbedoChoice == 0 && s.normalSourceId == 0,
			"opening a document drops the old one's layer choices");
	}

	/// Mean brightness of a preview rectangle.
	static float Mean(Span<uint8> rgba, int32 width, int32 x, int32 y, int32 w, int32 h)
	{
		float sum = 0;
		for (int32 j = y; j < y + h; j++)
			for (int32 i = x; i < x + w; i++)
				sum += rgba[(j * width + i) * 4];
		return sum / (w * h);
	}

	static float Center(ImageEditorSession s, List<uint8> shot)
	{
		s.RenderLitPreview(shot, let w, let h);
		return shot[((h / 2) * w + w / 2) * 4];
	}

	static ImagePreviewLight From(float azimuth, float elevation = 30)
	{
		var light = ImagePreviewLight();
		light.azimuth = azimuth; light.elevation = elevation;
		return light;
	}

	static void Preview()
	{
		let s = scope ImageEditorSession();
		s.New(64, 32);
		let shot = scope List<uint8>();
		s.SetPreviewAmbient(.White, 0);
		Check(s.SetPreviewLight(0, From(0, 30)), "set light");
		// no layers below and flat: grey times sin(30 degrees)
		s.RenderLitPreview(shot, var w, var h);
		let flat = (int)(200 * Math.Pow(0.5f, 1 / 2.2f) + 0.5f);
		Check(w == 64 && h == 32 && Near(&shot[0], flat, flat, flat) && shot[3] == 255, "flat grey under one directional light");

		// a right-leaning and then an up-leaning map
		s.brush = .(200, 1);
		s.normalAzimuth = 0; s.normalTilt = 40;
		Drag(s, .NormalBrush, 0, 16, 63, 16);
		Check(s.PreviewNormalLayer != null, "painted layer is previewed");
		let undo = s.document.History.UndoCount;
		let revision = s.Revision;
		let dirty = s.document.IsDirty;
		let right = Center(s, shot);
		s.SetPreviewLight(0, From(180));
		let left = Center(s, shot);
		Check(right > left + 40, scope $"red leans right ({right} vs {left})");
		s.SetPreviewStrength(0);
		Check(Math.Abs(Center(s, shot) - flat) <= 1, "strength 0 is flat");
		s.SetPreviewStrength(1);
		Check(s.document.History.UndoCount == undo && s.Revision == revision && s.document.IsDirty == dirty, "preview settings leave the document alone");
		s.normalAzimuth = 90;
		Drag(s, .NormalBrush, 0, 16, 63, 16);
		s.SetPreviewLight(0, From(90));
		let above = Center(s, shot);
		s.SetPreviewLight(0, From(-90));
		let below = Center(s, shot);
		Check(above > below + 40, scope $"green leans up ({above} vs {below})");
		// DirectX map: right in its own convention, upside down as a sprite reads it
		Check(s.FlipActiveGreen() && s.ToolConvention == .DirectX, "flip to DirectX");
		s.SetPreviewLight(0, From(90));
		Check(Math.Abs(Center(s, shot) - above) <= 2, "DirectX map previews by its own green");
		s.SetPreviewAsSprite(true);
		Check(Math.Abs(Center(s, shot) - below) <= 2, "as a sprite reads it, DirectX is upside down");
		s.SetPreviewAsSprite(false);

		// colour comes from the layers below the map, or from a picture
		s.document.Find(s.activeLayerId).visible = true;
		s.AddLayer();
		let colour = s.activeLayerId;
		s.palette.foreground = .(200, 40, 40, 255);
		s.FillSelection();
		s.MoveLayer(colour, -1);
		s.RenderLitPreview(shot, out w, out h);
		Check(shot[0] > shot[1] + 50, "the layer below colours the preview");
		let picture = scope String()..AppendF("{}/normal-colour.png", sDir);
		let green = scope ImageDocument(4, 2);
		green.FillRect(green.AddRasterLayer("g"), green.CanvasRect, .(20, 220, 20, 255));
		let error = scope String();
		Check(green.ExportPng(picture, error) && s.LoadPreviewAlbedo(picture, error), scope $"colour picture ({error})");
		s.RenderLitPreview(shot, out w, out h);
		Check(shot[1] > shot[0] + 50, "the picture colours the preview");
		Check(!s.LoadPreviewAlbedo(scope $"{sDir}/missing.png", error..Clear()) && s.PreviewPicturePath == picture, "a missing picture keeps the last one");
		s.ClearPreviewPicture();
		s.SetPreviewLayers(0, colour);
		s.RenderLitPreview(shot, out w, out h);
		Check(shot[0] > shot[1] + 50, "a chosen colour layer");
		s.SetPreviewLayers(0, 0);

		// lights
		Check(!s.AddPreviewLight(.Global) && s.AddPreviewLight(.Point) && s.PreviewLightCount == 2 && s.SelectedPreviewLight == 1, "add point light");
		s.RemovePreviewLight(0);
		var point = s.PreviewLight(0);
		point.range = 0.6f; point.height = 0.15f;
		s.SetPreviewLight(0, point);
		Check(s.MovePreviewLight(0, 0.1f, 0.5f), "drag point light");
		s.RenderLitPreview(shot, out w, out h);
		let nearLeft = Mean(shot, w, 2, 12, 8, 8), farRight = Mean(shot, w, w - 10, 12, 8, 8);
		Check(nearLeft > farRight + 40, scope $"point light lights where it is ({nearLeft} vs {farRight})");
		s.MovePreviewLight(0, 0.9f, 0.5f);
		s.RenderLitPreview(shot, out w, out h);
		Check(Mean(shot, w, w - 10, 12, 8, 8) > Mean(shot, w, 2, 12, 8, 8) + 40, "and follows a drag");
		s.RemovePreviewLight(0);
		s.RenderLitPreview(shot, out w, out h);
		Check(shot[0] == 0 && shot[1] == 0 && shot[3] == 255, "no lights and no ambient is black");
		s.AddPreviewLight(.Directional);
		s.MovePreviewLight(0, 0.5f, 0.0f);
		Check(Math.Abs(s.PreviewLight(0).azimuth - 90) < 0.01f && Math.Abs(s.PreviewLight(0).elevation - 45) < 0.01f, "aim from above");
		s.MovePreviewLight(0, 0.5f, 0.5f);
		Check(s.PreviewLight(0).elevation == 90, "aim from straight ahead");
		var bad = s.PreviewLight(0);
		bad.intensity = Float.NaN;
		let before = s.PreviewRevision;
		Check(!s.SetPreviewLight(0, bad) && !s.SetPreviewLight(3, .()) && s.PreviewRevision == before, "bad light refused");
		bad.intensity = 100; bad.elevation = -5;
		Check(s.SetPreviewLight(0, bad) && s.PreviewLight(0).intensity == 8 && s.PreviewLight(0).elevation == 0, "values held to range");
		while (s.AddPreviewLight(.Point)) { }
		SpriteLightSet set = default;
		s.PreviewLightSet(ref set);
		Check(s.PreviewLightCount == SpriteLighting.MaxLights && set.count == SpriteLighting.MaxLights, "no more lights than a sprite takes");

		// a large canvas previews smaller, keeping its shape
		s.New(1536, 512);
		s.RenderLitPreview(shot, out w, out h);
		Check(w == ImageEditorSession.PreviewMaxSide && h == 128 && shot.Count == w * h * 4, scope $"large preview {w}x{h}");
		s.ShowNormalPreview(.SideBySide);
		Check(s.PreviewMode == .SideBySide && s.tool == .NormalBrush, "show preview");
	}

	public static int Run(StringView dir)
	{
		sFailed = sChecks = sSteps = 0;
		sDir.Set(dir);
		Tools();
		Preview();
		let sample = scope ImageEditorSession();
		Author(sample);
		Check(sample.document.layers.Count == 2 && sample.ActiveNormalReport.IsValid, "sample map is valid");
		if (!SamplePath.IsEmpty)
		{
			let error = scope String();
			Check(sample.SaveAs(SamplePath, error), scope $"sample saved to {SamplePath} ({error})");
		}
		Console.WriteLine(scope $"D8d normal-editor {sSteps} command steps, {sChecks} checks");
		Console.WriteLine(scope $"D8d normal-editor RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
