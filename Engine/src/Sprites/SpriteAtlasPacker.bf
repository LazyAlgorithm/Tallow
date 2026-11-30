using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// What one packing did, compared with the atlas cooked before it.
class SpriteAtlasReport
{
	/// Same key, same page place.
	public int kept;
	/// Same key, somewhere else in the pages.
	public int moved;
	public int added;
	public int removed;
	/// Entries whose region has another name now.
	public int renamed;
	/// Left-out regions, stale pixels, and renamed or removed entries.
	public List<String> messages = new .() ~ DeleteContainerAndItems!(_);

	public void Clear()
	{
		kept = moved = added = removed = renamed = 0;
		ClearAndDeleteItems!(messages);
	}
}

/// D9.2: packs the regions of a definition's sheets into pages (skyline, bottom-left). Deterministic for equal inputs.
///
/// Each region is stored in a block: a margin of repeated edge texels around it. With mip levels, the margin and the
/// block are multiples of `2^mipLevels` and blocks sit on that grid, so no mip texel up to that level, and no bilinear
/// tap inside the region, reads another region.
static class SpriteAtlasPacker
{
	class Item
	{
		public SpriteAtlasEntry entry;
		/// The stored part, upright, top row first.
		public uint8[] pixels ~ delete _;
		/// The block of the upright region.
		public int32 width, height;
		/// Placement: the block's top-left corner in its page.
		public int32 x, y;
		public bool placed;
	}

	struct Node
	{
		public int32 x, y, width;
	}

	static int32 AlignUp(int32 value, int32 step) => (value + step - 1) / step * step;

	static int32 Margin(SpriteAtlasSettings s) => s.mipLevels > 0 ? AlignUp(Math.Max(s.extrude, 1 << s.mipLevels), 1 << s.mipLevels) : s.extrude;

	/// The lowest (then leftmost) place for a `width` x `height` box on the skyline.
	static bool Fit(List<Node> skyline, int32 binWidth, int32 binHeight, int32 width, int32 height, out int32 outX, out int32 outY)
	{
		outX = 0; outY = 0;
		bool found = false;
		for (int i < skyline.Count)
		{
			let x = skyline[i].x;
			if (x + width > binWidth) break;
			int32 y = 0;
			for (int j = i; j < skyline.Count && skyline[j].x < x + width; j++)
				y = Math.Max(y, skyline[j].y);
			if (y + height <= binHeight && (!found || y < outY))
			{
				found = true;
				outX = x; outY = y;
			}
		}
		return found;
	}

	static void Raise(List<Node> skyline, int32 x, int32 top, int32 width)
	{
		int at = 0;
		while (skyline[at].x != x) at++;
		Node raised = .() { x = x, y = top, width = width };
		skyline.Insert(at, raised);
		let end = x + width;
		while (at + 1 < skyline.Count && skyline[at + 1].x < end)
		{
			var next = skyline[at + 1];
			if (next.x + next.width <= end) { skyline.RemoveAt(at + 1); continue; }
			next.width -= end - next.x;
			next.x = end;
			skyline[at + 1] = next;
			break;
		}
		for (int i = skyline.Count - 1; i > 0; i--)
			if (skyline[i].y == skyline[i - 1].y)
			{
				var left = skyline[i - 1];
				left.width += skyline[i].width;
				skyline[i - 1] = left;
				skyline.RemoveAt(i);
			}
	}

	/// Places items in order into one page; returns how many fit. `all` stops at the first that does not.
	static int Place(List<Item> items, SpriteAtlasSettings s, int32 pageWidth, int32 pageHeight, bool all)
	{
		// Padding separates blocks but is not needed at the page's edge: pad every box and the bin alike.
		let gap = AlignUp(s.padding, 1 << s.mipLevels);
		let binWidth = pageWidth + gap, binHeight = pageHeight + gap;
		let skyline = scope List<Node>();
		skyline.Add(.() { x = 0, y = 0, width = binWidth });
		int count = 0;
		for (let item in items)
		{
			item.placed = false;
			let width = item.width + gap, height = item.height + gap;
			bool found = Fit(skyline, binWidth, binHeight, width, height, var x, var y);
			bool rotated = false;
			if (s.rotation == .Allow && width != height && Fit(skyline, binWidth, binHeight, height, width, let turnedX, let turnedY))
				// Turned only when its top ends lower, or equally low and further left.
				if (!found || turnedY + width < y + height || (turnedY + width == y + height && turnedX < x))
				{
					found = true; rotated = true;
					x = turnedX; y = turnedY;
				}
			if (!found)
			{
				if (all) return count;
				continue;
			}
			item.placed = true;
			item.entry.rotated = rotated;
			item.x = x; item.y = y;
			Raise(skyline, x, y + (rotated ? width : height), rotated ? height : width);
			count++;
		}
		return count;
	}

