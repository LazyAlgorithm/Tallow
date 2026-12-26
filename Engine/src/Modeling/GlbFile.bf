using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// A binary glTF (.glb) file being written: its numbers, and the JSON that says where each run of them is. What uses it
/// (GlbWriter, RigExport, AnimationExport) writes the rest of the JSON.
class GlbFile
{
	/// What a run of numbers is for.
	public const int Vertices = 34962, Indices = 34963;
	const int UInt16 = 5123, UInt32 = 5125, Float = 5126;

	List<uint8> mData = new .() ~ delete _;
	String mViews = new .() ~ delete _;
	String mAccessors = new .() ~ delete _;
	int mViewCount, mAccessorCount;

	/// Adds bytes; returns the number of the view of them.
	public int View(Span<uint8> bytes, int target = 0)
	{
		while (mData.Count % 4 != 0)
			mData.Add(0);
		mViews.AppendF("{}{{\"buffer\":0,\"byteOffset\":{},\"byteLength\":{}", mViewCount > 0 ? "," : "", mData.Count, bytes.Length);
		if (target != 0)
			mViews.AppendF(",\"target\":{}", target);
		mViews.Append('}');
		mData.AddRange(bytes);
		return mViewCount++;
	}

	int Accessor(int view, int count, StringView type, int componentType, StringView more = "")
	{
		mAccessors.Append(mAccessorCount > 0 ? "," : "", "{");
		if (view >= 0)
			mAccessors.AppendF("\"bufferView\":{},", view);
		mAccessors.AppendF("\"componentType\":{},\"count\":{},\"type\":\"{}\"{}}}", componentType, count, type, more);
		return mAccessorCount++;
	}

	/// Adds a list of numbers, or of the things they make up ("VEC3", "MAT4"...); returns its number, for the JSON.
	public int Floats(Span<float> values, StringView type = "SCALAR", int target = 0) =>
		Accessor(View(.((uint8*)values.Ptr, values.Length * 4), target), values.Length / Width(type), type, Float);
	public int Shorts(Span<uint16> values, StringView type, int target = 0) =>
		Accessor(View(.((uint8*)values.Ptr, values.Length * 2), target), values.Length / Width(type), type, UInt16);
	public int Triangles(Span<uint32> corners) =>
		Accessor(View(.((uint8*)corners.Ptr, corners.Length * 4), Indices), corners.Length, "SCALAR", UInt32);

	static int Width(StringView type)
	{
		switch (type)
		{
		case "VEC2": return 2;
		case "VEC3": return 3;
		case "VEC4": return 4;
		case "MAT4": return 16;
		default: return 1;
		}
	}

	/// Adds a list with the box round it, which glTF asks for with positions and times.
	public int Bounded(Span<float> values, StringView type = "SCALAR", int target = 0) =>
		Accessor(View(.((uint8*)values.Ptr, values.Length * 4), target), values.Length / Width(type), type, Float, Box(values, Width(type), false, .. scope .()));

	/// The "min" and "max" of a list. zero: the list also has places that are 0 and not in it.
	static void Box(Span<float> values, int width, bool zero, String output)
	{
		for (int end < 2)
		{
			output.Append(end == 0 ? ",\"min\":[" : ",\"max\":[");
			for (int c < width)
			{
				var most = zero || values.IsEmpty ? 0 : values[c];
				for (int i = c; i < values.Length; i += width)
					most = end == 0 ? Math.Min(most, values[i]) : Math.Max(most, values[i]);
				output.AppendF("{}{}", c > 0 ? "," : "", most);
			}
			output.Append(']');
		}
	}

