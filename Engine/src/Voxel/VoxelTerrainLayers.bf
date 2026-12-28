using System;
using System.Collections;
using System.Diagnostics;
using System.Threading;

namespace Tallow;

/// Shapes laid over the ground by something else in the scene (Road Network, Curve Path) for as long as it is there. The
/// ground itself, which is what is sculpted, saved and undone, stays as it was underneath: the chunks a shape changes are
/// worked out from it and kept beside it, and everything that draws or measures the ground looks there first. Taking a
/// shape away or moving it brings the ground back exactly.
///
/// In a running game the shapes become the ground (SettleColumn) where a road or curve is destroyed, so that nothing jumps
/// back, and where someone digs, so that a hole in a road stays a hole. What has settled is not laid again.
extension VoxelTerrain
{
	class GroundLayer
	{
		public Component owner;
		public List<GroundShape> shapes ~ DeleteContainerAndItems!(_);
	}

	struct LaidPart
	{
		public GroundShape shape;
		public List<int32> segments;
	}

	/// What is laid on one column of chunks.
	class LaidColumn
	{
		/// Everything on it is part of the ground now.
		public bool settled;
		/// Another number when anything laid on it is different.
		public int64 key = 17;
		public List<LaidPart> parts = new .() ~ { for (let part in _) delete part.segments; delete _; };
		/// For each place across it: the top of the ground without the shapes, and how far they raise it.
		public float[] top ~ delete _;
		public float[] lift ~ delete _;

		public void Mix(int64 value) { key = (key ^ value) &* 0x100000001B3; }
		public void Mix(float value) { var bits = value; Mix((int64)*(int32*)&bits); }
	}

	/// Milliseconds a frame for laying shapes.
	const int LayBudget = 8;

	List<GroundLayer> mLayers = new .() ~ DeleteContainerAndItems!(_);
	Dictionary<Int3, LaidColumn> mLaidColumns = new .() ~ DeleteDictionaryAndValues!(_);
	/// The chunks that look different with the shapes on them, loaded or not. Workers read it with mMonitor held.
	Dictionary<Int3, SavedChunk> mLaid = new .() ~ DeleteDictionaryAndValues!(_);
	/// The lengths of road that have become ground, by column.
	Dictionary<Int3, HashSet<int64>> mSettled = new .() ~ DeleteDictionaryAndValues!(_);
	/// Columns to work out again.
	HashSet<Int3> mLayDirty = new .() ~ delete _;
	bool mLayAll;
	bool mLayAsked;
	int32 mLaidLow, mLaidHigh;
	int64 mLaidSettings;

	/// Lays shapes on the ground (taking them over), in place of what the owner laid before. `keep`: where that has changed,
	/// what was there stays, as the ground.
	void SetLayer(Component owner, List<GroundShape> shapes, bool keep)
	{
		GroundLayer layer = null;
		for (let each in mLayers)
			if (each.owner == owner)
				layer = each;
		if (layer == null)
		{
			mLayers.Add(layer = new .());
			layer.owner = owner;
		}
		let old = layer.shapes;
		layer.shapes = shapes;
		FindLaidColumns(keep);
		if (old != null)
			DeleteContainerAndItems!(old);
	}

	/// Whether a component has shapes on this ground.
	public bool HasLayer(Component owner)
	{
		for (let layer in mLayers)
			if (layer.owner == owner)
				return true;
		return false;
	}

	/// Takes away what a component laid, or leaves it as the ground.
	public void RemoveLayer(Component owner, bool keep = false)
	{
		for (let layer in mLayers)
		{
			if (layer.owner != owner)
				continue;
			@layer.Remove();
			// Before its shapes go, which the columns point at.
			FindLaidColumns(keep);
			delete layer;
			return;
		}
	}

	/// The same as PathsAlong, laid over the ground instead of sculpted into it. `deep` says whether a point (in the
	/// terrain's own space) is so far under the ground that a tunnel goes there; null: looked up.
	public void LayPaths(Component owner, List<List<Vector4>> lines, float blend, int32 layer, float tunnelDepth, float tunnelHeight, delegate bool(Vector4) deep = null, bool keep = false)
	{
		let shapes = new List<GroundShape>();
		LineShapes(lines, blend, layer, tunnelDepth, tunnelHeight, deep, shapes);
		LayValid(owner, shapes, keep);
	}

	/// The same as TunnelAlong, laid over the ground.
	public void LayTunnel(Component owner, List<Vector4> world, float height, int32 layer)
	{
		let shape = new GroundShape();
		shape.kind = .Tunnel;
		shape.height = height;
		shape.layer = layer;
		LocalLine(world, shape.points);
		let shapes = new List<GroundShape>();
		shapes.Add(shape);
		LayValid(owner, shapes);
	}

