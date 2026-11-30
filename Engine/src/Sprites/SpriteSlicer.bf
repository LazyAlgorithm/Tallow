using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// What one import did to a sheet's regions.
class SpriteImportReport
{
	/// Same pixels in the same place.
	public int kept;
	/// Same pixels somewhere else.
	public int moved;
	/// Matched by place or overlap, with different pixels.
	public int changed;
	public int added;
	public int removed;
	/// Removed earlier and back again, under the old ID.
	public int revived;
	/// Removed regions, ignored specks and everything `SpriteSheet.Diagnose` finds.
	public List<String> messages = new .() ~ DeleteContainerAndItems!(_);

	public void Clear()
	{
		kept = moved = changed = added = removed = revived = 0;
		ClearAndDeleteItems!(messages);
	}
}

/// D9.1: cuts a sheet's picture (RGBA8, top row first) by its `SpriteSlicing` and matches the cuts to the regions the
/// sheet already has, so IDs, names, pivots and borders survive a reimport. Deterministic for equal inputs.
static class SpriteSlicer
{
	/// Auto slicing refuses pictures with more separate islands than this.
	public const int MaxIslands = 16384;
	/// The smallest overlap (intersection over union) that keeps an ID when neither place nor pixels match.
	public const float MinOverlap = 0.5f;

	class Cut
	{
		public ImageRect rect;
		public uint64 hash;
		public bool matched;
	}

	/// FNV-1a over the size and pixels; fully transparent texels hash alike whatever colour they carry.
	public static uint64 HashPixels(Span<uint8> pixels, int32 imageWidth, ImageRect rect)
	{
		uint64 hash = 0xCBF29CE484222325UL;
		void Mix(uint8 b) { hash = (hash ^ b) &* 0x100000001B3UL; }
		for (int shift < 4) Mix((uint8)(rect.width >> (shift * 8)));
		for (int shift < 4) Mix((uint8)(rect.height >> (shift * 8)));
		for (int32 y = rect.y; y < rect.y + rect.height; y++)
			for (int32 x = rect.x; x < rect.x + rect.width; x++)
			{
				let p = pixels.Ptr + ((int)y * imageWidth + x) * 4;
				let clear = p[3] == 0;
				for (int c < 4) Mix(clear ? 0 : p[c]);
			}
		// 0 means "never imported".
		return hash == 0 ? 1 : hash;
	}

	static bool AnyAbove(Span<uint8> pixels, int32 imageWidth, ImageRect rect, int32 threshold)
	{
		for (int32 y = rect.y; y < rect.y + rect.height; y++)
			for (int32 x = rect.x; x < rect.x + rect.width; x++)
				if (pixels[((int)y * imageWidth + x) * 4 + 3] > threshold) return true;
		return false;
	}

	/// Whole cells only, row by row from the top-left.
	static bool Grid(SpriteSlicing s, Span<uint8> pixels, int32 width, int32 height, List<ImageRect> outRects, String error)
	{
		if (s.offsetX < 0 || s.offsetY < 0 || s.spacingX < 0 || s.spacingY < 0 || s.offsetX >= width || s.offsetY >= height ||
			s.spacingX > width || s.spacingY > height || s.cellWidth < 0 || s.cellHeight < 0 || s.columns < 0 || s.rows < 0)
		{
			error.Append("The grid offset, spacing or cell settings do not fit the picture.");
			return false;
		}
		int64 cellWidth = s.cellWidth, cellHeight = s.cellHeight;
		if (s.columns > 0 && s.rows > 0)
		{
			cellWidth = ((int64)width - s.offsetX - (int64)s.spacingX * (s.columns - 1)) / s.columns;
			cellHeight = ((int64)height - s.offsetY - (int64)s.spacingY * (s.rows - 1)) / s.rows;
		}
		if (cellWidth <= 0 || cellHeight <= 0 || cellWidth > width - s.offsetX || cellHeight > height - s.offsetY)
		{
			error.AppendF("The grid cells do not fit the {}x{} picture.", width, height);
			return false;
		}
		var columns = (width - s.offsetX + s.spacingX) / (cellWidth + s.spacingX);
		var rows = (height - s.offsetY + s.spacingY) / (cellHeight + s.spacingY);
		if (s.columns > 0 && s.rows > 0) { columns = s.columns; rows = s.rows; }
		if (columns * rows > SpriteSheet.MaxRecords)
		{
			error.AppendF("The grid has {} cells; the limit is {}.", columns * rows, SpriteSheet.MaxRecords);
			return false;
		}
		for (int64 row < rows)
			for (int64 column < columns)
			{
				let rect = ImageRect((int32)(s.offsetX + column * (cellWidth + s.spacingX)), (int32)(s.offsetY + row * (cellHeight + s.spacingY)),
					(int32)cellWidth, (int32)cellHeight);
				if (s.skipEmpty && !AnyAbove(pixels, width, rect, s.alphaThreshold)) continue;
				outRects.Add(rect);
				if (outRects.Count > SpriteSheet.MaxRegions) return true; // Refused by the caller.
			}
		return true;
	}

