using System;

namespace Tallow;

/// Why a Sprite Renderer's settings cannot be drawn. Invalid settings are kept for repair, never
/// clamped into a different sprite.
enum SpriteRendererError
{
	None, UnsupportedSchema, InvalidRegion, InvalidPivot, InvalidSize, InvalidPixelsPerUnit, InvalidColor, InvalidCutoff,
	InvalidNormalStrength, InvalidDrawMode
}

/// How a sprite's picture is sampled. Inherit keeps the picture's own .import options; Point takes each texel as it
/// is (pixel art), without changing the texture a mesh shares.
enum SpriteFilter
{
	Inherit, Point
}

/// When a sprite snaps its pivot to the camera's pixel grid. Inherit follows the camera's
/// pixel-perfect setting; On without a compatible camera falls back to unsnapped geometry.
enum SpriteSnapMode
{
	Inherit, Off, On
}

/// How a sprite blends with what is behind it.
enum SpriteAlphaMode
{
	/// Straight alpha, the default: texture and tint alpha, SrcAlpha/OneMinusSrcAlpha.
	Straight,
	/// No blending: the sprite writes its colour (and depth, in the sprite pass).
	Opaque,
	/// Blended, but texels below the cutout threshold are discarded.
	Cutout
}

/// A sprite's settings, in its entity; SpriteRenderer is the handle.
///
/// The quad lives in local XY at Z 0, so a tilted or perspective view draws it as any other flat
/// surface. Region and pivot are in source texels; pixelsPerUnit converts them to metres.
[Component, HandleData]
struct SpriteRendererData
{
	[HideInInspector]
	public int32 schemaVersion = 1;
	/// The image, relative to the project. Empty draws a plain white quad.
	public SharedString texture = default;
	/// x, y: the region's bottom-left texel in the source image; z, w: its width and height in texels.
	/// A zero width or height draws the whole image.
	public Vector4 region = .(0, 0, 0, 0);
	/// The untrimmed source size in texels, for pivot placement and natural size. Zero uses the region
	/// size, so a trimmed region keeps its saved pivot when Source Size is set.
	public Vector2 sourceSize = .Zero;
	/// Multiplies the texture and material colour. An alpha below 1 makes it see-through.
	public Color color = .White;
	/// A .tmat made in the editor. With one set it decides how the sprite is drawn; Color still tints it.
	public SharedString material = default;
	/// Mirrors the region left to right (UVs only; pivot, pose and colliders do not move).
	public bool flipX = false;
	/// Mirrors the region top to bottom (UVs only).
	public bool flipY = false;
	/// The point of the untrimmed region that sits on the object's position, normalized with the
	/// origin bottom-left. Outside [0, 1] is allowed for an unusual anchor.
	public Vector2 pivot = .(0.5f, 0.5f);
	/// Explicit world size in metres, per axis. Zero uses the natural size: region texels / Pixels Per Unit.
	public Vector2 size = .Zero;
	/// Source texels per metre at scale 1. A 100 texel wide region is 1 m at 100.
	[Range(1, 1000)]
	public float pixelsPerUnit = 100;
	/// The sorting layer's rank (0 is the default layer, lower draws first).
	public int32 sortingLayer = 0;
	/// Draw order within the sorting layer, then by camera depth. Signed.
	public int32 sortingOrder = 0;
	/// When the pivot is quantized to the camera's pixel grid.
	public SpriteSnapMode pixelSnapping = .Inherit;
	/// Straight alpha, opaque or cutout.
	public SpriteAlphaMode alphaMode = .Straight;
	/// Texels below this alpha are discarded in Cutout mode.
	[Range(0, 1)]
	public float cutoff = 0.5f;
	/// The picture's sampling, or the .import options' own.
	public SpriteFilter textureFilter = .Inherit;
	/// Drawn in its own colour with no lighting. Off lights it with the scene's Light 2D components (black with none).
	public bool unlit = true;
	/// A lit sprite's tangent-space normal map (OpenGL convention), over the same region as the picture. Empty: the
	/// material's Normal Map, else flat. Unlit ignores it.
	public SharedString normalMap = default;
	/// How strong the normal map's bumps are; it multiplies a material's own strength.
	[Range(0, 4)]
	public float normalStrength = 1.0f;
	/// A sprite sheet (.tsprites), relative to the project. With one set, the picture, region, pivot, border and
	/// pixels per unit come from its region; Texture, Region, Source Size, Pivot and Pixels Per Unit are not used.
	public SharedString sheet = default;
	/// The sheet region's stable ID. 0 looks the region up by Region Name.
	public int32 regionId = 0;
	/// The region's name when it was chosen, for diagnostics when it is renamed or removed.
	public SharedString regionName = default;
	/// An atlas definition (.tatlas) whose cooked pages the region is drawn from. Empty, or when the cooked atlas
	/// lacks the current region: the sheet's picture. A lit sprite with a normal map always uses the picture.
	public SharedString atlas = default;
	/// Simple stretches the region; Sliced keeps the region's nine-slice border at its natural size.
	public SpriteDrawMode drawMode = .Simple;
	/// Run-time only (Animator2D's per-frame pivots): Pivot replaces a sheet region's own pivot.
	[NonSerialized]
	public bool overridePivot = false;

