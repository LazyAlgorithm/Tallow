using System;
using System.IO;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The 2D Animation tab (D10). Clip view: the frames on the left, the animated picture with its transport and timeline in
/// the middle, loop mode, timing, pivot and events on the right; every change goes through `Animation2DEditorSession`,
/// which `--animation2d-editor-test` drives headless. Controller Preview view: runs the runtime state machine
/// (`Animator2DPreview`) on a controller and clip list without a scene object. Opened from the Project panel
/// (double-click a `.tanim2d`, Create > 2D Animation Clip) or Window > 2D Animation.
extension EditorApp
{
	enum Animation2DPathAction { None, New, Open }
	enum Animation2DUnsavedAction { None, New, Open, Close, CloseWindow }

	/// How far a clip's pictures reach from their pivots, in texels, so that every frame draws at one scale around it.
	struct Animation2DBounds
	{
		public float left, right, bottom, top;

		public void Include(Animation2DLook look) mut
		{
			left = Math.Max(left, look.pivot.x * look.rect.width);
			right = Math.Max(right, (1 - look.pivot.x) * look.rect.width);
			bottom = Math.Max(bottom, look.pivot.y * look.rect.height);
			top = Math.Max(top, (1 - look.pivot.y) * look.rect.height);
		}
	}

	Animation2DEditorSession mAnim2D ~ delete _;
	Animator2DPreview mAnim2DPreview ~ delete _;
	bool mShowAnim2D;
	bool mDockAnim2D;
	bool mAnim2DFocus;
	bool mAnim2DFocused;
	int64 mAnim2DFocusAfter = 5;
	int32 mAnim2DView; // 0: clip, 1: controller preview
	bool mAnim2DPickPivot;
	float mAnim2DZoom = 1;
	// clip view fields, refilled from the session while no widget is held
	float mAnim2DDuration, mAnim2DFps = 10, mAnim2DEventValue;
	float mAnim2DPivotX, mAnim2DPivotY;
	String mAnim2DSource = new .() ~ delete _;
	String mAnim2DEventName = new .() ~ delete _;
	List<String> mAnim2DEventNames = new .() ~ DeleteContainerAndItems!(_);
	List<float> mAnim2DEventValues = new .() ~ delete _;
	/// The sheet named in the source field, for picking a region or animation.
	SpriteSheet mAnim2DSheet ~ delete _;
	String mAnim2DSheetPath = new .() ~ delete _;
	int mAnim2DSheetRevision = -1;
	List<String> mAnim2DProblems = new .() ~ DeleteContainerAndItems!(_);
	Animation2DBounds mAnim2DBounds;
	int mAnim2DDerivedRevision = -1, mAnim2DDerivedAssets = -1;
	// controller preview
	String mAnim2DController = new .() ~ delete _;
	String mAnim2DClips = new .() ~ delete _;
	String mAnim2DDefaultClip = new .() ~ delete _;
	/// The skeleton that shows `.tmotion2d` clips: a 2D rig and its skin.
	String mAnim2DRig = new .() ~ delete _;
	String mAnim2DRigSkin = new .() ~ delete _;
	bool mAnim2DPreviewPlaying = true;
	float mAnim2DPreviewSpeed = 1, mAnim2DFade = 0.15f;
	Animation2DBounds mAnim2DPreviewBounds;
	String mAnim2DPreviewProblem = new .() ~ delete _;
	// dialogs
	bool mAnim2DOpenPath, mAnim2DOpenUnsaved;
	Animation2DPathAction mAnim2DPathAction;
	String mAnim2DPathText = new .() ~ delete _;
	Animation2DUnsavedAction mAnim2DUnsavedAction;
	String mAnim2DPendingPath = new .() ~ delete _;

	Animation2DEditorSession Animation2DSession => mAnim2D ?? (mAnim2D = new .());
	Animator2DPreview Animation2DPreviewer => mAnim2DPreview ?? (mAnim2DPreview = new .());

	void ShowAnimation2DEditor()
	{
		mShowAnim2D = true;
		mDockAnim2D = true;
		mAnim2DFocus = true;
	}

	void Animation2DLog(bool ok, String error)
	{
		if (!ok) Log.Error(error);
	}

	/// Opens a `.tanim2d` (a full or project-relative path). With unsaved changes in the open one, asks first.
	void OpenAnimation2DClip(StringView path)
	{
		let s = Animation2DSession;
		ShowAnimation2DEditor();
		mAnim2DView = 0;
		let error = scope String();
		let name = scope String();
		if (!s.AssetName(path, StringView[1](".tanim2d"), name, error)) { Log.Error(error); return; }
		if (s.path == name) return;
		if (AskAnimation2DUnsaved(.Open, name)) return;
		Animation2DLog(s.Open(name, error), error);
		OnAnimation2DOpened();
	}

	/// Starts a clip that is written on the first save, once it has a frame.
	void NewAnimation2DClip(StringView path)
	{
		let s = Animation2DSession;
		ShowAnimation2DEditor();
		mAnim2DView = 0;
		if (AskAnimation2DUnsaved(.New, path)) return;
		let error = scope String();
		Animation2DLog(s.New(path, error), error);
		OnAnimation2DOpened();
	}

	void OnAnimation2DOpened()
	{
		mAnim2DZoom = 1;
		mAnim2DPickPivot = false;
		mAnim2DDerivedRevision = -1;
	}

	bool AskAnimation2DUnsaved(Animation2DUnsavedAction action, StringView path)
	{
		if (mAnim2D == null || !mAnim2D.IsDirty) return false;
		mAnim2DUnsavedAction = action;
		mAnim2DPendingPath.Set(path);
		mAnim2DOpenUnsaved = true;
		ShowAnimation2DEditor();
		return true;
	}

