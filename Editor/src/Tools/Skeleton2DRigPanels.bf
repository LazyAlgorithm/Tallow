using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The inspectors of the 2D Rigging tab (D11a): the picked bone, slot, attachment, skin and constraint in rig mode, and
/// the posed values in pose and animation mode.
extension EditorApp
{
	String mSkelBoneName = new .() ~ delete _;
	String mSkelSlotName = new .() ~ delete _;
	String mSkelAttachName = new .() ~ delete _;
	String mSkelPicture = new .() ~ delete _;
	String mSkelSkinName = new .() ~ delete _;
	String mSkelConstraintName = new .() ~ delete _;
	/// What the name fields were filled from, so they follow a new pick and typing is kept.
	String mSkelFieldsFor = new .() ~ delete _;
	bool mSkelKeepPlace = true;
	bool mSkelCopySkin = true;
	int32 mSkelColumns = 2, mSkelRows = 2;
	List<String> mSkelWeightBones = new .() ~ DeleteContainerAndItems!(_);
	List<String> mSkelPoseBones = new .() ~ DeleteContainerAndItems!(_);

	static bool Skeleton2DPicked(List<String> from, StringView name)
	{
		for (let each in from)
			if (each == name) return true;
		return false;
	}

	/// A checkbox that keeps a name in a list or takes it out.
	void Skeleton2DPickName(List<String> list, StringView name)
	{
		var on = Skeleton2DPicked(list, name);
		if (!ImGui.Checkbox(scope $"{name}##pick", ref on)) return;
		if (on)
		{
			list.Add(new String(name));
			return;
		}
		for (int i = list.Count - 1; i >= 0; i--)
			if (list[i] == name)
			{
				delete list[i];
				list.RemoveAt(i);
			}
	}

	/// A combo of the rig's bones. True with `outName` set when another was picked.
	bool Skeleton2DBoneCombo(char8* label, StringView current, String outName, bool allowNone = false, StringView notUnder = default)
	{
		bool picked = false;
		if (ImGui.BeginCombo(label, scope String(current.IsEmpty ? "(none)" : current)))
		{
			if (allowNone && ImGui.Selectable("(none)", current.IsEmpty))
			{
				outName.Clear();
				picked = true;
			}
			for (let bone in mSkelDoc.bones)
			{
				bool under = false;
				if (!notUnder.IsEmpty)
					for (var at = bone; at != null; at = at.parent.IsEmpty ? null : mSkelDoc.FindBone(at.parent))
						under |= at.name == notUnder;
				if (under) continue;
				if (ImGui.Selectable(bone.name, bone.name == current))
				{
					outName.Set(bone.name);
					picked = true;
				}
			}
			ImGui.EndCombo();
		}
		return picked;
	}

	void DrawSkeleton2DRigInspector(Rig2DEditorSession s)
	{
		// Fill the name fields again when the pick or the document changed and none is being typed in.
		let key = scope $"{mSkelDocRevision}|{mSkelBone}|{mSkelSlot}|{mSkelAttachment}|{mSkelConstraint}|{s.SkinName}";
		if (key != mSkelFieldsFor && !ImGui.IsAnyItemActive())
		{
			mSkelFieldsFor.Set(key);
			mSkelBoneName.Set(mSkelBone);
			mSkelSlotName.Set(mSkelSlot);
			mSkelAttachName.Set(mSkelAttachment);
			mSkelConstraintName.Set(mSkelConstraint);
			mSkelSkinName.Set(s.SkinName);
			mSkelPicture.Clear();
			let attachment = mSkelDoc.FindSkin(s.SkinName)?.Find(mSkelSlot, mSkelAttachment);
			if (attachment != null) mSkelPicture.Set(attachment.picture);
		}
		ImGui.PushItemWidth(-92);
		if (ImGui.CollapsingHeader("Bone", ImGui.TreeFlags.DefaultOpen)) DrawSkeleton2DBonePanel(s);
		if (ImGui.CollapsingHeader("Slot", ImGui.TreeFlags.DefaultOpen)) DrawSkeleton2DSlotPanel(s);
		if (!mSkelSlot.IsEmpty && ImGui.CollapsingHeader("Attachment", ImGui.TreeFlags.DefaultOpen)) DrawSkeleton2DAttachmentPanel(s);
		if (ImGui.CollapsingHeader("Constraint")) DrawSkeleton2DConstraintPanel(s);
		if (ImGui.CollapsingHeader("Skin")) DrawSkeleton2DSkinPanel(s);
		if (ImGui.CollapsingHeader("Rig"))
		{
			float ppu = mSkelDoc.pixelsPerUnit;
			let changed = ImGui.DragFloat("Pixels/unit", ref ppu, 1, 0.001f, 100000);
			Skeleton2DGesture(true);
			if (changed) { let error = scope String(); Skeleton2DResult(s.SetPixelsPerUnit(ppu, error), error); }
			Skeleton2DGestureEnd(true);
		}
		ImGui.PopItemWidth();
	}

