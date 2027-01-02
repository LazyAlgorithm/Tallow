using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// What is selected in the Graph tab (any number of nodes and comment boxes), moving and deleting it, and the graph's
/// undo and redo.
extension EditorApp
{
	// The node and the comment whose values are shown; GraphNode.picked and GraphComment.picked are the whole selection.
	int32 mGraphPrimary;
	int mCommentPrimary = -1;
	bool mGraphFocused;

	/// The node whose values are shown. Setting it selects that node alone (0 deselects the nodes).
	int32 mGraphSelected
	{
		get => mGraphPrimary;
		set
		{
			if (value != 0)
				mCommentSelected = -1;
			mGraphPrimary = value;
			if (mGraph != null)
			{
				for (let node in mGraph.nodes)
					node.picked = node.id == value;
			}
		}
	}

	/// The comment box whose title is shown. Setting it selects that one alone (-1 deselects the comments).
	int mCommentSelected
	{
		get => mCommentPrimary;
		set
		{
			if (value >= 0)
				mGraphSelected = 0;
			mCommentPrimary = value;
			if (mGraph != null)
			{
				for (int i < mGraph.comments.Count)
					mGraph.comments[i].picked = i == value;
			}
		}
	}

	// While the selection is dragged: what moves with it, and whether it has moved yet. A press on something already
	// selected selects it alone only if it is let go without a drag.
	bool mGraphDragging;
	bool mGraphDragMoved;
	int32 mGraphPressedNode;
	int mGraphPressedComment = -1;
	List<GraphNode> mGraphDragNodes = new .() ~ delete _;
	List<GraphComment> mGraphDragComments = new .() ~ delete _;
	// Selecting by dragging over empty canvas.
	bool mMarquee;
	Vector2 mMarqueeStart;

	static bool AddsToSelection => ImGui.IsKeyDown(ImGui.Key.LeftCtrl) || ImGui.IsKeyDown(ImGui.Key.LeftShift);

	void ClickGraphNode(GraphNode node)
	{
		mGraphPressedNode = 0;
		mGraphPressedComment = -1;
		if (AddsToSelection)
		{
			node.picked = !node.picked;
			mGraphPrimary = node.picked ? node.id : 0;
			if (!node.picked)
				return;
		}
		else if (node.picked)
		{
			mGraphPressedNode = node.id;
			mGraphPrimary = node.id;
		}
		else
			mGraphSelected = node.id;
		StartGraphDrag();
	}

	void ClickGraphComment(int index, bool corner)
	{
		mGraphPressedNode = 0;
		mGraphPressedComment = -1;
		let comment = mGraph.comments[index];
		if (corner)
		{
			mCommentSelected = index;
			mCommentResize = index;
			return;
		}
		if (AddsToSelection)
		{
			comment.picked = !comment.picked;
			mCommentPrimary = comment.picked ? index : -1;
			if (!comment.picked)
				return;
		}
		else if (comment.picked)
		{
			mGraphPressedComment = index;
			mCommentPrimary = index;
		}
		else
			mCommentSelected = index;
		StartGraphDrag();
	}

	static bool InsideComment(GraphComment comment, Vector2 min, Vector2 max) => min.x >= comment.position.x && min.y >= comment.position.y
		&& max.x <= comment.position.x + comment.size.x && max.y <= comment.position.y + comment.size.y;

	/// Starts moving the selection; what lies wholly inside a selected comment moves along.
	void StartGraphDrag()
	{
		mGraphDragging = true;
		mGraphDragMoved = false;
		mGraphDragNodes.Clear();
		mGraphDragComments.Clear();
		bool Moves(Vector2 min, Vector2 max, GraphComment itself = null)
		{
			for (let comment in mGraph.comments)
			{
				if (comment.picked && comment != itself && InsideComment(comment, min, max))
					return true;
			}
			return false;
		}
		for (let node in mGraph.nodes)
		{
			if (node.picked || Moves(node.position, node.position + Vector2(NodeWidth, NodeHeight(node))))
				mGraphDragNodes.Add(node);
		}
		for (let comment in mGraph.comments)
		{
			if (comment.picked || Moves(comment.position, comment.position + comment.size, comment))
				mGraphDragComments.Add(comment);
		}
	}

