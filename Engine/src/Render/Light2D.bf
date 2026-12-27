using System;
using System.Collections;

namespace Tallow;

/// What kind of 2D light a Light 2D is.
[Reflect(.All)]
enum Light2DType : int32
{
	/// The same light on every lit sprite, whatever way it faces: the 2D ambient light.
	Global,
	/// From one direction everywhere: the way the object's forward axis points.
	Directional,
	/// From the object's position, fading to nothing at Range.
	Point,
	/// A point light kept to a cone that opens in the XY plane along the object's down axis.
	Spot
}

/// A light for lit sprites (a Sprite Renderer with Unlit off). It does not light meshes, and the 3D Light does not
/// light sprites. A view uses up to 16 directional and point lights; global lights are added
/// together and have no limit.
[Component, HandleFields]
struct Light2D : ComponentHandle<Light2DData>
{
	static void DrawGizmos(GameObject gameObject, bool selected)
	{
		let light = gameObject.GetComponent<Light2D>();
		let transform = gameObject.Transform;
		let position = transform.Position;
		let tint = Color(light.color.r, light.color.g, light.color.b, 1);
		switch (light.type)
		{
		case .Global:
			Gizmos.Lines.Circle(position, .(0, 0, 1), 0.25f, tint);
		case .Directional:
			let forward = transform.Forward;
			let side = transform.Right * 0.3f;
			Gizmos.Lines.Line(position, position + forward * 1.5f, tint);
			Gizmos.Lines.Line(position + side, position + side + forward * 1.2f, tint);
			Gizmos.Lines.Line(position - side, position - side + forward * 1.2f, tint);
		case .Point:
			Gizmos.Lines.Circle(position, .(0, 0, 1), selected ? light.range : 0.25f, tint);
		case .Spot:
			let reach = selected ? light.range : 0.75f;
			let aim = SpriteLighting.SpotDirection(transform);
			let angle = Math.Atan2(aim.y, aim.x);
			let spread = Math.Clamp(light.spotAngle, 1, 360) * Math.PI_f / 360;
			Vector3 At(float a) => position + Vector3(Math.Cos(a), Math.Sin(a), 0) * reach;
			Gizmos.Lines.Line(position, At(angle - spread), tint);
			Gizmos.Lines.Line(position, At(angle + spread), tint);
			for (int i < 16)
				Gizmos.Lines.Line(At(angle - spread + spread * i / 8), At(angle - spread + spread * (i + 1) / 8), tint);
		}
	}
}

/// A Light 2D's settings.
[Component, HandleData]
struct Light2DData
{
	/// Global (everywhere, from no direction), directional (from the way the object's forward axis points), point, or
	/// spot (aimed down the object's down axis; turn it about Z).
	public Light2DType type = .Point;
	/// The light's colour.
	public Color color = .White;
	/// How bright the light is: at 1 a white global light shows a sprite in its own colour.
	[Range(0, 8)]
	public float intensity = 1.0f;
	/// How far a point or spot light reaches, in metres.
	public float range = 5.0f;
	/// How far in front of each sprite a point light is taken to be when shading its normals, in metres, so that a
	/// light placed in the sprites' own plane still lights them. It does not change how far the light reaches.
	public float height = 1.0f;
	/// The whole width of a spot light's cone, in degrees.
	[Range(1, 360)]
	public float spotAngle = 60.0f;
	/// The width of the full-brightness middle of that cone, in degrees; from there it fades to the edge.
	[Range(0, 360)]
	public float innerSpotAngle = 40.0f;

	// What NetworkSync last saw of these settings.
	LookSeen mSeen = default;

	public this() { }
}

/// One directional or point light as the lit sprite shader reads it.
struct SpriteLight
{
	/// Point: xyz the position, w the range. Directional: xyz the unit direction towards the light, w 0.
	public Vector4 position;
	/// xyz the linear colour times intensity, w the height (point).
	public Vector4 color;
	/// Spot: xy the direction it aims, z and w the cosines of half the outer and inner angles (w > z). Else zero.
	public Vector4 cone;
}

/// The 2D lights one view draws its lit sprites with.
struct SpriteLightSet
{
	/// The global lights added together, linear.
	public Vector3 ambient;
	public int32 count;
	/// Directional and point lights that did not fit.
	public int32 dropped;
	public SpriteLight[SpriteLighting.MaxLights] lights;
}

