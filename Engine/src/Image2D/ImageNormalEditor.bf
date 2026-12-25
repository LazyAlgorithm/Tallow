using System;
using System.Collections;

namespace Tallow;

/// D8d: normal-map authoring and lit preview in the image editor. The tool settings, panel commands and preview of
/// `ImageEditorSession`, without UI (`ImageNormalEditorTest` drives them headless). Every document change goes through
/// the D8a commands and is one undo step; preview settings are view state, neither saved nor undone.

/// What the editor shows besides the canvas.
enum ImagePreviewMode : uint8 { Off, SideBySide, Lit }

/// A light of the editor's lit preview. Distances are in lengths of the picture's longer side.
struct ImagePreviewLight
{
	/// Directional or Point; the preview's global light is its ambient colour.
	public Light2DType type = .Directional;
	public Color color = .White;
	public float intensity = 1;
	/// Directional: where the light comes from, in degrees: 0 the right, 90 the top of the picture.
	public float azimuth = 45;
	/// Directional: degrees above the picture's plane; 90 shines straight at it.
	public float elevation = 35;
	/// Point: the place over the picture, 0..1 from the left and from the top.
	public float x = 0.75f, y = 0.25f;
	public float range = 1.2f;
	/// Point: how far in front of the picture it is taken to be for its normals.
	public float height = 0.25f;

	public this() { }

	/// Towards a directional light: +X right, +Y up the picture, +Z out of it.
	public Vector3 Direction
	{
		get
		{
			let a = azimuth * Math.PI_f / 180, e = elevation * Math.PI_f / 180;
			return .(Math.Cos(e) * Math.Cos(a), Math.Cos(e) * Math.Sin(a), Math.Sin(e));
		}
	}
}

extension ImageEditorSession
{
	/// `normalSourceId`: heights come from the visible picture (new layers only).
	public const uint32 VisibleSource = uint32.MaxValue;
	/// The preview's longer side is at most this many pixels.
	public const int32 PreviewMaxSide = 384;

	/// Generation settings; `convention` is the one for new maps (see `ToolConvention`).
	public NormalMapSettings normalSettings = .();
	public NormalWriteMode normalMode = .Replace;
	/// The height source: 0 the selected layer, `VisibleSource`, or a raster layer's ID.
	public uint32 normalSourceId;
	/// The direction the normal brush paints, in degrees: the way it leans (0 right, 90 up) and how far from facing out.
	public float normalAzimuth = 0, normalTilt = 35;
	/// Height of the emboss tool's relief in pixels; negative dents.
	public float embossDepth = 4;
	public float normalBlurSigma = 2;

	ImagePreviewMode mPreviewMode;
	List<ImagePreviewLight> mPreviewLights = new .() { .() } ~ delete _;
	int mSelectedLight;
	Color mPreviewAmbient = .White;
	float mPreviewAmbientIntensity = 0.15f;
	float mPreviewStrength = 1;
	bool mPreviewAsSprite;
	uint32 mPreviewNormalId, mPreviewAlbedoId;
	String mPreviewPicturePath = new .() ~ delete _;
	List<uint8> mPreviewPicture = new .() ~ delete _;
	int32 mPreviewPictureWidth, mPreviewPictureHeight;
	int mPreviewRevision = 1;
	int mAutoNormalRevision;
	uint32 mAutoNormalId;
	int mReportRevision;
	uint32 mReportLayer;
	NormalMapReport mReport;

	public ImagePreviewMode PreviewMode => mPreviewMode;
	public int PreviewLightCount => mPreviewLights.Count;
	public ImagePreviewLight PreviewLight(int index) => mPreviewLights[index];
	public int SelectedPreviewLight => mSelectedLight;
	public Color PreviewAmbient => mPreviewAmbient;
	public float PreviewAmbientIntensity => mPreviewAmbientIntensity;
	public float PreviewStrength => mPreviewStrength;
	/// The preview reads green as lit sprites do (OpenGL) instead of in the map's convention.
	public bool PreviewAsSprite => mPreviewAsSprite;
	/// The chosen normal and colour layers (0 = automatic).
	public uint32 PreviewNormalChoice => mPreviewNormalId;
	public uint32 PreviewAlbedoChoice => mPreviewAlbedoId;
	public StringView PreviewPicturePath => mPreviewPicturePath;
	/// Changes whenever a preview setting does; with `Revision`, when the preview must be drawn again.
	public int PreviewRevision => mPreviewRevision;

