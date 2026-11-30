using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.1: a sprite sheet asset (`.tsprites`): the named regions cut from one picture, with stable IDs, pivots,
/// nine-slice borders and frame animation metadata. See docs/2d-suite/evidence/d9/sprite-sheet.md.
///
/// Region IDs are per sheet, start at 1 and are never reused. A region that goes away is kept as a retired record, so
/// a saved reference to it can say what is missing and be redirected (`Remap`). Slicing is in `SpriteSlicer.bf`.
enum SpriteSliceMode : uint8 { Manual, Grid, Auto }

/// A region in source texels: x, y is its bottom-left texel (the convention of `SpriteRendererData.region`);
/// `ImageRect` is the top-row-first form the pixels use.
struct SpriteRect : IEquatable<SpriteRect>
{
	public int32 x, y, width, height;
	public this(int32 x, int32 y, int32 width, int32 height) { this.x = x; this.y = y; this.width = width; this.height = height; }
	public bool Equals(SpriteRect other) => x == other.x && y == other.y && width == other.width && height == other.height;
	public static bool operator==(SpriteRect a, SpriteRect b) => a.Equals(b);
	public bool Inside(int32 imageWidth, int32 imageHeight) =>
		x >= 0 && y >= 0 && width > 0 && height > 0 && (int64)x + width <= imageWidth && (int64)y + height <= imageHeight;
	public ImageRect ToImage(int32 imageHeight) => .(x, imageHeight - y - height, width, height);
	public static SpriteRect FromImage(ImageRect rect, int32 imageHeight) => .(rect.x, imageHeight - rect.y - rect.height, rect.width, rect.height);
}

/// Nine-slice border widths in texels, measured inwards from each edge of the region. All zero: not sliced.
struct SpriteBorder : IEquatable<SpriteBorder>
{
	public int32 left, bottom, right, top;
	public this(int32 left, int32 bottom, int32 right, int32 top) { this.left = left; this.bottom = bottom; this.right = right; this.top = top; }
	public bool Equals(SpriteBorder other) => left == other.left && bottom == other.bottom && right == other.right && top == other.top;
	public bool IsZero => left == 0 && bottom == 0 && right == 0 && top == 0;
	public bool Fits(int32 width, int32 height) =>
		left >= 0 && bottom >= 0 && right >= 0 && top >= 0 && (int64)left + right <= width && (int64)bottom + top <= height;
}

class SpriteRegion
{
	public uint32 id;
	public String name = new .() ~ delete _;
	public SpriteRect rect;
	/// Normalized, origin bottom-left; outside [0, 1] is allowed.
	public Vector2 pivot = .(0.5f, 0.5f);
	public SpriteBorder border;
	/// Added or re-cut by hand: reslicing never moves or removes it.
	public bool manual;
	/// Hash of the region's pixels at the last import (0: not imported since the region was cut).
	public uint64 hash;
	/// Retired regions only: the ID that replaces this one (0: none chosen).
	public uint32 redirect;
}

struct SpriteClipFrame
{
	public uint32 region;
	/// Seconds.
	public float duration;
	public this(uint32 region, float duration) { this.region = region; this.duration = duration; }
}

class SpriteClip
{
	public String name = new .() ~ delete _;
	public bool loop = true;
	public List<SpriteClipFrame> frames = new .() ~ delete _;
}

/// How `SpriteSlicer` cuts the picture; saved so a reimport repeats it. Pixel offsets are from the top-left corner.
class SpriteSlicing
{
	public SpriteSliceMode mode = .Manual;
	/// Grid: either a cell size, or (when both are set) a column and row count that the cell size follows.
	public int32 cellWidth, cellHeight, columns, rows;
	public int32 offsetX, offsetY, spacingX, spacingY;
	/// Grid: leave out cells with no pixel above `alphaThreshold`.
	public bool skipEmpty = true;
	public int32 alphaThreshold;
	/// Auto: islands whose boxes are at most this many texels apart become one region (overlapping boxes always do).
	public int32 mergeDistance;
	/// Auto: islands narrower and shorter than this are ignored.
	public int32 minSize = 1;
	/// The pivot new regions get.
	public Vector2 pivot = .(0.5f, 0.5f);
	/// New regions are named `<prefix>_<n>`; empty uses the picture's file name.
	public String prefix = new .() ~ delete _;