/// The directions of a lit sprite in the world: along the picture's right (normal map red), up the picture (green,
/// the OpenGL convention) and out of the side the camera sees (blue).
struct SpriteFrame : IEquatable<SpriteFrame>
{
	public Vector3 tangent;
	public Vector3 bitangent;
	public Vector3 normal;

	public bool Equals(SpriteFrame other) => tangent == other.tangent && bitangent == other.bitangent && normal == other.normal;
	public static bool operator ==(SpriteFrame a, SpriteFrame b) => a.Equals(b);
}

/// 2D lighting for lit sprites (D8c): which lights a view uses, each sprite's normal map and frame, and the same
/// shading as fs_sprite_lit.sc for checks.
static class SpriteLighting
{
	/// Directional and point lights per view; fs_sprite_lit.sc has the same number.
	public const int MaxLights = 16;

	struct Candidate
	{
		public SpriteLight light;
		public bool directional;
		public float distance;
		public uint32 id;
	}

	/// A light's linear colour times its intensity, from its stored colour.
	public static Vector3 Linear(Color c, float scale) =>
		.(Math.Pow(Math.Max(c.r, 0), 2.2f) * scale, Math.Pow(Math.Max(c.g, 0), 2.2f) * scale, Math.Pow(Math.Max(c.b, 0), 2.2f) * scale);

	/// Where a spot light aims: the object's down axis, flattened onto the XY plane (down if it has none there).
	public static Vector2 SpotDirection(Transform transform)
	{
		let down = -transform.Up;
		let length = Math.Sqrt(down.x * down.x + down.y * down.y);
		return length > 1.0e-4f ? .(down.x / length, down.y / length) : .(0, -1);
	}

	static bool Finite(Vector3 v) => v.x.IsFinite && v.y.IsFinite && v.z.IsFinite;

	/// Gathers the scene's switched-on 2D lights for a camera. Global lights are summed; directional lights come first,
	/// then the point lights reaching into view, nearest the camera first; ties go to the lower object ID. A light with
	/// no positive finite intensity (or a point light with no range) gives nothing and takes no place. view, when
	/// given, leaves out the objects it hides.
	public static void Gather(Scene scene, CameraData camera, Frustum frustum, RenderView view, ref SpriteLightSet set)
	{
		set = default;
		let candidates = scope List<Candidate>();
		let globals = scope List<(uint32 id, Vector3 color)>();
		for (let light in scene.Components<Light2D>(.. scope .()))
		{
			let gameObject = light.GameObject;
			if (gameObject == null || gameObject.IsDestroyed || !gameObject.ActiveInHierarchy || !gameObject.InActiveWorld)
				continue;
			if (view != null && view.HidesHere(gameObject))
				continue;
			if (RenderView.HiddenObjects.Count > 0 && RenderView.HiddenObjects.Contains(gameObject.Id))
				continue;
			let data = light.Data;
			if (!data.intensity.IsFinite || data.intensity <= 0)
				continue;
			let color = Linear(data.color, data.intensity);
			if (!Finite(color))
				continue;
			if (data.type == .Global)
			{
				globals.Add((gameObject.Id, color));
				continue;
			}
			Candidate candidate = default;
			candidate.id = gameObject.Id;
			if (data.type == .Directional)
			{
				let toLight = -gameObject.Transform.Forward;
				if (!Finite(toLight))
					continue;
				candidate.directional = true;
				candidate.light.position = .(toLight.x, toLight.y, toLight.z, 0);
				candidate.light.color = .(color.x, color.y, color.z, 0);
			}
			else
			{
				let position = gameObject.Transform.Position;
				if (!data.range.IsFinite || data.range <= 0 || !Finite(position))
					continue;
				let reach = Vector3(data.range, data.range, data.range);
				var bounds = Bounds.Empty;
				bounds.Encapsulate(position - reach);
				bounds.Encapsulate(position + reach);
				if (!frustum.Intersects(bounds))
					continue;
				candidate.distance = (position - camera.position).Length;
				candidate.light.position = .(position.x, position.y, position.z, data.range);
				candidate.light.color = .(color.x, color.y, color.z, data.height.IsFinite ? Math.Max(data.height, 0) : 0);
				if (data.type == .Spot)
				{
					let aim = SpotDirection(gameObject.Transform);
					let outer = data.spotAngle.IsFinite ? Math.Clamp(data.spotAngle, 1, 360) : 60;
					let inner = data.innerSpotAngle.IsFinite ? Math.Clamp(data.innerSpotAngle, 0, outer) : 0;
					let edge = Math.Cos(outer * Math.PI_f / 360);
					// Kept apart so that equal angles give a hard edge rather than no cone.
					candidate.light.cone = .(aim.x, aim.y, edge, Math.Max(Math.Cos(inner * Math.PI_f / 360), edge + 1.0e-4f));
				}
			}
			candidates.Add(candidate);
		}
		// Added in ID order, so the sum is the same whatever order the scene stores them in.
		globals.Sort(scope (a, b) => a.id <=> b.id);
		for (let global in globals)
			set.ambient += global.color;
		candidates.Sort(scope (a, b) =>
			{
				if (a.directional != b.directional) return a.directional ? -1 : 1;
				if (!a.directional && a.distance != b.distance) return a.distance <=> b.distance;
				return a.id <=> b.id;
			});
		set.count = (int32)Math.Min(candidates.Count, MaxLights);
		set.dropped = (int32)candidates.Count - set.count;
		for (int i < set.count)
			set.lights[i] = candidates[i].light;
	}

