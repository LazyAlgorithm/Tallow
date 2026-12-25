using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// The 2D Animation editor's commands on several frames at once: picking, moving, copying, timing, and adding a
/// numbered picture sequence or chosen sheet regions.
extension Animation2DEditorSession
{
	/// Where a range pick starts.
	int32 mAnchor;
	List<Animation2DFrame> mCopied = new .() ~ DeleteContainerAndItems!(_);

	public int CopiedCount => mCopied.Count;

	// ---- picking ----

	/// Adds a frame to those picked, or takes it out (never the last one).
	public void TogglePick(int32 index)
	{
		if (index < 0 || index >= clip.frames.Count) return;
		mAnchor = index;
		if (picked.Contains(index))
		{
			if (picked.Count == 1) return;
			picked.Remove(index);
			if (selected == index) selected = picked[0];
		}
		else
		{
			picked.Add(index);
			picked.Sort();
			selected = index;
		}
		MoveTo(StepStart(selected));
	}

	/// Picks every frame from the last one picked alone or toggled to `index`.
	public void PickTo(int32 index)
	{
		if (index < 0 || index >= clip.frames.Count) return;
		mAnchor = Math.Min(mAnchor, (int32)clip.frames.Count - 1);
		PickRange(Math.Min(mAnchor, index), Math.Abs(mAnchor - index) + 1, index);
		MoveTo(StepStart(selected));
	}

	public void PickAll()
	{
		if (!clip.frames.IsEmpty) PickRange(0, (int32)clip.frames.Count, selected);
	}

	void PickRange(int32 first, int count, int32 main)
	{
		picked.Clear();
		for (int32 i < (int32)count) picked.Add(first + i);
		selected = main;
	}

	// ---- the picked frames ----

	public bool RemovePicked(String error) => Edit(error, scope [&] () =>
	{
		if (picked.IsEmpty) return Fail(error, "Pick a frame first.");
		for (int i = picked.Count - 1; i >= 0; i--)
		{
			delete clip.frames[picked[i]];
			clip.frames.RemoveAt(picked[i]);
		}
		selected = picked[0];
		picked.Clear();
		return true;
	});

	/// Moves the picked frames, in order, in front of the frame now at `before` (the frame count: to the end).
	public bool MovePicked(int32 before, String error) => Edit(error, scope [&] () =>
	{
		if (picked.IsEmpty || before < 0 || before > clip.frames.Count) return Fail(error, "Pick the frames to move and a place in the clip.");
		let moved = scope List<Animation2DFrame>();
		var target = before;
		for (let i in picked)
		{
			moved.Add(clip.frames[i]);
			if (i < before) target--;
		}
		let main = picked.IndexOf(selected);
		for (int i = picked.Count - 1; i >= 0; i--)
			clip.frames.RemoveAt(picked[i]);
		clip.frames.Insert(target, moved);
		PickRange(target, moved.Count, target + (int32)main);
		return true;
	});

	/// Puts copies of `frames` at `at` and picks them.
	bool Put(List<Animation2DFrame> frames, int32 at, String error)
	{
		if (!InsertAt(at, frames.Count, let index, error)) return false;
		for (int i < frames.Count)
			clip.frames.Insert(index + i, Clone(frames[i]));
		PickRange(index, frames.Count, index);
		return true;
	}

	public bool DuplicatePicked(String error) => Edit(error, scope [&] () =>
	{
		if (picked.IsEmpty) return Fail(error, "Pick a frame first.");
		let from = scope List<Animation2DFrame>();
		for (let i in picked) from.Add(clip.frames[i]);
		return Put(from, picked.Back + 1, error);
	});

	public bool CopyPicked(String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		if (picked.IsEmpty) return Fail(error, "Pick a frame first.");
		ClearAndDeleteItems!(mCopied);
		for (let i in picked) mCopied.Add(Clone(clip.frames[i]));
		status.Set(scope $"Copied {mCopied.Count} frame(s).");
		return true;
	}

	public bool CutPicked(String error) => CopyPicked(error) && RemovePicked(error);

	/// Puts the copied frames, also from another clip, at `at` (-1: the end).
	public bool Paste(int32 at, String error) => Edit(error, scope [&] () =>
		mCopied.IsEmpty ? Fail(error, "Copy frames first.") : Put(mCopied, at, error));

