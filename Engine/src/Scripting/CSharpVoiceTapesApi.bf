using System;

namespace Tallow;

/// Voice recorders and tapes for C# (Managed/Tallow.API/VoiceTapes.cs).
[CSharpExpose]
static class CSharpVoiceTapes
{
	static NetWriter sFinished = new .() ~ delete _;

	/// entity 0: the point. Returns the recorder's id, 0 when this is not the server or the object is missing.
	[CSharpExpose]
	public static int32 Record(uint64 session, uint64 entity, Vector3 position, float range, bool sounds)
	{
		let object = entity != 0 ? CSharpRuntime.PhysicsObject(session, entity) : null;
		if (entity != 0 && object == null)
			return 0;
		return VoiceTapes.Record(CSharpRuntime.PhysicsScene(session), object?.Id ?? 0, object?.Transform.Position ?? position, range, sounds);
	}

	/// Ends a recording: how many bytes it is, for CopyFinished; -1 when there is none of that id.
	[CSharpExpose]
	public static int32 Finish(int32 id)
	{
		sFinished.Clear();
		return VoiceTapes.Finish(id, sFinished) ? (int32)sFinished.Data.Count : -1;
	}

	[CSharpExpose]
	public static void CopyFinished(Span<uint8> buffer)
	{
		let count = Math.Min(buffer.Length, sFinished.Data.Count);
		for (int i < count)
			buffer[i] = sFinished.Data[i];
		sFinished.Clear();
	}

	/// The recording's length in seconds, -1 when the bytes are not one.
	[CSharpExpose]
	public static float Length(Span<uint8> recording)
	{
		let read = scope VoiceRecording();
		return read.Load(recording) ? read.length * VoiceTapes.FrameSeconds : -1;
	}

	[CSharpExpose]
	public static int32 Place(uint64 session, uint64 entity, Vector3 position, Span<uint8> recording)
	{
		let object = entity != 0 ? CSharpRuntime.PhysicsObject(session, entity) : null;
		if (entity != 0 && object == null)
			return 0;
		return VoiceTapes.Place(CSharpRuntime.PhysicsScene(session), object?.Id ?? 0, position, recording);
	}

	[CSharpExpose]
	public static void Set(int32 id, float volume, float minDistance, float audibleRange, float bufferRange, Vector3 bufferOffset)
	{
		let tape = VoiceTapes.Find(id);
		if (tape == null)
			return;
		tape.volume = volume;
		tape.minDistance = minDistance;
		tape.audibleRange = audibleRange;
		tape.bufferRange = bufferRange;
		tape.bufferOffset = bufferOffset;
		tape.changed = true;
	}

	/// command: 0 stop, 1 play from seconds, 2 send it ahead to those in range, 3 stop sending it ahead, 4 remove.
	[CSharpExpose]
	public static void Command(int32 id, int32 command, float seconds)
	{
		let tape = VoiceTapes.Find(id);
		if (tape == null)
			return;
		switch (command)
		{
		case 0,1:
			tape.playing = command == 1;
			tape.time = command == 1 ? Math.Clamp(seconds / VoiceTapes.FrameSeconds, 0, tape.recording.length) : 0;
			tape.changed = true;
		case 2: tape.buffering = true;
		case 3: tape.buffering = false;
		case 4: VoiceTapes.Remove(id);
		}
	}

	/// Where it is in the recording, in seconds; -1 when it is not playing, -2 when it is gone.
	[CSharpExpose]
	public static float Time(int32 id)
	{
		let tape = VoiceTapes.Find(id);
		return tape == null ? -2 : tape.playing ? tape.time * VoiceTapes.FrameSeconds : -1;
	}
}
