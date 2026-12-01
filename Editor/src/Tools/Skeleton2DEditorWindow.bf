using System;
using System.IO;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The 2D Rigging and animation tab (D11a). Rig mode authors a `.trig2d` through `Rig2DEditorSession`; Pose and Animate
/// modes pose it and key a `.tmotion2d` through `Motion2DEditorSession`, the two sessions `--rig2d-editor-test` and
/// `--motion2d-editor-test` drive headless. The bone, slot and constraint lists are on the left, the posed rig in the
/// middle, the picked item's settings on the right and the keyframe timeline below. The Scene view draws and drags the
/// selected Skeleton2D's bones (Skeleton2DSceneTools.bf). Opened from the Project panel (double-click a `.trig2d` or
/// `.tmotion2d`, Create > 2D Rig) or Window > 2D Rig & Animation.
extension EditorApp
{
	enum Skeleton2DEditMode { Rig, Pose, Animate }
	enum Skeleton2DTool { Rotate, Move, Tip, DrawBone, Vertex }
	enum Skeleton2DAction { None, NewRig, OpenRig, CloseRig, NewMotion, OpenMotion, CloseMotion, CloseWindow }
	enum Skeleton2DDrag { None, Bone, Target, Vertex, Draw }

	Rig2DEditorSession mSkelRig ~ delete _;
	Motion2DEditorSession mSkelMotion ~ delete _;
	/// Copies of the documents as they were when the frame began. The panels draw from these, so a command run by one
	/// widget cannot free what the next one is reading.
	Rig2DDocument mSkelDoc = new .() ~ delete _;
	Motion2D mSkelClip = new .() ~ delete _;
	int mSkelDocRevision = -1, mSkelClipRevision = -1;
	Rig2DPose mSkelPose = new .() ~ delete _;
	Rig2DPose mSkelGhostPose = new .() ~ delete _;

	bool mShowSkel;
	bool mDockSkel;
	bool mSkelFocus;
	bool mSkelFocused;
	/// `--skel2d-scene`: the Scene tab is brought forward instead, once.
	bool mSkelSceneInFront;
	int64 mSkelFocusAfter = 5;
	Skeleton2DEditMode mSkelMode = .Rig;
	Skeleton2DTool mSkelTool = .Rotate;
	String mSkelBone = new .() ~ delete _;
	String mSkelSlot = new .() ~ delete _;
	String mSkelAttachment = new .() ~ delete _;
	String mSkelConstraint = new .() ~ delete _;
	/// Mesh vertices picked for editing; the last is the one the inspector shows.
	List<int32> mSkelVertices = new .() ~ delete _;
	String mSkelMessage = new .() ~ delete _;
	bool mSkelShowBones = true, mSkelShowMeshes, mSkelRigConstraints;

	// stage
	float mSkelZoom = 1;
	Vector2 mSkelCamera;
	bool mSkelFit = true;
	/// Until the view is zoomed or panned by hand it stays fitted as the stage changes size.
	bool mSkelViewMoved;
	ImGui.Vec2 mSkelOrigin, mSkelSize, mSkelFitSize;
	Skeleton2DDrag mSkelDrag;
	bool mSkelDragged, mSkelPanning;
	ImGui.Vec2 mSkelPress, mSkelPanFrom;
	Vector2 mSkelGrab, mSkelDrawStart;
	String mSkelDragName = new .() ~ delete _;

	// dialogs
	bool mSkelOpenPath, mSkelOpenUnsaved;
	Skeleton2DAction mSkelPathAction, mSkelPending;
	String mSkelPathText = new .() ~ delete _;
	String mSkelPendingPath = new .() ~ delete _;
	float mSkelNewLength = 1, mSkelPendingLength = 1;
	int32 mSkelNewLoop = 1, mSkelPendingLoop = 1;

	Rig2DEditorSession Skeleton2DRigSession => mSkelRig ?? (mSkelRig = new .());
	Motion2DEditorSession Skeleton2DMotionSession => mSkelMotion ?? (mSkelMotion = new .());

	/// The rig the posing session holds is the one open for editing.
	bool Skeleton2DPosable => mSkelRig != null && mSkelRig.IsOpen && mSkelMotion != null && mSkelMotion.Rig != null &&
		mSkelMotion.rigPath == mSkelRig.path;

	void ShowSkeleton2DEditor()
	{
		mShowSkel = true;
		mDockSkel = true;
		mSkelFocus = true;
	}

	bool Skeleton2DResult(bool ok, String error)
	{
		if (ok)
			mSkelMessage.Clear();
		else if (mSkelMessage != error)
		{
			mSkelMessage.Set(error);
			Log.Error(error);
		}
		return ok;
	}

	/// Ends the widget's drag as one undo step; call after the widget and before applying its change.
	void Skeleton2DGesture(bool rig)
	{
		if (ImGui.IsItemActivated())
		{
			if (rig) Skeleton2DRigSession.BeginGesture();
			else Skeleton2DMotionSession.BeginGesture();
		}
	}

	void Skeleton2DGestureEnd(bool rig)
	{
		if (ImGui.IsItemDeactivated())
		{
			if (rig) Skeleton2DRigSession.EndGesture();
			else Skeleton2DMotionSession.EndGesture();
		}
	}

	static void Skeleton2DName(StringView file, String outName)
	{
		outName.Clear();
		if (Path.IsPathRooted(file)) Assets.MakeRelative(file, outName);
		else outName.Append(file);
		outName.Replace('\\', '/');
	}

	// ---- files ----

	/// Opens a `.trig2d` (full or project-relative) for editing and posing. Asks first about unsaved changes.
	void OpenSkeleton2DRig(StringView path)
	{
		let s = Skeleton2DRigSession;
		ShowSkeleton2DEditor();
		let name = Skeleton2DName(path, .. scope .());
		if (s.path == name) return;
		if (AskSkeleton2DUnsaved(.OpenRig, name)) return;
		let error = scope String();
		if (Skeleton2DResult(s.Open(name, error), error))
			OnSkeleton2DRigOpened();
	}

	/// Starts a rig that is written on the first save.
	void NewSkeleton2DRig(StringView path)
	{
		let s = Skeleton2DRigSession;
		ShowSkeleton2DEditor();
		if (AskSkeleton2DUnsaved(.NewRig, path)) return;
		let error = scope String();
		if (Skeleton2DResult(s.New(path, error), error))
		{
			OnSkeleton2DRigOpened();
			mSkelMode = .Rig;
		}
	}

	void OnSkeleton2DRigOpened()
	{
		mSkelBone.Set("root");
		if (mSkelRig.Rig != null && !mSkelRig.Rig.bones.IsEmpty)
			mSkelBone.Set(mSkelRig.Rig.bones[0].name);
		mSkelSlot.Clear();
		mSkelAttachment.Clear();
		mSkelConstraint.Clear();
		mSkelVertices.Clear();
		mSkelDocRevision = -1;
		mSkelFit = true;
		mSkelDrag = .None;
		SyncSkeleton2DRig();
	}

