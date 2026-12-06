using System;
using System.Collections;
using System.Reflection;
using Stampede2D.Bodies;
using Stampede2D.Deformables;
using Stampede2D.Fluids;
using Stampede2D.Joints;
using Stampede2D.Serialization;

namespace Stampede2D;

// Host state a checkpoint carries next to the world: gameplay data, characters,
// anything a replay needs. The caller keeps ownership. Hooks run under the world
// lock and must not change the world.
public interface ICheckpointPayload
{
	// Stable names for the data and its layout. Bump the version on layout changes.
	uint32 PayloadId { get; }
	uint32 PayloadVersion { get; }
	// Appends this payload's bytes; output holds nothing else.
	void Save(List<uint8> output);
	// Checks everything Apply relies on, without changing anything.
	bool Validate(Span<uint8> data);
	// Called only with bytes Validate accepted, after the world was restored.
	void Apply(Span<uint8> data);
}

public enum CheckpointResult
{
	Ok,
	TooLarge,
	BadHeader, // magic, length or checksum
	UnsupportedVersion,
	Corrupt,
	FilterMismatch,
	ConfigMismatch,
	DuplicatePayload,
	MissingPayloadHandler, // the checkpoint holds a payload the caller gave no hook for
	MissingPayload, // the caller gave a hook the checkpoint holds no data for
	PayloadVersionMismatch,
	PayloadRejected
}

public struct CheckpointInfo
{
	public uint64 tick;
	public uint64 sequence;
	public uint64 configFingerprint;
	public uint64 filterId;
	public bool hasFilter;
}

// A replay checkpoint: SaveState bytes plus what it leaves to the host. Layout
// (little-endian): magic u32, version u32, total length u32, FNV-1a64 of the
// rest; fingerprint u64, tick u64, sequence u64, filter installed u8, filter id
// u64, next local sequence id u32; state length u32 + SaveState bytes; command
// count u32 + commands; payload count u32 + (id u32, version u32, length u32,
// bytes) each. As defensive as RestoreState, and no more: not authentication.
extension PhysicsWorld
{
	public const uint32 CheckpointMagic = 0x43324850; // "PH2C"
	// Bump when the layout or any PhysicsCommand field changes.
	public const uint32 CheckpointVersion = 7;
	public const int MaxCheckpointCommands = 16384;
	public const int MaxCheckpointPayloads = 64;
	public const int MaxCheckpointPayloadBytes = 1 << 20;
	private const int CheckpointHeaderSize = 20;

	// Replaces output with a checkpoint of this world. Take it between steps.
	// sequence is the host's own input or message counter, stored as is. The world
	// state is limited by maxStateBytes. output is left empty unless Ok.
	public CheckpointResult SaveCheckpoint(List<uint8> output, uint64 sequence = 0, Span<ICheckpointPayload> payloads = default)
	{
		using (syncMonitor.Enter())
		{
			output.Clear();
			let pending = commands.[Friend]pending;
			if (pending.Count > MaxCheckpointCommands || payloads.Length > MaxCheckpointPayloads)
				return .TooLarge;
			for (int i < payloads.Length)
				for (int j < i)
					if (payloads[i].PayloadId == payloads[j].PayloadId)
						return .DuplicatePayload;
			BuildState();
			int stateLength = StateHeaderSize + stateBuffer.Count;
			if (stateLength > maxStateBytes)
				return .TooLarge;

			PhysicsSnapshot.Writer writer = .(output);
			writer.WriteU32(CheckpointMagic);
			writer.WriteU32(CheckpointVersion);
			writer.WriteU32(0); // total length and checksum, filled in last
			writer.WriteU64(0);
			writer.WriteU64(ComputeConfigFingerprint());
			writer.WriteU64(tickCount);
			writer.WriteU64(sequence);
			writer.WriteBool(contactFilter != null);
			writer.WriteU64(contactFilter != null ? contactFilterId : 0UL);
			writer.WriteU32(commands.[Friend]nextSequenceId);

			writer.WriteU32((uint32)stateLength);
			int stateStart = output.Count;
			output.GrowUninitialized(stateLength);
			SaveState(Span<uint8>(output.Ptr + stateStart, stateLength));

			writer.WriteU32((uint32)pending.Count);
			for (var command in pending)
				WriteFields(output, typeof(PhysicsCommand), (uint8*)&command);

			writer.WriteU32((uint32)payloads.Length);
			List<uint8> bytes = scope .();
			for (let payload in payloads)
			{
				bytes.Clear();
				payload.Save(bytes);
				if (bytes.Count > MaxCheckpointPayloadBytes)
				{
					output.Clear();
					return .TooLarge;
				}
				writer.WriteU32(payload.PayloadId);
				writer.WriteU32(payload.PayloadVersion);
				writer.WriteU32((uint32)bytes.Count);
				output.AddRange(bytes);
			}

			Span<uint8> all = output;
			WriteLittle(all, 8, (uint64)output.Count, 4);
			WriteLittle(all, 12, Checksum(all.Slice(CheckpointHeaderSize)), 8);
			return .Ok;
		}
	}

