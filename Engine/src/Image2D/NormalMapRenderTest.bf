using System;
using System.IO;
using System.Collections;
using System.Diagnostics;

namespace Tallow;

/// D8b handedness render (`--normalmap-render-test [out.png]`, needs a window): a flat quad facing the camera, lit
/// from the upper right. The reference picture tilts real vertex normals right, left, up and down in its four
/// quadrants; the other pictures wear a normal map exported from an image document that stores the same four leans,
/// and each quadrant's brightness says which reference direction the mesh shader read. Drawn with upright texture
/// coordinates, mirrored in U, and with the map stored DirectX style (green must then read upside down).
class NormalMapRenderApp : Application
{
	const int32 Size = 256;
	const int WarmFrames = 20;

	public int32 Result;
	public static String OutputPath = new .() ~ delete _;

	enum Case { Reference, Upright, Mirrored, DirectX, Count }

	/// What the render found and D8b left as it was: fs_mesh.sc's derivative frame points the tangent against U, so a
	/// normal map's red reads mirrored (green matches the OpenGL convention). Fixing the shader changes how existing
	/// scenes look; clear this with that fix.
	const bool MeshReadsRedMirrored = true;

	Scene mScene ~ delete _;
	RenderView mView ~ delete _;
	Mesh mUpright ~ delete _;
	Mesh mMirrored ~ delete _;
	Mesh mReference ~ delete _;
	float[4] mReferenceLight;
	Camera mCamera;
	GameObject mQuad;
	CompareShot mShot ~ delete _;
	String mDir = new .() ~ delete _;
	int mCase = -1;
	int mFrame;
	int mFailed;

	protected override bool LoadsPlayerQuality => false;

	public this()
	{
		Title.Set("Normal map render test");
		Width = 640;
		Height = 360;
	}

	void Fail(StringView what)
	{
		Console.WriteLine(scope $"FAIL: D8b normal-render: {what}");
		mFailed++;
		Result = 1;
	}

	/// Canonical directions (+Y up the picture) of the quadrants: top left, top right, bottom left, bottom right.
	static Vector3[4] Leans = .(.(0.6f, 0, 0.8f), .(-0.6f, 0, 0.8f), .(0, 0.6f, 0.8f), .(0, -0.6f, 0.8f));

	bool WriteMap(StringView path, NormalYConvention convention)
	{
		let doc = scope ImageDocument(64, 64);
		let layer = doc.AddRasterLayer("normals");
		for (int32 y < 64)
			for (int32 x < 64)
			{
				let p = layer.pixels.Ptr + (y * 64 + x) * 4;
				NormalMap.Encode(NormalMap.Normalize(Leans[(y / 32) * 2 + x / 32]), convention, p);
				p[3] = 255;
			}
		doc.exportSettings.texture.Filter = .Nearest;
		doc.exportSettings.texture.Content = .Normal;
		doc.exportSettings.texture.NormalY = convention;
		let error = scope String();
		if (!doc.Export(scope $"{mDir}/doc.timage", error, null))
		{
			Fail(error);
			return false;
		}
		// Export writes doc.png beside the document; each map gets its own name.
		File.Delete(path).IgnoreError();
		if (File.Move(scope $"{mDir}/doc.png", path) case .Err)
		{
			Fail("could not rename the exported map");
			return false;
		}
		File.Move(scope $"{mDir}/doc.png.import", scope $"{path}.import").IgnoreError();
		return true;
	}

	static Mesh MakeQuad(bool mirrored)
	{
		let mesh = new Mesh();
		mesh.Name.Set(mirrored ? "NormalQuadMirrored" : "NormalQuad");
		const float h = 1;
		let left = mirrored ? 1.0f : 0.0f, right = 1 - left;
		let n = Vector3(0, 0, -1);
		// The picture upright: V 0 at the top.
		mesh.AddVertex(.(-h, -h, 0), n, .White, .(left, 1));
		mesh.AddVertex(.(-h, h, 0), n, .White, .(left, 0));
		mesh.AddVertex(.(h, h, 0), n, .White, .(right, 0));
		mesh.AddVertex(.(h, -h, 0), n, .White, .(right, 1));
		mesh.AddTriangle(0, 1, 2);
		mesh.AddTriangle(0, 2, 3);
		mesh.RecalculateBounds();
		mesh.Upload();
		return mesh;
	}

	/// Four quadrants whose vertex normals lean as the map's quadrants do (+X right, +Y up, toward the camera).
	static Mesh MakeReference()
	{
		let mesh = new Mesh();
		mesh.Name.Set("NormalReference");
		for (int q < 4)
		{
			let x = (q % 2) - 1.0f, y = -(float)(q / 2);
			let n = NormalMap.Normalize(.(Leans[q].x, Leans[q].y, -Leans[q].z));
			let first = mesh.AddVertex(.(x, y, 0), n, .White);
			mesh.AddVertex(.(x, y + 1, 0), n, .White);
			mesh.AddVertex(.(x + 1, y + 1, 0), n, .White);
			mesh.AddVertex(.(x + 1, y, 0), n, .White);
			mesh.AddTriangle(first, first + 1, first + 2);
			mesh.AddTriangle(first, first + 2, first + 3);
		}
		mesh.RecalculateBounds();
		mesh.Upload();
		return mesh;
	}