	/// Turns the picked frames around, or the whole clip when at most one is picked.
	public bool ReversePicked(String error) => Edit(error, scope [&] () =>
	{
		let places = scope List<int32>();
		if (picked.Count > 1) places.AddRange(picked);
		else for (int32 i < (int32)clip.frames.Count) places.Add(i);
		for (int i < places.Count / 2)
			Swap!(clip.frames[places[i]], clip.frames[places[places.Count - 1 - i]]);
		return true;
	});

	public bool SetPickedDuration(float seconds, String error) => Edit(error, scope [&] () =>
	{
		if (!ValidDuration(seconds, error)) return false;
		for (let i in picked) clip.frames[i].duration = seconds;
		return true;
	});

	public bool SetPickedPivot(Vector2 pivot, String error) => Edit(error, scope [&] () =>
	{
		if (!pivot.x.IsFinite || !pivot.y.IsFinite) return Fail(error, "A pivot is two numbers.");
		for (let i in picked)
		{
			clip.frames[i].hasPivot = true;
			clip.frames[i].pivot = pivot;
		}
		return true;
	});

	// ---- adding ----

	/// Adds sheet regions, in the order given, as frames at `at` (-1: the end) and picks them.
	public bool AddRegions(StringView file, List<uint32> ids, int32 at, String error) => Edit(error, scope [&] () =>
	{
		let name = scope String();
		let sheet = scope SpriteSheet();
		if (!LoadSheet(file, name, sheet, error)) return false;
		if (ids.IsEmpty) return Fail(error, "Pick the regions to add.");
		let added = scope List<Animation2DFrame>();
		defer { ClearAndDeleteItems!(added); }
		for (let id in ids)
		{
			let region = FindRegion(sheet, name, id, "", error);
			if (region == null) return false;
			let frame = added.Add(.. new Animation2DFrame());
			frame.duration = frameSeconds;
			RegionFrame(name, region, frame);
		}
		return Put(added, at, error);
	});

	/// Splits `walk_012.png` into `walk_`, 12 and `.png`; false without a number.
	static bool SplitNumber(StringView file, out StringView stem, out int number, out StringView type)
	{
		number = 0;
		let dot = file.LastIndexOf('.');
		let end = dot < 0 ? file.Length : dot;
		var start = end;
		while (start > 0 && file[start - 1].IsDigit && end - start < 9) start--;
		stem = file.Substring(0, start);
		type = file.Substring(end);
		return start < end && int.Parse(file.Substring(start, end - start)) case .Ok(out number);
	}

	/// The pictures beside this one whose names differ only in the number at the end, in number order, project-relative.
	/// Just the picture itself when it has no number.
	public static void SequenceOf(StringView picture, List<String> outNames)
	{
		let slash = picture.LastIndexOf('/') + 1;
		let folder = picture.Substring(0, slash);
		if (SplitNumber(picture.Substring(slash), let stem, ?, let type))
		{
			let found = scope List<(int number, String name)>();
			let full = Assets.ResolvePath(folder.IsEmpty ? "." : folder.Substring(0, slash - 1), .. scope .());
			if (Directory.Exists(full))
				for (let entry in Directory.EnumerateFiles(full))
				{
					let name = entry.GetFileName(.. scope .());
					if (SplitNumber(name, let otherStem, let number, let otherType) && otherStem == stem && otherType == type)
						found.Add((number, new $"{folder}{name}"));
				}
			found.Sort(scope (a, b) => a.number != b.number ? a.number <=> b.number : a.name <=> b.name);
			for (let item in found) outNames.Add(item.name);
		}
		if (outNames.IsEmpty) outNames.Add(new String(picture));
	}

	/// Adds a picture and the others of its numbered sequence as frames at `at` (-1: the end) and picks them.
	public bool AddSequence(StringView picture, int32 at, String error) => Edit(error, scope [&] () =>
	{
		let name = scope String();
		if (!AssetName(picture, StringView[5](".png", ".jpg", ".jpeg", ".tga", ".bmp"), name, error)) return false;
		let names = scope List<String>();
		let added = scope List<Animation2DFrame>();
		defer { ClearAndDeleteItems!(names); ClearAndDeleteItems!(added); }
		SequenceOf(name, names);
		for (let each in names)
		{
			let frame = added.Add(.. new Animation2DFrame());
			frame.duration = frameSeconds;
			if (!ImageFrame(each, frame, error)) return false;
		}
		return Put(added, at, error);
	});
}
