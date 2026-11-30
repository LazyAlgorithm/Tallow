using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// The vector side of the Image Editor tab (D7c): tools, shape options and snapping on the left, object tree, style,
/// transform and point panels on the right, and the outlines, anchors and handles over the canvas. Every edit is an
/// `ImageEditorSession` command (Engine/src/Image2D/ImageVectorEditor.bf), which `--image2d-test` drives headless.
extension EditorApp
{
	float[2] mImageVectorMove = .(0, 0);
	float mImageVectorAngle = 15;
	float[2] mImageVectorScale = .(1, 1);
	float[2] mImagePointValue;
	bool mImagePointEditing;

	static readonly ImageEditorTool[?] sImageVectorTools = .(.SelectObject, .EditPoints, .Pen, .ShapeRectangle, .ShapeEllipse, .ShapePolygon, .ShapeLine);
	static readonly char8*[?] sImageVectorToolKeys = .("O", "A", "P", "R", "C", "Y", "N");

	void DrawImageVectorToolList(ImageEditorSession s)
	{
		ImGui.SeparatorText("Vector Tools");
		for (int i < sImageVectorTools.Count)
		{
			let tool = sImageVectorTools[i];
			let label = scope String()..AppendF("{} ({})", tool.Name, StringView(sImageVectorToolKeys[i]));
			if (ImGui.Selectable(label, s.tool == tool)) s.SelectTool(tool);
		}
	}

	/// The options of a vector tool and the snapping toggles.
	void DrawImageVectorOptions(ImageEditorSession s)
	{
		switch (s.tool)
		{
		case .SelectObject:
			ImGui.TextWrapped("Drag moves. Shift adds or removes, Ctrl picks inside a group.");
		case .EditPoints:
			ImGui.TextWrapped("Drag anchors and handles. Ctrl-click a curve to insert, Ctrl-drag an anchor for handles.");
		case .Pen:
			ImGui.TextWrapped("Click: corner. Drag: curve. Click the first point to close; Enter ends.");
		case .ShapeRectangle:
			ImGui.SetNextItemWidth(-1); ImGui.DragFloat("##corner", ref s.cornerRadius, 0.25f, 0, 4096, "corner radius %.1f");
			s.cornerRadius = Math.Max(s.cornerRadius, 0);
		case .ShapePolygon:
			ImGui.SetNextItemWidth(-1); ImGui.DragInt("##sides", ref s.polygonSides, 0.1f, 3, 64);
			s.polygonSides = Math.Clamp(s.polygonSides, 3, 64);
			if (ImGui.IsItemHovered()) ImGui.SetTooltip("Sides (tips of a star)");
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##star", ref s.starRatio, 0, 0.95f, s.starRatio > 0 ? "star %.2f" : "polygon");
		default:
		}
		ImGui.SeparatorText("Snap");
		ImGui.Checkbox("Grid", ref s.snapToGrid);
		ImGui.SameLine();
		ImGui.SetNextItemWidth(-1); ImGui.DragFloat("##gridsize", ref s.gridSize, 0.25f, 1, 1024, "%.0f px");
		s.gridSize = Math.Max(s.gridSize, 1);
		ImGui.Checkbox("Guides", ref s.snapToGuides);
		ImGui.Checkbox("Anchors", ref s.snapToPoints);
	}

	// ---- canvas overlay ----