	public void CopyFrom(SpriteSlicing other)
	{
		mode = other.mode; cellWidth = other.cellWidth; cellHeight = other.cellHeight; columns = other.columns; rows = other.rows;
		offsetX = other.offsetX; offsetY = other.offsetY; spacingX = other.spacingX; spacingY = other.spacingY;
		skipEmpty = other.skipEmpty; alphaThreshold = other.alphaThreshold; mergeDistance = other.mergeDistance;
		minSize = other.minSize; pivot = other.pivot; prefix.Set(other.prefix);
	}
}

enum SpriteRefStatus : uint8
{
	/// The ID names a live region.
	Ok,
	/// Live, but its name differs from the one the reference saved.
	Renamed,
	/// The region was removed and redirected to a live one.
	Remapped,
	/// The region was removed and no replacement was chosen.
	Removed,
	/// The sheet never had this ID.
	Unknown
}

class SpriteResolution
{
	public SpriteRefStatus status;
	/// The region to draw; null when Removed or Unknown. Borrowed from the sheet.
	public SpriteRegion region;
	/// When unresolved, a live region that probably replaces it (same name, else same pixels); 0: none.
	public uint32 suggestion;
	/// Empty when Ok.
	public String message = new .() ~ delete _;
}

class SpriteSheet
{
	public const int32 FormatMajor = 1;
	public const int32 FormatMinor = 0;
	public const int32 MaxImageSize = 16384;
	public const int MaxRegions = 4096;
	/// Live and retired records together.
	public const int MaxRecords = 65536;
	public const int MaxNameLength = 128;

	/// The picture, relative to the asset's folder ('/' separated).
	public String source = new .() ~ delete _;
	/// The picture's size at the last import.
	public int32 width, height;
	public float pixelsPerUnit = 100;
	public uint32 nextId = 1;
	public SpriteSlicing slicing = new .() ~ delete _;
	/// In ID order.
	public List<SpriteRegion> regions = new .() ~ DeleteContainerAndItems!(_);
	/// In ID order.
	public List<SpriteRegion> retired = new .() ~ DeleteContainerAndItems!(_);
	public List<SpriteClip> clips = new .() ~ DeleteContainerAndItems!(_);

	static SpriteRegion Search(List<SpriteRegion> list, uint32 id)
	{
		int low = 0, high = list.Count - 1;
		while (low <= high)
		{
			let middle = (low + high) / 2;
			if (list[middle].id == id) return list[middle];
			if (list[middle].id < id) low = middle + 1; else high = middle - 1;
		}
		return null;
	}

	public static void InsertById(List<SpriteRegion> list, SpriteRegion region)
	{
		int at = list.Count;
		while (at > 0 && list[at - 1].id > region.id) at--;
		list.Insert(at, region);
	}

	public SpriteRegion Find(uint32 id) => Search(regions, id);
	public SpriteRegion FindRetired(uint32 id) => Search(retired, id);

	public SpriteRegion FindName(StringView name)
	{
		for (let region in regions)
			if (region.name == name) return region;
		return null;
	}

	public SpriteClip FindClip(StringView name)
	{
		for (let clip in clips)
			if (clip.name == name) return clip;
		return null;
	}

	/// Names are 1..128 bytes with no quotes or control characters, so they can be saved as text.
	public static bool IsValidName(StringView name)
	{
		if (name.IsEmpty || name.Length > MaxNameLength) return false;
		for (let c in name.RawChars)
			if (c == '"' || (uint8)c < 32 || (uint8)c == 127) return false;
		return true;
	}

	static bool IsValidPivot(Vector2 pivot) => pivot.x.IsFinite && pivot.y.IsFinite;

	bool CheckName(StringView name, SpriteRegion owner, String error)
	{
		if (!IsValidName(name)) { error.AppendF("'{}' is not a usable region name.", name); return false; }
		let other = FindName(name);
		if (other != null && other != owner) { error.AppendF("Region name '{}' is already used by region {}.", name, other.id); return false; }
		return true;
	}

	SpriteRegion Require(uint32 id, String error)
	{
		let region = Find(id);
		if (region == null) error.AppendF("There is no sprite region {}.", id);
		return region;
	}

