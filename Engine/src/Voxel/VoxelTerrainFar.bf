using System;
using System.Collections;

namespace Tallow;

/// Ground beyond View Distance, out to Far Distance: drawn only, in pieces that double in size (and halve in detail) the
/// further off they are, so kilometres of it cost about as much as the ground near the camera.
extension VoxelTerrain
{
	/// The largest piece is 2 to this many chunks across.
	const int32 MaxFarLevel = 8;

	/// The pieces, by FarKey.
	Dictionary<Int3, Chunk> mFar = new .() ~ delete _;
	/// The settings and tiles the pieces were last made with.
	Snapshot mFarSnap;
	/// Pieces, or chunks near by, are only waiting for what replaces them.
	bool mFarLeaving;
	/// For tests, which have no graphics card: distant ground is otherwise not made where nothing is drawn.
	public static bool FarWithoutGraphics;

	bool FarOn => farDistance > 0 && mStyle != .Blocky && (mode == .Endless || streamTiles) && (Gfx.Initialized || FarWithoutGraphics);

	/// How many pieces of distant ground there are.
	public int32 FarCount => (int32)mFar.Count;

	static Int3 FarKey(int32 span, Int3 coord) => .(coord.x, coord.y * 512 + span, coord.z);

	/// How far, in chunks, a point is from a square of chunks.
	static float SquareDistance(Vector2 p, int32 x, int32 z, int32 span)
	{
		let dx = Math.Max(Math.Max(x * span - p.x, p.x - (x + 1) * span), 0);
		let dz = Math.Max(Math.Max(z * span - p.y, p.y - (z + 1) * span), 0);
		return Math.Sqrt(dx * dx + dz * dz);
	}

	/// Works out which pieces are wanted round the camera: those that fill in around the chunks near by without
	/// covering them, each as large as its distance allows.
	void UpdateFar(List<Vector2> viewers, Snapshot snap)
	{
		for (let piece in mFar.Values)
			piece.wanted = false;
		if (FarOn && viewers.Count > 0)
		{
			let eye = viewers[0];
			let reach = farDistance / (ChunkCells * mVoxelSize);
			// Every square, at each size, that has a near chunk in it.
			let near = scope HashSet<Int3>();
			for (let chunk in mChunks.Values)
			{
				if (!NearViewer(viewers, chunk.coord, viewDistance + 2))
					continue;
				for (int32 level = 0; level <= MaxFarLevel; level++)
				{
					if (!near.Add(.(chunk.coord.x >> level, level, chunk.coord.z >> level)))
						break;
				}
			}
			int32 top = 0;
			while (top < MaxFarLevel && (1 << top) < reach)
				top++;
			void Visit(int32 level, int32 x, int32 z)
			{
				let span = (int32)1 << level;
				let distance = SquareDistance(eye, x, z, span);
				if (distance > reach || !AnyTile(snap, x * span, z * span, span))
					return;
				let hasNear = near.Contains(.(x, level, z));
				if (level == 0 && hasNear)
					return;
				let low = FloorDiv(minChunkY, span), high = FloorDiv(maxChunkY, span);
				// A piece already there is kept until the camera is a little closer, so that none flickers.
				let give = mFar.ContainsKey(FarKey(span, .(x, low, z))) ? 1 : 0;
				if (level > 0 && (hasNear || distance < span * 2 - give))
				{
					for (int32 child < 4)
						Visit(level - 1, x * 2 + (child & 1), z * 2 + (child >> 1));
					return;
				}
				for (int32 y = low; y <= high; y++)
				{
					let coord = Int3(x, y, z);
					let key = FarKey(span, coord);
					if (!mFar.TryGetValue(key, var piece))
					{
						piece = new Chunk();
						piece.coord = coord;
						piece.span = span;
						piece.state = .Queued;
						mFar[key] = piece;
						// Jobs are taken from the back: distant ground waits for the ground near by.
						using (mMonitor.Enter())
							mJobs.Insert(0, piece);
						mWake.Set(false);
					}
					piece.wanted = true;
				}
			}
			let topSpan = (float)(1 << top);
			for (int32 z = (int32)Math.Floor((eye.y - reach) / topSpan); z <= (int32)Math.Floor((eye.y + reach) / topSpan); z++)
			{
				for (int32 x = (int32)Math.Floor((eye.x - reach) / topSpan); x <= (int32)Math.Floor((eye.x + reach) / topSpan); x++)
					Visit(top, x, z);
			}
		}
		if (mFarSnap != snap)
		{
			mFarSnap = snap;
			RemeshFar();
		}
		mFarLeaving = true;
	}

