using System;
using System.Collections;
using System.IO;
using System.Threading;
using Tallow;
using Bgfx;

namespace Tallow.Editor;

/// Breakpoints in C# scripts and graphs. They are set in the margin of the Scripts window (or with F9) and on graph nodes,
/// and kept for this user in .tallow-csharp/breakpoints.txt. The build puts a stop before those lines (Tallow.Build's
/// Breakpoints.cs). At one the script waits where it is, in the middle of the scene's update, while the editor goes on
/// drawing the Scripts, Graph and Console windows only: nothing else may touch a scene that is half way through a frame.
extension EditorApp
{
	[CLink] static extern void tn_code_set_breakpoints(void* handle, int32* lines, int32 count);
	[CLink] static extern int32 tn_code_get_breakpoints(void* handle, int32* lines, int32 capacity);
	[CLink] static extern void tn_code_toggle_breakpoint(void* handle);
	[CLink] static extern void tn_code_set_stopped_line(void* handle, int32 line);

	static EditorApp sBreakpointEditor;
	static int sBreakpointThread;
	/// "file\tkey" each: the file under src, and a line counted from 1, or "#" and a graph node's id.
	static HashSet<String> sBreakpoints = new .() ~ DeleteContainerAndItems!(_);

	/// A script waits at a breakpoint.
	bool mHeld;
	/// Frames left in which its values are brought to the front: a window just docked has no tab until the second, and
	/// the script opened at the stop takes the focus once.
	int mHeldNew;
	/// What was asked for last: 0 to go on, 1 to step over, 2 into, 3 out.
	int32 mHeldStep;
	/// ImGui is between its new frame and its drawing: scripts called now cannot wait, as waiting draws frames of its own.
	bool mDrawingUI;
	bool mStartPlayRequested;
	String mHeldPlace = new .() ~ delete _;
	List<(String path, String value)> mHeldValues = new .() ~ delete _;
	BumpAllocator mHeldText = new .() ~ delete _;
	int32 mHeldNode = -1;

	void StartBreakpoints()
	{
		sBreakpointEditor = this;
		sBreakpointThread = Thread.CurrentThreadId;
		CSharpBreakpoints.sWanted = => BreakpointWanted;
		CSharpBreakpoints.sStop = => BreakpointStop;
		let text = scope String();
		if (Project.Current == null || File.ReadAllText(BreakpointFile(.. scope .()), text) case .Err)
			return;
		for (var line in text.Split('\n', .RemoveEmptyEntries))
		{
			line.Trim();
			if (line.Contains('\t') && !sBreakpoints.ContainsAlt(line))
				sBreakpoints.Add(new .(line));
		}
	}

	static void BreakpointFile(String path) => path.AppendF("{}/.tallow-csharp/breakpoints.txt", Project.Current.Path);

	static bool MayStop
	{
		get
		{
			let app = sBreakpointEditor;
			return app != null && Thread.CurrentThreadId == sBreakpointThread && !app.mHeld && !app.mDrawingUI && !app.mStopPlayRequested;
		}
	}

	static bool BreakpointWanted(StringView file, StringView key) => MayStop && sBreakpoints.ContainsAlt(scope $"{file}\t{key}");

	static int32 BreakpointStop(StringView file, int32 line, StringView values) => MayStop ? sBreakpointEditor.Hold(file, line, values) : 0;

	/// Turns one on or off. Compiling puts a new one in; one turned off is only passed by.
	void SetBreakpoint(StringView file, StringView key, bool on)
	{
		let entry = scope $"{file}\t{key}";
		if (on == sBreakpoints.ContainsAlt(entry))
			return;
		if (on)
			sBreakpoints.Add(new .(entry));
		else if (sBreakpoints.GetAndRemoveAlt(entry) case .Ok(let old))
			delete old;
		let text = scope String();
		for (let item in sBreakpoints)
			text..Append(item).Append('\n');
		Directory.CreateDirectory(scope $"{Project.Current.Path}/.tallow-csharp").IgnoreError();
		if (File.WriteAllText(BreakpointFile(.. scope .()), text) case .Err)
			Log.Warning("The breakpoints could not be saved.");
		if (!on)
			return;
		mManagedBuildReady = false;
		if (mPlay == .Edit)
			return;
		if (Project.Current.ReloadMode == .Manual)
		{
			mStatus.Set("The breakpoint is in after File > Reload Scripts (Ctrl+R).");
			return;
		}
		mHotReloadAfterCompile = true;
		if (mCheckRunning)
			mManagedRecheckQueued = true;
		else
			StartManagedErrorCheck();
	}

