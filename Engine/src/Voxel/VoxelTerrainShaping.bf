using System;
using System.Collections;

namespace Tallow;

/// Shaping the ground from code to exact heights: level areas for buildings, paths and tunnels along a line of points,
/// and reading the ground's height. Unlike a brush these reach ground that is not loaded as well (it is made, shaped and
/// kept as sculpting), so a game can lay out its world before anyone has seen it.
extension VoxelTerrain
{
	public enum ShapeKind : uint8
	{
		/// Level across, at the height of the points along it.
		Path,
		/// A level rectangle.
		Box,
		/// Cut through the ground with a flat floor at the points and an arched roof.
		Tunnel,
		/// A round hole with the points down its middle.
		RoundTunnel
	}

	/// One change to the ground, in the terrain's own space.
	public class GroundShape
	{
		public ShapeKind kind;
		/// Where it runs, w being half its width there. A Box has one point; a Path of one point is a circle. A point with
		/// its w below zero starts another line, so that one shape can be a whole network of paths.
		public List<Vector4> points = new .() ~ delete _;
		/// Metres over which the ground beside it goes back to what it was (Path and Box).
		public float blend;
		/// Tunnel: from floor to roof.
		public float height;
		/// Box: half its size along its own Z, and its turn in radians.
		public float halfZ;
		public float yaw;
		/// The layer painted on it, 0 for none.
		public int32 layer;
	}

	public const int MaxShapePoints = 2048;
	/// The most ground a client may ask the server to shape at once, in columns of chunks.
	const int MaxAskedColumns = 1024;

	static bool Valid(GroundShape shape)
	{
		if (shape.points.IsEmpty || shape.points.Count > MaxShapePoints || shape.kind > .RoundTunnel || shape.layer < 0 || shape.layer > GroundTextures.Layers)
			return false;
		if (!(shape.blend >= 0 && shape.blend <= 1000) || !(shape.height >= 0 && shape.height <= 1000) || !(shape.halfZ >= 0 && shape.halfZ <= 10000) || !shape.yaw.IsFinite)
			return false;
		for (let p in shape.points)
		{
			if (!(Math.Abs(p.x) < 1e6f && Math.Abs(p.y) < 1e6f && Math.Abs(p.z) < 1e6f) || !(p.w != 0 && Math.Abs(p.w) <= 10000))
				return false;
		}
		return true;
	}

	/// Whether a shape a client sent is small enough for the server to do.
	public bool Reasonable(GroundShape shape)
	{
		if (!Valid(shape) || shape.blend > 64 || shape.height > 64 || shape.halfZ > 128)
			return false;
		for (let p in shape.points)
			if (Math.Abs(p.w) > 128)
				return false;
		let columns = scope Dictionary<Int3, List<int32>>();
		defer { for (let list in columns.Values) delete list; }
		return ColumnsOf(shape, columns, MaxAskedColumns);
	}

	/// One length of a shape's lines, from point i to the next (or a lone point). False when the line ends there.
	static bool Segment(GroundShape shape, int32 i, out Vector4 a, out Vector4 b)
	{
		b = a = shape.points[i];
		if (i + 1 < shape.points.Count && shape.points[i + 1].w > 0)
			b = shape.points[i + 1];
		else if (i > 0 && a.w > 0)
			return false;
		a.w = Math.Abs(a.w);
		b.w = Math.Abs(b.w);
		return true;
	}

	/// How far a shape reaches sideways from its points.
	static float ReachOf(GroundShape shape, float width) => (shape.kind == .Box ? Math.Sqrt(width * width + shape.halfZ * shape.halfZ) : width) + (shape.kind <= .Box ? shape.blend : 0);