	/// Runs the waiting action once the clip was saved or its changes may go.
	void RunAnimation2DUnsavedAction()
	{
		let action = mAnim2DUnsavedAction;
		mAnim2DUnsavedAction = .None;
		mAnim2D.Close();
		OnAnimation2DOpened();
		switch (action)
		{
		case .Open: OpenAnimation2DClip(scope String(mAnim2DPendingPath));
		case .New: NewAnimation2DClip(scope String(mAnim2DPendingPath));
		case .CloseWindow: mShowAnim2D = false;
		default:
		}
	}

	/// Ctrl+Z / Ctrl+Y while the clip view has focus. True when it took the key.
	bool Animation2DUndo(bool redo)
	{
		if (!mShowAnim2D || !mAnim2DFocused || mAnim2DView != 0 || mAnim2D == null) return false;
		if (redo) mAnim2D.Redo(); else mAnim2D.Undo();
		return true;
	}

	void DrawAnimation2DEditor()
	{
		if (!mShowAnim2D)
		{
			mAnim2DFocused = false;
			return;
		}
		if (mDockAnim2D && mAssetCenterDock != 0)
		{
			ImGui.SetNextWindowDockID(mAssetCenterDock);
			mDockAnim2D = false;
		}
		if (mAnim2DFocus && Time.FrameCount > mAnim2DFocusAfter)
		{
			ImGui.SetNextWindowFocus();
			mAnim2DFocus = false;
		}
		let s = Animation2DSession;
		bool open = true;
		let title = scope String();
		if (s.IsOpen) Path.GetFileName(s.path, title);
		else title.Append("No clip");
		if (s.IsDirty) title.Append('*');
		title.Append(" - 2D Animation###2D Animation");
		let visible = ImGui.Begin(title, &open, ImGui.WindowFlags.MenuBar);
		mAnim2DFocused = visible && ImGui.IsWindowFocused(ImGui.HoveredFlags.ChildWindows);
		if (visible)
		{
			DrawAnimation2DMenu(s);
			if (ImGui.RadioButton("Clip", mAnim2DView == 0)) mAnim2DView = 0;
			ImGui.SameLine();
			if (ImGui.RadioButton("Controller Preview", mAnim2DView == 1)) mAnim2DView = 1;
			EnsureImageChecker();
			let height = ImGui.GetContentRegionAvail().y - ImGui.GetFrameHeight() - 4;
			if (mAnim2DView == 0)
				DrawAnimation2DClipView(s, height);
			else
				DrawAnimation2DControllerView(height);
			ImGui.TextDisabled(mAnim2DView == 0 ?
				scope $"{s.clip.frames.Count} frame(s)  {s.PreviewLength:0.###}s a pass  undo {s.UndoCount}/{s.UndoCount + s.RedoCount}   {s.status}" :
				scope $"{mAnim2DPreviewProblem}");
		}
		DrawAnimation2DDialogs(s);
		ImGui.End();
		if (!open && !AskAnimation2DUnsaved(.CloseWindow, ""))
			mShowAnim2D = false;
	}

	void OpenAnimation2DPath(Animation2DPathAction action)
	{
		mAnim2DPathAction = action;
		mAnim2DPathText.Clear();
		if (action == .Open && mSelectedAsset.EndsWith(".tanim2d"))
			Assets.MakeRelative(mSelectedAsset, mAnim2DPathText);
		mAnim2DOpenPath = true;
	}

	void DrawAnimation2DMenu(Animation2DEditorSession s)
	{
		if (!ImGui.BeginMenuBar()) return;
		let error = scope String();
		if (ImGui.BeginMenu("File"))
		{
			if (ImGui.MenuItem("New Clip...")) OpenAnimation2DPath(.New);
			if (ImGui.MenuItem("Open Clip...")) OpenAnimation2DPath(.Open);
			if (ImGui.MenuItem("Save", "Ctrl+S", false, s.IsOpen)) Animation2DLog(s.Save(error), error);
			ImGui.Separator();
			if (ImGui.MenuItem("Close Clip", null, false, s.IsOpen) && !AskAnimation2DUnsaved(.Close, ""))
			{
				s.Close();
				OnAnimation2DOpened();
			}
			ImGui.EndMenu();
		}
		if (ImGui.BeginMenu("Edit"))
		{
			if (ImGui.MenuItem("Undo", "Ctrl+Z", false, s.UndoCount > 0)) s.Undo();
			if (ImGui.MenuItem("Redo", "Ctrl+Y", false, s.RedoCount > 0)) s.Redo();
			ImGui.Separator();
			if (ImGui.MenuItem("Duplicate Frame", null, false, s.selected >= 0)) Animation2DLog(s.DuplicateFrame(s.selected, error), error);
			if (ImGui.MenuItem("Remove Frame", "Delete", false, s.selected >= 0)) Animation2DLog(s.RemoveFrame(s.selected, error), error);
			ImGui.EndMenu();
		}
		ImGui.EndMenuBar();
	}

	/// The path dragged from the Project panel onto the last item, relative to the project.
	bool Animation2DDrop(String outPath)
	{
		bool dropped = false;
		if (ImGui.BeginDragDropTarget())
		{
			if (let payload = ImGui.AcceptDragDropPayload("ASSET"))
			{
				let raw = StringView((char8*)payload.data, payload.dataSize);
				outPath.Clear();
				if (Path.IsPathRooted(raw)) Assets.MakeRelative(raw, outPath);
				else outPath.Append(raw);
				while (outPath.EndsWith('\0')) outPath.RemoveFromEnd(1);
				outPath.Replace('\\', '/');
				dropped = true;
			}
			ImGui.EndDragDropTarget();
		}
		return dropped;
	}

	/// Adds the file as one or more frames after the picked one.
	void AddAnimation2DFile(Animation2DEditorSession s, StringView path)
	{
		let error = scope String();
		if (path.EndsWith(".tsprites", .OrdinalIgnoreCase))
			Animation2DLog(s.AddSheet(path, "", error), error);
		else
			Animation2DLog(s.AddImage(path, s.selected < 0 ? (int32)-1 : s.selected + 1, error), error);
	}

