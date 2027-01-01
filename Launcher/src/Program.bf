using System;
using System.Collections;
using System.IO;
using System.Threading;
using Tallow;
using Tallow.Editor;
using Bgfx;

namespace Tallow.Launcher;

/// The project hub: pick a recent project, add an existing one, or create a new one.
/// Opening a project compiles its scripts and starts its editor.
///
/// Command line: --create <folder> [--sample | --showcase]   create a project without the window
///               --open <folder> [--upgrade]               open a project, moving an older one to this engine
///               --open <folder>                build and open a project's editor directly
///               --build-project <folder>       compile without opening a window
class LauncherApp : Application
{
	String mName = new .("MyGame") ~ delete _;
	String mLocation = new .() ~ delete _;
	String mExisting = new .() ~ delete _;
	String mMessage = new .() ~ delete _;
	String mPendingOpen = new .() ~ delete _;
	String mUpgradeFrom = new .() ~ delete _;
	String mUpgradeTo = new .() ~ delete _;
	bool mUpgradePrompt;
	String mEngineRoot = new .() ~ delete _;
	/// The engine's version, for the corner of the window.
	String mVersion = new .("Development build") ~ delete _;
	// New C# projects use the empty managed template by default. The older
	// voxel showcase still contains legacy Beef scripts pending conversion.
	ProjectTemplate mTemplate = .Empty;
	/// Tools Tallow needs that were not found, when the launcher started.
	List<String> mMissingTools = new .() ~ DeleteContainerAndItems!(_);
	// The folder chosen in "Beef is already installed": SDL calls back on its own thread.
	static Monitor sBeefPickLock = new .() ~ delete _;
	static String sBeefPicked = new .() ~ delete _;
	static bool sBeefPickReady;

	static void OnBeefFolderPicked(void* userData, char8** files, int32 filter)
	{
		if (files == null || files[0] == null)
			return;
		using (sBeefPickLock.Enter())
		{
			sBeefPicked.Set(StringView(files[0]));
			sBeefPickReady = true;
		}
	}

	bool BeefMissing()
	{
		for (let tool in mMissingTools)
		{
			if (tool.Contains("Beef"))
				return true;
		}
		return false;
	}

	/// Takes a folder picked for Beef: uses it if it holds Beef, and checks again what is still missing.
	void TakePickedBeefFolder()
	{
		let picked = scope String();
		using (sBeefPickLock.Enter())
		{
			if (!sBeefPickReady)
				return;
			sBeefPickReady = false;
			picked.Set(sBeefPicked);
		}
		let error = scope String();
		if (!Toolchain.UseBeefFolder(picked, error))
		{
			SetMessage(error, true);
			return;
		}
		Toolchain.Apply();
		ClearAndDeleteItems!(mMissingTools);
		Toolchain.FindMissing(mMissingTools);
		mSetupFailed = false;
		SetMessage(mMissingTools.IsEmpty ? "Using the Beef compiler you chose." : "Using the Beef compiler you chose. Some tools are still missing.", !mMissingTools.IsEmpty);
	}

	bool mMessageIsError;
	/// .NET SDK, runtime and managed-runtime check, run on a worker as the launcher starts.
	DotNetCheck.Report mDependencies ~ delete _;
	DotNetCheck.Report mPendingDependencies ~ delete _;
	Thread mDependencyThread ~
		{
			if (_ != null)
			{
				_.Join();
				delete _;
			}
		};
	bool mDependencyDone;
	bool mDependencyRunning;
	/// True while the worker rebuilds the managed runtime instead of only checking.
	bool mDependencyRebuild;
	/// Installing Tallow's own .NET SDK on the dependency thread (mDependencyLog gets its progress).
	bool mDependencyInstall;
	bool mDependencyInstallFailed;
	Monitor mDependencyLogLock = new .() ~ delete _;
	String mDependencyLog = new .() ~ delete _;
	bool mSetupPending;
	bool mSetupFailed;
	bool mSetupRunning;
	bool mSetupFinished;
	int32 mSetupExitCode;
	Thread mSetupThread ~
		{
			if (_ != null)
			{
				_.Join();
				delete _;
			}
		};
	int32 mOpenCountdown;
	int32 mSelected = -1;

	public this()
	{
		Width = 980;
		Height = 620;
		Title.Set("Tallow");
	}

	protected override bool OnInit()
	{
		let ini = new String();
		RecentProjects.GetConfigFolder(ini);
		ini.Append("launcher.ini");
		mIni = ini;
		if (!ImGui.tn_imgui_init(Window, mIni.CStr(), 1.0f))
			return false;
		ProjectGenerator.FindEngineRoot(mEngineRoot);
		if (!mEngineRoot.IsEmpty)
			SetWindowIcon(scope $"{mEngineRoot}/icon.png");
		let version = scope String();
		if (EngineVersions.Read(scope $"{mEngineRoot}/{EngineVersions.Manifest}", scope .(), version, scope .(), let projectFormat))
			mVersion.Set(version);
		RecentProjects.Load();
		// C# gameplay needs the .NET SDK and an up-to-date managed runtime; check both
		// without holding up the window. Native build tools are only checked on request.
		StartDependencyCheck(false);
		let home = scope String();
#if BF_PLATFORM_WINDOWS
		Environment.GetEnvironmentVariable("USERPROFILE", home).IgnoreError();
		home.Replace('\\', '/');
#else
		Environment.GetEnvironmentVariable("HOME", home).IgnoreError();
#endif
		if (!home.IsEmpty)
			mLocation.AppendF("{}/TallowProjects", home);
		else
			mLocation.Set("TallowProjects");
		return true;
	}

	String mIni ~ delete _;

	protected override void OnShutdown()
	{
		if (Gfx.Initialized)
			ImGui.tn_imgui_shutdown();
	}

	protected override void OnEvent(ref SDL.Event event)
	{
		ImGui.tn_imgui_event(&event);
	}

