using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// File > Project Settings: start scene, Beef libraries and extra linker flags.
/// The Beef workspace files are regenerated from these settings on every build.
extension EditorApp
{
	bool mShowSettings;
	String mLibraryInput = new .() ~ delete _;
	String mSettingsMessage = new .() ~ delete _;

	void DrawProjectSettings()
	{
		if (!mShowSettings)
			return;
		let project = Project.Current;
		ImGui.SetNextWindowSize(.(620, 460), ImGui.Cond.FirstUseEver);
		if (ImGui.Begin("Project Settings", &mShowSettings, ImGui.WindowFlags.NoDocking | ImGui.WindowFlags.NoCollapse))
		{
			DrawGeneralSettings(project);
			DrawPhysicsSettings();
			DrawScriptReloadSettings(project);
			DrawProjectConfigSettings();
			DrawLibrarySettings(project);
			ImGui.SeparatorText("Native libraries");
			ImGui.TextWrapped("Extra linker arguments for C libraries, for example -lcurl or the path to a .a file.");
			ImGui.SetNextItemWidth(-1);
			if (ImGui.InputText("##link", project.LinkFlags))
				project.Save();

			ImGui.Spacing();
			if (!mSettingsMessage.IsEmpty)
				ImGui.TextColored(EditorTheme.Warning, mSettingsMessage.CStr());
			if (ImGui.Button("Rebuild & Reload", .(160, 28)))
				RequestRebuild();
		}
		ImGui.End();
	}

	/// The project-wide physics choices: one 3D backend and one 2D backend. There is no per-scene override.
	void DrawPhysicsSettings()
	{
		ImGui.SeparatorText("Physics");
		ImGui.TextWrapped("Project-wide choices. They apply from the next Play; a scene does not override them.");
		bool changed = false;
		changed |= DrawPhysicsBackendCombo("3D Physics", .Three);
		changed |= DrawPhysicsBackendCombo("2D Physics", .Two);
		changed |= DrawPhysics2DThreading();
		changed |= DrawPhysics2DSolver();
		if (changed)
			SaveProjectConfig();

		let provider = PhysicsBackends.Selected3D;
		if (provider != null)
		{
			ImGui.Spacing();
			let backendLine = scope String();
			backendLine.AppendF("3D backend: {} ({})", provider.DisplayName, provider.LibraryVersion);
			ImGui.TextDisabled(backendLine.CStr());
			let features = provider.Features;
			for (int32 i = 0; i < 64; i++)
			{
				let bit = (PhysicsFeature)((uint64)1 << i);
				let name = PhysicsFeatures.Name(bit);
				if (name == "Unknown")
					continue;
				if (features.Has(bit))
					ImGui.BulletText(scope $"{name}" .CStr());
				else
					ImGui.TextDisabled(scope $"  {name} (unavailable)");
			}
		}
		else
			ImGui.TextColored(EditorTheme.Warning, "No 3D physics backend is available in this build.");
	}

	/// Stampede2D only; Rapier2D steps on one thread. Returns true when the choice changed.
	bool DrawPhysics2DThreading()
	{
		if (PhysicsBackends.Selected2D?.Id != "Stampede2D")
			return false;
		var threads = ProjectConfig.Physics2DThreads;
		bool enabled = threads != 0;
		bool changed = false;
		if (ImGui.Checkbox("2D Physics Threading", ref enabled))
		{
			ProjectConfig.SetPhysics2DThreads(enabled ? 4 : 0);
			threads = ProjectConfig.Physics2DThreads;
			changed = true;
		}
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Faster with many hundreds of awake bodies, slower with few. Results are the same.");
		if (enabled)
		{
			ImGui.AlignTextToFramePadding();
			ImGui.Text("2D Physics Threads");
			ImGui.SameLine(180);
			ImGui.SetNextItemWidth(-1);
			if (ImGui.DragInt("##physics2dthreads", ref threads, 0.1f, 2, ProjectConfig.MaxPhysics2DThreads))
			{
				ProjectConfig.SetPhysics2DThreads(threads);
				changed = true;
			}
			ImGui.TextDisabled("Capped by this machine's job threads. 4 to 8 measured best.");
		}
		return changed;
	}

