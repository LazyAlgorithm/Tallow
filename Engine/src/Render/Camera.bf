using System;
using System.Collections;
using Bgfx;

namespace Tallow;

/// Renders the scene from its Transform. The first enabled camera drives the Game view.
///
/// First-person games: objects on the Viewmodel Layer (the player's own arms and weapon, children of the camera) are
/// drawn in a pass of their own after the world, with their own field of view and a near clip close to the eye, over
/// whatever is in front of the camera, so a gun never pokes into a wall it is held against and keeps its shape however
/// wide the world's field of view is set. See tallowengine.com/docs/viewmodel.
///
/// A handle (ComponentHandle): its settings are CameraSettings' fields, in the object's entity.
[Component, HandleFields]
struct Camera : ComponentHandle<CameraSettings>
{
	/// Where the viewer is this frame: the game's camera, or in the editor the Scene view's while not playing. Lines and
	/// trails turn to face it.
	public static Vector3 ViewerPosition;

	// One warning is enough per run: a camera cannot change its own ortho/rotation compatibility silently.
	static bool sPixelPerfectWarned;
	// Nor can a picture smaller than the reference go unsaid.
	static bool sPixelScaleWarned;

	/// From the world to the camera's view.
	public Matrix4 ViewMatrix
	{
		get
		{
			let t = Transform;
			let position = t.Position;
			let rotation = t.Rotation;
			return Matrix4.LookAt(position, position + rotation * Vector3.Forward, rotation * Vector3.Up);
		}
	}

	/// Whether the camera's axes line up with the world's: the reference pixel grid only makes sense then.
	public bool AxisAligned
	{
		get
		{
			let q = Transform.Rotation.Normalized;
			return Math.Abs(q.x) < 1.0e-5f && Math.Abs(q.y) < 1.0e-5f && Math.Abs(q.z) < 1.0e-5f;
		}
	}

	/// A value put on the reference pixel grid: pixel edges are at whole multiples of 1/ppu, ties toward +infinity.
	public static float Quantize(float value, float pixelsPerUnit) => Math.Floor(value * pixelsPerUnit + 0.5f) / pixelsPerUnit;

	/// From the camera's view to the screen, for a picture of a width-to-height ratio.
	public Matrix4 GetProjection(float aspect)
	{
		let settings = Data;
		if (settings.orthographic)
		{
			let h = settings.orthographicSize;
			let w = h * aspect;
			return Matrix4.Ortho(-w, w, -h, h, settings.nearClip, settings.farClip, Gfx.HomogeneousDepth);
		}
		return Matrix4.Perspective(settings.fieldOfView, aspect, settings.nearClip, settings.farClip, Gfx.HomogeneousDepth);
	}

	/// Everything a RenderView needs to draw from this camera, into a picture of `width` x `height` pixels: a
	/// pixel-perfect camera uses the size to pick the whole-number scale it is presented at.
	public CameraData GetCameraData(int32 width, int32 height)
	{
		return GetCameraData(height > 0 ? (float)width / height : 16.0f / 9.0f, width, height);
	}

	/// Camera data for its viewport within the render target.
	public CameraData GetViewportCameraData(int32 width, int32 height)
	{
		int32 x, y, viewportWidth, viewportHeight;
		CameraData.ViewportPixels(viewport, width, height, out x, out y, out viewportWidth, out viewportHeight);
		return GetCameraData(viewportWidth, viewportHeight);
	}

	/// Everything a RenderView needs to draw from this camera, for a picture of a width-to-height ratio. Without a
	/// pixel size a pixel-perfect camera draws at normal resolution (its sprites still snap to the reference grid).
	public CameraData GetCameraData(float aspect) => GetCameraData(aspect, 0, 0);