	/// `--skel2d <.trig2d>` opens the 2D Rigging tab, with `--skel2d-motion <.tmotion2d>`, `--skel2d-mode rig|pose|animate`,
	/// `--skel2d-bone <name>`, `--skel2d-time <seconds>`, `--skel2d-select <seconds>` (the keys at that time) and
	/// `--skel2d-onion <before,after>`; `--skel2d-scene` leaves the Scene view in front of the tab.
	void ApplySkeleton2DSwitches()
	{
		let full = scope String();
		if (!AssetArg("--skel2d", full) || !File.Exists(full)) return;
		OpenSkeleton2DRig(full);
		mSkelFocusAfter = 30;
		if (AssetArg("--skel2d-motion", full..Clear()) && File.Exists(full))
			OpenSkeleton2DMotion(full);
		let option = scope String();
		if (GetArg("--skel2d-mode", option))
			SetSkeleton2DMode(option == "rig" ? .Rig : (option == "pose" ? .Pose : .Animate));
		if (GetArg("--skel2d-bone", option..Clear()))
			mSkelBone.Set(option);
		let motion = Skeleton2DMotionSession;
		if (GetArg("--skel2d-time", option..Clear()) && float.Parse(option) case .Ok(let time))
			motion.Scrub(time);
		if (GetArg("--skel2d-select", option..Clear()) && float.Parse(option) case .Ok(let at))
			motion.SelectRange(at, at);
		if (GetArg("--skel2d-onion", option..Clear()))
		{
			var parts = option.Split(',');
			if (parts.GetNext() case .Ok(let first) && parts.GetNext() case .Ok(let second) &&
				int32.Parse(first) case .Ok(let before) && int32.Parse(second) case .Ok(let after))
				Skeleton2DResult(motion.SetOnion(before, after, motion.OnionStep, option..Clear()), option);
		}
		mSkelSceneInFront = HasArg("--skel2d-scene");
	}

	/// Gives the posing session the rig as it is saved. Pose changes not keyed are dropped.
	void SyncSkeleton2DRig()
	{
		let s = Skeleton2DRigSession;
		if (!s.IsOpen || !AssetPack.Exists(Assets.ResolvePath(s.path, .. scope .()))) return;
		let motion = Skeleton2DMotionSession;
		let error = scope String();
		// A skin not saved yet is posed as the default one.
		if (!motion.OpenRig(s.path, s.skin, error))
			Skeleton2DResult(motion.OpenRig(s.path, "", error), error);
	}

	bool SaveSkeleton2DRig()
	{
		let error = scope String();
		if (!Skeleton2DResult(Skeleton2DRigSession.Save(error), error)) return false;
		SyncSkeleton2DRig();
		return true;
	}

	bool SaveSkeleton2DMotion()
	{
		let error = scope String();
		return Skeleton2DResult(Skeleton2DMotionSession.Save(error), error);
	}

	void OpenSkeleton2DMotion(StringView path)
	{
		let s = Skeleton2DMotionSession;
		ShowSkeleton2DEditor();
		let name = Skeleton2DName(path, .. scope .());
		if (s.path == name)
		{
			if (mSkelMode == .Rig) SetSkeleton2DMode(.Animate);
			return;
		}
		if (AskSkeleton2DUnsaved(.OpenMotion, name)) return;
		let error = scope String();
		if (Skeleton2DResult(s.Open(name, error), error))
			OnSkeleton2DMotionOpened();
	}

	/// Starts a motion that is written on the first save.
	void NewSkeleton2DMotion(StringView path, float length, int32 loop)
	{
		let s = Skeleton2DMotionSession;
		ShowSkeleton2DEditor();
		if (s.IsDirty)
		{
			mSkelPendingLength = length;
			mSkelPendingLoop = loop;
		}
		if (AskSkeleton2DUnsaved(.NewMotion, path)) return;
		let error = scope String();
		if (Skeleton2DResult(s.New(path, length, (Animation2DLoop)loop, error), error))
			OnSkeleton2DMotionOpened();
	}

	void OnSkeleton2DMotionOpened()
	{
		mSkelClipRevision = -1;
		SetSkeleton2DMode(.Animate);
	}

	void SetSkeleton2DMode(Skeleton2DEditMode mode)
	{
		mSkelDrag = .None;
		Skeleton2DRigSession.EndGesture();
		Skeleton2DMotionSession.EndGesture();
		if (mode != .Rig)
		{
			let error = scope String();
			let motion = Skeleton2DMotionSession;
			if (!Skeleton2DResult(motion.SetMode(mode == .Pose ? .Pose : .Animate, error), error))
			{
				mSkelMode = .Pose;
				return;
			}
			if (mSkelTool != .Move) mSkelTool = .Rotate;
		}
		else if (mSkelMotion != null)
			mSkelMotion.Pause();
		mSkelMode = mode;
	}

	bool AskSkeleton2DUnsaved(Skeleton2DAction action, StringView path)
	{
		bool rig = action == .NewRig || action == .OpenRig || action == .CloseRig || action == .CloseWindow;
		bool motion = action == .NewMotion || action == .OpenMotion || action == .CloseMotion || action == .CloseWindow;
		if (!(rig && mSkelRig != null && mSkelRig.IsDirty) && !(motion && mSkelMotion != null && mSkelMotion.IsDirty))
			return false;
		mSkelPending = action;
		mSkelPendingPath.Set(path);
		mSkelOpenUnsaved = true;
		ShowSkeleton2DEditor();
		return true;
	}

	/// Runs the waiting action once the changes were saved or may go.
	void RunSkeleton2DUnsavedAction(bool discard)
	{
		let action = mSkelPending;
		mSkelPending = .None;
		let path = scope String(mSkelPendingPath);
		if (discard)
		{
			if (action == .NewRig || action == .OpenRig || action == .CloseRig || action == .CloseWindow)
				CloseSkeleton2DRig();
			if (action == .NewMotion || action == .OpenMotion || action == .CloseMotion || action == .CloseWindow)
				CloseSkeleton2DMotion();
		}
		switch (action)
		{
		case .NewRig: NewSkeleton2DRig(path);
		case .OpenRig: OpenSkeleton2DRig(path);
		case .CloseRig: CloseSkeleton2DRig();
		case .NewMotion: NewSkeleton2DMotion(path, mSkelPendingLength, mSkelPendingLoop);
		case .OpenMotion: OpenSkeleton2DMotion(path);
		case .CloseMotion: CloseSkeleton2DMotion();
		case .CloseWindow: mShowSkel = false;
		default:
		}
	}

	void CloseSkeleton2DRig()
	{
		Skeleton2DRigSession.Close();
		Skeleton2DMotionSession.ResetPose();
		mSkelDocRevision = -1;
		mSkelMode = .Rig;
		mSkelDrag = .None;
	}

	void CloseSkeleton2DMotion()
	{
		Skeleton2DMotionSession.Close();
		mSkelClipRevision = -1;
	}

	// ---- undo ----

	/// Ctrl+Z / Ctrl+Y while the tab has focus: the rig in rig mode, the motion otherwise. True when it took the key.
	bool Skeleton2DUndo(bool redo)
	{
		if (!mShowSkel || !mSkelFocused) return false;
		if (mSkelMode == .Rig)
		{
			let s = Skeleton2DRigSession;
			if (redo) s.Redo(); else s.Undo();
		}
		else
		{
			let s = Skeleton2DMotionSession;
			if (redo) s.Redo(); else s.Undo();
		}
		return true;
	}

	/// Copies the documents the panels draw from, when they changed.
	void RefreshSkeleton2DViews()
	{
		let rig = Skeleton2DRigSession;
		if (mSkelDocRevision != rig.Revision)
		{
			mSkelDocRevision = rig.Revision;
			mSkelDoc.Clear();
			if (rig.IsOpen)
				mSkelDoc.Read(rig.doc.ToText(.. scope .()));
			// What was picked may have gone with an undo or a removal.
			if (rig.IsOpen && mSkelDoc.FindBone(mSkelBone) == null)
				mSkelBone.Set(mSkelDoc.bones.IsEmpty ? "" : (StringView)mSkelDoc.bones[0].name);
			if (mSkelDoc.FindSlot(mSkelSlot) == null)
				mSkelSlot.Clear();
			if (mSkelDoc.FindConstraint(mSkelConstraint) == null)
				mSkelConstraint.Clear();
		}
		let motion = Skeleton2DMotionSession;
		if (mSkelClipRevision != motion.Revision)
		{
			mSkelClipRevision = motion.Revision;
			let error = scope String();
			mSkelClip.Compile(motion.motion.ToText(.. scope .()), error);
		}
	}

