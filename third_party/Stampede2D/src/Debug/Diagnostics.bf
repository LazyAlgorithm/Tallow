using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Joints;

namespace Stampede2D;

public enum DiagnosticCode : uint8
{
	None,
	InvalidBody,
	InvalidShape,
	InvalidJoint,
	InvalidJointDefinition,
	InvalidJointSettings,
	NonFiniteValue,
	NegativeValue,
	InvalidDimension,
	InvalidGeometry,
	InvalidTimeStep,
	InvalidSettings,
	InvalidQuery
}

// message is a literal, so reporting never allocates. body is Invalid when the
// input does not name one.
public struct PhysicsDiagnostic
{
	public DiagnosticCode code;
	public StringView message;
	public BodyId body;
}

// The 11 stages of Step(), in execution order. Queued commands count towards
// VelocityIntegration; with substeps, the stages inside the loop accumulate.
public enum StepStage
{
	VelocityIntegration,
	Broadphase,
	Narrowphase,
	Merge,
	Coloring,
	ConstraintBuild,
	VelocitySolve,
	PositionIntegration,
	PositionSolve,
	Continuous,
	Finalize
}

// Elapsed clock units of the last Step() per stage, all zero without a clock.
public struct StepTimings
{
	public const int StageCount = 11;
	public uint64[StageCount] stages;

	public uint64 this[StepStage stage] => stages[(int)stage];

	public uint64 Total
	{
		get
		{
			uint64 total = 0;
			for (int i = 0; i < StageCount; i++)
				total += stages[i];
			return total;
		}
	}
}

public struct PhysicsCounters
{
	public int bodies;
	public int awakeBodies; // non-static and not sleeping
	public int pairs;
	public int manifolds;
	public int colors;
	public int joints;
	public int treeNodes; // current after a step or a query
	public int queries; // since the last Step() began
}

// Reserved bytes (list capacity * element stride) per subsystem.
// shortcut: object headers, joint graph dictionaries and effector tables are not
// counted, and dictionaries/sets count entries only; extend if a budget needs them.
public struct PhysicsMemoryStats
{
	public int bodySlots;
	public int bodyCapacity;
	public int bodyBytes;
	public int shapeBytes;
	public int jointBytes;
	public int broadphaseBytes;
	public int contactBytes;
	public int solverBytes;
	public int otherBytes;
	public int softBodyBytes;
	public int fluidBytes;
	public int fractureBytes;

	public int ExtensionBytes => softBodyBytes + fluidBytes + fractureBytes;
	public int TotalBytes => bodyBytes + shapeBytes + jointBytes + broadphaseBytes + contactBytes + solverBytes + otherBytes + ExtensionBytes;
}

static class MemorySize
{
	public static int Of<T>(List<T> list) => list.Capacity * strideof(T);
	public static int Of<T>(T[] array) => array.Count * strideof(T);
}

extension PhysicsWorld
{
	public const int DiagnosticCapacity = 64;

	// Neither the clock, the timings, the counters nor the diagnostics are part of
	// the hash or the snapshot. The clock only has to be non-decreasing.
	public function uint64() profilerClock;
	private StepTimings stepTimings;
	private uint64 stageMark;
	private int queryCount;

	private PhysicsDiagnostic[DiagnosticCapacity] diagnosticRing;
	private int diagnosticTotal;

	public StepTimings LastStepTimings
	{
		get
		{
			using (syncMonitor.Enter())
				return stepTimings;
		}
	}

	// Reports since the last ClearDiagnostics(), including ones the ring dropped.
	public int DiagnosticCount
	{
		get
		{
			using (syncMonitor.Enter())
				return diagnosticTotal;
		}
	}

	// The newest DiagnosticCapacity reports, oldest first. Writes what fits and
	// returns how many are retained.
	public int Diagnostics(Span<PhysicsDiagnostic> output)
	{
		using (syncMonitor.Enter())
		{
			int retained = Math.Min(diagnosticTotal, DiagnosticCapacity);
			int first = diagnosticTotal - retained;
			for (int i = 0; i < Math.Min(retained, output.Length); i++)
				output[i] = diagnosticRing[(first + i) % DiagnosticCapacity];
			return retained;
		}
	}

	public void ClearDiagnostics()
	{
		using (syncMonitor.Enter())
			diagnosticTotal = 0;
	}

	private void Report(DiagnosticCode code, StringView message, BodyId body = .Invalid)
	{
		using (syncMonitor.Enter())
		{
			PhysicsDiagnostic diagnostic = .();
			diagnostic.code = code;
			diagnostic.message = message;
			diagnostic.body = body;
			diagnosticRing[diagnosticTotal % DiagnosticCapacity] = diagnostic;
			diagnosticTotal++;
		}
	}

