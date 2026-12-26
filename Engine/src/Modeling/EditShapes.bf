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

	/// Adds a copy of a blend shape, at no weight, and returns its number. With an axis (0 x, 1 y, 2 z) the copy is
	/// mirrored: it does on one side of the model's origin what the shape does on the other. The sides need not match
	/// exactly, as each vertex moves with the surface opposite it.
	public int CopyShape(int s, int mirrorAxis = -1)
	{
		let edited = shape;
		EditShape(-1);
		let name = scope String(shapes[s].name);
		if (mirrorAxis >= 0)
		{
			name.Clear();
			Rig.MirrorName(shapes[s].name, name);
			if (name == shapes[s].name)
				name.Append(" Mirrored");
		}
		let made = AddShape(name);
		if (mirrorAxis >= 0)
			Follow(this, MeshOps.Across(mirrorAxis), s, made, 1);
		else
			shapes[made].moves..Clear().AddRange(shapes[s].moves);
		EditShape(edited);
		return made;
	}

	/// Renames a blend shape, keeping names apart (one that is taken gets the next number: "Smile 2") and fit for the
	/// settings and files that list them.
	public void NameShape(int s, StringView name)
	{
		let clean = scope String();
		for (let c in name.RawChars)
			clean.Append(c == ';' || c == '=' ? '_' : (c < ' ' ? ' ' : c));
		clean.Trim();
		if (clean.IsEmpty)
			clean.Set("Shape");
		let stem = scope String(clean);
		int number = 1;
		let space = clean.LastIndexOf(' ');
		if (space > 0 && (int.Parse(clean.Substring(space + 1)) case .Ok(let last)) && last > 0)
		{
			stem.RemoveToEnd(space);
			number = last;
		}
		while (FindShape(clean) >= 0 && FindShape(clean) != s)
			clean..Clear().AppendF("{} {}", stem, ++number);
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

	/// Gives this mesh the blend shapes of one it was made from (neither with one being edited). toOther takes this mesh's
	/// space to the other's.
	public void CopyShapes(EditMesh other, Matrix4 toOther)
	{
		let first = shapes.Count;
		for (let theirs in other.shapes)
			shapes[AddShape(theirs.name)].weight = theirs.weight;
		Follow(other, toOther, 0, first, other.shapes.Count);
	}

	/// Has `count` blend shapes, from number `to`, move each vertex as those of a mesh (this one or another) from number
	/// `from` move the nearest point of its surface.
	void Follow(EditMesh other, Matrix4 toOther, int from, int to, int count)
	{
		if (count == 0)
			return;
		let surface = scope MeshRayTree();
		surface.Build(other, false);
		// Where each vertex's faces lie from it: of surfaces that touch (lips, eyelids), it goes with the one on its side.
		let sides = scope List<Vector3>();
		for (int v < positions.Count)
			sides.Add(.Zero);
		for (let face in faces)
		{
			let center = FaceCenter(face);
			for (let v in face.verts)
				sides[v] += center - positions[v];
		}
		let back = toOther.Inverse;
		for (int v < positions.Count)
		{
			let on = surface.Nearest(toOther.TransformPoint(positions[v]), toOther.TransformDirection(sides[v]), let place);
			if (on < 0)
				return;
			let face = other.faces[on];
			MeshOps.Place(other, face, place, let corners, let weights);
			for (int s < count)
			{
				var move = Vector3.Zero;
				for (int k < 3)
					move += other.Move(from + s, face.verts[corners[k]]) * weights[k];
				SetMove(to + s, v, back.TransformDirection(move));
			}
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
