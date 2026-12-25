using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The keyframe timeline of the 2D Rigging tab (D11a): transport, a row of keys for each track of the open
/// `.tmotion2d`, and beside it the picked keys' curve and value and the motion's events.
extension EditorApp
{
	enum Skeleton2DKeyDrag { None, Press, Move, Box, Event, Pan }

	const float cSkelLabelWidth = 150, cSkelRowHeight = 18;

	/// Keys made by scrubbing and dragging fall on whole frames of this rate; 0 leaves them where the pointer is.
	int32 mSkelSnap = 30;
	Skeleton2DKeyDrag mSkelKeyDrag;
	ImGui.Vec2 mSkelKeyPress;
	/// Where the key being dragged was, so it lands on a whole frame.
	float mSkelKeyFrom, mSkelKeyShift;
	bool mSkelScrubbing;
	/// The time at the timeline's left edge, and the seconds across it; 0 shows the whole motion.
	float mSkelViewStart, mSkelViewSpan;
	/// The handle of the easing curve being dragged: 1 or 2, 0 for none.
	int mSkelHandle;
	Motion2DTrackKind mSkelMenuKind;
	String mSkelMenuTrack = new .() ~ delete _;
	int32 mSkelEvent = -1;
	int mSkelEventRevision = -1;
	String mSkelEventName = new .("step") ~ delete _;

	float SnapSkeleton2D(float time, float length)
	{
		var at = time;
		if (mSkelSnap > 0)
			at = (float)(Math.Round((double)at * mSkelSnap) / mSkelSnap);
		return Math.Clamp(at, 0, length);
	}

	static void Skeleton2DTrackLabel(Motion2DTrack track, String outLabel)
	{
		if (track.kind == .Order) outLabel.Append("draw order");
		else outLabel.AppendF("{}  {}", track.name, track.kind);
	}

	/// The first selected key of the frame's copy of the motion.
	bool Skeleton2DSelectedKey(Motion2DEditorSession s, out Motion2DTrack outTrack, out Motion2DKey outKey)
	{
		outTrack = null;
		outKey = null;
		if (s.selection.IsEmpty) return false;
		let item = s.selection[0];
		let track = mSkelClip.FindTrack(item.kind, item.name);
		if (track == null) return false;
		for (let key in track.keys)
			if (Math.Abs(key.time - item.time) < 0.0001f)
			{
				outTrack = track;
				outKey = key;
				return true;
			}
		return false;
	}

	void DrawSkeleton2DTimeline(Motion2DEditorSession s, float height)
	{
		ImGui.BeginChild("skeltimeline", .(0, height), 1);
		if (!s.IsOpen)
		{
			ImGui.TextDisabled("No motion open.");
			ImGui.EndChild();
			return;
		}
		DrawSkeleton2DTransport(s);
		let avail = ImGui.GetContentRegionAvail();
		let side = Math.Clamp(avail.x * 0.32f, 240, 400);
		ImGui.BeginChild("skelkeys", .(Math.Max(avail.x - side - 8, 200), 0), 0, ImGui.WindowFlags.NoScrollbar | ImGui.WindowFlags.NoScrollWithMouse);
		DrawSkeleton2DKeys(s);
		ImGui.EndChild();
		ImGui.SameLine();
		ImGui.BeginChild("skelcurve", .(0, 0), 1);
		DrawSkeleton2DCurvePanel(s);
		ImGui.EndChild();
		ImGui.EndChild();
	}

