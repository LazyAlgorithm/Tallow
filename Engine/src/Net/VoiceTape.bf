using System;
using System.Collections;

namespace Tallow;

/// Speech recorded at a point of the world: every voice heard there as it was sent (Opus, 20 ms a frame), with when it
/// was said and how loud it was at that point. About 3 kB for each second of one person talking.
class VoiceRecording
{
	public struct Frame
	{
		/// In frames from the start; the offset and length of its speech in the data.
		public int32 time, offset;
		public uint16 length;
		/// Whose voice it is, counted from 0, and how loud, 255 as spoken.
		public uint8 voice, gain;
	}

	const uint32 Magic = 0x31545654; // "TVT1"
	public const int MaxVoices = 32;
	/// An hour: what a recording can hold at most.
	public const int32 MaxFrames = 180000;

	public List<Frame> frames = new .() ~ delete _;
	public List<uint8> data = new .() ~ delete _;
	/// In frames, silence at the end included.
	public int32 length;

	public Span<uint8> Speech(Frame frame) => .(data.Ptr + frame.offset, frame.length);

	public void Add(int32 time, uint8 voice, uint8 gain, Span<uint8> speech)
	{
		// In order of time: voices arrive a little before or after each other.
		int at = frames.Count;
		while (at > 0 && frames[at - 1].time > time) at--;
		frames.Insert(at, Frame() { time = time, offset = (int32)data.Count, length = (uint16)speech.Length, voice = voice, gain = gain });
		data.AddRange(speech);
		length = Math.Max(length, time + 1);
	}

	/// The first frame at or after a time.
	public int IndexAt(int32 time)
	{
		int low = 0, high = frames.Count;
		while (low < high)
		{
			let middle = (low + high) / 2;
			if (frames[middle].time < time) low = middle + 1;
			else high = middle;
		}
		return low;
	}

	public void Save(NetWriter writer)
	{
		writer.Write(Magic);
		writer.Write(length);
		writer.Write((int32)frames.Count);
		for (let frame in frames)
			WriteFrame(writer, frame);
	}

	/// What Save wrote. False, and nothing read, when the bytes are not a whole recording.
	public bool Load(Span<uint8> bytes)
	{
		frames.Clear();
		data.Clear();
		length = 0;
		var reader = NetReader(bytes.Ptr, bytes.Length);
		let magic = reader.Read<uint32>();
		let total = reader.Read<int32>();
		let count = reader.Read<int32>();
		bool ok = reader.Ok && magic == Magic && total >= 0 && total <= MaxFrames && count >= 0;
		for (int32 i = 0; ok && i < count; i++)
			ok = ReadFrame(ref reader) && frames.Back.time < total && (i == 0 || frames[i - 1].time <= frames[i].time);
		length = total;
		if (!ok || reader.Remaining != 0)
		{
			frames.Clear();
			data.Clear();
			length = 0;
			return false;
		}
		return true;
	}

	public void WriteFrame(NetWriter writer, Frame frame)
	{
		writer.Write(frame.time);
		writer.Write(frame.voice);
		writer.Write(frame.gain);
		writer.Write(frame.length);
		writer.Data.AddRange(Speech(frame));
	}

	/// Adds the next frame of a file or message at the end.
	public bool ReadFrame(ref NetReader reader)
	{
		Frame frame = .();
		frame.time = reader.Read<int32>();
		frame.voice = reader.Read<uint8>();
		frame.gain = reader.Read<uint8>();
		frame.length = reader.Read<uint16>();
		if (!reader.Ok || frame.time < 0 || frame.voice >= MaxVoices || frame.length == 0 || frame.length > VoiceChat.MaxPacket || reader.Remaining < frame.length)
			return false;
		frame.offset = (int32)data.Count;
		data.AddRange(.(reader.Start + reader.Position, frame.length));
		reader.Skip(frame.length);
		frames.Add(frame);
		return true;
	}
}

/// Recording voices at a point of the world and playing them back from one, for VoiceRecorder and VoiceTape in C#
/// (Managed/Tallow.API/VoiceTapes.cs). The server records, keeps the recordings and sends each client only the tapes
/// it is in the Buffer Range of, a few seconds ahead of what is playing.
static class VoiceTapes
{
	[CLink] static extern void* tn_audio_stream_create(int32 group, int32 positioned);
	[CLink] static extern int32 tn_audio_stream_push(void* source, float* samples, int32 count);
	[CLink] static extern int32 tn_audio_stream_queued(void* source);
	[CLink] static extern void* tn_voice_decoder_create();
	[CLink] static extern void tn_voice_decoder_destroy(void* decoder);
	[CLink] static extern int32 tn_voice_decode(void* decoder, uint8* packet, int32 length, float* output, int32 recover);

