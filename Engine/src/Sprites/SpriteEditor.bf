using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.5: the Sprite Editor's state and commands without UI: one `.tsprites` sheet with its picture, undo, the pointer
/// tools of the canvas, animation editing and a `.tatlas` definition to pack. The window (Editor/src/Tools/
/// SpriteEditorWindow.bf) calls only this; scripts (`SpriteEditorScript.bf`) and `--sprite-editor-test` drive it
/// headless. See docs/2d-suite/evidence/d9/sprite-editor.md.
///
/// Every sheet command is one undo step. Nothing is written until `Save`. The atlas definition has no undo; it is saved
/// by `SaveAtlas` or `Pack`.
enum SpriteEditorTool : uint8
{
	/// Click a region to pick it; drag its inside to move it, its edges and corners to resize it.
	Select,
	/// Drag out a new region.
	Create,
	/// Click or drag to place the picked region's pivot.
	Pivot,
	/// Drag the picked region's nine-slice guides.
	Border
}

extension SpriteEditorTool
{
	public StringView Name
	{
		get
		{
			switch (this)
			{
			case .Select: return "Select";
			case .Create: return "New Region";
			case .Pivot: return "Pivot";
			case .Border: return "Nine-slice";
			}
		}
	}
}

class SpriteEditorSession
{
	public const int MaxUndo = 64;
	/// Undo snapshots are whole sheet texts; the oldest go when they pass this.
	public const int MaxUndoBytes = 32 * 1024 * 1024;
	public const float MinZoom = 1.0f / 32, MaxZoom = 64;
	/// How near a handle or guide the pointer grabs it, in view pixels.
	public const float HandlePixels = 6;
	public const float DefaultFrameSeconds = 0.1f;

	public SpriteSheet sheet = new .() ~ delete _;
	/// The `.tsprites` file; empty when no sheet is open.
	public String path = new .() ~ delete _;
	/// The picture's RGBA8 texels, top row first; empty when it could not be read.
	public List<uint8> pixels = new .() ~ delete _;
	public int32 pictureWidth, pictureHeight;
	/// The picked region's ID; 0: none.
	public uint32 selected;
	public SpriteEditorTool tool = .Select;
	/// What the last slicing or reimport did.
	public SpriteImportReport report = new .() ~ delete _;
	/// The last command's message or problem.
	public String status = new .() ~ delete _;

	/// Changes with every sheet change; the window rebuilds its edit fields from it.
	public int Revision { get; private set; }
	/// Changes when `pixels` is read again.
	public int PictureRevision { get; private set; }

	List<String> mUndo = new .() ~ DeleteContainerAndItems!(_);
	List<String> mRedo = new .() ~ DeleteContainerAndItems!(_);
	/// The text of the sheet on disk; empty when it was never saved.
	String mSaved = new .() ~ delete _;
	/// IDs below this may be in a saved file, so they are never handed out again.
	uint32 mSavedNextId = 1;
	bool mDirty;

	public int UndoCount => mUndo.Count;
	public int RedoCount => mRedo.Count;
	public bool IsOpen => !path.IsEmpty;
	public bool IsDirty => mDirty;
	public bool HasPicture => !pixels.IsEmpty;
	public SpriteRegion Selected => sheet.Find(selected);

	// ---- view (picture texels, origin top-left) ----

	public float zoom = 1;
	/// The picture point shown at the centre of the view.
	public float centerX, centerY;

	public ImagePoint ViewToPicture(float vx, float vy, float viewWidth, float viewHeight) =>
		.(centerX + (vx - viewWidth * 0.5f) / zoom, centerY + (vy - viewHeight * 0.5f) / zoom);

	public ImagePoint PictureToView(float px, float py, float viewWidth, float viewHeight) =>
		.((px - centerX) * zoom + viewWidth * 0.5f, (py - centerY) * zoom + viewHeight * 0.5f);

	public void ZoomAt(float factor, float vx, float vy, float viewWidth, float viewHeight)
	{
		let before = ViewToPicture(vx, vy, viewWidth, viewHeight);
		zoom = Math.Clamp(zoom * factor, MinZoom, MaxZoom);
		let after = ViewToPicture(vx, vy, viewWidth, viewHeight);
		centerX += before.x - after.x; centerY += before.y - after.y;
	}

	public void Pan(float dx, float dy) { centerX -= dx / zoom; centerY -= dy / zoom; }

	/// Shows a `width` x `height` picture whole: a power of two at 1 and above, free below.
	public void Fit(float width, float height, float viewWidth, float viewHeight)
	{
		let w = Math.Max(width, 1), h = Math.Max(height, 1);
		let fit = Math.Min((viewWidth - 32) / w, (viewHeight - 32) / h);
		zoom = Math.Clamp(fit >= 1 ? (float)Math.Pow(2.0f, Math.Floor(Math.Log(fit) / Math.Log(2.0f))) : Math.Max(fit, MinZoom), MinZoom, MaxZoom);
		centerX = w * 0.5f; centerY = h * 0.5f;
	}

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

