using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The keyframe timeline of the 2D Rigging tab (D11a): transport, a row of keys for each track of the open
/// `.tmotion2d`, and beside it the picked keys' curve and value and the motion's events.
extension EditorApp
{
	enum Skeleton2DKeyDrag { None, Press, Move, Box }

	const float cSkelLabelWidth = 150, cSkelRowHeight = 18;

	/// Keys made by scrubbing and dragging fall on whole frames of this rate; 0 leaves them where the pointer is.
	int32 mSkelSnap = 30;
	Skeleton2DKeyDrag mSkelKeyDrag;
	ImGui.Vec2 mSkelKeyPress;
	/// Where the key being dragged was, so it lands on a whole frame.
	float mSkelKeyFrom, mSkelKeyShift;
	bool mSkelScrubbing;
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
		if (ImGui.Button(s.IsPlaying ? "Pause###skelplay" : "Play###skelplay", .(52, 0)))
		{
			if (s.IsPlaying) s.Pause();
			else Skeleton2DResult(s.Play(error), error);
		}
		ImGui.SameLine();
		if (ImGui.Button("Rewind")) s.Rewind();
		ImGui.SameLine();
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
		ImGui.DragInt("Snap fps", ref mSkelSnap, 1, 0, 240);
		if (s.FiredCount > 0)
		{
			ImGui.SameLine();
			ImGui.TextDisabled(scope String()..AppendF("events {}: {}", s.FiredCount, s.fired.IsEmpty ? "" : (StringView)s.fired.Back));
		}
	}

	void DrawSkeleton2DKeys(Motion2DEditorSession s)
	{
		let clip = mSkelClip;
		let origin = ImGui.GetCursorScreenPos();
		let width = ImGui.GetContentRegionAvail().x;
		let left = origin.x + cSkelLabelWidth;
		let span = Math.Max(width - cSkelLabelWidth - 22, 40);
		float X(float time) => left + time / clip.length * span;
		float Time(float x) => (x - left) / span * clip.length;

		// The ruler: drag it to move the playhead.
		ImGui.InvisibleButton("skelruler", .(width, cSkelRowHeight));
		let mouse = ImGui.GetMousePos();
		if (ImGui.IsItemHovered() && ImGui.IsMouseClicked(0) && mouse.x >= left - 6) mSkelScrubbing = true;
		if (mSkelScrubbing)
		{
			s.Scrub(SnapSkeleton2D(Time(mouse.x), clip.length));
			mSkelScrubbing = ImGui.IsMouseDown(0);
		}
		ImGui.DrawRectFilled(.(left - 6, origin.y), .(left + span + 6, origin.y + cSkelRowHeight), .(0.18f, 0.18f, 0.2f, 1));
		float step = 3600;
		for (let candidate in float[?](0.01f, 0.02f, 0.05f, 0.1f, 0.2f, 0.25f, 0.5f, 1, 2, 5, 10, 30, 60, 300, 600))
			if (candidate / clip.length * span >= 46)
			{
				step = candidate;
				break;
			}
		for (int i = 0; i * step <= clip.length + 0.0001f && i < 1000; i++)
		{
			let x = X(i * step);
			ImGui.DrawLine(.(x, origin.y + 11), .(x, origin.y + cSkelRowHeight), .(0.6f, 0.6f, 0.65f, 1));
			ImGui.DrawText(.(x + 2, origin.y), .(0.75f, 0.75f, 0.8f, 1), scope String()..AppendF("{:0.##}", i * step));
		}
		ImGui.DrawText(.(origin.x + 2, origin.y + 1), .(0.75f, 0.75f, 0.8f, 1), "seconds");

		ImGui.BeginChild("skelrows", .(width, 0));
		let top = ImGui.GetCursorScreenPos();
		let rows = clip.tracks.Count + 1;
		ImGui.InvisibleButton("skelrowarea", .(Math.Max(width - 14, 10), Math.Max(rows * cSkelRowHeight, ImGui.GetContentRegionAvail().y)));
		let hovered = ImGui.IsItemHovered();
		let over = (int)Math.Floor((mouse.y - top.y) / cSkelRowHeight);

		// The key under the pointer.
		Motion2DTrack hitTrack = null;
		Motion2DKey hitKey = null;
		int32 hitEvent = -1;
		if (hovered && mouse.x >= left - 7)
		{
			if (over == 0)
			{
				for (int32 i < (int32)clip.events.Count)
					if (Math.Abs(mouse.x - X(clip.events[i].time)) <= 6) hitEvent = i;
			}
			else if (over > 0 && over < rows)
			{
				let track = clip.tracks[over - 1];
				for (let key in track.keys)
					if (Math.Abs(mouse.x - X(key.time)) <= 6)
					{
						hitTrack = track;
						hitKey = key;
					}
			}
		}

		let control = ImGui.IsKeyDown(ImGui.Key.LeftCtrl);
		let error = scope String();
		if (hovered && ImGui.IsMouseClicked(0))
		{
			if (mouse.x < left - 7)
			{
				// A row's name picks what it animates.
				if (over > 0 && over < rows)
				{
					let track = clip.tracks[over - 1];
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
				mSkelEvent = hitEvent;
				mSkelEventRevision = -1;
				s.Scrub(clip.events[hitEvent].time);
			}
			else if (hitKey != null)
			{
				if (control)
					s.SelectKey(hitTrack.kind, hitTrack.name, hitKey.time, true, error);
				else if (!s.IsSelected(hitTrack.kind, hitTrack.name, hitKey.time))
					s.SelectKey(hitTrack.kind, hitTrack.name, hitKey.time, false, error);
				mSkelKeyDrag = .Press;
				mSkelKeyPress = mouse;
				mSkelKeyFrom = hitKey.time;
				mSkelKeyShift = 0;
			}
			else
			{
				if (!control) s.ClearSelection();
				mSkelKeyDrag = .Box;
				mSkelKeyPress = mouse;
			}
		}
		if (hovered && ImGui.IsMouseClicked(1))
		{
			if (hitKey != null && !s.IsSelected(hitTrack.kind, hitTrack.name, hitKey.time))
				s.SelectKey(hitTrack.kind, hitTrack.name, hitKey.time, false, error);
			mSkelMenuTrack.Clear();
			if (over > 0 && over < rows)
			{
				mSkelMenuKind = clip.tracks[over - 1].kind;
				mSkelMenuTrack.Set(clip.tracks[over - 1].name);
				if (mSkelMenuKind == .Order) mSkelMenuTrack.Set("*");
			}
			ImGui.OpenPopup("skelkeymenu");
		}

		if (mSkelKeyDrag == .Press && Math.Abs(mouse.x - mSkelKeyPress.x) > 3)
			mSkelKeyDrag = .Move;
		if (mSkelKeyDrag == .Move)
			mSkelKeyShift = SnapSkeleton2D(mSkelKeyFrom + (mouse.x - mSkelKeyPress.x) / span * clip.length, clip.length) - mSkelKeyFrom;

		for (int row < rows)
		{
			let y = top.y + row * cSkelRowHeight;
			if ((row & 1) == 0)
				ImGui.DrawRectFilled(.(origin.x, y), .(left + span + 6, y + cSkelRowHeight), .(1, 1, 1, 0.035f));
			let mid = y + cSkelRowHeight * 0.5f;
			if (row == 0)
			{
				ImGui.DrawText(.(origin.x + 2, y + 1), .(0.8f, 0.8f, 0.6f, 1), "events");
				for (int32 i < (int32)clip.events.Count)
				{
					let x = X(clip.events[i].time);
					ImGui.DrawTriangleFilled(.(x - 5, y + 3), .(x + 5, y + 3), .(x, y + 14),
						i == mSkelEvent ? Color(1, 0.82f, 0.2f, 1) : Color(0.95f, 0.55f, 0.3f, 1));
				}
				continue;
			}
			let track = clip.tracks[row - 1];
			let picked = ((track.kind == .Position || track.kind == .Rotation || track.kind == .Scale) && track.name == mSkelBone);
			ImGui.PushClipRect(.(origin.x, y), .(left - 8, y + cSkelRowHeight));
			ImGui.DrawText(.(origin.x + 2, y + 1), picked ? Color(1, 0.85f, 0.35f, 1) : Color(0.82f, 0.82f, 0.86f, 1),
				Skeleton2DTrackLabel(track, .. scope .()));
			ImGui.PopClipRect();
			for (int i < track.keys.Count)
			{
				let key = track.keys[i];
				let selected = s.IsSelected(track.kind, track.name, key.time);
				// A held value shows as a bar to the next key.
				if (key.curve == .Stepped && i + 1 < track.keys.Count)
					ImGui.DrawLine(.(X(key.time), mid), .(X(track.keys[i + 1].time), mid), .(0.5f, 0.5f, 0.55f, 0.8f), 2);
				var x = X(key.time);
				if (selected && mSkelKeyDrag == .Move)
					x = X(Math.Clamp(key.time + mSkelKeyShift, 0, clip.length));
				let color = selected ? Color(1, 0.82f, 0.2f, 1) :
					(key.curve == .Bezier ? Color(0.45f, 0.85f, 1, 1) : Color(0.85f, 0.87f, 0.92f, 1));
				ImGui.DrawQuadFilled(.(x - 5, mid), .(x, mid - 5), .(x + 5, mid), .(x, mid + 5), color);
			}
		}

		if (mSkelKeyDrag == .Box)
		{
			let low = ImGui.Vec2(Math.Min(mouse.x, mSkelKeyPress.x), Math.Min(mouse.y, mSkelKeyPress.y));
			let high = ImGui.Vec2(Math.Max(mouse.x, mSkelKeyPress.x), Math.Max(mouse.y, mSkelKeyPress.y));
			ImGui.DrawRectFilled(low, high, .(0.4f, 0.6f, 1, 0.15f));
			ImGui.DrawRect(low, high, .(0.4f, 0.6f, 1, 0.8f));
			if (!ImGui.IsMouseDown(0))
			{
				for (int row = 1; row < rows; row++)
				{
					let mid = top.y + (row + 0.5f) * cSkelRowHeight;
					if (mid < low.y || mid > high.y) continue;
					let track = clip.tracks[row - 1];
					for (let key in track.keys)
						if (X(key.time) >= low.x && X(key.time) <= high.x)
							s.SelectKey(track.kind, track.name, key.time, true, error);
				}
				mSkelKeyDrag = .None;
			}
		}
		else if (mSkelKeyDrag != .None && !ImGui.IsMouseDown(0))
		{
			if (mSkelKeyDrag == .Move && mSkelKeyShift != 0)
				Skeleton2DResult(s.ShiftSelected(mSkelKeyShift, error), error);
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
			if (ImGui.MenuItem("Delete", "Delete", false, keys)) Skeleton2DResult(s.DeleteSelected(error), error);
			ImGui.Separator();
			if (ImGui.MenuItem("Remove Track", null, false, !mSkelMenuTrack.IsEmpty))
				Skeleton2DResult(s.RemoveTrack(mSkelMenuKind, mSkelMenuKind == .Order ? "" : (StringView)mSkelMenuTrack, error), error);
			ImGui.EndPopup();
		}

		let head = X(Math.Clamp(s.Time, 0, clip.length));
		ImGui.DrawLine(.(head, top.y), .(head, top.y + Math.Max(rows * cSkelRowHeight, 40)), .(1, 0.35f, 0.3f, 0.9f), 1.5f);
		ImGui.EndChild();
		ImGui.DrawLine(.(head, origin.y), .(head, origin.y + cSkelRowHeight), .(1, 0.35f, 0.3f, 1), 2);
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
		if (ImGui.SmallButton("Add at Playhead") &&
			Skeleton2DResult(s.AddEvent(s.Time, "event", 0, error), error))
		{
			mSkelEvent = (int32)s.motion.events.Count - 1;
			mSkelEventRevision = -1;
		}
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
