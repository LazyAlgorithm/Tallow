using System;
using System.Collections;
using Bgfx;

namespace Tallow;

/// Owns the window, the graphics device and the main loop. The editor and built players both derive from it.
///
/// Common command line options:
///   --renderer vulkan|opengl|gles|metal|d3d11|d3d12   pick a graphics backend
///   --frames N                                         quit after N frames
///   --screenshot file.png                              save the last frame before quitting (with --frames)
///   --headless                                         no window or renderer (dedicated servers)
///   --window-size WIDTHxHEIGHT                         open the window at this size (pixel captures)
///   --fixed-step                                       every frame advances exactly one fixed tick, however
///                                                      long it took (automated tests, replays, benchmarks)
///   --input-script <file>                              press keys and controller buttons at given frames in place
///                                                      of the real devices (InputScript; automated runs)
///   --crash-test                                       crash on purpose at frame 100, to check a build's crash
///                                                      report and its private symbols
///   --clod-test <mesh>                                 build a mesh's cluster LOD hierarchy with no window, check it
///                                                      and exit 0 or 1 (builtin:sphere_smooth, sphere:512x300, a model)
///   --gpu-driven on|off                                draw big meshes from clusters picked on the graphics card (or
///                                                      not), whatever the quality setting says
///   --gpu-debug-view <name> [--gpu-debug-mip N]       show clusters, lod, triangles, hzb, residency, vt, fog or the cloud rays instead of the lit picture
///   --gpu-occlusion on|off                             leave out what is hidden behind other things in the GPU-driven
///                                                      path (on by default, with the camera's occlusion culling)
///   --gi-history-scale N                               multiplier for probe lighting history (0 to 1)
///   --gpu-no-local-shadows                             draw point and spot light shadows the usual way
///   --gpu-pixel-error PX                               how many pixels of error a cluster level may have before a finer one
///                                                      is used (1; lower = more triangles, fewer holes)
///   --gpu-feedback-interval N                       frames between processing geometry feedback and requesting another read
///   --gpu-driven-caps-off                              act as if compute shaders / indirect draws were missing (fallback test)
///   --gpu-driven-min-triangles N                       the fewest triangles a mesh needs to be drawn that way (2000)
///   --cook-streaming <staging> [--cook-kinds <file>]  the export's cooking step: .tmips/.tvt beside pictures, .tclod/.tclodp
///   --sprite-script <file>                             runs Sprite Editor commands from a text file and exits
///   --tilemap-script <file>                            runs Tilemap Editor commands on the project's assets and exits (with --game)
///   --animation2d-script <file>                        runs 2D Animation editor commands on the project's assets and exits
///                                                      (with --game); --animation2d-editor-test checks the editor
///   --motion2d-script <file>                           runs 2D motion editor commands on the project's assets and exits
///                                                      (with --game); --motion2d-editor-test checks the editor
///   --rig2d-script <file>                              runs 2D rig editor commands on the project's assets and exits
///                                                      (with --game); --rig2d-editor-test checks the editor
///   --cook-sprite-atlases <staging>                    the export's atlas step: .tatlasc beside each .tatlas under
///                                                      <staging>/Assets, no window
///   --cook-rigs2d <staging>                            the export's 2D rig step: .trig2dc beside each .trig2d under
///                                                      <staging>/Assets, no window
///   --skeleton2d-test                                  check 2D skeletal rigs, posing and drawing with no window
///   --cook-motions2d <staging>                         the export's 2D motion step: .tmotion2dc beside each .tmotion2d
///                                                      under <staging>/Assets, no window
///   --motion2d-test                                    check skeletal motions, their playback and animators, no window
///   --skin2d-test                                      check 2D skinning deformation, deterministic playback and
///                                                      events with no window
///   --skin2d-bench [gpu --skin2d-shader <folder>]      measure CPU 2D skinning by stage (no window), or with gpu
///                                                      compare it with a vertex shader prototype (tools/skin2d_bench.py)
///   --cook-skyboxes <staging> --cook-list <file>  the export's skybox step: <skybox>.sky16.ktx beside each listed skybox
///                                                      under <staging>/.cache/clod, no window (Streaming/StreamingCook.bf)
///   --streaming-test                                   check the streaming core (page files, pools, IO threads, the
///                                                      feedback ring) with no window, and exit 0 or 1
///   --daynight-test --full-day <s> [--shots <dir>]     play a whole day in s seconds in a window and check the scene
///                                                      reacts (sky rebuilds, shadows, Only At Night lights)
///   --daynight-test                                    print the sun and moon through the day with no window and check
///                                                      the sun's path, the scene's sun light and saving (exit 1 on a failure)
///   --road-test                                        check junctions, bridges, tunnels and road meshes with no window
///   --curve-test                                       check curves and the meshes built along them with no window
///   --terrain-test                                     check voxel terrain with no window: packed samples, old and new
///                                                      sculpting files, and distant ground
///   --net2d-test                                       play a networked 2D physics scene, a host and two clients,
///                                                       with prediction and in lockstep on each 2D engine, no window
///                                                       (--net2d-case 0-5 runs one; 4 and 5 are the same in 3D)
///   --daynight-net-test                                play a networked host and clients on loopback with no window and
///                                                      check the server-owned Day / Night clock (exit 1 on a failure)
///   --quality-test                                     switch each quality preset with no window, print the applied
///                                                      GPU-path and streaming values, check the quality file, exit 0 or 1
///   --cloud-test settings                              print the cloud settings with no window, check they save and reload
///                                                      through a scene file, exit 0 or 1
///   --cloud-test network                               play a networked host and clients on loopback with no window and
///                                                      check the clouds are the same on every peer with no cloud
///                                                      network state, exit 0 or 1
///   --cloud-test sky|volume|lighting|temporal|integration|quality|fallback
///                                                      draw the 2D backup / the raymarch / its lighting / the temporal
///                                                      blend and budget / the renderer integration (a building, the sun
///                                                      behind a deck, the reflection cube, the fog and a skybox) /
///                                                      each preset's cloud budget and the debug view / the 2D fallback
///                                                      where the raymarch cannot run (GL/GLES/WebGL, caps off, Low),
///                                                      and check them
///   --streaming-budget geo=MB,tex=MB,vt=MB             byte budgets of the streaming pools, in megabytes (any subset)
///   --no-geometry-streaming                            load every page of a big mesh whole instead of streaming them
///   --no-texture-streaming                             load big textures whole instead of streaming their mip levels
///   --streaming-log                                    print streaming requests and uploads
///   --gpu-driven-test [mesh]                           draw a crowd of a big mesh both ways, compare the pictures and
///                                                      the timings, and exit 0 or 1 (sphere:1000x700, a model)
///   --gpu-bench <scene> [--frames N] [--out f.json]    benchmark scene (mixed, crowd, closeup, stream, tiny or 1-5): old
///                                                      path then GPU path along one camera path, JSON out (Render/GpuBench.bf)
///   --image2d-vector-bench [gpu]                       measure vector layer rasterization (no window), or with gpu the
///                                                      draw cost of the exported textures (Image2D/VectorBench.bf)
[CSharpExpose]
class Application
{
	/// The window's title.
	public String Title = new .("Tallow") ~ delete _;
	/// The SDL window.
	public void* Window;
	/// The window's width, in pixels.
	public int32 Width = 1600;
	/// The window's height, in pixels.
	public int32 Height = 900;
	/// The window's size for the interface, in points: the same as Width and Height except on a screen with more
	/// than one pixel to a point (phones, high-density laptops), where the interface library measures in points and
	/// draws its text and shapes at full sharpness by itself.
	public float InterfaceWidth = 1600;
	public float InterfaceHeight = 900;
	/// False ends the program after this frame: `Application.Instance.Running = false` (or Quit) is how a game
	/// quits. In the editor, while the game is playing, it stops Play instead and leaves the editor open, so the same
	/// game code works in both. Close always ends the program.
	public bool Running
	{
		get => mRunning;
		set
		{
			if (!value && mRunning && OnQuitRequested())
				return;
			mRunning = value;
		}
	}

