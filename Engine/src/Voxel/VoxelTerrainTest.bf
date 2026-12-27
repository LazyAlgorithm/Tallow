using System;
using System.Collections;
using System.Diagnostics;
using System.Threading;

namespace Tallow;

/// `--terrain-test`: voxel terrain with no window. Packed samples, sculpting files old and new, distant ground (no holes
/// while travelling, the same surface as the ground near by, sculpting included), and what it all takes in memory.
extension VoxelTerrain
{
	static int sTestFailed;

	static void Check(bool ok, StringView what)
	{
		if (!ok)
			sTestFailed++;
		Console.WriteLine(scope $"{ok ? "ok  " : "FAIL"} {what}");
	}

	public static int RunTest()
	{
		sTestFailed = 0;
		TestPacking();
		FarWithoutGraphics = true;
		for (let style in VoxelStyle[](.Contoured, .Smooth, .Blocky))
			TestStreaming(style);
		TestTiles();
		FarWithoutGraphics = false;
		Console.WriteLine(sTestFailed == 0 ? "TERRAIN TEST PASS" : "TERRAIN TEST FAIL");
		return sTestFailed == 0 ? 0 : 1;
	}

	static void TestPacking()
	{
		let random = scope Random(5);
		let source = new int16[SampleCount];
		let back = new int16[SampleCount];
		defer { delete source; delete back; }
		for (int kind < 4)
		{
			// Hills, noise, all ground, ground with a gap in it.
			for (int z < Samples)
				for (int y < Samples)
					for (int x < Samples)
					{
						let hill = Quantize(16 + Math.Sin(x * 0.3f) * 5 + z * 0.1f - y, 1);
						source[SampleIndex(x, y, z)] = kind == 0 ? hill : (kind == 1 ? (int16)random.Next(-Full, Full + 1) : (kind == 2 ? Full : (y > 5 && y < 9 ? Air : hill)));
					}
			let packed = scope PackedSamples(source);
			List<uint8> bytes = scope .();
			packed.Write(bytes);
			int offset = 0;
			let read = PackedSamples.Read(bytes, ref offset);
			bool same = read != null && offset == bytes.Count;
			if (same)
			{
				read.Unpack(back);
				same = Internal.MemCmp(back.Ptr, source.Ptr, SampleCount * 2) == 0;
			}
			Check(same, scope $"packing {kind}: back as it was, {packed.Bytes / 1024} KB of {SampleCount * 2 / 1024}");
			delete read;
			bool refused = true;
			for (let length in int[](0, 3, 4, 100, bytes.Count / 2, bytes.Count - 1))
			{
				offset = 0;
				let cut = PackedSamples.Read(Span<uint8>(bytes.Ptr, length), ref offset);
				refused &= cut == null;
				delete cut;
			}
			bytes[4 + FaceCount] = 200;
			offset = 0;
			let bad = PackedSamples.Read(bytes, ref offset);
			refused &= bad == null;
			delete bad;
			Check(refused, scope $"packing {kind}: cut short or damaged bytes are refused");
		}
	}

	/// Runs frames until nothing is left to build. False when it takes too long.
	bool Settle(delegate void() each = null)
	{
		let clock = scope Stopwatch(true);
		int quiet = 0;
		while (quiet < 40)
		{
			OnFrame();
			each?.Invoke();
			quiet = (PendingChunks == 0 && !mFarLeaving) ? quiet + 1 : 0;
			if (clock.ElapsedMilliseconds > 60000)
				return false;
			Thread.Sleep(1);
		}
		return true;
	}

	/// How many of the squares a chunk wide around the viewer, out to `chunks`, have nothing to show.
	int Holes(int32 chunks)
	{
		let cell = ChunkCells * mVoxelSize;
		let cx = (int32)Math.Floor(ViewerPosition.x / cell), cz = (int32)Math.Floor(ViewerPosition.z / cell);
		int holes = 0;
		for (int32 z = cz - chunks; z <= cz + chunks; z++)
		{
			for (int32 x = cx - chunks; x <= cx + chunks; x++)
			{
				if ((x - cx) * (x - cx) + (z - cz) * (z - cz) > chunks * chunks)
					continue;
				bool shown = true;
				bool any = false;
				for (int32 y = minChunkY; y <= maxChunkY; y++)
				{
					if (!mChunks.TryGetValue(.(x, y, z), let chunk))
						continue;
					any = true;
					shown &= chunk.shown;
				}
				if (any && shown)
					continue;
				bool far = false;
				for (int32 level = 0; level <= MaxFarLevel && !far; level++)
				{
					let span = (int32)1 << level;
					bool all = true;
					for (int32 y = FloorDiv(minChunkY, span); y <= FloorDiv(maxChunkY, span); y++)
						all &= mFar.TryGetValue(FarKey(span, .(x >> level, y, z >> level)), let piece) && piece.shown;
					far = all;
				}
				if (!far)
					holes++;
			}
		}
		return holes;
	}