	// ---- clip view ----

	/// Refills what is worked out from the clip and the sprite assets, only when either changed.
	void RefreshAnimation2DDerived(Animation2DEditorSession s)
	{
		if (mAnim2DDerivedRevision == s.Revision && mAnim2DDerivedAssets == SpriteAssets.Revision)
			return;
		mAnim2DDerivedRevision = s.Revision;
		mAnim2DDerivedAssets = SpriteAssets.Revision;
		ClearAndDeleteItems!(mAnim2DProblems);
		s.Diagnose(mAnim2DProblems);
		mAnim2DBounds = default;
		let look = scope Animation2DLook();
		for (let frame in s.clip.frames)
			if (look.Resolve(frame))
				mAnim2DBounds.Include(look);
	}

	void SyncAnimation2DFields(Animation2DEditorSession s)
	{
		ClearAndDeleteItems!(mAnim2DEventNames);
		mAnim2DEventValues.Clear();
		if (let frame = s.Selected)
		{
			mAnim2DDuration = frame.duration;
			mAnim2DPivotX = frame.pivot.x;
			mAnim2DPivotY = frame.pivot.y;
			if (!frame.hasPivot)
			{
				let look = scope Animation2DLook();
				if (look.Resolve(frame))
				{
					mAnim2DPivotX = look.pivot.x;
					mAnim2DPivotY = look.pivot.y;
				}
			}
			for (let event in frame.events)
			{
				mAnim2DEventNames.Add(new String(event.name));
				mAnim2DEventValues.Add(event.value);
			}
		}
	}

	void DrawAnimation2DClipView(Animation2DEditorSession s, float height)
	{
		if (!s.IsOpen)
		{
			ImGui.BeginChild("anim2dempty", .(0, height), 1);
			ImGui.TextWrapped("Open or create a .tanim2d clip to author frames, timing, pivots and events.");
			if (ImGui.Button("New Clip...")) OpenAnimation2DPath(.New);
			ImGui.SameLine();
			if (ImGui.Button("Open Clip...")) OpenAnimation2DPath(.Open);
			ImGui.EndChild();
			return;
		}
		if (s.IsPlaying) s.Advance(Time.UnscaledDeltaTime);
		RefreshAnimation2DDerived(s);
		if (!ImGui.IsAnyItemActive()) SyncAnimation2DFields(s);

		ImGui.BeginChild("anim2dframes", .(260, height), 1);
		DrawAnimation2DFrames(s);
		ImGui.EndChild();
		ImGui.SameLine();
		let panelWidth = 300.0f;
		let viewWidth = Math.Max(ImGui.GetContentRegionAvail().x - panelWidth - 8, 160);
		ImGui.BeginChild("anim2dview", .(viewWidth, height), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse);
		DrawAnimation2DStage(s);
		ImGui.EndChild();
		ImGui.SameLine();
		ImGui.BeginChild("anim2dprops", .(0, height), 1);
		DrawAnimation2DProperties(s);
		ImGui.EndChild();
		DrawAnimation2DShortcuts(s);
	}

	void DrawAnimation2DFrames(Animation2DEditorSession s)
	{
		let error = scope String();
		ImGui.SeparatorText("Add frames");
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##source", mAnim2DSource, 0, "picture or .tsprites path");
		let dropped = scope String();
		if (Animation2DDrop(dropped)) mAnim2DSource.Set(dropped);
		if (ImGui.SmallButton("Use selected asset") && !mSelectedAsset.IsEmpty)
		{
			mAnim2DSource.Clear();
			Assets.MakeRelative(mSelectedAsset, mAnim2DSource);
		}
		if (mAnim2DSource.EndsWith(".tsprites"))
			DrawAnimation2DSheetSource(s);
		else
		{
			ImGui.BeginDisabled(mAnim2DSource.IsEmpty);
			if (ImGui.Button("Add Picture", .(-1, 0))) AddAnimation2DFile(s, mAnim2DSource);
			ImGui.EndDisabled();
		}

		ImGui.SeparatorText("Frames");
		let selected = s.selected;
		ImGui.BeginDisabled(selected <= 0);
		if (ImGui.SmallButton("Up")) Animation2DLog(s.MoveFrame(selected, selected - 1, error), error);
		ImGui.EndDisabled();
		ImGui.SameLine();
		ImGui.BeginDisabled(selected < 0 || selected + 1 >= s.clip.frames.Count);
		if (ImGui.SmallButton("Down")) Animation2DLog(s.MoveFrame(selected, selected + 1, error), error);
		ImGui.EndDisabled();
		ImGui.SameLine();
		ImGui.BeginDisabled(selected < 0);
		if (ImGui.SmallButton("Duplicate")) Animation2DLog(s.DuplicateFrame(selected, error), error);
		ImGui.SameLine();
		if (ImGui.SmallButton("Remove")) Animation2DLog(s.RemoveFrame(selected, error), error);
		ImGui.EndDisabled();

		ImGui.BeginChild("anim2dlist", .(0, 0), 0);
		let shown = s.PreviewFrame;
		for (int32 i < (int32)s.clip.frames.Count)
		{
			let frame = s.clip.frames[i];
			let label = scope String();
			label.AppendF("{}{}  ", i == shown ? ">" : " ", i);
			if (frame.image.IsEmpty)
				label.Append(frame.regionName.IsEmpty ? scope $"region {frame.region}" : (StringView)frame.regionName);
			else
				Path.GetFileName(frame.image, label);
			label.AppendF("  {:0.###}s", frame.duration);
			if (!frame.events.IsEmpty) label.AppendF("  [{}]", frame.events.Count);
			ImGui.PushID(i);
			if (ImGui.Selectable(label, s.selected == i)) { s.Pause(); s.Select(i); }
			ImGui.PopID();
		}
		ImGui.Dummy(.(ImGui.GetContentRegionAvail().x, Math.Max(ImGui.GetContentRegionAvail().y, 40)));
		if (Animation2DDrop(dropped)) AddAnimation2DFile(s, dropped);
		ImGui.EndChild();
	}

