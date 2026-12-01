using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// What a motion track drives. Order and Attachment keys are discrete; the rest interpolate.
enum Motion2DTrackKind : uint8 { Position, Rotation, Scale, Weight, Target, Attachment, Order }

/// How a key's values reach the next key's.
enum Motion2DCurve : uint8 { Linear, Stepped, Bezier }

/// A slot moved to a place in the draw order, as Skeleton2D.MoveSlot.
class Motion2DMove
{
	public String slot = new .() ~ delete _;
	public int32 index;
}

class Motion2DKey
{
	/// Seconds from the motion's start.
	public float time;
	/// Position, Scale and Target use both; Rotation and Weight the first.
	public Vector2 value;
	/// To the next key.
	public Motion2DCurve curve;
	/// Bezier: the two control points of an easing curve from (0, 0) to (1, 1).
	public float x1, y1, x2, y2;
	/// Attachment keys; empty hides the slot.
	public String attachment = new .() ~ delete _;
	/// Order keys, applied in turn to the setup order; none is the setup order.
	public List<Motion2DMove> moves = new .() ~ DeleteContainerAndItems!(_);

	/// The share of the way to the next key's values at a share `s` (0 to 1) of the time to it.
	public float Ease(float s)
	{
		if (curve == .Stepped)
			return 0;
		if (curve == .Linear)
			return s;
		float At(float u, float a, float b)
		{
			let v = 1 - u;
			return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u;
		}
		// x(u) never decreases for control points inside 0..1; a fixed bisection gives the same answer everywhere.
		float low = 0, high = 1;
		for (int i < 24)
		{
			let middle = (low + high) * 0.5f;
			if (At(middle, x1, x2) < s) low = middle; else high = middle;
		}
		return At((low + high) * 0.5f, y1, y2);
	}
}

/// One channel's keys, in time order. The first key holds before its time and the last after its own.
class Motion2DTrack
{
	public Motion2DTrackKind kind;
	/// The bone, constraint or slot, by name; empty for the draw order.
	public String name = new .() ~ delete _;
	public List<Motion2DKey> keys = new .() ~ DeleteContainerAndItems!(_);

	/// The last key at or before `time`, or the first.
	public int KeyAt(float time)
	{
		int low = 0, high = keys.Count - 1;
		while (low < high)
		{
			let middle = (low + high + 1) / 2;
			if (keys[middle].time <= time + (float)Animation2DCursor.Epsilon) low = middle; else high = middle - 1;
		}
		return low;
	}

	public Vector2 Sample(float time)
	{
		let at = KeyAt(time);
		let from = keys[at];
		if (at + 1 >= keys.Count || time <= from.time)
			return from.value;
		let to = keys[at + 1];
		let t = from.Ease(Math.Clamp((time - from.time) / (to.time - from.time), 0, 1));
		return .(from.value.x + (to.value.x - from.value.x) * t, from.value.y + (to.value.y - from.value.y) * t);
	}
}

class Motion2DEvent
{
	public float time;
	public String name = new .() ~ delete _;
	public float value;

	public this() { }
	public this(float time, StringView name, float value) { this.time = time; this.name.Set(name); this.value = value; }
}

/// D11a: a keyframed animation of a 2D rig, compiled from `.tmotion2d` text and stored as `.tmotion2dc`. Tracks name
/// bones, constraints and slots, so a motion is not tied to one rig file. See
/// docs/2d-suite/evidence/d11a/animation.md.
class Motion2D
{
	public const uint16 FormatMajor = 1, FormatMinor = 0;
	public const int MaxTracks = 1024, MaxKeys = 4096, MaxTotalKeys = 65536, MaxEvents = 256, MaxMoves = 256;
	public const float MinLength = 0.001f, MaxLength = 3600;
	/// The most passes one advance walks through; a longer jump skips whole passes and their events.
	public const int MaxPassesPerAdvance = 64;

	public Animation2DLoop loop = .Loop;
	/// Seconds from the first pose to the last.
	public float length = 1;
	/// The checksum of the source text it was cooked from.
	public uint32 sourceCrc;
	public List<Motion2DTrack> tracks = new .() ~ DeleteContainerAndItems!(_);
	/// In the order written; times need not be sorted.
	public List<Motion2DEvent> events = new .() ~ DeleteContainerAndItems!(_);

