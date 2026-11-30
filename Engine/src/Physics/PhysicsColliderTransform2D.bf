using System;

namespace Tallow;

// Local primitive geometry, independent of body type, material and owner policy.
// This is preparation data, not an authored component or a serialized schema.
struct PhysicsColliderGeometry2D
{
	public PhysicsShape2D shape = .Box;
	public Vector2 center = .Zero;
	public Vector2 halfExtents = .(0.5f,0.5f);
	public float radius = 0.5f;
	/// Polygon/EdgeChain points relative to `center`, in object-local metres.
	public PhysicsPoints2D points = default;
	public this() { }
}

enum PhysicsColliderTransformError2D
{
	None, InvalidTransform, InvalidParent, UnsupportedFrame, UnsupportedScale, InvalidGeometry
}

/// D2 primitive shape preparation for the pending authored-body synchronizer.
/// Never writes Transform, creates a body, or changes physics ownership.
static class PhysicsColliderTransform2D
{
	// Relative basis error allowance for ordinary float TRS composition. A
	// frame outside this bound must not silently flatten into a different shape.
	const float Tolerance = 1.0e-5f;
	static bool Positive(float value) => value.IsFinite && value > 0;
	static bool Finite(Vector2 value) => value.x.IsFinite && value.y.IsFinite;
	static bool Axis(Vector3 axis, Vector3 expected, out float signedScale)
	{
		signedScale = 0;
		// Double intermediates keep finite small/large scales from disappearing
		// or overflowing merely while computing the length.
		let length = Math.Sqrt((double)axis.x*axis.x + (double)axis.y*axis.y + (double)axis.z*axis.z);
		if (!length.IsFinite || length <= 0 || length > float.MaxValue) return false;
		let unit = Vector3((float)(axis.x/length),(float)(axis.y/length),(float)(axis.z/length));
		let sign = Vector3.Dot(unit,expected) < 0 ? -1.0f : 1.0f;
		if ((unit - expected*sign).Length > Tolerance) return false;
		signedScale = (float)length * sign;
		return signedScale != 0;
	}

	/// Return the body's world XY pose and its scaled primitive/local offset.
	/// Motion and sensor are left at their descriptor defaults for the caller.
	/// Failure clears both outputs; even a valid rendering pose can have invalid
	/// collider geometry. Circles/capsules require uniform XY scale: this provider
	/// has no ellipse or elliptical-cap primitive. Reflections retain offset signs.
	public static PhysicsColliderTransformError2D Prepare(Transform transform, PhysicsColliderGeometry2D local,
		out PhysicsBodyDesc2D body, out Vector2 center)
	{
		let error = Prepare(transform,local,out body,out center,var localAngle);
		if (error != .None) return error;
		// Compatibility for callers that cannot yet pass collider-local rotation.
		if (Math.Abs(localAngle) > Tolerance)
		{
			body = default; center = .Zero; return .UnsupportedFrame;
		}
		return .None;
	}