	/// True when a square of chunks has any of the terrain's tiles in it.
	static bool AnyTile(Snapshot snap, int32 x, int32 z, int32 span)
	{
		if (snap.mode == .Endless)
			return true;
		for (int32 tz = FloorDiv(z, snap.tileSize); tz <= FloorDiv(z + span - 1, snap.tileSize); tz++)
		{
			for (int32 tx = FloorDiv(x, snap.tileSize); tx <= FloorDiv(x + span - 1, snap.tileSize); tx++)
			{
				if (snap.TileAt(tx, tz) != 0)
					return true;
			}
		}
		return false;
	}

	/// Makes every piece of distant ground again (it changed somewhere no chunk is loaded).
	void RemeshFar()
	{
		for (let piece in mFar.Values)
			QueueRemesh(piece);
	}

	/// Whether two squares of chunks overlap.
	static bool Overlap(Chunk a, Chunk b)
	{
		let sa = Math.Max(a.span, 1), sb = Math.Max(b.span, 1);
		return a.coord.x * sa < (b.coord.x + 1) * sb && b.coord.x * sb < (a.coord.x + 1) * sa
			&& a.coord.z * sa < (b.coord.z + 1) * sb && b.coord.z * sb < (a.coord.z + 1) * sa;
	}

	/// Whether distant ground still has to be made where a near chunk is about to go.
	bool WaitsForFar(Chunk chunk)
	{
		for (let piece in mFar.Values)
		{
			if (piece.wanted && !piece.shown && Overlap(piece, chunk))
				return true;
		}
		return false;
	}

	/// Drops the pieces no longer wanted, each once whatever replaces it is there, so the ground never has a hole.
	void DropFar()
	{
		if (!mFarLeaving)
			return;
		mFarLeaving = false;
		List<Chunk> remove = scope .();
		for (let piece in mFar.Values)
		{
			if (piece.wanted)
				continue;
			bool waits = false;
			if (FarOn)
			{
				waits = WaitsForFar(piece);
				if (!waits)
				{
					for (let chunk in mChunks.Values)
					{
						if (!chunk.shown && Overlap(piece, chunk))
						{
							waits = true;
							break;
						}
					}
				}
			}
			if (waits)
				mFarLeaving = true;
			else
				remove.Add(piece);
		}
		if (remove.Count == 0)
			return;
		using (mMonitor.Enter())
		{
			for (let piece in remove)
				DropChunk(piece);
		}
	}

	/// Sculpted samples of one chunk, loaded or kept.
	struct Sculpted
	{
		public int16[] live;
		public uint8[] livePaint;
		public PackedSamples packed;
		public PackedSamples packedPaint;

		public bool Any => live != null || packed != null;
		public int16 Get(int x, int y, int z) => live != null ? live[SampleIndex(x, y, z)] : packed[x, y, z];
		public uint8 Paint(int x, int y, int z) => live != null ? (livePaint != null ? livePaint[SampleIndex(x, y, z)] : 0) : (packedPaint != null ? (uint8)packedPaint[x, y, z] : 0);
	}

	/// Call with mMonitor held.
	Sculpted FindSculpted(Snapshot snap, Int3 coord)
	{
		Sculpted found = default;
		if (mLaid.TryGetValue(coord, let laid))
		{
			found.packed = laid.density;
			found.packedPaint = laid.paint;
			return found;
		}
		if (mChunks.TryGetValue(coord, let live) && live.generated)
		{
			if (live.edited)
			{
				found.live = live.density;
				found.livePaint = live.paint;
			}
		}
		else if (mStore.Count > 0 && snap.Locate(coord, let tileId, let local))
		{
			let saved = FindSaved(tileId, local);
			if (saved != null)
			{
				found.packed = saved.density;
				found.packedPaint = saved.paint;
			}
		}
		return found;
	}

	static Int3 ChunkOf(Int3 sample) => .(sample.x >> 5, sample.y >> 5, sample.z >> 5);

