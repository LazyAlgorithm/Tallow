using System;
using System.Collections;

namespace Tallow;

/// A blend shape made in the modeller (tallowengine.com/docs/blend-shapes): the model with some of its vertices moved.
class EditShape
{
	public String name = new .() ~ delete _;
	/// How much of it the model has until something else says (0 to 1), as a Model Mesh shows it.
	public float weight;
	/// How far it moves each of the mesh's vertices. The shape being edited has its moves in the mesh's positions
	/// instead: read them with EditMesh.Move.
	public List<Vector3> moves = new .() ~ delete _;
}

/// Blend shapes in the modeller. One can be edited like the model itself (EditShape): its vertices are then in
/// `positions`, where every tool works, and the model's own are kept aside. Whatever the tools do to the mesh, each
/// shape goes on fitting it: a new vertex moves as those it was made from.
extension EditMesh
{
	/// Where the model itself has a vertex, whichever shape is being edited.
	public Vector3 Basis(int v) => shape >= 0 ? mBasis[v] : positions[v];

	/// How far a blend shape moves a vertex.
	public Vector3 Move(int s, int v) => s == shape ? positions[v] - mBasis[v] : shapes[s].moves[v];

	public void SetMove(int s, int v, Vector3 move)
	{
		if (s == shape)
			positions[v] = mBasis[v] + move;
		else
			shapes[s].moves[v] = move;
	}

	/// A blend shape's number by its name, or -1.
	public int FindShape(StringView name)
	{
		for (int s < shapes.Count)
		{
			if (shapes[s].name == name)
				return s;
		}
		return -1;
	}

	/// Adds a blend shape that moves nothing yet and returns its number. A name taken already gets a number after it.
	public int AddShape(StringView name)
	{
		let made = new EditShape();
		for (int v < positions.Count)
			made.moves.Add(.Zero);
		shapes.Add(made);
		NameShape(shapes.Count - 1, name);
		return shapes.Count - 1;
	}

	/// Renames a blend shape, keeping names apart and fit for the settings and files that list them.
	public void NameShape(int s, StringView name)
	{
		let clean = scope String();
		for (let c in name.RawChars)
			clean.Append(c == ';' || c == '=' ? '_' : (c < ' ' ? ' ' : c));
		clean.Trim();
		if (clean.IsEmpty)
			clean.Set("Shape");
		let wanted = scope String(clean);
		for (int n = 2; FindShape(clean) >= 0 && FindShape(clean) != s; n++)
			clean..Clear().AppendF("{} {}", wanted, n);
		shapes[s].name.Set(clean);
	}

	public void RemoveShape(int s)
	{
		let edited = shape;
		EditShape(-1);
		delete shapes[s];
		shapes.RemoveAt(s);
		if (edited >= 0 && edited != s)
			EditShape(edited > s ? edited - 1 : edited);
	}

	/// Turns to editing a blend shape, or the model itself (-1): the shape is shown whole, and moving vertices moves
	/// them in that shape alone.
	public void EditShape(int s)
	{
		if (s == shape || s >= shapes.Count)
			return;
		if (shape >= 0)
		{
			let moves = shapes[shape].moves;
			for (int v < positions.Count)
			{
				moves[v] = positions[v] - mBasis[v];
				positions[v] = mBasis[v];
			}
			mBasis.Clear();
		}
		shape = (int32)Math.Max(s, -1);
		if (shape < 0)
			return;
		mBasis.AddRange(positions);
		for (int v < positions.Count)
			positions[v] += shapes[shape].moves[v];
	}

	/// Does something to every list that has an entry for each vertex: where they are, where the model itself has them
	/// while a shape is being edited, and how far each shape moves them.
	public void PerVertex(delegate void(List<Vector3> list) action)
	{
		action(positions);
		if (shape >= 0)
			action(mBasis);
		for (let other in shapes)
			action(other.moves);
	}

	/// Adds a vertex, which blend shapes move as they do the vertices it is made from, each counting by its weight (the
	/// weights add up to 1). One made from none stays put in every shape.
	public int32 AddVertex(Vector3 position, params Span<(int32 vertex, float weight)> from)
	{
		let made = (int32)positions.Count;
		positions.Add(position);
		if (shape >= 0)
			mBasis.Add(position);
		for (let other in shapes)
			other.moves.Add(.Zero);
		MakeFrom(made, params from);
		return made;
	}

	/// Adds a vertex at a point of a face, which blend shapes move with the face.
	public int32 AddVertex(Vector3 position, EditFace face)
	{
		if (shapes.IsEmpty)
			return AddVertex(position);
		MeshOps.Place(this, face, position, let corners, let weights);
		return AddVertex(position, (face.verts[corners[0]], weights[0]), (face.verts[corners[1]], weights[1]), (face.verts[corners[2]], weights[2]));
	}