	/// Full planar basis adapter, including reflected ancestors. Returned angle
	/// belongs to the collider, never the body or shared Transform. Offset remains
	/// in body-local axes, so localAngle must not rotate it a second time.
	public static PhysicsColliderTransformError2D Prepare(Transform transform, PhysicsColliderGeometry2D local,
		out PhysicsBodyDesc2D body, out Vector2 center, out float localAngle)
	{
		body = default; center = .Zero; localAngle = 0;
		let pointShape = PhysicsAuthoring2D.IsPointShape(local.shape);
		if (!Finite(local.center) || (int32)local.shape < 0 || (int32)local.shape > 4 ||
			(pointShape && !PhysicsAuthoring2D.ValidPoints(local.shape, local.points)) ||
			(local.shape == .Box && (!Finite(local.halfExtents) || local.halfExtents.x <= 0 || local.halfExtents.y <= 0)) ||
			((local.shape == .Circle || local.shape == .Capsule) && !Positive(local.radius)) ||
			(local.shape == .Capsule && (!local.halfExtents.y.IsFinite || local.halfExtents.y < 0)))
			return .InvalidGeometry;
		if (transform == null || transform.GameObject.IsDestroyed) return .InvalidTransform;
		// Transform's composed rotation cache can normalize a zero quaternion to
		// identity. Validate the authored source before consulting that cache.
		let authored = transform.LocalRotation;
		if (!authored.x.IsFinite || !authored.y.IsFinite || !authored.z.IsFinite || !authored.w.IsFinite ||
			(authored.x == 0 && authored.y == 0 && authored.z == 0 && authored.w == 0)) return .InvalidTransform;
		let error = PhysicsPoseMath.CaptureTransform(transform,false,0,var snapshot);
		if (error != .None) return error == .InvalidParent ? .InvalidParent : .InvalidTransform;
		let matrix = transform.LocalToWorld;
		for (int i < 16) if (!matrix.m[i].IsFinite) return .InvalidTransform;
		// Reject tilt and shear using the full matrix, including reflected
		// ancestors. Choose the sign nearest the body's right axis so aligned
		// root reflections keep zero local angle and their signed offsets.
		if (matrix.Right == Vector3.Zero || matrix.Up == Vector3.Zero || matrix.Forward == Vector3.Zero)
			return .InvalidTransform;
		let rotation = PhysicsPoseMath.PlanarRotation(snapshot.angle);
		let right = matrix.Right;
		let length = Math.Sqrt((double)right.x*right.x + (double)right.y*right.y + (double)right.z*right.z);
		if (!length.IsFinite || length <= 0 || length > float.MaxValue) return .UnsupportedFrame;
		var axis = Vector3((float)(right.x/length),(float)(right.y/length),(float)(right.z/length));
		if (Math.Abs(axis.z) > Tolerance) return .UnsupportedFrame;
		if (Vector3.Dot(axis,rotation*Vector3.Right) < 0) axis = -axis;
		let shapeAngle = Math.Atan2(axis.y,axis.x);
		let shapeRotation = PhysicsPoseMath.PlanarRotation(shapeAngle);
		float sx = 0, sy = 0, sz = 0;
		if (!Axis(matrix.Right,shapeRotation*Vector3.Right,out sx) ||
			!Axis(matrix.Up,shapeRotation*Vector3.Up,out sy) || !Axis(matrix.Forward,Vector3.Forward,out sz))
			return .UnsupportedFrame;
		let x = Math.Abs(sx), y = Math.Abs(sy);
		// Points take any XY scale exactly; only round primitives need it uniform.
		if ((local.shape == .Circle || local.shape == .Capsule) && Math.Abs(x-y)/Math.Max(x,y) > Tolerance)
			return .UnsupportedScale;
		var result = PhysicsBodyDesc2D();
		result.shape = local.shape;
		result.pose = .() { position = .(snapshot.input.position.x,snapshot.input.position.y), angle = snapshot.angle };
		let delta = matrix.Right*local.center.x + matrix.Up*local.center.y;
		let bodyDelta = PhysicsPoseMath.PlanarRotation(-snapshot.angle) * delta;
		let offset = Vector2(bodyDelta.x,bodyDelta.y);
		if (!Finite(offset)) return .InvalidGeometry;
		if (pointShape)
		{
			// matrix.Right/Up are the shape axes times the signed scales, so a
			// reflected frame mirrors the points rather than only resizing them.
			result.points.count = local.points.count;
			for (int i < local.points.count)
			{
				let p = Vector2(local.points.points[i].x*sx, local.points.points[i].y*sy);
				if (!Finite(p)) return .InvalidGeometry;
				result.points.points[i] = p;
			}
			if (!PhysicsAuthoring2D.ValidPoints(local.shape, result.points)) return .InvalidGeometry;
		}
		else if (local.shape == .Box)
		{
			result.halfExtents = .(local.halfExtents.x*x,local.halfExtents.y*y);
			if (!Positive(result.halfExtents.x) || !Positive(result.halfExtents.y)) return .InvalidGeometry;
		}
		else
		{
			result.radius = local.radius*Math.Max(x,y);
			if (!Positive(result.radius)) return .InvalidGeometry;
			if (local.shape == .Capsule)
			{
				result.halfExtents.y = local.halfExtents.y*y;
				if (!result.halfExtents.y.IsFinite || (local.halfExtents.y > 0 && result.halfExtents.y == 0)) return .InvalidGeometry;
			}
		}
		// Check offset translation too: a finite local offset can overflow when
		// rotated/added to a finite world position inside the provider.
		let worldCenter = rotation*Vector3(offset.x,offset.y,0) + snapshot.input.position;
		if (!worldCenter.x.IsFinite || !worldCenter.y.IsFinite) return .InvalidGeometry;
		// Wrap the relative angle to a bounded equivalent without changing the
		// shared angle (which may be continuous over many revolutions).
		let difference = shapeAngle - snapshot.angle;
		localAngle = Math.Atan2(Math.Sin(difference),Math.Cos(difference));
		body = result; center = offset;
		return .None;
	}
}
