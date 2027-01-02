using System;
using System.Collections;
using System.IO;
using Tallow;
using Bgfx;

namespace Tallow.Editor;

/// Popups and keyboard shortcuts.
extension EditorApp
{
	void DrawPopups()
	{
		if (mOpenNewScript)
		{
			ImGui.OpenPopup("New Script");
			mOpenNewScript = false;
		}
		if (ImGui.BeginPopupModal("New Script", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.Text("Class name");
			ImGui.SetNextItemWidth(280);
			ImGui.InputText("##scriptname", mNewScriptName);
			ImGui.TextDisabled("Created in the folder shown in Project. Rebuild & Reload to use it.");
			if (ImGui.Button("Create", .(120, 0)))
			{
				CreateScript(mNewScriptName);
				ImGui.CloseCurrentPopup();
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel", .(120, 0)))
				ImGui.CloseCurrentPopup();
			ImGui.EndPopup();
		}

		if (mOpenSaveAs)
		{
			mSceneSaveName.Set(mScene.Name);
			ImGui.OpenPopup("Save Scene As");
			mOpenSaveAs = false;
		}
		if (ImGui.BeginPopupModal("Save Scene As", null, ImGui.WindowFlags.AlwaysAutoResize))
		{
			ImGui.Text("Scene name (saved in Assets/Scenes)");
			ImGui.SetNextItemWidth(320);
			ImGui.InputText("##scenename", mSceneSaveName);
			if (ImGui.Button("Save", .(120, 0)) && ProjectGenerator.IsValidName(mSceneSaveName))
			{
				mScene.Name.Set(mSceneSaveName);
				mScene.Path.Clear();
				Directory.CreateDirectory(scope $"{Assets.ProjectPath}/Scenes").IgnoreError();
				mScene.Path.AppendF("{}/Scenes/{}.tscene", Assets.ProjectPath, mSceneSaveName);
				SaveScene();
				ImGui.CloseCurrentPopup();
				if (mLeaveAfterSave && !mDirty)
					FinishLeaving();
				mLeaveAfterSave = false;
			}
			ImGui.SameLine();
			if (ImGui.Button("Cancel", .(120, 0)))
			{
				mLeaveAfterSave = false;
				ImGui.CloseCurrentPopup();
			}
			ImGui.EndPopup();
		}
		DrawUnsavedPopup();
		DrawMapWarningPopup();
		DrawExportAnimations();
	}

	void HandleShortcuts()
	{
		// F11: the window with focus (the editor, or one dragged out of it) full screen on its monitor, or back.
		if (ImGui.IsKeyPressed(ImGui.Key.F11, false))
			ImGui.tn_imgui_toggle_fullscreen();
		// While the code editor has focus, keys belong to it; only saving is handled here.
		if (mScriptsFocused)
		{
			if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl) && ImGui.IsKeyPressed(ImGui.Key.S) && mActiveScript != null)
				SaveScript(mActiveScript);
			return;
		}
		let typing = (ImGui.tn_imgui_capture_flags() & 4) != 0;
		// A modelling tool that follows the pointer owns the keyboard until it ends (ModelTools.bf).
		if (typing || ModelToolActive)
			return;
		if (HandleParticleShortcuts())
			return;
		// The image editor has its own keys (ImageEditorWindow.bf); none of them may reach the scene.
		if (mShowImage && mImageFocused)
		{
			let redoKey = ImGui.IsKeyPressed(ImGui.Key.Y);
			if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl) && (redoKey || ImGui.IsKeyPressed(ImGui.Key.Z)))
				ImageUndo(redoKey || ImGui.IsKeyDown(ImGui.Key.LeftShift));
			return;
		}
		// So do the 2D animation and rigging tabs (Animation2DTimeline.bf, Skeleton2DEditorWindow.bf).
		if ((mShowAnim2D && mAnim2DFocused && mAnim2DView == 0) || (mShowSkel && mSkelFocused))
		{
			let redoKey = ImGui.IsKeyPressed(ImGui.Key.Y, true);
			if (ImGui.IsKeyDown(ImGui.Key.LeftCtrl) && (redoKey || ImGui.IsKeyPressed(ImGui.Key.Z, true)))
			{
				let redo = redoKey || ImGui.IsKeyDown(ImGui.Key.LeftShift);
				if (!Animation2DUndo(redo)) Skeleton2DUndo(redo);
			}
			return;
		}
		let ctrl = ImGui.IsKeyDown(ImGui.Key.LeftCtrl);
		// The graph has an undo of its own (GraphSelection.bf).
		if (mShowGraph && mGraphFocused && mGraph != null && ctrl && (ImGui.IsKeyPressed(ImGui.Key.Z, true) || ImGui.IsKeyPressed(ImGui.Key.Y, true)))
		{
			GraphUndo(ImGui.IsKeyPressed(ImGui.Key.Y, true) || ImGui.IsKeyDown(ImGui.Key.LeftShift));
			return;
		}
		// While a model is edited, its own keys (ModelCommands.bf) take Delete, Ctrl+D, Ctrl+R, E, R and F.
		// Building tools own Delete too (it removes the picked door or window, not the building).
		let modelling = mModelEditing || (mBuildTool != .None && SelectedBuilding.IsValid);
		if (ctrl && ImGui.IsKeyPressed(ImGui.Key.S))
			SaveScene();
		if (ctrl && ImGui.IsKeyPressed(ImGui.Key.P))
			TogglePlay();
		if (ctrl && ImGui.IsKeyPressed(ImGui.Key.R) && !modelling)
			RequestRebuild();
		if (mPlay == .Playing && mGameFocused)
			return;
		if (ctrl && ImGui.IsKeyPressed(ImGui.Key.D) && !modelling)
			DuplicateSelected();
		// While rigging, Ctrl+Z undoes the rig's changes (RigEditor.bf).
		if (ctrl && ImGui.IsKeyPressed(ImGui.Key.Z))
		{
			let redo = ImGui.IsKeyDown(ImGui.Key.LeftShift);
			if (!SpriteUndo(redo) && !TilemapUndo(redo) && !RigUndo(redo))
			{
				if (redo)
					Redo();
				else
					Undo();
			}
		}
		if (ctrl && ImGui.IsKeyPressed(ImGui.Key.Y) && !SpriteUndo(true) && !TilemapUndo(true) && !RigUndo(true))
			Redo();
		// Only where objects are picked: the Project panel's Delete is for its assets, and the Inspector's must not
		// take away the object it shows.
		if (ImGui.IsKeyPressed(ImGui.Key.Delete) && !modelling && (mHierarchyFocused || mSceneFocused) && !(mSceneFocused && RemoveCurvePoint(Selected)))
			DeleteSelected();
		if (!mFlying)
			HandleViewKeys(ctrl);
		if (!mFlying && !ctrl)
		{
			if (ImGui.IsKeyPressed(ImGui.Key.W))
				mGizmoOperation = 0;
			if (ImGui.IsKeyPressed(ImGui.Key.E) && !modelling)
				mGizmoOperation = 1;
			if (ImGui.IsKeyPressed(ImGui.Key.R) && !modelling)
				mGizmoOperation = 2;
			if (ImGui.IsKeyPressed(ImGui.Key.T))
				mGizmoOperation = 3;
			if (ImGui.IsKeyPressed(ImGui.Key.End) && Selected != null)
				DropToSurface(Selected);
			if (ImGui.IsKeyPressed(ImGui.Key.LeftBracket, true))
				TurnSelected(-mSnapRotate);
			if (ImGui.IsKeyPressed(ImGui.Key.RightBracket, true))
				TurnSelected(mSnapRotate);
			// F frames in the view the pointer is over (a Model View, or else the Scene view).
			if (ImGui.IsKeyPressed(ImGui.Key.F) && !modelling && !FrameKeyModelView())
				FocusSelected();
		}
	}
}
