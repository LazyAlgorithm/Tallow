using System;
using System.IO;
using System.Collections;
using System.Diagnostics;
using Bgfx;

namespace Tallow;

/// D7d measurements (`--image2d-vector-bench`, headless): CPU cost of turning representative vector layers into
/// pixels at the export scales, and the size of the geometry a runtime vector renderer would have to draw instead.
/// The drawings are generated with fixed arithmetic, so every run measures the same input. PASS means every case
/// parsed, composited the same pixels twice and exported; the numbers themselves are not gated.
/// See docs/2d-suite/evidence/d7/runtime-decision.md.
static class VectorBench
{
	public static readonly float[4] Scales = .(0.5f, 1, 2, 4);

	public class Case
	{
		public StringView name;
		public int32 width, height;
		public VectorDrawing drawing = new .() ~ delete _;
		public int paths;
		public int segments;

		public ImageDocument Document()
		{
			let doc = new ImageDocument(width, height);
			let text = scope String();
			drawing.Serialize(text);
			doc.AddVectorLayer("vector", text);
			return doc;
		}
	}

	/// Repeatable values in [0, 1).
	struct Sequence
	{
		uint32 mState;
		public this(uint32 seed) { mState = seed; }
		public float Next() mut
		{
			mState = mState &* 1664525 &+ 1013904223;
			return (float)(mState >> 8) / 16777216.0f;
		}
		public float Range(float low, float high) mut => low + (high - low) * Next();
	}

	static VectorStyle Style(uint8 r, uint8 g, uint8 b, uint8 a = 255, float stroke = 0)
	{
		var style = VectorStyle.Default;
		style.fillColor = .(r, g, b, a);
		style.stroke = stroke > 0;
		style.strokeColor = .(20, 20, 30, 255);
		if (stroke > 0) { style.strokeWidth = stroke; style.join = .Round; style.cap = .Round; }
		return style;
	}

	static void Add(Case c, delegate void(List<VectorPoint> points) shape, bool closed, VectorStyle style)
	{
		let points = scope List<VectorPoint>();
		shape(points);
		let node = c.drawing.AddPath("p", points, closed, style);
		c.paths++;
		c.segments += node.SegmentCount;
	}

	static void Rect(Case c, float x, float y, float w, float h, float radius, VectorStyle style) =>
		Add(c, scope (p) => VectorDrawing.Rectangle(p, x, y, w, h, radius), true, style);

	static void Oval(Case c, float x, float y, float rx, float ry, VectorStyle style) =>
		Add(c, scope (p) => VectorDrawing.Ellipse(p, x, y, rx, ry), true, style);

	static void Star(Case c, float x, float y, float radius, int sides, float inner, VectorStyle style) =>
		Add(c, scope (p) => VectorDrawing.Polygon(p, x, y, radius, sides, inner), true, style);

	static void Segment(Case c, Vector2 from, Vector2 to, VectorStyle style) =>
		Add(c, scope (p) => VectorDrawing.Line(p, from, to), false, style);

	/// A closed smooth curve of `anchors` Bézier anchors around a wobbling circle.
	static void Blob(Case c, ref Sequence random, float x, float y, float radius, int anchors, VectorStyle style)
	{
		let points = scope List<VectorPoint>();
		for (int i < anchors)
		{
			let angle = (float)i / anchors * 2 * Math.PI_f;
			let reach = radius * random.Range(0.6f, 1.2f);
			let dir = Vector2(Math.Cos(angle), Math.Sin(angle));
			let handle = Vector2(-dir.y, dir.x) * (reach * 2 * Math.PI_f / anchors / 3);
			points.Add(.(Vector2(x, y) + dir * reach, handle * -1, handle, .Symmetric));
		}
		let node = c.drawing.AddPath("p", points, true, style);
		c.paths++;
		c.segments += node.SegmentCount;
	}

	static Case New(List<Case> cases, StringView name, int32 width, int32 height)
	{
		let c = new Case() { name = name, width = width, height = height };
		cases.Add(c);
		return c;
	}

