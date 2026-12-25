using System;
using System.IO;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The 2D Animation tab's picture library (left) and frame timeline (below): thumbnails to pick, drag into order and
/// stretch, driving `Animation2DEditorSession`. Also the file chooser both 2D animation tabs use.
extension EditorApp
{
	enum Animation2DStripDrag { None, Scrub, Press, Move, Edge, Pan }

	const float cAnim2DCell = 72, cAnim2DRuler = 18;

	/// Pixels a second; 0 fits the clip.
	float mAnim2DPixels;
	/// Pixels scrolled off the left.
	float mAnim2DScroll;
	Animation2DStripDrag mAnim2DStripDrag;
	ImGui.Vec2 mAnim2DStripPress;
	int32 mAnim2DStripFrame;
	/// The stretched frame's duration at the press.
	float mAnim2DStripFrom;
	/// The files the open Asset2DCombo lists.
	List<String> mAnim2DSources = new .() ~ DeleteContainerAndItems!(_);
	String mAnim2DSourceFilter = new .() ~ delete _;
	/// The last Project panel pick the library followed.
	String mAnim2DFollowed = new .() ~ delete _;
	/// Regions picked in the library, in the order picked.
	List<uint32> mAnim2DRegions = new .() ~ delete _;
	int mAnim2DSequence;
	String mAnim2DSequenceOf = new .() ~ delete _;
	/// Files the chooser lists.
	List<String> mAsset2DChoices = new .() ~ DeleteContainerAndItems!(_);

	// ---- file chooser ----

	static bool BeginAsset2DDialog(char8* title)
	{
		let viewport = ImGui.GetMainViewport();
		ImGui.SetNextWindowPos(.(viewport.pos.x + viewport.size.x * 0.5f, viewport.pos.y + viewport.size.y * 0.4f), ImGui.Cond.Appearing, .(0.5f, 0.5f));
		return ImGui.BeginPopupModal(title, null, ImGui.WindowFlags.AlwaysAutoResize);
	}

	/// Fills the chooser before its dialog opens: for a new file `text` becomes a free name in the folder shown in the
	/// Project panel, otherwise the picked asset of that kind.
	void StartAsset2DChooser(String text, StringView suffix, bool making)
	{
		ScanAssetChoices(suffix, mAsset2DChoices);
		text.Clear();
		if (!making)
		{
			if (mSelectedAsset.EndsWith(suffix)) Assets.MakeRelative(mSelectedAsset, text);
			return;
		}
		let folder = Assets.MakeRelative(mBrowsePath, .. scope .());
		if (Path.IsPathRooted(folder)) folder.Clear();
		if (!folder.IsEmpty && !folder.EndsWith('/')) folder.Append('/');
		for (int i = 1; text.IsEmpty || File.Exists(Assets.ResolvePath(text, .. scope .())); i++)
			text..Clear().AppendF("{}new{}{}", folder, i == 1 ? "" : scope $"{i}", suffix);
	}

	/// The body of a new or open file dialog. True when `text` names the file to use.
	bool DrawAsset2DChooser(String text, StringView suffix, bool making)
	{
		if (ImGui.IsWindowAppearing()) ImGui.SetKeyboardFocusHere();
		ImGui.SetNextItemWidth(560);
		bool done = ImGui.InputText("##path", text, ImGui.InputFlags.EnterReturnsTrue, making ? "folder/name" : "Type to search");
		if (making)
		{
			if (done && !text.IsEmpty && !text.EndsWith(suffix, .OrdinalIgnoreCase)) text.Append(suffix);
			return done && !text.IsEmpty;
		}
		bool exact = false;
		for (let choice in mAsset2DChoices) exact |= choice == text;
		String only = null;
		int matches = 0;
		ImGui.BeginChild("choices", .(560, 260), 1);
		for (let choice in mAsset2DChoices)
		{
			// A picked file still shows the others.
			if (!exact && !choice.Contains(text, true)) continue;
			matches++;
			only = choice;
			if (ImGui.Selectable(choice, choice == text, ImGui.SelectableFlags.AllowDoubleClick))
			{
				text.Set(choice);
				done |= ImGui.IsMouseDoubleClicked(0);
			}
		}
		if (matches == 0) ImGui.TextDisabled(mAsset2DChoices.IsEmpty ? scope $"The project has no {suffix} files." : "Nothing matches.");
		ImGui.EndChild();
		if (done && !exact && matches == 1) text.Set(only);
		return done && !text.IsEmpty;
	}

