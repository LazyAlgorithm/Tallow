using System;
using System.IO;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The 2D Animation tab (D10). Clip view: the project's pictures on the left, the animated picture in the middle, timing,
/// pivot and events on the right and the timeline below (Animation2DTimeline.bf); every change goes through `Animation2DEditorSession`,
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
	/// The stage: zoom over the fitted size, and pixels moved from the middle.
	float mAnim2DZoom = 1;
	ImGui.Vec2 mAnim2DPan, mAnim2DPanFrom;
	bool mAnim2DPanning, mAnim2DPivotDrag;
	bool mAnim2DOnion;
	int32 mAnim2DOnionCount = 1;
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
		FitAnimation2D();
		mAnim2DPixels = mAnim2DScroll = 0;
		mAnim2DStripDrag = .None;
		mAnim2DPivotDrag = false;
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
		let visible = ImGui.Begin(title, &open, ImGui.WindowFlags.MenuBar | ImGui.WindowFlags.NoNavInputs);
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
		StartAsset2DChooser(mAnim2DPathText, ".tanim2d", action == .New);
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
			DrawAnimation2DFrameCommands(s);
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

	/// Adds the file as one or more frames at `at` (-1: the end).
	void AddAnimation2DFile(Animation2DEditorSession s, StringView path, int32 at)
	{
		let error = scope String();
		if (path.EndsWith(".tsprites", .OrdinalIgnoreCase))
			Animation2DLog(s.AddSheet(path, "", error, at), error);
		else
			Animation2DLog(s.AddImage(path, at, error), error);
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

		let strip = Math.Clamp(height * 0.3f, 150, 230);
		let upper = Math.Max(height - strip - 4, 120);
		ImGui.BeginChild("anim2dlibrary", .(260, upper), 1);
		DrawAnimation2DLibrary(s);
		ImGui.EndChild();
		ImGui.SameLine();
		let panelWidth = 300.0f;
		let viewWidth = Math.Max(ImGui.GetContentRegionAvail().x - panelWidth - 8, 160);
		ImGui.BeginChild("anim2dview", .(viewWidth, upper), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse | ImGui.WindowFlags.NoNavInputs);
		DrawAnimation2DStage(s);
		ImGui.EndChild();
		ImGui.SameLine();
		ImGui.BeginChild("anim2dprops", .(0, upper), 1);
		DrawAnimation2DProperties(s);
		ImGui.EndChild();
		ImGui.BeginChild("anim2dstripview", .(0, strip), 1, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse | ImGui.WindowFlags.NoNavInputs);
		DrawAnimation2DTimeline(s);
		ImGui.EndChild();
		DrawAnimation2DShortcuts(s);
	}

	/// Draws a frame so that every frame of `bounds` shares one scale and pivot point, between the frames `ghosts` names
	/// (before it blue, after it orange). Gives the picture's screen corner and the pixels a texel for picking.
	bool DrawAnimation2DPicture(Animation2DFrame frame, Animation2DBounds bounds, ImGui.Vec2 origin, ImGui.Vec2 size,
		out ImGui.Vec2 min, out float scale, Span<(Animation2DFrame frame, Color tint)> ghosts = default, bool cross = true)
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
		let anchor = ImGui.Vec2(origin.x + size.x * 0.5f + mAnim2DPan.x + (all.left - all.right) * 0.5f * scale,
			origin.y + size.y * 0.5f + mAnim2DPan.y + (all.top - all.bottom) * 0.5f * scale);
		let pixels = scale;
		(ImGui.Vec2 min, ImGui.Vec2 max) Place(Animation2DLook of)
		{
			let low = ImGui.Vec2(anchor.x - of.pivot.x * of.rect.width * pixels, anchor.y - (1 - of.pivot.y) * of.rect.height * pixels);
			return (low, .(low.x + of.rect.width * pixels, low.y + of.rect.height * pixels));
		}
		let at = Place(look);
		min = at.min;
		ImGui.DrawImage(mImageChecker.idx, at.min, at.max, .(0, 0), .((at.max.x - at.min.x) / 16, (at.max.y - at.min.y) / 16), true);
		void Draw(Animation2DLook of, ImGui.Vec2 low, ImGui.Vec2 high, Color tint)
		{
			let texture = Assets.GetTexture(of.picture);
			if (!texture.Valid) return;
			Animation2DUv(of, let uv0, let uv1);
			ImGui.DrawImage(texture.idx, low, high, uv0, uv1, tint);
		}
		let other = scope Animation2DLook();
		for (let ghost in ghosts)
			if (other.Resolve(ghost.frame))
			{
				let place = Place(other);
				Draw(other, place.min, place.max, ghost.tint);
			}
		// Seen through, so the ghosts behind it show.
		Draw(look, at.min, at.max, ghosts.IsEmpty ? Color.White : Color(1, 1, 1, 0.75f));
		ImGui.DrawRect(at.min, at.max, .(1, 1, 1, 0.35f));
		if (cross) DrawAnimation2DCross(anchor);
		return true;
	}

	static void DrawAnimation2DCross(ImGui.Vec2 at)
	{
		ImGui.DrawLine(.(at.x - 9, at.y), .(at.x + 9, at.y), .(1, 0.25f, 0.75f, 1), 2);
		ImGui.DrawLine(.(at.x, at.y - 9), .(at.x, at.y + 9), .(1, 0.25f, 0.75f, 1), 2);
		ImGui.DrawCircle(at, 5, .(1, 0.25f, 0.75f, 1), 1.5f);
	}

	void FitAnimation2D()
	{
		mAnim2DZoom = 1;
		mAnim2DPan = .(0, 0);
	}

	/// The wheel zooms about the pointer; the middle or right button drags the view.
	void UpdateAnimation2DView(ImGui.Vec2 origin, ImGui.Vec2 size, bool hovered)
	{
		let mouse = ImGui.GetMousePos();
		if (hovered && Input.MouseWheel != 0)
		{
			let zoom = Math.Clamp(mAnim2DZoom * (Input.MouseWheel > 0 ? 1.25f : 0.8f), 0.1f, 64);
			let by = 1 - zoom / mAnim2DZoom;
			mAnim2DPan.x += (mouse.x - origin.x - size.x * 0.5f - mAnim2DPan.x) * by;
			mAnim2DPan.y += (mouse.y - origin.y - size.y * 0.5f - mAnim2DPan.y) * by;
			mAnim2DZoom = zoom;
		}
		if (hovered && (ImGui.IsMouseClicked(1) || ImGui.IsMouseClicked(2)))
		{
			mAnim2DPanning = true;
			mAnim2DPanFrom = mouse;
		}
		if (!mAnim2DPanning) return;
		mAnim2DPan.x += mouse.x - mAnim2DPanFrom.x;
		mAnim2DPan.y += mouse.y - mAnim2DPanFrom.y;
		mAnim2DPanFrom = mouse;
		mAnim2DPanning = ImGui.IsMouseDown(1) || ImGui.IsMouseDown(2);
	}

	void DrawAnimation2DStage(Animation2DEditorSession s)
	{
		let error = scope String();
		let origin = ImGui.GetCursorScreenPos();
		var size = ImGui.GetContentRegionAvail();
		size.x = Math.Max(size.x, 32);
		size.y = Math.Max(size.y, 32);
		ImGui.InvisibleButton("stage", size);
		let hovered = ImGui.IsItemHovered();
		let dropped = scope String();
		if (Animation2DDrop(dropped))
		{
			AddAnimation2DFile(s, dropped, Animation2DInsertAt(s));
			return;
		}
		UpdateAnimation2DView(origin, size, hovered);
		let index = s.PreviewFrame;
		let frame = index >= 0 ? s.clip.frames[index] : null;
		let ghosts = scope List<(Animation2DFrame frame, Color tint)>();
		if (mAnim2DOnion && frame != null && !s.IsPlaying)
		{
			let count = (int32)s.clip.frames.Count;
			// The farthest first, so nearer ones draw over them.
			for (int32 away = Math.Min(mAnim2DOnionCount, count - 1); away > 0; away--)
				for (let side in int32[2](-1, 1))
				{
					var at = index + side * away;
					if (s.clip.loop == .Loop) at = (at + count) % count;
					if (at < 0 || at >= count) continue;
					let alpha = 0.55f / away;
					let tint = (side < 0) ? Color(0.45f, 0.65f, 1, alpha) : Color(1, 0.6f, 0.3f, alpha);
					ghosts.Add((s.clip.frames[at], tint));
				}
		}
		ImGui.PushClipRect(origin, .(origin.x + size.x, origin.y + size.y));
		defer ImGui.PopClipRect();
		if (!DrawAnimation2DPicture(frame, mAnim2DBounds, origin, size, let min, let scale, ghosts, !mAnim2DPivotDrag))
		{
			mAnim2DPivotDrag = false;
			return;
		}
		ImGui.DrawText(.(origin.x + 8, origin.y + size.y - 20), .(1, 1, 1, 0.5f), scope $"{scale * 100:0}%");

		// The pivot cross is dragged in half texels; the picture holds still until it is let go.
		let look = scope Animation2DLook();
		look.Resolve(frame);
		let mouse = ImGui.GetMousePos();
		let pivot = ImGui.Vec2(min.x + look.pivot.x * look.rect.width * scale, min.y + (1 - look.pivot.y) * look.rect.height * scale);
		let near = hovered && !s.IsPlaying && Math.Abs(mouse.x - pivot.x) < 10 && Math.Abs(mouse.y - pivot.y) < 10;
		if (near && !mAnim2DPivotDrag) ImGui.SetTooltip("Drag to move the pivot");
		if (near && ImGui.IsMouseClicked(0)) mAnim2DPivotDrag = true;
		if (!mAnim2DPivotDrag) return;
		let x = (float)Math.Round((mouse.x - min.x) / scale * 2) * 0.5f;
		let y = look.rect.height - (float)Math.Round((mouse.y - min.y) / scale * 2) * 0.5f;
		DrawAnimation2DCross(.(min.x + x * scale, min.y + (look.rect.height - y) * scale));
		ImGui.SetTooltip(scope $"{x / look.rect.width:0.###}, {y / look.rect.height:0.###}");
		if (ImGui.IsMouseDown(0)) return;
		mAnim2DPivotDrag = false;
		if (x != look.pivot.x * look.rect.width || y != look.pivot.y * look.rect.height)
			Animation2DLog(s.SetPivotAt(index, x, y, error), error);
	}

	void DrawAnimation2DProperties(Animation2DEditorSession s)
	{
		let error = scope String();
		ImGui.SeparatorText("Timing");
		ImGui.SetNextItemWidth(80);
		ImGui.DragFloat("##fps", ref mAnim2DFps, 0.1f, 0.1f, 240, "%.1f fps");
		ImGui.SameLine();
		ImGui.BeginDisabled(s.clip.frames.IsEmpty);
		if (ImGui.Button("Set Every Frame")) Animation2DLog(s.SetFrameRate(mAnim2DFps, error), error);
		ImGui.EndDisabled();
		ImGui.SetNextItemWidth(80);
		float added = s.frameSeconds * 1000;
		if (ImGui.DragFloat("New frames", ref added, 1, 1, 60000, "%.0f ms"))
			s.frameSeconds = Math.Clamp(added / 1000, Animation2DClip.MinDuration, Animation2DClip.MaxDuration);

		let index = s.selected;
		let frame = s.Selected;
		if (frame != null)
		{
			let several = s.picked.Count > 1;
			ImGui.SeparatorText(several ? scope $"{s.picked.Count} frames" : scope $"Frame {index + 1}");
			if (frame.image.IsEmpty)
				ImGui.TextWrapped(scope $"{frame.sheet} : {frame.region} {frame.regionName}");
			else
				ImGui.TextWrapped(scope String(frame.image));
			ImGui.SetNextItemWidth(100);
			float shown = mAnim2DDuration * 1000;
			if (ImGui.DragFloat("Duration", ref shown, 1, 1, 60000, "%.0f ms")) mAnim2DDuration = shown / 1000;
			if (ImGui.IsItemDeactivatedAfterEdit()) { Animation2DLog(s.SetPickedDuration(mAnim2DDuration, error), error); return; }
			ImGui.SameLine();
			if (ImGui.SmallButton("All##duration")) { Animation2DLog(s.SetDuration(-1, frame.duration, error), error); return; }

			ImGui.SetNextItemWidth(100);
			ImGui.DragFloat("Pivot X", ref mAnim2DPivotX, 0.005f, 0, 0, "%.3f");
			bool pivotChanged = ImGui.IsItemDeactivatedAfterEdit();
			ImGui.SetNextItemWidth(100);
			ImGui.DragFloat("Pivot Y", ref mAnim2DPivotY, 0.005f, 0, 0, "%.3f");
			pivotChanged |= ImGui.IsItemDeactivatedAfterEdit();
			if (pivotChanged) { Animation2DLog(s.SetPickedPivot(.(mAnim2DPivotX, mAnim2DPivotY), error), error); return; }
			ImGui.TextDisabled(frame.hasPivot ? "This frame has its own pivot." : "Pivot from the region or renderer.");
			if (ImGui.SmallButton("Middle")) { Animation2DLog(s.SetPickedPivot(.(0.5f, 0.5f), error), error); return; }
			ImGui.SameLine();
			if (ImGui.SmallButton("Bottom")) { Animation2DLog(s.SetPickedPivot(.(0.5f, 0), error), error); return; }
			ImGui.SameLine();
			if (ImGui.SmallButton("Use for all frames"))
			{
				Animation2DLog(s.SetPivot(-1, .(mAnim2DPivotX, mAnim2DPivotY), error), error);
				return;
			}
			ImGui.SameLine();
			if (ImGui.SmallButton("Clear")) { Animation2DLog(s.ClearPivot(index, error), error); return; }

			ImGui.SeparatorText(several ? scope $"Events on frame {index + 1}" : "Events");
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
		UpdateAnimation2DView(origin, size, ImGui.IsItemHovered());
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
		if (mAnim2DOpenPath && !mAnim2DFocus) { ImGui.OpenPopup("2D Animation File"); mAnim2DOpenPath = false; }
		if (mAnim2DOpenUnsaved && !mAnim2DFocus) { ImGui.OpenPopup("Unsaved 2D Animation"); mAnim2DOpenUnsaved = false; }
		let error = scope String();

		if (BeginAsset2DDialog("2D Animation File"))
		{
			let making = mAnim2DPathAction == .New;
			ImGui.Text(making ? "Name the new clip. It is saved with its first frames." : "Open a clip");
			let chosen = DrawAsset2DChooser(mAnim2DPathText, ".tanim2d", making);
			if (ImGui.Button(making ? "Create" : "Open") || chosen)
			{
				let path = scope String(mAnim2DPathText);
				let action = mAnim2DPathAction;
				mAnim2DPathAction = .None;
				ImGui.CloseCurrentPopup();
				if (action == .New) NewAnimation2DClip(path);
				else OpenAnimation2DClip(path);
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel") || ImGui.IsKeyPressed(ImGui.Key.Escape)) { mAnim2DPathAction = .None; ImGui.CloseCurrentPopup(); }
			ImGui.EndPopup();
		}

		if (BeginAsset2DDialog("Unsaved 2D Animation"))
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
