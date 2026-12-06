using System;
using System.Collections;
using Stampede2D.Globals;

namespace Stampede2D.Deformables;

public struct ClothTriangle
{
	public int a;
	public int b;
	public int c;
}

public struct ClothMaterial
{
	public float stretchCompliance;
	public float areaCompliance;
	public float bendCompliance;
	public float dampingRate;

	public static ClothMaterial Default => .{
		stretchCompliance = SoftConstraints.StretchCompliance,
		areaCompliance = SoftConstraints.AreaCompliance,
		bendCompliance = SoftConstraints.BendCompliance
	};
}

// Each pair (a, copyA) and (b, copyB) starts at coincident rest positions.
// A zero threshold disables that trigger. Two zero thresholds keep the seam welded.
public struct ClothSeamDef
{
	public int a;
	public int b;
	public int copyA;
	public int copyB;
	public float openingStrain;
	public float reactionForce;
}

public struct ClothTear
{
	public uint32 edgeId;
	public uint64 a;
	public uint64 b;
	public uint64 copyA;
	public uint64 copyB;
}

static class ClothMesh
{
	private struct Edge
	{
		public int a;
		public int b;
		public int first;
		public int second;
	}

	private struct Row
	{
		public SoftConstraintKind kind;
		public int a;
		public int b;
		public int c;
	}

	public static ParticleResult Build(WorldSoftBodies system, Span<ParticleDef> vertices, Span<ClothTriangle> faces,
		ClothMaterial material, Span<ClothSeamDef> seams, Span<ParticleHandle> handles, Span<uint32> edgeIds)
	{
		if (faces.Length == 0 || vertices.Length < 3 || handles.Length != vertices.Length
			|| edgeIds.Length != seams.Length || !Nonnegative(material.stretchCompliance)
			|| !Nonnegative(material.areaCompliance) || !Nonnegative(material.bendCompliance)
			|| !Nonnegative(material.dampingRate))
			return .InvalidInput;

		let pool = system.particles;
		let stats = pool.GetStats();
		int remainingRows = system.constraints.Capacity - system.constraints.Count;
		if (vertices.Length > stats.capacity - stats.count || faces.Length > remainingRows
			|| seams.Length > system.settings.seamCapacity - (system.cloth?.count ?? 0))
			return .CapacityExceeded;
		if ((uint64)vertices.Length > uint64.MaxValue - pool.[Friend]lastToken
			|| vertices.Length > pool.[Friend]freeSlots.Count + stats.reservedCapacity - pool.[Friend]slotCount)
			return .IdentityExhausted;

		// Heap scratch throughout: mesh sizes are the caller's.
		int[] merged = new int[vertices.Length];
		defer delete merged;
		for (int i < vertices.Length)
		{
			if (!ParticleStorage.[Friend]Valid(vertices[i]))
				return .InvalidInput;
			merged[i] = i;
		}
		let mapped = scope List<ClothTriangle>();
		let edges = scope List<Edge>();
		if (!BuildEdges(faces, vertices, edges))
			return .InvalidInput;
		for (let seam in seams)
		{
			bool forward = false, copyForward = false;
			if (!Nonnegative(seam.openingStrain) || !Nonnegative(seam.reactionForce)
				|| !Boundary(edges, seam.a, seam.b, out forward)
				|| !Boundary(edges, seam.copyA, seam.copyB, out copyForward)
				|| forward == copyForward || seam.a == seam.copyA || seam.b == seam.copyB
				|| vertices[seam.a].position != vertices[seam.copyA].position
				|| vertices[seam.b].position != vertices[seam.copyB].position)
				return .InvalidInput;
			Join(merged, seam.a, seam.copyA);
			Join(merged, seam.b, seam.copyB);
		}
		for (int i < seams.Length)
			for (int j < i)
				if (SameMergedEdge(merged, seams[i], seams[j]))
					return .InvalidInput;

		let rows = scope List<Row>();
		for (let edge in edges)
		{
			rows.Add(Row { kind = .Stretch, a = edge.a, b = edge.b });
			if (edge.second >= 0)
			{
				int a = Opposite(faces, edge.first);
				int b = Opposite(faces, edge.second);
				rows.Add(Row { kind = .Bend, a = Math.Min(a, b), b = Math.Max(a, b) });
			}
		}
		for (let face in faces)
		{
			rows.Add(Row { kind = .Area, a = face.a, b = face.b, c = face.c });
			mapped.Add(ClothTriangle { a = Root(merged, face.a), b = Root(merged, face.b), c = Root(merged, face.c) });
		}
		for (let seam in seams)
		{
			rows.Add(Distance(.Weld, seam.a, seam.copyA));
			rows.Add(Distance(.Weld, seam.b, seam.copyB));
		}
		edges.Clear();
		if (!BuildEdges(mapped, vertices, edges, merged) || !Planar(mapped, vertices, edges))
			return .InvalidInput;

		rows.Sort(scope (a, b) =>
		{
			if (a.kind != b.kind)
				return (int)a.kind - (int)b.kind;
			if (a.a != b.a)
				return a.a - b.a;
			if (a.b != b.b)
				return a.b - b.b;
			return a.c - b.c;
		});
		int unique = 0;
		for (int i < rows.Count)
		{
			let row = rows[i];
			if (i > 0 && row == rows[i - 1])
				continue;
			if (row.kind == .Area)
			{
				let face = Canonical(ClothTriangle { a = row.a, b = row.b, c = row.c });
				float area = 0.5f * Vector2D.Cross(vertices[face.b].position - vertices[face.a].position,
					vertices[face.c].position - vertices[face.a].position);
				if (!(area > 0 && area <= float.MaxValue))
					return .InvalidInput;
			}
			else if (row.kind != .Weld)
			{
				float length = (vertices[row.b].position - vertices[row.a].position).Length;
				if (!(length > 0 && length <= float.MaxValue))
					return .InvalidInput;
			}
			unique++;
		}
		if (unique > remainingRows)
			return .CapacityExceeded;

		// Every new row references fresh tokens. Checks above make this commit infallible.
		for (int i < vertices.Length)
			pool.Create(vertices[i], out handles[i]);
		for (int i < rows.Count)
		{
			let row = rows[i];
			if (i > 0 && row == rows[i - 1])
				continue;
			switch (row.kind)
			{
			case .Stretch: system.constraints.AddStretch(handles[row.a], handles[row.b], material.stretchCompliance, material.dampingRate);
			case .Bend: system.constraints.AddBend(handles[row.a], handles[row.b], material.bendCompliance, material.dampingRate);
			case .Area: system.constraints.AddArea(handles[row.a], handles[row.b], handles[row.c], material.areaCompliance, material.dampingRate);
			case .Weld: system.constraints.[Friend]Add(.Weld, handles[row.a], handles[row.b], default, 0, 0);
			}
		}
		for (int i < seams.Length)
		{
			let seam = seams[i];
			let restLength = (vertices[seam.b].position - vertices[seam.a].position).Length;
			edgeIds[i] = system.cloth.Add(seam, handles, restLength);
		}
		if (system.selfCollision != null)
			for (int i < vertices.Length)
				system.selfCollision.meshTokens[handles[i].index] = handles[0].token;
		system.hasCloth = true;
		return .Success;
	}

