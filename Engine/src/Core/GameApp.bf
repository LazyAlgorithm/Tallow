using System;
using System.Collections;
using System.IO;
using Bgfx;

namespace Tallow;

/// Runs a project as a game: the start scene in play mode, rendered straight to the window.
class GameApp : Application
{
	public String GameName = new .("Tallow") ~ delete _;
	public String StartScene = new .("Scenes/Main.tscene") ~ delete _;
	/// A built C# game's folder (CSharpRuntime.StartPackagedGame), or empty.
	public String ManagedGameFolder = new .() ~ delete _;
	bool mManagedStarted;
	Scene mScene ~ delete _;
	// One RenderView per camera of the scene, in draw order (29 view ids apart): the game's camera stack.
	List<RenderView> mViews = new .() ~ DeleteContainerAndItems!(_);
	/// The most cameras a frame draws (each RenderView uses 29 of bgfx's 256 view ids).
	const int32 MaxRenderedCameras = 8;
	bool mTooManyCameras;
	bool mGui;

	protected override void OnEvent(ref SDL.Event event)
	{
		if (mGui && !Input.HiddenFromInterface(event.type))
			ImGui.tn_imgui_event(&event);
	}

	protected override bool OnInit()
	{
		Title.Set(GameName);
		if (Window != null)
		{
			SDL.SDL_SetWindowTitle(Window, Title.CStr());
			// The export puts the project's icon beside the game.
			let icon = scope $"{GamePaths.GameFolder}icon.png";
			if (File.Exists(icon))
				SetWindowIcon(icon);
		}
		mScene = new Scene();
		let sceneArg = scope String();
		GetArg("--scene", sceneArg);
		if (!LoadScene(mScene, sceneArg)) return false;
		// --world-state <name or number>: start in that world state (for checks and screenshots).
		let stateArg = scope String();
		if (GetArg("--world-state", stateArg))
		{
			if (!mScene.SetWorldState(stateArg) && (int32.Parse(stateArg) case .Ok(let number)))
				mScene.WorldState = number;
		}
		if (!Headless)
		{
			mGui = ImGui.tn_imgui_init(Window, null, 1.0f);
		}
		// --physics2d-debug: draw the planar provider's debug lines over the game (D5f).
		if (HasArg("--physics2d-debug"))
			PhysicsDebug2D.InGame = true;
		mScene.StartPlay();
		return true;
	}

	protected virtual bool LoadScene(Scene scene, StringView overridePath)
	{
		let path = scope String();
		Assets.ResolvePath(overridePath.IsEmpty ? (StringView)StartScene : overridePath, path);
		if (!AssetPack.Exists(path))
		{
			Log.Error(scope $"Start scene missing: {path}");
			return false;
		}
		if (!SceneSerializer.LoadFromFile(scene, path)) return false;
		if (!ManagedGameFolder.IsEmpty && !mManagedStarted)
		{
			if (!CSharpRuntime.StartPackagedGame(scene, ManagedGameFolder))
				return false;
			mManagedStarted = true;
		}
		return true;
	}

	protected override void OnFixedUpdate()
	{
		mScene.FixedUpdate();
		if (HasArg("--trace") && Time.Tick % 20 == 0 && mScene.Network != null)
		{
			for (let identity in mScene.Network.Identities)
			{
				if (identity.GameObject.Name == "Player")
					Log.Info(scope $"tick {Time.Tick} player {identity.NetId & 0xff} owner {identity.ownerId} at {identity.Transform.Position}");
			}
		}
		if (Headless && Time.Tick % 300 == 0 && mScene.Network != null)
			Log.Info(scope $"tick {Time.Tick}: {mScene.Network.ClientCount} client(s), {mScene.Network.Identities.Count} networked objects");
	}

