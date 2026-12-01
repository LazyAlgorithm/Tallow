using System;
using System.Collections;

namespace Tallow;

class TileGridChunk
{
	/// Palette references, row by row from the bottom; 0 is an empty cell.
	public uint16[TileGrid.ChunkArea] cells;
	public int32 used;
}

class TileGridLayer
{
	public String name = new .() ~ delete _;
	public int32 sortingLayer, sortingOrder;
	public bool visible = true, collision = true;
	public Color color = .White;
	/// Occupied chunks only, by `TileGrid.ChunkKey`.
	public Dictionary<int64, TileGridChunk> chunks = new .() ~ DeleteDictionaryAndValues!(_);

	/// The inclusive box around the occupied cells; false when there are none.
	public bool Bounds(out int32 minX, out int32 minY, out int32 maxX, out int32 maxY)
	{
		minX = minY = int32.MaxValue;
		maxX = maxY = int32.MinValue;
		for (let (key, chunk) in chunks)
		{
			TileGrid.ChunkCoord(key, let chunkX, let chunkY);
			for (int32 i < (int32)TileGrid.ChunkArea)
			{
				if (chunk.cells[i] == 0) continue;
				let x = chunkX * TileGrid.ChunkSize + (i & TileGrid.ChunkMask), y = chunkY * TileGrid.ChunkSize + (i >> TileGrid.ChunkShift);
				minX = Math.Min(minX, x); minY = Math.Min(minY, y);
				maxX = Math.Max(maxX, x); maxY = Math.Max(maxY, y);
			}
		}
		return minX <= maxX;
	}

	public uint16 Get(int32 x, int32 y)
	{
		if (!chunks.TryGetValue(TileGrid.ChunkKey(x >> TileGrid.ChunkShift, y >> TileGrid.ChunkShift), let chunk))
			return 0;
		return chunk.cells[(y & TileGrid.ChunkMask) * TileGrid.ChunkSize + (x & TileGrid.ChunkMask)];
	}
}

/// A palette entry: the stable tile reference cells point at (tile set path relative to the project and tile ID; the
/// name is for diagnostics only).
class TileGridTile
{
	public String set = new .() ~ delete _;
	public uint32 id;
	public String name = new .() ~ delete _;
}

/// D9a: the cells of a `.ttilemap`. Cell (x, y) covers [x, x+1] x [y, y+1] cell sizes in the tilemap's local XY;
/// coordinates may be negative. Layers hold sparse chunks of `ChunkSize` square cells.
class TileGrid
{
	public const int32 FormatMajor = 1;
	public const int32 FormatMinor = 0;
	public const int32 ChunkShift = 4;
	public const int32 ChunkSize = 1 << ChunkShift;
	public const int32 ChunkMask = ChunkSize - 1;
	public const int ChunkArea = ChunkSize * ChunkSize;
	/// Cell coordinates lie in [-MaxCoordinate, MaxCoordinate].
	public const int32 MaxCoordinate = 1000000;
	public const int MaxLayers = 32;
	public const int MaxPalette = 4096;
	public const int MaxCells = 1 << 20;
	public const float MaxCellSize = 1000;

	public Vector2 cellSize = .(1, 1);
	/// Bottom layer first.
	public List<TileGridLayer> layers = new .() ~ DeleteContainerAndItems!(_);
	/// A cell's reference is an index here plus one. Entries are never removed, so references stay put.
	public List<TileGridTile> palette = new .() ~ DeleteContainerAndItems!(_);
	int mCells;

	/// Occupied cells in all layers.
	public int CellCount => mCells;

	public static int64 ChunkKey(int32 chunkX, int32 chunkY) => ((int64)chunkY << 32) | (int64)(uint32)chunkX;
	public static void ChunkCoord(int64 key, out int32 chunkX, out int32 chunkY)
	{
		chunkX = (int32)(uint32)key;
		chunkY = (int32)(key >> 32);
	}

