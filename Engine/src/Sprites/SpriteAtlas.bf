using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.2: sprite atlases. A definition (`.tatlas`, text) names sprite sheets and packing settings; the cooked atlas
/// (`.tatlasc`, binary, beside it) holds the pages and one entry per sheet region, keyed by sheet path and stable
/// region ID. Packing is in `SpriteAtlasPacker.bf`. See docs/2d-suite/evidence/d9/sprite-atlas.md.
enum SpriteAtlasRotation : uint8
{
	/// Every region is stored upright.
	Never,
	/// A region may be stored turned 90 degrees clockwise.
	Allow
}

class SpriteAtlasSettings
{
	public const int32 MinPageSize = 16;
	public const int32 MaxPageSize = 8192;
	public const int32 MaxPadding = 256;
	public const int32 MaxExtrude = 64;
	public const int32 MaxMipLevels = 6;

	/// The largest page side; a power of two. Pages are the smallest power-of-two size that holds their regions.
	public int32 maxSize = 2048;
	/// Clear texels kept between the extruded blocks of two regions.
	public int32 padding = 2;
	/// How far a region's edge texels are repeated outwards.
	public int32 extrude = 1;
	/// Mip levels below the full picture that must not mix neighbouring regions; 0: none.
	public int32 mipLevels;
	public SpriteAtlasRotation rotation = .Never;
	/// Drop the clear surround of regions without a nine-slice border.
	public bool trim;
	/// Trimming: texels with alpha at or below this are clear.
	public int32 alphaThreshold;

	public static bool IsPageSize(int32 size) => size >= MinPageSize && size <= MaxPageSize && (size & (size - 1)) == 0;

	public bool Validate(String error)
	{
		if (!IsPageSize(maxSize)) { error.AppendF("The page size must be a power of two from {} to {}.", MinPageSize, MaxPageSize); return false; }
		if (padding < 0 || padding > MaxPadding) { error.AppendF("Padding must be 0..{}.", MaxPadding); return false; }
		if (extrude < 0 || extrude > MaxExtrude) { error.AppendF("Extrusion must be 0..{}.", MaxExtrude); return false; }
		if (mipLevels < 0 || mipLevels > MaxMipLevels) { error.AppendF("Mip levels must be 0..{}.", MaxMipLevels); return false; }
		if (alphaThreshold < 0 || alphaThreshold > 254) { error.Append("The alpha threshold must be 0..254."); return false; }
		return true;
	}

	public void CopyFrom(SpriteAtlasSettings other)
	{
		maxSize = other.maxSize; padding = other.padding; extrude = other.extrude; mipLevels = other.mipLevels;
		rotation = other.rotation; trim = other.trim; alphaThreshold = other.alphaThreshold;
	}
}

/// The authored side of an atlas: `.tatlas` 1.0.
class SpriteAtlasDefinition
{
	public const int32 FormatMajor = 1;
	public const int32 FormatMinor = 0;
	public const int MaxSheets = 256;

	public SpriteAtlasSettings settings = new .() ~ delete _;
	/// `.tsprites` paths relative to the definition's folder, in ordinal order.
	public List<String> sheets = new .() ~ DeleteContainerAndItems!(_);

	/// Where the cooked atlas of the definition at `definitionPath` is.
	public static void CookedPath(StringView definitionPath, String outPath) => outPath.Append(definitionPath, "c");

	public bool AddSheet(StringView path, String error)
	{
		if (!SpriteSheet.IsValidSource(path)) { error.AppendF("'{}' is not a path inside the atlas's folder.", path); return false; }
		if (sheets.Count >= MaxSheets) { error.Append("The atlas has too many sprite sheets."); return false; }
		int at = 0;
		for (; at < sheets.Count; at++)
		{
			let order = StringView.Compare(sheets[at], path);
			if (order == 0) { error.AppendF("'{}' is already in the atlas.", path); return false; }
			if (order > 0) break;
		}
		sheets.Insert(at, new String(path));
		return true;
	}