	private static bool IsFinite(float value) => Math.Abs(value) <= float.MaxValue;
	private static bool IsPositive(float value) => value > 0.0f && value <= float.MaxValue;
	private static bool IsNonNegative(float value) => value >= 0.0f && value <= float.MaxValue;

	private bool CheckBodyInput(Vector2D position, float mass, float gravityScale)
	{
		if (!IsFinite(position.x) || !IsFinite(position.y) || !IsFinite(mass) || !IsFinite(gravityScale))
			Report(.NonFiniteValue, "body not created: non-finite position, mass or gravity scale");
		else if (mass < 0.0f)
			Report(.NegativeValue, "body not created: negative mass");
		else
			return true;
		return false;
	}

	// Shared checks of every collider creation call.
	private bool CheckCollider(BodyId id, bool dimensionsValid, Vector2D offset, float density)
	{
		if (!storage.IsValid(id))
			Report(.InvalidBody, "collider not added: stale or invalid body", id);
		else if (!IsFinite(offset.x) || !IsFinite(offset.y) || !IsFinite(density))
			Report(.NonFiniteValue, "collider not added: non-finite offset or density", id);
		else if (density < 0.0f)
			Report(.NegativeValue, "collider not added: negative density", id);
		else if (!dimensionsValid)
			Report(.InvalidDimension, "collider not added: size must be positive and finite", id);
		else
			return true;
		return false;
	}

	private bool CheckVertices(BodyId id, Span<Vector2D> vertices)
	{
		for (let vertex in vertices)
		{
			if (!IsFinite(vertex.x) || !IsFinite(vertex.y))
			{
				Report(.NonFiniteValue, "collider not added: non-finite vertex", id);
				return false;
			}
		}
		return true;
	}

	// Same dimension rules as the per-shape calls; polygon shape itself is left to TryCreate.
	private bool CheckDesc(BodyId id, ColliderDesc desc)
	{
		bool valid = true;
		switch (desc.type)
		{
		case .Circle: valid = IsPositive(desc.radius);
		case .Box: valid = IsPositive(desc.halfExtents.x) && IsPositive(desc.halfExtents.y);
		case .Capsule: valid = IsPositive(desc.radius) && IsNonNegative(desc.halfLength);
		case .Polygon:
			if (desc.vertexCount >= 0 && desc.vertexCount <= PolygonShape.MaxVertices)
			{
				var vertices = desc.vertices;
				return CheckVertices(id, .(&vertices[0], desc.vertexCount));
			}
			valid = false;
		default:
		}
		if (!valid)
			Report(.InvalidDimension, "collider not added: size must be positive and finite", id);
		return valid;
	}

	private ShapeId CheckGeometry(ShapeId shape, BodyId id)
	{
		if (!shape.IsValid)
			Report(.InvalidGeometry, "collider not added: rejected geometry", id);
		return shape;
	}

	private bool CheckShapeSetting(bool ok, ShapeId shape)
	{
		if (!ok)
		{
			if (storage.IsShapeValid(shape))
				Report(.InvalidSettings, "collider setting rejected");
			else
				Report(.InvalidShape, "stale or invalid collider");
		}
		return ok;
	}

	private bool CheckBodySetting(bool ok, BodyId id)
	{
		if (!ok)
		{
			if (storage.IsValid(id))
				Report(.InvalidSettings, "body collider setting rejected (bad value or no colliders)", id);
			else
				Report(.InvalidBody, "stale or invalid body", id);
		}
		return ok;
	}

	private JointId Checked(JointId id)
	{
		int index;
		if (!joints.TryGetMeta(id, out index))
			Report(.InvalidJointDefinition, "joint not created: invalid bodies, referenced joints or settings");
		return id;
	}

