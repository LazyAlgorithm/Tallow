using System;
using System.Collections;
using System.IO;
using Tallow;
using Bgfx;

namespace Tallow.Editor;

/// The Tallow editor: Hierarchy, Scene, Game, Inspector, Project and Console panels around
/// a dockable workspace, with Play / Pause / Stop running the scene in place.
class EditorApp : Application
{
	enum PlayState { Edit, Playing, Paused }

	const uint16 ImGuiView = 255;
	static readonly Color Accent = .(0.36f, 0.62f, 0.92f, 1);

	Scene mScene ~ delete _;
	RenderView mSceneView ~ delete _;
	RenderView mGameView ~ delete _;
	PlayState mPlay = .Edit;
	/// Managed game projects use the precompiled native host; gameplay is C#.
	bool mManagedGameplay;
	/// The game asked to quit while playing: Play stops at the start of the next frame (not in the middle of the
	/// component that asked, whose scene stopping would replace).
	bool mStopPlayRequested;
	String mSnapshot = new .() ~ delete _;
	uint32 mPrePlaySelection;
	bool mPrePlayDirty;
	String mIniPath = new .() ~ delete _;
	String mBrowsePath = new .() ~ delete _;
	String mComponentSearch = new .() ~ delete _;
	ComponentClipboard mComponentClipboard = new .() ~ delete _;
	bool mFocusComponentSearch;
	String mHierarchySearch = new .() ~ delete _;
	String mNewScriptName = new .("NewScript") ~ delete _;
	String mSceneSaveName = new .() ~ delete _;
	String mStatus = new .() ~ delete _;
	/// The selected object the Inspector shows. Setting it selects that object alone (Panels/ObjectSelection.bf).
	uint32 mSelectedId
	{
		get => mSelectedPrimary;
		set
		{
			mSelectedPrimary = value;
			mAlsoSelected.Clear();
		}
	}
	bool mDirty;
	bool mLayoutBuilt;
	bool mResetLayout;
	bool mGameFocused;
	/// The frame Play last started on, for --play runs driven by an --input-script.
	int64 mPlayStartFrame;
	/// Toolbar button: games may lock the mouse to the Game view while it is being played in.
	bool mLockMouse = true;
	/// Escape was pressed while the mouse was locked: the lock stays off until the Game view is clicked again.
	bool mLockHeldOff;
	bool mSceneHovered;
	/// The Hierarchy or the Scene view has the keyboard: Delete there deletes the selected object. Elsewhere it is
	/// the panel's own (the Project panel's deletes the selected asset) or nothing.
	bool mHierarchyFocused;
	bool mSceneFocused;
	bool mFlying;
	bool mWantRebuild;
	bool mWantBuildGame;
	int32 mBusyFrames;
	bool mOpenNewScript;
	bool mOpenSaveAs;
	bool mFocusGame;
	bool mFocusScene = true;
	/// Frames left to bring the Inspector in front of the tabs docked with it (Model, Rigging), each time the
	/// editor opens.
	int32 mFocusInspector = 12;
	/// Bring the Scene view to the front now, whatever else is open (set when a prefab is opened).
	bool mShowScene;
	uint32 mAssetCenterDock;
	uint32 mBottomDock;
	uint32 mInspectorDock;
	bool mShowScripts;
	bool mShowGraph;
	bool mShowUI;
	bool mDockScripts;
	bool mDockGraph;
	bool mDockUI;
	int32 mLogVersion;

	// Scene view camera and tools.
	Vector3 mCamPosition = .(9, 7, -12);
	float mCamYaw = -35;
	float mCamPitch = 24;
	int32 mGizmoOperation = 0;
	bool mGizmoLocal = true;
	bool mShowGrid = true;
	// The Scene view's camera culls what is hidden (as a game camera with Occlusion Culling does), and shows its picture.
	bool mSceneOcclusion;
	bool mShowOcclusionPicture;
	CameraData mSceneCamera;
	ImGui.Vec2 mSceneSize = .(640, 360);
	bool mSceneVisible, mGameVisible;