	public static bool InRange(int32 x, int32 y) => x >= -MaxCoordinate && x <= MaxCoordinate && y >= -MaxCoordinate && y <= MaxCoordinate;

	public static bool ValidCellSize(Vector2 size) => size.x > 0 && size.y > 0 && size.x <= MaxCellSize && size.y <= MaxCellSize;

	/// Null when the name is unusable or the grid is full.
	public TileGridLayer AddLayer(StringView name)
	{
		if (layers.Count >= MaxLayers || !SpriteSheet.IsValidName(name))
			return null;
		let layer = new TileGridLayer();
		layer.name.Set(name);
		layers.Add(layer);
		return layer;
	}

	/// Deletes a layer and its cells.
	public bool RemoveLayer(int index)
	{
		if (index < 0 || index >= layers.Count)
			return false;
		for (let chunk in layers[index].chunks.Values)
			mCells -= chunk.used;
		delete layers[index];
		layers.RemoveAt(index);
		return true;
	}

	/// The palette reference of a tile, added if new. 0 when the reference is not valid or the palette is full.
	public uint16 Ref(StringView set, uint32 id, StringView name)
	{
		for (int i < palette.Count)
			if (palette[i].id == id && palette[i].set == set)
				return (uint16)(i + 1);
		if (id == 0 || palette.Count >= MaxPalette || !SpriteSheet.IsValidSource(set) || !SpriteSheet.IsValidName(name))
			return 0;
		let tile = new TileGridTile();
		tile.set.Set(set);
		tile.id = id;
		tile.name.Set(name);
		palette.Add(tile);
		return (uint16)palette.Count;
	}

	/// The palette entry of a reference; null for 0 or an unknown one.
	public TileGridTile TileOf(uint16 tile) => tile == 0 || tile > palette.Count ? null : palette[tile - 1];

	public uint16 Get(int layer, int32 x, int32 y) => (layer < 0 || layer >= layers.Count || !InRange(x, y)) ? 0 : layers[layer].Get(x, y);

	/// Sets or (with 0) empties a cell. True when the cell changed.
	public bool Set(int layer, int32 x, int32 y, uint16 tile)
	{
		if (layer < 0 || layer >= layers.Count || !InRange(x, y) || tile > palette.Count)
			return false;
		let chunks = layers[layer].chunks;
		let key = ChunkKey(x >> ChunkShift, y >> ChunkShift);
		TileGridChunk chunk = null;
		chunks.TryGetValue(key, out chunk);
		let index = (y & ChunkMask) * ChunkSize + (x & ChunkMask);
		let old = chunk != null ? chunk.cells[index] : 0;
		if (old == tile || (old == 0 && mCells >= MaxCells))
			return false;
		if (chunk == null)
		{
			chunk = new TileGridChunk();
			chunks[key] = chunk;
		}
		chunk.cells[index] = tile;
		if (old == 0) { chunk.used++; mCells++; }
		if (tile == 0)
		{
			chunk.used--;
			mCells--;
			if (chunk.used == 0)
			{
				chunks.Remove(key);
				delete chunk;
			}
		}
		return true;
	}

	/// Cells per palette reference, over all layers; `counts` holds one more than the palette.
	public void CountRefs(Span<int> counts)
	{
		for (let layer in layers)
			for (let chunk in layer.chunks.Values)
				for (let reference in chunk.cells)
					if (reference != 0)
						counts[reference]++;
	}