	/// Copies an item into its page: the upright or turned region, its edge texels repeated across the block's margin.
	static void Blit(Item item, SpriteAtlasSettings s, SpriteAtlasPage page)
	{
		let e = item.entry;
		let margin = Margin(s);
		let upright = e.trim;
		let storedWidth = e.rotated ? upright.height : upright.width;
		let storedHeight = e.rotated ? upright.width : upright.height;
		let blockWidth = e.rotated ? item.height : item.width;
		let blockHeight = e.rotated ? item.width : item.height;
		for (int32 row < blockHeight)
		{
			let storedY = Math.Clamp(row - margin, 0, storedHeight - 1);
			for (int32 column < blockWidth)
			{
				let storedX = Math.Clamp(column - margin, 0, storedWidth - 1);
				// Clockwise: upright (x, y) is stored at (height - 1 - y, x).
				let x = e.rotated ? storedY : storedX;
				let y = e.rotated ? upright.height - 1 - storedX : storedY;
				let from = item.pixels.Ptr + ((int)y * upright.width + x) * 4;
				let to = page.pixels.Ptr + ((int)(item.y + row) * page.width + item.x + column) * 4;
				*(uint32*)to = *(uint32*)from;
			}
		}
		e.rect = .(item.x + margin, page.height - (item.y + margin) - storedHeight, storedWidth, storedHeight);
	}

	/// The box of texels with alpha above the threshold; a clear region keeps its bottom-left texel.
	static ImageRect Visible(Span<uint8> pixels, int32 imageWidth, ImageRect r, int32 threshold)
	{
		int32 left = int32.MaxValue, top = int32.MaxValue, right = -1, bottom = -1;
		for (int32 y = r.y; y < r.y + r.height; y++)
			for (int32 x = r.x; x < r.x + r.width; x++)
				if (pixels[((int)y * imageWidth + x) * 4 + 3] > threshold)
				{
					left = Math.Min(left, x); right = Math.Max(right, x);
					top = Math.Min(top, y); bottom = Math.Max(bottom, y);
				}
		if (right < 0) return .(r.x, r.y + r.height - 1, 1, 1);
		return .(left, top, right - left + 1, bottom - top + 1);
	}

	/// Appends the packable regions of one loaded sheet and its picture.
	static bool Collect(SpriteSheet sheet, StringView sheetPath, StringView assetPath, int32 index, SpriteAtlasSettings s,
		List<Item> items, SpriteAtlasReport report, String error)
	{
		if (sheet.regions.IsEmpty) return true;
		let path = sheet.SourcePath(assetPath, .. scope .());
		int32 width = 0, height = 0;
		let pixels = Native.tn_image_load(path.CStr(), &width, &height);
		if (pixels == null) { error.AppendF("{}: could not read the picture {}.", sheetPath, path); return false; }
		defer Native.tn_image_free(pixels);
		if (width != sheet.width || height != sheet.height)
		{
			error.AppendF("{}: the picture is {}x{} but the sheet was imported at {}x{}; reimport the sheet.", sheetPath, width, height,
				sheet.width, sheet.height);
			return false;
		}
		let all = Span<uint8>(pixels, (int)width * height * 4);
		let margin = Margin(s);
		let step = (int32)1 << s.mipLevels;
		for (let region in sheet.regions)
		{
			if (!region.rect.Inside(width, height) || !region.border.Fits(region.rect.width, region.rect.height))
			{
				report.messages.Add(new $"{sheetPath}: region {region.id} '{region.name}' was left out: its rectangle or border does not fit the picture.");
				continue;
			}
			if (items.Count >= SpriteAtlas.MaxEntries) { error.AppendF("An atlas holds at most {} regions.", SpriteAtlas.MaxEntries); return false; }
			let whole = region.rect.ToImage(height);
			let hash = SpriteSlicer.HashPixels(all, width, whole);
			if (region.hash != 0 && region.hash != hash)
				report.messages.Add(new $"{sheetPath}: the pixels of region {region.id} '{region.name}' changed since the sheet was imported; reimport it.");
			// Trimming would move a nine-slice region's border lines.
			let part = s.trim && region.border.IsZero ? Visible(all, width, whole, s.alphaThreshold) : whole;
			// Checked before the block arithmetic, which then cannot overflow.
			let blockWidth = margin * 2 + AlignUp(part.width, step), blockHeight = margin * 2 + AlignUp(part.height, step);
			// A turned block fits a square page exactly when the upright one does.
			if (blockWidth > s.maxSize || blockHeight > s.maxSize)
			{
				error.AppendF("{}: region {} '{}' needs {}x{} texels with its margin, more than a {} page.", sheetPath, region.id, region.name,
					blockWidth, blockHeight, s.maxSize);
				return false;
			}
			let item = new Item();
			items.Add(item);
			item.width = blockWidth; item.height = blockHeight;
			item.pixels = new uint8[(int)part.width * part.height * 4];
			for (int32 row < part.height)
				Internal.MemCpy(item.pixels.Ptr + (int)row * part.width * 4, pixels + ((int)(part.y + row) * width + part.x) * 4, (int)part.width * 4);
			let e = new SpriteAtlasEntry();
			item.entry = e;
			e.sheet = index;
			e.id = region.id;
			e.name.Set(region.name);
			e.trim = .(part.x - whole.x, whole.y + whole.height - (part.y + part.height), part.width, part.height);
			e.sourceWidth = region.rect.width; e.sourceHeight = region.rect.height;
			e.pivot = region.pivot;
			e.border = region.border;
			e.hash = hash;
		}
		return true;
	}

