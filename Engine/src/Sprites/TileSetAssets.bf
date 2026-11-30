using System;
using System.Collections;

namespace Tallow;

/// D9.4: the tile sets a tilemap refers to, loaded on first use (loose or packed) and dropped with the sprite cache
/// (`SpriteAssets.Invalidate`: saving a tile set, sheet or atlas in this process, Assets.Forget and Assets.Clear).
static class TileAssets
{
	class Entry
	{
		public TileSet set ~ delete _;
		public String problem = new .() ~ delete _;
	}

	static Dictionary<String, Entry> sSets = new .() ~ DeleteDictionaryAndKeysAndValues!(_);

	public static void Invalidate()
	{
		for (let entry in sSets) { delete entry.key; delete entry.value; }
		sSets.Clear();
	}

	static Entry FindEntry(StringView path)
	{
		if (sSets.TryGetValueAlt(path, let cached))
			return cached;
		let result = new Entry();
		let set = new TileSet();
		if (set.Load(Assets.ResolvePath(path, .. scope .()), result.problem))
			result.set = set;
		else
			delete set;
		sSets[new String(path)] = result;
		return result;
	}

	/// The tile set at `path` (relative to the project), borrowed until the cache is dropped; null when it cannot be
	/// loaded (`problem` says why).
	public static TileSet Find(StringView path, String problem = null)
	{
		let entry = FindEntry(path);
		problem?.Set(entry.problem);
		return entry.set;
	}

	/// Resolves a saved tile reference. `tile` (borrowed) is null when it cannot be resolved, and its collision applies
	/// whenever it is not null. `source` is invalid when the tile's picture cannot be drawn. The status is the tile's;
	/// `message` (when given) receives every diagnostic, the region's included, and is empty when all is well. Tile 0,
	/// an empty cell, resolves to nothing with status Ok.
	public static SpriteRefStatus Resolve(StringView path, uint32 id, StringView savedName, out Tile tile, out SpriteSource source,
		String message = null)
	{
		tile = null;
		source = default;
		message?.Clear();
		if (id == 0)
			return .Ok;
		let entry = FindEntry(path);
		var status = SpriteRefStatus.Unknown;
		let text = scope String();
		if (entry.set == null)
			text.Set(entry.problem);
		else
		{
			let resolution = scope TileResolution();
			entry.set.Resolve(id, savedName, resolution);
			status = resolution.status;
			tile = resolution.tile;
			text.Set(resolution.message);
		}
		if (!text.IsEmpty)
		{
			let full = scope $"{path}: {text}";
			SpriteAssets.Warn(full);
			message?.Set(full);
		}
		if (tile != null)
		{
			let regionMessage = scope String();
			SpriteAssets.ResolveRegion(TileSet.SheetPath(path, tile.sheet, .. scope .()), tile.regionId, tile.regionName, out source,
				regionMessage);
			if (message != null && !regionMessage.IsEmpty)
			{
				if (!message.IsEmpty) message.Append('\n');
				message.Append(regionMessage);
			}
		}
		return status;
	}

	/// Where a tile's picture goes, in metres from its cell's centre: the cell itself, or the region at its natural
	/// size with its pivot on the centre.
	public static void Quad(Vector2 cellSize, TileDrawMode draw, SpriteSource source, out Vector2 min, out Vector2 size)
	{
		if (draw == .Sprite && source.valid && source.pixelsPerUnit > 0)
		{
			size = .(source.rect.width / source.pixelsPerUnit, source.rect.height / source.pixelsPerUnit);
			min = .(-source.pivot.x * size.x, -source.pivot.y * size.y);
		}
		else
		{
			size = cellSize;
			min = .(-cellSize.x * 0.5f, -cellSize.y * 0.5f);
		}
	}
}