	bool RequireOpen(String error) => IsOpen || Fail(error, "Open or import a sprite sheet first.");

	void Touch()
	{
		Revision++;
		mDirty = IsOpen && sheet.ToText(.. scope .()) != mSaved;
		if (selected != 0 && sheet.Find(selected) == null) selected = 0;
	}

	/// Records the step that started from `before`; a command that changed nothing leaves no step.
	void Commit(StringView before)
	{
		if (sheet.ToText(.. scope .()) == before) return;
		mUndo.Add(new String(before));
		ClearAndDeleteItems!(mRedo);
		Trim(mUndo);
		Touch();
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

	/// Runs a sheet command as one undo step.
	bool Edit(String error, delegate bool() command)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		CancelDrag();
		let before = sheet.ToText(.. scope .());
		if (!command()) return Report(false, error);
		Commit(before);
		status.Clear();
		return true;
	}

	static SpriteRegion Clone(SpriteRegion region)
	{
		let copy = new SpriteRegion();
		copy.id = region.id; copy.name.Set(region.name); copy.rect = region.rect; copy.pivot = region.pivot;
		copy.border = region.border; copy.manual = region.manual; copy.hash = region.hash; copy.redirect = region.redirect;
		return copy;
	}

	/// Replaces the sheet with a snapshot. An ID that may be on disk but is not in the snapshot stays, as a removed
	/// region, so references to it keep resolving.
	bool Restore(StringView text, String error)
	{
		let restored = new SpriteSheet();
		defer delete restored;
		if (!restored.Parse(text, error)) return false;
		for (let list in List<SpriteRegion>[2](sheet.regions, sheet.retired))
			for (let region in list)
				if (region.id < mSavedNextId && restored.Find(region.id) == null && restored.FindRetired(region.id) == null)
				{
					let gone = Clone(region);
					gone.redirect = 0;
					gone.manual = false;
					SpriteSheet.InsertById(restored.retired, gone);
				}
		restored.nextId = Math.Max(restored.nextId, mSavedNextId);
		return sheet.Parse(restored.ToText(.. scope .()), error);
	}

	bool Step(List<String> from, List<String> to, StringView what)
	{
		CancelDrag();
		if (from.IsEmpty) { status.Set(scope $"Nothing to {what}."); return false; }
		let now = sheet.ToText(.. new .());
		let target = from.Back;
		let error = scope String();
		if (!Restore(target, error)) { delete now; status.Set(error); return false; }
		from.PopBack();
		delete target;
		to.Add(now);
		report.Clear();
		Touch();
		status.Clear();
		return true;
	}

	public bool Undo() => Step(mUndo, mRedo, "undo");
	public bool Redo() => Step(mRedo, mUndo, "redo");

	// ---- file commands ----

	bool ReadPicture(StringView assetPath, SpriteSheet of, String error)
	{
		pixels.Clear();
		pictureWidth = pictureHeight = 0;
		PictureRevision++;
		let picture = of.SourcePath(assetPath, .. scope .());
		int32 width = 0, height = 0;
		let data = Native.tn_image_load(picture.CStr(), &width, &height);
		if (data == null) { error.AppendF("Could not read the picture {}.", picture); return false; }
		defer Native.tn_image_free(data);
		if (width > SpriteSheet.MaxImageSize || height > SpriteSheet.MaxImageSize)
		{
			error.AppendF("{} is larger than {} texels.", picture, SpriteSheet.MaxImageSize);
			return false;
		}
		pictureWidth = width; pictureHeight = height;
		pixels.AddRange(Span<uint8>(data, (int)width * height * 4));
		return true;
	}

	void Reset(StringView file)
	{
		mDragging = false;
		ClearAndDeleteItems!(mUndo);
		ClearAndDeleteItems!(mRedo);
		path.Set(file);
		selected = 0;
		report.Clear();
		centerX = Math.Max(sheet.width, pictureWidth) * 0.5f;
		centerY = Math.Max(sheet.height, pictureHeight) * 0.5f;
	}

	bool RequireSaved(String error) =>
		!mDirty || Fail(error, "The open sprite sheet has unsaved changes; save or close it first.");

	/// Closes the sheet, dropping unsaved changes.
	public void Close()
	{
		let empty = scope SpriteSheet();
		Swap(empty);
		pixels.Clear();
		pictureWidth = pictureHeight = 0;
		PictureRevision++;
		mSaved.Clear();
		mSavedNextId = 1;
		Reset("");
		Touch();
		status.Clear();
	}

	/// Takes the other sheet's contents.
	void Swap(SpriteSheet other)
	{
		sheet.source.Set(other.source);
		sheet.width = other.width; sheet.height = other.height; sheet.pixelsPerUnit = other.pixelsPerUnit; sheet.nextId = other.nextId;
		sheet.slicing.CopyFrom(other.slicing);
		Swap!(sheet.regions, other.regions);
		Swap!(sheet.retired, other.retired);
		Swap!(sheet.clips, other.clips);
	}

