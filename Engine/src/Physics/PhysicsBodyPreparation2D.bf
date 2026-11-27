using System;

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
		PhysicsColliderGeometry2D geometry = .();
		geometry.shape = collider.shape; geometry.center = collider.center;
		geometry.halfExtents = collider.halfExtents; geometry.radius = collider.radius;
		var result = PhysicsPreparedBody2D();
		let error = PhysicsColliderTransform2D.Prepare(transform,geometry,
			out result.body,out result.center,out result.localAngle);
		switch (error)
		{
		case .None: break;
		case .InvalidTransform: return .InvalidTransform;
		case .InvalidParent: return .InvalidParent;
		case .UnsupportedFrame: return .UnsupportedFrame;
		case .UnsupportedScale: return .UnsupportedScale;
		case .InvalidGeometry: return .InvalidGeometry;
		}
		result.body.motion = body.bodyType;
		result.body.sensor = collider.isTrigger ? 1 : 0;
		result.settings.mass = body.mass; result.settings.gravityScale = body.gravityScale;
		result.settings.linearDamping = body.linearDamping; result.settings.angularDamping = body.angularDamping;
		result.settings.allowSleep = body.allowSleeping ? 1 : 0;
		result.settings.continuous = body.continuousCollision ? 1 : 0;
		result.settings.freezeRotation = body.freezeRotation ? 1 : 0;
		result.settings.membership = collider.membership; result.settings.mask = collider.mask;
		result.settings.friction = collider.friction; result.settings.restitution = collider.bounciness;
		result.frictionCombine = collider.frictionCombine; result.restitutionCombine = collider.restitutionCombine;
		prepared = result;
		return .None;
	}
}