	// ---- window ----

	void DrawSkeleton2DEditor()
	{
		SyncSkeleton2DScene();
		if (!mShowSkel)
		{
			mSkelFocused = false;
			return;
		}
		if (mDockSkel && mAssetCenterDock != 0)
		{
			ImGui.SetNextWindowDockID(mAssetCenterDock);
			mDockSkel = false;
		}
		if (mSkelFocus && Time.FrameCount > mSkelFocusAfter)
		{
			if (mSkelSceneInFront)
				ImGui.SetWindowFocus("Scene");
			else
				ImGui.SetNextWindowFocus();
			mSkelFocus = mSkelSceneInFront = false;
		}
		let rig = Skeleton2DRigSession;
		let motion = Skeleton2DMotionSession;
		if (motion.IsPlaying) motion.Advance(Time.UnscaledDeltaTime);
		RefreshSkeleton2DViews();

		bool open = true;
		let title = scope String();
		if (rig.IsOpen) Path.GetFileName(rig.path, title);
		else title.Append("No rig");
		if (rig.IsDirty || motion.IsDirty) title.Append('*');
		title.Append(" - 2D Rig###2D Rigging");
		let visible = ImGui.Begin(title, &open, ImGui.WindowFlags.MenuBar);
		mSkelFocused = visible && ImGui.IsWindowFocused(ImGui.HoveredFlags.ChildWindows);
		if (visible)
		{
			DrawSkeleton2DMenu(rig, motion);
			DrawSkeleton2DToolbar(rig, motion);
			EnsureImageChecker();
			let avail = ImGui.GetContentRegionAvail();
			let status = ImGui.GetFrameHeight() + 4;
			let timeline = (mSkelMode != .Rig && motion.IsOpen) ? Math.Clamp(avail.y * 0.38f, 150, 330) : 0;
			let height = Math.Max(avail.y - status - (timeline > 0 ? timeline + 4 : 0), 120);
			if (!rig.IsOpen)
				DrawSkeleton2DEmpty(height);
			else
			{
				ImGui.BeginChild("skeltree", .(220, height), 1);
				DrawSkeleton2DTree(rig, motion);
				ImGui.EndChild();
				ImGui.SameLine();
				let panel = 320.0f;
				let width = Math.Max(ImGui.GetContentRegionAvail().x - panel - 8, 160);
				ImGui.BeginChild("skelview", .(width, height), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse);
				DrawSkeleton2DStage(rig, motion);
				ImGui.EndChild();
				ImGui.SameLine();
				ImGui.BeginChild("skelprops", .(0, height), 1);
				if (mSkelMode == .Rig)
					DrawSkeleton2DRigInspector(rig);
				else
					DrawSkeleton2DPoseInspector(motion);
				ImGui.EndChild();
			}
			if (timeline > 0)
				DrawSkeleton2DTimeline(motion, timeline);
			DrawSkeleton2DStatus(rig, motion);
			if (mSkelFocused && !ImGui.IsAnyItemActive())
				DrawSkeleton2DShortcuts(motion);
		}
		DrawSkeleton2DDialogs(rig, motion);
		ImGui.End();
		if (!open && !AskSkeleton2DUnsaved(.CloseWindow, ""))
			mShowSkel = false;
	}

	void DrawSkeleton2DEmpty(float height)
	{
		ImGui.BeginChild("skelempty", .(0, height), 1);
		ImGui.TextWrapped("Open or create a .trig2d rig to author bones, slots, meshes and constraints, then pose it and key .tmotion2d motions.");
		if (ImGui.Button("New Rig...")) OpenSkeleton2DPath(.NewRig);
		ImGui.SameLine();
		if (ImGui.Button("Open Rig...")) OpenSkeleton2DPath(.OpenRig);
		ImGui.Dummy(.(ImGui.GetContentRegionAvail().x, Math.Max(ImGui.GetContentRegionAvail().y, 40)));
		let dropped = scope String();
		if (Animation2DDrop(dropped)) Skeleton2DDropped(dropped);
		ImGui.EndChild();
	}

	void Skeleton2DDropped(StringView path)
	{
		if (path.EndsWith(".trig2d", .OrdinalIgnoreCase)) OpenSkeleton2DRig(path);
		else if (path.EndsWith(".tmotion2d", .OrdinalIgnoreCase)) OpenSkeleton2DMotion(path);
	}

	void DrawSkeleton2DStatus(Rig2DEditorSession rig, Motion2DEditorSession motion)
	{
		let text = scope String();
		if (mSkelMode == .Rig)
		{
			if (rig.IsOpen)
				text.AppendF("{}  undo {}/{}", rig.path, rig.UndoCount, rig.UndoCount + rig.RedoCount);
		}
		else
		{
			text.AppendF("{}", motion.IsOpen ? (StringView)motion.path : "No motion (File > New Motion / Open Motion)");
			if (motion.IsOpen)
				text.AppendF("{}  {:0.###}s / {:0.###}s  undo {}/{}", motion.IsDirty ? "*" : "", motion.Time, motion.motion.length,
					motion.UndoCount, motion.UndoCount + motion.RedoCount);
		}
		StringView said = mSkelMessage.IsEmpty ? (mSkelMode == .Rig ? (StringView)rig.status : motion.status) : mSkelMessage;
		text.AppendF("   {}", said);
		ImGui.TextDisabled(text);
	}

