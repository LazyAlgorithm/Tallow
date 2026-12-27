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
	/// A sheet sprite's rectangles in this gather (they replace size, pivot and uv); count 0: the one quad.
	public int32 pieceStart;
	public int32 pieceCount;
	/// A skinned attachment's triangle vertices in this gather (they replace the quad); count 0: not a mesh.
	public int32 meshStart;
	public int32 meshCount;
}

/// One corner of a skinned attachment's triangle, in its object's space.
struct SpriteMeshVertex
{
	public Vector2 position;
	public Vector2 uv;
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
	static List<SpritePiece> sPieces = new .() ~ delete _;
	static List<SpriteMeshVertex> sMesh = new .() ~ delete _;
	// Objects already warned that Snap On needs a pixel-perfect camera (one warning each, not one a frame).
	static HashSet<uint32> sSnapWarned = new .() ~ delete _;
	// Objects already warned that their material's shader cannot draw a sprite.
	static HashSet<uint32> sShaderWarned = new .() ~ delete _;
	struct ViewBuffer
	{
		public bgfx.DynamicVertexBufferHandle handle;
		public int32 count;
	}

	// Sprites of a whole view in one buffer: each batch is a range of it. One per view id: bgfx applies a frame's
	// buffer updates before all of its draws, so views sharing a buffer would all draw the last view's vertices.
	static Dictionary<uint16, ViewBuffer> sBuffers = new .() ~ delete _;

	// The last Gather's 2D lights; empty when it gathered no lit sprite.
	static SpriteLightSet sLights;
	static bool sLightsDropped;

	/// The 2D lights the last Gather's lit sprites are drawn with.
	public static SpriteLightSet Lights => sLights;
	/// Whether a batch of the last Gather is drawn lit.
	public static bool BatchLit(int32 index) => sBatches[index].lit;
	/// The frame a lit batch of the last Gather is shaded in.
	public static SpriteFrame BatchFrame(int32 index) => sBatches[index].frame;
	/// One gathered vertex's texture coordinate.
	public static Vector2 VertexUvAt(int32 index) => sVertices[index].uv;
	/// Vertices the last Gather built.
	public static int32 VertexCount => (int32)sVertices.Count;
	/// Sprites gathered by the last Gather.
	public static int32 GatheredCount => (int32)sItems.Count;
	/// Batches the last Gather made.
	public static int32 BatchCount => (int32)sBatches.Count;
	/// Tilemap chunks with tiles in the last Gather's visible layers, and those in view.
	public static int32 TileChunkCount { get; private set; }
	public static int32 TileChunksInView { get; private set; }
	/// One gathered sprite's sort key, in draw order.
	public static SpriteSortKey SortKeyAt(int32 index) => sItems[index].key;
	/// One gathered vertex's packed colour.
	public static uint32 VertexColorAt(int32 index) => sVertices[index].color;
	/// One gathered vertex's render position, in the order they were built (tests check snapping here).
	public static Vector3 VertexPositionAt(int32 index) => sVertices[index].position;

	/// Whether a sprite's pivot snaps this frame: Off never, Inherit follows the camera, On forces it.
	public static bool Snaps(SpriteRendererData data, CameraData camera) =>
		data.pixelSnapping != .Off && camera.pixelPerfect && camera.referencePixelsPerUnit > 0;

	/// The colour of the error sprite: a solid quad in the sprite's place.
	public static Color ErrorColor => .(1, 0, 1, 1);

	/// The custom shader of a sprite's material, which cannot draw it: custom shaders declare mesh vertices, and none
	/// declares sprite support. Null for no material, a missing one or one on the standard shader. The shader is not
	/// loaded.
	public static String IncompatibleShader(SpriteRendererData data)
	{
		if (data.material.IsEmpty)
			return null;
		let material = Material.FindOrLoad(data.material);
		return (material == null || material.shader.IsEmpty) ? null : material.shader;
	}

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

	static ProfilerMarker sGatherMarker = .("Sprites.Gather", .Rendering);

