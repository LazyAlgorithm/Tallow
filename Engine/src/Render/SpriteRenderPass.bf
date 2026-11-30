using System;
using System.Collections;
using Bgfx;

namespace Tallow;

/// A sprite vertex: world position, tint and atlas UV. Written by the sprite pass for one camera.
[CRepr]
struct SpriteVertex
{
	public Vector3 position;
	/// 0xAABBGGRR.
	public uint32 color;
	public Vector2 uv;

	public this(Vector3 position, uint32 color, Vector2 uv)
	{
		this.position = position;
		this.color = color;
		this.uv = uv;
	}
}

/// One sprite gathered for the sprite pass.
struct SpriteDraw
{
	public SpriteSortKey key;
	public Matrix4 world;
	public Vector2 size;
	public Vector2 pivot;
	/// Left, bottom, right, top in texture coordinates (the picture's bottom-left corner first).
	public Vector4 uv;
	public Color color;
	public SpriteAlphaMode alphaMode;
	public float cutoff;
	public bgfx.TextureHandle texture;
	/// Draw-local sampler flags; uint32.MaxValue keeps the texture's own.
	public uint32 sampler;
	/// Render-only offset that puts the pivot on the camera's reference pixel grid.
	public Vector3 snap;
	/// Lit by the 2D lights; the rest below counts only then.
	public bool lit;
	/// The normal map, or invalid for a flat sprite.
	public bgfx.TextureHandle normalMap;
	public float normalStrength;
	public SpriteFrame frame;
}

/// The sprite pass (D4b): every SpriteRenderer in a camera's view, sorted by layer, order, depth and ID, batched by
/// adjacent compatible draws and drawn in the camera's own bgfx view after mesh transparency and before the
/// viewmodel. The vertex already holds the world position and atlas UV, so a run of unlit sprites sharing a texture,
/// alpha mode and sampler is one draw. Lit sprites (Unlit off, D8c) use their own program with the view's 2D lights
/// (Light2D.bf); a run of them also shares a normal map, strength and frame.
///
/// Invalid settings are not drawn (they stay in the entity for repair). Sprite depth tests against the opaque scene
/// but writes none, except Opaque mode, which writes depth.
static class SpritePass
{
	/// Straight alpha, separate from the alpha channel: RGB SrcAlpha/OneMinusSrcAlpha, A One/OneMinusSrcAlpha.
	public const uint64 StateBlendSprite = 0x0000000006265000;

	struct SpriteBatch
	{
		public int32 start;
		public int32 count;
		public bgfx.TextureHandle texture;
		public SpriteAlphaMode alphaMode;
		public float cutoff;
		public uint32 sampler;
		public bool lit;
		public bgfx.TextureHandle normalMap;
		public float normalStrength;
		public SpriteFrame frame;
	}

	static List<SpriteDraw> sItems = new .() ~ delete _;
	static List<SpriteBatch> sBatches = new .() ~ delete _;
	static List<SpriteVertex> sVertices = new .() ~ delete _;
	// Objects already warned that Snap On needs a pixel-perfect camera (one warning each, not one a frame).
	static HashSet<uint32> sSnapWarned = new .() ~ delete _;
	// Sprites of a whole view in one buffer: each batch is a range of it.
	static bgfx.DynamicVertexBufferHandle sBuffer = .() { idx = uint16.MaxValue };
	static int32 sBufferCount;

	// The last Gather's 2D lights; empty when it gathered no lit sprite.
	static SpriteLightSet sLights;
	static bool sLightsDropped;

	/// The 2D lights the last Gather's lit sprites are drawn with.
	public static SpriteLightSet Lights => sLights;
	/// Whether a batch of the last Gather is drawn lit.
	public static bool BatchLit(int32 index) => sBatches[index].lit;
	/// The frame a lit batch of the last Gather is shaded in.
	public static SpriteFrame BatchFrame(int32 index) => sBatches[index].frame;
	/// Sprites gathered by the last Gather.
	public static int32 GatheredCount => (int32)sItems.Count;
	/// Batches the last Gather made.
	public static int32 BatchCount => (int32)sBatches.Count;
	/// One gathered sprite's sort key, in draw order.
	public static SpriteSortKey SortKeyAt(int32 index) => sItems[index].key;
	/// One gathered vertex's render position, in the order they were built (tests check snapping here).
	public static Vector3 VertexPositionAt(int32 index) => sVertices[index].position;