	// Reads the envelope only (tick, sequence, compatibility ids).
	public static CheckpointResult ReadCheckpointInfo(Span<uint8> data, out CheckpointInfo info)
	{
		PhysicsSnapshot.Reader reader;
		uint32 nextSequenceId;
		return OpenCheckpoint(data, out reader, out info, out nextSequenceId);
	}

	private static CheckpointResult OpenCheckpoint(Span<uint8> data, out PhysicsSnapshot.Reader reader, out CheckpointInfo info, out uint32 nextSequenceId)
	{
		reader = default;
		info = default;
		nextSequenceId = 0;
		if (data.Length < CheckpointHeaderSize || ReadLittle(data, 0, 4) != CheckpointMagic)
			return .BadHeader;
		if (ReadLittle(data, 4, 4) != CheckpointVersion)
			return .UnsupportedVersion;
		if (ReadLittle(data, 8, 4) != (uint64)data.Length
			|| ReadLittle(data, 12, 8) != Checksum(data.Slice(CheckpointHeaderSize)))
			return .BadHeader;
		reader = .(data.Slice(CheckpointHeaderSize));
		if (!reader.ReadU64(out info.configFingerprint) || !reader.ReadU64(out info.tick)
			|| !reader.ReadU64(out info.sequence) || !reader.ReadBool(out info.hasFilter)
			|| !reader.ReadU64(out info.filterId) || !reader.ReadU32(out nextSequenceId) || nextSequenceId == 0)
			return .Corrupt;
		return .Ok;
	}

	// Restores world, pending commands (replacing the current ones) and payloads.
	// Anything but Ok leaves the world, its queue and the host untouched. The world
	// settings come from the checkpoint; the host-owned ones (contact filter and
	// id, reportFixedPairs, hostBehaviorId) must already match. Every stored
	// payload needs a hook and every hook needs a stored payload.
	public CheckpointResult RestoreCheckpoint(Span<uint8> data, Span<ICheckpointPayload> payloads = default)
	{
		using (syncMonitor.Enter())
		{
			PhysicsSnapshot.Reader reader;
			CheckpointInfo info;
			uint32 nextSequenceId;
			CheckpointResult opened = OpenCheckpoint(data, out reader, out info, out nextSequenceId);
			if (opened != .Ok)
				return opened;
			Span<uint8> body = data.Slice(CheckpointHeaderSize);

			int stateLength;
			if (!reader.ReadCount(out stateLength, 1) || stateLength < StateHeaderSize + StateSuffixSize
				|| stateLength > maxStateBytes)
				return .Corrupt;
			Span<uint8> state = body.Slice(reader.position, stateLength);
			// The envelope tick must be the one inside the snapshot (after its magic and version).
			if (ReadLittle(state, StateHeaderSize + 8, 8) != info.tick)
				return .Corrupt;
			reader.position += stateLength;

			int commandCount;
			if (!reader.ReadCount(out commandCount, 1) || commandCount > MaxCheckpointCommands)
				return .Corrupt;
			List<PhysicsCommand> restored = scope .();
			int fractureCount = 0;
			for (int i < commandCount)
			{
				PhysicsCommand command = default;
				if (!ReadFields(ref reader, typeof(PhysicsCommand), (uint8*)&command) || !ValidEnums(command))
					return .Corrupt;
				if (command.type == .Fracture && ++fractureCount > MaxPendingFractures)
					return .Corrupt;
				restored.Add(command);
			}

			int payloadCount;
			if (!reader.ReadCount(out payloadCount, 12) || payloadCount > MaxCheckpointPayloads)
				return .Corrupt;
			if (payloads.Length > MaxCheckpointPayloads)
				return .TooLarge;
			// Per hook: where its bytes are. Offset 0 is never a payload.
			int[MaxCheckpointPayloads] offsets = default;
			int[MaxCheckpointPayloads] lengths = default;
			CheckpointResult hooks = .Ok;
			for (int i < payloadCount)
			{
				uint32 id = 0;
				uint32 version = 0;
				int length = 0;
				if (!reader.ReadU32(out id) || !reader.ReadU32(out version) || !reader.ReadCount(out length, 1)
					|| length > MaxCheckpointPayloadBytes)
					return .Corrupt;
				int index = 0;
				while (index < payloads.Length && payloads[index].PayloadId != id)
					index++;
				if (index == payloads.Length)
					hooks = .MissingPayloadHandler;
				else if (offsets[index] != 0)
					return .DuplicatePayload;
				else
				{
					if (payloads[index].PayloadVersion != version)
						hooks = .PayloadVersionMismatch;
					offsets[index] = reader.position;
					lengths[index] = length;
				}
				reader.position += length;
			}
			if (reader.position != body.Length)
				return .Corrupt;

			if (info.hasFilter != (contactFilter != null) || (info.hasFilter && info.filterId != contactFilterId))
				return .FilterMismatch;
			if (!ReadStateSections(state.Slice(StateHeaderSize), ?, let soft, let fluid, let saved))
				return .Corrupt;
			PhysicsSnapshot.Reader softReader = .(soft);
			SoftBodySettings softSettings = default;
			bool softEnabled = soft.Length != 0;
			if (softEnabled && !SoftBodyState.ReadSettings(ref softReader, out softSettings))
				return .Corrupt;
			PhysicsSnapshot.Reader fluidReader = .(fluid);
			FluidSettings fluidSettings = default;
			bool fluidEnabled = fluid.Length != 0;
			if (fluidEnabled && !FluidState.ReadSettings(ref fluidReader, out fluidSettings))
				return .Corrupt;
			if (HashConfiguration(saved.config, softEnabled, softSettings, fluidEnabled, fluidSettings) != info.configFingerprint)
				return .ConfigMismatch;

			if (hooks != .Ok)
				return hooks;
			for (int i < payloads.Length)
			{
				for (int j < i)
					if (payloads[i].PayloadId == payloads[j].PayloadId)
						return .DuplicatePayload;
				if (offsets[i] == 0)
					return .MissingPayload;
				if (!payloads[i].Validate(body.Slice(offsets[i], lengths[i])))
					return .PayloadRejected;
			}

			// Last check and first change: RestoreState is itself all or nothing.
			if (!RestoreState(state))
				return .Corrupt;
			// The saved queue includes pending joint breaks with their original order.
			commands.Clear();
			for (let command in restored)
				commands.Enqueue(command);
			commands.[Friend]nextSequenceId = nextSequenceId;
			for (int i < payloads.Length)
				payloads[i].Apply(body.Slice(offsets[i], lengths[i]));
			return .Ok;
		}
	}

