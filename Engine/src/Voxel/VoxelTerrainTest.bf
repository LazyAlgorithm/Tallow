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
		TestPaintRim();
		FarWithoutGraphics = true;
		for (let style in VoxelStyle[](.Contoured, .Smooth, .Blocky))
			TestStreaming(style);
		TestTiles();
		TestShaping(false);
		TestShaping(true);
		FarWithoutGraphics = false;
		Console.WriteLine(sTestFailed == 0 ? "TERRAIN TEST PASS" : "TERRAIN TEST FAIL");
		return sTestFailed == 0 ? 0 : 1;
	}

	/// A surface point exactly on the far rim of a distant piece: its painted layers come from inside the samples there are.
	static void TestPaintRim()
	{
		let terrain = scope VoxelTerrain();
		let work = scope MeshWork();
		work.anyPaint = true;
		for (var value in ref work.padded)
			value = 0.5f;
		for (var layer in ref work.paddedPaint)
			layer = 3;
		let shares = terrain.PaintAround(work, .(ChunkCells + 1, ChunkCells + 1, ChunkCells + 1), 2, ChunkCells, 1);
		Check(Math.Abs(shares[3] - 1) < 1e-4f, "paint on the outermost rim of a distant piece");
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
		// Where loaded ground ends, its chunks know to reach over the edge to the distant ground beyond.
		int bare = 0, edges = 0;
		for (let chunk in terrain.mChunks.Values)
		{
			for (int face < 6)
			{
				let beside = chunk.coord + FaceOffset(face);
				if (beside.y != chunk.coord.y || terrain.mChunks.ContainsKey(beside))
					continue;
				edges++;
				if ((chunk.skirtFaces & (1 << face)) == 0)
					bare++;
			}
		}
		Check(edges > 0 && bare == 0, scope $"{look}: loaded ground overlaps the distant ground it meets ({edges} edges)");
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

	/// Flattening, paths and tunnels, and reading heights: the same whether the ground was loaded or not.
	static void TestShaping(bool loaded)
	{
		let what = loaded ? "loaded ground" : "ground not loaded";
		let scene = scope Scene();
		let terrain = scene.CreateGameObject("Terrain").AddComponent<VoxelTerrain>();
		terrain.mode = .Endless;
		terrain.generateColliders = false;
		terrain.uploadsPerFrame = 64;
		terrain.farDistance = 0;
		terrain.minChunkY = -2;
		terrain.maxChunkY = 3;
		ViewerPosition = loaded ? .(0, 20, 0) : .(5000, 0, 5000);
		terrain.OnValidate();
		float height;
		Check(terrain.HeightAt(.(3, 0, 4), out height) && Math.Abs(height) < 0.01f, scope $"{what}: an endless terrain is flat to begin with");
		float Hill(float x, float z) => 10 + Math.Sin(x * 0.05f) * 6 + Math.Cos(z * 0.04f) * 5;
		terrain.SetGenerator(new (x, y, z) => 10 + Math.Sin(x * 0.05f) * 6 + Math.Cos(z * 0.04f) * 5 - y);
		Check(terrain.Settle(), scope $"{what}: settles");
		float worst = 0;
		for (int i < 50)
		{
			let x = i * 1.37f - 30, z = i * 0.91f - 20;
			terrain.HeightAt(.(x, 0, z), out height);
			worst = Math.Max(worst, Math.Abs(height - Hill(x, z)));
		}
		Check(worst < 0.03f, scope $"{what}: heights are read to {worst * 100:0.0} cm");

		terrain.BeginEditRecord();
		Check(terrain.Flatten(.(5, 0, 5), 8, 5, 30, 6, 14, 2), scope $"{what}: a rectangle is levelled");
		let record = terrain.EndEditRecord();
		defer delete record;
		worst = 0;
		let turn = Quaternion.AngleAxis(30, .Up);
		for (int i < 81)
		{
			let p = Vector3(5, 0, 5) + turn * Vector3((i % 9 - 4) * 1.95f, 0, (i / 9 - 4) * 1.2f);
			terrain.HeightAt(p, out height);
			worst = Math.Max(worst, Math.Abs(height - 14));
		}
		Check(worst < 0.02f, scope $"{what}: level to {worst * 1000:0} mm all over it, turned as an object is");
		terrain.HeightAt(.(5, 0, 25), out height);
		Check(Math.Abs(height - Hill(5, 25)) < 0.03f, scope $"{what}: untouched beyond the blend");
		// No cliffs in the blend: it goes from one height to the other a little at a time.
		float steepest = 0, before = 14;
		for (int i < 60)
		{
			let p = Vector3(5, 0, 5) + turn * Vector3(8 + i * 0.1f, 0, 0);
			terrain.HeightAt(p, out height);
			steepest = Math.Max(steepest, Math.Abs(height - before));
			before = height;
		}
		Check(steepest < 0.45f, scope $"{what}: the ground beside it slopes ({steepest * 10:0.0} m a metre at most)");
		Vector3 normal;
		Check(terrain.NormalAt(.(5, 0, 5), out normal) && normal.y > 0.9999f && terrain.NormalAt(.(5 + 90, 0, 60), out normal) && normal.y < 0.999f, scope $"{what}: which way the ground faces");
		if (record != null)
		{
			terrain.ApplyEditRecord(record, true);
			terrain.HeightAt(.(5, 0, 5), out height);
			Check(Math.Abs(height - Hill(5, 5)) < 0.03f, scope $"{what}: undone");
			terrain.ApplyEditRecord(record, false);
		}

		// Straight through the hills at a height of 2, underground all the way.
		let line = scope List<Vector4>();
		for (int i <= 60)
			line.Add(.(-60 + i * 2, 2, -40, 3));
		bool Solid(float x, float y, float z)
		{
			// Read as kept or loaded: the column of samples, not the highest surface.
			let values = scope List<float>();
			for (int i < (terrain.maxChunkY - terrain.minChunkY + 1) * ChunkCells + 1)
				values.Add(0);
			terrain.AddColumn(terrain.mSnap, (int32)Math.Round(x * 2), (int32)Math.Round(z * 2), 1, values, false);
			return values[(int)Math.Round(y * 2) - terrain.minChunkY * ChunkCells] > 0;
		}
		float top;
		terrain.HeightAt(.(0, 0, -40), out top);
		Check(terrain.TunnelAlong(line, 5, false, 2), scope $"{what}: a tunnel is dug");
		terrain.HeightAt(.(0, 0, -40), out height);
		Check(Math.Abs(height - top) < 0.01f && top > 7.5f, scope $"{what}: the hill over it is untouched ({top:0.0} m)");
		bool hollow = true, walls = true;
		for (int x = -50; x <= 50; x += 10)
		{
			hollow &= !Solid(x, 2.5f, -40) && !Solid(x, 6, -40) && !Solid(x, 3, -38);
			walls &= Solid(x, 1.5f, -40) && Solid(x, 3, -36) && Solid(x, 3, -44);
		}
		Check(hollow && walls, scope $"{what}: hollow inside, with a floor and walls");
		line.Clear();
		for (int i <= 40)
			line.Add(.(-40 + i * 2, 12 - i * 0.2f, 60 + i, 2));
		Check(terrain.PathAlong(line, 5, 5), scope $"{what}: a sloping path");
		worst = 0;
		for (int i < 80)
		{
			terrain.HeightAt(.(-40 + i, 0, 60 + i * 0.5f), out height);
			worst = Math.Max(worst, Math.Abs(height - (12 - i * 0.1f)));
		}
		Check(worst < 0.1f, scope $"{what}: it follows the line to {worst * 100:0} cm");
		if (loaded)
		{
			// What is drawn, not only what is kept: a road laid on the path must not have ground come up through it.
			terrain.Settle();
			float over = -9;
			for (int i = 5; i < 75; i++)
			{
				let x = -40 + i + 0.25f, z = 60 + (i + 0.25f) * 0.5f;
				let cell = ChunkCells * terrain.mVoxelSize;
				float seen = float.NaN;
				for (int32 cy = terrain.minChunkY; cy <= terrain.maxChunkY; cy++)
				{
					let at = HeightOf(terrain.ChunkMesh(.((int32)Math.Floor(x / cell), cy, (int32)Math.Floor(z / cell))), x, z);
					if (!at.IsNaN)
						seen = at;
				}
				if (!seen.IsNaN)
					over = Math.Max(over, seen - (12 - (i + 0.25f) * 0.1f));
			}
			Check(over < 0.04f && over > -0.5f, scope $"the ground drawn comes no more than {over * 100:0.0} cm over the line");
			// The painted edge, where dirt and what is beside it are equal, is a line and not the samples' staircase.
			float least = 99, most = 0;
			for (let chunk in terrain.mChunks.Values)
			{
				let mesh = terrain.ChunkMesh(chunk.coord);
				if (mesh == null || chunk.builtLod != 0)
					continue;
				for (int i < mesh.Indices.Count)
				{
					let a = mesh.Vertices[(int)mesh.Indices[i]], b = mesh.Vertices[(int)mesh.Indices[(i % 3 == 2) ? i - 2 : i + 1]];
					let da = 0.5f - (a.uv.x + a.uv.y + a.uv2.x + a.uv2.y), db = 0.5f - (b.uv.x + b.uv.y + b.uv2.x + b.uv2.y);
					if ((da > 0) == (db > 0))
						continue;
					let at = Vector3.Lerp(a.position, b.position, da / (da - db));
					if (at.x < -30 || at.x > 30 || Math.Abs(at.z - 80 - at.x * 0.5f) > 6)
						continue;
					let away = Math.Abs(at.z - 80 - at.x * 0.5f) / Math.Sqrt(1.25f);
					least = Math.Min(least, away);
					most = Math.Max(most, away);
				}
			}
			Check(most > 0 && most - least < 0.5f, scope $"the edge of its dirt is straight ({least:0.00} to {most:0.00} m from the middle)");
		}
		// Through one steep hill: open at both ends, a tunnel in the middle.
		terrain.Flatten(.(0, 0, 150), 20, 0, 0, 6, 30, 0);
		line.Clear();
		for (int i <= 60)
			line.Add(.(-60 + i * 2, 5, 150, 2.5f));
		Check(terrain.PathAlong(line, 3, 5, 10, 5), scope $"{what}: a path that tunnels");
		terrain.HeightAt(.(0, 0, 150), out height);
		terrain.HeightAt(.(-45, 0, 150), out top);
		Check(Math.Abs(height - 30) < 0.02f && Math.Abs(top - 5) < 0.02f, scope $"{what}: under the hill, and open beside it");
		bool through = true;
		for (int x = -50; x <= 50; x++)
			through &= !Solid(x, 6, 150) && !Solid(x, 7.5f, 150) && Solid(x, 4.5f, 150);
		Check(through, scope $"{what}: one can walk from end to end");
		terrain.Settle();
		Check(terrain.SeamMismatches() == 0, scope $"{what}: chunks agree on the samples they share");
		if (!loaded)
		{
			// Going there shows what was made from afar, and it is saved.
			ViewerPosition = .(0, 20, 100);
			terrain.Settle();
			terrain.HeightAt(.(5, 0, 5), out height);
			Check(Math.Abs(height - 14) < 0.02f && terrain.SeamMismatches() == 0, "ground shaped from afar is there on arriving, without seams");
			List<uint8> data = scope .();
			Check(terrain.SaveEdits(data) > 0, scope $"and is saved ({data.Count / 1024} KB)");
		}
		Check(!terrain.Flatten(.(0, 0, 0), float.NaN, 0, 0, 4, 0, 0) && !terrain.Flatten(.(0, 0, 0), 5, 0, 0, 4, 0, 99), scope $"{what}: nonsense is refused");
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