	void DragGraphSelection(float zoom)
	{
		if (!mGraphDragging)
			return;
		if (!ImGui.IsMouseDown(0))
		{
			mGraphDragging = false;
			if (!mGraphDragMoved && mGraphPressedNode != 0)
				mGraphSelected = mGraphPressedNode;
			else if (!mGraphDragMoved && mGraphPressedComment >= 0)
				mCommentSelected = mGraphPressedComment;
			return;
		}
		let delta = Input.MouseDelta / zoom;
		if (delta.x == 0 && delta.y == 0)
			return;
		mGraphDragMoved = true;
		for (let node in mGraphDragNodes)
			node.position = node.position + delta;
		for (let comment in mGraphDragComments)
			comment.position = comment.position + delta;
	}

	void ResizeComment(float zoom)
	{
		if (mCommentResize < 0)
			return;
		if (!ImGui.IsMouseDown(0) || mCommentResize >= mGraph.comments.Count)
		{
			mCommentResize = -1;
			return;
		}
		let delta = Input.MouseDelta / zoom;
		let comment = mGraph.comments[mCommentResize];
		comment.size = .(Math.Max(comment.size.x + delta.x, 120), Math.Max(comment.size.y + delta.y, CommentTitleHeight + 40));
	}

	void StartMarquee(Vector2 graphMouse)
	{
		if (!AddsToSelection)
		{
			mGraphSelected = 0;
			mCommentSelected = -1;
		}
		mMarquee = true;
		mMarqueeStart = graphMouse;
	}

	/// Draws the selection rectangle, and when it is let go selects the nodes it touches and the comments it covers.
	void DragMarquee(CanvasView canvas)
	{
		if (!mMarquee)
			return;
		let end = canvas.GraphMouse;
		let min = Vector2(Math.Min(mMarqueeStart.x, end.x), Math.Min(mMarqueeStart.y, end.y));
		let max = Vector2(Math.Max(mMarqueeStart.x, end.x), Math.Max(mMarqueeStart.y, end.y));
		if (ImGui.IsMouseDown(0))
		{
			ImGui.DrawRectFilled(canvas.ToScreen(min), canvas.ToScreen(max), .(1, 0.70f, 0.20f, 0.12f), 0);
			ImGui.DrawRect(canvas.ToScreen(min), canvas.ToScreen(max), .(1, 0.70f, 0.20f, 0.8f), 0, 1);
			return;
		}
		mMarquee = false;
		// A plain click on nothing.
		if ((max.x - min.x) * canvas.zoom < 3 && (max.y - min.y) * canvas.zoom < 3)
			return;
		for (let node in mGraph.nodes)
		{
			if (node.position.x <= max.x && node.position.y <= max.y && node.position.x + NodeWidth >= min.x && node.position.y + NodeHeight(node) >= min.y)
			{
				node.picked = true;
				mGraphPrimary = node.id;
			}
		}
		for (let comment in mGraph.comments)
		{
			if (comment.position.x >= min.x && comment.position.y >= min.y && comment.position.x + comment.size.x <= max.x && comment.position.y + comment.size.y <= max.y)
				comment.picked = true;
		}
	}

	/// Deletes the selected nodes and comment boxes. A box that goes leaves the nodes in it.
	void DeleteGraphSelection()
	{
		for (int i = mGraph.nodes.Count - 1; i >= 0; i--)
		{
			if (mGraph.nodes[i].picked)
				mGraph.RemoveNode(mGraph.nodes[i]);
		}
		for (int i = mGraph.comments.Count - 1; i >= 0; i--)
		{
			if (!mGraph.comments[i].picked)
				continue;
			delete mGraph.comments[i];
			mGraph.comments.RemoveAt(i);
		}
		mGraphSelected = 0;
		mCommentSelected = -1;
		mGraphDragging = false;
	}