	/// Metres from a sculpted sample to the surface (more than zero inside the ground). Samples deeper than Full know only
	/// that they are deep, so those look up or down their column for the surface, at most `limit` cells.
	float SculptedMetres(Snapshot snap, Sculpted start, Int3 sample, int32 limit)
	{
		var from = start;
		var y = sample.y & 31;
		let x = sample.x & 31, z = sample.z & 31;
		var chunk = ChunkOf(sample);
		var value = from.Get(x, y, z);
		let size = snap.voxelSize;
		if (Math.Abs((int32)value) < Full)
			return (float)value / Unit * size;
		let way = (int32)(value > 0 ? 1 : -1);
		for (int32 moved = 1; moved <= limit; moved++)
		{
			y += way;
			if (y < 0 || y > ChunkCells)
			{
				chunk.y += way;
				// The sample on the border belongs to both chunks.
				y = way > 0 ? 1 : ChunkCells - 1;
				from = FindSculpted(snap, chunk);
				if (!from.Any)
					return way * moved * size;
			}
			let next = from.Get(x, y, z);
			if ((next > 0) != (value > 0))
				return way * (moved - 1 + Crossing(value, next)) * size;
			value = next;
		}
		return way * limit * size;
	}

	/// Fills work.padded for a mesh of `n` cells a side, each `step` samples across, from the sample `first` on: in metres,
	/// from sculpting where there is any and the generator everywhere else.
	void FillCoarse(MeshWork work, Int3 first, int32 step, int32 n)
	{
		let side = n + 1 + Pad * 2;
		let snap = work.snap;
		bool anySculpted = false;
		using (mMonitor.Enter())
		{
			for (var missing in ref work.paddedMissing)
				missing = true;
			anySculpted = mStore.Count > 0 || mLaid.Count > 0 || HasUnsavedEdits || mSessionBrushes.Count > 0;
			work.anyPaint = anySculpted || (snap.generator != null && snap.generator.Paints);
			if (work.anyPaint)
				Internal.MemSet(work.paddedPaint.Ptr, UnknownPaint, work.paddedPaint.Count);
			if (anySculpted)
			{
				Sculpted from = default;
				var last = Int3(int32.MinValue, 0, 0);
				for (int32 k < (int32)side)
				{
					for (int32 j < (int32)side)
					{
						for (int32 i < (int32)side)
						{
							let sample = Int3(first.x + (i - Pad) * step, first.y + (j - Pad) * step, first.z + (k - Pad) * step);
							let chunk = ChunkOf(sample);
							if (chunk != last)
							{
								last = chunk;
								from = FindSculpted(snap, chunk);
							}
							if (!from.Any)
								continue;
							let at = i + j * side + k * side * side;
							work.padded[at] = SculptedMetres(snap, from, sample, step * 3);
							work.paddedMissing[at] = false;
						}
					}
				}
			}
		}
		FillMissing(work, step, side, false);
	}

	/// The painted layer at a sample of distant ground (0 automatic).
	uint8 FarPaint(MeshWork work, Int3 sample)
	{
		using (mMonitor.Enter())
		{
			let from = FindSculpted(work.snap, ChunkOf(sample));
			if (from.Any)
				return from.Paint(sample.x & 31, sample.y & 31, sample.z & 31);
		}
		let generator = work.snap.generator;
		if (generator == null || !generator.Paints)
			return 0;
		let p = Vector3(sample.x, sample.y, sample.z) * work.size;
		return generator.Paint(p.x, p.y, p.z);
	}

	/// The mesh of one piece of distant ground.
	void BuildFar(Chunk piece, MeshWork work)
	{
		// The smallest pieces, one chunk across, are drawn at half detail.
		let step = Math.Max(piece.span, 2);
		let cells = ChunkCells * piece.span;
		work.skirtFaces = (1 << 6) - 1;
		work.size = work.snap.voxelSize;
		work.masked = work.snap.mode == .Fixed;
		work.paint = null;
		BuildCoarse(piece, work, .(piece.coord.x * cells, piece.coord.y * cells, piece.coord.z * cells), step, cells / step);
		piece.builtLod = 0;
		piece.separateCollision = false;
		piece.builtCollision = false;
	}

	/// A contoured mesh in cells `step` samples across: distant ground, and near chunks at lower detail.
	void BuildCoarse(Chunk chunk, MeshWork work, Int3 first, int32 step, int32 n)
	{
		work.origin = Vector3(first.x, first.y, first.z) * work.size;
		work.first = first;
		FillCoarse(work, first, step, n);
		chunk.vertices.Clear();
		chunk.indices.Clear();
		Contour(work, step, n, true, chunk.vertices, chunk.indices);
		if (work.skirtFaces != 0)
			AddOpenEdgeSkirts(work, step, chunk.vertices, chunk.indices);
	}
}