	public bool RemoveSheet(StringView path)
	{
		for (int i < sheets.Count)
			if (sheets[i] == path)
			{
				delete sheets[i];
				sheets.RemoveAt(i);
				return true;
			}
		return false;
	}

	/// Deterministic: the same definition always gives the same bytes.
	public void ToText(String outText)
	{
		let s = settings;
		outText.AppendF("tatlas {} {}\nsize {}\npadding {}\nextrude {}\nmips {}\nrotation {}\ntrim {} {}\n", FormatMajor, FormatMinor,
			s.maxSize, s.padding, s.extrude, s.mipLevels, s.rotation == .Allow ? "allow" : "never", s.trim ? 1 : 0, s.alphaThreshold);
		for (let sheet in sheets)
			outText.AppendF("sheet \"{}\"\n", sheet);
	}

	bool ParseInto(StringView text, String error)
	{
		let line = scope SpriteSheet.Line();
		let s = settings;
		int number = 0, header = 0;
		for (let raw in text.Split('\n'))
		{
			number++;
			if (!line.Split(raw)) { error.AppendF("Atlas line {}: unterminated text.", number); return false; }
			if (line.tokens.IsEmpty) continue;
			let key = line.Word();
			bool ok = true;
			switch (header)
			{
			case 0:
				let major = line.Int(), minor = line.Int();
				if (key != "tatlas" || !line.Done) { error.Append("Not a sprite atlas: the 'tatlas' header is missing."); return false; }
				if (major != FormatMajor || minor != FormatMinor)
				{
					error.AppendF("Sprite atlas format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
					return false;
				}
			case 1: s.maxSize = line.Int(); ok = key == "size" && line.Done;
			case 2: s.padding = line.Int(); ok = key == "padding" && line.Done;
			case 3: s.extrude = line.Int(); ok = key == "extrude" && line.Done;
			case 4: s.mipLevels = line.Int(); ok = key == "mips" && line.Done;
			case 5:
				let rotation = line.Word();
				s.rotation = rotation == "allow" ? .Allow : .Never;
				ok = key == "rotation" && line.Done && (rotation == "allow" || rotation == "never");
			case 6:
				s.trim = line.Flag();
				s.alphaThreshold = line.Int();
				ok = key == "trim" && line.Done && s.Validate(error);
			default:
				let path = line.Quoted();
				ok = key == "sheet" && line.Done && AddSheet(path, error);
			}
			header++;
			if (!ok)
			{
				if (!error.IsEmpty) error.Append(' ');
				error.AppendF("Atlas line {} is malformed.", number);
				return false;
			}
		}
		if (header < 7) { error.Append("The sprite atlas is incomplete."); return false; }
		return true;
	}

	/// Replaces this definition with the parsed text; on failure nothing changes.
	public bool Parse(StringView text, String error)
	{
		let parsed = scope SpriteAtlasDefinition();
		if (!parsed.ParseInto(text, error)) return false;
		settings.CopyFrom(parsed.settings);
		Swap!(sheets, parsed.sheets);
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
		if (!scope SpriteAtlasDefinition().Parse(text, error)) return false;
		if (!AtomicFile.Write(path, text, "sprite atlas")) { error.AppendF("Could not write {}.", path); return false; }
		return true;
	}
}

class SpriteAtlasSheet
{
	/// As the definition lists it.
	public String path = new .() ~ delete _;
	public float pixelsPerUnit = 100;
}

class SpriteAtlasPage
{
	public int32 width, height;
	/// RGBA8, top row first.
	public uint8[] pixels ~ delete _;
}

/// Where one region of one sheet is in the atlas.
class SpriteAtlasEntry
{
	/// Index into `SpriteAtlas.sheets`.
	public int32 sheet;
	/// The sheet's stable region ID.
	public uint32 id;
	/// The region's name when the atlas was cooked.
	public String name = new .() ~ delete _;
	public int32 page;
	/// The texels the region occupies in the page, bottom-left origin. Width and height are swapped when rotated.
	public SpriteRect rect;
	/// Stored turned 90 degrees clockwise.
	public bool rotated;
	/// The stored part of the region: offset from the untrimmed region's bottom-left and upright size.
	public SpriteRect trim;
	/// The untrimmed region's size.
	public int32 sourceWidth, sourceHeight;
	/// Normalized in the untrimmed region.
	public Vector2 pivot;
	/// Nine-slice border of the untrimmed region (bordered regions are never trimmed).
	public SpriteBorder border;
	/// The region's pixel hash as cooked.
	public uint64 hash;

