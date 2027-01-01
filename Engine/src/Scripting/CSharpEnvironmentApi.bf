using System;

namespace Tallow;

/// The scene's environment (sky, ambient light, fog, screen effects, colour grading) and the player's screen effect
/// choices, for C# (Managed/Tallow.API/Environment.cs). A setting is a number into the list there; colours travel as
/// four floats.
[CSharpExpose]
static class CSharpEnvironment
{
	/// Reads a setting into values (one float, or four for a colour). False without a scene or for an unknown one.
	/// Clouds are 46-59 (C3c): 46 on, 47 mode (0 Volumetric, 1 2D), 48 coverage, 49 density, 50 altitude, 51
	/// thickness, 52 wind speed, 53 wind direction, 54 wind seed, 55 anisotropy, 56 ambient, 57 tint, 58 distance,
	/// 59 resolution. World streaming is 60 on and 61 cell size (only read).
	[CSharpExpose]
	public static bool Get(uint64 session, int32 which, Span<float> values)
	{
		let env = CSharpRuntime.PhysicsScene(session)?.Environment;
		if (env == null || values.Length < 4)
			return false;
		switch (which)
		{
		case 0: values[0] = env.skyZenith.r; values[1] = env.skyZenith.g; values[2] = env.skyZenith.b; values[3] = env.skyZenith.a;
		case 1: values[0] = env.skyHorizon.r; values[1] = env.skyHorizon.g; values[2] = env.skyHorizon.b; values[3] = env.skyHorizon.a;
		case 2: values[0] = env.skyGround.r; values[1] = env.skyGround.g; values[2] = env.skyGround.b; values[3] = env.skyGround.a;
		case 3: values[0] = env.ambientSky.r; values[1] = env.ambientSky.g; values[2] = env.ambientSky.b; values[3] = env.ambientSky.a;
		case 4: values[0] = env.ambientGround.r; values[1] = env.ambientGround.g; values[2] = env.ambientGround.b; values[3] = env.ambientGround.a;
		case 5: values[0] = env.ambientIntensity;
		case 6: values[0] = env.fogColor.r; values[1] = env.fogColor.g; values[2] = env.fogColor.b; values[3] = env.fogColor.a;
		case 7: values[0] = env.fogDensity;
		case 8: values[0] = env.exposure;
		case 9: values[0] = env.bloom;
		case 10: values[0] = env.bloomThreshold;
		case 11: values[0] = env.shadowDistance;
		case 12: values[0] = env.reflectionIntensity;
		case 13: values[0] = env.ambientOcclusion;
		case 14: values[0] = env.occlusionRadius;
		case 15: values[0] = env.depthOfField;
		case 16: values[0] = env.focusDistance;
		case 17: values[0] = env.focusRange;
		case 18: values[0] = env.autoFocus ? 1 : 0;
		case 19: values[0] = env.motionBlur;
		case 20: values[0] = env.contrast;
		case 21: values[0] = env.saturation;
		case 22: values[0] = env.temperature;
		case 23: values[0] = env.tint;
		case 24: values[0] = env.colorFilter.r; values[1] = env.colorFilter.g; values[2] = env.colorFilter.b; values[3] = env.colorFilter.a;
		case 25: values[0] = env.vignette;
		case 26: values[0] = env.colorLookupStrength;
		case 27: values[0] = env.globalIllumination;
		case 28: values[0] = (int32)env.skyMode;
		case 29: values[0] = env.skyboxRotation;
		case 30: values[0] = env.skyboxExposure;
		case 31: values[0] = env.skyboxTint.r; values[1] = env.skyboxTint.g; values[2] = env.skyboxTint.b; values[3] = env.skyboxTint.a;
		case 32: values[0] = env.skyboxBlend;
		// Volumetric fog (RenderViewVolumetric.bf).
		case 33: values[0] = env.volumetricFog ? 1 : 0;
		case 34: values[0] = env.vfDensity;
		case 35: values[0] = env.vfHeight;
		case 36: values[0] = env.vfFalloff;
		case 37: values[0] = env.vfAnisotropy;
		case 38: values[0] = env.vfAlbedo.r; values[1] = env.vfAlbedo.g; values[2] = env.vfAlbedo.b; values[3] = env.vfAlbedo.a;
		case 39: values[0] = env.vfSunScattering;
		case 40: values[0] = env.vfAmbient;
		case 41: values[0] = env.vfDistance;
		// Sky and Day / Night (N4b).
		case 42: values[0] = env.skyBrightness;
		case 43: values[0] = env.starBrightness;
		case 44: values[0] = env.autoColors ? 1 : 0;
		case 45: values[0] = env.sunIntensity;
		// Clouds (C3c): the layer's shape and the wind + seed that pick the weather. The renderer turns these and the
		// shared day / night clock into a world offset (Clouds.bf), so peers need no cloud network state.
		case 46: values[0] = env.clouds ? 1 : 0;
		case 47: values[0] = (int32)env.cloudMode;
		case 48: values[0] = env.cloudCoverage;
		case 49: values[0] = env.cloudDensity;
		case 50: values[0] = env.cloudHeight;
		case 51: values[0] = env.cloudThickness;
		case 52: values[0] = env.cloudWindSpeed;
		case 53: values[0] = env.cloudWindDirection;
		case 54: values[0] = (float)env.cloudSeed;
		case 55: values[0] = env.cloudAnisotropy;
		case 56: values[0] = env.cloudAmbient;
		case 57: values[0] = env.cloudTint.r; values[1] = env.cloudTint.g; values[2] = env.cloudTint.b; values[3] = env.cloudTint.a;
		case 58: values[0] = env.cloudDistance;
		case 59: values[0] = env.cloudResolution;
		case 60: values[0] = env.streaming ? 1 : 0;
		case 61: values[0] = env.streamCellSize;
		default: return false;
		}
		return true;
	}