	protected override void OnUpdate()
	{
		// Scene packs that finished downloading (in a browser) join the others.
		AssetPack.Poll();
		SaveSystem.Update();
		SceneManager.Update(mScene);
		let camera = FindCamera();
		if (camera)
		{
			VoxelTerrain.ViewerPosition = camera.Transform.Position;
			Camera.ViewerPosition = camera.Transform.Position;
		}
		else if (mScene.Network != null && mScene.Network.Identities.Count > 0)
			VoxelTerrain.ViewerPosition = mScene.Network.Identities.Back.Transform.Position;
		// A server keeps the terrain loaded, and detailed, around every player as well.
		VoxelTerrain.Viewers.Clear();
		if (mScene.Network != null && mScene.Network.IsServer)
		{
			for (let identity in mScene.Network.Identities)
			{
				if (identity.ownerId > 0 && VoxelTerrain.Viewers.Count < 64)
					VoxelTerrain.Viewers.Add(identity.Transform.Position);
			}
		}
		mScene.Update();
#if !BF_PLATFORM_WASM
		// (A web page is closed with the browser; there, Escape only gives the mouse back.)
		if (GameWindow.EscapeQuits && Input.GetKeyDown(.Escape))
			Running = false;
#endif
	}

	String mEffectsArg = new .() ~ delete _;

	Camera FindCamera() => mScene.ViewCamera;

	protected override void OnRender()
	{
		// A cutscene's camera replaces the game's view while it has a shot, as it did before camera stacks.
		let cameraOverride = mScene.CameraOverride;
		bool useOverride = cameraOverride && cameraOverride.IsActiveAndEnabled;
		let cameras = mScene.ViewCameras;
		if (cameras.Count == 0 && !useOverride)
			return;
		if (cameras.Count > MaxRenderedCameras && !mTooManyCameras)
		{
			mTooManyCameras = true;
			Log.Warning(scope $"The scene has {cameras.Count} active cameras; drawing the first {MaxRenderedCameras}.");
		}
		int count = useOverride ? 1 : Math.Min(cameras.Count, MaxRenderedCameras);
		while (mViews.Count < count)
		{
			let view = new RenderView((uint16)(10 + RenderView.ViewCount * mViews.Count));
			view.ToBackbuffer = true;
			// The player's picture gets the antialiasing filters and the upscaler's passes.
			view.AllowPostAa = true;
			mViews.Add(view);
		}
		PhysicsDebug2D.Frame(mScene);
		// The window starts black: a camera covers only its viewport (Camera.viewport).
		bgfx.set_view_clear(0, Gfx.ClearColor | Gfx.ClearDepth, 0x000000ff, 1.0f, 0);
		bgfx.touch(0);
		// --effects "ao=1,dof=0.6,...": try the screen effects on any scene (tallowengine.com/docs/post-processing).
		if (GetArg("--effects", mEffectsArg))
			PostProcess.ApplySettings(mEffectsArg, mScene.Environment);
		// Every active camera draws in priority order; the cameras above the first keep its picture (Camera.clear).
		for (int i < count)
		{
			let view = mViews[i];
			view.Over = i > 0 ? mViews[0] : null;
			view.Resize(Width, Height);
			let camera = useOverride ? cameraOverride : cameras[i];
			view.Render(mScene, camera.GetViewportCameraData(view.Width, view.Height));
		}
		if (mGui)
		{
			// Components draw their interface into one invisible window covering the screen.
			ImGui.tn_imgui_new_frame();
			ImGui.SetNextWindowPos(.(0, 0));
			ImGui.SetNextWindowSize(.(InterfaceWidth, InterfaceHeight));
			ImGui.PushStyleVar(ImGui.StyleVar.WindowBorderSize, 0.0f); // a border keeps the interface off the outermost pixels
			ImGui.Begin("##GameGUI", null, ImGui.WindowFlags.NoDecoration | ImGui.WindowFlags.NoBackground | ImGui.WindowFlags.NoSavedSettings
				| ImGui.WindowFlags.NoMove | ImGui.WindowFlags.NoBringToFrontOnFocus | ImGui.WindowFlags.NoScrollWithMouse);
			ImGui.PopStyleVar();
			GUI.Run(mScene, .(0, 0), .(InterfaceWidth, InterfaceHeight));
			// On a touch screen, the game's on-screen controls go over everything else.
			TouchControls.Draw();
			ImGui.End();
			ImGui.tn_imgui_render(255);
		}
	}

	protected override void OnShutdown()
	{
		if (mScene != null)
			mScene.StopPlay();
		if (mManagedStarted)
		{
			CSharpRuntime.EndTrustedGame(mScene);
			mManagedStarted = false;
		}
		if (mGui && Gfx.Initialized)
			ImGui.tn_imgui_shutdown();
	}
}

