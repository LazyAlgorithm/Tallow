using System;
using System.Collections;
using System.IO;
using Tallow;
using Bgfx;

namespace Tallow.Editor;

/// The Hierarchy panel.
extension EditorApp
{
	// The row pressed with the left button, selected when the button is let go over it (0: none, or it became a drag).
	uint32 mHierarchyPressed;
	/// Where the Hierarchy is docked, so the UI editor's element tree can sit beside it.
	uint32 mHierarchyDock;
	uint32 mHierarchyDoubleClicked;
	uint32 mHierarchyRenaming;
	String mHierarchyRenameText = new .() ~ delete _;
	bool mHierarchyRenameFocus;

	void BeginHierarchyRename(GameObject gameObject)
	{
		if (gameObject == null || mPlay != .Edit)
			return;
		mHierarchyRenaming = gameObject.Id;
		mHierarchyRenameText.Set(gameObject.Name);
		mHierarchyRenameFocus = true;
	}

	void FinishHierarchyRename(bool commit)
	{
		let gameObject = mScene.FindById(mHierarchyRenaming);
		if (commit && gameObject != null && !mHierarchyRenameText.IsEmpty &&
			gameObject.Name != mHierarchyRenameText)
		{
			gameObject.Name.Set(mHierarchyRenameText);
			if (mInspectorLock == gameObject.Id)
				mInspectorLockName.Set(gameObject.Name);
			MarkDirty();
		}
		mHierarchyRenaming = 0;
		mHierarchyRenameFocus = false;
	}

	/// Chosen in an object's menu; opened before the list is drawn, as it replaces the scene.
	String mPrefabToOpen = new .() ~ delete _;
	uint32 mPrefabToReset;
	/// Only this value of it (PrefabLinks' name for it); empty: all.
	String mPrefabKeyToReset = new .() ~ delete _;
	/// The objects of placed prefabs drawn so far: a second of the same is a copy made here.
	HashSet<uint64> mHierarchyPrefabSeen = new .() ~ delete _;

	void DrawHierarchy()
	{
		if (mPrefabToReset != 0)
		{
			if (let placed = mScene.FindById(mPrefabToReset))
				ResetToPrefab(placed, mPrefabKeyToReset);
			mPrefabToReset = 0;
			mPrefabKeyToReset.Clear();
		}
		if (!mPrefabToOpen.IsEmpty)
		{
			OpenPrefab(Assets.ResolvePath(mPrefabToOpen, .. scope .()));
			mPrefabToOpen.Clear();
		}
		mHierarchyFocused = false;
		if (ImGui.Begin("Hierarchy"))
		{
			let hierarchyDock = ImGui.GetWindowDockID();
			if (hierarchyDock != 0)
				mHierarchyDock = hierarchyDock;
			mHierarchyFocused = ImGui.IsWindowFocused(ImGui.HoveredFlags.ChildWindows);
			DrawPrefabBar();
			if (ImGui.Button("+"))
				ImGui.OpenPopup("CreateObject");
			if (ImGui.BeginPopup("CreateObject"))
			{
				DrawCreateMenu();
				ImGui.EndPopup();
			}
			ImGui.SameLine();
			ImGui.SetNextItemWidth(-1);
			ImGui.InputText("##search", mHierarchySearch, 0, "Search");
			ImGui.Separator();

			ImGui.BeginChild("tree");
			// The eyes and locks have a column of their own at the left (SceneVisibility.bf).
			let gutterLeft = ImGui.GetCursorScreenPos().x;
			mHierarchyGutter = gutterLeft;
			ImGui.Indent(VisibilityGutterWidth);
			let sceneLabel = scope String();
			sceneLabel.AppendF("{}{}", mScene.Name, mDirty ? "*" : "");
			if (ImGui.TreeNode(sceneLabel.CStr(), ImGui.TreeFlags.DefaultOpen | ImGui.TreeFlags.SpanAvailWidth))
			{
				mHierarchyRows.Clear();
				mHierarchyPrefabSeen.Clear();
				for (int i = 0; i < mScene.Roots.Count; i++)
					DrawHierarchyNode(mScene.Roots[i]);
				Swap!(mHierarchyRows, mHierarchyRowsShown);
				ImGui.TreePop();
			}
			// Empty space: click to deselect, drop to un-parent, right click to create.
			ImGui.Unindent(VisibilityGutterWidth);
			EndVisibilityDrag();
			let avail = ImGui.GetContentRegionAvail();
			ImGui.InvisibleButton("##empty", .(Math.Max(avail.x, 1), Math.Max(avail.y, 40)));
			if (ImGui.IsItemClicked(0) && !OverVisibilityGutter(gutterLeft))
				mSelectedId = 0;
			if (ImGui.BeginDragDropTarget())
			{
				let payload = ImGui.AcceptDragDropPayload("GAMEOBJECT");
				if (payload != null)
					DropObjects(*(uint32*)payload.data, null);
				let asset = ImGui.AcceptDragDropPayload("ASSET");
				if (asset != null)
				{
					mSelectedId = 0;
					DropAssetIntoScene(StringView((char8*)asset.data, asset.dataSize), false, 0.5f, 0.5f);
				}
				ImGui.EndDragDropTarget();
			}
			if (ImGui.BeginPopupContextItem("HierarchyContext"))
			{
				DrawCreateMenu();
				ImGui.EndPopup();
			}
			ImGui.EndChild();
		}
		ImGui.End();
	}