	/// Opens a `.tsprites`. A missing picture still opens the sheet. On failure the open sheet is unchanged.
	public bool Open(StringView file, String error)
	{
		error.Clear();
		if (!RequireSaved(error)) return false;
		let loaded = scope SpriteSheet();
		if (!loaded.Load(file, error)) return Report(false, error);
		Swap(loaded);
		let problem = scope String();
		let read = ReadPicture(file, sheet, problem);
		Reset(file);
		sheet.ToText(mSaved..Clear());
		mSavedNextId = sheet.nextId;
		Touch();
		if (!read) status.Set(problem);
		else if (pictureWidth != sheet.width || pictureHeight != sheet.height)
			status.Set(scope $"The picture is {pictureWidth}x{pictureHeight} but was imported at {sheet.width}x{sheet.height}: reimport it.");
		else status.Set(scope $"Opened {Path.GetFileName(file, .. scope .())}.");
		return true;
	}

	/// The sheet that belongs to a picture: `<stem>.tsprites` beside it.
	public static void SheetPath(StringView picture, String outPath)
	{
		let folder = Path.GetDirectoryPath(picture, .. scope .());
		if (!folder.IsEmpty) outPath.AppendF("{}/", folder);
		Path.GetFileNameWithoutExtension(picture, outPath);
		outPath.Append(".tsprites");
	}

	/// Opens the picture's sheet, or starts a new one beside it with one region per alpha island (not saved yet).
	public bool Import(StringView picture, String error)
	{
		error.Clear();
		if (!RequireSaved(error)) return false;
		let target = SheetPath(picture, .. scope .());
		let name = Path.GetFileName(picture, .. scope .());
		if (File.Exists(target))
		{
			let existing = scope SpriteSheet();
			if (!existing.Load(target, error)) return Report(false, error);
			if (existing.source != name)
				return Fail(error, scope $"{target} belongs to the picture '{existing.source}', not '{name}'.");
			return Open(target, error);
		}
		let next = scope SpriteSheet();
		next.source.Set(name);
		if (!SpriteSheet.IsValidSource(next.source)) return Fail(error, scope $"'{name}' cannot be a sprite sheet's picture.");
		let previousPixels = scope List<uint8>();
		previousPixels.AddRange(pixels);
		let previousWidth = pictureWidth, previousHeight = pictureHeight;
		next.slicing.mode = .Auto;
		let imported = scope SpriteImportReport();
		bool ok = ReadPicture(target, next, error);
		var sliced = ok && SpriteSlicer.Reimport(next, target, imported, error);
		if (ok && !sliced)
		{
			// Too many islands to slice by alpha: start empty and let the author choose.
			let reason = scope String(error);
			error.Clear();
			next.slicing.mode = .Manual;
			if (SpriteSlicer.Reimport(next, target, imported, error))
			{
				imported.messages.Add(new $"Automatic slicing failed: {reason}");
				sliced = true;
			}
		}
		if (!sliced)
		{
			pixels.Clear();
			pixels.AddRange(previousPixels);
			pictureWidth = previousWidth; pictureHeight = previousHeight;
			PictureRevision++;
			return Report(false, error);
		}
		Swap(next);
		Reset(target);
		TakeReport(imported);
		mSaved.Clear();
		mSavedNextId = 1;
		Touch();
		status.Set(scope $"Imported {name}: {sheet.regions.Count} regions (not saved yet).");
		return true;
	}

	void TakeReport(SpriteImportReport from)
	{
		report.Clear();
		report.kept = from.kept; report.moved = from.moved; report.changed = from.changed; report.added = from.added;
		report.removed = from.removed; report.revived = from.revived;
		Swap!(report.messages, from.messages);
	}

	public bool Save(String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		CancelDrag();
		if (!sheet.Save(path, error)) return Report(false, error);
		sheet.ToText(mSaved..Clear());
		mSavedNextId = Math.Max(mSavedNextId, sheet.nextId);
		Touch();
		status.Set(scope $"Saved {Path.GetFileName(path, .. scope .())}.");
		return true;
	}

	// ---- slicing ----

	/// Reads the picture again and cuts it with `slicing`, keeping region IDs (`SpriteSlicer.Apply`). One undo step.
	public bool Slice(SpriteSlicing slicing, String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		CancelDrag();
		let settings = scope SpriteSlicing();
		settings.CopyFrom(slicing);
		let before = sheet.ToText(.. scope .());
		let old = scope SpriteSlicing();
		old.CopyFrom(sheet.slicing);
		if (!ReadPicture(path, sheet, error)) return Report(false, error);
		sheet.slicing.CopyFrom(settings);
		let result = scope SpriteImportReport();
		let stem = Path.GetFileNameWithoutExtension(sheet.source, .. scope .());
		// A sheet with settings that cannot be saved must not be kept either.
		if (!SpriteSlicer.Apply(sheet, pixels, pictureWidth, pictureHeight, stem, result, error) ||
			!scope SpriteSheet().Parse(sheet.ToText(.. scope .()), error))
		{
			sheet.slicing.CopyFrom(old);
			let ignored = scope String();
			sheet.Parse(before, ignored);
			Touch();
			return Report(false, error);
		}
		TakeReport(result);
		Commit(before);
		status.Set(scope $"Sliced: {report.kept} kept, {report.moved} moved, {report.changed} changed, {report.added} added, {report.removed} removed, {report.revived} revived.");
		return true;
	}

