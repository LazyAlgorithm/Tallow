using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.2 headless gate (`--sprite-atlas-test`): packing with padding, extrusion, rotation, trim and mip spacing,
/// deterministic cooked bytes read loose and packed, the strict formats, and repacking after a reimport.
static class SpriteAtlasTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D9.2 sprite-atlas: {what}"); }
	}

	/// A top-row-first RGBA8 picture.
	class Picture
	{
		public int32 width, height;
		public uint8[] pixels ~ delete _;

		public this(int32 width, int32 height)
		{
			this.width = width; this.height = height;
			pixels = new uint8[(int)width * height * 4];
		}

		/// A block whose every texel is different, so a turned or shifted copy cannot pass.
		public void Stamp(int32 x, int32 y, int32 w, int32 h, int shade)
		{
			for (int32 row < h)
				for (int32 column < w)
				{
					let p = pixels.CArray() + ((int)(y + row) * width + x + column) * 4;
					p[0] = (uint8)shade; p[1] = (uint8)(column + 1); p[2] = (uint8)(row + 1); p[3] = 255;
				}
		}

		public void Solid(int32 x, int32 y, int32 w, int32 h, int shade)
		{
			for (int32 row < h)
				for (int32 column < w)
				{
					let p = pixels.CArray() + ((int)(y + row) * width + x + column) * 4;
					p[0] = (uint8)shade; p[1] = (uint8)(255 - shade); p[2] = 7; p[3] = 255;
				}
		}

		public uint32 At(int32 x, int32 y) => *(uint32*)(pixels.CArray() + ((int)y * width + x) * 4);

		public void Write(StringView path) => Check(Native.tn_image_write_png(path.ToScopeCStr!(), pixels.CArray(), width, height), scope $"write {path}");
	}

	static uint32 PageAt(SpriteAtlasPage page, int32 x, int32 y) => *(uint32*)(page.pixels.CArray() + ((int)y * page.width + x) * 4);

	/// Writes a picture and imports a sheet of it, by alpha islands or (with no picture regions wanted) by hand.
	static void MakeSheet(StringView folder, StringView name, Picture picture, SpriteSliceMode mode, SpriteSheet sheet)
	{
		let error = scope String();
		picture.Write(scope $"{folder}/{name}.png");
		sheet.source.Set(scope $"{name}.png");
		sheet.slicing.mode = mode;
		Check(SpriteSlicer.Reimport(sheet, scope $"{folder}/{name}.tsprites", scope .(), error), scope $"import {name} {error}");
	}

	static void SaveSheet(StringView folder, StringView name, SpriteSheet sheet)
	{
		let error = scope String();
		Check(sheet.Save(scope $"{folder}/{name}.tsprites", error), scope $"save {name} {error}");
	}

	/// Every packed texel, found through `PagePoint`, is the source texel; the margin repeats the edges.
	static bool Matches(SpriteAtlas atlas, SpriteAtlasEntry e, SpriteRect source, Picture picture)
	{
		let page = atlas.pages[e.page];
		for (int32 ty < e.trim.height)
			for (int32 tx < e.trim.width)
			{
				let at = e.PagePoint((tx + 0.5f) / e.trim.width, (ty + 0.5f) / e.trim.height);
				let x = (int32)Math.Floor(at.x), y = page.height - 1 - (int32)Math.Floor(at.y);
				let sourceY = picture.height - 1 - (source.y + e.trim.y + ty);
				if (PageAt(page, x, y) != picture.At(source.x + e.trim.x + tx, sourceY)) return false;
			}
		let margin = atlas.settings.extrude;
		let top = page.height - e.rect.y - e.rect.height;
		for (int32 y = top - margin; y < top + e.rect.height + margin; y++)
			for (int32 x = e.rect.x - margin; x < e.rect.x + e.rect.width + margin; x++)
			{
				if (x < 0 || y < 0 || x >= page.width || y >= page.height) return false;
				if (PageAt(page, x, y) != PageAt(page, Math.Clamp(x, e.rect.x, e.rect.x + e.rect.width - 1),
					Math.Clamp(y, top, top + e.rect.height - 1)))
					return false;
			}
		return true;
	}

	/// No two blocks of a page come closer than the padding.
	static bool Separated(SpriteAtlas atlas)
	{
		let extrude = atlas.settings.extrude, padding = atlas.settings.padding;
		for (int i < atlas.entries.Count)
			for (int j = i + 1; j < atlas.entries.Count; j++)
			{
				let a = atlas.entries[i], b = atlas.entries[j];
				if (a.page != b.page) continue;
				let near = extrude * 2 + padding;
				if (a.rect.x < b.rect.x + b.rect.width + near && b.rect.x < a.rect.x + a.rect.width + near &&
					a.rect.y < b.rect.y + b.rect.height + near && b.rect.y < a.rect.y + a.rect.height + near)
					return false;
			}
		return true;
	}

	static bool PowerOfTwoPages(SpriteAtlas atlas)
	{
		for (let page in atlas.pages)
			if (!SpriteAtlasSettings.IsPageSize(page.width) || !SpriteAtlasSettings.IsPageSize(page.height) ||
				page.width > atlas.settings.maxSize || page.height > atlas.settings.maxSize)
				return false;
		return true;
	}

	static bool Build(SpriteAtlasDefinition definition, StringView path, SpriteAtlas atlas, SpriteAtlasReport report, String error)
	{
		error.Clear();
		return SpriteAtlasPacker.Build(definition, path, null, atlas, report, error);
	}

	static void Packing(StringView folder)
	{
		let error = scope String();
		let report = scope SpriteAtlasReport();
		let heroPicture = scope Picture(64, 48);
		heroPicture.Stamp(1, 1, 8, 16, 1);
		heroPicture.Stamp(14, 1, 12, 6, 2);
		heroPicture.Stamp(32, 1, 5, 5, 3);
		heroPicture.Stamp(1, 30, 20, 3, 4);
		let hero = scope SpriteSheet();
		MakeSheet(folder, "hero", heroPicture, .Auto, hero);
		hero.pixelsPerUnit = 16;
		hero.SetPivot(1, .(0, 1), error);
		SaveSheet(folder, "hero", hero);

		let uiPicture = scope Picture(48, 24);
		uiPicture.Stamp(2, 2, 8, 8, 5);      // inside "panel" (12x12 at the top left)
		uiPicture.Stamp(19, 2, 6, 5, 6);     // inside "padded" (16x16 from x 16)
		let ui = scope SpriteSheet();
		MakeSheet(folder, "ui", uiPicture, .Manual, ui);
		Check(ui.AddRegion(.(0, 12, 12, 12), "panel", error) case .Ok, "panel region");
		Check(ui.AddRegion(.(16, 8, 16, 16), "padded", error) case .Ok, "padded region");
		Check(ui.AddRegion(.(34, 0, 8, 8), "blank", error) case .Ok, "blank region");
		ui.SetBorder(1, .(3, 3, 3, 3), error);
		SaveSheet(folder, "ui", ui);

		let definition = scope SpriteAtlasDefinition();
		definition.settings.maxSize = 128;
		definition.settings.padding = 3;
		definition.settings.extrude = 2;
		definition.settings.trim = true;
		Check(definition.AddSheet("ui.tsprites", error) && definition.AddSheet("hero.tsprites", error) &&
			!definition.AddSheet("ui.tsprites", error) && !definition.AddSheet("../x.tsprites", error) &&
			definition.sheets[0] == "hero.tsprites", "sheets are unique, inside the folder and ordered");
		let path = scope $"{folder}/all.tatlas";
		let atlas = scope SpriteAtlas();
		Check(Build(definition, path, atlas, report, error), scope $"build {error}");
		Check(atlas.entries.Count == 7 && atlas.pages.Count == 1 && report.added == 7 && report.messages.IsEmpty, "one page holds every region");
		Check(PowerOfTwoPages(atlas) && atlas.pages[0].width * atlas.pages[0].height <= 64 * 64, "the page is a small power of two");
		bool pixels = true, keys = true;
		for (let sheet in SpriteSheet[2](hero, ui))
		{
			let name = sheet == hero ? "hero.tsprites" : "ui.tsprites";
			for (let region in sheet.regions)
			{
				let e = atlas.Find(name, region.id);
				if (e == null || e.name != region.name) { keys = false; continue; }
				pixels &= !e.rotated && Matches(atlas, e, region.rect, sheet == hero ? heroPicture : uiPicture);
			}
		}
		Check(keys, "entries are keyed by sheet and region ID");
		Check(pixels, "packed texels and extruded margins match the pictures");
		Check(Separated(atlas), "blocks keep the padding between them");
		Check(atlas.Find("hero.tsprites", 99) == null && atlas.Find("none.tsprites", 1) == null, "unknown keys find nothing");
		Check(atlas.sheets[0].pixelsPerUnit == 16 && atlas.Find("hero.tsprites", 1).pivot == .(0, 1), "pivots and pixels per unit are carried");

		let panel = atlas.Find("ui.tsprites", 1);
		Check(panel != null && panel.trim == .(0, 0, 12, 12) && panel.border == .(3, 3, 3, 3), "a nine-slice region is not trimmed");
		let padded = atlas.Find("ui.tsprites", 2);
		Check(padded != null && padded.trim == .(3, 9, 6, 5) && padded.sourceWidth == 16 && padded.sourceHeight == 16 &&
			padded.LocalPoint(0, 0) == .(-5, 1) && padded.LocalPoint(1, 1) == .(1, 6), "trimming keeps the untrimmed origin");
		let blank = atlas.Find("ui.tsprites", 3);
		Check(blank != null && blank.trim == .(0, 0, 1, 1), "a clear region trims to one texel");

		let bytes = scope List<uint8>(), again = scope List<uint8>();
		atlas.Serialize(bytes);
		let reversed = scope SpriteAtlasDefinition();
		reversed.settings.CopyFrom(definition.settings);
		reversed.AddSheet("hero.tsprites", error);
		reversed.AddSheet("ui.tsprites", error);
		let second = scope SpriteAtlas();
		Build(reversed, path, second, report, error);
		second.Serialize(again);
		Check(Same(bytes, again), "equal inputs give identical cooked bytes");

		definition.settings.trim = false;
		Check(Build(definition, path, second, report, error) && second.Find("ui.tsprites", 2).trim == .(0, 0, 16, 16) &&
			Matches(second, second.Find("ui.tsprites", 2), ui.Find(2).rect, uiPicture), scope $"untrimmed regions are whole {error}");
		definition.settings.padding = 0;
		definition.settings.extrude = 0;
		Check(Build(definition, path, second, report, error) && Separated(second), "no padding or extrusion");

		definition.settings.maxSize = 16;
		definition.settings.extrude = 1;
		let before = second.entries.Count;
		Check(!Build(definition, path, second, report, error) && error.Contains("hero.tsprites") && error.Contains("page") &&
			second.entries.Count == before, scope $"a region larger than a page is refused by name {error}");
		definition.settings.maxSize = 100;
		Check(!Build(definition, path, second, report, error), "a page size that is not a power of two is refused");
		definition.settings.maxSize = 64;
		definition.AddSheet("gone.tsprites", error);
		Check(!Build(definition, path, second, report, error) && error.Contains("gone.tsprites"), "a missing sheet is diagnosed");

		let empty = scope SpriteAtlasDefinition();
		Check(Build(empty, path, second, report, error) && second.pages.IsEmpty && second.entries.IsEmpty, "an empty atlas builds");
	}

	static bool Same(List<uint8> a, List<uint8> b)
	{
		if (a.Count != b.Count) return false;
		for (int i < a.Count)
			if (a[i] != b[i]) return false;
		return true;
	}

	static void RotationAndPages(StringView folder)
	{
		let error = scope String();
		let report = scope SpriteAtlasReport();
		let picture = scope Picture(64, 80);
		picture.Stamp(0, 0, 56, 6, 1);
		picture.Stamp(0, 10, 6, 56, 2);
		picture.Stamp(10, 10, 6, 56, 3);
		picture.Stamp(20, 10, 40, 9, 4);
		let bars = scope SpriteSheet();
		MakeSheet(folder, "bars", picture, .Auto, bars);
		SaveSheet(folder, "bars", bars);
		let definition = scope SpriteAtlasDefinition();
		definition.AddSheet("bars.tsprites", error);
		definition.settings.maxSize = 64;
		let path = scope $"{folder}/bars.tatlas";
		let upright = scope SpriteAtlas(), turned = scope SpriteAtlas();
		Check(Build(definition, path, upright, report, error), scope $"upright {error}");
		definition.settings.rotation = .Allow;
		Check(Build(definition, path, turned, report, error), scope $"turned {error}");
		bool never = true, matches = true;
		int rotations = 0;
		for (let region in bars.regions)
		{
			let a = upright.Find(0, region.id), b = turned.Find(0, region.id);
			never &= !a.rotated;
			if (b.rotated) rotations++;
			matches &= Matches(upright, a, region.rect, picture) && Matches(turned, b, region.rect, picture);
		}
		Check(never, "the never policy keeps every region upright");
		Check(rotations > 0 && turned.pages.Count <= upright.pages.Count, scope $"the allow policy turns regions that pack better ({rotations})");
		Check(matches && Separated(turned) && Separated(upright), "turned texels are found through PagePoint");

		let tiles = scope Picture(80, 64);
		for (int32 i < 20) tiles.Stamp((i % 5) * 16, (i / 5) * 16, 14, 14, i + 1);
		let many = scope SpriteSheet();
		MakeSheet(folder, "many", tiles, .Auto, many);
		SaveSheet(folder, "many", many);
		let paged = scope SpriteAtlasDefinition();
		paged.AddSheet("many.tsprites", error);
		paged.settings.maxSize = 32;
		// 16-texel blocks, four to a page.
		paged.settings.padding = 0;
		let atlas = scope SpriteAtlas();
		Check(Build(paged, scope $"{folder}/many.tatlas", atlas, report, error) && atlas.pages.Count == 5 && atlas.entries.Count == 20 &&
			PowerOfTwoPages(atlas), scope $"regions spill into more pages ({atlas.pages.Count}) {error}");
		bool all = true;
		for (let region in many.regions) all &= atlas.Find(0, region.id) != null && Matches(atlas, atlas.Find(0, region.id), region.rect, tiles);
		Check(all && Separated(atlas), "every page holds its regions");
	}

	/// Box-filtered mip texels that bilinear sampling inside a region can read are made only of that region's colour.
	static bool MipClean(SpriteAtlas atlas, SpriteAtlasEntry e, uint32 color, int32 level)
	{
		let page = atlas.pages[e.page];
		let step = (int32)1 << level;
		let top = page.height - e.rect.y - e.rect.height;
		// Mip texel centres bracketing the first and last base position of the region.
		int32 First(int32 start) => (int32)Math.Floor((float)start / step - 0.5f);
		int32 Last(int32 end) => (int32)Math.Floor((float)end / step - 0.5f) + 1;
		for (int32 my = First(top); my <= Last(top + e.rect.height); my++)
			for (int32 mx = First(e.rect.x); mx <= Last(e.rect.x + e.rect.width); mx++)
				for (int32 y = my * step; y < (my + 1) * step; y++)
					for (int32 x = mx * step; x < (mx + 1) * step; x++)
						if (x < 0 || y < 0 || x >= page.width || y >= page.height || PageAt(page, x, y) != color) return false;
		return true;
	}

	static void Mips(StringView folder)
	{
		let error = scope String();
		let report = scope SpriteAtlasReport();
		let picture = scope Picture(96, 64);
		(int32 x, int32 y, int32 w, int32 h)[6] blocks = .((0, 0, 13, 7), (20, 0, 3, 21), (30, 0, 16, 16), (52, 0, 9, 9), (66, 0, 1, 1), (0, 30, 25, 5));
		for (int32 i < 6) picture.Solid(blocks[i].x, blocks[i].y, blocks[i].w, blocks[i].h, 30 + i * 20);
		let sheet = scope SpriteSheet();
		MakeSheet(folder, "mips", picture, .Auto, sheet);
		SaveSheet(folder, "mips", sheet);
		let definition = scope SpriteAtlasDefinition();
		definition.AddSheet("mips.tsprites", error);
		definition.settings.maxSize = 256;
		definition.settings.mipLevels = 3;
		definition.settings.padding = 1;
		definition.settings.rotation = .Allow;
		let atlas = scope SpriteAtlas();
		Check(Build(definition, scope $"{folder}/mips.tatlas", atlas, report, error) && atlas.entries.Count == 6, scope $"mip atlas {error}");
		bool aligned = true, clean = true;
		for (let region in sheet.regions)
		{
			let e = atlas.Find(0, region.id);
			if (e == null) { clean = false; continue; }
			let page = atlas.pages[e.page];
			aligned &= e.rect.x % 8 == 0 && (page.height - e.rect.y - e.rect.height) % 8 == 0 && page.width % 8 == 0 && page.height % 8 == 0;
			let color = picture.At(region.rect.x, picture.height - 1 - region.rect.y);
			for (int32 level = 0; level <= 3; level++)
				clean &= MipClean(atlas, e, color, level);
		}
		Check(aligned, "mip spacing puts regions on the mip grid");
		Check(clean, "no mip level up to the setting mixes neighbouring regions");
	}

	static void Repacking(StringView folder)
	{
		let error = scope String();
		let report = scope SpriteAtlasReport();
		let resolution = scope SpriteResolution();
		let strip = scope Picture(48, 8);
		for (int32 i < 5) strip.Stamp(i * 8, 0, 8, 8, i + 1);
		strip.Write(scope $"{folder}/walk.png");
		let sheet = scope SpriteSheet();
		sheet.source.Set("walk.png");
		sheet.slicing.mode = .Grid;
		sheet.slicing.cellWidth = 8; sheet.slicing.cellHeight = 8;
		let sheetPath = scope $"{folder}/walk.tsprites";
		SpriteSlicer.Reimport(sheet, sheetPath, scope .(), error);
		sheet.Rename(2, "blink", error);
		sheet.Rename(3, "jump", error);
		SaveSheet(folder, "walk", sheet);
		let definition = scope SpriteAtlasDefinition();
		definition.AddSheet("walk.tsprites", error);
		definition.settings.rotation = .Allow;
		let path = scope $"{folder}/walk.tatlas";
		let cooked = scope $"{folder}/walk.tatlasc";
		Check(definition.Save(path, error), scope $"save the definition {error}");
		error.Clear();
		Check(SpriteAtlasPacker.Cook(path, report, error) && report.added == 5 && report.messages.IsEmpty && File.Exists(cooked),
			scope $"first cook {error}");
		let first = scope List<uint8>();
		File.ReadAll(cooked, first);
		error.Clear();
		Check(SpriteAtlasPacker.Cook(path, report, error) && report.kept == 5 && report.moved == 0 && report.added == 0 && report.removed == 0,
			"cooking again changes nothing");
		let second = scope List<uint8>();
		File.ReadAll(cooked, second);
		Check(Same(first, second), "recooking gives identical bytes");

		// "blink" goes, later frames close the gap, and a taller row of new art arrives below.
		let packed = scope Picture(48, 24);
		packed.Stamp(0, 0, 8, 8, 1);
		packed.Stamp(8, 0, 8, 8, 3); packed.Stamp(16, 0, 8, 8, 4); packed.Stamp(24, 0, 8, 8, 5);
		packed.Stamp(0, 8, 8, 16, 9);
		packed.Write(scope $"{folder}/walk.png");
		error.Clear();
		Check(!SpriteAtlasPacker.Cook(path, report, error) && error.Contains("reimport"), scope $"a sheet behind its picture is refused {error}");
		let kept = scope List<uint8>();
		File.ReadAll(cooked, kept);
		Check(Same(first, kept), "a failed cook keeps the previous atlas");

		sheet.slicing.cellHeight = 8;
		let imported = scope SpriteImportReport();
		error.Clear();
		Check(SpriteSlicer.Reimport(sheet, sheetPath, imported, error) && imported.removed == 1, scope $"reimport {error}");
		sheet.Rename(3, "leap", error);
		SaveSheet(folder, "walk", sheet);
		error.Clear();
		Check(SpriteAtlasPacker.Cook(path, report, error), scope $"repack {error}");
		Check(report.removed == 1 && report.renamed == 1 && report.added == 2 && report.kept + report.moved == 4,
			scope $"repack counts ({report.kept}/{report.moved}/{report.added}/{report.removed}/{report.renamed})");
		let atlas = scope SpriteAtlas();
		Check(atlas.Load(cooked, error), scope $"load the repacked atlas {error}");
		bool survive = true;
		for (let id in uint32[4](1, 3, 4, 5))
		{
			let e = atlas.Find("walk.tsprites", id);
			survive &= e != null && sheet.Find(id) != null && Matches(atlas, e, sheet.Find(id).rect, packed);
		}
		// The same IDs still show the pixels they showed before the repack.
		let old = scope SpriteAtlas();
		old.Parse(first, error);
		for (let id in uint32[4](1, 3, 4, 5))
		{
			let a = old.Find(0, id), b = atlas.Find(0, id);
			survive &= a != null && b != null && a.hash == b.hash;
		}
		Check(survive, "unchanged region IDs survive repacking");
		bool diagnosed = false, renamed = false;
		for (let message in report.messages)
		{
			diagnosed |= message.Contains("'blink'") && message.Contains("removed") && message.Contains("Remap");
			renamed |= message.Contains("'jump'") && message.Contains("'leap'");
		}
		Check(atlas.Find(0, 2) == null && diagnosed, "a removed region leaves a diagnostic that says how to resolve it");
		Check(renamed && atlas.Find(0, 3).name == "leap", "a renamed region is diagnosed");

		Check(sheet.Remap(2, 4, error), "remap the removed region");
		sheet.Resolve(2, "blink", resolution);
		Check(resolution.status == .Remapped && atlas.Find(0, resolution.region.id) != null, "the remapped reference finds an entry");

		// A hand-cut region that no longer fits is left out, and pixels changed behind the sheet's back are reported.
		Check(sheet.AddRegion(.(40, 0, 8, 8), "edge", error) case .Ok, "hand-cut region");
		SaveSheet(folder, "walk", sheet);
		SpriteAtlasPacker.Cook(path, report, error);
		packed.Stamp(0, 0, 8, 8, 70);
		packed.Write(scope $"{folder}/walk.png");
		error.Clear();
		Check(SpriteAtlasPacker.Cook(path, report, error) && report.messages.Count == 1 && report.messages[0].Contains("reimport"),
			scope $"stale pixels are reported {error}");
		let smaller = scope Picture(32, 24);
		smaller.Stamp(0, 0, 8, 8, 1);
		smaller.Stamp(8, 0, 8, 8, 3); smaller.Stamp(16, 0, 8, 8, 4); smaller.Stamp(24, 0, 8, 8, 5);
		smaller.Stamp(0, 8, 8, 16, 9);
		smaller.Write(scope $"{folder}/walk.png");
		SpriteSlicer.Reimport(sheet, sheetPath, imported, error);
		SaveSheet(folder, "walk", sheet);
		error.Clear();
		bool leftOut = false;
		Check(SpriteAtlasPacker.Cook(path, report, error) && report.removed == 1, scope $"cook with a cut-off region {error}");
		for (let message in report.messages) leftOut |= message.Contains("'edge'") && message.Contains("left out");
		Check(leftOut, "a region outside the picture is left out by name");

		definition.RemoveSheet("walk.tsprites");
		definition.Save(path, error);
		Check(SpriteAtlasPacker.Cook(path, report, error) && report.removed > 0 && report.messages.Count == report.removed &&
			report.messages[0].Contains("with its sheet"), "entries of a dropped sheet are reported");
		File.WriteAllText(cooked, "junk");
		Check(SpriteAtlasPacker.Cook(path, report, error) && report.messages.Count == 1 && atlas.Load(cooked, error),
			"a damaged previous atlas is reported and replaced");
	}

	static void Formats(StringView folder)
	{
		let error = scope String();
		let definition = scope SpriteAtlasDefinition();
		definition.settings.maxSize = 512;
		definition.settings.mipLevels = 2;
		definition.settings.rotation = .Allow;
		definition.settings.trim = true;
		definition.settings.alphaThreshold = 8;
		definition.AddSheet("art/b sheet.tsprites", error);
		definition.AddSheet("a.tsprites", error);
		let text = definition.ToText(.. scope .());
		let loaded = scope SpriteAtlasDefinition();
		Check(loaded.Parse(text, error) && loaded.ToText(.. scope .()) == text, scope $"definition round trip {error}");
		Check(loaded.Parse(scope String(text)..Replace("\n", "\r\n"), error) && loaded.ToText(.. scope .()) == text, "CRLF definition");
		void Edited(StringView from, StringView to, StringView what)
		{
			let changed = scope String(text);
			let at = changed.IndexOf(from);
			Check(at >= 0, scope $"fixture text for {what}");
			if (at < 0) return;
			changed.Remove(at, from.Length);
			changed.Insert(at, to);
			let message = scope String();
			Check(!loaded.Parse(changed, message) && !message.IsEmpty && loaded.ToText(.. scope .()) == text, scope $"refused and unchanged: {what}");
		}
		Edited("tatlas 1 0", "tatlas 1 1", "future minor");
		Edited("tatlas 1 0", "atlas 1 0", "wrong header");
		Edited("size 512", "size 500", "bad page size");
		Edited("mips 2", "mips 9", "too many mip levels");
		Edited("rotation allow", "rotation maybe", "unknown rotation policy");
		Edited("a.tsprites", "../a.tsprites", "sheet outside the folder");
		Edited("art/b sheet.tsprites", "a.tsprites", "duplicate sheet");
		Edited("sheet \"a", "page \"a", "unknown line");
		Check(!loaded.Parse(text.Substring(0, text.IndexOf("mips")), scope .()), "truncated definition");

		let picture = scope Picture(16, 8);
		picture.Stamp(0, 0, 6, 6, 1);
		picture.Stamp(8, 0, 6, 6, 2);
		let sheet = scope SpriteSheet();
		MakeSheet(folder, "pair", picture, .Auto, sheet);
		SaveSheet(folder, "pair", sheet);
		let pair = scope SpriteAtlasDefinition();
		pair.AddSheet("pair.tsprites", error);
		let atlas = scope SpriteAtlas();
		Build(pair, scope $"{folder}/pair.tatlas", atlas, scope .(), error);
		let bytes = scope List<uint8>();
		atlas.Serialize(bytes);
		let read = scope SpriteAtlas();
		let again = scope List<uint8>();
		Check(read.Parse(bytes, error), scope $"cooked parse {error}");
		read.Serialize(again);
		Check(Same(bytes, again), "cooked bytes round trip");
		void Refused(List<uint8> data, StringView what)
		{
			let message = scope String();
			let unchanged = scope List<uint8>();
			let ok = !read.Parse(data, message);
			read.Serialize(unchanged);
			Check(ok && !message.IsEmpty && Same(unchanged, bytes), scope $"refused and unchanged: {what}");
		}
		void Reseal(List<uint8> data)
		{
			let crc = PackFile.Crc32(.(data.Ptr, data.Count - 4));
			for (int i < 4) data[data.Count - 4 + i] = (uint8)(crc >> (i * 8));
		}
		let bad = scope List<uint8>();
		void Fresh() { bad.Clear(); bad.AddRange(bytes); }
		Fresh(); bad[bad.Count / 2] ^= 1; Refused(bad, "flipped bit");
		Fresh(); bad.Count = bad.Count - 9; Refused(bad, "truncated");
		Fresh(); bad.Count = 6; Refused(bad, "tiny");
		Fresh(); bad[4] = 2; Reseal(bad); Refused(bad, "future major");
		Fresh(); bad[6] = 1; Reseal(bad); Refused(bad, "future minor");
		Fresh(); bad.Insert(bad.Count - 4, 0); Reseal(bad); Refused(bad, "trailing bytes");
		// Cut short with a valid checksum, at every length.
		bool truncations = true;
		for (int length = 8; length < bytes.Count - 4; length++)
		{
			Fresh();
			bad.RemoveRange(length, bad.Count - 4 - length);
			Reseal(bad);
			truncations &= !read.Parse(bad, scope .());
		}
		Check(truncations, "every resealed truncation is refused");
		// Each byte changed in turn: parsing either refuses it or yields an atlas that serializes and loads.
		bool safe = true;
		for (int i = 8; i < bytes.Count - 4; i++)
		{
			Fresh();
			bad[i] ^= 0xFF;
			Reseal(bad);
			let probe = scope SpriteAtlas();
			if (probe.Parse(bad, scope .()))
			{
				let out2 = scope List<uint8>();
				probe.Serialize(out2);
				safe &= scope SpriteAtlas().Parse(out2, scope .());
			}
		}
		Check(safe, "no changed byte yields an unloadable atlas");
	}

	/// The cooked atlas and its inputs, read from a mounted pack.
	static void Packed(StringView folder)
	{
		if (AssetPack.Mounted)
		{
			Console.WriteLine("D9.2 sprite-atlas packed checks SKIP: packs are already mounted");
			return;
		}
		let error = scope String();
		let report = scope SpriteAtlasReport();
		let definition = scope SpriteAtlasDefinition();
		definition.AddSheet("hero.tsprites", error);
		definition.AddSheet("ui.tsprites", error);
		definition.settings.trim = true;
		definition.settings.rotation = .Allow;
		let path = scope $"{folder}/packed.tatlas";
		Check(definition.Save(path, error) && SpriteAtlasPacker.Cook(path, report, error), scope $"cook for packing {error}");
		let names = StringView[6]("packed.tatlas", "packed.tatlasc", "hero.tsprites", "hero.png", "ui.tsprites", "ui.png");
		let contents = scope List<List<uint8>>();
		defer { ClearAndDeleteItems!(contents); }
		let files = scope List<(StringView name, Span<uint8> data)>();
		for (let name in names)
		{
			let data = new List<uint8>();
			contents.Add(data);
			Check(File.ReadAll(scope $"{folder}/{name}", data) case .Ok, scope $"read {name}");
			files.Add((name, Span<uint8>(data.Ptr, data.Count)));
		}
		let pack = scope $"{folder}/atlas.tpak";
		Check(PackFile.Write(pack, files) case .Ok, "write the pack");
		// Nothing exists loose under this folder.
		let root = scope $"{folder}/packed-root";
		Check(AssetPack.Mount(pack, root), "mount the pack");
		defer AssetPack.UnmountAll();
		let atlas = scope SpriteAtlas();
		Check(atlas.Load(scope $"{root}/packed.tatlasc", error), scope $"load the packed atlas {error}");
		let bytes = scope List<uint8>();
		atlas.Serialize(bytes);
		Check(Same(bytes, contents[1]) && atlas.Find("ui.tsprites", 2) != null, "the packed atlas is the cooked one");
		let loadedDefinition = scope SpriteAtlasDefinition();
		let rebuilt = scope SpriteAtlas();
		let again = scope List<uint8>();
		Check(loadedDefinition.Load(scope $"{root}/packed.tatlas", error) &&
			Build(loadedDefinition, scope $"{root}/packed.tatlas", rebuilt, report, error), scope $"pack from packed inputs {error}");
		rebuilt.Serialize(again);
		Check(Same(again, contents[1]), "loose and packed inputs give identical bytes");
	}

	static void DeleteTree(StringView folder)
	{
		for (let entry in Directory.EnumerateFiles(folder)) File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		Directory.Delete(folder).IgnoreError();
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d9-atlas-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		Packing(folder); RotationAndPages(folder); Mips(folder); Repacking(folder); Formats(folder); Packed(folder);
		DeleteTree(folder);
		Console.WriteLine(scope $"D9.2 sprite-atlas {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