	/// Running with no window and no graphics (a dedicated server).
	public bool Headless;
	/// Simulated time instead of the wall clock: each frame is one FixedDeltaTime (--fixed-step).
	public bool FixedStep;
	/// Opens the window maximized.
	public bool StartMaximized;
	/// The command line, without the program's name.
	public List<String> Args = new .() ~ DeleteContainerAndItems!(_);

	bool mRunning = true;
	int32 mRendererOverride = -1;
	int64 mFrameLimit = -1;
	/// --crash-test: crash on purpose on frame 100, once the game is up, to check a build's crash report.
	bool mCrashTest;
	String mScreenshotPath = new .() ~ delete _;
	/// --input-script: scripted keys and buttons in place of the real devices.
	InputScript mInputScript ~ delete _;
	bool mInputScriptFailed;
	/// --profile-save: where the profiler's recording is written when the program ends.
	String mProfileSavePath = new .() ~ delete _;
	/// --profile-report: where a text report of the recording is written when the program ends.
	String mProfileReportPath = new .() ~ delete _;
	static ProfilerMarker sEventsMarker = .("Events and Input", .Other);
	static ProfilerMarker sFixedMarker = .("Fixed Update", .Scripts);
	static ProfilerMarker sUpdateMarker = .("Update", .Scripts);
	static ProfilerMarker sRenderMarker = .("Render", .Rendering);
	static ProfilerMarker sPresentMarker = .("Present (waiting for the GPU)", .Waiting);
	static ProfilerMarker sSleepMarker = .("Sleep (no vsync)", .Waiting);
	String mEngineRootHint = new .() ~ delete _;
	double mAccumulator;
	double mRealTime;
	uint64 mLastTicks;

	/// The application that is running.
	public static Application Instance;

	/// Quits the game: a built game closes; in the editor, Play stops.
	[CSharpExpose]
	public static void Quit()
	{
		if (Instance != null)
			Instance.Running = false;
	}

	/// Ends the program, even in the editor while playing.
	public void Close() => mRunning = false;

	/// For apps that use --frames for something else (--gpu-bench: the length of its camera path): the program no longer stops after that many frames.
	protected void ClearFrameLimit() => mFrameLimit = -1;

	/// Something asked to quit (Running set to false, or Quit). Return true to have handled it and keep running.
	protected virtual bool OnQuitRequested() => false;
	/// The window is being closed. Return true to keep running (the editor asks about unsaved changes first).
	protected virtual bool OnCloseRequested() => false;
	/// The frame an --input-script is at. A tool that starts the game later counts from there.
	protected virtual int64 InputScriptFrame => Time.FrameCount + 1;

	/// Sets Instance to this application.
	public this()
	{
		Instance = this;
	}

	/// Sets the icon shown in the window's title bar and the taskbar from an image file (PNG, JPG...).
	/// Call it once the window exists, for example from OnInit. Returns false if there is no window or the file cannot be read.
	public bool SetWindowIcon(StringView path)
	{
		if (Window == null)
			return false;
		int32 width = 0, height = 0;
		let pixels = Native.tn_image_load(scope String(path).CStr(), &width, &height);
		if (pixels == null)
			return false;
		// SDL copies the pixels, so the image can be released straight away.
		let surface = SDL.SDL_CreateSurfaceFrom(width, height, SDL.PIXELFORMAT_RGBA32, pixels, width * 4);
		let ok = surface != null && SDL.SDL_SetWindowIcon(Window, surface);
		// Editor windows dragged out of this one get the same icon.
		if (ok)
			ImGui.tn_imgui_set_window_icon(surface);
		if (surface != null)
			SDL.SDL_DestroySurface(surface);
		Native.tn_image_free(pixels);
		return ok;
	}

	protected virtual bool OnInit() => true;
	protected virtual void OnEvent(ref SDL.Event event) { }
	protected virtual void OnFixedUpdate() { }
	protected virtual void OnUpdate() { }
	protected virtual void OnRender() { }
	protected virtual void OnShutdown() { }