	/// In place of the speaker in a voice message from the server: it is about a tape.
	public const int32 Marker = -1;
	public const float FrameSeconds = (float)VoiceChat.FrameSize / VoiceChat.SampleRate;
	/// How far ahead of what is playing the speech is sent, in frames (5 seconds).
	const int32 Ahead = 250;
	/// Sounds are given to the mixer this long before they are due, in frames.
	const int32 Lead = 6;
	/// The most sent to one client in one frame of the game, in bytes: a message that is never split.
	const int MessageSize = 1000;

	enum Message : uint8 { Place, Play, Speech, Remove }

	/// A place in the world: a point, or an object and where it last was.
	public struct Spot
	{
		public uint32 object;
		public Vector3 position;

		public bool Follow(Scene scene) mut
		{
			if (object == 0)
				return true;
			let found = scene.FindById(object);
			if (found == null)
				return false;
			position = found.Transform.Position;
			return true;
		}
	}

	class Recorder
	{
		public int32 id;
		public Spot spot;
		public float range;
		public float time;
		public VoiceRecording recording = new .() ~ delete _;
		/// Each voice by its player: its number here, and the sequence number and time its speech is counted from.
		public Dictionary<int32, (uint8 voice, uint16 sequence, int32 time)> voices = new .() ~ delete _;
	}

	/// Where a client is with a tape: what it was sent, in frames.
	public class Listener
	{
		public int32 from, to;
		public bool told;
		public Vector3 position;
	}

	public class Tape
	{
		public int32 id;
		public Spot spot;
		public VoiceRecording recording = new .() ~ delete _;
		public float volume = 1, minDistance = 1, audibleRange = 20, bufferRange = 40;
		public Vector3 bufferOffset;
		public bool buffering, playing;
		/// In frames.
		public float time;
		/// Settings or playing changed since clients were told.
		public bool changed;
		public Dictionary<int32, Listener> listeners = new .() ~ DeleteDictionaryAndValues!(_);
	}

	/// A tape as it is heard on this machine.
	class Heard
	{
		public VoiceRecording speech = new .() ~ delete _;
		public Vector3 position;
		public float volume, minDistance, audibleRange;
		public bool playing;
		public float time;
		public int32 length;
		public int next;
		public void*[VoiceRecording.MaxVoices] decoders, streams;

		public void Silence()
		{
			for (int i < VoiceRecording.MaxVoices)
			{
				if (streams[i] != null) Audio.tn_audio_source_destroy(streams[i]);
				if (decoders[i] != null) tn_voice_decoder_destroy(decoders[i]);
				streams[i] = decoders[i] = null;
			}
		}

		public ~this()
		{
			Silence();
		}
	}

	static Scene sScene;
	static int32 sNextId = 1;
	static List<Recorder> sRecorders = new .() ~ DeleteContainerAndItems!(_);
	static List<Tape> sTapes = new .() ~ DeleteContainerAndItems!(_);
	static Dictionary<int32, Heard> sHeard = new .() ~ DeleteDictionaryAndValues!(_);
	static NetWriter sMessage = new .() ~ delete _;

	/// Play stopped, or another scene plays.
	public static void Clear()
	{
		ClearAndDeleteItems!(sRecorders);
		ClearAndDeleteItems!(sTapes);
		for (let heard in sHeard.Values)
			delete heard;
		sHeard.Clear();
		sScene = null;
	}

	static void Use(Scene scene)
	{
		if (sScene == scene)
			return;
		Clear();
		sScene = scene;
	}

	static bool Serves(Scene scene) => scene != null && (scene.Network == null || scene.Network.Mode == .Offline || scene.Network.IsServer);

	// Recording

	/// Starts recording what is said within range of a point, or of an object as it moves. 0: not on the server.
	public static int32 Record(Scene scene, uint32 object, Vector3 position, float range)
	{
		if (!Serves(scene))
			return 0;
		Use(scene);
		let recorder = new Recorder();
		recorder.id = sNextId++;
		recorder.spot = .() { object = object, position = position };
		recorder.range = Math.Max(range, 0.01f);
		sRecorders.Add(recorder);
		return recorder.id;
	}

	/// Ends a recording and writes it out. False when there is none of that id.
	public static bool Finish(int32 id, NetWriter output)
	{
		for (let recorder in sRecorders)
		{
			if (recorder.id != id)
				continue;
			recorder.recording.length = Math.Max(recorder.recording.length, Math.Min((int32)(recorder.time / FrameSeconds), VoiceRecording.MaxFrames));
			recorder.recording.Save(output);
			@recorder.Remove();
			delete recorder;
			return true;
		}
		return false;
	}