	/// The columns of chunks a shape reaches, each with the segments of the line that do (a lone point is segment 0).
	/// False when there are more than `limit`.
	bool ColumnsOf(GroundShape shape, Dictionary<Int3, List<int32>> columns, int limit)
	{
		let cell = ChunkCells * mVoxelSize;
		for (int32 i < (int32)shape.points.Count)
		{
			if (!Segment(shape, i, let a, let b))
				continue;
			// Two voxels more, so that a chunk that only shares its edge samples with a changed one is there too.
			let reach = ReachOf(shape, Math.Max(a.w, b.w)) + mVoxelSize * 8;
			let near = reach + cell * 0.7072f;
			for (int32 z = (int32)Math.Floor((Math.Min(a.z, b.z) - reach) / cell); z <= (int32)Math.Floor((Math.Max(a.z, b.z) + reach) / cell); z++)
			{
				for (int32 x = (int32)Math.Floor((Math.Min(a.x, b.x) - reach) / cell); x <= (int32)Math.Floor((Math.Max(a.x, b.x) + reach) / cell); x++)
				{
					let away = Along((x + 0.5f) * cell, (z + 0.5f) * cell, a, b, ?);
					if (away > near)
						continue;
					let key = Int3(x, 0, z);
					List<int32> list;
					if (!columns.TryGetValue(key, out list))
					{
						if (columns.Count >= limit)
							return false;
						list = new .();
						columns[key] = list;
					}
					list.Add(i);
				}
			}
		}
		return true;
	}

	/// The distance across the ground from a point to a segment, and how far along it (0 to 1) the nearest place is.
	static float Along(float x, float z, Vector4 a, Vector4 b, out float t)
	{
		let dx = b.x - a.x, dz = b.z - a.z;
		let length = dx * dx + dz * dz;
		t = length > 1e-9f ? Mathf.Clamp01(((x - a.x) * dx + (z - a.z) * dz) / length) : 0;
		let ox = x - (a.x + dx * t), oz = z - (a.z + dz * t);
		return Math.Sqrt(ox * ox + oz * oz);
	}

	/// Changes the ground to a shape. In multiplayer it happens on every machine: called on a client it is sent to the
	/// server first and takes effect a moment later. False when the shape makes no sense (no points, no width).
	public bool Shape(GroundShape shape)
	{
		if (!Valid(shape))
			return false;
		if (NetworkSync.RouteShape(this, shape))
			return true;
		EnsureEditsRead();
		let snap = mSnap;
		let columns = scope Dictionary<Int3, List<int32>>();
		defer { for (let list in columns.Values) delete list; }
		ColumnsOf(shape, columns, int.MaxValue);
		int32 layers = maxChunkY - minChunkY + 1;
		if (layers <= 0)
			return false;

		// Everything is fetched before anything is changed: ground made here takes its edges from its neighbours, and
		// they have to be as they were, or an edge would be shaped twice.
		let coords = scope List<Int3>();
		let chunks = scope List<Chunk>();
		let made = scope List<Chunk>();
		defer { ClearAndDeleteItems!(made); }
		let fresh = scope HashSet<Chunk>();
		for (let column in columns.Keys)
		{
			if (!snap.Locate(column, let tileId, let place))
				continue;
			SettleBefore(column);
			coords.Add(column);
			for (int32 y = minChunkY; y <= maxChunkY; y++)
			{
				let coord = Int3(column.x, y, column.z);
				if (mChunks.TryGetValue(coord, let live) && live.generated && !live.stale)
				{
					chunks.Add(live);
					continue;
				}
				let chunk = new Chunk();
				chunk.coord = coord;
				chunk.tileId = tileId;
				chunk.local = .(place.x, y, place.z);
				chunk.state = .Queued;
				GenerateDensity(chunk, snap);
				CatchUp(chunk);
				chunk.Share();
				made.Add(chunk);
				fresh.Add(chunk);
				chunks.Add(chunk);
			}
		}
		let changed = scope HashSet<Chunk>();
		// Workers copy the samples they mesh under the same lock, so they never see a shape half made.
		using (mMonitor.Enter())
		{
			for (int i < coords.Count)
			{
				let column = Span<Chunk>(chunks.Ptr + i * layers, layers);
				if (shape.kind <= .Box)
					LevelColumn(shape, columns[coords[i]], column, changed);
				else
					TunnelColumn(shape, columns[coords[i]], column, changed);
			}
			for (let chunk in changed)
			{
				chunk.Share();
				chunk.edited = true;
				chunk.shapeChanged = true;
				BaseChanged(chunk.coord);
				if (!fresh.Contains(chunk))
					continue;
				let saved = new SavedChunk(chunk.density, chunk.paint);
				saved.appliedBrushes = chunk.appliedBrushes;
				PutSaved(chunk.tileId, chunk.local, saved);
				// On its way to being loaded: made again from what was just kept.
				if (mChunks.TryGetValue(chunk.coord, let coming))
					coming.stale = true;
			}
		}
		if (changed.Count == 0)
			return true;
		for (let chunk in changed)
		{
			if (!fresh.Contains(chunk))
				QueueEdited(chunk);
		}
		HasUnsavedEdits = true;
		ShapeVersion++;
		RemeshFar();
		var low = Vector3(float.MaxValue), high = Vector3(float.MinValue);
		float reach = 0;
		for (let p in shape.points)
		{
			low = .(Math.Min(low.x, p.x), Math.Min(low.y, p.y), Math.Min(low.z, p.z));
			high = .(Math.Max(high.x, p.x), Math.Max(high.y, p.y), Math.Max(high.z, p.z));
			reach = Math.Max(reach, ReachOf(shape, Math.Abs(p.w)) + shape.height);
		}
		Foliage.GroundChanged(this, Transform.TransformPoint((low + high) * 0.5f), (high - low).Length * 0.5f + reach + (maxChunkY - minChunkY + 1) * ChunkCells * mVoxelSize);
		return true;
	}