	void DrawAnimation2DSheetSource(Animation2DEditorSession s)
	{
		if (mAnim2DSheetPath != mAnim2DSource || mAnim2DSheetRevision != SpriteAssets.Revision)
		{
			mAnim2DSheetPath.Set(mAnim2DSource);
			mAnim2DSheetRevision = SpriteAssets.Revision;
			DeleteAndNullify!(mAnim2DSheet);
			let sheet = new SpriteSheet();
			if (sheet.Load(Assets.ResolvePath(mAnim2DSource, .. scope .()), scope .())) mAnim2DSheet = sheet;
			else delete sheet;
		}
		if (mAnim2DSheet == null)
		{
			ImGui.TextDisabled("(no sheet at this path)");
			return;
		}
		let error = scope String();
		let at = s.selected < 0 ? (int32)-1 : s.selected + 1;
		if (ImGui.Button("Add All Regions", .(-1, 0))) Animation2DLog(s.AddSheet(mAnim2DSource, "", error), error);
		ImGui.SetNextItemWidth(-1);
		if (ImGui.BeginCombo("##region", "Add a region..."))
		{
			for (let region in mAnim2DSheet.regions)
				if (ImGui.Selectable(scope $"{region.id}  {region.name}"))
					Animation2DLog(s.AddRegion(mAnim2DSource, region.id, "", at, error), error);
			ImGui.EndCombo();
		}
		ImGui.BeginDisabled(s.selected < 0);
		ImGui.SetNextItemWidth(-1);
		if (ImGui.BeginCombo("##replace", "Replace picked frame with..."))
		{
			for (let region in mAnim2DSheet.regions)
				if (ImGui.Selectable(scope $"{region.id}  {region.name}"))
					Animation2DLog(s.SetRegion(s.selected, mAnim2DSource, region.id, "", error), error);
			ImGui.EndCombo();
		}
		ImGui.EndDisabled();
		if (!mAnim2DSheet.clips.IsEmpty)
		{
			ImGui.SetNextItemWidth(-1);
			if (ImGui.BeginCombo("##sheetclip", "Add a sheet animation..."))
			{
				for (let animation in mAnim2DSheet.clips)
					if (ImGui.Selectable(animation.name))
						Animation2DLog(s.AddSheet(mAnim2DSource, animation.name, error), error);
				ImGui.EndCombo();
			}
		}
	}

	/// Draws a frame so that every frame of `bounds` shares one scale and pivot point. Returns the picture's screen
	/// rectangle and texels per pixel for picking.
	bool DrawAnimation2DPicture(Animation2DFrame frame, Animation2DBounds bounds, ImGui.Vec2 origin, ImGui.Vec2 size,
		out ImGui.Vec2 min, out float scale)
	{
		min = default;
		scale = 1;
		ImGui.DrawRectFilled(origin, .(origin.x + size.x, origin.y + size.y), .(0.11f, 0.11f, 0.12f, 1));
		let look = scope Animation2DLook();
		if (frame == null || !look.Resolve(frame))
		{
			ImGui.DrawTextWrapped(.(origin.x + 12, origin.y + 12), .(0.8f, 0.7f, 0.5f, 1),
				frame == null ? "No frame to show." : look.message.CStr(), size.x - 24);
			return false;
		}
		var all = bounds;
		all.Include(look);
		let width = Math.Max(all.left + all.right, 1), height = Math.Max(all.bottom + all.top, 1);
		scale = Math.Min(size.x / width, size.y / height) * 0.85f * mAnim2DZoom;
		let anchor = ImGui.Vec2(origin.x + size.x * 0.5f + (all.left - all.right) * 0.5f * scale,
			origin.y + size.y * 0.5f + (all.top - all.bottom) * 0.5f * scale);
		let r = look.rect;
		min = .(anchor.x - look.pivot.x * r.width * scale, anchor.y - (1 - look.pivot.y) * r.height * scale);
		let max = ImGui.Vec2(min.x + r.width * scale, min.y + r.height * scale);
		ImGui.DrawImage(mImageChecker.idx, min, max, .(0, 0), .((max.x - min.x) / 16, (max.y - min.y) / 16), true);
		let texture = Assets.GetTexture(look.picture);
		if (texture.Valid)
		{
			// half a texel in, so filtering takes nothing from neighbouring regions
			float w = look.imageWidth, h = look.imageHeight;
			let uv0 = ImGui.Vec2((r.x + 0.5f) / w, (h - r.y - r.height + 0.5f) / h);
			let uv1 = ImGui.Vec2((r.x + r.width - 0.5f) / w, (h - r.y - 0.5f) / h);
			ImGui.DrawImage(texture.idx, min, max, uv0, uv1, false);
		}
		ImGui.DrawRect(min, max, .(1, 1, 1, 0.35f));
		ImGui.DrawLine(.(anchor.x - 9, anchor.y), .(anchor.x + 9, anchor.y), .(1, 0.25f, 0.75f, 1), 2);
		ImGui.DrawLine(.(anchor.x, anchor.y - 9), .(anchor.x, anchor.y + 9), .(1, 0.25f, 0.75f, 1), 2);
		return true;
	}

