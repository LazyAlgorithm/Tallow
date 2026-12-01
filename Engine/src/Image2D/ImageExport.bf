using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D6c: the picture formats an image document exports to, the ones the engine loads as textures
/// (`TextureImportSettings.IsPicture` minus the float formats). JPG has no alpha and is lossy.
enum ImageExportFormat : uint8
{
	case Png, Tga, Bmp, Jpg, Count;

	public StringView Extension
	{
		get
		{
			switch (this)
			{
			case .Tga: return ".tga";
			case .Bmp: return ".bmp";
			case .Jpg: return ".jpg";
			default: return ".png";
			}
		}
	}

	public StringView Key => Extension.Substring(1);

	public static bool Parse(StringView key, out ImageExportFormat format)
	{
		for (uint8 i < (uint8)Count)
			if (((ImageExportFormat)i).Key.Equals(key, true)) { format = (.)i; return true; }
		format = .Png;
		return false;
	}
}

/// D6c: per-document export settings, saved in the document (`EXPT` chunk of `.timage` 1.1 as `key = value` lines).
/// Keys this engine does not know are kept verbatim in `extra` and written back, so a newer editor's settings survive.
class ImageExportSettings
{
	public const float MinScale = 0.0625f;
	public const float MaxScale = 16;

	public ImageExportFormat format = .Png;
	/// D7b: output pixels per canvas pixel; vector layers are rasterized at this size. Saved only when it is not 1.
	public float scale = 1;
	/// Destination relative to the document's folder ('/' separated); empty exports beside the document with the
	/// document's name and the format's extension.
	public String path = new .() ~ delete _;
	public int32 jpegQuality = 90;
	/// Write `<picture>.import` texture metadata beside the export (keys the engine's `TextureOptions` reads).
	public bool writeImport = true;
	public TextureOptions texture = .();
	/// Unknown `key = value` lines, in file order.
	public String extra = new .() ~ delete _;

	public void CopyFrom(ImageExportSettings other)
	{
		format = other.format; scale = other.scale; path.Set(other.path); jpegQuality = other.jpegQuality;
		writeImport = other.writeImport; texture = other.texture; extra.Set(other.extra);
	}

	public void ToText(String outText)
	{
		outText.AppendF("format = {}\npath = {}\njpegQuality = {}\nimport = {}\n", format.Key, path, jpegQuality, writeImport ? 1 : 0);
		if (scale != 1)
		{
			outText.Append("scale = ");
			scale.ToString(outText, "R", null);
			outText.Append('\n');
		}
		TextureImportText(texture, outText);
		outText.Append(extra);
	}

	/// False for NaN as well as out of range.
	public static bool IsValidScale(float scale) => scale >= MinScale && scale <= MaxScale;

	/// The `.import` lines for `options`, the keys and spellings the editor's texture inspector writes.
	public static void TextureImportText(TextureOptions options, String outText)
	{
		outText.AppendF("filter = {}\nwrap = {}\nmipmaps = {}\ncompression = {}\nfullResolution = {}\nvirtual = {}\n",
			options.Filter == .Nearest ? "nearest" : "default",
			options.Wrap == .Clamp ? "clamp" : (options.Wrap == .Mirror ? "mirror" : "repeat"),
			options.Mipmaps ? 1 : 0, options.Compression ? 1 : 0, options.FullResolution ? 1 : 0, options.Virtual ? 1 : 0);
		if (let content = options.Content)
			outText.AppendF("textureKind = {}\n", content == .Normal ? "normal" : (content == .Data ? "data" : "color"));
		if (let normalY = options.NormalY)
			outText.AppendF("normalY = {}\n", normalY == .DirectX ? "directx" : "opengl");
	}

	static bool IsTextureKey(StringView key) =>
		key == "filter" || key == "wrap" || key == "mipmaps" || key == "compression" || key == "fullResolution" || key == "virtual" || key == "textureKind" || key == "normalY";