	void DrawSkeleton2DTransport(Motion2DEditorSession s)
	{
		let error = scope String();
		void Tip(char8* text)
		{
			if (ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip)) ImGui.SetTooltip(text);
			ImGui.SameLine();
		}
		if (ImGui.Button(Icons.First)) s.Rewind();
		Tip("Start (Home)");
		if (ImGui.Button(Icons.Previous)) s.Scrub(s.NextKeyTime(-1));
		Tip("Previous key (Up). Left and Right step a frame.");
		if (ToolButton(s.IsPlaying ? Icons.Pause : Icons.Play, s.IsPlaying, 44)) ToggleSkeleton2DPlay(s);
		Tip("Play or pause (Space)");
		if (ImGui.Button(Icons.Next)) s.Scrub(s.NextKeyTime(1));
		Tip("Next key (Down)");
		float time = s.Time;
		ImGui.SetNextItemWidth(72);
		if (ImGui.DragFloat("Time", ref time, 0.01f, 0, mSkelClip.length)) s.Scrub(SnapSkeleton2D(time, mSkelClip.length));
		ImGui.SameLine();
		float length = mSkelClip.length;
		ImGui.SetNextItemWidth(72);
		let changed = ImGui.DragFloat("Length", ref length, 0.01f, Motion2D.MinLength, Motion2D.MaxLength);
		Skeleton2DGesture(false);
		if (changed) Skeleton2DResult(s.SetLength(length, error), error);
		Skeleton2DGestureEnd(false);
		ImGui.SameLine();
		static char8*[3] loops = .("Once", "Loop", "Ping-pong");
		ImGui.SetNextItemWidth(92);
		if (ImGui.BeginCombo("##loop", loops[(int)mSkelClip.loop]))
		{
			for (int i < 3)
				if (ImGui.Selectable(loops[i], (int)mSkelClip.loop == i))
					Skeleton2DResult(s.SetLoop((Animation2DLoop)i, error), error);
			ImGui.EndCombo();
		}
		ImGui.SameLine();
		ImGui.SetNextItemWidth(104);
		if (ImGui.BeginCombo("Preview", s.previewLoop.HasValue ? loops[(int)s.previewLoop.Value] : "As motion"))
		{
			if (ImGui.Selectable("As motion", !s.previewLoop.HasValue)) s.previewLoop = null;
			for (int i < 3)
				if (ImGui.Selectable(loops[i], s.previewLoop.HasValue && (int)s.previewLoop.Value == i))
					s.previewLoop = (Animation2DLoop)i;
			ImGui.EndCombo();
		}
		ImGui.SameLine();
		float speed = (float)s.previewSpeed;
		ImGui.SetNextItemWidth(56);
		if (ImGui.DragFloat("Speed", ref speed, 0.01f, 0, 8, "%.2f")) s.previewSpeed = speed;
		ImGui.SameLine();
		ImGui.SetNextItemWidth(44);
		ImGui.DragInt("fps", ref mSkelSnap, 1, 0, 240);
		Tip("Keys and the playhead fall on whole frames of this rate; 0 lets them fall anywhere.");
		if (ImGui.Button("Fit##keys")) mSkelViewStart = mSkelViewSpan = 0;
		if (ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip))
			ImGui.SetTooltip("Show the whole motion. Ctrl+wheel zooms, Shift+wheel or the middle button scrolls.");
		if (s.FiredCount > 0)
		{
			ImGui.SameLine();
			ImGui.TextDisabled(scope String()..AppendF("events {}: {}", s.FiredCount, s.fired.IsEmpty ? "" : (StringView)s.fired.Back));
		}
	}

	void ToggleSkeleton2DPlay(Motion2DEditorSession s)
	{
		let error = scope String();
		if (s.IsPlaying) s.Pause();
		else Skeleton2DResult(s.Play(error), error);
	}

	/// Deletes the picked keys, else the picked event.
	void DeleteSkeleton2DKeys(Motion2DEditorSession s)
	{
		let error = scope String();
		if (!s.selection.IsEmpty) Skeleton2DResult(s.DeleteSelected(error), error);
		else if (mSkelEvent >= 0 && Skeleton2DResult(s.RemoveEvent(mSkelEvent, error), error)) mSkelEvent = -1;
	}

	static void Skeleton2DDiamond(float x, float y, float size, Color color) =>
		ImGui.DrawQuadFilled(.(x - size, y), .(x, y - size), .(x + size, y), .(x, y + size), color);

	/// Rows: the events, every key at once, then a row a track.
	void DrawSkeleton2DKeys(Motion2DEditorSession s)
	{
		const int cTracks = 2;
		let clip = mSkelClip;
		let error = scope String();
		let origin = ImGui.GetCursorScreenPos();
		let width = ImGui.GetContentRegionAvail().x;
		let left = origin.x + cSkelLabelWidth;
		let across = Math.Max(width - cSkelLabelWidth - 22, 40);
		let mouse = ImGui.GetMousePos();
		let control = ImGui.IsKeyDown(ImGui.Key.LeftCtrl), shift = ImGui.IsKeyDown(ImGui.Key.LeftShift);

		// Zoom and scroll before anything is placed.
		let bottom = origin.y + ImGui.GetContentRegionAvail().y;
		let inside = ImGui.IsWindowHovered(ImGui.HoveredFlags.ChildWindows) && mouse.x >= left - 7 && mouse.x <= left + across + 22 && mouse.y >= origin.y && mouse.y < bottom;
		var span = mSkelViewSpan > 0 ? Math.Min(mSkelViewSpan, clip.length) : clip.length;
		if (inside && Input.MouseWheel != 0 && control)
		{
			let under = mSkelViewStart + (mouse.x - left) / across * span;
			span = Math.Clamp(span * (Input.MouseWheel > 0 ? 0.8f : 1.25f), Math.Min(0.05f, clip.length), clip.length);
			mSkelViewStart = under - (mouse.x - left) / across * span;
			mSkelViewSpan = span < clip.length ? span : 0;
		}
		else if (inside && Input.MouseWheel != 0 && shift) mSkelViewStart -= Input.MouseWheel * span * 0.1f;
		if (inside && ImGui.IsMouseClicked(2))
		{
			mSkelKeyDrag = .Pan;
			mSkelKeyPress = mouse;
		}
		if (mSkelKeyDrag == .Pan)
		{
			mSkelViewStart -= (mouse.x - mSkelKeyPress.x) / across * span;
			mSkelKeyPress = mouse;
			if (!ImGui.IsMouseDown(2)) mSkelKeyDrag = .None;
		}
		if (s.IsPlaying && (s.Time > mSkelViewStart + span || s.Time < mSkelViewStart)) mSkelViewStart = s.Time;
		mSkelViewStart = Math.Clamp(mSkelViewStart, 0, clip.length - span);
		let start = mSkelViewStart, shown = span;
		float X(float time) => left + (time - start) / shown * across;
		float Time(float x) => start + (x - left) / across * shown;

		// The ruler: drag it to move the playhead.
		ImGui.InvisibleButton("skelruler", .(width, cSkelRowHeight));
		if (ImGui.IsItemHovered() && ImGui.IsMouseClicked(0) && mouse.x >= left - 6) mSkelScrubbing = true;
		if (mSkelScrubbing)
		{
			s.Scrub(SnapSkeleton2D(Time(mouse.x), clip.length));
			mSkelScrubbing = ImGui.IsMouseDown(0);
		}
		let clipLow = ImGui.Vec2(left - 7, origin.y);
		ImGui.PushClipRect(clipLow, .(left + across + 24, bottom));
		ImGui.DrawRectFilled(.(left - 6, origin.y), .(left + across + 6, origin.y + cSkelRowHeight), .(0.18f, 0.18f, 0.2f, 1));
		// Frames when keys fall on them, else seconds.
		let frames = mSkelSnap > 0;
		let unit = frames ? 1.0f / mSkelSnap : 0.01f;
		float step = unit;
		for (let many in int32[?](1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 5000, 20000, 100000))
		{
			step = unit * many;
			if (step / shown * across >= 42) break;
		}
		for (int i = (int)(start / step); i * step <= Math.Min(start + shown, clip.length) + 0.0001f; i++)
		{
			let x = X(i * step);
			ImGui.DrawLine(.(x, origin.y + 11), .(x, bottom), .(1, 1, 1, 0.06f));
			ImGui.DrawLine(.(x, origin.y + 11), .(x, origin.y + cSkelRowHeight), .(0.6f, 0.6f, 0.65f, 1));
			let label = scope String();
			if (frames) label.AppendF("{}", (int)Math.Round(i * step * mSkelSnap));
			else label.AppendF("{:0.##}", i * step);
			ImGui.DrawText(.(x + 2, origin.y), .(0.75f, 0.75f, 0.8f, 1), label);
		}
		ImGui.PopClipRect();
		ImGui.DrawText(.(origin.x + 2, origin.y + 1), .(0.75f, 0.75f, 0.8f, 1), frames ? "frames" : "seconds");

		ImGui.BeginChild("skelrows", .(width, 0), 0, ImGui.WindowFlags.NoNavInputs | ((control || shift) ? ImGui.WindowFlags.NoScrollWithMouse : 0));
		let top = ImGui.GetCursorScreenPos();
		let rows = clip.tracks.Count + cTracks;
		ImGui.InvisibleButton("skelrowarea", .(Math.Max(width - 14, 10), Math.Max(rows * cSkelRowHeight, ImGui.GetContentRegionAvail().y)));
		let hovered = ImGui.IsItemHovered();
		let over = (int)Math.Floor((mouse.y - top.y) / cSkelRowHeight);
		let times = scope List<float>();
		for (let track in clip.tracks)
			for (let key in track.keys)
				if (!times.Contains(key.time)) times.Add(key.time);

		// The key, key time or event under the pointer.
		Motion2DTrack hitTrack = null;
		Motion2DKey hitKey = null;
		int32 hitEvent = -1;
		float hitTime = -1;
		if (hovered && mouse.x >= left - 7)
		{
			if (over == 0)
			{
				for (int32 i < (int32)clip.events.Count)
					if (Math.Abs(mouse.x - X(clip.events[i].time)) <= 6) hitEvent = i;
			}
			else if (over == 1)
			{
				for (let time in times)
					if (Math.Abs(mouse.x - X(time)) <= 6) hitTime = time;
			}
			else if (over > 1 && over < rows)
			{
				let track = clip.tracks[over - cTracks];
				for (let key in track.keys)
					if (Math.Abs(mouse.x - X(key.time)) <= 6)
					{
						hitTrack = track;
						hitKey = key;
						hitTime = key.time;
					}
			}
		}

		if (hovered && mouse.x >= left - 7 && ImGui.IsMouseDoubleClicked(0) && hitTime < 0 && hitEvent < 0 && over < rows && over != 1)
		{
			// An empty place gets an event, or a key of what the track shows there.
			s.Scrub(SnapSkeleton2D(Time(mouse.x), clip.length));
			mSkelKeyDrag = .None;
			if (over == 0) AddSkeleton2DEvent(s);
			else
			{
				let track = clip.tracks[over - cTracks];
				let name = scope String(track.name);
				let kind = track.kind;
				if (Skeleton2DResult(s.KeyChannel(kind, name, error), error)) s.SelectKey(kind, name, s.Time, false, error);
			}
		}
		else if (hovered && ImGui.IsMouseClicked(0))
		{
			if (mouse.x < left - 7)
			{
				// A row's name picks what it animates.
				if (over >= cTracks && over < rows)
				{
					let track = clip.tracks[over - cTracks];
					switch (track.kind)
					{
					case .Position, .Rotation, .Scale: mSkelBone.Set(track.name);
					case .Weight, .Target: mSkelConstraint.Set(track.name);
					case .Attachment: SelectSkeleton2DSlot(track.name);
					case .Order:
					}
				}
			}
			else if (hitEvent >= 0)
			{
				s.ClearSelection();
				mSkelEvent = hitEvent;
				mSkelEventRevision = -1;
				s.Scrub(clip.events[hitEvent].time);
				mSkelKeyDrag = .Event;
				mSkelKeyPress = mouse;
				s.BeginGesture();
			}
			else if (hitTime >= 0)
			{
				if (hitKey == null)
				{
					// The keys of a whole moment, unless they are among those picked.
					bool all = true;
					for (let track in clip.tracks)
						for (let key in track.keys)
							if (key.time == hitTime) all &= s.IsSelected(track.kind, track.name, key.time);
					if (!all && !control) s.ClearSelection();
					if (!all)
						for (let track in clip.tracks)
							for (let key in track.keys)
								if (key.time == hitTime) s.SelectKey(track.kind, track.name, key.time, true, error);
				}
				else if (control || !s.IsSelected(hitTrack.kind, hitTrack.name, hitTime))
					s.SelectKey(hitTrack.kind, hitTrack.name, hitTime, control, error);
				mSkelEvent = -1;
				mSkelKeyDrag = .Press;
				mSkelKeyPress = mouse;
				mSkelKeyFrom = hitTime;
				mSkelKeyShift = 0;
			}
			else
			{
				if (!control) s.ClearSelection();
				mSkelEvent = -1;
				mSkelKeyDrag = .Box;
				mSkelKeyPress = mouse;
			}
		}
		if (hovered && ImGui.IsMouseClicked(1))
		{
			if (hitKey != null && !s.IsSelected(hitTrack.kind, hitTrack.name, hitKey.time))
				s.SelectKey(hitTrack.kind, hitTrack.name, hitKey.time, false, error);
			if (hitEvent >= 0)
			{
				s.ClearSelection();
				mSkelEvent = hitEvent;
			}
			mSkelMenuTrack.Clear();
			if (over >= cTracks && over < rows)
			{
				mSkelMenuKind = clip.tracks[over - cTracks].kind;
				mSkelMenuTrack.Set(clip.tracks[over - cTracks].name);
				if (mSkelMenuKind == .Order) mSkelMenuTrack.Set("*");
			}
			ImGui.OpenPopup("skelkeymenu");
		}

		if (mSkelKeyDrag == .Press && Math.Abs(mouse.x - mSkelKeyPress.x) > 3)
			mSkelKeyDrag = .Move;
		if (mSkelKeyDrag == .Move)
		{
			mSkelKeyShift = SnapSkeleton2D(mSkelKeyFrom + (mouse.x - mSkelKeyPress.x) / across * shown, clip.length) - mSkelKeyFrom;
			// The whole selection stays inside the motion.
			s.SelectionSpan(let first, let last);
			mSkelKeyShift = Math.Clamp(mSkelKeyShift, -first, Math.Max(clip.length - last, 0));
		}
		if (mSkelKeyDrag == .Event)
		{
			if (!ImGui.IsMouseDown(0))
			{
				s.EndGesture();
				mSkelKeyDrag = .None;
			}
			else if (mSkelEvent >= 0 && mSkelEvent < clip.events.Count && Math.Abs(mouse.x - mSkelKeyPress.x) > 3)
			{
				let event = clip.events[mSkelEvent];
				let to = SnapSkeleton2D(Time(mouse.x), clip.length);
				if (to != event.time) Skeleton2DResult(s.SetEvent(mSkelEvent, to, event.name, event.value, error), error);
			}
		}

		// Left off the names while keys scroll under them.
		ImGui.PushClipRect(.(left - 7, top.y), .(left + across + 24, Math.Max(bottom, top.y + rows * cSkelRowHeight)));
		for (int row < rows)
			if ((row & 1) == 0)
				ImGui.DrawRectFilled(.(left - 7, top.y + row * cSkelRowHeight), .(left + across + 6, top.y + (row + 1) * cSkelRowHeight), .(1, 1, 1, 0.035f));
		for (int32 i < (int32)clip.events.Count)
		{
			let x = X(clip.events[i].time);
			ImGui.DrawTriangleFilled(.(x - 5, top.y + 3), .(x + 5, top.y + 3), .(x, top.y + 14),
				i == mSkelEvent ? Color(1, 0.82f, 0.2f, 1) : Color(0.95f, 0.55f, 0.3f, 1));
			ImGui.DrawText(.(x + 7, top.y + 1), .(0.95f, 0.75f, 0.55f, 0.8f), clip.events[i].name);
		}
		for (let time in times)
			Skeleton2DDiamond(X(time), top.y + cSkelRowHeight * 1.5f, 4, .(0.6f, 0.63f, 0.7f, 1));
		let moving = mSkelKeyDrag == .Move;
		let copying = moving && ImGui.IsKeyDown(ImGui.Key.LeftAlt);
		for (int row = cTracks; row < rows; row++)
		{
			let mid = top.y + (row + 0.5f) * cSkelRowHeight;
			let track = clip.tracks[row - cTracks];
			for (int i < track.keys.Count)
			{
				let key = track.keys[i];
				let selected = s.IsSelected(track.kind, track.name, key.time);
				// A held value shows as a bar to the next key.
				if (key.curve == .Stepped && i + 1 < track.keys.Count)
					ImGui.DrawLine(.(X(key.time), mid), .(X(track.keys[i + 1].time), mid), .(0.5f, 0.5f, 0.55f, 0.8f), 2);
				let picked = selected && !copying;
				let rest = key.curve == .Bezier ? Color(0.45f, 0.85f, 1, 1) : Color(0.85f, 0.87f, 0.92f, 1);
				if (!selected || !moving || copying) Skeleton2DDiamond(X(key.time), mid, 5, picked ? Color(1, 0.82f, 0.2f, 1) : rest);
				if (selected && moving) Skeleton2DDiamond(X(key.time + mSkelKeyShift), mid, 5, copying ? Color(0.5f, 1, 0.6f, 1) : Color(1, 0.82f, 0.2f, 1));
			}
		}
		ImGui.PopClipRect();
		ImGui.DrawText(.(origin.x + 2, top.y + 1), .(0.8f, 0.8f, 0.6f, 1), "events");
		ImGui.DrawText(.(origin.x + 2, top.y + cSkelRowHeight + 1), .(0.7f, 0.72f, 0.78f, 1), clip.tracks.IsEmpty ? "no keys yet" : "all keys");
		for (int row = cTracks; row < rows; row++)
		{
			let track = clip.tracks[row - cTracks];
			let y = top.y + row * cSkelRowHeight;
			let picked = ((track.kind == .Position || track.kind == .Rotation || track.kind == .Scale) && track.name == mSkelBone);
			ImGui.PushClipRect(.(origin.x, y), .(left - 8, y + cSkelRowHeight));
			ImGui.DrawText(.(origin.x + 2, y + 1), picked ? Color(1, 0.85f, 0.35f, 1) : Color(0.82f, 0.82f, 0.86f, 1),
				Skeleton2DTrackLabel(track, .. scope .()));
			ImGui.PopClipRect();
		}

		if (mSkelKeyDrag == .Box)
		{
			let low = ImGui.Vec2(Math.Min(mouse.x, mSkelKeyPress.x), Math.Min(mouse.y, mSkelKeyPress.y));
			let high = ImGui.Vec2(Math.Max(mouse.x, mSkelKeyPress.x), Math.Max(mouse.y, mSkelKeyPress.y));
			ImGui.DrawRectFilled(low, high, .(0.4f, 0.6f, 1, 0.15f));
			ImGui.DrawRect(low, high, .(0.4f, 0.6f, 1, 0.8f));
			if (!ImGui.IsMouseDown(0))
			{
				for (int row = cTracks; row < rows; row++)
				{
					let mid = top.y + (row + 0.5f) * cSkelRowHeight;
					if (mid < low.y || mid > high.y) continue;
					let track = clip.tracks[row - cTracks];
					for (let key in track.keys)
						if (X(key.time) >= low.x && X(key.time) <= high.x)
							s.SelectKey(track.kind, track.name, key.time, true, error);
				}
				mSkelKeyDrag = .None;
			}
		}
		else if ((mSkelKeyDrag == .Press || moving) && !ImGui.IsMouseDown(0))
		{
			if (moving && mSkelKeyShift != 0)
				Skeleton2DResult(s.ShiftSelected(mSkelKeyShift, error, copying), error);
			mSkelKeyDrag = .None;
		}

		if (ImGui.BeginPopup("skelkeymenu"))
		{
			let keys = !s.selection.IsEmpty;
			if (ImGui.MenuItem("Linear", null, false, keys)) Skeleton2DResult(s.SetCurve(.Linear, 0, 0, 0, 0, error), error);
			if (ImGui.MenuItem("Stepped", null, false, keys)) Skeleton2DResult(s.SetCurve(.Stepped, 0, 0, 0, 0, error), error);
			if (ImGui.MenuItem("Bezier", null, false, keys)) Skeleton2DResult(s.SetCurve(.Bezier, 0.25f, 0, 0.75f, 1, error), error);
			ImGui.Separator();
			if (ImGui.MenuItem("Copy", "Ctrl+C", false, keys)) CopySkeleton2D(s, true);
			if (ImGui.MenuItem("Cut", "Ctrl+X", false, keys))
			{
				mSkelCopiedPose = false;
				Skeleton2DResult(s.Cut(error), error);
			}
			if (ImGui.MenuItem("Paste at Playhead", "Ctrl+V", false, s.ClipboardCount > 0))
				Skeleton2DResult(s.Paste(s.Time, error), error);
			if (ImGui.MenuItem("Delete", "Delete", false, keys || mSkelEvent >= 0)) DeleteSkeleton2DKeys(s);
			ImGui.Separator();
			if (ImGui.MenuItem("Remove Track", null, false, !mSkelMenuTrack.IsEmpty))
				Skeleton2DResult(s.RemoveTrack(mSkelMenuKind, mSkelMenuKind == .Order ? "" : (StringView)mSkelMenuTrack, error), error);
			ImGui.EndPopup();
		}

		let head = X(Math.Clamp(s.Time, 0, clip.length));
		let seen = head >= left - 7 && head <= left + across + 7;
		if (seen) ImGui.DrawLine(.(head, top.y), .(head, Math.Max(bottom, top.y + rows * cSkelRowHeight)), .(1, 0.35f, 0.3f, 0.9f), 1.5f);
		ImGui.EndChild();
		if (seen) ImGui.DrawTriangleFilled(.(head - 5, origin.y), .(head + 5, origin.y), .(head, origin.y + 10), .(1, 0.35f, 0.3f, 1));
	}

	void AddSkeleton2DEvent(Motion2DEditorSession s)
	{
		let error = scope String();
		if (!Skeleton2DResult(s.AddEvent(s.Time, "event", 0, error), error)) return;
		mSkelEvent = (int32)s.motion.events.Count - 1;
		mSkelEventRevision = -1;
	}

	// ---- curve, value and events ----

	void DrawSkeleton2DCurvePanel(Motion2DEditorSession s)
	{
		let error = scope String();
		if (Skeleton2DSelectedKey(s, let track, let key))
		{
			ImGui.Text(scope String()..AppendF("{} at {:0.###}s{}", Skeleton2DTrackLabel(track, .. scope .()), key.time,
				s.selection.Count > 1 ? scope $"  (+{s.selection.Count - 1} keys)" : ""));
			if (track.kind == .Attachment)
				ImGui.TextDisabled(key.attachment.IsEmpty ? "Shows nothing." : scope $"Shows {key.attachment}.");
			else if (track.kind == .Order)
				ImGui.TextDisabled(scope $"Moves {key.moves.Count} slot(s).");
			else
				DrawSkeleton2DKeyValue(s, track, key);
		}
		else
			ImGui.TextDisabled("Click a key to edit its curve and value.");

		ImGui.SeparatorText("Events");
		if (ImGui.SmallButton("Add at Playhead")) AddSkeleton2DEvent(s);
		for (int32 i < (int32)mSkelClip.events.Count)
		{
			let event = mSkelClip.events[i];
			if (ImGui.Selectable(scope String()..AppendF("{:0.###}s  {}  {}##event{}", event.time, event.name, event.value, i), mSkelEvent == i))
			{
				mSkelEvent = i;
				mSkelEventRevision = -1;
			}
		}
		if (mSkelEvent < 0 || mSkelEvent >= mSkelClip.events.Count) return;
		let event = mSkelClip.events[mSkelEvent];
		if (mSkelEventRevision != mSkelClipRevision && !ImGui.IsAnyItemActive())
		{
			mSkelEventRevision = mSkelClipRevision;
			mSkelEventName.Set(event.name);
		}
		ImGui.PushItemWidth(-60);
		if (ImGui.InputText("Name##event", mSkelEventName, ImGui.InputFlags.EnterReturnsTrue))
			Skeleton2DResult(s.SetEvent(mSkelEvent, event.time, mSkelEventName, event.value, error), error);
		float time = event.time;
		var changed = ImGui.DragFloat("Time##event", ref time, 0.01f, 0, mSkelClip.length);
		Skeleton2DGesture(false);
		if (changed) Skeleton2DResult(s.SetEvent(mSkelEvent, SnapSkeleton2D(time, mSkelClip.length), event.name, event.value, error), error);
		Skeleton2DGestureEnd(false);
		float value = event.value;
		changed = ImGui.DragFloat("Value##event", ref value, 0.1f);
		Skeleton2DGesture(false);
		if (changed) Skeleton2DResult(s.SetEvent(mSkelEvent, event.time, event.name, value, error), error);
		Skeleton2DGestureEnd(false);
		ImGui.PopItemWidth();
		if (ImGui.SmallButton("Remove Event") && Skeleton2DResult(s.RemoveEvent(mSkelEvent, error), error))
			mSkelEvent = -1;
	}

	void DrawSkeleton2DKeyValue(Motion2DEditorSession s, Motion2DTrack track, Motion2DKey key)
	{
		let error = scope String();
		if (ImGui.RadioButton("Linear", key.curve == .Linear)) Skeleton2DResult(s.SetCurve(.Linear, 0, 0, 0, 0, error), error);
		ImGui.SameLine();
		if (ImGui.RadioButton("Stepped", key.curve == .Stepped)) Skeleton2DResult(s.SetCurve(.Stepped, 0, 0, 0, 0, error), error);
		ImGui.SameLine();
		if (ImGui.RadioButton("Bezier", key.curve == .Bezier)) Skeleton2DResult(s.SetCurve(.Bezier, 0.25f, 0, 0.75f, 1, error), error);

		let single = track.kind == .Rotation || track.kind == .Weight;
		float[2] value = .(key.value.x, key.value.y);
		ImGui.SetNextItemWidth(-60);
		bool changed;
		if (single) changed = ImGui.DragFloat("Value##key", ref value[0], track.kind == .Weight ? 0.01f : 0.5f);
		else changed = ImGui.DragFloat2("Value##key", &value, track.kind == .Scale ? 0.01f : 0.5f);
		Skeleton2DGesture(false);
		if (changed) Skeleton2DResult(s.SetValue(.(value[0], value[1]), error), error);
		Skeleton2DGestureEnd(false);

		let width = Math.Max(ImGui.GetContentRegionAvail().x - 4, 100);
		if (key.curve == .Bezier)
			DrawSkeleton2DEasing(s, key, width);

		// The track over the whole motion: x orange, y blue.
		let origin = ImGui.GetCursorScreenPos();
		let size = ImGui.Vec2(width, 70);
		ImGui.Dummy(size);
		ImGui.DrawRectFilled(origin, .(origin.x + size.x, origin.y + size.y), .(0.1f, 0.1f, 0.11f, 1));
		const int cSteps = 96;
		Vector2[cSteps + 1] samples = ?;
		float low = float.MaxValue, high = float.MinValue;
		for (int i <= cSteps)
		{
			samples[i] = track.Sample(mSkelClip.length * i / cSteps);
			low = Math.Min(low, single ? samples[i].x : Math.Min(samples[i].x, samples[i].y));
			high = Math.Max(high, single ? samples[i].x : Math.Max(samples[i].x, samples[i].y));
		}
		if (high - low < 0.001f)
		{
			low -= 1;
			high += 1;
		}
		ImGui.Vec2 At(float time, float v) => .(origin.x + time / mSkelClip.length * size.x,
			origin.y + size.y - 4 - (v - low) / (high - low) * (size.y - 8));
		for (int i < cSteps)
		{
			let a = mSkelClip.length * i / cSteps, b = mSkelClip.length * (i + 1) / cSteps;
			ImGui.DrawLine(At(a, samples[i].x), At(b, samples[i + 1].x), .(1, 0.65f, 0.3f, 1), 1.5f);
			if (!single) ImGui.DrawLine(At(a, samples[i].y), At(b, samples[i + 1].y), .(0.4f, 0.7f, 1, 1), 1.5f);
		}
		for (let each in track.keys)
		{
			ImGui.DrawCircleFilled(At(each.time, each.value.x), 2.5f, .(1, 0.65f, 0.3f, 1));
			if (!single) ImGui.DrawCircleFilled(At(each.time, each.value.y), 2.5f, .(0.4f, 0.7f, 1, 1));
		}
		let head = At(s.Time, low).x;
		ImGui.DrawLine(.(head, origin.y), .(head, origin.y + size.y), .(1, 0.35f, 0.3f, 0.8f));
		ImGui.DrawText(.(origin.x + 3, origin.y + 1), .(0.65f, 0.65f, 0.7f, 1), scope String()..AppendF("{:0.##}", high));
	}

	/// The easing to the next key, its two control points dragged as one undo step.
	void DrawSkeleton2DEasing(Motion2DEditorSession s, Motion2DKey key, float width)
	{
		let origin = ImGui.GetCursorScreenPos();
		let size = ImGui.Vec2(width, 110);
		ImGui.InvisibleButton("skeleasing", size);
		let hovered = ImGui.IsItemHovered();
		// Share of the way to the next key across, share of the change upward, with room to overshoot.
		ImGui.Vec2 At(float x, float y) => .(origin.x + 8 + x * (size.x - 16), origin.y + size.y - (y + 0.5f) / 2 * size.y);
		let first = At(key.x1, key.y1), second = At(key.x2, key.y2);
		let mouse = ImGui.GetMousePos();
		float Away(ImGui.Vec2 p) => Math.Abs(p.x - mouse.x) + Math.Abs(p.y - mouse.y);
		if (hovered && mSkelHandle == 0 && ImGui.IsMouseClicked(0) && Math.Min(Away(first), Away(second)) < 14)
		{
			mSkelHandle = Away(first) <= Away(second) ? 1 : 2;
			s.BeginGesture();
		}
		if (mSkelHandle != 0)
		{
			if (ImGui.IsMouseDown(0))
			{
				let x = Math.Clamp((mouse.x - origin.x - 8) / (size.x - 16), 0, 1);
				let y = Math.Clamp((origin.y + size.y - mouse.y) / size.y * 2 - 0.5f, -0.5f, 1.5f);
				let x1 = mSkelHandle == 1 ? x : key.x1, y1 = mSkelHandle == 1 ? y : key.y1;
				let x2 = mSkelHandle == 2 ? x : key.x2, y2 = mSkelHandle == 2 ? y : key.y2;
				if (x1 != key.x1 || y1 != key.y1 || x2 != key.x2 || y2 != key.y2)
				{
					let error = scope String();
					Skeleton2DResult(s.SetCurve(.Bezier, x1, y1, x2, y2, error), error);
				}
			}
			else
			{
				s.EndGesture();
				mSkelHandle = 0;
			}
		}
		ImGui.DrawRectFilled(origin, .(origin.x + size.x, origin.y + size.y), .(0.1f, 0.1f, 0.11f, 1));
		ImGui.DrawRect(At(0, 1), At(1, 0), .(0.3f, 0.3f, 0.34f, 1));
		var from = At(0, 0);
		for (int i = 1; i <= 48; i++)
		{
			let x = i / 48.0f;
			let to = At(x, key.Ease(x));
			ImGui.DrawLine(from, to, .(0.45f, 0.85f, 1, 1), 1.5f);
			from = to;
		}
		ImGui.DrawLine(At(0, 0), first, .(1, 0.82f, 0.2f, 0.7f));
		ImGui.DrawLine(At(1, 1), second, .(1, 0.82f, 0.2f, 0.7f));
		ImGui.DrawCircleFilled(first, 4.5f, .(1, 0.82f, 0.2f, 1));
		ImGui.DrawCircleFilled(second, 4.5f, .(1, 0.82f, 0.2f, 1));
	}
}