	bool HasBreakpoint(StringView file, StringView key) => sBreakpoints.ContainsAlt(scope $"{file}\t{key}");

	/// Before a script is drawn: shows its breakpoints. After: takes what was changed in it, lines that moved included.
	void ShowBreakpoints(ScriptDocument document)
	{
		if (!document.path.EndsWith(".cs") || !ScriptMayResolve(document.path))
			return;
		let file = Assets.MakeRelative(document.path, .. scope .());
		let lines = scope List<int32>();
		for (let item in sBreakpoints)
		{
			if (!item.StartsWith(scope $"{file}\t"))
				continue;
			let key = StringView(item, file.Length + 1);
			if (!key.StartsWith('#'))
				lines.Add(SceneSerializer.ParseInt(key) - 1);
		}
		tn_code_set_breakpoints(document.handle, lines.Ptr, (int32)lines.Count);
	}

	void TakeBreakpoints(ScriptDocument document)
	{
		if (!document.path.EndsWith(".cs") || !ScriptMayResolve(document.path))
			return;
		if (mScriptsFocused && ImGui.IsKeyPressed(580)) // F9
			tn_code_toggle_breakpoint(document.handle);
		let file = Assets.MakeRelative(document.path, .. scope .());
		int32[256] found = ?;
		let count = Math.Min(tn_code_get_breakpoints(document.handle, &found, 256), 256);
		let gone = scope List<String>();
		for (let item in sBreakpoints)
		{
			if (!item.StartsWith(scope $"{file}\t") || item[file.Length + 1] == '#')
				continue;
			let line = SceneSerializer.ParseInt(StringView(item, file.Length + 1)) - 1;
			bool still = false;
			for (int i < count)
				still |= found[i] == line;
			if (!still)
				gone.Add(scope:: .(item, file.Length + 1));
		}
		for (let key in gone)
			SetBreakpoint(file, key, false);
		for (int i < count)
			SetBreakpoint(file, scope $"{found[i] + 1}", true);
	}

	/// The C# file a graph compiles to, as breakpoints name it.
	void GraphBreakpointFile(String file)
	{
		let script = scope String(mGraphPath);
		script.RemoveFromEnd(".tgraph".Length);
		script.Append(".cs");
		Assets.MakeRelative(script, file);
	}

	/// Graph toolbar and F9: a breakpoint on the selected node.
	void DrawGraphBreakpointButton()
	{
		if (!mManagedGameplay || mGraph.isShader)
			return;
		let node = mGraph.Find(mGraphSelected);
		ImGui.SameLine();
		ImGui.BeginDisabled(node == null);
		let pressed = ImGui.SmallButton("Breakpoint") || (node != null && mGraphFocused && ImGui.IsKeyPressed(580)); // F9
		ImGui.EndDisabled();
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Wait at the selected node during Play, with its values shown (F9). Nodes that only give a value have no place to wait at.");
		if (!pressed || node == null)
			return;
		let file = GraphBreakpointFile(.. scope .());
		let key = scope $"#{node.id}";
		SetBreakpoint(file, key, !HasBreakpoint(file, key));
	}

	// Waiting