	void ResetNormalState()
	{
		normalSourceId = 0;
		mPreviewNormalId = mPreviewAlbedoId = 0;
		ClearPreviewPicture();
	}

	// ---- normal tools ----

	/// The green convention painting and partial writes use: the one the document states for its export, so a map never
	/// mixes two; else the one chosen for new maps.
	public NormalYConvention ToolConvention => document.exportSettings.texture.NormalY ?? normalSettings.convention;

	public Vector3 NormalDirection
	{
		get
		{
			let a = normalAzimuth * Math.PI_f / 180, t = Math.Clamp(normalTilt, 0, 90) * Math.PI_f / 180;
			float Snap(float v) => Math.Abs(v) < 1e-6f ? 0 : v;
			return .(Snap(Math.Sin(t) * Math.Cos(a)), Snap(Math.Sin(t) * Math.Sin(a)), Math.Max(Snap(Math.Cos(t)), 0));
		}
	}

	bool NormalFail(StringView message) { status.Set(message); return false; }

	/// A chosen height source that is gone means the selected layer again.
	void DropStaleSource()
	{
		if (normalSourceId != VisibleSource && document.Find(normalSourceId) == null) normalSourceId = 0;
	}

	/// A new normal-map layer on top from the height source, selected. Its source stays chosen, so generating again
	/// does not read the new map.
	public bool NewNormalLayer()
	{
		CancelDrag();
		DropStaleSource();
		ImageLayer source = null;
		if (normalSourceId != VisibleSource)
		{
			source = normalSourceId == 0 ? ActiveLayer : document.Find(normalSourceId);
			if (source == null) return NormalFail("Choose a raster layer (or the visible picture) as the height source.");
		}
		let error = scope String();
		let layer = document.AddNormalMapLayer(source, normalSettings, scope $"Normal map {document.nextLayerId}", error);
		if (layer == null) return NormalFail(error);
		if (source != null) normalSourceId = source.id;
		activeLayerId = layer.id;
		MatchToolToLayer();
		Touch();
		status.Set(scope $"Added {layer.name} ({normalSettings.convention} green).");
		return true;
	}

	/// Writes the source's normals into the selected layer (inside the selection), replacing or adding to its own.
	public bool GenerateIntoActive()
	{
		CancelDrag();
		let target = RasterLayer();
		if (target == null) return false;
		DropStaleSource();
		if (normalSourceId == VisibleSource) return NormalFail("Writing into a layer needs a layer as the height source.");
		let source = normalSourceId == 0 ? target : document.Find(normalSourceId);
		if (source == null) return false;
		var settings = normalSettings;
		// old pixels remain, so the new ones must agree with them
		if (normalMode == .Combine || document.selection != null) settings.convention = ToolConvention;
		let error = scope String();
		if (!document.GenerateNormalMap(target, source, settings, error, normalMode)) return NormalFail(error);
		Touch();
		status.Set(scope $"Generated normals into {target.name} ({settings.convention} green).");
		return true;
	}

	public bool BlurActiveNormals()
	{
		CancelDrag();
		let layer = RasterLayer();
		if (layer == null) return false;
		if (!document.BlurNormals(layer, normalBlurSigma, normalSettings.wrap))
			return NormalFail(scope $"Blur needs a size above 0, at most {NormalMapSettings.MaxSmooth}.");
		Touch();
		return true;
	}

	public bool RenormalizeActive()
	{
		CancelDrag();
		let layer = RasterLayer();
		if (layer == null || !document.RenormalizeNormals(layer)) return false;
		Touch();
		return true;
	}

	/// Converts the selected layer between OpenGL and DirectX green.
	public bool FlipActiveGreen()
	{
		CancelDrag();
		let layer = RasterLayer();
		if (layer == null || !document.FlipNormalGreen(layer)) return false;
		Touch();
		return true;
	}

	/// States in the export settings that the picture is a normal map in `convention`; no pixel changes. One undo step.
	public bool DeclareNormalExport(NormalYConvention convention)
	{
		CancelDrag();
		let settings = scope ImageExportSettings();
		settings.CopyFrom(document.exportSettings);
		settings.texture.Content = .Normal;
		settings.texture.NormalY = convention;
		normalSettings.convention = convention;
		return SetExportSettings(settings);
	}

	// ---- inspection ----

	/// What the selected raster layer holds, read as normals.
	public NormalMapReport ActiveNormalReport
	{
		get
		{
			if (mReportRevision != Revision || mReportLayer != activeLayerId)
			{
				mReportRevision = Revision;
				mReportLayer = activeLayerId;
				mReport = document.InspectNormals(ActiveLayer);
			}
			return mReport;
		}
	}