	/// Whether a switch is on the command line.
	/// Starts the streaming core with the budgets of the quality level, or of --streaming-budget geo=,tex=,vt= (MB).
	void StartStreaming()
	{
		int64 geo = 0, tex = 0, vt = 0;
		let text = scope String();
		if (GetArg("--streaming-budget", text))
		{
			for (let part in text.Split(','))
			{
				let eq = part.IndexOf('=');
				if (eq <= 0)
					continue;
				int64 mb = 0;
				if (int64.Parse(part.Substring(eq + 1)) case .Ok(let parsed))
					mb = parsed;
				else
					continue;
				let key = part.Substring(0, eq);
				if (key == "geo") geo = mb << 20;
				else if (key == "tex") tex = mb << 20;
				else if (key == "vt") vt = mb << 20;
			}
		}
		StreamingCore.Log = HasArg("--streaming-log");
		if (HasArg("--no-texture-streaming"))
			StreamedTextures.Enabled = false;
		if (HasArg("--no-geometry-streaming"))
		{
			GpuDriven.StreamGeometry = false;
			GpuDriven.StreamGeometryFromArgs = true;
		}
		StreamingCore.BudgetsFromArgs = geo > 0 || tex > 0 || vt > 0;
		StreamingCore.Start(2, geo, tex, vt);
	}

	public bool HasArg(StringView name)
	{
		for (let arg in Args)
		{
			if (arg == name)
				return true;
		}
		return false;
	}

	/// Whether the player's saved graphics settings are applied at start (the editor keeps its own).
	protected virtual bool LoadsPlayerQuality => true;

	/// Value following a named option, e.g. GetArg("--scene", path).
	public bool GetArg(StringView name, String value)
	{
		for (int i = 0; i + 1 < Args.Count; i++)
		{
			if (Args[i] == name)
			{
				value.Set(Args[i + 1]);
				return true;
			}
		}
		return false;
	}

	void ParseCommonArgs()
	{
		let value = scope String();
		if (GetArg("--renderer", value))
		{
			switch (value)
			{
			case "vulkan": mRendererOverride = (int32)bgfx.RendererType.Vulkan;
			case "opengl": mRendererOverride = (int32)bgfx.RendererType.OpenGL;
			case "gles": mRendererOverride = (int32)bgfx.RendererType.OpenGLES;
			case "metal": mRendererOverride = (int32)bgfx.RendererType.Metal;
			case "d3d11": mRendererOverride = (int32)bgfx.RendererType.Direct3D11;
			case "d3d12": mRendererOverride = (int32)bgfx.RendererType.Direct3D12;
			default: Log.Warning(scope $"Unknown renderer '{value}'");
			}
		}
		if (GetArg("--frames", value))
			mFrameLimit = SceneSerializer.ParseInt(value);
		GetArg("--screenshot", mScreenshotPath);
		GetArg("--engine-root", mEngineRootHint);
		// Bend skinned models on the CPU, to compare with the GPU (tallowengine.com/docs/gpu-skinning).
		if (HasArg("--cpu-skinning"))
			GpuSkinning.Enabled = false;
		// The analytic sky the OpenGL backends use, on any backend (to compare with the physical sky's tables).
		if (HasArg("--sky-preetham"))
			PhysicalSky.ForcePreetham = true;
		let gpuDriven = scope String();
		if (GetArg("--gpu-driven", gpuDriven))
		{
			if (gpuDriven == "on" || gpuDriven == "off")
				GpuDriven.Override = gpuDriven == "on" ? 1 : 0;
			else
				Log.Warning(scope $"--gpu-driven takes on or off, not '{gpuDriven}'");
		}
		// Pretend the card has no compute shaders or indirect draws (tests the fallback path).
		if (HasArg("--gpu-driven-caps-off"))
			GpuDriven.ForceUnavailable = true;
		let gpuOcclusion = scope String();
		if (GetArg("--gpu-occlusion", gpuOcclusion))
		{
			if (gpuOcclusion == "on" || gpuOcclusion == "off")
				{
					GpuDriven.Occlusion = gpuOcclusion == "on";
					GpuDriven.OcclusionFromArgs = true;
				}
			else
				Log.Warning(scope $"--gpu-occlusion takes on or off, not '{gpuOcclusion}'");
		}
		// --gpu-debug-view off|clusters|lod|triangles|hzb|residency|vt|fog-density|fog-light|clouds [--gpu-debug-mip N]:
		// draw a debug picture (the GPU-driven path's, the volumetric fog's cells, or the clouds' ray count).
		let debugView = scope String();
		if (GetArg("--gpu-debug-view", debugView))
		{
			let debugName = scope String(debugView)..ToLower();
			switch (debugName)
			{
			case "off": GpuDriven.View = .Off;
			case "clusters": GpuDriven.View = .Clusters;
			case "lod", "lodlevel": GpuDriven.View = .LodLevel;
			case "triangles": GpuDriven.View = .Triangles;
			case "hzb": GpuDriven.View = .Hzb;
			case "residency": GpuDriven.View = .Residency;
			case "vt", "vtpages": GpuDriven.View = .VtPages;
			case "fog", "fogdensity", "fog-density": GpuDriven.View = .FogDensity;
			case "foglight", "fog-light": GpuDriven.View = .FogLight;
			case "clouds", "cloudrays", "cloud-rays": GpuDriven.View = .Clouds;
			default: Log.Warning(scope $"--gpu-debug-view takes off, clusters, lod, triangles, hzb, residency, vt, fog-density, fog-light or clouds, not '{debugView}'");
			}
		}
		let debugMip = scope String();
		if (GetArg("--gpu-debug-mip", debugMip) && int32.Parse(debugMip) case .Ok(let mip))
			GpuDriven.DebugMip = Math.Max(mip, 0);
		if (HasArg("--gpu-no-local-shadows"))
			GpuDriven.LocalShadows = false;
		// Meshes with fewer triangles than this are drawn the usual way (default 2000): lower it to try small meshes.
		let minTriangles = scope String();
		if (GetArg("--gpu-driven-min-triangles", minTriangles) && int32.Parse(minTriangles) case .Ok(let triangles))
			GpuDriven.MinTriangles = Math.Max(triangles, 1);
		let pixelError = scope String();
		if (GetArg("--gpu-pixel-error", pixelError) && float.Parse(pixelError) case .Ok(let pixels))
		{
			GpuDriven.PixelError = Math.Clamp(pixels, 0.0f, 16);
			GpuDriven.PixelErrorFromArgs = true;
		}
		let feedbackInterval = scope String();
		if (GetArg("--gpu-feedback-interval", feedbackInterval))
		{
			if (int32.Parse(feedbackInterval) case .Ok(let interval) && interval > 0)
			{
				GpuDriven.FeedbackInterval = interval;
				Log.Info(scope $"GPU geometry feedback interval set to {interval} frames");
			}
			else
				Log.Warning("--gpu-feedback-interval expects a positive frame count");
		}
		let giHistory = scope String();
		if (GetArg("--gi-history-scale", giHistory))
		{
			if (float.Parse(giHistory) case .Ok(let scale) && scale >= 0 && scale <= 1)
				DynamicGI.RadianceHistoryScale = scale;
			else
				Log.Warning("--gi-history-scale expects a number from 0 to 1");
		}
		// --gpu-sw-raster off|classify|on [--gpu-sw-edge px]: the hybrid software raster for tiny triangles (classify counts only).
		let swRaster = scope String();
		if (GetArg("--gpu-sw-raster", swRaster))
		{
			if (swRaster == "off") GpuDriven.SwRaster = .Off;
			else if (swRaster == "classify") GpuDriven.SwRaster = .Classify;
			else if (swRaster == "on") GpuDriven.SwRaster = .On;
			else Log.Warning(scope $"--gpu-sw-raster takes off, classify or on, not '{swRaster}'");
		}
		let swEdge = scope String();
		if (GetArg("--gpu-sw-edge", swEdge) && float.Parse(swEdge) case .Ok(let edge))
			GpuDriven.SwEdgePixels = Math.Clamp(edge, 0.1f, 32);
		if (HasArg("--headless"))
			Headless = true;
		if (HasArg("--fixed-step"))
			FixedStep = true;
		if (HasArg("--crash-test"))
			mCrashTest = true;
		let inputScript = scope String();
		if (GetArg("--input-script", inputScript))
		{
			mInputScript = new .();
			let error = scope String();
			if (mInputScript.Load(inputScript, error))
				mInputScript.Begin();
			else
			{
				Log.Error(error);
				mInputScriptFailed = true;
			}
		}
		// Either one overrides how the game was built to start.
		if (HasArg("--fullscreen"))
			GameWindow.StartsFullscreen = true;
		if (HasArg("--windowed"))
			GameWindow.StartsFullscreen = false;
		let windowSize = scope String();
		if (GetArg("--window-size", windowSize))
		{
			let cross = windowSize.IndexOf('x');
			let width = cross > 0 ? SceneSerializer.ParseInt(windowSize.Substring(0, cross)) : 0;
			let height = cross > 0 ? SceneSerializer.ParseInt(windowSize.Substring(cross + 1)) : 0;
			if (width > 0 && height > 0)
			{
				GameWindow.StartWidth = (int32)width;
				GameWindow.StartHeight = (int32)height;
			}
			else
				Log.Warning(scope $"--window-size takes WIDTHxHEIGHT, not '{windowSize}'");
		}
	}