	[CSharpExpose]
	public static bool Set(uint64 session, int32 which, float x, float y, float z, float w)
	{
		let env = CSharpRuntime.PhysicsScene(session)?.Environment;
		if (env == null || !x.IsFinite || !y.IsFinite || !z.IsFinite || !w.IsFinite)
			return false;
		switch (which)
		{
		case 0: env.skyZenith = .(x, y, z, w);
		case 1: env.skyHorizon = .(x, y, z, w);
		case 2: env.skyGround = .(x, y, z, w);
		case 3: env.ambientSky = .(x, y, z, w);
		case 4: env.ambientGround = .(x, y, z, w);
		case 5: env.ambientIntensity = x;
		case 6: env.fogColor = .(x, y, z, w);
		case 7: env.fogDensity = x;
		case 8: env.exposure = x;
		case 9: env.bloom = x;
		case 10: env.bloomThreshold = x;
		case 11: env.shadowDistance = x;
		case 12: env.reflectionIntensity = x;
		case 13: env.ambientOcclusion = x;
		case 14: env.occlusionRadius = x;
		case 15: env.depthOfField = x;
		case 16: env.focusDistance = x;
		case 17: env.focusRange = x;
		case 18: env.autoFocus = x != 0;
		case 19: env.motionBlur = x;
		case 20: env.contrast = x;
		case 21: env.saturation = x;
		case 22: env.temperature = x;
		case 23: env.tint = x;
		case 24: env.colorFilter = .(x, y, z, w);
		case 25: env.vignette = x;
		case 26: env.colorLookupStrength = x;
		case 27: env.globalIllumination = Math.Clamp(x, 0, 4);
		case 28: env.skyMode = (SkyMode)(int32)Math.Clamp(x, 0, 2);
		case 29: env.skyboxRotation = x;
		case 30: env.skyboxExposure = Math.Clamp(x, -16, 16);
		case 31: env.skyboxTint = .(x, y, z, w);
		case 32: env.skyboxBlend = Math.Clamp(x, 0, 1);
		// Volumetric fog (RenderViewVolumetric.bf).
		case 33: env.volumetricFog = x != 0;
		case 34: env.vfDensity = Math.Max(x, 0);
		case 35: env.vfHeight = x;
		case 36: env.vfFalloff = Math.Max(x, 0);
		case 37: env.vfAnisotropy = Math.Clamp(x, -0.9f, 0.9f);
		case 38: env.vfAlbedo = .(x, y, z, w);
		case 39: env.vfSunScattering = Math.Max(x, 0);
		case 40: env.vfAmbient = Math.Max(x, 0);
		case 41: env.vfDistance = Math.Max(x, 1);
		// Sky and Day / Night (N4b).
		case 42: env.skyBrightness = Math.Max(x, 0);
		case 43: env.starBrightness = Math.Max(x, 0);
		case 44: env.autoColors = x != 0;
		case 45: env.sunIntensity = Math.Max(x, 0);
		// Clouds (C3c). The clamps are the scene file's (SceneSerializer), so a script cannot save a value the loader
		// would change.
		case 46: env.clouds = x != 0;
		case 47: env.cloudMode = (CloudMode)(int32)Math.Clamp(x, 0, 1);
		case 48: env.cloudCoverage = Math.Clamp(x, 0, 1);
		case 49: env.cloudDensity = Math.Max(x, 0);
		case 50: env.cloudHeight = x;
		case 51: env.cloudThickness = Math.Max(x, 1);
		case 52: env.cloudWindSpeed = Math.Max(x, 0);
		case 53: env.cloudWindDirection = x;
		case 54: env.cloudSeed = (int32)x;
		case 55: env.cloudAnisotropy = Math.Clamp(x, -0.9f, 0.9f);
		case 56: env.cloudAmbient = Math.Clamp(x, 0, 1);
		case 57: env.cloudTint = .(x, y, z, w);
		case 58: env.cloudDistance = Math.Clamp(x, 500, 100000);
		case 59: env.cloudResolution = Math.Clamp(x, 0.25f, 1);
		default: return false;
		}
		return true;
	}