	void DrawImageVectorOverlay(ImageEditorSession s, ImGui.Vec2 origin, ImGui.Vec2 size, bool hovered, ImGui.Vec2 mouse)
	{
		let layer = s.ActiveLayer;
		if (layer == null || !s.tool.IsVector) return;
		s.SyncVectorSelection();
		let drawing = s.ActiveDrawing;
		if (drawing == null) return;
		if (s.snapToGrid && s.gridSize * s.zoom >= 6)
		{
			let color = Color(1, 1, 1, 0.12f);
			let tl = s.CanvasToView(0, 0, size.x, size.y), br = s.CanvasToView(s.document.width, s.document.height, size.x, size.y);
			for (float x = 0; x <= s.document.width; x += s.gridSize)
			{
				let vx = origin.x + s.CanvasToView(x, 0, size.x, size.y).x;
				ImGui.DrawLine(.(vx, origin.y + tl.y), .(vx, origin.y + br.y), color);
			}
			for (float y = 0; y <= s.document.height; y += s.gridSize)
			{
				let vy = origin.y + s.CanvasToView(0, y, size.x, size.y).y;
				ImGui.DrawLine(.(origin.x + tl.x, vy), .(origin.x + br.x, vy), color);
			}
		}
		// drawing space to screen
		ImGui.Vec2 Screen(Vector2 p)
		{
			let v = s.CanvasToView(p.x + layer.x, p.y + layer.y, size.x, size.y);
			return .(origin.x + v.x, origin.y + v.y);
		}
		let outline = Color(1, 0.62f, 0.12f, 1);
		let line = scope List<Vector2>();
		void Outline(VectorNode node)
		{
			if (node.kind == .Group)
			{
				for (let child in node.children) Outline(child);
				return;
			}
			line.Clear();
			ImageEditorSession.FlattenPath(node, drawing.WorldTransform(node.id), line);
			for (int i = 1; i < line.Count; i++) ImGui.DrawLine(Screen(line[i - 1]), Screen(line[i]), outline);
		}
		for (let id in s.vectorSelection)
			if (let node = drawing.Find(id)) Outline(node);

		if (s.tool == .SelectObject && s.SelectionBounds(let min, let max))
		{
			let a = Screen(min), b = Screen(max);
			ImGui.DrawRect(.(a.x - 3, a.y - 3), .(b.x + 3, b.y + 3), .(1, 1, 1, 0.85f));
		}
		if (s.tool != .EditPoints && s.tool != .Pen) return;

		let selected = s.SelectedPath;
		void Anchors(List<VectorNode> nodes, VectorAffine outer)
		{
			for (let node in nodes)
			{
				let world = outer * node.transform;
				if (node.kind == .Group) { Anchors(node.children, world); continue; }
				for (int i < node.points.Count)
				{
					let at = Screen(world.Apply(node.points[i].position));
					let current = node == selected && i == s.selectedPoint;
					let fill = current ? outline : Color(1, 1, 1, node == selected ? 1 : 0.7f);
					ImGui.DrawRectFilled(.(at.x - 3, at.y - 3), .(at.x + 3, at.y + 3), fill);
					ImGui.DrawRect(.(at.x - 4, at.y - 4), .(at.x + 4, at.y + 4), .(0, 0, 0, 0.85f));
				}
			}
		}
		Anchors(drawing.nodes, .Identity);
		if (selected != null && s.selectedPoint >= 0)
		{
			let world = drawing.WorldTransform(selected.id);
			let point = selected.points[s.selectedPoint];
			let anchor = Screen(world.Apply(point.position));
			for (int side < 2)
			{
				let handle = side == 0 ? point.handleOut : point.handleIn;
				if (handle.x == 0 && handle.y == 0) continue;
				let end = Screen(world.Apply(point.position + handle));
				ImGui.DrawLine(anchor, end, outline);
				ImGui.DrawCircleFilled(end, 4, .(1, 1, 1, 1));
				ImGui.DrawCircle(end, 4.5f, .(0, 0, 0, 0.85f));
			}
		}
		// where the next pen segment would go
		if (s.tool == .Pen && hovered && !s.Dragging && s.penPath != 0)
			if (let pen = drawing.Find(s.penPath))
				if (!pen.points.IsEmpty)
					ImGui.DrawLine(Screen(drawing.WorldTransform(pen.id).Apply(pen.points.Back.position)), mouse, .(1, 0.62f, 0.12f, 0.6f));
	}

	// ---- right panel ----

	void DrawImageVectorTree(ImageEditorSession s, List<VectorNode> nodes)
	{
		// top of the stack first, as in the layer list
		for (int i = nodes.Count - 1; i >= 0; i--)
		{
			let node = nodes[i];
			ImGui.PushID((int32)node.id);
			if (ImGui.Selectable(node.name.IsEmpty ? "(unnamed)" : node.name.CStr(), s.vectorSelection.Contains(node.id)))
			{
				s.SelectNode(node.id, ImGui.IsKeyDown(ImGui.Key.LeftShift));
				if (!s.tool.IsVector || s.tool.IsShape) s.SelectTool(.SelectObject);
			}
			// the click may have changed the selection but never the drawing, so the nodes stay valid
			if (node.kind == .Group)
			{
				ImGui.Indent(14);
				DrawImageVectorTree(s, node.children);
				ImGui.Unindent(14);
			}
			ImGui.PopID();
		}
	}