	void LayValid(Component owner, List<GroundShape> shapes, bool keep = false)
	{
		for (let shape in shapes)
		{
			if (Valid(shape))
				continue;
			@shape.Remove();
			delete shape;
		}
		SetLayer(owner, shapes, keep);
	}

	/// One length of a shape, as a number.
	static int64 KeyOf(GroundShape shape, int32 i)
	{
		let key = scope LaidColumn();
		key.Mix((int64)shape.kind.Underlying * 64 + shape.layer);
		Segment(shape, i, let a, let b);
		for (let value in float[12](shape.blend, shape.height, shape.halfZ, shape.yaw, a.x, a.y, a.z, a.w, b.x, b.y, b.z, b.w))
			key.Mix(value);
		return key.key;
	}

	/// Works out which columns the shapes reach, and which of those have changed. `keep`: see SetLayer.
	void FindLaidColumns(bool keep = false)
	{
		let old = mLaidColumns;
		mLaidColumns = new .();
		for (let layer in mLayers)
		{
			for (let shape in layer.shapes)
			{
				let found = scope Dictionary<Int3, List<int32>>();
				ColumnsOf(shape, found, int.MaxValue);
				for (let entry in found)
				{
					LaidColumn column;
					if (!mLaidColumns.TryGetValue(entry.key, out column))
						mLaidColumns[entry.key] = column = new .();
					column.parts.Add(.() { shape = shape, segments = entry.value });
					for (let i in entry.value)
						column.Mix(KeyOf(shape, i));
				}
			}
		}
		if (keep)
		{
			// With the old ones in place, which plants are looked up in.
			let now = mLaidColumns;
			mLaidColumns = old;
			for (let entry in old)
				if (!now.TryGetValue(entry.key, let other) || other.key != entry.value.key)
					SettleColumn(entry.key, entry.value);
			mLaidColumns = now;
		}
		for (let entry in mLaidColumns)
		{
			if (old.TryGetValue(entry.key, let was))
			{
				Swap!(was.top, entry.value.top);
				Swap!(was.lift, entry.value.lift);
				entry.value.settled = was.settled && was.key == entry.value.key;
				if (was.key == entry.value.key)
					continue;
			}
			mLayDirty.Add(entry.key);
		}
		for (let key in old.Keys)
			if (!mLaidColumns.ContainsKey(key))
				mLayDirty.Add(key);
		DeleteDictionaryAndValues!(old);
	}

	/// The ground itself changed in a chunk: what lies on it is worked out again.
	void BaseChanged(Int3 coord)
	{
		let column = Int3(coord.x, 0, coord.z);
		if (mLaidColumns.ContainsKey(column))
			mLayDirty.Add(column);
	}

	/// Notices changed settings: every column is worked out again after them.
	void CheckLaidSettings()
	{
		int64 key = mSettingsHash;
		for (let tile in mTiles)
			key = (key ^ TileKey(tile.x, tile.z)) &* 0x100000001B3 + tile.id;
		mLayAll |= key != mLaidSettings;
		mLaidSettings = key;
	}

	/// Brings the list of columns to work out up to date, before anything asks about the ground with its shapes on.
	void PrepareLaid()
	{
		// Roads that are in the scene but have not had their first frame yet.
		if (!mLayAsked && Scene != null)
		{
			mLayAsked = true;
			for (let component in Scene.ComponentsOfType(typeof(RoadNetwork)))
				if (component.Enabled && component.GameObject.ActiveInHierarchy)
					((RoadNetwork)component).LayGround();
			for (let component in Scene.ComponentsOfType(typeof(CurvePath)))
				if (component.Enabled && component.GameObject.ActiveInHierarchy)
					((CurvePath)component).LayGround();
		}
		if (mLayers.IsEmpty && mLaid.Count == 0)
			return;
		if (!mLayAll && mLaidLow == minChunkY && mLaidHigh == maxChunkY)
			return;
		mLayAll = false;
		mLaidLow = minChunkY;
		mLaidHigh = maxChunkY;
		FindLaidColumns();
		for (let key in mLaidColumns.Keys)
			mLayDirty.Add(key);
		for (let coord in mLaid.Keys)
			mLayDirty.Add(.(coord.x, 0, coord.z));
	}

	/// Works out a column now if it is waiting for it.
	void LayNow(int32 x, int32 z)
	{
		if (mLayDirty.Count > 0 && mLayDirty.Contains(.(x, 0, z)))
			LayColumn(.(x, 0, z));
	}