	void DrawSkeleton2DMenu(Rig2DEditorSession rig, Motion2DEditorSession motion)
	{
		if (!ImGui.BeginMenuBar()) return;
		let error = scope String();
		if (ImGui.BeginMenu("File"))
		{
			if (ImGui.MenuItem("New Rig...")) OpenSkeleton2DPath(.NewRig);
			if (ImGui.MenuItem("Open Rig...")) OpenSkeleton2DPath(.OpenRig);
			if (ImGui.MenuItem("Save Rig", "Ctrl+S", false, rig.IsOpen)) SaveSkeleton2DRig();
			if (ImGui.MenuItem("Reload Rig for Posing", null, false, rig.IsOpen)) SyncSkeleton2DRig();
			if (ImGui.MenuItem("Close Rig", null, false, rig.IsOpen) && !AskSkeleton2DUnsaved(.CloseRig, ""))
				CloseSkeleton2DRig();
			ImGui.Separator();
			if (ImGui.MenuItem("New Motion...")) OpenSkeleton2DPath(.NewMotion);
			if (ImGui.MenuItem("Open Motion...")) OpenSkeleton2DPath(.OpenMotion);
			if (ImGui.MenuItem("Save Motion", null, false, motion.IsOpen)) SaveSkeleton2DMotion();
			if (ImGui.MenuItem("Close Motion", null, false, motion.IsOpen) && !AskSkeleton2DUnsaved(.CloseMotion, ""))
				CloseSkeleton2DMotion();
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Edit"))
		{
			let rigMode = mSkelMode == .Rig;
			if (ImGui.MenuItem("Undo", "Ctrl+Z", false, (rigMode ? rig.UndoCount : motion.UndoCount) > 0))
			{
				if (rigMode) rig.Undo(); else motion.Undo();
			}
			if (ImGui.MenuItem("Redo", "Ctrl+Y", false, (rigMode ? rig.RedoCount : motion.RedoCount) > 0))
			{
				if (rigMode) rig.Redo(); else motion.Redo();
			}
			ImGui.Separator();
			let keys = !rigMode && !motion.selection.IsEmpty;
			if (ImGui.MenuItem("Copy Keys", "Ctrl+C", false, keys)) CopySkeleton2D(motion, true);
			if (ImGui.MenuItem("Cut Keys", "Ctrl+X", false, keys))
			{
				mSkelCopiedPose = false;
				Skeleton2DResult(motion.Cut(error), error);
			}
			if (ImGui.MenuItem("Paste Keys at Playhead", null, false, !rigMode && motion.ClipboardCount > 0))
				Skeleton2DResult(motion.Paste(motion.Time, error), error);
			if (ImGui.MenuItem("Delete Keys", "Delete", false, keys)) Skeleton2DResult(motion.DeleteSelected(error), error);
			if (ImGui.MenuItem("Select All Keys", null, false, !rigMode && motion.IsOpen)) motion.SelectAll();
			ImGui.Separator();
			if (ImGui.MenuItem("Copy Pose", null, false, !rigMode && motion.Rig != null)) CopySkeleton2D(motion, false);
			if (ImGui.MenuItem("Paste Pose", null, false, !rigMode && motion.Rig != null))
				Skeleton2DResult(motion.PastePose(Span<StringView>(), error), error);
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("View"))
		{
			if (ImGui.MenuItem("Bones", null, mSkelShowBones)) mSkelShowBones = !mSkelShowBones;
			if (ImGui.MenuItem("Mesh Wireframes", null, mSkelShowMeshes)) mSkelShowMeshes = !mSkelShowMeshes;
			if (ImGui.MenuItem("Constraints in Rig Mode", null, mSkelRigConstraints)) mSkelRigConstraints = !mSkelRigConstraints;
			if (ImGui.MenuItem("Fit Rig")) mSkelFit = true;
			ImGui.EndMenu();
		}
		ImGui.EndMenuBar();
	}

	void DrawSkeleton2DToolbar(Rig2DEditorSession rig, Motion2DEditorSession motion)
	{
		if (ImGui.RadioButton("Rig", mSkelMode == .Rig)) SetSkeleton2DMode(.Rig);
		ImGui.SameLine();
		ImGui.BeginDisabled(!rig.IsOpen);
		if (ImGui.RadioButton("Pose", mSkelMode == .Pose)) SetSkeleton2DMode(.Pose);
		ImGui.SameLine();
		if (ImGui.RadioButton("Animate", mSkelMode == .Animate)) SetSkeleton2DMode(.Animate);
		ImGui.EndDisabled();
		if (!rig.IsOpen) return;

		ImGui.SameLine(0, 24);
		ImGui.SetNextItemWidth(130);
		if (ImGui.BeginCombo("Skin", scope String(rig.SkinName)))
		{
			for (let skin in mSkelDoc.skins)
				if (ImGui.Selectable(skin.name, skin.name == rig.SkinName))
				{
					let error = scope String();
					if (Skeleton2DResult(rig.SetSkin(skin.name, error), error) && Skeleton2DPosable && motion.Rig.FindSkin(skin.name) != null)
						motion.SetSkin(rig.skin, error);
					mSkelVertices.Clear();
				}
			ImGui.EndCombo();
		}
		ImGui.SameLine(0, 24);
		void Tool(char8* label, Skeleton2DTool tool, char8* tip)
		{
			if (ImGui.RadioButton(label, mSkelTool == tool)) mSkelTool = tool;
			if (ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip)) ImGui.SetTooltip(tip);
			ImGui.SameLine();
		}
		if (mSkelMode == .Rig)
		{
			Tool("Rotate", .Rotate, "Drag a bone to turn it toward the pointer.");
			Tool("Move", .Move, "Drag a bone's origin.");
			Tool("Tip", .Tip, "Drag a bone's tip: turns it and sets its length.");
			Tool("Draw Bone", .DrawBone, "Drag to draw a child of the picked bone.");
			Tool("Vertex", .Vertex, "Move mesh vertices. Shift picks more, Ctrl+click adds one.");
		}
		else
		{
			Tool("Rotate", .Rotate, "Drag a bone to turn it toward the pointer, or an IK target to move it.");
			Tool("Move", .Move, "Drag a bone's origin or an IK target.");
		}
		if (ImGui.SmallButton("Fit")) mSkelFit = true;
	}

	/// Bones as a tree, the slots in draw order and the constraints.
	void DrawSkeleton2DTree(Rig2DEditorSession rig, Motion2DEditorSession motion)
	{
		ImGui.SeparatorText("Bones");
		let depths = scope Dictionary<StringView, int>();
		void Bones(StringView parent, int depth)
		{
			for (let bone in mSkelDoc.bones)
			{
				if (bone.parent != parent || depths.ContainsKey(bone.name)) continue;
				depths[bone.name] = depth;
				if (depth > 0) ImGui.Indent(depth * 10);
				if (ImGui.Selectable(scope $"{bone.name}##bone", mSkelBone == bone.name))
					mSkelBone.Set(bone.name);
				if (depth > 0) ImGui.Unindent(depth * 10);
				Bones(bone.name, depth + 1);
			}
		}
		Bones("", 0);

		ImGui.SeparatorText("Slots (back to front)");
		let order = scope List<StringView>();
		if (mSkelMode != .Rig && Skeleton2DPosable && motion.Evaluate(motion.Time, mSkelGhostPose))
		{
			for (let slot in mSkelGhostPose.order)
				order.Add(motion.Rig.slots[slot].name);
		}
		else
			for (let slot in mSkelDoc.slots)
				order.Add(slot.name);
		for (let name in order)
			if (ImGui.Selectable(scope $"{name}##slot", mSkelSlot == name))
				SelectSkeleton2DSlot(name);
		if (order.IsEmpty) ImGui.TextDisabled("(none)");

		ImGui.SeparatorText("Constraints");
		for (let constraint in mSkelDoc.constraints)
			if (ImGui.Selectable(scope $"{constraint.name}  ({constraint.kind})##constraint", mSkelConstraint == constraint.name))
				mSkelConstraint.Set(constraint.name);
		if (mSkelDoc.constraints.IsEmpty) ImGui.TextDisabled("(none)");
	}

	/// Picks a slot and the attachment it shows at setup.
	void SelectSkeleton2DSlot(StringView name)
	{
		if (mSkelSlot == name) return;
		mSkelSlot.Set(name);
		mSkelAttachment.Clear();
		mSkelVertices.Clear();
		let slot = mSkelDoc.FindSlot(name);
		if (slot != null) mSkelAttachment.Set(slot.attachment);
	}

	// ---- stage ----

	ImGui.Vec2 Skeleton2DScreen(Vector2 point) => .(mSkelOrigin.x + mSkelSize.x * 0.5f + (point.x - mSkelCamera.x) * mSkelZoom,
		mSkelOrigin.y + mSkelSize.y * 0.5f - (point.y - mSkelCamera.y) * mSkelZoom);

	Vector2 Skeleton2DPoint(ImGui.Vec2 screen) => .(mSkelCamera.x + (screen.x - mSkelOrigin.x - mSkelSize.x * 0.5f) / mSkelZoom,
		mSkelCamera.y - (screen.y - mSkelOrigin.y - mSkelSize.y * 0.5f) / mSkelZoom);

	static Vector2 Skeleton2DBoneOrigin(Rig2DPose pose, int32 bone) => .(pose.world[bone].tx, pose.world[bone].ty);

