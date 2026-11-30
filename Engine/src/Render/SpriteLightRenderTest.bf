using System;
using System.IO;
using System.Collections;
using System.Diagnostics;

namespace Tallow;

/// D8c render gate (`--sprite-light-test <sample project> [--sprite-light-captures <folder> | --sprite-light-record]`,
/// needs a window).
///
/// Handedness: a pyramid normal map under a light from one side must be brightest on that side of the screen, also when
/// the sprite is flipped or rotated. Model: each of those pictures matches unlit sprites coloured with what
/// SpriteLighting.Shade gives at the same points. Independence: Light 2D changes neither unlit sprites nor meshes, and
/// a lit sprite with no light is black. Regression: the sample's flat, sloped and detailed sprites against the
/// committed captures (`--sprite-light-record` rewrites them).
class SpriteLightRenderApp : Application
{
	const int32 Size = 256;
	const int WarmFrames = 20;
	/// A capture matches if no more than this share of its pixels differ by more than CaptureTolerance in a channel.
	const float CaptureShare = 0.002f;
	const int CaptureTolerance = 3;

	public int32 Result;
	public static String ProjectFolder = new .() ~ delete _;
	public static String CaptureFolder = new .() ~ delete _;
	public static bool Record;

	enum Lamp { None, Right, Above, PointRight }

	/// One lit picture of the pyramid sprite.
	struct Case
	{
		public StringView name;
		public Lamp lamp;
		public bool flip;
		public float turn;
		public float strength;
		public bool directX;

		public this(StringView name, Lamp lamp, bool flip = false, float turn = 0, float strength = 1, bool directX = false)
		{
			this.name = name; this.lamp = lamp; this.flip = flip; this.turn = turn; this.strength = strength; this.directX = directX;
		}
	}

	static Case[?] sCases = .(
		.("light-right", .Right),
		.("light-above", .Above),
		.("flipped-right", .Right, true),
		.("flipped-above", .Above, true),
		.("turned-right", .Right, false, 90),
		.("turned-above", .Above, false, 90),
		.("point-right", .PointRight),
		.("strength-0", .Right, false, 0, 0),
		.("directx-above", .Above, false, 0, 1, true),
		.("no-light", .None));

	/// Where each picture is measured, in metres: the middle of the right, left, top and bottom of the screen.
	static Vector3[4] sPoints = .(.(0.5f, 0, 0), .(-0.5f, 0, 0), .(0, 0.5f, 0), .(0, -0.5f, 0));

	enum Stage { Lit, Model, Unlit, UnlitLit, Mesh, MeshLit, Captures, Done }

	Scene mScene ~ delete _;
	Scene mSample ~ delete _;
	RenderView mView ~ delete _;
	CompareShot mShot ~ delete _;
	Camera mCamera;
	GameObject mPyramid;
	GameObject mLamp;
	GameObject mMesh;
	List<GameObject> mModel = new .() ~ delete _;
	List<uint8> mUnlitPicture = new .() ~ delete _;
	float[4] mLitValues;
	String mDir = new .() ~ delete _;
	Stage mStage = .Lit;
	int mCase;
	int mFrame;
	int mFailed;
	bool mStarted;

	protected override bool LoadsPlayerQuality => false;

	public this()
	{
		Title.Set("Sprite light render test");
		Width = 640;
		Height = 360;
	}

	void Fail(StringView what)
	{
		Console.WriteLine(scope $"FAIL: D8c sprite-render: {what}");
		mFailed++;
		Result = 1;
	}