	/// The highest triangle of a mesh over a point, or NaN.
	static float HeightOf(Mesh mesh, float x, float z)
	{
		float best = float.NaN;
		if (mesh == null)
			return best;
		for (int t = 0; t + 2 < mesh.Indices.Count; t += 3)
		{
			let a = mesh.Vertices[(int)mesh.Indices[t]].position, b = mesh.Vertices[(int)mesh.Indices[t + 1]].position, c = mesh.Vertices[(int)mesh.Indices[t + 2]].position;
			let area = (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z);
			if (Math.Abs(area) < 1e-6f)
				continue;
			let u = ((x - a.x) * (c.z - a.z) - (c.x - a.x) * (z - a.z)) / area;
			let v = ((b.x - a.x) * (z - a.z) - (x - a.x) * (b.z - a.z)) / area;
			if (u < 0 || v < 0 || u + v > 1)
				continue;
			let y = a.y + (b.y - a.y) * u + (c.y - a.y) * v;
			if (best.IsNaN || y > best)
				best = y;
		}
		return best;
	}

	/// The height distant ground is drawn at over a point, or NaN.
	float FarHeight(float x, float z)
	{
		let cell = ChunkCells * mVoxelSize;
		let cx = (int32)Math.Floor(x / cell), cz = (int32)Math.Floor(z / cell);
		float best = float.NaN;
		for (let piece in mFar.Values)
		{
			if (!piece.wanted || FloorDiv(cx, piece.span) != piece.coord.x || FloorDiv(cz, piece.span) != piece.coord.z)
				continue;
			let y = HeightOf(piece.mesh, x, z);
			if (best.IsNaN || y > best)
				best = y;
		}
		return best;
	}

