using System;
using System.Collections;

namespace Tallow;

/// What a canvas drag of a vector tool changes.
enum ImageVectorDrag : uint8 { None, Nodes, Anchor, Handle, PullHandles, Shape, Box, Marquee }

/// D7c: the vector half of `ImageEditorSession` - every vector tool and panel command of the image editor window,
/// without UI. Each command or canvas drag on the active vector layer is one undo step: a drag (or a held slider)
/// rewrites the layer's source from the text it started with, so the canvas shows the real rasterized result, and
/// records one `ImageVectorSourceEdit` when released. Pointer positions are canvas coordinates; the drawing lives in
/// layer space (canvas minus the layer offset). See docs/2d-suite/evidence/d7/editor-tools.md.
extension ImageEditorSession
{
	/// Screen pixels within which a handle, anchor or outline is hit and snapping reaches.
	public const float VectorReach = 6;
	/// Screen pixels the pointer must travel before a press becomes a drag.
	public const float VectorDragStart = 3;

	/// Style of the next path created.
	public VectorStyle vectorStyle = .() { fill = true, fillColor = .(69, 123, 157, 255), stroke = true, strokeColor = .(38, 70, 83, 255),
		strokeWidth = 2, join = .Miter, cap = .Butt, miterLimit = 4, fillRule = .NonZero };
	public float cornerRadius;
	public int32 polygonSides = 5;
	/// Inner / outer radius of a star; 0 draws a regular polygon.
	public float starRatio;
	public bool snapToGrid;
	/// Canvas pixels.
	public float gridSize = 8;
	public bool snapToPoints = true;
	/// Shift: add to or remove from the object selection.
	public bool extendSelection;
	/// Ctrl: Select Object picks the path inside a group; Edit Points inserts on a curve or pulls handles out.
	public bool editModifier;
	/// Selected node IDs of the active vector layer.
	public List<uint32> vectorSelection = new .() ~ delete _;
	/// Anchor of the one selected path, or -1.
	public int selectedPoint = -1;
	/// The open path the pen is extending, or 0.
	public uint32 penPath;
	uint32 mSelectionLayer;

	// the parsed active layer, for drawing overlays and hit tests
	VectorDrawing mVectorView = new .() ~ delete _;
	String mVectorViewSource = new .() ~ delete _;
	uint32 mVectorViewLayer;
	bool mVectorViewOk;

	// an edit shown on the layer but not recorded yet
	uint32 mVectorLive;
	String mVectorLiveBefore = new .() ~ delete _;

	ImageVectorDrag mVectorDrag;
	public ImageVectorDrag VectorDragKind => mVectorDrag;
	/// Pointer position at the press, drawing space.
	Vector2 mVectorPress;
	bool mVectorMoved;
	uint32 mDragPath;
	int mDragPoint;
	bool mDragOutHandle;
	/// Drawing-space position at the press of what is dragged (anchor, handle end, selection corner or shape start).
	Vector2 mDragOrigin;
	List<uint32> mDragNodes = new .() ~ delete _;
	bool mPenCreates;
	uint32 mDragCreated;
	/// What was selected at the press, which a Shift marquee adds to.
	List<uint32> mMarqueeBase = new .() ~ delete _;
	/// The copies an Alt-drag leaves the originals behind for.
	List<uint32> mDragCopies = new .() ~ delete _;
	bool mDragCopy;

	void ResetVectorState()
	{
		vectorSelection.Clear();
		selectedPoint = -1; penPath = 0; mSelectionLayer = 0;
		mVectorViewLayer = 0; mVectorViewSource.Clear();
		mVectorLive = 0;
	}

	// ---- the active drawing ----

	/// The parsed drawing of the active vector layer, valid until the next edit; null for a raster layer or source
	/// this engine cannot read.
	public VectorDrawing ActiveDrawing
	{
		get
		{
			let layer = ActiveLayer;
			if (layer == null || layer.kind != .Vector) return null;
			if (mVectorViewLayer != layer.id || mVectorViewSource != layer.vectorSource)
			{
				mVectorViewLayer = layer.id;
				mVectorViewSource.Set(layer.vectorSource);
				mVectorViewOk = mVectorView.Parse(layer.vectorSource, scope .());
			}
			return mVectorViewOk ? mVectorView : null;
		}
	}

	/// Drops selected nodes, points and the pen path that no longer exist (undo, delete, another layer).
	public void SyncVectorSelection()
	{
		if (mSelectionLayer != activeLayerId)
		{
			vectorSelection.Clear(); selectedPoint = -1; penPath = 0;
			mSelectionLayer = activeLayerId;
		}
		let drawing = ActiveDrawing;
		if (drawing == null) { vectorSelection.Clear(); selectedPoint = -1; penPath = 0; return; }
		for (int i = vectorSelection.Count - 1; i >= 0; i--)
			if (drawing.Find(vectorSelection[i]) == null) vectorSelection.RemoveAt(i);
		let path = SelectedPath;
		if (path == null || selectedPoint >= path.points.Count) selectedPoint = -1;
		if (penPath != 0)
		{
			let pen = drawing.Find(penPath);
			if (pen == null || pen.kind != .Path || pen.closed) penPath = 0;
		}
	}

