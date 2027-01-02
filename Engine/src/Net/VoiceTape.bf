using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// What was heard at a point of the world: every voice as it was sent (Opus, 20 ms a frame), with when it was said and
/// how loud it was at that point, about 3 kB for each second of one person talking; and which sounds the game played
/// there (VoiceTapes.Sound), a line of text each.
class VoiceRecording
{
	public struct Frame
	{
		/// In frames from the start; the offset and length of its speech in the data.
		public int32 time, offset;
		public uint16 length;
		/// Whose voice it is, counted from 0, or from MaxVoices on a sound's number; and how loud, 255 as spoken.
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
		if (!reader.Ok || frame.time < 0 || frame.voice == 255 || frame.length == 0 || frame.length > VoiceChat.MaxPacket || reader.Remaining < frame.length)
			return false;
		frame.offset = (int32)data.Count;
		data.AddRange(.(reader.Start + reader.Position, frame.length));
		reader.Skip(frame.length);
		frames.Add(frame);
		return true;
	}
}

/// Recording voices and sounds at a point of the world and playing them back from one, for VoiceRecorder and VoiceTape in C#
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
		public bool sounds;
		/// The Audio Sources being heard, by their object.
		public Dictionary<uint32, Sounding> sources = new .() ~ delete _;
		public uint8 nextSource = FirstSource, nextOnce = FirstOnce;
	}

	/// An Audio Source as it was last written down.
	struct Sounding
	{
		public uint8 voice;
		public int gain;
		public float pitch, since;
		public SharedString clip;
		public int32 time;
	}

	/// Numbers of sounds in a recording: those of Audio Sources, and those played once.
	const uint8 FirstSource = VoiceRecording.MaxVoices, FirstOnce = 160, LastOnce = 254;
	/// An Audio Source playing is written down again this often, in frames (a second), for who starts listening later.
	const int32 Repeat = 50;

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

	struct HeardSound
	{
		public void* source;
		public SharedString clip;
		public float gain, pitch;
		public bool loop;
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
		public Dictionary<uint8, HeardSound> sounds = new .() ~ delete _;

		public void Silence()
		{
			for (int i < VoiceRecording.MaxVoices)
			{
				if (streams[i] != null) Audio.tn_audio_source_destroy(streams[i]);
				if (decoders[i] != null) tn_voice_decoder_destroy(decoders[i]);
				streams[i] = decoders[i] = null;
			}
			EndSounds();
		}

		public void EndSounds()
		{
			for (let sound in sounds.Values)
				Audio.tn_audio_source_destroy(sound.source);
			sounds.Clear();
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

	/// Starts recording what is said within range of a point, or of an object as it moves, with the game's sounds there or
	/// not. 0: not on the server.
	public static int32 Record(Scene scene, uint32 object, Vector3 position, float range, bool sounds)
	{
		if (!Serves(scene))
			return 0;
		Use(scene);
		let recorder = new Recorder();
		recorder.id = sNextId++;
		recorder.spot = .() { object = object, position = position };
		recorder.range = Math.Max(range, 0.01f);
		recorder.sounds = sounds;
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

	/// How loud a sound of this volume is for a recorder, 0 to 255: fading over its own distances, as for a listener
	/// there, and to nothing at the recorder's range.
	static int Loudness(Recorder recorder, Vector3 position, float volume, float minDistance, float maxDistance, AudioRolloff rolloff)
	{
		let away = Vector3.Distance(position, recorder.spot.position);
		if (away >= recorder.range)
			return 0;
		let near = Math.Max(minDistance, 0.01f), far = Math.Max(maxDistance, near + 0.01f);
		let distance = Math.Clamp(away, near, far);
		float level;
		switch (rolloff)
		{
		case .Linear: level = 1 - (distance - near) / (far - near);
		case .Exponential: level = near / distance * (near / distance);
		default: level = near / distance;
		}
		return (int)Math.Clamp(255 * volume * level * (1 - away / recorder.range), 0, 255);
	}

	static void Write(Recorder recorder, uint8 voice, int gain, StringView clip, float at, float pitch, bool loop)
	{
		let time = (int32)(recorder.time / FrameSeconds);
		if (time >= VoiceRecording.MaxFrames || clip.Length > 200)
			return;
		let sound = scope NetWriter();
		sound.WriteString(clip);
		sound.Write(at);
		sound.Write(pitch);
		sound.Write((uint8)(loop ? 1 : 0));
		recorder.recording.Add(time, voice, (uint8)gain, sound.Data);
	}

	/// A sound was played once at a place (Audio.PlayOneShot): on the server they all come by here.
	public static void HearOnce(StringView clip, Vector3 position, float volume, float minDistance, float maxDistance)
	{
		if (clip.IsEmpty)
			return;
		for (let recorder in sRecorders)
		{
			if (!recorder.sounds)
				continue;
			let gain = Loudness(recorder, position, volume, minDistance, maxDistance, .Inverse);
			if (gain == 0)
				continue;
			Write(recorder, recorder.nextOnce, gain, clip, 0, 1, false);
			recorder.nextOnce = (recorder.nextOnce == LastOnce) ? FirstOnce : (uint8)(recorder.nextOnce + 1);
		}
	}

	/// Writes down which Audio Sources are heard, when one starts, stops or changes.
	static void HearSources(Scene scene, Recorder recorder)
	{
		let now = (int32)(recorder.time / FrameSeconds);
		let heard = scope HashSet<uint32>();
		for (let source in scene.Components<AudioSource>(.. scope .()))
		{
			let state = ComponentState<AudioSourceState>.Get(scene.World, source.GameObject.Entity);
			if (state == null || state.since < 0 || !source.enabled || !source.spatial || source.audioClip.IsEmpty ||
				!source.GameObject.ActiveInHierarchy || !source.GameObject.InActiveWorld)
				continue;
			if (!source.loop && state.source != null && Audio.tn_audio_source_finished(state.source) != 0)
				continue;
			let gain = Loudness(recorder, source.Transform.Position, source.volume, source.minDistance, source.maxDistance, source.rolloff);
			if (gain == 0)
				continue;
			let id = source.GameObject.Id;
			heard.Add(id);
			let pitch = Math.Max(source.pitch, 0.01f);
			bool known = recorder.sources.TryGetValue(id, var last);
			if (known)
			{
				let since = now - last.time;
				bool again = last.since != state.since || last.clip != source.audioClip;
				bool changed = Math.Abs(gain - last.gain) * 12 > last.gain || Math.Abs(pitch - last.pitch) > 0.02f;
				if (since == 0 || !(again || (changed && since >= 5) || since >= Repeat))
					continue;
			}
			else if (!FreeVoice(recorder, out last.voice))
				continue;
			last.gain = gain;
			last.pitch = pitch;
			last.since = state.since;
			last.clip = source.audioClip;
			last.time = now;
			recorder.sources[id] = last;
			Write(recorder, last.voice, gain, source.audioClip, (Time.Time - state.since) * pitch, pitch, source.loop);
		}
		let gone = scope List<uint32>();
		for (let (id, last) in recorder.sources)
			if (!heard.Contains(id) && last.time != now) gone.Add(id);
		for (let id in gone)
		{
			Write(recorder, recorder.sources[id].voice, 0, "", 0, 1, false);
			recorder.sources.Remove(id);
		}
	}

	static bool FreeVoice(Recorder recorder, out uint8 voice)
	{
		voice = recorder.nextSource;
		for (int tries < FirstOnce - FirstSource)
		{
			bool taken = false;
			for (let source in recorder.sources.Values)
				taken |= source.voice == voice;
			let next = (uint8)((voice + 1 == FirstOnce) ? FirstSource : (voice + 1));
			if (!taken)
			{
				recorder.nextSource = next;
				return true;
			}
			voice = next;
		}
		return false;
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
			if (recorder.sounds)
				HearSources(scene, recorder);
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

	/// For tests: the sounds of a tape playing here now.
	public static int SoundsPlaying(int32 id) => sHeard.TryGetValue(id, let heard) ? heard.sounds.Count : 0;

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
			{
				heard.playing = false;
				heard.EndSounds();
			}
			for (let sound in heard.sounds)
			{
				if (!sound.value.loop && Audio.tn_audio_source_finished(sound.value.source) != 0)
				{
					Audio.tn_audio_source_destroy(sound.value.source);
					@sound.Remove();
				}
				else
					Put(heard, sound.value.source, sound.value.gain, sound.value.pitch, sound.value.loop);
			}
		}
		for (let stream in heard.streams)
			if (stream != null) Put(heard, stream);
	}

	static void Push(Heard heard, VoiceRecording.Frame frame)
	{
		if (Audio.Disabled || !Audio.Start())
			return;
		if (frame.voice >= VoiceRecording.MaxVoices)
		{
			PushSound(heard, frame);
			return;
		}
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

	static void PushSound(Heard heard, VoiceRecording.Frame frame)
	{
		let speech = heard.speech.Speech(frame);
		var reader = NetReader(speech.Ptr, speech.Length);
		let clip = reader.ReadString(.. scope .());
		var at = reader.Read<float>();
		let pitch = reader.Read<float>();
		let loop = reader.Read<uint8>() != 0;
		if (!reader.Ok || !at.IsFinite || !pitch.IsFinite || pitch <= 0)
			return;
		heard.sounds.TryGetValue(frame.voice, var sound);
		bool same = sound.source != null && sound.clip == clip && sound.loop == loop;
		if (same)
		{
			// Written down again: it goes on, unless it was started anew.
			let length = Audio.tn_audio_source_length(sound.source);
			var apart = Math.Abs(Audio.tn_audio_source_time(sound.source) - (loop && length > 0 ? at % length : at));
			if (loop)
				apart = Math.Min(apart, Math.Abs(length - apart));
			same = apart < 0.35f;
		}
		if (!same)
		{
			if (sound.source != null)
				Audio.tn_audio_source_destroy(sound.source);
			heard.sounds.Remove(frame.voice);
			// A recording can come from a player's file: only the game's own clips.
			if (clip.IsEmpty || clip.Contains("..") || clip.Contains(':') || clip.StartsWith('/') || clip.StartsWith('\\'))
				return;
			sound.source = Audio.Load(clip, .Effects, false, true);
			if (sound.source == null)
				return;
			let length = Audio.tn_audio_source_length(sound.source);
			if (length <= 0 || (!loop && at >= length))
			{
				Audio.tn_audio_source_destroy(sound.source);
				return;
			}
			sound.clip = clip;
			sound.loop = loop;
		}
		sound.gain = frame.gain / 255.0f;
		sound.pitch = pitch;
		heard.sounds[frame.voice] = sound;
		Put(heard, sound.source, sound.gain, pitch, loop);
		if (same)
			return;
		if (at > 0.02f)
			Audio.tn_audio_source_seek(sound.source, at % Audio.tn_audio_source_length(sound.source));
		Audio.tn_audio_source_play(sound.source, at > 0.02f ? 0 : 1);
	}

	static void Put(Heard heard, void* stream, float gain = 1, float pitch = 1, bool loop = false)
	{
		var parameters = Audio.Defaults();
		parameters.volume = Math.Max(heard.volume, 0) * gain;
		parameters.pitch = pitch;
		parameters.looping = loop ? 1 : 0;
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
		Sounds(scope => Check);
		Console.WriteLine(scope $"voice tape: {ok ? "PASS" : "FAIL"}");
		return ok ? 0 : 1;
	}

	/// A looping Audio Source and a sound played once are recorded and heard again, without a session or a sound card.
	static void Sounds(delegate void(bool passed, StringView what) Check)
	{
		let folder = scope $"{Path.GetTempPath(.. scope .())}/tallow-tape-test";
		Directory.CreateDirectory(folder).IgnoreError();
		// Two seconds of a tone: 48 kHz, 16 bit, mono.
		let wave = scope List<uint8>();
		void Put<T>(T value) where T : struct
		{
			var value;
			wave.AddRange(.((uint8*)&value, sizeof(T)));
		}
		const int32 Samples = 96000;
		wave.AddRange(.((uint8*)"RIFF", 4)); Put<int32>(36 + Samples * 2); wave.AddRange(.((uint8*)"WAVEfmt ", 8));
		Put<int32>(16); Put<int16>(1); Put<int16>(1); Put<int32>(48000); Put<int32>(96000); Put<int16>(2); Put<int16>(16);
		wave.AddRange(.((uint8*)"data", 4)); Put<int32>(Samples * 2);
		for (int i < Samples)
			Put<int16>((int16)(Math.Sin(i * 0.05f) * 12000));
		File.WriteAll(scope $"{folder}/tone.wav", wave).IgnoreError();
		defer { Directory.DelTree(folder).IgnoreError(); }
		let oldPath = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(folder);
		defer { Assets.ProjectPath.Set(oldPath); }
		Audio.NoDevice = true;
		defer { Audio.Shutdown(); Audio.NoDevice = false; }

		let scene = scope Scene();
		let horn = scene.CreateGameObject("Horn");
		horn.Transform.Position = .(3, 0, 0);
		let source = horn.AddComponent<AudioSource>();
		source.audioClip = "tone.wav";
		source.loop = true;
		source.playOnStart = false;
		scene.StartPlay();
		defer { scene.StopPlay(); VoiceTapes.Clear(); }
		float[1600] mix = ?;
		float Step()
		{
			Time.Time += 1 / 60.0f;
			VoiceTapes.Update(scene, 1 / 60.0f);
			Audio.Render(mix);
			float peak = 0;
			for (let sample in mix)
				peak = Math.Max(peak, Math.Abs(sample));
			return peak;
		}
		let recorder = VoiceTapes.Record(scene, 0, .Zero, 10, true);
		let deaf = VoiceTapes.Record(scene, 0, .Zero, 10, false);
		for (int i < 180)
		{
			if (i == 30) source.Play();
			if (i == 90) source.Stop();
			if (i == 120) Audio.PlayOneShot("tone.wav", .(0, 0, 2));
			if (i == 121) Audio.PlayOneShot("tone.wav", .(0, 0, 50));
			Step();
		}
		let file = scope NetWriter(), silent = scope NetWriter();
		Check(VoiceTapes.Finish(recorder, file) && VoiceTapes.Finish(deaf, silent), "a recording with sounds ends");
		let read = scope VoiceRecording();
		// The source: when it started, once more after a second at most, and when it stopped; and the one in reach.
		Check(read.Load(file.Data) && read.frames.Count >= 3 && read.frames.Count <= 4, scope $"sounds are written down ({read.frames.Count})");
		Check(read.Load(silent.Data) && read.frames.IsEmpty, "or not, when only voices are asked for");
		// The sounds themselves are over before the tape plays.
		for (int i < 200)
			Step();
		Check(Step() < 0.001f, "quiet before the tape");
		let tape = VoiceTapes.Place(scene, 0, .(0, 0, 1), file.Data);
		VoiceTapes.Find(tape).playing = true;
		VoiceTapes.Find(tape).changed = true;
		float before = 0, during = 0, between = 0, last = 0;
		int most = 0;
		for (int i < 180)
		{
			let peak = Step();
			most = Math.Max(most, VoiceTapes.SoundsPlaying(tape));
			if (i < 18) before = Math.Max(before, peak);
			if (i > 40 && i < 75) during = Math.Max(during, peak);
			if (i > 100 && i < 108) between = Math.Max(between, peak);
			if (i > 130 && i < 170) last = Math.Max(last, peak);
		}
		Check(before < 0.001f && during > 0.02f && between < 0.005f && last > 0.02f, scope $"a tape plays its sounds in their places ({before} {during} {between} {last})");
		Check(most == 1, scope $"each once ({most})");
		for (int i < 20)
			Step();
		Check(VoiceTapes.SoundsPlaying(tape) == 0 && Step() < 0.001f, "and ends with them");
	}
}