	void SetMessage(StringView text, bool error)
	{
		mMessage.Set(text);
		mMessageIsError = error;
	}

	void RequestOpen(StringView path)
	{
		// C# errors and missing development tools are reported inside the
		// editor. Neither prevents opening the project for repair.
		mPendingOpen.Set(path);
		mOpenCountdown = 3;
		SetMessage(scope $"Opening {path} ..." , false);
	}

	/// Asks about a project's engine pin: "same", or "upgrade"/"newer" with the two versions.
	/// Source checkouts carry no version manifest, so every project is "same" with them.
	static void CheckProjectVersion(StringView path, String verdict, String from, String to)
	{
		verdict.Set("same");
		let root = scope String();
		if (!ProjectGenerator.FindEngineRoot(root) || !EngineVersions.HasManifest(root))
			return;
		if (!EngineVersions.Check(path, root, verdict, from, to))
			verdict.Set("same");
	}

	/// The command-line version of the upgrade warning: --upgrade says yes to it.
	public static bool PrepareProject(StringView path, bool upgrade, String error)
	{
		if (!EngineDataVersion.CheckProject(path, error)) return false;
		let verdict = scope String();
		let from = scope String();
		let to = scope String();
		CheckProjectVersion(path, verdict, from, to);
		if (verdict == "same")
			return true;
		if (verdict == "upgrade" && upgrade)
			return UpgradeProject(path, error);
		if (verdict == "upgrade")
			error.Set(scope $"This project uses {from}. Add --upgrade to move it to {to}, or open it with {from}.");
		else
			error.Set(scope $"This project needs a newer engine ({from}) than this one ({to}).");
		return false;
	}

	/// Moves a project to the engine this launcher belongs to.
	public static bool UpgradeProject(StringView path, String error)
	{
		let root = scope String();
		let detail = scope String();
		if (!ProjectGenerator.FindEngineRoot(root) || !EngineVersions.Upgrade(path, root, detail))
		{
			error.Set(scope $"{path} could not be upgraded to this Tallow engine. {detail}");
			return false;
		}
		return true;
	}

	/// C# project source files are compiled by the SDK, never by BeefBuild.
	static bool HasManagedSources(StringView directory, int depth = 0)
	{
		if (depth > 32 || !Directory.Exists(directory))
			return false;
		for (let entry in Directory.EnumerateFiles(directory))
		{
			let name = scope String();
			entry.GetFileName(name);
			if (name.EndsWith(".cs", .OrdinalIgnoreCase))
				return true;
		}
		for (let entry in Directory.EnumerateDirectories(directory))
		{
			let name = scope String();
			entry.GetFileName(name);
			if (!name.StartsWith('.') && HasManagedSources(scope $"{directory}/{name}" , depth + 1))
				return true;
		}
		return false;
	}

	/// Build gameplay or launch the reusable precompiled editor. Native compilation
	/// is explicit (for engine authors) and never occurs on the managed path.
	public static bool OpenProject(StringView path, String error, bool buildOnly = false, bool nativeBuild = false)
	{
		if (!EngineDataVersion.CheckProject(path, error)) return false;
		let project = scope Project();
		if (!project.Load(path))
		{
			error.Set(scope $"{path} is not a Tallow project (no project.tallow).");
			return false;
		}
		// Exact-version validation runs before any generated build files are changed.
		if (!EngineVersions.Verify(project.Path, project.EngineRoot))
		{
			error.Set("This project requires its pinned Tallow engine build. Open it with that version or install the missing version in Engine Manager.");
			return false;
		}
		// The Launcher already links TallowEditor and the native engine. Reuse
		// that precompiled executable for every C# gameplay project. A broken
		// game script cannot prevent the editor from starting.
		if (buildOnly)
		{
			if (nativeBuild)
			{
				// The explicit legacy route still needs the Beef compiler and
				// Python that Tallow may have installed for itself.
				Toolchain.Apply();
				if (!project.Build(false))
				{
					error.Set("The legacy native project did not compile:\n");
					project.ReadBuildLog(error);
					return false;
				}
				return true;
			}
			if (!HasManagedSources(scope $"{project.Path}/src"))
				return true; // Nothing to compile in an empty managed project.
			Directory.CreateDirectory(scope $"{project.Path}/build").IgnoreError();
			// Say what is missing up front rather than relaying a shell's "dotnet: not found".
			let dependencies = scope DotNetCheck.Report();
			DotNetCheck.Check(project.EngineRoot, scope $"{project.Path}/build" , dependencies);
			for (let problem in dependencies.problems)
			{
				if (problem.blocking && problem.kind != .StaleManagedRuntime)
				{
					error.Set(problem.message);
					return false;
				}
			}
			// Play and --game load the managed runtime; build it now when it is missing or old.
			if (dependencies.Has(.StaleManagedRuntime))
			{
				let runtimeLog = scope String();
				if (!DotNetCheck.BuildManagedRuntime(project.EngineRoot, scope $"{project.Path}/build" , runtimeLog))
				{
					error.Set("Tallow's C# runtime did not build:\n");
					error.Append(runtimeLog);
					return false;
				}
			}
			let logPath = scope $"{project.Path}/build/csharp-build.log";
			let command = scope String();
			Terminal.AppendBuildTool(project.EngineRoot, command);
			command.Append(" --project ");
			Terminal.Quote(project.Path, command);
			command.Append(" --engine-root ");
			Terminal.Quote(project.EngineRoot, command);
			command.Append(" > ");
			Terminal.Quote(logPath, command);
			command.Append(" 2>&1");
			if (Terminal.Run(command) != 0)
			{
				error.Set("C# gameplay compilation failed:\n");
				File.ReadAllText(logPath, error).IgnoreError();
				return false;
			}
			return true;
		}
		// This program is the precompiled editor too: it links TallowEditor and takes --editor. Start the file
		// that is running rather than a name guessed beside it, so packaged builds (Tallow.exe, Tallow) work
		// wherever they are extracted, and renamed copies still do.
		let exe = scope String();
		Environment.GetExecutableFilePath(exe);
		if (exe.IsEmpty || !File.Exists(exe))
		{
			error.Set(scope $"Precompiled Tallow editor not found at {exe}.");
			return false;
		}
		RecentProjects.Add(project.Path);
		let command = scope String();
		Terminal.Quote(exe, command);
		command.Append(" --editor --project ");
		Terminal.Quote(project.Path, command);
		Terminal.RunDetached(command);
		return true;
	}