	CameraData GetCameraData(float aspect, int32 width, int32 height)
	{
		let settings = Data;
		let requested = settings.pixelPerfect;
		let supported = requested && settings.orthographic && AxisAligned;
		var position = Transform.Position;
		if (supported && settings.referencePixelsPerUnit > 0)
		{
			// Render-only: the camera rides the reference pixel grid; the Transform keeps its authored pose.
			position.x = Quantize(position.x, settings.referencePixelsPerUnit);
			position.y = Quantize(position.y, settings.referencePixelsPerUnit);
		}
		else if (requested && !sPixelPerfectWarned)
		{
			sPixelPerfectWarned = true;
			Log.Warning(scope $"Camera '{GameObject.Name}' is set to pixel-perfect but is not an axis-aligned orthographic camera; drawing it normally.");
		}
		CameraData data = .();
		data.view = Matrix4.LookAt(position, position + Transform.Rotation * Vector3.Forward, Transform.Rotation * Vector3.Up);
		data.projection = GetProjection(aspect);
		data.position = position;
		data.forward = Transform.Forward;
		data.near = settings.nearClip;
		data.far = settings.farClip;
		data.fieldOfView = settings.fieldOfView;
		data.aspect = aspect;
		data.orthographic = settings.orthographic;
		data.orthographicSize = settings.orthographicSize;
		data.hasViewmodel = settings.viewmodelLayer >= 0 && !settings.orthographic;
		data.viewmodelLayer = settings.viewmodelLayer;
		data.viewmodelCastsShadows = settings.viewmodelCastsShadows;
		data.occlusionCulling = settings.occlusionCulling;
		data.viewmodelProjection = Matrix4.Perspective(settings.viewmodelFieldOfView, aspect, Math.Max(settings.viewmodelNearClip, 0.001f), 50.0f, Gfx.HomogeneousDepth);
		data.renderMask = settings.renderMask;
		data.priority = settings.priority;
		data.viewport = settings.viewport;
		data.clear = settings.clear;
		data.backgroundColor = settings.backgroundColor;
		data.pixelPerfect = supported;
		data.pixelPerfectIncompatible = requested && !supported;
		data.referencePixelsPerUnit = settings.referencePixelsPerUnit;
		data.referenceWidth = settings.referenceWidth;
		data.referenceHeight = settings.referenceHeight;
		// Presented at a whole-number scale of the reference picture, letterboxed: the projection squeezes the
		// reference box into the middle of the viewport so a texel is exactly `scale` pixels either way. The
		// picture outside the box stays the scene's clear colour. 2D scenes normally keep post effects off; those
		// still run over the bars.
		if (supported && settings.referencePixelsPerUnit > 0 && settings.referenceWidth > 0 && settings.referenceHeight > 0 && width > 0 && height > 0)
		{
			let scale = Math.Min(width / settings.referenceWidth, height / settings.referenceHeight);
			if (scale < 1)
			{
				if (!sPixelScaleWarned)
				{
					sPixelScaleWarned = true;
					Log.Warning(scope $"Camera '{GameObject.Name}' is set to pixel-perfect but the picture is smaller than its {settings.referenceWidth}x{settings.referenceHeight} reference; drawing it at normal resolution.");
				}
			}
			else
			{
				let halfWidth = (float)settings.referenceWidth / (2 * settings.referencePixelsPerUnit);
				let halfHeight = (float)settings.referenceHeight / (2 * settings.referencePixelsPerUnit);
				var projection = Matrix4.Ortho(-halfWidth, halfWidth, -halfHeight, halfHeight, settings.nearClip, settings.farClip, Gfx.HomogeneousDepth);
				projection.m[0] *= (float)(scale * settings.referenceWidth) / width;
				projection.m[5] *= (float)(scale * settings.referenceHeight) / height;
				data.projection = projection;
				data.aspect = (float)settings.referenceWidth / settings.referenceHeight;
				data.letterbox = true;
				data.referenceScale = scale;
			}
		}
		return data;
	}

	static void DrawGizmos(GameObject gameObject, bool selected)
	{
		if (!selected)
			return;
		let camera = gameObject.GetComponent<Camera>();
		let data = camera.GetCameraData(16.0f / 9.0f);
		var shortened = data;
		shortened.far = Math.Min(camera.farClip, 8.0f);
		shortened.projection = camera.orthographic ? data.projection : Matrix4.Perspective(camera.fieldOfView, data.aspect, camera.nearClip, shortened.far, Gfx.HomogeneousDepth);
		Gizmos.Lines.Frustum((shortened.projection * shortened.view).Inverse, .(0.9f, 0.9f, 0.9f, 1));
		// The viewmodel's own view, out to an arm's length, in amber: what is on the viewmodel layer and inside it
		// is what the player sees of their arms and weapon.
		if (camera.viewmodelLayer >= 0 && !camera.orthographic)
		{
			let reach = Matrix4.Perspective(camera.viewmodelFieldOfView, data.aspect, Math.Max(camera.viewmodelNearClip, 0.001f), 1.0f, Gfx.HomogeneousDepth);
			Gizmos.Lines.Frustum((reach * data.view).Inverse, .(1, 0.7f, 0.2f, 1));
		}
	}
}

/// A Camera's settings.
[Component, HandleData]
struct CameraSettings
{
	/// How much the camera sees from top to bottom, in degrees.
	[Range(10, 120)]
	public float fieldOfView = 60.0f;
	/// The nearest distance drawn, in metres. Too small makes far things flicker against each other.
	public float nearClip = 0.1f;
	/// The farthest distance drawn, in metres.
	public float farClip = 1000.0f;
	/// Draws without perspective: far things are as big as near ones (maps, 2D games).
	public bool orthographic = false;
	/// For an orthographic camera: half the height it sees, in metres.
	public float orthographicSize = 5.0f;