	/// Cuts a region by hand and returns its new ID.
	public Result<uint32> AddRegion(SpriteRect rect, StringView name, String error)
	{
		if (!rect.Inside(width, height)) { error.AppendF("The region is outside the {}x{} picture.", width, height); return .Err; }
		if (regions.Count >= MaxRegions || regions.Count + retired.Count >= MaxRecords || nextId == uint32.MaxValue)
		{
			error.Append("The sprite sheet is full.");
			return .Err;
		}
		if (!CheckName(name, null, error)) return .Err;
		let region = new SpriteRegion();
		region.id = nextId++;
		region.name.Set(name);
		region.rect = rect;
		region.pivot = slicing.pivot;
		region.manual = true;
		regions.Add(region);
		return region.id;
	}

	/// The ID stays; references that saved the old name resolve as Renamed.
	public bool Rename(uint32 id, StringView name, String error)
	{
		let region = Require(id, error);
		if (region == null || !CheckName(name, region, error)) return false;
		region.name.Set(name);
		return true;
	}

	/// Re-cuts a region by hand; it becomes manual. A border that no longer fits is refused.
	public bool SetRect(uint32 id, SpriteRect rect, String error)
	{
		let region = Require(id, error);
		if (region == null) return false;
		if (!rect.Inside(width, height)) { error.AppendF("The region is outside the {}x{} picture.", width, height); return false; }
		if (!region.border.Fits(rect.width, rect.height)) { error.Append("The nine-slice border does not fit that size."); return false; }
		if (region.rect == rect) return true;
		region.rect = rect;
		region.manual = true;
		region.hash = 0;
		return true;
	}

	public bool SetPivot(uint32 id, Vector2 pivot, String error)
	{
		let region = Require(id, error);
		if (region == null) return false;
		if (!IsValidPivot(pivot)) { error.Append("The pivot must be finite."); return false; }
		region.pivot = pivot;
		return true;
	}

	public bool SetBorder(uint32 id, SpriteBorder border, String error)
	{
		let region = Require(id, error);
		if (region == null) return false;
		if (!border.Fits(region.rect.width, region.rect.height))
		{
			error.AppendF("The border does not fit the {}x{} region.", region.rect.width, region.rect.height);
			return false;
		}
		region.border = border;
		return true;
	}

	public bool SetPixelsPerUnit(float value, String error)
	{
		if (!value.IsFinite || value <= 0) { error.Append("Pixels per unit must be a positive number."); return false; }
		pixelsPerUnit = value;
		return true;
	}

	/// Moves a live region to the retired records. Clips and references that use it report it until remapped.
	public void Retire(SpriteRegion region)
	{
		regions.Remove(region);
		region.redirect = 0;
		InsertById(retired, region);
	}

	/// Removes a region by hand: reslicing neither revives it nor cuts its place again (`Restore` undoes this).
	public bool Remove(uint32 id, String error)
	{
		let region = Require(id, error);
		if (region == null) return false;
		region.manual = true;
		Retire(region);
		return true;
	}

	/// Brings a removed region back under its old ID, as a hand-cut one.
	public bool Restore(uint32 id, String error)
	{
		let region = FindRetired(id);
		if (region == null) { error.AppendF("Region {} is not a removed region.", id); return false; }
		if (!region.rect.Inside(width, height)) { error.AppendF("The region is outside the {}x{} picture.", width, height); return false; }
		if (regions.Count >= MaxRegions) { error.Append("The sprite sheet is full."); return false; }
		if (!CheckName(region.name, null, error)) return false;
		retired.Remove(region);
		region.redirect = 0;
		region.manual = true;
		InsertById(regions, region);
		return true;
	}

	/// Resolves a removed region's references (and clip frames) to a live replacement. 0 clears the choice.
	public bool Remap(uint32 removedId, uint32 replacementId, String error)
	{
		let gone = FindRetired(removedId);
		if (gone == null) { error.AppendF("Region {} is not a removed region.", removedId); return false; }
		if (replacementId != 0 && Require(replacementId, error) == null) return false;
		gone.redirect = replacementId;
		return true;
	}

