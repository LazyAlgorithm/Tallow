using System;
using Stampede2D.Colliders;
using Stampede2D.Joints;
using Stampede2D.Serialization;

namespace Stampede2D;

public enum CcdFeatures
{
	None = 0,
	Translation = 1,
	Rotation = 2,
	PrescribedMotion = 4, // kinematic and step targets
	DynamicPairs = 8, // needs a continuous flag
	SensorTransit = 16,
	ImpactResponse = 32
}

public enum QueryFeatures
{
	None = 0,
	Raycast = 1,
	ShapeCast = 2,
	OverlapPoint = 4,
	OverlapAABB = 8,
	ClosestPoint = 16,
	ShapeDistance = 32
}

public enum ReplayFeatures
{
	None = 0,
	Snapshot = 1,
	ByteState = 2,
	SnapshotRing = 4,
	CommandLog = 8,
	Checkpoint = 16,
	ConfigFingerprint = 32,
	StateDiff = 64,
	DebugCapture = 128
}

public enum ThreadingFeatures
{
	None = 0,
	Inline = 1, // workerCount 0
	BuiltInWorkers = 2, // absent in STAMPEDE_NO_THREADS builds
	HostExecutor = 4 // SetJobExecutor
}

// CPU extensions. A bit is set only once the extension has passed its own gate.
public enum ExtensionFeatures
{
	None = 0,
	SoftBodies = 1,
	Cloth = 2,
	Fluids = 4, // particle fluids; Effector2D.Fluid buoyancy volumes are not this
	Fracture = 8,
	ClothSelfCollision = 16
}

public enum CapabilityLimits
{
	None = 0,
	CcdIsNotUniversal = 1, // approximate sweeps with an impact budget; thin geometry can be missed
	CcdSkipsJointRows = 2, // joints, position correction and world bounds stay discrete
	SegmentAndChainCastsUnsupported = 4, // QueryShape cannot cast them
	LongWeldSpansIterate = 8,
	StateIsNotUntrustedInput = 16, // checksums are not authentication
	StateIsVersionLocked = 32, // no migration between library versions
	PlatformCertificationPending = 64, // see docs/determinism.md before mixing targets
	PreOnePointZeroApi = 128
}

// What this build of the library does and does not do. See docs/api-stability.md.
public struct CapabilityReport
{
	// Bit (1 << (int)ColliderType) and (1 << (int)JointType).
	public uint32 colliderShapes;
	public uint32 castShapes; // accepted by QueryShape
	public uint32 jointTypes;

	public CcdFeatures ccd;
	public QueryFeatures queries;
	public ReplayFeatures replay;
	public ThreadingFeatures threading;
	public ExtensionFeatures extensions;
	public CapabilityLimits limits;

	public int maxPolygonVertices;
	public int maxCcdImpactsPerTick;
	public int maxWorkers;
	public int maxCheckpointCommands;
	public int maxCheckpointPayloads;
	public int maxCheckpointPayloadBytes;
	public int maxReplayCaptureBytes;
	public int maxCcdWitnesses;
	public int maxFracturesPerTick;
	public int maxPendingFractures;

	public uint32 stateVersion;
	public uint32 snapshotFormatVersion;
	public uint32 checkpointVersion;
	public uint32 configFingerprintVersion;
	public uint32 replayCaptureVersion;

	public bool Supports(ColliderType type) => (colliderShapes & (1u << (int)type)) != 0;
	public bool CanCast(ColliderType type) => (castShapes & (1u << (int)type)) != 0;
	public bool Supports(JointType type) => (jointTypes & (1u << (int)type)) != 0;

	public static CapabilityReport Current
	{
		get
		{
			CapabilityReport report = default;
			report.castShapes = Bit(.Circle) | Bit(.Box) | Bit(.Capsule) | Bit(.Polygon);
			report.colliderShapes = report.castShapes | Bit(.Segment) | Bit(.Chain);
			// JointType.Distance (1) through Generic (16); None is not a joint.
			report.jointTypes = (2u << (int)JointType.Generic) - 2;

			report.ccd = .Translation | .Rotation | .PrescribedMotion | .DynamicPairs | .SensorTransit | .ImpactResponse;
			report.queries = .Raycast | .ShapeCast | .OverlapPoint | .OverlapAABB | .ClosestPoint | .ShapeDistance;
			report.replay = .Snapshot | .ByteState | .SnapshotRing | .CommandLog | .Checkpoint | .ConfigFingerprint | .StateDiff | .DebugCapture;
#if STAMPEDE_NO_THREADS
			report.threading = .Inline | .HostExecutor;
			report.maxWorkers = 0;
#else
			report.threading = .Inline | .BuiltInWorkers | .HostExecutor;
			report.maxWorkers = Threading.JobSystem.MaxWorkers;
#endif
			report.extensions = .SoftBodies | .Cloth | .ClothSelfCollision | .Fluids | .Fracture;
			report.limits = .CcdIsNotUniversal | .CcdSkipsJointRows | .SegmentAndChainCastsUnsupported | .LongWeldSpansIterate
				| .StateIsNotUntrustedInput | .StateIsVersionLocked | .PlatformCertificationPending | .PreOnePointZeroApi;

			report.maxPolygonVertices = PolygonShape.MaxVertices;
			report.maxCcdImpactsPerTick = PhysicsWorld.MaxCcdImpactsPerTick;
			report.maxCheckpointCommands = PhysicsWorld.MaxCheckpointCommands;
			report.maxCheckpointPayloads = PhysicsWorld.MaxCheckpointPayloads;
			report.maxCheckpointPayloadBytes = PhysicsWorld.MaxCheckpointPayloadBytes;
			report.maxReplayCaptureBytes = PhysicsWorld.MaxReplayCaptureBytes;
			report.maxCcdWitnesses = PhysicsWorld.MaxCcdWitnesses;
			report.maxFracturesPerTick = PhysicsWorld.MaxFracturesPerTick;
			report.maxPendingFractures = PhysicsWorld.MaxPendingFractures;

			report.stateVersion = PhysicsWorld.StateVersion;
			report.snapshotFormatVersion = PhysicsSnapshot.FormatVersion;
			report.checkpointVersion = PhysicsWorld.CheckpointVersion;
			report.configFingerprintVersion = PhysicsWorld.ConfigFingerprintVersion;
			report.replayCaptureVersion = PhysicsWorld.ReplayCaptureVersion;
			return report;
		}
	}

	private static uint32 Bit(ColliderType type) => 1u << (int)type;
}