	/// Reads the picture again and repeats the sheet's slicing.
	public bool Reimport(String error) => Slice(sheet.slicing, error);

	// ---- regions ----

	public bool Select(uint32 id)
	{
		CancelDrag();
		selected = sheet.Find(id) != null ? id : 0;
		return selected == id;
	}

	/// `<prefix>_<n>`, avoiding names of live and removed regions.
	void FreeName(String outName)
	{
		let prefix = scope String(sheet.slicing.prefix);
		if (prefix.IsEmpty) Path.GetFileNameWithoutExtension(sheet.source, prefix);
		var number = (int)sheet.nextId - 1;
		repeat
		{
			outName.Clear();
			outName.AppendF("{}_{}", prefix, number++);
		}
		while (sheet.FindName(outName) != null || HasRetiredName(outName));
	}

	bool HasRetiredName(StringView name)
	{
		for (let region in sheet.retired)
			if (region.name == name) return true;
		return false;
	}

	/// Cuts a region by hand and picks it. An empty name is generated.
	public bool AddRegion(SpriteRect rect, StringView name, String error) => Edit(error, scope [&] () =>
		{
			let chosen = scope String(name);
			if (chosen.IsEmpty) FreeName(chosen);
			if (!(sheet.AddRegion(rect, chosen, error) case .Ok(let id))) return false;
			selected = id;
			return true;
		});

	public bool Rename(uint32 id, StringView name, String error)
	{
		let chosen = scope String(name);
		return Edit(error, scope [&] () => sheet.Rename(id, chosen, error));
	}

	public bool SetRect(uint32 id, SpriteRect rect, String error) => Edit(error, scope [&] () => sheet.SetRect(id, rect, error));
	public bool SetPivot(uint32 id, Vector2 pivot, String error) => Edit(error, scope [&] () => sheet.SetPivot(id, pivot, error));
	public bool SetBorder(uint32 id, SpriteBorder border, String error) => Edit(error, scope [&] () => sheet.SetBorder(id, border, error));
	public bool SetPixelsPerUnit(float value, String error) => Edit(error, scope [&] () => sheet.SetPixelsPerUnit(value, error));
	public bool Remove(uint32 id, String error) => Edit(error, scope [&] () => sheet.Remove(id, error));
	public bool RestoreRegion(uint32 id, String error) => Edit(error, scope [&] () => sheet.Restore(id, error));
	/// Points a removed region's references at a live one; 0 clears the choice.
	public bool Remap(uint32 removedId, uint32 replacementId, String error) => Edit(error, scope [&] () => sheet.Remap(removedId, replacementId, error));

	/// A live region that probably replaces a removed one that has no replacement yet; 0: none.
	public uint32 Suggestion(uint32 removedId)
	{
		let resolution = scope SpriteResolution();
		sheet.Resolve(removedId, "", resolution);
		return resolution.suggestion;
	}

	/// What needs the author: the last import's messages are in `report`.
	public void Diagnose(List<String> outMessages)
	{
		if (!IsOpen) return;
		if (!HasPicture) outMessages.Add(new $"The picture '{sheet.source}' could not be read.");
		else if (pictureWidth != sheet.width || pictureHeight != sheet.height)
			outMessages.Add(new $"The picture is {pictureWidth}x{pictureHeight} but was imported at {sheet.width}x{sheet.height}: reimport it.");
		sheet.Diagnose(outMessages);
	}

	// ---- frame animations ----

	SpriteClip RequireClip(StringView name, String error)
	{
		let clip = sheet.FindClip(name);
		if (clip == null) error.AppendF("There is no animation '{}'.", name);
		return clip;
	}

	static bool CheckFrameIndex(SpriteClip clip, int index, String error)
	{
		if (index >= 0 && index < clip.frames.Count) return true;
		error.AppendF("Animation '{}' has no frame {}.", clip.name, index);
		return false;
	}

	bool CheckFrame(uint32 region, float seconds, String error)
	{
		if (sheet.Find(region) == null) { error.AppendF("There is no sprite region {}.", region); return false; }
		if (!seconds.IsFinite || seconds <= 0) { error.Append("Frame durations must be positive seconds."); return false; }
		return true;
	}

	/// Adds or replaces an animation with these frames.
	public bool SetClip(StringView name, bool loop, Span<SpriteClipFrame> frames, String error)
	{
		let chosen = scope String(name);
		let copy = scope List<SpriteClipFrame>();
		copy.AddRange(frames);
		return Edit(error, scope [&] () => sheet.SetClip(chosen, loop, copy, error));
	}