	public this()
	{
		Material.FreeUnusedMaterials = false;
		// The window is the editor's; a game played in it cannot take the whole screen.
		GameWindow.Allowed = false;
		StartMaximized = true;
		Title.Set("Tallow");
	}

	GameObject Selected => mSelectedId != 0 ? mScene.FindById(mSelectedId) : null;

	// ------------------------------------------------------------------ lifecycle

	protected override bool OnInit()
	{
		let project = Project.Current;
		Title.Set(scope $"Tallow - {project.Name}");
		SDL.SDL_SetWindowTitle(Window, Title.CStr());
		if (!project.EngineRoot.IsEmpty)
			SetWindowIcon(scope $"{project.EngineRoot}/icon.png");
		RecentProjects.Load();
		RecentProjects.Add(project.Path);

		RecentProjects.GetConfigFolder(mIniPath);
		mIniPath.AppendF("layout5_{}.ini", project.Name);
		mLayoutBuilt = File.Exists(mIniPath);
		ImGui.tn_imgui_enable_viewports(DetachableWindows);
		if (!ImGui.tn_imgui_init(Window, mIniPath.CStr(), 1.0f))
			return false;
		LoadOpenWindows();
		// The editor's colours (tallowengine.com/docs/themes): the theme last used, or --theme <name> for this run.
		let themeArg = scope String();
		GetArg("--theme", themeArg);
		let codeThemeArg = scope String();
		GetArg("--code-theme", codeThemeArg);
		EditorTheme.Init(themeArg, codeThemeArg);
		// The editor's own graphics quality (Window > Graphics Quality), kept for this user on this machine.
		LoadEditorQuality();

		// Test the two project-wide physics choices without editing the project file.
		let physics3DArg = scope String();
		if (GetArg("--physics3d", physics3DArg))
			PhysicsBackends.Override3D(physics3DArg);
		let physics2DArg = scope String();
		if (GetArg("--physics2d", physics2DArg))
			PhysicsBackends.Override2D(physics2DArg);

		mBrowsePath.Set(Assets.ProjectPath);
		// Precompiled native editor is the default for the C# transition,
		// including empty projects before the first C# script is created.
		// Legacy native Beef authoring remains opt-in via --legacy-native.
		mManagedGameplay = !HasArg("--legacy-native");
		NodeLibrary.CSharp = mManagedGameplay;
		InitializeScriptReload();
		mSceneView = new RenderView(10);
		mSceneView.DrawGizmos = true;
		mSceneView.drawEditorOnly = true;
		// Depth of field and motion blur get in the way of editing (Scene Settings > Screen Effects can show them).
		mSceneView.ShowDepthOfField = false;
		mSceneView.ShowMotionBlur = false;
		mGameView = new RenderView((uint16)(10 + RenderView.ViewCount));
		// The Game view shows what the player gets, filters and upscaler included (the Scene view uses multisampling).
		mGameView.AllowPostAa = true;
		ProjectConfig.Load();
		mScene = new Scene();
		Prefab.KeepLinks = true;
		StartBreakpoints();
		let sceneArg = scope String();
		GetArg("--scene", sceneArg);
		EditorMain.LoadStartScene(mScene, sceneArg);
		Log.Info(scope $"Opened project {project.Name} ({project.Path})");
		LoadSceneToolSettings();
		AlignSceneCameraToGameCamera();
		// A streamed world: only the cells round the view (tallowengine.com/docs/world-streaming).
		LoadStreamedCellsAroundView();
		ResetUndo();
		UpdateLinkedPrefabs();
		// Shaders edited outside the editor, or never compiled on this machine, are built before anything draws.
		CompileStaleShaders();
		ApplyStartupSwitches();
		// Opening a project must never require valid C# source. Compile on a
		// background worker after the editor is visible, then show any errors
		// in the Console. Play remains blocked until a successful compile.
		if (mManagedGameplay && HasCSharpSources(scope $"{project.Path}/src"))
		{
			mManagedBuildReady = false;
			Log.Info("Checking C# gameplay. Errors can be fixed in the Scripts editor.");
			StartManagedErrorCheck();
		}
		if (HasArg("--startup-build-failed"))
		{
			let log = scope String();
			project.ReadBuildLog(log);
			Log.Error("The native project build failed. Opened the last successful editor executable so you can repair scripts.");
			if (!log.IsEmpty)
				Log.Error(log);
			mStatus.Set("Build errors detected. Fix scripts before entering Play.");
		}
		return true;
	}