	protected override void OnRender()
	{
		bgfx.set_view_clear(0, Gfx.ClearColor | Gfx.ClearDepth, BackgroundColor, 1.0f, 0);
		bgfx.touch(0);
		ImGui.tn_imgui_new_frame();

		let viewport = ImGui.GetMainViewport();
		ImGui.SetNextWindowPos(viewport.workPos);
		ImGui.SetNextWindowSize(viewport.workSize);
		ImGui.PushStyleVar(ImGui.StyleVar.WindowPadding, ImGui.Vec2(22, 18));
		ImGui.Begin("Launcher", null, ImGui.WindowFlags.NoDecoration | ImGui.WindowFlags.NoMove | ImGui.WindowFlags.NoSavedSettings);
		ImGui.PopStyleVar();

		ImGui.Text("TALLOW");
		ImGui.SameLine();
		ImGui.TextDisabled("Projects");
		ImGui.SameLine(ImGui.GetWindowWidth() - 22 - 70 - 12 - ImGui.CalcTextSize(mVersion).x);
		ImGui.TextDisabled(mVersion);
		ImGui.SameLine(ImGui.GetWindowWidth() - 22 - 70);
		if (ImGui.Button("GitHub", .(70, 0)))
			Terminal.Open("https://github.com/LazyAlgorithm/Tallow");
		ImGui.Separator();
		ImGui.Spacing();
		PollDependencyCheck();
		DrawDependencies();
		DrawZig();
		// Missing native build tools must never prevent opening a precompiled
		// editor. The optional native toolchain setup lives behind explicit actions.
		let busy = mOpenCountdown > 0;
		ImGui.BeginDisabled(busy);
		let total = ImGui.GetContentRegionAvail();
		let footer = mMessageIsError && !mMessage.IsEmpty ? Math.Min(260.0f, Math.Max(total.y * 0.4f, 120.0f)) : 64.0f;

		ImGui.BeginChild("recent", .(total.x * 0.56f, total.y - footer), ImGui.ChildBorders);
		DrawRecentProjects();
		ImGui.EndChild();
		ImGui.SameLine();
		ImGui.BeginChild("create", .(0, total.y - footer), ImGui.ChildBorders);
		DrawNewProject();
		ImGui.EndChild();
		ImGui.Spacing();
		DrawProjectButtons();
		ImGui.EndDisabled();
		if (!mMessage.IsEmpty)
			DrawLauncherMessage();
		ImGui.End();
		// Open and render the modal from the same ImGui popup ID scope.
		// Only the native engine development workflow needs Beef/Python.
		// Do not show a blocking setup dialog to ordinary C# project authors.
		if (mUpgradePrompt)
		{
			ImGui.OpenPopup("Project from another version");
			DrawUpgradeDialog();
		}
		ImGui.tn_imgui_render(250);
		if (mSetupPending)
		{
			mSetupPending = false;
			InstallMissingTools();
		}
		if (mSetupFinished)
		{
			mSetupThread.Join();
			delete mSetupThread;
			mSetupThread = null;
			mSetupFinished = false;
			mSetupRunning = false;
			if (mSetupExitCode == 3)
			{
				// The Linux installer did its part; the system packages it printed are still needed.
				Toolchain.Apply();
				ClearAndDeleteItems!(mMissingTools);
				Toolchain.FindMissing(mMissingTools);
				SetMessage("Beef and Python are installed. Install the system packages shown above, then press Check again.", true);
				mSetupFailed = !mMissingTools.IsEmpty;
			}
			else if (mSetupExitCode != 0)
			{
				SetMessage(scope $"Dependency setup failed (exit {mSetupExitCode}). Check toolchain/install.log for details." , true);
				mSetupFailed = true;
			}
			else
			{
				Toolchain.Apply();
				ClearAndDeleteItems!(mMissingTools);
				Toolchain.FindMissing(mMissingTools);
				if (!mMissingTools.IsEmpty)
				{
					SetMessage("The installer finished, but required tools are still missing. Check toolchain/install.log.", true);
					mSetupFailed = true;
				}
			}
		}

		// The build blocks, so start it a few frames after the "Compiling" message is on screen.
		if (mOpenCountdown > 0 && --mOpenCountdown == 0)
			OpenPendingProject();
	}