	/// A new animation starting with one frame.
	public bool AddClip(StringView name, uint32 firstRegion, String error)
	{
		let chosen = scope String(name);
		return Edit(error, scope [&] () =>
			{
				if (sheet.FindClip(chosen) != null) { error.AppendF("There is already an animation '{}'.", chosen); return false; }
				SpriteClipFrame[1] frames = .(.(firstRegion, DefaultFrameSeconds));
				return sheet.SetClip(chosen, true, frames, error);
			});
	}

	public bool RenameClip(StringView name, StringView newName, String error)
	{
		let from = scope String(name), to = scope String(newName);
		return Edit(error, scope [&] () =>
			{
				let clip = RequireClip(from, error);
				if (clip == null) return false;
				if (!SpriteSheet.IsValidName(to)) { error.AppendF("'{}' is not a usable animation name.", to); return false; }
				let other = sheet.FindClip(to);
				if (other != null && other != clip) { error.AppendF("There is already an animation '{}'.", to); return false; }
				clip.name.Set(to);
				return true;
			});
	}

	public bool RemoveClip(StringView name, String error)
	{
		let chosen = scope String(name);
		return Edit(error, scope [&] () =>
			{
				if (RequireClip(chosen, error) == null) return false;
				return sheet.RemoveClip(chosen);
			});
	}

	public bool SetClipLoop(StringView name, bool loop, String error)
	{
		let chosen = scope String(name);
		return Edit(error, scope [&] () =>
			{
				let clip = RequireClip(chosen, error);
				if (clip == null) return false;
				clip.loop = loop;
				return true;
			});
	}

	public bool AddFrame(StringView name, uint32 region, float seconds, String error)
	{
		let chosen = scope String(name);
		return Edit(error, scope [&] () =>
			{
				let clip = RequireClip(chosen, error);
				if (clip == null || !CheckFrame(region, seconds, error)) return false;
				if (clip.frames.Count >= SpriteSheet.MaxRecords) { error.Append("The animation is full."); return false; }
				clip.frames.Add(.(region, seconds));
				return true;
			});
	}

	/// Changes one frame. A frame whose region is gone may keep it while its duration changes.
	public bool SetFrame(StringView name, int index, uint32 region, float seconds, String error)
	{
		let chosen = scope String(name);
		return Edit(error, scope [&] () =>
			{
				let clip = RequireClip(chosen, error);
				if (clip == null || !CheckFrameIndex(clip, index, error)) return false;
				if (region != clip.frames[index].region && !CheckFrame(region, seconds, error)) return false;
				if (!seconds.IsFinite || seconds <= 0) { error.Append("Frame durations must be positive seconds."); return false; }
				clip.frames[index] = .(region, seconds);
				return true;
			});
	}

	public bool RemoveFrame(StringView name, int index, String error)
	{
		let chosen = scope String(name);
		return Edit(error, scope [&] () =>
			{
				let clip = RequireClip(chosen, error);
				if (clip == null || !CheckFrameIndex(clip, index, error)) return false;
				if (clip.frames.Count == 1) { error.Append("An animation needs at least one frame; remove the animation instead."); return false; }
				clip.frames.RemoveAt(index);
				return true;
			});
	}

	public bool MoveFrame(StringView name, int from, int to, String error)
	{
		let chosen = scope String(name);
		return Edit(error, scope [&] () =>
			{
				let clip = RequireClip(chosen, error);
				if (clip == null || !CheckFrameIndex(clip, from, error) || !CheckFrameIndex(clip, to, error)) return false;
				let frame = clip.frames[from];
				clip.frames.RemoveAt(from);
				clip.frames.Insert(to, frame);
				return true;
			});
	}

	/// The frame shown `seconds` into an animation: looping wraps, otherwise the last frame holds. -1: no frames.
	public static int FrameAt(SpriteClip clip, double seconds)
	{
		if (clip.frames.IsEmpty) return -1;
		double length = 0;
		for (let frame in clip.frames) length += frame.duration;
		var time = Math.Max(seconds, 0);
		if (clip.loop) time -= Math.Floor(time / length) * length;
		for (int i < clip.frames.Count)
		{
			time -= clip.frames[i].duration;
			if (time < 0) return i;
		}
		return clip.frames.Count - 1;
	}

	// ---- canvas pointer (picture texels, origin top-left) ----

	enum Drag { None, Move, Resize, Create, Pivot, BorderLeft, BorderBottom, BorderRight, BorderTop }

	bool mDragging;
	Drag mDrag;
	/// Resize: the dragged edges: x -1 left, 1 right; y -1 bottom, 1 top.
	int mEdgeX, mEdgeY;
	ImagePoint mDragStart;
	SpriteRect mStartRect;
	SpriteRect mPreviewRect;
	Vector2 mPreviewPivot;
	SpriteBorder mPreviewBorder;
	/// A new region needs the pointer to have moved.
	bool mMoved;

