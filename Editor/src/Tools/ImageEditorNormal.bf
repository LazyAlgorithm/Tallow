using System;
using System.IO;
using System.Collections;
using Bgfx;
using Tallow;

namespace Tallow.Editor;

/// The Image Editor's normal-map tools, "Normal Map" and "Lit Preview" panels and the lit preview pane (D8d). The
/// commands and the preview picture are `ImageEditorSession`'s (Engine/src/Image2D/ImageNormalEditor.bf).
extension EditorApp
{
	bgfx.TextureHandle mImagePreviewTexture = .() { idx = uint16.MaxValue };
	int32 mImagePreviewWidth, mImagePreviewHeight;
	int mImagePreviewRevision = -1, mImagePreviewSettings = -1;
	NormalYConvention mImagePreviewConvention;
	List<uint8> mImagePreviewPixels = new .() ~ delete _;
	ImagePreviewMode mImagePreviewShown;
	bool mImagePreviewOpenPanels;
	bool mImageLightDrag;

	static readonly ImageEditorTool[?] sImageNormalTools = .(.NormalBrush, .NormalEmboss, .NormalBlur);
	static readonly char8*[?] sImageNormalToolKeys = .("J", "K", "H");

	void DrawImageNormalToolList(ImageEditorSession s)
	{
		ImGui.SeparatorText("Normal Tools");
		for (int i < sImageNormalTools.Count)
		{
			let tool = sImageNormalTools[i];
			let label = scope String()..AppendF("{} ({})", tool.Name, StringView(sImageNormalToolKeys[i]));
			if (ImGui.Selectable(label, s.tool == tool)) s.SelectTool(tool);
		}
	}

	void DrawImageNormalOptions(ImageEditorSession s)
	{
		ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##radius", ref s.brush.radius, 0.5f, 128, "radius %.1f");
		ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##hard", ref s.brush.hardness, 0, 1, "hardness %.2f");
		ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##opacity", ref s.brush.opacity, 0.01f, 1, "opacity %.2f");
		ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##spacing", ref s.brush.spacing, 0.05f, 2, "spacing %.2f");
		switch (s.tool)
		{
		case .NormalBrush:
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##azimuth", ref s.normalAzimuth, -180, 180, "lean towards %.0f deg");
			if (ImGui.IsItemHovered()) ImGui.SetTooltip("0 right, 90 up, 180 left, -90 down");
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##tilt", ref s.normalTilt, 0, 90, "tilt %.0f deg");
			if (ImGui.SmallButton("Flatten (tilt 0)")) s.normalTilt = 0;
		case .NormalEmboss:
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##depth", ref s.embossDepth, -64, 64, "depth %.1f px");
			ImGui.TextWrapped("Raises a ridge along the stroke; a negative depth cuts a groove.");
		case .NormalBlur:
			ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##sigma", ref s.normalBlurSigma, 0.1f, 16, "blur %.1f px");
			ImGui.Checkbox("Wrap edges", ref s.normalSettings.wrap);
		default:
		}
		ImGui.TextDisabled(s.ToolConvention == .OpenGL ? "OpenGL green (+Y up)" : "DirectX green (+Y down)");
	}

	/// The selected layer, the visible picture where allowed, or a raster layer.
	void DrawImageLayerCombo(ImageEditorSession s, char8* id, StringView prefix, StringView none, bool visiblePicture, ref uint32 choice)
	{
		let current = scope String(prefix);
		if (choice == ImageEditorSession.VisibleSource) current.Append("visible picture");
		else if (let layer = s.document.Find(choice)) current.Append(layer.name);
		else current.Append(none);
		ImGui.SetNextItemWidth(-1);
		if (!ImGui.BeginCombo(id, current)) return;
		if (ImGui.Selectable(scope String(none), choice == 0)) choice = 0;
		if (visiblePicture && ImGui.Selectable("visible picture", choice == ImageEditorSession.VisibleSource)) choice = ImageEditorSession.VisibleSource;
		for (int i = s.document.layers.Count - 1; i >= 0; i--)
		{
			let layer = s.document.layers[i];
			if (layer.kind != .Raster) continue;
			ImGui.PushID((int32)layer.id);
			if (ImGui.Selectable(layer.name, choice == layer.id)) choice = layer.id;
			ImGui.PopID();
		}
		ImGui.EndCombo();
	}