	/// Reads `ToText` output. Malformed values of known keys fail; unknown keys go to `extra`.
	public bool Parse(StringView text, String error)
	{
		let textureLines = scope String();
		for (var line in text.Split('\n'))
		{
			if (line.IsWhiteSpace) continue;
			let equals = line.IndexOf('=');
			if (equals < 0) { extra.AppendF("{}\n", line); continue; }
			var key = line.Substring(0, equals); key.Trim();
			var value = line.Substring(equals + 1); value.Trim();
			switch (key)
			{
			case "format":
				if (!ImageExportFormat.Parse(value, out format)) { error.AppendF("Unknown export format '{}'.", value); return false; }
			case "path": path.Set(value);
			case "scale":
				if (float.Parse(value) case .Ok(let parsed) && IsValidScale(parsed)) scale = parsed;
				else { error.AppendF("Bad export scale '{}'.", value); return false; }
			case "jpegQuality":
				if (int32.Parse(value) case .Ok(let q) && q >= 1 && q <= 100) jpegQuality = q;
				else { error.AppendF("Bad JPEG quality '{}'.", value); return false; }
			case "import": writeImport = value != "0";
			default:
				if (IsTextureKey(key)) textureLines.AppendF("{}\n", line);
				else extra.AppendF("{}\n", line);
			}
		}
		texture = TextureOptions.Parse(textureLines);
		return true;
	}

	/// Merges `options` into existing `.import` text: known texture keys are replaced, every other line is kept.
	public static void MergeImportText(StringView existing, TextureOptions options, String outText)
	{
		for (var line in existing.Split('\n'))
		{
			if (line.IsWhiteSpace) continue;
			let equals = line.IndexOf('=');
			var key = equals < 0 ? line : line.Substring(0, equals);
			key.Trim();
			// The optional keys are replaced only when `options` states them.
			let unstated = (key == "textureKind" && options.Content == null) || (key == "normalY" && options.NormalY == null);
			if (!IsTextureKey(key) || unstated) outText.AppendF("{}\n", line);
		}
		TextureImportText(options, outText);
	}
}

/// A `.timage` 1.1+ trailer chunk this engine does not understand, kept byte for byte and written back on save.
class ImageChunk
{
	public uint8[4] tag;
	public List<uint8> bytes = new .() ~ delete _;
}

/// Changing the export settings is one undo step (they are saved in the document, so they make it dirty).
class ImageExportSettingsEdit : ImageEdit
{
	ImageExportSettings mBefore = new .() ~ delete _;
	ImageExportSettings mAfter = new .() ~ delete _;
	public this(ImageExportSettings before, ImageExportSettings after) { mBefore.CopyFrom(before); mAfter.CopyFrom(after); }
	public override void Undo(ImageDocument document) => document.exportSettings.CopyFrom(mBefore);
	public override void Redo(ImageDocument document) => document.exportSettings.CopyFrom(mAfter);
	public override int Bytes => 256 + mBefore.path.Length + mAfter.path.Length + mBefore.extra.Length + mAfter.extra.Length;
}

extension ImageDocument
{
	[CLink] static extern uint8* tn_image_encode(uint8* pixels, int32 width, int32 height, int32 format, int32 quality, int32* size);
	[CLink] static extern void tn_image_free_encoded(uint8* bytes);

	/// Replaces the export settings as one undo step; nothing is recorded when they are unchanged or the scale is out
	/// of range (such a document could not be loaded again).
	public bool SetExportSettings(ImageExportSettings settings)
	{
		if (!ImageExportSettings.IsValidScale(settings.scale)) return false;
		let a = exportSettings.ToText(.. scope .()), b = settings.ToText(.. scope .());
		if (a == b) return false;
		History.Push(this, new ImageExportSettingsEdit(exportSettings, settings));
		exportSettings.CopyFrom(settings);
		return true;
	}

	/// Where `Export` writes for a document saved at `documentPath`.
	public void ExportPath(StringView documentPath, String outPath)
	{
		let folder = Path.GetDirectoryPath(documentPath, .. scope .());
		if (exportSettings.path.IsEmpty)
		{
			let stem = Path.GetFileNameWithoutExtension(documentPath, .. scope .());
			outPath.Append(folder);
			if (!folder.IsEmpty) outPath.Append('/');
			outPath.AppendF("{}{}", stem, exportSettings.format.Extension);
		}
		else if (exportSettings.path.StartsWith('/') || (exportSettings.path.Length > 1 && exportSettings.path[1] == ':'))
			outPath.Append(exportSettings.path);
		else
		{
			outPath.Append(folder);
			if (!folder.IsEmpty) outPath.Append('/');
			outPath.Append(exportSettings.path);
		}
	}