	/// Opens the window and runs frames until Running is false; returns the program's exit code.
	public int Run(String[] args)
	{
		// The main thread is the profiler's first, whatever else starts threads early.
		Profiler.NameThread("Main Thread");
		for (let arg in args)
			Args.Add(new String(arg));
		ParseCommonArgs();
		if (mInputScriptFailed)
			return 1;
		let clodTest = scope String();
		if (GetArg("--clod-test", clodTest))
			return ClusterMeshTest.Run(clodTest);
		let cookStaging = scope String();
		if (GetArg("--cook-streaming", cookStaging))
		{
			let cookKinds = scope String();
			GetArg("--cook-kinds", cookKinds);
			return StreamingCook.Run(cookStaging, cookKinds);
		}
		let skyboxStaging = scope String();
		if (GetArg("--cook-skyboxes", skyboxStaging))
		{
			let list = scope String();
			GetArg("--cook-list", list);
			return Skybox.Cook(skyboxStaging, list);
		}
		let atlasStaging = scope String();
		if (GetArg("--cook-sprite-atlases", atlasStaging))
			return SpriteAtlasPacker.CookFolder(atlasStaging);
		let rigStaging = scope String();
		if (GetArg("--cook-rigs2d", rigStaging))
			return Rig2D.CookFolder(rigStaging);
		if (HasArg("--skeleton2d-test"))
			return Skeleton2DTest.Run();
		let motionStaging = scope String();
		if (GetArg("--cook-motions2d", motionStaging))
			return Motion2D.CookFolder(motionStaging);
		if (HasArg("--motion2d-test"))
			return Motion2DTest.Run();
		if (HasArg("--skin2d-test"))
			return Skin2DTest.Run();
		if (HasArg("--stampede2d-adapter-test"))
			return Stampede2DPhysicsWorld.AdapterTest.Run();
		let physics2DThreads = scope String();
		if (GetArg("--physics2d-threads", physics2DThreads) && int32.Parse(physics2DThreads) case .Ok(let threadCount))
			Stampede2DPhysicsWorld.ThreadsOverride = threadCount;
		if (HasArg("--stampede2d-jobs-test"))
			return Stampede2DPhysicsWorld.JobsTest.Run();
#if BF_PLATFORM_LINUX
		if (HasArg("--physics2d-release-bench"))
			return Physics2DReleaseBench.Run(PhysicsBackends.Selected2D, HasArg("--physics2d-benchmark-match-budget"));
#endif
		let physicsTest = HasArg("--physics2d-test");
		let physicsTestScene = HasArg("--physics2d-test-scene");
		if (physicsTest || physicsTestScene)
		{
			let id = scope String("Rapier2D");
			if (HasArg("--physics2d-test-provider") &&
				(!GetArg("--physics2d-test-provider", id) || (id != "Rapier2D" && id != "Stampede2D")))
			{
				Console.WriteLine("FAIL: --physics2d-test-provider expects Rapier2D or Stampede2D");
				return 1;
			}
			let provider = PhysicsBackends.Find(id, .Two) as PhysicsBackend2D;
			if (provider == null)
			{
				Console.WriteLine(scope $"FAIL: {id} is not linked on this target");
				return 1;
			}
			if (physicsTest)
				return Physics2DTest.Run(provider);
			if (!Headless || !GetArg("--scene", scope String()))
			{
				Console.WriteLine("FAIL: --physics2d-test-scene expects --headless and --scene");
				return 1;
			}
			PhysicsBackends.Override2D(provider.Id);
			Console.WriteLine(scope $"D3a test scene provider {provider.Id}");
		}
		if (HasArg("--look-test"))
			return LocalControlsTest.Run();
		if (HasArg("--animator-test"))
			return AnimatorTest.Run();
		if (HasArg("--blendshape-test"))
			return BlendShapeTest.Run();
		if (HasArg("--particle-effect-test"))
			return ParticleEffectTest.Run();
		if (HasArg("--particle-sim-test"))
			return ParticleSimulationTest.Run();
		if (HasArg("--render2d-test"))
			return SpriteRendererTest.Run();
		if (HasArg("--sprite-asset-test"))
			return SpriteSheetTest.Run();
		if (HasArg("--sprite-atlas-test"))
			return SpriteAtlasTest.Run();
		if (HasArg("--sprite-reference-test"))
			return SpriteReferenceTest.Run();
		let spriteScript = scope String();
		if (GetArg("--sprite-script", spriteScript))
			return SpriteEditorSession.RunScriptFile(spriteScript);
		if (HasArg("--sprite-editor-test"))
			return SpriteEditorTest.Run();
		if (HasArg("--tileset-test"))
			return TileSetTest.Run();
		if (HasArg("--road-test"))
			return RoadTest.Run();
		if (HasArg("--curve-test"))
			return CurveTest.Run();
		if (HasArg("--terrain-test"))
			return VoxelTerrain.RunTest();
		if (HasArg("--tilemap-test"))
			return TilemapTest.Run();
		if (HasArg("--animator2d-test"))
			return Animator2DTest.Run();
		let tilemapScript = scope String();
		if (GetArg("--tilemap-script", tilemapScript))
			return TilemapEditorSession.RunScriptFile(tilemapScript);
		if (HasArg("--tilemap-editor-test"))
			return TilemapEditorTest.Run();
		let animation2dScript = scope String();
		if (GetArg("--animation2d-script", animation2dScript))
			return Animation2DScript.RunFile(animation2dScript);
		if (HasArg("--animation2d-editor-test"))
			return Animation2DEditorTest.Run();
		let motion2dScript = scope String();
		if (GetArg("--motion2d-script", motion2dScript))
			return Motion2DScript.RunFile(motion2dScript);
		if (HasArg("--motion2d-editor-test"))
			return Motion2DEditorTest.Run();
		let rig2dScript = scope String();
		if (GetArg("--rig2d-script", rig2dScript))
			return Rig2DScript.RunFile(rig2dScript);
		if (HasArg("--rig2d-editor-test"))
			return Rig2DEditorTest.Run();
		if (HasArg("--image2d-test"))
		{
			GetArg("--image2d-sample", ImageEditorTest.SamplePath);
			GetArg("--image2d-vector-sample", ImageVectorEditorTest.SamplePath);
			GetArg("--image2d-normal-sample", ImageNormalEditorTest.SamplePath);
			return ImageDocumentTest.Run();
		}
		if (HasArg("--normalmap-render-test"))
		{
			if (!(this is NormalMapRenderApp))
			{
				GetArg("--normalmap-render-test", NormalMapRenderApp.OutputPath);
				let test = scope NormalMapRenderApp();
				let code = test.Run(args);
				return code != 0 ? code : test.Result;
			}
		}
		if (HasArg("--sprite-light-test"))
		{
			if (!(this is SpriteLightRenderApp))
			{
				GetArg("--sprite-light-test", SpriteLightRenderApp.ProjectFolder);
				GetArg("--sprite-light-captures", SpriteLightRenderApp.CaptureFolder);
				SpriteLightRenderApp.Record = HasArg("--sprite-light-record");
				let test = scope SpriteLightRenderApp();
				let code = test.Run(args);
				return code != 0 ? code : test.Result;
			}
		}
		let imageDocument = scope String();
		if (GetArg("--image2d-export", imageDocument))
			return ImageDocument.ExportFile(imageDocument);
		let spriteSample = scope String();
		if (GetArg("--sprite-light-sample", spriteSample))
			return SpriteLightSample.Write(spriteSample);
		// The vector cost measurements (D7d): the CPU part needs no window, `gpu` draws the exported textures in one.
		let vectorBench = scope String();
		if (HasArg("--skin2d-bench"))
		{
			let mode = scope String();
			if (!GetArg("--skin2d-bench", mode) || mode != "gpu")
				return Skin2DBench.Run();
			if (!(this is Skin2DDrawBenchApp))
			{
				let bench = scope Skin2DDrawBenchApp();
				let code = bench.Run(args);
				return code != 0 ? code : bench.Result;
			}
		}
		if (HasArg("--image2d-vector-bench"))
		{
			if (!GetArg("--image2d-vector-bench", vectorBench) || vectorBench != "gpu")
				return VectorBench.Run();
			if (!(this is VectorDrawBenchApp))
			{
				let bench = scope VectorDrawBenchApp();
				let code = bench.Run(args);
				return code != 0 ? code : bench.Result;
			}
		}
		if (HasArg("--quality-test"))
			return QualityTest.Run();
		// The cloud settings check prints and round-trips every field with no window (C1b).
		let cloudTest = scope String();
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "settings")
			return CloudTest.RunSettings();
		// The cloud network check plays a host, a client and a late joiner on loopback with no window (C3c).
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "network")
			return CloudNetworkTest.Run();
		// The cloud screenshot check draws the 2D backup on the physical sky (C1c) and needs a window.
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "sky" && !(this is CloudTestApp))
		{
			let test = scope CloudTestApp();
			test.Run(args);
			return test.Result;
		}
		// The volumetric cloud check draws clear, broken and overcast skies and needs a window (C2a).
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "volume" && !(this is CloudVolumeTestApp))
		{
			let test = scope CloudVolumeTestApp();
			test.Run(args);
			return test.Result;
		}
		// The cloud lighting check draws noon, sunset, night and a sun behind a cloud, and needs a window (C2b).
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "lighting" && !(this is CloudLightingTestApp))
		{
			let test = scope CloudLightingTestApp();
			test.Run(args);
			return test.Result;
		}
		// The cloud temporal and budget check draws a still, a cut and a pan, and needs a window (C2c).
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "temporal" && !(this is CloudTemporalTestApp))
		{
			let test = scope CloudTemporalTestApp();
			test.Run(args);
			return test.Result;
		}
		// The renderer integration check draws a building, the sun behind a deck, a mirror ball and a skybox (C2d).
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "integration" && !(this is CloudIntegrationTestApp))
		{
			let test = scope CloudIntegrationTestApp();
			test.Run(args);
			return test.Result;
		}
		// The quality check draws the presets' cloud budgets, Low's 2D backup and the debug view (C3a).
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "quality" && !(this is CloudQualityTestApp))
		{
			let test = scope CloudQualityTestApp();
			test.Run(args);
			return test.Result;
		}
		// The fallback check draws the 2D backup with no raymarch on a backend that cannot march (C3b).
		if (GetArg("--cloud-test", cloudTest) && cloudTest == "fallback" && !(this is CloudFallbackTestApp))
		{
			let test = scope CloudFallbackTestApp();
			test.Run(args);
			return test.Result;
		}
		// --full-day plays a whole day in a window (D1e); without it the check needs no window.
		if (HasArg("--daynight-test") && HasArg("--full-day") && !(this is FullDayTestApp))
		{
			let test = scope FullDayTestApp();
			test.Run(args);
			return test.Result;
		}
		if (HasArg("--daynight-test") && !(this is FullDayTestApp))
			return DayNightTest.Run();
		// The networked clock check plays a host and clients on loopback with no window (N4a).
		if (HasArg("--daynight-net-test") && !(this is FullDayTestApp))
			return DayNightNetTest.Run();
		if (HasArg("--net2d-test"))
		{
			let only = scope String();
			if (GetArg("--net2d-case", only) && int32.Parse(only) case .Ok(let index))
				return Net2DTest.Run(index);
			return Net2DTest.Run();
		}
		let streamingTest = scope String();
		if (GetArg("--streaming-test", streamingTest) && streamingTest == "textures" && !(this is TextureStreamTestApp))
		{
			let test = scope TextureStreamTestApp();
			test.Run(args);
			return test.Result;
		}
		if (GetArg("--streaming-test", streamingTest) && streamingTest == "geometry" && !(this is GeometryStreamTestApp))
		{
			let test = scope GeometryStreamTestApp();
			test.Run(args);
			return test.Result;
		}
		if (GetArg("--streaming-test", streamingTest) && streamingTest == "vt" && !(this is VtStreamTestApp))
		{
			let test = scope VtStreamTestApp();
			test.Run(args);
			return test.Result;
		}
		if (HasArg("--streaming-test") && !(this is TextureStreamTestApp) && !(this is GeometryStreamTestApp) && !(this is VtStreamTestApp))
			return StreamingTest.Run();
		// The GPU-driven drawing check runs the whole application (it needs a window), as its own.
		if (HasArg("--gpu-driven-test") && !(this is GpuDrivenTestApp))
		{
			let test = scope GpuDrivenTestApp();
			test.Run(args);
			return test.Result;
		}
		// The sky check draws the sky at set times and needs a window (D1d).
		if (HasArg("--sky-test") && !(this is SkyTestApp))
		{
			let test = scope SkyTestApp();
			test.Run(args);
			return test.Result;
		}
		// The skybox check imports a skybox of every kind and draws each (S2a).
		if (HasArg("--skybox-test") && !(this is SkyboxTestApp))
		{
			let test = scope SkyboxTestApp();
			test.Run(args);
			return test.Result;
		}
		// The volumetric fog check draws a light shaft through a gap (V3a).
		if (HasArg("--vfog-test") && !(this is VolumetricFogTestApp))
		{
			let test = scope VolumetricFogTestApp();
			test.Run(args);
			return test.Result;
		}
		if (HasArg("--gpu-bench") && !(this is GpuBenchApp))
		{
			let bench = scope GpuBenchApp();
			bench.Run(args);
			return bench.Result;
		}
		StartStreaming();
		// A server with no window has no ears either.
		Audio.Disabled = Headless;

		if (!Headless)
		{
#if BF_PLATFORM_LINUX
			// The renderer is built for X11 windows; Wayland desktops run it through XWayland.
			SDL.SDL_SetHint("SDL_VIDEO_DRIVER", "x11");
#endif
			if (!SDL.SDL_Init(SDL.INIT_VIDEO | SDL.INIT_GAMEPAD))
			{
				Log.Error(scope $"SDL could not start: {StringView(SDL.SDL_GetError())}");
				return 1;
			}
			var flags = SDL.WINDOW_RESIZABLE | SDL.WINDOW_HIGH_PIXEL_DENSITY;
#if BF_PLATFORM_WASM
			// Phones: the interface at the screen's full sharpness, the 3D scene at a resolution the phone can keep up
			// with (the page also caps the pixel density at 2).
			if (WebPlatform.IsMobile)
				Gfx.UseMobileQuality();
#endif
#if BF_PLATFORM_ANDROID || BF_PLATFORM_IOS
			// A phone or tablet: the same mobile settings as a browser on a phone, and always the whole screen.
			Gfx.UseMobileQuality();
			flags |= SDL.WINDOW_FULLSCREEN;
#endif
#if BF_PLATFORM_IOS
			// bgfx draws with Metal into a Metal view in the window (native FillSwapChain).
			flags |= SDL.WINDOW_METAL;
#endif
			if (StartMaximized)
				flags |= SDL.WINDOW_MAXIMIZED;
			if (GameWindow.TakeStartState())
				flags |= SDL.WINDOW_FULLSCREEN;
			if (GameWindow.StartWidth > 0 && GameWindow.StartHeight > 0)
			{
				Width = GameWindow.StartWidth;
				Height = GameWindow.StartHeight;
			}
			Window = SDL.SDL_CreateWindow(Title.CStr(), Width, Height, flags);
			if (Window == null)
			{
				Log.Error(scope $"Could not create a window: {StringView(SDL.SDL_GetError())}");
				return 1;
			}
			SDL.SDL_GetWindowSizeInPixels(Window, &Width, &Height);
			if (!Gfx.LocateEngineAssets(mEngineRootHint) || !Gfx.Init(Window, Width, Height, mRendererOverride))
				return 1;
		}

		if (!OnInit())
		{
			Shutdown();
			return 1;
		}
		// The player's saved graphics settings (tallowengine.com/docs/quality), then --quality <low|medium|high|ultra> for this run.
		if (!Headless && LoadsPlayerQuality)
			Quality.Load();
		// To compare: textures without mip levels or compressed copies.
		Textures.Mipmaps = !HasArg("--no-mipmaps");
		Textures.UseCompressed = !HasArg("--no-compressed-textures");
		// To compare: shiny surfaces mirroring the ambient colours, as before reflection cubes.
		Reflections.Enabled = !HasArg("--no-reflections");
		let quality = scope String();
		if (GetArg("--quality", quality) && Quality.Parse(quality, let level))
			Quality.Set(level);
		// To compare: how many point and spot lights cast shadows (0: none).
		let shadowed = scope String();
		if (GetArg("--shadowed-lights", shadowed) && int32.Parse(shadowed) case .Ok(let count))
			RenderView.MaxShadowedLights = Math.Clamp(count, 0, LightClusters.MaxTiles);
		// To compare: lightmaps and baked light probes off (tallowengine.com/docs/baked-lighting).
		if (HasArg("--no-baked-lighting"))
			RenderView.UseBakedLighting = false;
		// The profiler (tallowengine.com/docs/profiler): --profile records from the start, --profile-listen [port] lets an editor
		// connect to watch this run (a dedicated server too), --profile-save <file> writes the recording at the end
		// and --profile-report <file> a text report of it (both record from the start).
		ProfilerModules.Install();
		GetArg("--profile-save", mProfileSavePath);
		GetArg("--profile-report", mProfileReportPath);
		if (HasArg("--profile") || !mProfileSavePath.IsEmpty || !mProfileReportPath.IsEmpty)
			Profiler.Enabled = true;
		if (HasArg("--profile-listen"))
		{
			var port = ProfilerServer.DefaultPort;
			let text = scope String();
			if (GetArg("--profile-listen", text) && int32.Parse(text) case .Ok(let number))
				port = (uint16)Math.Clamp(number, 1, 65535);
			ProfilerServer.Listen(port);
		}

		mLastTicks = SDL.SDL_GetTicksNS();
