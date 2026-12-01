using System;
using System.IO;
using System.Collections;
using Bgfx;

namespace Tallow;

/// How a Sprite Renderer's sheet region fills its quad.
enum SpriteDrawMode
{
	/// The whole region stretched over the quad.
	Simple,
	/// Nine-slice: the sheet region's border keeps its natural size and the middle stretches.
	Sliced
}

/// What a renderer's sheet reference resolved to. Values only, so it outlives the cached assets.
struct SpriteSource
{
	/// A region can be drawn.
	public bool valid;
	/// Texels, bottom-left origin, in the picture.
	public SpriteRect rect;
	public int32 imageWidth, imageHeight;
	public Vector2 pivot;
	public SpriteBorder border;
	public float pixelsPerUnit;
	public uint32 id;
}

/// One rectangle of a sheet sprite: local positions before Transform and, per corner, texture coordinates.
/// Corners run bottom-left, bottom-right, top-right, top-left of the unflipped picture.
struct SpritePiece
{
	public Vector2[4] position;
	public Vector2[4] uv;
}

/// D9.3: the sheets and cooked atlases sprites refer to, loaded on first use (loose or packed). Saving a sheet or
/// atlas in this process drops the cache; Assets.Forget and Assets.Clear do too.
///
/// A renderer with a Sheet takes its picture, rectangle, pivot, nine-slice border and pixels per unit from the sheet
/// region; its own Texture, Region, Source Size, Pivot and Pixels Per Unit are not used. The region is found by its
/// stable ID (by Region Name only while the ID is 0). A reference that cannot be resolved is not drawn. See
/// docs/2d-suite/evidence/d9/sprite-reference.md.
static class SpriteAssets
{
	class Sheet
	{
		public SpriteSheet sheet ~ delete _;
		/// The source picture, as Assets names it.
		public String picture = new .() ~ delete _;
		public String problem = new .() ~ delete _;
	}

	class Atlas
	{
		public SpriteAtlas atlas ~ delete _;
		/// The definition's folder, with a trailing '/' unless empty.
		public String folder = new .() ~ delete _;
		public String problem = new .() ~ delete _;
		/// One texture name a page.
		public List<String> pageNames = new .() ~ DeleteContainerAndItems!(_);
	}

	static Dictionary<String, Sheet> sSheets = new .() ~ DeleteDictionaryAndKeysAndValues!(_);
	static Dictionary<String, Atlas> sAtlases = new .() ~ DeleteDictionaryAndKeysAndValues!(_);
	static HashSet<String> sWarned = new .() ~ DeleteContainerAndItems!(_);

	/// Warnings logged since the last Invalidate (each message once).
	public static int WarningCount => sWarned.Count;
	/// Counts Invalidate calls, so holders of borrowed or derived asset data know to rebuild it.
	public static int Revision { get; private set; }

	/// Drops every cached sheet and atlas, and the atlas page textures.
	public static void Invalidate()
	{
		Revision++;
		let pages = scope List<String>();
		defer { ClearAndDeleteItems!(pages); }
		for (let entry in sAtlases)
			for (let name in entry.value.pageNames)
				pages.Add(new String(name));
		for (let entry in sSheets) { delete entry.key; delete entry.value; }
		sSheets.Clear();
		for (let entry in sAtlases) { delete entry.key; delete entry.value; }
		sAtlases.Clear();
		ClearAndDeleteItems!(sWarned);
		TileAssets.Invalidate();
		Animation2DClip.Invalidate();
		Rig2D.Invalidate();
		for (let name in pages)
			Assets.RemoveTexture(name);
	}

	/// Logs a sprite or tile asset warning once until the cache is dropped.
	public static void Warn(StringView message)
	{
		if (sWarned.ContainsAlt(message))
			return;
		sWarned.Add(new String(message));
		Log.Warning(message);
	}

	static Sheet FindSheet(StringView path)
	{
		if (sSheets.TryGetValueAlt(path, let cached))
			return cached;
		let result = new Sheet();
		let sheet = new SpriteSheet();
		if (sheet.Load(Assets.ResolvePath(path, .. scope .()), result.problem))
		{
			result.sheet = sheet;
			sheet.SourcePath(path, result.picture);
		}
		else
			delete sheet;
		sSheets[new String(path)] = result;
		return result;
	}

	/// Resolves a renderer's sheet reference. The status says how the saved ID and name stand; `message` (when given)
	/// receives the diagnostic, empty for Ok. An invalid source with status Unknown also covers a missing or damaged
	/// sheet.
	public static SpriteRefStatus Resolve(SpriteRendererData data, out SpriteSource source, String message = null)
	{
		source = default;
		message?.Clear();
		if (data.sheet.IsEmpty)
			return .Ok;
		let status = ResolveRegion(data.sheet, data.regionId > 0 ? (uint32)data.regionId : 0, data.regionName, out source, message);
		if (data.overridePivot && source.valid)
			source.pivot = data.pivot;
		return status;
	}

