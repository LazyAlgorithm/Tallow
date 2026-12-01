using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D10: how a frame clip repeats. PingPong plays forward then back without showing either end twice.
enum Animation2DLoop : uint8 { Once, Loop, PingPong }

class Animation2DEvent
{
	public String name = new .() ~ delete _;
	public float value;

	public this() { }
	public this(StringView name, float value) { this.name.Set(name); this.value = value; }
}

/// One picture of a clip: a sheet region (sheet, ID and the name it had) or a whole image.
class Animation2DFrame
{
	/// A .tsprites file relative to the project; empty for an image frame.
	public String sheet = new .() ~ delete _;
	public uint32 region;
	public String regionName = new .() ~ delete _;
	/// A picture relative to the project; empty for a sheet frame.
	public String image = new .() ~ delete _;
	/// Seconds.
	public float duration = 0.1f;
	/// Replaces the region's pivot (or the renderer's, for an image frame) while this frame shows.
	public bool hasPivot;
	public Vector2 pivot = .(0.5f, 0.5f);
	/// Fired in this order each time playback enters the frame.
	public List<Animation2DEvent> events = new .() ~ DeleteContainerAndItems!(_);
}

/// D10: a clip an Animator2D plays: a frame animation (`.tanim2d`), one read from a sprite sheet's animation
/// (`Art/hero.tsprites#walk`), or, without frames, a skeletal motion (`.tmotion2d`, D11a). See
/// docs/2d-suite/evidence/d10/runtime.md and d11a/animation.md.
class Animation2DClip
{
	public const int32 FormatMajor = 1, FormatMinor = 0;
	public const int MaxFrames = 4096;
	/// Events one frame may carry.
	public const int MaxEvents = 64;
	public const float MinDuration = 0.001f, MaxDuration = 3600;

	public String name = new .() ~ delete _;
	public Animation2DLoop loop = .Loop;
	public List<Animation2DFrame> frames = new .() ~ DeleteContainerAndItems!(_);
	/// A skeletal clip's keyframes; null for a frame clip.
	public Motion2D motion ~ delete _;

	/// How many frames one pass shows under a loop mode.
	public int32 Steps(Animation2DLoop mode)
	{
		let count = (int32)frames.Count;
		return mode == .PingPong && count > 2 ? count * 2 - 2 : count;
	}

	/// The frame a step of a pass shows.
	public int32 FrameAt(int32 step) => step < frames.Count ? step : (int32)frames.Count * 2 - 2 - step;

	/// Seconds one pass takes under a loop mode.
	public double Length(Animation2DLoop mode)
	{
		if (motion != null)
			return motion.Cycle(mode);
		double total = 0;
		for (int32 step < Steps(mode))
			total += frames[FrameAt(step)].duration;
		return total;
	}

	/// The step showing `time` seconds from the start (for scrubbing); `into` receives the time already spent in it.
	/// A Once clip holds its last step; the others wrap.
	public int32 StepAt(double time, Animation2DLoop mode, out double into)
	{
		into = 0;
		let steps = Steps(mode);
		if (steps == 0)
			return 0;
		let length = Length(mode);
		var rest = Math.Max(time, 0);
		if (mode == .Once)
		{
			if (rest >= length - Animation2DCursor.Epsilon)
				return steps - 1;
		}
		else
		{
			rest -= Math.Floor(rest / length) * length;
			if (rest >= length - Animation2DCursor.Epsilon)
				rest = 0;
		}
		for (int32 step < steps)
		{
			let duration = frames[FrameAt(step)].duration;
			if (rest < duration - Animation2DCursor.Epsilon)
			{
				into = rest;
				return step;
			}
			rest = Math.Max(rest - duration, 0);
		}
		return steps - 1;
	}

	// ---- format ----