	/// The page position (texels, bottom-left origin) of a point of the stored part; s runs right and t up, 0..1.
	public Vector2 PagePoint(float s, float t) => rotated ?
		.(rect.x + t * rect.width, rect.y + (1 - s) * rect.height) :
		.(rect.x + s * rect.width, rect.y + t * rect.height);

	/// The same point relative to the pivot, in texels of the untrimmed region; divide by pixels per unit.
	public Vector2 LocalPoint(float s, float t) =>
		.(trim.x + s * trim.width - pivot.x * sourceWidth, trim.y + t * trim.height - pivot.y * sourceHeight);
}

/// A cooked atlas (`.tatlasc` 1.0). Little endian: "TATL", u16 major, u16 minor, i32 maxSize, padding, extrude,
/// mipLevels, alphaThreshold, u8 rotation, trim, 0, 0; u32 sheetCount {str path, f32 ppu}; u32 pageCount {i32 width,
/// height, u8 deflated, u32 storedBytes, bytes}; u32 entryCount {i32 sheet, u32 id, str name, i32 page, rect[4],
/// u8 rotated, trim[4], i32 sourceWidth, sourceHeight, f32 pivot[2], i32 border[4], u64 hash}; u32 CRC-32 of every
/// earlier byte. str = u32 byte count + UTF-8.
class SpriteAtlas
{
	public const uint16 FormatMajor = 1;
	public const uint16 FormatMinor = 0;
	public const int MaxPages = 256;
	public const int MaxEntries = 16384;
	/// All pages together.
	public const int64 MaxTexels = 1 << 28;

	[CLink] static extern uint8* stbi_zlib_compress(uint8* data, int32 length, int32* outLength, int32 quality);
	[CLink] static extern char8* stbi_zlib_decode_malloc_guesssize_headerflag(char8* buffer, int32 length, int32 initialSize, int32* outLength, int32 parseHeader);
	[CLink] static extern void tn_pack_free(void* data);

	public SpriteAtlasSettings settings = new .() ~ delete _;
	/// In ordinal path order.
	public List<SpriteAtlasSheet> sheets = new .() ~ DeleteContainerAndItems!(_);
	public List<SpriteAtlasPage> pages = new .() ~ DeleteContainerAndItems!(_);
	/// In (sheet, region ID) order.
	public List<SpriteAtlasEntry> entries = new .() ~ DeleteContainerAndItems!(_);

	public int SheetIndex(StringView path)
	{
		for (int i < sheets.Count)
			if (sheets[i].path == path) return i;
		return -1;
	}

	public SpriteAtlasEntry Find(int sheet, uint32 id)
	{
		int low = 0, high = entries.Count - 1;
		while (low <= high)
		{
			let middle = (low + high) / 2;
			let entry = entries[middle];
			if (entry.sheet == sheet && entry.id == id) return entry;
			if (entry.sheet < sheet || (entry.sheet == sheet && entry.id < id)) low = middle + 1; else high = middle - 1;
		}
		return null;
	}