	/// Stampede2D only. Returns true when the choice changed.
	bool DrawPhysics2DSolver()
	{
		if (PhysicsBackends.Selected2D?.Id != "Stampede2D")
			return false;
		StringView[4] names = .("Standard", "Balanced", "Fast", "High Quality");
		StringView[4] tips = .(
			"1 substep, 8 + 3 iterations. The library default.",
			"2 substeps, 2 + 2 iterations. About 8% faster on large piles, with higher piles and stiffer joints. Passes every solver check.",
			"2 substeps, 2 + 1 iterations. About 17% faster on large piles. Joint motors can overshoot their limits slightly.",
			"4 substeps, 8 + 3 iterations. Tightest stacks and joints, about three times the solver cost.");
		let current = (int)ProjectConfig.Physics2DSolver;
		bool changed = false;
		ImGui.AlignTextToFramePadding();
		ImGui.Text("2D Solver");
		ImGui.SameLine(180);
		ImGui.SetNextItemWidth(-1);
		if (ImGui.BeginCombo("##physics2dsolver", scope String(names[current]).CStr()))
		{
			for (int i < names.Count)
			{
				if (ImGui.Selectable(scope String(names[i]).CStr(), i == current))
				{
					ProjectConfig.SetPhysics2DSolver((Physics2DSolver)i);
					changed = i != current;
				}
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip(scope String(tips[i]).CStr());
			}
			ImGui.EndCombo();
		}
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip(scope String(tips[current]).CStr());
		return changed;
	}

	/// One project-wide backend list. Returns true when the choice changed.
	bool DrawPhysicsBackendCombo(StringView label, PhysicsDimension dimension)
	{
		List<PhysicsBackend> available = scope .();
		for (let backend in PhysicsBackends.All)
		{
			if (backend.Dimension == dimension && backend.Available)
				available.Add(backend);
		}
		ImGui.AlignTextToFramePadding();
		ImGui.Text(label);
		ImGui.SameLine(180);
		ImGui.SetNextItemWidth(-1);
		if (available.Count == 0)
		{
			// No provider for this dimension. Do not open a combo: EndCombo without a popup being
			// pushed closes the settings window instead, which ImGui reports as "EndCombo() in wrong window".
			ImGui.TextDisabled("None available");
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip("No backend for this dimension is compiled into this build yet.");
			return false;
		}
		let currentId = dimension == .Three ? ProjectConfig.Physics3DBackendId : ProjectConfig.Physics2DBackendId;
		PhysicsBackend current = null;
		for (let backend in available)
		{
			if (backend.Id == currentId)
			{
				current = backend;
				break;
			}
		}
		if (current == null && (dimension == .Three || currentId.IsEmpty))
			current = available[0];
		let preview = scope String();
		if (current != null)
			preview.Set(current.DisplayName);
		else
			preview.AppendF("{} (unavailable)", currentId);
		bool changed = false;
		if (ImGui.BeginCombo(scope $"##physics{dimension}" , preview.CStr()))
		{
			for (let backend in available)
			{
				if (ImGui.Selectable(scope String(backend.DisplayName).CStr(), backend == current))
				{
					if (dimension == .Three)
						ProjectConfig.SetPhysics3DBackend(backend.Id);
					else
						ProjectConfig.SetPhysics2DBackend(backend.Id);
					changed = true;
				}
				if (dimension == .Two && ImGui.IsItemHovered())
					ImGui.SetTooltip(scope $"{backend.LibraryVersion} · Integration {backend.IntegrationVersion}".CStr());
			}
			ImGui.EndCombo();
		}
		return changed;
	}