	/// Deterministic: the same clip always gives the same bytes.
	public void ToText(String outText)
	{
		outText.AppendF("tanim2d {} {}\nloop {}\n", FormatMajor, FormatMinor, loop == .Once ? "once" : (loop == .Loop ? "loop" : "pingpong"));
		for (let frame in frames)
		{
			if (frame.image.IsEmpty)
				outText.AppendF("frame sheet \"{}\" {} \"{}\" ", frame.sheet, frame.region, frame.regionName);
			else
				outText.AppendF("frame image \"{}\" ", frame.image);
			frame.duration.ToString(outText, "R", null);
			if (frame.hasPivot)
			{
				outText.Append(" pivot ");
				frame.pivot.x.ToString(outText, "R", null);
				outText.Append(' ');
				frame.pivot.y.ToString(outText, "R", null);
			}
			outText.Append('\n');
			for (let event in frame.events)
			{
				outText.AppendF("event \"{}\" ", event.name);
				event.value.ToString(outText, "R", null);
				outText.Append('\n');
			}
		}
	}

	bool ParseInto(StringView text, String error, bool allowEmpty)
	{
		let line = scope SpriteSheet.Line();
		int number = 0, header = 0;
		Animation2DFrame frame = null;
		for (let raw in text.Split('\n'))
		{
			number++;
			if (!line.Split(raw)) { error.AppendF("Animation clip line {}: unterminated text.", number); return false; }
			if (line.tokens.IsEmpty) continue;
			let key = line.Word();
			bool ok = true;
			if (header == 0)
			{
				let major = line.Int(), minor = line.Int();
				if (key != "tanim2d" || !line.Done) { error.Append("Not a 2D animation clip: the 'tanim2d' header is missing."); return false; }
				if (major != FormatMajor || minor != FormatMinor)
				{
					error.AppendF("Animation clip format {}.{} needs a newer engine; this one reads {}.{}.", major, minor, FormatMajor, FormatMinor);
					return false;
				}
				header++;
				continue;
			}
			if (header == 1)
			{
				let mode = line.Word();
				loop = mode == "once" ? .Once : (mode == "pingpong" ? .PingPong : .Loop);
				ok = key == "loop" && line.Done && (mode == "once" || mode == "loop" || mode == "pingpong");
				header++;
			}
			else if (key == "frame")
			{
				frame = new Animation2DFrame();
				frames.Add(frame);
				let kind = line.Word();
				if (kind == "sheet")
				{
					let sheet = line.Quoted();
					frame.sheet.Set(sheet);
					frame.region = line.UInt();
					let regionName = line.Quoted();
					frame.regionName.Set(regionName);
					ok = SpriteSheet.IsValidSource(sheet) && (frame.region > 0 || !regionName.IsEmpty);
				}
				else if (kind == "image")
				{
					let image = line.Quoted();
					frame.image.Set(image);
					ok = SpriteSheet.IsValidSource(image);
				}
				else
					ok = false;
				frame.duration = line.Float();
				if (line.More)
				{
					line.Expect("pivot");
					frame.hasPivot = true;
					frame.pivot.x = line.Float();
					frame.pivot.y = line.Float();
				}
				ok &= line.Done && frame.duration >= MinDuration && frame.duration <= MaxDuration && frames.Count <= MaxFrames;
			}
			else if (key == "event" && frame != null)
			{
				let name = line.Quoted();
				let value = line.Float();
				ok = line.Done && !name.IsEmpty && name.Length <= 128 && frame.events.Count < MaxEvents;
				frame.events.Add(new .(name, value));
			}
			else
				ok = false;
			if (!ok) { error.AppendF("Animation clip line {} is malformed.", number); return false; }
		}
		if (header < 2 || (frames.IsEmpty && !allowEmpty)) { error.Append("The animation clip is incomplete: it needs a loop mode and a frame."); return false; }
		return true;
	}

	/// Replaces this clip's loop mode and frames with the parsed text; on failure nothing changes. Only the editor's
	/// undo steps may be without frames (`allowEmpty`).
	public bool Parse(StringView text, String error, bool allowEmpty = false)
	{
		let parsed = scope Animation2DClip();
		if (!parsed.ParseInto(text, error, allowEmpty)) return false;
		loop = parsed.loop;
		Swap!(frames, parsed.frames);
		return true;
	}

	/// The file's name without folder or extension.
	public static void NameOf(StringView path, String outName)
	{
		var stem = path;
		let slash = stem.LastIndexOf('/');
		if (slash >= 0) stem = stem.Substring(slash + 1);
		let dot = stem.LastIndexOf('.');
		if (dot > 0) stem = stem.Substring(0, dot);
		outName.Append(stem);
	}