	/// Null when the sheet or region is not in the atlas; `SpriteSheet.Resolve` says why.
	public SpriteAtlasEntry Find(StringView sheet, uint32 id)
	{
		let index = SheetIndex(sheet);
		return index < 0 ? null : Find(index, id);
	}

	public static void Put8(List<uint8> data, uint8 v) => data.Add(v);
	public static void Put16(List<uint8> data, uint16 v) { data.Add((uint8)v); data.Add((uint8)(v >> 8)); }
	public static void Put32(List<uint8> data, uint32 v) { for (int i < 4) data.Add((uint8)(v >> (i * 8))); }
	public static void PutI(List<uint8> data, int32 v) => Put32(data, (uint32)v);
	public static void Put64(List<uint8> data, uint64 v) { for (int i < 8) data.Add((uint8)(v >> (i * 8))); }
	public static void PutF(List<uint8> data, float v) { var v; Put32(data, *(uint32*)&v); }
	public static void PutStr(List<uint8> data, StringView s) { Put32(data, (uint32)s.Length); data.AddRange(Span<uint8>((uint8*)s.Ptr, s.Length)); }
	static void PutRect(List<uint8> data, SpriteRect r) { PutI(data, r.x); PutI(data, r.y); PutI(data, r.width); PutI(data, r.height); }

	/// Appends the cooked bytes. Deterministic: the same atlas always gives the same bytes.
	public void Serialize(List<uint8> data)
	{
		let start = data.Count;
		data.AddRange(Span<uint8>((uint8*)"TATL", 4));
		Put16(data, FormatMajor);
		Put16(data, FormatMinor);
		let s = settings;
		PutI(data, s.maxSize); PutI(data, s.padding); PutI(data, s.extrude); PutI(data, s.mipLevels); PutI(data, s.alphaThreshold);
		Put8(data, (uint8)s.rotation); Put8(data, s.trim ? 1 : 0); Put16(data, 0);
		Put32(data, (uint32)sheets.Count);
		for (let sheet in sheets)
		{
			PutStr(data, sheet.path);
			PutF(data, sheet.pixelsPerUnit);
		}
		Put32(data, (uint32)pages.Count);
		for (let page in pages)
		{
			PutI(data, page.width);
			PutI(data, page.height);
			int32 length = 0;
			let packed = stbi_zlib_compress(page.pixels.Ptr, (int32)page.pixels.Count, &length, 6);
			let deflated = packed != null && length < page.pixels.Count;
			Put8(data, deflated ? 1 : 0);
			Put32(data, (uint32)(deflated ? length : page.pixels.Count));
			data.AddRange(deflated ? Span<uint8>(packed, length) : Span<uint8>(page.pixels));
			if (packed != null) tn_pack_free(packed);
		}
		Put32(data, (uint32)entries.Count);
		for (let e in entries)
		{
			PutI(data, e.sheet);
			Put32(data, e.id);
			PutStr(data, e.name);
			PutI(data, e.page);
			PutRect(data, e.rect);
			Put8(data, e.rotated ? 1 : 0);
			PutRect(data, e.trim);
			PutI(data, e.sourceWidth); PutI(data, e.sourceHeight);
			PutF(data, e.pivot.x); PutF(data, e.pivot.y);
			PutI(data, e.border.left); PutI(data, e.border.bottom); PutI(data, e.border.right); PutI(data, e.border.top);
			Put64(data, e.hash);
		}
		Put32(data, PackFile.Crc32(.(data.Ptr + start, data.Count - start)));
	}

	public struct Reader
	{
		public Span<uint8> data;
		public int at;
		public bool bad;

		public Span<uint8> Bytes(int count) mut
		{
			if (bad || count < 0 || count > data.Length - at) { bad = true; return default; }
			let result = Span<uint8>(data.Ptr + at, count);
			at += count;
			return result;
		}

		uint64 Number(int size) mut
		{
			let bytes = Bytes(size);
			uint64 value = 0;
			for (int i < bytes.Length) value |= (uint64)bytes[i] << (i * 8);
			return value;
		}