	/// Adds a primitive's part in one blend shape, how far it moves and turns each vertex, as an entry of the primitive's
	/// "targets". Only the vertices it changes are written.
	public void Target(Span<Vector3> moves, Span<Vector3> turns, String output)
	{
		let vertices = scope List<uint32>();
		let positions = scope List<Vector3>();
		let normals = scope List<Vector3>();
		for (int v < moves.Length)
		{
			if (moves[v].LengthSquared < 1.0e-14f && turns[v].LengthSquared < 1.0e-8f)
				continue;
			vertices.Add((uint32)v);
			positions.Add(moves[v]);
			normals.Add(turns[v]);
		}
		var places = -1;
		if (!vertices.IsEmpty)
			places = View(.((uint8*)vertices.Ptr, vertices.Count * 4));
		int Sparse(List<Vector3> vectors)
		{
			let values = Span<float>((float*)vectors.Ptr, vectors.Count * 3);
			let more = Box(values, 3, vectors.Count < moves.Length, .. scope .());
			if (places >= 0)
				more.AppendF(",\"sparse\":{{\"count\":{},\"indices\":{{\"bufferView\":{},\"componentType\":{}}},\"values\":{{\"bufferView\":{}}}}}",
					vectors.Count, places, UInt32, View(.((uint8*)values.Ptr, values.Length * 4)));
			return Accessor(-1, moves.Length, "VEC3", Float, more);
		}
		let position = Sparse(positions);
		output.AppendF("{}{{\"POSITION\":{},\"NORMAL\":{}}}", output.IsEmpty ? "" : ",", position, Sparse(normals));
	}

	/// What a mesh with blend shapes says of them, after its primitives: their weights and names (which are kept where
	/// Blender and other tools look for them).
	public static void Shapes(List<StringView> names, List<float> weights, String output)
	{
		if (names.IsEmpty)
			return;
		output.Append(",\"weights\":[");
		for (let weight in weights)
			output.AppendF("{}{}", @weight.Index > 0 ? "," : "", weight);
		output.Append("],\"extras\":{\"targetNames\":[");
		for (let name in names)
			output.AppendF("{}\"{}\"", @name.Index > 0 ? "," : "", Escape(name, .. scope .()));
		output.Append("]}");
	}

	/// Text as it goes between quotes in JSON.
	public static void Escape(StringView text, String output)
	{
		for (let c in text.RawChars)
		{
			if (c == '"' || c == '\\')
				output.Append('\\');
			if (c >= ' ')
				output.Append(c);
		}
	}

	/// Writes the file (see Finish).
	public bool Save(StringView fullPath, StringView json)
	{
		let file = scope List<uint8>();
		Finish(json, file);
		return File.WriteAll(fullPath, file) case .Ok;
	}

	/// The bytes of the file. json: everything in it but the version and the numbers, as "\"scene\":0,...", with no
	/// brackets round it and no comma after it. generator: what the file says wrote it.
	public void Finish(StringView json, List<uint8> file, StringView generator = "Tallow")
	{
		while (mData.Count % 4 != 0)
			mData.Add(0);
		let text = scope String();
		text.AppendF("{{\"asset\":{{\"version\":\"2.0\",\"generator\":\"{}\"}},{}", generator, json);
		if (!mData.IsEmpty)
			text.AppendF(",\"buffers\":[{{\"byteLength\":{}}}],\"bufferViews\":[{}],\"accessors\":[{}]", mData.Count, mViews, mAccessors);
		text.Append('}');
		while (text.Length % 4 != 0)
			text.Append(' ');
		void U32(uint32 value)
		{
			file.Add((uint8)value);
			file.Add((uint8)(value >> 8));
			file.Add((uint8)(value >> 16));
			file.Add((uint8)(value >> 24));
		}
		U32(0x46546C67); // "glTF"
		U32(2);
		U32((uint32)(12UL + 8 + (uint64)text.Length + 8 + (uint64)mData.Count));
		U32((uint32)text.Length);
		U32(0x4E4F534A); // "JSON"
		file.AddRange(.((uint8*)text.Ptr, text.Length));
		U32((uint32)mData.Count);
		U32(0x004E4942); // "BIN"
		file.AddRange(mData);
	}
}
