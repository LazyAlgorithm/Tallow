using System;

namespace Tallow;

// Internal preparation for D2's shared-pose coordinator. These values do not
// install a Transform writer, change body motion types or serialize runtime state.
enum PhysicsPosePolicy { Auto, Transform, Physics2D, Physics3D }
enum PhysicsPoseSource { Transform, Physics2D, Physics3D }
enum PhysicsPoseError { None, InvalidPolicy, OwnerUnavailable, InvalidPose, InvalidAngle, InvalidParent }

struct PhysicsPose
{
	public Vector3 position;
	public Quaternion rotation;
	public Vector3 localScale;
}

/// Immutable tick-start world pose and its planar decomposition. Angles are
/// backend radians; conversion to public component degrees belongs at the API.
struct PhysicsPoseSnapshot
{
	public PhysicsPose input;
	public Quaternion residual;
	public float angle;
}

static class PhysicsPoseMath
{
	// Matrix4.Inverse returns identity for a singular matrix. Physics must not
	// mistake that fallback for a usable parent frame. Check both products' linear
	// parts as well as finiteness (translation cancellation is scale dependent).
	static bool ParentFrame(Transform transform, out Matrix4 inverse)
	{
		inverse = .Identity;
		let parent = transform.Parent;
		if (parent == null) return true;
		// Rotation caches normalize composed quaternions and can conceal a
		// zero ancestor quaternion by returning identity. Validate source data.
		for (var node = parent; node != null; node = node.Parent)
			if (!Normalize(node.LocalRotation,var localRotation)) return false;
		if (!Normalize(parent.Rotation,var parentRotation)) return false;
		let frame = parent.LocalToWorld;
		inverse = frame.Inverse;
		for (int i < 16)
			if (!frame.m[i].IsFinite || !inverse.m[i].IsFinite) return false;
		let left = frame * inverse, right = inverse * frame;
		for (int c < 3) for (int r < 3)
		{
			let expected = c == r ? 1.0f : 0.0f;
			if (!left.m[c*4+r].IsFinite || !right.m[c*4+r].IsFinite ||
				Math.Abs(left.m[c*4+r]-expected) > 1.0e-3f ||
				Math.Abs(right.m[c*4+r]-expected) > 1.0e-3f) return false;
		}
		return true;
	}

	/// Main-thread Transform adapter for the pending coordinator. Reject an
	/// unusable parent before capture; do not flatten or repair the hierarchy.
	public static PhysicsPoseError CaptureTransform(Transform transform, bool hasPriorAngle, float priorAngle,
		out PhysicsPoseSnapshot snapshot)
	{
		snapshot = default;
		if (transform == null || transform.GameObject.IsDestroyed) return .InvalidPose;
		if (!ParentFrame(transform,var inverse)) return .InvalidParent;
		return Capture(.() { position = transform.Position, rotation = transform.Rotation,
			localScale = transform.LocalScale },hasPriorAngle,priorAngle,out snapshot);
	}

	/// Publish one selected world pose through the shared Transform setter.
	/// Preflight both local channels so errors leave both untouched. Scale is
	/// author-owned. This adapter does not arbitrate writers or queue late edits.
	public static PhysicsPoseError CommitTransform(Transform transform, PhysicsPose pose)
	{
		if (transform == null || transform.GameObject.IsDestroyed) return .InvalidPose;
		Quaternion rotation = .Identity;
		if (!Finite(pose.position) || !Normalize(pose.rotation,out rotation)) return .InvalidPose;
		if (!ParentFrame(transform,var inverse)) return .InvalidParent;
		if (!Finite(inverse.TransformPoint(pose.position))) return .InvalidParent;
		if (let parent = transform.Parent)
		{
			// Match Transform.Rotation's actual conversion, including normalization.
			let local = (parent.Rotation.Conjugate * rotation).Normalized;
			if (!Normalize(local,var normalized)) return .InvalidParent;
			Normalize(parent.Rotation,var parentRotation);
			if (Math.Abs(Quaternion.Dot((parentRotation * normalized).Normalized,rotation)) < 1.0f-1.0e-5f)
				return .InvalidParent;
		}
		transform.SetPositionAndRotation(pose.position,rotation);
		return .None;
	}

