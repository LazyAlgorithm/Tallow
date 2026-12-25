using System;
using System.IO;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// Rig mode's picture and weight tools on the 2D Rigging tab's stage: pictures dropped from the Project panel, moved,
/// turned and sized by handles, and bone weights painted with a brush.
extension EditorApp
{
	enum Skeleton2DArtHandle { None, Inside, Turn, Corner }

	Skeleton2DArtHandle mSkelArtHandle;
	/// The corner dragged: 0 or 1 across and up the picture.
	Vector2 mSkelArtCorner;
	// The region and its bone as the drag began.
	Rig2DTransform mSkelArtAt;
	Vector2 mSkelArtSize, mSkelArtPivot;
	Affine2 mSkelArtBone;

	/// Screen pixels.
	float mSkelBrush = 80;
	float mSkelBrushStrength = 0.35f;
	Rig2DPaint mSkelPaint;
	/// How far the stroke has taken each vertex.
	List<float> mSkelStroke = new .() ~ delete _;
	Rig2DPaint mSkelStrokePaint;
	Vector2 mSkelStrokeAt;

	static void Skeleton2DPictureSize(StringView picture, out Vector2 size)
	{
		let frame = scope Animation2DFrame();
		frame.image.Set(picture);
		let look = scope Animation2DLook();
		size = look.Resolve(frame) ? .(look.rect.width, look.rect.height) : .(0, 0);
	}

	/// Puts a picture on the picked bone, at its own size, and picks it for the picture tool.
	void AddSkeleton2DPicture(Rig2DEditorSession s, StringView picture, Vector2 at)
	{
		Skeleton2DPictureSize(picture, let size);
		let name = scope String();
		let error = scope String();
		if (size.x <= 0) error.Set(scope $"Could not read the picture {picture}.");
		if (!Skeleton2DResult(size.x > 0 && s.AddPicture(picture, mSkelBone, at, size, name, error), error)) return;
		mSkelSlot.Set(name);
		mSkelAttachment.Set(name);
		mSkelVertices.Clear();
		mSkelTool = .Art;
	}

	/// The middle of the picked bone at setup.
	Vector2 Skeleton2DBoneMiddle(Rig2DEditorSession s)
	{
		let bone = s.Rig.FindBone(mSkelBone);
		if (bone < 0 || !s.Evaluate(mSkelGhostPose, false)) return .(0, 0);
		return mSkelGhostPose.world[bone].Point(.(s.Rig.bones[bone].length * 0.5f, 0));
	}

	/// The picked slot's picked attachment in the edited skin.
	Rig2DDocAttachment Skeleton2DEdited(Rig2DEditorSession s) => s.doc.FindSkin(s.SkinName)?.Find(mSkelSlot, mSkelAttachment);

	// ---- pictures ----

	static Vector2 Skeleton2DArtPoint(Affine2 place, Vector2 size, Vector2 pivot, Vector2 share) =>
		place.Point(.((share.x - pivot.x) * size.x, (share.y - pivot.y) * size.y));

	/// Where the picture's turning handle stands on screen.
	ImGui.Vec2 Skeleton2DTurnHandle(Affine2 place, Rig2DDocAttachment region)
	{
		let top = Skeleton2DScreen(Skeleton2DArtPoint(place, region.size, region.pivot, .(0.5f, 1)));
		let middle = Skeleton2DScreen(Skeleton2DArtPoint(place, region.size, region.pivot, .(0.5f, 0.5f)));
		let dx = top.x - middle.x, dy = top.y - middle.y;
		let length = Math.Max(Math.Sqrt(dx * dx + dy * dy), 0.001f);
		return .(top.x + dx / length * 24, top.y + dy / length * 24);
	}

	bool Skeleton2DArtPlace(Rig2DEditorSession s, Rig2DDocAttachment region, out Affine2 bone, out Affine2 place)
	{
		bone = place = .();
		let on = s.Rig.FindBone(s.doc.FindSlot(region.slot).bone);
		if (on < 0 || !s.Evaluate(mSkelGhostPose, false)) return false;
		bone = mSkelGhostPose.world[on];
		place = bone.Multiply(Affine2.FromPose(region.at));
		return true;
	}

