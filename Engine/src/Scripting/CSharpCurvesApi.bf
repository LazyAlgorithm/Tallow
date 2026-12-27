using System;
using System.Collections;

namespace Tallow;

/// Curves for C# (Managed/Tallow.API/Curves.cs). Points travel as nine floats (position, handle, roll, width, corner),
/// samples as twelve (CurveSample's fields in order). A call that fills a buffer returns how many floats it has: call
/// again with a bigger one when that is more than it was given.
[CSharpExpose]
static class CSharpCurves
{
	const int PointFloats = 9;
	const int SampleFloats = 12;

	static CurvePath Of(uint64 session, uint64 entity) => CSharpRuntime.PhysicsObject(session, entity)?.GetComponent<CurvePath>();

	static void Read(Span<float> values, List<CurvePoint> points)
	{
		for (int i < values.Length / PointFloats)
		{
			let v = values.Slice(i * PointFloats, PointFloats);
			CurvePoint point = .(.(v[0], v[1], v[2]));
			point.handle = .(v[3], v[4], v[5]);
			point.roll = v[6];
			point.width = v[7];
			point.corner = v[8] != 0;
			points.Add(point);
		}
	}

	/// The curve through the points as samples.
	[CSharpExpose]
	public static int32 Sample(Span<float> points, bool closed, bool upright, float spacing, Span<float> buffer)
	{
		let list = scope List<CurvePoint>();
		Read(points, list);
		let samples = scope List<CurveSample>();
		CurveMath.Sample(list, closed, upright, spacing, samples);
		let count = samples.Count * SampleFloats;
		if (count > 0 && buffer.Length >= count)
			Internal.MemCpy(buffer.Ptr, samples.Ptr, count * sizeof(float));
		return (int32)count;
	}

	/// The mesh of an outline (x, y pairs) run along samples: eight floats a vertex (position, normal, uv), then the
	/// indices as floats. sizes gets the vertex and index counts.
	[CSharpExpose]
	public static int32 Extrude(Span<float> samples, bool loop, Span<float> outline, bool closed, bool smooth, float textureLength, Span<float> sizes, Span<float> buffer)
	{
		let list = scope List<CurveSample>();
		for (int i < samples.Length / SampleFloats)
			list.Add(*(CurveSample*)(samples.Ptr + i * SampleFloats));
		let shape = scope List<Vector2>();
		for (int i < outline.Length / 2)
			shape.Add(.(outline[i * 2], outline[i * 2 + 1]));
		let vertices = scope List<MeshVertex>();
		let indices = scope List<uint32>();
		CurveMath.Extrude(list, loop, shape, closed, smooth, textureLength, vertices, indices);
		if (sizes.Length >= 2)
		{
			sizes[0] = vertices.Count;
			sizes[1] = indices.Count;
		}
		let count = vertices.Count * 8 + indices.Count;
		if (buffer.Length < count)
			return (int32)count;
		int at = 0;
		for (let v in vertices)
		{
			for (let value in float[8](v.position.x, v.position.y, v.position.z, v.normal.x, v.normal.y, v.normal.z, v.uv.x, v.uv.y))
				buffer[at++] = value;
		}
		for (let index in indices)
			buffer[at++] = index;
		return (int32)count;
	}

	/// A Curve Path's points, in its object's own space or the world; -1 without one.
	[CSharpExpose]
	public static int32 PathPoints(uint64 session, uint64 entity, bool world, Span<float> buffer)
	{
		let path = Of(session, entity);
		if (path == null)
			return -1;
		let count = path.Points.Count * PointFloats;
		if (buffer.Length < count)
			return (int32)count;
		int at = 0;
		let toWorld = path.Transform.LocalToWorld;
		for (var p in path.Points)
		{
			if (world)
			{
				p.position = toWorld.TransformPoint(p.position);
				p.handle = toWorld.TransformDirection(p.handle);
			}
			for (let value in float[PointFloats](p.position.x, p.position.y, p.position.z, p.handle.x, p.handle.y, p.handle.z, p.roll, p.width, p.corner ? 1 : 0))
				buffer[at++] = value;
		}
		return (int32)count;
	}

	[CSharpExpose]
	public static bool SetPathPoints(uint64 session, uint64 entity, Span<float> points)
	{
		let path = Of(session, entity);
		if (path == null)
			return false;
		path.Points.Clear();
		Read(points, path.Points);
		path.PointsChanged();
		return true;
	}

	/// Shapes a terrain (entity 0: the scene's) as the path's Ground says: -1 without a path.
	[CSharpExpose]
	public static int32 PathShapeTerrain(uint64 session, uint64 entity, uint64 terrain)
	{
		let path = Of(session, entity);
		if (path == null)
			return -1;
		return path.ShapeTerrain(terrain == 0 ? null : CSharpRuntime.PhysicsObject(session, terrain)?.GetComponent<VoxelTerrain>()) ? 1 : 0;
	}
}