	protected override bool OnInit()
	{
		mDir.Set(scope $"{Path.GetTempPath(.. scope .())}tallow-sprite-light-{Process.CurrentId}");
		Directory.CreateDirectory(mDir).IgnoreError();
		Assets.ProjectPath.Set(scope $"{ProjectFolder}/src");
		mSample = new Scene();
		let text = scope String();
		if (File.ReadAllText(scope $"{ProjectFolder}/src/Scenes/Lit.tscene", text) case .Err || !SceneSerializer.Load(mSample, text))
		{
			Console.WriteLine(scope $"FAIL: D8c sprite-render: no sample scene in {ProjectFolder}");
			Result = 1;
			return false;
		}

		mScene = new Scene();
		let cameraObject = mScene.CreateGameObject("Camera");
		cameraObject.Transform.Position = .(0, 0, -10);
		mCamera = cameraObject.AddComponent<Camera>();
		mCamera.orthographic = true;
		mCamera.orthographicSize = 1;
		mPyramid = mScene.CreateGameObject("Pyramid");
		var sprite = mPyramid.AddComponent<SpriteRenderer>();
		sprite.size = .(2, 2);
		sprite.color = .(0.7f, 0.7f, 0.7f, 1);
		sprite.textureFilter = .Point;
		sprite.alphaMode = .Opaque;
		sprite.unlit = false;
		mLamp = mScene.CreateGameObject("Lamp");
		mLamp.AddComponent<Light2D>();
		for (int i < 4)
		{
			let actor = mScene.CreateGameObject(scope $"Model {i}");
			actor.Transform.Position = sPoints[i];
			var patch = actor.AddComponent<SpriteRenderer>();
			patch.size = .(0.25f, 0.25f);
			patch.alphaMode = .Opaque;
			actor.SetActive(false);
			mModel.Add(actor);
		}
		mView = new RenderView(10);
		mView.CapturesReflections = false;
		mView.AllowPostAa = false;
		mScene.StartPlay();
		mSample.StartPlay();
		return true;
	}

	protected override void OnShutdown() => Directory.DelTree(mDir).IgnoreError();

	void NextShot()
	{
		delete mShot;
		mShot = new CompareShot();
		mFrame = 0;
	}

	void SetUpCase()
	{
		let which = sCases[mCase];
		for (let patch in mModel)
			patch.SetActive(false);
		mPyramid.SetActive(true);
		mPyramid.Transform.Rotation = Quaternion.Euler(0, 0, which.turn);
		var sprite = mPyramid.GetComponent<SpriteRenderer>();
		sprite.flipX = which.flip;
		sprite.flipY = which.flip;
		sprite.normalStrength = which.strength;
		sprite.normalMap = which.directX ? "Sprites/sloped_directx_n.png" : "Sprites/sloped_n.png";
		mLamp.SetActive(which.lamp != .None);
		var light = mLamp.GetComponent<Light2D>();
		light.type = which.lamp == .PointRight ? .Point : .Directional;
		light.intensity = 1;
		light.range = 4;
		light.height = 0;
		mLamp.Transform.Position = which.lamp == .PointRight ? .(1.5f, 0, -0.6f) : .Zero;
		// A directional light shines along its forward: from the right or from above, 53 degrees off the camera's axis.
		Vector3 forward = which.lamp == .Above ? .(0, -0.8f, 0.6f) : .(-0.8f, 0, 0.6f);
		mLamp.Transform.Rotation = Quaternion.LookRotation(forward, .(0, 1, 0));
		NextShot();
	}

	/// Replaces the lit sprite by unlit patches coloured as SpriteLighting.Shade says the lit picture should be.
	bool SetUpModel()
	{
		let which = sCases[mCase];
		let sprite = mPyramid.GetComponent<SpriteRenderer>();
		let data = sprite.Data;
		let name = which.directX ? "sloped_directx_n" : "sloped_n";
		int32 width = 0, height = 0;
		let pixels = Native.tn_image_load(scope String(scope $"{ProjectFolder}/src/Sprites/{name}.png").CStr(), &width, &height);
		if (pixels == null)
		{
			Fail(scope $"cannot read {name}.png");
			return false;
		}
		defer Native.tn_image_free(pixels);
		let cameraData = mCamera.GetCameraData(Size, Size);
		let world = mPyramid.Transform.LocalToWorld;
		let frame = SpriteLighting.Frame(data, world, cameraData, .Zero);
		SpriteLightSet set = default;
		SpriteLighting.Gather(mScene, cameraData, Frustum(cameraData.projection * cameraData.view, false), null, ref set);
		let turn = Quaternion.Euler(0, 0, -which.turn);
		for (int i < 4)
		{
			let local = turn * sPoints[i];
			var u = local.x / 2 + 0.5f, v = 0.5f - local.y / 2;
			if (data.flipX) u = 1 - u;
			if (data.flipY) v = 1 - v;
			let x = Math.Clamp((int32)(u * width), 0, width - 1), y = Math.Clamp((int32)(v * height), 0, height - 1);
			// Read as the shader does: always the OpenGL convention.
			var mapped = NormalMap.Decode(pixels + (y * width + x) * 4, .OpenGL);
			mapped.x *= which.strength;
			mapped.y *= which.strength;
			let light = SpriteLighting.Shade(set, frame, sPoints[i], mapped);
			float Stored(float linear) => Math.Pow((float)Math.Pow(data.color.r, 2.2f) * linear, 1 / 2.2f);
			var patch = mModel[i].GetComponent<SpriteRenderer>();
			patch.color = .(Stored(light.x), Stored(light.y), Stored(light.z), 1);
			mModel[i].SetActive(true);
		}
		mPyramid.SetActive(false);
		NextShot();
		return true;
	}