	// What NetworkSync last saw of these settings.
	LookSeen mSeen = default;

	public this() { }
}

[Component, HandleFields]
struct SpriteRenderer : ComponentHandle<SpriteRendererData>
{
	/// Why these settings cannot be drawn, or None.
	public SpriteRendererError ValidationError => SpriteRenderer2D.Validate(Data);

	/// How the sheet reference stands (Ok without a Sheet); `message`, when given, receives the diagnostic.
	public SpriteRefStatus ReferenceStatus(String message = null) => SpriteAssets.Resolve(Data, ?, message);
	/// Points this renderer at a sheet's region by name, saving its stable ID and name. False (and nothing changes)
	/// when the sheet cannot be read or has no such region.
	public bool SetSprite(StringView sheetPath, StringView name)
	{
		let loaded = scope SpriteSheet();
		if (!loaded.Load(Assets.ResolvePath(sheetPath, .. scope .()), scope .()))
			return false;
		let region = loaded.FindName(name);
		if (region == null)
			return false;
		var self = this;
		self.sheet = sheetPath;
		self.regionId = (int32)region.id;
		self.regionName = name;
		return true;
	}

	/// The untrimmed region size in texels (Source Size, else the region size).
	public Vector2 SourceSize => SpriteRenderer2D.SourceSize(Data);
	/// The size at scale 1 in metres: Source Size / Pixels Per Unit.
	public Vector2 NaturalSize => SpriteRenderer2D.NaturalSize(Data);
	/// The size the quad is drawn at before Transform scale: explicit Size, else NaturalSize.
	public Vector2 WorldSize => SpriteRenderer2D.WorldSize(Data);
	/// The pivot in local metres, from the object's origin.
	public Vector2 PivotOffset => SpriteRenderer2D.PivotOffset(Data);
	/// The box round the quad, in the world.
	public Bounds WorldBounds => SpriteRenderer2D.WorldBounds(GameObject);

	/// The sprite drawn, for the Scene view's box: the quad itself, so a sprite on the XY plane reads as one.
	static void DrawGizmos(GameObject gameObject, bool selected)
	{
		let sprite = Tallow.GameObject.ComponentOn<SpriteRenderer>(gameObject);
		if (!sprite)
			return;
		let bounds = sprite.WorldBounds;
		if (!bounds.IsValid)
			return;
		// The quad's middle depth on its plane, so a tilted sprite's outline is the real quad, not its world box.
		let m = gameObject.Transform.LocalToWorld;
		let size = sprite.WorldSize * 0.5f;
		// The pivot is the origin, so the quad's centre is half a size on from the pivot's offset back.
		let center = Vector3(size.x - sprite.PivotOffset.x, size.y - sprite.PivotOffset.y, 0);
		let a = m.TransformPoint(center + Vector3(-size.x, -size.y, 0));
		let b = m.TransformPoint(center + Vector3(size.x, -size.y, 0));
		let c = m.TransformPoint(center + Vector3(size.x, size.y, 0));
		let d = m.TransformPoint(center + Vector3(-size.x, size.y, 0));
		// Four edges: LineBatch.Quad adds triangles, which a line batch would read as three stray lines.
		let color = selected ? Color(1.0f, 0.75f, 0.2f, 1) : Color(1.0f, 0.62f, 0.15f, 1);
		Gizmos.Lines.Line(a, b, color);
		Gizmos.Lines.Line(b, c, color);
		Gizmos.Lines.Line(c, d, color);
		Gizmos.Lines.Line(d, a, color);
	}
}