	bool HoldsSelected(GameObject gameObject)
	{
		if (Selected?.Transform.IsChildOf(gameObject.Transform) ?? false)
			return true;
		for (let id in mAlsoSelected)
		{
			if (mScene.FindById(id)?.Transform.IsChildOf(gameObject.Transform) ?? false)
				return true;
		}
		return false;
	}

	/// What an object is to the placed prefabs. placed: one itself; member: part of the one it is in; nested: such a part
	/// that is a prefab in that one's file; added: in one, but put there in this scene.
	(bool placed, bool member, bool nested, bool added) PrefabRoleOf(GameObject gameObject)
	{
		let link = gameObject.PrefabLink;
		let placed = link != null && !link.path.IsEmpty;
		let outer = PrefabLinks.RootOf(placed ? gameObject.Transform.Parent?.GameObject : gameObject);
		if (outer == null)
			return (placed, false, false, false);
		let member = !placed && link != null && link.id != 0 && mHierarchyPrefabSeen.Add(((uint64)outer.Id << 32) | link.id);
		return (placed, member, member && PrefabLinks.IsNested(outer.PrefabLink.path, link.id), !member);
	}

	void DrawHierarchyNode(GameObject gameObject)
	{
		if (gameObject.Transient || gameObject.IsDestroyed)
			return;
		int visibleChildren = 0;
		for (let child in gameObject.Transform.Children)
		{
			if (!child.GameObject.Transient)
				visibleChildren++;
		}
		if (!mHierarchySearch.IsEmpty && visibleChildren == 0 && !gameObject.Name.Contains(mHierarchySearch, true))
			return;

		var flags = ImGui.TreeFlags.OpenOnArrow | ImGui.TreeFlags.SpanAvailWidth | ImGui.TreeFlags.OpenOnDoubleClick;
		if (visibleChildren == 0)
			flags |= ImGui.TreeFlags.Leaf;
		mHierarchyRows.Add(gameObject.Id);
		if (IsObjectSelected(gameObject.Id))
			flags |= ImGui.TreeFlags.Selected;
		let inactive = !gameObject.ActiveInHierarchy;
		if (inactive)
			ImGui.PushStyleColor(ImGui.Col.Text, EditorTheme.TextDim);
		ImGui.PushID((int32)gameObject.Id);
		DrawVisibilityButtons(gameObject, mHierarchyGutter);
		let role = PrefabRoleOf(gameObject);
		let isPrefab = role.placed || role.nested;
		let nodeLabel = scope String();
		nodeLabel.AppendF("{}  {}{}###node", StringView(isPrefab ? Icons.Prefab : ObjectIcon(gameObject)), gameObject.Name.IsEmpty ? "(unnamed)" : (StringView)gameObject.Name,
			role.added ? "  +" : "");
		let color = role.placed ? EditorTheme.Info : gameObject.IsFolder ? Icons.FolderColor :
			role.member ? Color.Lerp(EditorTheme.Text, EditorTheme.Info, 0.5f) : EditorTheme.Text;
		if (!inactive)
			ImGui.PushStyleColor(ImGui.Col.Text, color);
		let open = ImGui.TreeNode(nodeLabel.CStr(), flags);
		ImGui.PopStyleColor();
		// What is selected is folded away in here.
		if (!open && visibleChildren > 0 && !IsObjectSelected(gameObject.Id) && HoldsSelected(gameObject))
			ImGui.DrawRect(ImGui.GetItemRectMin(), ImGui.GetItemRectMax(), EditorTheme.Accent, 2, 1);
		// Selected when the click is let go, not when it is pressed: dragging the row (into an Inspector field, or onto
		// another object) leaves the selection, and so the Inspector, as it was.
		if (ImGui.IsItemClicked(0) && !ImGui.IsItemToggledOpen() && mVisibilityDrag == .None)
			mHierarchyPressed = gameObject.Id;
		if (ImGui.IsItemHovered() && ImGui.IsMouseDoubleClicked(0))
		{
			mHierarchyDoubleClicked = gameObject.Id;
			mSelectedId = gameObject.Id;
			FocusSelected();
		}
		if (mHierarchyPressed == gameObject.Id && ImGui.IsMouseReleased(0))
		{
			if (ImGui.IsItemHovered() && ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
				ToggleSelected(gameObject.Id);
			else if (ImGui.IsItemHovered() && ImGui.IsKeyDown(ImGui.Key.LeftShift))
				SelectRowsTo(gameObject.Id);
			else if (ImGui.IsItemHovered())
			{
				let alreadySelected = mSelectedId == gameObject.Id && mAlsoSelected.IsEmpty;
				mSelectedId = gameObject.Id;
				// A second deliberate click renames the selected item; a
				// double-click still frames it, and a drag never starts editing.
				if (alreadySelected && mHierarchyDoubleClicked != gameObject.Id)
					BeginHierarchyRename(gameObject);
			}
			mHierarchyPressed = 0;
			mHierarchyDoubleClicked = 0;
		}
		if (gameObject.Id == mSelectedId && mHierarchyRenaming == 0 &&
			ImGui.IsWindowFocused() && ImGui.IsKeyPressed(ImGui.Key.F2))
			BeginHierarchyRename(gameObject);
		if (ImGui.BeginPopupContextItem())
		{
			if (IsObjectSelected(gameObject.Id))
				ShowSelected(gameObject.Id);
			else
				mSelectedId = gameObject.Id;
			if (ImGui.MenuItem("Rename", "F2"))
				BeginHierarchyRename(gameObject);
			if (ImGui.MenuItem("Duplicate"))
				DuplicateSelected();
			if (ImGui.MenuItem("Delete"))
				DeleteSelected();
			if (ImGui.MenuItem("Frame in Scene"))
				FocusSelected();
			if (ImGui.MenuItem("Save as Prefab"))
				SaveSelectedAsPrefab();
			if (let placed = PrefabLinks.RootOf(gameObject))
			{
				if (ImGui.MenuItem("Open Prefab"))
					mPrefabToOpen.Set(placed.PrefabLink.path);
				if (ImGui.MenuItem("Reset to Prefab"))
					mPrefabToReset = placed.Id;
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip(scope $"Undoes what was changed on {placed.Name}. Its name, its place and objects added to it stay.");
				if (ImGui.MenuItem("Unlink from Prefab"))
				{
					PrefabLinks.Unlink(placed);
					MarkDirty();
				}
				else if (ImGui.IsItemHovered())
					ImGui.SetTooltip(scope $"{placed.Name} no longer follows {placed.PrefabLink.path}.");
			}
			else if (!gameObject.IsFolder)
				DrawLinkToPrefabMenu();
			ImGui.Separator();
			DrawCreateMenu();
			ImGui.EndPopup();
		}
		if (mHierarchyRenaming != gameObject.Id && ImGui.BeginDragDropSource())
		{
			mHierarchyPressed = 0;
			var id = gameObject.Id;
			ImGui.SetDragDropPayload("GAMEOBJECT", &id, sizeof(uint32));
			if (IsObjectSelected(id) && !mAlsoSelected.IsEmpty)
				ImGui.Text(scope $"{mAlsoSelected.Count + 1} objects");
			else
				ImGui.Text(gameObject.Name);
			ImGui.EndDragDropSource();
		}
		if (ImGui.BeginDragDropTarget())
		{
			let payload = ImGui.AcceptDragDropPayload("GAMEOBJECT");
			if (payload != null)
				DropObjects(*(uint32*)payload.data, gameObject);
			// A C# source dragged from the Project panel attaches its managed
			// component to this exact object, not to the current selection.
			let asset = ImGui.AcceptDragDropPayload("ASSET");
			if (asset != null && !gameObject.IsFolder)
			{
				let relative = StringView((char8*)asset.data, asset.dataSize);
				if (relative.EndsWith(".cs", .OrdinalIgnoreCase))
				{
					let absolute = scope String();
					Assets.ResolvePath(relative, absolute);
					mSelectedId = gameObject.Id;
					AttachManagedScriptAsset(gameObject, absolute);
				}
				else if (HasExtension(relative, ".tmat"))
					DropMaterialOn(gameObject, relative);
			}
			ImGui.EndDragDropTarget();
		}
		if (mHierarchyRenaming == gameObject.Id)
		{
			// Overlay the label, retaining the TreeNode's expand/collapse
			// affordance and its stable row rectangle for dragging.
			let afterRow = ImGui.GetCursorScreenPos();
			let row = ImGui.GetItemRectMin();
			ImGui.SetCursorScreenPos(.(row.x + 30, row.y));
			ImGui.SetNextItemWidth(Math.Max(ImGui.GetContentRegionAvail().x - 6, 90));
			if (mHierarchyRenameFocus)
			{
				ImGui.SetKeyboardFocusHere();
				mHierarchyRenameFocus = false;
			}
			let confirmed = ImGui.InputText("##hierarchyrename", mHierarchyRenameText, ImGui.InputFlags.EnterReturnsTrue);
			let cancelled = ImGui.IsKeyPressed(ImGui.Key.Escape);
			let finished = ImGui.IsItemDeactivatedAfterEdit() ||
				(ImGui.IsMouseClicked(0) && !ImGui.IsItemHovered() && !ImGui.IsItemActive());
			ImGui.SetCursorScreenPos(afterRow);
			if (confirmed || cancelled || finished)
				FinishHierarchyRename(!cancelled);
		}
		if (open)
		{
			for (int i = 0; i < gameObject.Transform.Children.Count; i++)
				DrawHierarchyNode(gameObject.Transform.Children[i].GameObject);
			ImGui.TreePop();
		}
		ImGui.PopID();
	}
}