	/// Writes a sample, noting the chunk as it was the first time. Call with mMonitor held.
	void Put(Chunk chunk, int index, int16 value, HashSet<Chunk> changed)
	{
		if (chunk.density[index] == value)
			return;
		if (changed.Add(chunk) && !chunk.copied)
			Record(chunk.coord);
		chunk.Own()[index] = value;
	}

	void PutPaint(Chunk chunk, int index, int32 layer, HashSet<Chunk> changed)
	{
		if (chunk.paint != null && chunk.paint[index] == layer)
			return;
		if (changed.Add(chunk) && !chunk.copied)
			Record(chunk.coord);
		if (chunk.paint == null)
			chunk.paint = new uint8[SampleCount];
		chunk.paint[index] = (uint8)layer;
	}

	/// The highest surface in a column of samples (in cells above its lowest sample): 0 when it is all air, the top when
	/// it is ground all the way up.
	static float TopOf(int count, delegate float(int y) at)
	{
		float above = 0;
		for (int y = count - 1; y >= 0; y--)
		{
			let value = at(y);
			if (value > 0)
				return y == count - 1 ? y : y + value / (value - above);
			above = value;
		}
		return 0;
	}

	void LevelColumn(GroundShape shape, List<int32> segments, Span<Chunk> column, HashSet<Chunk> changed)
	{
		let size = mVoxelSize;
		let bottom = minChunkY * ChunkCells;
		let first = column[0].coord;
		let cosine = Math.Cos(shape.yaw), sine = Math.Sin(shape.yaw);
		for (int z < Samples)
		{
			for (int x < Samples)
			{
				// Counted in whole samples, so that the chunks on either side of an edge get the very same place.
				let wx = (first.x * ChunkCells + x) * size, wz = (first.z * ChunkCells + z) * size;
				float edge = float.MaxValue, target = 0, total = 0, sum = 0;
				if (shape.kind == .Box)
				{
					let p = shape.points[0];
					let dx = wx - p.x, dz = wz - p.z;
					let ox = Math.Max(Math.Abs(dx * cosine - dz * sine) - p.w, 0), oz = Math.Max(Math.Abs(dx * sine + dz * cosine) - shape.halfZ, 0);
					edge = Math.Sqrt(ox * ox + oz * oz);
					target = p.y;
				}
				else for (let i in segments)
				{
					Segment(shape, i, let a, let b);
					let away = Along(wx, wz, a, b, let t) - Mathf.Lerp(a.w, b.w, t);
					let level = Mathf.Lerp(a.y, b.y, t);
					// Between two paths the banks run from the one's height to the other's.
					if (away > 0 && away < shape.blend)
					{
						let weight = (shape.blend - away) / away;
						total += weight * weight;
						sum += weight * weight * level;
					}
					if (away >= edge)
						continue;
					edge = away;
					target = level;
				}
				if (edge > 0 && total > 1e-9f)
					target = sum / total;
				float share = 1;
				if (edge > 0)
				{
					if (edge >= shape.blend)
						continue;
					let t = edge / shape.blend;
					share = 1 - t * t * (3 - 2 * t);
				}
				let ground = (bottom + TopOf(column.Length * ChunkCells + 1, scope (y) =>
					{
						let layer = Math.Min(y / ChunkCells, column.Length - 1);
						return column[layer].density[SampleIndex(x, y - layer * ChunkCells, z)];
					})) * size;
				let height = Mathf.Lerp(ground, target, share);
				// Caves further down are left alone, under a floor two cells thick.
				let from = Math.Min(height, ground) - size * 2;
				for (let chunk in column)
				{
					for (int y < Samples)
					{
						let wy = (chunk.coord.y * ChunkCells + y) * size;
						if (wy < from)
							continue;
						let index = SampleIndex(x, y, z);
						Put(chunk, index, Quantize(height - wy, size), changed);
						if (shape.layer != 0 && edge <= 0 && Math.Abs(wy - height) <= size * 3)
							PutPaint(chunk, index, shape.layer, changed);
					}
				}
			}
		}
	}

