using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.1 headless gate (`--sprite-asset-test`): grid and automatic slicing, manual regions, pivots, borders and
/// animation metadata, the `.tsprites` format, and reimport keeping region IDs with diagnostics for lost ones.
static class SpriteSheetTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D9.1 sprite-sheet: {what}"); }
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

		/// A block whose pixels depend on `shade` and their place inside it, so each shade is distinct content.
		public void Stamp(int32 x, int32 y, int32 w, int32 h, int shade)
		{
			for (int32 row < h)
				for (int32 column < w)
				{
					let p = pixels.CArray() + ((int)(y + row) * width + x + column) * 4;
					p[0] = (uint8)shade; p[1] = (uint8)column; p[2] = (uint8)row; p[3] = 255;
				}
		}
	}

	static bool Apply(SpriteSheet sheet, Picture picture, SpriteImportReport report, String error)
	{
		error.Clear();
		return SpriteSlicer.Apply(sheet, picture.pixels, picture.width, picture.height, "hero", report, error);
	}

	static bool Is(SpriteSheet sheet, uint32 id, StringView name, SpriteRect rect)
	{
		let region = sheet.Find(id);
		return region != null && region.name == name && region.rect == rect;
	}

	static SpriteSheet NewSheet(SpriteSliceMode mode)
	{
		let sheet = new SpriteSheet();
		sheet.source.Set("hero.png");
		sheet.slicing.mode = mode;
		return sheet;
	}

	static void GridSlicing()
	{
		let report = scope SpriteImportReport();
		let error = scope String();
		// 4x2 cells of 8x8; the sixth cell is empty.
		let picture = scope Picture(32, 16);
		for (int32 i < 8)
			if (i != 5) picture.Stamp((i % 4) * 8, (i / 4) * 8, 8, 8, i + 1);
		let sheet = NewSheet(.Grid);
		defer delete sheet;
		sheet.slicing.cellWidth = 8; sheet.slicing.cellHeight = 8;
		sheet.slicing.pivot = .(0.5f, 0);
		Check(Apply(sheet, picture, report, error) && report.added == 7 && sheet.regions.Count == 7 && report.messages.IsEmpty,
			scope $"grid slices the non-empty cells {error}");
		Check(Is(sheet, 1, "hero_0", .(0, 8, 8, 8)) && Is(sheet, 4, "hero_3", .(24, 8, 8, 8)) && Is(sheet, 5, "hero_4", .(0, 0, 8, 8)) &&
			Is(sheet, 6, "hero_5", .(16, 0, 8, 8)), "grid regions are in reading order with bottom-left coordinates");
		Check(sheet.Find(1).pivot == .(0.5f, 0) && !sheet.Find(1).manual && sheet.Find(1).hash != 0 && sheet.width == 32 && sheet.height == 16,
			"grid regions take the slicing pivot");

		// Count mode with offset and spacing: 1 + 3*8 + 2*2 = 29 wide, 2 + 8 = 10 tall.
		let spaced = scope Picture(29, 10);
		for (int32 i < 3) spaced.Stamp(1 + i * 10, 2, 8, 8, 20 + i);
		let counted = NewSheet(.Grid);
		defer delete counted;
		counted.slicing.columns = 3; counted.slicing.rows = 1;
		counted.slicing.offsetX = 1; counted.slicing.offsetY = 2; counted.slicing.spacingX = 2;
		counted.slicing.prefix.Set("walk");
		Check(Apply(counted, spaced, report, error) && counted.regions.Count == 3 && Is(counted, 3, "walk_2", .(21, 0, 8, 8)),
			scope $"count grid with offset and spacing {error}");
		counted.slicing.skipEmpty = false;
		counted.slicing.columns = 0; counted.slicing.rows = 0; counted.slicing.cellWidth = 64; counted.slicing.cellHeight = 8;
		let before = counted.ToText(.. scope .());
		Check(!Apply(counted, spaced, report, error) && !error.IsEmpty && counted.ToText(.. scope .()) == before,
			"cells larger than the picture are refused and change nothing");
		counted.slicing.cellWidth = 1; counted.slicing.cellHeight = 1; counted.slicing.offsetX = 0; counted.slicing.offsetY = 0;
		counted.slicing.spacingX = 0;
		let large = scope Picture(128, 64);
		Check(!Apply(counted, large, report, error), "more than the region limit is refused");
	}

	static void AutoSlicing()
	{
		let report = scope SpriteImportReport();
		let error = scope String();
		let picture = scope Picture(64, 40);
		picture.Stamp(30, 4, 6, 10, 1);   // first row, right
		picture.Stamp(2, 6, 8, 8, 2);     // first row, left (starts lower)
		picture.Stamp(4, 24, 5, 5, 3);    // second row
		picture.Stamp(11, 24, 4, 5, 4);   // two clear columns to its right
		picture.Stamp(60, 36, 1, 1, 5);   // speck
		// Diagonal neighbours are one island.
		picture.Stamp(40, 24, 2, 2, 6);
		picture.Stamp(42, 26, 2, 2, 6);
		let sheet = NewSheet(.Auto);
		defer delete sheet;
		sheet.slicing.minSize = 2;
		Check(Apply(sheet, picture, report, error) && sheet.regions.Count == 5, scope $"auto slicing finds the islands {error} ({sheet.regions.Count})");
		Check(Is(sheet, 1, "hero_0", .(2, 26, 8, 8)) && Is(sheet, 2, "hero_1", .(30, 26, 6, 10)) && Is(sheet, 3, "hero_2", .(4, 11, 5, 5)) &&
			Is(sheet, 4, "hero_3", .(11, 11, 4, 5)) && Is(sheet, 5, "hero_4", .(40, 12, 4, 4)), "auto regions are tight and in reading order");
		Check(report.messages.Count == 1, "ignored specks are reported");
		let first = sheet.ToText(.. scope .());
		let again = NewSheet(.Auto);
		defer delete again;
		again.slicing.minSize = 2;
		Check(Apply(again, picture, report, error) && again.ToText(.. scope .()) == first, "equal inputs give identical bytes");
		Check(Apply(sheet, picture, report, error) && report.kept == 5 && report.added == 0 && report.removed == 0 &&
			sheet.ToText(.. scope .()) == first, "reimporting the same picture changes nothing");

		let merged = NewSheet(.Auto);
		defer delete merged;
		merged.slicing.minSize = 2;
		merged.slicing.mergeDistance = 2;
		Check(Apply(merged, picture, report, error) && merged.regions.Count == 4 && Is(merged, 3, "hero_2", .(4, 11, 11, 5)),
			scope $"merge distance joins near islands {error}");
		merged.slicing.alphaThreshold = 255;
		Check(!Apply(merged, picture, report, error), "an alpha threshold of 255 is refused");
	}

	static void ManualEditing()
	{
		let error = scope String();
		let report = scope SpriteImportReport();
		let picture = scope Picture(32, 32);
		picture.Stamp(0, 0, 16, 16, 1);
		let sheet = NewSheet(.Manual);
		defer delete sheet;
		Check(sheet.AddRegion(.(0, 0, 4, 4), "early", error) case .Err, "a sheet that was never imported has no area");
		Check(Apply(sheet, picture, report, error) && sheet.regions.IsEmpty, "a manual sheet cuts nothing by itself");
		error.Clear();
		Check(sheet.AddRegion(.(0, 16, 16, 16), "panel", error) case .Ok(1), scope $"add a region {error}");
		Check(sheet.AddRegion(.(16, 0, 8, 8), "icon", error) case .Ok(2), "add a second region");
		Check(sheet.AddRegion(.(16, 0, 8, 8), "icon", error) case .Err, "duplicate names are refused");
		Check(sheet.AddRegion(.(30, 0, 8, 8), "out", error) case .Err, "out-of-picture regions are refused");
		Check(sheet.AddRegion(.(0, 0, 8, 8), "bad\"name", error) case .Err, "unsaveable names are refused");
		Check(!sheet.Rename(2, "panel", error) && sheet.Rename(2, "badge", error) && sheet.Find(2).name == "badge", "rename keeps the ID");
		Check(!sheet.SetPivot(1, .(float.NaN, 0), error) && sheet.SetPivot(1, .(0, 1.5f), error), "pivots are finite, may leave 0..1");
		Check(!sheet.SetBorder(1, .(9, 0, 8, 0), error) && !sheet.SetBorder(1, .(-1, 0, 0, 0), error) && sheet.SetBorder(1, .(2, 3, 4, 5), error),
			"borders must fit");
		Check(!sheet.SetRect(1, .(0, 16, 4, 16), error) && sheet.SetRect(1, .(0, 12, 20, 20), error), "a re-cut keeps a fitting border");
		int32[4] x = default, y = default;
		Check(SpriteSheet.NineSliceGuides(sheet.Find(1), ref x, ref y) && x[0] == 0 && x[1] == 2 && x[2] == 16 && x[3] == 20 &&
			y[0] == 12 && y[1] == 15 && y[2] == 27 && y[3] == 32, "nine-slice guides");
		Check(!sheet.SetPixelsPerUnit(0, error) && sheet.SetPixelsPerUnit(16, error), "pixels per unit is positive");

		SpriteClipFrame[3] frames = .(.(1, 0.1f), .(2, 0.25f), .(1, 0.1f));
		Check(sheet.SetClip("blink", false, frames, error) && sheet.FindClip("blink").frames.Count == 3, "animation frames");
		SpriteClipFrame[1] unknown = .(.(9, 0.1f)), still = .(.(1, 0));
		Check(!sheet.SetClip("blink", true, unknown, error) && !sheet.SetClip("blink", true, still, error) &&
			!sheet.FindClip("blink").loop && sheet.FindClip("blink").frames.Count == 3, "bad frames are refused and change nothing");
		Check(sheet.SetClip("blink", true, sheet.FindClip("blink").frames, error) && sheet.FindClip("blink").frames.Count == 3,
			"a clip can be replaced from its own frames");
		Check(sheet.SetClip("temp", true, frames, error) && sheet.RemoveClip("temp") && !sheet.RemoveClip("temp"), "remove an animation");

		// The picture grows downwards: hand-cut regions stay put from the top-left corner.
		let taller = scope Picture(32, 48);
		taller.Stamp(0, 0, 16, 16, 1);
		Check(Apply(sheet, taller, report, error) && sheet.height == 48 && sheet.Find(1).rect == .(0, 28, 20, 20) &&
			sheet.Find(2).rect == .(16, 16, 8, 8) && report.removed == 0, "manual regions follow the top-left corner");
		let smaller = scope Picture(18, 18);
		Check(Apply(sheet, smaller, report, error) && sheet.regions.Count == 2 && report.messages.Count >= 2,
			"regions a shrunken picture cuts off are kept and diagnosed");
		let reloaded = scope SpriteSheet();
		Check(reloaded.Parse(sheet.ToText(.. scope .()), error) && reloaded.regions.Count == 2, scope $"such a sheet still loads {error}");
	}

	static void Format(StringView folder)
	{
		let error = scope String();
		let report = scope SpriteImportReport();
		let picture = scope Picture(24, 8);
		for (int32 i < 3) picture.Stamp(i * 8, 0, 8, 8, i + 1);
		let sheet = NewSheet(.Grid);
		defer delete sheet;
		sheet.source.Set("art/hero sheet.png");
		sheet.slicing.cellWidth = 8; sheet.slicing.cellHeight = 8;
		sheet.slicing.prefix.Set("hero idle");
		sheet.pixelsPerUnit = 33.3f;
		Apply(sheet, picture, report, error);
		sheet.SetPivot(2, .(0.1f, -0.3333333f), error);
		sheet.SetBorder(2, .(1, 2, 3, 4), error);
		sheet.slicing.prefix.Set("a\"b");
		Check(!sheet.Save(scope $"{folder}/bad.tsprites", error) && !File.Exists(scope $"{folder}/bad.tsprites"),
			"a sheet that would not load is not saved");
		sheet.slicing.prefix.Set("hero idle");
		SpriteClipFrame[2] frames = .(.(1, 1.0f / 12), .(3, 0.2f));
		sheet.SetClip("idle \u{00e9}", true, frames, error);
		sheet.Remove(3, error);
		sheet.Remap(3, 1, error);
		let path = scope $"{folder}/hero.tsprites";
		error.Clear();
		Check(sheet.Save(path, error), scope $"save {error}");
		let loaded = scope SpriteSheet();
		Check(loaded.Load(path, error), scope $"load {error}");
		let a = sheet.ToText(.. scope .()), b = loaded.ToText(.. scope .());
		Check(a == b, "save, load and save again is byte identical");
		Check(loaded.Find(2).pivot == sheet.Find(2).pivot && loaded.Find(2).border == .(1, 2, 3, 4) && loaded.pixelsPerUnit == sheet.pixelsPerUnit &&
			loaded.FindRetired(3).redirect == 1 && loaded.clips[0].frames[0].duration == sheet.clips[0].frames[0].duration, "values survive exactly");

		void Refused(StringView text, StringView what)
		{
			let message = scope String();
			Check(!loaded.Parse(text, message) && !message.IsEmpty && loaded.ToText(.. scope .()) == b, scope $"refused and unchanged: {what}");
		}
		void Edited(StringView from, StringView to, StringView what)
		{
			let text = scope String(a);
			let at = text.IndexOf(from);
			Check(at >= 0, scope $"fixture text for {what}");
			if (at < 0) return;
			text.Remove(at, from.Length);
			text.Insert(at, to);
			Refused(text, what);
		}
		Edited("tsprites 1 0", "tsprites 2 0", "future major");
		Edited("tsprites 1 0", "tsprites 1 1", "future minor");
		Edited("tsprites 1 0", "sprites 1 0", "wrong header");
		Edited("source \"art/hero sheet.png\"", "source \"../hero.png\"", "source outside the folder");
		Edited("source \"art/hero sheet.png\"", "source \"/etc/hero.png\"", "absolute source");
		Edited("next 4", "next 2", "ID at or above next");
		Edited("region 2 ", "region 1 ", "duplicate ID");
		Edited("\"hero idle_1\"", "\"hero idle_0\"", "duplicate name");
		Edited(" border 1 2 3 4", " border 1 2 3", "short line");
		Edited(" redirect 1", " redirect 3", "self redirect");
		Edited("frame 3 ", "frame 9 ", "frame of an ID never issued");
		Edited("ppu ", "ppu nan ", "bad number");
		Edited("end\n", "", "unterminated animation");
		Edited("clip ", "wobble ", "unknown line");
		Refused(a.Substring(0, a.IndexOf("next")), "truncated header");
		Check(loaded.Parse(scope String(a)..Replace("\n", "\r\n"), error) && loaded.ToText(.. scope .()) == b, "CRLF text loads");
	}

	static void Reimport()
	{
		let error = scope String();
		let report = scope SpriteImportReport();
		let resolution = scope SpriteResolution();
		// A strip of five 8x8 frames, then an empty cell.
		let strip = scope Picture(48, 8);
		for (int32 i < 5) strip.Stamp(i * 8, 0, 8, 8, i + 1);
		let sheet = NewSheet(.Grid);
		defer delete sheet;
		sheet.slicing.cellWidth = 8; sheet.slicing.cellHeight = 8;
		Apply(sheet, strip, report, error);
		sheet.Rename(1, "idle", error); sheet.Rename(2, "blink", error); sheet.Rename(3, "jump", error);
		sheet.SetPivot(3, .(0.25f, 0), error); sheet.SetBorder(3, .(1, 1, 1, 1), error);
		SpriteClipFrame[3] frames = .(.(1, 0.1f), .(2, 0.1f), .(3, 0.1f));
		sheet.SetClip("act", true, frames, error);

		// "blink" is deleted and the later frames close the gap; the sheet also gains a second row below.
		let packed = scope Picture(48, 16);
		packed.Stamp(0, 0, 8, 8, 1);
		packed.Stamp(8, 0, 8, 8, 3); packed.Stamp(16, 0, 8, 8, 4); packed.Stamp(24, 0, 8, 8, 5);
		packed.Stamp(0, 8, 8, 8, 9);
		Check(Apply(sheet, packed, report, error) && report.kept == 1 && report.moved == 3 && report.removed == 1 && report.added == 1 &&
			report.changed == 0, scope $"repacked frames keep their IDs ({report.kept}/{report.moved}/{report.removed}/{report.added}) {error}");
		Check(Is(sheet, 1, "idle", .(0, 8, 8, 8)) && Is(sheet, 3, "jump", .(8, 8, 8, 8)) && Is(sheet, 4, "hero_3", .(16, 8, 8, 8)) &&
			Is(sheet, 5, "hero_4", .(24, 8, 8, 8)) && Is(sheet, 6, "hero_5", .(0, 0, 8, 8)), "IDs and names follow the pixels; new IDs are new");
		Check(sheet.Find(3).pivot == .(0.25f, 0) && sheet.Find(3).border == .(1, 1, 1, 1), "pivot and border survive the move");
		Check(report.messages.Count == 2 && report.messages[0].Contains("'blink'") && report.messages[1].Contains("Animation 'act' frame 2"),
			"the removal and the broken animation frame are diagnosed");

		sheet.Resolve(3, "jump", resolution);
		Check(resolution.status == .Ok && resolution.region.id == 3 && resolution.message.IsEmpty, "an unchanged reference resolves silently");
		sheet.Rename(3, "leap", error);
		sheet.Resolve(3, "jump", resolution);
		Check(resolution.status == .Renamed && resolution.region.name == "leap" && resolution.message.Contains("'jump'") &&
			resolution.message.Contains("'leap'"), "a renamed region resolves by ID and says so");
		sheet.Resolve(2, "blink", resolution);
		Check(resolution.status == .Removed && resolution.region == null && resolution.suggestion == 0 &&
			resolution.message.Contains("'blink'") && resolution.message.Contains("Remap"), "a removed region says how to resolve it");
		sheet.Resolve(40, "idle", resolution);
		Check(resolution.status == .Unknown && resolution.region == null && resolution.suggestion == 1, "an unknown ID suggests by name");
		Check(!sheet.Remap(1, 3, error) && !sheet.Remap(2, 40, error) && sheet.Remap(2, 6, error), "remap a removed ID to a live one");
		sheet.Resolve(2, "blink", resolution);
		Check(resolution.status == .Remapped && resolution.region.id == 6 && !resolution.message.IsEmpty, "the reference now resolves");
		let messages = scope List<String>();
		sheet.Diagnose(messages);
		Check(messages.IsEmpty, "the animation resolves through the redirect");
		ClearAndDeleteItems!(messages);
		sheet.Remove(6, error);
		sheet.Resolve(2, "blink", resolution);
		Check(resolution.status == .Removed && sheet.Follow(2) == null, "a redirect to a removed region is unresolved again");
		sheet.Remap(6, 5, error);
		sheet.Resolve(2, "blink", resolution);
		Check(resolution.status == .Remapped && resolution.region.id == 5, "redirects chain");
		// "idle" is not touched below; 6 was removed by hand, so only Restore brings it back.
		Check(Apply(sheet, packed, report, error) && report.revived == 0 && report.added == 0 && sheet.Find(6) == null,
			"a region removed by hand is neither revived nor cut again");
		Check(!sheet.Restore(1, error) && sheet.Restore(6, error) && sheet.Find(6).manual, "restore a removed region");

		// The deleted frame comes back at another place: it takes its old ID and name again; so does the new row's.
		let restored = scope Picture(48, 16);
		restored.Stamp(0, 0, 8, 8, 1);
		restored.Stamp(8, 0, 8, 8, 3); restored.Stamp(16, 0, 8, 8, 4); restored.Stamp(24, 0, 8, 8, 5);
		restored.Stamp(32, 0, 8, 8, 2); restored.Stamp(0, 8, 8, 8, 9);
		Check(Apply(sheet, restored, report, error) && report.revived == 1 && report.added == 0 && Is(sheet, 2, "blink", .(32, 8, 8, 8)) &&
			sheet.Find(6) != null && sheet.nextId == 7 && sheet.FindRetired(2) == null, scope $"restored pixels revive their ID ({report.revived})");

		// Edited in place keeps the ID; the neighbours are untouched.
		restored.Stamp(8, 0, 8, 8, 77);
		Check(Apply(sheet, restored, report, error) && report.changed == 1 && report.kept == 5 && report.removed == 0 &&
			sheet.Find(3).name == "leap", "a frame edited in place keeps its ID");

		// Identical frames cannot be told apart by pixels: place decides.
		let twins = scope Picture(32, 8);
		twins.Stamp(0, 0, 8, 8, 1); twins.Stamp(8, 0, 8, 8, 1);
		let two = NewSheet(.Grid);
		defer delete two;
		two.slicing.cellWidth = 8; two.slicing.cellHeight = 8;
		Apply(two, twins, report, error);
		Check(Apply(two, twins, report, error) && report.kept == 2 && two.Find(1).rect.x == 0 && two.Find(2).rect.x == 8, "identical frames stay put");

		// ... and when both move, they pair up in order instead of being lost.
		let shifted = scope Picture(32, 8);
		shifted.Stamp(16, 0, 8, 8, 1); shifted.Stamp(24, 0, 8, 8, 1);
		Check(Apply(two, shifted, report, error) && report.moved == 2 && report.added == 0 && report.removed == 0 &&
			two.Find(1).rect.x == 16 && two.Find(2).rect.x == 24, "identical moved frames keep their IDs in order");
		two.Remove(2, error);
		shifted.Stamp(24, 0, 8, 8, 50);
		Check(Apply(two, shifted, report, error) && two.regions.Count == 1 && report.added == 0 && report.messages.Count == 1 &&
			report.messages[0].Contains("removed by hand"), "new pixels under a hand-removed region are reported, not sliced");

		// Auto slicing: a grown island keeps its ID by overlap; a replaced one far away does not.
		let art = scope Picture(64, 32);
		art.Stamp(2, 2, 10, 10, 1);
		art.Stamp(30, 2, 10, 10, 2);
		let auto = NewSheet(.Auto);
		defer delete auto;
		Apply(auto, art, report, error);
		let edited = scope Picture(64, 32);
		edited.Stamp(2, 2, 12, 11, 3);
		edited.Stamp(48, 18, 10, 10, 4);
		Check(Apply(auto, edited, report, error) && report.changed == 1 && report.removed == 1 && report.added == 1 &&
			Is(auto, 1, "hero_0", .(2, 19, 12, 11)) && auto.Find(2) == null && Is(auto, 3, "hero_2", .(48, 4, 10, 10)),
			"overlap keeps an edited island's ID; names of removed regions are not reused");

		// A hand-cut copy over a sliced region does not displace it.
		auto.AddRegion(.(48, 4, 10, 10), "second pivot", error);
		Check(Apply(auto, edited, report, error) && auto.regions.Count == 3 && auto.Find(3) != null && report.removed == 0,
			"a hand-cut duplicate leaves the sliced region");
		auto.Remove(4, error);

		// A hand-adjusted region survives reslicing and is not cut twice.
		auto.SetRect(1, .(2, 18, 12, 13), error);
		auto.SetPivot(1, .(0, 0), error);
		Check(Apply(auto, edited, report, error) && auto.regions.Count == 2 && auto.Find(1).manual && auto.Find(1).rect == .(2, 18, 12, 13) &&
			auto.Find(1).pivot == .(0, 0) && report.added == 0, "manual adjustments survive reimport");
	}

	/// The picture on disk, as the asset workflow reads it.
	static void FromFiles(StringView folder)
	{
		let error = scope String();
		let report = scope SpriteImportReport();
		let picturePath = scope $"{folder}/coins.png";
		let document = scope ImageDocument(16, 8);
		let layer = document.AddRasterLayer("art");
		document.FillRect(layer, .(0, 0, 8, 8), .(255, 200, 0, 255));
		document.FillRect(layer, .(8, 0, 8, 8), .(200, 200, 200, 255));
		Check(document.ExportPng(picturePath, error), scope $"write the picture {error}");
		let assetPath = scope $"{folder}/coins.tsprites";
		let sheet = NewSheet(.Grid);
		defer delete sheet;
		sheet.source.Set("coins.png");
		sheet.slicing.cellWidth = 8; sheet.slicing.cellHeight = 8;
		Check(SpriteSlicer.Reimport(sheet, assetPath, report, error) && Is(sheet, 2, "coins_1", .(8, 0, 8, 8)) && sheet.Save(assetPath, error),
			scope $"import from disk {error}");
		let loaded = scope SpriteSheet();
		Check(loaded.Load(assetPath, error) && SpriteSlicer.Reimport(loaded, assetPath, report, error) && report.kept == 2 &&
			loaded.ToText(.. scope .()) == sheet.ToText(.. scope .()), scope $"reload and reimport are stable {error}");
		loaded.source.Set("missing.png");
		let before = loaded.ToText(.. scope .());
		error.Clear();
		Check(!SpriteSlicer.Reimport(loaded, assetPath, report, error) && error.Contains("missing.png") && loaded.ToText(.. scope .()) == before,
			"a missing picture is diagnosed and changes nothing");
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d9-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		GridSlicing(); AutoSlicing(); ManualEditing(); Format(folder); Reimport(); FromFiles(folder);
		for (let entry in Directory.EnumerateFiles(folder)) File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		Directory.Delete(folder).IgnoreError();
		Console.WriteLine(scope $"D9.1 sprite-sheet {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