	/// Reload policy is a development-time project option, not a gameplay dependency.
	void DrawScriptReloadSettings(Project project)
	{
		ImGui.SeparatorText("Scripting");
		if (BeginPropertyTable("scriptreload"))
		{
			BeginProperty("Script Reload");
			let selected = scope String();
			project.ReloadMode.ToString(selected);
			ImGui.SetNextItemWidth(-1);
			if (ImGui.BeginCombo("##scriptreload", selected.CStr()))
			{
				for (let (name, mode) in Enum.GetEnumerator<ScriptReloadMode>())
				{
					if (ImGui.Selectable(scope String(name).CStr(), mode == project.ReloadMode))
					{
						project.ReloadMode = mode;
						project.Save();
						if (mode == .Manual)
						{
							mReloadQueued = false;
							mReloadForceConservative = false;
							mScriptMonitor.Poll(Assets.ProjectPath);
						}
					}
				}
				ImGui.EndCombo();
			}
			BeginProperty("Reload Methods In Edit");
			if (ImGui.Checkbox("##reloadmethodsinedit", ref project.ReloadMethodsInEdit))
				project.Save();
			ImGui.EndTable();
		}
		switch (project.ReloadMode)
		{
		case .Automatic:
#if BF_PLATFORM_LINUX
			ImGui.TextWrapped("In Edit mode, fields and component declarations reload automatically for the Inspector. Method-body changes are deferred unless Reload Methods In Edit is enabled. While playing, changes hot reload.");
#else
			ImGui.TextWrapped("In Edit mode, fields and component declarations reload automatically for the Inspector. Method changes are deferred unless enabled above. While playing, structural reload preserves supported state.");
#endif
		case .Conservative:
			ImGui.TextWrapped("Always compile and migrate the full script library, including method-only edits. Use this to investigate hot-reload compatibility.");
		case .Manual:
			ImGui.TextWrapped("Save without compiling or activating scripts. Use File > Reload Scripts when ready. Check Errors remains available.");
		}
		ImGui.TextWrapped("Press Play once: pending scripts compile before gameplay starts. Play starts automatically after a successful reload, and stays in Edit mode if compilation fails.");
		if (ImGui.Button("Force Structural Script Reload"))
			ForceConservativeScriptReload();
	}

	/// The start scene, audio, anti-cheat, saving, voice chat and Steam.
	void DrawGeneralSettings(Project project)
	{
		ImGui.SeparatorText("General");
		if (BeginPropertyTable("general"))
		{
			BeginProperty("Start Scene");
			ImGui.PushID("start");
			if (DrawAssetPicker(project.StartScene, "scene"))
				project.Save();
			ImGui.PopID();
			BeginProperty("Headphone 3D Audio");
			if (ImGui.Checkbox("##hrtf", ref project.AudioHrtf))
			{
				Audio.Hrtf = project.AudioHrtf;
				project.Save();
			}
			BeginProperty("Anti-Cheat");
			if (ImGui.Checkbox("##anticheat", ref project.AntiCheat))
				project.Save();
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip("Watches network sessions for cheating: controls no honest game sends, speed hacks, message floods, changed game files, debuggers and injected libraries, edited memory and automated aim. What is found is logged, and players are removed for what only a changed game does. See the Anti-cheat page of the documentation.");
			BeginProperty("Load Save At Start");
			if (ImGui.Checkbox("##loadsave", ref project.LoadSaveAtStart))
				project.Save();
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip("When the game starts, the save in the slot below is put back before any script runs ([Saved] fields, objects made while playing, SavedTransform). See the Saving page of the documentation.");
			if (project.LoadSaveAtStart)
			{
				BeginProperty("Save Slot");
				ImGui.SetNextItemWidth(-1);
				if (ImGui.InputText("##saveslot", project.SaveSlot))
					project.Save();
			}
			DrawVoiceSettings(project);
			BeginProperty("Steam App ID");
			if (ImGui.InputInt("##steam", ref project.SteamAppId))
			{
				project.SteamAppId = Math.Max(project.SteamAppId, 0);
				Steam.AppId = (uint32)project.SteamAppId;
				project.Save();
			}
			ImGui.EndTable();
		}
	}

	/// Voice chat, and with it on: push to talk (and its key), proximity and team-only voice. In a property table.
	void DrawVoiceSettings(Project project)
	{
		BeginProperty("Voice Chat");
		if (ImGui.Checkbox("##voice", ref project.VoiceChat))
			project.Save();
		if (project.VoiceChat)
		{
			BeginProperty("Push To Talk");
			if (ImGui.Checkbox("##voiceptt", ref project.VoicePushToTalk))
				project.Save();
			if (project.VoicePushToTalk)
			{
				BeginProperty("Push To Talk Key");
				let current = scope String();
				project.VoiceKey.ToString(current);
				ImGui.SetNextItemWidth(-1);
				if (ImGui.BeginCombo("##voicekey", current.CStr()))
				{
					for (let (name, value) in Enum.GetEnumerator<KeyCode>())
					{
						if (value == .None)
							continue;
						if (ImGui.Selectable(scope String(name).CStr(), value == project.VoiceKey))
						{
							project.VoiceKey = value;
							project.Save();
						}
					}
					ImGui.EndCombo();
				}
			}
			BeginProperty("Proximity Voice");
			if (ImGui.Checkbox("##voicenear", ref project.VoiceProximity))
				project.Save();
			BeginProperty("Team Only Voice");
			if (ImGui.Checkbox("##voiceteam", ref project.VoiceTeamOnly))
				project.Save();
		}
	}