	protected override bool OnInit()
	{
		mDir.Set(scope $"{Path.GetTempPath(.. scope .())}tallow-normal-render-{Process.CurrentId}");
		Directory.CreateDirectory(mDir).IgnoreError();
		if (!WriteMap(scope $"{mDir}/opengl.png", .OpenGL) || !WriteMap(scope $"{mDir}/directx.png", .DirectX))
			return false;
		for (let name in StringView[?]("opengl", "directx"))
			File.WriteAllText(scope $"{mDir}/{name}.tmat",
				scope $"color 1 1 1\nmetallic 0\nroughness 1\nflatShading 0\nnormalMap \"{mDir}/{name}.png\"\n").IgnoreError();
		File.WriteAllText(scope $"{mDir}/plain.tmat", "color 1 1 1\nmetallic 0\nroughness 1\nflatShading 0\n").IgnoreError();
		mReference = MakeReference();
		mUpright = MakeQuad(false);
		mMirrored = MakeQuad(true);
		mScene = new Scene();
		mScene.Environment.ambientIntensity = 0;
		let cameraObject = mScene.CreateGameObject("Camera");
		cameraObject.Transform.Position = .(0, 0, -10);
		mCamera = cameraObject.AddComponent<Camera>();
		mCamera.orthographic = true;
		mCamera.orthographicSize = 1;
		let sun = mScene.CreateGameObject("Sun");
		// Travelling down, left and into the screen: it comes from the upper right, mostly from the right.
		sun.Transform.Rotation = Quaternion.LookRotation(.(-0.6f, -0.3f, 0.742f), .(0, 1, 0));
		let light = sun.AddComponent<Light>();
		light.type = .Directional;
		light.intensity = 1;
		mQuad = mScene.CreateGameObject("Quad");
		mQuad.AddComponent<MeshRenderer>();
		mView = new RenderView(10);
		mView.CapturesReflections = false;
		mView.AllowPostAa = false;
		mScene.StartPlay();
		return true;
	}

	protected override void OnShutdown() => Directory.DelTree(mDir).IgnoreError();

	void StartCase()
	{
		var renderer = mQuad.GetComponent<MeshRenderer>();
		let which = (Case)mCase;
		renderer.material = scope $"{mDir}/{which == .Reference ? "plain" : which == .DirectX ? "directx" : "opengl"}.tmat";
		renderer.Proxy.RuntimeMesh = which == .Reference ? mReference : which == .Mirrored ? mMirrored : mUpright;
		delete mShot;
		mShot = new CompareShot();
		mFrame = 0;
	}

	protected override void OnUpdate()
	{
		mScene.Update();
		AssetLoader.Update();
	}

	protected override void OnRender()
	{
		if (mCase >= (int)Case.Count)
			return;
		if (mCase < 0)
		{
			mCase = 0;
			StartCase();
		}
		mView.Resize(Size, Size);
		mView.Render(mScene, mCamera.GetCameraData(Size, Size));
		if (mFrame++ < WarmFrames)
			return;
		let path = scope String();
		if (!OutputPath.IsEmpty && mCase == (int)Case.Upright)
			path.Set(OutputPath);
		else
			path.AppendF("{}/shot-{}.png", mDir, mCase);
		if (!mShot.Step(mView, Size, Size, path))
		{
			if (mFrame > 600)
			{
				Fail("no picture came back");
				Close();
			}
			return;
		}
		Measure((Case)mCase);
		if (++mCase < (int)Case.Count)
		{
			StartCase();
			return;
		}
		if (MeshReadsRedMirrored)
			Console.WriteLine("D8b normal-render NOTE: green matches the OpenGL convention; fs_mesh.sc reads red mirrored (known, unchanged)");
		Console.WriteLine(scope $"D8b normal-render RESULT {(mFailed == 0 ? "PASS" : "FAIL")}");
		Close();
	}

	/// The luminance at the middle of each screen quadrant against the reference quadrant the shader should have read.
	void Measure(Case which)
	{
		float[4] screen = default;
		for (int q < 4)
		{
			let x = Size / 4 + (q % 2) * Size / 2, y = Size / 4 + (q / 2) * Size / 2;
			let p = mShot.Pixels.CArray() + (y * Size + x) * 4;
			screen[q] = p[0] * 0.2126f + p[1] * 0.7152f + p[2] * 0.0722f;
		}
		Console.WriteLine(scope $"D8b normal-render {which}: top-left {screen[0]:0.0}, top-right {screen[1]:0.0}, bottom-left {screen[2]:0.0}, bottom-right {screen[3]:0.0}");
		if (which == .Reference)
		{
			mReferenceLight = screen;
			// Right is brightest, then up, down and left: the four directions can be told apart.
			if (!(screen[0] > screen[2] + 4 && screen[2] > screen[3] + 4 && screen[3] > screen[1] + 4))
				Fail("the reference normals are not lit from the upper right");
			return;
		}
		for (int q < 4)
		{
			// The reference direction an OpenGL reading shows here. Mirrored U moves the map's quadrants left to
			// right and turns +X round with them, so left and right stay put and only up and down trade places; a
			// DirectX map read as OpenGL trades the same two.
			var expected = q >= 2 && which != .Upright ? q ^ 1 : q;
			if (MeshReadsRedMirrored && expected < 2)
				expected ^= 1;
			if (Math.Abs(screen[q] - mReferenceLight[expected]) > 4)
				Fail(scope $"{which}: quadrant {q} is {screen[q]:0.0}, reference {expected} is {mReferenceLight[expected]:0.0}");
		}
	}
}
