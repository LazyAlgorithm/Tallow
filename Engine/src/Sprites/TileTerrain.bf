using System;
using System.Collections;

namespace Tallow;

/// D9b: which neighbours an auto-tiling terrain looks at.
enum TileTerrainMode : uint8
{
	/// The four edge neighbours: 16 masks.
	Edges,
	/// All eight; a corner counts only when both edges beside it do: 47 masks.
	Blob
}

/// The bits of a neighbour mask, clockwise from the cell above (+Y).
static class TileNeighbors
{
	public const uint8 N = 1, NE = 2, E = 4, SE = 8, S = 16, SW = 32, W = 64, NW = 128;
	public const uint8 EdgeBits = N | E | S | W;
	/// Cell offsets in bit order.
	public static readonly (int32 x, int32 y)[8] Offsets = .((0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0), (-1, 1));

	/// The mask a terrain of this mode tells apart.
	public static uint8 Normalize(TileTerrainMode mode, uint8 mask)
	{
		uint8 result = mask & EdgeBits;
		if (mode == .Edges) return result;
		if ((mask & NE) != 0 && (mask & N) != 0 && (mask & E) != 0) result |= NE;
		if ((mask & SE) != 0 && (mask & S) != 0 && (mask & E) != 0) result |= SE;
		if ((mask & SW) != 0 && (mask & S) != 0 && (mask & W) != 0) result |= SW;
		if ((mask & NW) != 0 && (mask & N) != 0 && (mask & W) != 0) result |= NW;
		return result;
	}

	/// Every mask of a mode, ascending.
	public static void Masks(TileTerrainMode mode, List<uint8> outMasks)
	{
		outMasks.Clear();
		for (int mask < 256)
			if (Normalize(mode, (uint8)mask) == (uint8)mask)
				outMasks.Add((uint8)mask);
	}
}

struct TileRule : this(uint8 mask, uint32 tile)
{
}

/// A named group of tiles of one tile set that pick each other by their neighbours: the tile used for a cell is the rule
/// whose mask matches the neighbouring cells of the same terrain. A tile belongs to at most one terrain.
class TileTerrain
{
	public const int MaxTerrains = 64;

	public String name = new .() ~ delete _;
	public TileTerrainMode mode = .Edges;
	/// Ascending by mask, one per mask.
	public List<TileRule> rules = new .() ~ delete _;

	/// The index of the mask's rule, or -1.
	public int IndexOf(uint8 mask)
	{
		for (int i < rules.Count)
			if (rules[i].mask == mask)
				return i;
		return -1;
	}

	public void Set(uint8 mask, uint32 tile)
	{
		int at = 0;
		while (at < rules.Count && rules[at].mask < mask) at++;
		if (at < rules.Count && rules[at].mask == mask)
			rules[at] = .(mask, tile);
		else
			rules.Insert(at, TileRule(mask, tile));
	}

	static int Bits(uint8 value)
	{
		int count = 0;
		for (int i < 8)
			count += (value >> i) & 1;
		return count;
	}

	/// The tile ID for a normalized mask: its own rule, else the nearest one (fewest differing edges, then corners,
	/// then the lower mask). `usable` skips rules whose tile cannot be placed. 0 when there is none.
	public uint32 Pick(uint8 mask, delegate bool(uint32) usable = null)
	{
		uint32 best = 0;
		int bestCost = int.MaxValue;
		for (let rule in rules)
		{
			let difference = (uint8)(rule.mask ^ mask);
			let cost = Bits(difference & TileNeighbors.EdgeBits) * 16 + Bits(difference & (uint8)~TileNeighbors.EdgeBits);
			if (cost < bestCost && (usable == null || usable(rule.tile)))
			{
				best = rule.tile;
				bestCost = cost;
			}
		}
		return best;
	}
}

extension TileSet
{
	public TileTerrain FindTerrain(StringView name)
	{
		for (let terrain in terrains)
			if (terrain.name == name) return terrain;
		return null;
	}

	/// The tile a record stands for now: itself, or what a removed one redirects to; null when unresolved.
	public Tile Live(uint32 id) => Find(id) ?? (FindRetired(id) != null ? Follow(id) : null);

	/// The terrain a live tile belongs to (through redirects), or null.
	public TileTerrain TerrainOf(uint32 id)
	{
		let tile = Live(id);
		if (tile == null) return null;
		for (let terrain in terrains)
			for (let rule in terrain.rules)
				if (Live(rule.tile) == tile)
					return terrain;
		return null;
	}

	TileTerrain RequireTerrain(StringView name, String error)
	{
		let terrain = FindTerrain(name);
		if (terrain == null) error.AppendF("There is no terrain '{}'.", name);
		return terrain;
	}

	public bool AddTerrain(StringView name, TileTerrainMode mode, String error)
	{
		if (!SpriteSheet.IsValidName(name)) { error.AppendF("'{}' is not a usable terrain name.", name); return false; }
		if (FindTerrain(name) != null) { error.AppendF("There is already a terrain '{}'.", name); return false; }
		if (terrains.Count >= TileTerrain.MaxTerrains) { error.AppendF("A tile set holds at most {} terrains.", TileTerrain.MaxTerrains); return false; }
		let terrain = new TileTerrain();
		terrain.name.Set(name);
		terrain.mode = mode;
		terrains.Add(terrain);
		return true;
	}

	public bool RemoveTerrain(StringView name, String error)
	{
		let terrain = RequireTerrain(name, error);
		if (terrain == null) return false;
		terrains.Remove(terrain);
		delete terrain;
		return true;
	}

	/// Uses a tile where the neighbours of its terrain are exactly `mask`.
	public bool SetRule(StringView name, uint8 mask, uint32 tile, String error)
	{
		let terrain = RequireTerrain(name, error);
		if (terrain == null) return false;
		if (TileNeighbors.Normalize(terrain.mode, mask) != mask)
		{
			error.AppendF("Mask {} cannot occur in {} terrain.", mask, terrain.mode == .Edges ? "an edges" : "a blob");
			return false;
		}
		if (Find(tile) == null) { error.AppendF("There is no tile {}.", tile); return false; }
		let other = TerrainOf(tile);
		if (other != null && other != terrain)
		{
			error.AppendF("Tile {} already belongs to the terrain '{}'.", tile, other.name);
			return false;
		}
		terrain.Set(mask, tile);
		return true;
	}

	public bool ClearRule(StringView name, uint8 mask, String error)
	{
		let terrain = RequireTerrain(name, error);
		if (terrain == null) return false;
		let at = terrain.IndexOf(mask);
		if (at < 0) { error.AppendF("Terrain '{}' has no rule for mask {}.", name, mask); return false; }
		terrain.rules.RemoveAt(at);
		return true;
	}
}