	/// A colour of the selected paths; the held picker previews and one undo step is recorded on release.
	void ImageStyleColor(ImageEditorSession s, char8* label, uint8[4] value, bool stroke)
	{
		var color = ToColor(value);
		if (ImGui.ColorEdit4(label, ref color, ImGui.ColorFlags.AlphaBar | ImGui.ColorFlags.NoInputs))
		{
			let bytes = ToBytes(color);
			s.PreviewVectorStyle(scope (style) => { if (stroke) style.strokeColor = bytes; else style.fillColor = bytes; });
		}
	}

	void DrawImageVectorStyle(ImageEditorSession s)
	{
		ImGui.SeparatorText(s.vectorSelection.IsEmpty ? "New Path Style" : "Style");
		ImGui.PushID("style");
		let style = s.ShownStyle;
		var fill = style.fill;
		if (ImGui.Checkbox("Fill", ref fill)) s.SetVectorStyle(scope (st) => { st.fill = fill; });
		ImGui.SameLine(90);
		ImageStyleColor(s, "##fillcolor", style.fillColor, false);
		var stroke = style.stroke;
		if (ImGui.Checkbox("Stroke", ref stroke)) s.SetVectorStyle(scope (st) => { st.stroke = stroke; });
		ImGui.SameLine(90);
		ImageStyleColor(s, "##strokecolor", style.strokeColor, true);
		var width = style.strokeWidth;
		ImGui.SetNextItemWidth(-1);
		if (ImGui.DragFloat("##strokewidth", ref width, 0.1f, 0, 4096, "width %.1f")) s.PreviewVectorStyle(scope (st) => { st.strokeWidth = width; });
		ImGui.SetNextItemWidth(-80);
		if (ImGui.BeginCombo("Join", style.join.ToString(.. scope .())))
		{
			for (let join in Enum.GetValues<VectorJoin>())
				if (ImGui.Selectable(join.ToString(.. scope .()), style.join == join)) s.SetVectorStyle(scope (st) => { st.join = join; });
			ImGui.EndCombo();
		}
		ImGui.SetNextItemWidth(-80);
		if (ImGui.BeginCombo("Cap", style.cap.ToString(.. scope .())))
		{
			for (let cap in Enum.GetValues<VectorCap>())
				if (ImGui.Selectable(cap.ToString(.. scope .()), style.cap == cap)) s.SetVectorStyle(scope (st) => { st.cap = cap; });
			ImGui.EndCombo();
		}
		var miter = style.miterLimit;
		ImGui.SetNextItemWidth(-80);
		if (ImGui.DragFloat("Miter", ref miter, 0.05f, 1, 100, "%.2f")) s.PreviewVectorStyle(scope (st) => { st.miterLimit = miter; });
		ImGui.SetNextItemWidth(-80);
		if (ImGui.BeginCombo("Rule", style.fillRule.ToString(.. scope .())))
		{
			for (let rule in Enum.GetValues<VectorFillRule>())
				if (ImGui.Selectable(rule.ToString(.. scope .()), style.fillRule == rule)) s.SetVectorStyle(scope (st) => { st.fillRule = rule; });
			ImGui.EndCombo();
		}
		ImGui.PopID();
	}

	void DrawImageVectorTransform(ImageEditorSession s)
	{
		if (!s.SelectionBounds(let min, let max)) return;
		ImGui.SeparatorText("Transform");
		ImGui.PushID("transform");
		ImGui.TextDisabled(scope String()..AppendF("{0:0.#},{1:0.#}  {2:0.#} x {3:0.#}", min.x, min.y, max.x - min.x, max.y - min.y));
		ImGui.SetNextItemWidth(-80); ImGui.DragFloat2("##move", &mImageVectorMove[0], 0.25f);
		ImGui.SameLine();
		if (ImGui.SmallButton("Move")) s.TranslateSelection(mImageVectorMove[0], mImageVectorMove[1]);
		ImGui.SetNextItemWidth(-80); ImGui.DragFloat("##angle", ref mImageVectorAngle, 0.5f, -360, 360, "%.1f deg");
		ImGui.SameLine();
		if (ImGui.SmallButton("Rotate")) s.RotateSelection(mImageVectorAngle);
		ImGui.SetNextItemWidth(-80); ImGui.DragFloat2("##scale", &mImageVectorScale[0], 0.01f);
		ImGui.SameLine();
		if (ImGui.SmallButton("Scale")) s.ScaleSelection(mImageVectorScale[0], mImageVectorScale[1]);
		if (ImGui.SmallButton("Flip H")) s.ScaleSelection(-1, 1);
		ImGui.SameLine();
		if (ImGui.SmallButton("Flip V")) s.ScaleSelection(1, -1);
		ImGui.SameLine();
		if (ImGui.SmallButton("-90")) s.RotateSelection(-90);
		ImGui.SameLine();
		if (ImGui.SmallButton("+90")) s.RotateSelection(90);
		ImGui.PopID();
	}