#if BF_PLATFORM_WASM
		// A web page must not loop forever: the browser would never get to draw or deliver input. The browser calls
		// Frame once per display refresh instead, and this call does not return.
		WebPlatform.RunMainLoop(this);
		return 0;
#else
		while (Running)
		{
			Frame();
			// Runs that are measured or scripted keep their pace.
			if (Window != null && mFrameLimit < 0 && mInputScript == null)
			{
				let wait = IdleWait;
				if (wait > 0)
					SDL.SDL_WaitEventTimeout(null, wait);
			}
		}
		Shutdown();
		return 0;
#endif
	}

	void PollWindowEvents()
	{
		SDL.Event event = default;
		while (SDL.SDL_PollEvent(&event))
		{
			switch (event.type)
			{
			case SDL.EVENT_QUIT:
				if (!OnCloseRequested())
					Close();
			// Editor windows dragged out of the main one are windows too: only the main window's own events
			// close the program or resize the frame (ImGui handles the others).
			case SDL.EVENT_WINDOW_CLOSE_REQUESTED:
				if (event.WindowId == SDL.SDL_GetWindowID(Window) && !OnCloseRequested())
					Close();
			case SDL.EVENT_WINDOW_PIXEL_SIZE_CHANGED:
				if (event.WindowId == SDL.SDL_GetWindowID(Window))
				{
					Width = event.WindowData1;
					Height = event.WindowData2;
					Gfx.Resize(Width, Height);
				}
			case SDL.EVENT_MOUSE_WHEEL:
				Input.OnWheel(event.WheelY);
			case SDL.EVENT_GAMEPAD_ADDED,SDL.EVENT_GAMEPAD_REMOVED:
				Gamepad.Rescan();
			case SDL.EVENT_FINGER_DOWN,SDL.EVENT_FINGER_UP,SDL.EVENT_FINGER_MOTION,SDL.EVENT_FINGER_CANCELED:
				Touch.OnEvent(ref event);
			default:
			}
			OnEvent(ref event);
		}
	}

	protected virtual void OnHeldRender() { }

	/// How many milliseconds to rest before the next frame unless an event comes first (0: none). For a program that has
	/// nothing to do, such as the editor while another window is in use.
	protected virtual int32 IdleWait => 0;

	/// A frame drawn (OnHeldRender) while OnUpdate has not finished: the editor at a breakpoint. The game does not move.
	protected void HeldFrame()
	{
		Watchdog.Beat();
		PollWindowEvents();
		let now = SDL.SDL_GetTicksNS();
		mRealTime += (double)(now - mLastTicks) / 1.0e9;
		Time.RealTime = (float)mRealTime;
		mLastTicks = now;
		bgfx.set_view_rect(0, 0, 0, (uint16)Width, (uint16)Height, 0, 1);
		OnHeldRender();
		bgfx.frame(0);
		Native.tn_gfx_commit_frame();
	}

	/// One pass of the main loop: events and input, fixed ticks, the frame update and drawing.
	public void Frame()
	{
		// An editor watching this run may have asked to start or stop recording.
		ProfilerServer.Update();
		Profiler.BeginFrame();
		sEventsMarker.Begin();
		Watchdog.Beat();
		// Steam delivers its events here; this does nothing unless the game has started Steam.
		Steam.Update();
		Watchdog.Stage = "anti-cheat: keeping the game's memory closed";
		AntiCheat.Maintain();
		Watchdog.Stage = "reading window events and input";
		if (!Headless)
		{
			PollWindowEvents();
			Input.Poll();
			if (mInputScript != null)
			{
				mInputScript.Apply(InputScriptFrame);
				Input.SimulateEnd();
			}
			int32 pointsWide = 0, pointsHigh = 0;
			if (Window != null && SDL.SDL_GetWindowSize(Window, &pointsWide, &pointsHigh) && pointsWide > 0 && pointsHigh > 0)
			{
				InterfaceWidth = pointsWide;
				InterfaceHeight = pointsHigh;
			}
			else
			{
				InterfaceWidth = Width;
				InterfaceHeight = Height;
			}
		}
		else if (mInputScript != null)
		{
			// With no window there is nothing to poll; the script is the whole of the input.
			Input.SimulateStep();
			mInputScript.Apply(InputScriptFrame);
			Input.SimulateEnd();
		}
		Profiler.End();

		let now = SDL.SDL_GetTicksNS();
		var delta = (double)(now - mLastTicks) / 1.0e9;
		mLastTicks = now;
		if (delta > 0.25)
			delta = 0.25;
		// One tick of simulated time a frame, so a run of N frames is N ticks on any machine.
		if (FixedStep)
			delta = (double)Time.FixedDeltaTime / Math.Clamp(Time.TickScale, 0.5f, 2.0f);
		Time.UnscaledDeltaTime = (float)delta;
		// Added up in a double: a float stops gaining short frames after a day or so.
		mRealTime += delta;
		Time.RealTime = (float)mRealTime;
		Time.DeltaTime = (float)delta * Time.TimeScale;
		Time.Advance(Time.DeltaTime);
		Time.FrameCount++;
		if (delta > 0)
			Time.SmoothedFps = Mathf.Lerp(Time.SmoothedFps, (float)(1.0 / delta), Time.SmoothedFps <= 0 ? 1.0f : 0.05f);

		LocalControls.BeginFrame();
		mAccumulator += delta * Time.TimeScale;
		int steps = 0;
		Watchdog.Stage = "running simulation ticks";
		var tickLength = (double)Time.FixedDeltaTime / Math.Clamp(Time.TickScale, 0.5f, 2.0f);
		while (mAccumulator >= tickLength && steps < 8)
		{
			using (sFixedMarker.Sample())
				OnFixedUpdate();
			LocalControls.EndTick();
			mAccumulator -= tickLength;
			steps++;
			tickLength = (double)Time.FixedDeltaTime / Math.Clamp(Time.TickScale, 0.5f, 2.0f);
		}
		if (steps == 8)
			mAccumulator = 0;
		Time.InterpolationAlpha = (float)Math.Min(mAccumulator / tickLength, 1.0);
		Watchdog.Stage = "running the frame update (scripts, UI, audio)";

		using (sUpdateMarker.Sample())
			OnUpdate();

		if (!Headless)
		{
			bgfx.set_view_rect(0, 0, 0, (uint16)Width, (uint16)Height, 0, 1);
			Watchdog.Stage = "drawing the scene";
			using (sRenderMarker.Sample())
				OnRender();
			Watchdog.Stage = "presenting the frame (graphics driver)";
			if (mFrameLimit > 0 && Time.FrameCount == mFrameLimit - 2 && !mScreenshotPath.IsEmpty)
				Native.tn_gfx_screenshot(mScreenshotPath.CStr());
			sPresentMarker.Begin();
			bgfx.frame(0);
			// A threaded web build draws into an offscreen framebuffer; this copies the frame to the page's canvas.
			Native.tn_gfx_commit_frame();
			Profiler.End();
		}
		else
		{
			// Dedicated servers have no vsync to pace them.
			sSleepMarker.Begin();
			SDL.SDL_DelayNS(1000000);
			Profiler.End();
		}
		// A dedicated server draws nothing, but a script's debug lines must not pile up there.
		DebugDraw.Lines.Clear();
		Gizmos.Lines.Clear();
		Gizmos.Triangles.Clear();
		Gizmos.OnTopLines.Clear();
		Gizmos.OnTopTriangles.Clear();
		Material.FreeUnused();
		// The GPU's times (bgfx's latest finished frame) and every module's counters go in with the frame.
		Profiler.EndFrame(Headless ? 0 : ProfilerModules.ReadGpu());

		if (mCrashTest && Time.FrameCount == 100)
			CrashReports.DeliberateCrash();
		if (mFrameLimit > 0 && Time.FrameCount >= mFrameLimit)
			Close();
	}

	/// Frees everything the application started (audio, loaders, graphics, the window).
	public void Shutdown()
	{
		Watchdog.EndWithin(8000);
		if (!mProfileSavePath.IsEmpty && !Profiler.Local.Save(mProfileSavePath))
			Log.Error(scope $"Could not write the profile {mProfileSavePath}");
		if (!mProfileReportPath.IsEmpty && !Profiler.Local.SaveReport(mProfileReportPath))
			Log.Error(scope $"Could not write the profile report {mProfileReportPath}");
		ProfilerServer.Stop();
		AntiCheat.Release();
		OnShutdown();
		AssetLoader.Shutdown();
		Profiler.Shutdown();
		StreamingCore.Stop();
		Jobs.Shutdown();
		VoiceChat.Shutdown();
		Audio.Shutdown();
		Steam.Shutdown();
		Assets.Clear();
		if (!Headless)
		{
			ShaderAsset.ReleaseAll();
			Compute.Shutdown();
			GpuParticles.Shutdown();
			GpuSkinning.Shutdown();
			GpuDriven.Shutdown();
			Reflections.Shutdown();
			PhysicalSky.Shutdown();
			Skybox.Shutdown();
			Textures.LogTotals();
			Reflections.LogTotals();
			RenderResources.Destroy();
			Gfx.Shutdown();
			if (Window != null)
				SDL.SDL_DestroyWindow(Window);
			SDL.SDL_Quit();
		}
		Watchdog.Stop();
	}
}