	/// Loose or packed. `path` is a path on disk; the clip takes the file's name.
	public bool Load(StringView path, String error)
	{
		let text = scope String();
		if (!(AssetPack.ReadAllText(path, text) case .Ok)) { error.AppendF("Could not read {}.", path); return false; }
		if (!Parse(text, error)) return false;
		name.Clear();
		NameOf(path, name);
		return true;
	}

	public bool Save(StringView path, String error)
	{
		let text = ToText(.. scope .());
		// Never write a file that would not load.
		if (!scope Animation2DClip().Parse(text, error)) return false;
		if (!AtomicFile.Write(path, text, "animation clip")) { error.AppendF("Could not write {}.", path); return false; }
		SpriteAssets.Invalidate();
		return true;
	}

	/// Copies a sheet's authored animation. Null when the sheet has none of that name, or it has no usable frame.
	public static Animation2DClip FromSheet(StringView sheetPath, SpriteSheet sheet, StringView clipName)
	{
		let source = sheet.FindClip(clipName);
		if (source == null || source.frames.IsEmpty)
			return null;
		let clip = new Animation2DClip();
		clip.name.Set(clipName);
		clip.loop = source.loop ? .Loop : .Once;
		for (let from in source.frames)
		{
			let frame = new Animation2DFrame();
			frame.sheet.Set(sheetPath);
			frame.region = from.region;
			let resolution = scope SpriteResolution();
			sheet.Resolve(from.region, "", resolution);
			if (resolution.region != null)
				frame.regionName.Set(resolution.region.name);
			frame.duration = Math.Clamp(from.duration, MinDuration, MaxDuration);
			clip.frames.Add(frame);
		}
		return clip;
	}

	// ---- cache ----

	static Dictionary<String, Animation2DClip> sCache = new .() ~ DeleteDictionaryAndKeysAndValues!(_);

	/// Drops every cached clip (SpriteAssets.Invalidate).
	public static void Invalidate()
	{
		for (let entry in sCache) { delete entry.key; delete entry.value; }
		sCache.Clear();
	}

	/// True for text that names a clip asset itself, rather than a clip's name.
	public static bool IsReference(StringView text) => text.EndsWith(".tanim2d") || text.EndsWith(".tmotion2d") || text.Contains(".tsprites#");

	/// Loads (and caches) `Clips/walk.tanim2d`, `Motions/run.tmotion2d` or `Art/hero.tsprites#walk`, relative to the
	/// project. Null, with one warning, when it cannot be read. The clip is only valid until the cache is next dropped.
	public static Animation2DClip Get(StringView reference)
	{
		if (!IsReference(reference))
			return null;
		if (sCache.TryGetValueAlt(reference, let cached))
			return cached;
		Animation2DClip clip = null;
		let error = scope String();
		let hash = reference.IndexOf('#');
		if (hash >= 0)
		{
			let path = reference.Substring(0, hash);
			let sheet = scope SpriteSheet();
			if (sheet.Load(Assets.ResolvePath(path, .. scope .()), error))
			{
				clip = FromSheet(path, sheet, reference.Substring(hash + 1));
				if (clip == null)
					error.Append("The sheet has no animation of that name with frames.");
			}
		}
		else if (reference.EndsWith(".tmotion2d"))
		{
			let motion = new Motion2D();
			if (motion.Load(Assets.ResolvePath(reference, .. scope .()), error))
			{
				// A cooked file that had to be passed over still leaves the source to play.
				if (!error.IsEmpty)
					SpriteAssets.Warn(scope $"{reference}: {error}");
				clip = new Animation2DClip();
				NameOf(reference, clip.name);
				clip.loop = motion.loop;
				clip.motion = motion;
			}
			else
				delete motion;
		}
		else
		{
			clip = new Animation2DClip();
			if (!clip.Load(Assets.ResolvePath(reference, .. scope .()), error))
				DeleteAndNullify!(clip);
		}
		if (clip == null)
			SpriteAssets.Warn(scope $"{reference}: {error}");
		sCache[new String(reference)] = clip;
		return clip;
	}
}

/// An event playback passed: which frame of the clip and which of its events, or frame -1 and which of a skeletal
/// motion's events.
struct Animation2DFired
{
	public int32 frame;
	public int32 event;
	public this(int32 frame, int32 event) { this.frame = frame; this.event = event; }
}