	public bool Dragging => mDragging;
	/// The rectangle a Create drag would cut; width 0 until the pointer moves.
	public SpriteRect NewRect => mDragging && mDrag == .Create ? mPreviewRect : default;

	/// A region as the canvas shows it: with the drag in progress applied to the picked one.
	public void Shown(SpriteRegion region, out SpriteRect rect, out Vector2 pivot, out SpriteBorder border)
	{
		rect = region.rect; pivot = region.pivot; border = region.border;
		if (!mDragging || region.id != selected) return;
		if (mDrag == .Move || mDrag == .Resize) rect = mPreviewRect;
		else if (mDrag == .Pivot) pivot = mPreviewPivot;
		else if (mDrag != .Create) border = mPreviewBorder;
	}

	/// The smallest region holding a picture point; null: none.
	public SpriteRegion HitTest(ImagePoint point)
	{
		SpriteRegion best = null;
		int64 bestArea = int64.MaxValue;
		let x = point.x, y = sheet.height - point.y;
		for (let region in sheet.regions)
		{
			let r = region.rect;
			let area = (int64)r.width * r.height;
			if (x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height && area < bestArea)
			{
				best = region;
				bestArea = area;
			}
		}
		return best;
	}

	void StartDrag(Drag drag, ImagePoint at)
	{
		mDragging = true;
		mDrag = drag;
		mDragStart = at;
		mMoved = false;
		if (let region = Selected)
		{
			mStartRect = mPreviewRect = region.rect;
			mPreviewPivot = region.pivot;
			mPreviewBorder = region.border;
		}
	}

	public void PointerDown(ImagePoint point)
	{
		CancelDrag();
		if (!IsOpen || sheet.height <= 0) return;
		let reach = HandlePixels / zoom;
		// Sheet coordinates: y up.
		let x = point.x, y = sheet.height - point.y;
		let region = Selected;
		bool near = false;
		if (region != null)
		{
			let r = region.rect;
			near = x >= r.x - reach && x <= r.x + r.width + reach && y >= r.y - reach && y <= r.y + r.height + reach;
		}
		switch (tool)
		{
		case .Create:
			if (point.x < 0 || point.y < 0 || point.x > sheet.width || point.y > sheet.height) return;
			StartDrag(.Create, point);
			mPreviewRect = default;
		case .Select:
			if (near && region.rect.Inside(sheet.width, sheet.height))
			{
				let r = region.rect;
				// The nearer edge wins when a region is too small to separate its two.
				float left = Math.Abs(x - r.x), right = Math.Abs(x - (r.x + r.width)), bottom = Math.Abs(y - r.y), top = Math.Abs(y - (r.y + r.height));
				let inside = x > r.x && x < r.x + r.width && y > r.y && y < r.y + r.height;
				// Inside a small region the grab zone shrinks, so its middle can still be dragged.
				let reachX = inside ? Math.Min(reach, r.width * 0.25f) : reach;
				let reachY = inside ? Math.Min(reach, r.height * 0.25f) : reach;
				mEdgeX = Math.Min(left, right) <= reachX ? (left < right ? -1 : 1) : 0;
				mEdgeY = Math.Min(bottom, top) <= reachY ? (bottom < top ? -1 : 1) : 0;
				if (mEdgeX != 0 || mEdgeY != 0) { StartDrag(.Resize, point); return; }
			}
			let hit = HitTest(point);
			selected = hit?.id ?? 0;
			if (hit != null && hit.rect.Inside(sheet.width, sheet.height)) StartDrag(.Move, point);
		case .Pivot:
			if (!near)
			{
				selected = HitTest(point)?.id ?? 0;
				if (selected == 0) return;
			}
			StartDrag(.Pivot, point);
			PointerMove(point);
		case .Border:
			if (near)
			{
				let r = region.rect;
				let b = region.border;
				var best = Drag.None;
				var distance = reach;
				void Consider(Drag guide, float away)
				{
					if (away <= distance) { best = guide; distance = away; }
				}
				// With no border the guides lie on the edges, so a grab from there pulls one inwards.
				Consider(.BorderRight, Math.Abs(x - (r.x + r.width - b.right)));
				Consider(.BorderLeft, Math.Abs(x - (r.x + b.left)));
				Consider(.BorderTop, Math.Abs(y - (r.y + r.height - b.top)));
				Consider(.BorderBottom, Math.Abs(y - (r.y + b.bottom)));
				if (best != .None) { StartDrag(best, point); return; }
			}
			selected = HitTest(point)?.id ?? 0;
		}
	}

