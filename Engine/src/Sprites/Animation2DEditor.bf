using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D10: the 2D Animation editor's state and commands without UI: one `.tanim2d` clip of the loaded project, undo, and a
/// preview that plays and scrubs it. The window (Editor/src/Tools/Animation2DEditorWindow.bf) calls only this; scripts
/// (`Animation2DEditorScript.bf`) and `--animation2d-editor-test` drive it headless. See
/// docs/2d-suite/evidence/d10/editor.md.
///
/// File names are relative to the project (a full path inside it is also taken). Frames are numbered from 0. Every
/// command is one undo step; nothing is written until `Save`.
class Animation2DEditorSession
{
	public const int MaxUndo = 64;
	/// Undo snapshots are whole clip texts; the oldest go when they pass this.
	public const int MaxUndoBytes = 32 * 1024 * 1024;
	public const int MaxEventNameLength = 128;
	/// Events the preview keeps.
	public const int MaxLog = 64;
	public const float DefaultFrameSeconds = 0.1f;

	public Animation2DClip clip = new .() ~ delete _;
	/// The `.tanim2d`, relative to the project; empty when no clip is open.
	public String path = new .() ~ delete _;
	/// The picked frame; -1 without frames.
	public int32 selected = -1;
	/// Every picked frame, ascending; holds `selected`.
	public List<int32> picked = new .() ~ delete _;
	/// The duration new frames get when their source has none.
	public float frameSeconds = DefaultFrameSeconds;
	/// The last command's message or problem.
	public String status = new .() ~ delete _;

	/// Changes with every clip change; the window refills its fields from it.
	public int Revision { get; private set; }

	List<String> mUndo = new .() ~ DeleteContainerAndItems!(_);
	List<String> mRedo = new .() ~ DeleteContainerAndItems!(_);
	/// The text of the clip on disk; empty when it was never saved.
	String mSaved = new .() ~ delete _;
	bool mDirty;

	public int UndoCount => mUndo.Count;
	public int RedoCount => mRedo.Count;
	public bool IsOpen => !path.IsEmpty;
	public bool IsDirty => mDirty;
	public Animation2DFrame Selected => selected >= 0 && selected < clip.frames.Count ? clip.frames[selected] : null;

	// ---- helpers ----

	bool Fail(String error, StringView message)
	{
		error.Set(message);
		status.Set(message);
		return false;
	}

	bool Report(bool ok, String error)
	{
		if (!ok) status.Set(error);
		return ok;
	}

	bool RequireOpen(String error) => IsOpen || Fail(error, "Open or create a 2D animation clip first.");

	bool RequireSaved(String error) => !mDirty || Fail(error, "The open clip has unsaved changes; save or close it first.");

	bool RequireFrame(int32 index, String error)
	{
		if (!RequireOpen(error)) return false;
		return (index >= 0 && index < clip.frames.Count) || Fail(error, scope $"The clip has no frame {index}.");
	}

	/// The project-relative name of a file: `file` may also be a full path inside the project.
	public bool AssetName(StringView file, Span<StringView> types, String outName, String error)
	{
		let name = scope String();
		if (Path.IsPathRooted(file))
			Assets.MakeRelative(file, name);
		else
			name.Set(file);
		name.Replace('\\', '/');
		if (!SpriteSheet.IsValidSource(name) || Path.IsPathRooted(name))
			return Fail(error, scope $"'{file}' is not a file inside the project.");
		for (let type in types)
			if (name.EndsWith(type, .OrdinalIgnoreCase))
			{
				outName.Set(name);
				return true;
			}
		return Fail(error, scope $"'{file}' is not a {types[0]} file.");
	}

	public static bool IsPictureName(StringView name) => name.EndsWith(".png", .OrdinalIgnoreCase) ||
		name.EndsWith(".jpg", .OrdinalIgnoreCase) || name.EndsWith(".jpeg", .OrdinalIgnoreCase) ||
		name.EndsWith(".tga", .OrdinalIgnoreCase) || name.EndsWith(".bmp", .OrdinalIgnoreCase);

	void Touch()
	{
		Revision++;
		mDirty = IsOpen && clip.ToText(.. scope .()) != mSaved;
		selected = clip.frames.IsEmpty ? -1 : Math.Clamp(selected, 0, (int32)clip.frames.Count - 1);
		KeepPicked();
	}

	/// Moves the main pick to a frame, alone unless it is one of those picked.
	void Show(int32 index)
	{
		selected = index;
		KeepPicked();
	}