/// One sprite's place in the sprite draw order.
struct SpriteSortKey
{
	public int32 layer;
	public int32 order;
	/// Camera-space depth: larger is farther, so it is drawn first.
	public float depth;
	/// The persistent scene object ID, the per-instance tie-break.
	public uint64 id;
	/// The renderer's slot on its object (several sprite renderers on one object, if ever).
	public int32 slot;

	public int Compare(in SpriteSortKey other)
	{
		if (layer != other.layer) return layer < other.layer ? -1 : 1;
		if (order != other.order) return order < other.order ? -1 : 1;
		if (depth != other.depth) return depth > other.depth ? -1 : 1;
		if (id != other.id) return id < other.id ? -1 : 1;
		if (slot != other.slot) return slot < other.slot ? -1 : 1;
		return 0;
	}
}

/// Sprite geometry, validation and ordering, shared by the render pass and the editor.
static class SpriteRenderer2D
{
	static bool Finite(Vector2 v) => v.x.IsFinite && v.y.IsFinite;
	static bool Nonnegative(float v) => v.IsFinite && v >= 0;

	public static SpriteRendererError Validate(SpriteRendererData data)
	{
		if (data.schemaVersion != 1)
			return .UnsupportedSchema;
		if (!Finite(.(data.region.x, data.region.y)) || !Nonnegative(data.region.z) || !Nonnegative(data.region.w))
			return .InvalidRegion;
		if (!Finite(data.sourceSize) || !Nonnegative(data.sourceSize.x) || !Nonnegative(data.sourceSize.y))
			return .InvalidSize;
		if (!Finite(data.pivot))
			return .InvalidPivot;
		if (!Finite(data.size) || !Nonnegative(data.size.x) || !Nonnegative(data.size.y))
			return .InvalidSize;
		if (!data.pixelsPerUnit.IsFinite || data.pixelsPerUnit <= 0)
			return .InvalidPixelsPerUnit;
		if (!data.color.r.IsFinite || !data.color.g.IsFinite || !data.color.b.IsFinite || !data.color.a.IsFinite)
			return .InvalidColor;
		if (!data.cutoff.IsFinite)
			return .InvalidCutoff;
		if (!Nonnegative(data.normalStrength))
			return .InvalidNormalStrength;
		if (data.regionId < 0)
			return .InvalidRegion;
		if (data.drawMode != .Simple && data.drawMode != .Sliced)
			return .InvalidDrawMode;
		return .None;
	}

	/// Settings that are valid and, with a Sheet, resolve to a region: what can be drawn and picked.
	public static bool Drawable(SpriteRendererData data)
	{
		if (Validate(data) != .None)
			return false;
		if (data.sheet.IsEmpty)
			return true;
		SpriteAssets.Resolve(data, let source);
		return source.valid;
	}

	/// The untrimmed source size in texels: the sheet region's, else Source Size when set, else the region size. Zero
	/// for a sheet reference that cannot be resolved.
	public static Vector2 SourceSize(SpriteRendererData data)
	{
		if (!data.sheet.IsEmpty)
		{
			SpriteAssets.Resolve(data, let source);
			return .(source.rect.width, source.rect.height);
		}
		return data.sourceSize.x > 0 || data.sourceSize.y > 0 ? data.sourceSize : .(data.region.z, data.region.w);
	}