	/// The inspection panel's text, one finding per line.
	public void DescribeNormals(String outText)
	{
		let layer = ActiveLayer;
		if (layer == null || layer.kind != .Raster) { outText.Append("Select a raster layer to inspect.\n"); return; }
		let report = ActiveNormalReport;
		if (report.pixels == 0) outText.Append("The layer is empty.\n");
		else if (report.IsValid) outText.AppendF("{} pixels, all valid normals.\n", report.pixels);
		else
		{
			outText.AppendF("{} pixels.\n", report.pixels);
			if (report.denormalized > 0) outText.AppendF("{} are not unit length.\n", report.denormalized);
			if (report.backFacing > 0) outText.AppendF("{} point into the surface.\n", report.backFacing);
		}
		if (report.convention == .Unknown) outText.Append("Slopes: green convention unclear.\n");
		else outText.AppendF("Slopes look {}.\n", report.convention == .OpenGL ? "OpenGL" : "DirectX");
		let texture = document.exportSettings.texture;
		let stated = texture.NormalY;
		if (texture.Content != .Normal) outText.Append("Export: not declared a normal map.\n");
		else outText.AppendF("Export: normal map, {} green.\n", (stated ?? .OpenGL) == .OpenGL ? "OpenGL" : "DirectX");
		if (stated != null && report.convention != .Unknown && (report.convention == .DirectX) != (stated.Value == .DirectX))
			outText.Append("Warning: the slopes contradict the declared green.\n");
		if (ToolConvention == .DirectX)
			outText.Append("Warning: sprites read OpenGL green; flip before use.\n");
	}

	// ---- preview settings ----

	public void TouchPreview() => mPreviewRevision++;

	public void SetPreviewMode(ImagePreviewMode mode)
	{
		if (mPreviewMode == mode) return;
		CancelDrag();
		mPreviewMode = mode;
		TouchPreview();
	}

	public void SetPreviewStrength(float strength)
	{
		if (!strength.IsFinite) return;
		mPreviewStrength = Math.Clamp(strength, 0, 8);
		TouchPreview();
	}

	public void SetPreviewAmbient(Color color, float intensity)
	{
		if (!intensity.IsFinite) return;
		mPreviewAmbient = color;
		mPreviewAmbientIntensity = Math.Clamp(intensity, 0, 8);
		TouchPreview();
	}

	public void SetPreviewAsSprite(bool asSprite) { mPreviewAsSprite = asSprite; TouchPreview(); }

	public void SetPreviewLayers(uint32 normalId, uint32 albedoId)
	{
		mPreviewNormalId = normalId;
		mPreviewAlbedoId = albedoId;
		TouchPreview();
	}

	/// A picture file as the preview's colour, stretched over the canvas as a sprite's colour and normal map share
	/// their coordinates. It is only read.
	public bool LoadPreviewAlbedo(StringView picture, String error)
	{
		let holder = scope ImageDocument(1, 1);
		switch (holder.ImportRaster(picture, "colour", error))
		{
		case .Ok(let layer):
			mPreviewPicture.Clear();
			mPreviewPicture.AddRange(layer.pixels);
			mPreviewPictureWidth = layer.width; mPreviewPictureHeight = layer.height;
			mPreviewPicturePath.Set(picture);
			TouchPreview();
			return true;
		case .Err:
			status.Set(error);
			return false;
		}
	}

	public void ClearPreviewPicture()
	{
		mPreviewPicture.Clear();
		mPreviewPicturePath.Clear();
		TouchPreview();
	}

	/// Adds and selects a light; false for a global light or beyond the number a sprite can have.
	public bool AddPreviewLight(Light2DType type)
	{
		if (type == .Global || type == .Spot || mPreviewLights.Count >= SpriteLighting.MaxLights) return false;
		var light = ImagePreviewLight();
		light.type = type;
		mPreviewLights.Add(light);
		mSelectedLight = mPreviewLights.Count - 1;
		TouchPreview();
		return true;
	}

	public bool RemovePreviewLight(int index)
	{
		if (index < 0 || index >= mPreviewLights.Count) return false;
		mPreviewLights.RemoveAt(index);
		mSelectedLight = Math.Max(0, Math.Min(mSelectedLight, mPreviewLights.Count - 1));
		TouchPreview();
		return true;
	}

	public void SelectPreviewLight(int index)
	{
		if (index >= 0 && index < mPreviewLights.Count) mSelectedLight = index;
	}