	/// The layer (Project Settings) whose objects are drawn as the viewmodel: after the world, over it. None: no
	/// viewmodel pass, and every layer is drawn with the world as usual.
	[Layer]
	public int32 viewmodelLayer = -1;
	/// The viewmodel's own field of view, so the arms and weapon look the same at any world field of view.
	[Range(10, 120)]
	public float viewmodelFieldOfView = 55.0f;
	/// How close to the eye the viewmodel may come before it is cut off.
	public float viewmodelNearClip = 0.01f;
	/// Whether the viewmodel casts shadows onto the world (usually not: a shadow of a gun held up to the eye looks
	/// wrong from the outside, and other players see a full body anyway). It always receives the world's shadows.
	public bool viewmodelCastsShadows = false;
	/// Skips drawing what is wholly hidden behind big solid things (walls, buildings, hills): worth it in towns and
	/// indoors, where much of the scene is behind walls. See tallowengine.com/docs/occlusion-culling.
	public bool occlusionCulling = false;

	/// What this camera draws: solid meshes, 2D sprites, or both. Rendering only; components stay in the Inspector
	/// and in queries whichever is chosen.
	public CameraRenderMask renderMask = .Both;
	/// Draw order: cameras draw from the lowest priority to the highest, and a higher one draws over the lower ones
	/// (equal priorities: newest object first, so the oldest camera draws on top).
	public int32 priority = 0;
	/// The part of the window this camera draws into, in 0..1 from the top left: x, y, width, height. The rest of the
	/// window is left as it was (the game clears it black first).
	public Vector4 viewport = .(0, 0, 1, 1);
	/// What this camera clears in its viewport before drawing. An overlay camera keeps the picture of the cameras
	/// below it and clears only the depth (or nothing). The bottom camera (nothing below it) always clears both.
	public CameraClearMode clear = .ColorAndDepth;
	/// The colour behind everything where no sky is drawn: pixel-perfect (its letterbox bars too) and Sprites-only
	/// cameras. Alpha is ignored.
	public Color backgroundColor = .(0, 0, 0, 1);
	/// Draws 2D at a reference resolution: sprites snap to that pixel grid, and (D4c2) presentation stays crisp at
	/// whole-number scales. Needs an axis-aligned orthographic camera; otherwise it is ignored with a warning.
	public bool pixelPerfect = false;
	/// The pixel-perfect reference picture's width, in pixels.
	[Range(1, 4096)]
	public int32 referenceWidth = 320;
	/// The pixel-perfect reference picture's height, in pixels.
	[Range(1, 4096)]
	public int32 referenceHeight = 180;
	/// Reference texels per world unit: the grid sprites snap to in pixel-perfect mode.
	[Range(1, 1000)]
	public float referencePixelsPerUnit = 100;

	public this() { }
}

/// Which renderer types a camera draws.
public enum CameraRenderMask
{
	/// Only MeshRenderers and the effects that go with them.
	Meshes = 1,
	/// Only SpriteRenderers.
	Sprites = 2,
	/// Both (the legacy default).
	Both = 3
}

/// What a camera clears in its viewport before it draws (Camera.clear).
public enum CameraClearMode
{
	/// Clears the colour and the depth: an opaque base picture.
	ColorAndDepth = 0,
	/// Keeps the colour of the cameras below (an overlay) and clears the depth, so its sprites draw over theirs.
	DepthOnly = 1,
	/// Keeps the colour and the depth of the cameras below.
	None = 2
}