	/// The same resolution for any saved region reference: the sheet (relative to the project), the region ID (0: look
	/// up by name) and the name it had.
	public static SpriteRefStatus ResolveRegion(StringView path, uint32 regionId, StringView regionName, out SpriteSource source,
		String message = null)
	{
		source = default;
		message?.Clear();
		let cached = FindSheet(path);
		let text = scope String();
		let sheet = cached.sheet;
		var status = SpriteRefStatus.Unknown;
		if (sheet == null)
			text.Set(cached.problem);
		else
		{
			var id = regionId;
			if (id == 0)
				if (let named = sheet.FindName(regionName))
					id = named.id;
			let resolution = scope SpriteResolution();
			sheet.Resolve(id, regionName, resolution);
			status = resolution.status;
			text.Set(resolution.message);
			let region = resolution.region;
			if (region != null)
			{
				if (region.rect.Inside(sheet.width, sheet.height) && region.border.Fits(region.rect.width, region.rect.height))
				{
					source.valid = true;
					source.rect = region.rect;
					source.imageWidth = sheet.width;
					source.imageHeight = sheet.height;
					source.pivot = region.pivot;
					source.border = region.border;
					source.pixelsPerUnit = sheet.pixelsPerUnit;
					source.id = region.id;
				}
				else
				{
					if (!text.IsEmpty) text.Append(' ');
					text.AppendF("Sprite region {} '{}' does not fit its picture; reimport or edit the sheet.", region.id, region.name);
				}
			}
		}
		if (!text.IsEmpty)
		{
			let full = scope $"{path}: {text}";
			Warn(full);
			message?.Set(full);
		}
		return status;
	}

	/// The source picture of a resolved sheet reference, as Assets names it.
	public static void PicturePath(StringView sheet, String outPath)
	{
		if (FindSheet(sheet).sheet != null)
			outPath.Append(FindSheet(sheet).picture);
	}

	static Atlas FindAtlas(StringView path)
	{
		if (sAtlases.TryGetValueAlt(path, let cached))
			return cached;
		let result = new Atlas();
		let slash = path.LastIndexOf('/');
		if (slash >= 0)
			result.folder.Append(path.Substring(0, slash + 1));
		let cooked = SpriteAtlasDefinition.CookedPath(path, .. scope .());
		let atlas = new SpriteAtlas();
		if (atlas.Load(Assets.ResolvePath(cooked, .. scope .()), result.problem))
		{
			result.atlas = atlas;
			for (int i < atlas.pages.Count)
				result.pageNames.Add(new $"{cooked}#page{i}");
		}
		else
			delete atlas;
		sAtlases[new String(path)] = result;
		return result;
	}

	/// A page's texture, made on first use. Its CPU pixels are dropped once uploaded; the atlas is read again if the
	/// texture has been released since.
	static bgfx.TextureHandle PageTexture(StringView atlasPath, Atlas cached, int32 index)
	{
		let name = cached.pageNames[index];
		if (Assets.HasTexture(name))
			return Assets.GetTexture(name);
		let page = cached.atlas.pages[index];
		if (page.pixels == null)
		{
			let fresh = scope SpriteAtlas();
			let cooked = SpriteAtlasDefinition.CookedPath(atlasPath, .. scope .());
			if (!fresh.Load(Assets.ResolvePath(cooked, .. scope .()), scope .()) || index >= fresh.pages.Count ||
				fresh.pages[index].width != page.width || fresh.pages[index].height != page.height)
				return .() { idx = uint16.MaxValue };
			Swap!(page.pixels, fresh.pages[index].pixels);
		}
		// A full mip chain only when the atlas was packed to keep mip levels apart.
		let texture = Assets.AddTexture(name, page.pixels.Ptr, page.width, page.height, .Color, cached.atlas.settings.mipLevels > 0);
		if (Assets.HasTexture(name))
			DeleteAndNullify!(page.pixels);
		return texture;
	}

	/// The cooked entry that holds exactly the sheet's current region, or null (with a warning) to draw from the source
	/// picture instead: no cooked atlas, a region it does not hold, or one cut or edited since it was cooked.
	/// `texture` is the entry's page (white with no graphics device).
	public static SpriteAtlasEntry AtlasEntry(StringView atlasPath, StringView sheetPath, uint32 id,
		out bgfx.TextureHandle texture, out Vector2 pageSize)
	{
		texture = Gfx.WhiteTexture;
		pageSize = .Zero;
		let cached = FindAtlas(atlasPath);
		if (cached.atlas == null)
		{
			Warn(scope $"{atlasPath}: {cached.problem} Cook the atlas; the sprite draws from its sheet picture.");
			return null;
		}
		let sheet = FindSheet(sheetPath).sheet;
		let region = sheet?.Find(id);
		if (region == null)
			return null;
		SpriteAtlasEntry entry = null;
		if (sheetPath.StartsWith(cached.folder))
			entry = cached.atlas.Find(sheetPath.Substring(cached.folder.Length), id);
		if (entry == null)
		{
			Warn(scope $"{atlasPath} does not hold region {id} '{region.name}' of {sheetPath}; the sprite draws from its sheet picture.");
			return null;
		}
		if (entry.sourceWidth != region.rect.width || entry.sourceHeight != region.rect.height || region.hash == 0 || entry.hash != region.hash)
		{
			Warn(scope $"{atlasPath} is older than region {id} '{region.name}' of {sheetPath}; recook it. The sprite draws from its sheet picture.");
			return null;
		}
		let page = cached.atlas.pages[entry.page];
		if (Gfx.Initialized)
		{
			texture = PageTexture(atlasPath, cached, entry.page);
			if (!texture.Valid)
				return null;
		}
		pageSize = .(page.width, page.height);
		return entry;
	}
}