	/// Server: a frame of a player's speech came in (VoiceChat.Relay).
	public static void Hear(NetworkManager network, int32 speaker, uint16 sequence, Span<uint8> speech)
	{
		if (sRecorders.IsEmpty || speech.Length == 0 || speech.Length > VoiceChat.MaxPacket)
			return;
		let player = network.PlayerObject(speaker);
		if (player == null || player.Scene != sScene)
			return;
		for (let recorder in sRecorders)
		{
			let distance = Vector3.Distance(player.Transform.Position, recorder.spot.position);
			if (distance >= recorder.range)
				continue;
			let now = (int32)(recorder.time / FrameSeconds);
			if (!recorder.voices.TryGetValue(speaker, var voice))
			{
				if (recorder.voices.Count >= VoiceRecording.MaxVoices)
					continue;
				voice = ((uint8)recorder.voices.Count, sequence, now);
			}
			var time = voice.time + (int16)(sequence - voice.sequence);
			// Frames come in bunches: their own numbers space them, until the two are far apart (a pause in the talking).
			if (Math.Abs(time - now) > 15)
			{
				voice.sequence = sequence;
				voice.time = time = now;
			}
			recorder.voices[speaker] = voice;
			if (time < 0 || time >= VoiceRecording.MaxFrames)
				continue;
			recorder.recording.Add(time, voice.voice, (uint8)Math.Clamp(255 * (1 - distance / recorder.range), 1, 255), speech);
		}
	}

	// Tapes

	/// Puts a recording in the world. 0: not on the server, or the bytes are not a recording.
	public static int32 Place(Scene scene, uint32 object, Vector3 position, Span<uint8> recording)
	{
		if (!Serves(scene))
			return 0;
		let tape = new Tape();
		if (!tape.recording.Load(recording))
		{
			delete tape;
			return 0;
		}
		Use(scene);
		tape.id = sNextId++;
		tape.spot = .() { object = object, position = position };
		tape.spot.Follow(scene);
		sTapes.Add(tape);
		return tape.id;
	}

	public static Tape Find(int32 id)
	{
		for (let tape in sTapes)
			if (tape.id == id) return tape;
		return null;
	}

	public static void Remove(int32 id)
	{
		let tape = Find(id);
		if (tape == null)
			return;
		for (let client in tape.listeners.Keys)
			TellRemoved(client, id);
		sTapes.Remove(tape);
		delete tape;
	}

	static void Begin(Message message, int32 id)
	{
		sMessage.Clear();
		sMessage.Write(Marker);
		sMessage.Write((uint8)message);
		sMessage.Write(id);
	}

	static void Send(int32 client)
	{
		let network = sScene.Network;
		if (client == (network?.LocalClientId ?? -1) || network == null || network.Mode == .Offline)
		{
			var reader = NetReader(sMessage.Data.Ptr, sMessage.Data.Count);
			reader.Skip(sizeof(int32));
			Take(ref reader);
		}
		else
			network.SendToClient(client, VoiceChat.MsgVoice, sMessage);
	}

	static void TellRemoved(int32 client, int32 id)
	{
		Begin(.Remove, id);
		Send(client);
	}

	/// Once a frame, from VoiceChat.Update.
	public static void Update(Scene scene, float deltaTime)
	{
		if (scene != sScene)
			return;
		if (!scene.IsPlaying)
		{
			Clear();
			return;
		}
		for (let recorder in sRecorders)
		{
			recorder.spot.Follow(scene);
			recorder.time += deltaTime;
		}
		if (!sTapes.IsEmpty)
			Serve(scene, deltaTime);
		for (let heard in sHeard.Values)
			Play(heard, deltaTime);
	}

	static void Serve(Scene scene, float deltaTime)
	{
		let network = scene.Network;
		let online = network != null && network.Mode != .Offline;
		let clients = scope List<int32>();
		if (online)
		{
			network.GetClientIds(clients);
			if (network.LocalClientId >= 0)
				clients.Add(network.LocalClientId);
		}
		else
			clients.Add(-1);
		for (int i = sTapes.Count - 1; i >= 0; i--)
		{
			let tape = sTapes[i];
			if (!tape.spot.Follow(scene))
			{
				// The object it was on is gone.
				Remove(tape.id);
				continue;
			}
			if (tape.playing)
			{
				tape.time += deltaTime / FrameSeconds;
				if (tape.time >= tape.recording.length)
				{
					tape.playing = false;
					tape.time = 0;
					tape.changed = true;
				}
			}
			for (let client in clients)
				Serve(tape, client, online ? network.PlayerObject(client) : null);
			let gone = scope List<int32>();
			for (let client in tape.listeners.Keys)
				if (!clients.Contains(client)) gone.Add(client);
			for (let client in gone)
				if (tape.listeners.GetAndRemove(client) case .Ok(let pair)) delete pair.value;
			tape.changed = false;
		}
	}