	/// The live region an ID stands for, following redirects; null when there is none.
	public SpriteRegion Follow(uint32 id)
	{
		var current = id;
		for (int i <= retired.Count)
		{
			if (let region = Find(current)) return region;
			let gone = FindRetired(current);
			if (gone == null || gone.redirect == 0) return null;
			current = gone.redirect;
		}
		return null;
	}

	/// Resolves a saved reference: the region ID, and the name it had when the reference was made (may be empty).
	public void Resolve(uint32 id, StringView savedName, SpriteResolution result)
	{
		result.status = .Ok;
		result.region = Find(id);
		result.suggestion = 0;
		result.message.Clear();
		if (result.region != null)
		{
			if (!savedName.IsEmpty && result.region.name != savedName)
			{
				result.status = .Renamed;
				result.message.AppendF("Sprite region {} was renamed from '{}' to '{}'.", id, savedName, result.region.name);
			}
			return;
		}
		let gone = FindRetired(id);
		if (gone != null)
			result.region = Follow(id);
		if (result.region != null)
		{
			result.status = .Remapped;
			result.message.AppendF("Sprite region {} '{}' was removed and now uses region {} '{}'.", id, gone.name, result.region.id, result.region.name);
			return;
		}
		result.status = gone != null ? .Removed : .Unknown;
		var candidate = savedName.IsEmpty ? null : FindName(savedName);
		if (gone != null)
		{
			if (candidate == null) candidate = FindName(gone.name);
			if (candidate == null && gone.hash != 0)
				for (let region in regions)
					if (region.hash == gone.hash) { candidate = region; break; }
			result.message.AppendF("Sprite region {} '{}' was removed from the sheet.", id, gone.name);
		}
		else
			result.message.AppendF("The sprite sheet has no region {} '{}'.", id, savedName);
		if (candidate != null)
		{
			result.suggestion = candidate.id;
			result.message.AppendF(" Region {} '{}' looks like its replacement.", candidate.id, candidate.name);
		}
		result.message.Append(gone != null ? " Remap it to a replacement or restore it in the picture." : " Choose another region.");
	}

	/// Adds or replaces a frame animation. Frames must name live regions.
	public bool SetClip(StringView name, bool loop, Span<SpriteClipFrame> frames, String error)
	{
		if (!IsValidName(name)) { error.AppendF("'{}' is not a usable animation name.", name); return false; }
		if (frames.IsEmpty || frames.Length > MaxRecords) { error.Append("An animation needs at least one frame."); return false; }
		for (let frame in frames)
		{
			if (Require(frame.region, error) == null) return false;
			if (!frame.duration.IsFinite || frame.duration <= 0) { error.Append("Frame durations must be positive seconds."); return false; }
		}
		var clip = FindClip(name);
		if (clip == null)
		{
			clip = new SpriteClip();
			clip.name.Set(name);
			clips.Add(clip);
		}
		// The caller may pass the clip's own frames back.
		let copy = scope List<SpriteClipFrame>();
		copy.AddRange(frames);
		clip.loop = loop;
		clip.frames.Clear();
		clip.frames.AddRange(copy);
		return true;
	}

	public bool RemoveClip(StringView name)
	{
		let clip = FindClip(name);
		if (clip == null) return false;
		clips.Remove(clip);
		delete clip;
		return true;
	}

	/// The nine-slice guide lines of a region, in sheet texels: `x` the four vertical lines left to right, `y` the four
	/// horizontal ones bottom to top. Cell (column, row) is x[column]..x[column+1], y[row]..y[row+1]. False when the
	/// border does not fit the region.
	public static bool NineSliceGuides(SpriteRegion region, ref int32[4] x, ref int32[4] y)
	{
		let r = region.rect;
		let b = region.border;
		if (!b.Fits(r.width, r.height)) return false;
		x = .(r.x, r.x + b.left, r.x + r.width - b.right, r.x + r.width);
		y = .(r.y, r.y + b.bottom, r.y + r.height - b.top, r.y + r.height);
		return true;
	}