	/// A switch naming an asset (--prefab Prefabs/crate.tprefab), as a full path. False when the switch is not given.
	bool AssetArg(StringView name, String full)
	{
		let value = scope String();
		if (!GetArg(name, value))
			return false;
		Assets.ResolvePath(value, full);
		return true;
	}

	/// The command-line switches that open the editor on something (a folder, an asset, a window), mostly for
	/// automated checks.
	void ApplyStartupSwitches()
	{
		let full = scope String();
		if (AssetArg("--browse", full..Clear()) && Directory.Exists(full))
			mBrowsePath.Set(full);
		if (AssetArg("--prefab", full..Clear()) && File.Exists(full))
			OpenPrefab(full);
		if (AssetArg("--material", full..Clear()) && File.Exists(full))
			OpenMaterial(full);
		if (AssetArg("--ui", full..Clear()))
		{
			OpenUI(full);
			let pick = scope String();
			if (GetArg("--ui-select", pick) && mUiData != null && mUiData.root != null)
				mUiSelected = mUiData.root.Find(pick);
		}
		if (HasArg("--achievements"))
			mShowAchievements = true;
		if (HasArg("--input-actions"))
			mShowInputActions = true;
		if (HasArg("--build-window"))
			ApplyBuildSwitches();
		if (HasArg("--mixed-lifetime-check"))
			mLifetimeStep = 0;
		// For checks and screenshots: the Platforms window open.
		if (HasArg("--platforms-window"))
			OpenPlatformsWindow();
		if (AssetArg("--animator", full..Clear()))
			OpenAnimatorFromSwitch(full);
		if (AssetArg("--animation", full..Clear()))
		{
			if (File.Exists(full))
				OpenAnimationClip(full);
			else
				mShowAnimation = true;
		}
		if (AssetArg("--avatar-mask", full..Clear()))
		{
			if (File.Exists(full))
				OpenAvatarMask(full);
			else
				mShowAvatarMask = true;
		}
		if (AssetArg("--sequence", full..Clear()) && File.Exists(full))
		{
			OpenSequence(full);
			mSeqFocusAfter = 30;
			let seconds = scope String();
			if (GetArg("--sequence-time", seconds) && (float.Parse(seconds) case .Ok(let time)))
			{
				mSeqTime = time;
				ApplySequencePreview(false, time);
			}
		}
		if (AssetArg("--dialogue", full..Clear()) && File.Exists(full))
		{
			OpenDialogue(full);
			mDialogueFocusAfter = 30;
		}
		if (AssetArg("--image-editor", full..Clear()) && File.Exists(full))
		{
			OpenImageDocument(full);
			mImageFocusAfter = 30;
			// `--image-editor-vector <n>`: edit the points of the top vector layer's n-th object (from the bottom)
			let node = scope String();
			if (GetArg("--image-editor-vector", node) && int.Parse(node) case .Ok(let index))
				ImageSession.ShowVectorObject(index);
			// `--image-editor-preview side|lit`: open the lit preview on the document's normal layer
			let preview = scope String();
			if (GetArg("--image-editor-preview", preview))
				ImageSession.ShowNormalPreview(preview == "lit" ? .Lit : .SideBySide);
		}
		// `--sprite-editor <.tsprites|picture|.tatlas>`, with `--sprite-editor-atlas <.tatlas>`, `--sprite-editor-select
		// <region id>` and `--sprite-editor-view atlas`
		if (AssetArg("--sprite-editor", full..Clear()) && File.Exists(full))
		{
			if (full.EndsWith(".tatlas")) OpenSpriteAtlas(full);
			else if (full.EndsWith(".tsprites")) OpenSpriteSheet(full);
			else ImportSpritePicture(full);
			mSpriteFocusAfter = 30;
			if (AssetArg("--sprite-editor-atlas", full..Clear()) && File.Exists(full))
				OpenSpriteAtlas(full);
			let option = scope String();
			if (GetArg("--sprite-editor-select", option) && uint32.Parse(option) case .Ok(let id))
				SpriteSession.Select(id);
			mSpriteViewAtlas = GetArg("--sprite-editor-view", option..Clear()) && option == "atlas";
		}
		// `--tilemap-editor <.ttilemap|.ttileset>`, with `--tilemap-editor-tileset <.ttileset>` and
		// `--tilemap-editor-collision on`
		if (AssetArg("--tilemap-editor", full..Clear()) && File.Exists(full))
		{
			if (full.EndsWith(".ttileset")) OpenTilemapTileSet(full);
			else OpenTilemap(full);
			mTilemapFocusAfter = 30;
			if (AssetArg("--tilemap-editor-tileset", full..Clear()) && File.Exists(full))
				OpenTilemapTileSet(full);
			let option = scope String();
			mTilemapShowCollision = GetArg("--tilemap-editor-collision", option) && option == "on";
		}
		// `--animation2d-editor <.tanim2d>`, with `--animation2d-editor-select <frame>`; or the controller preview with
		// `--animation2d-preview <clips>` and `--animation2d-controller <.tcontroller>`
		if (AssetArg("--animation2d-editor", full..Clear()) && File.Exists(full))
		{
			OpenAnimation2DClip(full);
			mAnim2DFocusAfter = 30;
			let option = scope String();
			if (GetArg("--animation2d-editor-select", option) && int32.Parse(option) case .Ok(let frame))
				Animation2DSession.Select(frame);
		}
		let previewClips = scope String();
		if (GetArg("--animation2d-preview", previewClips))
		{
			ShowAnimation2DEditor();
			mAnim2DFocusAfter = 30;
			mAnim2DView = 1;
			mAnim2DClips.Set(previewClips);
			GetArg("--animation2d-controller", mAnim2DController..Clear());
			// The rig that shows `.tmotion2d` clips.
			GetArg("--animation2d-rig", mAnim2DRig..Clear());
			StartAnimation2DPreview();
		}
		ApplySkeleton2DSwitches();
		if (AssetArg("--behavior", full..Clear()) && File.Exists(full))
		{
			OpenBehavior(full);
			mTreeFocusAfter = 30;
		}
		if (AssetArg("--graph", full..Clear()))
			OpenGraphFromSwitch(full);
		if (AssetArg("--particles", full..Clear()))
		{
			OpenParticles(full);
			mParticleFocusAfter = 30;
		}
		if (AssetArg("--script", full..Clear()))
			OpenScript(full);
		ApplyBrushSwitches();
		let selectName = scope String();
		// --lod-level <n> draws every LOD Group at that level.
		let lodArg = scope String();
		if (GetArg("--lod-level", lodArg))
			LODGroup.ForceLevel = (int32)SceneSerializer.ParseInt(lodArg);
		if (HasArg("--scene-occlusion"))
			mSceneOcclusion = mShowOcclusionPicture = true;
		if (HasArg("--quality-window"))
			mShowQuality = true;
		if (HasArg("--preferences"))
			mShowPreferences = true;
		ApplyProfilerSwitches();
		ApplyNetworkSwitches();
		// --model-views: Window > Model Views open; --scene-view "front|top|...|ortho": the Scene view's view selector.
		if (HasArg("--model-views"))
			mShowModelViews = true;
		let sceneViewArg = scope String();
		GetArg("--scene-view", sceneViewArg);
		for (let part in sceneViewArg.Split(','))
		{
			if (part == "ortho")
				SetSceneOrtho(true);
			for (int k = 1; k < sModelViewNames.Count; k++)
			{
				if (StringView.Compare(part, sModelViewNames[k], true) == 0)
				{
					float yaw, pitch;
					ModelViewAngles((ModelViewKind)k, out yaw, out pitch);
					LookSceneAlong(AnglesForward(yaw, pitch));
				}
			}
		}
		// --preferences-page modelling: Preferences open on its Modelling page.
		let preferencesPage = scope String();
		GetArg("--preferences-page", preferencesPage);
		if (preferencesPage == "modelling")
		{
			mShowPreferences = true;
			mPreferencesPage = 1;
		}
		// As Window > Reset Layout.
		if (HasArg("--reset-layout"))
			mResetLayout = true;
		ApplyLightingSwitches();
		ApplyPlacementSwitches();
		ApplyRiggerSwitches();
		// Window > C# Debugging, open from the start.
		if (HasArg("--csharp-debugging"))
			mShowCSharpDebugging = true;
		// Asset packages (tallowengine.com/docs/packages): --package-manager [files|catalogs], --export-package <asset or folder>,
		// --import-package <file.tpackage> [--import-into <folder>] opens those windows.
		let packageArg = scope String();
		if (GetArg("--package-manager", packageArg) || HasArg("--package-manager"))
		{
			OpenPackageManager();
			mPackageTab = packageArg == "files" ? 1 : (packageArg == "catalogs" ? 2 : 0);
		}
		if (AssetArg("--export-package", full..Clear()))
		{
			let picked = scope List<StringView>();
			picked.Add(full);
			OpenExportPackage(picked);
			// --export-package-to <file>: exports it straight away.
			if (GetArg("--export-package-to", mExportFile))
				ExportPackageNow();
		}
		if (GetArg("--package-download", packageArg..Clear()))
			StartCatalogSwitch(packageArg);
		if (GetArg("--import-package", packageArg..Clear()))
		{
			GetArg("--import-into", mImportFolder);
			// --import-package-now: imports it straight away.
			if (OpenImportPackage(packageArg) && HasArg("--import-package-now"))
				ImportPackageNow();
		}
		// --scene-hide <name> / --scene-lock <name>: as pressing that object's eye or lock in the Hierarchy.
		let visibilityName = scope String();
		if (GetArg("--scene-hide", visibilityName) && mScene.Find(visibilityName) != null)
			SetSceneHidden(mScene.Find(visibilityName), true);
		if (GetArg("--scene-lock", visibilityName..Clear()) && mScene.Find(visibilityName) != null)
			SetPickLocked(mScene.Find(visibilityName), true);
		// Bakes every Navigation Surface in the scene (not saved), to see the grid without pressing Bake.
		if (HasArg("--bake-navigation"))
		{
			for (let component in mScene.ComponentsOfType(typeof(NavigationSurface)))
				((NavigationSurface)component).Bake();
		}
		if (GetArg("--select", selectName))
		{
			let found = mScene.Find(selectName);
			if (found != null)
			{
				mSelectedId = found.Id;
				FocusSelected();
			}
		}
		ApplyRigSwitches();
		ApplyModelSwitches();
		ApplySoftBodySwitches();
		// --save-scene: saves the opened scene as Ctrl+S does, with the map warning, once the layout has settled
		// (the first frames bring the Scene tab forward, which would close the warning).
		if (HasArg("--save-scene"))
			mSaveSceneSwitchFrames = 15;
		ApplyCameraSwitch();
		if (HasArg("--play"))
			StartPlay();
	}