	/// Brings one client up to date with a tape: where it is, whether it plays, and the next of its speech.
	static void Serve(Tape tape, int32 client, GameObject player)
	{
		tape.listeners.TryGetValue(client, var listener);
		let centre = tape.spot.position + tape.bufferOffset;
		// A little further out again, so that one on the edge does not come and go. Without a character: everywhere.
		let range = Math.Max(tape.bufferRange, tape.audibleRange) * (listener != null ? 1.1f : 1);
		if (!(tape.buffering || tape.playing) || (player != null && Vector3.Distance(player.Transform.Position, centre) > range))
		{
			if (listener != null)
			{
				TellRemoved(client, tape.id);
				tape.listeners.Remove(client);
				delete listener;
			}
			return;
		}
		let now = (int32)tape.time;
		if (listener == null)
		{
			listener = new Listener();
			listener.from = listener.to = now;
			tape.listeners[client] = listener;
		}
		if (!listener.told || tape.changed || Vector3.Distance(listener.position, tape.spot.position) > 0.1f)
		{
			Begin(.Place, tape.id);
			sMessage.Write(tape.spot.position);
			sMessage.Write(tape.volume);
			sMessage.Write(tape.minDistance);
			sMessage.Write(tape.audibleRange);
			Send(client);
			listener.position = tape.spot.position;
		}
		if (!listener.told || tape.changed)
		{
			Begin(.Play, tape.id);
			sMessage.Write((uint8)(tape.playing ? 1 : 0));
			sMessage.Write(tape.time);
			sMessage.Write(tape.recording.length);
			Send(client);
		}
		listener.told = true;
		// It was played from elsewhere than what the client has: on from there.
		if (now < listener.from || now > listener.to)
			listener.from = listener.to = now;
		let until = Math.Min(now + Ahead, tape.recording.length);
		if (listener.to >= until)
			return;
		Begin(.Speech, tape.id);
		let frames = tape.recording.frames;
		var index = tape.recording.IndexAt(listener.to);
		let first = index;
		while (index < frames.Count && frames[index].time < until)
		{
			// All of a moment's voices go together, as what was sent is counted in moments.
			int size = 0;
			var end = index;
			while (end < frames.Count && frames[end].time == frames[index].time)
				size += frames[end++].length + 8;
			if (index > first && sMessage.Data.Count + size > MessageSize)
				break;
			for (; index < end; index++)
				tape.recording.WriteFrame(sMessage, frames[index]);
		}
		listener.to = index < frames.Count ? Math.Min(frames[index].time, until) : until;
		if (index > first)
			Send(client);
	}

	// Hearing

	/// Client: a message from the server about a tape.
	public static void Receive(Scene scene, ref NetReader reader)
	{
		Use(scene);
		Take(ref reader);
	}

	static void Take(ref NetReader reader)
	{
		let message = (Message)reader.Read<uint8>();
		let id = reader.Read<int32>();
		if (!reader.Ok)
			return;
		sHeard.TryGetValue(id, var heard);
		if (message == .Remove)
		{
			if (heard != null)
			{
				sHeard.Remove(id);
				delete heard;
			}
			return;
		}
		if (message == .Place)
		{
			let position = reader.Read<Vector3>();
			let volume = reader.Read<float>(), minDistance = reader.Read<float>(), audibleRange = reader.Read<float>();
			if (!reader.Ok)
				return;
			if (heard == null)
				sHeard[id] = heard = new Heard();
			heard.position = position;
			heard.volume = volume;
			heard.minDistance = minDistance;
			heard.audibleRange = audibleRange;
			return;
		}
		if (heard == null)
			return;
		if (message == .Play)
		{
			let playing = reader.Read<uint8>() != 0;
			let time = reader.Read<float>();
			let length = reader.Read<int32>();
			if (!reader.Ok)
				return;
			// Told again while it plays (a setting changed): it goes on where it is, unless it was moved.
			if (playing && heard.playing && Math.Abs(time - heard.time) < 25)
				return;
			heard.Silence();
			heard.playing = playing;
			heard.time = time;
			heard.length = length;
			heard.next = heard.speech.IndexAt((int32)time);
		}
		else if (message == .Speech)
		{
			while (reader.Remaining > 0)
			{
				if (!heard.speech.ReadFrame(ref reader))
					return;
				let frame = heard.speech.frames.PopBack();
				let at = heard.speech.IndexAt(frame.time);
				bool had = false;
				for (int i = at; i < heard.speech.frames.Count && heard.speech.frames[i].time == frame.time; i++)
					had |= heard.speech.frames[i].voice == frame.voice;
				if (had)
				{
					heard.speech.data.Count = frame.offset;
					continue;
				}
				heard.speech.frames.Insert(at, frame);
				if (at < heard.next)
					heard.next++;
			}
		}
	}