	/// Whether a sprite's pivot snaps this frame: Off never, Inherit follows the camera, On forces it.
	public static bool Snaps(SpriteRendererData data, CameraData camera) =>
		data.pixelSnapping != .Off && camera.pixelPerfect && camera.referencePixelsPerUnit > 0;

	/// Whether Snap On was asked for on a camera that cannot snap: the sprite draws unsnapped and is diagnosed.
	public static bool SnapUnsupported(SpriteRendererData data, CameraData camera) =>
		data.pixelSnapping == .On && (!camera.pixelPerfect || camera.referencePixelsPerUnit <= 0);

	/// The offset that puts a world point's camera-relative X/Y on the reference pixel grid. Pixel-perfect cameras
	/// are axis-aligned, so the view-space offset is also the world-space one. Zero when the camera cannot snap.
	public static Vector3 PixelSnapOffset(CameraData camera, Vector3 worldCenter)
	{
		if (!camera.pixelPerfect || camera.referencePixelsPerUnit <= 0)
			return .Zero;
		let v = camera.view.TransformPoint(worldCenter);
		let ppu = camera.referencePixelsPerUnit;
		return .(Camera.Quantize(v.x, ppu) - v.x, Camera.Quantize(v.y, ppu) - v.y, 0);
	}

	/// The picture's region in texture coordinates: left, bottom, right, top. region.xy is the bottom-left texel of the
	/// source image, so the image's bottom edge is texture v 1 and its top edge v 0. Flips swap the edges.
	public static Vector4 UvRect(SpriteRendererData data, Vector2 textureSize)
	{
		var left = 0.0f; var bottom = 1.0f; var right = 1.0f; var top = 0.0f;
		if (textureSize.x > 0 && textureSize.y > 0 && data.region.z > 0 && data.region.w > 0)
		{
			left = data.region.x / textureSize.x;
			right = (data.region.x + data.region.z) / textureSize.x;
			bottom = 1.0f - data.region.y / textureSize.y;
			top = 1.0f - (data.region.y + data.region.w) / textureSize.y;
		}
		if (data.flipX)
		{
			let swap = left;
			left = right;
			right = swap;
		}
		if (data.flipY)
		{
			let swap = bottom;
			bottom = top;
			top = swap;
		}
		return .(left, bottom, right, top);
	}

	/// How a mode draws: Opaque writes depth, the blended modes do not and discard below the cutoff.
	public static uint64 StateFor(SpriteAlphaMode mode)
	{
		switch (mode)
		{
		case .Opaque:
			return Gfx.StateWriteRGB | Gfx.StateWriteA | Gfx.StateWriteZ | Gfx.StateDepthLess | Gfx.StateMsaa;
		case .Cutout,.Straight:
			return Gfx.StateWriteRGB | Gfx.StateDepthLess | Gfx.StateMsaa | StateBlendSprite;
		}
		return Gfx.StateWriteRGB | Gfx.StateDepthLess | Gfx.StateMsaa | StateBlendSprite;
	}