	float Luminance(Vector3 point)
	{
		let x = (int)((point.x / 2 + 0.5f) * Size), y = (int)((0.5f - point.y / 2) * Size);
		let p = mShot.Pixels.CArray() + (y * Size + x) * 4;
		return p[0] * 0.2126f + p[1] * 0.7152f + p[2] * 0.0722f;
	}

	/// The screen sides must come out in the order the light's direction says.
	void CheckSides(Case which)
	{
		let right = mLitValues[0], left = mLitValues[1], top = mLitValues[2], bottom = mLitValues[3];
		Console.WriteLine(scope $"D8c sprite-render {which.name}: right {right:0.0}, left {left:0.0}, top {top:0.0}, bottom {bottom:0.0}");
		bool Alike(float a, float b) => Math.Abs(a - b) <= 3;
		switch (which.lamp)
		{
		case .Right:
			if (which.strength == 0)
			{
				if (!(Alike(right, left) && Alike(right, top) && Alike(right, bottom) && right > 40))
					Fail("strength 0 is not flat");
			}
			else if (!(right > top + 8 && top > left + 8 && Alike(top, bottom)))
				Fail(scope $"{which.name}: red is not lit from the right");
		case .Above:
			// A DirectX map is not converted: read as OpenGL its green is upside down.
			let near = which.directX ? bottom : top, far = which.directX ? top : bottom;
			if (!(near > right + 8 && right > far + 8 && Alike(left, right)))
				Fail(scope $"{which.name}: green is not lit from {(which.directX ? "below" : "above")}");
		case .PointRight:
			if (!(right > top + 8 && top > left + 8 && Alike(top, bottom)))
				Fail("the point light does not light the side facing it");
		case .None:
			if (right > 2 || left > 2 || top > 2 || bottom > 2)
				Fail("a lit sprite with no light is not black");
		}
	}

	void SetUpIndependence(Stage stage)
	{
		for (let patch in mModel)
			patch.SetActive(false);
		let isMesh = stage == .Mesh || stage == .MeshLit;
		mPyramid.SetActive(!isMesh);
		var sprite = mPyramid.GetComponent<SpriteRenderer>();
		sprite.unlit = true;
		sprite.texture = "Sprites/detailed.png";
		if (isMesh && mMesh == null)
		{
			mMesh = mScene.CreateGameObject("Mesh");
			mMesh.AddComponent<MeshRenderer>().mesh = "builtin:cube";
			mMesh.Transform.Rotation = Quaternion.Euler(30, 40, 0);
			let sun = mScene.CreateGameObject("Sun");
			sun.Transform.Rotation = Quaternion.Euler(50, -30, 0);
			sun.AddComponent<Light>().type = .Directional;
		}
		// The "Lit" stages add a bright 2D global light and a point light.
		mLamp.SetActive(stage == .UnlitLit || stage == .MeshLit);
		var light = mLamp.GetComponent<Light2D>();
		light.type = .Global;
		light.color = .(1, 0.2f, 0.2f, 1);
		light.intensity = 4;
		NextShot();
	}

	void SetUpCapture()
	{
		mCamera = mSample.Find("Camera").GetComponent<Camera>();
		if (mCase < 3)
		{
			mCamera.GameObject.Transform.Position = .((mCase - 1) * SpriteLightSample.Spacing, 0, -10);
			mCamera.orthographicSize = 1.125f;
		}
		else
		{
			mCamera.GameObject.Transform.Position = .(0, 0, -10);
			mCamera.orthographicSize = 3.75f;
		}
		NextShot();
	}