	/// Gathers the scene's sprites in view, sorts them and builds their vertices and batches. False when there are none.
	/// view is the RenderView being drawn (its hidden objects and editor filters apply).
	public static bool Gather(Scene scene, CameraData camera, Frustum frustum, RenderView view)
	{
		let sample = sGatherMarker.Sample();
		defer sample.Dispose();
		sItems.Clear();
		sBatches.Clear();
		sVertices.Clear();
		sPieces.Clear();
		sMesh.Clear();
		sLights = default;
		TileChunkCount = 0;
		TileChunksInView = 0;
		// A Meshes-only camera draws none of the scene's sprites.
		if (!camera.SeesSprites)
			return false;
		for (let sprite in scene.Components<SpriteRenderer>(.. scope .()))
		{
			let gameObject = sprite.GameObject;
			if (!Shown(gameObject, view))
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
			SpriteDraw item = default;
			SpriteSource source = default;
			if (!data.sheet.IsEmpty)
			{
				SpriteAssets.Resolve(data, out source);
				if (!source.valid)
					continue;
			}
			item.world = NetworkIdentity.DrawnWorld(gameObject);
			item.size = size;
			item.pivot = SpriteRenderer2D.PivotOffset(data);
			item.color = data.color;
			item.alphaMode = data.alphaMode;
			item.cutoff = data.cutoff;
			item.uv = default;
			item.pieceStart = (int32)sPieces.Count;
			item.pieceCount = 0;
			if (data.sheet.IsEmpty)
			{
				let path = data.texture;
				item.texture = path.IsEmpty ? Gfx.WhiteTexture : Assets.GetTexture(path);
				item.uv = UvRect(data, path.IsEmpty ? .(1, 1) : Assets.TextureSize(path));
			}
			else
			{
				// A normal map is laid out as the sheet picture, so a mapped sprite cannot draw from atlas pages.
				var mapped = false;
				if (!data.unlit)
				{
					let mapPath = scope String();
					SpriteLighting.NormalMapOf(data, mapPath, ?);
					mapped = !mapPath.IsEmpty;
				}
				SpriteAtlasEntry entry = null;
				Vector2 pageSize = .Zero;
				if (!data.atlas.IsEmpty && !mapped)
					entry = SpriteAssets.AtlasEntry(data.atlas, data.sheet, source.id, out item.texture, out pageSize);
				if (entry == null)
					item.texture = Assets.GetTexture(SpriteAssets.PicturePath(data.sheet, .. scope .()));
				SpritePieces.Build(data, source, size, entry, pageSize, sPieces);
				item.pieceCount = (int32)sPieces.Count - item.pieceStart;
				// A trimmed region with nothing left to show.
				if (item.pieceCount == 0)
					continue;
			}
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
			let shader = IncompatibleShader(data);
			if (shader != null)
			{
				// Same geometry, sorting and alpha mode; plain error colour instead of the picture and lighting.
				item.texture = Gfx.WhiteTexture;
				item.color = ErrorColor;
				item.sampler = uint32.MaxValue;
				item.lit = false;
				if (sShaderWarned.Add(gameObject.Id))
					Log.Warning(scope $"Sprite '{gameObject.Name}' uses material '{data.material}' whose shader '{shader}' cannot draw sprites; drawing the error sprite.");
			}
			else
				sShaderWarned.Remove(gameObject.Id);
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
		GatherTilemaps(scene, camera, frustum, view);
		GatherSkeletons(scene, camera, frustum, view);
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

	/// Whether an object's sprites or tiles belong in a view.
	static bool Shown(GameObject gameObject, RenderView view)
	{
		if (gameObject == null || gameObject.IsDestroyed || !gameObject.ActiveInHierarchy || !gameObject.InActiveWorld)
			return false;
		if (view.hideRenderers || view.HidesHere(gameObject))
			return false;
		if (RenderView.HiddenObjects.Count > 0 && RenderView.HiddenObjects.Contains(gameObject.Id))
			return false;
		if (view.onlyObject != 0 && gameObject.Id != view.onlyObject && !RenderView.EditorOnlyObjects.Contains(gameObject.Id))
			return false;
		return view.drawEditorOnly || RenderView.EditorOnlyObjects.Count == 0 || !RenderView.EditorOnlyObjects.Contains(gameObject.Id);
	}

	/// D9a: each tilemap chunk in view, as sorted draws of its cached pieces (one per picture). A map's chunks share its
	/// depth, so the slot keeps layers in file order and, within one, chunks from the top row down.
	static void GatherTilemaps(Scene scene, CameraData camera, Frustum frustum, RenderView view)
	{
		let keys = scope List<int64>();
		for (let tilemap in scene.Components<Tilemap>(.. scope .()))
		{
			let gameObject = tilemap.GameObject;
			if (!Shown(gameObject, view))
				continue;
			let instance = scene.Tilemaps.Get(gameObject);
			instance.RebuildDraw();
			let data = tilemap.Data;
			let world = NetworkIdentity.DrawnWorld(gameObject);
			let origin = world.TransformPoint(.Zero);
			SpriteDraw item = default;
			item.world = world;
			item.alphaMode = .Straight;
			item.sampler = data.textureFilter == .Point ? (uint32)Gfx.SamplerPointClamp : uint32.MaxValue;
			item.snap = camera.pixelPerfect ? PixelSnapOffset(camera, origin) : .Zero;
			item.normalMap = .() { idx = uint16.MaxValue };
			let depth = camera.view.TransformPoint(origin).z;
			int32 slot = 0;
			for (int layerIndex < instance.layers.Count)
			{
				let layer = instance.grid.layers[layerIndex];
				if (!layer.visible)
					continue;
				item.color = .(data.color.r * layer.color.r, data.color.g * layer.color.g, data.color.b * layer.color.b,
					data.color.a * layer.color.a);
				TileGrid.SortedKeys(instance.layers[layerIndex], keys);
				// Top chunk row first, left to right within a row.
				keys.Sort(scope (a, b) =>
					{
						TileGrid.ChunkCoord(a, let ax, let ay);
						TileGrid.ChunkCoord(b, let bx, let by);
						return ay != by ? by <=> ay : ax <=> bx;
					});
				for (let key in keys)
				{
					let chunk = instance.layers[layerIndex][key];
					if (chunk.pieces.IsEmpty)
						continue;
					TileChunkCount++;
					var bounds = Bounds.Empty;
					bounds.Encapsulate(world.TransformPoint(.(chunk.min.x, chunk.min.y, 0)));
					bounds.Encapsulate(world.TransformPoint(.(chunk.max.x, chunk.min.y, 0)));
					bounds.Encapsulate(world.TransformPoint(.(chunk.max.x, chunk.max.y, 0)));
					bounds.Encapsulate(world.TransformPoint(.(chunk.min.x, chunk.max.y, 0)));
					if (!frustum.Intersects(bounds))
						continue;
					TileChunksInView++;
					for (let run in chunk.runs)
					{
						item.texture = run.picture != null ? Assets.GetTexture(run.picture) : run.texture;
						item.pieceStart = (int32)sPieces.Count;
						item.pieceCount = run.count;
						for (int32 i < run.count)
							sPieces.Add(chunk.pieces[run.start + i]);
						item.key = .()
						{
							layer = data.sortingLayer + layer.sortingLayer,
							order = data.sortingOrder + layer.sortingOrder,
							depth = depth,
							id = gameObject.Id,
							slot = ++slot
						};
						sItems.Add(item);
					}
				}
			}
		}
	}

	/// A skeleton's draws start here in the sort key's slot, after any sprite or tile chunks on the same object.
	const int32 SkeletonSlot = 1 << 20;

	/// D11: each posed skeleton in view, one unlit draw per slot with an attachment. The slots keep the pose's draw
	/// order; the whole skeleton sorts at its object's depth.
	static void GatherSkeletons(Scene scene, CameraData camera, Frustum frustum, RenderView view)
	{
		let positions = scope List<Vector2>();
		let draws = scope List<SpriteDraw>();
		for (let skeleton in scene.Components<Skeleton2D>(.. scope .()))
		{
			let gameObject = skeleton.GameObject;
			if (!Shown(gameObject, view) || skeleton.schemaVersion != 1 || skeleton.rig.IsEmpty)
				continue;
			let state = skeleton.Runtime;
			let rig = state.Evaluate();
			if (rig == null)
				continue;
			let data = skeleton.Data;
			let world = NetworkIdentity.DrawnWorld(gameObject);
			let origin = world.TransformPoint(.Zero);
			let metres = 1.0f / rig.pixelsPerUnit;
			SpriteDraw item = default;
			item.world = world;
			item.alphaMode = .Straight;
			item.sampler = data.textureFilter == .Point ? (uint32)Gfx.SamplerPointClamp : uint32.MaxValue;
			item.snap = data.pixelSnapping != .Off ? PixelSnapOffset(camera, origin) : .Zero;
			item.normalMap = .() { idx = uint16.MaxValue };
			item.key = .() { layer = data.sortingLayer, order = data.sortingOrder, depth = camera.view.TransformPoint(origin).z, id = gameObject.Id };
			// Skinned before culling: a posed skeleton can reach far from its object.
			draws.Clear();
			let first = (int32)sMesh.Count;
			var bounds = Bounds.Empty;
			for (int32 index < (int32)state.Pose.order.Count)
			{
				let slot = state.Pose.order[index];
				let attachment = state.Attachment(rig, slot);
				if (attachment == null)
					continue;
				let tint = rig.slots[slot].color;
				item.color = .(data.color.r * tint.r, data.color.g * tint.g, data.color.b * tint.b, data.color.a * tint.a);
				if (!(item.color.a > 0))
					continue;
				positions.Clear();
				state.Pose.Skin(attachment, positions);
				item.meshStart = (int32)sMesh.Count;
				item.meshCount = (int32)attachment.triangles.Count;
				for (let vertex in attachment.triangles)
				{
					let p = positions[vertex] * metres;
					bounds.Encapsulate(world.TransformPoint(.(p.x, p.y, 0)));
					sMesh.Add(.() { position = p, uv = attachment.vertices[vertex].uv });
				}
				item.texture = attachment.picture.IsEmpty ? Gfx.WhiteTexture : Assets.GetTexture(attachment.picture);
				item.key.slot = SkeletonSlot + index;
				draws.Add(item);
			}
			if (!draws.IsEmpty && frustum.Intersects(bounds))
				sItems.AddRange(draws);
			else
				sMesh.Count = first;
		}
	}

	/// One rectangle's two triangles; corners run bottom-left, bottom-right, top-right, top-left.
	static void AddRect(SpriteDraw item, uint32 color, SpritePiece piece)
	{
		Vector3[4] p = default;
		for (int i < 4)
			p[i] = item.world.TransformPoint(Vector3(piece.position[i].x, piece.position[i].y, 0)) + item.snap;
		for (let corner in int[6](0, 1, 2, 0, 2, 3))
			sVertices.Add(.(p[corner], color, piece.uv[corner]));
	}

	/// One sprite's triangles, and the batch they join (or start).
	static void AddQuad(SpriteDraw item)
	{
		uint32 color = item.color.ToABGR();
		let start = (int32)sVertices.Count;
		if (item.meshCount > 0)
		{
			for (int32 i < item.meshCount)
			{
				let vertex = sMesh[item.meshStart + i];
				sVertices.Add(.(item.world.TransformPoint(Vector3(vertex.position.x, vertex.position.y, 0)) + item.snap, color, vertex.uv));
			}
		}
		else if (item.pieceCount > 0)
		{
			for (int32 i < item.pieceCount)
				AddRect(item, color, sPieces[item.pieceStart + i]);
		}
		else
		{
			let x0 = -item.pivot.x;
			let y0 = -item.pivot.y;
			let x1 = item.size.x - item.pivot.x;
			let y1 = item.size.y - item.pivot.y;
			let uv = item.uv;
			SpritePiece whole;
			whole.position = .(.(x0, y0), .(x1, y0), .(x1, y1), .(x0, y1));
			whole.uv = .(.(uv.x, uv.y), .(uv.z, uv.y), .(uv.z, uv.w), .(uv.x, uv.w));
			AddRect(item, color, whole);
		}
		let count = (int32)sVertices.Count - start;
		// Only adjacent draws sharing a texture, mode and sampler are one call: sorted order is never changed.
		let cutoff = item.alphaMode == .Cutout ? item.cutoff : 0;
		if (sBatches.Count > 0)
		{
			let last = sBatches[sBatches.Count - 1];
			if (last.texture.idx == item.texture.idx && last.alphaMode == item.alphaMode && last.sampler == item.sampler && last.cutoff == cutoff &&
				last.lit == item.lit && (!item.lit || (last.normalMap.idx == item.normalMap.idx && last.normalStrength == item.normalStrength && last.frame == item.frame)))
			{
				var grown = last;
				grown.count += count;
				sBatches[sBatches.Count - 1] = grown;
				return;
			}
		}
		sBatches.Add(.() { start = start, count = count, texture = item.texture, alphaMode = item.alphaMode, cutoff = cutoff, sampler = item.sampler,
			lit = item.lit, normalMap = item.normalMap, normalStrength = item.normalStrength, frame = item.frame });
	}

	/// Draws the gathered sprites in a prepared view, one draw per batch.
	public static void Submit(uint16 view)
	{
		if (!Gfx.Initialized || sBatches.Count == 0)
			return;
		let count = (int32)sVertices.Count;
		ViewBuffer buffer;
		if (!sBuffers.TryGetValue(view, out buffer))
			buffer = .() { handle = .() { idx = uint16.MaxValue } };
		if (!buffer.handle.Valid || buffer.count < count)
		{
			if (buffer.handle.Valid)
				bgfx.destroy_dynamic_vertex_buffer(buffer.handle);
			buffer = .() { handle = bgfx.create_dynamic_vertex_buffer((uint32)count, &Gfx.SpriteLayout, 0), count = count };
			sBuffers[view] = buffer;
			if (!buffer.handle.Valid)
				return;
		}
		bgfx.update_dynamic_vertex_buffer(buffer.handle, 0, bgfx.copy(sVertices.Ptr, (uint32)(count * sizeof(SpriteVertex))));
		for (let batch in sBatches)
		{
			bgfx.set_dynamic_vertex_buffer(0, buffer.handle, (uint32)batch.start, (uint32)batch.count);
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
		Vector4[SpriteLighting.MaxLights] cones = default;
		for (int i < sLights.count)
		{
			positions[i] = sLights.lights[i].position;
			colors[i] = sLights.lights[i].color;
			cones[i] = sLights.lights[i].cone;
		}
		bgfx.set_uniform(RenderResources.uSpriteTangent, &tangent, 1);
		bgfx.set_uniform(RenderResources.uSpriteBitangent, &bitangent, 1);
		bgfx.set_uniform(RenderResources.uSpriteNormal, &normal, 1);
		bgfx.set_uniform(RenderResources.uLight2dAmbient, &ambient, 1);
		bgfx.set_uniform(RenderResources.uLight2dPosition, &positions, SpriteLighting.MaxLights);
		bgfx.set_uniform(RenderResources.uLight2dColor, &colors, SpriteLighting.MaxLights);
		bgfx.set_uniform(RenderResources.uLight2dCone, &cones, SpriteLighting.MaxLights);
	}

	/// Releases the pass's vertex buffers (the device is going away).
	public static void Release()
	{
		for (let buffer in sBuffers.Values)
			if (buffer.handle.Valid)
				bgfx.destroy_dynamic_vertex_buffer(buffer.handle);
		sBuffers.Clear();
	}
}