	public static void Build(List<Case> cases)
	{
		// A 64 px toolbar icon.
		let icon = New(cases, "icon", 64, 64);
		Rect(icon, 4, 4, 56, 56, 12, Style(40, 90, 200, 255, 2));
		Oval(icon, 32, 32, 20, 20, Style(240, 240, 250));
		Star(icon, 32, 32, 15, 5, 6, Style(250, 180, 20, 255, 1.5f));
		for (int i < 3)
			Segment(icon, .(16, 48 + i * 4), .(48, 48 + i * 4), Style(0, 0, 0, 255, 2));

		// A menu panel: 24 rounded buttons, each with a round badge and a text-like bar.
		let panel = New(cases, "ui-panel", 512, 256);
		Rect(panel, 0, 0, 512, 256, 16, Style(30, 34, 44, 235, 2));
		for (int row < 6)
			for (int column < 4)
			{
				let x = 12.0f + column * 124, y = 12.0f + row * 40;
				Rect(panel, x, y, 116, 32, 8, Style(70, 90, 130, 255, 1.5f));
				Oval(panel, x + 18, y + 16, 9, 9, Style(230, 200, 90));
				Rect(panel, x + 36, y + 12, 66, 8, 4, Style(220, 225, 235));
			}

		// A character-sized picture of 120 overlapping smooth shapes, a third of them translucent.
		let character = New(cases, "character", 256, 256);
		var random = Sequence(7);
		for (int i < 120)
		{
			let x = random.Range(48, 208), y = random.Range(32, 224), radius = random.Range(6, 36);
			let color = Style((uint8)random.Range(40, 250), (uint8)random.Range(40, 250), (uint8)random.Range(40, 250),
				((i % 3) == 0) ? (uint8)150 : (uint8)255, 1.5f);
			Blob(character, ref random, x, y, radius, 6, color);
		}

		// A full-screen backdrop: sky, 12 hills and 300 trees.
		let background = New(cases, "background", 1920, 1080);
		random = Sequence(11);
		Rect(background, 0, 0, 1920, 1080, 0, Style(120, 180, 235));
		for (int i < 12)
			Blob(background, ref random, i * 175.0f, 900 + (i % 3) * 60, 320, 8, Style(60, (uint8)(120 + i * 8), 70));
		for (int i < 300)
		{
			let x = random.Range(0, 1920), y = random.Range(620, 1060), radius = random.Range(12, 34);
			Rect(background, x - 3, y, 6, radius * 1.4f, 0, Style(90, 60, 40));
			Oval(background, x, y - radius * 0.5f, radius * 0.8f, radius, Style(30, (uint8)random.Range(90, 170), 50, 255, 2));
		}

		// Many small outlined stars: a deliberately heavy layer.
		let dense = New(cases, "dense", 1024, 1024);
		random = Sequence(23);
		for (int i < 2000)
		{
			let x = random.Range(0, 1024), y = random.Range(0, 1024), radius = random.Range(6, 20);
			Star(dense, x, y, radius, 5, radius * 0.45f,
				Style((uint8)random.Range(40, 250), (uint8)random.Range(40, 250), (uint8)random.Range(40, 250), 220, 1));
		}
	}

	public static double Median(List<double> values)
	{
		if (values.IsEmpty) return 0;
		values.Sort();
		return (values[(values.Count - 1) / 2] + values[values.Count / 2]) / 2;
	}

	static double Ms(int64 from) => (Stopwatch.GetTimestamp() - from) / 1000.0;