	/// Gathers the scene's sprites in view, sorts them and builds their vertices and batches. False when there are none.
	/// view is the RenderView being drawn (its hidden objects and editor filters apply).
	public static bool Gather(Scene scene, CameraData camera, Frustum frustum, RenderView view)
	{
		sItems.Clear();
		sBatches.Clear();
		sVertices.Clear();
		sLights = default;
		// A Meshes-only camera draws none of the scene's sprites.
		if (!camera.SeesSprites)
			return false;
		for (let sprite in scene.Components<SpriteRenderer>(.. scope .()))
		{
			let gameObject = sprite.GameObject;
			if (gameObject == null || gameObject.IsDestroyed || !gameObject.ActiveInHierarchy || !gameObject.InActiveWorld)
				continue;
			if (view.hideRenderers || view.HidesHere(gameObject))
				continue;
			if (RenderView.HiddenObjects.Count > 0 && RenderView.HiddenObjects.Contains(gameObject.Id))
				continue;
			if (view.onlyObject != 0 && gameObject.Id != view.onlyObject && !RenderView.EditorOnlyObjects.Contains(gameObject.Id))
				continue;
			if (!view.drawEditorOnly && RenderView.EditorOnlyObjects.Count > 0 && RenderView.EditorOnlyObjects.Contains(gameObject.Id))
				continue;
			let data = sprite.Data;
			if (SpriteRenderer2D.Validate(data) != .None)
				continue;
			let bounds = sprite.WorldBounds;
			if (!frustum.Intersects(bounds))
				continue;
			let size = SpriteRenderer2D.WorldSize(data);
			if (size.x <= 0 || size.y <= 0)
				continue;
			SpriteDraw item;
			item.world = gameObject.Transform.LocalToWorld;
			item.size = size;
			item.pivot = SpriteRenderer2D.PivotOffset(data);
			item.color = data.color;
			item.alphaMode = data.alphaMode;
			item.cutoff = data.cutoff;
			let path = data.texture;
			item.texture = path.IsEmpty ? Gfx.WhiteTexture : Assets.GetTexture(path);
			item.uv = UvRect(data, path.IsEmpty ? .(1, 1) : Assets.TextureSize(path));
			item.sampler = data.textureFilter == .Point ? (uint32)Gfx.SamplerPointClamp : uint32.MaxValue;
			let center = item.world.TransformPoint(Vector3(item.pivot.x, item.pivot.y, 0));
			item.snap = .Zero;
			if (Snaps(data, camera))
				item.snap = PixelSnapOffset(camera, center);
			else if (SnapUnsupported(data, camera))
			{
				if (!sSnapWarned.Contains(gameObject.Id))
				{
					sSnapWarned.Add(gameObject.Id);
					Log.Warning(scope $"Sprite '{gameObject.Name}' has Snap On but its camera is not pixel-perfect; drawing it unsnapped.");
				}
			}
			else
				sSnapWarned.Remove(gameObject.Id);
			item.lit = !data.unlit;
			item.normalMap = .() { idx = uint16.MaxValue };
			item.normalStrength = 0;
			item.frame = default;
			if (item.lit)
			{
				item.frame = SpriteLighting.Frame(data, item.world, camera, center);
				let normalPath = scope String();
				SpriteLighting.NormalMapOf(data, normalPath, let strength);
				if (!normalPath.IsEmpty)
				{
					let map = Assets.GetTexture(normalPath, .Normal);
					// A map that could not be loaded comes back white, which is no direction: the sprite stays flat.
					if (map.idx != Gfx.WhiteTexture.idx)
					{
						item.normalMap = map;
						item.normalStrength = strength;
					}
				}
			}
			item.key = .()
			{
				layer = data.sortingLayer,
				order = data.sortingOrder,
				depth = camera.view.TransformPoint(center).z,
				id = gameObject.Id,
				slot = 0
			};
			sItems.Add(item);
		}
		if (sItems.Count == 0)
			return false;
		// Ascending layer and order, far to near, then the stable ID tie-break.
		sItems.Sort(scope (a, b) => a.key.Compare(b.key));
		for (let item in sItems)
			AddQuad(item);
		bool anyLit = false;
		for (let batch in sBatches)
			anyLit |= batch.lit;
		if (anyLit)
		{
			SpriteLighting.Gather(scene, camera, frustum, view, ref sLights);
			if (sLights.dropped > 0 && !sLightsDropped)
				Log.Warning(scope $"A view has more than {SpriteLighting.MaxLights} directional and point 2D lights in reach; the farthest point lights are left out.");
			sLightsDropped = sLights.dropped > 0;
		}
		return true;
	}

	/// One sprite's two triangles, and the batch it joins (or starts).
	static void AddQuad(SpriteDraw item)
	{
		let x0 = -item.pivot.x;
		let y0 = -item.pivot.y;
		let x1 = item.size.x - item.pivot.x;
		let y1 = item.size.y - item.pivot.y;
		let p00 = item.world.TransformPoint(Vector3(x0, y0, 0)) + item.snap;
		let p10 = item.world.TransformPoint(Vector3(x1, y0, 0)) + item.snap;
		let p11 = item.world.TransformPoint(Vector3(x1, y1, 0)) + item.snap;
		let p01 = item.world.TransformPoint(Vector3(x0, y1, 0)) + item.snap;
		uint32 color = item.color.ToABGR();
		let uv = item.uv;
		let start = (int32)sVertices.Count;
		sVertices.Add(.(p00, color, .(uv.x, uv.y)));
		sVertices.Add(.(p10, color, .(uv.z, uv.y)));
		sVertices.Add(.(p11, color, .(uv.z, uv.w)));
		sVertices.Add(.(p00, color, .(uv.x, uv.y)));
		sVertices.Add(.(p11, color, .(uv.z, uv.w)));
		sVertices.Add(.(p01, color, .(uv.x, uv.w)));
		// Only adjacent draws sharing a texture, mode and sampler are one call: sorted order is never changed.
		let cutoff = item.alphaMode == .Cutout ? item.cutoff : 0;
		if (sBatches.Count > 0)
		{
			let last = sBatches[sBatches.Count - 1];
			if (last.texture.idx == item.texture.idx && last.alphaMode == item.alphaMode && last.sampler == item.sampler && last.cutoff == cutoff &&
				last.lit == item.lit && (!item.lit || (last.normalMap.idx == item.normalMap.idx && last.normalStrength == item.normalStrength && last.frame == item.frame)))
			{
				var grown = last;
				grown.count += 6;
				sBatches[sBatches.Count - 1] = grown;
				return;
			}
		}
		sBatches.Add(.() { start = start, count = 6, texture = item.texture, alphaMode = item.alphaMode, cutoff = cutoff, sampler = item.sampler,
			lit = item.lit, normalMap = item.normalMap, normalStrength = item.normalStrength, frame = item.frame });
	}