	void CompareCapture(StringView name, StringView shot)
	{
		let reference = scope $"{ProjectFolder}/captures/{name}.png";
		if (Record)
		{
			Directory.CreateDirectory(scope $"{ProjectFolder}/captures").IgnoreError();
			File.Delete(reference).IgnoreError();
			if (File.Copy(shot, reference) case .Err)
				Fail(scope $"cannot record {reference}");
			else
				Console.WriteLine(scope $"D8c sprite-render recorded {name}");
			return;
		}
		int32 width = 0, height = 0;
		let pixels = Native.tn_image_load(reference.CStr(), &width, &height);
		if (pixels == null || width != Size || height != Size)
		{
			Fail(scope $"no {Size}x{Size} reference capture {reference}");
			if (pixels != null)
				Native.tn_image_free(pixels);
			return;
		}
		defer Native.tn_image_free(pixels);
		int differing = 0, largest = 0;
		for (int i < Size * Size)
		{
			int most = 0;
			for (int c < 3)
				most = Math.Max(most, Math.Abs((int)mShot.Pixels[i * 4 + c] - (int)pixels[i * 4 + c]));
			if (most > CaptureTolerance)
				differing++;
			largest = Math.Max(largest, most);
		}
		Console.WriteLine(scope $"D8c sprite-render capture {name}: {differing} pixels differ by more than {CaptureTolerance}, largest {largest}");
		if (differing > CaptureShare * Size * Size)
			Fail(scope $"capture {name} changed");
	}

	protected override void OnUpdate()
	{
		(mStage == .Captures ? mSample : mScene).Update();
		AssetLoader.Update();
	}

	protected override void OnRender()
	{
		if (mStage == .Done)
			return;
		if (!mStarted)
		{
			mStarted = true;
			SetUpCase();
		}
		let scene = mStage == .Captures ? mSample : mScene;
		mView.Resize(Size, Size);
		mView.Render(scene, mCamera.GetCameraData(Size, Size));
		if (mFrame++ < WarmFrames)
			return;
		let path = scope String();
		if (mStage == .Captures && !CaptureFolder.IsEmpty)
			path.AppendF("{}/{}.png", CaptureFolder, CaptureName);
		else
			path.AppendF("{}/shot.png", mDir);
		if (!mShot.Step(mView, Size, Size, path))
		{
			if (mFrame > 600)
			{
				Fail("no picture came back");
				Finish();
			}
			return;
		}
		Advance(path);
	}

	StringView CaptureName => mCase < 3 ? SpriteLightSample.Names[mCase] : "all";

	void Advance(StringView path)
	{
		switch (mStage)
		{
		case .Lit:
			for (int i < 4)
				mLitValues[i] = Luminance(sPoints[i]);
			CheckSides(sCases[mCase]);
			mStage = .Model;
			if (!SetUpModel())
				Finish();
		case .Model:
			for (int i < 4)
			{
				let expected = Luminance(sPoints[i]);
				if (Math.Abs(expected - mLitValues[i]) > 4)
					Fail(scope $"{sCases[mCase].name}: point {i} is {mLitValues[i]:0.0}, the shading model gives {expected:0.0}");
			}
			if (++mCase < sCases.Count)
			{
				mStage = .Lit;
				SetUpCase();
				return;
			}
			mStage = .Unlit;
			SetUpIndependence(mStage);
		case .Unlit, .Mesh:
			mUnlitPicture.Clear();
			mUnlitPicture.AddRange(Span<uint8>(mShot.Pixels.CArray(), Size * Size * 4));
			mStage++;
			SetUpIndependence(mStage);
		case .UnlitLit, .MeshLit:
			let what = mStage == .UnlitLit ? "an unlit sprite" : "a mesh";
			int varied = 0, changed = 0;
			for (int i < Size * Size * 4)
			{
				if (mShot.Pixels[i] != mShot.Pixels[i % 4]) varied++;
				if (Math.Abs((int)mShot.Pixels[i] - (int)mUnlitPicture[i]) > 1) changed++;
			}
			Console.WriteLine(scope $"D8c sprite-render {what} with 2D lights: {changed} bytes changed");
			// The cube covers the middle of the picture only, so its middle differs from the corner.
			int middle = 0;
			for (int c < 3)
				middle += Math.Abs((int)mShot.Pixels[(Size / 2 * Size + Size / 2) * 4 + c] - (int)mShot.Pixels[c]);
			if (varied == 0 || (mStage == .MeshLit && middle < 10))
				Fail(scope $"{what} did not draw");
			if (changed > 0)
				Fail(scope $"2D lights changed {what}");
			if (mStage == .UnlitLit)
			{
				mStage = .Mesh;
				SetUpIndependence(mStage);
				return;
			}
			mStage = .Captures;
			mCase = 0;
			SetUpCapture();
		case .Captures:
			CompareCapture(CaptureName, path);
			if (++mCase < 4)
				SetUpCapture();
			else
				Finish();
		case .Done:
		}
	}

	void Finish()
	{
		mStage = .Done;
		Console.WriteLine(scope $"D8c sprite-render RESULT {(mFailed == 0 ? "PASS" : "FAIL")}");
		Close();
	}
}