	// Applied to every command, local or networked, so peers reject the same ones.
	private bool CheckCommand(PhysicsCommand command)
	{
		// strict: motion and mass payloads must be finite. The rest are settings
		// where infinity is a legal "no limit", so only NaN is rejected.
		bool strict = false;
		switch (command.type)
		{
		case .SetPosition, .SetRotation, .SetPose, .SetVelocity, .SetAngularVelocity, .SetMass, .SetMassProperties,
			.SetCentreOfMass, .SetAdditionalMass, .SetGravityScale, .SetLinearDamping, .SetAngularDamping,
			.SetShapeDensity, .SetKinematicTarget, .SetStepTarget, .ApplyForce, .ApplyTorque, .ApplyForceAtPoint,
			.ApplyImpulse, .ApplyImpulseAtPoint, .ApplyAngularImpulse, .SetJointTarget, .Fracture:
			strict = true;
		default:
		}

		switch (command.type)
		{
		case .None, .CreateJoint, .CreateRevoluteJoint, .CreateMouseJoint, .CreateDampedRotarySpring, .CreateRotaryLimit,
			.CreateSimpleMotor, .CreatePrismaticJoint, .CreateWheelJoint, .CreateWeldJoint, .CreateFrictionJoint,
			.CreateMotorJoint, .CreatePulleyJoint, .CreateGearJoint, .CreateGrooveJoint, .CreateRatchetJoint,
			.CreateGenericJoint:
			// Checked after applying, which releases the reserved slot on failure.
			return true;
		case .RemoveShape, .SetShapeDensity:
			if (!storage.IsShapeValid(command.shape))
			{
				Report(.InvalidShape, "command ignored: stale or invalid collider");
				return false;
			}
		case .DestroyJoint, .SetJointEnabled, .SetJointBreakThresholds, .SetJointMotor, .SetJointLimits, .SetJointTarget,
			.WakeJoint, .SetJointSuspension, .SetJointWeldSoftness, .SetJointFrictionLimits, .SetJointMotorTarget,
			.SetJointMotorLimits, .ConfigureJoint, .SetJointAnchors, .SetJointAxis, .SetJointFrames:
			int index;
			if (!joints.TryGetMeta(command.joint, out index))
			{
				// A solver break of an already destroyed joint is not a host error.
				if (command.type != .DestroyJoint || !command.boolValue)
					Report(.InvalidJoint, "command ignored: stale or invalid joint");
				return false;
			}
			if (!SupportsSetting(command.type, joints.metas[index].type))
			{
				Report(.InvalidJointSettings, "command ignored: joint type has no such setting");
				return false;
			}
		default:
			if (!storage.IsValid(command.body))
			{
				Report(.InvalidBody, "command ignored: stale or invalid body", command.body);
				return false;
			}
		}

		float[6] values = .(command.vector.x, command.vector.y, command.point.x, command.point.y, command.scalar, command.scalar2);
		for (float value in values)
		{
			if (value.IsNaN || (strict && !IsFinite(value)))
			{
				Report(.NonFiniteValue, "command ignored: non-finite value", command.body);
				return false;
			}
		}

		// Values that feed the solver; the remaining joint scalars are caps and bounds.
		bool finite = true;
		switch (command.type)
		{
		case .SetJointMotor:
			finite = IsFinite(command.scalar);
		case .SetJointSuspension, .SetJointWeldSoftness:
			finite = IsFinite(command.scalar) && IsFinite(command.scalar2);
		case .SetJointMotorTarget:
			finite = IsFinite(command.vector.x) && IsFinite(command.vector.y) && IsFinite(command.scalar);
		default:
		}
		if (!finite)
		{
			Report(.NonFiniteValue, "command ignored: non-finite value");
			return false;
		}

		if (command.type == .SetJointSuspension && command.scalar2 < 0.0f)
		{
			Report(.NegativeValue, "command ignored: negative damping ratio");
			return false;
		}
		if (command.type == .SetMotion && !(command.scalar >= 0.0f && command.scalar <= (float)BodyMotion.Dynamic))
		{
			Report(.InvalidSettings, "command ignored: unknown body motion", command.body);
			return false;
		}

		if ((command.type == .SetMass || command.type == .SetShapeDensity || command.type == .SetMassProperties) && command.scalar < 0.0f)
		{
			Report(.NegativeValue, "command ignored: negative mass or density", command.body);
			return false;
		}
		return true;
	}

	private static bool SupportsSetting(PhysicsCommandType command, JointType joint)
	{
		switch (command)
		{
		case .SetJointMotor:
			return joint == .Revolute || joint == .Prismatic || joint == .Wheel || joint == .SimpleMotor;
		case .SetJointLimits:
			return joint == .Revolute || joint == .Prismatic || joint == .RotaryLimit;
		case .SetJointSuspension:
			return joint == .Wheel;
		case .SetJointWeldSoftness:
			return joint == .Weld;
		case .SetJointFrictionLimits:
			return joint == .Friction;
		case .SetJointMotorTarget, .SetJointMotorLimits:
			return joint == .Motor;
		case .SetJointTarget:
			return joint == .Mouse;
		default:
			return true;
		}
	}

	private void BeginTimings()
	{
		stepTimings = default;
		queryCount = 0;
		if (profilerClock != null)
			stageMark = profilerClock();
	}

	// Charges the time since the previous mark to stage.
	private void EndStage(StepStage stage)
	{
		if (profilerClock == null)
			return;
		uint64 now = profilerClock();
		if (now > stageMark)
			stepTimings.stages[(int)stage] += now - stageMark;
		stageMark = now;
	}

