using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// Several objects selected at once in the Hierarchy (Ctrl+click adds or takes away one, Shift+click takes all between):
/// they are moved to a parent, deleted and duplicated together. The Inspector and the gizmos work on one, mSelectedId.
extension EditorApp
{
	uint32 mSelectedPrimary;
	HashSet<uint32> mAlsoSelected = new .() ~ delete _;
	// The Hierarchy's rows from top to bottom, this frame's so far and the last whole one.
	List<uint32> mHierarchyRows = new .() ~ delete _;
	List<uint32> mHierarchyRowsShown = new .() ~ delete _;

	bool IsObjectSelected(uint32 id) => id != 0 && (id == mSelectedPrimary || mAlsoSelected.Contains(id));

	/// The selected objects in the Hierarchy's order, without those beneath another selected one.
	void SelectedObjects(List<GameObject> found)
	{
		void Walk(GameObject object)
		{
			if (object.IsDestroyed)
				return;
			if (IsObjectSelected(object.Id))
			{
				found.Add(object);
				return;
			}
			for (let child in object.Transform.Children)
				Walk(child.GameObject);
		}
		if (mSelectedPrimary != 0)
		{
			for (let root in mScene.Roots)
				Walk(root);
		}
	}

	/// Shows one of the selected objects in the Inspector, keeping the rest selected.
	void ShowSelected(uint32 id)
	{
		if (id == mSelectedPrimary)
			return;
		mAlsoSelected.Remove(id);
		if (mSelectedPrimary != 0)
			mAlsoSelected.Add(mSelectedPrimary);
		mSelectedPrimary = id;
	}

	void ToggleSelected(uint32 id)
	{
		if (!IsObjectSelected(id))
			ShowSelected(id);
		else if (!mAlsoSelected.Remove(id))
		{
			mSelectedPrimary = 0;
			for (let other in mAlsoSelected)
			{
				mSelectedPrimary = other;
				break;
			}
			mAlsoSelected.Remove(mSelectedPrimary);
		}
	}

	/// Selects every row from the one in the Inspector to this one.
	void SelectRowsTo(uint32 id)
	{
		let from = mHierarchyRowsShown.IndexOf(mSelectedPrimary), to = mHierarchyRowsShown.IndexOf(id);
		if (from < 0 || to < 0)
		{
			mSelectedId = id;
			return;
		}
		mAlsoSelected.Clear();
		for (int i = Math.Min(from, to); i <= Math.Max(from, to); i++)
		{
			if (i != from)
				mAlsoSelected.Add(mHierarchyRowsShown[i]);
		}
	}

	/// Moves a dragged object under a parent (null for none), and the rest of the selection with it if it is in it.
	void DropObjects(uint32 draggedId, GameObject parent)
	{
		List<GameObject> moved = scope .();
		if (IsObjectSelected(draggedId) && !mAlsoSelected.IsEmpty)
			SelectedObjects(moved);
		else if (let dragged = mScene.FindById(draggedId))
			moved.Add(dragged);
		bool folders = false;
		for (let object in moved)
		{
			if (object == parent)
				continue;
			folders |= object.IsFolder || (parent != null && parent.IsFolder);
			object.Transform.SetParent(parent?.Transform);
			MarkDirty();
		}
		if (folders && parent != null)
			StreamingFolderMoved();
	}
}