	/// Appends one line per problem that needs the author: regions outside the picture, borders that no longer fit and
	/// animation frames whose region is gone.
	public void Diagnose(List<String> outMessages)
	{
		for (let region in regions)
		{
			if (!region.rect.Inside(width, height))
				outMessages.Add(new $"Region {region.id} '{region.name}' is outside the {width}x{height} picture.");
			if (!region.border.Fits(region.rect.width, region.rect.height))
				outMessages.Add(new $"Region {region.id} '{region.name}' has a nine-slice border larger than the region.");
		}
		let resolution = scope SpriteResolution();
		for (let clip in clips)
			for (int i < clip.frames.Count)
			{
				Resolve(clip.frames[i].region, "", resolution);
				if (resolution.region == null)
					outMessages.Add(new $"Animation '{clip.name}' frame {i + 1}: {resolution.message}");
			}
	}

	/// Where the picture of a sheet saved at `assetPath` is.
	public void SourcePath(StringView assetPath, String outPath)
	{
		let folder = Path.GetDirectoryPath(assetPath, .. scope .());
		outPath.Append(folder);
		if (!folder.IsEmpty) outPath.Append('/');
		outPath.Append(source);
	}

	/// A relative path that stays in the asset's folder tree, so it also works inside a pack.
	public static bool IsValidSource(StringView path)
	{
		if (path.IsEmpty || path.Length > 1024 || path.StartsWith('/') || path.Contains('\\') || path.Contains(':') || path.Contains('"'))
			return false;
		for (let c in path.RawChars)
			if ((uint8)c < 32) return false;
		for (let part in path.Split('/'))
			if (part == ".." || part.IsEmpty) return false;
		return true;
	}

	static void Append(String outText, float value) => value.ToString(outText, "R", null);

	static void RegionText(String outText, SpriteRegion region)
	{
		let r = region.rect, b = region.border;
		outText.AppendF("{} \"{}\" rect {} {} {} {} pivot ", region.id, region.name, r.x, r.y, r.width, r.height);
		Append(outText, region.pivot.x);
		outText.Append(' ');
		Append(outText, region.pivot.y);
		outText.AppendF(" border {} {} {} {} hash {} {}", b.left, b.bottom, b.right, b.top, region.hash, region.manual ? "manual" : "auto");
	}

	/// Deterministic: the same sheet always gives the same bytes.
	public void ToText(String outText)
	{
		outText.AppendF("tsprites {} {}\nsource \"{}\"\nsize {} {}\nppu ", FormatMajor, FormatMinor, source, width, height);
		Append(outText, pixelsPerUnit);
		let s = slicing;
		outText.AppendF("\nnext {}\nslicing {} cell {} {} count {} {} offset {} {} spacing {} {} skipEmpty {} alpha {} merge {} min {} pivot ",
			nextId, s.mode == .Grid ? "grid" : (s.mode == .Auto ? "auto" : "manual"), s.cellWidth, s.cellHeight, s.columns, s.rows,
			s.offsetX, s.offsetY, s.spacingX, s.spacingY, s.skipEmpty ? 1 : 0, s.alphaThreshold, s.mergeDistance, s.minSize);
		Append(outText, s.pivot.x);
		outText.Append(' ');
		Append(outText, s.pivot.y);
		outText.AppendF(" prefix \"{}\"\n", s.prefix);
		for (let region in regions)
		{
			outText.Append("region ");
			RegionText(outText, region);
			outText.Append('\n');
		}
		for (let region in retired)
		{
			outText.Append("retired ");
			RegionText(outText, region);
			outText.AppendF(" redirect {}\n", region.redirect);
		}
		for (let clip in clips)
		{
			outText.AppendF("clip \"{}\" loop {}\n", clip.name, clip.loop ? 1 : 0);
			for (let frame in clip.frames)
			{
				outText.AppendF("frame {} ", frame.region);
				Append(outText, frame.duration);
				outText.Append('\n');
			}
			outText.Append("end\n");
		}
	}

	/// The tokens of one line of a sprite asset file; a quoted token keeps its quotes.
	public class Line
	{
		public List<StringView> tokens = new .() ~ delete _;
		int mAt;
		public bool bad;

		public bool Split(StringView line)
		{
			tokens.Clear(); mAt = 0; bad = false;
			int i = 0;
			while (i < line.Length)
			{
				if (line[i] == ' ' || line[i] == '\r' || line[i] == '\t') { i++; continue; }
				int end = i + 1;
				if (line[i] == '"')
				{
					while (end < line.Length && line[end] != '"') end++;
					if (end >= line.Length) return false;
					end++;
				}
				else
					while (end < line.Length && line[end] != ' ' && line[end] != '\r' && line[end] != '\t') end++;
				tokens.Add(line.Substring(i, end - i));
				i = end;
			}
			return true;
		}