	/// Centres and scales the view on the bones and what the slots show.
	void FitSkeleton2D(Rig2D rig, Rig2DPose pose, StringView skinName)
	{
		var low = Vector2(float.MaxValue, float.MaxValue);
		var high = Vector2(float.MinValue, float.MinValue);
		void Include(Vector2 p)
		{
			low = .(Math.Min(low.x, p.x), Math.Min(low.y, p.y));
			high = .(Math.Max(high.x, p.x), Math.Max(high.y, p.y));
		}
		for (int32 i < (int32)rig.bones.Count)
		{
			Include(Skeleton2DBoneOrigin(pose, i));
			Include(pose.world[i].Point(.(rig.bones[i].length, 0)));
		}
		let skin = rig.FindSkin(skinName);
		let positions = scope List<Vector2>();
		for (int32 i < (int32)rig.slots.Count)
		{
			let attachment = rig.FindAttachment(skin, i, rig.slots[i].attachment);
			if (attachment == null) continue;
			positions.Clear();
			pose.Skin(attachment, positions);
			for (let p in positions) Include(p);
		}
		if (low.x > high.x) return;
		mSkelCamera = .((low.x + high.x) * 0.5f, (low.y + high.y) * 0.5f);
		mSkelZoom = Math.Clamp(Math.Min(mSkelSize.x / Math.Max(high.x - low.x, 100), mSkelSize.y / Math.Max(high.y - low.y, 100)) * 0.82f, 0.02f, 64);
		mSkelFit = false;
		mSkelViewMoved = false;
		mSkelFitSize = mSkelSize;
	}

	/// The skeleton the 2D Animation tab's controller preview shows for the motions playing, fitted to the setup pose.
	void DrawSkeleton2DPreview(Animator2DPreview preview, ImGui.Vec2 origin, ImGui.Vec2 size, float zoom)
	{
		let rig = Rig2D.Get(mAnim2DRig);
		if (rig == null)
		{
			ImGui.DrawText(.(origin.x + 8, origin.y + 8), .(0.9f, 0.75f, 0.4f, 1),
				mAnim2DRig.IsEmpty ? "Name a rig to see this motion." : "The rig cannot be loaded.");
			return;
		}
		let pose = scope Rig2DPose();
		pose.Reset(rig);
		pose.Solve(rig);
		// The same drawing as the 2D Rigging tab, with its view borrowed for the call.
		let savedOrigin = mSkelOrigin;
		let savedSize = mSkelSize;
		let savedCamera = mSkelCamera;
		let savedZoom = mSkelZoom;
		let savedFit = mSkelFit;
		let savedMoved = mSkelViewMoved;
		let savedFitSize = mSkelFitSize;
		defer
		{
			mSkelOrigin = savedOrigin;
			mSkelSize = savedSize;
			mSkelCamera = savedCamera;
			mSkelZoom = savedZoom;
			mSkelFit = savedFit;
			mSkelViewMoved = savedMoved;
			mSkelFitSize = savedFitSize;
		}
		mSkelOrigin = origin;
		mSkelSize = size;
		FitSkeleton2D(rig, pose, mAnim2DRigSkin);
		// Room around the setup pose: motions reach past it.
		mSkelZoom *= zoom * 0.75f;
		if (!preview.SkeletalPose(rig, pose)) return;
		let positions = scope List<Vector2>();
		for (let slot in pose.order)
		{
			let attachment = preview.SkeletalAttachment(rig, mAnim2DRigSkin, slot);
			if (attachment != null)
				DrawSkeleton2DAttachment(rig, pose, slot, attachment, .White, positions);
		}
	}

	/// The posed attachment's triangles with its picture, tinted by the slot's color and `tint`.
	void DrawSkeleton2DAttachment(Rig2D rig, Rig2DPose pose, int32 slot, Rig2DAttachment attachment, Color tint, List<Vector2> positions)
	{
		positions.Clear();
		pose.Skin(attachment, positions);
		let own = rig.slots[slot].color;
		let color = Color(own.r * tint.r, own.g * tint.g, own.b * tint.b, own.a * tint.a);
		let texture = attachment.picture.IsEmpty ? Gfx.WhiteTexture : Assets.GetTexture(attachment.picture);
		for (int i = 0; i + 2 < attachment.triangles.Count; i += 3)
		{
			let a = (int)attachment.triangles[i], b = (int)attachment.triangles[i + 1], c = (int)attachment.triangles[i + 2];
			let pa = Skeleton2DScreen(positions[a]), pb = Skeleton2DScreen(positions[b]), pc = Skeleton2DScreen(positions[c]);
			if (!texture.Valid)
			{
				ImGui.DrawTriangleFilled(pa, pb, pc, color);
				continue;
			}
			let ua = attachment.vertices[a].uv, ub = attachment.vertices[b].uv, uc = attachment.vertices[c].uv;
			ImGui.DrawImageTriangle(texture.idx, pa, pb, pc, .(ua.x, ua.y), .(ub.x, ub.y), .(uc.x, uc.y), color);
		}
	}

	void DrawSkeleton2DBones(Rig2D rig, Rig2DPose pose)
	{
		for (int32 i < (int32)rig.bones.Count)
		{
			let picked = rig.bones[i].name == mSkelBone;
			let color = picked ? Color(1, 0.82f, 0.2f, 0.95f) : Color(0.82f, 0.85f, 0.9f, 0.6f);
			let a = Skeleton2DScreen(Skeleton2DBoneOrigin(pose, i));
			let b = Skeleton2DScreen(pose.world[i].Point(.(rig.bones[i].length, 0)));
			let dx = b.x - a.x, dy = b.y - a.y;
			let length = Math.Sqrt(dx * dx + dy * dy);
			if (length > 1)
			{
				let wide = Math.Clamp(length * 0.1f, 2, 7);
				let nx = -dy / length * wide, ny = dx / length * wide;
				let left = ImGui.Vec2(a.x + dx * 0.18f + nx, a.y + dy * 0.18f + ny);
				let right = ImGui.Vec2(a.x + dx * 0.18f - nx, a.y + dy * 0.18f - ny);
				ImGui.DrawQuadFilled(a, left, b, right, Color(color.r, color.g, color.b, color.a * 0.45f));
				ImGui.DrawLine(a, left, color);
				ImGui.DrawLine(left, b, color);
				ImGui.DrawLine(b, right, color);
				ImGui.DrawLine(right, a, color);
			}
			ImGui.DrawCircle(a, picked ? 5.5f : 4, color, picked ? 2 : 1.5f);
		}
	}

	/// Where an IK constraint reaches: its posed point, else its target bone.
	static Vector2 Skeleton2DReach(Rig2D rig, Rig2DPose pose, int32 constraint) =>
		pose.targets[constraint] ?? Skeleton2DBoneOrigin(pose, rig.constraints[constraint].target);

	void DrawSkeleton2DTargets(Rig2D rig, Rig2DPose pose)
	{
		for (int32 i < (int32)rig.constraints.Count)
		{
			let constraint = rig.constraints[i];
			if (constraint.kind != .IK) continue;
			let at = Skeleton2DScreen(Skeleton2DReach(rig, pose, i));
			let color = constraint.name == mSkelConstraint ? Color(1, 1, 1, 1) : Color(1, 0.35f, 0.75f, 0.95f);
			ImGui.DrawCircle(at, 7, color, 1.5f);
			ImGui.DrawLine(.(at.x - 11, at.y), .(at.x + 11, at.y), color, 1.5f);
			ImGui.DrawLine(.(at.x, at.y - 11), .(at.x, at.y + 11), color, 1.5f);
		}
	}