	/// --camera "x y z yaw pitch": puts the Scene view's camera there (degrees), for screenshots.
	void ApplyCameraSwitch()
	{
		let text = scope String();
		if (!GetArg("--camera", text))
			return;
		let values = scope List<float>();
		for (let part in text.Split(' ', ','))
		{
			if (!part.IsEmpty)
				values.Add(SceneSerializer.ParseFloat(part));
		}
		if (values.Count < 3)
			return;
		mCamPosition = .(values[0], values[1], values[2]);
		if (values.Count >= 5)
		{
			mCamYaw = values[3];
			mCamPitch = values[4];
		}
	}

	/// --build-window, with --build-linux, --build-windows, --build-macos or --build-web choosing the system, --build-native-aot or --build-jit the C#
	/// runtime, and --build-now
	/// <folder> building it straight away (for automated checks).
	void ApplyBuildSwitches()
	{
		OpenBuildWindow();
		if (HasArg("--build-linux"))
			mBuildTarget = .Linux;
		if (HasArg("--build-windows"))
			mBuildTarget = .Windows;
#if BF_PLATFORM_MACOS
		if (HasArg("--build-macos"))
			mBuildTarget = .MacOS;
#endif
		if (HasArg("--build-web"))
			mBuildTarget = .Web;
		if (HasArg("--build-android"))
			mBuildTarget = .Android;
		// The C# runtime choice of the window (saved in project.tallow).
		if (Project.Current != null && HasArg("--build-native-aot"))
			Project.Current.NativeAot = true;
		else if (Project.Current != null && HasArg("--build-jit"))
			Project.Current.NativeAot = false;
		let folder = scope String();
		if (GetArg("--build-now", folder))
		{
			mBuildFolder.Set(folder);
			mBuildNowPending = true;
		}
	}