	/// Works out everything that is waiting, without a budget.
	public void FinishLaying()
	{
		PrepareLaid();
		while (mLayDirty.Count > 0)
		{
			Int3 next = default;
			for (let column in mLayDirty)
			{
				next = column;
				break;
			}
			LayColumn(next);
		}
	}

	/// Each frame: drops the shapes of whatever was switched off and works out what has changed, the nearest first.
	void LayFrame(List<Vector2> viewers)
	{
		for (int i = mLayers.Count - 1; i >= 0; i--)
		{
			let owner = mLayers[i].owner;
			if (!owner.Enabled || !owner.GameObject.ActiveInHierarchy)
				RemoveLayer(owner);
		}
		PrepareLaid();
		if (mLayDirty.Count == 0)
			return;
		EnsureEditsRead();
		let watch = scope Stopwatch(true);
		let batch = scope List<LayJob>();
		while (mLayDirty.Count > 0 && watch.ElapsedMilliseconds < LayBudget)
		{
			// One for each worker and this thread.
			while (batch.Count <= mThreads.Count && mLayDirty.Count > 0)
			{
				Int3 next = default;
				float near = float.MaxValue;
				for (let column in mLayDirty)
				{
					let away = NearestViewer(viewers, column);
					if (away >= near)
						continue;
					near = away;
					next = column;
				}
				if (near == float.MaxValue)
					break;
				mLayDirty.Remove(next);
				batch.Add(new LayJob(next, LaidOn(next)));
			}
			if (batch.IsEmpty)
				break;
			using (mMonitor.Enter())
			{
				mLayJobs.AddRange(batch);
				mLayLeft = (int32)batch.Count;
			}
			mWake.Set(false);
			while (RunLayJob()) {}
			while (true)
			{
				using (mMonitor.Enter())
				{
					if (mLayLeft == 0)
						break;
				}
				mLayDone.WaitFor(1);
			}
			for (let job in batch)
				FinishColumn(job);
			ClearAndDeleteItems!(batch);
		}
	}

	/// One column being worked out: copies of its chunks with the shapes on, and which of them the shapes changed.
	class LayJob
	{
		public Int3 at;
		public LaidColumn laid;
		public List<Chunk> chunks = new .() ~ DeleteContainerAndItems!(_);
		public HashSet<Chunk> changed = new .() ~ delete _;
		public this(Int3 at, LaidColumn laid)
		{
			this.at = at;
			this.laid = laid;
		}
	}
	List<LayJob> mLayJobs = new .() ~ delete _;
	int32 mLayLeft;
	WaitEvent mLayDone = new .() ~ delete _;

	/// Works out one of the columns the main thread is waiting for. False when there is none.
	bool RunLayJob()
	{
		LayJob job;
		using (mMonitor.Enter())
		{
			if (mLayJobs.IsEmpty)
				return false;
			job = mLayJobs.PopBack();
			if (!mLayJobs.IsEmpty)
				mWake.Set(false);
		}
		WorkOutColumn(job);
		using (mMonitor.Enter())
		{
			if (--mLayLeft == 0)
				mLayDone.Set(false);
		}
		return true;
	}

	/// The top of the ground at every place across a column, in the terrain's own metres.
	void Tops(Span<Chunk> column, float[] tops)
	{
		for (int z < Samples)
			for (int x < Samples)
				tops[x + z * Samples] = (minChunkY * ChunkCells + TopOf(column.Length * ChunkCells + 1, scope (y) =>
					{
						let layer = Math.Min(y / ChunkCells, column.Length - 1);
						return column[layer].density[SampleIndex(x, y - layer * ChunkCells, z)];
					})) * mVoxelSize;
	}

	LaidColumn LaidOn(Int3 at) => mLaidColumns.TryGetValue(at, let laid) ? laid : null;

	void LayColumn(Int3 at) => LayColumn(at, LaidOn(at));

	void LayColumn(Int3 at, LaidColumn laid)
	{
		mLayDirty.Remove(at);
		EnsureEditsRead();
		let job = scope LayJob(at, laid);
		WorkOutColumn(job);
		FinishColumn(job);
	}