	// ---- undo: the graph's text before each step, as the scene's is (Undo.bf) ----

	List<String> mGraphUndo = new .() ~ DeleteContainerAndItems!(_);
	List<String> mGraphRedo = new .() ~ DeleteContainerAndItems!(_);
	String mGraphBaseline = new .() ~ delete _;

	void ResetGraphUndo()
	{
		ClearAndDeleteItems!(mGraphUndo);
		ClearAndDeleteItems!(mGraphRedo);
		mGraph.Write(mGraphBaseline..Clear());
	}

	/// Records what changed since the last step, once the mouse and any field are let go: a whole drag is one step.
	void CommitGraphUndo()
	{
		if (mGraph == null || mLinking || ImGui.IsAnyItemActive() || ImGui.IsMouseDown(0))
			return;
		let current = mGraph.Write(.. scope .());
		if (current == mGraphBaseline)
			return;
		mGraphUndo.Add(new String(mGraphBaseline));
		if (mGraphUndo.Count > MaxUndo)
		{
			delete mGraphUndo[0];
			mGraphUndo.RemoveAt(0);
		}
		ClearAndDeleteItems!(mGraphRedo);
		mGraphBaseline.Set(current);
	}

	void GraphUndo(bool redo)
	{
		if (mGraph == null || mLinking || ImGui.IsMouseDown(0))
			return;
		CommitGraphUndo();
		let from = redo ? mGraphRedo : mGraphUndo;
		if (from.IsEmpty)
			return;
		(redo ? mGraphUndo : mGraphRedo).Add(new String(mGraphBaseline));
		let text = from.PopBack();
		ReadGraphKeepingSelection(text);
		delete text;
		mGraph.Write(mGraphBaseline..Clear());
		mGraphDirty = GraphChanged();
	}

	/// Replaces the open graph with this text. What was selected still is, if it is still there.
	void ReadGraphKeepingSelection(StringView text)
	{
		let nodes = scope HashSet<int32>();
		for (let node in mGraph.nodes)
			if (node.picked) nodes.Add(node.id);
		let comments = scope List<bool>();
		for (let comment in mGraph.comments)
			comments.Add(comment.picked);
		// These point at, or count, what is about to be replaced.
		mGraphDragging = mMarquee = mLinking = false;
		mGraphDragNodes.Clear();
		mGraphDragComments.Clear();
		mCommentResize = -1;
		mGraphHoverLink = -1;
		mVariableEditing = -1;
		mGraph.Read(text);
		mGraph.Validate();
		for (let node in mGraph.nodes)
			node.picked = nodes.Contains(node.id);
		// Comments have no ids: they are the same ones when there are as many.
		let same = comments.Count == mGraph.comments.Count;
		for (int i < mGraph.comments.Count)
			mGraph.comments[i].picked = same && comments[i];
		if (mGraph.Find(mGraphPrimary) == null)
			mGraphPrimary = 0;
		if (!same)
			mCommentPrimary = -1;
	}

	int mGraphLibrary;

	/// The nodes the open graph is made of changed (a data type's fields, a script's methods): makes it again from the
	/// new ones, as opening it again would. Its undo steps stay.
	void FollowNodeLibrary()
	{
		if (mGraph == null || mGraphLibrary == NodeLibrary.Generation)
			return;
		mGraphLibrary = NodeLibrary.Generation;
		var unsaved = GraphChanged();
		let count = mGraph.nodes.Count;
		ReadGraphKeepingSelection(mGraph.Write(.. scope .()));
		mGraph.Write(mGraphBaseline..Clear());
		// Nodes of a type that is gone are dropped: that is a change, which the file does not have yet.
		unsaved |= mGraph.nodes.Count != count;
		if (!unsaved)
			mGraphSaved.Set(mGraphBaseline);
		mGraphDirty = unsaved;
		// Nothing holds the old nodes now.
		NodeLibrary.FreeRetired();
	}
}