	void DrawSkeleton2DStage(Rig2DEditorSession rigSession, Motion2DEditorSession motion)
	{
		mSkelOrigin = ImGui.GetCursorScreenPos();
		var size = ImGui.GetContentRegionAvail();
		size.x = Math.Max(size.x, 32);
		size.y = Math.Max(size.y, 32);
		mSkelSize = size;
		ImGui.InvisibleButton("skelstage", size);
		let hovered = ImGui.IsItemHovered();
		let dropped = scope String();
		if (Animation2DDrop(dropped))
		{
			Skeleton2DDropped(dropped);
			return;
		}
		let max = ImGui.Vec2(mSkelOrigin.x + size.x, mSkelOrigin.y + size.y);
		ImGui.DrawRectFilled(mSkelOrigin, max, .(0.11f, 0.11f, 0.12f, 1));
		let posing = mSkelMode != .Rig;
		if (posing && !Skeleton2DPosable)
		{
			ImGui.DrawTextWrapped(.(mSkelOrigin.x + 12, mSkelOrigin.y + 12), .(0.9f, 0.75f, 0.45f, 1),
				"Save the rig to pose it.", size.x - 24);
			return;
		}

		// The wheel zooms about the pointer; the middle or right button drags the view.
		let mouse = ImGui.GetMousePos();
		if (hovered && Input.MouseWheel != 0)
		{
			let before = Skeleton2DPoint(mouse);
			mSkelZoom = Math.Clamp(mSkelZoom * (Input.MouseWheel > 0 ? 1.2f : 1 / 1.2f), 0.02f, 64);
			let after = Skeleton2DPoint(mouse);
			mSkelCamera = .(mSkelCamera.x + before.x - after.x, mSkelCamera.y + before.y - after.y);
			mSkelViewMoved = true;
		}
		if (hovered && (ImGui.IsMouseClicked(1) || ImGui.IsMouseClicked(2)))
		{
			mSkelPanning = true;
			mSkelPanFrom = mouse;
		}
		if (mSkelPanning)
		{
			mSkelCamera = .(mSkelCamera.x - (mouse.x - mSkelPanFrom.x) / mSkelZoom, mSkelCamera.y + (mouse.y - mSkelPanFrom.y) / mSkelZoom);
			if (mouse.x != mSkelPanFrom.x || mouse.y != mSkelPanFrom.y)
				mSkelViewMoved = true;
			mSkelPanFrom = mouse;
			mSkelPanning = ImGui.IsMouseDown(1) || ImGui.IsMouseDown(2);
		}

		// Input first: a command replaces the rig being posed.
		if (posing)
			UpdateSkeleton2DPoseDrag(motion, hovered);
		else
			UpdateSkeleton2DRigDrag(rigSession, hovered);

		let rig = posing ? motion.Rig : rigSession.Rig;
		if (rig == null) return;
		if (!(posing ? motion.Evaluate(motion.Time, mSkelPose) : rigSession.Evaluate(mSkelPose, mSkelRigConstraints)))
			return;
		let skinName = posing ? (StringView)motion.skin : rigSession.SkinName;
		if (mSkelFit || (!mSkelViewMoved && (mSkelSize.x != mSkelFitSize.x || mSkelSize.y != mSkelFitSize.y)))
			FitSkeleton2D(rig, mSkelPose, skinName);

		ImGui.PushClipRect(mSkelOrigin, max);
		let zero = Skeleton2DScreen(.(0, 0));
		ImGui.DrawLine(.(mSkelOrigin.x, zero.y), .(max.x, zero.y), .(0.45f, 0.25f, 0.25f, 0.6f));
		ImGui.DrawLine(.(zero.x, mSkelOrigin.y), .(zero.x, max.y), .(0.25f, 0.45f, 0.25f, 0.6f));
		let positions = scope List<Vector2>();

		if (posing)
		{
			let ghosts = scope List<Motion2DGhost>();
			motion.Ghosts(ghosts);
			for (let ghost in ghosts)
			{
				motion.Evaluate(ghost.time, mSkelGhostPose, false);
				let alpha = Math.Max(0.34f - 0.05f * (Math.Abs(ghost.offset) - 1), 0.1f);
				let tint = ghost.offset < 0 ? Color(0.35f, 0.55f, 1, alpha) : Color(1, 0.55f, 0.25f, alpha);
				for (let slot in mSkelGhostPose.order)
					if (let attachment = motion.Attachment(slot, ghost.time, false))
						DrawSkeleton2DAttachment(rig, mSkelGhostPose, slot, attachment, tint, positions);
			}
		}

		Rig2DAttachment edited = null;
		for (let slot in mSkelPose.order)
		{
			Rig2DAttachment attachment;
			if (posing)
				attachment = motion.Attachment(slot, motion.Time);
			else
			{
				// Rig mode shows the picked slot's picked attachment, so it can be edited when the setup shows another.
				let picked = rig.slots[slot].name == mSkelSlot && !mSkelAttachment.IsEmpty;
				attachment = rigSession.Attachment(slot, picked ? (StringView)mSkelAttachment : default);
				if (picked) edited = attachment;
			}
			if (attachment == null) continue;
			DrawSkeleton2DAttachment(rig, mSkelPose, slot, attachment, .White, positions);
			if (mSkelShowMeshes || (rig.slots[slot].name == mSkelSlot))
			{
				let color = rig.slots[slot].name == mSkelSlot ? Color(0.4f, 1, 0.8f, 0.85f) : Color(0.4f, 0.9f, 0.8f, 0.35f);
				for (int i = 0; i + 2 < attachment.triangles.Count; i += 3)
					for (int n < 3)
						ImGui.DrawLine(Skeleton2DScreen(positions[(int)attachment.triangles[i + n]]),
							Skeleton2DScreen(positions[(int)attachment.triangles[i + (n + 1) % 3]]), color);
			}
		}

		if (mSkelShowBones) DrawSkeleton2DBones(rig, mSkelPose);
		DrawSkeleton2DTargets(rig, mSkelPose);

		if (!posing && mSkelTool == .Vertex && edited != null)
		{
			// The document's vertices, also those no triangle uses yet.
			let skin = rigSession.doc.FindSkin(rigSession.SkinName);
			let mesh = skin?.Find(mSkelSlot, mSkelAttachment);
			if (mesh != null && mesh.isMesh)
				for (int32 i < (int32)mesh.vertices.Count)
				{
					let at = Skeleton2DScreen(mesh.vertices[i].position);
					let order = mSkelVertices.IndexOf(i);
					ImGui.DrawCircleFilled(at, order >= 0 ? 5.5f : 3.5f, order >= 0 ? Color(1, 0.82f, 0.2f, 1) : Color(0.4f, 1, 0.8f, 1));
					if (order >= 0) ImGui.DrawText(.(at.x + 6, at.y - 14), .(1, 1, 1, 0.9f), scope $"{i}");
				}
		}
		if (mSkelDrag == .Draw)
		{
			ImGui.DrawLine(Skeleton2DScreen(mSkelDrawStart), mouse, .(1, 0.82f, 0.2f, 1), 2);
			ImGui.DrawCircle(Skeleton2DScreen(mSkelDrawStart), 4, .(1, 0.82f, 0.2f, 1), 2);
		}
		if (posing)
		{
			let note = motion.PendingCount > 0 ? scope $"{motion.PendingCount} pose change(s) not keyed (K keys them)" : scope String();
			if (rigSession.IsDirty) note.Append(note.IsEmpty ? "Posing the saved rig; save to see rig changes." : "  |  posing the saved rig");
			if (!note.IsEmpty) ImGui.DrawText(.(mSkelOrigin.x + 8, mSkelOrigin.y + 8), .(1, 0.8f, 0.4f, 1), note);
		}
		ImGui.PopClipRect();
	}

