using System;
using System.Collections;
using Stampede2D.Serialization;

namespace Stampede2D;

public struct ReplayCaptureInfo
{
	public CheckpointInfo checkpoint;
	public uint64 seed;
	public float deltaTime;
	public uint64 hostBehaviorId;
	public bool reportFixedPairs;
}

extension PhysicsWorld
{
	public const uint32 ReplayCaptureVersion = 1;
	public const int MaxReplayCaptureBytes = 128 << 20;
	private const uint32 ReplayCaptureMagic = 0x44324850; // "PH2D"
	private const int ReplayCaptureChecksumOffset = 20;
	private const int ReplayCaptureMetadataOffset = 28;
	private const int ReplayCaptureHeaderSize = 49;

	// Save immediately before the step to investigate. Seed is host-provided
	// metadata. Any mutable RNG state or other host data belongs in payloads.
	public CheckpointResult SaveReplayCapture(List<uint8> output, float deltaTime, uint64 seed,
		Span<ICheckpointPayload> payloads = default)
	{
		using (syncMonitor.Enter())
		{
			output.Clear();
			if (!IsPositive(deltaTime))
				return .Corrupt;

			List<uint8> checkpoint = scope .();
			CheckpointResult saved = SaveCheckpoint(checkpoint, payloads: payloads);
			if (saved != .Ok)
				return saved;
			if (checkpoint.Count > MaxReplayCaptureBytes - ReplayCaptureHeaderSize)
				return .TooLarge;

			output.Reserve(ReplayCaptureHeaderSize + checkpoint.Count);
			PhysicsSnapshot.Writer writer = .(output);
			writer.WriteU32(ReplayCaptureMagic);
			writer.WriteU32(ReplayCaptureVersion);
			writer.WriteU32(Stampede2D.Version.Major);
			writer.WriteU32(Stampede2D.Version.Minor);
			writer.WriteU32(Stampede2D.Version.Patch);
			writer.WriteU64(0);
			writer.WriteU64(seed);
			writer.WriteFloat(deltaTime);
			writer.WriteU64(hostBehaviorId);
			writer.WriteBool(reportFixedPairs);
			output.AddRange(checkpoint);
			Span<uint8> bytes = output;
			WriteLittle(bytes, ReplayCaptureChecksumOffset, Checksum(bytes.Slice(ReplayCaptureMetadataOffset)), 8);
			return .Ok;
		}
	}

	// Checks both envelopes. RestoreReplayCapture validates the full checkpoint.
	public static CheckpointResult ReadReplayCaptureInfo(Span<uint8> data, out ReplayCaptureInfo info)
	{
		info = default;
		if (data.Length <= ReplayCaptureHeaderSize)
			return .BadHeader;
		if (data.Length > MaxReplayCaptureBytes)
			return .TooLarge;
		if (ReadLittle(data, 0, 4) != ReplayCaptureMagic)
			return .BadHeader;
		if (ReadLittle(data, 4, 4) != ReplayCaptureVersion || ReadLittle(data, 8, 4) != Stampede2D.Version.Major
			|| ReadLittle(data, 12, 4) != Stampede2D.Version.Minor || ReadLittle(data, 16, 4) != Stampede2D.Version.Patch)
			return .UnsupportedVersion;
		if (ReadLittle(data, ReplayCaptureChecksumOffset, 8) != Checksum(data.Slice(ReplayCaptureMetadataOffset)))
			return .BadHeader;

		ReplayCaptureInfo parsed = default;
		PhysicsSnapshot.Reader reader = .(data.Slice(ReplayCaptureMetadataOffset));
		if (!reader.ReadU64(out parsed.seed) || !reader.ReadFloat(out parsed.deltaTime)
			|| !IsPositive(parsed.deltaTime) || !reader.ReadU64(out parsed.hostBehaviorId)
			|| !reader.ReadBool(out parsed.reportFixedPairs))
			return .Corrupt;
		CheckpointResult result = ReadCheckpointInfo(data.Slice(ReplayCaptureHeaderSize), out parsed.checkpoint);
		if (result == .Ok)
			info = parsed;
		return result;
	}

	// Install the matching host's settings, filter and payload hooks first.
	// On success the caller can run Step(info.deltaTime) with diagnostics enabled.
	public CheckpointResult RestoreReplayCapture(Span<uint8> data, out ReplayCaptureInfo info,
		Span<ICheckpointPayload> payloads = default)
	{
		using (syncMonitor.Enter())
		{
			info = default;
			CheckpointResult opened = ReadReplayCaptureInfo(data, let parsed);
			if (opened != .Ok)
				return opened;
			if (hostBehaviorId != parsed.hostBehaviorId || reportFixedPairs != parsed.reportFixedPairs)
				return .ConfigMismatch;

			CheckpointResult restored = RestoreCheckpoint(data.Slice(ReplayCaptureHeaderSize), payloads);
			if (restored == .Ok)
			{
				info = parsed;
				ccdWitnessCount = 0;
				stepDebugStats = default;
			}
			return restored;
		}
	}
}