	/// An event's place within one cycle: after more than 0 and up to the cycle's length.
	struct Beat
	{
		public double phase;
		public int32 event;
		/// It belongs to the start of the next pass (an event at time 0 reached again).
		public bool next;
	}

	List<Beat> mOnce = new .() ~ delete _;
	List<Beat> mLoop = new .() ~ delete _;
	List<Beat> mPingPong = new .() ~ delete _;

	public Motion2DTrack FindTrack(Motion2DTrackKind kind, StringView name)
	{
		for (let track in tracks)
			if (track.kind == kind && track.name == name)
				return track;
		return null;
	}

	/// Seconds one pass takes: there and back for ping-pong.
	public double Cycle(Animation2DLoop mode) => mode == .PingPong ? (double)length * 2 : length;

	/// The time to show `elapsed` seconds into playback.
	public float SampleTime(Animation2DLoop mode, double elapsed)
	{
		let end = (double)length;
		if (mode == .Once)
			return (float)Math.Clamp(elapsed, 0, end);
		let cycle = Cycle(mode);
		var phase = Math.Max(elapsed, 0);
		phase -= Math.Floor(phase / cycle) * cycle;
		if (phase >= cycle - Animation2DCursor.Epsilon)
			phase = 0;
		return (float)(phase > end ? cycle - phase : phase);
	}

	// ---- events ----

	void BuildBeats()
	{
		mOnce.Clear();
		mLoop.Clear();
		mPingPong.Clear();
		// By time, keeping the written order among events at the same time.
		let sorted = scope List<int32>();
		for (int32 i < (int32)events.Count)
		{
			int at = sorted.Count;
			while (at > 0 && events[sorted[at - 1]].time > events[i].time)
				at--;
			sorted.Insert(at, i);
		}
		let end = (double)length;
		for (let i in sorted)
		{
			let time = (double)events[i].time;
			if (time <= Animation2DCursor.Epsilon)
				continue;
			mOnce.Add(.() { phase = time, event = i });
			mLoop.Add(.() { phase = time, event = i });
			mPingPong.Add(.() { phase = time, event = i });
		}
		// The way back passes the inner events again, latest first.
		for (int at = sorted.Count - 1; at >= 0;)
		{
			int first = at;
			while (first > 0 && events[sorted[first - 1]].time == events[sorted[at]].time)
				first--;
			for (int n = first; n <= at; n++)
			{
				let time = (double)events[sorted[n]].time;
				if (time > Animation2DCursor.Epsilon && time < end - Animation2DCursor.Epsilon)
					mPingPong.Add(.() { phase = end * 2 - time, event = sorted[n] });
			}
			at = first - 1;
		}
		for (let i in sorted)
		{
			if (events[i].time > Animation2DCursor.Epsilon)
				continue;
			mLoop.Add(.() { phase = end, event = i, next = true });
			mPingPong.Add(.() { phase = end * 2, event = i, next = true });
		}
	}

	/// Adds the events at time 0, as playback starts.
	public void CollectStart(List<Animation2DFired> fired)
	{
		if (fired == null)
			return;
		for (int32 i < (int32)events.Count)
			if (events[i].time <= Animation2DCursor.Epsilon)
				fired.Add(.(-1, i));
	}

	/// Adds the events reached after `from` and up to `to` seconds of playback, in order. Consecutive spans give each
	/// event exactly once however the time is divided. With `hold`, an event of the next pass that falls exactly at
	/// `to` is left out (a transition takes over there); `resume` says the span before did that at `from`.
	public void Collect(Animation2DLoop mode, double from, double to, bool hold, bool resume, List<Animation2DFired> fired)
	{
		let beats = mode == .Once ? mOnce : (mode == .Loop ? mLoop : mPingPong);
		if (fired == null || beats.IsEmpty)
			return;
		let cycle = Cycle(mode);
		let after = from + Animation2DCursor.Epsilon, until = to + Animation2DCursor.Epsilon;
		double pass = mode == .Once ? 0 : Math.Max(Math.Floor(from / cycle) - 1, 0);
		for (; pass * cycle < until; pass += 1)
		{
			for (let beat in beats)
			{
				let at = pass * cycle + beat.phase;
				let held = resume && beat.next && Math.Abs(at - from) <= Animation2DCursor.Epsilon;
				if (!held && (at <= after || at > until))
					continue;
				if (hold && beat.next && at >= to - Animation2DCursor.Epsilon)
					continue;
				fired.Add(.(-1, beat.event));
			}
			if (mode == .Once)
				break;
		}
	}