		/// True when every token was read and none was malformed.
		public bool Done => !bad && mAt == tokens.Count;
		/// True while tokens are left to read.
		public bool More => !bad && mAt < tokens.Count;

		public StringView Word()
		{
			if (mAt < tokens.Count) return tokens[mAt++];
			bad = true;
			return default;
		}

		public void Expect(StringView keyword) { if (Word() != keyword) bad = true; }

		public int32 Int()
		{
			if (int32.Parse(Word()) case .Ok(let value)) return value;
			bad = true;
			return 0;
		}

		public uint32 UInt()
		{
			if (uint32.Parse(Word()) case .Ok(let value)) return value;
			bad = true;
			return 0;
		}

		public uint64 UInt64()
		{
			if (uint64.Parse(Word()) case .Ok(let value)) return value;
			bad = true;
			return 0;
		}

		public float Float()
		{
			if (float.Parse(Word()) case .Ok(let value) && value.IsFinite) return value;
			bad = true;
			return 0;
		}

		public bool Flag()
		{
			let word = Word();
			if (word != "0" && word != "1") bad = true;
			return word == "1";
		}

		public StringView Quoted()
		{
			let word = Word();
			if (word.Length >= 2 && word[0] == '"') return word.Substring(1, word.Length - 2);
			bad = true;
			return default;
		}
	}

	bool ReadRegion(Line line, bool isRetired, HashSet<uint32> ids)
	{
		let region = new SpriteRegion();
		region.id = line.UInt();
		let name = line.Quoted();
		region.name.Set(name);
		line.Expect("rect");
		region.rect.x = line.Int(); region.rect.y = line.Int(); region.rect.width = line.Int(); region.rect.height = line.Int();
		line.Expect("pivot");
		region.pivot.x = line.Float(); region.pivot.y = line.Float();
		line.Expect("border");
		region.border.left = line.Int(); region.border.bottom = line.Int(); region.border.right = line.Int(); region.border.top = line.Int();
		line.Expect("hash");
		region.hash = line.UInt64();
		let origin = line.Word();
		region.manual = origin == "manual";
		if (origin != "manual" && origin != "auto") line.bad = true;
		if (isRetired)
		{
			line.Expect("redirect");
			region.redirect = line.UInt();
		}
		let r = region.rect, b = region.border;
		// Out-of-picture regions and oversized borders load, so a shrunken picture can be repaired (`Diagnose`).
		if (!line.Done || region.id == 0 || region.id >= nextId || !IsValidName(name) || r.width <= 0 || r.height <= 0 ||
			r.width > MaxImageSize || r.height > MaxImageSize || Math.Abs((int64)r.x) > MaxImageSize * 2 || Math.Abs((int64)r.y) > MaxImageSize * 2 ||
			b.left < 0 || b.bottom < 0 || b.right < 0 || b.top < 0 || !ids.Add(region.id))
		{
			delete region;
			return false;
		}
		InsertById(isRetired ? retired : regions, region);
		return true;
	}