		public uint8 U8() mut => (uint8)Number(1);
		public uint16 U16() mut => (uint16)Number(2);
		public uint32 U32() mut => (uint32)Number(4);
		public int32 I32() mut => (int32)(uint32)Number(4);
		public uint64 U64() mut => Number(8);

		public float F() mut
		{
			var raw = U32();
			let value = *(float*)&raw;
			if (!value.IsFinite) bad = true;
			return value;
		}

		public StringView Str(int max) mut
		{
			let length = U32();
			if (length > (uint32)max) { bad = true; return default; }
			let bytes = Bytes((int)length);
			return .((char8*)bytes.Ptr, bytes.Length);
		}

		public SpriteRect Rect() mut
		{
			let x = I32(), y = I32(), width = I32(), height = I32();
			return .(x, y, width, height);
		}
	}

	bool ParseInto(Span<uint8> data, String error)
	{
		if (data.Length < 12 || StringView((char8*)data.Ptr, 4) != "TATL") { error.Append("Not a cooked sprite atlas."); return false; }
		Reader r = .() { data = .(data.Ptr, data.Length - 4), at = 4 };
		let major = r.U16(), minor = r.U16();
		if (major != FormatMajor || minor != FormatMinor)
		{
			error.AppendF("Cooked atlas format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
			return false;
		}
		Reader tail = .() { data = data, at = data.Length - 4 };
		if (tail.U32() != PackFile.Crc32(.(data.Ptr, data.Length - 4))) { error.Append("The cooked atlas is damaged (checksum)."); return false; }

		bool Damaged() { error.Append("The cooked atlas is malformed."); return false; }
		let s = settings;
		s.maxSize = r.I32(); s.padding = r.I32(); s.extrude = r.I32(); s.mipLevels = r.I32(); s.alphaThreshold = r.I32();
		let rotation = r.U8(), trimmed = r.U8();
		if (r.U16() != 0 || rotation > 1 || trimmed > 1) return Damaged();
		s.rotation = (.)rotation;
		s.trim = trimmed == 1;
		if (r.bad || !s.Validate(scope .())) return Damaged();

		let sheetCount = r.U32();
		if (r.bad || sheetCount > SpriteAtlasDefinition.MaxSheets) return Damaged();
		for (uint32 i < sheetCount)
		{
			let sheet = new SpriteAtlasSheet();
			sheets.Add(sheet);
			sheet.path.Set(r.Str(1024));
			sheet.pixelsPerUnit = r.F();
			if (r.bad || !SpriteSheet.IsValidSource(sheet.path) || sheet.pixelsPerUnit <= 0 ||
				(i > 0 && StringView.Compare(sheets[(int)i - 1].path, sheet.path) >= 0))
				return Damaged();
		}

		let pageCount = r.U32();
		if (r.bad || pageCount > MaxPages) return Damaged();
		int64 texels = 0;
		for (uint32 i < pageCount)
		{
			let page = new SpriteAtlasPage();
			pages.Add(page);
			page.width = r.I32(); page.height = r.I32();
			let deflated = r.U8();
			let storedBytes = r.U32();
			if (r.bad || deflated > 1 || !SpriteAtlasSettings.IsPageSize(page.width) || !SpriteAtlasSettings.IsPageSize(page.height) ||
				page.width > s.maxSize || page.height > s.maxSize || storedBytes > int32.MaxValue)
				return Damaged();
			texels += (int64)page.width * page.height;
			let stored = r.Bytes((int)storedBytes);
			let size = (int)page.width * page.height * 4;
			if (r.bad || texels > MaxTexels || (deflated == 0 && stored.Length != size)) return Damaged();
			if (deflated == 0)
			{
				page.pixels = new uint8[size];
				stored.CopyTo(page.pixels);
				continue;
			}
			int32 length = 0;
			let plain = stbi_zlib_decode_malloc_guesssize_headerflag((char8*)stored.Ptr, (int32)stored.Length, (int32)size + 16, &length, 1);
			if (plain == null) return Damaged();
			defer tn_pack_free(plain);
			if (length != size) return Damaged();
			page.pixels = new uint8[size];
			Internal.MemCpy(page.pixels.Ptr, plain, size);
		}

		let entryCount = r.U32();
		if (r.bad || entryCount > MaxEntries) return Damaged();
		for (uint32 i < entryCount)
		{
			let e = new SpriteAtlasEntry();
			entries.Add(e);
			e.sheet = r.I32();
			e.id = r.U32();
			e.name.Set(r.Str(SpriteSheet.MaxNameLength));
			e.page = r.I32();
			e.rect = r.Rect();
			let rotated = r.U8();
			e.rotated = rotated == 1;
			e.trim = r.Rect();
			e.sourceWidth = r.I32(); e.sourceHeight = r.I32();
			e.pivot.x = r.F(); e.pivot.y = r.F();
			e.border.left = r.I32(); e.border.bottom = r.I32(); e.border.right = r.I32(); e.border.top = r.I32();
			e.hash = r.U64();
			if (r.bad || rotated > 1 || e.sheet < 0 || e.sheet >= sheets.Count || e.id == 0 || !SpriteSheet.IsValidName(e.name) ||
				e.page < 0 || e.page >= pages.Count || !e.rect.Inside(pages[e.page].width, pages[e.page].height) ||
				e.sourceWidth <= 0 || e.sourceHeight <= 0 || e.sourceWidth > SpriteSheet.MaxImageSize || e.sourceHeight > SpriteSheet.MaxImageSize ||
				!e.trim.Inside(e.sourceWidth, e.sourceHeight) || e.rect.width != (e.rotated ? e.trim.height : e.trim.width) ||
				e.rect.height != (e.rotated ? e.trim.width : e.trim.height) || !e.border.Fits(e.sourceWidth, e.sourceHeight))
				return Damaged();
			if (i > 0)
			{
				let before = entries[(int)i - 1];
				if (before.sheet > e.sheet || (before.sheet == e.sheet && before.id >= e.id)) return Damaged();
			}
		}
		if (r.bad || r.at != r.data.Length) return Damaged();
		return true;
	}

	/// Replaces this atlas with the parsed bytes; on failure nothing changes.
	public bool Parse(Span<uint8> data, String error)
	{
		let parsed = scope SpriteAtlas();
		if (!parsed.ParseInto(data, error)) return false;
		settings.CopyFrom(parsed.settings);
		Swap!(sheets, parsed.sheets);
		Swap!(pages, parsed.pages);
		Swap!(entries, parsed.entries);
		return true;
	}

	/// Loads a cooked atlas, loose or packed.
	public bool Load(StringView path, String error)
	{
		let data = scope List<uint8>();
		if (!(AssetPack.ReadAll(path, data) case .Ok)) { error.AppendF("Could not read {}.", path); return false; }
		return Parse(data, error);
	}

	public bool Save(StringView path, String error)
	{
		let data = scope List<uint8>();
		Serialize(data);
		// Never write a file that would not load.
		if (!scope SpriteAtlas().Parse(data, error)) return false;
		// An unchanged cook leaves the file alone (an export's staged file is a hard link to the project's).
		let existing = scope List<uint8>();
		if (File.ReadAll(path, existing) case .Ok && existing.Count == data.Count &&
			Internal.MemCmp(existing.Ptr, data.Ptr, data.Count) == 0)
			return true;
		if (!AtomicFile.Write(path, .((char8*)data.Ptr, data.Count), "cooked sprite atlas"))
		{
			error.AppendF("Could not write {}.", path);
			return false;
		}
		SpriteAssets.Invalidate();
		return true;
	}
}
