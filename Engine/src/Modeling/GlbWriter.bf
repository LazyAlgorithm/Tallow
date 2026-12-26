using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// Writes a model made in the editor to a binary glTF (.glb) file, for other tools (Blender), other engines, the rigger
/// and Skinned Mesh Renderers. Positions, normals, texture coordinates, vertex colours and blend shapes are kept.
static class GlbWriter
{
	const String Generator = "Tallow modeller";

	/// How files written before 0.3.213 start, which did not say what in Tallow wrote them.
	const String Before = "\"generator\":\"Tallow\"},\"scene\":0,\"scenes\":[{\"nodes\":[0]}],\"nodes\":[{\"mesh\":0,\"name\":\"Model\"}]";

	/// Whether a file's bytes were written here, and not by anything else since.
	public static bool Wrote(Span<uint8> file)
	{
		let start = StringView((char8*)file.Ptr, Math.Min(file.Length, 200));
		return start.Contains(Generator) || start.Contains(Before);
	}

	/// Not AddRange(float[?](...)): the Beef compiler stops on that when it builds for Android.
	static void Put<T>(List<T> list, params Span<T> values) => list.AddRange(values);

	public static bool Write(StringView path, EditMesh model, Span<StringView> materialNames)
	{
		let file = scope List<uint8>();
		return Write(file, model, materialNames, .One) && File.WriteAll(path, file) case .Ok;
	}

	/// The bytes of the file: one primitive per material slot, each with a plain material of the name given. scale: that
	/// of the object the model is on, which Auto texture coordinates go by (ModelMesh.UVScale).
	public static bool Write(List<uint8> output, EditMesh model, Span<StringView> materialNames, Vector3 scale)
	{
		let file = scope GlbFile();
		let primitives = scope String();
		let mesh = scope Mesh();
		let shaped = scope Mesh();
		let shapeNames = scope List<StringView>();
		let shapeWeights = scope List<float>();
		// How much of each blend shape a mesh is built with.
		let amounts = scope List<float>();
		for (let shape in model.shapes)
		{
			shapeNames.Add(shape.name);
			shapeWeights.Add(shape.weight);
			amounts.Add(0);
		}
		let slots = Math.Max(model.MaterialCount, 1);
		for (int32 slot < (int32)slots)
		{
			let only = slots > 1 ? slot : -1;
			model.Build(mesh, scale, only, false, amounts);
			let n = mesh.Vertices.Count;
			if (mesh.Indices.Count == 0)
				continue;
			// Not given a size: a list made with one is on the stack, which a dense model does not fit on.
			let positions = scope List<float>(), normals = scope List<float>(), uvs = scope List<float>(), colors = scope List<float>();
			for (let v in mesh.Vertices)
			{
				// Tallow is left-handed; glTF is right-handed with Z the other way.
				Put(positions, v.position.x, v.position.y, -v.position.z);
				Put(normals, v.normal.x, v.normal.y, -v.normal.z);
				Put(uvs, v.uv.x, v.uv.y);
				// glTF's colours are linear, ours sRGB.
				let c = EditMesh.ColorFromABGR(v.color);
				Put(colors, Math.Pow(c.r, 2.2f), Math.Pow(c.g, 2.2f), Math.Pow(c.b, 2.2f), c.a);
			}
			// Flipping Z turns the triangles' winding round: put it back.
			let indices = scope List<uint32>();
			for (int i = 0; i + 2 < mesh.Indices.Count; i += 3)
				Put(indices, mesh.Indices[i], mesh.Indices[i + 2], mesh.Indices[i + 1]);
			let position = file.Bounded(positions, "VEC3", GlbFile.Vertices);
			let normal = file.Floats(normals, "VEC3", GlbFile.Vertices);
			let uv = file.Floats(uvs, "VEC2", GlbFile.Vertices);
			let color = file.Floats(colors, "VEC4", GlbFile.Vertices);
			primitives.AppendF("{}{{\"attributes\":{{\"POSITION\":{},\"NORMAL\":{},\"TEXCOORD_0\":{},\"COLOR_0\":{}}},\"indices\":{},\"material\":{}", primitives.IsEmpty ? "" : ",", position, normal, uv, color, file.Triangles(indices), slot);
			// Each blend shape: how the model with all of it differs, vertex for vertex.
			let targets = scope String();
			let moves = scope List<Vector3>(), turns = scope List<Vector3>();
			for (int s < amounts.Count)
			{
				amounts[s] = 1;
				model.Build(shaped, scale, only, false, amounts);
				amounts[s] = 0;
				moves.Clear();
				turns.Clear();
				for (int i < n)
				{
					let move = shaped.Vertices[i].position - mesh.Vertices[i].position;
					let turn = shaped.Vertices[i].normal - mesh.Vertices[i].normal;
					moves.Add(.(move.x, move.y, -move.z));
					turns.Add(.(turn.x, turn.y, -turn.z));
				}
				file.Target(moves, turns, targets);
			}
			if (!targets.IsEmpty)
				primitives.AppendF(",\"targets\":[{}]", targets);
			primitives.Append('}');
		}
		if (primitives.IsEmpty)
			return false;
		let json = scope String();
		json.AppendF("\"scene\":0,\"scenes\":[{{\"nodes\":[0]}}],\"nodes\":[{{\"mesh\":0,\"name\":\"Model\"}}],\"meshes\":[{{\"primitives\":[{}]", primitives);
		GlbFile.Shapes(shapeNames, shapeWeights, json);
		json.Append("}],\"materials\":[");
		for (int m < slots)
		{
			let name = GlbFile.Escape(m < materialNames.Length ? materialNames[m] : "Material", .. scope .());
			json.AppendF("{}{{\"name\":\"{}\",\"pbrMetallicRoughness\":{{\"baseColorFactor\":[1,1,1,1],\"metallicFactor\":0,\"roughnessFactor\":0.85}}}}", m > 0 ? "," : "", name);
		}
		json.Append(']');
		file.Finish(json, output, Generator);
		return true;
	}
}