	/// The "Normal Map" and "Lit Preview" sections of the right panel.
	void DrawImageNormalPanels(ImageEditorSession s)
	{
		if (mImagePreviewOpenPanels) ImGui.SetNextItemOpen(true);
		if (ImGui.CollapsingHeader("Lit Preview"))
		{
			ImGui.PushID("preview");
			DrawImagePreviewSettings(s);
			ImGui.PopID();
		}
		if (mImagePreviewOpenPanels) ImGui.SetNextItemOpen(true);
		if (ImGui.CollapsingHeader("Normal Map"))
		{
			ImGui.PushID("normalmap");
			DrawImageNormalMap(s);
			ImGui.PopID();
		}
		mImagePreviewOpenPanels = false;
	}

	void DrawImageNormalMap(ImageEditorSession s)
	{
		ref NormalMapSettings settings = ref s.normalSettings;
		DrawImageLayerCombo(s, "##source", "Heights: ", "selected layer", true, ref s.normalSourceId);
		ImGui.SetNextItemWidth(-1);
		if (ImGui.BeginCombo("##channel", scope String()..AppendF("Read: {}", settings.source)))
		{
			for (let source in Enum.GetValues<NormalHeightSource>())
				if (ImGui.Selectable(source.ToString(.. scope .()), settings.source == source)) settings.source = source;
			ImGui.EndCombo();
		}
		ImGui.SetNextItemWidth(-1); ImGui.DragFloat("##strength", ref settings.strength, 0.1f, 0, NormalMapSettings.MaxStrength, "strength %.2f");
		ImGui.SetNextItemWidth(-1); ImGui.DragFloat("##bevel", ref settings.bevel, 0.25f, 0, NormalMapSettings.MaxBevel, "bevel %.1f px");
		if (settings.bevel > 0)
		{
			if (ImGui.RadioButton("Linear", settings.profile == .Linear)) settings.profile = .Linear;
			ImGui.SameLine();
			if (ImGui.RadioButton("Round", settings.profile == .Round)) settings.profile = .Round;
		}
		ImGui.SetNextItemWidth(-1); ImGui.DragFloat("##smooth", ref settings.smooth, 0.1f, 0, NormalMapSettings.MaxSmooth, "smooth %.1f px");
		ImGui.Checkbox("Invert", ref settings.invert);
		ImGui.SameLine();
		ImGui.Checkbox("Wrap", ref settings.wrap);
		ImGui.TextDisabled("Green of new maps");
		if (ImGui.RadioButton("OpenGL", settings.convention == .OpenGL)) settings.convention = .OpenGL;
		ImGui.SameLine();
		if (ImGui.RadioButton("DirectX", settings.convention == .DirectX)) settings.convention = .DirectX;
		if (ImGui.Button("New Normal Layer", .(-1, 0))) s.NewNormalLayer();
		if (ImGui.RadioButton("Replace", s.normalMode == .Replace)) s.normalMode = .Replace;
		ImGui.SameLine();
		if (ImGui.RadioButton("Combine", s.normalMode == .Combine)) s.normalMode = .Combine;
		if (ImGui.Button("Generate into Selected", .(-1, 0))) s.GenerateIntoActive();

		ImGui.SeparatorText("Selected Layer");
		if (ImGui.SmallButton("Blur")) s.BlurActiveNormals();
		ImGui.SameLine();
		if (ImGui.SmallButton("Renormalize")) s.RenormalizeActive();
		ImGui.SameLine();
		if (ImGui.SmallButton("Flip Green")) s.FlipActiveGreen();
		ImGui.SetNextItemWidth(-1); ImGui.SliderFloat("##blur", ref s.normalBlurSigma, 0.1f, 16, "blur %.1f px");
		let report = s.DescribeNormals(.. scope .());
		ImGui.TextWrapped(report);
		ImGui.TextDisabled("Declare for export");
		if (ImGui.SmallButton("OpenGL map")) s.DeclareNormalExport(.OpenGL);
		ImGui.SameLine();
		if (ImGui.SmallButton("DirectX map")) s.DeclareNormalExport(.DirectX);
	}