	public static int Run()
	{
		let cases = scope List<Case>();
		defer { ClearAndDeleteItems!(cases); }
		Build(cases);
		let dir = scope $"{Path.GetTempPath(.. scope .())}tallow-vector-bench-{Process.CurrentId}";
		Directory.CreateDirectory(dir).IgnoreError();
		defer { Directory.DelTree(dir).IgnoreError(); }
		int failures = 0;
#if DEBUG
		Console.WriteLine("vector-bench: Debug build (use Release for the recorded timings)");
#endif
		Console.WriteLine("| case | scale | output px | paths | segments | source bytes | parse ms | geometry ms | coverage ms | composite ms | export ms | PNG bytes | RGBA8 KiB | with mips KiB | shapes | vertices | triangles | writes/pixel |");
		Console.WriteLine("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|");
		for (let c in cases)
		{
			let doc = c.Document(); defer delete doc;
			let layer = doc.layers[0];
			for (let scale in Scales)
			{
				let error = scope String();
				if (!doc.ScaledSize(scale, var width, var height, error))
				{
					failures++; Console.WriteLine(scope $"FAIL: {c.name} {scale}x: {error}");
					continue;
				}
				let parse = scope List<double>(), geometry = scope List<double>(), coverage = scope List<double>();
				let composite = scope List<double>(), export = scope List<double>();
				let row = scope List<float>(); row.Count = width * 4;
				let first = scope List<uint8>(), pixels = scope List<uint8>();
				int shapes = 0;
				int64 vertices = 0, triangles = 0, writes = 0;
				let started = Stopwatch.GetTimestamp();
				// At least 5 samples, then as many as fit in a second (at most 50).
				while (parse.Count < 5 || (parse.Count < 50 && Ms(started) < 1000))
				{
					let drawing = scope VectorDrawing();
					var from = Stopwatch.GetTimestamp();
					if (!drawing.Parse(layer.vectorSource, error))
					{
						failures++; Console.WriteLine(scope $"FAIL: {c.name}: {error}");
						break;
					}
					parse.Add(Ms(from));
					from = Stopwatch.GetTimestamp();
					let raster = scope VectorRaster(drawing, width, height, 0, 0, (double)width / c.width, (double)height / c.height);
					geometry.Add(Ms(from));
					from = Stopwatch.GetTimestamp();
					for (int32 y < height)
					{
						Internal.MemSet(row.Ptr, 0, row.Count * sizeof(float));
						raster.RenderRow(y, row.Ptr);
					}
					coverage.Add(Ms(from));
					shapes = raster.ShapeCount; vertices = raster.VertexCount; triangles = raster.TriangleCount; writes = raster.PixelWrites;
					from = Stopwatch.GetTimestamp();
					if (!doc.CompositeScaled(pixels, width, height, error))
					{
						failures++; Console.WriteLine(scope $"FAIL: {c.name} {scale}x: {error}");
						break;
					}
					composite.Add(Ms(from));
					if (first.IsEmpty) first.AddRange(pixels);
					else if (!ImageDocument.SameBytes(first, pixels))
					{
						failures++; Console.WriteLine(scope $"FAIL: {c.name} {scale}x: two composites differ");
						break;
					}
				}
				let png = scope $"{dir}/{c.name}.png";
				for (int i < 3)
				{
					let from = Stopwatch.GetTimestamp();
					if (!doc.ExportAs(png, .Png, 0, error, null, scale))
					{
						failures++; Console.WriteLine(scope $"FAIL: {c.name} {scale}x: {error}");
						break;
					}
					export.Add(Ms(from));
				}
				let bytes = scope List<uint8>();
				File.ReadAll(png, bytes).IgnoreError();
				int64 mips = 0;
				for (int32 w = width, h = height;; w = Math.Max(1, w / 2), h = Math.Max(1, h / 2))
				{
					mips += (int64)w * h * 4;
					if (w == 1 && h == 1) break;
				}
				Console.WriteLine(scope $"| {c.name} | {scale} | {width}x{height} | {c.paths} | {c.segments} | {layer.vectorSource.Length} | {Median(parse):0.000} | {Median(geometry):0.000} | {Median(coverage):0.000} | {Median(composite):0.000} | {Median(export):0.000} | {bytes.Count} | {(int64)width * height * 4 / 1024} | {mips / 1024} | {shapes} | {vertices} | {triangles} | {(double)writes / ((int64)width * height):0.00} |");
			}
		}
		Console.WriteLine(scope $"D7d vector-bench RESULT {(failures == 0 ? "PASS" : "FAIL")}");
		return failures == 0 ? 0 : 1;
	}
}