	/// For tests: whether a tape is known here, how much of its speech, and how much of that was played.
	public static (bool known, int buffered, int played) State(int32 id) =>
		sHeard.TryGetValue(id, let heard) ? (true, heard.speech.frames.Count, heard.next) : (false, 0, 0);

	static void Play(Heard heard, float deltaTime)
	{
		if (heard.playing)
		{
			let frames = heard.speech.frames;
			while (heard.next < frames.Count && frames[heard.next].time <= (int32)heard.time + Lead)
				Push(heard, frames[heard.next++]);
			heard.time += deltaTime / FrameSeconds;
			if (heard.time >= heard.length)
				heard.playing = false;
		}
		for (let stream in heard.streams)
			if (stream != null) Put(heard, stream);
	}

	static void Push(Heard heard, VoiceRecording.Frame frame)
	{
		if (Audio.Disabled || !Audio.Start())
			return;
		ref void* decoder = ref heard.decoders[frame.voice];
		ref void* stream = ref heard.streams[frame.voice];
		if (decoder == null)
			decoder = tn_voice_decoder_create();
		if (stream == null)
		{
			stream = tn_audio_stream_create((int32)AudioGroup.Voice, 1);
			if (stream != null)
			{
				Put(heard, stream);
				Audio.tn_audio_source_play(stream, 0);
			}
		}
		if (decoder == null || stream == null)
			return;
		float[VoiceChat.FrameSize] samples = ?;
		let got = tn_voice_decode(decoder, heard.speech.Speech(frame).Ptr, frame.length, &samples, 0);
		for (int i < got)
			samples[i] *= frame.gain / 255.0f;
		if (got > 0)
			tn_audio_stream_push(stream, &samples, got);
	}

	static void Put(Heard heard, void* stream)
	{
		var parameters = Audio.Defaults();
		parameters.volume = Math.Max(heard.volume, 0);
		parameters.spatial = 1;
		parameters.doppler = 0;
		parameters.minDistance = Math.Max(heard.minDistance, 0.01f);
		parameters.maxDistance = Math.Max(heard.audibleRange, parameters.minDistance + 0.01f);
		parameters.rolloffModel = (int32)AudioRolloff.Linear;
		parameters.reverbSend = Audio.ReverbLevel;
		parameters.position = heard.position;
		Audio.tn_audio_source_set(stream, &parameters);
		Audio.DirectionTo(heard.position, let azimuth, let elevation);
		Audio.tn_audio_source_direction(stream, azimuth, elevation);
	}
}

/// --voice-tape-test: a recording reads back as it was written, and nothing is read from a damaged one.
static class VoiceTapeTest
{
	public static int Run()
	{
		let made = scope VoiceRecording();
		uint8[3] speech = .(1, 2, 3);
		made.Add(4, 0, 255, speech);
		made.Add(9, 1, 20, .(&speech, 2));
		made.Add(6, 0, 255, .(&speech, 1)); // late
		let file = scope NetWriter();
		made.Save(file);
		let read = scope VoiceRecording();
		bool ok = true;
		void Check(bool passed, StringView what)
		{
			if (passed) return;
			ok = false;
			Console.WriteLine(scope $"FAIL: voice tape: {what}");
		}
		Check(read.Load(file.Data) && read.length == 10 && read.frames.Count == 3, "reads back");
		Check(read.frames.Count == 3 && read.frames[1].time == 6 && read.IndexAt(5) == 1 && read.frames[2].voice == 1, "in order of time");
		let first = read.frames.IsEmpty ? Span<uint8>() : read.Speech(read.frames[0]);
		Check(first.Length == 3 && first[0] == 1 && first[2] == 3, "with its speech");
		bool refused = true;
		for (int length < file.Data.Count)
			refused &= !read.Load(.(file.Data.Ptr, length));
		Check(refused, "one cut short is refused");
		file.Write((uint8)0);
		Check(!read.Load(file.Data) && read.frames.IsEmpty, "one with more after it is refused");
		Console.WriteLine(scope $"voice tape: {ok ? "PASS" : "FAIL"}");
		return ok ? 0 : 1;
	}
}