	/// Eligibility means an enabled component on an active object, independently
	/// of successful backend registration. A missing provider must freeze the
	/// selected owner, never silently give the other solver authority.
	public static PhysicsPoseError Resolve(PhysicsPosePolicy policy, bool eligible2D, bool eligible3D,
		bool ready2D, bool ready3D, out PhysicsPoseSource source)
	{
		source = .Transform;
		switch (policy)
		{
		case .Auto: source = eligible3D ? .Physics3D : eligible2D ? .Physics2D : .Transform;
		case .Transform: source = .Transform;
		case .Physics2D: source = .Physics2D;
		case .Physics3D: source = .Physics3D;
		default: return .InvalidPolicy;
		}
		if (source == .Physics2D && (!eligible2D || !ready2D) ||
			source == .Physics3D && (!eligible3D || !ready3D))
			return .OwnerUnavailable;
		return .None;
	}

	public static bool Follows(PhysicsPoseSource source, bool planar) =>
		planar ? source != .Physics2D : source != .Physics3D;

	static bool Finite(Vector3 value) => value.x.IsFinite && value.y.IsFinite && value.z.IsFinite;

	static bool Normalize(Quaternion value, out Quaternion result)
	{
		result = .Identity;
		if (!value.x.IsFinite || !value.y.IsFinite || !value.z.IsFinite || !value.w.IsFinite)
			return false;
		// Scale before squaring: large finite authored quaternions must not
		// overflow into an apparently valid zero quaternion after normalization.
		let largest = Math.Max(Math.Max(Math.Abs(value.x), Math.Abs(value.y)), Math.Max(Math.Abs(value.z), Math.Abs(value.w)));
		if (largest == 0) return false;
		result = Quaternion(value.x / largest, value.y / largest, value.z / largest, value.w / largest).Normalized;
		return true;
	}

	/// A positive planar angle turns +X toward +Y, matching the pinned backend.
	public static Quaternion PlanarRotation(float radians) => .(0, 0, Math.Sin(radians * 0.5f), Math.Cos(radians * 0.5f));

	public static PhysicsPoseError Capture(PhysicsPose input, bool hasPriorAngle, float priorAngle,
		out PhysicsPoseSnapshot snapshot)
	{
		snapshot = default;
		var input;
		Quaternion rotation = .Identity;
		if (!Finite(input.position) || !Finite(input.localScale) || !Normalize(input.rotation, out rotation))
			return .InvalidPose;
		if (hasPriorAngle && !priorAngle.IsFinite) return .InvalidAngle;
		var angle = hasPriorAngle ? priorAngle : 0;
		let twistNorm = Math.Sqrt(rotation.z * rotation.z + rotation.w * rotation.w);
		if (twistNorm >= 1.0e-6f)
		{
			// Atan2 is invariant under normalizing the twist. Use double for
			// unwrapping so q and -q choose the same nearest representative.
			let raw = 2.0 * Math.Atan2((double)rotation.z, (double)rotation.w);
			let turn = 2.0 * Math.PI_d;
			angle = (float)(raw + turn * Math.Floor(((double)angle - raw) / turn + 0.5));
		}
		input.rotation = rotation;
		var residual = (rotation * PlanarRotation(angle).Conjugate).Normalized;
		// Rounding is not tilt: left in, it would differ between machines that ran the same ticks.
		if (Math.Abs(residual.x) < 1.0e-6f && Math.Abs(residual.y) < 1.0e-6f && Math.Abs(residual.z) < 1.0e-6f)
			residual = .Identity;
		snapshot = .() { input = input, angle = angle, residual = residual };
		return .None;
	}

	/// Select entire shared pose channels before publication. The caller must
	/// reject a failed resolution/readback first; this function never writes a
	/// Transform or a provider, and cannot transfer authority to a follower.
	public static PhysicsPoseError Merge(PhysicsPoseSnapshot snapshot, PhysicsPoseSource source,
		PhysicsPose2D planar, PhysicsPose spatial, out PhysicsPose result)
	{
		result = snapshot.input;
		switch (source)
		{
		case .Transform: return .None;
		case .Physics2D:
			if (!planar.position.x.IsFinite || !planar.position.y.IsFinite) return .InvalidPose;
			if (!planar.angle.IsFinite) return .InvalidAngle;
			result.position = .(planar.position.x, planar.position.y, snapshot.input.position.z);
			result.rotation = (snapshot.residual * PlanarRotation(planar.angle)).Normalized;
		case .Physics3D:
			Quaternion rotation = .Identity;
			if (!Finite(spatial.position) || !Normalize(spatial.rotation, out rotation)) return .InvalidPose;
			result.position = spatial.position;
			result.rotation = rotation;
		default: return .InvalidPolicy;
		}
		return .None;
	}
}