	void DrawSkeleton2DBonePanel(Rig2DEditorSession s)
	{
		let bone = mSkelDoc.FindBone(mSkelBone);
		if (bone == null) return;
		let error = scope String();
		if (ImGui.InputText("Name##bone", mSkelBoneName, ImGui.InputFlags.EnterReturnsTrue) &&
			Skeleton2DResult(s.RenameBone(bone.name, mSkelBoneName, error), error))
			mSkelBone.Set(mSkelBoneName);
		let parent = scope String();
		if (Skeleton2DBoneCombo("Parent", bone.parent, parent, true, bone.name))
			Skeleton2DResult(s.SetParent(bone.name, parent, mSkelKeepPlace, error), error);
		ImGui.Checkbox("Keep place when reparenting", ref mSkelKeepPlace);

		float[2] position = .(bone.setup.x, bone.setup.y);
		var changed = ImGui.DragFloat2("Position", &position, 0.5f);
		Skeleton2DGesture(true);
		if (changed) Skeleton2DResult(s.SetBonePosition(bone.name, .(position[0], position[1]), error), error);
		Skeleton2DGestureEnd(true);
		float rotation = bone.setup.rotation;
		changed = ImGui.DragFloat("Rotation", ref rotation, 0.5f);
		Skeleton2DGesture(true);
		if (changed) Skeleton2DResult(s.SetBoneRotation(bone.name, rotation, error), error);
		Skeleton2DGestureEnd(true);
		float[2] scale = .(bone.setup.scaleX, bone.setup.scaleY);
		changed = ImGui.DragFloat2("Scale", &scale, 0.01f);
		Skeleton2DGesture(true);
		if (changed) Skeleton2DResult(s.SetBoneScale(bone.name, .(scale[0], scale[1]), error), error);
		Skeleton2DGestureEnd(true);
		float length = bone.length;
		changed = ImGui.DragFloat("Length", ref length, 0.5f, 0, 1000000);
		Skeleton2DGesture(true);
		if (changed) Skeleton2DResult(s.SetBoneLength(bone.name, length, error), error);
		Skeleton2DGestureEnd(true);

		if (ImGui.SmallButton("Add Child")) AddSkeleton2DChild(s, bone.name);
		ImGui.SameLine();
		if (ImGui.SmallButton("Add IK")) AddSkeleton2DIK(s, bone.name);
		if (ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip))
			ImGui.SetTooltip("Lets this bone's tip be dragged, bending it and its parent (an arm or a leg).");
		ImGui.SameLine();
		if (ImGui.SmallButton("Remove Bone")) RemoveSkeleton2DBone(s, mSkelBone);
	}

	void DrawSkeleton2DSlotPanel(Rig2DEditorSession s)
	{
		let error = scope String();
		let picture = scope String();
		if (Asset2DCombo("##addpicture", "Add a picture on the bone...", picture, ".png")) AddSkeleton2DPicture(s, picture, Skeleton2DBoneMiddle(s));
		if (ImGui.SmallButton("Add Empty Slot") && !mSkelBone.IsEmpty)
		{
			let name = Skeleton2DFreeName("slot", scope (candidate) => mSkelDoc.FindSlot(candidate) != null, .. scope .());
			if (Skeleton2DResult(s.AddSlot(name, mSkelBone, "", error), error))
			{
				mSkelSlot.Set(name);
				mSkelAttachment.Clear();
				mSkelVertices.Clear();
			}
		}
		let slot = mSkelDoc.FindSlot(mSkelSlot);
		if (slot == null)
		{
			ImGui.TextDisabled("Pick a slot on the left or its picture.");
			return;
		}
		let index = mSkelDoc.slots.IndexOf(slot);
		if (ImGui.InputText("Name##slot", mSkelSlotName, ImGui.InputFlags.EnterReturnsTrue) &&
			Skeleton2DResult(s.RenameSlot(slot.name, mSkelSlotName, error), error))
			mSkelSlot.Set(mSkelSlotName);
		let bone = scope String();
		if (Skeleton2DBoneCombo("Bone", slot.bone, bone))
			Skeleton2DResult(s.SetSlotBone(slot.name, bone, error), error);
		if (ImGui.BeginCombo("Setup shows", slot.attachment.IsEmpty ? "(none)" : slot.attachment))
		{
			if (ImGui.Selectable("(none)", slot.attachment.IsEmpty))
				Skeleton2DResult(s.SetSlotAttachment(slot.name, "", error), error);
			let names = Skeleton2DAttachmentNames(slot.name, .. scope .());
			for (let name in names)
				if (ImGui.Selectable(scope String(name), slot.attachment == name))
					Skeleton2DResult(s.SetSlotAttachment(slot.name, name, error), error);
			ImGui.EndCombo();
		}
		var color = slot.color;
		var changed = ImGui.ColorEdit4("Color", ref color);
		Skeleton2DGesture(true);
		if (changed) Skeleton2DResult(s.SetSlotColor(slot.name, color, error), error);
		Skeleton2DGestureEnd(true);
		ImGui.BeginDisabled(index == 0);
		if (ImGui.SmallButton("Back")) Skeleton2DResult(s.MoveSlot(slot.name, index - 1, error), error);
		ImGui.EndDisabled();
		ImGui.SameLine();
		ImGui.BeginDisabled(index == mSkelDoc.slots.Count - 1);
		if (ImGui.SmallButton("Forward")) Skeleton2DResult(s.MoveSlot(slot.name, index + 1, error), error);
		ImGui.EndDisabled();
		ImGui.SameLine();
		if (ImGui.SmallButton("Remove Slot")) Skeleton2DResult(s.RemoveSlot(slot.name, error), error);
	}

	/// Every attachment name any skin has for the slot, once.
	void Skeleton2DAttachmentNames(StringView slot, List<StringView> names)
	{
		for (let skin in mSkelDoc.skins)
			for (let attachment in skin.attachments)
				if (attachment.slot == slot && !names.Contains(attachment.name))
					names.Add(attachment.name);
	}

	void DrawSkeleton2DAttachmentPanel(Rig2DEditorSession s)
	{
		if (mSkelDoc.FindSlot(mSkelSlot) == null) return;
		let error = scope String();
		let skin = mSkelDoc.FindSkin(s.SkinName);
		let names = Skeleton2DAttachmentNames(mSkelSlot, .. scope .());
		for (let name in names)
		{
			let own = skin?.Find(mSkelSlot, name);
			let label = scope $"{name}{(own == null ? "  (from another skin)" : (own.isMesh ? "  (mesh)" : "  (region)"))}##attachment";
			if (ImGui.Selectable(label, mSkelAttachment == name))
			{
				mSkelAttachment.Set(name);
				mSkelVertices.Clear();
			}
		}
		if (ImGui.SmallButton("Add Region"))
		{
			let region = new Rig2DDocAttachment();
			region.slot.Set(mSkelSlot);
			Skeleton2DFreeName(mSkelSlot, scope (candidate) => skin?.Find(mSkelSlot, candidate) != null, region.name);
			let on = mSkelDoc.FindBone(mSkelDoc.FindSlot(mSkelSlot).bone);
			region.at = .();
			if (on != null) region.at.x = on.length * 0.5f;
			region.size = .(50, 50);
			// A picked picture asset is shown right away.
			if (mSelectedAsset.EndsWith(".png", .OrdinalIgnoreCase) || mSelectedAsset.EndsWith(".jpg", .OrdinalIgnoreCase))
				Skeleton2DName(mSelectedAsset, region.picture);
			let name = scope String(region.name);
			if (Skeleton2DResult(s.PutAttachment(region, error), error))
			{
				mSkelAttachment.Set(name);
				mSkelVertices.Clear();
			}
		}

		let attachment = skin?.Find(mSkelSlot, mSkelAttachment);
		if (attachment == null)
		{
			if (!mSkelAttachment.IsEmpty) ImGui.TextDisabled("This skin has no attachment of that name.");
			return;
		}
		ImGui.SeparatorText(attachment.name);
		if (ImGui.InputText("Name##attachment", mSkelAttachName, ImGui.InputFlags.EnterReturnsTrue) &&
			Skeleton2DResult(s.RenameAttachment(mSkelSlot, attachment.name, mSkelAttachName, error), error))
			mSkelAttachment.Set(mSkelAttachName);
		let picture = scope String();
		if (Asset2DCombo("Picture", mSkelPicture.IsEmpty ? "(none)" : mSkelPicture, picture, ".png"))
			Skeleton2DResult(s.SetPicture(mSkelSlot, attachment.name, picture, error), error);
		let dropped = scope String();
		if (Animation2DDrop(dropped))
			Skeleton2DResult(s.SetPicture(mSkelSlot, attachment.name, dropped, error), error);
		if (ImGui.SmallButton("Use Selected Asset") && !mSelectedAsset.IsEmpty)
			Skeleton2DResult(s.SetPicture(mSkelSlot, attachment.name, Skeleton2DName(mSelectedAsset, .. scope .()), error), error);

		if (!attachment.isMesh)
		{
			float[2] at = .(attachment.at.x, attachment.at.y);
			var changed = ImGui.DragFloat2("Offset", &at, 0.5f);
			Skeleton2DGesture(true);
			var place = attachment.at;
			place.x = at[0];
			place.y = at[1];
			if (changed) Skeleton2DResult(s.SetRegionPlace(mSkelSlot, attachment.name, place, error), error);
			Skeleton2DGestureEnd(true);
			float rotation = attachment.at.rotation;
			changed = ImGui.DragFloat("Turn", ref rotation, 0.5f);
			Skeleton2DGesture(true);
			place = attachment.at;
			place.rotation = rotation;
			if (changed) Skeleton2DResult(s.SetRegionPlace(mSkelSlot, attachment.name, place, error), error);
			Skeleton2DGestureEnd(true);
			float[2] size = .(attachment.size.x, attachment.size.y);
			changed = ImGui.DragFloat2("Size", &size, 0.5f);
			Skeleton2DGesture(true);
			if (changed) Skeleton2DResult(s.SetRegionSize(mSkelSlot, attachment.name, .(size[0], size[1]), error), error);
			Skeleton2DGestureEnd(true);
			float[2] pivot = .(attachment.pivot.x, attachment.pivot.y);
			changed = ImGui.DragFloat2("Pivot", &pivot, 0.01f);
			Skeleton2DGesture(true);
			if (changed) Skeleton2DResult(s.SetRegionPivot(mSkelSlot, attachment.name, .(pivot[0], pivot[1]), error), error);
			Skeleton2DGestureEnd(true);
			float[4] uv = .(attachment.u0, attachment.v0, attachment.u1, attachment.v1);
			changed = ImGui.DragFloat4("UV", &uv, 0.005f);
			Skeleton2DGesture(true);
			if (changed) Skeleton2DResult(s.SetRegionUv(mSkelSlot, attachment.name, uv[0], uv[1], uv[2], uv[3], error), error);
			Skeleton2DGestureEnd(true);
			ImGui.InputInt("Columns", ref mSkelColumns);
			ImGui.InputInt("Rows", ref mSkelRows);
			mSkelColumns = Math.Clamp(mSkelColumns, 1, 63);
			mSkelRows = Math.Clamp(mSkelRows, 1, 63);
			if (ImGui.SmallButton("Turn into Grid Mesh") &&
				Skeleton2DResult(s.ToMesh(mSkelSlot, attachment.name, mSkelColumns, mSkelRows, error), error))
				mSkelTool = .Weight;
		}
		else
			DrawSkeleton2DMeshPanel(s, attachment);
		if (ImGui.SmallButton("Show at Setup"))
			Skeleton2DResult(s.SetSlotAttachment(mSkelSlot, attachment.name, error), error);
		ImGui.SameLine();
		if (ImGui.SmallButton("Remove Attachment") && Skeleton2DResult(s.RemoveAttachment(mSkelSlot, attachment.name, error), error))
			mSkelAttachment.Clear();
	}

	void DrawSkeleton2DMeshPanel(Rig2DEditorSession s, Rig2DDocAttachment mesh)
	{
		let error = scope String();
		for (int i = mSkelVertices.Count - 1; i >= 0; i--)
			if (mSkelVertices[i] >= mesh.vertices.Count)
				mSkelVertices.RemoveAt(i);
		ImGui.Text(scope $"{mesh.vertices.Count} vertices, {mesh.triangles.Count / 3} triangles");
		if (ImGui.SmallButton("Auto Weights"))
		{
			// Every bone but the points IK reaches for.
			let bones = scope List<StringView>();
			for (let bone in mSkelDoc.bones)
			{
				bool target = false;
				for (let c in mSkelDoc.constraints) target |= c.kind == .IK && c.target == bone.name;
				if (!target && bone.length > 0) bones.Add(bone.name);
			}
			if (Skeleton2DResult(s.AutoWeights(mSkelSlot, mesh.name, bones, error), error)) mSkelTool = .Weight;
			return;
		}
		if (ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip)) ImGui.SetTooltip("Binds the mesh to the bones nearest each vertex.");
		ImGui.SameLine();
		if (ImGui.SmallButton("Paint")) mSkelTool = .Weight;
		ImGui.SameLine();
		if (ImGui.SmallButton("Edit Vertices")) mSkelTool = .Vertex;
		if (mSkelVertices.Count == 3)
		{
			if (ImGui.SmallButton("Add Triangle"))
				Skeleton2DResult(s.AddTriangle(mSkelSlot, mesh.name, mSkelVertices[0], mSkelVertices[1], mSkelVertices[2], error), error);
			ImGui.SameLine();
			if (ImGui.SmallButton("Remove Triangle"))
				Skeleton2DResult(s.RemoveTriangle(mSkelSlot, mesh.name, mSkelVertices[0], mSkelVertices[1], mSkelVertices[2], error), error);
		}
		if (!mSkelVertices.IsEmpty)
		{
			let index = mSkelVertices.Back;
			let vertex = mesh.vertices[index];
			ImGui.SeparatorText(mSkelVertices.Count > 1 ? scope $"Vertex {index} of {mSkelVertices.Count} picked" : scope $"Vertex {index}");
			float[2] position = .(vertex.position.x, vertex.position.y);
			var changed = ImGui.DragFloat2("At##vertex", &position, 0.5f);
			Skeleton2DGesture(true);
			if (changed) Skeleton2DResult(s.MoveVertex(mSkelSlot, mesh.name, index, .(position[0], position[1]), error), error);
			Skeleton2DGestureEnd(true);
			float[2] uv = .(vertex.uv.x, vertex.uv.y);
			changed = ImGui.DragFloat2("UV##vertex", &uv, 0.005f);
			Skeleton2DGesture(true);
			if (changed) Skeleton2DResult(s.SetVertexUv(mSkelSlot, mesh.name, index, .(uv[0], uv[1]), error), error);
			Skeleton2DGestureEnd(true);
			if (vertex.weights.IsEmpty)
				ImGui.TextDisabled("Follows the slot's bone.");
			for (let weight in vertex.weights)
			{
				float share = weight.weight;
				changed = ImGui.SliderFloat(scope $"{weight.bone}##weight", ref share, 0, 1);
				Skeleton2DGesture(true);
				if (changed) Skeleton2DResult(s.SetWeight(mSkelSlot, mesh.name, index, weight.bone, share, error), error);
				Skeleton2DGestureEnd(true);
			}
			bool weighted = false;
			for (let weight in vertex.weights)
				weighted |= weight.bone == mSkelBone;
			ImGui.BeginDisabled(weighted || mSkelBone.IsEmpty);
			if (ImGui.SmallButton(scope $"Weight to {mSkelBone}"))
				Skeleton2DResult(s.SetWeight(mSkelSlot, mesh.name, index, mSkelBone, 0.5f, error), error);
			ImGui.EndDisabled();
			if (ImGui.SmallButton("Remove Vertex") && Skeleton2DResult(s.RemoveVertex(mSkelSlot, mesh.name, index, error), error))
				mSkelVertices.Clear();
		}
		if (ImGui.TreeNode("Auto Weights to Chosen Bones"))
		{
			for (let bone in mSkelDoc.bones)
				Skeleton2DPickName(mSkelWeightBones, bone.name);
			if (ImGui.SmallButton("Weight All Vertices"))
			{
				let bones = scope List<StringView>();
				for (let bone in mSkelDoc.bones)
					if (Skeleton2DPicked(mSkelWeightBones, bone.name))
						bones.Add(bone.name);
				Skeleton2DResult(s.AutoWeights(mSkelSlot, mesh.name, bones, error), error);
			}
			ImGui.TreePop();
		}
	}

	void DrawSkeleton2DSkinPanel(Rig2DEditorSession s)
	{
		let error = scope String();
		let current = scope String(s.SkinName);
		ImGui.InputText("Name##skin", mSkelSkinName);
		ImGui.Checkbox("Copy this skin's attachments", ref mSkelCopySkin);
		if (ImGui.SmallButton("Add") &&
			Skeleton2DResult(s.AddSkin(mSkelSkinName, mSkelCopySkin ? (StringView)current : default, error), error))
			Skeleton2DResult(s.SetSkin(mSkelSkinName, error), error);
		ImGui.SameLine();
		ImGui.BeginDisabled(current == "default");
		if (ImGui.SmallButton("Rename"))
			Skeleton2DResult(s.RenameSkin(current, mSkelSkinName, error), error);
		ImGui.SameLine();
		if (ImGui.SmallButton("Remove") && Skeleton2DResult(s.RemoveSkin(current, error), error))
			s.SetSkin("", error);
		ImGui.EndDisabled();
	}

	/// A copy to change and put back.
	static Rig2DDocConstraint Skeleton2DCopy(Rig2DDocConstraint from)
	{
		let copy = new Rig2DDocConstraint();
		copy.kind = from.kind;
		copy.name.Set(from.name);
		copy.bone.Set(from.bone);
		copy.child.Set(from.child);
		copy.target.Set(from.target);
		copy.mix = from.mix;
		copy.bend = from.bend;
		copy.mixRotate = from.mixRotate;
		copy.mixTranslate = from.mixTranslate;
		copy.mixScale = from.mixScale;
		copy.offsetRotation = from.offsetRotation;
		copy.offset = from.offset;
		copy.min = from.min;
		copy.max = from.max;
		return copy;
	}

	void AddSkeleton2DConstraint(Rig2DEditorSession s, Rig2DConstraintKind kind)
	{
		let bone = mSkelDoc.FindBone(mSkelBone);
		if (bone == null) return;
		let added = new Rig2DDocConstraint();
		added.kind = kind;
		Skeleton2DFreeName(kind == .Transform ? "follow" : "limit",
			scope (candidate) => mSkelDoc.FindConstraint(candidate) != null, added.name);
		added.bone.Set(bone.name);
		if (kind != .Limit)
		{
			// The first bone that neither is the constrained one nor hangs from it.
			for (let other in mSkelDoc.bones)
			{
				bool under = false;
				for (var at = other; at != null; at = at.parent.IsEmpty ? null : mSkelDoc.FindBone(at.parent))
					under |= at == bone;
				if (!under) added.target.Set(other.name);
			}
		}
		if (kind == .Transform) added.mixRotate = 1;
		if (kind == .Limit)
		{
			added.min = -90;
			added.max = 90;
		}
		let name = scope String(added.name);
		let error = scope String();
		if (Skeleton2DResult(s.PutConstraint(added, error), error))
			mSkelConstraint.Set(name);
	}

	/// A dragged number of the picked constraint.
	void Skeleton2DConstraintFloat(Rig2DEditorSession s, char8* label, Rig2DDocConstraint of,
		function float*(Rig2DDocConstraint) field, float speed, float min = 0, float max = 0)
	{
		float value = *field(of);
		let changed = ImGui.DragFloat(label, ref value, speed, min, max);
		Skeleton2DGesture(true);
		if (changed)
		{
			let copy = Skeleton2DCopy(of);
			*field(copy) = value;
			let error = scope String();
			Skeleton2DResult(s.PutConstraint(copy, error), error);
		}
		Skeleton2DGestureEnd(true);
	}

	void DrawSkeleton2DConstraintPanel(Rig2DEditorSession s)
	{
		let error = scope String();
		ImGui.Text("Add to bone:");
		ImGui.SameLine();
		if (ImGui.SmallButton("IK")) AddSkeleton2DIK(s, mSkelBone);
		ImGui.SameLine();
		if (ImGui.SmallButton("Transform")) AddSkeleton2DConstraint(s, .Transform);
		ImGui.SameLine();
		if (ImGui.SmallButton("Limit")) AddSkeleton2DConstraint(s, .Limit);
		let c = mSkelDoc.FindConstraint(mSkelConstraint);
		if (c == null)
		{
			ImGui.TextDisabled("Pick a constraint on the left.");
			return;
		}
		let index = mSkelDoc.constraints.IndexOf(c);
		if (ImGui.InputText("Name##constraint", mSkelConstraintName, ImGui.InputFlags.EnterReturnsTrue) &&
			Skeleton2DResult(s.RenameConstraint(c.name, mSkelConstraintName, error), error))
			mSkelConstraint.Set(mSkelConstraintName);
		let name = scope String();
		if (Skeleton2DBoneCombo("Bone##constraint", c.bone, name))
		{
			let copy = Skeleton2DCopy(c);
			copy.bone.Set(name);
			Skeleton2DResult(s.PutConstraint(copy, error), error);
		}
		if (c.kind == .IK && Skeleton2DBoneCombo("Second bone", c.child, name, true))
		{
			let copy = Skeleton2DCopy(c);
			copy.child.Set(name);
			Skeleton2DResult(s.PutConstraint(copy, error), error);
		}
		if (c.kind != .Limit && Skeleton2DBoneCombo("Target", c.target, name))
		{
			let copy = Skeleton2DCopy(c);
			copy.target.Set(name);
			Skeleton2DResult(s.PutConstraint(copy, error), error);
		}
		switch (c.kind)
		{
		case .IK:
			Skeleton2DConstraintFloat(s, "Mix", c, => Skeleton2DMix, 0.01f, 0, 1);
			bool positive = c.bend >= 0;
			if (ImGui.Checkbox("Bend counterclockwise", ref positive))
			{
				let copy = Skeleton2DCopy(c);
				copy.bend = positive ? 1 : -1;
				Skeleton2DResult(s.PutConstraint(copy, error), error);
			}
		case .Transform:
			Skeleton2DConstraintFloat(s, "Rotate mix", c, => Skeleton2DMixRotate, 0.01f, 0, 1);
			Skeleton2DConstraintFloat(s, "Move mix", c, => Skeleton2DMixTranslate, 0.01f, 0, 1);
			Skeleton2DConstraintFloat(s, "Scale mix", c, => Skeleton2DMixScale, 0.01f, 0, 1);
			Skeleton2DConstraintFloat(s, "Turn offset", c, => Skeleton2DOffsetRotation, 0.5f);
			Skeleton2DConstraintFloat(s, "Offset X", c, => Skeleton2DOffsetX, 0.5f);
			Skeleton2DConstraintFloat(s, "Offset Y", c, => Skeleton2DOffsetY, 0.5f);
		case .Limit:
			Skeleton2DConstraintFloat(s, "Min angle", c, => Skeleton2DMin, 0.5f);
			Skeleton2DConstraintFloat(s, "Max angle", c, => Skeleton2DMax, 0.5f);
		}
		ImGui.BeginDisabled(index == 0);
		if (ImGui.SmallButton("Apply Earlier")) Skeleton2DResult(s.MoveConstraint(c.name, index - 1, error), error);
		ImGui.EndDisabled();
		ImGui.SameLine();
		ImGui.BeginDisabled(index == mSkelDoc.constraints.Count - 1);
		if (ImGui.SmallButton("Apply Later")) Skeleton2DResult(s.MoveConstraint(c.name, index + 1, error), error);
		ImGui.EndDisabled();
		ImGui.SameLine();
		if (ImGui.SmallButton("Remove##constraint")) Skeleton2DResult(s.RemoveConstraint(c.name, error), error);
	}

	static float* Skeleton2DMix(Rig2DDocConstraint c) => &c.mix;
	static float* Skeleton2DMixRotate(Rig2DDocConstraint c) => &c.mixRotate;
	static float* Skeleton2DMixTranslate(Rig2DDocConstraint c) => &c.mixTranslate;
	static float* Skeleton2DMixScale(Rig2DDocConstraint c) => &c.mixScale;
	static float* Skeleton2DOffsetRotation(Rig2DDocConstraint c) => &c.offsetRotation;
	static float* Skeleton2DOffsetX(Rig2DDocConstraint c) => &c.offset.x;
	static float* Skeleton2DOffsetY(Rig2DDocConstraint c) => &c.offset.y;
	static float* Skeleton2DMin(Rig2DDocConstraint c) => &c.min;
	static float* Skeleton2DMax(Rig2DDocConstraint c) => &c.max;

	// ---- pose and animation mode ----

	void Skeleton2DKeyButton(Motion2DEditorSession s, Motion2DTrackKind kind, StringView name)
	{
		ImGui.SameLine();
		ImGui.BeginDisabled(!s.IsOpen);
		if (ImGui.SmallButton(scope $"Key##{kind}{name}"))
		{
			let error = scope String();
			Skeleton2DResult(s.KeyChannel(kind, name, error), error);
		}
		ImGui.EndDisabled();
	}

	void DrawSkeleton2DPoseInspector(Motion2DEditorSession s)
	{
		if (!Skeleton2DPosable)
		{
			ImGui.TextWrapped("The rig cannot be posed yet; see the message below.");
			return;
		}
		let rig = s.Rig;
		if (!s.Evaluate(s.Time, mSkelGhostPose, true, false)) return;
		let error = scope String();
		ImGui.PushItemWidth(-130);
		ImGui.Text(s.Mode == .Animate ? "Changes are keyed at the playhead." : "Changes are held until keyed.");
		ImGui.BeginDisabled(!s.IsOpen);
		if (ImGui.Button("Key Pose (K)")) KeySkeleton2DPose(s, error);
		ImGui.EndDisabled();
		ImGui.SameLine();
		ImGui.BeginDisabled(s.PendingCount == 0);
		if (ImGui.Button("Reset Pose")) s.ResetPose();
		ImGui.EndDisabled();
		if (ImGui.SmallButton("Copy Pose")) CopySkeleton2D(s, false);
		ImGui.SameLine();
		if (ImGui.SmallButton("Paste Pose")) Skeleton2DResult(s.PastePose(Span<StringView>(), error), error);
		if (ImGui.TreeNode("Paste to Chosen Bones"))
		{
			for (let bone in rig.bones)
				Skeleton2DPickName(mSkelPoseBones, bone.name);
			if (ImGui.SmallButton("Paste to Chosen"))
			{
				let bones = scope List<StringView>();
				for (let bone in rig.bones)
					if (Skeleton2DPicked(mSkelPoseBones, bone.name))
						bones.Add(bone.name);
				if (bones.IsEmpty) mSkelMessage.Set("Choose the bones to paste to.");
				else Skeleton2DResult(s.PastePose(bones, error), error);
			}
			ImGui.TreePop();
		}

		let index = rig.FindBone(mSkelBone);
		if (index >= 0 && ImGui.CollapsingHeader(scope $"Bone {mSkelBone}###posebone", ImGui.TreeFlags.DefaultOpen))
		{
			let local = mSkelGhostPose.local[index];
			float[2] position = .(local.x, local.y);
			var changed = ImGui.DragFloat2("Position##pose", &position, 0.5f);
			Skeleton2DGesture(false);
			if (changed) Skeleton2DResult(s.SetBone(mSkelBone, .Position, .(position[0], position[1]), error), error);
			Skeleton2DGestureEnd(false);
			Skeleton2DKeyButton(s, .Position, mSkelBone);
			float rotation = local.rotation;
			changed = ImGui.DragFloat("Rotation##pose", ref rotation, 0.5f);
			Skeleton2DGesture(false);
			if (changed) Skeleton2DResult(s.SetBone(mSkelBone, .Rotation, .(rotation, 0), error), error);
			Skeleton2DGestureEnd(false);
			Skeleton2DKeyButton(s, .Rotation, mSkelBone);
			float[2] scale = .(local.scaleX, local.scaleY);
			changed = ImGui.DragFloat2("Scale##pose", &scale, 0.01f);
			Skeleton2DGesture(false);
			if (changed) Skeleton2DResult(s.SetBone(mSkelBone, .Scale, .(scale[0], scale[1]), error), error);
			Skeleton2DGestureEnd(false);
			Skeleton2DKeyButton(s, .Scale, mSkelBone);
			if (ImGui.SmallButton("Reset Bone")) Skeleton2DResult(s.ResetBone(mSkelBone, error), error);
		}

		if (!rig.constraints.IsEmpty && ImGui.CollapsingHeader("Constraints", ImGui.TreeFlags.DefaultOpen))
		{
			// Weights and reached points as they apply.
			s.Evaluate(s.Time, mSkelPose);
			for (int32 i < (int32)rig.constraints.Count)
			{
				let constraint = rig.constraints[i];
				float weight = mSkelPose.weights[i];
				var changed = ImGui.SliderFloat(scope $"{constraint.name}##poseweight", ref weight, 0, 1);
				Skeleton2DGesture(false);
				if (changed) Skeleton2DResult(s.SetWeight(constraint.name, weight, error), error);
				Skeleton2DGestureEnd(false);
				Skeleton2DKeyButton(s, .Weight, constraint.name);
				if (constraint.kind != .IK) continue;
				let reach = Skeleton2DReach(rig, mSkelPose, i);
				float[2] point = .(reach.x, reach.y);
				changed = ImGui.DragFloat2(scope $"point##{constraint.name}", &point, 0.5f);
				Skeleton2DGesture(false);
				if (changed) Skeleton2DResult(s.SetTarget(constraint.name, .(point[0], point[1]), error), error);
				Skeleton2DGestureEnd(false);
				Skeleton2DKeyButton(s, .Target, constraint.name);
			}
		}

		let slot = rig.FindSlot(mSkelSlot);
		if (!rig.slots.IsEmpty && ImGui.CollapsingHeader("Slot##pose", ImGui.TreeFlags.DefaultOpen))
		{
			if (slot < 0)
				ImGui.TextDisabled("Pick a slot on the left.");
			else
			{
				let shown = s.Attachment(slot, s.Time);
				if (ImGui.BeginCombo("Shows", shown == null ? "(none)" : shown.name))
				{
					if (ImGui.Selectable("(none)", shown == null))
						Skeleton2DResult(s.SetAttachment(mSkelSlot, "", error), error);
					let names = Skeleton2DAttachmentNames(mSkelSlot, .. scope .());
					for (let name in names)
						if (ImGui.Selectable(scope String(name), shown != null && shown.name == name))
							Skeleton2DResult(s.SetAttachment(mSkelSlot, name, error), error);
					ImGui.EndCombo();
				}
				Skeleton2DKeyButton(s, .Attachment, mSkelSlot);
				s.Evaluate(s.Time, mSkelPose);
				let place = (int32)mSkelPose.order.IndexOf(slot);
				ImGui.Text(scope $"Draw order {place + 1} of {rig.slots.Count}");
				ImGui.BeginDisabled(place <= 0);
				if (ImGui.SmallButton("Back")) Skeleton2DResult(s.MoveSlot(mSkelSlot, place - 1, error), error);
				ImGui.EndDisabled();
				ImGui.SameLine();
				ImGui.BeginDisabled(place >= rig.slots.Count - 1);
				if (ImGui.SmallButton("Forward")) Skeleton2DResult(s.MoveSlot(mSkelSlot, place + 1, error), error);
				ImGui.EndDisabled();
			}
			ImGui.Text("Draw order");
			Skeleton2DKeyButton(s, .Order, "");
		}

		if (ImGui.CollapsingHeader("Onion Skin", ImGui.TreeFlags.DefaultOpen))
		{
			int32 before = s.OnionBefore, after = s.OnionAfter;
			float step = s.OnionStep;
			var changed = ImGui.InputInt("Before", ref before);
			changed |= ImGui.InputInt("After", ref after);
			changed |= ImGui.DragFloat("Step (s)", ref step, 0.005f, 0.001f, 60);
			if (changed)
				Skeleton2DResult(s.SetOnion(Math.Clamp(before, 0, (int32)Motion2DEditorSession.MaxGhosts), Math.Clamp(after, 0, (int32)Motion2DEditorSession.MaxGhosts),
					Math.Max(step, 0.001f), error), error);
			if (!s.IsOpen) ImGui.TextDisabled("Needs a motion.");
		}
		ImGui.PopItemWidth();
	}
}