	/// Lays the shapes on copies of a column's chunks. On any thread, while the main thread waits.
	void WorkOutColumn(LayJob job)
	{
		let at = job.at;
		let snap = mSnap;
		let chunks = job.chunks;
		let changed = job.changed;
		let laid = job.laid;
		if (laid != null && maxChunkY >= minChunkY && snap.Locate(at, let tileId, let place))
		{
			for (int32 y = minChunkY; y <= maxChunkY; y++)
			{
				// A copy of the ground, never the ground.
				let chunk = new Chunk();
				chunk.coord = .(at.x, y, at.z);
				chunk.tileId = tileId;
				chunk.local = .(place.x, y, place.z);
				chunk.state = .Queued;
				chunk.copied = true;
				chunks.Add(chunk);
				if (mChunks.TryGetValue(chunk.coord, let live) && live.generated && !live.stale)
				{
					chunk.density = Shared(live.density) ? live.density : Copy(live.density);
					if (live.paint != null)
						chunk.paint = Copy(live.paint);
					chunk.appliedBrushes = live.appliedBrushes;
					continue;
				}
				GenerateDensity(chunk, snap);
			}
			if (laid.top == null)
			{
				laid.top = new float[FaceCount];
				laid.lift = new float[FaceCount];
			}
			Tops(chunks, laid.top);
			mSettled.TryGetValue(at, let settled);
			for (let part in laid.parts)
			{
				var segments = part.segments;
				if (settled != null)
				{
					segments = scope:: .();
					for (let i in part.segments)
						if (!settled.Contains(KeyOf(part.shape, i)))
							segments.Add(i);
				}
				if (segments.IsEmpty)
					continue;
				if (part.shape.kind <= .Box)
					LevelColumn(part.shape, segments, chunks, changed);
				else
					TunnelColumn(part.shape, segments, chunks, changed);
			}
			// The session's strokes were made on the ground with the shapes on it, on every machine.
			for (let chunk in chunks)
				CatchUp(chunk);
			Tops(chunks, laid.lift);
			for (int i < FaceCount)
				laid.lift[i] -= laid.top[i];
		}
	}

	/// Puts what WorkOutColumn made in place, and has whatever shows it made again.
	void FinishColumn(LayJob job)
	{
		let at = job.at;
		let chunks = job.chunks;
		let changed = job.changed;
		// Chunks above and below the terrain's range now are taken away too.
		let coords = scope List<Int3>();
		for (int32 y = minChunkY; y <= maxChunkY; y++)
			coords.Add(.(at.x, y, at.z));
		if (mLaidRangeLow < minChunkY || mLaidRangeHigh > maxChunkY)
		{
			for (int32 y = mLaidRangeLow; y <= mLaidRangeHigh; y++)
				if (y < minChunkY || y > maxChunkY)
					coords.Add(.(at.x, y, at.z));
		}
		mLaidRangeLow = Math.Min(mLaidRangeLow, minChunkY);
		mLaidRangeHigh = Math.Max(mLaidRangeHigh, maxChunkY);
		let touched = scope List<Int3>();
		for (int i < coords.Count)
		{
			SavedChunk now = null;
			if (i < chunks.Count && changed.Contains(chunks[i]))
			{
				now = new SavedChunk(chunks[i].density, chunks[i].paint);
				now.appliedBrushes = chunks[i].appliedBrushes;
			}
			mLaid.TryGetValue(coords[i], let was);
			if (now == null && was == null)
				continue;
			if (now != null && was != null && now.Same(was))
			{
				was.appliedBrushes = now.appliedBrushes;
				delete now;
				continue;
			}
			// Workers read them under the same lock.
			using (mMonitor.Enter())
			{
				if (now != null)
					mLaid[coords[i]] = now;
				else
					mLaid.Remove(coords[i]);
			}
			delete was;
			touched.Add(coords[i]);
		}
		if (touched.IsEmpty)
			return;
		// The chunks around take samples and slopes from it, loaded itself or not.
		for (let coord in touched)
		{
			for (int32 i < 27)
			{
				if (!mChunks.TryGetValue(.(coord.x + i % 3 - 1, coord.y + i / 3 % 3 - 1, coord.z + i / 9 - 1), let near))
					continue;
				near.shapeChanged = true;
				QueueRemesh(near);
			}
		}
		for (let piece in mFar.Values)
		{
			let edge = piece.span / 16 + 1;
			if (at.x >= piece.coord.x * piece.span - edge && at.x < (piece.coord.x + 1) * piece.span + edge
				&& at.z >= piece.coord.z * piece.span - edge && at.z < (piece.coord.z + 1) * piece.span + edge)
				QueueRemesh(piece);
		}
		let cell = ChunkCells * mVoxelSize;
		Foliage.GroundLaid(this, .(.(at.x * cell, 0, at.z * cell), .((at.x + 1) * cell, 0, (at.z + 1) * cell)));
	}
	int32 mLaidRangeLow, mLaidRangeHigh;

