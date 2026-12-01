using System;
using System.Collections;

namespace Tallow;

/// Transient provider inputs, never serialized or attached as authored data.
/// Apply both combine rules after CreateConfiguredBody and before publication:
/// the provider's creation settings do not contain these rules.
struct PhysicsPreparedBody2D
{
	public PhysicsBodyDesc2D body;
	public PhysicsBodySettings2D settings;
	public Vector2 center;
	public float localAngle;
	public PhysicsMaterialCombine frictionCombine, restitutionCombine;
	/// The body object has no enabled Collider2D: shape, centre and material are unused.
	public bool hollow;
}

/// One additional collider of an authored compound body, already rebased into
/// the body's frame. Identity is the collider object's entity; it never reaches
/// the provider or a serialized document. Shape pose/motion are unused.
struct PhysicsPreparedCollider2D
{
	public Entity entity;
	public PhysicsBodyDesc2D shape;
	public Vector2 center;
	public float localAngle;
	public PhysicsColliderSettings2D settings;
	public PhysicsMaterialCombine frictionCombine, restitutionCombine;
}

/// Owns the prepared additional colliders of one compound body. The ownership
/// ledger takes ownership on successful creation/retention and frees it on
/// release or retirement; callers free it when creation is refused outright.
class PhysicsPreparedColliders2D
{
	public List<PhysicsPreparedCollider2D> items = new .() ~ delete _;
	public int Count => items.Count;
	public this() { }
}

/// Pure adapter for the pending ECS synchronizer. A successful preparation is
/// not body registration or pose authority. Caller resolves enabled state and
/// effective follower motion separately; saved motion is preserved here.
static class PhysicsBodyPreparation2D
{
	public static PhysicsAuthoringError2D Prepare(Transform transform, Rigidbody2DData body,
		Collider2DData collider, out PhysicsPreparedBody2D prepared)
	{
		prepared = default;
		let bodyError = PhysicsAuthoring2D.Validate(body);
		if (bodyError != .None) return bodyError;
		let colliderError = PhysicsAuthoring2D.Validate(collider);
		if (colliderError != .None) return colliderError;
		let geometry = PhysicsAuthoring2D.Geometry(collider);
		var result = PhysicsPreparedBody2D();
		let error = PhysicsColliderTransform2D.Prepare(transform,geometry,
			out result.body,out result.center,out result.localAngle);
		if (error != .None) return FrameError(error);
		ApplyBody(ref result,body);
		result.body.sensor = collider.isTrigger ? 1 : 0;
		result.settings.membership = collider.membership; result.settings.mask = collider.mask;
		result.settings.friction = collider.friction; result.settings.restitution = collider.bounciness;
		result.frictionCombine = collider.frictionCombine; result.restitutionCombine = collider.restitutionCombine;
		prepared = result;
		return .None;
	}

	/// The body of an object with both components, or a hollow one while it has no
	/// enabled Collider2D of its own.
	public static PhysicsAuthoringError2D PrepareObject(GameObject bodyObject, out PhysicsPreparedBody2D prepared)
	{
		let body = bodyObject.GetComponent<Rigidbody2D>();
		let collider = bodyObject.GetComponent<Collider2D>();
		if (collider && collider.enabled)
			return Prepare(bodyObject.Transform,body.Data,collider.Data,out prepared);
		prepared = default;
		let bodyError = PhysicsAuthoring2D.Validate(body.Data);
		if (bodyError != .None) return bodyError;
		var result = PhysicsPreparedBody2D();
		// The default box only supplies the planar pose and frame checks.
		let error = PhysicsColliderTransform2D.Prepare(bodyObject.Transform,PhysicsColliderGeometry2D(),
			out result.body,out result.center,out result.localAngle);
		if (error != .None) return FrameError(error);
		ApplyBody(ref result,body.Data);
		result.settings.membership = 1; result.settings.mask = uint32.MaxValue;
		result.settings.friction = 0.5f;
		result.hollow = true;
		prepared = result;
		return .None;
	}

	static PhysicsAuthoringError2D FrameError(PhysicsColliderTransformError2D error)
	{
		switch (error)
		{
		case .None: return .None;
		case .InvalidTransform: return .InvalidTransform;
		case .InvalidParent: return .InvalidParent;
		case .UnsupportedFrame: return .UnsupportedFrame;
		case .UnsupportedScale: return .UnsupportedScale;
		case .InvalidGeometry: return .InvalidGeometry;
		}
	}