/// D7d measurements (`--image2d-vector-bench gpu`, needs a window): what drawing the exported raster textures costs
/// through the sprite pass. Each representative drawing is exported at 1x and 2x, then drawn 1 and 100 times, texel
/// for pixel, into a 1920x1080 view; the medians of the sprite pass's GPU time and of the CPU time of the whole
/// view's render call are printed.
class VectorDrawBenchApp : Application
{
	const int32 ViewWidth = 1920;
	const int32 ViewHeight = 1080;
	const int WarmFrames = 30;
	const int SampleFrames = 180;

	public int32 Result;

	struct Phase
	{
		public int caseIndex;
		public float scale;
		public int count;
	}

	Scene mScene ~ delete _;
	RenderView mView ~ delete _;
	Camera mCamera;
	String mDir = new .() ~ delete _;
	List<VectorBench.Case> mCases = new .() ~ DeleteContainerAndItems!(_);
	List<Phase> mPhases = new .() ~ delete _;
	List<GameObject> mSprites = new .() ~ delete _;
	List<double> mPassMs = new .() ~ delete _;
	List<double> mRenderMs = new .() ~ delete _;
	int mPhase = -1;
	int mFrame;
	Vector2 mSpriteSize;
	bool mVsyncOff;

	protected override bool LoadsPlayerQuality => false;

	public this()
	{
		Title.Set("Vector draw bench");
		Width = 1280;
		Height = 720;
	}

	void Fail(StringView what)
	{
		Console.WriteLine(scope $"FAIL: vector-draw-bench: {what}");
		Result = 1;
		Close();
	}

	protected override bool OnInit()
	{
		mDir.Set(scope $"{Path.GetTempPath(.. scope .())}tallow-vector-draw-bench-{Process.CurrentId}");
		Directory.CreateDirectory(mDir).IgnoreError();
		VectorBench.Build(mCases);
		// The baseline: the same view with no sprite at all.
		mPhases.Add(.() { caseIndex = -1 });
		for (int i < mCases.Count)
			for (let scale in float[2](1, 2))
			{
				let doc = mCases[i].Document(); defer delete doc;
				let error = scope String();
				if (!doc.ExportAs(TexturePath(i, scale, .. scope .()), .Png, 0, error, null, scale))
				{
					Console.WriteLine(scope $"FAIL: vector-draw-bench: {error}");
					return false;
				}
				for (let count in int[2](1, 100))
					mPhases.Add(.() { caseIndex = i, scale = scale, count = count });
			}
		mScene = new Scene();
		let cameraObject = mScene.CreateGameObject("Camera");
		cameraObject.Transform.Position = .(0, 0, -10);
		mCamera = cameraObject.AddComponent<Camera>();
		mCamera.orthographic = true;
		// 100 texels a metre: one texel per pixel.
		mCamera.orthographicSize = ViewHeight / 200.0f;
		mView = new RenderView(10);
		mView.CapturesReflections = false;
		mView.AllowPostAa = false;
		mScene.StartPlay();
		Tallow.Profiler.Enabled = true;
		bgfx.set_debug((uint32)bgfx.DebugFlags.Profiler, .() { idx = uint16.MaxValue }, 0);
		Console.WriteLine(scope $"vector-draw-bench: renderer {StringView(bgfx.get_renderer_name(bgfx.get_renderer_type()))}, view {ViewWidth}x{ViewHeight}, {SampleFrames} frames per case");
		Console.WriteLine("| case | scale | texture px | sprites | batches | sprite pixels (M) | sprite pass GPU ms | view render CPU ms |");
		Console.WriteLine("|---|---|---|---|---|---|---|---|");
		return true;
	}

	protected override void OnShutdown() => Directory.DelTree(mDir).IgnoreError();

	void TexturePath(int caseIndex, float scale, String path) => path.AppendF("{}/{}-{}x.png", mDir, mCases[caseIndex].name, scale);