	/// Replaces a light, with its values held to their ranges; false (nothing changes) for a global type or a value
	/// that is not finite.
	public bool SetPreviewLight(int index, ImagePreviewLight light)
	{
		if (index < 0 || index >= mPreviewLights.Count || light.type == .Global) return false;
		if (!(light.intensity.IsFinite && light.azimuth.IsFinite && light.elevation.IsFinite && light.x.IsFinite && light.y.IsFinite &&
			light.range.IsFinite && light.height.IsFinite)) return false;
		var held = light;
		held.intensity = Math.Clamp(light.intensity, 0, 8);
		held.elevation = Math.Clamp(light.elevation, 0, 90);
		held.x = Math.Clamp(light.x, -1, 2); held.y = Math.Clamp(light.y, -1, 2);
		held.range = Math.Clamp(light.range, 0.01f, 8);
		held.height = Math.Clamp(light.height, 0, 4);
		mPreviewLights[index] = held;
		TouchPreview();
		return true;
	}

	/// A drag on the preview at (u, v), 0..1 from the left and top: a point light goes there; a directional light comes
	/// from that side, lower the farther from the middle.
	public bool MovePreviewLight(int index, float u, float v)
	{
		if (index < 0 || index >= mPreviewLights.Count) return false;
		var light = mPreviewLights[index];
		if (light.type == .Point)
		{
			light.x = Math.Clamp(u, 0, 1); light.y = Math.Clamp(v, 0, 1);
		}
		else
		{
			let longer = (float)Math.Max(document.width, document.height);
			let dx = (u - 0.5f) * document.width / longer, up = (0.5f - v) * document.height / longer;
			let distance = Math.Sqrt(dx * dx + up * up);
			if (distance > 1e-5f) light.azimuth = Math.Atan2(up, dx) * 180 / Math.PI_f;
			light.elevation = 90 * (1 - Math.Min(distance * 2, 1));
		}
		return SetPreviewLight(index, light);
	}

	// ---- lit preview ----

	/// The layer whose normals light the preview: the chosen one, else the topmost visible raster layer holding only
	/// valid normals, else (for a document declared a normal map) the topmost visible raster layer. Null: flat.
	public ImageLayer PreviewNormalLayer
	{
		get
		{
			if (let chosen = document.Find(mPreviewNormalId))
				if (chosen.kind == .Raster) return chosen;
			if (mAutoNormalRevision != Revision)
			{
				mAutoNormalRevision = Revision;
				mAutoNormalId = 0;
				uint32 top = 0;
				for (int i = document.layers.Count - 1; i >= 0; i--)
				{
					let layer = document.layers[i];
					if (layer.kind != .Raster || !layer.visible || layer.opacity <= 0) continue;
					if (top == 0) top = layer.id;
					if (document.InspectNormals(layer).IsValid) { mAutoNormalId = layer.id; break; }
				}
				if (mAutoNormalId == 0 && document.exportSettings.texture.Content == .Normal) mAutoNormalId = top;
			}
			return document.Find(mAutoNormalId);
		}
	}

	/// The preview's lights as a sprite gets them: the picture lies in z = 0 around the origin, its longer side 1 long.
	public void PreviewLightSet(ref SpriteLightSet set)
	{
		set = default;
		set.ambient = SpriteLighting.Linear(mPreviewAmbient, mPreviewAmbientIntensity);
		let longer = (float)Math.Max(document.width, document.height);
		for (let light in mPreviewLights)
		{
			if (light.intensity <= 0) continue;
			let color = SpriteLighting.Linear(light.color, light.intensity);
			SpriteLight source = default;
			if (light.type == .Directional)
			{
				let to = light.Direction;
				source.position = .(to.x, to.y, to.z, 0);
				source.color = .(color.x, color.y, color.z, 0);
			}
			else
			{
				source.position = .((light.x - 0.5f) * document.width / longer, (0.5f - light.y) * document.height / longer, 0, light.range);
				source.color = .(color.x, color.y, color.z, light.height);
			}
			set.lights[set.count++] = source;
		}
	}