	/// A searchable list of the project's files of one or two kinds. True with `outChosen` set when one was clicked.
	bool Asset2DCombo(char8* label, char8* shown, String outChosen, StringView suffix, StringView other = default)
	{
		if (!ImGui.BeginCombo(label, shown)) return false;
		bool chosen = false;
		if (ImGui.IsWindowAppearing())
		{
			ScanAssetChoices(suffix, mAnim2DSources, other);
			mAnim2DSourceFilter.Clear();
			ImGui.SetKeyboardFocusHere();
		}
		ImGui.SetNextItemWidth(320);
		ImGui.InputText("##filter", mAnim2DSourceFilter, 0, "Search");
		for (let source in mAnim2DSources)
			if (source.Contains(mAnim2DSourceFilter, true) && ImGui.Selectable(source))
			{
				outChosen.Set(source);
				chosen = true;
			}
		ImGui.EndCombo();
		return chosen;
	}

	// ---- pictures ----

	/// Draws what a look shows, whole, in the middle of a box.
	void DrawAnimation2DThumb(Animation2DLook look, ImGui.Vec2 min, ImGui.Vec2 max)
	{
		let texture = Assets.GetTexture(look.picture);
		if (!look.valid || !texture.Valid)
		{
			ImGui.DrawText(.((min.x + max.x) * 0.5f - 3, (min.y + max.y) * 0.5f - 8), .(1, 0.6f, 0.3f, 1), "?");
			return;
		}
		let r = look.rect;
		let scale = Math.Min((max.x - min.x) / Math.Max(r.width, 1), (max.y - min.y) / Math.Max(r.height, 1));
		let half = ImGui.Vec2(r.width * scale * 0.5f, r.height * scale * 0.5f);
		let middle = ImGui.Vec2((min.x + max.x) * 0.5f, (min.y + max.y) * 0.5f);
		Animation2DUv(look, let uv0, let uv1);
		ImGui.DrawImage(texture.idx, .(middle.x - half.x, middle.y - half.y), .(middle.x + half.x, middle.y + half.y), uv0, uv1, false);
	}

	/// Half a texel in, so filtering takes nothing from neighbouring regions.
	static void Animation2DUv(Animation2DLook look, out ImGui.Vec2 uv0, out ImGui.Vec2 uv1)
	{
		let r = look.rect;
		float w = look.imageWidth, h = look.imageHeight;
		uv0 = .((r.x + 0.5f) / w, (h - r.y - r.height + 0.5f) / h);
		uv1 = .((r.x + r.width - 0.5f) / w, (h - r.y - 0.5f) / h);
	}

	// ---- library ----

	void SetAnimation2DSource(StringView path)
	{
		if (mAnim2DSource == path) return;
		mAnim2DSource.Set(path);
		mAnim2DRegions.Clear();
	}

	/// Where frames added now go: after the picked ones.
	static int32 Animation2DInsertAt(Animation2DEditorSession s) => s.picked.IsEmpty ? -1 : s.picked.Back + 1;

