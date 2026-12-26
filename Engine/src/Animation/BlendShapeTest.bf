using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// `--blendshape-test`: no window. Blend shapes made with the modelling tools go through a .glb file (and the rigger) to
/// a Skinned Mesh Renderer, are moved by code, by a model's clips and by an Animator's, and go to another model with the
/// animations in a file of their own.
static class BlendShapeTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (ok)
			return;
		sFailed++;
		Console.WriteLine(scope $"FAIL: blend shapes: {what}");
	}

	static bool Near(float a, float b, float within = 0.001f) => Math.Abs(a - b) < within;
	static bool Near(Vector3 a, Vector3 b, float within = 0.0005f) => (a - b).Length < within;

	/// How "Stretch" moves a point: evenly, so that whatever lies between two others still does.
	static Vector3 Stretch(Vector3 p) => .(p.x, 0.5f + p.y * 0.25f, 0);
	/// How "Shift" moves everything.
	static readonly Vector3 Shift = .(0, 0.1f, 0.3f);

	static EditMesh Shaped(EditMesh mesh)
	{
		let stretch = mesh.AddShape("Stretch");
		let shift = mesh.AddShape("Shift");
		for (int v < mesh.positions.Count)
		{
			mesh.SetMove(stretch, v, Stretch(mesh.positions[v]));
			mesh.SetMove(shift, v, Shift);
		}
		return mesh;
	}

	/// A box of a metre in 24 faces.
	static EditMesh Box()
	{
		let mesh = MeshShapes.Create(.Box, .());
		MeshOps.Subdivide(mesh, All(mesh, .. scope .()));
		return Shaped(mesh);
	}

	static void All(EditMesh mesh, List<int32> faces)
	{
		for (int32 f < (int32)mesh.faces.Count)
			faces.Add(f);
	}

	static uint64 Edge(EditMesh mesh, int face, int corner = 0) =>
		EditMesh.EdgeKey(mesh.faces[face].verts[corner], mesh.faces[face].verts[(corner + 1) % mesh.faces[face].Count]);

	// ---- the modelling tools ----

	/// Whatever a tool does, with the model or with a shape being edited, a shape that moves everything alike goes on doing
	/// so, and (even) one that stretches evenly stretches what the tool made as well.
	static void Try(StringView tool, bool even, delegate void(EditMesh mesh) use)
	{
		for (int edited = -1; edited < 1; edited++)
		{
			let mesh = Box();
			defer delete mesh;
			mesh.EditShape(edited);
			let before = mesh.Write(.. scope .());
			use(mesh);
			let how = scope $"{tool}{edited < 0 ? "" : ", editing a shape"}";
			let after = mesh.Write(.. scope .());
			Check(before != after, scope $"{how}: did something");
			float shiftOff = 0, stretchOff = 0;
			for (int v < mesh.positions.Count)
			{
				shiftOff = Math.Max(shiftOff, (mesh.Move(1, v) - Shift).Length);
				stretchOff = Math.Max(stretchOff, (mesh.Move(0, v) - Stretch(mesh.Basis(v))).Length);
			}
			Check(shiftOff < 0.0001f, scope $"{how}: Shift is {shiftOff} off");
			Check(!even || stretchOff < 0.0001f, scope $"{how}: Stretch is {stretchOff} off");
			let read = scope EditMesh();
			Check(read.Read(after) && read.shapes.Count == mesh.shapes.Count && read.Write(.. scope .()) == after, scope $"{how}: saves and loads");
		}
	}

	static void Tools()
	{
		Try("extrude", false, scope (mesh) => MeshOps.ExtrudeFaces(mesh, int32[?](0, 1), 0.2f));
		Try("extrude an edge", false, scope (mesh) =>
			{
				MeshOps.DeleteFaces(mesh, int32[?](0));
				let open = MeshOps.OpenEdges(mesh, .. scope .());
				MeshOps.ExtrudeEdges(mesh, open, .(0, 0, -0.2f));
			});
		Try("inset", true, scope (mesh) => MeshOps.InsetFaces(mesh, int32[?](0, 1), 0.05f));
		Try("inset together", false, scope (mesh) => MeshOps.InsetFaces(mesh, int32[?](0, 1), 0.05f, false));
		Try("bevel", true, scope (mesh) => MeshOps.Bevel(mesh, uint64[?](Edge(mesh, 0)), 0.05f));
		Try("round bevel", false, scope (mesh) => MeshOps.Bevel(mesh, uint64[?](Edge(mesh, 0), Edge(mesh, 0, 1)), 0.05f, null, 3));
		Try("split an edge", true, scope (mesh) => MeshOps.SplitEdge(mesh, mesh.faces[0].verts[0], mesh.faces[0].verts[1], 0.3f));
		Try("connect", true, scope (mesh) => MeshOps.Connect(mesh, 0, mesh.faces[0].verts[0], mesh.faces[0].verts[2]));
		Try("connect through", true, scope (mesh) => MeshOps.ConnectPath(mesh, 0, mesh.faces[0].verts[0], mesh.faces[0].verts[2], Vector3[?](mesh.FaceCenter(mesh.faces[0]))));
		Try("knife", true, scope (mesh) =>
			{
				let face = mesh.faces[0];
				let a = (mesh.positions[face.verts[0]] + mesh.positions[face.verts[1]]) * 0.5f;
				let b = (mesh.positions[face.verts[2]] + mesh.positions[face.verts[3]]) * 0.5f;
				MeshOps.Knife(mesh, Vector3[?](a, b), mesh.FaceCenter(face) + mesh.FaceNormal(face) * 5);
			});
		Try("loop cut", true, scope (mesh) => MeshOps.LoopCut(mesh, Edge(mesh, 0), 2));
		Try("merge", true, scope (mesh) => MeshOps.MergeVertices(mesh, int32[?](mesh.faces[0].verts[0], mesh.faces[0].verts[1])));
		Try("collapse", true, scope (mesh) => MeshOps.CollapseEdges(mesh, uint64[?](Edge(mesh, 0))));
		Try("detach and merge by distance", true, scope (mesh) =>
			{
				MeshOps.Detach(mesh, int32[?](0));
				let verts = scope List<int32>();
				for (int32 v < (int32)mesh.positions.Count)
					verts.Add(v);
				Check(MeshOps.MergeByDistance(mesh, verts, 0.001f) == 4, "a face taken off is joined on again");
				MeshOps.Detach(mesh, int32[?](1));
			});
		Try("bridge", true, scope (mesh) =>
			{
				MeshOps.DeleteFaces(mesh, int32[?](0, (int32)mesh.faces.Count - 1));
				MeshOps.Bridge(mesh, MeshOps.OpenEdges(mesh, .. scope .()));
			});
		Try("fill", true, scope (mesh) =>
			{
				MeshOps.DeleteFaces(mesh, int32[?](0));
				MeshOps.Fill(mesh, MeshOps.OpenEdges(mesh, .. scope .()));
			});
		Try("delete vertices", true, scope (mesh) => MeshOps.DeleteVertices(mesh, int32[?](0, 3)));
		Try("delete edges", true, scope (mesh) => MeshOps.DeleteEdges(mesh, uint64[?](Edge(mesh, 0))));
		Try("dissolve", true, scope (mesh) => MeshOps.DissolveEdges(mesh, uint64[?](Edge(mesh, 0), Edge(mesh, 0, 1))));
		Try("duplicate", true, scope (mesh) => MeshOps.Duplicate(mesh, int32[?](0)));
		Try("subdivide", true, scope (mesh) => MeshOps.Subdivide(mesh, All(mesh, .. scope .())));
		Try("subdivide smoothly", true, scope (mesh) => MeshOps.Subdivide(mesh, All(mesh, .. scope .()), true));
		Try("mirror", true, scope (mesh) =>
			{
				MeshOps.DeleteFaces(mesh, int32[?](0));
				MeshOps.Mirror(mesh, 0);
			});
		Try("array", true, scope (mesh) => MeshOps.Array(mesh, 3, .(0, 0, 3)));
		Try("move the origin", true, scope (mesh) => MeshOps.MoveOrigin(mesh, .(0, 0, 1)));
		Try("triangulate", true, scope (mesh) => MeshOps.Triangulate(mesh, All(mesh, .. scope .())));
		Try("triangles to quads", true, scope (mesh) =>
			{
				MeshOps.Triangulate(mesh, int32[?](0, 1, 2));
				MeshOps.TrianglesToQuads(mesh, All(mesh, .. scope .()));
				MeshOps.Poke(mesh, int32[?](0));
			});
		Try("poke", true, scope (mesh) => MeshOps.Poke(mesh, int32[?](0, 1)));
		Try("solidify", false, scope (mesh) => MeshOps.Solidify(mesh, int32[?](0, 1), 0.1f));
		Try("decimate", false, scope (mesh) => MeshOps.Decimate(mesh, 0.5f));
		Try("add a model", false, scope (mesh) =>
			{
				let other = Shaped(MeshShapes.Create(.Cone, .()));
				defer delete other;
				other.EditShape(1);
				mesh.Append(other, .Translate(.(3, 0, 0)));
			});
		Try("cut with a box", false, scope (mesh) =>
			{
				let cutter = MeshShapes.Create(.Box, .() { size = .(0.5f, 0.5f, 0.5f) });
				defer delete cutter;
				let edited = mesh.shape;
				let made = MeshCsg.Combine(mesh, .Identity, cutter, .Translate(.(0.5f, 0.7f, 0.1f)), .Subtract, .Identity);
				defer delete made;
				Check(mesh.shape == edited, "a cut goes on with the shape that was being edited");
				float off = 0;
				for (int v < made.positions.Count)
				{
					// Those still on the box's outside.
					let p = made.positions[v];
					if (Math.Abs(p.x) > 0.4999f || Math.Abs(p.z) > 0.4999f || p.y < 0.0001f || p.y > 0.9999f)
						off = Math.Max(off, (made.Move(0, v) - Stretch(p)).Length);
				}
				Check(off < 0.001f, scope $"a cut model is stretched as it was: {off} off");
				mesh.CopyFrom(made);
			});
	}

	static void Shapes()
	{
		let mesh = Box();
		defer delete mesh;
		Check(mesh.AddShape("Stretch") == 2 && mesh.shapes[2].name == "Stretch 2", "a name taken gets a number");
		mesh.NameShape(2, " A;b=c ");
		Check(mesh.shapes[2].name == "A_b_c", scope $"names are fit for the settings that list them ('{mesh.shapes[2].name}')");
		mesh.EditShape(2);
		let at = mesh.positions[0];
		mesh.positions[0] = at + .(0, 0, 1);
		mesh.EditShape(1);
		Check(Near(mesh.positions[0], at + Shift) && Near(mesh.Move(2, 0), .(0, 0, 1)), "an edit goes into the shape it was made in");
		mesh.RemoveShape(0);
		Check(mesh.shape == 0 && mesh.shapes[0].name == "Shift" && Near(mesh.positions[0], at + Shift), "a shape goes on being edited when another is deleted");
		mesh.RemoveShape(0);
		Check(mesh.shape == -1 && Near(mesh.positions[0], at) && mesh.shapes.Count == 1, "deleting the one being edited shows the model");
	}

	/// Duplicates and mirrored copies.
	static void Copies()
	{
		let ball = Ball();
		defer delete ball;
		ball.NameShape(2, "SmileLeft");
		ball.shapes[2].weight = 1;
		ball.EditShape(2);
		let same = ball.CopyShape(2), mirrored = ball.CopyShape(2, 0), again = ball.CopyShape(mirrored, 0);
		Check(ball.shape == 2 && ball.shapes[mirrored].weight == 0, "a copy starts at nothing, and the shape being edited stays open");
		Check(ball.shapes[same].name == "SmileLeft 2" && ball.shapes[mirrored].name == "SmileRight" && ball.shapes[again].name == "SmileLeft 3", scope $"copies are named after the shape ('{ball.shapes[same].name}', '{ball.shapes[mirrored].name}', '{ball.shapes[again].name}')");
		float off = 0, other = 0, back = 0;
		int moving = 0;
		for (int v < ball.positions.Count)
		{
			let p = ball.Basis(v);
			let wanted = p.x < -0.1f ? Vector3(-p.x * p.x, 0, p.y * 0.3f) : Vector3.Zero;
			moving += wanted.Length > 0.01f ? 1 : 0;
			off = Math.Max(off, (ball.Move(same, v) - ball.Move(2, v)).Length);
			other = Math.Max(other, (ball.Move(mirrored, v) - wanted).Length);
			back = Math.Max(back, (ball.Move(again, v) - ball.Move(2, v)).Length);
		}
		Check(off == 0, "a duplicate moves the same");
		Check(moving > 20 && other < 0.0001f, scope $"a mirrored copy moves the other side ({other} off)");
		Check(back < 0.0001f, scope $"and one of that moves this side again ({back} off)");
		ball.NameShape(0, "Viseme 1");
		Check(ball.shapes[ball.CopyShape(0)].name == "Viseme 2" && ball.shapes[ball.CopyShape(0, 0)].name == "Viseme 1 Mirrored", "a number is counted on, and a name without a side says what was done");

		// Lips that touch: two pairs of faces with their edges in one place, each with vertices of its own.
		let lips = scope EditMesh();
		for (int lip < 2)
		{
			let first = (int32)lips.positions.Count;
			for (int k < 6)
				lips.AddVertex(.(k % 3 - 1, k < 3 ? 0 : (lip == 0 ? 1 : -1), 0));
			for (int32 k < 2)
				lips.AddFace(first + k, first + k + 1, first + k + 4, first + k + 3);
		}
		let open = lips.AddShape("Open");
		lips.SetMove(open, 2, .(0.1f, 0.5f, 0));
		lips.SetMove(open, 8, .(0.1f, -0.5f, 0));
		let opened = lips.CopyShape(open, 0);
		Check(Near(lips.Move(opened, 0), .(-0.1f, 0.5f, 0)) && Near(lips.Move(opened, 6), .(-0.1f, -0.5f, 0)) && Near(lips.Move(opened, 2), .Zero) && Near(lips.Move(opened, 8), .Zero), "lips that touch each go their own way");

		// A box around its origin whose left half has more vertices, on every axis.
		let uneven = Box();
		defer delete uneven;
		for (var p in ref uneven.positions)
			p.y -= 0.5f;
		let left = scope List<int32>();
		for (int32 f < (int32)uneven.faces.Count)
		{
			if (uneven.FaceCenter(uneven.faces[f]).x < 0)
				left.Add(f);
		}
		MeshOps.Subdivide(uneven, left);
		static Vector3 Lean(Vector3 p) => .(0.1f + p.y * 0.2f, 0.3f - p.x * 0.4f, p.z * 0.5f + p.x * 0.6f - 0.2f);
		let lean = uneven.AddShape("Lean");
		for (int v < uneven.positions.Count)
			uneven.SetMove(lean, v, Lean(uneven.positions[v]));
		for (int axis < 3)
		{
			let turned = uneven.CopyShape(lean, axis);
			let across = MeshOps.Across(axis);
			off = 0;
			for (int v < uneven.positions.Count)
				off = Math.Max(off, (uneven.Move(turned, v) - across.TransformDirection(Lean(across.TransformPoint(uneven.positions[v])))).Length);
			Check(off < 0.0001f, scope $"a model with uneven sides moves as the side opposite does ({off} off, axis {axis})");
		}

		let names = StringView[?]("LeftArm", "RightArm", "mixamorig:LeftArm", "mixamorig:RightArm", "left_smile", "right_smile", "eyeBlinkLeft", "eyeBlinkRight",
			"mouthUpLeft 2", "mouthUpRight 2", "Ear_L1", "Ear_R1", "hand.l", "hand.r", "lShldr", "rShldr", "Bip001 L Hand", "Bip001 R Hand",
			"Cleft", "Cleft", "Upright", "Upright", "Lower Roll", "Lower Roll", "viseme_RR", "viseme_RR", "", "");
		for (int n = 0; n < names.Count; n += 2)
		{
			let there = Rig.MirrorName(names[n], .. scope .()), here = Rig.MirrorName(names[n + 1], .. scope .());
			Check(there == names[n + 1] && here == names[n], scope $"{names[n]} is {names[n + 1]} on the other side ('{there}', '{here}')");
		}
	}

	// ---- files and what is drawn ----

	/// What a Skinned Mesh Renderer draws now.
	static List<MeshVertex> Drawn(SkinnedMeshRenderer skinned)
	{
		skinned.Rig.[Friend]SkinOnCpu();
		return skinned.Rig.[Friend]mMesh.Vertices;
	}

	static void Frames(Scene scene, float seconds)
	{
		for (int i < (int)Math.Round(seconds * 60))
		{
			Time.DeltaTime = 1 / 60.0f;
			scene.Update();
		}
	}

	static SkinnedMeshRenderer Show(Scene scene, StringView model)
	{
		var skinned = scene.CreateGameObject("shown").AddComponent<SkinnedMeshRenderer>();
		skinned.model = model;
		scene.Update();
		return skinned;
	}

	/// A file that leaves out how its shapes turn the surface: it is worked out.
	static void Unlit(StringView folder)
	{
		let ball = Ball();
		defer delete ball;
		let spin = ball.AddShape("Spin");
		let turn = Quaternion.AngleAxis(50, Vector3(1, 2, 3).Normalized);
		for (int v < ball.positions.Count)
			ball.SetMove(spin, v, turn * ball.positions[v] - ball.positions[v]);
		// In two materials, which share normals where they meet.
		for (int f < ball.faces.Count / 2)
			ball.faces[f].material = 1;
		let given = scope $"{folder}/lit.glb", made = scope $"{folder}/unlit.glb";
		GlbWriter.Write(given, ball, StringView[?]("Skin", "Lips"));
		let bytes = scope List<uint8>();
		File.ReadAll(given, bytes).IgnoreError();
		let text = StringView((char8*)bytes.Ptr, bytes.Count);
		for (int at = 0; (at = text.IndexOf("\"NORMAL\":", at)) > 0; at++)
		{
			// A shape's come last in its braces, the model's own do not.
			var end = at + 9;
			while (text[end].IsDigit)
				end++;
			if (text[end] == '}')
				bytes[at + 1] = (uint8)'_';
		}
		File.WriteAll(made, bytes).IgnoreError();
		void Turns(SkinnedModel model, int shape, List<Vector3> turns)
		{
			for (int v < model.Positions.Count)
				turns.Add(.Zero);
			for (int i < model.BlendShapes[shape].vertices.Count)
				turns[model.BlendShapes[shape].vertices[i]] = model.BlendShapes[shape].normals[i];
		}
		let lit = SkinnedModel.Load(given), unlit = SkinnedModel.Load(made);
		Check(lit != null && unlit != null && unlit.Parts.Count == 2 && unlit.BlendShapes.Count == 4, "a file without its shapes' shading loads");
		if (lit == null || unlit == null)
			return;
		for (int s < 4)
		{
			let wanted = Turns(lit, s, .. scope .()), worked = Turns(unlit, s, .. scope .());
			float all = 0, off = 0, seam = 0;
			for (int v < wanted.Count)
			{
				all += wanted[v].Length;
				off += (wanted[v] - worked[v]).Length;
				for (int w < v)
				{
					if (unlit.Positions[v] == unlit.Positions[w] && unlit.Normals[v] == unlit.Normals[w])
						seam = Math.Max(seam, (worked[v] - worked[w]).Length);
				}
			}
			// Where a shape bends, normals are a matter of taste: ours go by corners, the modeller's by area.
			Check(off <= all * (s == spin ? 0.05f : 0.4f) + 0.01f && seam < 0.0001f, scope $"the shading of {ball.shapes[s].name} is worked out ({off} off of {all}, {seam} between parts)");
		}
	}

	/// A ball with a third shape that bulges it unevenly, turning its normals.
	static EditMesh Ball()
	{
		var settings = MeshShapes.Settings();
		settings.smooth = true;
		let mesh = Shaped(MeshShapes.Create(.Sphere, settings));
		let bulge = mesh.AddShape("Bulge \"out\"");
		for (int v < mesh.positions.Count)
		{
			let p = mesh.positions[v];
			mesh.SetMove(bulge, v, p.x > 0.1f ? .(p.x * p.x, 0, p.y * 0.3f) : .Zero);
		}
		mesh.shapes[0].weight = 0.25f;
		return mesh;
	}

	static void Files(StringView folder)
	{
		let ball = Ball();
		defer delete ball;
		let path = scope $"{folder}/ball.glb";
		Check(GlbWriter.Write(path, ball, StringView[?]("Skin")), "a model is written");
		let model = SkinnedModel.Load(path);
		Check(model != null && model.BlendShapes.Count == 3 && model.BlendShapes[2].name == "Bulge \"out\"" && model.BlendShapes[0].weight == 0.25f && model.Joints.Count == 1, "and loads with its shapes, their names and weights");
		if (model == null)
			return;

		let scene = scope Scene();
		var skinned = Show(scene, path);
		let built = scope Mesh();
		void Same(StringView what, params float[] weights)
		{
			ball.Build(built, .One, -1, false, weights);
			let drawn = Drawn(skinned);
			float off = 0, turned = 0;
			int whole = 0;
			for (let weight in weights)
				whole += weight == 0 ? 0 : (weight == 1 ? 1 : 2);
			for (int v < Math.Min(drawn.Count, built.Vertices.Count))
			{
				off = Math.Max(off, (drawn[v].position - built.Vertices[v].position).Length);
				turned = Math.Max(turned, (drawn[v].normal - built.Vertices[v].normal).Length);
			}
			Check(drawn.Count == built.Vertices.Count && off < 0.0001f, scope $"{what}: drawn as it was modelled ({off} off)");
			// Between shapes normals go straight from one to the other, so only a whole shape's are exact.
			Check(whole > 1 || turned < 0.001f, scope $"{what}: lit as it was modelled ({turned} off)");
		}
		Same("at first", 0.25f, 0, 0);
		skinned.SetBlendShapeWeight(0, 0);
		Same("with no shape", 0, 0, 0);
		skinned.SetBlendShapeWeight(2, 1);
		Same("with one", 0, 0, 1);
		skinned.SetBlendShapeWeight(0, 0.5f);
		skinned.SetBlendShapeWeight(1, -0.5f);
		Same("with three", 0.5f, -0.5f, 1);

		// The setting, as scenes and the Inspector have it.
		var settled = Show(scene, path);
		settled.blendShapes = "Stretch=1;Nothing=1;Shift=oops";
		scene.Update();
		Check(settled.GetBlendShapeWeight(0) == 1 && settled.GetBlendShapeWeight(1) == 0, "the setting gives weights by name");
		settled.SetBlendShapeWeight(1, 0.5f);
		settled.blendShapes = "";
		scene.Update();
		Check(settled.GetBlendShapeWeight(0) == 0.25f && settled.GetBlendShapeWeight(1) == 0.5f, "an entry taken out gives back the model's own weight, and what code set stays");
		settled.SetBlendShapeWeight(7, 1);
		settled.SetBlendShapeWeight(1, float.NaN);
		Check(settled.GetBlendShapeWeight(7) == 0 && settled.GetBlendShapeWeight(1) == 0.5f, "a shape or a weight that is none is left alone");

		// Two materials, a shape being edited, and the rigger.
		for (int f < ball.faces.Count / 2)
			ball.faces[f].material = 1;
		ball.EditShape(2);
		let parts = scope $"{folder}/parts.glb";
		Check(GlbWriter.Write(parts, ball, StringView[?]("Skin", "Cloth")), "a model in two materials is written");
		let two = SkinnedModel.Load(parts);
		Check(two != null && two.Parts.Count == 2 && two.BlendShapes.Count == 3 && two.BlendShapes[2].vertices.Count == model.BlendShapes[2].vertices.Count, "each part with its own of the shapes, whichever was being edited");
		let rig = scope Rig();
		let problem = scope String();
		Check(rig.LoadSource(parts, problem) && rig.shapes.Count == 3, scope $"the rigger opens it ({problem})");
		rig.AddBone("root", -1, .Zero, .(0, 1, 0));
		for (int i < rig.VertexCount)
			rig.weights.Add(1);
		let rigged = scope $"{folder}/rigged.glb";
		Check(RigExport.Write(rig, rigged, problem), scope $"and writes it ({problem})");
		skinned = Show(scene, rigged);
		skinned.SetBlendShapeWeight("Stretch", 0.5f);
		skinned.SetBlendShapeWeight("Bulge \"out\"", 1);
		var plain = Show(scene, parts);
		plain.SetBlendShapeWeight("Stretch", 0.5f);
		plain.SetBlendShapeWeight("Bulge \"out\"", 1);
		let a = Drawn(skinned), b = Drawn(plain);
		let mine = skinned.Model.Indices, theirs = plain.Model.Indices;
		float off = mine.Count == theirs.Count ? 0 : 1000;
		// The rigger numbers the vertices its own way, but keeps the triangles.
		for (int i = 0; i + 2 < Math.Min(mine.Count, theirs.Count); i += 3)
		{
			var position = Vector3.Zero, normal = Vector3.Zero;
			for (int k < 3)
			{
				position += a[(int)mine[i + k]].position - b[(int)theirs[i + k]].position;
				normal += a[(int)mine[i + k]].normal - b[(int)theirs[i + k]].normal;
			}
			off = Math.Max(off, position.Length + normal.Length);
		}
		Check(off < 0.001f, scope $"with bones and shapes ({off} off)");
	}

	/// An editable model that plays its shapes from a file: which of the two is drawn, whichever component came first.
	static void Editable(StringView folder)
	{
		let ball = Ball();
		defer delete ball;
		let path = scope $"{folder}/editable.glb";
		let bytes = scope List<uint8>();
		Check(GlbWriter.Write(path, ball, StringView[?]("Skin")) && File.ReadAll(path, bytes) case .Ok && GlbWriter.Wrote(bytes), "the modeller knows its own files");
		bytes.Clear();
		Check(File.ReadAll(scope $"{folder}/rigged.glb", bytes) case .Ok && !GlbWriter.Wrote(bytes), "and leaves others alone");
		let older = "{\"asset\":{\"version\":\"2.0\",\"generator\":\"Tallow\"},\"scene\":0,\"scenes\":[{\"nodes\":[0]}],\"nodes\":[{\"mesh\":0,\"name\":\"Model\"}],\"meshes\":";
		Check(GlbWriter.Wrote(.((uint8*)older.Ptr, older.Length)), "and those Tallow 0.3.212 wrote as its own");
		let scene = scope Scene();
		for (int order < 2)
		{
			let object = scene.CreateGameObject("editable");
			ModelMesh model = default;
			SkinnedMeshRenderer skinned = default;
			for (int i < 2)
			{
				if (i == order)
					model = object.AddComponent<ModelMesh>();
				else
					skinned = object.AddComponent<SkinnedMeshRenderer>();
			}
			model.Set(ball);
			skinned.model = path;
			scene.Update();
			bool Animated() => object.GetComponent<MeshRenderer>().RuntimeMesh == skinned.Rig.[Friend]mMesh;
			Check(Animated(), "an editable model with a file to play is drawn from the file");
			model.Preview();
			scene.Update();
			Check(!Animated(), "but itself while it is being edited");
			model.Save();
			scene.Update();
			Check(Animated(), "and from the file again after that");
			object.RemoveComponent<SkinnedMeshRenderer>();
			scene.Update();
			let still = object.GetComponent<MeshRenderer>().RuntimeMesh;
			let posed = scope Mesh();
			ball.Build(posed, .One, -1, false, ball.Weights(.. scope .()));
			Check(still != null && still.Vertices.Count == posed.Vertices.Count && Near(still.Vertices[0].position, posed.Vertices[0].position), "without the file it is drawn itself, with its shapes at their weights");
		}
	}

	// ---- animation ----

	/// Adds a second-long clip that takes some shapes evenly from 0 to a weight; -1 leaves a shape out.
	static void AddClip(SkinnedModel model, StringView name, params float[] to)
	{
		let clip = new SkinnedModel.Clip();
		clip.name.Set(name);
		clip.duration = 1;
		clip.frames = 31;
		clip.data = new float[31 * model.Joints.Count * 10];
		clip.shapes = new float[31 * to.Count];
		for (int f < 31)
		{
			for (int j < model.Joints.Count)
				SkinnedModel.WritePose(clip.data.Ptr + (f * model.Joints.Count + j) * 10, model.Joints[j].restPosition, model.Joints[j].restRotation, .One);
			for (int s < to.Count)
				clip.shapes[f * to.Count + s] = to[s] < 0 ? model.BlendShapes[s].weight : to[s] * f / 30;
		}
		model.Clips.Add(clip);
		model.FindMovedShapes(clip);
	}

	static void Clips(StringView folder)
	{
		let path = scope $"{folder}/ball.glb";
		let model = SkinnedModel.Load(path);
		AddClip(model, "Grow", 1, -1, -1);
		AddClip(model, "Swell", -1, 0.5f, 1);
		let scene = scope Scene();
		var skinned = Show(scene, path);
		skinned.loop = false;
		float Weight(int shape) => skinned.GetBlendShapeWeight(shape);
		skinned.SetBlendShapeWeight(1, 0.7f);
		skinned.Play("Grow", 0);
		Frames(scene, 0.5f);
		Check(Near(Weight(0), 0.5f) && Near(Weight(1), 0.7f) && Weight(2) == 0, scope $"a clip moves its shapes and leaves the others ({Weight(0)} {Weight(1)} {Weight(2)})");
		Check(skinned.Rig.BlendShapeAnimated(0) && !skinned.Rig.BlendShapeAnimated(1), "and only those count as animated");
		skinned.Play("Swell", 0.5f);
		Frames(scene, 0.25f);
		// Half way: Grow at 0.75 fading to the shape's own 0.25; Swell's shapes a quarter of the way from what was set.
		Check(Near(Weight(0), 0.5f) && Near(Weight(1), (0.7f + 0.125f) / 2) && Near(Weight(2), 0.125f), scope $"clips fade into each other ({Weight(0)} {Weight(1)} {Weight(2)})");
		Frames(scene, 1);
		Check(Weight(0) == 0.25f && Near(Weight(1), 0.5f) && Near(Weight(2), 1), "until only the new one counts");
		skinned.PlayLayer("Grow", "Root", 0);
		Frames(scene, 0.5f);
		Check(Near(Weight(0), 0.5f, 0.05f) && Near(Weight(2), 1), scope $"a layer's clip goes over it ({Weight(0)} {Weight(2)})");
		for (int s < 3)
			skinned.SetBlendShapeWeight(s, 0);
		let still = skinned.Rig.AtRest().Vertices;
		var same = still.Count == model.Positions.Count;
		for (int v < (same ? still.Count : 0))
			same &= Near(still[v].position * Vector3(1, 1, -1), model.Positions[v]);
		Check(same && Near(Weight(2), 1), "an editable copy is made of the model at rest, whatever plays");

		// An Animator with .tanim clips.
		let wave = AnimationClip.Create("blendshape-test/wave.tanim", "wave");
		let track = wave.AddShape("Shift");
		track.SetKey(0, .(0.2f, 0, 0), .Zero, .One);
		track.SetKey(1, .(0.6f, 0, 0), .Zero, .One);
		wave.duration = 1;
		wave.AddTrack("Shift").SetKey(0.5f, .(1, 2, 3), .Zero, .One);
		let file = scope $"{folder}/wave.tanim";
		wave.Save(file);
		let again = AnimationClip.Load(file);
		Check(again != null && again.tracks.Count == 2 && again.FindShape("Shift").keys.Count == 2 && again.FindShape("Shift").keys[1].position.x == 0.6f && again.FindTrack("Shift").keys[0].position.z == 3, "a .tanim file keeps blend shapes, apart from a bone of the same name");
		var played = Show(scene, path);
		played.SetBlendShapeWeight(2, 0.3f);
		var animator = played.GameObject.AddComponent<Animator>();
		animator.clips.Set("blendshape-test/wave.tanim");
		scene.StartPlay();
		animator.Play("wave", 0);
		Frames(scene, 0.5f);
		Check(Near(played.GetBlendShapeWeight(1), 0.4f, 0.02f) && Near(played.GetBlendShapeWeight(2), 0.3f), scope $"an Animator's clip moves its shapes and leaves the others ({played.GetBlendShapeWeight(1)} {played.GetBlendShapeWeight(2)})");
		animator.Play("Swell", 0);
		Frames(scene, 0.5f);
		Check(Near(played.GetBlendShapeWeight(1), 0.25f, 0.02f) && Near(played.GetBlendShapeWeight(2), 0.5f, 0.04f), scope $"the model's own clips take over ({played.GetBlendShapeWeight(1)} {played.GetBlendShapeWeight(2)})");

		let controller = new AnimatorController();
		controller.AddState("Wave", "blendshape-test/wave.tanim");
		controller.AddState("Grow", "Grow");
		AnimatorController.[Friend]sCache[new .("blendshape-test/face.tcontroller")] = controller;
		var controlled = Show(scene, path);
		var director = controlled.GameObject.AddComponent<Animator>();
		director.controller.Set("blendshape-test/face.tcontroller");
		Frames(scene, 0.5f);
		// The model's first clip goes on under it, as it does for bones.
		Check(Near(controlled.GetBlendShapeWeight(1), 0.4f, 0.02f) && Near(controlled.GetBlendShapeWeight(0), 0.5f, 0.04f), scope $"a controller's state moves them too ({controlled.GetBlendShapeWeight(0)} {controlled.GetBlendShapeWeight(1)})");
		director.CrossFade("Grow", 0);
		Frames(scene, 0.5f);
		Check(controlled.GetBlendShapeWeight(1) == 0 && Near(controlled.GetBlendShapeWeight(0), 0.5f, 0.04f), scope $"and a state with one of the model's clips, from its start ({controlled.GetBlendShapeWeight(0)} {controlled.GetBlendShapeWeight(1)})");

		// A blend tree, with a layer over it that a mask keeps to the head.
		let full = AnimationClip.Create("blendshape-test/full.tanim", "full");
		full.AddShape("Shift").SetKey(0, .(1, 0, 0), .Zero, .One);
		full.duration = 1;
		let mask = scope AvatarMask();
		mask.SetBone("Head", 1);
		mask.Save(scope $"{folder}/head.tmask");
		let layered = new AnimatorController();
		layered.AddParameter("mix", .Float);
		let tree = new AnimatorController.BlendTree();
		tree.parameterX = 0;
		for (let clip in StringView[?]("blendshape-test/wave.tanim", "blendshape-test/full.tanim"))
		{
			let motion = new AnimatorController.Motion();
			motion.clip.Set(clip);
			motion.threshold = @clip;
			tree.motions.Add(motion);
		}
		let both = layered.AddState("Mixed", "");
		both.blend = tree;
		both.loop = false;
		let face = layered.AddLayer("Face");
		face.weight = 0.5f;
		face.maskAsset.Set(scope $"{folder}/head.tmask");
		for (let clip in StringView[?]("Swell", "blendshape-test/wave.tanim"))
		{
			let state = layered.AddState(@clip == 0 ? "Swell" : "Wave", clip);
			state.layer = 1;
			state.loop = false;
		}
		AnimatorController.[Friend]sCache[new .("blendshape-test/layered.tcontroller")] = layered;
		var mixed = Show(scene, path);
		var mixer = mixed.GameObject.AddComponent<Animator>();
		mixer.controller.Set("blendshape-test/layered.tcontroller");
		mixer.SetFloat("mix", 0.5f);
		Frames(scene, 0.5f);
		// Shift: half way between 0.4 and 1, then half way to the layer's 0.25. The third: half way from 0 to 0.5.
		Check(Near(mixed.GetBlendShapeWeight(1), 0.475f, 0.02f) && Near(mixed.GetBlendShapeWeight(2), 0.25f, 0.02f), scope $"a blend tree mixes them, and a layer goes over it whatever its mask ({mixed.GetBlendShapeWeight(1)} {mixed.GetBlendShapeWeight(2)})");
		mixer.CrossFade("Wave", 1);
		Frames(scene, 0.5f);
		// The tree at its end: 0.8. The layer: half way from Swell's end, 0.5, to Wave's 0.4.
		Check(Near(mixed.GetBlendShapeWeight(1), 0.625f, 0.02f), scope $"and a layer's states fade into each other ({mixed.GetBlendShapeWeight(1)})");
		face.blending = .Additive;
		face.weight = 1;
		mixer.SetLayerWeight(1, 1);
		mixer.CrossFade("Wave", 0);
		mixer.CrossFade("Mixed", 0);
		Frames(scene, 0.5f);
		Check(Near(mixed.GetBlendShapeWeight(1), 0.9f, 0.02f), scope $"an additive layer adds what its clip does ({mixed.GetBlendShapeWeight(1)})");
		scene.StopPlay();
	}

	/// A model made in code: hips 1 m up, a spine on them, and two shapes. unit: what its bones are measured in.
	static SkinnedModel Person(StringView path, float unit, StringView firstShape, StringView secondShape)
	{
		let model = new SkinnedModel();
		model.Joints.Add(.() { name = new .("hips"), parent = -1, restPosition = .(0, 1 / unit, 0), restRotation = .Identity, restScale = .One, inverseBind = .Identity, parentWorld = .Scale(.(unit, unit, unit)) });
		model.Joints.Add(.() { name = new .("spine"), parent = 0, restPosition = .(0, 0.5f / unit, 0), restRotation = .Identity, restScale = .One, inverseBind = .Identity, parentWorld = .Identity });
		for (int v < 3)
		{
			model.Positions.Add(.(v, v % 2, 0));
			model.Normals.Add(.(0, 0, 1));
			model.Colors.Add(0xFFFFFFFF);
			model.UVs.Add(.Zero);
			for (int k < 4)
			{
				model.JointIndices.Add(0);
				model.Weights.Add(k == 0 ? 1 : 0);
			}
			model.Indices.Add((uint32)v);
		}
		for (let name in StringView[?](firstShape, secondShape))
		{
			let shape = new SkinnedModel.BlendShape();
			shape.name.Set(name);
			shape.vertices.Add(0);
			shape.positions.Add(.(0, 1, 0));
			shape.normals.Add(.Zero);
			model.BlendShapes.Add(shape);
		}
		SkinnedModel.[Friend]sCache[new .(path)] = model;
		return model;
	}

	/// Animations saved to a file of their own play on another model: one measured in other units, with other shapes too.
	static void Export(StringView folder)
	{
		let from = Person("blendshape-test/from.glb", 0.01f, "Smile", "Blink");
		let to = Person("blendshape-test/to.glb", 1, "Frown", "Smile");
		AddClip(from, "Talk", 1, -1);
		// The hips go up half a metre and the spine turns a quarter round.
		let talk = from.FindClip("Talk");
		for (int f < 31)
		{
			talk.data[f * 20 + 1] = 100 + 50 * f / 30.0f;
			let turn = Quaternion.AngleAxis(90 * f / 30.0f, .Up);
			SkinnedModel.WritePose(talk.data.Ptr + f * 20 + 10, from.Joints[1].restPosition, turn, .One);
		}

		// And one made in the Animation window.
		let nod = AnimationClip.Create("blendshape-test/nod.tanim", "nod");
		nod.duration = 0.5f;
		nod.AddTrack("spine").SetKey(0, .Zero, .(30, 0, 0), .One);
		nod.AddShape("Blink").SetKey(0, .(0.8f, 0, 0), .Zero, .One);
		let scene = scope Scene();
		var skinned = Show(scene, "blendshape-test/from.glb");
		skinned.exposeBones = true;
		skinned.Refresh();
		var animator = skinned.GameObject.AddComponent<Animator>();
		let baked = AnimationExport.Bake(animator, skinned, nod);
		Check(baked != null && baked.name == "nod" && baked.movesShape != null && baked.movesShape[1] && !baked.movesShape[0], "a .tanim clip is made into one for a file");
		if (baked == null)
			return;
		defer delete baked;

		let path = scope $"{folder}/moves.glb";
		Check(AnimationExport.Write(path, from, scope .() { talk, baked }), "animations are written to a file");
		let library = SkinnedModel.LoadLibrary(path);
		Check(library != null && library.AnimationOnly && library.Clips.Count == 2 && SkinnedModel.Load(path) == null, "which is animations and no model");
		if (library == null)
			return;
		let kept = library.FindClip("Talk");
		float off = 0;
		for (int i < Math.Min(kept.data.Count, talk.data.Count))
			off = Math.Max(off, Math.Abs(kept.data[i] - talk.data[i]));
		Check(library.Joints.Count == 2 && kept.duration == 1 && off < 0.0001f * 100, scope $"with every bone's pose as it was ({off} off, {kept.duration} s)");

		Check(to.ImportClips(library, path) == 2, "another model takes them");
		let taken = to.FindClip("Talk");
		to.SampleJoint(taken, 1, false, 0, let hips, ?, ?);
		to.SampleJoint(taken, 1, false, 1, let spine, let turned, ?);
		Check(Near(hips, .(0, 1.5f, 0)), scope $"its hips go up as far ({hips})");
		Check(Near(spine, .(0, 0.5f, 0)) && Math.Abs(Quaternion.Dot(turned, .AngleAxis(90, .Up))) > 0.9999f, "its spine turns as far, where its own is");
		Check(Near(to.SampleShape(taken, 0.5f, false, 1, 0), 0.5f) && !taken.MovesShape(0), "and its shape of the same name moves");
		let nodded = to.FindClip("nod");
		to.SampleJoint(nodded, 0.25f, false, 1, ?, let bowed, ?);
		from.SampleJoint(baked, 0.25f, false, 1, ?, let bowedThere, ?);
		Check(Math.Abs(Quaternion.Dot(bowed, bowedThere)) > 0.9999f && Math.Abs(bowed.w) < 0.99f && !nodded.MovesShape(0) && !nodded.MovesShape(1), "a shape it does not have is left out");

		// Through the setting, as a scene has it.
		var other = Show(scene, "blendshape-test/to.glb");
		other.clipLibrary = path;
		other.Refresh();
		Check(other.HasClip("Talk"), "a Skinned Mesh Renderer has the clips of the file in its Clip Library");

		// A file that is only made while the scene is open.
		Person("blendshape-test/waiting.glb", 1, "Frown", "Smile");
		let late = scope $"{folder}/late.glb";
		var waiting = Show(scene, "blendshape-test/waiting.glb");
		waiting.clipLibrary = late;
		scene.Update();
		Check(!waiting.HasClip("Talk") && AnimationExport.Write(late, from, scope .() { talk }), "a library that is not there yet");
		SkinnedModel.Forget(late);
		scene.Update();
		Check(waiting.HasClip("Talk"), "is taken once it is");
	}

	/// Bones a file gives as matrices, as every converted FBX's are, stand where it has them.
	static void Bones(StringView folder)
	{
		Quaternion[6] turns = .(.Identity, .AngleAxis(180, .Right), .AngleAxis(180, .Up), .AngleAxis(180, .Forward), .Euler(20, -130, 75), .Euler(-88, 10, 170));
		let position = Vector3(0.002f, -0.5f, 3);
		let file = scope GlbFile();
		let nodes = scope String();
		let joints = scope String();
		let binds = scope List<Matrix4>();
		Matrix4 Bone(int i) => .TRS(position, turns[i], .((i % 2 == 0) ? 1 : -2, 1, 100));
		for (int i < turns.Count)
		{
			let matrix = Bone(i);
			nodes.AppendF("{{\"name\":\"bone{}\",\"matrix\":[", i);
			for (int m < 16)
				nodes.AppendF("{}{:R}", m > 0 ? "," : "", matrix.m[m]);
			nodes.Append((i + 1 < turns.Count) ? scope $"],\"children\":[{i + 1}]}}," : "]},");
			joints.AppendF("{}{}", i > 0 ? "," : "", i);
			binds.Add(.Identity);
		}
		Vector3[3] corners = .(.Zero, .Right, .Up);
		float[12] weights = .(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0);
		uint16[12] bones = default;
		let positions = file.Bounded(.((float*)&corners, 9), "VEC3", GlbFile.Vertices);
		let bones4 = file.Shorts(.(&bones, 12), "VEC4", GlbFile.Vertices);
		let weights4 = file.Floats(.(&weights, 12), "VEC4", GlbFile.Vertices);
		let inverse = file.Floats(.((float*)binds.Ptr, binds.Count * 16), "MAT4");
		let path = scope $"{folder}/bones.glb";
		file.Save(path, scope $"\"scene\":0,\"scenes\":[{{\"nodes\":[0,{turns.Count}]}}],\"nodes\":[{nodes}{{\"mesh\":0,\"skin\":0}}],\"skins\":[{{\"joints\":[{joints}],\"inverseBindMatrices\":{inverse}}}],\"meshes\":[{{\"primitives\":[{{\"attributes\":{{\"POSITION\":{positions},\"JOINTS_0\":{bones4},\"WEIGHTS_0\":{weights4}}}}}]}}]");
		let model = SkinnedModel.Load(path);
		Check(model != null && model.Joints.Count == turns.Count, "a file with its bones as matrices is read");
		if (model == null)
			return;
		for (let joint in model.Joints)
		{
			let given = Bone(@joint.Index);
			let read = Matrix4.TRS(joint.restPosition, joint.restRotation, joint.restScale);
			float off = 0;
			for (int m < 16)
				off = Math.Max(off, Math.Abs(given.m[m] - read.m[m]));
			Check(off < 0.001f, scope $"bone {@joint.Index} stands as its matrix has it ({off} off)");
		}
	}

	/// A file whose animation also moves the shape of a mesh that is not drawn (it is lines).
	static void Undrawn(StringView folder)
	{
		let file = scope GlbFile();
		let corners = Vector3[3](.Zero, .Right, .Up);
		let from0To1 = float[2](0, 1);
		let positions = file.Bounded(float[9](0, 0, 0, 1, 0, 0, 0, 1, 0), "VEC3", GlbFile.Vertices);
		let times = file.Bounded(from0To1), weights = file.Floats(from0To1);
		let meshes = scope String(), channels = scope String();
		for (int i < 2)
		{
			let target = file.Target(corners, corners, .. scope .());
			meshes.AppendF("{}{{\"primitives\":[{{\"attributes\":{{\"POSITION\":{}}},\"mode\":{},\"targets\":[{}]}}],\"extras\":{{\"targetNames\":[\"Shape {}\"]}}}}", i > 0 ? "," : "", positions, i == 0 ? 4 : 1, target, i);
			channels.AppendF("{}{{\"sampler\":0,\"target\":{{\"node\":{},\"path\":\"weights\"}}}}", i > 0 ? "," : "", i);
		}
		let path = scope $"{folder}/undrawn.glb";
		file.Save(path, scope $"\"scene\":0,\"scenes\":[{{\"nodes\":[0,1]}}],\"nodes\":[{{\"mesh\":0}},{{\"mesh\":1}}],\"meshes\":[{meshes}],\"animations\":[{{\"samplers\":[{{\"input\":{times},\"output\":{weights}}}],\"channels\":[{channels}]}}]");
		let model = SkinnedModel.Load(path);
		Check(model != null && model.BlendShapes.Count == 1 && model.Clips.Count == 1 && model.Clips[0].shapes.Count == model.Clips[0].frames && Near(model.SampleShape(model.Clips[0], 0.5f, false, 0, 0), 0.5f), "the shape of a mesh that is not drawn is left out, of its animation too");
	}

	public static int Run()
	{
		sFailed = 0;
		sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-blendshape-test-{}", DateTime.UtcNow.Ticks);
		if (Directory.CreateDirectory(folder) case .Err)
		{
			Console.WriteLine(scope $"FAIL: could not make {folder}");
			return 1;
		}
		Shapes();
		Copies();
		Tools();
		Files(folder);
		Unlit(folder);
		Editable(folder);
		Clips(folder);
		Export(folder);
		Bones(folder);
		Undrawn(folder);
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"blend shapes: {sChecks - sFailed} of {sChecks} checks passed");
		return sFailed > 0 ? 1 : 0;
	}
}