	/// The one selected node when it is a path.
	public VectorNode SelectedPath
	{
		get
		{
			if (vectorSelection.Count != 1 || mSelectionLayer != activeLayerId) return null;
			let node = ActiveDrawing?.Find(vectorSelection[0]);
			return node != null && node.kind == .Path ? node : null;
		}
	}

	ImageLayer VectorLayer()
	{
		let layer = ActiveLayer;
		if (layer == null) { status.Set("No layer is selected."); return null; }
		if (layer.kind != .Vector) { status.Set(scope $"{layer.name} is a raster layer; pick or add a vector layer for vector tools."); return null; }
		let error = scope String();
		if (ActiveDrawing == null && !scope VectorDrawing().Parse(layer.vectorSource, error))
		{
			status.Set(scope $"{layer.name} cannot be edited: {error}");
			return null;
		}
		return layer;
	}

	// ---- live edits ----

	bool BeginVectorLive()
	{
		if (mVectorLive != 0 && mVectorLive == activeLayerId) return true;
		CommitVectorLive();
		let layer = VectorLayer();
		if (layer == null) return false;
		mVectorLive = layer.id;
		mVectorLiveBefore.Set(layer.vectorSource);
		return true;
	}

	/// Shows `edit` applied to the drawing as it was when the live edit began. False (the drawing as it was) when the
	/// edit declines or its result could not be read back, e.g. coordinates out of range.
	bool ApplyVectorLive(delegate bool(VectorDrawing drawing) edit)
	{
		let layer = document.Find(mVectorLive);
		if (layer == null) return false;
		let drawing = scope VectorDrawing();
		let error = scope String();
		if (!drawing.Parse(mVectorLiveBefore, error)) { status.Set(error); return false; }
		let before = drawing.Serialize(.. scope .());
		bool ok = edit(drawing);
		let after = scope String();
		if (ok)
		{
			drawing.Serialize(after);
			if (!scope VectorDrawing().Parse(after, error)) { status.Set(error); ok = false; }
		}
		// an unchanged drawing keeps its source text byte for byte
		layer.vectorSource.Set(ok && after != before ? after : mVectorLiveBefore);
		Touch();
		return ok;
	}

	/// Records the live edit as one undo step (none when nothing changed).
	bool CommitVectorLive()
	{
		if (mVectorLive == 0) return false;
		let layer = document.Find(mVectorLive);
		mVectorLive = 0;
		if (layer == null) return false;
		let after = scope String(layer.vectorSource);
		layer.vectorSource.Set(mVectorLiveBefore);
		if (after == mVectorLiveBefore) return false;
		let error = scope String();
		if (!document.SetVectorSource(layer, after, error)) { status.Set(error); return false; }
		Touch();
		return true;
	}

	void CancelVectorLive()
	{
		if (mVectorLive == 0) return;
		let layer = document.Find(mVectorLive);
		mVectorLive = 0;
		if (layer == null) return;
		layer.vectorSource.Set(mVectorLiveBefore);
		Touch();
	}

	/// One command on the active vector layer: true when it recorded an undo step.
	bool EditActiveVector(delegate bool(VectorDrawing drawing) edit)
	{
		CancelDrag();
		SyncVectorSelection();
		if (!BeginVectorLive()) return false;
		if (!ApplyVectorLive(edit)) { CancelVectorLive(); return false; }
		let recorded = CommitVectorLive();
		SyncVectorSelection();
		return recorded;
	}

	// ---- coordinates, snapping and hit tests ----

	Vector2 ToDrawing(ImagePoint canvas)
	{
		let layer = ActiveLayer;
		return .(canvas.x - (layer?.x ?? 0), canvas.y - (layer?.y ?? 0));
	}

	/// A drawing-space position snapped as the toggles say; guides and the grid are in canvas pixels.
	public Vector2 SnapDrawing(VectorDrawing drawing, Vector2 position, uint32 excludePath = 0, int excludePoint = -1)
	{
		let layer = ActiveLayer;
		let ox = (float)(layer?.x ?? 0), oy = (float)(layer?.y ?? 0);
		VectorSnapSettings settings = .() {
			grid = snapToGrid ? gridSize : 0, gridOrigin = .(-ox, -oy), guides = showGuides && snapToGuides,
			points = snapToPoints, threshold = VectorReach / zoom };
		let guides = scope List<ImageGuide>();
		for (var guide in document.guides)
		{
			guide.position -= guide.vertical ? ox : oy;
			guides.Add(guide);
		}
		return drawing.Snap(position, settings, guides, excludePath, excludePoint).position;
	}

	/// A path as a polyline in the space `world` maps to, for hit tests and the window's outlines.
	public static void FlattenPath(VectorNode node, VectorAffine world, List<Vector2> outPoints)
	{
		const int Steps = 24;
		if (node.SegmentCount == 0)
		{
			if (!node.points.IsEmpty) outPoints.Add(world.Apply(node.points[0].position));
			return;
		}
		for (int i < node.SegmentCount)
		{
			node.Segment(i, let p0, let p1, let p2, let p3);
			for (int k = i == 0 ? 0 : 1; k <= Steps; k++)
				outPoints.Add(world.Apply(VectorDrawing.Evaluate(p0, p1, p2, p3, (float)k / Steps)));
		}
	}