	private static Row Distance(SoftConstraintKind kind, int a, int b)
		=> .{ kind = kind, a = Math.Min(a, b), b = Math.Max(a, b) };

	private static ClothTriangle Canonical(ClothTriangle face)
	{
		if (face.b < face.a && face.b < face.c)
			return .{ a = face.b, b = face.c, c = face.a };
		if (face.c < face.a && face.c < face.b)
			return .{ a = face.c, b = face.a, c = face.b };
		return face;
	}

	public static bool Nonnegative(float value) => value >= 0 && value <= float.MaxValue;

	private static int Root(int[] parents, int i)
	{
		var i;
		while (parents[i] != i)
		{
			parents[i] = parents[parents[i]];
			i = parents[i];
		}
		return i;
	}

	private static void Join(int[] parents, int a, int b)
	{
		parents[Root(parents, a)] = Root(parents, b);
	}

	private static bool SameMergedEdge(int[] merged, ClothSeamDef a, ClothSeamDef b)
	{
		int aa = Root(merged, a.a), ab = Root(merged, a.b);
		int ba = Root(merged, b.a), bb = Root(merged, b.b);
		return (aa == ba && ab == bb) || (aa == bb && ab == ba);
	}

	private static int Opposite(Span<ClothTriangle> faces, int corner)
	{
		let face = faces[corner / 3];
		switch (corner % 3)
		{
		case 0: return face.c;
		case 1: return face.a;
		default: return face.b;
		}
	}

	private static double Side(Vector2D a, Vector2D b, Vector2D c)
		=> ((double)b.x - a.x) * ((double)c.y - a.y) - ((double)b.y - a.y) * ((double)c.x - a.x);

