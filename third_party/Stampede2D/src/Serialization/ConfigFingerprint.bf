using System;
using Stampede2D.Colliders;
using Stampede2D.Deformables;
using Stampede2D.Fluids;
using Stampede2D.Globals;
using Stampede2D.Serialization;

namespace Stampede2D;

// Configuration and build compatibility fingerprint, separate from the state
// hash: state hash = what is in the world, fingerprint = the rules it steps by.
// Peers and replays compare both. Not authentication.
extension PhysicsWorld
{
	// Bump when the fields below, their order or their encoding change.
	public const uint32 ConfigFingerprintVersion = 6;

	// Caller-chosen stable id for host-owned behaviour that changes the simulation
	// (character controller tuning, scripted calls, a build id). Never derive it
	// from an address. Not saved or restored.
	public uint64 hostBehaviorId;

	// FNV-1a64 over little-endian fields. Worker count, executor, broadphase tree shape
	// and diagnostics never change results and are left out.
	public uint64 ComputeConfigFingerprint()
	{
		using (syncMonitor.Enter())
			return HashConfiguration(CurrentConfig(), softBodies != null, softBodies == null ? default : softBodies.settings,
				fluids != null, fluids == null ? default : fluids.settings);
	}

	// The settings a state carries; the rest of the fingerprint is host-owned.
	private struct WorldConfig
	{
		public Vector2D gravity;
		public float deltaTime;
		public AABB bounds;
		public bool useBounds;
		public WorldBoundsMode boundsMode;
		public float maxCoordinate;
		public SolverSettings settings;
		public bool fixedOnlyCcd;
	}

	private WorldConfig CurrentConfig()
	{
		WorldConfig config = default;
		config.gravity = worldGravity;
		config.deltaTime = stepDeltaTime;
		config.bounds = worldBounds;
		config.useBounds = useWorldBounds;
		config.boundsMode = worldBoundsMode;
		config.maxCoordinate = maxCoordinate;
		config.settings = solverTunables;
		config.fixedOnlyCcd = fixedOnlyAutomaticCcd;
		return config;
	}

	// The fingerprint this world would have with `config` in place of its own settings.
	private uint64 HashConfiguration(WorldConfig config, bool softEnabled, SoftBodySettings soft, bool fluidEnabled, FluidSettings fluid)
	{
		uint64 hash = PhysicsMath.FnvOffsetBasis;
		hash = PhysicsMath.Fnv1aHash(hash, ConfigFingerprintVersion);
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)Stampede2D.Version.Major);
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)Stampede2D.Version.Minor);
		hash = PhysicsMath.Fnv1aHash(hash, (uint32)Stampede2D.Version.Patch);
		hash = PhysicsMath.Fnv1aHash(hash, StateVersion);
		hash = PhysicsMath.Fnv1aHash(hash, PhysicsSnapshot.FormatVersion);

		hash = HashConfig(hash, config.gravity.x);
		hash = HashConfig(hash, config.gravity.y);
		hash = HashConfig(hash, config.deltaTime);
		hash = PhysicsMath.Fnv1aHash(hash, config.useBounds ? (uint8)1 : (uint8)0);
		hash = PhysicsMath.Fnv1aHash(hash, (uint8)config.boundsMode);
		hash = HashConfig(hash, config.bounds.min.x);
		hash = HashConfig(hash, config.bounds.min.y);
		hash = HashConfig(hash, config.bounds.max.x);
		hash = HashConfig(hash, config.bounds.max.y);
		hash = HashConfig(hash, config.maxCoordinate);

		// Every SolverSettings field belongs here.
		SolverSettings s = config.settings;
		hash = PhysicsMath.Fnv1aHash(hash, (int32)s.velocityIterations);
		hash = PhysicsMath.Fnv1aHash(hash, (int32)s.positionIterations);
		hash = PhysicsMath.Fnv1aHash(hash, (int32)s.subSteps);
		hash = HashConfig(hash, s.contactHertz);
		hash = HashConfig(hash, s.contactDampingRatio);
		hash = HashConfig(hash, s.maxCorrection);
		hash = HashConfig(hash, s.restitutionThreshold);
		hash = HashConfig(hash, s.jointRecovery);
		hash = HashConfig(hash, s.linearSleepThreshold);
		hash = HashConfig(hash, s.angularSleepThreshold);
		hash = HashConfig(hash, s.speculativeDistance);
		hash = PhysicsMath.Fnv1aHash(hash, s.internalEdgeRemoval ? (uint8)1 : (uint8)0);

		hash = PhysicsMath.Fnv1aHash(hash, config.fixedOnlyCcd ? (uint8)1 : (uint8)0);
		hash = PhysicsMath.Fnv1aHash(hash, ccdSkipSettledMovers ? (uint8)1 : (uint8)0);
		hash = PhysicsMath.Fnv1aHash(hash, reportFixedPairs ? (uint8)1 : (uint8)0);

		// The id counts only while a filter is installed.
		hash = PhysicsMath.Fnv1aHash(hash, contactFilter != null ? (uint8)1 : (uint8)0);
		hash = PhysicsMath.Fnv1aHash(hash, contactFilter != null ? contactFilterId : 0UL);
		hash = PhysicsMath.Fnv1aHash(hash, hostBehaviorId);
		hash = PhysicsMath.Fnv1aHash(hash, softEnabled ? (uint8)1 : (uint8)0);
		if (softEnabled)
		{
			hash = PhysicsMath.Fnv1aHash(hash, (int32)soft.particleCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)soft.constraintCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)soft.boundaryCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)soft.contactCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)soft.seamCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)soft.clothContactCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, soft.filter.categoryBits);
			hash = PhysicsMath.Fnv1aHash(hash, soft.filter.maskBits);
			hash = PhysicsMath.Fnv1aHash(hash, soft.filter.groupIndex);
			hash = HashConfig(hash, soft.friction);
		}
		hash = PhysicsMath.Fnv1aHash(hash, fluidEnabled ? (uint8)1 : (uint8)0);
		if (fluidEnabled)
		{
			hash = PhysicsMath.Fnv1aHash(hash, (int32)fluid.particleCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)fluid.pairCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)fluid.boundaryCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, (int32)fluid.contactCapacity);
			hash = PhysicsMath.Fnv1aHash(hash, fluid.filter.categoryBits);
			hash = PhysicsMath.Fnv1aHash(hash, fluid.filter.maskBits);
			hash = PhysicsMath.Fnv1aHash(hash, fluid.filter.groupIndex);
			hash = HashConfig(hash, fluid.friction);
			let p = fluid.parameters;
			hash = HashConfig(hash, p.particleRadius);
			hash = HashConfig(hash, p.supportRadius);
			hash = HashConfig(hash, p.particleMass);
			hash = HashConfig(hash, p.restDensity);
			hash = HashConfig(hash, p.viscosity);
			hash = PhysicsMath.Fnv1aHash(hash, p.useBounds ? (uint8)1 : (uint8)0);
			hash = HashConfig(hash, p.bounds.min.x);
			hash = HashConfig(hash, p.bounds.min.y);
			hash = HashConfig(hash, p.bounds.max.x);
			hash = HashConfig(hash, p.bounds.max.y);
		}
		return hash;
	}

	// -0 folds to +0 (as in the state hash) and every NaN to one pattern.
	private static uint64 HashConfig(uint64 hash, float value)
		=> PhysicsMath.Fnv1aHash(hash, value.IsNaN ? 0x7FC00000U : PhysicsMath.ScalarBits(value));
}
