using System;
using Stampede2D.Globals;

namespace Stampede2D;

// Per-world solver tunables. The defaults reproduce the built-in behaviour bit
// for bit. Like gravity, they are world configuration: not part of snapshots or
// the hash, so lockstep peers must set the same values (SaveState carries them;
// ComputeConfigFingerprint compares them).
public struct SolverSettings
{
	public int velocityIterations = PhysicsSettings.VelocityIterations;
	public int positionIterations = PhysicsSettings.PositionIterations;
	// Solver passes per Step; detection still runs once. Above 1 each pass
	// integrates dt / subSteps with its own iterations.
	public int subSteps = 1;
	// 0 = rigid contacts with position correction. Above 0 contacts are soft
	// springs (clamped to a quarter of the substep rate) followed by
	// positionIterations relaxation passes.
	public float contactHertz = 0.0f;
	public float contactDampingRatio = 10.0f;
	// Largest position correction per pass, contacts and joints.
	public float maxCorrection = 0.2f;
	// Approach speeds below this do not bounce.
	public float restitutionThreshold = 0.25f;
	// Fraction of a rigid joint's position error removed per position iteration;
	// lower is softer.
	public float jointRecovery = 0.2f;
	public float linearSleepThreshold = PhysicsSettings.LinearSleepTolerance;
	public float angularSleepThreshold = PhysicsSettings.AngularSleepTolerance;
	// Shapes closer than this (at most BroadphaseMargin) get a contact before
	// they touch. 0 = off.
	public float speculativeDistance = 0.0f;
	// Ignore the covered faces of adjacent static box / polygon colliders, so
	// bodies do not catch on tile seams.
	public bool internalEdgeRemoval = false;

	// Four substeps at the default iteration counts for tighter stacks and joints.
	public static SolverSettings HighQuality => .() { subSteps = 4 };

	// Two substeps of two velocity and two position passes. tools/solver_sweep.py (2026-12-09): about 8% faster
	// on pyramid-1000, circles-5000 and tiles-100k, 4% slower on ragdolls-128; passes every solver fixture, with
	// higher piles, less column sag and a stiffer chain than the defaults. Opt-in; the defaults stay 8 + 3.
	public static SolverSettings Balanced => .() { subSteps = 2, velocityIterations = 2, positionIterations = 2 };

	// Three substeps of one velocity pass plus one relaxation pass with soft contacts:
	// about 11% faster on dense circle piles, with pile heights and ragdoll joint gaps
	// no worse than the defaults in the benchmark scenes. Opt-in; the defaults stay 8 + 3.
	public static SolverSettings Fast => .() { subSteps = 3, velocityIterations = 1, positionIterations = 1, contactHertz = 60.0f };

	// NaN fails every comparison, so the checks are written positively.
	public bool IsValid => velocityIterations >= 1 && velocityIterations <= 256
		&& positionIterations >= 0 && positionIterations <= 256
		&& subSteps >= 1 && subSteps <= 64
		&& contactHertz >= 0.0f && contactHertz <= float.MaxValue
		&& contactDampingRatio >= 0.0f && contactDampingRatio <= float.MaxValue
		&& maxCorrection > 0.0f && maxCorrection <= float.MaxValue
		&& restitutionThreshold >= 0.0f && restitutionThreshold <= float.MaxValue
		&& jointRecovery > 0.0f && jointRecovery <= 1.0f
		&& linearSleepThreshold >= 0.0f && linearSleepThreshold <= float.MaxValue
		&& angularSleepThreshold >= 0.0f && angularSleepThreshold <= float.MaxValue
		&& speculativeDistance >= 0.0f && speculativeDistance <= PhysicsSettings.BroadphaseMargin;
}

extension PhysicsWorld
{
	private SolverSettings solverTunables = .();

	public SolverSettings solverSettings
	{
		get
		{
			using (syncMonitor.Enter())
				return solverTunables;
		}
	}

	// Applies from the next step. False (nothing changed) for out-of-range values.
	public bool SetSolverSettings(SolverSettings settings)
	{
		if (!settings.IsValid)
		{
			Report(.InvalidSettings, "solver settings rejected");
			return false;
		}
		using (syncMonitor.Enter())
			solverTunables = settings;
		return true;
	}
}