	/// Adds a vertex in the middle of a face.
	public int32 AddCenter(EditFace face)
	{
		let from = scope List<(int32 vertex, float weight)>();
		for (let v in face.verts)
			from.Add((v, 1.0f / face.Count));
		return AddVertex(FaceCenter(face), params (Span<(int32 vertex, float weight)>)from);
	}

	/// Has blend shapes move a vertex as they do the vertices it is made from (see AddVertex).
	public void MakeFrom(int32 vertex, params Span<(int32 vertex, float weight)> from)
	{
		for (int s < shapes.Count)
		{
			var move = Vector3.Zero;
			for (let part in from)
				move += Move(s, part.vertex) * part.weight;
			if (s == shape)
				mBasis[vertex] = positions[vertex] - move;
			else
				shapes[s].moves[vertex] = move;
		}
	}

	/// Joins vertices into others (remap: the one each becomes; itself when it stays), then drops what collapsed. Blend
	/// shapes move a joined vertex as they moved those in it on average.
	public void Join(Span<int32> remap)
	{
		if (!shapes.IsEmpty)
		{
			let counts = new int32[remap.Length];
			defer delete counts;
			for (let to in remap)
				counts[to]++;
			void Average(List<Vector3> list)
			{
				for (int v < remap.Length)
				{
					if (remap[v] != v)
						list[remap[v]] += list[v];
				}
				for (int v < remap.Length)
				{
					if (counts[v] > 1)
						list[v] = list[v] / counts[v];
				}
			}
			if (shape >= 0)
				Average(mBasis);
			for (let other in shapes)
				Average(other.moves);
		}
		Renumber(remap);
		Clean();
	}

	/// Gives this mesh the blend shapes of one it was made from: each vertex moves as the nearest point of the other's
	/// surface does. toOther takes this mesh's space to the other's.
	/// shortcut: looks at every triangle for every vertex, use a tree if booleans on dense models with shapes get slow.
	public void CopyShapes(EditMesh other, Matrix4 toOther)
	{
		if (other.shapes.IsEmpty || other.faces.IsEmpty)
			return;
		let back = toOther.Inverse;
		let first = shapes.Count;
		for (let theirs in other.shapes)
			shapes[AddShape(theirs.name)].weight = theirs.weight;
		let corners = scope List<int32>();
		let triangles = scope List<int32>();
		for (let face in other.faces)
		{
			corners.Clear();
			other.Triangulate(face, corners);
			for (let corner in corners)
				triangles.Add(face.verts[corner]);
		}
		for (int v < positions.Count)
		{
			let point = toOther.TransformPoint(Basis(v));
			var nearest = float.MaxValue;
			int32[3] on = default;
			var at = Vector3.Zero;
			for (int i = 0; i + 2 < triangles.Count; i += 3)
			{
				let place = MeshOps.ClosestOnTriangle(point, other.Basis(triangles[i]), other.Basis(triangles[i + 1]), other.Basis(triangles[i + 2]));
				let distance = (place - point).LengthSquared;
				if (distance >= nearest)
					continue;
				nearest = distance;
				at = place;
				on = .(triangles[i], triangles[i + 1], triangles[i + 2]);
			}
			MeshOps.Barycentric(at, other.Basis(on[0]), other.Basis(on[1]), other.Basis(on[2]), let a, let b, let c);
			for (int s < other.shapes.Count)
				SetMove(first + s, v, back.TransformDirection(other.Move(s, on[0]) * a + other.Move(s, on[1]) * b + other.Move(s, on[2]) * c));
		}
	}

	/// How much of each blend shape the model has, for Build.
	public void Weights(List<float> into)
	{
		for (let other in shapes)
			into.Add(other.weight);
	}

	/// Where the vertices are with the blend shapes at the weights given. Nothing goes into the list when that is where
	/// they are already.
	void Posed(Span<float> weights, List<Vector3> into)
	{
		bool moved = shape >= 0 && !weights.IsEmpty;
		for (let weight in weights)
			moved |= weight != 0;
		if (!moved)
			return;
		for (int v < positions.Count)
		{
			var place = Basis(v);
			for (int s < shapes.Count)
				place += Move(s, v) * weights[s];
			into.Add(place);
		}
	}

	/// The blend shapes as .tmesh text: "shape weight name", then "move vertex x y z" for each vertex it moves.
	void WriteShapes(String text)
	{
		for (int s < shapes.Count)
		{
			text.Append("shape ");
			AppendNumber(text, shapes[s].weight);
			text.AppendF(" {}\n", shapes[s].name);
			for (int v < positions.Count)
			{
				let move = Move(s, v);
				if (Math.Abs(move.x) < 5.0e-7f && Math.Abs(move.y) < 5.0e-7f && Math.Abs(move.z) < 5.0e-7f)
					continue;
				text.AppendF("move {} ", v);
				AppendNumber(text, move.x);
				text.Append(' ');
				AppendNumber(text, move.y);
				text.Append(' ');
				AppendNumber(text, move.z);
				text.Append('\n');
			}
		}
	}
}