	/// Flattens the canvas at `scale` and writes it in `format`, replacing the destination atomically. Fails without
	/// writing when a visible vector layer cannot be read. `warning` (optional) gets non-fatal notes, such as alpha
	/// dropped by JPG.
	public bool ExportAs(StringView path, ImageExportFormat format, int32 jpegQuality, String error, String warning = null, float scale = 1)
	{
		if (!ScaledSize(scale, let outWidth, let outHeight, error)) return false;
		let flat = scope List<uint8>();
		if (!CompositeScaled(flat, outWidth, outHeight, error)) return false;
		if (format == .Jpg && warning != null)
			for (int i = 3; i < flat.Count; i += 4)
				if (flat[i] != 255) { warning.AppendF("{} has transparency; JPG keeps colour only.\n", path); break; }
		int32 size = 0;
		let bytes = tn_image_encode(flat.Ptr, outWidth, outHeight, (int32)format, jpegQuality, &size);
		if (bytes == null || size <= 0)
		{
			error.AppendF("Could not encode {} as {}.", path, format.Key);
			return false;
		}
		defer tn_image_free_encoded(bytes);
		if (!AtomicFile.Write(path, StringView((char8*)bytes, size), "image export"))
		{
			error.AppendF("Could not write {}.", path);
			return false;
		}
		return true;
	}

	/// --image2d-export <document.timage>: exports it with its own settings, with no window; returns the exit code.
	public static int ExportFile(StringView documentPath)
	{
		let document = scope ImageDocument();
		let error = scope String();
		let written = scope String();
		let warning = scope String();
		if (!document.Load(documentPath, error) || !document.Export(documentPath, error, written, warning))
		{
			Log.Error(error);
			return 1;
		}
		if (!warning.IsEmpty)
			Log.Warning(warning);
		Console.WriteLine(scope $"Exported {written}");
		return 0;
	}

	/// Exports with the document's own settings: the picture at `ExportPath`, then (when enabled) its `.import`
	/// texture metadata, merged into any existing one so keys this engine does not write are kept.
	public bool Export(StringView documentPath, String error, String outWritten = null, String warning = null)
	{
		let target = ExportPath(documentPath, .. scope .());
		let folder = Path.GetDirectoryPath(target, .. scope .());
		if (!folder.IsEmpty && !Directory.Exists(folder)) Directory.CreateDirectory(folder).IgnoreError();
		if (!ExportAs(target, exportSettings.format, exportSettings.jpegQuality, error, warning, exportSettings.scale)) return false;
		if (exportSettings.writeImport)
		{
			let importPath = scope $"{target}.import";
			let existing = scope String();
			if (File.Exists(importPath)) File.ReadAllText(importPath, existing).IgnoreError();
			let text = ImageExportSettings.MergeImportText(existing, exportSettings.texture, .. scope .());
			if (!AtomicFile.Write(importPath, text, "texture import settings"))
			{
				error.AppendF("Exported {} but could not write {}.", target, importPath);
				return false;
			}
			TextureOptionsFor.Forget(target);
		}
		if (warning != null && exportSettings.texture.Content == .Normal)
			DiagnoseNormalExport(target, warning);
		outWritten?.Set(target);
		return true;
	}

	/// Notes why an export declared as a normal map may not light as drawn: a green convention the renderer does not
	/// read or that the slopes contradict, and pixels that are not normals.
	void DiagnoseNormalExport(StringView target, String warning)
	{
		let declared = exportSettings.texture.NormalY ?? .OpenGL;
		if (declared == .DirectX)
			warning.AppendF("{} is a DirectX normal map; the renderer reads OpenGL, so its up and down are swapped (flip its green channel).\n", target);
		let flat = scope List<uint8>();
		if (!CompositeScaled(flat, width, height, null)) return;
		let report = NormalMap.Inspect(flat, width, height);
		if (report.denormalized > 0 || report.backFacing > 0)
			warning.AppendF("{} has {} pixels that are not unit length and {} pointing into the surface (renormalize the layers).\n",
				target, report.denormalized, report.backFacing);
		if (report.convention != .Unknown && (report.convention == .DirectX) != (declared == .DirectX))
			warning.AppendF("{} is declared {} but its slopes look {}.\n", target,
				declared == .DirectX ? "DirectX" : "OpenGL", report.convention == .DirectX ? "DirectX" : "OpenGL");
	}
}
