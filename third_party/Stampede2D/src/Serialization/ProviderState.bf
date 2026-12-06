using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Collision;
using Stampede2D.Deformables;
using Stampede2D.Fluids;
using Stampede2D.Globals;
using Stampede2D.Joints;
using Stampede2D.Serialization;

namespace Stampede2D;

public enum ProviderCapabilities
{
	None = 0,
	// Same state + same commands give the same hashes (verified on linux-x64).
	DeterministicStep = 1,
	// RestoreState resumes bit-for-bit. The contact filter delegate and queued,
	// not yet applied commands are host-owned and not part of the state.
	ExactState = 2,
	// BodyId / ShapeId / JointId and existing tokens survive a restore. Objects
	// spawned after one get fresh tokens: tokens are never reused.
	FixedIds = 4
}

// Byte-span state for rollback and lockstep hosts. Layout (little-endian):
//   magic u32, version u32, total length u32, FNV-1a64 of the rest,
//   PhysicsSnapshot bytes, soft section, fluid section, both lengths u32, world settings.
// RestoreState bounds counts and checks indices and lists before accepting, but
// does not range-check rigid float payloads. It is defensive parsing, not an audited
// network protocol: the checksum is not authentication.
extension PhysicsWorld
{
	public const uint32 StateMagic = 0x53324850; // "PH2S"
	// Bump when the header or trailer changes; PhysicsSnapshot versions itself.
	public const uint32 StateVersion = 6;
	private const int StateHeaderSize = 20;
	private const int StateTrailerSize = 84;
	private const int StateSuffixSize = StateTrailerSize + 8;

	private List<uint8> stateBuffer = new .() ~ delete _;
	private List<bool> stateMarks = new .() ~ delete _;
	// Highest token counter accepted from a state; the rest stays free for Next().
	private const uint32 MaxStateToken = 0xF0000000;

	// RestoreState refuses longer input. Parsed memory can reach about 20x this.
	public int maxStateBytes = 64 << 20;

	public ProviderCapabilities Capabilities => .DeterministicStep | .ExactState | .FixedIds;

	// Exact byte size SaveState needs right now. Costs one serialization.
	public int StateSize
	{
		get
		{
			using (syncMonitor.Enter())
			{
				BuildState();
				return StateHeaderSize + stateBuffer.Count;
			}
		}
	}

	// Grows the scratch buffer once so later saves of up to byteCount do not allocate.
	public void ReserveState(int byteCount)
	{
		using (syncMonitor.Enter())
			stateBuffer.Reserve(byteCount);
	}

	// Returns the bytes written, or -1 (output untouched) when output is too small.
	public int SaveState(Span<uint8> output)
	{
		using (syncMonitor.Enter())
		{
			BuildState();
			int size = StateHeaderSize + stateBuffer.Count;
			if (output.Length < size)
				return -1;

			Span<uint8> body = stateBuffer;
			body.CopyTo(output.Slice(StateHeaderSize));
			WriteLittle(output, 0, StateMagic, 4);
			WriteLittle(output, 4, StateVersion, 4);
			WriteLittle(output, 8, (uint64)size, 4);
			WriteLittle(output, 12, Checksum(body), 8);
			return size;
		}
	}

	// data must be exactly the bytes SaveState wrote. False leaves the world as it was.
	// Costs one extra serialization of the current world, kept to undo a bad load.
	public bool RestoreState(Span<uint8> data)
	{
		using (syncMonitor.Enter())
		{
			if (data.Length < StateHeaderSize + StateSuffixSize || data.Length > maxStateBytes
				|| ReadLittle(data, 0, 4) != StateMagic || ReadLittle(data, 4, 4) != StateVersion
				|| ReadLittle(data, 8, 4) != (uint64)data.Length)
				return false;
			Span<uint8> body = data.Slice(StateHeaderSize);
			if (ReadLittle(data, 12, 8) != Checksum(body))
				return false;

			return RestoreBody(body, true);
		}
	}