	/// --animator <controller>, and --animator-state <name>, which selects a state (and shows its layer).
	void OpenAnimatorFromSwitch(StringView full)
	{
		if (File.Exists(full))
			OpenAnimator(full);
		else
			mShowAnimator = true;
		let stateName = scope String();
		if (!GetArg("--animator-state", stateName) || mAnimController == null)
			return;
		let index = mAnimController.FindState(stateName);
		if (index >= 0)
		{
			mAnimState = index;
			mAnimLayer = mAnimController.states[index].layer;
		}
	}

	/// --graph <graph>: opens it, or makes it if there is no such file; with --compile-graph it is compiled too.
	void OpenGraphFromSwitch(StringView full)
	{
		if (!File.Exists(full))
		{
			let saved = scope String(mBrowsePath);
			Path.GetDirectoryPath(full, mBrowsePath..Clear()).IgnoreError();
			let graphName = scope String();
			Path.GetFileNameWithoutExtension(full, graphName);
			CreateGraphAsset(graphName);
			mBrowsePath.Set(saved);
		}
		else
			OpenGraph(full);
		if (HasArg("--compile-graph"))
			CompileGraph();
	}

	/// Switches for the terrain brush: --brush <0-4> picks a tool, --brush-preview "x,z" or "x,z,size" shows its
	/// preview there.
	void ApplyBrushSwitches()
	{
		let brushArg = scope String();
		if (GetArg("--brush", brushArg) && (int32.Parse(brushArg) case .Ok(let tool)))
			mBrushTool = Math.Clamp(tool, 0, 4);
		if (!GetArg("--brush-preview", brushArg))
			return;
		var parts = brushArg.Split(',');
		if ((parts.GetNext() case .Ok(let xText)) && (parts.GetNext() case .Ok(let zText)) && (float.Parse(xText) case .Ok(let x)) && (float.Parse(zText) case .Ok(let z)))
		{
			mBrushTestPoint = .(x, 0, z);
			mBrushTest = true;
			if ((parts.GetNext() case .Ok(let sizeText)) && (float.Parse(sizeText) case .Ok(let brushSize)))
				mBrushSize = Math.Clamp(brushSize, 1, 40);
		}
	}