	/// Drops palette entries no cell uses and merges entries naming the same tile, keeping their order and renumbering
	/// the cells. True when the palette changed.
	public bool Compact()
	{
		let counts = scope int[palette.Count + 1];
		CountRefs(counts);
		let renumber = scope uint16[palette.Count + 1];
		let kept = scope List<TileGridTile>();
		for (int i < palette.Count)
		{
			let entry = palette[i];
			if (counts[i + 1] != 0)
			{
				for (int k < kept.Count)
					if (kept[k].id == entry.id && kept[k].set == entry.set)
						renumber[i + 1] = (uint16)(k + 1);
				if (renumber[i + 1] == 0)
				{
					kept.Add(entry);
					renumber[i + 1] = (uint16)kept.Count;
					continue;
				}
			}
			delete entry;
		}
		let changed = kept.Count != palette.Count;
		palette.Clear();
		palette.AddRange(kept);
		if (changed)
			for (let layer in layers)
				for (let chunk in layer.chunks.Values)
					for (var reference in ref chunk.cells)
						reference = renumber[reference];
		return changed;
	}

	static void Append(String outText, float value) => value.ToString(outText, "R", null);

	/// Chunk keys from the bottom row up, left to right.
	public static void SortedKeys<T>(Dictionary<int64, T> chunks, List<int64> keys)
	{
		keys.Clear();
		for (let entry in chunks)
			keys.Add(entry.key);
		keys.Sort(scope (a, b) =>
			{
				ChunkCoord(a, let ax, let ay);
				ChunkCoord(b, let bx, let by);
				return ay != by ? ay <=> by : ax <=> bx;
			});
	}

	static void RunsText(String outText, TileGridLayer layer)
	{
		let keys = SortedKeys(layer.chunks, .. scope .());
		int32 runX = 0, runY = 0, length = 0;
		uint16 runTile = 0;
		void Flush()
		{
			if (length > 0)
				outText.AppendF("run {} {} {} {}\n", runX, runY, length, runTile);
			length = 0;
		}
		// One row of chunks at a time, so runs come out by y then x and cross chunk edges.
		int end = 0;
		for (int first = 0; first < keys.Count; first = end)
		{
			ChunkCoord(keys[first], ?, let chunkY);
			for (end = first + 1; end < keys.Count; end++)
			{
				ChunkCoord(keys[end], ?, let otherY);
				if (otherY != chunkY) break;
			}
			for (int32 row < ChunkSize)
				for (int i = first; i < end; i++)
				{
					ChunkCoord(keys[i], let chunkX, ?);
					let chunk = layer.chunks[keys[i]];
					for (int32 column < ChunkSize)
					{
						let tile = chunk.cells[row * ChunkSize + column];
						if (tile == 0) continue;
						let x = chunkX * ChunkSize + column, y = chunkY * ChunkSize + row;
						if (length > 0 && y == runY && x == runX + length && tile == runTile)
							length++;
						else
						{
							Flush();
							runX = x; runY = y; length = 1; runTile = tile;
						}
					}
				}
		}
		Flush();
	}

	/// Deterministic: the same grid always gives the same bytes.
	public void ToText(String outText)
	{
		outText.AppendF("ttilemap {} {}\ncell ", FormatMajor, FormatMinor);
		Append(outText, cellSize.x);
		outText.Append(' ');
		Append(outText, cellSize.y);
		outText.Append('\n');
		for (int i < palette.Count)
			outText.AppendF("tile {} \"{}\" {} \"{}\"\n", i + 1, palette[i].set, palette[i].id, palette[i].name);
		for (let layer in layers)
		{
			outText.AppendF("layer \"{}\" sort {} {} visible {} collision {} color", layer.name, layer.sortingLayer, layer.sortingOrder,
				layer.visible ? 1 : 0, layer.collision ? 1 : 0);
			for (let value in float[4](layer.color.r, layer.color.g, layer.color.b, layer.color.a))
			{
				outText.Append(' ');
				Append(outText, value);
			}
			outText.Append('\n');
			RunsText(outText, layer);
		}
		outText.Append("end\n");
	}