	// Identifies both sections without allocating or touching live state.
	private static bool ReadStateSections(Span<uint8> body, out int rigidLength, out Span<uint8> soft, out Span<uint8> fluid, out StateSettings saved)
	{
		rigidLength = 0;
		soft = default;
		fluid = default;
		saved = default;
		if (body.Length < StateSuffixSize)
			return false;
		int end = body.Length - StateSuffixSize;
		uint64 softLength = ReadLittle(body, end, 4);
		uint64 fluidLength = ReadLittle(body, end + 4, 4);
		if (softLength + fluidLength > (uint64)end || !ReadStateSettings(body.Slice(end + 8), out saved))
			return false;
		rigidLength = end - (int)(softLength + fluidLength);
		soft = body.Slice(rigidLength, (int)softLength);
		fluid = body.Slice(rigidLength + (int)softLength, (int)fluidLength);
		return true;
	}

	// The caller holds syncMonitor. Internal snapshots already passed validation
	// at capture, but a soft restore can still fail to acquire a runtime owner.
	private bool RestoreBody(Span<uint8> body, bool external = false, bool restoreConfig = true)
	{
		if (!ReadStateSections(body, let rigidLength, let soft, let fluid, let saved))
			return false;

		bool undoRequired = external || soft.Length != 0 || fluid.Length != 0;
		int undoLength = 0;
		if (undoRequired)
		{
			// Only the rigid arrays are changed before validation finishes.
			PhysicsSnapshot.Save(storage, shapes, joints, tickCount, warmStartImpulses, pairStates, stateBuffer);
			undoLength = stateBuffer.Count;
		}

		WorldSoftBodies restored = null;
		WorldFluids restoredFluid = null;
		uint64 restoredTick;
		if (!PhysicsSnapshot.Restore(storage, shapes, joints, out restoredTick, warmStartImpulses, pairStates, body.Slice(0, rigidLength))
			|| (external && !StateValidator.Check(storage, shapes, joints, pairStates, saved.lastToken, stateMarks))
			|| !SoftBodyState.Read(this, soft, out restored)
			|| !FluidState.Read(this, fluid, out restoredFluid)
			|| (restoredFluid != null && !restoredFluid.FitsWith(restored)))
		{
			delete restored;
			delete restoredFluid;
			if (undoRequired)
			{
				Span<uint8> undo = stateBuffer;
				uint64 undoTick;
				bool undone = PhysicsSnapshot.Restore(storage, shapes, joints, out undoTick, warmStartImpulses, pairStates, undo.Slice(0, undoLength));
				Runtime.Assert(undone);
				queryTreeStale = true;
			}
			return false;
		}

		delete softBodies;
		softBodies = restored;
		delete fluids;
		fluids = restoredFluid;
		if (restoreConfig)
		{
			worldGravity = saved.config.gravity;
			stepDeltaTime = saved.config.deltaTime;
			worldBounds = saved.config.bounds;
			useWorldBounds = saved.config.useBounds;
			worldBoundsMode = saved.config.boundsMode;
			maxCoordinate = saved.config.maxCoordinate;
			solverTunables = saved.config.settings;
			fixedOnlyAutomaticCcd = saved.config.fixedOnlyCcd;
		}
		TokenSource.AdvanceTo(saved.lastToken);
		FinishRestore(restoredTick);
		return true;
	}

	// The world settings SaveState carries after the snapshot.
	private struct StateSettings
	{
		public WorldConfig config;
		public uint32 lastToken;
	}

	private static bool ReadStateSettings(Span<uint8> trailer, out StateSettings saved)
	{
		saved = default;
		saved.config.settings = .();
		PhysicsSnapshot.Reader reader = .(trailer);
		uint8 boundsMode = default;
		if (!reader.ReadVector(out saved.config.gravity) || !reader.ReadFloat(out saved.config.deltaTime)
			|| !reader.ReadAABB(out saved.config.bounds) || !reader.ReadBool(out saved.config.useBounds)
			|| !reader.ReadU8(out boundsMode) || !reader.ReadFloat(out saved.config.maxCoordinate)
			|| !reader.ReadI32(out saved.config.settings.velocityIterations) || !reader.ReadI32(out saved.config.settings.positionIterations)
			|| !reader.ReadI32(out saved.config.settings.subSteps) || !reader.ReadFloat(out saved.config.settings.contactHertz)
			|| !reader.ReadFloat(out saved.config.settings.contactDampingRatio) || !reader.ReadFloat(out saved.config.settings.maxCorrection)
			|| !reader.ReadFloat(out saved.config.settings.restitutionThreshold) || !reader.ReadFloat(out saved.config.settings.jointRecovery)
			|| !reader.ReadFloat(out saved.config.settings.linearSleepThreshold) || !reader.ReadFloat(out saved.config.settings.angularSleepThreshold)
			|| !reader.ReadFloat(out saved.config.settings.speculativeDistance) || !reader.ReadBool(out saved.config.settings.internalEdgeRemoval)
			|| !reader.ReadU32(out saved.lastToken) || !reader.ReadBool(out saved.config.fixedOnlyCcd))
			return false;
		saved.config.boundsMode = (WorldBoundsMode)boundsMode;
		Vector2D gravity = saved.config.gravity;
		float deltaTime = saved.config.deltaTime;
		return saved.config.settings.IsValid && deltaTime > 0.0f && deltaTime <= float.MaxValue
			&& Math.Abs(gravity.x) <= float.MaxValue && Math.Abs(gravity.y) <= float.MaxValue
			&& !saved.config.maxCoordinate.IsNaN
			&& boundsMode <= (uint8)WorldBoundsMode.Unbounded && saved.lastToken <= MaxStateToken;
	}