	/// The skybox (SkyMode.Custom): its project path, copied into buffer; the full length is returned (-1 without a
	/// scene).
	[CSharpExpose]
	public static int32 GetSkybox(uint64 session, Span<uint8> buffer)
	{
		let env = CSharpRuntime.PhysicsScene(session)?.Environment;
		if (env == null)
			return -1;
		let count = Math.Min(env.skybox.Length, buffer.Length);
		for (int i < count)
			buffer[i] = (uint8)env.skybox[i];
		return (int32)env.skybox.Length;
	}

	/// Sets the skybox's project path (empty: none). Loaded on its first draw.
	[CSharpExpose]
	public static bool SetSkybox(uint64 session, StringView path)
	{
		let env = CSharpRuntime.PhysicsScene(session)?.Environment;
		if (env == null)
			return false;
		env.skybox.Set(path);
		return true;
	}

	/// The night skybox (faded in after sunset): its project path, copied into buffer; the full length is returned
	/// (-1 without a scene).
	[CSharpExpose]
	public static int32 GetNightSkybox(uint64 session, Span<uint8> buffer)
	{
		let env = CSharpRuntime.PhysicsScene(session)?.Environment;
		if (env == null)
			return -1;
		let count = Math.Min(env.nightSkybox.Length, buffer.Length);
		for (int i < count)
			buffer[i] = (uint8)env.nightSkybox[i];
		return (int32)env.nightSkybox.Length;
	}

	/// Sets the night skybox's project path (empty: none). Loaded on its first draw.
	[CSharpExpose]
	public static bool SetNightSkybox(uint64 session, StringView path)
	{
		let env = CSharpRuntime.PhysicsScene(session)?.Environment;
		if (env == null)
			return false;
		env.nightSkybox.Set(path);
		return true;
	}

	/// ScreenEffects by number: 0 AmbientOcclusion, 1 DepthOfField, 2 MotionBlur, 3 WaterReflections,
	/// 4 SurfaceReflections (bools as 0 or 1), 5 MotionBlurAmount, 6 Brightness, 7 GlobalIllumination (0 ambient,
	/// 1 baked, 2 half-resolution SSGI, 3 dynamic GI, 4 dynamic GI + SSGI).
	[CSharpExpose]
	public static float GetScreenEffect(int32 which)
	{
		switch (which)
		{
		case 0: return ScreenEffects.AmbientOcclusion ? 1 : 0;
		case 1: return ScreenEffects.DepthOfField ? 1 : 0;
		case 2: return ScreenEffects.MotionBlur ? 1 : 0;
		case 3: return ScreenEffects.WaterReflections ? 1 : 0;
		case 4: return ScreenEffects.SurfaceReflections ? 1 : 0;
		case 5: return ScreenEffects.MotionBlurAmount;
		case 6: return ScreenEffects.Brightness;
		case 7: return (int32)ScreenEffects.GlobalIllumination;
		default: return 0;
		}
	}

	[CSharpExpose]
	public static void SetScreenEffect(int32 which, float value)
	{
		switch (which)
		{
		case 0: ScreenEffects.AmbientOcclusion = value != 0;
		case 1: ScreenEffects.DepthOfField = value != 0;
		case 2: ScreenEffects.MotionBlur = value != 0;
		case 3: ScreenEffects.WaterReflections = value != 0;
		case 4: ScreenEffects.SurfaceReflections = value != 0;
		case 5: ScreenEffects.MotionBlurAmount = Math.Clamp(value, 0, 2);
		case 6: ScreenEffects.Brightness = Math.Clamp(value, 0.25f, 4);
		case 7: ScreenEffects.GlobalIllumination = (GlobalIlluminationMode)(int32)Math.Clamp(value, 0, 4);
		case 100: ScreenEffects.Reset();
		default:
		}
	}
}