	public void PointerMove(ImagePoint point)
	{
		if (!mDragging) return;
		let dx = (int32)Math.Round(point.x - mDragStart.x);
		// Up is positive in the sheet.
		let dy = (int32)Math.Round(mDragStart.y - point.y);
		if (mDrag == .Create)
		{
			if (Math.Abs(point.x - mDragStart.x) < 0.5f && Math.Abs(point.y - mDragStart.y) < 0.5f && !mMoved) return;
			mMoved = true;
			// Every texel the drag touches.
			let x0 = Math.Clamp((int32)Math.Floor(Math.Min(point.x, mDragStart.x)), 0, sheet.width);
			let x1 = Math.Clamp((int32)Math.Ceiling(Math.Max(point.x, mDragStart.x)), 0, sheet.width);
			let y0 = Math.Clamp((int32)Math.Floor(Math.Min(point.y, mDragStart.y)), 0, sheet.height);
			let y1 = Math.Clamp((int32)Math.Ceiling(Math.Max(point.y, mDragStart.y)), 0, sheet.height);
			mPreviewRect = .(x0, sheet.height - y1, x1 - x0, y1 - y0);
			return;
		}
		let region = Selected;
		if (region == null) { CancelDrag(); return; }
		let r = mStartRect;
		let b = region.border;
		switch (mDrag)
		{
		case .Move:
			mPreviewRect = .(Math.Clamp(r.x + dx, 0, sheet.width - r.width), Math.Clamp(r.y + dy, 0, sheet.height - r.height), r.width, r.height);
		case .Resize:
			// A region cannot shrink below one texel or below its nine-slice border.
			let minWidth = Math.Max(1, b.left + b.right), minHeight = Math.Max(1, b.bottom + b.top);
			int32 x0 = r.x, x1 = r.x + r.width, y0 = r.y, y1 = r.y + r.height;
			if (mEdgeX < 0) x0 = Math.Clamp(x0 + dx, 0, x1 - minWidth);
			if (mEdgeX > 0) x1 = Math.Clamp(x1 + dx, x0 + minWidth, sheet.width);
			if (mEdgeY < 0) y0 = Math.Clamp(y0 + dy, 0, y1 - minHeight);
			if (mEdgeY > 0) y1 = Math.Clamp(y1 + dy, y0 + minHeight, sheet.height);
			mPreviewRect = .(x0, y0, x1 - x0, y1 - y0);
		case .Pivot:
			// Half-texel steps, so centres and edges are exact.
			let px = (float)Math.Round((point.x - region.rect.x) * 2) * 0.5f;
			let py = (float)Math.Round((sheet.height - point.y - region.rect.y) * 2) * 0.5f;
			mPreviewPivot = .(px / region.rect.width, py / region.rect.height);
		default:
			let x = (int32)Math.Round(point.x), y = (int32)Math.Round(sheet.height - point.y);
			let rect = region.rect;
			var border = region.border;
			if (mDrag == .BorderLeft) border.left = Math.Clamp(x - rect.x, 0, Math.Max(0, rect.width - border.right));
			if (mDrag == .BorderRight) border.right = Math.Clamp(rect.x + rect.width - x, 0, Math.Max(0, rect.width - border.left));
			if (mDrag == .BorderBottom) border.bottom = Math.Clamp(y - rect.y, 0, Math.Max(0, rect.height - border.top));
			if (mDrag == .BorderTop) border.top = Math.Clamp(rect.y + rect.height - y, 0, Math.Max(0, rect.height - border.bottom));
			mPreviewBorder = border;
		}
	}

	/// Applies the drag as one undo step.
	public void PointerUp(ImagePoint point)
	{
		if (!mDragging) return;
		PointerMove(point);
		if (!mDragging) return;
		mDragging = false;
		let error = scope String();
		switch (mDrag)
		{
		case .Create:
			if (mPreviewRect.width > 0 && mPreviewRect.height > 0) AddRegion(mPreviewRect, "", error);
		case .Move, .Resize: SetRect(selected, mPreviewRect, error);
		case .Pivot: SetPivot(selected, mPreviewPivot, error);
		case .None:
		default: SetBorder(selected, mPreviewBorder, error);
		}
	}

	public void CancelDrag() => mDragging = false;

	// ---- atlas ----

	public SpriteAtlasDefinition atlas = new .() ~ delete _;
	/// The `.tatlas` file; empty when none is open.
	public String atlasPath = new .() ~ delete _;
	/// The last pack's result; null until one succeeds or a cooked file is found on opening.
	public SpriteAtlas cooked ~ delete _;
	public SpriteAtlasReport atlasReport = new .() ~ delete _;
	String mSavedAtlas = new .() ~ delete _;
	public int AtlasRevision { get; private set; }

	public bool HasAtlas => !atlasPath.IsEmpty;
	public bool IsAtlasDirty => HasAtlas && atlas.ToText(.. scope .()) != mSavedAtlas;

	/// Closes the atlas, dropping unsaved changes.
	public void CloseAtlas()
	{
		atlasPath.Clear();
		mSavedAtlas.Clear();
		ClearAndDeleteItems!(atlas.sheets);
		atlas.settings.CopyFrom(scope SpriteAtlasSettings());
		DeleteAndNullify!(cooked);
		atlasReport.Clear();
		AtlasRevision++;
	}

