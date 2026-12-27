using System;
using System.Collections;
using Bgfx;

namespace Tallow;

/// The pictures a terrain's ground is drawn with: a colour and a normal map for each layer, in two texture arrays
/// (Engine/shaders/include/terrain.sh). The built-in ones (Engine/assets/terrain) are shared by every terrain.
class GroundTextures
{
	/// Grass, rock, sand, snow and dirt.
	public const int32 Layers = 5;
	static readonly StringView[Layers] Names = .("grass", "rock", "sand", "snow", "dirt");
	static readonly float[Layers] Roughness = .(0.95f, 0.85f, 0.92f, 0.6f, 0.95f);
	/// The built-in pictures average this (linear light), so a layer's colour divided by it gives that colour on average.
	const float Average = 0.2f;

	public bgfx.TextureHandle Colors = .() { idx = uint16.MaxValue };
	public bgfx.TextureHandle Normals = .() { idx = uint16.MaxValue };
	bool mOwned;
	Vector4[ShaderAsset.MaxValues] mValues;
	bool[Layers] mOwnPicture;

	static bgfx.TextureHandle sColors = .() { idx = uint16.MaxValue };
	static bgfx.TextureHandle sNormals = .() { idx = uint16.MaxValue };
	static bool sTried;

	public bool Ready => Colors.Valid && Normals.Valid;

	public void Values(ref Vector4[ShaderAsset.MaxValues] values) => values = mValues;

	public ~this()
	{
		Release();
	}

	void Release()
	{
		// A terrain can outlive the graphics device when the program closes.
		if (mOwned && Gfx.Initialized)
		{
			if (Colors.Valid)
				bgfx.destroy_texture(Colors);
			if (Normals.Valid)
				bgfx.destroy_texture(Normals);
		}
		mOwned = false;
		Colors.idx = Normals.idx = uint16.MaxValue;
	}

	/// Takes the terrain's own pictures (project paths, "" for the built-in one of that layer).
	public void Load(Span<StringView> colors, Span<StringView> normals)
	{
		Release();
		mOwnPicture = default;
		bool own = false;
		for (int i < Layers)
		{
			mOwnPicture[i] = !colors[i].IsEmpty;
			own |= !colors[i].IsEmpty || !normals[i].IsEmpty;
		}
		if (!Gfx.Initialized)
			return;
		if (own)
		{
			mOwned = true;
			Colors = MakeArray(colors, .Color);
			Normals = MakeArray(normals, .Normal);
			return;
		}
		if (!sTried)
		{
			sTried = true;
			StringView[Layers] none = default;
			sColors = MakeArray(none, .Color);
			sNormals = MakeArray(none, .Normal);
		}
		Colors = sColors;
		Normals = sNormals;
	}

	/// The layers' colours, how many metres a picture covers and how strong its bumps are.
	public void Set(Color[Layers] colors, float metres, float bumps)
	{
		for (int i < Layers)
		{
			// A picture of the game's own is shown in its own colours.
			var tint = Vector3(1, 1, 1);
			if (!mOwnPicture[i])
				tint = Vector3(Linear(colors[i].r), Linear(colors[i].g), Linear(colors[i].b)) * (1.0f / Average);
			mValues[i] = .(tint.x, tint.y, tint.z, Roughness[i]);
		}
		mValues[5] = .(1.0f / Math.Max(metres, 0.01f), Math.Max(bumps, 0), 0, 0);
	}

	/// sRGB to linear light, as the shaders do it (toLinear3).
	static float Linear(float c) => Math.Pow(Math.Max(c, 0), 2.2f);

	public static void Shutdown()
	{
		if (sColors.Valid)
			bgfx.destroy_texture(sColors);
		if (sNormals.Valid)
			bgfx.destroy_texture(sNormals);
		sColors.idx = sNormals.idx = uint16.MaxValue;
		sTried = false;
	}

	/// One array with a layer for each picture, all scaled to the size of the largest (512 to 2048 pixels).
	static bgfx.TextureHandle MakeArray(Span<StringView> paths, TextureKind kind)
	{
		uint8*[Layers] pixels = default;
		int32[Layers] widths = default, heights = default;
		defer
		{
			for (let p in pixels)
			{
				if (p != null)
					Native.tn_image_free(p);
			}
		}
		int32 size = 512;
		for (int i < Layers)
		{
			let full = scope String();
			if (!paths[i].IsEmpty)
			{
				Assets.ResolvePath(paths[i], full);
				pixels[i] = Native.tn_image_load(full.CStr(), &widths[i], &heights[i]);
				if (pixels[i] == null)
					Log.Warning(scope $"Could not load the ground texture {paths[i]}");
			}
			if (pixels[i] == null)
			{
				full..Clear()..AppendF("{}/terrain/{}{}.jpg", Gfx.EngineAssetPath, Names[i], kind == .Normal ? "_normal" : "");
				pixels[i] = Native.tn_image_load(full.CStr(), &widths[i], &heights[i]);
			}
			if (pixels[i] == null)
			{
				Log.Error(scope $"Missing ground texture {full}");
				return .() { idx = uint16.MaxValue };
			}
			while (size < Math.Max(widths[i], heights[i]) && size < 2048)
				size *= 2;
		}
		List<uint8> all = scope .();
		let square = new uint8[size * size * 4];
		defer delete square;
		for (int i < Layers)
		{
			Resize(pixels[i], widths[i], heights[i], square, size, kind);
			let mips = Textures.MakeMips(square, size, size, kind, Textures.SkipLevels, ?, ?, ?);
			defer delete mips;
			all.AddRange(mips);
		}
		let side = (uint16)Math.Max(size >> Textures.SkipLevels, 1);
		return bgfx.create_texture_2d(side, side, true, (uint16)Layers, .RGBA8, 0, bgfx.copy(all.Ptr, (uint32)all.Count), 0);
	}

	/// Scales a picture to size x size (averaging what shrinks into a pixel), with a colour's brightness, taken as how
	/// high the ground stands there, in alpha.
	static void Resize(uint8* from, int32 width, int32 height, uint8[] to, int32 size, TextureKind kind)
	{
		let sx = (float)width / size, sy = (float)height / size;
		// Samples per pixel along each axis: one (bilinear) when it grows, enough to miss nothing when it shrinks.
		let nx = Math.Max(1, (int)Math.Ceiling(sx)), ny = Math.Max(1, (int)Math.Ceiling(sy));
		for (int y < size)
		{
			for (int x < size)
			{
				float[3] sum = default;
				for (int j < ny)
				{
					for (int i < nx)
					{
						let u = (x + (i + 0.5f) / nx) * sx - 0.5f, v = (y + (j + 0.5f) / ny) * sy - 0.5f;
						let x0 = (int)Math.Floor(u), y0 = (int)Math.Floor(v);
						let fx = u - x0, fy = v - y0;
						for (int c < 3)
						{
							// Wrapped round: the pictures tile.
							float At(int px, int py) => from[(((py + height) % height) * width + (px + width) % width) * 4 + c];
							sum[c] += Mathf.Lerp(Mathf.Lerp(At(x0, y0), At(x0 + 1, y0), fx), Mathf.Lerp(At(x0, y0 + 1), At(x0 + 1, y0 + 1), fx), fy);
						}
					}
				}
				let at = (y * size + x) * 4;
				for (int c < 3)
					to[at + c] = (uint8)Mathf.Clamp(sum[c] / (nx * ny) + 0.5f, 0, 255);
				to[at + 3] = kind == .Normal ? 255 : (uint8)(to[at] * 0.3f + to[at + 1] * 0.59f + to[at + 2] * 0.11f);
			}
		}
	}
}