	/// The normal map a lit sprite wears and how strong: its own Normal Map, else its material's (with the material's
	/// strength too). Empty: flat.
	public static void NormalMapOf(SpriteRendererData data, String path, out float strength)
	{
		path.Clear();
		strength = data.normalStrength;
		if (!data.normalMap.IsEmpty)
		{
			path.Append(StringView(data.normalMap));
			return;
		}
		if (data.material.IsEmpty)
			return;
		let material = Material.FindOrLoad(data.material);
		if (material == null || material.normalMap.IsEmpty)
			return;
		path.Append(material.normalMap);
		strength *= material.normalStrength;
	}

	/// A sprite's frame: the world directions of the picture's right and up (flips and negative scales turn them, as
	/// they turn the picture) and the plane's normal on the camera's side.
	public static SpriteFrame Frame(SpriteRendererData data, Matrix4 world, CameraData camera, Vector3 center)
	{
		var right = world.TransformDirection(.(1, 0, 0));
		var up = world.TransformDirection(.(0, 1, 0));
		let toCamera = camera.orthographic ? -camera.forward : camera.position - center;
		var normal = Vector3.Cross(right, up);
		SpriteFrame frame;
		frame.tangent = right.LengthSquared > 1.0e-20f ? right.Normalized : .(1, 0, 0);
		frame.bitangent = up.LengthSquared > 1.0e-20f ? up.Normalized : .(0, 1, 0);
		frame.normal = normal.LengthSquared > 1.0e-20f ? normal.Normalized : toCamera.Normalized;
		if (Vector3.Dot(frame.normal, toCamera) < 0)
			frame.normal = -frame.normal;
		if (data.flipX)
			frame.tangent = -frame.tangent;
		if (data.flipY)
			frame.bitangent = -frame.bitangent;
		return frame;
	}

	/// The linear light falling on a point of a lit sprite whose normal map reads `mapped` (canonical: +Y up the
	/// picture, strength already applied). The sprite's linear colour is multiplied by it. As fs_sprite_lit.sc.
	public static Vector3 Shade(in SpriteLightSet set, in SpriteFrame frame, Vector3 point, Vector3 mapped)
	{
		let normal = (frame.tangent * mapped.x + frame.bitangent * mapped.y + frame.normal * mapped.z).Normalized;
		var light = set.ambient;
		for (int i < set.count)
		{
			let source = set.lights[i];
			var toLight = Vector3(source.position.x, source.position.y, source.position.z);
			float fade = 1;
			if (source.position.w > 0)
			{
				toLight -= point;
				let part = toLight.Length / source.position.w;
				fade = Mathf.Clamp01(1 - part * part);
				fade *= fade;
				let cone = source.cone;
				let flat = Math.Sqrt(toLight.x * toLight.x + toLight.y * toLight.y);
				if (cone.w > cone.z && flat > 1.0e-6f)
				{
					let part2 = Mathf.Clamp01((-(toLight.x * cone.x + toLight.y * cone.y) / flat - cone.z) / (cone.w - cone.z));
					fade *= part2 * part2;
				}
				toLight += frame.normal * source.color.w;
			}
			if (toLight.LengthSquared <= 1.0e-12f)
				continue;
			toLight = toLight.Normalized;
			// A light behind the sprite's plane does not reach its front, however the map bends the normal.
			if (Vector3.Dot(frame.normal, toLight) <= 0)
				continue;
			let amount = Math.Max(Vector3.Dot(normal, toLight), 0) * fade;
			light += Vector3(source.color.x, source.color.y, source.color.z) * amount;
		}
		return light;
	}
}
