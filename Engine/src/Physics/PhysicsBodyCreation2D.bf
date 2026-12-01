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
		out PhysicsBodyReference2D reference, out uint32 recoveryBody) =>
		Create(scene,gameObject,p,null,effectiveMotion,out reference,out recoveryBody);

	/// Additional colliders are added and configured before publication. Any
	/// failure rolls the whole body back, as for the creation collider. Ownership of
	/// `colliders` stays with the caller, which also owns teardown on success.
	public static PhysicsBodyCreationError2D Create(Scene scene, GameObject gameObject,
		PhysicsPreparedBody2D p, PhysicsPreparedColliders2D colliders, PhysicsMotion effectiveMotion,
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
		let created = p.hollow ? world.CreateEmptyBody(desc,p.settings) : PhysicsAuthoring2D.IsPointShape(desc.shape) ?
			world.CreateConfiguredPolygonBody(desc,p.center,p.settings,p.localAngle) :
			world.CreateConfiguredBody(desc,p.center,p.settings,p.localAngle);
		if (created == 0) return .ProviderFailure;
		PhysicsBodyCreationError2D error = .ProviderFailure;
		if (world.SetFrictionCombine(created,p.frictionCombine) && world.SetRestitutionCombine(created,p.restitutionCombine) &&
			ConfigureColliders(world,created,colliders))
		{
			if (scene.Bodies2D.Bind(gameObject,created,out reference) == .None) return .None;
			error = .BindingFailure;
		}
		reference = default;
		if (!world.DestroyBody(created)) { recoveryBody = created; return .RollbackFailed; }
		return error;
	}

	/// Add every additional collider and apply its combine rules. Creation
	/// settings already carry mass/material/filter/sensor; combine rules do not.
	static bool ConfigureColliders(PhysicsWorld2D world, uint32 body, PhysicsPreparedColliders2D colliders)
	{
		if (colliders == null) return true;
		for (let c in colliders.items)
		{
			let index = PhysicsAuthoring2D.IsPointShape(c.shape.shape) ?
				world.AddPolygonCollider(body,c.shape,c.center,c.settings,c.localAngle) :
				world.AddCollider(body,c.shape,c.center,c.settings,c.localAngle);
			if (index <= 0 || !world.SetColliderFrictionCombine(body,(uint32)index,c.frictionCombine) ||
				!world.SetColliderRestitutionCombine(body,(uint32)index,c.restitutionCombine)) return false;
		}
		return true;
	}
}