	static float SegmentDistance(Vector2 p, Vector2 a, Vector2 b)
	{
		let along = b - a;
		let squared = along.x * along.x + along.y * along.y;
		let t = squared > 0 ? Math.Clamp(((p.x - a.x) * along.x + (p.y - a.y) * along.y) / squared, 0, 1) : 0;
		return (a + along * t - p).Length;
	}

	/// Inside the fill, or within `reach` of the outline (plus half the stroke).
	static bool HitPath(VectorNode node, VectorAffine world, Vector2 p, float reach)
	{
		let line = scope List<Vector2>();
		FlattenPath(node, world, line);
		if (line.IsEmpty) return false;
		let style = node.style;
		if (style.fill && line.Count >= 3)
		{
			int winding = 0, crossings = 0;
			for (int i < line.Count)
			{
				let a = line[i], b = line[(i + 1) % line.Count];
				if ((a.y <= p.y) == (b.y <= p.y)) continue;
				if (a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) <= p.x) continue;
				winding += b.y > a.y ? 1 : -1;
				crossings++;
			}
			if (style.fillRule == .NonZero ? winding != 0 : (crossings & 1) != 0) return true;
		}
		let near = reach + (style.stroke ? style.strokeWidth * 0.5f * Math.Sqrt(Math.Abs(world.Determinant)) : 0);
		if (line.Count == 1) return (line[0] - p).Length <= near;
		for (int i = 1; i < line.Count; i++)
			if (SegmentDistance(p, line[i - 1], line[i]) <= near) return true;
		return false;
	}

	static uint32 HitNodes(List<VectorNode> nodes, VectorAffine outer, Vector2 p, float reach)
	{
		for (int i = nodes.Count - 1; i >= 0; i--)
		{
			let node = nodes[i];
			let world = outer * node.transform;
			if (node.kind == .Group)
			{
				let hit = HitNodes(node.children, world, p, reach);
				if (hit != 0) return hit;
			}
			else if (HitPath(node, world, p, reach)) return node.id;
		}
		return 0;
	}

	/// The nearest anchor within reach in the paths of `nodes` (topmost wins a tie).
	static void NearestAnchor(List<VectorNode> nodes, VectorAffine outer, Vector2 p, ref float best, ref uint32 path, ref int point)
	{
		for (let node in nodes)
		{
			let world = outer * node.transform;
			if (node.kind == .Group) { NearestAnchor(node.children, world, p, ref best, ref path, ref point); continue; }
			for (int i < node.points.Count)
			{
				let distance = (world.Apply(node.points[i].position) - p).Length;
				if (distance <= best) { best = distance; path = node.id; point = i; }
			}
		}
	}

	/// The curve of `node` nearest to `p`, when within `best` (which then shrinks to its distance).
	static void NearestCurve(VectorNode node, VectorAffine world, Vector2 p, ref float best, ref uint32 path, ref int segment, ref float parameter)
	{
		for (int i < node.SegmentCount)
		{
			node.Segment(i, let p0, let p1, let p2, let p3);
			float nearest = float.MaxValue, at = 0;
			var step = 1.0f / 64;
			for (int k <= 64)
			{
				let distance = (world.Apply(VectorDrawing.Evaluate(p0, p1, p2, p3, k * step)) - p).Length;
				if (distance < nearest) { nearest = distance; at = k * step; }
			}
			for (int refine < 12)
			{
				step *= 0.5f;
				for (let t in float[2](at - step, at + step))
				{
					if (t < 0 || t > 1) continue;
					let distance = (world.Apply(VectorDrawing.Evaluate(p0, p1, p2, p3, t)) - p).Length;
					if (distance < nearest) { nearest = distance; at = t; }
				}
			}
			if (nearest <= best) { best = nearest; path = node.id; segment = i; parameter = Math.Clamp(at, 0.001f, 0.999f); }
		}
	}

	static void NearestCurves(List<VectorNode> nodes, VectorAffine outer, Vector2 p, ref float best, ref uint32 path, ref int segment, ref float parameter)
	{
		for (let node in nodes)
		{
			let world = outer * node.transform;
			if (node.kind == .Group) NearestCurves(node.children, world, p, ref best, ref path, ref segment, ref parameter);
			else NearestCurve(node, world, p, ref best, ref path, ref segment, ref parameter);
		}
	}

	static uint32 ParentOf(VectorDrawing drawing, uint32 id) => drawing.Locate(id, ?, ?, let parent) && parent != null ? parent.id : 0;

	/// The transform of the space `id`'s own transform applies in.
	static VectorAffine ParentWorld(VectorDrawing drawing, uint32 id)
	{
		let parent = ParentOf(drawing, id);
		return parent == 0 ? .Identity : drawing.WorldTransform(parent);
	}

	/// The selected nodes that are not inside another selected node, so a transform applies once.
	void TopSelected(VectorDrawing drawing, List<uint32> outIds)
	{
		for (let id in vectorSelection)
		{
			if (drawing.Find(id) == null) continue;
			bool inside = false;
			for (var parent = ParentOf(drawing, id); parent != 0 && !inside; parent = ParentOf(drawing, parent))
				inside = vectorSelection.Contains(parent);
			if (!inside) outIds.Add(id);
		}
	}

	/// Drawing-space bounds of the selected geometry (stroke width not included).
	public bool SelectionBounds(out Vector2 min, out Vector2 max)
	{
		min = .(float.MaxValue, float.MaxValue); max = .(-float.MaxValue, -float.MaxValue);
		let drawing = ActiveDrawing;
		if (drawing == null) return false;
		for (let id in vectorSelection)
		{
			if (!drawing.Bounds(id, let low, let high)) continue;
			min = .(Math.Min(min.x, low.x), Math.Min(min.y, low.y));
			max = .(Math.Max(max.x, high.x), Math.Max(max.y, high.y));
		}
		return min.x <= max.x;
	}

	// ---- tools and pointer ----

	/// Changes the tool; leaving the pen ends its path.
	public void SelectTool(ImageEditorTool next)
	{
		CancelDrag();
		if (next != .Pen) penPath = 0;
		if (next != .Crop) cropRect = default;
		tool = next;
	}

	/// After a layer is picked: switches to a vector or a raster tool to match its kind.
	public void MatchToolToLayer()
	{
		let layer = ActiveLayer;
		if (layer == null) return;
		if (layer.kind == .Vector && !tool.IsVector) SelectTool(.SelectObject);
		else if (layer.kind == .Raster && tool.IsVector) SelectTool(.Brush);
	}

	/// Ends the pen path (Enter or Escape); the points already placed stay.
	public void FinishPen()
	{
		if (penPath == 0) return;
		penPath = 0;
		Touch();
	}

	void StartVectorDrag(ImageVectorDrag kind, Vector2 press)
	{
		if (!BeginVectorLive()) return;
		mVectorDrag = kind;
		mVectorPress = press;
		mVectorMoved = false;
		mDragging = true;
	}

	void VectorPointerDown(ImagePoint at)
	{
		if (VectorLayer() == null) return;
		SyncVectorSelection();
		if (tool != .Pen) penPath = 0;
		let drawing = ActiveDrawing;
		let p = ToDrawing(at);
		dragStart = dragEnd = at;
		switch (tool)
		{
		case .SelectObject: SelectDown(drawing, p);
		case .EditPoints: PointsDown(drawing, p);
		case .Pen: PenDown(drawing, p);
		default:
			mDragOrigin = SnapDrawing(drawing, p);
			mDragCreated = 0;
			StartVectorDrag(.Shape, p);
		}
		Touch();
	}

	void SelectDown(VectorDrawing drawing, Vector2 p)
	{
		selectedPoint = -1;
		mDragNodes.Clear(); mDragCopies.Clear();
		// the handles around the selection scale it, and just outside a corner rotates
		if (SelectionBounds(let low, let high))
		{
			mBoxStart = .(low, high);
			mBoxHandle = mBoxStart.Hit(p, VectorReach / zoom);
			if (mBoxHandle != .None && mBoxHandle != .Move)
			{
				TopSelected(drawing, mDragNodes);
				StartVectorDrag(.Box, p);
				return;
			}
		}
		let leaf = HitNodes(drawing.nodes, .Identity, p, VectorReach / zoom);
		if (leaf == 0)
		{
			if (!extendSelection) vectorSelection.Clear();
			mMarqueeBase.Clear(); mMarqueeBase.AddRange(vectorSelection);
			StartVectorDrag(.Marquee, p);
			return;
		}
		// an already selected node on the way up, else the outermost group (Ctrl: the path itself)
		var target = leaf;
		bool found = false;
		for (var id = leaf; id != 0 && !found; id = ParentOf(drawing, id))
			if (vectorSelection.Contains(id)) { target = id; found = true; }
		if (!found && !editModifier)
			while (ParentOf(drawing, target) != 0) target = ParentOf(drawing, target);
		if (extendSelection)
		{
			if (vectorSelection.Remove(target)) return;
			vectorSelection.Add(target);
		}
		else if (!vectorSelection.Contains(target))
		{
			vectorSelection.Clear();
			vectorSelection.Add(target);
		}
		TopSelected(drawing, mDragNodes);
		mDragCopy = fromCenter;
		if (!SelectionBounds(let min, ?)) return;
		mDragOrigin = min;
		StartVectorDrag(.Nodes, p);
	}

	void PointsDown(VectorDrawing drawing, Vector2 p)
	{
		let reach = VectorReach / zoom;
		let selected = SelectedPath;
		// the selected anchor's handles lie over everything else
		if (selected != null && selectedPoint >= 0)
		{
			let world = drawing.WorldTransform(selected.id);
			let point = selected.points[selectedPoint];
			for (int side < 2)
			{
				let handle = side == 0 ? point.handleOut : point.handleIn;
				if (handle.x == 0 && handle.y == 0) continue;
				let end = world.Apply(point.position + handle);
				if ((end - p).Length > reach) continue;
				mDragPath = selected.id; mDragPoint = selectedPoint; mDragOutHandle = side == 0; mDragOrigin = end;
				StartVectorDrag(.Handle, p);
				return;
			}
		}
		uint32 path = 0;
		int index = -1;
		float best = reach;
		if (selected != null)
		{
			let world = drawing.WorldTransform(selected.id);
			for (int i < selected.points.Count)
			{
				let distance = (world.Apply(selected.points[i].position) - p).Length;
				if (distance <= best) { best = distance; path = selected.id; index = i; }
			}
		}
		if (path == 0) NearestAnchor(drawing.nodes, .Identity, p, ref best, ref path, ref index);
		if (path != 0)
		{
			vectorSelection.Clear(); vectorSelection.Add(path); selectedPoint = index;
			mDragPath = path; mDragPoint = index;
			mDragOrigin = drawing.WorldTransform(path).Apply(drawing.Find(path).points[index].position);
			StartVectorDrag(editModifier ? .PullHandles : .Anchor, p);
			mPenCreates = false;
			return;
		}
		if (editModifier)
		{
			int segment = -1;
			float parameter = 0;
			best = reach;
			if (selected != null) NearestCurve(selected, drawing.WorldTransform(selected.id), p, ref best, ref path, ref segment, ref parameter);
			if (path == 0) NearestCurves(drawing.nodes, .Identity, p, ref best, ref path, ref segment, ref parameter);
			if (path != 0) { InsertPoint(path, segment, parameter); return; }
		}
		let hit = HitNodes(drawing.nodes, .Identity, p, reach);
		vectorSelection.Clear(); selectedPoint = -1;
		if (hit != 0) vectorSelection.Add(hit);
	}

	void PenDown(VectorDrawing drawing, Vector2 p)
	{
		let pen = penPath != 0 ? drawing.Find(penPath) : null;
		if (pen != null && pen.points.Count >= 2 &&
			(drawing.WorldTransform(pen.id).Apply(pen.points[0].position) - p).Length <= VectorReach / zoom)
		{
			// a click on the first anchor closes the path
			let id = pen.id;
			EditActiveVector(scope (d) => { d.Find(id).closed = true; return true; });
			vectorSelection.Clear(); vectorSelection.Add(id); selectedPoint = 0;
			penPath = 0;
			return;
		}
		mPenCreates = true;
		mDragPath = penPath;
		mDragPoint = pen?.points.Count ?? 0;
		mDragOrigin = SnapDrawing(drawing, p);
		mDragCreated = 0;
		StartVectorDrag(.PullHandles, p);
		if (mVectorDrag != .None) ApplyVectorDrag(p);
	}

	void VectorPointerMove(ImagePoint at)
	{
		dragEnd = at;
		let p = ToDrawing(at);
		if (!mVectorMoved && (p - mVectorPress).Length * zoom < VectorDragStart) return;
		mVectorMoved = true;
		ApplyVectorDrag(p);
	}

	/// Shows the drag with the pointer at `p`, starting from the drawing as it was at the press.
	void ApplyVectorDrag(Vector2 p)
	{
		let start = scope VectorDrawing();
		if (!start.Parse(mVectorLiveBefore, scope .())) return;
		let delta = p - mVectorPress;
		switch (mVectorDrag)
		{
		case .Nodes:
			// snap the selection's top left corner, ignoring the anchors being moved
			let others = scope VectorDrawing();
			if (!others.Parse(mVectorLiveBefore, scope .())) return;
			for (let id in mDragNodes) others.Delete(id);
			var move = SnapDrawing(others, mDragOrigin + delta) - mDragOrigin;
			if (constrain) { if (Math.Abs(move.x) >= Math.Abs(move.y)) move.y = 0; else move.x = 0; }
			mDragCopies.Clear();
			ApplyVectorLive(scope (d) =>
				{
					for (var id in mDragNodes)
					{
						if (mDragCopy && d.Locate(id, let list, let index, ?))
						{
							let copy = list[index].Clone(ref d.nextId);
							list.Insert(index + 1, copy);
							id = copy.id;
							mDragCopies.Add(id);
						}
						if (!Transform(d, id, VectorAffine.Translate(move.x, move.y))) return false;
					}
					return true;
				});
		case .Box:
			let rest = scope VectorDrawing();
			if (!rest.Parse(mVectorLiveBefore, scope .())) return;
			for (let id in mDragNodes) rest.Delete(id);
			let now = mBoxHandle == .Rotate ? p : SnapDrawing(rest, p);
			let change = mBoxStart.Drag(mBoxHandle, mVectorPress, now, constrain, fromCenter);
			ApplyVectorLive(scope (d) =>
				{
					for (let id in mDragNodes)
						if (!Transform(d, id, change)) return false;
					return true;
				});
		case .Marquee:
			let low = Vector2(Math.Min(p.x, mVectorPress.x), Math.Min(p.y, mVectorPress.y)), high = Vector2(Math.Max(p.x, mVectorPress.x), Math.Max(p.y, mVectorPress.y));
			vectorSelection.Clear(); vectorSelection.AddRange(mMarqueeBase);
			for (let node in start.nodes)
				if (start.Bounds(node.id, let min, let max) && min.x <= high.x && max.x >= low.x && min.y <= high.y && max.y >= low.y && !vectorSelection.Contains(node.id))
					vectorSelection.Add(node.id);
		case .Anchor:
			let target = SnapDrawing(start, mDragOrigin + delta, mDragPath, mDragPoint);
			ApplyVectorLive(scope (d) =>
				d.WorldTransform(mDragPath).Invert(let inverse) && d.MovePoint(mDragPath, mDragPoint, inverse.Apply(target)));
		case .Handle:
			let target = SnapDrawing(start, mDragOrigin + delta);
			ApplyVectorLive(scope (d) =>
				{
					if (!d.WorldTransform(mDragPath).Invert(let inverse)) return false;
					let anchor = d.Find(mDragPath).points[mDragPoint].position;
					return d.SetHandle(mDragPath, mDragPoint, mDragOutHandle, inverse.Apply(target) - anchor);
				});
		case .PullHandles:
			ApplyVectorLive(scope (d) =>
				{
					if (mPenCreates)
					{
						if (mDragPath == 0)
						{
							VectorPoint[1] first = .(.(mDragOrigin.x, mDragOrigin.y));
							let path = d.AddPath(scope $"Path {d.nextId}", first, false, vectorStyle);
							mDragCreated = path.id;
						}
						else
						{
							if (!d.WorldTransform(mDragPath).Invert(let toPath)) return false;
							let local = toPath.Apply(mDragOrigin);
							d.Find(mDragPath).points.Add(.(local.x, local.y));
						}
					}
					if (!mVectorMoved) return true;
					// dragging pulls a symmetric pair of handles out of the anchor
					let id = mDragPath != 0 ? mDragPath : mDragCreated;
					if (!d.WorldTransform(id).Invert(let inverse)) return false;
					var point = ref d.Find(id).points[mDragPoint];
					point.kind = .Symmetric;
					let end = SnapDrawing(start, p, id, mDragPoint);
					return d.SetHandle(id, mDragPoint, true, inverse.Apply(end) - point.position);
				});
		case .Shape:
			let end = SnapDrawing(start, p);
			var a = ImagePoint(mDragOrigin.x, mDragOrigin.y), b = ImagePoint(end.x, end.y);
			if (tool == .ShapeLine || tool == .ShapePolygon) { if (constrain) b = Turn45(a, b); }
			else DragCorners(a, b, out a, out b);
			if (!ApplyVectorLive(scope (d) => AddShape(d, .(a.x, a.y), .(b.x, b.y)))) mDragCreated = 0;
		default:
		}
	}

	bool AddShape(VectorDrawing drawing, Vector2 from, Vector2 to)
	{
		let points = scope List<VectorPoint>();
		var style = vectorStyle;
		var closed = true;
		StringView name = "Rectangle";
		let x = Math.Min(from.x, to.x), y = Math.Min(from.y, to.y);
		let width = Math.Abs(to.x - from.x), height = Math.Abs(to.y - from.y);
		switch (tool)
		{
		case .ShapeRectangle:
			if (width <= 0 || height <= 0) return false;
			VectorDrawing.Rectangle(points, x, y, width, height, cornerRadius);
		case .ShapeEllipse:
			if (width <= 0 || height <= 0) return false;
			name = "Ellipse";
			VectorDrawing.Ellipse(points, x + width * 0.5f, y + height * 0.5f, width * 0.5f, height * 0.5f);
		case .ShapePolygon:
			// drawn from the centre outward
			let radius = (to - from).Length;
			if (radius <= 0) return false;
			name = starRatio > 0 ? "Star" : "Polygon";
			VectorDrawing.Polygon(points, from.x, from.y, radius, polygonSides, radius * starRatio);
		case .ShapeLine:
			if (from.x == to.x && from.y == to.y) return false;
			name = "Line";
			closed = false;
			style.fill = false;
			style.stroke = true;
			VectorDrawing.Line(points, from, to);
		default:
			return false;
		}
		mDragCreated = drawing.AddPath(scope $"{name} {drawing.nextId}", points, closed, style).id;
		return true;
	}

	void VectorPointerUp()
	{
		let kind = mVectorDrag;
		mVectorDrag = .None;
		mDragging = false;
		CommitVectorLive();
		if (kind == .Shape && mDragCreated != 0)
		{
			vectorSelection.Clear(); vectorSelection.Add(mDragCreated); selectedPoint = -1;
		}
		else if (kind == .Nodes && !mDragCopies.IsEmpty)
		{
			vectorSelection.Clear(); vectorSelection.AddRange(mDragCopies);
		}
		else if (kind == .PullHandles && mPenCreates)
		{
			let id = mDragPath != 0 ? mDragPath : mDragCreated;
			if (id != 0)
			{
				penPath = id;
				vectorSelection.Clear(); vectorSelection.Add(id); selectedPoint = mDragPoint;
			}
		}
		SyncVectorSelection();
		Touch();
	}

	// ---- object commands ----

	/// A new empty vector layer above the active one, selected: one undo step.
	public ImageLayer AddVectorLayer()
	{
		CancelDrag();
		let index = document.IndexOf(activeLayerId) + 1;
		let layer = document.AddVectorLayer(scope $"Vector {document.nextLayerId}", "tvec 1\nnext 1\n", index <= 0 ? -1 : index);
		activeLayerId = layer.id;
		SyncVectorSelection();
		Touch();
		return layer;
	}

	/// Selects a node from the object list; `extend` toggles it in the selection.
	public void SelectNode(uint32 id, bool extend = false)
	{
		CancelDrag();
		SyncVectorSelection();
		if (ActiveDrawing?.Find(id) == null) return;
		selectedPoint = -1; penPath = 0;
		if (!extend) vectorSelection.Clear();
		else if (vectorSelection.Remove(id)) { Touch(); return; }
		vectorSelection.Add(id);
		Touch();
	}

	public bool SelectPoint(uint32 pathId, int index)
	{
		SelectNode(pathId);
		let path = SelectedPath;
		if (path == null || index < 0 || index >= path.points.Count) return false;
		selectedPoint = index;
		return true;
	}

	/// Activates the topmost vector layer and edits the points of its `index`-th top-level node, selecting the first
	/// anchor with handles (startup argument of the editor, used for screenshots). False when there is no such node.
	public bool ShowVectorObject(int index)
	{
		for (int i = document.layers.Count - 1; i >= 0; i--)
		{
			if (document.layers[i].kind != .Vector) continue;
			activeLayerId = document.layers[i].id;
			SelectTool(.EditPoints);
			let drawing = ActiveDrawing;
			if (drawing == null || index < 0 || index >= drawing.nodes.Count) return false;
			let node = drawing.nodes[index];
			SelectNode(node.id);
			if (node.kind != .Path) return true;
			selectedPoint = 0;
			for (int k < node.points.Count)
			{
				let point = node.points[k];
				if (point.handleIn.x != 0 || point.handleIn.y != 0 || point.handleOut.x != 0 || point.handleOut.y != 0) { selectedPoint = k; break; }
			}
			return true;
		}
		return false;
	}

	/// Every top-level node.
	public void SelectAllNodes()
	{
		CancelDrag();
		SyncVectorSelection();
		let drawing = ActiveDrawing;
		if (drawing == null) return;
		vectorSelection.Clear(); selectedPoint = -1;
		for (let node in drawing.nodes) vectorSelection.Add(node.id);
		Touch();
	}

	/// Delete: the selected anchor with Edit Points (its path when it was the last one), else the selected objects.
	public bool DeleteVectorSelected() => tool == .EditPoints && selectedPoint >= 0 ? DeletePoint() : DeleteNodes();

	public bool DeleteNodes() => EditActiveVector(scope (d) =>
		{
			let ids = scope List<uint32>();
			TopSelected(d, ids);
			for (let id in ids) d.Delete(id);
			return !ids.IsEmpty;
		});

	/// Puts the selected siblings into a group, which becomes the selection.
	public bool GroupSelection()
	{
		uint32 created = 0;
		let done = EditActiveVector(scope [&] (d) =>
			{
				let group = d.Group(vectorSelection, scope $"Group {d.nextId}");
				if (group == null) return false;
				created = group.id;
				return true;
			});
		if (!done) { status.Set("Select objects that share a parent to group them."); return false; }
		vectorSelection.Clear(); vectorSelection.Add(created); selectedPoint = -1;
		return true;
	}

	/// Dissolves every selected group; its children become the selection and nothing moves.
	public bool UngroupSelection()
	{
		let freed = scope List<uint32>();
		let done = EditActiveVector(scope (d) =>
			{
				bool any = false;
				let ids = scope List<uint32>();
				TopSelected(d, ids);
				for (let id in ids)
				{
					let node = d.Find(id);
					if (node.kind != .Group) { freed.Add(id); continue; }
					for (let child in node.children) freed.Add(child.id);
					any |= d.Ungroup(id);
				}
				return any;
			});
		if (!done) { status.Set("Select a group to ungroup."); return false; }
		vectorSelection.Clear(); vectorSelection.AddRange(freed); selectedPoint = -1;
		return true;
	}

	/// Applies a drawing-space transform to one node, whatever its parents' transforms are.
	static bool Transform(VectorDrawing drawing, uint32 id, VectorAffine transform)
	{
		let parent = ParentWorld(drawing, id);
		if (parent.IsIdentity) return drawing.TransformNode(id, transform);
		if (!parent.Invert(let inverse)) return false;
		return drawing.TransformNode(id, inverse * transform * parent);
	}

	/// One drawing-space transform of the selected objects.
	public bool TransformSelection(VectorAffine transform) => EditActiveVector(scope (d) =>
		{
			let ids = scope List<uint32>();
			TopSelected(d, ids);
			for (let id in ids)
				if (!Transform(d, id, transform)) return false;
			return !ids.IsEmpty;
		});

	public bool TranslateSelection(float dx, float dy) => TransformSelection(.Translate(dx, dy));

	/// About the centre of the selection's bounds, clockwise on screen.
	public bool RotateSelection(float degrees)
	{
		SyncVectorSelection();
		return SelectionBounds(let min, let max) && TransformSelection(.Rotate(degrees, (min + max) * 0.5f));
	}

	/// About the centre of the selection's bounds; a negative factor flips. Zero is refused (it cannot be undone by
	/// another transform).
	public bool ScaleSelection(float sx, float sy)
	{
		SyncVectorSelection();
		if (sx == 0 || sy == 0) return false;
		return SelectionBounds(let min, let max) && TransformSelection(.Scale(sx, sy, (min + max) * 0.5f));
	}

	// ---- point commands (the selected path) ----

	bool InsertPoint(uint32 pathId, int segment, float t)
	{
		int added = -1;
		if (!EditActiveVector(scope [&] (d) => { added = d.InsertPoint(pathId, segment, t); return added >= 0; })) return false;
		vectorSelection.Clear(); vectorSelection.Add(pathId); selectedPoint = added;
		return true;
	}

	/// Splits the curve after the selected anchor at its middle parameter; the new anchor is selected.
	public bool InsertPointAfterSelected()
	{
		SyncVectorSelection();
		let path = SelectedPath;
		return path != null && selectedPoint >= 0 && selectedPoint < path.SegmentCount && InsertPoint(path.id, selectedPoint, 0.5f);
	}

	public bool DeletePoint()
	{
		SyncVectorSelection();
		let path = SelectedPath;
		if (path == null || selectedPoint < 0) return false;
		let id = path.id;
		let index = selectedPoint;
		if (path.points.Count == 1) return DeleteNodes();
		if (!EditActiveVector(scope (d) => d.RemovePoint(id, index))) return false;
		selectedPoint = Math.Min(index, SelectedPath.points.Count - 1);
		return true;
	}

	/// Corner, smooth or symmetric. A point without handles gets a pair along its neighbours when made smooth.
	public bool SetSelectedPointKind(VectorPointKind kind)
	{
		SyncVectorSelection();
		let path = SelectedPath;
		if (path == null || selectedPoint < 0) return false;
		let id = path.id;
		let index = selectedPoint;
		return EditActiveVector(scope (d) =>
			{
				let node = d.Find(id);
				var point = ref node.points[index];
				if (kind != .Corner && point.handleOut.x == 0 && point.handleOut.y == 0)
				{
					if (point.handleIn.x != 0 || point.handleIn.y != 0) point.handleOut = .(-point.handleIn.x, -point.handleIn.y);
					else
					{
						let count = node.points.Count;
						let previous = node.points[node.closed ? (index + count - 1) % count : Math.Max(index - 1, 0)].position;
						let next = node.points[node.closed ? (index + 1) % count : Math.Min(index + 1, count - 1)].position;
						point.handleOut = (next - previous) * (1.0f / 6);
						point.handleIn = .(-point.handleOut.x, -point.handleOut.y);
					}
				}
				return d.SetPointKind(id, index, kind);
			});
	}

	/// Moves the selected anchor to a path-space position.
	public bool SetSelectedPointPosition(Vector2 position)
	{
		SyncVectorSelection();
		let path = SelectedPath;
		if (path == null || selectedPoint < 0) return false;
		let id = path.id;
		let index = selectedPoint;
		return EditActiveVector(scope (d) => d.MovePoint(id, index, position));
	}

	public bool SetSelectedClosed(bool closed)
	{
		SyncVectorSelection();
		let path = SelectedPath;
		if (path == null) return false;
		let id = path.id;
		penPath = 0;
		return EditActiveVector(scope (d) => { d.Find(id).closed = closed; return true; });
	}

	// ---- style panel ----

	static VectorNode FirstPath(VectorNode node)
	{
		if (node.kind == .Path) return node;
		for (let child in node.children)
			if (let path = FirstPath(child)) return path;
		return null;
	}

	/// The style the panel shows: the first selected path's, else the one new paths get.
	public VectorStyle ShownStyle
	{
		get
		{
			if (mSelectionLayer == activeLayerId)
				if (let drawing = ActiveDrawing)
					for (let id in vectorSelection)
						if (let node = drawing.Find(id))
							if (let path = FirstPath(node)) return path.style;
			return vectorStyle;
		}
	}

	static void ChangeStyle(VectorNode node, delegate void(ref VectorStyle style) change)
	{
		if (node.kind == .Path) change(ref node.style);
		else for (let child in node.children) ChangeStyle(child, change);
	}

	/// Changes style fields of the selected paths (and the style of new paths) while a slider or colour is held:
	/// shown at once, recorded as one undo step by `CommitVectorStyle`.
	public void PreviewVectorStyle(delegate void(ref VectorStyle style) change)
	{
		change(ref vectorStyle);
		vectorStyle.strokeWidth = Math.Clamp(vectorStyle.strokeWidth, 0, VectorDrawing.MaxCoordinate);
		vectorStyle.miterLimit = Math.Clamp(vectorStyle.miterLimit, 1, VectorDrawing.MaxCoordinate);
		SyncVectorSelection();
		if (vectorSelection.IsEmpty || !BeginVectorLive()) return;
		ApplyVectorLive(scope (d) =>
			{
				for (let id in vectorSelection)
					if (let node = d.Find(id)) ChangeStyle(node, change);
				return true;
			});
	}

	public bool CommitVectorStyle() => mVectorDrag == .None && CommitVectorLive();

	/// A style change from a checkbox or list: one undo step when a selected path differs.
	public bool SetVectorStyle(delegate void(ref VectorStyle style) change)
	{
		CancelDrag();
		PreviewVectorStyle(change);
		return CommitVectorStyle();
	}
}