	/// The standalone launcher owns first-run setup: Manager is never required.
	void DrawSetupDialog()
	{
		if (!ImGui.BeginPopupModal("Development tools required", null, ImGui.WindowFlags.AlwaysAutoResize))
			return;
		if (mSetupRunning)
		{
			ImGui.TextWrapped("Installing development tools in the background. This may take several minutes.");
#if BF_PLATFORM_WINDOWS
			ImGui.TextWrapped("Installation log: Tallow/toolchain/install.log (under your Local AppData folder)");
#else
			ImGui.TextWrapped(scope $"Installation log: {Toolchain.Folder}/install.log");
#endif
		}
		else
		{
			TakePickedBeefFolder();
			ImGui.TextWrapped("Tallow needs the following tools to create, open and build projects:");
			for (let tool in mMissingTools)
				ImGui.BulletText(tool.CStr());
			if (BeefMissing())
			{
				ImGui.Spacing();
				ImGui.TextWrapped("Already have Beef installed somewhere Tallow did not look? Choose its folder, and Tallow uses it from now on.");
				if (ImGui.Button("Beef is installed: choose its folder...", .(330, 32)))
					SDL.SDL_ShowOpenFolderDialog( => OnBeefFolderPicked, null, Window, null, false);
			}
			let packages = scope String();
			Toolchain.SystemPackagesCommand(packages);
			if (!packages.IsEmpty)
			{
				ImGui.Spacing();
				ImGui.TextWrapped("The compiler and development files come from your system's package manager. Install them in a terminal (it asks for your password), then press Install dependencies or Check again:");
				ImGui.SetNextItemWidth(560);
				ImGui.InputText("##packages", packages, ImGui.InputFlags.ReadOnly);
			}
			if (mSetupFailed)
			{
				ImGui.TextWrapped("Setup did not complete. You can retry installation.");
				ImGui.TextWrapped(mMessage.CStr());
			}
			else if (!mMessage.IsEmpty)
				ImGui.TextWrapped(mMessage.CStr());
			if (ImGui.Button(mSetupFailed ? "Retry installation" : "Install dependencies", .(190, 36)))
			{
				mSetupFailed = false;
				mSetupPending = true;
			}
			ImGui.SameLine();
			if (ImGui.Button("Check again", .(140, 36)))
			{
				// For tools installed meanwhile (a package manager, or a Beef put on PATH).
				Toolchain.Apply();
				ClearAndDeleteItems!(mMissingTools);
				Toolchain.FindMissing(mMissingTools);
				if (mMissingTools.IsEmpty)
				{
					mSetupFailed = false;
					SetMessage("", false);
					ImGui.CloseCurrentPopup();
				}
			}
			ImGui.SameLine();
			if (ImGui.Button("Exit Tallow", .(140, 36)))
				Running = false;
		}
		ImGui.EndPopup();
	}

	void InstallMissingTools()
	{
#if BF_PLATFORM_WINDOWS
		let script = scope $"{mEngineRoot}/tools/setup_dependencies.ps1";
		if (!File.Exists(script))
		{
			SetMessage("The shared development-tool installer is missing from this Tallow package.", true);
			mSetupFailed = true;
			return;
		}
		mSetupRunning = true;
		mSetupFinished = false;
		mSetupExitCode = -1;
		mSetupThread = new Thread(new => SetupWorker);
		mSetupThread.Start(false);
		#elif BF_PLATFORM_LINUX
		let script = scope $"{mEngineRoot}/tools/setup_dependencies.sh";
		if (!File.Exists(script))
		{
			SetMessage("The shared development-tool installer is missing from this Tallow package.", true);
			mSetupFailed = true;
			return;
		}
		mSetupRunning = true;
		mSetupFinished = false;
		mSetupExitCode = -1;
		mSetupThread = new Thread(new => SetupWorker);
		mSetupThread.Start(false);
	#else
		SetMessage("Automatic toolchain setup is not yet implemented for this operating system.", true);
		mSetupFailed = true;
#endif
	}

	/// Runs the same packaged Windows installer used by Manager without blocking rendering.
	void SetupWorker()
	{
#if BF_PLATFORM_WINDOWS
		let script = scope $"{mEngineRoot}/tools/setup_dependencies.ps1";
		let folder = scope String(Toolchain.Folder);
		Directory.CreateDirectory(folder).IgnoreError();
		let log = scope $"{folder}/install.log";
		let command = scope String("powershell.exe -NoProfile -ExecutionPolicy Bypass -File ");
		Terminal.Quote(script, command);
		command.Append(" > ");
		Terminal.Quote(log, command);
		command.Append(" 2>&1");
		mSetupExitCode = Terminal.Run(command);
		#elif BF_PLATFORM_LINUX
		let script = scope $"{mEngineRoot}/tools/setup_dependencies.sh";
		let folder = scope String(Toolchain.Folder);
		Directory.CreateDirectory(folder).IgnoreError();
		let log = scope $"{folder}/install.log";
		let command = scope String("bash ");
		Terminal.Quote(script, command);
		command.Append(" > ");
		Terminal.Quote(log, command);
		command.Append(" 2>&1");
		// system() returns the wait status: the script's exit code is its second byte.
		let status = Terminal.Run(command);
		mSetupExitCode = (status >> 8) & 0xff;
#endif
		mSetupFinished = true;
	}

	/// What the window is cleared to behind the interface (RGBA).
	const uint32 BackgroundColor = 0x262626ff;

	/// The left side: the projects opened before, newest first. A double-click opens one.
	void DrawRecentProjects()
	{
		ImGui.TextDisabled("Recent projects");
		ImGui.Spacing();
		if (RecentProjects.Paths.Count == 0)
			ImGui.TextWrapped("No projects yet. Create one on the right.");
		for (int32 i = 0; i < (int32)RecentProjects.Paths.Count; i++)
		{
			let path = RecentProjects.Paths[i];
			let name = scope String();
			Path.GetFileName(path, name);
			ImGui.PushID(i);
			if (ImGui.Selectable("##row", mSelected == i, ImGui.SelectableFlags.AllowDoubleClick, .(0, 40)))
			{
				mSelected = i;
				if (ImGui.IsMouseDoubleClicked(0))
					RequestOpen(path);
			}
			let min = ImGui.GetCursorScreenPos();
			ImGui.DrawText(.(min.x + 8, min.y - 42), .(0.9f, 0.9f, 0.9f, 1), name.CStr());
			ImGui.DrawText(.(min.x + 8, min.y - 24), .(0.55f, 0.55f, 0.55f, 1), path.CStr());
			ImGui.PopID();
		}
	}