	void KeepPicked()
	{
		picked.RemoveAll(scope (i) => i >= clip.frames.Count);
		if (selected >= 0 && picked.Contains(selected)) return;
		picked.Clear();
		if (selected >= 0) picked.Add(selected);
	}

	static void Trim(List<String> steps)
	{
		int bytes = 0;
		for (let step in steps) bytes += step.Length;
		while (steps.Count > 1 && (steps.Count > MaxUndo || bytes > MaxUndoBytes))
		{
			bytes -= steps[0].Length;
			delete steps[0];
			steps.RemoveAt(0);
		}
	}

	bool mGesture, mGestureStep;

	/// Every change until EndGesture is one undo step (a drag). Undo, redo and file commands end it.
	public void BeginGesture()
	{
		mGesture = true;
		mGestureStep = false;
	}

	public void EndGesture() => mGesture = mGestureStep = false;

	/// Runs a clip command as one undo step. A command that changed nothing leaves no step; one whose result could not
	/// be read back is undone and fails.
	bool Edit(String error, delegate bool() command)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		let before = clip.ToText(.. scope .());
		let at = PreviewTime;
		if (!command()) return Report(false, error);
		let after = clip.ToText(.. scope .());
		status.Clear();
		if (after == before) return true;
		if (!clip.Parse(after, error, true))
		{
			clip.Parse(before, scope .(), true);
			return Report(false, error);
		}
		if (!mGestureStep)
		{
			mUndo.Add(new String(before));
			mGestureStep = mGesture;
		}
		ClearAndDeleteItems!(mRedo);
		Trim(mUndo);
		Touch();
		FollowEdit(at);
		return true;
	}

	bool Step(List<String> from, List<String> to, StringView what)
	{
		EndGesture();
		if (from.IsEmpty) { status.Set(scope $"Nothing to {what}."); return false; }
		let at = PreviewTime;
		let now = clip.ToText(.. new .());
		let target = from.Back;
		let error = scope String();
		if (!clip.Parse(target, error, true)) { delete now; status.Set(error); return false; }
		from.PopBack();
		delete target;
		to.Add(now);
		status.Clear();
		picked.Clear();
		Touch();
		FollowEdit(at);
		return true;
	}

	public bool Undo() => Step(mUndo, mRedo, "undo");
	public bool Redo() => Step(mRedo, mUndo, "redo");

	// ---- file commands ----

	void Reset(StringView file)
	{
		EndGesture();
		picked.Clear();
		ClearAndDeleteItems!(mUndo);
		ClearAndDeleteItems!(mRedo);
		path.Set(file);
		selected = 0;
		StopPreview();
	}

	/// Closes the clip, dropping unsaved changes.
	public void Close()
	{
		clip.loop = .Loop;
		clip.name.Clear();
		ClearAndDeleteItems!(clip.frames);
		mSaved.Clear();
		Reset("");
		Touch();
		status.Clear();
	}

	/// Starts a clip at a path where there is no file yet; Save writes it once it has a frame.
	public bool New(StringView file, String error)
	{
		error.Clear();
		let name = scope String();
		if (!RequireSaved(error) || !AssetName(file, StringView[1](".tanim2d"), name, error)) return false;
		if (AssetPack.Exists(Assets.ResolvePath(name, .. scope .()))) return Fail(error, scope $"{name} exists already; open it.");
		Close();
		path.Set(name);
		Animation2DClip.NameOf(name, clip.name);
		Touch();
		status.Set(scope $"New clip {name}: add a frame.");
		return true;
	}

	/// Opens a `.tanim2d`. On failure the open clip is unchanged.
	public bool Open(StringView file, String error)
	{
		error.Clear();
		let name = scope String();
		if (!RequireSaved(error) || !AssetName(file, StringView[1](".tanim2d"), name, error)) return false;
		let loaded = scope Animation2DClip();
		if (!loaded.Load(Assets.ResolvePath(name, .. scope .()), error)) return Report(false, error);
		let text = loaded.ToText(.. scope .());
		Close();
		clip.Parse(text, error);
		clip.name.Set(loaded.name);
		Reset(name);
		mSaved.Set(text);
		Touch();
		Select(0);
		status.Set(scope $"Opened {name}.");
		return true;
	}

	public bool Save(String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		if (clip.frames.IsEmpty) return Fail(error, "A clip needs at least one frame to be saved.");
		if (!clip.Save(Assets.ResolvePath(path, .. scope .()), error)) return Report(false, error);
		clip.ToText(mSaved..Clear());
		Touch();
		status.Set(scope $"Saved {path}.");
		return true;
	}

	// ---- frames ----

	/// Where a new frame goes: `at`, or the end for -1.
	bool InsertAt(int32 at, int count, out int32 index, String error)
	{
		index = at < 0 ? (int32)clip.frames.Count : at;
		if (index > clip.frames.Count) return Fail(error, scope $"The clip has no position {at}.");
		if (clip.frames.Count + count > Animation2DClip.MaxFrames)
			return Fail(error, scope $"A clip holds at most {Animation2DClip.MaxFrames} frames.");
		return true;
	}

	bool ImageFrame(StringView picture, Animation2DFrame frame, String error)
	{
		let name = scope String();
		if (!AssetName(picture, StringView[5](".png", ".jpg", ".jpeg", ".tga", ".bmp"), name, error)) return false;
		frame.sheet.Clear();
		frame.region = 0;
		frame.regionName.Clear();
		frame.image.Set(name);
		if (!scope Animation2DLook().Resolve(frame)) return Fail(error, scope $"Could not read the picture {name}.");
		return true;
	}

	bool LoadSheet(StringView file, String outName, SpriteSheet sheet, String error)
	{
		if (!AssetName(file, StringView[1](".tsprites"), outName, error)) return false;
		return Report(sheet.Load(Assets.ResolvePath(outName, .. scope .()), error), error);
	}

	static void RegionFrame(StringView sheetName, SpriteRegion region, Animation2DFrame frame)
	{
		frame.image.Clear();
		frame.sheet.Set(sheetName);
		frame.region = region.id;
		frame.regionName.Set(region.name);
	}

	/// A live region by ID, or by name when `id` is 0.
	SpriteRegion FindRegion(SpriteSheet sheet, StringView sheetName, uint32 id, StringView regionName, String error)
	{
		let region = id != 0 ? sheet.Find(id) : sheet.FindName(regionName);
		if (region == null)
			Fail(error, id != 0 ? scope $"{sheetName} has no region {id}." : scope $"{sheetName} has no region '{regionName}'.");
		return region;
	}

	/// Adds a picture as a frame at `at` (-1: the end) and picks it.
	public bool AddImage(StringView picture, int32 at, String error) => Edit(error, scope [&] () =>
	{
		if (!InsertAt(at, 1, let index, error)) return false;
		let frame = new Animation2DFrame();
		frame.duration = frameSeconds;
		if (!ImageFrame(picture, frame, error)) { delete frame; return false; }
		clip.frames.Insert(index, frame);
		picked.Clear();
		selected = index;
		return true;
	});

	/// Adds a sheet region (by ID, or by name when `id` is 0) as a frame at `at` (-1: the end) and picks it.
	public bool AddRegion(StringView file, uint32 id, StringView regionName, int32 at, String error) => Edit(error, scope [&] () =>
	{
		if (!InsertAt(at, 1, let index, error)) return false;
		let name = scope String();
		let sheet = scope SpriteSheet();
		if (!LoadSheet(file, name, sheet, error)) return false;
		let region = FindRegion(sheet, name, id, regionName, error);
		if (region == null) return false;
		let frame = new Animation2DFrame();
		frame.duration = frameSeconds;
		RegionFrame(name, region, frame);
		clip.frames.Insert(index, frame);
		picked.Clear();
		selected = index;
		return true;
	});

	/// Adds a sheet's animation with its durations (and its loop mode, into an empty clip), or with an empty
	/// `animation` every region of the sheet in ID order, at `at` (-1: the end).
	public bool AddSheet(StringView file, StringView animation, String error, int32 at = -1) => Edit(error, scope [&] () =>
	{
		let name = scope String();
		let sheet = scope SpriteSheet();
		if (!LoadSheet(file, name, sheet, error)) return false;
		let added = scope List<Animation2DFrame>();
		defer { ClearAndDeleteItems!(added); }
		var loop = clip.loop;
		if (animation.IsEmpty)
		{
			for (let region in sheet.regions)
			{
				let frame = new Animation2DFrame();
				frame.duration = frameSeconds;
				RegionFrame(name, region, frame);
				added.Add(frame);
			}
		}
		else
		{
			let source = sheet.FindClip(animation);
			if (source == null) return Fail(error, scope $"{name} has no animation '{animation}'.");
			loop = source.loop ? .Loop : .Once;
			for (let from in source.frames)
			{
				let region = FindRegion(sheet, name, from.region, "", error);
				if (region == null) return false;
				let frame = new Animation2DFrame();
				frame.duration = Math.Clamp(from.duration, Animation2DClip.MinDuration, Animation2DClip.MaxDuration);
				RegionFrame(name, region, frame);
				added.Add(frame);
			}
		}
		if (added.IsEmpty) return Fail(error, scope $"{name} has nothing to add.");
		if (!InsertAt(at, added.Count, let index, error)) return false;
		if (clip.frames.IsEmpty) clip.loop = loop;
		clip.frames.Insert(index, added);
		added.Clear();
		picked.Clear();
		selected = index;
		return true;
	});

	/// Changes a frame's picture, keeping its duration, pivot and events.
	public bool SetImage(int32 index, StringView picture, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireFrame(index, error)) return false;
		let changed = scope Animation2DFrame();
		if (!ImageFrame(picture, changed, error)) return false;
		let frame = clip.frames[index];
		frame.sheet.Clear();
		frame.region = 0;
		frame.regionName.Clear();
		frame.image.Set(changed.image);
		return true;
	});

	public bool SetRegion(int32 index, StringView file, uint32 id, StringView regionName, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireFrame(index, error)) return false;
		let name = scope String();
		let sheet = scope SpriteSheet();
		if (!LoadSheet(file, name, sheet, error)) return false;
		let region = FindRegion(sheet, name, id, regionName, error);
		if (region == null) return false;
		RegionFrame(name, region, clip.frames[index]);
		return true;
	});

	public bool RemoveFrame(int32 index, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireFrame(index, error)) return false;
		delete clip.frames[index];
		clip.frames.RemoveAt(index);
		if (selected > index) selected--;
		picked.Clear();
		return true;
	});

	/// Moves a frame to another position; its events, duration and pivot go with it.
	public bool MoveFrame(int32 from, int32 to, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireFrame(from, error) || !RequireFrame(to, error)) return false;
		let frame = clip.frames[from];
		clip.frames.RemoveAt(from);
		clip.frames.Insert(to, frame);
		picked.Clear();
		selected = to;
		return true;
	});

	static Animation2DFrame Clone(Animation2DFrame source)
	{
		let frame = new Animation2DFrame();
		frame.sheet.Set(source.sheet);
		frame.region = source.region;
		frame.regionName.Set(source.regionName);
		frame.image.Set(source.image);
		frame.duration = source.duration;
		frame.hasPivot = source.hasPivot;
		frame.pivot = source.pivot;
		for (let event in source.events)
			frame.events.Add(new .(event.name, event.value));
		return frame;
	}

	/// Puts a copy of a frame (events and all) after it.
	public bool DuplicateFrame(int32 index, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireFrame(index, error)) return false;
		if (!InsertAt(index + 1, 1, let at, error)) return false;
		clip.frames.Insert(at, Clone(clip.frames[index]));
		picked.Clear();
		selected = at;
		return true;
	});

	// ---- timing, pivots, events ----

	bool ValidDuration(float seconds, String error) =>
		(seconds >= Animation2DClip.MinDuration && seconds <= Animation2DClip.MaxDuration) ||
		Fail(error, scope $"A frame lasts {Animation2DClip.MinDuration} to {Animation2DClip.MaxDuration} seconds.");

	/// One frame's duration, or every frame's with an index of -1.
	public bool SetDuration(int32 index, float seconds, String error) => Edit(error, scope [&] () =>
	{
		if (!ValidDuration(seconds, error) || (index != -1 && !RequireFrame(index, error))) return false;
		for (int32 i < (int32)clip.frames.Count)
			if (index == -1 || i == index)
				clip.frames[i].duration = seconds;
		return true;
	});

	/// Gives every frame the duration of this many frames a second.
	public bool SetFrameRate(float framesPerSecond, String error)
	{
		error.Clear();
		if (!(framesPerSecond > 0) || !framesPerSecond.IsFinite) return Fail(error, "Frames per second must be above 0.");
		return SetDuration(-1, 1.0f / framesPerSecond, error);
	}

	public bool SetLoop(Animation2DLoop loop, String error) => Edit(error, scope [&] () => { clip.loop = loop; return true; });

	/// A frame's own pivot (0,0 the picture's bottom left, 1,1 its top right), or every frame's with an index of -1.
	public bool SetPivot(int32 index, Vector2 pivot, String error) => Edit(error, scope [&] () =>
	{
		if (!pivot.x.IsFinite || !pivot.y.IsFinite) return Fail(error, "A pivot is two numbers.");
		if (index != -1 && !RequireFrame(index, error)) return false;
		for (int32 i < (int32)clip.frames.Count)
			if (index == -1 || i == index)
			{
				clip.frames[i].hasPivot = true;
				clip.frames[i].pivot = pivot;
			}
		return true;
	});

	/// The pivot under a point of the frame's picture: texels from the shown rectangle's bottom left, rounded to half
	/// texels. With several frames picked, `index` among them, they all take it.
	public bool SetPivotAt(int32 index, float x, float y, String error)
	{
		error.Clear();
		if (!RequireFrame(index, error)) return false;
		let look = scope Animation2DLook();
		if (!look.Resolve(clip.frames[index])) return Fail(error, look.message);
		let px = (float)Math.Round(x * 2) * 0.5f, py = (float)Math.Round(y * 2) * 0.5f;
		let at = Vector2(px / look.rect.width, py / look.rect.height);
		if (picked.Count > 1 && picked.Contains(index)) return SetPickedPivot(at, error);
		return SetPivot(index, at, error);
	}

	/// Drops a frame's own pivot (or every frame's with -1), so the sheet region's or renderer's shows again.
	public bool ClearPivot(int32 index, String error) => Edit(error, scope [&] () =>
	{
		if (index != -1 && !RequireFrame(index, error)) return false;
		for (int32 i < (int32)clip.frames.Count)
			if (index == -1 || i == index)
			{
				clip.frames[i].hasPivot = false;
				clip.frames[i].pivot = .(0.5f, 0.5f);
			}
		return true;
	});

	bool ValidEvent(StringView name, float value, String error)
	{
		bool ok = !name.IsEmpty && name.Length <= MaxEventNameLength && value.IsFinite;
		for (let c in name.RawChars)
			ok &= c != '"' && (uint8)c >= 32;
		return ok || Fail(error, scope $"An event needs a name of 1 to {MaxEventNameLength} characters without quotes or line breaks, and a number.");
	}

	public bool AddEvent(int32 index, StringView name, float value, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireFrame(index, error) || !ValidEvent(name, value, error)) return false;
		let events = clip.frames[index].events;
		if (events.Count >= Animation2DClip.MaxEvents) return Fail(error, scope $"A frame carries at most {Animation2DClip.MaxEvents} events.");
		events.Add(new .(name, value));
		return true;
	});

	bool RequireEvent(int32 index, int32 event, String error)
	{
		if (!RequireFrame(index, error)) return false;
		return (event >= 0 && event < clip.frames[index].events.Count) || Fail(error, scope $"Frame {index} has no event {event}.");
	}

	public bool SetEvent(int32 index, int32 event, StringView name, float value, String error)
	{
		// The name may be the event's own text, which Edit's read-back replaces.
		let copy = scope String(name);
		return Edit(error, scope [&] () =>
		{
			if (!RequireEvent(index, event, error) || !ValidEvent(copy, value, error)) return false;
			let target = clip.frames[index].events[event];
			target.name.Set(copy);
			target.value = value;
			return true;
		});
	}

	public bool RemoveEvent(int32 index, int32 event, String error) => Edit(error, scope [&] () =>
	{
		if (!RequireEvent(index, event, error)) return false;
		let events = clip.frames[index].events;
		delete events[event];
		events.RemoveAt(event);
		return true;
	});

	/// Frames whose picture cannot be shown, or whose region reference has changed.
	public void Diagnose(List<String> output)
	{
		if (!IsOpen)
			return;
		if (clip.frames.IsEmpty)
			output.Add(new String("The clip has no frames."));
		let look = scope Animation2DLook();
		for (int32 i < (int32)clip.frames.Count)
		{
			look.Resolve(clip.frames[i]);
			if (!look.message.IsEmpty)
				output.Add(new $"Frame {i}: {look.message}");
		}
	}

	// ---- preview ----

	Animation2DCursor mCursor;
	/// Whether the first frame has been entered (its events fired).
	bool mEntered;
	public bool IsPlaying { get; private set; }
	/// Preview speed; the clip is not changed.
	public float previewSpeed = 1;
	/// Events the preview passed, "frame:name value", oldest first.
	public List<String> fired = new .() ~ DeleteContainerAndItems!(_);
	/// Counts every event, also those dropped from `fired`.
	public int FiredCount { get; private set; }

	/// Seconds one pass takes.
	public double PreviewLength => clip.frames.IsEmpty ? 0 : clip.Length(clip.loop);
	/// The frame the preview shows; -1 without frames.
	public int32 PreviewFrame => !clip.frames.IsEmpty && mCursor.step < clip.Steps(clip.loop) ? clip.FrameAt(mCursor.step) : -1;
	public bool IsFinished => mCursor.finished;
	/// Seconds the preview is into its frame, and whether a ping-pong is on its way back.
	public double FrameTime => PreviewFrame < 0 ? 0 : mCursor.into;
	public bool IsReturning => mCursor.step >= clip.frames.Count;

	/// Seconds into the current pass.
	public double PreviewTime
	{
		get
		{
			if (clip.frames.IsEmpty || mCursor.step >= clip.Steps(clip.loop))
				return 0;
			var time = mCursor.into;
			for (int32 step < mCursor.step)
				time += clip.frames[clip.FrameAt(step)].duration;
			return time;
		}
	}

	/// When a step of a pass starts.
	public double StepStart(int32 step)
	{
		double time = 0;
		for (int32 i < Math.Min(step, clip.Steps(clip.loop)))
			time += clip.frames[clip.FrameAt(i)].duration;
		return time;
	}

	void StopPreview()
	{
		mCursor = default;
		mEntered = false;
		IsPlaying = false;
		ClearAndDeleteItems!(fired);
		FiredCount = 0;
	}

	void MoveTo(double time)
	{
		if (clip.frames.IsEmpty) { mCursor = default; return; }
		mCursor.Seek(clip, clip.loop, time);
		mEntered = true;
	}

	/// After a change: a playing preview carries on from its time, a stopped one shows the picked frame.
	void FollowEdit(double time)
	{
		if (clip.frames.IsEmpty)
		{
			mCursor = default;
			mEntered = IsPlaying = false;
		}
		else if (IsPlaying)
			MoveTo(Math.Min(time, PreviewLength));
		else
			MoveTo(StepStart(selected));
	}

	/// Picks a frame and shows its start.
	public void Select(int32 index)
	{
		if (index < 0 || index >= clip.frames.Count)
			return;
		picked.Clear();
		Show(index);
		mAnchor = index;
		MoveTo(StepStart(index));
	}

	/// Moves the preview to a time without firing events, and picks the frame showing there. A repeating clip wraps.
	public void Scrub(double time)
	{
		if (clip.frames.IsEmpty || !time.IsFinite)
			return;
		MoveTo(time);
		Show(PreviewFrame);
	}

	/// Goes to the start of the next (or an earlier) step of the pass, wrapping, without firing events.
	public void StepFrames(int32 delta)
	{
		if (clip.frames.IsEmpty)
			return;
		IsPlaying = false;
		let steps = clip.Steps(clip.loop);
		let step = ((Math.Min(mCursor.step, steps - 1) + delta) % steps + steps) % steps;
		Scrub(StepStart(step));
	}

	void Take(List<Animation2DFired> passed)
	{
		for (let item in passed)
		{
			let event = clip.frames[item.frame].events[item.event];
			fired.Add(new $"{item.frame}:{event.name} {event.value}");
			FiredCount++;
		}
		while (fired.Count > MaxLog)
		{
			delete fired[0];
			fired.RemoveAt(0);
		}
	}

	/// Plays from where the preview is; a finished clip starts again. Entering the first frame fires its events.
	public void Play()
	{
		if (clip.frames.IsEmpty)
			return;
		if (!mEntered || mCursor.finished)
		{
			let passed = scope List<Animation2DFired>();
			mCursor.Start(clip, passed);
			mEntered = true;
			Take(passed);
		}
		IsPlaying = true;
	}

	public void Pause() => IsPlaying = false;

	/// Back to the start, stopped, with an empty event log.
	public void Rewind()
	{
		StopPreview();
		if (!clip.frames.IsEmpty)
			Show(0);
	}

	/// Moves a playing preview on by `seconds` at the preview speed, as the runtime would.
	public void Advance(double seconds)
	{
		if (!IsPlaying || clip.frames.IsEmpty)
			return;
		let passed = scope List<Animation2DFired>();
		mCursor.Advance(clip, clip.loop, seconds * Math.Max(previewSpeed, 0), passed);
		Take(passed);
		Show(PreviewFrame);
		if (mCursor.finished)
			IsPlaying = false;
	}
}