	static void TestStreaming(VoxelStyle look)
	{
		let scene = scope Scene();
		let terrain = scene.CreateGameObject("Terrain").AddComponent<VoxelTerrain>();
		terrain.mode = .Endless;
		terrain.style = look;
		terrain.generateColliders = false;
		terrain.uploadsPerFrame = 64;
		terrain.farDistance = 1500;
		terrain.SetGenerator(new (x, y, z) => 8 + Math.Sin(x * 0.02f) * 9 + Math.Cos(z * 0.017f) * 7 - y);
		ViewerPosition = .(0, 20, 0);
		terrain.OnValidate();
		let clock = scope Stopwatch(true);
		Check(terrain.Settle(), scope $"{look}: settles ({clock.ElapsedMilliseconds} ms, {terrain.ChunkCount} chunks, {terrain.FarCount} distant)");
		if (look == .Blocky)
		{
			Check(terrain.FarCount == 0, "Blocky: no distant ground");
			return;
		}
		Check(terrain.Holes(90) == 0, scope $"{look}: ground everywhere out to 90 chunks");
		Check(terrain.SeamMismatches() == 0, scope $"{look}: chunks agree on the samples they share");
		// Distant ground lies where the generator says, closer the nearer it is.
		float worst = 0;
		int measured = 0;
		let random = scope Random(3);
		for (int i < 150)
		{
			let angle = (float)random.NextDouble() * 6.28f;
			let distance = 160 + (float)random.NextDouble() * 1000;
			let x = Math.Cos(angle) * distance, z = Math.Sin(angle) * distance;
			let drawn = terrain.FarHeight(x, z);
			if (drawn.IsNaN)
				continue;
			measured++;
			worst = Math.Max(worst, Math.Abs(drawn - (8 + Math.Sin(x * 0.02f) * 9 + Math.Cos(z * 0.017f) * 7)) / distance);
		}
		Check(measured > 140 && worst < 0.004f, scope $"{look}: distant ground is where it should be ({measured} points, off by {worst * 100:0.00}% of the distance at most)");

		// Dig and build here, then go away: what was made is still seen from afar, and is there on coming back.
		terrain.Brush(.(10, 24, 10), 14, 2, .Raise);
		terrain.Brush(.(10, 30, 10), 12, 2, .Raise);
		terrain.Brush(.(-40, 14, -30), 12, 3, .Lower);
		terrain.Settle();
		let hill = HeightOf(terrain.ChunkMesh(.(0, 2, 0)) ?? terrain.ChunkMesh(.(0, 1, 0)), 10, 10);
		float near;
		terrain.DensityAt(.(10, 34, 10), out near);
		int mostHoles = 0;
		int steps = 0;
		while (ViewerPosition.x < 400)
		{
			ViewerPosition.x += 2.5f;
			terrain.OnFrame();
			mostHoles = Math.Max(mostHoles, terrain.Holes(5));
			steps++;
			Thread.Sleep(2);
		}
		Check(mostHoles == 0, scope $"{look}: no holes near the viewer on a {steps} frame flight ({mostHoles} at most)");
		terrain.Settle();
		let seen = terrain.FarHeight(10, 10);
		Check(!seen.IsNaN && !hill.IsNaN && Math.Abs(seen - hill) < 5, scope $"{look}: a hill built by hand shows from 400 m away (top {hill:0.0} m, seen at {seen:0.0} m)");
		int kept = 0, bytes = 0;
		for (let tile in terrain.mStore.Values)
			for (let saved in tile.Values)
			{
				kept++;
				bytes += saved.density.Bytes;
			}
		Check(kept > 0 && bytes / kept < SampleCount, scope $"{look}: {kept} sculpted chunks kept at {bytes / Math.Max(kept, 1) / 1024} KB each (8-bit samples took {SampleCount / 1024})");
		ViewerPosition = .(0, 20, 0);
		Check(terrain.Settle(), scope $"{look}: settles after a jump");
		float again;
		terrain.DensityAt(.(10, 34, 10), out again);
		Check(again == near, scope $"{look}: sculpting is as it was on coming back");

		// Saved, and read into another terrain; and what older versions wrote.
		List<uint8> data = scope .();
		let count = terrain.SaveEdits(data);
		terrain.Regenerate();
		Check(terrain.LoadEdits(data) && count == kept, scope $"{look}: {count} chunks saved in {data.Count / 1024} KB and read back");
		terrain.Regenerate();
		terrain.Settle();
		terrain.DensityAt(.(10, 34, 10), out again);
		Check(again == near, scope $"{look}: the same after saving and loading");
		List<uint8> old = scope .();
		Put(old, FileMagic);
		Put(old, (int32)1);
		Put(old, (int32)Samples);
		Put(old, (int32)1);
		Put(old, Int3(0, 1, 0));
		Put(old, (uint8)1);
		for (int i < SampleCount)
			Put(old, (int8)(i % 255 - 127));
		for (int i < SampleCount)
			Put(old, (uint8)(i % 6));
		bool oldSame = terrain.LoadEdits(old);
		let saved = terrain.FindSaved(-1, .(0, 1, 0));
		oldSame &= saved != null && saved.paint != null;
		for (int i = 0; i < SampleCount && oldSame; i++)
		{
			let x = i % Samples, y = i / Samples % Samples, z = i / FaceCount;
			oldSame = saved.density[x, y, z] == (int16)(i % 255 - 127) * 256 && saved.paint[x, y, z] == i % 6;
		}
		Check(oldSame, scope $"{look}: sculpting saved by older versions still reads");
		int own = 0;
		for (let chunk in terrain.mChunks.Values)
			own += (chunk.density != null && !Shared(chunk.density)) ? 1 : 0;
		Console.WriteLine(scope $"     {look}: samples held by {own} of {terrain.ChunkCount} chunks");
	}

	static void TestTiles()
	{
		let scene = scope Scene();
		let terrain = scene.CreateGameObject("Terrain").AddComponent<VoxelTerrain>();
		terrain.sizeX = 128;
		terrain.sizeZ = 128;
		terrain.streamTiles = true;
		terrain.generateColliders = false;
		terrain.uploadsPerFrame = 64;
		terrain.farDistance = 4000;
		terrain.flatHeight = 3;
		ViewerPosition = .(1000, 10, 1000);
		terrain.OnValidate();
		Check(terrain.Settle(), scope $"a 2 km square of tiles settles ({terrain.ChunkCount} chunks, {terrain.FarCount} distant)");
		let inside = terrain.FarHeight(300, 300), outside = terrain.FarHeight(-300, 300);
		Check(Math.Abs(inside - 3) < 0.05f && outside.IsNaN, scope $"distant tiles are flat at their height ({inside:0.00}) and nothing is beyond them");
	}
}