	/// Starts, applies and ends the pointer's drag in rig mode.
	void UpdateSkeleton2DRigDrag(Rig2DEditorSession s, bool hovered)
	{
		let mouse = ImGui.GetMousePos();
		let point = Skeleton2DPoint(mouse);
		let error = scope String();
		if (mSkelDrag == .None)
		{
			if (!hovered || !ImGui.IsMouseClicked(0)) return;
			mSkelPress = mouse;
			mSkelDragged = false;
			switch (mSkelTool)
			{
			case .Vertex:
				if (mSkelSlot.IsEmpty || mSkelAttachment.IsEmpty)
				{
					mSkelMessage.Set("Pick a slot with a mesh attachment first.");
					return;
				}
				if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
				{
					AddSkeleton2DVertex(s, point);
					return;
				}
				let index = (int32)s.PickVertex(mSkelSlot, mSkelAttachment, point, 9 / mSkelZoom);
				let more = ImGui.IsKeyDown(ImGui.Key.LeftShift);
				if (index < 0)
				{
					if (!more) mSkelVertices.Clear();
					return;
				}
				if (!more) mSkelVertices.Clear();
				mSkelVertices.Remove(index);
				mSkelVertices.Add(index);
				while (mSkelVertices.Count > 3) mSkelVertices.RemoveAt(0);
				let position = s.doc.FindSkin(s.SkinName).Find(mSkelSlot, mSkelAttachment).vertices[index].position;
				mSkelGrab = .(position.x - point.x, position.y - point.y);
				mSkelDrag = .Vertex;
			case .DrawBone:
				mSkelDrawStart = point;
				// Starting on the picked bone's tip joins them.
				if (s.Evaluate(mSkelGhostPose, false))
				{
					let bone = s.Rig.FindBone(mSkelBone);
					if (bone >= 0)
					{
						let tip = mSkelGhostPose.world[bone].Point(.(s.Rig.bones[bone].length, 0));
						if ((tip - point).Length * mSkelZoom <= 10) mSkelDrawStart = tip;
					}
				}
				mSkelDrag = .Draw;
			default:
				let picked = s.PickBone(point, 10 / mSkelZoom);
				if (picked < 0) return;
				mSkelBone.Set(s.Rig.bones[picked].name);
				s.Evaluate(mSkelGhostPose, false);
				// The grabbed point follows the pointer: the origin when moving, the tip when setting it.
				let world = mSkelGhostPose.world[picked];
				let held = mSkelTool == .Tip ? world.Point(.(s.Rig.bones[picked].length, 0)) : Vector2(world.tx, world.ty);
				mSkelGrab = mSkelTool == .Move ? Vector2(held.x - point.x, held.y - point.y) : .(0, 0);
				mSkelDragName.Set(mSkelBone);
				mSkelDrag = .Bone;
			}
			return;
		}

		let moved = Math.Abs(mouse.x - mSkelPress.x) + Math.Abs(mouse.y - mSkelPress.y) > 3;
		if (ImGui.IsMouseDown(0))
		{
			if (!mSkelDragged && !moved) return;
			if (!mSkelDragged && mSkelDrag != .Draw) s.BeginGesture();
			mSkelDragged = true;
			let to = Vector2(point.x + mSkelGrab.x, point.y + mSkelGrab.y);
			if (mSkelDrag == .Vertex && !mSkelVertices.IsEmpty)
				Skeleton2DResult(s.MoveVertex(mSkelSlot, mSkelAttachment, mSkelVertices.Back, to, error), error);
			else if (mSkelDrag == .Bone)
			{
				bool ok;
				switch (mSkelTool)
				{
				case .Move: ok = s.MoveBone(mSkelDragName, to, error);
				case .Tip: ok = s.SetBoneTip(mSkelDragName, point, error);
				default: ok = s.AimBone(mSkelDragName, point, error);
				}
				Skeleton2DResult(ok, error);
			}
			return;
		}
		if (mSkelDrag == .Draw && mSkelDragged)
		{
			let name = Skeleton2DFreeName("bone", scope (candidate) => s.doc.FindBone(candidate) != null, .. scope .());
			let parent = s.doc.FindBone(mSkelBone) != null ? (StringView)mSkelBone : (StringView)s.doc.bones[0].name;
			if (Skeleton2DResult(s.DrawBone(name, scope String(parent), mSkelDrawStart, point, error), error))
				mSkelBone.Set(name);
		}
		s.EndGesture();
		mSkelDrag = .None;
	}

	static void Skeleton2DFreeName(StringView prefix, delegate bool(StringView) taken, String outName)
	{
		outName.Set(prefix);
		for (int i = 2; taken(outName); i++)
		{
			outName.Clear();
			outName.AppendF("{}{}", prefix, i);
		}
	}

	/// Adds a mesh vertex at a rig point, taking the picture place of the triangle under it and the nearest vertex's
	/// weights. It is picked, to be joined to others with Add Triangle.
	void AddSkeleton2DVertex(Rig2DEditorSession s, Vector2 point)
	{
		let skin = s.doc.FindSkin(s.SkinName);
		let mesh = skin?.Find(mSkelSlot, mSkelAttachment);
		if (mesh == null || !mesh.isMesh || mesh.vertices.IsEmpty)
		{
			mSkelMessage.Set("Vertices are added to a mesh attachment of the picked skin.");
			return;
		}
		int nearest = 0;
		for (int i < mesh.vertices.Count)
			if ((mesh.vertices[i].position - point).Length < (mesh.vertices[nearest].position - point).Length)
				nearest = i;
		var uv = mesh.vertices[nearest].uv;
		for (int i = 0; i + 2 < mesh.triangles.Count; i += 3)
		{
			let a = mesh.vertices[mesh.triangles[i]], b = mesh.vertices[mesh.triangles[i + 1]], c = mesh.vertices[mesh.triangles[i + 2]];
			let area = (b.position.x - a.position.x) * (c.position.y - a.position.y) - (c.position.x - a.position.x) * (b.position.y - a.position.y);
			if (area == 0) continue;
			let v = ((point.x - a.position.x) * (c.position.y - a.position.y) - (c.position.x - a.position.x) * (point.y - a.position.y)) / area;
			let w = ((b.position.x - a.position.x) * (point.y - a.position.y) - (point.x - a.position.x) * (b.position.y - a.position.y)) / area;
			if (v < 0 || w < 0 || v + w > 1) continue;
			uv = .(a.uv.x * (1 - v - w) + b.uv.x * v + c.uv.x * w, a.uv.y * (1 - v - w) + b.uv.y * v + c.uv.y * w);
			break;
		}
		// Copied: the command replaces the document's records.
		let weights = scope List<Rig2DDocWeight>();
		defer { ClearAndDeleteItems!(weights); }
		for (let weight in mesh.vertices[nearest].weights)
			weights.Add(new .(weight.bone, weight.weight));
		let index = (int32)mesh.vertices.Count;
		let error = scope String();
		if (Skeleton2DResult(s.AddVertex(mSkelSlot, mSkelAttachment, point, uv, weights, error), error))
		{
			mSkelVertices.Add(index);
			while (mSkelVertices.Count > 3) mSkelVertices.RemoveAt(0);
		}
	}

