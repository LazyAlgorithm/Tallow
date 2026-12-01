using System;

namespace Tallow;

/// What a network session does with a planar body. Replication, prediction and lockstep of 2D bodies are not
/// supported: no snapshot, state or hash carries them.
enum PhysicsNetworkSupport2D : int32
{
	/// No session is running, so there is nothing to replicate.
	NoSession,
	/// A session is running and this body is not part of it: each machine simulates its own.
	Unsupported
}

static class PhysicsNetwork2D
{
	public const StringView UnsupportedWarning = "Networked 2D bodies are not supported: Rigidbody2D state is not replicated, predicted or run in lockstep, so each machine simulates its 2D bodies on its own.";
	public const StringView LockstepRefusal = "Lockstep cannot include 2D bodies (Rigidbody2D state is not saved, restored or hashed): starting without lockstep.";

	public static bool HasBodies(Scene scene) => scene.World.Count<Rigidbody2DData>() > 0;

	public static PhysicsNetworkSupport2D Support(Scene scene) =>
		scene.Network != null && scene.Network.Mode != .Offline ? .Unsupported : .NoSession;
}