	/// Until Continue (0) or a step (1 over, 2 into, 3 out).
	int32 Hold(StringView file, int32 line, StringView values)
	{
		mHeldValues.Clear();
		delete mHeldText;
		mHeldText = new .();
		for (let row in values.Split('\n', .RemoveEmptyEntries))
		{
			let tab = row.IndexOf('\t');
			if (tab > 0)
				mHeldValues.Add((new:mHeldText .(row.Substring(0, tab)), new:mHeldText .(row.Substring(tab + 1))));
		}
		let path = scope $"{Assets.ProjectPath}/{file}";
		let graph = scope String();
		mHeldNode = -1;
		if (FindSourceGraph(path, graph) && (Path.Equals(graph, mGraphPath, .Lenient) || !GraphChanged()))
		{
			let text = scope String();
			File.ReadAllText(path, text, true).IgnoreError();
			if (!Path.Equals(graph, mGraphPath, .Lenient))
				OpenGraph(graph);
			mHeldNode = GraphCSharp.NodeAt(text, line - 1);
			mGraphSelected = mHeldNode;
			ImGui.SetWindowFocus("Graph");
			mHeldPlace.Set(Path.GetFileName(graph, .. scope .()));
		}
		else
		{
			OpenScript(path, line - 1);
			if (mSelectScript != null)
				tn_code_set_stopped_line(mSelectScript.handle, line - 1);
			mHeldPlace.Set(scope $"{file}, line {line}");
		}
		mHeld = true;
		// Stepping leaves the windows as they were.
		mHeldNew = mHeldStep == 0 ? 4 : 0;
		mHeldStep = 0;
		Input.LockAllowed = false;
		Input.ApplyLock();
		while (mHeld && Running && !mStopPlayRequested)
			HeldFrame();
		mHeld = false;
		mHeldNode = -1;
		for (let document in mScripts)
			tn_code_set_stopped_line(document.handle, -1);
		if (mStopPlayRequested)
			mHeldStep = 0;
		return mHeldStep;
	}

	protected override void OnHeldRender()
	{
		bgfx.set_view_clear(0, 0x0003, 0x1e1e1eff, 1.0f, 0);
		bgfx.touch(0);
		ImGui.tn_imgui_new_frame();
		mDrawingUI = true;
		let viewport = ImGui.GetMainViewport();
		// Asked for outside a window, as DrawUI does: inside one it is another dock.
		let dockId = ImGui.GetID("TallowDock");
		// As high as the menu bar and toolbar together, so that the windows stay where they are.
		let barHeight = ImGui.GetFrameHeight() * 2 + 10;
		ImGui.SetNextWindowPos(viewport.workPos);
		ImGui.SetNextWindowSize(.(viewport.workSize.x, barHeight));
		ImGui.Begin("##HeldBar", null, ImGui.WindowFlags.NoDecoration | ImGui.WindowFlags.NoMove | ImGui.WindowFlags.NoDocking | ImGui.WindowFlags.NoSavedSettings);
		if (ImGui.Button("Continue (F5)") || ImGui.IsKeyPressed(ImGui.Key.F5))
			mHeld = false;
		bool shift = ImGui.IsKeyDown(ImGui.Key.LeftShift) || ImGui.IsKeyDown(532); // 532: right shift
		bool f11 = ImGui.IsKeyPressed(582);
		void StepButton(int32 step, char8* name, bool key, char8* tip)
		{
			ImGui.SameLine();
			if (ImGui.Button(name) || key)
			{
				mHeldStep = step;
				mHeld = false;
			}
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip(tip);
		}
		StepButton(1, "Step Over (F10)", ImGui.IsKeyPressed(581), "To the next line of this method, or of what called it.");
		StepButton(2, "Step Into (F11)", f11 && !shift, "To the next line that runs, also inside what this one calls.");
		StepButton(3, "Step Out (Shift+F11)", f11 && shift, "To the method that called this one.");
		ImGui.SameLine();
		if (ImGui.Button("Stop Play"))
			mStopPlayRequested = true;
		ImGui.SameLine(0, 16);
		ImGui.TextColored(EditorTheme.Warning, scope $"Waiting at a breakpoint: {mHeldPlace}");
		ImGui.End();
		ImGui.SetNextWindowPos(.(viewport.workPos.x, viewport.workPos.y + barHeight));
		ImGui.SetNextWindowSize(.(viewport.workSize.x, viewport.workSize.y - barHeight));
		ImGui.PushStyleVar(ImGui.StyleVar.WindowPadding, ImGui.Vec2(0, 0));
		ImGui.Begin("##DockHost", null, ImGui.WindowFlags.NoDecoration | ImGui.WindowFlags.NoMove | ImGui.WindowFlags.NoDocking
			| ImGui.WindowFlags.NoBringToFrontOnFocus | ImGui.WindowFlags.NoNavFocus | ImGui.WindowFlags.NoSavedSettings | ImGui.WindowFlags.NoBackground);
		ImGui.PopStyleVar();
		DockSpace(dockId);
		ImGui.End();
		// Those that show the scene keep their places, empty.
		for (let name in char8*[?]("Hierarchy", "Project", "Game", "Scene", "Inspector"))
		{
			if (ImGui.Begin(name))
				ImGui.TextDisabled("Waiting at a breakpoint.");
			ImGui.End();
		}
		DrawHeldValues();
		DrawConsole();
		DrawScripts();
		DrawGraph();
		mDrawingUI = false;
		ImGui.tn_imgui_render(ImGuiView);
	}