	/// Starts, applies and ends the pointer's drag of a bone or an IK target in pose and animation mode.
	void UpdateSkeleton2DPoseDrag(Motion2DEditorSession s, bool hovered)
	{
		let mouse = ImGui.GetMousePos();
		let point = Skeleton2DPoint(mouse);
		let error = scope String();
		if (mSkelDrag == .None)
		{
			if (!hovered || !ImGui.IsMouseClicked(0) || !s.Evaluate(s.Time, mSkelGhostPose)) return;
			mSkelPress = mouse;
			mSkelDragged = false;
			let rig = s.Rig;
			for (int32 i < (int32)rig.constraints.Count)
			{
				if (rig.constraints[i].kind != .IK) continue;
				let reach = Skeleton2DReach(rig, mSkelGhostPose, i);
				if ((reach - point).Length * mSkelZoom > 9) continue;
				mSkelConstraint.Set(rig.constraints[i].name);
				mSkelDragName.Set(mSkelConstraint);
				mSkelGrab = .(reach.x - point.x, reach.y - point.y);
				mSkelDrag = .Target;
				return;
			}
			let picked = s.PickBone(point, 10 / mSkelZoom);
			if (picked < 0) return;
			mSkelBone.Set(rig.bones[picked].name);
			mSkelDragName.Set(mSkelBone);
			let origin = Skeleton2DBoneOrigin(mSkelGhostPose, picked);
			mSkelGrab = .(origin.x - point.x, origin.y - point.y);
			mSkelDrag = .Bone;
			return;
		}
		if (mSkelDrag != .Bone && mSkelDrag != .Target)
		{
			mSkelDrag = .None;
			return;
		}
		if (ImGui.IsMouseDown(0))
		{
			if (!mSkelDragged && Math.Abs(mouse.x - mSkelPress.x) + Math.Abs(mouse.y - mSkelPress.y) <= 3) return;
			if (!mSkelDragged) s.BeginGesture();
			mSkelDragged = true;
			let to = Vector2(point.x + mSkelGrab.x, point.y + mSkelGrab.y);
			bool ok;
			if (mSkelDrag == .Target)
				ok = s.SetTarget(mSkelDragName, to, error);
			else if (mSkelTool == .Move)
				ok = s.MoveBone(mSkelDragName, to, error);
			else
				ok = s.AimBone(mSkelDragName, point, error);
			Skeleton2DResult(ok, error);
			return;
		}
		s.EndGesture();
		mSkelDrag = .None;
	}

	// ---- shortcuts ----

	/// Whether Ctrl+V pastes the copied pose rather than the copied keys: whichever was copied last.
	bool mSkelCopiedPose;

	void CopySkeleton2D(Motion2DEditorSession s, bool keys)
	{
		let error = scope String();
		if (Skeleton2DResult(keys ? s.Copy(error) : s.CopyPose(error), error))
			mSkelCopiedPose = !keys;
	}

	void DrawSkeleton2DShortcuts(Motion2DEditorSession s)
	{
		let control = ImGui.IsKeyDown(ImGui.Key.LeftCtrl);
		let error = scope String();
		if (control && ImGui.IsKeyPressed(ImGui.Key.S))
		{
			if (mSkelMode == .Rig) SaveSkeleton2DRig();
			else SaveSkeleton2DMotion();
			return;
		}
		if (mSkelMode == .Rig) return;
		if (control)
		{
			if (ImGui.IsKeyPressed(ImGui.Key.C)) CopySkeleton2D(s, mSkelMode == .Animate && !s.selection.IsEmpty);
			if (ImGui.IsKeyPressed(ImGui.Key.X) && !s.selection.IsEmpty)
			{
				mSkelCopiedPose = false;
				Skeleton2DResult(s.Cut(error), error);
			}
			if (ImGui.IsKeyPressed(ImGui.Key.V))
				Skeleton2DResult(mSkelCopiedPose ? s.PastePose(Span<StringView>(), error) : s.Paste(s.Time, error), error);
			return;
		}
		if (ImGui.IsKeyPressed(ImGui.Key.Space) && s.IsOpen)
		{
			if (s.IsPlaying) s.Pause();
			else Skeleton2DResult(s.Play(error), error);
		}
		if (ImGui.IsKeyPressed(ImGui.Key.K) && s.IsOpen) Skeleton2DResult(s.KeyPose(error), error);
		if (ImGui.IsKeyPressed(ImGui.Key.Delete) && !s.selection.IsEmpty) Skeleton2DResult(s.DeleteSelected(error), error);
		if (ImGui.IsKeyPressed(ImGui.Key.Home)) s.Rewind();
	}

	// ---- dialogs ----

	void OpenSkeleton2DPath(Skeleton2DAction action)
	{
		ShowSkeleton2DEditor();
		mSkelPathAction = action;
		mSkelPathText.Clear();
		let type = (action == .OpenRig) ? ".trig2d" : ".tmotion2d";
		if ((action == .OpenRig || action == .OpenMotion) && mSelectedAsset.EndsWith(type))
			Assets.MakeRelative(mSelectedAsset, mSkelPathText);
		mSkelOpenPath = true;
	}

	void DrawSkeleton2DDialogs(Rig2DEditorSession rig, Motion2DEditorSession motion)
	{
		if (mSkelOpenPath) { ImGui.OpenPopup("2D Rig File"); mSkelOpenPath = false; }
		if (mSkelOpenUnsaved) { ImGui.OpenPopup("Unsaved 2D Rig"); mSkelOpenUnsaved = false; }

		if (ImGui.BeginPopupModal("2D Rig File", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			switch (mSkelPathAction)
			{
			case .NewRig: ImGui.Text("New rig, in the project (.trig2d):");
			case .OpenRig: ImGui.Text("Rig to open (.trig2d):");
			case .NewMotion: ImGui.Text("New motion, in the project (.tmotion2d):");
			default: ImGui.Text("Motion to open (.tmotion2d):");
			}
			ImGui.SetNextItemWidth(520);
			let enter = ImGui.InputText("##path", mSkelPathText, ImGui.InputFlags.EnterReturnsTrue);
			if (mSkelPathAction == .NewMotion)
			{
				ImGui.SetNextItemWidth(140);
				ImGui.DragFloat("Length (s)", ref mSkelNewLength, 0.05f, Motion2D.MinLength, 3600);
				ImGui.SameLine();
				if (ImGui.RadioButton("Once", mSkelNewLoop == 0)) mSkelNewLoop = 0;
				ImGui.SameLine();
				if (ImGui.RadioButton("Loop", mSkelNewLoop == 1)) mSkelNewLoop = 1;
				ImGui.SameLine();
				if (ImGui.RadioButton("Ping-pong", mSkelNewLoop == 2)) mSkelNewLoop = 2;
			}
			if (ImGui.Button("OK") || enter)
			{
				let path = scope String(mSkelPathText);
				let action = mSkelPathAction;
				mSkelPathAction = .None;
				ImGui.CloseCurrentPopup();
				switch (action)
				{
				case .NewRig: NewSkeleton2DRig(path);
				case .OpenRig: OpenSkeleton2DRig(path);
				case .NewMotion: NewSkeleton2DMotion(path, mSkelNewLength, mSkelNewLoop);
				case .OpenMotion: OpenSkeleton2DMotion(path);
				default:
				}
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel")) { mSkelPathAction = .None; ImGui.CloseCurrentPopup(); }
			ImGui.EndPopup();
		}

		if (ImGui.BeginPopupModal("Unsaved 2D Rig", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			let action = mSkelPending;
			let asksRig = rig.IsDirty && (action == .NewRig || action == .OpenRig || action == .CloseRig || action == .CloseWindow);
			let asksMotion = motion.IsDirty && (action == .NewMotion || action == .OpenMotion || action == .CloseMotion || action == .CloseWindow);
			ImGui.Text("Save these changes?");
			if (asksRig) ImGui.BulletText(scope String(rig.path));
			if (asksMotion) ImGui.BulletText(scope String(motion.path));
			if (ImGui.Button("Save"))
			{
				if ((!asksRig || SaveSkeleton2DRig()) && (!asksMotion || SaveSkeleton2DMotion()))
					RunSkeleton2DUnsavedAction(false);
				else
					mSkelPending = .None;
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Discard"))
			{
				RunSkeleton2DUnsavedAction(true);
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel"))
			{
				mSkelPending = .None;
				ImGui.CloseCurrentPopup();
			}
			ImGui.EndPopup();
		}
	}
}