	static void ApplyBody(ref PhysicsPreparedBody2D result, Rigidbody2DData body)
	{
		result.body.motion = body.bodyType;
		result.settings.mass = body.mass; result.settings.gravityScale = body.gravityScale;
		result.settings.linearDamping = body.linearDamping; result.settings.angularDamping = body.angularDamping;
		result.settings.allowSleep = body.allowSleeping ? 1 : 0;
		result.settings.continuous = body.continuousCollision ? 1 : 0;
		result.settings.freezeRotation = body.freezeRotation ? 1 : 0;
	}

	/// Prepare one additional collider on a descendant of the body object. The
	/// shape keeps its world-scaled dimensions; its centre and angle are rebased
	/// into the body's local frame from the collider object's world pose. No
	/// lookup, registration or pose write happens here.
	public static PhysicsAuthoringError2D PrepareCollider(Entity entity, PhysicsPreparedBody2D body,
		Transform colliderTransform, Collider2DData data, out PhysicsPreparedCollider2D prepared)
	{
		prepared = default;
		let error = PhysicsAuthoring2D.Validate(data);
		if (error != .None) return error;
		let geometry = PhysicsAuthoring2D.Geometry(data);
		PhysicsBodyDesc2D shape = default; Vector2 center; float localAngle;
		let frame = PhysicsColliderTransform2D.Prepare(colliderTransform,geometry,out shape,out center,out localAngle);
		if (frame != .None) return FrameError(frame);
		// shape.pose is the collider object's world pose; combine it with the
		// prepared local centre and angle, then express the result in body axes.
		let co = Math.Cos(shape.pose.angle), si = Math.Sin(shape.pose.angle);
		let worldX = shape.pose.position.x + co*center.x - si*center.y;
		let worldY = shape.pose.position.y + si*center.x + co*center.y;
		let bodyPose = body.body.pose;
		let dx = worldX - bodyPose.position.x, dy = worldY - bodyPose.position.y;
		let bco = Math.Cos(bodyPose.angle), bsi = Math.Sin(bodyPose.angle);
		let localX = bco*dx + bsi*dy;
		let localY = -bsi*dx + bco*dy;
		if (!localX.IsFinite || !localY.IsFinite) return .InvalidGeometry;
		let difference = shape.pose.angle + localAngle - bodyPose.angle;
		var result = PhysicsPreparedCollider2D();
		result.entity = entity;
		result.shape = shape; result.shape.pose = default; result.shape.motion = body.body.motion;
		result.shape.sensor = data.isTrigger ? 1 : 0;
		result.center = .(localX,localY);
		// Wrap to a bounded equivalent without changing the authored angle.
		result.localAngle = Math.Atan2(Math.Sin(difference),Math.Cos(difference));
		result.settings.mass = data.mass;
		result.settings.friction = data.friction;
		result.settings.restitution = data.bounciness;
		result.settings.membership = data.membership;
		result.settings.mask = data.mask;
		result.frictionCombine = data.frictionCombine;
		result.restitutionCombine = data.restitutionCombine;
		prepared = result;
		return .None;
	}

	/// Every enabled Collider2D on an active descendant of the body object, in
	/// deterministic object-id order. A nested Rigidbody2D ends the descent: that
	/// object and its descendants belong to their own body. Returns the first
	/// preparation error; the body must not be created from invalid authoring.
	public static PhysicsAuthoringError2D Gather(GameObject bodyObject, PhysicsPreparedBody2D body,
		List<PhysicsPreparedCollider2D> output)
	{
		output.Clear();
		let found = scope List<GameObject>();
		Members(bodyObject,found);
		for (let obj in found)
		{
			PhysicsPreparedCollider2D prepared = default;
			let error = PrepareCollider(obj.Entity,body,obj.Transform,obj.GetComponent<Collider2D>().Data,out prepared);
			if (error != .None) return error;
			output.Add(prepared);
		}
		return .None;
	}

	/// The generated composite: the additional collider objects of one body, in
	/// the deterministic order Gather prepares them. The editor draws and frames
	/// the same list the provider body is built from.
	public static void Members(GameObject bodyObject, List<GameObject> output)
	{
		output.Clear();
		if (bodyObject == null || bodyObject.IsDestroyed) return;
		Collect(bodyObject,output);
		output.Sort(scope (a,b) => a.Id <=> b.Id);
	}

	static void Collect(GameObject parent, List<GameObject> output)
	{
		for (let child in parent.Transform.Children)
		{
			let obj = child.GameObject;
			if (obj == null || obj.IsDestroyed || !obj.ActiveInHierarchy) continue;
			if (obj.HasComponent<Rigidbody2D>()) continue;
			let collider = obj.GetComponent<Collider2D>();
			if (collider && collider.enabled) output.Add(obj);
			Collect(obj,output);
		}
	}
}