	protected override void OnShutdown()
	{
		if (mQualityDirty)
			SaveEditorQuality();
		// A rig being made is kept (RigEditor.bf).
		StopRig();
		// Builds do not outlive the editor that started them (their threads are joined when the list is deleted).
		BuildJobs.CancelAll();
		AssetPreviews.Shutdown();
		if (mCheckThread != null)
			mCheckThread.Join();
		CloseExtraPlayers();
		if (mScene != null && mPlay != .Edit)
			mScene.StopPlay();
		if (Gfx.Initialized)
			ImGui.tn_imgui_shutdown();
	}

	protected override void OnEvent(ref SDL.Event event)
	{
		// While a game has the mouse locked, the editor's own panels must not see it move or click.
		if (!Input.HiddenFromInterface(event.type))
			ImGui.tn_imgui_event(&event);
		// Files dragged in from the desktop file manager are copied into the folder shown in Project.
		if (event.type == 0x1000)
		{
			let file = *(char8**)((uint8*)&event + 40);
			if (file != null)
				ImportExternalFile(StringView(file));
		}
	}

	/// With --play, a script's frames count from Play, which waits for the scripts to compile.
	protected override int64 InputScriptFrame
	{
		get
		{
			if (!HasArg("--play"))
				return Time.FrameCount + 1;
			return mPlay == .Edit ? 0 : Time.FrameCount + 1 - mPlayStartFrame;
		}
	}