	void TunnelColumn(GroundShape shape, List<int32> segments, Span<Chunk> column, HashSet<Chunk> changed)
	{
		let size = mVoxelSize;
		// The terrain's underside stays closed.
		let floor = (minChunkY * ChunkCells + 2) * size;
		let first = column[0].coord;
		let margin = size * 6;
		for (int z < Samples)
		{
			for (int x < Samples)
			{
				let wx = (first.x * ChunkCells + x) * size, wz = (first.z * ChunkCells + z) * size;
				for (let chunk in column)
				{
					for (int y < Samples)
					{
						let wy = (chunk.coord.y * ChunkCells + y) * size;
						if (wy < floor)
							continue;
						// Metres outside the tunnel (less than zero inside). The nearest of all its lengths counts, so that
						// one that spirals under itself is right at every level.
						float outside = margin;
						for (let i in segments)
						{
							Segment(shape, i, let a, let b);
							float away;
							if (shape.kind == .RoundTunnel)
							{
								let from = Vector3(a.x, a.y, a.z), way = Vector3(b.x, b.y, b.z) - from, p = Vector3(wx, wy, wz);
								let length = way.LengthSquared;
								let t = length > 1e-9f ? Mathf.Clamp01(Vector3.Dot(p - from, way) / length) : 0;
								away = (p - (from + way * t)).Length - Mathf.Lerp(a.w, b.w, t);
							}
							else
							{
								let across = Along(wx, wz, a, b, let t);
								let radius = Mathf.Lerp(a.w, b.w, t);
								if (across - radius >= outside)
									continue;
								let up = wy - Mathf.Lerp(a.y, b.y, t);
								// Straight walls as far as the height leaves room for, then half a circle.
								let wall = Math.Max(shape.height - radius, 0);
								let roof = up > wall ? (up - wall) * radius / Math.Min(radius, shape.height) : 0;
								away = Math.Max(Math.Sqrt(across * across + roof * roof) - radius, -up);
							}
							outside = Math.Min(outside, away);
						}
						if (outside >= margin)
							continue;
						let index = SampleIndex(x, y, z);
						let value = Quantize(outside, size);
						if (shape.layer != 0 && Math.Abs(outside) <= size * 3 && chunk.density[index] > 0)
							PutPaint(chunk, index, shape.layer, changed);
						if (value < chunk.density[index])
							Put(chunk, index, value, changed);
					}
				}
			}
		}
	}