	void DrawAnimation2DStage(Animation2DEditorSession s)
	{
		let error = scope String();
		let origin = ImGui.GetCursorScreenPos();
		var size = ImGui.GetContentRegionAvail();
		size.x = Math.Max(size.x, 32);
		size.y = Math.Max(size.y - ImGui.GetFrameHeight() * 2 - 52, 32);
		ImGui.InvisibleButton("stage", size);
		let hovered = ImGui.IsItemHovered();
		let clicked = ImGui.IsItemClicked();
		if (hovered && Input.MouseWheel != 0)
			mAnim2DZoom = Math.Clamp(mAnim2DZoom * (Input.MouseWheel > 0 ? 1.25f : 0.8f), 0.1f, 16);
		let index = s.PreviewFrame;
		let frame = index >= 0 ? s.clip.frames[index] : null;
		ImGui.PushClipRect(origin, .(origin.x + size.x, origin.y + size.y));
		let drawn = DrawAnimation2DPicture(frame, mAnim2DBounds, origin, size, let min, let scale);
		ImGui.PopClipRect();
		if (drawn && mAnim2DPickPivot && clicked && !s.IsPlaying)
		{
			let look = scope Animation2DLook();
			look.Resolve(frame);
			let mouse = ImGui.GetMousePos();
			Animation2DLog(s.SetPivotAt(index, (mouse.x - min.x) / scale, look.rect.height - (mouse.y - min.y) / scale, error), error);
		}

		// transport
		if (ImGui.Button("|<")) s.Rewind();
		ImGui.SameLine();
		if (ImGui.Button("<")) s.StepFrames(-1);
		ImGui.SameLine();
		ImGui.BeginDisabled(s.clip.frames.IsEmpty);
		if (ImGui.Button(s.IsPlaying ? "Pause" : "Play", .(60, 0)))
		{
			if (s.IsPlaying) s.Pause();
			else s.Play();
		}
		ImGui.EndDisabled();
		ImGui.SameLine();
		if (ImGui.Button(">")) s.StepFrames(1);
		ImGui.SameLine();
		ImGui.SetNextItemWidth(110);
		ImGui.SliderFloat("Speed", ref s.previewSpeed, 0, 4, "%.2fx");
		ImGui.SameLine();
		ImGui.TextDisabled(scope $"{s.PreviewTime:0.000} / {s.PreviewLength:0.000}s");

		DrawAnimation2DTimeline(s);
	}

	/// One pass: a block per step sized by its duration, a mark per event, and the playhead. Dragging scrubs.
	void DrawAnimation2DTimeline(Animation2DEditorSession s)
	{
		let origin = ImGui.GetCursorScreenPos();
		let size = ImGui.Vec2(Math.Max(ImGui.GetContentRegionAvail().x, 32), 40);
		ImGui.InvisibleButton("timeline", size);
		let length = s.PreviewLength;
		ImGui.DrawRectFilled(origin, .(origin.x + size.x, origin.y + size.y), .(0.11f, 0.11f, 0.12f, 1));
		if (length <= 0)
			return;
		if (ImGui.IsItemActive())
		{
			s.Pause();
			// the very end of a repeating pass is its start
			s.Scrub(Math.Clamp((ImGui.GetMousePos().x - origin.x) / size.x, 0, 0.99999f) * length);
		}
		double time = 0;
		for (int32 step < s.clip.Steps(s.clip.loop))
		{
			let index = s.clip.FrameAt(step);
			let frame = s.clip.frames[index];
			let x0 = origin.x + (float)(time / length) * size.x;
			time += frame.duration;
			let x1 = origin.x + (float)(time / length) * size.x;
			ImGui.DrawRectFilled(.(x0 + 1, origin.y + 2), .(Math.Max(x1 - 1, x0 + 1), origin.y + size.y - 2),
				index == s.selected ? Color(0.32f, 0.45f, 0.68f, 1) : Color(0.24f, 0.25f, 0.28f, 1));
			let label = scope $"{index}";
			if (x1 - x0 > ImGui.CalcStringSize(label).x + 6)
				ImGui.DrawText(.(x0 + 4, origin.y + 20), .(1, 1, 1, 0.85f), label);
			if (!frame.events.IsEmpty)
				ImGui.DrawCircle(.(x0 + 6, origin.y + 10), 4, .(1, 0.75f, 0.2f, 1), 2);
		}
		let head = origin.x + (float)(s.PreviewTime / length) * size.x;
		ImGui.DrawLine(.(head, origin.y), .(head, origin.y + size.y), .(1, 0.95f, 0.2f, 1), 2);
	}