	void UpdateSkeleton2DArt(Rig2DEditorSession s, bool hovered)
	{
		let mouse = ImGui.GetMousePos();
		let point = Skeleton2DPoint(mouse);
		let error = scope String();
		if (mSkelDrag == .None)
		{
			if (!hovered || !ImGui.IsMouseClicked(0)) return;
			mSkelPress = mouse;
			mSkelDragged = false;
			mSkelArtHandle = .None;
			bool Near(ImGui.Vec2 at) => Math.Abs(at.x - mouse.x) < 8 && Math.Abs(at.y - mouse.y) < 8;
			var region = Skeleton2DEdited(s);
			if (region != null && !region.isMesh && Skeleton2DArtPlace(s, region, ?, let place))
			{
				if (Near(Skeleton2DTurnHandle(place, region))) mSkelArtHandle = .Turn;
				for (let corner in Vector2[4](.(0, 0), .(1, 0), .(1, 1), .(0, 1)))
					if (Near(Skeleton2DScreen(Skeleton2DArtPoint(place, region.size, region.pivot, corner))))
					{
						mSkelArtHandle = .Corner;
						mSkelArtCorner = corner;
					}
			}
			if (mSkelArtHandle == .None)
			{
				let slot = s.PickSlot(point);
				if (slot < 0)
				{
					mSkelSlot.Clear();
					mSkelAttachment.Clear();
					return;
				}
				SelectSkeleton2DSlot(s.Rig.slots[slot].name);
				region = Skeleton2DEdited(s);
				if (region == null || region.isMesh) return;
				mSkelArtHandle = .Inside;
			}
			if (!Skeleton2DArtPlace(s, region, out mSkelArtBone, ?)) return;
			mSkelArtAt = region.at;
			mSkelArtSize = region.size;
			mSkelArtPivot = region.pivot;
			mSkelGrab = point;
			mSkelDrag = .Art;
			return;
		}
		if (!ImGui.IsMouseDown(0))
		{
			s.EndGesture();
			mSkelDrag = .None;
			return;
		}
		if (!mSkelDragged && Math.Abs(mouse.x - mSkelPress.x) + Math.Abs(mouse.y - mSkelPress.y) <= 3) return;
		if (!mSkelDragged) s.BeginGesture();
		mSkelDragged = true;
		if (!mSkelArtBone.TryInvert(let toBone)) return;
		let from = toBone.Point(mSkelGrab), to = toBone.Point(point);
		let shift = ImGui.IsKeyDown(ImGui.Key.LeftShift);
		var at = mSkelArtAt;
		switch (mSkelArtHandle)
		{
		case .Turn:
			let turned = Math.Atan2(to.y - at.y, to.x - at.x) - Math.Atan2(from.y - at.y, from.x - at.x);
			at.rotation = Rig2DPose.Wrap(at.rotation + turned * (180 / Math.PI_f));
			if (shift) at.rotation = (float)Math.Round(at.rotation / 15) * 15;
			at.rotation = (float)Math.Round(at.rotation * 100) / 100;
			Skeleton2DResult(s.SetRegionPlace(mSkelSlot, mSkelAttachment, at, error), error);
		case .Corner:
			// Sizes about the pivot, in proportion unless Shift is held.
			if (!Affine2.FromPose(at).TryInvert(let toRegion)) return;
			let local = toRegion.Point(to);
			let acrossBy = mSkelArtCorner.x - mSkelArtPivot.x, upBy = mSkelArtCorner.y - mSkelArtPivot.y;
			var across = Math.Abs(acrossBy) > 0.01f ? local.x / (acrossBy * mSkelArtSize.x) : 1;
			var up = Math.Abs(upBy) > 0.01f ? local.y / (upBy * mSkelArtSize.y) : 1;
			if (!shift) across = up = Math.Max(across, up);
			let size = Vector2(Math.Max((float)Math.Round(mSkelArtSize.x * across * 10) / 10, 1), Math.Max((float)Math.Round(mSkelArtSize.y * up * 10) / 10, 1));
			Skeleton2DResult(s.SetRegionSize(mSkelSlot, mSkelAttachment, size, error), error);
		default:
			at.x = (float)Math.Round((at.x + to.x - from.x) * 100) / 100;
			at.y = (float)Math.Round((at.y + to.y - from.y) * 100) / 100;
			Skeleton2DResult(s.SetRegionPlace(mSkelSlot, mSkelAttachment, at, error), error);
		}
	}