	/// The right side: making a new project, or adding one that is already on disk.
	void DrawNewProject()
	{
		ImGui.TextDisabled("New project");
		ImGui.Spacing();
		ImGui.Text("Name");
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##name", mName);
		ImGui.Text("Location");
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##location", mLocation);
		ImGui.Text("Template");
		StringView[6] templateLabels = .("Empty", "2D game", "First person", "Third person", "Drivable car", "Tallow Gallery (showcase of eight areas)");
		ProjectTemplate[6] templateKinds = .(.Empty, .TwoD, .FirstPerson, .ThirdPerson, .Vehicle, .Showcase);
		int32 currentTemplate = 0;
		for (int32 i = 0; i < 6; i++)
			if (templateKinds[i] == mTemplate)
				currentTemplate = i;
		ImGui.SetNextItemWidth(-1);
		if (ImGui.BeginCombo("##template", scope String(templateLabels[currentTemplate]).CStr()))
		{
			for (int32 i = 0; i < 6; i++)
			{
				if (ImGui.Selectable(scope String(templateLabels[i]).CStr(), i == currentTemplate))
					mTemplate = templateKinds[i];
			}
			ImGui.EndCombo();
		}
		ImGui.Spacing();
		if (ImGui.Button("Create Project", .(-1, 32)))
			CreateFromForm();

		ImGui.Spacing();
		ImGui.Separator();
		ImGui.Spacing();
		ImGui.TextDisabled("Add existing project");
		ImGui.Spacing();
		ImGui.Text("Project folder");
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##existing", mExisting);
		if (ImGui.Button("Add and Open", .(-1, 28)))
		{
			if (File.Exists(scope $"{mExisting}/project.tallow") || File.Exists(scope $"{mExisting}/project.tessera"))
				RequestOpen(mExisting);
			else
				SetMessage("That folder does not contain a project.tallow file.", true);
		}
	}

	/// Open and Remove from list, for the project chosen on the left.
	void DrawProjectButtons()
	{
		let hasSelection = mSelected >= 0 && mSelected < RecentProjects.Paths.Count;
		ImGui.BeginDisabled(!hasSelection);
		if (ImGui.Button("Open", .(140, 32)))
			RequestOpen(RecentProjects.Paths[mSelected]);
		ImGui.SameLine();
		if (ImGui.Button("Remove from list", .(160, 32)))
		{
			RecentProjects.Remove(scope String(RecentProjects.Paths[mSelected]));
			mSelected = -1;
		}
		ImGui.EndDisabled();
	}

	/// What happened last: a note, or an error with buttons to copy it and to open the build log.
	void StartDependencyCheck(bool rebuildRuntime, bool installSdk = false)
	{
		if (mDependencyRunning)
			return;
		if (mDependencyThread != null)
		{
			mDependencyThread.Join();
			DeleteAndNullify!(mDependencyThread);
		}
		delete mPendingDependencies;
		mPendingDependencies = new .();
		mDependencyRunning = true;
		mDependencyRebuild = rebuildRuntime;
		mDependencyInstall = installSdk;
		mDependencyInstallFailed = false;
		mDependencyDone = false;
		if (installSdk)
			mDependencyLog.Clear();
		let root = scope String(mEngineRoot);
		let scratch = scope String();
		RecentProjects.GetConfigFolder(scratch);
		let rootCopy = new String(root);
		let scratchCopy = new String(scratch);
		mDependencyThread = new Thread(new () =>
			{
				if (mDependencyInstall)
				{
					let error = scope String();
					if (!DotNetSdk.Install("", scope (line) =>
						{
							using (mDependencyLogLock.Enter())
								mDependencyLog.Set(line);
						}, error))
					{
						using (mDependencyLogLock.Enter())
							mDependencyLog.Set(error);
						mDependencyInstallFailed = true;
					}
					// PATH and DOTNET_ROOT change on the UI thread (PollDependencyCheck), then it checks again.
					Interlocked.Store(ref mDependencyDone, true);
					delete rootCopy;
					delete scratchCopy;
					return;
				}
				if (mDependencyRebuild)
				{
					mDependencyLog.Clear();
					DotNetCheck.BuildManagedRuntime(rootCopy, scratchCopy, mDependencyLog);
				}
				DotNetCheck.Check(rootCopy, scratchCopy, mPendingDependencies);
				delete rootCopy;
				delete scratchCopy;
				Interlocked.Store(ref mDependencyDone, true);
			});
		mDependencyThread.Start(false);
	}

	void PollDependencyCheck()
	{
		if (!mDependencyRunning || !Interlocked.Load(ref mDependencyDone))
			return;
		mDependencyThread.Join();
		DeleteAndNullify!(mDependencyThread);
		mDependencyRunning = false;
		if (mDependencyInstall)
		{
			mDependencyInstall = false;
			if (mDependencyInstallFailed)
				SetMessage(scope $"Installing .NET failed: {mDependencyLog}" , true);
			else
			{
				DotNetSdk.Apply();
				SetMessage(scope $".NET SDK {DotNetSdk.PinnedVersion} is installed for Tallow." , false);
			}
			StartDependencyCheck(false);
			return;
		}
		delete mDependencies;
		mDependencies = mPendingDependencies;
		mPendingDependencies = null;
		if (mDependencyRebuild && mDependencies.Has(.StaleManagedRuntime))
			SetMessage(scope $"Tallow's C# runtime did not build:\n{mDependencyLog}" , true);
	}