	void DrawAnimation2DProperties(Animation2DEditorSession s)
	{
		let error = scope String();
		ImGui.SeparatorText("Clip");
		if (ImGui.RadioButton("Once", s.clip.loop == .Once)) Animation2DLog(s.SetLoop(.Once, error), error);
		ImGui.SameLine();
		if (ImGui.RadioButton("Loop", s.clip.loop == .Loop)) Animation2DLog(s.SetLoop(.Loop, error), error);
		ImGui.SameLine();
		if (ImGui.RadioButton("Ping-pong", s.clip.loop == .PingPong)) Animation2DLog(s.SetLoop(.PingPong, error), error);
		ImGui.SetNextItemWidth(80);
		ImGui.DragFloat("##fps", ref mAnim2DFps, 0.1f, 0.1f, 240, "%.1f fps");
		ImGui.SameLine();
		ImGui.BeginDisabled(s.clip.frames.IsEmpty);
		if (ImGui.Button("Time All Frames")) Animation2DLog(s.SetFrameRate(mAnim2DFps, error), error);
		ImGui.EndDisabled();
		ImGui.SetNextItemWidth(80);
		ImGui.DragFloat("New frame seconds", ref s.frameSeconds, 0.005f, Animation2DClip.MinDuration, 60, "%.3f");
		s.frameSeconds = Math.Clamp(s.frameSeconds, Animation2DClip.MinDuration, Animation2DClip.MaxDuration);

		let index = s.selected;
		let frame = s.Selected;
		if (frame != null)
		{
			ImGui.SeparatorText(scope $"Frame {index}");
			if (frame.image.IsEmpty)
				ImGui.TextWrapped(scope $"{frame.sheet} : {frame.region} {frame.regionName}");
			else
				ImGui.TextWrapped(scope String(frame.image));
			if (!mAnim2DSource.IsEmpty && Animation2DEditorSession.IsPictureName(mAnim2DSource) && ImGui.SmallButton("Replace with source picture"))
			{
				Animation2DLog(s.SetImage(index, mAnim2DSource, error), error);
				return;
			}
			ImGui.SetNextItemWidth(100);
			ImGui.DragFloat("Seconds", ref mAnim2DDuration, 0.005f, Animation2DClip.MinDuration, 60, "%.3f");
			if (ImGui.IsItemDeactivatedAfterEdit()) { Animation2DLog(s.SetDuration(index, mAnim2DDuration, error), error); return; }
			ImGui.SameLine();
			if (ImGui.SmallButton("All##duration")) { Animation2DLog(s.SetDuration(-1, frame.duration, error), error); return; }

			ImGui.SetNextItemWidth(100);
			ImGui.DragFloat("Pivot X", ref mAnim2DPivotX, 0.005f, 0, 0, "%.3f");
			bool pivotChanged = ImGui.IsItemDeactivatedAfterEdit();
			ImGui.SetNextItemWidth(100);
			ImGui.DragFloat("Pivot Y", ref mAnim2DPivotY, 0.005f, 0, 0, "%.3f");
			pivotChanged |= ImGui.IsItemDeactivatedAfterEdit();
			if (pivotChanged) { Animation2DLog(s.SetPivot(index, .(mAnim2DPivotX, mAnim2DPivotY), error), error); return; }
			ImGui.TextDisabled(frame.hasPivot ? "This frame has its own pivot." : "Pivot from the region or renderer.");
			ImGui.Checkbox("Click the picture to set", ref mAnim2DPickPivot);
			if (ImGui.SmallButton("Use for all frames"))
			{
				Animation2DLog(s.SetPivot(-1, .(mAnim2DPivotX, mAnim2DPivotY), error), error);
				return;
			}
			ImGui.SameLine();
			if (ImGui.SmallButton("Clear")) { Animation2DLog(s.ClearPivot(index, error), error); return; }

			ImGui.SeparatorText("Events");
			for (int32 i < (int32)Math.Min(mAnim2DEventNames.Count, frame.events.Count))
			{
				ImGui.PushID(i);
				defer ImGui.PopID();
				ImGui.SetNextItemWidth(140);
				ImGui.InputText("##name", mAnim2DEventNames[i]);
				bool changed = ImGui.IsItemDeactivatedAfterEdit();
				ImGui.SameLine();
				ImGui.SetNextItemWidth(70);
				ImGui.DragFloat("##value", ref mAnim2DEventValues[i], 0.05f);
				changed |= ImGui.IsItemDeactivatedAfterEdit();
				if (changed)
				{
					Animation2DLog(s.SetEvent(index, i, scope String(mAnim2DEventNames[i]), mAnim2DEventValues[i], error), error);
					return;
				}
				ImGui.SameLine();
				if (ImGui.SmallButton("x")) { Animation2DLog(s.RemoveEvent(index, i, error), error); return; }
			}
			ImGui.SetNextItemWidth(140);
			ImGui.InputText("##newevent", mAnim2DEventName, 0, "new event name");
			ImGui.SameLine();
			ImGui.SetNextItemWidth(70);
			ImGui.DragFloat("##newvalue", ref mAnim2DEventValue, 0.05f);
			ImGui.SameLine();
			ImGui.BeginDisabled(mAnim2DEventName.IsEmpty);
			if (ImGui.SmallButton("Add"))
			{
				if (s.AddEvent(index, mAnim2DEventName, mAnim2DEventValue, error)) mAnim2DEventName.Clear();
				else Log.Error(error);
				ImGui.EndDisabled();
				return;
			}
			ImGui.EndDisabled();
		}

		if (!mAnim2DProblems.IsEmpty)
		{
			ImGui.SeparatorText("Problems");
			for (let problem in mAnim2DProblems)
				ImGui.TextWrapped(problem);
		}
		if (!s.fired.IsEmpty)
		{
			ImGui.SeparatorText("Events played");
			if (ImGui.SmallButton("Clear log")) ClearAndDeleteItems!(s.fired);
			for (int i = s.fired.Count - 1; i >= Math.Max(s.fired.Count - 12, 0); i--)
				ImGui.TextDisabled(scope $"frame {s.fired[i]}");
		}
	}

	void DrawAnimation2DShortcuts(Animation2DEditorSession s)
	{
		if (!mAnim2DFocused || ImGui.IsAnyItemActive()) return;
		let error = scope String();
		if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
		{
			if (ImGui.IsKeyPressed(ImGui.Key.S) && s.IsOpen) Animation2DLog(s.Save(error), error);
			return;
		}
		if (ImGui.IsKeyPressed(ImGui.Key.Space) && !s.clip.frames.IsEmpty)
		{
			if (s.IsPlaying) s.Pause();
			else s.Play();
		}
		if (ImGui.IsKeyPressed(ImGui.Key.Delete) && s.selected >= 0) Animation2DLog(s.RemoveFrame(s.selected, error), error);
	}

	// ---- controller preview ----

	void StartAnimation2DPreview()
	{
		let preview = Animation2DPreviewer;
		let error = scope String();
		let ok = preview.Start(mAnim2DClips, mAnim2DController, mAnim2DDefaultClip, error);
		mAnim2DPreviewProblem.Set(error);
		if (!ok) Log.Error(error);
		mAnim2DPreviewBounds = default;
		let look = scope Animation2DLook();
		for (var entry in mAnim2DClips.Split(';'))
		{
			entry.Trim();
			if (let clip = Animation2DClip.Get(entry))
				for (let frame in clip.frames)
					if (look.Resolve(frame))
						mAnim2DPreviewBounds.Include(look);
		}
	}

	void AddAnimation2DPreviewClip(StringView reference)
	{
		for (var entry in mAnim2DClips.Split(';'))
		{
			entry.Trim();
			if (entry == reference)
				return;
		}
		if (!mAnim2DClips.IsEmpty) mAnim2DClips.Append(';');
		mAnim2DClips.Append(reference);
	}