	/// The boxes of the 8-connected islands of texels above the alpha threshold, close ones merged, in reading order.
	static bool Islands(SpriteSlicing s, Span<uint8> pixels, int32 width, int32 height, List<ImageRect> outRects, ref int ignored, String error)
	{
		if (s.mergeDistance < 0 || s.mergeDistance > SpriteSheet.MaxImageSize || s.minSize < 0)
		{
			error.Append("The merge distance and minimum size cannot be negative.");
			return false;
		}
		let seen = new uint8[(int)width * height];
		defer delete seen;
		let stack = scope List<int32>();
		let boxes = scope List<ImageRect>();
		for (int32 start < (int32)seen.Count)
		{
			if (seen[start] != 0 || pixels[(int)start * 4 + 3] <= s.alphaThreshold) continue;
			if (boxes.Count >= MaxIslands)
			{
				error.AppendF("The picture has more than {} separate islands; raise the alpha threshold or use a grid.", MaxIslands);
				return false;
			}
			seen[start] = 1;
			stack.Add(start);
			int32 left = width, top = height, right = 0, bottom = 0;
			while (!stack.IsEmpty)
			{
				let at = stack.PopBack();
				let x = at % width, y = at / width;
				left = Math.Min(left, x); right = Math.Max(right, x + 1);
				top = Math.Min(top, y); bottom = Math.Max(bottom, y + 1);
				for (int32 ny = Math.Max(0, y - 1); ny <= Math.Min(height - 1, y + 1); ny++)
					for (int32 nx = Math.Max(0, x - 1); nx <= Math.Min(width - 1, x + 1); nx++)
					{
						let next = ny * width + nx;
						if (seen[next] != 0 || pixels[(int)next * 4 + 3] <= s.alphaThreshold) continue;
						seen[next] = 1;
						stack.Add(next);
					}
			}
			boxes.Add(.(left, top, right - left, bottom - top));
		}
		// Merge until stable: a grown box can reach boxes neither of its parts did.
		bool merged = true;
		while (merged)
		{
			merged = false;
			boxes.Sort(scope (a, b) => a.x != b.x ? a.x <=> b.x : (a.y != b.y ? a.y <=> b.y : (a.width != b.width ? a.width <=> b.width : a.height <=> b.height)));
			for (int i < boxes.Count)
			{
				var a = boxes[i];
				if (a.IsEmpty) continue;
				for (int j = i + 1; j < boxes.Count; j++)
				{
					let b = boxes[j];
					if (b.x - (a.x + a.width) > s.mergeDistance) break;
					if (b.IsEmpty) continue;
					let gapX = Math.Max(a.x, b.x) - Math.Min(a.x + a.width, b.x + b.width);
					let gapY = Math.Max(a.y, b.y) - Math.Min(a.y + a.height, b.y + b.height);
					let overlap = gapX < 0 && gapY < 0;
					let near = s.mergeDistance > 0 && gapX <= s.mergeDistance && gapY <= s.mergeDistance;
					if (!overlap && !near) continue;
					let left = Math.Min(a.x, b.x), top = Math.Min(a.y, b.y);
					a = .(left, top, Math.Max(a.x + a.width, b.x + b.width) - left, Math.Max(a.y + a.height, b.y + b.height) - top);
					boxes[i] = a;
					boxes[j] = default;
					merged = true;
				}
			}
			for (int i = boxes.Count - 1; i >= 0; i--)
				if (boxes[i].IsEmpty) boxes.RemoveAt(i);
		}
		for (int i = boxes.Count - 1; i >= 0; i--)
			if (boxes[i].width < s.minSize && boxes[i].height < s.minSize)
			{
				boxes.RemoveAt(i);
				ignored++;
			}
		// Reading order: a row is every box starting above the bottom of its topmost box, ordered left to right.
		boxes.Sort(scope (a, b) => a.y != b.y ? a.y <=> b.y : a.x <=> b.x);
		int first = 0;
		while (first < boxes.Count)
		{
			let limit = boxes[first].y + boxes[first].height;
			int end = first + 1;
			while (end < boxes.Count && boxes[end].y < limit) end++;
			let row = scope List<ImageRect>();
			for (int i = first; i < end; i++) row.Add(boxes[i]);
			row.Sort(scope (a, b) => a.x != b.x ? a.x <=> b.x : a.y <=> b.y);
			outRects.AddRange(row);
			first = end;
		}
		return true;
	}