	/// The Beef libraries the scripts can use: each with a Remove button, and a box to add one from Git or a folder.
	void DrawLibrarySettings(Project project)
	{
		ImGui.SeparatorText("Libraries");
		ImGui.TextWrapped("Beef libraries your scripts can use. Paste a Git address to download one into the project's Libraries folder, or a folder path to reference a library that lives elsewhere.");
		List<(String name, String path)> libraries = scope .();
		defer
		{
			for (let l in libraries)
			{
				delete l.name;
				delete l.path;
			}
		}
		project.CollectLibraries(libraries);
		String removeReference = null;
		String removeFolder = null;
		if (libraries.Count == 0)
			ImGui.TextDisabled("No libraries added.");
		for (int32 i = 0; i < (int32)libraries.Count; i++)
		{
			let library = libraries[i];
			ImGui.PushID(i);
			if (ImGui.SmallButton("Remove"))
			{
				bool referenced = false;
				for (let reference in project.Libraries)
				{
					if (reference == library.path)
					{
						removeReference = reference;
						referenced = true;
					}
				}
				if (!referenced)
					removeFolder = library.path;
			}
			ImGui.SameLine();
			ImGui.Text(library.name);
			ImGui.SameLine();
			ImGui.TextDisabled(library.path.CStr());
			ImGui.PopID();
		}
		if (removeReference != null)
		{
			project.Libraries.Remove(removeReference);
			delete removeReference;
			project.Save();
			mSettingsMessage.Set("Removed. Rebuild & Reload to apply.");
		}
		if (removeFolder != null)
		{
			// Downloaded libraries are moved aside rather than deleted outright.
			let name = scope String();
			Path.GetFileName(removeFolder, name);
			Directory.CreateDirectory(scope $"{project.Path}/Libraries/.removed").IgnoreError();
			if (Directory.Move(removeFolder, scope $"{project.Path}/Libraries/.removed/{name}") case .Ok)
				mSettingsMessage.Set("Moved to Libraries/.removed. Rebuild & Reload to apply.");
			else
				mSettingsMessage.Set("Could not remove that library folder.");
		}

		ImGui.SetNextItemWidth(-90);
		ImGui.InputText("##library", mLibraryInput, 0, "https://github.com/user/library  or  /path/to/library");
		ImGui.SameLine();
		if (ImGui.Button("Add", .(80, 0)))
			AddLibrary(mLibraryInput);
	}

	void AddLibrary(StringView inputIn)
	{
		var input = inputIn;
		input.Trim();
		let project = Project.Current;
		if (input.IsEmpty)
			return;
		if (input.StartsWith("http://") || input.StartsWith("https://") || input.StartsWith("git@"))
		{
			var name = scope String();
			var trimmed = input;
			if (trimmed.EndsWith(".git"))
				trimmed.RemoveFromEnd(4);
			while (trimmed.EndsWith('/'))
				trimmed.RemoveFromEnd(1);
			Path.GetFileName(trimmed, name);
			let target = scope $"{project.Path}/Libraries/{name}";
			if (name.IsEmpty || Directory.Exists(target))
			{
				mSettingsMessage.Set("A library with that name is already in the Libraries folder.");
				return;
			}
			Directory.CreateDirectory(scope $"{project.Path}/Libraries").IgnoreError();
			let command = scope String("git clone --depth 1 ");
			Terminal.Quote(input, command);
			command.Append(" ");
			Terminal.Quote(target, command);
			command.AppendF(" > {} 2>&1", Terminal.Null);
			if (Terminal.Run(command) != 0 || !File.Exists(scope $"{target}/BeefProj.toml"))
			{
				mSettingsMessage.Set("Download failed, or the repository has no BeefProj.toml at its top level.");
				return;
			}
		}
		else
		{
			if (!File.Exists(scope $"{input}/BeefProj.toml"))
			{
				mSettingsMessage.Set("That folder is not a Beef library (no BeefProj.toml).");
				return;
			}
			project.Libraries.Add(new String(input));
			project.Save();
		}
		mLibraryInput.Clear();
		mSettingsMessage.Set("Library added. Rebuild & Reload to use it in scripts.");
	}
}