	void DrawSkeleton2DArtHandles(Rig2DEditorSession s)
	{
		let region = Skeleton2DEdited(s);
		if (region == null || region.isMesh) return;
		if (!Skeleton2DArtPlace(s, region, ?, let place)) return;
		let color = Color(0.4f, 0.8f, 1, 1);
		Vector2[4] corners = .(.(0, 0), .(1, 0), .(1, 1), .(0, 1));
		for (int i < 4)
		{
			let a = Skeleton2DScreen(Skeleton2DArtPoint(place, region.size, region.pivot, corners[i]));
			ImGui.DrawLine(a, Skeleton2DScreen(Skeleton2DArtPoint(place, region.size, region.pivot, corners[(i + 1) % 4])), color, 1.5f);
			ImGui.DrawRectFilled(.(a.x - 4, a.y - 4), .(a.x + 4, a.y + 4), .(1, 1, 1, 1));
			ImGui.DrawRect(.(a.x - 4, a.y - 4), .(a.x + 4, a.y + 4), color);
		}
		let turn = Skeleton2DTurnHandle(place, region);
		ImGui.DrawLine(Skeleton2DScreen(Skeleton2DArtPoint(place, region.size, region.pivot, .(0.5f, 1))), turn, color, 1.5f);
		ImGui.DrawCircleFilled(turn, 5, .(1, 1, 1, 1));
		ImGui.DrawCircle(turn, 5, color, 1.5f);
	}

	// ---- weights ----

	/// The bone's share of a vertex, which follows the slot's bone when it has no weights.
	float Skeleton2DShare(Rig2DEditorSession s, Rig2DDocVertex vertex)
	{
		if (vertex.weights.IsEmpty) return s.doc.FindSlot(mSkelSlot).bone == mSkelBone ? 1 : 0;
		float total = 0, own = 0;
		for (let weight in vertex.weights)
		{
			total += weight.weight;
			if (weight.bone == mSkelBone) own = weight.weight;
		}
		return total > 0 ? own / total : 0;
	}

	/// Blue for none of the bone, through green, to red for all of it.
	static Color Skeleton2DHeat(float share, float alpha) => .(Math.Clamp(share * 2 - 0.5f, 0, 1), Math.Clamp(1.4f - Math.Abs(share * 2 - 1) * 1.4f, 0, 1),
		Math.Clamp(1 - share * 2, 0, 1), alpha);

	void UpdateSkeleton2DPaint(Rig2DEditorSession s, bool hovered)
	{
		let point = Skeleton2DPoint(ImGui.GetMousePos());
		var mesh = Skeleton2DEdited(s);
		if (mSkelDrag == .None)
		{
			if (!hovered || !ImGui.IsMouseClicked(0)) return;
			// Alt picks the bone to paint, as clicking it in the list does.
			let bone = ImGui.IsKeyDown(ImGui.Key.LeftAlt) ? s.PickBone(point, 14 / mSkelZoom) : -1;
			if (ImGui.IsKeyDown(ImGui.Key.LeftAlt))
			{
				if (bone >= 0) mSkelBone.Set(s.Rig.bones[bone].name);
				return;
			}
			if (mesh == null || !mesh.isMesh)
			{
				let slot = s.PickSlot(point);
				if (slot >= 0) SelectSkeleton2DSlot(s.Rig.slots[slot].name);
				mesh = Skeleton2DEdited(s);
				if (mesh == null || !mesh.isMesh)
				{
					mSkelMessage.Set("Weights belong to a mesh: pick a picture and press Turn into Grid Mesh.");
					return;
				}
			}
			mSkelStroke.Clear();
			for (int i < mesh.vertices.Count) mSkelStroke.Add(0);
			mSkelStrokePaint = ImGui.IsKeyDown(ImGui.Key.LeftCtrl) ? .Subtract : (ImGui.IsKeyDown(ImGui.Key.LeftShift) ? .Smooth : mSkelPaint);
			mSkelDrag = .Paint;
			s.BeginGesture();
		}
		else if (!ImGui.IsMouseDown(0) || mesh == null || mesh.vertices.Count != mSkelStroke.Count)
		{
			s.EndGesture();
			mSkelDrag = .None;
			return;
		}
		else if ((point - mSkelStrokeAt).Length * mSkelZoom < mSkelBrush * 0.12f) return;
		mSkelStrokeAt = point;
		bool touched = false;
		for (int i < mesh.vertices.Count)
		{
			let away = (mesh.vertices[i].position - point).Length * mSkelZoom / mSkelBrush;
			if (away >= 1) continue;
			let falloff = (1 - away * away) * (1 - away * away);
			mSkelStroke[i] = 1 - (1 - mSkelStroke[i]) * (1 - mSkelBrushStrength * falloff);
			touched = true;
		}
		let error = scope String();
		if (touched) Skeleton2DResult(s.PaintWeights(mSkelSlot, mSkelAttachment, mSkelBone, mSkelStroke, mSkelStrokePaint, error), error);
	}

