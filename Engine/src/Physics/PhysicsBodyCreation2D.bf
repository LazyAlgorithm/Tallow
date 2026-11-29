using System;

namespace Tallow;

enum PhysicsBodyCreationError2D
{
	None, ProviderUnavailable, DeferredWorld, InvalidObject, ObjectAlreadyBound,
	InvalidMotion, ProviderFailure, BindingFailure, RollbackFailed
}

/// Provider creation and assignment transaction for the pending synchronizer.
/// Caller chooses effective motion; saved settings and Transform are untouched.
static class PhysicsBodyCreation2D
{
	/// Success returns the complete assignment for caller-owned teardown. Failure
	/// clears both outputs, except RollbackFailed retains the unbound partial body
	/// for recovery. It must never be published as an active authored body.
	public static PhysicsBodyCreationError2D Create(Scene scene, GameObject gameObject,
		PhysicsPreparedBody2D p, PhysicsMotion effectiveMotion,
		out PhysicsBodyReference2D reference, out uint32 recoveryBody)
	{
		reference = default; recoveryBody = 0;
		if (scene == null || scene.Physics2D == null) return .ProviderUnavailable;
		if (scene.World.IsDeferred) return .DeferredWorld;
		if (gameObject == null || gameObject.Scene != scene || gameObject.IsDestroyed ||
			!scene.World.IsAlive(gameObject.Entity)) return .InvalidObject;
		let link = scene.World.Get<ObjectLink>(gameObject.Entity);
		if (link == null || link.gameObject != gameObject) return .InvalidObject;
		if (scene.World.Has<PhysicsBodyBinding2D>(gameObject.Entity)) return .ObjectAlreadyBound;
		if (effectiveMotion != .Static && effectiveMotion != .Dynamic && effectiveMotion != .Kinematic) return .InvalidMotion;
		var desc = p.body; desc.motion = effectiveMotion;
		let world = scene.Physics2D;
		let created = world.CreateConfiguredBody(desc,p.center,p.settings,p.localAngle);
		if (created == 0) return .ProviderFailure;
		PhysicsBodyCreationError2D error = .ProviderFailure;
		if (world.SetFrictionCombine(created,p.frictionCombine) && world.SetRestitutionCombine(created,p.restitutionCombine))
		{
			if (scene.Bodies2D.Bind(gameObject,created,out reference) == .None) return .None;
			error = .BindingFailure;
		}
		reference = default;
		if (!world.DestroyBody(created)) { recoveryBody = created; return .RollbackFailed; }
		return error;
	}
}
