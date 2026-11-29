using System;

namespace Tallow;

enum PhysicsJointCreationError2D
{
	None, ProviderUnavailable, DeferredWorld, InvalidEndpoint, SameEndpoint,
	NoDynamicEndpoint, InvalidSettings, ProviderFailure, RollbackFailed
}

/// Transactional provider creation for the pending authored synchronizer.
/// Does not resolve authored ObjectRefs, publish ECS state or decide pose owners.
static class PhysicsJointCreation2D
{
	/// Shared by creation and retained ownership. A follower/static pair cannot
	/// keep a constraint that the same effective motion would refuse to create.
	public static PhysicsJointCreationError2D ValidateEndpoints(Scene scene,
		PhysicsBodyReference2D a, PhysicsBodyReference2D b)
	{
		if (scene == null || scene.Physics2D == null) return .ProviderUnavailable;
		if (scene.World.IsDeferred) return .DeferredWorld;
		if (!scene.Bodies2D.TryResolve(a,?) || !scene.Bodies2D.TryResolve(b,?)) return .InvalidEndpoint;
		if (a.body == b.body) return .SameEndpoint;
		let statusA = scene.Physics2D.BodyStatus(a.body), statusB = scene.Physics2D.BodyStatus(b.body);
		if (statusA < 0 || statusB < 0) return .InvalidEndpoint;
		if (((statusA | statusB) & 4) == 0) return .NoDynamicEndpoint;
		return .None;
	}

	/// Both assignments must still belong to this scene/run. Effective provider
	/// motion, rather than saved body type, determines constraint availability.
	/// Normally failure clears joint. RollbackFailed instead returns the partial
	/// joint for caller-owned recovery; it must never be published as active.
	public static PhysicsJointCreationError2D Create(Scene scene,
		PhysicsBodyReference2D a, PhysicsBodyReference2D b, PhysicsPreparedJoint2D p,
		out uint32 joint)
	{
		joint = 0;
		let endpoints = ValidateEndpoints(scene,a,b);
		if (endpoints != .None) return endpoints;
		let world = scene.Physics2D;
		if ((int)p.kind < 0 || (int)p.kind > (int)PhysicsJointKind2D.Spring ||
			((p.kind != .Hinge && p.kind != .Slider) && (p.controls.limitEnabled != 0 || p.controls.motorEnabled != 0)))
			return .InvalidSettings;
		uint32 created;
		if (p.kind == .Fixed)
			created = world.CreateFixedJoint(a.body,b.body,p.frameA,p.frameB,p.collideConnected);
		else if (p.kind == .Slider)
			created = world.CreateSliderJoint(a.body,b.body,p.frameA.position,p.frameB.position,p.axisA,p.axisB,p.collideConnected);
		else
			created = world.CreateJoint(a.body,b.body,p.kind,p.frameA.position,p.frameB.position,p.distance,p.stiffness,p.damping,p.collideConnected);
		if (created == 0) return .ProviderFailure;
		if (p.kind == .Hinge || p.kind == .Slider)
		{
			let error = world.ConfigureJoint(created,p.controls);
			if (error != .None)
			{
				if (!world.DestroyJoint(created)) { joint = created; return .RollbackFailed; }
				return error == .InvalidSettings ? .InvalidSettings : .ProviderFailure;
			}
		}
		joint = created;
		return .None;
	}
}