	public PhysicsCounters GetCounters()
	{
		using (syncMonitor.Enter())
		{
			PhysicsCounters counters = .();
			for (int i = 0; i < storage.active.Count; i++)
			{
				if (!storage.active[i])
					continue;
				counters.bodies++;
				if (!storage.flags[i].HasFlag(.IsStatic) && !storage.IsSleeping(i))
					counters.awakeBodies++;
			}
			counters.pairs = treeBroadphase.pairs.Count;
			counters.manifolds = stepManifolds.Count;
			counters.colors = constraintGraph.ColorCount;
			counters.joints = GetJointCount();
			counters.treeNodes = treeBroadphase.staticTree.LiveNodeCount + treeBroadphase.dynamicTree.LiveNodeCount;
			counters.queries = queryCount;
			return counters;
		}
	}

	// Pre-sizes the main per-body, per-collider, per-joint and per-pair arrays so
	// filling a level does not grow them one doubling at a time. Other buffers
	// still grow to their high-water mark during the first ticks.
	public void Reserve(int bodies, int colliders, int jointCount, int pairs)
	{
		using (syncMonitor.Enter())
		{
			if (bodies < 0 || colliders < 0 || jointCount < 0 || pairs < 0)
			{
				Report(.NegativeValue, "reserve ignored: negative capacity");
				return;
			}
			storage.Reserve(bodies);
			shapes.metas.Reserve(colliders);
			shapes.tokens.Reserve(colliders);
			joints.metas.Reserve(jointCount);
			joints.tokens.Reserve(jointCount);
			treeBroadphase.pairs.Reserve(pairs);
			stepManifolds.Reserve(pairs);
			coloringItems.Reserve(pairs + jointCount);
			warmStartImpulses.Reserve(pairs * 2);
		}
	}

	public PhysicsMemoryStats GetMemoryStats()
	{
		using (syncMonitor.Enter())
		{
			PhysicsMemoryStats stats = .();
			stats.bodySlots = storage.generations.Count;
			stats.bodyCapacity = storage.positions.Capacity;
			stats.bodyBytes = storage.MemoryBytes();
			stats.shapeBytes = shapes.MemoryBytes();
			stats.jointBytes = joints.MemoryBytes() + jointSolver.MemoryBytes() + MemorySize.Of(jointEvents.breakEvents);
			stats.broadphaseBytes = treeBroadphase.MemoryBytes() + MemorySize.Of(queryCandidates);
			stats.contactBytes = MemorySize.Of(stepManifolds) + MemorySize.Of(warmStartImpulses)
				+ manifoldCache.Count * (sizeof(uint64) + strideof(ContactManifold))
				+ MemorySize.Of(pairStates) + MemorySize.Of(nextPairStates) + MemorySize.Of(observedPairs) + MemorySize.Of(sweptSensors)
				+ MemorySize.Of(eventBuffer.contactEvents) + MemorySize.Of(eventBuffer.sensorEvents) + MemorySize.Of(eventBuffer.contacts)
				+ MemorySize.Of(eventBuffer.forceEvents) + MemorySize.Of(eventBuffer.pairEvents);
			for (let slice in workerManifolds)
				stats.contactBytes += MemorySize.Of(slice);
			stats.solverBytes = solver.MemoryBytes() + constraintGraph.MemoryBytes() + MemorySize.Of(coloringItems)
				+ MemorySize.Of(colorBlockStarts) + MemorySize.Of(sliceStarts) + MemorySize.Of(sleepParents)
				+ MemorySize.Of(sleepRootTimers) + MemorySize.Of(sleepPinnedRoots) + MemorySize.Of(awakeAtMerge);
			stats.otherBytes = commands.MemoryBytes() + MemorySize.Of(snapshotBuffer) + MemorySize.Of(stateBuffer) + MemorySize.Of(staticNeighbors)
				+ MemorySize.Of(ccdBodies) + MemorySize.Of(ccdCandidates) + MemorySize.Of(probeManifolds)
				+ MemorySize.Of(probeTokens) + MemorySize.Of(carriedBodies)
				+ (ccdWitnesses?.Count ?? 0) * strideof(CcdWitness);
			stats.fractureBytes = (fractureEvents?.Capacity ?? 0) * strideof(FractureEvent)
				+ (fractureJointBreaks?.Capacity ?? 0) * strideof(FractureJointBreak);
			stats.softBodyBytes = softBodies?.ReservedBytes ?? 0;
			stats.fluidBytes = fluids?.ReservedBytes ?? 0;
			return stats;
		}
	}
}