	/// Reports how `result` differs from the atlas cooked before it; `loaded[i]` is the sheet of `result.sheets[i]`.
	static void Compare(SpriteAtlas previous, SpriteAtlas result, List<SpriteSheet> loaded, SpriteAtlasReport report)
	{
		let resolution = scope SpriteResolution();
		for (let old in previous.entries)
		{
			let path = previous.sheets[old.sheet].path;
			let index = result.SheetIndex(path);
			if (index < 0)
			{
				report.removed++;
				report.messages.Add(new $"{path}: region {old.id} '{old.name}' left the atlas with its sheet.");
				continue;
			}
			let now = result.Find(index, old.id);
			loaded[index].Resolve(old.id, old.name, resolution);
			if (now == null)
			{
				report.removed++;
				// A live region that was left out has its own message.
				if (resolution.status != .Ok && resolution.status != .Renamed)
					report.messages.Add(new $"{path}: {resolution.message}");
				continue;
			}
			if (now.page == old.page && now.rect == old.rect && now.rotated == old.rotated) report.kept++;
			else report.moved++;
			if (now.name != old.name)
			{
				report.renamed++;
				report.messages.Add(new $"{path}: {resolution.message}");
			}
		}
		for (let now in result.entries)
			if (previous.Find(result.sheets[now.sheet].path, now.id) == null)
				report.added++;
	}

	/// Packs the definition saved at `definitionPath` (its sheets and pictures are read loose or packed) into `result`,
	/// which is unchanged on failure. `previous`, when given, is only compared against.
	public static bool Build(SpriteAtlasDefinition definition, StringView definitionPath, SpriteAtlas previous, SpriteAtlas result,
		SpriteAtlasReport report, String error)
	{
		report.Clear();
		let s = definition.settings;
		if (!s.Validate(error)) return false;
		let folder = Path.GetDirectoryPath(definitionPath, .. scope .());
		let built = scope SpriteAtlas();
		built.settings.CopyFrom(s);
		let loaded = scope List<SpriteSheet>();
		defer { ClearAndDeleteItems!(loaded); }
		let items = scope List<Item>();
		defer { for (let item in items) { delete item.entry; delete item; } }

		for (int index < definition.sheets.Count)
		{
			let name = definition.sheets[index];
			let assetPath = scope String(folder);
			if (!folder.IsEmpty) assetPath.Append('/');
			assetPath.Append(name);
			let sheet = new SpriteSheet();
			loaded.Add(sheet);
			let problem = scope String();
			if (!sheet.Load(assetPath, problem)) { error.AppendF("{}: {}", name, problem); return false; }
			let info = new SpriteAtlasSheet();
			info.path.Set(name);
			info.pixelsPerUnit = sheet.pixelsPerUnit;
			built.sheets.Add(info);
			if (!Collect(sheet, name, assetPath, (int32)index, s, items, report, error)) return false;
		}

		// Tallest (or longest, when turning is allowed) first; the key breaks ties.
		let turn = s.rotation == .Allow;
		let order = scope List<Item>();
		order.AddRange(items);
		order.Sort(scope (a, b) =>
			{
				int32 first = turn ? Math.Max(a.width, a.height) : a.height, other = turn ? Math.Max(b.width, b.height) : b.height;
				if (first != other) return other <=> first;
				first = turn ? Math.Min(a.width, a.height) : a.width; other = turn ? Math.Min(b.width, b.height) : b.width;
				if (first != other) return other <=> first;
				if (a.entry.sheet != b.entry.sheet) return a.entry.sheet <=> b.entry.sheet;
				return a.entry.id <=> b.entry.id;
			});

		// Page sizes from small to large: by area, then the squarer, then the wider.
		let sizes = scope List<(int32 width, int32 height)>();
		let smallest = Math.Max(SpriteAtlasSettings.MinPageSize, (int32)1 << s.mipLevels);
		for (var width = smallest; width <= s.maxSize; width *= 2)
			for (var height = smallest; height <= s.maxSize; height *= 2)
				sizes.Add((width, height));
		sizes.Sort(scope (a, b) =>
			{
				let first = (int64)a.width * a.height, other = (int64)b.width * b.height;
				if (first != other) return first <=> other;
				let skew = Math.Abs(a.width - a.height), otherSkew = Math.Abs(b.width - b.height);
				return skew != otherSkew ? skew <=> otherSkew : b.width <=> a.width;
			});

		int64 texels = 0;
		while (!order.IsEmpty)
		{
			if (built.pages.Count >= SpriteAtlas.MaxPages) { error.AppendF("The atlas needs more than {} pages.", SpriteAtlas.MaxPages); return false; }
			int64 area = 0;
			for (let item in order) area += (int64)item.width * item.height;
			int32 pageWidth = s.maxSize, pageHeight = s.maxSize;
			bool whole = false;
			for (let size in sizes)
			{
				if ((int64)size.width * size.height < area) continue;
				if (Place(order, s, size.width, size.height, true) != order.Count) continue;
				pageWidth = size.width; pageHeight = size.height;
				whole = true;
				break;
			}
			// Every block fits an empty page of the largest size, so each pass places at least one.
			if (!whole) Place(order, s, pageWidth, pageHeight, false);
			texels += (int64)pageWidth * pageHeight;
			if (texels > SpriteAtlas.MaxTexels) { error.Append("The atlas pages are too large together."); return false; }
			let page = new SpriteAtlasPage();
			page.width = pageWidth; page.height = pageHeight;
			page.pixels = new uint8[(int)pageWidth * pageHeight * 4];
			let index = (int32)built.pages.Count;
			built.pages.Add(page);
			int left = 0;
			for (let item in order)
			{
				if (!item.placed) { order[left++] = item; continue; }
				item.entry.page = index;
				Blit(item, s, page);
			}
			Runtime.Assert(left < order.Count);
			order.Count = left;
		}

		// Items are still in (sheet, region ID) order.
		for (let item in items)
		{
			built.entries.Add(item.entry);
			item.entry = null;
		}
		if (previous != null)
			Compare(previous, built, loaded, report);
		else
			report.added = built.entries.Count;

		result.settings.CopyFrom(built.settings);
		Swap!(result.sheets, built.sheets);
		Swap!(result.pages, built.pages);
		Swap!(result.entries, built.entries);
		return true;
	}