	void DrawAnimation2DControllerView(float height)
	{
		let preview = Animation2DPreviewer;
		if (preview.IsRunning)
		{
			preview.SetSpeed(mAnim2DPreviewSpeed);
			if (mAnim2DPreviewPlaying) preview.Update(Time.UnscaledDeltaTime);
		}
		ImGui.BeginChild("anim2dsetup", .(330, height), 1);
		DrawAnimation2DPreviewSetup(preview);
		ImGui.EndChild();
		ImGui.SameLine();
		let panelWidth = 360.0f;
		let viewWidth = Math.Max(ImGui.GetContentRegionAvail().x - panelWidth - 8, 160);
		ImGui.BeginChild("anim2dpreviewview", .(viewWidth, height), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse);
		let origin = ImGui.GetCursorScreenPos();
		var size = ImGui.GetContentRegionAvail();
		size.x = Math.Max(size.x, 32);
		size.y = Math.Max(size.y - ImGui.GetFrameHeight() - 12, 32);
		ImGui.InvisibleButton("previewstage", size);
		if (ImGui.IsItemHovered() && Input.MouseWheel != 0)
			mAnim2DZoom = Math.Clamp(mAnim2DZoom * (Input.MouseWheel > 0 ? 1.25f : 0.8f), 0.1f, 16);
		ImGui.PushClipRect(origin, .(origin.x + size.x, origin.y + size.y));
		if (preview.IsSkeletal)
			DrawSkeleton2DPreview(preview, origin, size, mAnim2DZoom);
		else
			DrawAnimation2DPicture(preview.Frame, mAnim2DPreviewBounds, origin, size, ?, ?);
		ImGui.PopClipRect();
		ImGui.BeginDisabled(!preview.IsRunning);
		if (ImGui.Button(mAnim2DPreviewPlaying ? "Pause" : "Play", .(60, 0))) mAnim2DPreviewPlaying = !mAnim2DPreviewPlaying;
		ImGui.SameLine();
		if (ImGui.Button("Step 1/60s"))
		{
			mAnim2DPreviewPlaying = false;
			preview.Update(1.0f / 60);
		}
		ImGui.SameLine();
		ImGui.SetNextItemWidth(110);
		ImGui.SliderFloat("Speed##preview", ref mAnim2DPreviewSpeed, 0, 4, "%.2fx");
		ImGui.EndDisabled();
		ImGui.EndChild();
		ImGui.SameLine();
		ImGui.BeginChild("anim2dstate", .(0, height), 1);
		DrawAnimation2DPreviewState(preview);
		ImGui.EndChild();
	}

	void DrawAnimation2DPreviewSetup(Animator2DPreview preview)
	{
		let dropped = scope String();
		ImGui.SeparatorText("Animator2D settings");
		ImGui.TextDisabled("Controller (.tcontroller, optional)");
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##controller", mAnim2DController);
		if (Animation2DDrop(dropped) && dropped.EndsWith(".tcontroller")) mAnim2DController.Set(dropped);
		ImGui.TextDisabled("Clips, separated by ';'");
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##clips", mAnim2DClips, 0, "a.tanim2d;hero.tsprites#run");
		if (Animation2DDrop(dropped) && (dropped.EndsWith(".tanim2d") || dropped.EndsWith(".tmotion2d")))
			AddAnimation2DPreviewClip(dropped);
		ImGui.TextDisabled("Default clip (without a controller)");
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##default", mAnim2DDefaultClip);
		ImGui.TextDisabled("Rig and skin (for .tmotion2d clips)");
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##rig", mAnim2DRig, 0, "hero.trig2d");
		if (Animation2DDrop(dropped) && dropped.EndsWith(".trig2d")) mAnim2DRig.Set(dropped);
		ImGui.SetNextItemWidth(-1);
		ImGui.InputText("##rigskin", mAnim2DRigSkin, 0, "default skin");
		let s = Animation2DSession;
		ImGui.BeginDisabled(!s.IsOpen);
		if (ImGui.SmallButton("Add open clip")) AddAnimation2DPreviewClip(s.path);
		ImGui.EndDisabled();
		if (ImGui.SmallButton("From selected object"))
		{
			let skeleton = Selected != null ? Selected.GetComponent<Skeleton2D>() : default(Skeleton2D);
			if (skeleton.IsValid)
			{
				let data = Selected.GetComponent<Skeleton2D>();
				mAnim2DRig.Set(data.rig.View);
				mAnim2DRigSkin.Set(data.skin.View);
			}
			let animator = Selected != null ? Selected.GetComponent<Animator2D>() : default(Animator2D);
			if (animator.IsValid)
			{
				mAnim2DClips.Set(animator.clips.View);
				mAnim2DController.Set(animator.controller.View);
				mAnim2DDefaultClip.Set(animator.defaultClip.View);
				StartAnimation2DPreview();
			}
			else mAnim2DPreviewProblem.Set("Select an object with an Animator2D.");
		}
		ImGui.TextDisabled("Previewing uses saved clip files.");
		if (ImGui.Button(preview.IsRunning ? "Restart" : "Start", .(-1, 0))) StartAnimation2DPreview();
		ImGui.BeginDisabled(!preview.IsRunning);
		if (ImGui.Button("Stop", .(-1, 0))) preview.Stop();
		ImGui.EndDisabled();
	}