	// ---- posing ----

	/// Writes this motion's bone, constraint weight and IK target channels at `time` over a pose of `rig`. Channels
	/// the motion lacks, and names the rig lacks, are left alone.
	public void ApplyPose(Rig2D rig, Rig2DPose pose, float time)
	{
		for (let track in tracks)
		{
			switch (track.kind)
			{
			case .Position, .Rotation, .Scale:
				let bone = rig.FindBone(track.name);
				if (bone < 0)
					continue;
				let value = track.Sample(time);
				var local = ref pose.local[bone];
				if (track.kind == .Position) { local.x = value.x; local.y = value.y; }
				else if (track.kind == .Rotation) local.rotation = value.x;
				else { local.scaleX = value.x; local.scaleY = value.y; }
			case .Weight, .Target:
				let constraint = rig.FindConstraint(track.name);
				if (constraint < 0)
					continue;
				if (track.kind == .Weight)
					pose.weights[constraint] = Math.Clamp(track.Sample(time).x, 0, 1);
				else if (rig.constraints[constraint].kind == .IK)
					pose.targets[constraint] = track.Sample(time);
			case .Attachment, .Order:
			}
		}
	}

	/// The attachment the motion shows in a slot at `time`, or false when it does not key that slot.
	public bool AttachmentAt(StringView slot, float time, out StringView attachment)
	{
		attachment = default;
		let track = FindTrack(.Attachment, slot);
		if (track == null)
			return false;
		attachment = track.keys[track.KeyAt(time)].attachment;
		return true;
	}

	/// Applies the draw order keyed at `time`, if the motion keys it.
	public void ApplyOrder(Rig2D rig, Rig2DPose pose, float time)
	{
		let track = FindTrack(.Order, "");
		if (track == null)
			return;
		for (let move in track.keys[track.KeyAt(time)].moves)
		{
			let slot = rig.FindSlot(move.slot);
			if (slot >= 0)
				pose.MoveSlot(slot, move.index);
		}
	}

	// ---- checks ----

	static StringView KindWord(Motion2DTrackKind kind)
	{
		switch (kind)
		{
		case .Position: return "position";
		case .Rotation: return "rotation";
		case .Scale: return "scale";
		case .Weight: return "weight";
		case .Target: return "target";
		case .Attachment: return "slot";
		case .Order: return "order";
		}
	}

	static int Values(Motion2DTrackKind kind) => kind == .Rotation || kind == .Weight ? 1 : (kind == .Attachment || kind == .Order ? 0 : 2);