	bool ParseInto(StringView text, String error)
	{
		let line = scope SpriteSheet.Line();
		int number = 0, header = 0;
		bool ended = false;
		// Where the current layer's last run stopped: runs ascend by y then x and never overlap.
		int32 lastY = int32.MinValue, nextX = int32.MinValue;
		for (let raw in text.Split('\n'))
		{
			number++;
			if (!line.Split(raw)) { error.AppendF("Tilemap line {}: unterminated text.", number); return false; }
			if (line.tokens.IsEmpty) continue;
			let key = line.Word();
			bool ok = !ended;
			if (header == 0)
			{
				let major = line.Int(), minor = line.Int();
				if (key != "ttilemap" || !line.Done) { error.Append("Not a tilemap: the 'ttilemap' header is missing."); return false; }
				if (major != FormatMajor || minor != FormatMinor)
				{
					error.AppendF("Tilemap format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
					return false;
				}
				header++;
				continue;
			}
			if (header == 1)
			{
				let x = line.Float(), y = line.Float();
				cellSize = .(x, y);
				ok = key == "cell" && line.Done && ValidCellSize(cellSize);
				header++;
			}
			else if (!ok)
			{
			}
			else if (key == "tile")
			{
				let index = line.Int();
				let set = line.Quoted();
				let id = line.UInt();
				let name = line.Quoted();
				// The next reference, naming a tile not listed yet.
				ok = layers.IsEmpty && line.Done && index == palette.Count + 1 && Ref(set, id, name) == index;
			}
			else if (key == "layer")
			{
				let layer = AddLayer(line.Quoted());
				ok = layer != null;
				if (ok)
				{
					line.Expect("sort");
					layer.sortingLayer = line.Int(); layer.sortingOrder = line.Int();
					line.Expect("visible");
					layer.visible = line.Flag();
					line.Expect("collision");
					layer.collision = line.Flag();
					line.Expect("color");
					layer.color.r = line.Float(); layer.color.g = line.Float(); layer.color.b = line.Float(); layer.color.a = line.Float();
					ok = line.Done;
				}
				lastY = int32.MinValue;
				nextX = int32.MinValue;
			}
			else if (key == "run")
			{
				let x = line.Int(), y = line.Int(), length = line.Int(), tile = line.Int();
				ok = !layers.IsEmpty && line.Done && InRange(x, y) && length > 0 && length <= MaxCells - mCells &&
					x + (length - 1) <= MaxCoordinate && tile > 0 && tile <= palette.Count && (y > lastY || (y == lastY && x >= nextX));
				if (ok)
				{
					for (int32 i < length)
						Set(layers.Count - 1, x + i, y, (uint16)tile);
					lastY = y;
					nextX = x + length;
				}
			}
			else if (key == "end")
			{
				ok = line.Done;
				ended = true;
			}
			else
				ok = false;
			if (!ok) { error.AppendF("Tilemap line {} is malformed.", number); return false; }
		}
		if (!ended) { error.Append("The tilemap is incomplete."); return false; }
		return true;
	}

	/// Replaces this grid with the parsed text; on failure nothing changes.
	public bool Parse(StringView text, String error)
	{
		let parsed = scope TileGrid();
		if (!parsed.ParseInto(text, error)) return false;
		cellSize = parsed.cellSize;
		mCells = parsed.mCells;
		Swap!(layers, parsed.layers);
		Swap!(palette, parsed.palette);
		return true;
	}

	/// Loose or packed.
	public bool Load(StringView path, String error)
	{
		let text = scope String();
		if (!(AssetPack.ReadAllText(path, text) case .Ok)) { error.AppendF("Could not read {}.", path); return false; }
		return Parse(text, error);
	}

	public bool Save(StringView path, String error)
	{
		let text = ToText(.. scope .());
		// Never write a file that would not load.
		if (!scope TileGrid().Parse(text, error)) return false;
		if (!AtomicFile.Write(path, text, "tilemap")) { error.AppendF("Could not write {}.", path); return false; }
		SpriteAssets.Invalidate();
		return true;
	}
}