	static float Overlap(ImageRect a, ImageRect b)
	{
		let shared = a.Intersect(b);
		if (shared.IsEmpty) return 0;
		let both = (int64)shared.width * shared.height;
		return (float)((double)both / ((int64)a.width * a.height + (int64)b.width * b.height - both));
	}

	struct Pair
	{
		public float overlap;
		public int old, cut;
	}

	/// Pairs old records with cuts, strongest evidence first. `matches[i]` is the cut for `old[i]`, or null.
	static void Match(List<SpriteRegion> old, List<ImageRect> oldRects, List<Cut> cuts, Cut[] matches, bool byPlace)
	{
		// Same pixels in the same place.
		let places = scope Dictionary<uint64, Cut>();
		// Coordinates stay far inside 16 bits' range, so a key names one rectangle.
		uint64 Key(ImageRect r) => (uint64)(uint16)r.x | ((uint64)(uint16)r.y << 16) | ((uint64)(uint16)r.width << 32) | ((uint64)(uint16)r.height << 48);
		for (let cut in cuts)
			places[Key(cut.rect)] = cut;
		Cut At(ImageRect r) => places.TryGetValue(Key(r), let cut) && !cut.matched ? cut : null;
		void Take(int i, Cut cut) { matches[i] = cut; cut.matched = true; }
		for (int i < old.Count)
			if (let cut = At(oldRects[i]))
				if (cut.hash == old[i].hash) Take(i, cut);
		// Same pixels elsewhere. Identical copies cannot be told apart, so they pair up in order: older region first,
		// earlier cut first.
		let first = scope Dictionary<uint64, int>();
		let next = scope int[cuts.Count];
		for (int c = cuts.Count - 1; c >= 0; c--)
		{
			if (cuts[c].matched) continue;
			next[c] = first.TryGetValue(cuts[c].hash, let after) ? after : -1;
			first[cuts[c].hash] = c;
		}
		for (int i < old.Count)
			if (matches[i] == null && first.TryGetValue(old[i].hash, let c) && c >= 0)
			{
				first[old[i].hash] = next[c];
				Take(i, cuts[c]);
			}
		if (!byPlace) return;
		// Edited in place.
		for (int i < old.Count)
			if (matches[i] == null)
				if (let cut = At(oldRects[i]))
					Take(i, cut);
		// Re-cut: the best overlaps first; ties go to the older region, then the earlier cut.
		let pairs = scope List<Pair>();
		for (int i < old.Count)
		{
			if (matches[i] != null) continue;
			for (int c < cuts.Count)
			{
				if (cuts[c].matched) continue;
				let overlap = Overlap(oldRects[i], cuts[c].rect);
				if (overlap >= MinOverlap) pairs.Add(.() { overlap = overlap, old = i, cut = c });
			}
		}
		pairs.Sort(scope (a, b) => a.overlap != b.overlap ? b.overlap <=> a.overlap : (a.old != b.old ? a.old <=> b.old : a.cut <=> b.cut));
		for (let pair in pairs)
			if (matches[pair.old] == null && !cuts[pair.cut].matched)
				Take(pair.old, cuts[pair.cut]);
	}

	/// The next unused `<prefix>_<n>` from `number`; names of removed regions are not handed out again.
	static void NewName(SpriteSheet sheet, StringView prefix, HashSet<String> used, ref int number, String outName)
	{
		repeat
		{
			outName.Clear();
			outName.AppendF("{}_{}", prefix, number++);
		}
		while (used.Contains(outName));
	}