	void DrawSkeleton2DHeat(Rig2DEditorSession s, bool hovered)
	{
		let mesh = Skeleton2DEdited(s);
		if (mesh != null && mesh.isMesh)
		{
			for (int i = 0; i + 2 < mesh.triangles.Count; i += 3)
			{
				let a = mesh.vertices[mesh.triangles[i]], b = mesh.vertices[mesh.triangles[i + 1]], c = mesh.vertices[mesh.triangles[i + 2]];
				let share = (Skeleton2DShare(s, a) + Skeleton2DShare(s, b) + Skeleton2DShare(s, c)) / 3;
				ImGui.DrawTriangleFilled(Skeleton2DScreen(a.position), Skeleton2DScreen(b.position), Skeleton2DScreen(c.position), Skeleton2DHeat(share, 0.55f));
			}
			for (let vertex in mesh.vertices)
				ImGui.DrawCircleFilled(Skeleton2DScreen(vertex.position), 3.5f, Skeleton2DHeat(Skeleton2DShare(s, vertex), 1));
		}
		if (hovered || mSkelDrag == .Paint)
			ImGui.DrawCircle(ImGui.GetMousePos(), mSkelBrush, .(1, 1, 1, 0.8f), 1.5f);
	}

	void DrawSkeleton2DBrushOptions()
	{
		ImGui.SameLine(0, 14);
		static char8*[3] modes = .("Add", "Subtract", "Smooth");
		for (int i < 3)
		{
			if (ToolButton(modes[i], (int)mSkelPaint == i)) mSkelPaint = (Rig2DPaint)i;
			if (i > 0 && ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip)) ImGui.SetTooltip(i == 1 ? "Or hold Ctrl" : "Or hold Shift");
			ImGui.SameLine();
		}
		ImGui.SetNextItemWidth(84);
		ImGui.SliderFloat("##brush", ref mSkelBrush, 8, 200, "Size %.0f");
		ImGui.SameLine();
		ImGui.SetNextItemWidth(100);
		ImGui.SliderFloat("##strength", ref mSkelBrushStrength, 0.02f, 1, "Strength %.2f");
	}

	// ---- the lists ----

	/// Carries a name between rows of one of the lists. True when another was dropped on the last item.
	static bool Skeleton2DRowDrop(char8* type, StringView name, String outDropped)
	{
		if (ImGui.BeginDragDropSource())
		{
			ImGui.SetDragDropPayload(type, name.Ptr, name.Length);
			ImGui.Text(scope String(name));
			ImGui.EndDragDropSource();
		}
		bool dropped = false;
		if (ImGui.BeginDragDropTarget())
		{
			if (let payload = ImGui.AcceptDragDropPayload(type))
			{
				outDropped.Set(.((char8*)payload.data, payload.dataSize));
				dropped = outDropped != name;
			}
			ImGui.EndDragDropTarget();
		}
		return dropped;
	}

	void AddSkeleton2DChild(Rig2DEditorSession s, StringView parent)
	{
		let bone = mSkelDoc.FindBone(parent);
		if (bone == null) return;
		let name = Skeleton2DFreeName("bone", scope (candidate) => mSkelDoc.FindBone(candidate) != null, .. scope .());
		Rig2DTransform setup = .();
		setup.x = bone.length;
		let error = scope String();
		if (Skeleton2DResult(s.AddBone(name, bone.name, setup, 50, error), error)) mSkelBone.Set(name);
	}

	void RemoveSkeleton2DBone(Rig2DEditorSession s, StringView name)
	{
		let bone = mSkelDoc.FindBone(name);
		if (bone == null) return;
		let up = scope String(bone.parent);
		let error = scope String();
		if (Skeleton2DResult(s.RemoveBone(bone.name, error), error)) mSkelBone.Set(up);
	}

	void AddSkeleton2DIK(Rig2DEditorSession s, StringView bone)
	{
		let name = scope String();
		let error = scope String();
		if (!Skeleton2DResult(s.AddIK(bone, name, error), error)) return;
		mSkelConstraint.Set(name);
		mSkelMessage.Set(scope $"Added '{name}'. Drag its white cross in Pose or Animate.");
	}

	/// Deletes what the current tool works on.
	void DeleteSkeleton2DPicked(Rig2DEditorSession s)
	{
		let error = scope String();
		switch (mSkelTool)
		{
		case .Vertex:
			if (!mSkelVertices.IsEmpty && Skeleton2DResult(s.RemoveVertices(mSkelSlot, mSkelAttachment, mSkelVertices, error), error))
				mSkelVertices.Clear();
		case .Art:
			if (!mSkelSlot.IsEmpty) Skeleton2DResult(s.RemoveSlot(mSkelSlot, error), error);
		case .Weight:
		default: RemoveSkeleton2DBone(s, mSkelBone);
		}
	}

	void DrawSkeleton2DBoneRows(Rig2DEditorSession rig)
	{
		let rigMode = mSkelMode == .Rig;
		let error = scope String();
		// Commands wait until the rows are drawn: they replace the document.
		let moved = scope String(), onto = scope String(), wanted = scope String();
		int32 command = 0;
		void Bones(StringView parent, int depth)
		{
			for (let bone in mSkelDoc.bones)
			{
				if (bone.parent != parent) continue;
				if (depth > 0) ImGui.Indent(depth * 10);
				if (ImGui.Selectable(scope $"{bone.name}##bone", mSkelBone == bone.name)) mSkelBone.Set(bone.name);
				if (rigMode)
				{
					if (Skeleton2DRowDrop("BONE2D", bone.name, moved)) onto.Set(bone.name);
					if (ImGui.BeginPopupContextItem())
					{
						wanted.Set(bone.name);
						if (ImGui.MenuItem("Add Child Bone")) command = 1;
						if (ImGui.MenuItem("Add IK to Its Tip")) command = 2;
						if (ImGui.MenuItem("Make a Root", null, false, !bone.parent.IsEmpty)) command = 3;
						if (ImGui.MenuItem("Delete", "Delete")) command = 4;
						ImGui.EndPopup();
					}
				}
				if (depth > 0) ImGui.Unindent(depth * 10);
				Bones(bone.name, depth + 1);
			}
		}
		Bones("", 0);
		if (!onto.IsEmpty) Skeleton2DResult(rig.SetParent(moved, onto, mSkelKeepPlace, error), error);
		switch (command)
		{
		case 1: AddSkeleton2DChild(rig, wanted);
		case 2: AddSkeleton2DIK(rig, wanted);
		case 3: Skeleton2DResult(rig.SetParent(wanted, "", mSkelKeepPlace, error), error);
		case 4: RemoveSkeleton2DBone(rig, wanted);
		default:
		}
	}

	/// The slots as layers: the front one on top. Dragging a row changes the draw order.
	void DrawSkeleton2DSlotRows(Rig2DEditorSession rig, Motion2DEditorSession motion)
	{
		let error = scope String();
		let order = scope List<String>();
		defer { ClearAndDeleteItems!(order); }
		let posed = mSkelMode != .Rig && Skeleton2DPosable && motion.Evaluate(motion.Time, mSkelGhostPose);
		if (posed)
			for (let slot in mSkelGhostPose.order) order.Add(new String(motion.Rig.slots[slot].name));
		else
			for (let slot in mSkelDoc.slots) order.Add(new String(slot.name));
		let moved = scope String();
		int32 place = -1;
		for (int32 i = (int32)order.Count - 1; i >= 0; i--)
		{
			if (ImGui.Selectable(scope $"{order[i]}##slot", mSkelSlot == order[i])) SelectSkeleton2DSlot(order[i]);
			if (Skeleton2DRowDrop("SLOT2D", order[i], moved)) place = i;
		}
		if (place >= 0) Skeleton2DResult(posed ? motion.MoveSlot(moved, place, error) : rig.MoveSlot(moved, place, error), error);
		if (order.IsEmpty) ImGui.TextWrapped("None yet. Pick a bone and drop a picture on the stage.");
	}
}
