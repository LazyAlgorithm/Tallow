using System;

namespace Tallow;

/// What a network session does with a planar body.
enum PhysicsNetworkSupport2D : int32
{
	/// No session is running, so there is nothing to replicate.
	NoSession,
	/// A session is running and this body is not part of it (no Network Identity): each machine simulates its own.
	Unsupported,
	/// The session shares this body as it does a 3D one: replicated, predicted and, in lockstep, simulated by everyone.
	Shared
}

static class PhysicsNetwork2D
{
	public const StringView LockstepRefusal = "Lockstep needs a 2D physics backend that can save and restore its exact state, and this one cannot: starting without lockstep.";

	public static bool HasBodies(Scene scene) => scene.World.Count<Rigidbody2DData>() > 0;

	public static PhysicsNetworkSupport2D Support(GameObject object)
	{
		let network = object.Scene.Network;
		if (network == null || network.Mode == .Offline)
			return .NoSession;
		return object.HasComponent<NetworkIdentity>() ? .Shared : .Unsupported;
	}
}