	void DrawHeldValues()
	{
		if (mHeldNew > 0)
		{
			if (mHeldNew-- == 4 && mInspectorDock != 0)
				ImGui.SetNextWindowDockID(mInspectorDock);
			ImGui.SetNextWindowFocus();
		}
		if (ImGui.Begin("Breakpoint"))
		{
			ImGui.TextDisabled("Values");
			for (int i = 0; i < mHeldValues.Count && mHeldValues[i].path[0] != '\x01';)
				DrawHeldValue(ref i, 0);
			ImGui.Separator();
			ImGui.TextDisabled("Called from");
			for (let (path, value) in mHeldValues)
				if (path[0] == '\x01')
					ImGui.Text(scope $"{StringView(path, 1)}   {value}");
		}
		ImGui.End();
	}

	/// One value, and under it those whose path goes on from its own.
	void DrawHeldValue(ref int i, int parent)
	{
		let (path, value) = mHeldValues[i++];
		bool Inside(int at) => at < mHeldValues.Count && mHeldValues[at].path.Length > path.Length && mHeldValues[at].path.StartsWith(path) &&
			(mHeldValues[at].path[path.Length] == '.' || mHeldValues[at].path[path.Length] == '[');
		let label = scope $"{StringView(path, parent)}  {value}###{path}";
		if (!Inside(i))
		{
			ImGui.BulletText(scope $"{StringView(path, parent)}  {value}");
			return;
		}
		let open = ImGui.TreeNode(label);
		while (Inside(i))
		{
			if (open)
				DrawHeldValue(ref i, path.Length + (mHeldValues[i].path[path.Length] == '.' ? 1 : 0));
			else
				i++;
		}
		if (open)
			ImGui.TreePop();
	}

	/// The value of the name at a place of a script, with what it is a member of: for its tooltip while waiting.
	bool HeldValueAt(StringView text, int cursor, String output)
	{
		if (!mHeld || cursor < 0 || cursor > text.Length)
			return false;
		bool Name(char8 c) => c.IsLetterOrDigit || c == '_';
		int start = cursor, end = cursor;
		while (end < text.Length && Name(text[end])) end++;
		while (start > 0 && (Name(text[start - 1]) || (text[start - 1] == '.' && start > 1 && Name(text[start - 2])))) start--;
		if (start == end)
			return false;
		let name = text.Substring(start, end - start);
		for (let prefix in StringView[?]("", "this."))
		{
			for (let (path, value) in mHeldValues)
			{
				if (path.Length != prefix.Length + name.Length || !path.StartsWith(prefix) || !path.EndsWith(name))
					continue;
				output.AppendF("{} = {}", name, value);
				return true;
			}
		}
		return false;
	}
}
