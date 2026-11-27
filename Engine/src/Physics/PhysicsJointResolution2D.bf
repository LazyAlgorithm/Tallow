using System;

namespace Tallow;

enum PhysicsJointResolutionError2D
{
	None, NotPlaying, DeferredWorld, InvalidOwner, DisabledJoint,
	InvalidEndpoint, SameEndpoint, DisabledEndpoint, MissingBodyAssignment, InvalidSettings
}

/// A current authored snapshot, not an owned joint or a persistent reference.
/// Resolve immediately before creation; creation revalidates assignment scopes.
struct PhysicsResolvedJoint2D
{
	public PhysicsBodyReference2D a, b;
	public PhysicsPreparedJoint2D prepared;
}

static class PhysicsJointResolution2D
{
	static bool Live(Scene scene, GameObject obj) => obj != null && obj.Scene == scene &&
		!obj.IsDestroyed && scene.World.IsAlive(obj.Entity);

	static bool Enabled(GameObject obj)
	{
		let body = obj.GetComponent<Rigidbody2D>(); let collider = obj.GetComponent<Collider2D>();
		return obj.ActiveInHierarchy && body && collider && body.enabled && collider.enabled;
	}

	static bool Assignment(Scene scene, GameObject obj, out PhysicsBodyReference2D reference)
	{
		reference = default;
		let binding = scene.World.Get<PhysicsBodyBinding2D>(obj.Entity);
		if (binding == null) return false;
		Entity entity = .Null;
		if (!scene.Bodies2D.TryResolve(binding.reference,out entity) || entity.id != obj.Entity.id) return false;
		reference = binding.reference;
		return true;
	}

	/// Reads the owning scene, never Scene.Active. Unset/missing references do
	/// not imply a world anchor or a 3D body. No native/ECS mutation or pose write.
	/// Effective-motion constraints remain the creation transaction's decision.
	public static PhysicsJointResolutionError2D Resolve(Scene scene, GameObject owner,
		out PhysicsResolvedJoint2D resolved, out PhysicsAuthoringError2D settingsError)
	{
		resolved = default; settingsError = .None;
		if (scene == null || !scene.IsPlaying || scene.Physics2D == null) return .NotPlaying;
		if (scene.World.IsDeferred) return .DeferredWorld;
		if (!Live(scene,owner)) return .InvalidOwner;
		let joint = owner.GetComponent<Joint2D>();
		if (!joint) return .InvalidOwner;
		if (!joint.enabled) return .DisabledJoint;
		let data = joint.Data;
		let target = data.connectedTo.Object(scene);
		if (!Live(scene,target)) return .InvalidEndpoint;
		if (owner == target) return .SameEndpoint;
		if (!Enabled(owner) || !Enabled(target)) return .DisabledEndpoint;
		var result = PhysicsResolvedJoint2D();
		if (!Assignment(scene,owner,out result.a) || !Assignment(scene,target,out result.b)) return .MissingBodyAssignment;
		settingsError = PhysicsJointPreparation2D.Prepare(owner.Transform,target.Transform,data,out result.prepared);
		if (settingsError != .None) return .InvalidSettings;
		resolved = result;
		return .None;
	}
}