/// Everything the renderer needs to know about a viewpoint.
struct CameraData
{
	/// From the world to the camera's view.
	public Matrix4 view;
	/// From the camera's view to the screen.
	public Matrix4 projection;
	/// Where the camera is, in the world.
	public Vector3 position;
	/// Which way the camera faces, in the world.
	public Vector3 forward;
	/// The nearest distance drawn.
	public float near;
	/// The farthest distance drawn.
	public float far;
	/// The view's height, in degrees.
	public float fieldOfView;
	/// The picture's width over its height.
	public float aspect;
	/// Whether the view has no perspective.
	public bool orthographic;
	/// For an orthographic view: half its height, in metres.
	public float orthographicSize;
	/// A viewmodel pass (Camera.viewmodelLayer): objects on viewmodelLayer are drawn after the world with their own
	/// projection, over it. False (the default, as for the editor's own camera) draws every layer with the world.
	public bool hasViewmodel;
	/// Leave out what is hidden behind big solid things (Camera.occlusionCulling).
	public bool occlusionCulling;
	/// The layer drawn as the viewmodel, when hasViewmodel is set.
	public int32 viewmodelLayer;
	/// Whether the viewmodel casts shadows into the world.
	public bool viewmodelCastsShadows;
	/// The viewmodel's own projection, with its field of view and near clip.
	public Matrix4 viewmodelProjection;
	/// What the view draws (Camera.renderMask). A default-constructed CameraData counts as Both, for the editor's
	/// own views, which have no camera settings behind them.
	public CameraRenderMask renderMask;
	/// Whether the view is pixel-perfect: Camera.pixelPerfect on an axis-aligned orthographic camera.
	public bool pixelPerfect;
	/// Whether pixel-perfect was asked for but the camera is tilted or perspective: it draws normally.
	public bool pixelPerfectIncompatible;
	/// Reference texels per world unit, the grid sprites snap to.
	public float referencePixelsPerUnit;
	/// The reference picture's size in pixels (0 when the camera has none of its own, as the editor's views).
	public int32 referenceWidth;
	public int32 referenceHeight;
	/// Whether the view is presented letterboxed at a whole-number scale of the reference picture.
	public bool letterbox;
	/// That whole-number scale (0: drawn at normal resolution).
	public int32 referenceScale;
	/// Draw order: cameras draw from the lowest priority to the highest.
	public int32 priority;
	/// Where in the window this camera draws, in 0..1 from the top left: x, y, width, height. A default-built
	/// CameraData draws the whole window.
	public Vector4 viewport;
	/// What this camera clears in its viewport before drawing.
	public CameraClearMode clear;
	/// Camera.backgroundColor; black for a default-built CameraData (the editor's own views).
	public Color backgroundColor;

	/// Whether the view draws meshes (and the effects that go with them).
	public bool SeesMeshes => renderMask != .Sprites;
	/// Whether the view draws 2D sprites.
	public bool SeesSprites => renderMask != .Meshes;
	/// Whether the camera keeps the picture of the cameras below it instead of clearing its colour (an overlay).
	public bool Overlay => clear != .ColorAndDepth;
	/// What this camera's scene pass clears in its viewport.
	public uint16 ClearFlags => clear == .ColorAndDepth ? (Gfx.ClearColor | Gfx.ClearDepth) : clear == .DepthOnly ? Gfx.ClearDepth : (uint16)0;

	/// This camera's viewport in pixels of a `width` x `height` picture, clamped to it. A default-built CameraData
	/// (a zero viewport) draws the whole picture.
	public void ViewportPixels(int32 width, int32 height, out int32 x, out int32 y, out int32 viewportWidth, out int32 viewportHeight)
	{
		ViewportPixels(viewport, width, height, out x, out y, out viewportWidth, out viewportHeight);
	}

	/// A viewport (x, y, width, height in 0..1 from the top left) in pixels, clamped to the picture.
	public static void ViewportPixels(Vector4 viewport, int32 width, int32 height, out int32 x, out int32 y, out int32 viewportWidth, out int32 viewportHeight)
	{
		var vp = viewport;
		if (vp.z <= 0 || vp.w <= 0)
			vp = .(0, 0, 1, 1);
		x = Math.Clamp((int32)(vp.x * width + 0.5f), 0, Math.Max(width - 1, 0));
		y = Math.Clamp((int32)(vp.y * height + 0.5f), 0, Math.Max(height - 1, 0));
		viewportWidth = Math.Clamp((int32)(vp.z * width + 0.5f), 1, Math.Max(width - x, 1));
		viewportHeight = Math.Clamp((int32)(vp.w * height + 0.5f), 1, Math.Max(height - y, 1));
	}

	/// Where a point of the world appears in the viewport, in 0..1 coordinates from the top left (z: its depth,
	/// above 1 or below the near plane when it is behind the camera).
	public Vector3 WorldToViewportPoint(Vector3 point)
	{
		let clip = (projection * view).Project(point);
		return .((clip.x + 1) * 0.5f, (1 - clip.y) * 0.5f, clip.z);
	}

	/// Ray through a viewport point given in 0..1 coordinates, origin at the top left.
	public Ray ViewportPointToRay(float u, float v)
	{
		let invViewProj = (projection * view).Inverse;
		let x = u * 2.0f - 1.0f;
		let y = 1.0f - v * 2.0f;
		let nearPoint = invViewProj.Project(.(x, y, Gfx.HomogeneousDepth ? -1.0f : 0.0f));
		let farPoint = invViewProj.Project(.(x, y, 1.0f));
		return .(nearPoint, (farPoint - nearPoint).Normalized);
	}
}