	/// Draws the gathered sprites in a prepared view, one draw per batch.
	public static void Submit(uint16 view)
	{
		if (!Gfx.Initialized || sBatches.Count == 0)
			return;
		let count = (int32)sVertices.Count;
		if (!sBuffer.Valid || sBufferCount < count)
		{
			if (sBuffer.Valid)
				bgfx.destroy_dynamic_vertex_buffer(sBuffer);
			sBuffer = bgfx.create_dynamic_vertex_buffer((uint32)count, &Gfx.SpriteLayout, 0);
			if (!sBuffer.Valid)
				return;
			sBufferCount = count;
		}
		bgfx.update_dynamic_vertex_buffer(sBuffer, 0, bgfx.copy(sVertices.Ptr, (uint32)(count * sizeof(SpriteVertex))));
		for (let batch in sBatches)
		{
			bgfx.set_dynamic_vertex_buffer(0, sBuffer, (uint32)batch.start, (uint32)batch.count);
			bgfx.set_texture(0, RenderResources.sAlbedo, batch.texture, batch.sampler);
			Vector4 surface = .(batch.cutoff, 0, 0, 0);
			bgfx.set_uniform(RenderResources.uSurface, &surface, 1);
			if (batch.lit)
				SetLighting(batch);
			bgfx.set_state(StateFor(batch.alphaMode), 0);
			bgfx.submit(view, batch.lit ? RenderResources.SpriteLitProgram : RenderResources.SpriteProgram, 0, 0xff);
		}
	}

	/// A lit batch's normal map, frame and the view's lights.
	static void SetLighting(SpriteBatch batch)
	{
		let mapped = batch.normalMap.Valid;
		bgfx.set_texture(1, RenderResources.sNormalMap, mapped ? batch.normalMap : Gfx.WhiteTexture, batch.sampler);
		let t = batch.frame.tangent;
		let b = batch.frame.bitangent;
		let n = batch.frame.normal;
		Vector4 tangent = .(t.x, t.y, t.z, batch.normalStrength);
		Vector4 bitangent = .(b.x, b.y, b.z, mapped ? 1 : 0);
		Vector4 normal = .(n.x, n.y, n.z, 0);
		Vector4 ambient = .(sLights.ambient.x, sLights.ambient.y, sLights.ambient.z, sLights.count);
		Vector4[SpriteLighting.MaxLights] positions = default;
		Vector4[SpriteLighting.MaxLights] colors = default;
		for (int i < sLights.count)
		{
			positions[i] = sLights.lights[i].position;
			colors[i] = sLights.lights[i].color;
		}
		bgfx.set_uniform(RenderResources.uSpriteTangent, &tangent, 1);
		bgfx.set_uniform(RenderResources.uSpriteBitangent, &bitangent, 1);
		bgfx.set_uniform(RenderResources.uSpriteNormal, &normal, 1);
		bgfx.set_uniform(RenderResources.uLight2dAmbient, &ambient, 1);
		bgfx.set_uniform(RenderResources.uLight2dPosition, &positions, SpriteLighting.MaxLights);
		bgfx.set_uniform(RenderResources.uLight2dColor, &colors, SpriteLighting.MaxLights);
	}

	/// Releases the pass's vertex buffer (the device is going away).
	public static void Release()
	{
		if (sBuffer.Valid)
			bgfx.destroy_dynamic_vertex_buffer(sBuffer);
		sBuffer = .() { idx = uint16.MaxValue };
		sBufferCount = 0;
	}
}