	void DrawImagePreviewSettings(ImageEditorSession s)
	{
		if (ImGui.RadioButton("Off", s.PreviewMode == .Off)) s.SetPreviewMode(.Off);
		ImGui.SameLine();
		if (ImGui.RadioButton("Side by side", s.PreviewMode == .SideBySide)) s.SetPreviewMode(.SideBySide);
		ImGui.SameLine();
		if (ImGui.RadioButton("Lit", s.PreviewMode == .Lit)) s.SetPreviewMode(.Lit);
		var normalId = s.PreviewNormalChoice, albedoId = s.PreviewAlbedoChoice;
		DrawImageLayerCombo(s, "##normals", "Normals: ", "automatic", false, ref normalId);
		DrawImageLayerCombo(s, "##colour", "Colour: ", "layers below", false, ref albedoId);
		if (normalId != s.PreviewNormalChoice || albedoId != s.PreviewAlbedoChoice) s.SetPreviewLayers(normalId, albedoId);
		if (ImGui.SmallButton("Colour picture...")) OpenImagePath(.PreviewColor, s.PreviewPicturePath);
		if (!s.PreviewPicturePath.IsEmpty)
		{
			ImGui.SameLine();
			if (ImGui.SmallButton("Clear")) s.ClearPreviewPicture();
			ImGui.TextDisabled(Path.GetFileName(s.PreviewPicturePath, .. scope .()));
		}
		var strength = s.PreviewStrength;
		ImGui.SetNextItemWidth(-1);
		if (ImGui.SliderFloat("##normalstrength", ref strength, 0, 4, "normal strength %.2f")) s.SetPreviewStrength(strength);
		var ambient = s.PreviewAmbient;
		var intensity = s.PreviewAmbientIntensity;
		bool changed = ImGui.ColorEdit3("Ambient", ref ambient, ImGui.ColorFlags.NoInputs);
		ImGui.SetNextItemWidth(-1);
		changed |= ImGui.SliderFloat("##ambient", ref intensity, 0, 2, "ambient %.2f");
		if (changed) s.SetPreviewAmbient(ambient, intensity);
		var asSprite = s.PreviewAsSprite;
		if (ImGui.Checkbox("As sprites read it", ref asSprite)) s.SetPreviewAsSprite(asSprite);
		if (ImGui.IsItemHovered()) ImGui.SetTooltip("Lit sprites read green as OpenGL whatever the map holds");

		ImGui.SeparatorText("Lights");
		if (ImGui.SmallButton("+ Directional")) s.AddPreviewLight(.Directional);
		ImGui.SameLine();
		if (ImGui.SmallButton("+ Point")) s.AddPreviewLight(.Point);
		ImGui.SameLine();
		if (ImGui.SmallButton("Remove")) s.RemovePreviewLight(s.SelectedPreviewLight);
		for (int i < s.PreviewLightCount)
		{
			let label = scope String()..AppendF("{} {}##light", i + 1, s.PreviewLight(i).type);
			ImGui.PushID((int32)i);
			if (ImGui.Selectable(label, i == s.SelectedPreviewLight)) s.SelectPreviewLight(i);
			ImGui.PopID();
		}
		if (s.PreviewLightCount == 0) return;
		let selected = s.SelectedPreviewLight;
		var light = s.PreviewLight(selected);
		bool edited = ImGui.ColorEdit3("Colour", ref light.color, ImGui.ColorFlags.NoInputs);
		ImGui.SetNextItemWidth(-1); edited |= ImGui.SliderFloat("##intensity", ref light.intensity, 0, 4, "intensity %.2f");
		if (light.type == .Directional)
		{
			ImGui.SetNextItemWidth(-1); edited |= ImGui.SliderFloat("##from", ref light.azimuth, -180, 180, "from %.0f deg");
			ImGui.SetNextItemWidth(-1); edited |= ImGui.SliderFloat("##elevation", ref light.elevation, 0, 90, "elevation %.0f deg");
		}
		else
		{
			ImGui.SetNextItemWidth(-1); edited |= ImGui.SliderFloat("##x", ref light.x, 0, 1, "x %.2f");
			ImGui.SetNextItemWidth(-1); edited |= ImGui.SliderFloat("##y", ref light.y, 0, 1, "y %.2f");
			ImGui.SetNextItemWidth(-1); edited |= ImGui.SliderFloat("##range", ref light.range, 0.05f, 4, "range %.2f");
			ImGui.SetNextItemWidth(-1); edited |= ImGui.SliderFloat("##height", ref light.height, 0, 1, "height %.2f");
		}
		if (edited) s.SetPreviewLight(selected, light);
	}

