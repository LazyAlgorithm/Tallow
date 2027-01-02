using System;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// The Particles tab's picture of the effect, over a floor: drag to turn round it, scroll to come closer. And the
/// GameObject menu's ready-made effects.
extension EditorApp
{
	/// The editor previews' block of views, shared with AssetPreviews and ShaderGraphPreview (one of them a frame).
	const uint16 ParticleViewBase = 10 + RenderView.ViewCount * 2;
	RenderView mParticleView ~ delete _;
	Scene mParticleScene ~ delete _;
	Camera mParticleCamera;
	float mParticleYaw = 25, mParticlePitch = 14;
	/// How far the camera is, and the effect it was placed for.
	float mParticleDistance = 5;
	String mParticleFramed = new .() ~ delete _;
	bool mParticleTurning;

	void EnsureParticleScene()
	{
		if (mParticleView != null)
			return;
		mParticleView = new RenderView(ParticleViewBase);
		mParticleView.CapturesReflections = false;
		mParticleView.ShowAmbientOcclusion = false;
		mParticleView.ShowDepthOfField = false;
		mParticleView.ShowMotionBlur = false;
		mParticleScene = new Scene();
		let env = mParticleScene.Environment;
		env.ambientIntensity = 0.6f;
		env.fogDensity = 0;
		env.bloom = 0.4f;
		env.skyZenith = env.skyHorizon = env.skyGround = .(0.10f, 0.11f, 0.13f);
		mParticleCamera = mParticleScene.CreateGameObject("Preview Camera").AddComponent<Camera>();
		mParticleCamera.fieldOfView = 45;
		mParticleCamera.nearClip = 0.05f;
		mParticleCamera.farClip = 500;
		let light = mParticleScene.CreateGameObject("Preview Light").AddComponent<Light>();
		light.castShadows = false;
		light.intensity = 1.2f;
		light.Transform.Rotation = Quaternion.Euler(50, -30, 0);
		let floor = mParticleScene.CreateGameObject("Floor").AddComponent<MeshRenderer>();
		floor.mesh.Set("builtin:cube");
		floor.color = .(0.22f, 0.23f, 0.25f);
		// Past the far clip, so that its corners do not show as a tilted horizon.
		floor.Transform.LocalScale = .(2000, 0.02f, 2000);
		floor.Transform.Position = .(0, -0.01f, 0);
	}

	void DrawParticlesPreview(Vector2 size)
	{
		if (size.x < 8 || size.y < 8 || mParticleSim == null)
			return;
		EnsureParticleScene();
		let min = ImGui.GetCursorScreenPos();
		ImGui.InvisibleButton("##particlepreview", .(size.x, size.y));
		let hovered = ImGui.IsItemHovered();
		if (hovered && ImGui.IsMouseClicked(0))
			mParticleTurning = true;
		if (!ImGui.IsMouseDown(0))
			mParticleTurning = false;
		if (mParticleTurning)
		{
			mParticleYaw += Input.MouseDelta.x * 0.4f;
			mParticlePitch = Math.Clamp(mParticlePitch + Input.MouseDelta.y * 0.4f, -5, 89);
		}
		if (hovered && Input.MouseWheel != 0)
			mParticleDistance = Math.Clamp(mParticleDistance * Math.Pow(0.88f, Input.MouseWheel), 0.3f, 200);

		// A newly opened effect is moved into view, once it has grown a little.
		let bounds = mParticleSim.WorldBounds;
		if (mParticleFramed != mParticlePath && mParticleSim.AliveCount > 0 && mParticleSim.Time > 0.5f)
		{
			mParticleFramed.Set(mParticlePath);
			mParticleDistance = Math.Clamp(bounds.Extents.Length * 2.2f, 1.5f, 40);
		}
		let target = Vector3(0, Math.Clamp(mParticleDistance * 0.22f, 0.3f, 6), 0);
		let rotation = Quaternion.Euler(mParticlePitch, mParticleYaw, 0);
		mParticleCamera.Transform.Rotation = rotation;
		mParticleCamera.Transform.Position = target - (rotation * Vector3.Forward) * mParticleDistance;

		// Every fourth frame is left for the Project panel's pictures, which draw into the same views.
		if (Gfx.Initialized && Time.FrameCount % 4 != 0 && ShaderGraphPreview.DrawnFrame != Time.FrameCount)
		{
			ShaderGraphPreview.DrawnFrame = Time.FrameCount;
			mParticleView.Resize((int32)size.x, (int32)size.y);
			// The window's own simulation is lent to the scene for this one picture.
			let played = scope ParticleSystem.Played();
			delete played.simulation;
			played.simulation = mParticleSim;
			played.origin = .Identity;
			mParticleScene.PlayedEffects.Add(played);
			mParticleView.Render(mParticleScene, mParticleCamera.GetCameraData(size.x / size.y));
			mParticleScene.PlayedEffects.Clear();
			played.simulation = null;
		}
		ImGui.DrawImage(mParticleView.OutputTexture, min, .(min.x + size.x, min.y + size.y));
		ImGui.DrawText(.(min.x + 8, min.y + size.y - 24), .(1, 1, 1, 0.45f), "Drag to turn, scroll to zoom");
	}

	/// GameObject > Effects: an object playing a ready-made effect, which the project gets its own copy of to change.
	void DrawEffectsMenu()
	{
		if (!ImGui.BeginMenu("Effects"))
			return;
		for (int i < sParticlePresets.Count)
		{
			if (ImGui.MenuItem(scope String(sParticlePresetNames[i]).CStr()))
				CreateEffectObject(sParticlePresets[i], sParticlePresetNames[i]);
		}
		ImGui.EndMenu();
	}

	void CreateEffectObject(StringView preset, StringView name)
	{
		let relative = scope $"Effects/{name}.tparticles";
		let full = scope $"{Assets.ProjectPath}/{relative}";
		if (!File.Exists(full))
		{
			let text = scope String();
			if (Directory.CreateDirectory(Path.GetDirectoryPath(full, .. scope .())) case .Err(let error) && error != .AlreadyExists ||
				File.ReadAllText(ParticlePresetPath(preset, .. scope .()), text, true) case .Err || File.WriteAllText(full, text) case .Err)
			{
				Log.Error(scope $"{relative} could not be made.");
				return;
			}
			RefreshAssetList();
		}
		let made = CreateObject(name);
		made.AddComponent<ParticleSystem>().effect.Set(relative);
	}
}