	/// Problems with .NET above the project lists. They never stop a project opening (a project with a C#
	/// problem must still open for repair), but compiling and Play need them fixed.
	void DrawDependencies()
	{
		if (mDependencyRunning && mDependencyRebuild)
		{
			ImGui.TextDisabled("Building Tallow's C# runtime...");
			return;
		}
		if (mDependencyRunning && mDependencyInstall)
		{
			using (mDependencyLogLock.Enter())
				ImGui.TextDisabled(mDependencyLog.IsEmpty ? "Installing .NET..." : mDependencyLog.CStr());
			return;
		}
		if (mDependencies == null || mDependencies.problems.IsEmpty)
			return;
		for (let problem in mDependencies.problems)
		{
			if (problem.blocking)
				ImGui.TextColored(.(1.0f, 0.45f, 0.4f, 1), problem.message.CStr());
			else
				ImGui.TextColored(.(1.0f, 0.82f, 0.35f, 1), problem.message.CStr());
		}
		if (mDependencies.Has(.MissingSdk) || mDependencies.Has(.OldSdk) || mDependencies.Has(.MissingRuntime) ||
			mDependencies.Has(.PreviewSdk) || mDependencies.Has(.WrongVersion))
		{
			// Into Tallow's own folder: no administrator rights, nothing changed for other programs.
			if (ImGui.Button(scope $"Install .NET {DotNetSdk.PinnedVersion} for Tallow"))
				StartDependencyCheck(false, true);
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip(scope $"Downloads Microsoft's .NET SDK (about 230 MB) into a folder of your own that every Tallow version shares. No administrator rights; other programs keep the .NET they use.");
			ImGui.SameLine();
			if (ImGui.Button("Download .NET"))
				Terminal.Open(DotNetCheck.DownloadUrl);
			ImGui.SameLine();
			if (ImGui.Button("Copy install command"))
			{
				let hint = scope String();
				DotNetCheck.InstallHint(hint);
				ImGui.SetClipboardText(hint.CStr());
			}
			ImGui.SameLine();
		}
		else if (mDependencies.Has(.StaleManagedRuntime))
		{
			if (ImGui.Button("Build C# runtime"))
				StartDependencyCheck(true);
			ImGui.SameLine();
		}
		ImGui.BeginDisabled(mDependencyRunning);
		if (ImGui.Button("Check again"))
			StartDependencyCheck(false);
		ImGui.EndDisabled();
		ImGui.Separator();
		ImGui.Spacing();
	}

	/// Zig, optional: what Linux games' native code (NativeAOT) is linked with on any machine. One line, shown until
	/// it is installed (into the folder Tallow's .NET is in, shared by every Tallow version).
	void DrawZig()
	{
		let status = scope String();
		let failed = ZigToolchain.GetStatus(status);
		if (ZigToolchain.Installing)
		{
			ImGui.TextDisabled(status);
			ImGui.Separator();
			return;
		}
		if (ZigToolchain.Installed())
		{
			// Only right after installing it here: then say so once more, briefly.
			if (!status.IsEmpty && !failed)
			{
				ImGui.TextDisabled(status);
				ImGui.Separator();
			}
			return;
		}
		if (ZigToolchain.DownloadMegabytes() == 0)
			return;
#if BF_PLATFORM_LINUX
		ImGui.TextDisabled("Optional: Zig compiles Linux games to native code (NativeAOT) without clang, for older Linux versions too.");
#else
		ImGui.TextDisabled("Optional: Zig lets this machine compile Linux games to native code (NativeAOT).");
#endif
		ImGui.SameLine();
		if (ImGui.SmallButton(scope $"Install Zig {ZigToolchain.PinnedVersion}"))
			ZigToolchain.StartInstall();
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip(scope $"Downloads Zig (about {ZigToolchain.DownloadMegabytes()} MB, from ziglang.org) into a folder of your own that every Tallow version shares. No administrator rights.");
		if (failed && !status.IsEmpty)
			ImGui.TextColored(.(1.0f, 0.45f, 0.4f, 1), status.CStr());
		ImGui.Separator();
	}

	void DrawLauncherMessage()
	{
		if (mMessageIsError)
		{
			ImGui.Spacing();
			if (ImGui.Button("Copy error"))
				ImGui.SetClipboardText(mMessage.CStr());
			let logPath = scope $"{mPendingOpen}/build/build.log";
			if (!mPendingOpen.IsEmpty && File.Exists(logPath))
			{
				ImGui.SameLine();
				if (ImGui.Button("Open build log"))
					Terminal.Open(logPath);
			}
		}
		else
			ImGui.SameLine(0, 18);
		ImGui.BeginChild("message", .(0, mMessageIsError ? 0 : 40), 0, ImGui.WindowFlags.HorizontalScrollbar);
		if (mMessageIsError)
			ImGui.TextColored(.(1.0f, 0.45f, 0.4f, 1), mMessage.CStr());
		else
			ImGui.TextColored(.(1.0f, 0.82f, 0.35f, 1), mMessage.CStr());
		ImGui.EndChild();
	}

	void OpenPendingProject()
	{
		let compatibilityError = scope String();
		if (!EngineDataVersion.CheckProject(mPendingOpen, compatibilityError))
		{
			SetMessage(compatibilityError, true);
			return;
		}
		let verdict = scope String();
		// Opening the precompiled editor never requires Beef toolchain discovery.
		CheckProjectVersion(mPendingOpen, verdict, mUpgradeFrom, mUpgradeTo);
		if (verdict == "upgrade")
		{
			mUpgradePrompt = true;
			return;
		}
		if (verdict == "newer")
		{
			SetMessage(scope $"This project needs a newer engine ({mUpgradeFrom}) than this one ({mUpgradeTo}). Install it in Engine Manager." , true);
			return;
		}
		FinishOpen();
	}

	void FinishOpen()
	{
		let error = scope String();
		if (OpenProject(mPendingOpen, error))
			Running = false;
		else
			SetMessage(error, true);
	}

	/// The warning shown before a project from another engine version is moved to this one.
	void DrawUpgradeDialog()
	{
		if (!ImGui.BeginPopupModal("Project from another version", null, ImGui.WindowFlags.AlwaysAutoResize))
			return;
		ImGui.Text(scope $"This project was last used with {mUpgradeFrom}.");
		ImGui.Text(scope $"To open it here, upgrade it to {mUpgradeTo}. To keep it as it is, open it with {mUpgradeFrom}.");
		ImGui.Spacing();
		ImGui.Text("Scripts may need changes after upgrading, and older engines may not open it again.");
		ImGui.Text("Files that change are copied to .tallow-upgrade-backup in the project folder.");
		ImGui.Spacing();
		if (ImGui.Button("Upgrade and Open", .(190, 36)))
		{
			mUpgradePrompt = false;
			ImGui.CloseCurrentPopup();
			let error = scope String();
			if (UpgradeProject(mPendingOpen, error))
				mOpenCountdown = 3;
			else
				SetMessage(error, true);
		}
		ImGui.SameLine();
		if (ImGui.Button("Cancel", .(140, 36)))
		{
			mUpgradePrompt = false;
			ImGui.CloseCurrentPopup();
		}
		ImGui.EndPopup();
	}