	private static bool ValidEnums(PhysicsCommand command)
		=> command.type <= .Fracture && command.auxDef.type <= .Generic
			&& command.genericDef.linearX.mode <= .Motor && command.genericDef.linearY.mode <= .Motor
			&& command.genericDef.angular.mode <= .Motor;

	// Vectors and handles have no padding and are copied whole. Reflecting them
	// would also change the field names DiffState reports.
	private static bool IsComposite(Type type)
		=> type.IsStruct && !type.IsPrimitive && !type.IsEnum && type != typeof(Vector2D)
			&& type != typeof(BodyId) && type != typeof(ShapeId) && type != typeof(JointId);

	// Member by member over [Reflect] structs, so padding never reaches the bytes.
	// Leaves are stored as their in-memory (little-endian) bytes, so none may be
	// pointer sized (int, uint).
	private static void WriteFields(List<uint8> output, Type type, uint8* value)
	{
		if (IsComposite(type))
		{
			bool reflected = false;
			for (let member in ((TypeInstance)type).GetFields())
			{
				if (member.IsStatic || member.IsConst)
					continue;
				reflected = true;
				WriteFields(output, member.FieldType, value + member.MemberOffset);
			}
			// A struct without [Reflect] would silently drop out of the checkpoint.
			Runtime.Assert(reflected);
			return;
		}
		output.AddRange(Span<uint8>(value, type.Size));
	}

	private static bool ReadFields(ref PhysicsSnapshot.Reader reader, Type type, uint8* value)
	{
		if (IsComposite(type))
		{
			for (let member in ((TypeInstance)type).GetFields())
			{
				if (!member.IsStatic && !member.IsConst
					&& !ReadFields(ref reader, member.FieldType, value + member.MemberOffset))
					return false;
			}
			return true;
		}
		for (int i < type.Size)
			if (!reader.ReadU8(out value[i]))
				return false;
		return type != typeof(bool) || *value <= 1;
	}
}

// Ready-made payload for one CharacterController2D (configuration, state and
// outputs). The character must outlive the hook.
public class CharacterCheckpoint : ICheckpointPayload
{
	private uint32 id;
	private CharacterController2D* character;

	public this(uint32 id, CharacterController2D* character)
	{
		this.id = id;
		this.character = character;
	}

	public uint32 PayloadId => id;
	public uint32 PayloadVersion => 1;

	public void Save(List<uint8> output)
	{
		PhysicsWorld.[Friend]WriteFields(output, typeof(CharacterController2D), (uint8*)character);
	}

	public bool Validate(Span<uint8> data)
	{
		CharacterController2D loaded;
		return Load(data, out loaded);
	}

	public void Apply(Span<uint8> data)
	{
		CharacterController2D loaded;
		if (Load(data, out loaded))
			*character = loaded;
	}

	private static bool Load(Span<uint8> data, out CharacterController2D loaded)
	{
		loaded = .();
		PhysicsSnapshot.Reader reader = .(data);
		return PhysicsWorld.[Friend]ReadFields(ref reader, typeof(CharacterController2D), (uint8*)&loaded)
			&& reader.position == data.Length
			&& Math.Abs(loaded.position.x) <= float.MaxValue && Math.Abs(loaded.position.y) <= float.MaxValue;
	}
}