	/// While another program is in use and nothing plays or loads here, a few frames a second are enough to notice changed
	/// files and finished builds.
	protected override int32 IdleWait
	{
		get
		{
			if (mPlay != .Edit || SDL.SDL_GetKeyboardFocus() != null || Time.FrameCount < 120)
				return 0;
			if (AssetLoader.Busy || mBusyFrames > 0)
				return 0;
			// Previews someone may be watching beside the other program.
			if (mSeqPlaying || mClipPlaying || (mShowParticles && !mParticlePaused) || (mShowSprite && mSpritePlaying) ||
				(mAnim2DPreview != null && mAnim2DPreview.IsRunning && mAnim2DPreviewPlaying))
				return 0;
			return (SDL.SDL_GetWindowFlags(Window) & SDL.WINDOW_MINIMIZED) != 0 ? 500 : 250;
		}
	}

	protected override void OnFixedUpdate()
	{
		if (mPlay == .Playing)
		{
			Input.Enabled = mGameFocused;
			mScene.FixedUpdate();
			Input.Enabled = true;
		}
	}

	/// A game quitting (Application.Quit, or Running = false) stops Play rather than closing the editor.
	protected override bool OnQuitRequested()
	{
		if (mPlay == .Edit)
			return false;
		mStopPlayRequested = true;
		return true;
	}

	protected override void OnUpdate()
	{
		if (mStopPlayRequested)
		{
			mStopPlayRequested = false;
			StopPlay();
		}
		if (mStartPlayRequested)
		{
			mStartPlayRequested = false;
			StartPlay();
		}
		PollScriptReload();
		UpdateBuildJobs(Time.DeltaTime);
		// A successful managed compile is a brief status, not a persistent banner.
		// Do not dismiss compiler failures or newer Play/compile messages.
		if (mManagedCompileNoticePending)
		{
			if (mStatus != "C# assemblies compiled.")
				mManagedCompileNoticePending = false;
			else if (mManagedCompileNoticeClock.ElapsedMilliseconds >= 1000)
			{
				mStatus.Clear();
				mManagedCompileNoticePending = false;
			}
		}
		PollProjectFolders();
		// A game changing scene: only while playing, so that the scene being edited is never replaced.
		if (mPlay == .Playing)
		{
			SaveSystem.Update();
			SceneManager.Update(mScene);
		}
		else
		{
			// Streamed geometry, textures and virtual textures arrive in Edit and Paused too, or a big scene would stay at
			// its coarsest level in the editor.
			AssetLoader.Update();
			SceneManager.UpdateStreaming();
		}
		let gameCamera = FindGameCamera();
		VoxelTerrain.ViewerPosition = (mPlay != .Edit && gameCamera) ? gameCamera.Transform.Position : mCamPosition;
		Camera.ViewerPosition = VoxelTerrain.ViewerPosition;
		if (mPlay != .Paused)
		{
			Input.Enabled = mPlay == .Playing && mGameFocused;
			mScene.Update();
			Input.Enabled = true;
		}
		// A game may lock the mouse only while its view is being played in. Escape always gives the pointer back.
		if (Input.CursorLocked && Input.GetKeyDown(.Escape))
			mLockHeldOff = true;
		if (mPlay != .Playing)
			mLockHeldOff = false;
		Input.LockAllowed = mPlay == .Playing && mGameFocused && mLockMouse && !mLockHeldOff;
		UpdateMixedLifetimeCheck();
	}