	/// What must hold for a motion from either form, and what the editor saves.
	public bool Validate(String error)
	{
		bool Fail(StringView message) { error.Append(message); return false; }
		if (!(length >= MinLength && length <= MaxLength)) return Fail("A motion's length must be 0.001 to 3600 seconds.");
		if (tracks.Count > MaxTracks || events.Count > MaxEvents) return Fail("The motion has too many tracks or events.");
		int total = 0;
		for (let track in tracks)
		{
			bool Bad(StringView message) { error.AppendF("Motion {} track '{}' {}.", KindWord(track.kind), track.name, message); return false; }
			if (track.kind == .Order ? !track.name.IsEmpty : !SpriteSheet.IsValidName(track.name)) return Bad("has an unusable name");
			if (FindTrack(track.kind, track.name) != track) return Bad("is repeated");
			if (track.keys.IsEmpty || track.keys.Count > MaxKeys) return Bad("needs 1 to 4096 keys");
			total += track.keys.Count;
			float last = -1;
			for (let key in track.keys)
			{
				if (!(key.time >= 0 && key.time <= length)) return Bad("has a key outside the motion's length");
				if (!(key.time - last > (float)Animation2DCursor.Epsilon)) return Bad("has keys out of time order");
				last = key.time;
				if (!key.value.x.IsFinite || !key.value.y.IsFinite) return Bad("has a value that is not a number");
				if (track.kind == .Weight && !(key.value.x >= 0 && key.value.x <= 1)) return Bad("has a weight outside 0 to 1");
				if (Values(track.kind) == 0 && key.curve != .Linear) return Bad("takes no curves");
				if (key.curve == .Bezier && !(key.x1 >= 0 && key.x1 <= 1 && key.x2 >= 0 && key.x2 <= 1 && Math.Abs(key.y1) <= 10 && Math.Abs(key.y2) <= 10))
					return Bad("has a curve with x outside 0 to 1 or y outside -10 to 10");
				if (!key.attachment.IsEmpty && !SpriteSheet.IsValidName(key.attachment)) return Bad("has an unusable attachment name");
				if (key.moves.Count > MaxMoves) return Bad("has too many slot moves");
				for (let move in key.moves)
					if (!SpriteSheet.IsValidName(move.slot) || move.index < 0) return Bad("has a bad slot move");
			}
		}
		if (total > MaxTotalKeys) return Fail("The motion has too many keys.");
		for (let event in events)
		{
			if (!SpriteSheet.IsValidName(event.name) || event.name.Length > 128 || !event.value.IsFinite || !(event.time >= 0 && event.time <= length))
			{
				error.AppendF("Motion event '{}' needs a name, a value and a time within the motion.", event.name);
				return false;
			}
		}
		return true;
	}

	// ---- source text ----

	static void Number(String outText, float value)
	{
		outText.Append(' ');
		value.ToString(outText, "R", null);
	}

	/// Deterministic: the same motion always gives the same bytes.
	public void ToText(String outText)
	{
		outText.AppendF("tmotion2d {} {}\nloop {}\nlength", FormatMajor, FormatMinor, loop == .Once ? "once" : (loop == .Loop ? "loop" : "pingpong"));
		Number(outText, length);
		outText.Append('\n');
		for (let track in tracks)
		{
			let word = KindWord(track.kind);
			if (track.kind <= .Scale)
				outText.AppendF("bone \"{}\" {}\n", track.name, word);
			else if (track.kind == .Order)
				outText.Append("order\n");
			else
				outText.AppendF("{} \"{}\"\n", word, track.name);
			for (let key in track.keys)
			{
				outText.Append("key");
				Number(outText, key.time);
				if (track.kind == .Attachment)
					outText.AppendF(" \"{}\"", key.attachment);
				else if (track.kind == .Order)
				{
					for (let move in key.moves)
						outText.AppendF(" \"{}\" {}", move.slot, move.index);
				}
				else
				{
					Number(outText, key.value.x);
					if (Values(track.kind) == 2)
						Number(outText, key.value.y);
				}
				if (key.curve == .Stepped)
					outText.Append(" stepped");
				else if (key.curve == .Bezier)
				{
					outText.Append(" bezier");
					for (let v in float[4](key.x1, key.y1, key.x2, key.y2))
						Number(outText, v);
				}
				outText.Append('\n');
			}
		}
		for (let event in events)
		{
			outText.Append("event");
			Number(outText, event.time);
			outText.AppendF(" \"{}\"", event.name);
			Number(outText, event.value);
			outText.Append('\n');
		}
	}

	/// Replaces this motion with the compiled source; on failure nothing changes.
	public bool Compile(StringView text, String error)
	{
		let clean = scope String();
		var source = text;
		if (source.StartsWith("\u{FEFF}"))
			source = source.Substring(3);
		for (let c in source.RawChars)
			if (c != '\r') clean.Append(c);
		let built = scope Motion2D();
		if (!built.CompileInto(clean, error)) return false;
		built.sourceCrc = PackFile.Crc32(.((uint8*)clean.Ptr, clean.Length));
		Take(built);
		return true;
	}

	void Take(Motion2D other)
	{
		loop = other.loop;
		length = other.length;
		sourceCrc = other.sourceCrc;
		Swap!(tracks, other.tracks);
		Swap!(events, other.events);
		BuildBeats();
	}