	/// Applies the sheet's slicing to the picture. On failure the sheet is unchanged. A manual sheet keeps its regions
	/// and only refreshes their hashes; coordinates stay put relative to the picture's top-left corner when its height
	/// changes. `name` stands in for an empty prefix.
	public static bool Apply(SpriteSheet sheet, Span<uint8> pixels, int32 width, int32 height, StringView name, SpriteImportReport report, String error)
	{
		report.Clear();
		if (width <= 0 || height <= 0 || width > SpriteSheet.MaxImageSize || height > SpriteSheet.MaxImageSize ||
			pixels.Length != (int)width * height * 4)
		{
			error.AppendF("Cannot slice a {}x{} picture.", width, height);
			return false;
		}
		let s = sheet.slicing;
		if (s.alphaThreshold < 0 || s.alphaThreshold > 254 || !s.pivot.x.IsFinite || !s.pivot.y.IsFinite)
		{
			error.Append("The alpha threshold must be 0..254 and the pivot finite.");
			return false;
		}
		let prefix = scope String(s.prefix.IsEmpty ? name : (StringView)s.prefix);
		// Leave room for "_<n>".
		if (!SpriteSheet.IsValidName(prefix) || prefix.Length > SpriteSheet.MaxNameLength - 8)
		{
			error.AppendF("'{}' cannot be used to name regions; set another prefix.", prefix);
			return false;
		}
		let rects = scope List<ImageRect>();
		int ignored = 0;
		if (s.mode == .Grid && !Grid(s, pixels, width, height, rects, error)) return false;
		if (s.mode == .Auto && !Islands(s, pixels, width, height, rects, ref ignored, error)) return false;
		if (rects.Count > SpriteSheet.MaxRegions)
		{
			error.AppendF("Slicing makes more than {} regions.", SpriteSheet.MaxRegions);
			return false;
		}

		let oldHeight = sheet.height > 0 ? sheet.height : height;
		let manual = scope List<ImageRect>();
		let dropped = scope List<SpriteRegion>();
		let live = scope List<SpriteRegion>(), gone = scope List<SpriteRegion>();
		let liveRects = scope List<ImageRect>(), goneRects = scope List<ImageRect>();
		for (let region in sheet.regions)
		{
			if (s.mode == .Manual) continue;
			if (region.manual) manual.Add(region.rect.ToImage(oldHeight));
			else { live.Add(region); liveRects.Add(region.rect.ToImage(oldHeight)); }
		}
		for (let region in sheet.retired)
		{
			if (s.mode == .Manual) continue;
			if (region.manual) dropped.Add(region);
			else { gone.Add(region); goneRects.Add(region.rect.ToImage(oldHeight)); }
		}

		let cuts = scope List<Cut>();
		defer { ClearAndDeleteItems!(cuts); }
		for (let rect in rects)
		{
			let cut = new Cut();
			cut.rect = rect;
			cut.hash = HashPixels(pixels, width, rect);
			cuts.Add(cut);
		}
		let liveMatches = scope Cut[live.Count];
		Match(live, liveRects, cuts, liveMatches, true);
		// Among the slices no region claimed: a hand-cut region stands in for the one it came from, and a region removed
		// by hand keeps its pixels, or whatever is now in its place, from coming back.
		CutLoop: for (let cut in cuts)
		{
			if (cut.matched) continue;
			for (let kept in manual)
				if (Overlap(kept, cut.rect) >= MinOverlap) { cut.matched = true; continue CutLoop; }
			for (let region in dropped)
				if (region.hash == cut.hash) { cut.matched = true; continue CutLoop; }
			for (let region in dropped)
				if (Overlap(region.rect.ToImage(oldHeight), cut.rect) >= MinOverlap)
				{
					cut.matched = true;
					report.messages.Add(new $"New pixels where region {region.id} '{region.name}' was removed by hand were not sliced; restore it to use them.");
					continue CutLoop;
				}
		}
		// A removed region comes back only with its own pixels.
		let goneMatches = scope Cut[gone.Count];
		Match(gone, goneRects, cuts, goneMatches, false);

		int additions = 0, revivals = 0, removals = 0;
		for (let cut in cuts) if (!cut.matched) additions++;
		for (let match in goneMatches) if (match != null) revivals++;
		for (let match in liveMatches) if (match == null) removals++;
		if (sheet.regions.Count - removals + revivals + additions > SpriteSheet.MaxRegions ||
			sheet.regions.Count + sheet.retired.Count + additions > SpriteSheet.MaxRecords || (uint64)sheet.nextId + (uint64)additions >= uint32.MaxValue)
		{
			error.Append("The sprite sheet is full.");
			return false;
		}

		// Nothing can fail from here on. Everything unmatched keeps its place from the top-left corner.
		let shift = height - oldHeight;
		for (let region in sheet.regions) region.rect.y += shift;
		for (let region in sheet.retired) region.rect.y += shift;
		sheet.width = width;
		sheet.height = height;

		for (int i < live.Count)
		{
			let region = live[i];
			let cut = liveMatches[i];
			if (cut == null)
			{
				sheet.Retire(region);
				report.removed++;
				report.messages.Add(new $"Region {region.id} '{region.name}' was removed: no slice matches its pixels or place.");
				continue;
			}
			if (cut.hash != region.hash) report.changed++;
			else if (cut.rect.x != liveRects[i].x || cut.rect.y != liveRects[i].y) report.moved++;
			else report.kept++;
			region.rect = .FromImage(cut.rect, height);
			region.hash = cut.hash;
		}
		// Hand-cut regions (all of them on a manual sheet) only learn their new pixels.
		for (let region in sheet.regions)
			if (s.mode == .Manual || region.manual)
			{
				let hash = region.rect.Inside(width, height) ? HashPixels(pixels, width, region.rect.ToImage(height)) : 0;
				if (hash != 0 && region.hash != 0 && hash != region.hash)
				{
					report.changed++;
					report.messages.Add(new $"Region {region.id} '{region.name}' was cut by hand and its pixels changed; check its rectangle.");
				}
				else report.kept++;
				region.hash = hash;
			}

		let used = scope HashSet<String>();
		for (let region in sheet.regions) used.Add(region.name);
		int number = 0;
		for (int i < gone.Count)
		{
			let cut = goneMatches[i];
			if (cut == null) continue;
			let region = gone[i];
			sheet.retired.Remove(region);
			region.redirect = 0;
			region.rect = .FromImage(cut.rect, height);
			if (used.Contains(region.name))
			{
				for (let other in sheet.retired) used.Add(other.name);
				let fresh = NewName(sheet, prefix, used, ref number, .. scope .());
				region.name.Set(fresh);
			}
			SpriteSheet.InsertById(sheet.regions, region);
			used.Add(region.name);
			report.revived++;
		}
		for (let region in sheet.retired) used.Add(region.name);
		for (let cut in cuts)
		{
			if (cut.matched) continue;
			let region = new SpriteRegion();
			region.id = sheet.nextId++;
			// Counting from the ID keeps a name that was renamed away from going to another region.
			number = Math.Max(number, (int)region.id - 1);
			NewName(sheet, prefix, used, ref number, region.name);
			used.Add(region.name);
			region.rect = .FromImage(cut.rect, height);
			region.pivot = s.pivot;
			region.hash = cut.hash;
			sheet.regions.Add(region);
			report.added++;
		}
		if (ignored > 0)
			report.messages.Add(new $"Ignored {ignored} islands smaller than {s.minSize} texels.");
		sheet.Diagnose(report.messages);
		return true;
	}

	/// Reads the sheet's picture (loose or packed) and applies the slicing; the sheet is not saved.
	public static bool Reimport(SpriteSheet sheet, StringView assetPath, SpriteImportReport report, String error)
	{
		if (!SpriteSheet.IsValidSource(sheet.source)) { error.Append("The sprite sheet has no usable source picture."); return false; }
		let path = sheet.SourcePath(assetPath, .. scope .());
		int32 width = 0, height = 0;
		let pixels = Native.tn_image_load(path.CStr(), &width, &height);
		if (pixels == null) { error.AppendF("Could not read the picture {}.", path); return false; }
		defer Native.tn_image_free(pixels);
		if (width > SpriteSheet.MaxImageSize || height > SpriteSheet.MaxImageSize)
		{
			error.AppendF("{} is larger than {} texels.", path, SpriteSheet.MaxImageSize);
			return false;
		}
		let stem = Path.GetFileNameWithoutExtension(sheet.source, .. scope .());
		return Apply(sheet, .(pixels, (int)width * height * 4), width, height, stem, report, error);
	}
}