	/// In a running game: whatever is laid where the ground is about to be changed becomes the ground first.
	void SettleBefore(Int3 coord)
	{
		if (Scene == null || !Scene.IsPlaying)
			return;
		PrepareLaid();
		let at = Int3(coord.x, 0, coord.z);
		if (mLaidColumns.TryGetValue(at, let laid) && !laid.settled)
			SettleColumn(at, laid);
	}

	/// Makes the shapes on a column part of the ground, as sculpting. It looks the same before and after.
	void SettleColumn(Int3 at, LaidColumn laid)
	{
		// Never while a scene is only being edited.
		if (laid.settled || !Scene.IsPlaying)
			return;
		if (mLayDirty.Contains(at) || laid.lift == null)
			LayColumn(at, laid);
		laid.settled = true;
		HashSet<int64> settled;
		if (!mSettled.TryGetValue(at, out settled))
			mSettled[at] = settled = new .();
		for (let part in laid.parts)
			for (let i in part.segments)
				settled.Add(KeyOf(part.shape, i));
		using (mMonitor.Enter())
		{
			for (int32 y = minChunkY; y <= maxChunkY; y++)
			{
				let coord = Int3(at.x, y, at.z);
				if (!(mLaid.GetAndRemove(coord) case .Ok(let entry)))
					continue;
				let now = entry.value;
				if (!mSnap.Locate(coord, let tileId, let local))
				{
					delete now;
					continue;
				}
				HasUnsavedEdits = true;
				if (mChunks.TryGetValue(coord, let live) && live.generated && !live.stale)
				{
					now.density.Unpack(live.Own());
					if (now.paint == null)
						DeleteAndNullify!(live.paint);
					else
					{
						if (live.paint == null)
							live.paint = new uint8[SampleCount];
						now.paint.Unpack(live.paint);
					}
					live.appliedBrushes = now.appliedBrushes;
					live.edited = true;
					live.Share();
					delete now;
					continue;
				}
				PutSaved(tileId, local, now);
				if (live != null)
					live.stale = true;
			}
		}
		if (laid.lift == null)
			return;
		let cell = ChunkCells * mVoxelSize;
		Foliage.GroundLaid(this, .(.(at.x * cell, 0, at.z * cell), .((at.x + 1) * cell, 0, (at.z + 1) * cell)), at);
		for (int i < FaceCount)
		{
			laid.top[i] += laid.lift[i];
			laid.lift[i] = 0;
		}
	}

	/// The column of chunks a point in the world is in.
	public Int3 ColumnAt(Vector3 world)
	{
		let p = Transform.InverseTransformPoint(world) * (1 / (ChunkCells * mVoxelSize));
		return .((int32)Math.Floor(p.x), 0, (int32)Math.Floor(p.z));
	}

	/// How far the shapes raise something that stands on the ground at a point in the world: 0 where they leave the ground
	/// alone (or it stands in a cave under it), NaN on the bed of a path, where nothing should grow. `laid`: the point is
	/// on the ground with the shapes on, not on the ground itself.
	public float LiftAt(Vector3 world, bool laid = false)
	{
		if (mLaidColumns.Count == 0)
			return 0;
		let p = Transform.InverseTransformPoint(world);
		let size = mVoxelSize;
		let gx = p.x / size, gz = p.z / size;
		if (!(Math.Abs(gx) < 1e8f && Math.Abs(gz) < 1e8f))
			return 0;
		let at = Int3((int32)Math.Floor(gx) >> 5, 0, (int32)Math.Floor(gz) >> 5);
		if (!mLaidColumns.TryGetValue(at, let column) || column.lift == null)
			return 0;
		let fx = gx - at.x * ChunkCells, fz = gz - at.z * ChunkCells;
		let x = Math.Clamp((int)fx, 0, ChunkCells - 1), z = Math.Clamp((int)fz, 0, ChunkCells - 1);
		float Read(float[] from) => Mathf.Lerp(Mathf.Lerp(from[x + z * Samples], from[x + 1 + z * Samples], fx - x),
			Mathf.Lerp(from[x + (z + 1) * Samples], from[x + 1 + (z + 1) * Samples], fx - x), fz - z);
		let lift = Read(column.lift), top = Read(column.top);
		if (Math.Abs(p.y - top - (laid ? lift : 0)) > size * 2)
			return 0;
		for (let part in column.parts)
		{
			if (part.shape.kind != .Path)
				continue;
			for (let i in part.segments)
			{
				Segment(part.shape, i, let a, let b);
				if (Along(p.x, p.z, a, b, let t) < Mathf.Lerp(a.w, b.w, t))
					return float.NaN;
			}
		}
		return lift;
	}
}