	void StartPhase(Phase phase)
	{
		for (let sprite in mSprites)
			mScene.Destroy(sprite);
		mSprites.Clear();
		mPassMs.Clear();
		mRenderMs.Clear();
		mFrame = 0;
		mSpriteSize = .Zero;
		if (phase.caseIndex < 0)
			return;
		let c = mCases[phase.caseIndex];
		mSpriteSize = .(c.width * phase.scale, c.height * phase.scale);
		let path = TexturePath(phase.caseIndex, phase.scale, .. scope .());
		// Spread over the part of the view that keeps a whole sprite inside it (centred when it is larger).
		let rangeX = Math.Max(0, ViewWidth - mSpriteSize.x), rangeY = Math.Max(0, ViewHeight - mSpriteSize.y);
		for (int i < phase.count)
		{
			let actor = mScene.CreateGameObject("sprite");
			float x = 0, y = 0;
			if (phase.count > 1)
			{
				x = ((i % 10) / 9.0f - 0.5f) * rangeX;
				y = ((i / 10) / 9.0f - 0.5f) * rangeY;
			}
			actor.Transform.Position = .(Math.Round(x) / 100, Math.Round(y) / 100, 0);
			let sprite = actor.AddComponent<SpriteRenderer>();
			sprite.texture = path;
			// The natural size comes from the source size: one texel per pixel at 100 texels a metre.
			sprite.sourceSize = mSpriteSize;
			sprite.sortingOrder = (int32)i;
			mSprites.Add(actor);
		}
	}

	protected override void OnUpdate()
	{
		if (!mVsyncOff)
		{
			Gfx.SetVsync(false);
			mVsyncOff = true;
		}
		mScene.Update();
		AssetLoader.Update();
	}

	protected override void OnRender()
	{
		if (Result != 0)
			return;
		if (mPhase < 0 || mFrame >= WarmFrames + SampleFrames)
		{
			if (mPhase >= 0)
				Report(mPhases[mPhase]);
			if (Result != 0)
				return;
			if (++mPhase >= mPhases.Count)
			{
				Console.WriteLine("D7d vector-draw-bench RESULT PASS");
				Close();
				return;
			}
			StartPhase(mPhases[mPhase]);
		}
		mView.Resize(ViewWidth, ViewHeight);
		let from = Stopwatch.GetTimestamp();
		mView.Render(mScene, mCamera.GetCameraData(ViewWidth, ViewHeight));
		let renderMs = (Stopwatch.GetTimestamp() - from) / 1000.0;
		if (mFrame++ < WarmFrames)
			return;
		mRenderMs.Add(renderMs);
		let stats = bgfx.get_stats();
		if (stats == null || stats.gpuTimerFreq <= 0 || stats.viewStats == null)
			return;
		for (int i < stats.numViews)
		{
			var view = ref stats.viewStats[i];
			if (StringView(&view.name[0]).Contains("Sprites"))
				mPassMs.Add((double)(view.gpuTimeEnd - view.gpuTimeBegin) * 1000.0 / stats.gpuTimerFreq);
		}
	}

	void Report(Phase phase)
	{
		let drawn = phase.caseIndex < 0 ? 0 : (int)SpritePass.GatheredCount;
		if (drawn != phase.count)
		{
			Fail(scope $"{drawn} sprites drawn, expected {phase.count}");
			return;
		}
		if (phase.count > 0 && mPassMs.Count < SampleFrames / 2)
		{
			Fail("no GPU timing for the sprite pass");
			return;
		}
		let name = phase.caseIndex < 0 ? "(empty view)" : mCases[phase.caseIndex].name;
		let pixels = Math.Min(mSpriteSize.x, ViewWidth) * Math.Min(mSpriteSize.y, ViewHeight) * phase.count / 1e6f;
		let pass = scope String("-");
		if (phase.count > 0)
		{
			pass.Clear();
			pass.AppendF("{:0.0000}", VectorBench.Median(mPassMs));
		}
		Console.WriteLine(scope $"| {name} | {phase.scale} | {(int)mSpriteSize.x}x{(int)mSpriteSize.y} | {phase.count} | {phase.count == 0 ? 0 : SpritePass.BatchCount} | {pixels:0.00} | {pass} | {VectorBench.Median(mRenderMs):0.000} |");
	}
}