	private static bool BuildEdges(Span<ClothTriangle> faces, Span<ParticleDef> vertices, List<Edge> edges, int[] merged = null)
	{
		int[] fans = new int[3 * faces.Length];
		defer delete fans;
		int[] firstCorner = new int[vertices.Length];
		defer delete firstCorner;
		for (int i < firstCorner.Count)
			firstCorner[i] = -1;
		for (int i < faces.Length)
		{
			let face = faces[i];
			if ((uint)face.a >= (uint)vertices.Length || (uint)face.b >= (uint)vertices.Length
				|| (uint)face.c >= (uint)vertices.Length || !(Side(vertices[face.a].position,
					vertices[face.b].position, vertices[face.c].position) > 0))
				return false;
			edges.Add(MakeEdge(face.a, face.b, 3 * i));
			edges.Add(MakeEdge(face.b, face.c, 3 * i + 1));
			edges.Add(MakeEdge(face.c, face.a, 3 * i + 2));
			fans[3 * i] = 3 * i;
			fans[3 * i + 1] = 3 * i + 1;
			fans[3 * i + 2] = 3 * i + 2;
		}
		edges.Sort(scope (a, b) =>
		{
			int low = Math.Min(a.a, a.b) - Math.Min(b.a, b.b);
			if (low != 0)
				return low;
			int high = Math.Max(a.a, a.b) - Math.Max(b.a, b.b);
			return high != 0 ? high : a.first - b.first;
		});
		int kept = 0;
		for (int i < edges.Count)
		{
			var edge = edges[i];
			if (kept > 0)
			{
				ref Edge prev = ref edges[kept - 1];
				if (Math.Min(prev.a, prev.b) == Math.Min(edge.a, edge.b)
					&& Math.Max(prev.a, prev.b) == Math.Max(edge.a, edge.b))
				{
					if (prev.second >= 0 || prev.a == edge.a)
						return false;
					prev.second = edge.first;
					Join(fans, prev.first, Next(edge.first));
					Join(fans, Next(prev.first), edge.first);
					continue;
				}
			}
			edges[kept++] = edge;
		}
		edges.RemoveRange(kept, edges.Count - kept);
		for (int i < faces.Length)
		{
			let face = faces[i];
			if (!SingleFan(firstCorner, fans, face.a, 3 * i)
				|| !SingleFan(firstCorner, fans, face.b, 3 * i + 1)
				|| !SingleFan(firstCorner, fans, face.c, 3 * i + 2))
				return false;
		}
		for (int i < vertices.Length)
			if ((merged == null || Root(merged, i) == i) && firstCorner[i] < 0)
				return false;
		return true;
	}

	private static Edge MakeEdge(int a, int b, int corner) => .{ a = a, b = b, first = corner, second = -1 };
	private static int Next(int corner) => (corner % 3 == 2) ? corner - 2 : corner + 1;

	private static bool SingleFan(int[] first, int[] fans, int vertex, int corner)
	{
		if (first[vertex] < 0)
			first[vertex] = corner;
		return Root(fans, first[vertex]) == Root(fans, corner);
	}

	private static bool Boundary(List<Edge> edges, int a, int b, out bool forward)
	{
		forward = false;
		for (let edge in edges)
		{
			if (edge.second < 0 && ((edge.a == a && edge.b == b) || (edge.a == b && edge.b == a)))
			{
				forward = edge.a == a;
				return true;
			}
		}
		return false;
	}

	private static bool Planar(Span<ClothTriangle> faces, Span<ParticleDef> vertices, List<Edge> edges)
	{
		for (int i < edges.Count)
		{
			let edge = edges[i];
			let a = vertices[edge.a].position;
			let b = vertices[edge.b].position;
			for (int j < i)
			{
				let other = edges[j];
				let c = vertices[other.a].position;
				let d = vertices[other.b].position;
				double sc = Side(a, b, c), sd = Side(a, b, d);
				double sa = Side(c, d, a), sb = Side(c, d, b);
				if ((sc * sd < 0 && sa * sb < 0)
					|| (other.a != edge.a && other.a != edge.b && OnSegment(a, b, c, sc))
					|| (other.b != edge.a && other.b != edge.b && OnSegment(a, b, d, sd))
					|| (edge.a != other.a && edge.a != other.b && OnSegment(c, d, a, sa))
					|| (edge.b != other.a && edge.b != other.b && OnSegment(c, d, b, sb)))
					return false;
			}
		}
		for (let face in faces)
		{
			let a = vertices[face.a].position;
			let b = vertices[face.b].position;
			let c = vertices[face.c].position;
			for (let vertex in vertices)
			{
				let p = vertex.position;
				if (Side(a, b, p) > 0 && Side(b, c, p) > 0 && Side(c, a, p) > 0)
					return false;
			}
		}
		return true;
	}

	private static bool OnSegment(Vector2D a, Vector2D b, Vector2D p, double side)
		=> side == 0 && p.x >= Math.Min(a.x, b.x) && p.x <= Math.Max(a.x, b.x)
			&& p.y >= Math.Min(a.y, b.y) && p.y <= Math.Max(a.y, b.y);
}
