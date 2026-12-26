using System;
using Tallow;

namespace Tallow.Editor;

/// Blend shapes in the Inspector, a slider for each under the Skinned Mesh Renderer, and what the Animation window does
/// with them: a clip has a row for each one it moves, and Record keys the sliders. See tallowengine.com/docs/blend-shapes.
extension EditorApp
{
	void DrawBlendShapes(SkinnedMeshRenderer skinned)
	{
		var skinned;
		let rig = skinned.Rig;
		let count = rig.BlendShapeCount;
		if (count == 0 || !ImGui.CollapsingHeader(scope $"Blend Shapes ({count})###blendshapes", ImGui.TreeFlags.DefaultOpen))
			return;
		let keying = KeysShapesOf(skinned);
		if (keying)
			ImGui.TextDisabled("Moving a slider writes a key at the Animation window's marker.");
		if (!BeginPropertyTable("blendshapes"))
			return;
		for (int s < count)
		{
			ImGui.PushID((int32)s);
			BeginProperty(scope String(rig.BlendShapeName(s)).CStr());
			var weight = rig.GetBlendShapeWeight(s);
			let animated = !keying && rig.BlendShapeAnimated(s);
			ImGui.BeginDisabled(animated);
			ImGui.SetNextItemWidth(-1);
			if (ImGui.SliderFloat("##weight", ref weight, 0, 1, "%.2f"))
			{
				if (keying)
					KeyShape(rig, s, weight);
				else
				{
					SkinnedRig.SetEntry(ref skinned.blendShapes, rig.BlendShapeName(s), scope $"{weight:0.####}");
					MarkDirty();
				}
			}
			ImGui.EndDisabled();
			if (ImGui.IsItemHovered(ImGui.HoveredFlags.AllowWhenDisabled))
				ImGui.SetTooltip(animated ? "The animation playing moves this one." : "Ctrl+click to type a number, past 0 or 1 too.");
			ImGui.PopID();
		}
		ImGui.EndTable();
		ImGui.BeginDisabled(skinned.blendShapes.IsEmpty);
		if (ImGui.Button("Reset Blend Shapes"))
		{
			skinned.blendShapes = "";
			MarkDirty();
		}
		ImGui.EndDisabled();
	}

	/// Whether the Animation window is recording this model, so that its sliders write keys.
	bool KeysShapesOf(SkinnedMeshRenderer skinned)
	{
		if (mPlay != .Edit || !mShowAnimation || mClip == null || !mClipPreview || !(mClipRecord || mClipAutoKey))
			return false;
		let object = mScene.FindById(mClipAnimatorId);
		let animator = object != null ? object.GetComponent<Animator>() : default(Animator);
		return animator.IsValid && FindSkinned(animator) == skinned;
	}

	/// Writes a key at the marker with a blend shape's weight.
	void KeyShape(SkinnedRig rig, int shape, float weight)
	{
		let track = mClip.AutoKeyShape(rig.BlendShapeName(shape), mClipTime, weight, rig.BlendShapeSetWeight(shape), out mClipKeyIndex);
		mClipKeyTrack = mClip.tracks.IndexOf(track);
		mClipPosedTime = -1;
		mClipDirty = true;
	}

	/// A blend shape's row in the Animation window at `y`: its name, its weight at the marker and its keys. True when its
	/// menu asked for the row to be removed.
	bool DrawShapeRow(Timeline view, Animator animator, AnimationClip clip, int t, bool editing, float y, int row)
	{
		let track = clip.tracks[t];
		let skinned = FindSkinned(animator);
		// Shown dimmed when this model has no such shape: the clip still has it for others.
		let has = skinned && skinned.BlendShapeIndex(track.bone) >= 0;
		let fieldWidth = Mathf.Clamp(view.leftWidth - 118, 120, 220);
		bool remove = false;
		ImGui.SetCursorScreenPos(.(view.origin.x, y));
		ImGui.InvisibleButton("##row", .(view.leftWidth - fieldWidth - 8, view.rowHeight));
		if (ImGui.IsItemClicked(0) && skinned)
			mSelectedId = skinned.GameObject.Id;
		if (ImGui.IsItemHovered())
		{
			ImGui.DrawRectFilled(.(view.origin.x, y), .(view.origin.x + view.leftWidth, y + view.rowHeight), AnimInk(0.05f));
			ImGui.SetTooltip(has ? "Blend shape. Its weight at the marker is on the right." : "A blend shape this model does not have.");
		}
		if (ImGui.BeginPopupContextItem("rowmenu"))
		{
			remove = ImGui.MenuItem("Remove Properties");
			ImGui.EndPopup();
		}
		let lineOffset = (view.rowHeight - ImGui.GetTextLineHeight()) * 0.5f;
		ImGui.PushClipRect(.(view.origin.x, y), .(view.origin.x + view.leftWidth - fieldWidth - 8, y + view.rowHeight));
		ImGui.DrawText(.(view.origin.x + 24, y + lineOffset), has ? EditorTheme.Text : EditorTheme.TextDim, track.bone.CStr());
		ImGui.PopClipRect();

		track.Sample(mClipTime, var weight, ?, ?);
		ImGui.SetCursorScreenPos(.(view.origin.x + view.leftWidth - fieldWidth - 4, y + 1));
		ImGui.SetNextItemWidth(fieldWidth);
		ImGui.BeginDisabled(!editing);
		if (ImGui.SliderFloat("##value", ref weight.x, 0, 1, "%.2f"))
		{
			// A typed value is a key at the marker, as in the other rows.
			mClipTime = view.Snap(mClipTime);
			clip.AutoKeyShape(track.bone, mClipTime, weight.x, 0, out mClipKeyIndex);
			mClipKeyTrack = t;
			mClipPosedTime = -1;
			mClipPreviewOff = false;
			mClipDirty = true;
		}
		ImGui.EndDisabled();
		if (row % 2 == 1)
			ImGui.DrawRectFilled(.(view.sheetLeft, y), .(view.sheetRight, y + view.rowHeight), .(1, 1, 1, 0.025f));
		DrawTrackKeys(clip, t, y, view.rowHeight, view.sheetLeft, view.sheetRight, 0);
		return remove;
	}

	/// Add Property's list of the model's blend shapes that the clip does not move yet. True when there are any.
	bool DrawAddShapes(Animator animator, AnimationClip clip)
	{
		let skinned = FindSkinned(animator);
		if (!skinned)
			return false;
		let rig = skinned.Rig;
		bool any = false;
		for (int s < rig.BlendShapeCount)
		{
			if (clip.FindShape(rig.BlendShapeName(s)) != null)
				continue;
			if (!any && !ImGui.BeginMenu("Blend Shapes"))
				return true;
			any = true;
			if (ImGui.Selectable(scope String(rig.BlendShapeName(s)).CStr(), false))
				KeyShape(rig, s, rig.BlendShapeSetWeight(s));
		}
		if (any)
			ImGui.EndMenu();
		return any;
	}

	/// Keys every blend shape the clip moves at the marker, as it is now.
	void KeyMovedShapes(Animator animator)
	{
		let skinned = FindSkinned(animator);
		if (!skinned)
			return;
		let rig = skinned.Rig;
		for (int s < rig.BlendShapeCount)
		{
			if (mClip.FindShape(rig.BlendShapeName(s)) != null)
				KeyShape(rig, s, rig.GetBlendShapeWeight(s));
		}
	}
}