	/// Opens a `.tatlas`, or starts a new one there (not saved yet).
	public bool OpenAtlas(StringView file, String error)
	{
		error.Clear();
		if (IsAtlasDirty) return Fail(error, "The open atlas has unsaved changes; save or close it first.");
		if (!file.EndsWith(".tatlas")) return Fail(error, "An atlas definition is a .tatlas file.");
		let loaded = scope SpriteAtlasDefinition();
		let exists = File.Exists(file);
		if (exists && !loaded.Load(file, error)) return Report(false, error);
		let name = scope String(file);
		CloseAtlas();
		atlasPath.Set(name);
		atlas.settings.CopyFrom(loaded.settings);
		Swap!(atlas.sheets, loaded.sheets);
		if (exists) atlas.ToText(mSavedAtlas);
		let cookedPath = SpriteAtlasDefinition.CookedPath(name, .. scope .());
		if (File.Exists(cookedPath))
		{
			let previous = new SpriteAtlas();
			let problem = scope String();
			if (previous.Load(cookedPath, problem)) cooked = previous; else delete previous;
		}
		status.Set(scope $"{exists ? "Opened" : "New atlas"} {Path.GetFileName(name, .. scope .())}.");
		return true;
	}

	static void Slashes(StringView path, String outPath)
	{
		outPath.Append(path);
		outPath.Replace('\\', '/');
	}

	/// A sheet's path as the open atlas lists it; false when it is outside the atlas's folder.
	public bool AtlasName(StringView sheetPath, String outName)
	{
		let folder = Slashes(Path.GetDirectoryPath(atlasPath, .. scope .()), .. scope .());
		let full = Slashes(sheetPath, .. scope .());
		if (!folder.IsEmpty)
		{
			folder.Append('/');
			if (!full.StartsWith(folder)) return false;
		}
		outName.Append(full.Substring(folder.Length));
		return SpriteSheet.IsValidSource(outName);
	}

	/// True when the open sheet is listed in the open atlas.
	public bool InAtlas
	{
		get
		{
			if (!HasAtlas || !IsOpen) return false;
			let name = scope String();
			if (!AtlasName(path, name)) return false;
			for (let listed in atlas.sheets)
				if (listed == name) return true;
			return false;
		}
	}

	/// Lists the open sheet in the open atlas; nothing to do when it already is.
	public bool AddSheetToAtlas(String error)
	{
		error.Clear();
		if (!RequireOpen(error)) return false;
		if (!HasAtlas) return Fail(error, "Open or create an atlas first.");
		if (InAtlas) return true;
		let name = scope String();
		if (!AtlasName(path, name)) return Fail(error, "The atlas can only hold sheets in its own folder or below.");
		if (!atlas.AddSheet(name, error)) return Report(false, error);
		AtlasRevision++;
		return true;
	}

	public bool RemoveSheetFromAtlas(StringView name, String error)
	{
		error.Clear();
		let chosen = scope String(name);
		if (!atlas.RemoveSheet(chosen)) return Fail(error, scope $"The atlas has no sheet '{chosen}'.");
		AtlasRevision++;
		return true;
	}

	public bool SetAtlasSettings(SpriteAtlasSettings settings, String error)
	{
		error.Clear();
		if (!HasAtlas) return Fail(error, "Open or create an atlas first.");
		if (!settings.Validate(error)) return Report(false, error);
		atlas.settings.CopyFrom(settings);
		AtlasRevision++;
		return true;
	}

	public bool SaveAtlas(String error)
	{
		error.Clear();
		if (!HasAtlas) return Fail(error, "Open or create an atlas first.");
		if (!atlas.Save(atlasPath, error)) return Report(false, error);
		atlas.ToText(mSavedAtlas..Clear());
		SpriteAssets.Invalidate();
		status.Set(scope $"Saved {Path.GetFileName(atlasPath, .. scope .())}.");
		return true;
	}

	/// Saves the atlas definition and cooks it. The sheets are read from disk, so the open one must be saved first.
	public bool Pack(String error)
	{
		error.Clear();
		if (!HasAtlas) return Fail(error, "Open or create an atlas first.");
		if (atlas.sheets.IsEmpty) return Fail(error, "Add a sprite sheet to the atlas first.");
		if (IsDirty && InAtlas) return Fail(error, "Save the sprite sheet before packing.");
		if (!SaveAtlas(error)) return false;
		if (!SpriteAtlasPacker.Cook(atlasPath, atlasReport, error)) return Report(false, error);
		let result = new SpriteAtlas();
		if (!result.Load(SpriteAtlasDefinition.CookedPath(atlasPath, .. scope .()), error))
		{
			delete result;
			return Report(false, error);
		}
		delete cooked;
		cooked = result;
		SpriteAssets.Invalidate();
		AtlasRevision++;
		status.Set(scope $"Packed {cooked.entries.Count} regions into {cooked.pages.Count} page(s): {atlasReport.kept} kept, {atlasReport.moved} moved, {atlasReport.added} added, {atlasReport.removed} removed, {atlasReport.renamed} renamed.");
		return true;
	}
}