	void UploadImagePreview(ImageEditorSession s)
	{
		if (mImagePreviewTexture.Valid && mImagePreviewRevision == s.Revision && mImagePreviewSettings == s.PreviewRevision &&
			mImagePreviewConvention == s.ToolConvention)
			return;
		mImagePreviewRevision = s.Revision;
		mImagePreviewSettings = s.PreviewRevision;
		mImagePreviewConvention = s.ToolConvention;
		s.RenderLitPreview(mImagePreviewPixels, let w, let h);
		if (mImagePreviewTexture.Valid && (mImagePreviewWidth != w || mImagePreviewHeight != h))
		{
			bgfx.destroy_texture(mImagePreviewTexture);
			mImagePreviewTexture.idx = uint16.MaxValue;
		}
		if (!mImagePreviewTexture.Valid)
		{
			mImagePreviewTexture = bgfx.create_texture_2d((uint16)w, (uint16)h, false, 1, .RGBA8, Gfx.SamplerPointClamp, null, 0);
			mImagePreviewWidth = w; mImagePreviewHeight = h;
		}
		bgfx.update_texture_2d(mImagePreviewTexture, 0, 0, 0, 0, (uint16)w, (uint16)h,
			bgfx.copy(mImagePreviewPixels.Ptr, (uint32)mImagePreviewPixels.Count), (uint16)(w * 4));
	}

	/// The lit picture fitted into the pane. Click a light's marker to pick it; drag to move or aim the picked light.
	void DrawImagePreview(ImageEditorSession s)
	{
		ImGui.TextDisabled(s.PreviewNormalLayer == null ? "Lit preview - no normal map layer, flat" :
			scope String()..AppendF("Lit preview - normals: {}", s.PreviewNormalLayer.name));
		let origin = ImGui.GetCursorScreenPos();
		var size = ImGui.GetContentRegionAvail();
		size.x = Math.Max(size.x, 32); size.y = Math.Max(size.y, 32);
		UploadImagePreview(s);
		ImGui.InvisibleButton("preview", size);
		let pressed = ImGui.IsItemHovered() && ImGui.IsMouseClicked(0);
		let scale = Math.Min((size.x - 16) / s.document.width, (size.y - 16) / s.document.height);
		let w = s.document.width * scale, h = s.document.height * scale;
		let tl = ImGui.Vec2(origin.x + (size.x - w) * 0.5f, origin.y + (size.y - h) * 0.5f), br = ImGui.Vec2(tl.x + w, tl.y + h);

		// where a light's marker sits; the inverse of `MovePreviewLight`
		ImGui.Vec2 Marker(ImagePreviewLight light)
		{
			if (light.type == .Point) return .(tl.x + light.x * w, tl.y + light.y * h);
			let reach = (1 - light.elevation / 90) * 0.5f * Math.Max(w, h), a = light.azimuth * Math.PI_f / 180;
			return .(tl.x + w * 0.5f + Math.Cos(a) * reach, tl.y + h * 0.5f - Math.Sin(a) * reach);
		}

		let mouse = ImGui.GetMousePos();
		if (pressed)
		{
			for (int i < s.PreviewLightCount)
			{
				let at = Marker(s.PreviewLight(i));
				if ((at.x - mouse.x) * (at.x - mouse.x) + (at.y - mouse.y) * (at.y - mouse.y) <= 100) { s.SelectPreviewLight(i); break; }
			}
			mImageLightDrag = true;
		}
		if (!ImGui.IsMouseDown(0)) mImageLightDrag = false;
		if (mImageLightDrag) s.MovePreviewLight(s.SelectedPreviewLight, (mouse.x - tl.x) / w, (mouse.y - tl.y) / h);

		ImGui.PushClipRect(origin, .(origin.x + size.x, origin.y + size.y));
		ImGui.DrawRectFilled(origin, .(origin.x + size.x, origin.y + size.y), .(0.07f, 0.07f, 0.08f, 1));
		ImGui.DrawImage(mImagePreviewTexture.idx, tl, br, .White, false);
		ImGui.DrawRect(.(tl.x - 1, tl.y - 1), .(br.x + 1, br.y + 1), .(1, 1, 1, 0.15f));
		for (int i < s.PreviewLightCount)
		{
			let light = s.PreviewLight(i);
			let at = Marker(light);
			var color = light.color;
			color.a = 1;
			ImGui.DrawCircleFilled(at, 5, color);
			ImGui.DrawCircle(at, 6, .(0, 0, 0, 0.9f));
			if (i == s.SelectedPreviewLight) ImGui.DrawCircle(at, 9, .(1, 0.8f, 0.2f, 1), 2);
		}
		ImGui.PopClipRect();
	}
}
