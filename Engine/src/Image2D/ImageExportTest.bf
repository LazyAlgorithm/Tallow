using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D6c gate (part of `--image2d-test`): export settings saved in the document (one undo step, reopen, byte-identical
/// re-save), `.timage` 1.1 unknown chunk/key preservation and 1.0 compatibility, export to every texture format with
/// reimported pixels compared against the composite, `.import` metadata written and merged, 16-bit source diagnostic.
static class ImageExportTest
{
	static int sFailed;
	static String sDir = new .() ~ delete _;

	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D6c image-export: {what}"); }
	}

	static mixin TempPath(StringView name) { scope:mixin String()..AppendF("{}/{}", sDir, name) }
	static bool Same(Span<uint8> a, Span<uint8> b) => ImageDocument.SameBytes(a, b);
	static void Bytes(ImageDocument doc, List<uint8> outBytes) { outBytes.Clear(); doc.Serialize(outBytes); }
	static void Recrc(List<uint8> data) { data.Count -= 4; let crc = PackFile.Crc32(data); for (int i < 4) data.Add((uint8)(crc >> (i * 8))); }

	/// Three layers with opaque, half-transparent and fully transparent areas, every blend path used.
	static void Build(ImageDocument doc)
	{
		let a = doc.AddRasterLayer("base");
		doc.FillRect(a, .(0, 0, 24, 16), .(30, 60, 90, 255));
		let b = doc.AddRasterLayer("mid");
		doc.FillRect(b, .(4, 2, 12, 10), .(220, 40, 10, 128));
		var p = b.Properties; p.blend = .Screen; p.opacity = 0.8f; doc.SetLayerProperties(b.id, p);
		let c = doc.AddRasterLayer("top");
		doc.FillRect(c, .(10, 6, 20, 6), .(5, 200, 120, 200));
		p = c.Properties; p.blend = .Multiply; doc.SetLayerProperties(c.id, p);
		// Leave a transparent corner: the base does not cover x >= 24.
	}

	static void Settings()
	{
		let doc = scope ImageDocument(32, 16);
		Build(doc);
		let path = TempPath!("settings.timage");
		let s = scope ImageExportSettings();
		s.format = .Tga; s.path.Set("out/hero.tga"); s.jpegQuality = 77;
		s.texture.Filter = .Nearest; s.texture.Wrap = .Clamp; s.texture.Mipmaps = false; s.texture.Compression = false;
		let before = scope List<uint8>(); Bytes(doc, before);
		let undo = doc.History.UndoCount;
		Check(doc.SetExportSettings(s) && doc.History.UndoCount == undo + 1, "changing export settings is one undo step");
		Check(!doc.SetExportSettings(s) && doc.History.UndoCount == undo + 1, "unchanged export settings record nothing");
		let after = scope List<uint8>(); Bytes(doc, after);
		Check(!Same(before, after), "export settings are part of the saved document");
		let probe = scope List<uint8>();
		doc.History.Undo(doc); Bytes(doc, probe); Check(Same(probe, before), "undo restores the previous export settings");
		doc.History.Redo(doc); Bytes(doc, probe); Check(Same(probe, after), "redo restores the new export settings");
		let error = scope String();
		Check(doc.Save(path, error), scope $"save with export settings: {error}");
		let reopened = scope ImageDocument();
		Check(reopened.Load(path, error), scope $"reopen with export settings: {error}");
		let e = reopened.exportSettings;
		Check(e.format == .Tga && e.path == "out/hero.tga" && e.jpegQuality == 77 && e.writeImport && e.texture.Filter == .Nearest &&
			e.texture.Wrap == .Clamp && !e.texture.Mipmaps && !e.texture.Compression && !e.texture.FullResolution, "export settings survive reopen");
		Bytes(reopened, probe); Check(Same(probe, after), "re-save of a reopened 1.1 document is byte-identical");
		Check(after[4] == 1 && after[5] == 0 && after[6] == 1 && after[7] == 0, "documents are written as format 1.1");
	}

	static void Compatibility()
	{
		let doc = scope ImageDocument(8, 8);
		Build(doc);
		let plain = scope List<uint8>(); Bytes(doc, plain);

		// A future minor (1.2) with an unknown export key and an unknown chunk loads, keeps both, and writes them back.
		doc.exportSettings.extra.Set("dither = ordered\n");
		let chunk = new ImageChunk() { tag = .((.)'Z', (.)'Z', (.)'N', (.)'1') };
		chunk.bytes.AddRange(scope uint8[](1, 2, 3, 0, 255));
		doc.unknownChunks.Add(chunk);
		let rich = scope List<uint8>(); Bytes(doc, rich);
		let future = scope List<uint8>()..AddRange(rich);
		future[6] = 2; Recrc(future);
		let probe = scope ImageDocument();
		let error = scope String();
		Check(probe.Deserialize(future, error), scope $"a future minor version (1.2) loads: {error}");
		Check(probe.exportSettings.extra == "dither = ordered\n", "unknown export setting keys are kept");
		Check(probe.unknownChunks.Count == 1 && probe.unknownChunks[0].tag[3] == '1' && Same(probe.unknownChunks[0].bytes, chunk.bytes),
			"unknown chunks are kept byte for byte");
		let back = scope List<uint8>(); Bytes(probe, back);
		Check(Same(back, rich), "a 1.2 document is written back with its unknown fields unchanged");
		let again = scope ImageDocument();
		Check(again.Deserialize(back, error) && again.unknownChunks.Count == 1 && again.exportSettings.extra == "dither = ordered\n",
			"unknown fields survive a second round trip");

		// A 1.0 document (no chunk section) still loads with default export settings.
		let defaults = scope ImageExportSettings();
		let settingsText = defaults.ToText(.. scope .());
		let old = scope List<uint8>()..AddRange(plain);
		old.Count -= 4 + 4 + 8 + settingsText.Length;
		old.Add(0); old.Add(0); old.Add(0); old.Add(0);
		old[6] = 0; Recrc(old);
		let legacy = scope ImageDocument();
		error.Clear();
		Check(legacy.Deserialize(old, error), scope $"a 1.0 document still loads: {error}");
		Bytes(legacy, back);
		Check(Same(back, plain), "a 1.0 document is upgraded to 1.1 with default settings and identical layers");

		// Refusals leave the open document unchanged.
		void Refused(List<uint8> bytes, StringView what)
		{
			let target = scope ImageDocument(9, 9);
			let keep = target.AddRasterLayer("keep");
			target.exportSettings.path.Set("keep.png");
			let message = scope String();
			Check(!target.Deserialize(bytes, message) && !message.IsEmpty, scope $"{what} is refused");
			Check(target.width == 9 && target.layers.Count == 1 && target.layers[0] == keep && target.exportSettings.path == "keep.png" &&
				target.unknownChunks.IsEmpty, scope $"{what} leaves the open document unchanged");
		}
		let bad = scope List<uint8>();
		// Second EXPT chunk.
		bad..Clear().AddRange(plain); bad.Count -= 4;
		let chunkStart = bad.Count - (8 + settingsText.Length);
		let exptChunk = scope List<uint8>()..AddRange(Span<uint8>(bad.Ptr + chunkStart, 8 + settingsText.Length));
		bad.AddRange(exptChunk); bad[chunkStart - 4] = 2; bad.Add(0); bad.Add(0); bad.Add(0); bad.Add(0); Recrc(bad);
		Refused(bad, "a duplicate EXPT chunk");
		// Unknown format value.
		let s = scope ImageDocument(8, 8); Build(s); s.exportSettings.format = .Png;
		Bytes(s, bad);
		let at = IndexOf(bad, "format = png");
		if (at >= 0) { bad[at + 9] = (.)'x'; Recrc(bad); Refused(bad, "an unknown export format"); }
		else Check(false, "found the format key");
		// Chunk length past the end.
		bad..Clear().AddRange(plain); bad[chunkStart + 4] = 0xFF; bad[chunkStart + 5] = 0xFF; Recrc(bad);
		Refused(bad, "a chunk longer than the document");
		// Future major still refused.
		bad..Clear().AddRange(plain); bad[4] = 2; Recrc(bad);
		Refused(bad, "a future major version");
	}

	static int IndexOf(List<uint8> data, StringView text)
	{
		for (int i = 0; i + text.Length <= data.Count; i++)
			if (Internal.MemCmp(data.Ptr + i, text.Ptr, text.Length) == 0) return i;
		return -1;
	}

	/// Decodes an exported picture through the same import path an artist uses and returns its pixels.
	static bool Reimport(StringView path, List<uint8> outPixels, out int32 w, out int32 h)
	{
		w = h = 0;
		let doc = scope ImageDocument(1, 1);
		let error = scope String();
		if (!(doc.ImportRaster(path, "re", error) case .Ok(let layer))) { Check(false, scope $"reimport {path}: {error}"); return false; }
		w = layer.width; h = layer.height;
		outPixels.Clear(); outPixels.AddRange(layer.pixels);
		return true;
	}

	static void Formats()
	{
		let doc = scope ImageDocument(32, 16);
		Build(doc);
		let flat = scope List<uint8>(); doc.Composite(flat);
		let pixels = scope List<uint8>();
		let error = scope String();
		for (let format in ImageExportFormat[?](.Png, .Tga, .Bmp))
		{
			let path = TempPath!(scope $"formats{format.Extension}");
			error.Clear();
			Check(doc.ExportAs(path, format, 90, error), scope $"export {format.Key}: {error}");
			if (Reimport(path, pixels, let w, let h))
				Check(w == 32 && h == 16 && Same(pixels, flat), scope $"{format.Key} export reimports to the exact composite (colour and alpha)");
			let first = scope List<uint8>(); File.ReadAll(path, first).IgnoreError();
			doc.ExportAs(path, format, 90, error);
			let second = scope List<uint8>(); File.ReadAll(path, second).IgnoreError();
			Check(first.Count > 0 && Same(first, second), scope $"{format.Key} export bytes are deterministic");
		}

		// JPG: transparency is reported and dropped; an opaque document comes back within lossy tolerance.
		let jpg = TempPath!("formats.jpg");
		let warning = scope String();
		error.Clear();
		Check(doc.ExportAs(jpg, .Jpg, 95, error, warning) && warning.Contains("transparency"), "JPG export warns that alpha is dropped");
		let opaque = scope ImageDocument(32, 16);
		Build(opaque);
		let under = opaque.AddRasterLayer("under", 0);
		opaque.FillRect(under, .(0, 0, 32, 16), .(250, 250, 250, 255));
		let opaqueFlat = scope List<uint8>(); opaque.Composite(opaqueFlat);
		warning.Clear();
		Check(opaque.ExportAs(jpg, .Jpg, 95, error, warning) && warning.IsEmpty, "an opaque JPG export has no warning");
		if (Reimport(jpg, pixels, let w, let h) && w == 32 && h == 16)
		{
			int64 total = 0; int worst = 0; bool alpha = true;
			for (int i < pixels.Count)
			{
				if (i % 4 == 3) { alpha &= pixels[i] == 255; continue; }
				let d = Math.Abs((int)pixels[i] - (int)opaqueFlat[i]);
				total += d; worst = Math.Max(worst, d);
			}
			let mean = (double)total / (32 * 16 * 3);
			Console.WriteLine(scope $"D6c jpg q95 reimport: mean abs error {mean:0.00}, max {worst}");
			Check(alpha && mean < 4.0, scope $"JPG q95 reimport is close to the composite (mean {mean:0.00})");
		}
		else Check(false, "JPG reimport has the canvas size");
	}

	static void ExportWithSettings()
	{
		let doc = scope ImageDocument(32, 16);
		Build(doc);
		let docPath = TempPath!("sprite.timage");
		let error = scope String();
		let written = scope String();

		// Defaults: PNG beside the document, named after it, with an .import.
		Check(doc.Export(docPath, error, written), scope $"export with default settings: {error}");
		Check(written == TempPath!("sprite.png") && File.Exists(scope $"{written}.import"), "default export goes beside the document with .import");

		let s = scope ImageExportSettings();
		s.format = .Tga; s.path.Set("out/sprite-tex.tga");
		s.texture.Filter = .Nearest; s.texture.Wrap = .Mirror; s.texture.Mipmaps = false; s.texture.FullResolution = true;
		doc.SetExportSettings(s);
		let target = TempPath!("out/sprite-tex.tga");
		Directory.CreateDirectory(TempPath!("out")).IgnoreError();
		File.WriteAllText(scope $"{target}.import", "filter = default\ncustomKey = 7\n# kept comment\n").IgnoreError();
		error.Clear();
		Check(doc.Export(docPath, error, written) && written == target, scope $"export with document settings: {error}");
		let importText = scope String();
		File.ReadAllText(scope $"{target}.import", importText).IgnoreError();
		let options = TextureOptions.Parse(importText);
		Check(options.Filter == .Nearest && options.Wrap == .Mirror && !options.Mipmaps && options.Compression && options.FullResolution &&
			!options.Virtual, ".import holds the document's texture options as the engine reads them");
		Check(importText.Contains("customKey = 7") && importText.Contains("# kept comment") && !importText.Contains("filter = default"),
			".import merge keeps unknown lines and replaces known keys");

		// Save, reopen, export again: identical picture bytes and reimported pixels equal the composite.
		Check(doc.Save(docPath, error), "save before re-export");
		let first = scope List<uint8>(); File.ReadAll(target, first).IgnoreError();
		let reopened = scope ImageDocument();
		Check(reopened.Load(docPath, error), scope $"reopen for re-export: {error}");
		File.Delete(target).IgnoreError();
		Check(reopened.Export(docPath, error), scope $"re-export after reopen: {error}");
		let second = scope List<uint8>(); File.ReadAll(target, second).IgnoreError();
		Check(first.Count > 0 && Same(first, second), "reopened document exports identical bytes");
		let flat = scope List<uint8>(); reopened.Composite(flat);
		let pixels = scope List<uint8>();
		if (Reimport(target, pixels, let w, let h)) Check(Same(pixels, flat), "re-exported picture reimports to the composite");
		let importAgain = scope String();
		File.ReadAllText(scope $"{target}.import", importAgain).IgnoreError();
		Check(importAgain == importText, "re-export leaves the merged .import unchanged");

		for (let entry in Directory.EnumerateFiles(TempPath!("out"))) File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		Directory.Delete(TempPath!("out")).IgnoreError();
	}

	/// Writes a 2x2 RGBA PNG with 16-bit channels using stored (uncompressed) deflate blocks.
	static void Write16BitPng(StringView path)
	{
		let raw = scope List<uint8>();
		for (int y < 2)
		{
			raw.Add(0);
			for (int x < 2)
				for (int c < 4)
				{
					let v = (uint16)(c == 3 ? 0xFFFF : 0x1234 * (1 + x + y * 2 + c));
					raw.Add((uint8)(v >> 8)); raw.Add((uint8)v);
				}
		}
		let z = scope List<uint8>();
		z.Add(0x78); z.Add(0x01); z.Add(1); z.Add((uint8)raw.Count); z.Add(0); z.Add((uint8)~raw.Count); z.Add(0xFF);
		z.AddRange(raw);
		uint32 a = 1, b = 0;
		for (let v in raw) { a = (a + v) % 65521; b = (b + a) % 65521; }
		let adler = (b << 16) | a;
		for (int i < 4) z.Add((uint8)(adler >> ((3 - i) * 8)));
		let png = scope List<uint8>();
		png.AddRange(scope uint8[](0x89, (.)'P', (.)'N', (.)'G', 13, 10, 26, 10));
		void Chunk(StringView type, Span<uint8> data)
		{
			for (int i < 4) png.Add((uint8)(data.Length >> ((3 - i) * 8)));
			let start = png.Count;
			png.AddRange(Span<uint8>((uint8*)type.Ptr, 4));
			png.AddRange(data);
			let crc = PackFile.Crc32(.(png.Ptr + start, png.Count - start));
			for (int i < 4) png.Add((uint8)(crc >> ((3 - i) * 8)));
		}
		Chunk("IHDR", scope uint8[](0, 0, 0, 2, 0, 0, 0, 2, 16, 6, 0, 0, 0));
		Chunk("IDAT", z);
		Chunk("IEND", .());
		File.WriteAll(path, png).IgnoreError();
	}

	static void SixteenBit()
	{
		let path = TempPath!("deep.png");
		Write16BitPng(path);
		let source = scope List<uint8>(); File.ReadAll(path, source).IgnoreError();
		let doc = scope ImageDocument(2, 2);
		let error = scope String(), warning = scope String();
		Check(ImageDocument.SourceBitDepth(path) == 16, "16-bit PNG depth is detected");
		if (doc.ImportRaster(path, "deep", error, -1, warning) case .Ok(let layer))
		{
			Check(warning.Contains("16-bit"), scope $"16-bit source import is diagnosed: '{warning}'");
			Check(layer.pixels[0] == 0x12 && layer.pixels[4] == 0x24 && layer.pixels[3] == 0xFF, "16-bit channels keep their high byte");
		}
		else Check(false, scope $"16-bit PNG imports: {error}");
		let after = scope List<uint8>(); File.ReadAll(path, after).IgnoreError();
		Check(Same(source, after), "16-bit source file is unchanged");
		let eight = TempPath!("eight.png");
		doc.ExportPng(eight, error);
		warning.Clear();
		let imported = doc.ImportRaster(eight, "eight", error, -1, warning) case .Ok;
		Check(imported && warning.IsEmpty && ImageDocument.SourceBitDepth(eight) == 8, "8-bit source import has no diagnostic");
	}

	public static int Run(StringView dir)
	{
		sFailed = 0;
		sDir.Set(dir);
		Settings(); Compatibility(); Formats(); ExportWithSettings(); SixteenBit();
		Console.WriteLine(scope $"D6c image-export RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
