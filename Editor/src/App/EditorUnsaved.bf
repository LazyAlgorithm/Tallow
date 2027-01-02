using System;
using Tallow;

namespace Tallow.Editor;

/// Asks before unsaved changes are lost: opening or making another scene, and closing the editor.
extension EditorApp
{
	enum LeaveAction { OpenScene, NewScene, NewScene2D, Exit }

	LeaveAction mLeaveAction;
	String mLeavePath = new .() ~ delete _;
	bool mOpenUnsaved;
	/// The scene has no file yet: leave once Save Scene As has given it one.
	bool mLeaveAfterSave;

	/// Whether the scene itself has unsaved changes, also while it plays or waits behind an open prefab.
	bool SceneUnsaved => mPlay != .Edit ? mPrePlayDirty : (EditingPrefab ? mStashedDirty : mDirty);

	bool ScriptsUnsaved
	{
		get
		{
			for (let document in mScripts)
			{
				if (tn_code_is_dirty(document.handle))
					return true;
			}
			return false;
		}
	}

	/// Leaves the scene (for the one at path), asking first when that would lose changes. Scripts and the open graph
	/// stay open from scene to scene, so only Exit asks about those and an open prefab.
	void LeaveScene(LeaveAction action, StringView path = default)
	{
		mLeaveAction = action;
		mLeavePath.Set(path);
		if (SceneUnsaved || (action == .Exit && (ScriptsUnsaved || GraphChanged() || mParticlesDirty || (EditingPrefab && mDirty))))
			mOpenUnsaved = true;
		else
			FinishLeaving();
	}

	void FinishLeaving()
	{
		switch (mLeaveAction)
		{
		case .OpenScene: OpenScene(mLeavePath);
		case .NewScene: NewScene();
		case .NewScene2D: NewScene(true);
		case .Exit: Close();
		}
	}

	protected override bool OnCloseRequested()
	{
		// The question is asked between frames, which a waiting script holds up.
		if (mHeld)
			mStopPlayRequested = true;
		LeaveScene(.Exit);
		return true;
	}

	void DrawUnsavedPopup()
	{
		if (mOpenUnsaved)
		{
			mOpenUnsaved = false;
			ImGui.OpenPopup("Unsaved Changes");
		}
		if (!ImGui.BeginPopupModal("Unsaved Changes", null, ImGui.WindowFlags.AlwaysAutoResize))
			return;
		ImGui.Text("These have changes that are not saved:");
		if (SceneUnsaved)
			ImGui.BulletText(scope $"Scene: {EditingPrefab ? mStashedSceneName : mScene.Name}");
		if (mLeaveAction == .Exit)
		{
			if (EditingPrefab && mDirty)
				ImGui.BulletText(mScene.Name);
			if (GraphChanged())
				ImGui.BulletText(scope $"Graph: {mGraph.name}");
			if (mParticlesDirty)
				ImGui.BulletText("Particle effect");
			for (let document in mScripts)
			{
				if (tn_code_is_dirty(document.handle))
					ImGui.BulletText(scope $"Script: {System.IO.Path.GetFileName(document.path, .. scope .())}");
			}
		}
		ImGui.Spacing();
		if (ImGui.Button("Save", .(120, 0)))
		{
			ImGui.CloseCurrentPopup();
			SaveAndLeave();
		}
		ImGui.SameLine();
		if (ImGui.Button("Don't Save", .(120, 0)))
		{
			ImGui.CloseCurrentPopup();
			FinishLeaving();
		}
		ImGui.SameLine();
		if (ImGui.Button("Cancel", .(120, 0)))
			ImGui.CloseCurrentPopup();
		ImGui.EndPopup();
	}

	void SaveAndLeave()
	{
		if (mLeaveAction == .Exit)
		{
			SaveAllScripts();
			if (GraphChanged())
				CompileGraph();
			if (mParticlesDirty && !SaveParticles())
				return;
		}
		if (mPlay != .Edit)
			StopPlay();
		if (EditingPrefab)
			ClosePrefab(true);
		if (mDirty)
		{
			// Opens Save Scene As when it has no file yet.
			mLeaveAfterSave = mScene.Path.IsEmpty;
			SaveScene(false);
			// Not saved (or not yet): stay, rather than lose it.
			if (mDirty)
				return;
		}
		if (mLeaveAction == .Exit && ScriptsUnsaved)
		{
			Log.Error("A script could not be saved, so the editor stays open.");
			return;
		}
		FinishLeaving();
	}
}