	/// Cooks (or recooks) the definition at `definitionPath` into the `.tatlasc` beside it, reporting what changed since
	/// the last cook. On failure the previous cooked atlas stays.
	public static bool Cook(StringView definitionPath, SpriteAtlasReport report, String error)
	{
		report.Clear();
		let definition = scope SpriteAtlasDefinition();
		if (!definition.Load(definitionPath, error)) return false;
		let cooked = SpriteAtlasDefinition.CookedPath(definitionPath, .. scope .());
		let previous = scope SpriteAtlas();
		let problem = scope String();
		let existed = AssetPack.Exists(cooked);
		let compare = existed && previous.Load(cooked, problem);
		let result = scope SpriteAtlas();
		if (!Build(definition, definitionPath, compare ? previous : null, result, report, error)) return false;
		if (existed && !compare)
			report.messages.Add(new $"The atlas cooked before could not be compared: {problem}");
		return result.Save(cooked, error);
	}

	/// The export's cooking step (`--cook-sprite-atlases <staging>`): cooks every `.tatlas` under
	/// `<staging>/Assets`. Returns the process exit code; any atlas that cannot be cooked fails it.
	public static int CookFolder(StringView staging)
	{
		let found = scope List<String>();
		defer { ClearAndDeleteItems!(found); }
		let folders = scope List<String>();
		defer { ClearAndDeleteItems!(folders); }
		folders.Add(new $"{staging}/Assets");
		for (int at = 0; at < folders.Count; at++)
		{
			for (let entry in Directory.EnumerateFiles(folders[at]))
			{
				let file = entry.GetFilePath(.. new .());
				if (file.EndsWith(".tatlas")) found.Add(file); else delete file;
			}
			for (let entry in Directory.EnumerateDirectories(folders[at]))
				folders.Add(entry.GetFilePath(.. new .()));
		}
		found.Sort(scope (a, b) => StringView.Compare(a, b));
		int failed = 0;
		let report = scope SpriteAtlasReport();
		for (let path in found)
		{
			let error = scope String();
			if (!Cook(path, report, error))
			{
				failed++;
				Console.Error.WriteLine(scope $"cook-sprite-atlases: {path}: {error}");
				continue;
			}
			for (let message in report.messages)
				Console.WriteLine(scope $"cook-sprite-atlases: note: {path}: {message}");
		}
		Console.WriteLine(scope $"cook-sprite-atlases: {found.Count - failed} of {found.Count} atlases cooked");
		return failed == 0 ? 0 : 1;
	}
}