/// Where playback of one clip is. The same total time gives the same frame (or motion time) and events however it is
/// divided into updates. A skeletal motion uses `elapsed` and `finished` only.
struct Animation2DCursor
{
	/// Seconds by which a boundary may be missed to rounding and still count as reached.
	public const double Epsilon = 1.0e-6;
	/// The most frames one update enters; a longer jump skips whole passes without their events.
	public const int MaxStepsPerUpdate = 4096;

	public int32 step;
	/// Seconds spent in the current step.
	public double into;
	/// Seconds since the clip started; a Once clip stops counting at its length.
	public double elapsed;
	public bool finished;
	/// A skeletal motion's last advance stopped short of the next pass's events.
	bool mHeld;

	/// Enters the first frame.
	public void Start(Animation2DClip clip, List<Animation2DFired> fired) mut
	{
		this = default;
		if (clip.motion != null)
			clip.motion.CollectStart(fired);
		else
			Enter(clip, 0, fired);
	}

	/// Moves to a time without firing anything.
	public void Seek(Animation2DClip clip, Animation2DLoop mode, double time) mut
	{
		let length = clip.Length(mode);
		elapsed = Math.Max(time, 0);
		finished = mode == .Once && elapsed >= length - Epsilon;
		if (finished)
			elapsed = length;
		mHeld = false;
		if (clip.motion != null)
		{
			step = 0;
			into = 0;
			return;
		}
		step = clip.StepAt(elapsed, mode, out into);
		if (finished)
			into = clip.frames[clip.FrameAt(step)].duration;
	}

	static void Enter(Animation2DClip clip, int32 frame, List<Animation2DFired> fired)
	{
		if (fired == null || frame < 0 || frame >= clip.frames.Count)
			return;
		for (int32 i < (int32)clip.frames[frame].events.Count)
			fired.Add(.(frame, i));
	}

	/// Moves `seconds` on, adding the events of each frame entered. With `hold`, a frame boundary that falls exactly
	/// at the end is not crossed (a transition takes over there).
	public void Advance(Animation2DClip clip, Animation2DLoop mode, double seconds, List<Animation2DFired> fired, bool hold = false) mut
	{
		if (clip.motion != null)
		{
			AdvanceMotion(clip.motion, mode, seconds, fired, hold);
			return;
		}
		let steps = clip.Steps(mode);
		if (steps == 0 || !(seconds > 0))
			return;
		// The clip may have been edited under us.
		if (step >= steps)
		{
			step = 0;
			into = 0;
		}
		elapsed += seconds;
		if (finished)
		{
			if (mode == .Once)
			{
				elapsed = clip.Length(mode);
				return;
			}
			finished = false;
		}
		var rest = seconds;
		let length = clip.Length(mode);
		if (mode != .Once && rest > length * 64)
			rest -= (Math.Floor(rest / length) - 64) * length;
		into += rest;
		for (int entered = 0; entered < MaxStepsPerUpdate; entered++)
		{
			let duration = (double)clip.frames[clip.FrameAt(step)].duration;
			if (into < duration - Epsilon)
				return;
			if (hold && into < duration + Epsilon)
				return;
			if (mode == .Once && step == steps - 1)
			{
				into = duration;
				elapsed = length;
				finished = true;
				return;
			}
			into = Math.Max(into - duration, 0);
			step = (step + 1) % steps;
			Enter(clip, clip.FrameAt(step), fired);
		}
		into = 0;
	}

	void AdvanceMotion(Motion2D motion, Animation2DLoop mode, double seconds, List<Animation2DFired> fired, bool hold) mut
	{
		if (!(seconds > 0))
			return;
		let length = motion.Cycle(mode);
		if (finished)
		{
			if (mode == .Once)
			{
				elapsed = length;
				return;
			}
			finished = false;
		}
		var from = elapsed;
		var to = from + seconds;
		if (mode == .Once && to >= length - Epsilon)
		{
			to = length;
			finished = true;
		}
		else if (mode != .Once && seconds > length * Motion2D.MaxPassesPerAdvance)
			from += (Math.Floor(seconds / length) - Motion2D.MaxPassesPerAdvance) * length;
		motion.Collect(mode, from, to, hold, mHeld, fired);
		mHeld = hold;
		elapsed = to;
	}
}