	void MissingMessage(String text)
	{
		text.Append("Missing: ");
		for (int i < mMissingTools.Count)
		{
			if (i > 0)
				text.Append(", ");
			text.Append(mMissingTools[i]);
		}
		text.Append(". Use Install dependencies to set up the development tools.");
	}

	void CreateFromForm()
	{
		if (mEngineRoot.IsEmpty)
		{
			SetMessage("The engine folder was not found. Set TALLOW_ROOT.", true);
			return;
		}
		let folder = scope $"{mLocation}/{mName}";
		Directory.CreateDirectory(mLocation).IgnoreError();
		let error = scope String();
		if (!ProjectGenerator.Create(folder, mName, mEngineRoot, mTemplate, error))
		{
			SetMessage(error, true);
			return;
		}
		RecentProjects.Add(folder);
		RequestOpen(folder);
	}
}

class Program
{
#if BF_PLATFORM_WINDOWS
	[CLink, CallingConvention(.Stdcall)] static extern int32 AttachConsole(uint32 processId);
	[CLink, CallingConvention(.Stdcall)] static extern void* GetStdHandle(uint32 handle);

	static void UseCommandConsole()
	{
		// CLI commands may reuse their caller's console; GUI startup never allocates one.
		// Preserve explicitly redirected output (the build regression captures it through a pipe).
		let output = GetStdHandle(0xFFFFFFF5);
		if ((output == null || (int)output == -1) && AttachConsole(0xFFFFFFFF) != 0)
			Console.ReopenHandles();
	}
#endif
	[CLink] static extern bool tn_code_test_interpolation();