	void DrawImageVectorPoint(ImageEditorSession s)
	{
		let path = s.SelectedPath;
		if (path == null) return;
		ImGui.SeparatorText("Path");
		ImGui.PushID("point");
		var closed = path.closed;
		if (ImGui.Checkbox("Closed", ref closed)) { s.SetSelectedClosed(closed); ImGui.PopID(); return; }
		let index = s.selectedPoint;
		if (index < 0) { ImGui.PopID(); return; }
		let point = path.points[index];
		ImGui.TextDisabled(scope String()..AppendF("point {} of {}", index + 1, path.points.Count));
		if (!mImagePointEditing) mImagePointValue = .(point.position.x, point.position.y);
		ImGui.SetNextItemWidth(-1);
		if (ImGui.DragFloat2("##position", &mImagePointValue[0], 0.25f)) mImagePointEditing = true;
		let released = ImGui.IsItemDeactivated();
		// the commands below rewrite the drawing, so `path` and `point` are not used after them
		if (released && mImagePointEditing)
		{
			mImagePointEditing = false;
			s.SetSelectedPointPosition(.(mImagePointValue[0], mImagePointValue[1]));
		}
		else
		{
			for (let kind in Enum.GetValues<VectorPointKind>())
			{
				if (ImGui.RadioButton(kind.ToString(.. scope .()), point.kind == kind)) { s.SetSelectedPointKind(kind); break; }
			}
			if (ImGui.SmallButton("Insert After")) s.InsertPointAfterSelected();
			ImGui.SameLine();
			if (ImGui.SmallButton("Delete Point")) s.DeletePoint();
		}
		ImGui.PopID();
	}

	void DrawImageVectorPanel(ImageEditorSession s)
	{
		let layer = s.ActiveLayer;
		if (layer == null || layer.kind != .Vector) return;
		s.SyncVectorSelection();
		ImGui.SeparatorText("Objects");
		if (s.ActiveDrawing == null)
		{
			ImGui.TextWrapped("This layer's vector source cannot be read by this version.");
			return;
		}
		if (ImGui.SmallButton("Group")) s.GroupSelection();
		ImGui.SameLine();
		if (ImGui.SmallButton("Ungroup")) s.UngroupSelection();
		ImGui.SameLine();
		if (ImGui.SmallButton("Delete")) s.DeleteNodes();
		// each section reads the drawing again: the commands above replace it
		if (let drawing = s.ActiveDrawing) DrawImageVectorTree(s, drawing.nodes);
		DrawImageVectorPoint(s);
		DrawImageVectorStyle(s);
		DrawImageVectorTransform(s);
	}

	/// O/A/P/R/C/Y/N pick a vector tool, Delete removes the point or objects, Enter/Escape end the pen path.
	void DrawImageVectorShortcuts(ImageEditorSession s)
	{
		if (ImGui.IsKeyPressed(ImGui.Key.O)) s.SelectTool(.SelectObject);
		if (ImGui.IsKeyPressed(ImGui.Key.A)) s.SelectTool(.EditPoints);
		if (ImGui.IsKeyPressed(ImGui.Key.P)) s.SelectTool(.Pen);
		if (ImGui.IsKeyPressed(ImGui.Key.R)) s.SelectTool(.ShapeRectangle);
		if (ImGui.IsKeyPressed(ImGui.Key.C)) s.SelectTool(.ShapeEllipse);
		if (ImGui.IsKeyPressed(ImGui.Key.Y)) s.SelectTool(.ShapePolygon);
		if (ImGui.IsKeyPressed(ImGui.Key.N)) s.SelectTool(.ShapeLine);
		if (s.tool.IsVector && (ImGui.IsKeyPressed(ImGui.Key.Delete) || ImGui.IsKeyPressed(ImGui.Key.Backspace))) s.DeleteVectorSelected();
		if (ImGui.IsKeyPressed(ImGui.Key.Enter) || ImGui.IsKeyPressed(ImGui.Key.Escape)) s.FinishPen();
	}
}
