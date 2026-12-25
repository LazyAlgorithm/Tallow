using System;
using System.IO;
using System.Diagnostics;
using System.Collections;

namespace Tallow;

/// D6a gate (`--image2d-test`): `.timage` format, multilayer undo/redo, interrupted-save recovery, reopen and
/// exported-pixel equality, non-destructive raster import, and the D6 reference-canvas peak memory. Also runs the D6b
/// tool gate (`ImageToolsTest`), the D6c export gate (`ImageExportTest`), the D6d editor gate (`ImageEditorTest`), the D7a/D7b vector
/// gates, the D7c vector editor gate (`ImageVectorEditorTest`) and the D8 normal-map gates (`NormalMapTest`,
/// `ImageNormalEditorTest`).
static class ImageDocumentTest
{
	static int sFailed;
	static String sDir = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D6a image-document: {what}"); }
	}

	static mixin TempPath(StringView name) { scope:mixin String()..AppendF("{}/{}", sDir, name) }
	static bool Same(Span<uint8> a, Span<uint8> b) => ImageDocument.SameBytes(a, b);

	static void Flat(ImageDocument document, List<uint8> outPixels) => document.Composite(outPixels);

	static bool SameLayers(ImageDocument a, ImageDocument b)
	{
		if (a.width != b.width || a.height != b.height || a.layers.Count != b.layers.Count || a.nextLayerId != b.nextLayerId ||
			a.guides.Count != b.guides.Count)
			return false;
		for (int i < a.guides.Count)
			if (a.guides[i].vertical != b.guides[i].vertical || a.guides[i].position != b.guides[i].position) return false;
		for (int i < a.layers.Count)
		{
			let x = a.layers[i]; let y = b.layers[i];
			if (x.id != y.id || x.name != y.name || x.kind != y.kind || x.Properties != y.Properties || x.width != y.width ||
				x.height != y.height || !Same(x.pixels, y.pixels) || x.importedFrom != y.importedFrom || x.vectorSource != y.vectorSource)
				return false;
		}
		return true;
	}

	static bool ReadPng(StringView path, List<uint8> outPixels, out int32 w, out int32 h)
	{
		w = h = 0;
		let pixels = Native.tn_image_load(path.ToScopeCStr!(), &w, &h);
		if (pixels == null) return false;
		outPixels.Clear(); outPixels.AddRange(Span<uint8>(pixels, w * h * 4));
		Native.tn_image_free(pixels);
		return true;
	}

	/// Blend arithmetic on single pixels with known answers.
	static void Compositing()
	{
		let doc = scope ImageDocument(1, 1);
		let bottom = doc.AddRasterLayer("bottom");
		doc.FillRect(bottom, .(0, 0, 1, 1), .(200, 101, 50, 255));
		let top = doc.AddRasterLayer("top");
		doc.FillRect(top, .(0, 0, 1, 1), .(128, 255, 0, 255));
		let flat = scope List<uint8>();
		Flat(doc, flat);
		Check(flat[0] == 128 && flat[1] == 255 && flat[2] == 0 && flat[3] == 255, "normal opaque top wins");
		var props = top.Properties; props.blend = .Multiply; doc.SetLayerProperties(top.id, props);
		Flat(doc, flat);
		Check(flat[0] == 100 && flat[1] == 101 && flat[2] == 0 && flat[3] == 255, "multiply");
		props.blend = .Screen; doc.SetLayerProperties(top.id, props);
		Flat(doc, flat);
		Check(flat[0] == 228 && flat[1] == 255 && flat[2] == 50, "screen");
		props.blend = .Add; doc.SetLayerProperties(top.id, props);
		Flat(doc, flat);
		Check(flat[0] == 255 && flat[1] == 255 && flat[2] == 50, "add clamps");
		props.blend = .Normal; props.opacity = 0.5f; doc.SetLayerProperties(top.id, props);
		Flat(doc, flat);
		Check(flat[0] == 164 && flat[1] == 178 && flat[2] == 25 && flat[3] == 255, "half-opacity normal");
		props.visible = false; doc.SetLayerProperties(top.id, props);
		Flat(doc, flat);
		Check(flat[0] == 200 && flat[1] == 101 && flat[2] == 50, "hidden layer is skipped");
		// Translucent over transparent stays the source's straight colour.
		let lone = scope ImageDocument(1, 1);
		lone.FillRect(lone.AddRasterLayer("only"), .(0, 0, 1, 1), .(10, 20, 30, 77));
		Flat(lone, flat);
		Check(flat[0] == 10 && flat[1] == 20 && flat[2] == 30 && flat[3] == 77, "translucent straight colour survives");
		Check(!doc.SetLayerProperties(top.id, .() { opacity = 1.5f, visible = true }), "out-of-range opacity is refused");
	}

	static void BuildMultilayer(ImageDocument doc, List<List<uint8>> states)
	{
		void Snap() { let flat = new List<uint8>(); doc.Composite(flat); states.Add(flat); }
		Snap();
		let background = doc.AddRasterLayer("background"); Snap();
		doc.FillRect(background, .(0, 0, 64, 48), .(30, 60, 90, 255)); Snap();
		let paint = doc.AddRasterLayer("paint"); Snap();
		doc.FillRect(paint, .(8, 8, 20, 12), .(255, 0, 0, 200)); Snap();
		doc.FillRect(paint, .(-5, 30, 30, 40), .(0, 255, 0, 128)); Snap();   // clipped at the canvas edge
		let glaze = doc.AddRasterLayer("glaze"); Snap();
		doc.FillRect(glaze, .(20, 0, 30, 48), .(255, 255, 255, 90)); Snap();
		doc.SetLayerProperties(glaze.id, .() { visible = true, opacity = 0.6f, blend = .Screen, x = 3, y = -2 }); Snap();
		doc.SetLayerProperties(paint.id, .() { visible = true, opacity = 0.8f, blend = .Multiply }); Snap();
		doc.MoveLayer(glaze.id, 1); Snap();
		doc.AddVectorLayer("outline", "tvec 1\nnext 2\npath 1 \"outline\" open fill none stroke #000000FF width 2 join miter cap butt miter 4 rule nonzero\np corner 0 0 0 0 0 0\np corner 10 10 0 0 0 0\nend\n"); Snap();
		let doomed = doc.AddRasterLayer("doomed"); Snap();
		doc.FillRect(doomed, .(0, 0, 64, 48), .(0, 0, 0, 255)); Snap();
		doc.RemoveLayer(doomed.id); Snap();
		doc.SetLayerProperties(background.id, .() { visible = false, opacity = 1 }); Snap();
		doc.SetLayerProperties(background.id, .() { visible = true, opacity = 1 }); Snap();
		doc.guides.Add(.() { vertical = true, position = 32 });
		doc.guides.Add(.() { vertical = false, position = 12.5f });
	}

	static void UndoRedo()
	{
		let doc = scope ImageDocument(64, 48);
		let states = scope List<List<uint8>>();
		defer { ClearAndDeleteItems!(states); }
		BuildMultilayer(doc, states);
		let steps = states.Count - 1;
		Check(doc.History.UndoCount == steps && doc.IsDirty, scope $"every edit is one undo step ({doc.History.UndoCount} vs {steps})");
		let flat = scope List<uint8>();
		for (int i = steps - 1; i >= 0; i--)
		{
			doc.History.Undo(doc);
			Flat(doc, flat);
			Check(Same(flat, states[i]), scope $"undo to step {i} restores the composite");
		}
		Check(doc.layers.Count == 0 && !doc.History.CanUndo, "undo all leaves an empty document");
		for (int i = 1; i <= steps; i++)
		{
			doc.History.Redo(doc);
			Flat(doc, flat);
			Check(Same(flat, states[i]), scope $"redo to step {i} restores the composite");
		}
		Check(doc.layers.Count == 4 && doc.layers[1].name == "glaze" && doc.layers[3].kind == .Vector, "redo restores order and kinds");
		// A new edit after undo discards the redo branch.
		doc.History.Undo(doc);
		doc.FillRect(doc.layers[0], .(0, 0, 1, 1), .(1, 2, 3, 4));
		Check(!doc.History.CanRedo, "a new edit drops the redo branch");
		// A no-op pixel edit is not recorded.
		let before = doc.History.UndoCount;
		doc.FillRect(doc.layers[0], .(0, 0, 1, 1), .(1, 2, 3, 4));
		doc.FillRect(doc.layers[0], .(100, 100, 5, 5), .(9, 9, 9, 9));
		Check(doc.History.UndoCount == before, "unchanged and off-canvas pixel edits add no undo step");
		// Budget: old steps fall off, newest stay undoable.
		let small = scope ImageDocument(16, 16);
		small.History.BudgetBytes = 16 * 16 * 4 * 3;
		let layer = small.AddRasterLayer("l");
		for (int i < 10) small.FillRect(layer, .(0, 0, 16, 16), .((uint8)i, 0, 0, 255));
		Check(small.History.Bytes <= small.History.BudgetBytes && small.History.UndoCount >= 1, "history respects its byte budget");
		small.History.Undo(small);
		Check(layer.pixels[0] == 8, "the newest step is still undoable after trimming");
	}

	static void SaveReopen()
	{
		let doc = scope ImageDocument(64, 48);
		let states = scope List<List<uint8>>();
		defer { ClearAndDeleteItems!(states); }
		BuildMultilayer(doc, states);
		let path = TempPath!("multilayer.timage");
		let error = scope String();
		Check(doc.Save(path, error) && !doc.IsDirty, scope $"save multilayer document {error}");
		let reopened = scope ImageDocument();
		error.Clear();
		Check(reopened.Load(path, error), scope $"reopen multilayer document {error}");
		Check(SameLayers(doc, reopened), "reopened layers, settings, guides and pixels are identical");
		Check(!reopened.IsDirty && !reopened.History.CanUndo, "a reopened document starts clean with no history");
		let exported = TempPath!("multilayer.png"), reexported = TempPath!("multilayer-reopened.png");
		Check(doc.ExportPng(exported, error) && reopened.ExportPng(reexported, error), "export both documents");
		let a = scope List<uint8>(), b = scope List<uint8>(), flat = scope List<uint8>();
		int32 aw = 0, ah = 0, bw = 0, bh = 0;
		Check(ReadPng(exported, a, out aw, out ah) && ReadPng(reexported, b, out bw, out bh), "decode exported PNGs");
		Flat(doc, flat);
		Check(aw == 64 && ah == 48 && bw == 64 && bh == 48 && Same(a, b) && Same(a, flat), "exported pixels equal before and after reopen and match the composite");
		let fileA = scope List<uint8>(), fileB = scope List<uint8>();
		File.ReadAll(exported, fileA).IgnoreError(); File.ReadAll(reexported, fileB).IgnoreError();
		Check(Same(fileA, fileB), "export is byte-for-byte deterministic");
		// Undo after a save makes it dirty; redo returns to the saved state.
		doc.History.Undo(doc);
		Check(doc.IsDirty, "undo past the save point is dirty");
		doc.History.Redo(doc);
		Check(!doc.IsDirty, "redo back to the save point is clean");
		// Save is canonical: saving the reopened document gives the same bytes.
		let again = TempPath!("multilayer-again.timage");
		reopened.Save(again, error);
		let one = scope List<uint8>(), two = scope List<uint8>();
		File.ReadAll(path, one).IgnoreError(); File.ReadAll(again, two).IgnoreError();
		Check(Same(one, two), "save after reopen is byte-identical");
	}

	static void Preflight()
	{
		let doc = scope ImageDocument(4, 4);
		doc.FillRect(doc.AddRasterLayer("a"), .(0, 0, 2, 2), .(1, 2, 3, 255));
		let good = scope List<uint8>();
		doc.Serialize(good);
		void Refused(List<uint8> bytes, StringView what)
		{
			let probe = scope ImageDocument(9, 9);
			let keep = probe.AddRasterLayer("keep");
			let error = scope String();
			Check(!probe.Deserialize(bytes, error) && !error.IsEmpty, scope $"{what} is refused");
			Check(probe.width == 9 && probe.layers.Count == 1 && probe.layers[0] == keep, scope $"{what} leaves the open document unchanged");
		}
		let copy = scope List<uint8>();
		void Reset() { copy.Clear(); copy.AddRange(good); }
		void Recrc() { copy.Count -= 4; let crc = PackFile.Crc32(copy); for (int i < 4) copy.Add((uint8)(crc >> (i * 8))); }
		Reset(); copy[0] = (.)'X'; Refused(copy, "wrong magic");
		Reset(); copy[4] = 2; Recrc(); Refused(copy, "future major version");
		// D6c: a future minor now loads (unknown fields preserved; covered by ImageExportTest).
		Reset(); copy[6] = 9; Recrc(); Check(scope ImageDocument().Deserialize(copy, scope .()), "future minor version loads");
		Reset(); copy.Count = copy.Count / 2; Refused(copy, "truncated document");
		Reset(); copy[copy.Count - 10] ^= 0xFF; Refused(copy, "flipped pixel byte (checksum)");
		Reset(); copy[8] = 0; copy[9] = 0; copy[10] = 0; copy[11] = 0; Recrc(); Refused(copy, "zero-width canvas");
		Reset(); copy.Insert(copy.Count - 4, 0); Recrc(); Refused(copy, "trailing bytes");
		let probe = scope ImageDocument();
		Check(probe.Deserialize(good, scope .()) && SameLayers(probe, doc), "the unaltered bytes still load");
	}

	static void InterruptedSave()
	{
		let path = TempPath!("interrupted.timage");
		let doc = scope ImageDocument(32, 32);
		let a = doc.AddRasterLayer("a");
		doc.FillRect(a, .(0, 0, 32, 32), .(10, 20, 30, 255));
		let b = doc.AddRasterLayer("b");
		doc.FillRect(b, .(4, 4, 8, 8), .(200, 0, 0, 255));
		let error = scope String();
		Check(doc.Save(path, error), "first save");
		let committed = scope List<uint8>();
		File.ReadAll(path, committed).IgnoreError();
		let committedFlat = scope List<uint8>();
		doc.Composite(committedFlat);

		// Edit, then "kill" the next save part way through writing: a partial temporary beside the document.
		doc.FillRect(b, .(10, 10, 12, 12), .(0, 0, 255, 255));
		doc.History.Undo(doc); doc.History.Redo(doc);
		let next = scope List<uint8>();
		doc.Serialize(next);
		let partial = TempPath!("interrupted.timage.tallow-save-Ab12Cd");
		File.WriteAll(partial, Span<uint8>(next.Ptr, next.Count / 3)).IgnoreError();
		let reopened = scope ImageDocument();
		error.Clear();
		Check(reopened.Load(path, error), scope $"reopen after a killed save {error}");
		let flat = scope List<uint8>();
		reopened.Composite(flat);
		Check(Same(flat, committedFlat), "a killed save leaves the last committed pixels");
		Check(!File.Exists(partial), "the partial temporary is discarded");
		let onDisk = scope List<uint8>();
		File.ReadAll(path, onDisk).IgnoreError();
		Check(Same(onDisk, committed), "the committed file bytes are untouched");

		// Complete temporary but no destination: a first save killed between write and rename is promoted.
		let fresh = TempPath!("first.timage");
		let complete = TempPath!("first.timage.tallow-save-Zz99Yy");
		let stale = TempPath!("first.timage.tallow-save-Pp00Qq");
		File.WriteAll(complete, next).IgnoreError();
		File.WriteAll(stale, Span<uint8>(next.Ptr, 20)).IgnoreError();
		let promoted = scope ImageDocument();
		error.Clear();
		Check(promoted.Load(fresh, error) && SameLayers(promoted, doc), scope $"a complete interrupted first save is recovered {error}");
		Check(!File.Exists(complete) && !File.Exists(stale), "recovered and stale temporaries are gone");

		// A damaged destination with a temporary beside it is never overwritten automatically.
		let damaged = TempPath!("damaged.timage");
		let damagedBytes = scope List<uint8>(); damagedBytes.AddRange(committed); damagedBytes[20] ^= 0x55;
		File.WriteAll(damaged, damagedBytes).IgnoreError();
		let beside = TempPath!("damaged.timage.tallow-save-Mm11Nn");
		File.WriteAll(beside, next).IgnoreError();
		let refused = scope ImageDocument();
		error.Clear();
		Check(!refused.Load(damaged, error) && error.Contains("damaged"), "a damaged destination is reported");
		let still = scope List<uint8>();
		File.ReadAll(damaged, still).IgnoreError();
		Check(Same(still, damagedBytes) && File.Exists(beside), "neither the damaged file nor the temporary is touched");

		// The real save path leaves no temporaries and the reopened edit matches.
		Check(doc.Save(path, error), "save after recovery");
		let final = scope ImageDocument();
		Check(final.Load(path, error) && SameLayers(final, doc), "the next real save reopens identically");
		var leftovers = 0;
		for (let entry in Directory.EnumerateFiles(sDir))
			if (entry.GetFileName(.. scope .()).StartsWith("interrupted.timage.tallow-save-")) leftovers++;
		Check(leftovers == 0, "an atomic save leaves no temporary behind");
	}

	static void Import()
	{
		// Includes straight-alpha values that premultiplication would change and an alpha-0 pixel with colour.
		uint8[4 * 3 * 2] source = .(
			255, 0, 0, 255,   12, 200, 7, 1,    90, 91, 92, 128,
			0, 0, 255, 254,   250, 251, 252, 3, 77, 66, 55, 0);
		let png = TempPath!("source.png");
		Native.tn_image_write_png(png.CStr(), &source[0], 3, 2);
		let sourceBytes = scope List<uint8>();
		File.ReadAll(png, sourceBytes).IgnoreError();
		let doc = scope ImageDocument(3, 2);
		let error = scope String();
		ImageLayer layer = null;
		if (doc.ImportRaster(png, "imported", error) case .Ok(let l)) layer = l;
		Check(layer != null, scope $"import PNG {error}");
		if (layer == null) return;
		Check(layer.width == 3 && layer.height == 2 && Same(layer.pixels, Span<uint8>(&source[0], source.Count)) && layer.importedFrom == png,
			"imported pixels are exact, including alpha-0 colour");
		Check(doc.Save(TempPath!("imported.timage"), error), "save imported document");
		let reopened = scope ImageDocument();
		Check(reopened.Load(TempPath!("imported.timage"), error) && Same(reopened.layers[0].pixels, layer.pixels), "imported pixels survive reopen");
		let after = scope List<uint8>();
		File.ReadAll(png, after).IgnoreError();
		Check(Same(after, sourceBytes), "the source file is never rewritten");
		let exported = TempPath!("imported-export.png");
		doc.ExportPng(exported, error);
		let back = scope List<uint8>();
		int32 w, h;
		ReadPng(exported, back, out w, out h);
		bool same = w == 3 && h == 2;
		for (int i < 6)
		{
			if (source[i * 4 + 3] == 0) { same = same && back[i * 4 + 3] == 0; continue; }
			for (int c < 4) same = same && back[i * 4 + c] == source[i * 4 + c];
		}
		Check(same, "a lone imported layer exports its visible pixels unchanged");
		Check(doc.ImportRaster(TempPath!("missing.png"), "x", scope .()) case .Err, "a missing source is refused");
		Check(doc.History.UndoCount == 1, "import is one undo step");
	}

	static void ReadMemory(out int64 rssKb, out int64 peakKb)
	{
		rssKb = peakKb = -1;
		let status = scope String();
		if (File.ReadAllText("/proc/self/status", status) case .Err) return;
		for (let line in status.Split('\n'))
		{
			var parts = line.Split(':');
			let key = parts.GetNext().GetValueOrDefault();
			let value = scope String(parts.GetNext().GetValueOrDefault()); value.Trim(); value.Replace(" kB", "");
			if (key == "VmRSS" && int64.Parse(value) case .Ok(let v)) rssKb = v;
			if (key == "VmHWM" && int64.Parse(value) case .Ok(let v)) peakKb = v;
		}
	}

	/// D6 reference canvas (docs/2d-suite/baseline.md): 2048x2048 RGBA8, four visible raster layers, one undo stroke
	/// per layer, one hidden vector layer; peak RSS, reopen and export pixel equality.
	static void ReferenceCanvas()
	{
		// Reset the kernel's peak counter (Linux >= 4.0) so VmHWM covers this workload, not test setup.
		File.WriteAllText("/proc/self/clear_refs", "5").IgnoreError();
		int64 startRss, startPeak, endRss, endPeak;
		ReadMemory(out startRss, out startPeak);
		let watch = scope Stopwatch(true);
		let path = TempPath!("reference.timage");
		let png = TempPath!("reference.png");
		let error = scope String();
		{
			let doc = scope ImageDocument(2048, 2048);
			for (int32 i < 4)
			{
				let layer = doc.AddRasterLayer(scope $"layer {i}");
				for (int32 y < 2048) for (int32 x < 2048)
				{
					let p = layer.pixels.Ptr + (y * 2048 + x) * 4;
					p[0] = (uint8)(x + i * 31); p[1] = (uint8)(y + i * 17); p[2] = (uint8)((x ^ y) + i); p[3] = (uint8)(64 + i * 48);
				}
				doc.FillRect(layer, .(128 * i, 256 * i, 512, 384), .((uint8)(60 * i), 255, 128, 200));
				var props = layer.Properties; props.blend = (ImageBlendMode)i; props.opacity = 0.75f + 0.05f * i;
				doc.SetLayerProperties(layer.id, props);
			}
			doc.SetLayerProperties(doc.AddVectorLayer("vector", "path M0 0 L2048 2048").id, .() { visible = false, opacity = 1 });
			Check(doc.Save(path, error), scope $"save reference canvas {error}");
			Check(doc.ExportPng(png, error), scope $"export reference canvas {error}");
			Console.WriteLine(scope $"D6a reference-canvas history {doc.History.UndoCount} steps {doc.History.Bytes / (1024 * 1024)} MiB");
		}
		let saveMs = watch.ElapsedMilliseconds;
		let reopened = scope ImageDocument();
		Check(reopened.Load(path, error) && reopened.layers.Count == 5 && !reopened.layers[4].visible && reopened.layers[4].kind == .Vector,
			scope $"reopen reference canvas {error}");
		let flat = scope List<uint8>(), exported = scope List<uint8>();
		reopened.Composite(flat);
		int32 w, h;
		Check(ReadPng(png, exported, out w, out h) && w == 2048 && h == 2048 && Same(flat, exported),
			"reopened reference canvas composites to the exported pixels");
		ReadMemory(out endRss, out endPeak);
		int64 fileSize = -1;
		if (File.GetLastWriteTimeUtc(path) case .Ok) { let probe = scope List<uint8>(); if (File.ReadAll(path, probe) case .Ok) fileSize = probe.Count; }
		Console.WriteLine(scope $"D6a reference-canvas 2048x2048 4 raster + 1 hidden vector: file {fileSize / (1024 * 1024)} MiB, rss start {startRss / 1024} MiB end {endRss / 1024} MiB, peak {endPeak / 1024} MiB (start peak {startPeak / 1024} MiB), build+save+export {saveMs} ms, total {watch.ElapsedMilliseconds} ms");
	}

	public static int Run()
	{
		sFailed = 0;
		sDir.Clear(); Path.GetTempPath(sDir); sDir.AppendF("tallow-d6a-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(sDir).IgnoreError();
		Compositing(); UndoRedo(); SaveReopen(); Preflight(); InterruptedSave(); Import();
		ReferenceCanvas();
		let toolFailures = ImageToolsTest.Run(sDir) + ImageExportTest.Run(sDir) + ImageEditorTest.Run(sDir) + VectorDrawingTest.Run(sDir) + VectorRasterTest.Run(sDir) + ImageVectorEditorTest.Run(sDir) + NormalMapTest.Run(sDir) + ImageNormalEditorTest.Run(sDir) + ImageEditingTest.Run();
		for (let entry in Directory.EnumerateFiles(sDir)) File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		Directory.Delete(sDir).IgnoreError();
		Console.WriteLine(scope $"D6a image-document RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed + toolFailures;
	}
}