	void DrawAnimation2DLibrary(Animation2DEditorSession s)
	{
		let error = scope String();
		// A sheet or picture clicked in the Project panel shows here.
		if (mAnim2DFollowed != mSelectedAsset)
		{
			mAnim2DFollowed.Set(mSelectedAsset);
			if (mSelectedAsset.EndsWith(".tsprites") || Animation2DEditorSession.IsPictureName(mSelectedAsset))
				SetAnimation2DSource(Assets.MakeRelative(mSelectedAsset, .. scope .()));
		}
		ImGui.SeparatorText("Pictures");
		ImGui.SetNextItemWidth(-1);
		let chosen = scope String();
		let shown = Path.GetFileName(mAnim2DSource, .. scope .());
		if (Asset2DCombo("##source", mAnim2DSource.IsEmpty ? "Choose a sheet or picture" : shown, chosen, ".tsprites", ".png")) SetAnimation2DSource(chosen);
		let dropped = scope String();
		if (Animation2DDrop(dropped)) SetAnimation2DSource(dropped);
		if (mAnim2DSource.IsEmpty)
			ImGui.TextWrapped("Click a sprite sheet or picture in the Project panel, or drag one onto the timeline.");
		else if (mAnim2DSource.EndsWith(".tsprites"))
			DrawAnimation2DSheet(s);
		else
		{
			let look = scope Animation2DLook();
			let frame = scope Animation2DFrame();
			frame.image.Set(mAnim2DSource);
			let min = ImGui.GetCursorScreenPos();
			let width = ImGui.GetContentRegionAvail().x;
			ImGui.InvisibleButton("sourcepicture", .(width, width));
			let twice = ImGui.IsItemHovered() && ImGui.IsMouseDoubleClicked(0);
			ImGui.DrawRectFilled(min, .(min.x + width, min.y + width), .(0.16f, 0.16f, 0.18f, 1));
			if (look.Resolve(frame)) DrawAnimation2DThumb(look, min, .(min.x + width, min.y + width));
			if (mAnim2DSequenceOf != mAnim2DSource)
			{
				mAnim2DSequenceOf.Set(mAnim2DSource);
				let names = scope List<String>();
				defer { ClearAndDeleteItems!(names); }
				Animation2DEditorSession.SequenceOf(mAnim2DSource, names);
				mAnim2DSequence = names.Count;
			}
			if (ImGui.Button("Add Picture", .(-1, 0)) || twice)
				Animation2DLog(s.AddImage(mAnim2DSource, Animation2DInsertAt(s), error), error);
			if (mAnim2DSequence > 1 && ImGui.Button(scope $"Add All {mAnim2DSequence} in Sequence", .(-1, 0)))
				Animation2DLog(s.AddSequence(mAnim2DSource, Animation2DInsertAt(s), error), error);
			ImGui.BeginDisabled(s.selected < 0);
			if (ImGui.Button("Replace Frame", .(-1, 0)))
				Animation2DLog(s.SetImage(s.selected, mAnim2DSource, error), error);
			ImGui.EndDisabled();
		}
	}