	/// The colour the preview lights, at the preview's size: the loaded picture, the chosen layer, or the visible layers
	/// below the normal layer; light grey where that leaves nothing at all.
	void PreviewColor(ImageLayer normal, int32 outWidth, int32 outHeight, List<uint8> outRgba)
	{
		outRgba.Count = outWidth * outHeight * 4;
		let chosen = document.Find(mPreviewAlbedoId);
		if (!mPreviewPicture.IsEmpty)
		{
			for (int32 y < outHeight)
				for (int32 x < outWidth)
				{
					let sx = (int32)(((int64)x * 2 + 1) * mPreviewPictureWidth / (outWidth * 2));
					let sy = (int32)(((int64)y * 2 + 1) * mPreviewPictureHeight / (outHeight * 2));
					Internal.MemCpy(outRgba.Ptr + (y * outWidth + x) * 4, mPreviewPicture.Ptr + (sy * mPreviewPictureWidth + sx) * 4, 4);
				}
		}
		else if (chosen != null && chosen.kind == .Raster)
		{
			for (int32 y < outHeight)
				for (int32 x < outWidth)
				{
					let cx = (int32)(((int64)x * 2 + 1) * document.width / (outWidth * 2)) - chosen.x;
					let cy = (int32)(((int64)y * 2 + 1) * document.height / (outHeight * 2)) - chosen.y;
					let p = outRgba.Ptr + (y * outWidth + x) * 4;
					if (cx >= 0 && cy >= 0 && cx < chosen.width && cy < chosen.height)
						Internal.MemCpy(p, chosen.pixels.Ptr + (cy * chosen.width + cx) * 4, 4);
					else
						Internal.MemSet(p, 0, 4);
				}
		}
		else
			document.CompositeScaled(outRgba, outWidth, outHeight, null, normal != null ? document.IndexOf(normal.id) : -1);
		for (int i = 3; i < outRgba.Count; i += 4)
			if (outRgba[i] != 0) return;
		for (int i < outRgba.Count)
			outRgba[i] = (i & 3) == 3 ? 255 : 200;
	}

	/// Draws the lit preview on the CPU with the lit sprite's shading (`SpriteLighting.Shade`), straight-alpha RGBA8 of
	/// the canvas's shape, at most `PreviewMaxSide` a side. Transparent normal pixels are flat.
	public void RenderLitPreview(List<uint8> outRgba, out int32 outWidth, out int32 outHeight)
	{
		let longer = Math.Max(document.width, document.height);
		let scale = Math.Min(1.0f, (float)PreviewMaxSide / longer);
		outWidth = Math.Max(1, (int32)(document.width * scale + 0.5f));
		outHeight = Math.Max(1, (int32)(document.height * scale + 0.5f));
		let normal = PreviewNormalLayer;
		PreviewColor(normal, outWidth, outHeight, outRgba);
		SpriteLightSet set = default;
		PreviewLightSet(ref set);
		let frame = SpriteFrame() { tangent = .(1, 0, 0), bitangent = .(0, 1, 0), normal = .(0, 0, 1) };
		let convention = mPreviewAsSprite ? NormalYConvention.OpenGL : ToolConvention;
		float[256] linear = ?;
		for (int i < 256) linear[i] = Math.Pow(i / 255.0f, 2.2f);
		for (int32 y < outHeight)
			for (int32 x < outWidth)
			{
				let p = outRgba.Ptr + (y * outWidth + x) * 4;
				if (p[3] == 0) { p[0] = p[1] = p[2] = 0; continue; }
				let u = (x + 0.5f) / outWidth, v = (y + 0.5f) / outHeight;
				var mapped = NormalMap.Flat;
				if (normal != null)
				{
					let cx = (int32)(u * document.width) - normal.x, cy = (int32)(v * document.height) - normal.y;
					if (cx >= 0 && cy >= 0 && cx < normal.width && cy < normal.height)
					{
						let n = normal.pixels.Ptr + (cy * normal.width + cx) * 4;
						if (n[3] != 0) mapped = NormalMap.Decode(n, convention);
					}
				}
				mapped.x *= mPreviewStrength;
				mapped.y *= mPreviewStrength;
				let point = Vector3((u - 0.5f) * document.width / longer, (0.5f - v) * document.height / longer, 0);
				let light = SpriteLighting.Shade(set, frame, point, mapped);
				uint8 Stored(float value) => (uint8)(Math.Pow(Math.Clamp(value, 0, 1), 1 / 2.2f) * 255 + 0.5f);
				p[0] = Stored(linear[p[0]] * light.x);
				p[1] = Stored(linear[p[1]] * light.y);
				p[2] = Stored(linear[p[2]] * light.z);
			}
	}

	/// Opens the preview on the document's normal layer with the normal brush (`--image-editor-preview`).
	public void ShowNormalPreview(ImagePreviewMode mode)
	{
		if (let layer = PreviewNormalLayer) activeLayerId = layer.id;
		SelectTool(.NormalBrush);
		SetPreviewMode(mode);
		Touch();
	}
}