	private void BuildState(List<uint8> output = null)
	{
		let buffer = output ?? stateBuffer;
		PhysicsSnapshot.Save(storage, shapes, joints, tickCount, warmStartImpulses, pairStates, buffer);

		int rigidLength = buffer.Count;
		PhysicsSnapshot.Writer writer = .(buffer, false);
		if (softBodies != null)
			SoftBodyState.Write(softBodies, ref writer);
		int softEnd = buffer.Count;
		if (fluids != null)
			FluidState.Write(fluids, ref writer);
		int fluidEnd = buffer.Count;
		writer.WriteI32(softEnd - rigidLength);
		writer.WriteI32(fluidEnd - softEnd);
		writer.WriteVector(worldGravity);
		writer.WriteFloat(stepDeltaTime);
		writer.WriteAABB(worldBounds);
		writer.WriteBool(useWorldBounds);
		writer.WriteU8((uint8)worldBoundsMode);
		writer.WriteFloat(maxCoordinate);
		writer.WriteI32(solverTunables.velocityIterations);
		writer.WriteI32(solverTunables.positionIterations);
		writer.WriteI32(solverTunables.subSteps);
		writer.WriteFloat(solverTunables.contactHertz);
		writer.WriteFloat(solverTunables.contactDampingRatio);
		writer.WriteFloat(solverTunables.maxCorrection);
		writer.WriteFloat(solverTunables.restitutionThreshold);
		writer.WriteFloat(solverTunables.jointRecovery);
		writer.WriteFloat(solverTunables.linearSleepThreshold);
		writer.WriteFloat(solverTunables.angularSleepThreshold);
		writer.WriteFloat(solverTunables.speculativeDistance);
		writer.WriteBool(solverTunables.internalEdgeRemoval);
		writer.WriteU32(TokenSource.Last);
		writer.WriteBool(fixedOnlyAutomaticCcd);
	}

	private static void WriteLittle(Span<uint8> output, int offset, uint64 value, int byteCount)
	{
		for (int i < byteCount)
			output[offset + i] = (uint8)(value >> (i * 8));
	}

	private static uint64 ReadLittle(Span<uint8> data, int offset, int byteCount)
	{
		uint64 value = 0;
		for (int i < byteCount)
			value |= (uint64)data[offset + i] << (i * 8);
		return value;
	}

	private uint64 HashSoftState(uint64 seed)
	{
		if (softBodies == null)
			return seed;
		PhysicsSnapshot.Writer writer = .(softBodies.hashBuffer);
		SoftBodyState.Write(softBodies, ref writer);
		return Checksum(softBodies.hashBuffer, seed);
	}

	private uint64 HashFluidState(uint64 seed)
	{
		if (fluids == null)
			return seed;
		PhysicsSnapshot.Writer writer = .(fluids.hashBuffer);
		FluidState.Write(fluids, ref writer);
		return Checksum(fluids.hashBuffer, seed);
	}

	private static uint64 Checksum(Span<uint8> data, uint64 seed = PhysicsMath.FnvOffsetBasis)
	{
		uint64 hash = seed;
		for (uint8 value in data)
			hash = (hash ^ value) &* 0x100000001B3UL;
		return hash;
	}
}