	/// Levels a path along a line (world points, w half its width), following the points' heights. Where the ground is
	/// more than tunnelDepth above it (0: never), a tunnel is cut instead of taking the whole hill away.
	public bool PathAlong(List<Vector4> world, float blend, int32 layer, float tunnelDepth = 0, float tunnelHeight = 5)
	{
		let lines = scope List<List<Vector4>>();
		lines.Add(world);
		return PathsAlong(lines, blend, layer, tunnelDepth, tunnelHeight);
	}

	/// The same for many lines at once, which is much faster than one by one, and lets the banks of neighbours meet.
	public bool PathsAlong(List<List<Vector4>> lines, float blend, int32 layer, float tunnelDepth = 0, float tunnelHeight = 5)
	{
		let shapes = scope List<GroundShape>();
		defer { ClearAndDeleteItems!(shapes); }
		LineShapes(lines, blend, layer, tunnelDepth, tunnelHeight, null, shapes);
		bool ok = !shapes.IsEmpty;
		for (let shape in shapes)
			ok &= Shape(shape);
		return ok;
	}

	/// The shapes that level paths along lines and dig their tunnels (see PathsAlong, LayPaths).
	void LineShapes(List<List<Vector4>> lines, float blend, int32 layer, float tunnelDepth, float tunnelHeight, delegate bool(Vector4) deep, List<GroundShape> shapes)
	{
		let line = scope List<Vector4>();
		let buried = scope List<bool>();
		// The open lengths first, then the tunnels, each reaching out of the hill at both ends.
		for (int pass < 2)
		{
			GroundShape shape = null;
			for (let world in lines)
			{
				line.Clear();
				LocalLine(world, line);
				buried.Clear();
				for (let p in line)
					buried.Add(tunnelDepth > 0 && (deep != null ? deep(p) : LocalHeight(p.x, p.z, true) - p.y > tunnelDepth));
				for (int start = 0; start < line.Count;)
				{
					int end = start;
					while (end + 1 < line.Count && buried[end + 1] == buried[start])
						end++;
					if (buried[start] == (pass == 1))
					{
						var from = start, to = end;
						if (pass == 1)
						{
							for (float gone = 0; from > 0 && gone < line[start].w * 2 + blend; from--)
								gone += Across(line[from], line[from - 1]);
							for (float gone = 0; to < line.Count - 1 && gone < line[end].w * 2 + blend; to++)
								gone += Across(line[to], line[to + 1]);
						}
						else
						{
							// Short of a tunnel's mouth, or levelling the path would take away the hill over it.
							for (float gone = 0; start > 0 && from < to && gone < line[start].w + blend * 0.5f; from++)
								gone += Across(line[from], line[from + 1]);
							for (float gone = 0; end < line.Count - 1 && to > from && gone < line[end].w + blend * 0.5f; to--)
								gone += Across(line[to], line[to - 1]);
						}
						let piece = scope List<Vector4>();
						Straightened(line, from, to, piece);
						if (shape == null || shape.points.Count + piece.Count > MaxShapePoints)
						{
							shape = new GroundShape();
							shape.kind = pass == 1 ? .Tunnel : .Path;
							shape.blend = blend;
							shape.height = tunnelHeight;
							shape.layer = layer;
							shapes.Add(shape);
						}
						if (!shape.points.IsEmpty)
							piece[0].w = -piece[0].w;
						shape.points.AddRange(piece);
					}
					start = end + 1;
				}
			}
		}
	}