	public static int Main(String[] args)
	{
		CrashReports.UseConsoleWhenUnattended(args);
		// Tallow's own .NET SDK, when installed, for the checks and everything the launcher starts.
		DotNetSdk.Apply();
		// --install-dotnet [--from-archive FILE]: installs Tallow's pinned .NET SDK for this user (downloaded, or
		// from an offline package's archive), then quits. Exit 0 when it is installed.
		for (int i < args.Count)
		{
			if (args[i] != "--install-dotnet")
				continue;
#if BF_PLATFORM_WINDOWS
			UseCommandConsole();
#endif
			let archive = scope String();
			for (int j < args.Count - 1)
			{
				if (args[j] == "--from-archive")
					archive.Set(args[j + 1]);
			}
			let error = scope String();
			if (!DotNetSdk.Install(archive, scope (line) => Console.WriteLine(line), error))
			{
				Console.WriteLine(scope $"Error: {error}");
				return 1;
			}
			DotNetSdk.Apply();
			return 0;
		}
		// --install-zig: installs Tallow's pinned Zig for this user (what Linux NativeAOT games link with), then quits.
		for (let arg in args)
		{
			if (arg != "--install-zig")
				continue;
#if BF_PLATFORM_WINDOWS
			UseCommandConsole();
#endif
			let error = scope String();
			if (!ZigToolchain.Install(scope (line) => Console.WriteLine(line), error))
			{
				Console.WriteLine(scope $"Error: {error}");
				return 1;
			}
			return 0;
		}
		// Engine-build operation: inspect resolved Beef symbols and export the
		// opted-in C# API contract without opening the editor or a game project.
		// Normal C# edits never invoke this command.
		for (int i < args.Count - 1)
		{
			if (args[i] == "--csharp-api-manifest")
			{
				let error = scope String();
				if (!CSharpBindingManifest.Write(args[i + 1], error))
				{
					Console.WriteLine(error);
					return 1;
				}
				Console.WriteLine(scope $"Generated [CSharpExpose] manifest: {args[i + 1]}");
				return 0;
			}
		}
		// Probe actual native function pointers in the *relinked* engine.
		// This catches generated wrappers missing from reflection or the export
		// whitelist even if the manifest and generated source files exist.
		for (int i < args.Count - 1)
		{
			if (args[i] == "--csharp-api-verify")
			{
				if (!CSharpRuntime.HasGeneratedApi(args[i + 1]))
				{
					Console.WriteLine(scope $"Missing generated C# API export: {args[i + 1]}");
					return 1;
				}
				Console.WriteLine(scope $"Verified generated C# API export: {args[i + 1]}");
				return 0;
			}
		}
		// The project-wide physics choices can be overridden for this run.
		for (int i < args.Count - 1)
		{
			if (args[i] == "--physics3d")
				PhysicsBackends.Override3D(args[i + 1]);
			else if (args[i] == "--physics2d")
				PhysicsBackends.Override2D(args[i + 1]);
		}
		// --code-test: where C# completion counts as being in code inside an interpolated string (tallow_code.cpp).
		if (args.Contains("--code-test"))
			return tn_code_test_interpolation() ? 0 : 1;
		if (args.Contains("--voice-tape-test"))
			return VoiceTapeTest.Run();
		if (args.Contains("--prefab-links-test"))
			return PrefabLinksTest.Run();
		if (args.Contains("--asset-test"))
			return AssetDatabaseTest.Run();
		// --write-script-templates <folder>: writes a C# script from every template there, without a window.
		for (int i < args.Count - 1)
		{
			if (args[i] == "--write-script-templates")
				return EditorApp.WriteScriptTemplates(args[i + 1]) > 0 ? 0 : 1;
		}
		// --write-component-catalog <file>: the built-in components' fields, for tools/gen_csharp_components.py.
		for (int i < args.Count - 1)
		{
			if (args[i] == "--write-component-catalog")
				return NativeComponentCatalog.Write(args[i + 1]) ? 0 : 1;
		}
		// --graph-compile <graph.tgraph> <namespace>: compiles a visual script graph to C# beside it, without a window.
		// --graph-compile-beef: the same to Beef (Name.bf), as a Beef project's editor would.
		for (int i < args.Count - 2)
		{
			if (args[i] == "--graph-compile" || args[i] == "--graph-compile-beef")
			{
				let script = scope String();
				let error = scope String();
				if (!GraphCSharp.CompileFile(args[i + 1], args[i + 2], script, error, args[i] == "--graph-compile"))
				{
					Console.WriteLine(error);
					return 1;
				}
				Console.WriteLine(scope $"Compiled {args[i + 1]} to {script}");
				return 0;
			}
		}
		// Precompiled editor: the native TallowLauncher binary already contains
		// TallowEditor. C# projects no longer generate or compile an editor exe.
		if (args.Contains("--editor") || args.Contains("--game"))
			return EditorMain.Run(args);
		for (int i < args.Count)
		{
			// --beef-folder DIR: use the Beef in DIR from now on (what the setup dialog's "choose its folder" does).
			// --check-tools: print the tools that are still missing and which BeefBuild is used, then quit.
			if ((args[i] == "--beef-folder" && i + 1 < args.Count) || args[i] == "--check-tools")
			{
#if BF_PLATFORM_WINDOWS
				UseCommandConsole();
#endif
				if (args[i] == "--beef-folder")
				{
					let error = scope String();
					if (!Toolchain.UseBeefFolder(args[i + 1], error))
					{
						Console.WriteLine(error);
						return 1;
					}
				}
				Toolchain.Apply();
				let missing = scope List<String>();
				defer
				{
					ClearAndDeleteItems!(missing);
				}
				Toolchain.FindMissing(missing);
				let beef = scope String();
				Environment.GetEnvironmentVariable("BEEFBUILD", beef).IgnoreError();
				if (beef.IsEmpty)
					beef.Set("BeefBuild on PATH");
				Console.WriteLine(scope $"BeefBuild: {beef}");
				for (let tool in missing)
					Console.WriteLine(scope $"Missing: {tool}");
				if (missing.IsEmpty)
					Console.WriteLine("All development tools are installed.");
				return missing.IsEmpty ? 0 : 2;
			}
			// --check-dependencies: what C# gameplay needs (.NET SDK and runtime, Tallow's managed runtime);
			// exits 2 when something blocks compiling or playing. --fix also builds a stale managed runtime.
			if (args[i] == "--check-dependencies")
			{
#if BF_PLATFORM_WINDOWS
				UseCommandConsole();
#endif
				Gfx.LocateEngineAssets();
				let root = scope String();
				ProjectGenerator.FindEngineRoot(root);
				let scratch = scope String();
				RecentProjects.GetConfigFolder(scratch);
				DotNetCheck.Report report = scope .();
				DotNetCheck.Check(root, scratch, report);
				if (report.Has(.StaleManagedRuntime) && args.Contains("--fix"))
				{
					let log = scope String();
					if (DotNetCheck.BuildManagedRuntime(root, scratch, log))
						Console.WriteLine("Built Tallow's C# runtime.");
					else
						Console.WriteLine(log);
					report = scope:: .();
					DotNetCheck.Check(root, scratch, report);
				}
				Console.WriteLine(scope $".NET SDK: {(report.sdkVersion.IsEmpty ? "not found" : report.sdkVersion)}");
				Console.WriteLine(scope $".NET runtime: {(report.runtimeVersion.IsEmpty ? "not found" : report.runtimeVersion)}");
				for (let problem in report.problems)
					Console.WriteLine(scope $"{(problem.blocking ? "Problem" : "Warning")}: {problem.message}");
				if (report.problems.IsEmpty)
					Console.WriteLine("Everything C# gameplay needs is installed and up to date.");
				return report.HasBlocking ? 2 : 0;
			}
			if (args[i] == "--create" && i + 1 < args.Count)
			{
#if BF_PLATFORM_WINDOWS
				UseCommandConsole();
#endif
				return CreateFromCommandLine(args[i + 1], args);
			}
			if ((args[i] == "--open" || args[i] == "--build-project" || args[i] == "--build-native-project") && i + 1 < args.Count)
			{
#if BF_PLATFORM_WINDOWS
				UseCommandConsole();
#endif
				Gfx.LocateEngineAssets();
				let error = scope String();
				if (!LauncherApp.PrepareProject(args[i + 1], args.Contains("--upgrade"), error) ||
					!LauncherApp.OpenProject(args[i + 1], error, args[i] != "--open", args[i] == "--build-native-project"))
				{
					Console.WriteLine(error);
					return 1;
				}
				return 0;
			}
		}
		let app = scope LauncherApp();
		return app.Run(args);
	}

	static int CreateFromCommandLine(StringView folderIn, String[] args)
	{
		var folder = folderIn;
		while (folder.EndsWith('/') && folder.Length > 1)
			folder.RemoveFromEnd(1);
		let name = scope String();
		Path.GetFileName(folder, name);
		ProjectTemplate template = .Empty;
		for (let arg in args)
		{
			if (arg == "--firstperson" || arg == "--fp")
				template = .FirstPerson;
			else if (arg == "--thirdperson" || arg == "--tp")
				template = .ThirdPerson;
			else if (arg == "--showcase")
				template = .Showcase;
			else if (arg == "--2d")
				template = .TwoD;
			else if (arg == "--vehicle")
				template = .Vehicle;
		}
		let root = scope String();
		// No window here, so locate the engine relative to this executable.
		Gfx.LocateEngineAssets();
		if (!ProjectGenerator.FindEngineRoot(root))
		{
			Console.WriteLine("Engine folder not found. Set TALLOW_ROOT.");
			return 1;
		}
		let error = scope String();
		if (!ProjectGenerator.Create(folder, name, root, template, error))
		{
			Console.WriteLine(error);
			return 1;
		}
		Console.WriteLine("Created {} at {}", name, folder);
		return 0;
	}
}