	bool CompileInto(StringView text, String error)
	{
		let line = scope SpriteSheet.Line();
		int number = 0, header = 0;
		Motion2DTrack track = null;

		bool Fail(StringView message) { error.AppendF("Motion line {}: {}", number, message); return false; }

		for (let raw in text.Split('\n'))
		{
			number++;
			if (!line.Split(raw)) return Fail("unterminated text.");
			if (line.tokens.IsEmpty) continue;
			let key = line.Word();
			if (header == 0)
			{
				let major = line.Int(), minor = line.Int();
				if (key != "tmotion2d" || !line.Done) { error.Append("Not a 2D motion: the 'tmotion2d' header is missing."); return false; }
				if (major != FormatMajor || minor != FormatMinor)
				{
					error.AppendF("2D motion format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
					return false;
				}
				header++;
				continue;
			}
			if (header == 1)
			{
				let mode = line.Word();
				loop = mode == "once" ? .Once : (mode == "pingpong" ? .PingPong : .Loop);
				if (key != "loop" || !line.Done || !(mode == "once" || mode == "loop" || mode == "pingpong")) return Fail("expected 'loop' and once, loop or pingpong.");
				header++;
				continue;
			}
			if (header == 2)
			{
				length = line.Float();
				if (key != "length" || !line.Done) return Fail("expected 'length' and seconds.");
				header++;
				continue;
			}
			if (key == "bone" || key == "weight" || key == "target" || key == "slot" || key == "order")
			{
				if (tracks.Count >= MaxTracks) return Fail("too many tracks.");
				track = new Motion2DTrack();
				tracks.Add(track);
				if (key == "order")
					track.kind = .Order;
				else
				{
					let name = line.Quoted();
					track.name.Set(name);
					if (key == "bone")
					{
						let channel = line.Word();
						if (channel == "position") track.kind = .Position;
						else if (channel == "rotation") track.kind = .Rotation;
						else if (channel == "scale") track.kind = .Scale;
						else return Fail("a bone track is: name, then position, rotation or scale.");
					}
					else
						track.kind = key == "weight" ? .Weight : (key == "target" ? .Target : .Attachment);
				}
				if (!line.Done) return Fail("the track line is malformed.");
			}
			else if (key == "key")
			{
				if (track == null) return Fail("keys follow their track.");
				if (track.keys.Count >= MaxKeys) return Fail("too many keys.");
				let item = new Motion2DKey();
				track.keys.Add(item);
				item.time = line.Float();
				if (track.kind == .Attachment)
				{
					let attachment = line.Quoted();
					item.attachment.Set(attachment);
				}
				else if (track.kind == .Order)
				{
					while (line.More)
					{
						if (item.moves.Count >= MaxMoves) return Fail("too many slot moves.");
						let move = new Motion2DMove();
						item.moves.Add(move);
						let slot = line.Quoted();
						move.slot.Set(slot);
						move.index = line.Int();
					}
				}
				else
				{
					item.value.x = line.Float();
					if (Values(track.kind) == 2)
						item.value.y = line.Float();
					if (line.More)
					{
						let curve = line.Word();
						if (curve == "stepped")
							item.curve = .Stepped;
						else if (curve == "bezier")
						{
							item.curve = .Bezier;
							item.x1 = line.Float(); item.y1 = line.Float(); item.x2 = line.Float(); item.y2 = line.Float();
						}
						else
							return Fail("a curve is stepped, or bezier x1 y1 x2 y2.");
					}
				}
				if (!line.Done) return Fail("the key is malformed.");
			}
			else if (key == "event")
			{
				if (events.Count >= MaxEvents) return Fail("too many events.");
				let time = line.Float();
				let name = line.Quoted();
				let value = line.Float();
				events.Add(new .(time, name, value));
				if (!line.Done) return Fail("an event is: time, name, value.");
			}
			else
				return Fail("unknown line.");
		}
		if (header < 3) { error.Append("The 2D motion is incomplete."); return false; }
		return Validate(error);
	}

	// ---- cooked form ----

	/// Appends the cooked bytes. Deterministic: the same motion always gives the same bytes.
	public void Serialize(List<uint8> data)
	{
		let start = data.Count;
		data.AddRange(Span<uint8>((uint8*)"TMO2", 4));
		SpriteAtlas.Put16(data, FormatMajor);
		SpriteAtlas.Put16(data, FormatMinor);
		SpriteAtlas.Put32(data, sourceCrc);
		SpriteAtlas.Put8(data, (uint8)loop);
		SpriteAtlas.PutF(data, length);
		SpriteAtlas.Put32(data, (uint32)tracks.Count);
		for (let track in tracks)
		{
			SpriteAtlas.Put8(data, (uint8)track.kind);
			SpriteAtlas.PutStr(data, track.name);
			SpriteAtlas.Put32(data, (uint32)track.keys.Count);
			for (let key in track.keys)
			{
				SpriteAtlas.PutF(data, key.time);
				SpriteAtlas.PutF(data, key.value.x); SpriteAtlas.PutF(data, key.value.y);
				SpriteAtlas.Put8(data, (uint8)key.curve);
				if (key.curve == .Bezier)
					for (let v in float[4](key.x1, key.y1, key.x2, key.y2))
						SpriteAtlas.PutF(data, v);
				if (track.kind == .Attachment)
					SpriteAtlas.PutStr(data, key.attachment);
				if (track.kind == .Order)
				{
					SpriteAtlas.Put32(data, (uint32)key.moves.Count);
					for (let move in key.moves)
					{
						SpriteAtlas.PutStr(data, move.slot);
						SpriteAtlas.PutI(data, move.index);
					}
				}
			}
		}
		SpriteAtlas.Put32(data, (uint32)events.Count);
		for (let event in events)
		{
			SpriteAtlas.PutF(data, event.time);
			SpriteAtlas.PutStr(data, event.name);
			SpriteAtlas.PutF(data, event.value);
		}
		SpriteAtlas.Put32(data, PackFile.Crc32(.(data.Ptr + start, data.Count - start)));
	}

	bool ParseInto(Span<uint8> data, String error)
	{
		if (data.Length < 12 || StringView((char8*)data.Ptr, 4) != "TMO2") { error.Append("Not a cooked 2D motion."); return false; }
		SpriteAtlas.Reader r = .() { data = .(data.Ptr, data.Length - 4), at = 4 };
		let major = r.U16(), minor = r.U16();
		if (major != FormatMajor || minor != FormatMinor)
		{
			error.AppendF("Cooked 2D motion format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
			return false;
		}
		SpriteAtlas.Reader tail = .() { data = data, at = data.Length - 4 };
		if (tail.U32() != PackFile.Crc32(.(data.Ptr, data.Length - 4))) { error.Append("The cooked 2D motion is damaged (checksum)."); return false; }

		bool Damaged() { error.Append("The cooked 2D motion is malformed."); return false; }
		sourceCrc = r.U32();
		let mode = r.U8();
		if (mode > (uint8)Animation2DLoop.PingPong) return Damaged();
		loop = (.)mode;
		length = r.F();
		let trackCount = r.U32();
		if (r.bad || trackCount > MaxTracks) return Damaged();
		int total = 0;
		for (uint32 i < trackCount)
		{
			let track = new Motion2DTrack();
			tracks.Add(track);
			let kind = r.U8();
			if (kind > (uint8)Motion2DTrackKind.Order) return Damaged();
			track.kind = (.)kind;
			track.name.Set(r.Str(1024));
			let keyCount = r.U32();
			if (r.bad || keyCount > MaxKeys) return Damaged();
			total += (int)keyCount;
			if (total > MaxTotalKeys) return Damaged();
			for (uint32 k < keyCount)
			{
				let key = new Motion2DKey();
				track.keys.Add(key);
				key.time = r.F();
				key.value.x = r.F(); key.value.y = r.F();
				let curve = r.U8();
				if (r.bad || curve > (uint8)Motion2DCurve.Bezier) return Damaged();
				key.curve = (.)curve;
				if (key.curve == .Bezier)
				{
					key.x1 = r.F(); key.y1 = r.F(); key.x2 = r.F(); key.y2 = r.F();
				}
				if (track.kind == .Attachment)
					key.attachment.Set(r.Str(1024));
				if (track.kind == .Order)
				{
					let moveCount = r.U32();
					if (r.bad || moveCount > MaxMoves) return Damaged();
					for (uint32 m < moveCount)
					{
						let move = new Motion2DMove();
						key.moves.Add(move);
						move.slot.Set(r.Str(1024));
						move.index = r.I32();
					}
				}
			}
		}
		let eventCount = r.U32();
		if (r.bad || eventCount > MaxEvents) return Damaged();
		for (uint32 i < eventCount)
		{
			let event = new Motion2DEvent();
			events.Add(event);
			event.time = r.F();
			event.name.Set(r.Str(1024));
			event.value = r.F();
		}
		if (r.bad || r.at != r.data.Length) return Damaged();
		return Validate(error);
	}

	/// Replaces this motion with the parsed cooked bytes; on failure nothing changes.
	public bool Parse(Span<uint8> data, String error)
	{
		let parsed = scope Motion2D();
		if (!parsed.ParseInto(data, error)) return false;
		Take(parsed);
		return true;
	}

	// ---- files ----

	/// Compiles `Motions/walk.tmotion2d` and writes `.tmotion2dc` beside it (left alone when already current).
	public static bool Cook(StringView path, String error)
	{
		let text = scope String();
		if (!(AssetPack.ReadAllText(path, text) case .Ok)) { error.AppendF("Could not read {}.", path); return false; }
		let motion = scope Motion2D();
		if (!motion.Compile(text, error)) return false;
		let data = scope List<uint8>();
		motion.Serialize(data);
		let cooked = scope $"{path}c";
		let old = scope List<uint8>();
		if (File.ReadAll(cooked, old) case .Ok && old.Count == data.Count && Internal.MemCmp(old.Ptr, data.Ptr, data.Count) == 0)
			return true;
		if (!AtomicFile.Write(cooked, .((char8*)data.Ptr, data.Count), "cooked 2D motion")) { error.AppendF("Could not write {}.", cooked); return false; }
		SpriteAssets.Invalidate();
		return true;
	}

	/// The export step: cooks every `.tmotion2d` under the staged project's Assets; 0 when all cooked.
	public static int CookFolder(StringView staging)
	{
		let found = scope List<String>();
		defer { ClearAndDeleteItems!(found); }
		let folders = scope List<String>();
		defer { ClearAndDeleteItems!(folders); }
		folders.Add(new $"{staging}/Assets");
		for (int at = 0; at < folders.Count; at++)
		{
			for (let entry in Directory.EnumerateFiles(folders[at]))
			{
				let file = entry.GetFilePath(.. new .());
				if (file.EndsWith(".tmotion2d")) found.Add(file); else delete file;
			}
			for (let entry in Directory.EnumerateDirectories(folders[at]))
				folders.Add(entry.GetFilePath(.. new .()));
		}
		found.Sort(scope (a, b) => StringView.Compare(a, b));
		int failed = 0;
		for (let path in found)
		{
			let error = scope String();
			if (!Cook(path, error))
			{
				failed++;
				Console.Error.WriteLine(scope $"cook-motions2d: {path}: {error}");
			}
		}
		Console.WriteLine(scope $"cook-motions2d: {found.Count - failed} of {found.Count} motions cooked");
		return failed == 0 ? 0 : 1;
	}

	/// Loads a motion, loose or packed, from its source path: the cooked file when it matches the source (or there is
	/// no source), else the source compiled now. `error` receives why, also for a cooked file that had to be passed
	/// over.
	public bool Load(StringView path, String error)
	{
		let text = scope String();
		let hasSource = AssetPack.Exists(path) && AssetPack.ReadAllText(path, text) case .Ok;
		let cooked = scope $"{path}c";
		if (AssetPack.Exists(cooked))
		{
			let data = scope List<uint8>();
			let parsed = scope Motion2D();
			if (!(AssetPack.ReadAll(cooked, data) case .Ok))
				error.AppendF("Could not read {}.", cooked);
			else if (parsed.Parse(data, error) && (!hasSource || parsed.sourceCrc == Rig2D.SourceChecksum(text)))
			{
				Take(parsed);
				return true;
			}
		}
		if (!hasSource) { if (error.IsEmpty) error.AppendF("Could not read {}.", path); return false; }
		if (!error.IsEmpty) error.Append(' ');
		return Compile(text, error);
	}
}