	/// Leaves out the points of a line that are on the way from one kept point to the next anyway (within 3 cm).
	static void Straightened(List<Vector4> line, int from, int to, List<Vector4> output)
	{
		int kept = from;
		output.Add(line[from]);
		for (int i = from + 1; i <= to; i++)
		{
			bool straight = i < to && i - kept < 64;
			if (straight)
			{
				let a = line[kept], b = line[i + 1];
				for (int n = kept + 1; n <= i && straight; n++)
				{
					let p = line[n];
					let away = Along(p.x, p.z, a, b, let t);
					straight = away < 0.03f && Math.Abs(Mathf.Lerp(a.y, b.y, t) - p.y) < 0.03f && Math.Abs(Mathf.Lerp(a.w, b.w, t) - p.w) < 0.03f;
				}
			}
			if (straight)
				continue;
			output.Add(line[i]);
			kept = i;
		}
	}

	static float Across(Vector4 a, Vector4 b) => Math.Sqrt((a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z));

	/// Digs a tunnel along a line (world points, w half its width): with a flat floor at the points and `height` from floor
	/// to roof, or round with the points down its middle.
	public bool TunnelAlong(List<Vector4> world, float height, bool round, int32 layer)
	{
		let shape = scope GroundShape();
		shape.kind = round ? .RoundTunnel : .Tunnel;
		shape.height = height;
		shape.layer = layer;
		LocalLine(world, shape.points);
		return (round || height > 0) && Shape(shape);
	}

	/// World points in the terrain's own space, no more than one shape may have.
	void LocalLine(List<Vector4> world, List<Vector4> line)
	{
		// shortcut: a line of more points is thinned evenly, send it in overlapping parts if kilometres of tight bends lose their shape
		let step = Math.Max((world.Count + MaxShapePoints - 2) / (MaxShapePoints - 1), 1);
		for (int i = 0; i < world.Count; i += step)
		{
			// The end is always there.
			let p = (i + step >= world.Count) ? world.Back : world[i];
			let local = Transform.InverseTransformPoint(.(p.x, p.y, p.z));
			line.Add(.(local, p.w));
		}
	}

	/// Levels a circle, or with halfZ above zero a rectangle turned by yaw degrees, at a world height.
	public bool Flatten(Vector3 center, float halfWidth, float halfZ, float yaw, float blend, float height, int32 layer)
	{
		let shape = scope GroundShape();
		shape.kind = halfZ > 0 ? .Box : .Path;
		shape.points.Add(.(Transform.InverseTransformPoint(.(center.x, height, center.z)), halfWidth));
		shape.halfZ = halfZ;
		shape.yaw = yaw * Mathf.PI / 180;
		shape.blend = blend;
		shape.layer = layer;
		return Shape(shape);
	}

	/// The height of the ground in the world, straight below (or above) a point: the highest surface there, sculpting and
	/// all. It needs no colliders, and works where the ground is not loaded. False where there is none. `bare`: without
	/// what roads and curves lay over it.
	public bool HeightAt(Vector3 world, out float height, bool bare = false)
	{
		let local = Transform.InverseTransformPoint(world);
		let found = LocalHeight(local.x, local.z, bare);
		height = found.IsNaN ? 0 : Transform.TransformPoint(.(local.x, found, local.z)).y;
		return !found.IsNaN;
	}

	/// Which way the ground faces at a point (straight up on level ground). False where there is none.
	public bool NormalAt(Vector3 world, out Vector3 normal)
	{
		normal = .Up;
		let local = Transform.InverseTransformPoint(world);
		let step = Math.Max(voxelSize, 0.05f);
		let middle = LocalHeight(local.x, local.z);
		if (middle.IsNaN)
			return false;
		float Side(float x, float z)
		{
			let found = LocalHeight(x, z);
			return found.IsNaN ? middle : found;
		}
		let up = Vector3(Side(local.x - step, local.z) - Side(local.x + step, local.z), step * 2, Side(local.x, local.z - step) - Side(local.x, local.z + step));
		normal = Transform.LocalToWorld.TransformDirection(up).Normalized;
		return true;
	}