	/// The sprite's size at scale 1, in metres.
	public static Vector2 NaturalSize(SpriteRendererData data)
	{
		if (!data.sheet.IsEmpty)
		{
			SpriteAssets.Resolve(data, let source);
			return source.valid ? Vector2(source.rect.width, source.rect.height) / source.pixelsPerUnit : .Zero;
		}
		return SourceSize(data) / data.pixelsPerUnit;
	}

	/// The size drawn before Transform scale: an explicit Size per axis, else the natural size.
	public static Vector2 WorldSize(SpriteRendererData data)
	{
		let natural = NaturalSize(data);
		return .(data.size.x > 0 ? data.size.x : natural.x, data.size.y > 0 ? data.size.y : natural.y);
	}

	/// The normalized pivot: the sheet region's, else the renderer's.
	public static Vector2 Pivot(SpriteRendererData data)
	{
		if (!data.sheet.IsEmpty)
		{
			SpriteAssets.Resolve(data, let source);
			return source.pivot;
		}
		return data.pivot;
	}

	/// The pivot in local metres, from the object's origin.
	public static Vector2 PivotOffset(SpriteRendererData data)
	{
		let size = WorldSize(data);
		let pivot = Pivot(data);
		return .(pivot.x * size.x, pivot.y * size.y);
	}

	/// Distance along a Scene-view ray to the drawn quad, or -1 on a miss. The quad is the
	/// real one, in the sprite's own space, so a tilted sprite is picked where it is drawn.
	public static float Pick(GameObject gameObject, Ray ray)
	{
		if (gameObject == null || gameObject.IsDestroyed)
			return -1;
		let sprite = Tallow.GameObject.ComponentOn<SpriteRenderer>(gameObject);
		if (!sprite || !Drawable(sprite.Data))
			return -1;
		let data = sprite.Data;
		let size = WorldSize(data);
		let pivot = Pivot(data);
		let toLocal = gameObject.Transform.WorldToLocal;
		let localOrigin = toLocal.TransformPoint(ray.origin);
		let localEnd = toLocal.TransformPoint(ray.origin + ray.direction);
		let localRay = Ray(localOrigin, (localEnd - localOrigin).Normalized);
		if (Math.Abs(localRay.direction.z) < 1.0e-9f)
			return -1;
		let t = -localRay.origin.z / localRay.direction.z;
		if (t < 0)
			return -1;
		let point = localRay.GetPoint(t);
		if (point.x < -pivot.x * size.x || point.x > (1 - pivot.x) * size.x ||
			point.y < -pivot.y * size.y || point.y > (1 - pivot.y) * size.y)
			return -1;
		let world = gameObject.Transform.LocalToWorld.TransformPoint(point);
		return (world - ray.origin).Length;
	}

	/// The axis-aligned world box round the quad, from its four transformed corners.
	public static Bounds WorldBounds(GameObject gameObject)
	{
		if (gameObject == null || gameObject.IsDestroyed)
			return .Empty;
		let sprite = Tallow.GameObject.ComponentOn<SpriteRenderer>(gameObject);
		if (!sprite || !Drawable(sprite.Data))
			return .Empty;
		let data = sprite.Data;
		let size = WorldSize(data);
		let pivot = Pivot(data);
		let m = gameObject.Transform.LocalToWorld;
		var bounds = Bounds.Empty;
		bounds.Encapsulate(m.TransformPoint(Vector3(-pivot.x * size.x, -pivot.y * size.y, 0)));
		bounds.Encapsulate(m.TransformPoint(Vector3((1 - pivot.x) * size.x, -pivot.y * size.y, 0)));
		bounds.Encapsulate(m.TransformPoint(Vector3((1 - pivot.x) * size.x, (1 - pivot.y) * size.y, 0)));
		bounds.Encapsulate(m.TransformPoint(Vector3(-pivot.x * size.x, (1 - pivot.y) * size.y, 0)));
		return bounds;
	}
}