	/// Starts the Scene view near the game camera so a freshly opened scene shows its content.
	void AlignSceneCameraToGameCamera()
	{
		let camera = FindGameCamera();
		if (!camera)
			return;
		let euler = camera.Transform.EulerAngles;
		mCamPitch = Mathf.Clamp(euler.x + 8, -89, 89);
		mCamYaw = euler.y;
		let rotation = Quaternion.Euler(mCamPitch, mCamYaw, 0);
		mCamPosition = camera.Transform.Position - rotation * Vector3.Forward * 6.0f + Vector3(0, 2, 0);
	}

	Camera FindGameCamera() => mScene.ViewCamera;

	protected override void OnRender()
	{
		bgfx.set_view_clear(0, 0x0003, 0x1e1e1eff, 1.0f, 0);
		bgfx.touch(0);

		ImGui.tn_imgui_new_frame();
		mDrawingUI = true;
		DrawUI();
		// Hidden dock tabs do not need a second scene render or editor gizmos.
		UpdateModelShowOnly();
		mSceneView.shading = mSceneShading;
		SyncModelReferences();
		// Live planar physics debug lines (View > Physics 2D Debug); nothing outside play.
		PhysicsDebug2D.Frame(mScene);
		if (mSceneVisible || AnyModelViewVisible)
			BuildGizmos();
		if (mSceneVisible)
		{
			mSceneView.Render(mScene, mSceneCamera);
		}
		RenderModelViews();

		AssetPreviews.Update();
		let gameCamera = FindGameCamera();
		// Screen Edges 2D wall in the Game view, not the editor window.
		ScreenEdges2DSystem.PictureSize = .(mGameView.Width, mGameView.Height);
		if (mGameVisible && gameCamera)
		{
			mGameView.Render(mScene, gameCamera.GetViewportCameraData(mGameView.Width, mGameView.Height));
		}
		// The UI editor's preview shows the same camera behind the interface it is editing.
		if (mUiPreviewVisible && gameCamera && mUiView != null)
		{
			mUiView.Resize((int32)mUiPreviewRenderSize.x, (int32)mUiPreviewRenderSize.y);
			mUiView.Render(mScene, gameCamera.GetCameraData(mUiPreviewAspect));
		}
		mDrawingUI = false;
		ImGui.tn_imgui_render(ImGuiView);

		// Long blocking jobs run after a frame that shows the "working" message has been presented.
		if (mBusyFrames > 0 && --mBusyFrames == 0)
		{
			// Clear the previous operation before dispatch: actions may set a
			// new status that must remain visible while asynchronous work runs.
			mStatus.Clear();
			if (mWantRebuild)
				RebuildAndReload();
			if (mWantBuildGame)
				BuildGame();
			if (mWantFullRestart)
				FullRebuildAndRestart();
			mWantFullRestart = false;
			mWantRebuild = false;
			mWantBuildGame = false;
		}
	}
}