	/// The highest surface over a place in the terrain's own space, NaN where there is no ground.
	float LocalHeight(float x, float z, bool bare = false)
	{
		EnsureEditsRead();
		if (!bare)
			PrepareLaid();
		let snap = mSnap;
		let count = (maxChunkY - minChunkY + 1) * ChunkCells + 1;
		if (count <= 1 || !x.IsFinite || !z.IsFinite || Math.Abs(x) > 1e6f || Math.Abs(z) > 1e6f || !snap.Inside(x, z))
			return float.NaN;
		let size = snap.voxelSize;
		let gx = (int32)Math.Floor(x / size), gz = (int32)Math.Floor(z / size);
		let tx = x / size - gx, tz = z / size - gz;
		let values = scope List<float>();
		for (int i < count)
			values.Add(0);
		for (int32 j < 2)
		{
			for (int32 i < 2)
			{
				let weight = (i == 0 ? 1 - tx : tx) * (j == 0 ? 1 - tz : tz);
				if (weight > 0)
					AddColumn(snap, gx + i, gz + j, weight, values, bare);
			}
		}
		let top = TopOf(count, scope (y) => values[y]);
		return top <= 0 ? float.NaN : (minChunkY * ChunkCells + top) * size;
	}

	/// Adds a column of samples as the ground is now, loaded or not, times a weight.
	void AddColumn(Snapshot snap, int32 gx, int32 gz, float weight, List<float> values, bool bare)
	{
		var cx = gx >> 5, cz = gz >> 5;
		var x = gx & 31, z = gz & 31;
		// The last samples of a tile belong to it, not to the place beyond it where there may be no tile.
		if (x == 0 && !snap.Locate(.(cx, 0, cz), ?, ?))
		{
			cx--;
			x = ChunkCells;
		}
		if (z == 0 && !snap.Locate(.(cx, 0, cz), ?, ?))
		{
			cz--;
			z = ChunkCells;
		}
		if (!bare)
			LayNow(cx, cz);
		let points = scope Vector3[Samples];
		let made = scope float[Samples];
		for (int32 cy = minChunkY; cy <= maxChunkY; cy++)
		{
			let coord = Int3(cx, cy, cz);
			let start = (cy - minChunkY) * ChunkCells;
			// The sample two chunks share is taken from the lower one.
			let from = start == 0 ? 0 : 1;
			if (!bare && mLaid.TryGetValue(coord, let laid))
			{
				for (int y = from; y < Samples; y++)
					values[start + y] += laid.density[x, y, z] * weight;
				continue;
			}
			if (mChunks.TryGetValue(coord, let live) && live.generated && !live.stale)
			{
				for (int y = from; y < Samples; y++)
					values[start + y] += live.density[SampleIndex(x, y, z)] * weight;
				continue;
			}
			using (mMonitor.Enter())
			{
				let saved = snap.Locate(coord, let tileId, let local) ? FindSaved(tileId, local) : null;
				if (saved != null)
				{
					for (int y = from; y < Samples; y++)
						values[start + y] += saved.density[x, y, z] * weight;
					continue;
				}
			}
			// shortcut: a session's brush strokes on ground not loaded here are not in it until it loads, apply them if a game reads heights far from its players
			for (int y < Samples)
				points[y] = .(gx * snap.voxelSize, (cy * ChunkCells + y) * snap.voxelSize, gz * snap.voxelSize);
			let batch = snap.generator != null && snap.generator.FillsChunks && snap.generator.FillPoints(points.Ptr, Samples, made.Ptr);
			for (int y = from; y < Samples; y++)
				values[start + y] += Quantize(batch ? made[y] : snap.Density(points[y].x, points[y].y, points[y].z), snap.voxelSize) * weight;
		}
	}
}