	/// The sheet's regions as pictures: click, Ctrl+click or Shift+click to pick, double-click to add.
	void DrawAnimation2DSheet(Animation2DEditorSession s)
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
			ImGui.TextDisabled("The sheet cannot be read.");
			return;
		}
		let error = scope String();
		let at = Animation2DInsertAt(s);
		if (!mAnim2DSheet.clips.IsEmpty)
		{
			ImGui.SetNextItemWidth(-1);
			if (ImGui.BeginCombo("##sheetclip", "Add a sheet animation..."))
			{
				for (let animation in mAnim2DSheet.clips)
					if (ImGui.Selectable(animation.name))
						Animation2DLog(s.AddSheet(mAnim2DSource, animation.name, error, at), error);
				ImGui.EndCombo();
			}
		}
		let buttons = ImGui.GetFrameHeight() * 2 + 12;
		ImGui.BeginChild("regions", .(0, Math.Max(ImGui.GetContentRegionAvail().y - buttons, 60)), 0, ImGui.WindowFlags.NoNavInputs);
		const float cBox = 54;
		let columns = Math.Max((int)(ImGui.GetContentRegionAvail().x / (cBox + 4)), 1);
		let look = scope Animation2DLook();
		let frame = scope Animation2DFrame();
		frame.sheet.Set(mAnim2DSource);
		bool twice = false;
		for (int i < mAnim2DSheet.regions.Count)
		{
			let region = mAnim2DSheet.regions[i];
			if (i % columns != 0) ImGui.SameLine(0, 4);
			ImGui.PushID((int32)i);
			let min = ImGui.GetCursorScreenPos();
			let max = ImGui.Vec2(min.x + cBox, min.y + cBox);
			if (ImGui.InvisibleButton("region", .(cBox, cBox)))
			{
				if (ImGui.IsKeyDown(ImGui.Key.LeftShift) && !mAnim2DRegions.IsEmpty)
				{
					// From the first picked to this one, either way round.
					var from = mAnim2DSheet.regions.FindIndex(scope (r) => r.id == mAnim2DRegions[0]);
					mAnim2DRegions.Clear();
					if (from < 0) from = i;
					let step = i < from ? -1 : 1;
					for (int n = from; n != i + step; n += step) mAnim2DRegions.Add(mAnim2DSheet.regions[n].id);
				}
				else if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
				{
					if (!mAnim2DRegions.Remove(region.id)) mAnim2DRegions.Add(region.id);
				}
				else mAnim2DRegions..Clear().Add(region.id);
			}
			if (ImGui.IsItemHovered())
			{
				ImGui.SetTooltip(scope $"{region.name}  {region.rect.width} x {region.rect.height}");
				twice |= ImGui.IsMouseDoubleClicked(0);
			}
			let order = mAnim2DRegions.IndexOf(region.id);
			ImGui.DrawRectFilled(min, max, order >= 0 ? Color(0.32f, 0.45f, 0.68f, 1) : Color(0.16f, 0.16f, 0.18f, 1));
			frame.region = region.id;
			if (ImGui.IsItemVisible() && look.Resolve(frame)) DrawAnimation2DThumb(look, .(min.x + 3, min.y + 3), .(max.x - 3, max.y - 3));
			if (order >= 0 && mAnim2DRegions.Count > 1) ImGui.DrawText(.(min.x + 3, min.y + 1), .(1, 1, 1, 1), scope $"{order + 1}");
			ImGui.PopID();
		}
		ImGui.EndChild();
		if (mAnim2DRegions.IsEmpty)
		{
			if (ImGui.Button(scope $"Add All {mAnim2DSheet.regions.Count}", .(-1, 0)))
				Animation2DLog(s.AddSheet(mAnim2DSource, "", error, at), error);
		}
		else if (ImGui.Button(scope $"Add {mAnim2DRegions.Count} Picked", .(-1, 0)) || twice)
			Animation2DLog(s.AddRegions(mAnim2DSource, mAnim2DRegions, at, error), error);
		ImGui.BeginDisabled(s.selected < 0 || mAnim2DRegions.Count != 1);
		if (ImGui.Button("Replace Frame", .(-1, 0)))
			Animation2DLog(s.SetRegion(s.selected, mAnim2DSource, mAnim2DRegions[0], "", error), error);
		ImGui.EndDisabled();
	}

	// ---- timeline ----

	void ToggleAnimation2DPlay(Animation2DEditorSession s)
	{
		if (s.IsPlaying) s.Pause();
		else s.Play();
	}

	void DrawAnimation2DTransport(Animation2DEditorSession s)
	{
		void Tip(char8* text)
		{
			if (ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip)) ImGui.SetTooltip(text);
			ImGui.SameLine();
		}
		let empty = s.clip.frames.IsEmpty;
		ImGui.BeginDisabled(empty);
		if (ImGui.Button(Icons.First)) s.Rewind();
		Tip("First frame (Home)");
		if (ImGui.Button(Icons.Previous)) s.StepFrames(-1);
		Tip("Previous frame (Left)");
		if (ToolButton(s.IsPlaying ? Icons.Pause : Icons.Play, s.IsPlaying, 44)) ToggleAnimation2DPlay(s);
		Tip("Play or pause (Space)");
		if (ImGui.Button(Icons.Next)) s.StepFrames(1);
		Tip("Next frame (Right)");
		ImGui.EndDisabled();
		static char8*[3] loops = .("Once", "Loop", "Ping-pong");
		ImGui.SetNextItemWidth(100);
		let error = scope String();
		if (ImGui.BeginCombo("##loop", loops[(int)s.clip.loop]))
		{
			for (int i < 3)
				if (ImGui.Selectable(loops[i], (int)s.clip.loop == i)) Animation2DLog(s.SetLoop((Animation2DLoop)i, error), error);
			ImGui.EndCombo();
		}
		Tip("What the clip does at its end");
		ImGui.SetNextItemWidth(90);
		ImGui.SliderFloat("##speed", ref s.previewSpeed, 0, 4, "%.2fx");
		Tip("Preview speed; the clip is not changed");
		if (ToolButton("Onion", mAnim2DOnion)) mAnim2DOnion = !mAnim2DOnion;
		Tip("Show the frames before (blue) and after (orange) this one (O)");
		if (mAnim2DOnion)
		{
			ImGui.SetNextItemWidth(60);
			ImGui.DragInt("##onion", ref mAnim2DOnionCount, 0.05f, 1, 4);
			Tip("Frames shown on each side");
		}
		if (ImGui.Button("Fit")) mAnim2DPixels = 0;
		Tip("Fit the whole clip. Ctrl+wheel zooms, the wheel scrolls.");
		ImGui.AlignTextToFramePadding();
		ImGui.TextDisabled(empty ? "No frames" : scope $"Frame {s.PreviewFrame + 1} of {s.clip.frames.Count}   {s.PreviewTime * 1000:0} of {s.PreviewLength * 1000:0} ms");
	}

	/// The frame block a point is over (the frame count past the last) and where the point is in it, 0 to 1.
	static int32 Animation2DFrameAt(Animation2DEditorSession s, float x, float pixels, out float along)
	{
		var left = 0.0f;
		for (int32 i < (int32)s.clip.frames.Count)
		{
			let width = s.clip.frames[i].duration * pixels;
			if (x < left + width)
			{
				along = Math.Max((x - left) / width, 0);
				return i;
			}
			left += width;
		}
		along = 0;
		return (int32)s.clip.frames.Count;
	}

	/// A block a frame, as wide as it lasts, with its picture. The ruler scrubs; blocks are picked, dragged into order,
	/// and stretched by their right edges.
	void DrawAnimation2DTimeline(Animation2DEditorSession s)
	{
		DrawAnimation2DTransport(s);
		let origin = ImGui.GetCursorScreenPos();
		let size = ImGui.Vec2(Math.Max(ImGui.GetContentRegionAvail().x, 64), Math.Max(ImGui.GetContentRegionAvail().y, cAnim2DRuler + 40));
		let max = ImGui.Vec2(origin.x + size.x, origin.y + size.y);
		ImGui.InvisibleButton("anim2dstrip", size);
		let hovered = ImGui.IsItemHovered();
		let mouse = ImGui.GetMousePos();
		ImGui.DrawRectFilled(origin, max, .(0.11f, 0.11f, 0.12f, 1));

		// Where a file dropped from the Project panel goes.
		let dropped = scope String();
		let fell = Animation2DDrop(dropped);
		if (s.clip.frames.IsEmpty)
		{
			ImGui.DrawText(.(origin.x + 14, origin.y + size.y * 0.5f - 8), .(0.7f, 0.7f, 0.75f, 1), "Drag a picture or sprite sheet here, or add from Pictures on the left.");
			mAnim2DStripDrag = .None;
			if (fell) AddAnimation2DFile(s, dropped, -1);
			return;
		}

		float once = 0, shortest = float.MaxValue;
		for (let frame in s.clip.frames)
		{
			once += frame.duration;
			shortest = Math.Min(shortest, frame.duration);
		}
		var pixels = mAnim2DPixels;
		// Fitted, a frame is no wider than its picture needs.
		if (pixels <= 0) pixels = Math.Min((size.x - 24) / once, cAnim2DCell * 1.4f / shortest);
		if (hovered && Input.MouseWheel != 0)
		{
			if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
			{
				let under = (mouse.x - origin.x + mAnim2DScroll) / pixels;
				pixels = Math.Clamp(pixels * (Input.MouseWheel > 0 ? 1.25f : 0.8f), 4, 20000);
				mAnim2DPixels = pixels;
				mAnim2DScroll = under * pixels - (mouse.x - origin.x);
			}
			else mAnim2DScroll -= Input.MouseWheel * 60;
		}
		if (hovered && ImGui.IsMouseClicked(2))
		{
			mAnim2DStripDrag = .Pan;
			mAnim2DStripPress = mouse;
		}
		if (mAnim2DStripDrag == .Pan)
		{
			mAnim2DScroll -= mouse.x - mAnim2DStripPress.x;
			mAnim2DStripPress = mouse;
			if (!ImGui.IsMouseDown(2)) mAnim2DStripDrag = .None;
		}

		// The playhead, kept in sight while playing.
		float head = 0;
		for (int32 i < s.PreviewFrame) head += s.clip.frames[i].duration;
		if (let shown = s.PreviewFrame >= 0 ? s.clip.frames[s.PreviewFrame] : null)
			head += s.IsReturning ? shown.duration - (float)s.FrameTime : (float)s.FrameTime;
		if (s.IsPlaying)
		{
			if (head * pixels - mAnim2DScroll > size.x - 30) mAnim2DScroll = head * pixels - 30;
			else if (head * pixels < mAnim2DScroll) mAnim2DScroll = head * pixels - 30;
		}
		mAnim2DScroll = Math.Clamp(mAnim2DScroll, 0, Math.Max(once * pixels - size.x + 60, 0));
		let left = origin.x - mAnim2DScroll;
		let top = origin.y + cAnim2DRuler;

		let over = Animation2DFrameAt(s, mouse.x - left, pixels, let along);
		let gap = Math.Min(along > 0.5f ? over + 1 : over, (int32)s.clip.frames.Count);
		if (fell)
		{
			AddAnimation2DFile(s, dropped, gap);
			return;
		}
		// The block whose right edge is under the pointer.
		int32 edge = -1;
		if (hovered && mouse.y >= top)
		{
			var x = left;
			for (int32 i < (int32)s.clip.frames.Count)
			{
				x += s.clip.frames[i].duration * pixels;
				if (Math.Abs(mouse.x - x) <= 4) edge = i;
			}
		}
		UpdateAnimation2DStrip(s, hovered, mouse, top, left, pixels, over, gap, edge);

		ImGui.PushClipRect(origin, max);
		DrawAnimation2DRuler(origin, size, left, pixels, once);
		let look = scope Animation2DLook();
		var x = left;
		for (int32 i < (int32)s.clip.frames.Count)
		{
			let frame = s.clip.frames[i];
			let x0 = x;
			x += frame.duration * pixels;
			if (x < origin.x) continue;
			if (x0 > max.x) break;
			let picked = s.picked.Contains(i);
			let min = ImGui.Vec2(x0 + 1, top + 2), end = ImGui.Vec2(Math.Max(x - 1, x0 + 2), max.y - 3);
			ImGui.DrawRectFilled(min, end, picked ? Color(0.27f, 0.39f, 0.60f, 1) : Color(0.21f, 0.22f, 0.25f, 1));
			if (i == s.selected) ImGui.DrawRect(min, end, .(0.62f, 0.78f, 1, 1));
			if (x - x0 > 14 && look.Resolve(frame))
				DrawAnimation2DThumb(look, .(min.x + 3, min.y + 15), .(end.x - 3, end.y - 15));
			let number = scope $"{i + 1}";
			if (x - x0 > ImGui.CalcStringSize(number).x + 6) ImGui.DrawText(.(min.x + 3, min.y), .(1, 1, 1, 0.9f), number);
			let time = scope $"{frame.duration * 1000:0} ms";
			if (x - x0 > ImGui.CalcStringSize(time).x + 6) ImGui.DrawText(.(min.x + 3, end.y - 15), .(1, 1, 1, 0.55f), time);
			if (!frame.events.IsEmpty)
				ImGui.DrawTriangleFilled(.(end.x - 13, min.y + 3), .(end.x - 3, min.y + 3), .(end.x - 8, min.y + 12), .(0.95f, 0.6f, 0.25f, 1));
			if (edge == i || (mAnim2DStripDrag == .Edge && mAnim2DStripFrame == i))
				ImGui.DrawRectFilled(.(x - 2, top + 2), .(x + 2, max.y - 3), .(1, 0.82f, 0.2f, 1));
		}
		if (mAnim2DStripDrag == .Move || (hovered && ImGui.GetDragDropPayload() != null))
		{
			float at = 0;
			for (int32 i < gap) at += s.clip.frames[i].duration;
			ImGui.DrawRectFilled(.(left + at * pixels - 2, top), .(left + at * pixels + 2, max.y), .(0.4f, 1, 0.6f, 1));
			if (mAnim2DStripDrag == .Move)
				ImGui.DrawText(.(mouse.x + 12, mouse.y - 8), .(0.7f, 1, 0.8f, 1), scope $"{s.picked.Count} frame(s)");
		}
		let at = left + head * pixels;
		ImGui.DrawLine(.(at, origin.y), .(at, max.y), .(1, 0.35f, 0.3f, 1), 2);
		ImGui.DrawTriangleFilled(.(at - 5, origin.y), .(at + 5, origin.y), .(at, origin.y + 8), .(1, 0.35f, 0.3f, 1));
		ImGui.PopClipRect();

		if (ImGui.BeginPopup("anim2dframe"))
		{
			DrawAnimation2DFrameCommands(s);
			ImGui.EndPopup();
		}
	}

	void DrawAnimation2DRuler(ImGui.Vec2 origin, ImGui.Vec2 size, float left, float pixels, float length)
	{
		ImGui.DrawRectFilled(origin, .(origin.x + size.x, origin.y + cAnim2DRuler), .(0.17f, 0.17f, 0.19f, 1));
		float step = 3600;
		for (let candidate in float[?](0.01f, 0.02f, 0.05f, 0.1f, 0.2f, 0.5f, 1, 2, 5, 10, 30, 60, 300, 600))
			if (candidate * pixels >= 56)
			{
				step = candidate;
				break;
			}
		for (int i = (int)Math.Max((origin.x - left) / pixels / step, 0); i * step <= length + 0.0001f; i++)
		{
			let x = left + i * step * pixels;
			if (x > origin.x + size.x) break;
			ImGui.DrawLine(.(x, origin.y + 11), .(x, origin.y + cAnim2DRuler), .(0.6f, 0.6f, 0.65f, 1));
			ImGui.DrawText(.(x + 3, origin.y), .(0.72f, 0.72f, 0.78f, 1), scope String()..AppendF("{:0.##}s", i * step));
		}
	}

	void UpdateAnimation2DStrip(Animation2DEditorSession s, bool hovered, ImGui.Vec2 mouse, float top, float left, float pixels,
		int32 over, int32 gap, int32 edge)
	{
		let error = scope String();
		let count = (int32)s.clip.frames.Count;
		let shift = ImGui.IsKeyDown(ImGui.Key.LeftShift), control = ImGui.IsKeyDown(ImGui.Key.LeftCtrl);
		if (hovered && ImGui.IsMouseClicked(1))
		{
			if (over < count && !s.picked.Contains(over)) { s.Pause(); s.Select(over); }
			ImGui.OpenPopup("anim2dframe");
		}
		if (hovered && ImGui.IsMouseClicked(0) && mAnim2DStripDrag == .None)
		{
			s.Pause();
			mAnim2DStripPress = mouse;
			if (mouse.y < top) mAnim2DStripDrag = .Scrub;
			else if (edge >= 0)
			{
				mAnim2DStripDrag = .Edge;
				mAnim2DStripFrame = edge;
				mAnim2DStripFrom = s.clip.frames[edge].duration;
				// Keep the view still while the clip grows.
				mAnim2DPixels = pixels;
				if (!s.picked.Contains(edge)) s.Select(edge);
				s.BeginGesture();
			}
			else if (over < count)
			{
				mAnim2DStripDrag = .Press;
				mAnim2DStripFrame = over;
				if (shift) s.PickTo(over);
				else if (control) s.TogglePick(over);
				else if (!s.picked.Contains(over)) s.Select(over);
			}
		}
		let down = ImGui.IsMouseDown(0);
		switch (mAnim2DStripDrag)
		{
		case .Scrub:
			let frame = Math.Min(over, count - 1);
			float into = over < count ? 0 : s.clip.frames[frame].duration * 0.999f;
			if (over < count)
			{
				Animation2DFrameAt(s, mouse.x - left, pixels, let along);
				into = along * s.clip.frames[frame].duration;
			}
			s.Scrub(s.StepStart(frame) + into);
			if (!down) mAnim2DStripDrag = .None;
		case .Press:
			if (!down)
			{
				// A plain click on one of several picked frames leaves only it.
				if (!shift && !control) s.Select(mAnim2DStripFrame);
				mAnim2DStripDrag = .None;
			}
			else if (Math.Abs(mouse.x - mAnim2DStripPress.x) > 5 && s.picked.Contains(mAnim2DStripFrame)) mAnim2DStripDrag = .Move;
		case .Move:
			if (ImGui.IsKeyPressed(ImGui.Key.Escape)) mAnim2DStripDrag = .None;
			else if (!down)
			{
				Animation2DLog(s.MovePicked(gap, error), error);
				mAnim2DStripDrag = .None;
			}
		case .Edge:
			// Picked frames before this one stretch too, and carry its edge along.
			int moving = 0;
			for (let i in s.picked)
				if (i <= mAnim2DStripFrame) moving++;
			let wanted = mAnim2DStripFrom + (mouse.x - mAnim2DStripPress.x) / pixels / Math.Max(moving, 1);
			let seconds = Math.Max((float)(Math.Round((double)wanted * 100) / 100), 0.01f);
			if (mouse.x != mAnim2DStripPress.x && seconds != s.clip.frames[mAnim2DStripFrame].duration)
				Animation2DLog(s.SetPickedDuration(seconds, error), error);
			if (!down)
			{
				s.EndGesture();
				mAnim2DStripDrag = .None;
			}
		default:
		}
	}

	/// The frame commands of the Edit menu and the timeline's context menu.
	void DrawAnimation2DFrameCommands(Animation2DEditorSession s)
	{
		let error = scope String();
		let any = !s.picked.IsEmpty;
		if (ImGui.MenuItem("Cut", "Ctrl+X", false, any)) Animation2DLog(s.CutPicked(error), error);
		if (ImGui.MenuItem("Copy", "Ctrl+C", false, any)) Animation2DLog(s.CopyPicked(error), error);
		if (ImGui.MenuItem("Paste", "Ctrl+V", false, s.IsOpen && s.CopiedCount > 0)) Animation2DLog(s.Paste(Animation2DInsertAt(s), error), error);
		if (ImGui.MenuItem("Duplicate", "Ctrl+D", false, any)) Animation2DLog(s.DuplicatePicked(error), error);
		if (ImGui.MenuItem("Delete", "Delete", false, any)) Animation2DLog(s.RemovePicked(error), error);
		ImGui.Separator();
		if (ImGui.MenuItem("Select All", "Ctrl+A", false, any)) s.PickAll();
		if (ImGui.MenuItem(s.picked.Count > 1 ? "Reverse Picked" : "Reverse Clip", null, false, any)) Animation2DLog(s.ReversePicked(error), error);
	}

	void DrawAnimation2DShortcuts(Animation2DEditorSession s)
	{
		if (!mAnim2DFocused || !s.IsOpen || ImGui.IsAnyItemActive() || (ImGui.tn_imgui_capture_flags() & 4) != 0) return;
		let error = scope String();
		bool Pressed(int32 key, bool repeats = false) => ImGui.IsKeyPressed(key, repeats);
		if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
		{
			if (Pressed(ImGui.Key.S)) Animation2DLog(s.Save(error), error);
			if (Pressed(ImGui.Key.A)) s.PickAll();
			if (Pressed(ImGui.Key.V) && s.CopiedCount > 0) Animation2DLog(s.Paste(Animation2DInsertAt(s), error), error);
			if (s.picked.IsEmpty) return;
			if (Pressed(ImGui.Key.C)) Animation2DLog(s.CopyPicked(error), error);
			if (Pressed(ImGui.Key.X)) Animation2DLog(s.CutPicked(error), error);
			if (Pressed(ImGui.Key.D)) Animation2DLog(s.DuplicatePicked(error), error);
			return;
		}
		if (Pressed(ImGui.Key.O)) mAnim2DOnion = !mAnim2DOnion;
		if (Pressed(ImGui.Key.F)) FitAnimation2D();
		if (s.clip.frames.IsEmpty) return;
		if (Pressed(ImGui.Key.Space)) ToggleAnimation2DPlay(s);
		if (Pressed(ImGui.Key.Home)) s.Rewind();
		if (Pressed(ImGui.Key.End)) { s.Pause(); s.Select((int32)s.clip.frames.Count - 1); }
		if (Pressed(ImGui.Key.Delete)) Animation2DLog(s.RemovePicked(error), error);
		for (let direction in int32[2](-1, 1))
		{
			if (!Pressed(direction < 0 ? ImGui.Key.LeftArrow : ImGui.Key.RightArrow, true)) continue;
			if (ImGui.IsKeyDown(ImGui.Key.LeftAlt))
			{
				let to = direction < 0 ? s.picked[0] - 1 : s.picked.Back + 2;
				if (to >= 0 && to <= s.clip.frames.Count) Animation2DLog(s.MovePicked(to, error), error);
			}
			else if (ImGui.IsKeyDown(ImGui.Key.LeftShift)) s.PickTo(s.selected + direction);
			else s.StepFrames(direction);
		}
	}
}