	void DrawAnimation2DPreviewState(Animator2DPreview preview)
	{
		if (!preview.IsRunning)
		{
			ImGui.TextWrapped("Start a preview to try states, parameters, blend trees, transitions and events.");
			return;
		}
		let controller = preview.Controller;
		ImGui.SeparatorText("Now");
		if (controller != null)
			ImGui.TextWrapped(scope $"State: {preview.CurrentState}{(preview.IsInTransition ? " (in transition)" : "")}");
		// A skeletal motion has no frames.
		let frame = scope String();
		if (!preview.IsSkeletal) frame.AppendF($"  frame {preview.CurrentFrame}");
		ImGui.TextWrapped(scope $"Clip: {preview.CurrentClip}{frame}{(preview.IsFinished ? " (finished)" : "")}");
		ImGui.TextDisabled(scope $"{preview.StateTime:0.000}s  normalized {preview.NormalizedTime:0.000}");
		var time = preview.NormalizedTime - Math.Floor(preview.NormalizedTime);
		ImGui.SetNextItemWidth(-60);
		if (ImGui.SliderFloat("Seek", ref time, 0, 0.999f))
		{
			mAnim2DPreviewPlaying = false;
			preview.Seek(time);
		}

		if (controller != null)
		{
			if (!controller.parameters.IsEmpty) ImGui.SeparatorText("Parameters");
			for (int32 i < (int32)controller.parameters.Count)
			{
				let parameter = controller.parameters[i];
				var value = preview.GetFloat(parameter.name);
				ImGui.PushID(i);
				defer ImGui.PopID();
				ImGui.SetNextItemWidth(140);
				switch (parameter.type)
				{
				case .Float:
					if (ImGui.DragFloat(parameter.name, ref value, 0.05f)) preview.SetFloat(parameter.name, value);
				case .Int:
					if (ImGui.DragFloat(parameter.name, ref value, 0.1f, 0, 0, "%.0f")) preview.SetFloat(parameter.name, (float)Math.Round(value));
				case .Bool:
					var on = value != 0;
					if (ImGui.Checkbox(parameter.name, ref on)) preview.SetFloat(parameter.name, on ? 1 : 0);
				case .Trigger:
					if (ImGui.Button(scope $"{(value != 0 ? "Set: " : "")}{parameter.name}")) preview.SetFloat(parameter.name, 1);
				}
			}

			let weights = scope List<float>();
			preview.BlendWeights(weights);
			if (!weights.IsEmpty)
			{
				ImGui.SeparatorText("Blend weights");
				let blend = controller.states[preview.CurrentStateIndex].blend;
				for (int i < Math.Min(weights.Count, blend.motions.Count))
					ImGui.ProgressBar(weights[i], .(-1, 0), scope $"{blend.motions[i].clip}  {weights[i]:0.00}");
				ImGui.TextDisabled("The sprite shows the heaviest motion.");
			}

			ImGui.SeparatorText("States");
			ImGui.SetNextItemWidth(100);
			ImGui.DragFloat("Fade seconds", ref mAnim2DFade, 0.01f, 0, 10, "%.2f");
			for (int32 i < (int32)controller.states.Count)
			{
				let state = controller.states[i];
				if (state.layer != 0) continue;
				ImGui.PushID(1000 + i);
				defer ImGui.PopID();
				if (ImGui.SmallButton("Go")) preview.Play(state.name, mAnim2DFade);
				ImGui.SameLine();
				ImGui.Text(scope $"{(i == preview.CurrentStateIndex ? "> " : "")}{state.name}");
			}
			let transitions = scope List<String>();
			defer { ClearAndDeleteItems!(transitions); }
			preview.DescribeTransitions(transitions);
			if (!transitions.IsEmpty)
			{
				ImGui.SeparatorText("Transitions from here");
				for (let line in transitions) ImGui.TextWrapped(line);
			}
		}
		else
		{
			ImGui.SeparatorText("Clips");
			int32 i = 0;
			for (var entry in mAnim2DClips.Split(';'))
			{
				entry.Trim();
				if (entry.IsEmpty) continue;
				ImGui.PushID(i++);
				defer ImGui.PopID();
				if (ImGui.SmallButton("Play")) preview.Play(entry);
				ImGui.SameLine();
				ImGui.Text(scope String(entry));
			}
		}

		ImGui.SeparatorText("Events");
		for (int i = preview.events.Count - 1; i >= Math.Max(preview.events.Count - 16, 0); i--)
			ImGui.TextDisabled(preview.events[i]);
	}

	void DrawAnimation2DDialogs(Animation2DEditorSession s)
	{
		if (mAnim2DOpenPath) { ImGui.OpenPopup("2D Animation File"); mAnim2DOpenPath = false; }
		if (mAnim2DOpenUnsaved) { ImGui.OpenPopup("Unsaved 2D Animation"); mAnim2DOpenUnsaved = false; }
		let error = scope String();

		if (ImGui.BeginPopupModal("2D Animation File", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.Text(mAnim2DPathAction == .New ? "New clip, in the project (.tanim2d):" : "Clip to open (.tanim2d):");
			ImGui.SetNextItemWidth(520);
			let enter = ImGui.InputText("##path", mAnim2DPathText, ImGui.InputFlags.EnterReturnsTrue);
			if (ImGui.Button("OK") || enter)
			{
				let path = scope String(mAnim2DPathText);
				let action = mAnim2DPathAction;
				mAnim2DPathAction = .None;
				ImGui.CloseCurrentPopup();
				if (action == .New) NewAnimation2DClip(path);
				else OpenAnimation2DClip(path);
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel")) { mAnim2DPathAction = .None; ImGui.CloseCurrentPopup(); }
			ImGui.EndPopup();
		}

		if (ImGui.BeginPopupModal("Unsaved 2D Animation", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.Text("Save these changes?");
			ImGui.BulletText(scope String(s.path));
			if (s.clip.frames.IsEmpty) ImGui.TextDisabled("A clip without frames cannot be saved.");
			if (ImGui.Button("Save"))
			{
				if (s.Save(error)) RunAnimation2DUnsavedAction();
				else Log.Error(error);
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Discard"))
			{
				RunAnimation2DUnsavedAction();
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel"))
			{
				mAnim2DUnsavedAction = .None;
				ImGui.CloseCurrentPopup();
			}
			ImGui.EndPopup();
		}
	}
}