	bool ParseInto(StringView text, String error)
	{
		let line = scope Line();
		let ids = scope HashSet<uint32>();
		let names = scope HashSet<StringView>();
		SpriteClip clip = null;
		int number = 0, header = 0;
		for (let raw in text.Split('\n'))
		{
			number++;
			if (!line.Split(raw)) { error.AppendF("Sprite sheet line {}: unterminated text.", number); return false; }
			if (line.tokens.IsEmpty) continue;
			let key = line.Word();
			bool ok = true;
			// The header lines come first, in `ToText` order.
			if (header == 0)
			{
				let major = line.Int(), minor = line.Int();
				if (key != "tsprites" || !line.Done) { error.Append("Not a sprite sheet: the 'tsprites' header is missing."); return false; }
				if (major != FormatMajor || minor != FormatMinor)
				{
					error.AppendF("Sprite sheet format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
					return false;
				}
				header++;
				continue;
			}
			if (header < 6)
			{
				switch (header)
				{
				case 1:
					source.Set(line.Quoted());
					ok = key == "source" && line.Done && IsValidSource(source);
				case 2:
					width = line.Int(); height = line.Int();
					ok = key == "size" && line.Done && width >= 0 && height >= 0 && width <= MaxImageSize && height <= MaxImageSize;
				case 3:
					pixelsPerUnit = line.Float();
					ok = key == "ppu" && line.Done && pixelsPerUnit > 0;
				case 4:
					nextId = line.UInt();
					ok = key == "next" && line.Done && nextId >= 1;
				default:
					let s = slicing;
					let mode = line.Word();
					s.mode = mode == "grid" ? .Grid : (mode == "auto" ? .Auto : .Manual);
					line.Expect("cell"); s.cellWidth = line.Int(); s.cellHeight = line.Int();
					line.Expect("count"); s.columns = line.Int(); s.rows = line.Int();
					line.Expect("offset"); s.offsetX = line.Int(); s.offsetY = line.Int();
					line.Expect("spacing"); s.spacingX = line.Int(); s.spacingY = line.Int();
					line.Expect("skipEmpty"); s.skipEmpty = line.Flag();
					line.Expect("alpha"); s.alphaThreshold = line.Int();
					line.Expect("merge"); s.mergeDistance = line.Int();
					line.Expect("min"); s.minSize = line.Int();
					line.Expect("pivot"); s.pivot.x = line.Float(); s.pivot.y = line.Float();
					line.Expect("prefix");
					let prefix = line.Quoted();
					s.prefix.Set(prefix);
					ok = key == "slicing" && line.Done && (mode == "manual" || mode == "grid" || mode == "auto") &&
						(prefix.IsEmpty || IsValidName(prefix));
				}
				header++;
			}
			else if (clip != null)
			{
				if (key == "end")
				{
					ok = line.Done && !clip.frames.IsEmpty;
					clip = null;
				}
				else
				{
					let region = line.UInt();
					let duration = line.Float();
					ok = key == "frame" && line.Done && region > 0 && region < nextId && duration > 0 && clip.frames.Count < MaxRecords;
					clip.frames.Add(.(region, duration));
				}
			}
			else if (key == "region" || key == "retired")
			{
				ok = regions.Count + retired.Count < MaxRecords && ReadRegion(line, key == "retired", ids);
				if (ok && key == "region")
				{
					// The view points into `text`, which outlives the parse.
					let added = line.tokens[2].Substring(1, line.tokens[2].Length - 2);
					ok = names.Add(added) && regions.Count <= MaxRegions;
				}
			}
			else if (key == "clip")
			{
				let name = line.Quoted();
				line.Expect("loop");
				let loop = line.Flag();
				ok = line.Done && IsValidName(name) && FindClip(name) == null;
				if (ok)
				{
					clip = new SpriteClip();
					clip.name.Set(name);
					clip.loop = loop;
					clips.Add(clip);
				}
			}
			else
				ok = false;
			if (!ok) { error.AppendF("Sprite sheet line {} is malformed.", number); return false; }
		}
		if (header < 6 || clip != null) { error.Append("The sprite sheet is incomplete."); return false; }
		for (let region in retired)
			if (region.redirect != 0 && (region.redirect == region.id || !ids.Contains(region.redirect)))
			{
				error.AppendF("Removed region {} redirects to a region that does not exist.", region.id);
				return false;
			}
		return true;
	}

	/// Replaces this sheet with the parsed text; on failure nothing changes.
	public bool Parse(StringView text, String error)
	{
		let parsed = scope SpriteSheet();
		if (!parsed.ParseInto(text, error)) return false;
		source.Set(parsed.source);
		width = parsed.width; height = parsed.height; pixelsPerUnit = parsed.pixelsPerUnit; nextId = parsed.nextId;
		slicing.CopyFrom(parsed.slicing);
		Swap!(regions, parsed.regions);
		Swap!(retired, parsed.retired);
		Swap!(clips, parsed.clips);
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
		if (!IsValidSource(source)) { error.Append("The sprite sheet has no usable source picture."); return false; }
		let text = ToText(.. scope .());
		// Never write a file that would not load.
		if (!scope SpriteSheet().Parse(text, error)) return false;
		if (!AtomicFile.Write(path, text, "sprite sheet")) { error.AppendF("Could not write {}.", path); return false; }
		SpriteAssets.Invalidate();
		return true;
	}
}