/// Builds a sheet sprite's rectangles: nine-slice cuts, atlas rotation and trim, and flips.
static class SpritePieces
{
	/// The cuts along one axis, in region texels and in local metres from the quad's low edge. Returns the cut count.
	static int Cuts(int32 texels, int32 low, int32 high, float size, float pixelsPerUnit, bool sliced,
		ref float[4] source, ref float[4] local)
	{
		if (!sliced || (low == 0 && high == 0))
		{
			source = .(0, texels, 0, 0);
			local = .(0, size, 0, 0);
			return 2;
		}
		var first = low / pixelsPerUnit;
		var last = high / pixelsPerUnit;
		// A quad narrower than its borders squeezes them in proportion and leaves no middle.
		var middle = size - last;
		if (first + last >= size)
		{
			first *= size / (first + last);
			// Exactly equal, so no sliver of a middle is left over.
			middle = first;
		}
		source = .(0, low, texels - high, texels);
		local = .(0, first, middle, size);
		return 4;
	}

	/// Appends the rectangles of a resolved sprite drawn `size` metres large. `entry` is the atlas entry drawn from
	/// (with its page size), or null to draw from the sheet picture.
	public static void Build(SpriteRendererData data, SpriteSource source, Vector2 size, SpriteAtlasEntry entry,
		Vector2 pageSize, List<SpritePiece> pieces)
	{
		let width = source.rect.width, height = source.rect.height;
		let sliced = data.drawMode == .Sliced;
		float[4] sx = default, lx = default, sy = default, ly = default;
		let columns = Cuts(width, source.border.left, source.border.right, size.x, source.pixelsPerUnit, sliced, ref sx, ref lx);
		let rows = Cuts(height, source.border.bottom, source.border.top, size.y, source.pixelsPerUnit, sliced, ref sy, ref ly);
		// The stored part of the region: all of it in the sheet picture, the trimmed box in an atlas.
		let stored = entry != null ? entry.trim : SpriteRect(0, 0, width, height);
		let origin = Vector2(-source.pivot.x * size.x, -source.pivot.y * size.y);
		for (int row = 0; row + 1 < rows; row++)
			for (int column = 0; column + 1 < columns; column++)
			{
				let u0 = Math.Max(sx[column], (float)stored.x), u1 = Math.Min(sx[column + 1], (float)(stored.x + stored.width));
				let v0 = Math.Max(sy[row], (float)stored.y), v1 = Math.Min(sy[row + 1], (float)(stored.y + stored.height));
				if (u1 <= u0 || v1 <= v0)
					continue;
				float Local(float t, float a, float b, float from, float to) => b > a ? from + (t - a) / (b - a) * (to - from) : from;
				var x0 = Local(u0, sx[column], sx[column + 1], lx[column], lx[column + 1]);
				var x1 = Local(u1, sx[column], sx[column + 1], lx[column], lx[column + 1]);
				var y0 = Local(v0, sy[row], sy[row + 1], ly[row], ly[row + 1]);
				var y1 = Local(v1, sy[row], sy[row + 1], ly[row], ly[row + 1]);
				// A squeezed-away middle has no area.
				if (x1 <= x0 || y1 <= y0)
					continue;
				// Flips mirror the picture inside the quad; the quad and pivot stay.
				if (data.flipX) { x0 = size.x - x0; x1 = size.x - x1; }
				if (data.flipY) { y0 = size.y - y0; y1 = size.y - y1; }
				x0 += origin.x; x1 += origin.x; y0 += origin.y; y1 += origin.y;
				Vector2 Uv(float u, float v)
				{
					if (entry != null)
					{
						let point = entry.PagePoint((u - stored.x) / stored.width, (v - stored.y) / stored.height);
						return .(point.x / pageSize.x, 1.0f - point.y / pageSize.y);
					}
					return .((source.rect.x + u) / source.imageWidth, 1.0f - (source.rect.y + v) / source.imageHeight);
				}
				SpritePiece piece;
				piece.position = .(.(x0, y0), .(x1, y0), .(x1, y1), .(x0, y1));
				piece.uv = .(Uv(u0, v0), Uv(u1, v0), Uv(u1, v1), Uv(u0, v1));
				pieces.Add(piece);
			}
	}
}
