using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D9.5 headless gate (`--sprite-editor-test`): the Sprite Editor session — import, save and reopen, slicing, region
/// edits, undo that keeps saved IDs, animations, the canvas tools, remapping, atlas packing and scripts.
static class SpriteEditorTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D9.5 sprite-editor: {what}"); }
	}

	const int32 Width = 64, Height = 32;

	/// Three blocks in a row; `shift` moves the last one.
	static void WritePicture(StringView path, int32 shift = 0)
	{
		let pixels = scope uint8[Width * Height * 4];
		void Stamp(int32 x, int32 y, int32 w, int32 h, int shade)
		{
			for (int32 row < h)
				for (int32 column < w)
				{
					let p = pixels.CArray() + ((y + row) * Width + x + column) * 4;
					p[0] = (uint8)shade; p[1] = (uint8)column; p[2] = (uint8)row; p[3] = 255;
				}
		}
		Stamp(2, 2, 10, 10, 1);
		Stamp(20, 2, 12, 10, 2);
		Stamp(40 + shift, 2, 8, 8, 3);
		Check(Native.tn_image_write_png(path.ToScopeCStr!(), pixels.CArray(), Width, Height), scope $"write {path}");
	}

	static bool Is(SpriteEditorSession s, uint32 id, SpriteRect rect)
	{
		let region = s.sheet.Find(id);
		return region != null && region.rect == rect;
	}

	static void Drag(SpriteEditorSession s, float x, float y, float toX, float toY)
	{
		s.PointerDown(.(x, y));
		s.PointerMove(.(toX, toY));
		s.PointerUp(.(toX, toY));
	}

	static void Files(StringView folder)
	{
		let error = scope String();
		let picture = scope $"{folder}/hero.png";
		let sheetPath = scope $"{folder}/hero.tsprites";
		WritePicture(picture);
		let s = scope SpriteEditorSession();
		Check(!s.IsOpen && !s.IsDirty && !s.Save(error) && !s.AddRegion(.(0, 0, 1, 1), "", error) && !s.Slice(scope .(), error), "commands need an open sheet");
		Check(s.Import(picture, error) && s.IsOpen && s.IsDirty && s.path == sheetPath && !File.Exists(sheetPath) && s.HasPicture,
			scope $"import starts an unsaved sheet beside the picture {error}");
		Check(s.sheet.regions.Count == 3 && Is(s, 1, .(2, 20, 10, 10)) && Is(s, 2, .(20, 20, 12, 10)) && Is(s, 3, .(40, 22, 8, 8)) &&
			s.sheet.Find(1).name == "hero_0" && s.report.added == 3 && s.UndoCount == 0, "import slices by alpha");
		Check(!s.Import(picture, error) && !s.Open(sheetPath, error) && s.IsDirty, "an unsaved sheet is not replaced");
		Check(s.Save(error) && !s.IsDirty && File.Exists(sheetPath), scope $"save {error}");
		let text = s.sheet.ToText(.. scope .());
		s.Close();
		Check(!s.IsOpen && !s.IsDirty && s.sheet.regions.IsEmpty && !s.HasPicture, "close empties the session");
		Check(s.Open(sheetPath, error) && !s.IsDirty && s.sheet.ToText(.. scope .()) == text && s.HasPicture, scope $"reopen {error}");
		Check(s.Import(picture, error) && !s.IsDirty && s.sheet.ToText(.. scope .()) == text, "importing again opens the existing sheet");
		File.WriteAllText(scope $"{folder}/hero.tga", "x").IgnoreError();
		Check(!s.Import(scope $"{folder}/hero.tga", error) && error.Contains("hero.png") && s.path == sheetPath, "another picture with the same stem is refused");
		Check(!s.Import(scope $"{folder}/none.png", error) && s.path == sheetPath && s.HasPicture && s.pictureWidth == Width,
			"a failed import keeps the open sheet and picture");
		Check(!s.Open(scope $"{folder}/none.tsprites", error) && s.path == sheetPath, "a failed open keeps the open sheet");

		// A sheet without its picture still opens.
		let orphan = scope $"{folder}/orphan.tsprites";
		File.WriteAllText(orphan, text).IgnoreError();
		File.Move(picture, scope $"{folder}/kept.png").IgnoreError();
		let problems = scope List<String>();
		defer { ClearAndDeleteItems!(problems); }
		Check(s.Open(orphan, error) && !s.HasPicture && s.sheet.regions.Count == 3 && s.status.Contains("hero.png"), "a missing picture is reported");
		s.Diagnose(problems);
		Check(!problems.IsEmpty && !s.Reimport(error) && !s.IsDirty && s.UndoCount == 0, "and nothing changes");
		File.Move(scope $"{folder}/kept.png", picture).IgnoreError();
	}

	static void Edits(StringView folder)
	{
		let error = scope String();
		let s = scope SpriteEditorSession();
		Check(s.Open(scope $"{folder}/hero.tsprites", error), scope $"open {error}");
		let clean = s.sheet.ToText(.. scope .());
		Check(s.Rename(1, "idle", error) && s.SetPivot(1, .(0.5f, 0), error) && s.SetBorder(1, .(1, 2, 3, 4), error) &&
			s.SetRect(2, .(20, 18, 12, 12), error) && s.SetPixelsPerUnit(16, error) && s.IsDirty && s.UndoCount == 5, scope $"edits {error}");
		Check(!s.Rename(2, "idle", error) && !error.IsEmpty && !s.SetRect(1, .(60, 0, 10, 10), error) && !s.SetBorder(1, .(9, 9, 9, 9), error) &&
			!s.SetPixelsPerUnit(0, error) && !s.Rename(99, "x", error) && s.UndoCount == 5, "refused edits leave no step");
		Check(s.Rename(1, "idle", error) && s.UndoCount == 5, "an edit that changes nothing leaves no step");
		while (s.Undo()) {}
		Check(!s.IsDirty && s.sheet.ToText(.. scope .()) == clean && s.RedoCount == 5, "undo returns to the saved sheet");
		while (s.Redo()) {}
		Check(s.IsDirty && s.sheet.Find(1).name == "idle" && s.sheet.pixelsPerUnit == 16 && Is(s, 2, .(20, 18, 12, 12)), "redo applies them again");
		s.Undo();
		Check(s.Rename(3, "tail", error) && s.RedoCount == 0, "a new edit drops the redo steps");
		while (s.Undo()) {}

		// An unsaved ID can be taken back; a saved one is never handed out again.
		Check(s.AddRegion(.(50, 0, 4, 4), "", error) && s.selected == 4 && s.sheet.Find(4).name == "hero_3" && s.sheet.Find(4).manual, scope $"add {error}");
		Check(s.Undo() && !s.IsDirty && s.selected == 0 && s.sheet.nextId == 4, "undoing an unsaved region leaves no trace");
		Check(s.Redo() && s.Save(error) && s.Undo() && s.sheet.Find(4) == null && s.sheet.FindRetired(4) != null && s.IsDirty,
			"undoing a saved region keeps it as removed");
		Check(s.AddRegion(.(50, 8, 4, 4), "", error) && s.selected == 5 && s.sheet.Find(5).name == "hero_4", scope $"its ID and name are not reused {error}");
		Check(s.Undo() && s.Redo() && s.sheet.Find(5) != null && s.sheet.FindRetired(4) != null, "redo keeps it too");
		Check(s.Save(error), scope $"save {error}");

		for (int i < SpriteEditorSession.MaxUndo + 10) s.SetPixelsPerUnit(i + 1, error);
		Check(s.UndoCount == SpriteEditorSession.MaxUndo, "the undo history is bounded");
	}

	static void Slicing(StringView folder)
	{
		let error = scope String();
		let picture = scope $"{folder}/cut.png";
		WritePicture(picture);
		let s = scope SpriteEditorSession();
		Check(s.Import(picture, error) && s.Save(error), scope $"import {error}");
		let auto = s.sheet.ToText(.. scope .());
		let grid = scope SpriteSlicing();
		grid.mode = .Grid; grid.cellWidth = 16; grid.cellHeight = 16; grid.prefix.Set("cell");
		Check(s.Slice(grid, error) && s.sheet.slicing.mode == .Grid && s.sheet.regions.Count > 0 && s.UndoCount == 1, scope $"grid slicing {error}");
		Check(s.Undo() && !s.IsDirty && s.sheet.slicing.mode == .Auto && Is(s, 1, .(2, 20, 10, 10)), "slicing is one undo step");
		grid.cellWidth = 128;
		Check(!s.Slice(grid, error) && !error.IsEmpty && s.sheet.ToText(.. scope .()) == auto && s.UndoCount == 0, "failed slicing changes nothing");
		grid.cellWidth = 16; grid.prefix.Set("bad\"name");
		Check(!s.Slice(grid, error) && s.sheet.ToText(.. scope .()) == auto, "settings that cannot be saved are refused");

		// The last block moves: the region follows it with its ID.
		Check(s.Rename(3, "coin", error) && s.Save(error), scope $"rename {error}");
		WritePicture(picture, 5);
		Check(s.Reimport(error) && s.report.moved == 1 && s.report.kept == 2 && s.sheet.Find(3).name == "coin" && Is(s, 3, .(45, 22, 8, 8)),
			scope $"reimport keeps IDs and names {error}");
		let reimported = s.PictureRevision;
		Check(s.Undo() && Is(s, 3, .(40, 22, 8, 8)) && reimported > 0, "and can be undone");
	}

	static void Removed(StringView folder)
	{
		let error = scope String();
		let s = scope SpriteEditorSession();
		Check(s.Open(scope $"{folder}/cut.tsprites", error), scope $"open {error}");
		s.Select(2);
		Check(s.Remove(2, error) && s.selected == 0 && s.sheet.FindRetired(2) != null, scope $"remove clears the selection {error}");
		Check(!s.Remove(2, error) && !s.Remap(2, 99, error), "bad removals and remaps are refused");
		Check(s.Remap(2, 1, error) && s.sheet.Follow(2).id == 1, scope $"remap {error}");
		Check(s.Remap(2, 0, error) && s.sheet.Follow(2) == null, "clear the replacement");
		Check(s.RestoreRegion(2, error) && s.sheet.Find(2) != null && s.sheet.FindRetired(2) == null, scope $"restore {error}");
		// A removed name that is used again is the suggested replacement.
		Check(s.AddClip("use", 2, error) && s.Remove(2, error) && s.AddRegion(.(20, 20, 12, 10), "cut_1", error) && s.Suggestion(2) == s.selected,
			scope $"suggestion {error}");
		let problems = scope List<String>();
		defer { ClearAndDeleteItems!(problems); }
		s.Diagnose(problems);
		Check(problems.Count == 1 && problems[0].Contains("use"), "an animation frame of a removed region is listed");
		Check(s.Remap(2, s.selected, error), scope $"remap to the suggestion {error}");
		ClearAndDeleteItems!(problems);
		s.Diagnose(problems);
		Check(problems.IsEmpty, "a remap resolves it");
	}

	static void Animations(StringView folder)
	{
		let error = scope String();
		let s = scope SpriteEditorSession();
		Check(s.Open(scope $"{folder}/cut.tsprites", error), scope $"open {error}");
		Check(s.AddClip("walk", 1, error) && !s.AddClip("walk", 2, error) && !s.AddClip("run", 99, error) && !s.AddClip("", 1, error) &&
			s.sheet.clips.Count == 1 && s.UndoCount == 1, scope $"add an animation {error}");
		Check(s.AddFrame("walk", 2, 0.2f, error) && s.AddFrame("walk", 3, 0.3f, error) && !s.AddFrame("walk", 99, 0.1f, error) &&
			!s.AddFrame("walk", 1, 0, error) && !s.AddFrame("none", 1, 0.1f, error), scope $"add frames {error}");
		let clip = s.sheet.FindClip("walk");
		Check(clip.frames.Count == 3 && clip.loop, "three looping frames");
		Check(s.MoveFrame("walk", 2, 0, error) && s.sheet.FindClip("walk").frames[0].region == 3 && !s.MoveFrame("walk", 0, 3, error), scope $"move a frame {error}");
		Check(s.SetFrame("walk", 0, 2, 0.5f, error) && s.sheet.FindClip("walk").frames[0].duration == 0.5f && !s.SetFrame("walk", 5, 1, 0.1f, error) &&
			!s.SetFrame("walk", 0, 99, 0.1f, error), scope $"set a frame {error}");
		// A frame of a removed region does not block other edits.
		Check(s.Remove(3, error) && s.SetClipLoop("walk", false, error) && s.RenameClip("walk", "march", error) &&
			s.SetFrame("march", 2, s.sheet.FindClip("march").frames[2].region, 0.4f, error) && s.AddFrame("march", 1, 0.1f, error), scope $"edit around a removed frame {error}");
		Check(s.RemoveFrame("march", 3, error) && s.RemoveFrame("march", 2, error) && s.RemoveFrame("march", 1, error) &&
			!s.RemoveFrame("march", 0, error), "the last frame stays");
		Check(s.RemoveClip("march", error) && s.sheet.clips.IsEmpty && !s.RemoveClip("march", error), "remove the animation");
		SpriteClipFrame[2] frames = .(.(1, 0.25f), .(2, 0.75f));
		Check(s.SetClip("blink", true, frames, error), scope $"set an animation {error}");
		let blink = s.sheet.FindClip("blink");
		Check(SpriteEditorSession.FrameAt(blink, 0) == 0 && SpriteEditorSession.FrameAt(blink, 0.3) == 1 && SpriteEditorSession.FrameAt(blink, 1.1) == 0 &&
			SpriteEditorSession.FrameAt(blink, -1) == 0, "looping playback wraps");
		blink.loop = false;
		Check(SpriteEditorSession.FrameAt(blink, 5) == 1, "single playback holds the last frame");
	}

	static void Pointer(StringView folder)
	{
		let error = scope String();
		let picture = scope $"{folder}/drag.png";
		WritePicture(picture);
		let s = scope SpriteEditorSession();
		Check(s.Import(picture, error) && s.Save(error), scope $"import {error}");
		s.zoom = 8;
		Check(s.HitTest(.(7, 7)).id == 1 && s.HitTest(.(25, 5)).id == 2 && s.HitTest(.(16, 5)) == null && s.HitTest(.(7, 25)) == null, "hit test");

		s.PointerDown(.(7, 7));
		s.PointerMove(.(9, 17));
		SpriteRect shown; Vector2 pivot; SpriteBorder border;
		s.Shown(s.sheet.Find(1), out shown, out pivot, out border);
		Check(s.selected == 1 && s.Dragging && shown == .(4, 10, 10, 10) && Is(s, 1, .(2, 20, 10, 10)), "a drag previews before it applies");
		s.PointerUp(.(9, 17));
		Check(!s.Dragging && Is(s, 1, .(4, 10, 10, 10)) && s.UndoCount == 1, "move");
		s.Undo();
		Drag(s, 7, 7, -100, -100);
		Check(Is(s, 1, .(0, 22, 10, 10)), "moving stays inside the picture");
		s.Undo();
		Drag(s, 7, 7, 7, 7);
		Check(s.UndoCount == 0, "a click changes nothing");

		Drag(s, 12, 7, 16, 7);
		Check(Is(s, 1, .(2, 20, 14, 10)), "resize an edge");
		s.Undo();
		Drag(s, 2, 7, 100, 7);
		Check(Is(s, 1, .(11, 20, 1, 10)), "a region keeps one texel");
		s.Undo();
		Drag(s, 2, 2, -5, 0);
		Check(Is(s, 1, .(0, 20, 12, 12)), "resize a corner, clamped");
		s.Undo();
		s.PointerDown(.(7, 7));
		s.PointerMove(.(30, 7));
		s.CancelDrag();
		s.PointerUp(.(30, 7));
		Check(Is(s, 1, .(2, 20, 10, 10)) && s.UndoCount == 0, "a cancelled drag changes nothing");
		Drag(s, 16, 25, 17, 26);
		Check(s.selected == 0 && s.UndoCount == 0, "clicking empty space clears the selection");

		s.tool = .Pivot;
		Drag(s, 7, 7, 2, 12);
		Check(s.selected == 1 && s.sheet.Find(1).pivot == .(0, 0), "pivot to a corner");
		Drag(s, 12, 2, 12, 2);
		Check(s.sheet.Find(1).pivot == .(1, 1), "a click places the pivot");
		Drag(s, 3, 3, 7.2f, 7);
		Check(s.sheet.Find(1).pivot == .(0.5f, 0.5f), "pivots snap to half texels");

		s.tool = .Border;
		Drag(s, 12, 7, 9, 7);
		Drag(s, 2, 7, 6, 7);
		Drag(s, 7, 2, 7, 4);
		Drag(s, 7, 12, 7, 11);
		Check(s.sheet.Find(1).border.Equals(.(4, 1, 3, 2)), "drag the four guides");
		Drag(s, 6, 7, 100, 7);
		Check(s.sheet.Find(1).border.left == 7, "guides cannot cross");
		s.tool = .Select;
		Drag(s, 12, 7, 0, 7);
		Check(Is(s, 1, .(2, 20, 10, 10)), "a region cannot shrink below its border");

		s.tool = .Create;
		Drag(s, 50.3f, 14.2f, 55.7f, 20.5f);
		Check(s.selected == 4 && Is(s, 4, .(50, 11, 6, 7)) && s.sheet.Find(4).manual, "drag a new region");
		let steps = s.UndoCount;
		Drag(s, 50, 25, 50, 25);
		Drag(s, -5, 5, 8, 8);
		Check(s.sheet.regions.Count == 4 && s.UndoCount == steps, "clicks and drags from outside cut nothing");
		Drag(s, 60, 28, 90, 90);
		Check(Is(s, 5, .(60, 0, 4, 4)), "new regions are clamped to the picture");
		Check(s.AddRegion(.(0, 0, Width, Height), "all", error) && s.HitTest(.(7, 7)).id == 1, "the smallest region wins");
	}

	static void View()
	{
		let s = scope SpriteEditorSession();
		s.Fit(Width, Height, 672, 432);
		Check(s.zoom == 8 && s.centerX == 32 && s.centerY == 16, scope $"fit uses a power of two ({s.zoom})");
		let at = s.PictureToView(10, 5, 672, 432);
		let back = s.ViewToPicture(at.x, at.y, 672, 432);
		Check(Math.Abs(back.x - 10) < 0.001f && Math.Abs(back.y - 5) < 0.001f, "view and picture round trip");
		s.ZoomAt(2, at.x, at.y, 672, 432);
		let kept = s.ViewToPicture(at.x, at.y, 672, 432);
		Check(s.zoom == 16 && Math.Abs(kept.x - 10) < 0.001f && Math.Abs(kept.y - 5) < 0.001f, "zoom keeps the point under the pointer");
		s.Pan(16, 32);
		Check(Math.Abs(s.ViewToPicture(at.x, at.y, 672, 432).x - 9) < 0.001f, "pan");
		s.ZoomAt(1000, 0, 0, 672, 432);
		Check(s.zoom == SpriteEditorSession.MaxZoom, "zoom is bounded");
	}

	static void Atlas(StringView folder, StringView outside)
	{
		let error = scope String();
		let s = scope SpriteEditorSession();
		let atlasPath = scope $"{folder}/pack.tatlas";
		Check(!s.AddSheetToAtlas(error) && !s.Pack(error) && !s.SaveAtlas(error) && !s.OpenAtlas(scope $"{folder}/pack.txt", error), "atlas commands need an atlas");
		Check(s.Open(scope $"{folder}/drag.tsprites", error) && s.OpenAtlas(atlasPath, error) && s.IsAtlasDirty && !File.Exists(atlasPath) && !s.InAtlas, scope $"new atlas {error}");
		Check(!s.Pack(error), "an empty atlas is not packed");
		Check(s.AddSheetToAtlas(error) && s.InAtlas && s.AddSheetToAtlas(error) && s.atlas.sheets.Count == 1 && s.atlas.sheets[0] == "drag.tsprites", scope $"add the sheet {error}");
		let settings = scope SpriteAtlasSettings();
		settings.maxSize = 100;
		Check(!s.SetAtlasSettings(settings, error), "bad atlas settings are refused");
		settings.maxSize = 256; settings.padding = 4;
		Check(s.SetAtlasSettings(settings, error) && !s.OpenAtlas(scope $"{folder}/other.tatlas", error) && s.atlasPath == atlasPath, "an unsaved atlas is not replaced");
		s.Rename(1, "unsaved", error);
		Check(!s.Pack(error) && error.Contains("Save"), "packing needs the sheet saved");
		Check(s.Save(error) && s.Pack(error) && !s.IsAtlasDirty && s.cooked != null && s.cooked.entries.Count == 3 && s.atlasReport.added == 3,
			scope $"pack {error}");
		Check(s.Remove(2, error) && s.Rename(1, "renamed", error) && s.Save(error) && s.Pack(error) && s.cooked.entries.Count == 2 &&
			s.atlasReport.removed == 1 && s.atlasReport.renamed == 1 && s.cooked.entries[0].id == 1 && s.cooked.entries[1].id == 3,
			scope $"repacking keeps region IDs {error}");
		s.CloseAtlas();
		Check(!s.HasAtlas && s.cooked == null && s.OpenAtlas(atlasPath, error) && !s.IsAtlasDirty && s.atlas.settings.padding == 4 && s.cooked != null &&
			s.InAtlas, scope $"reopen the atlas {error}");
		Check(s.RemoveSheetFromAtlas("drag.tsprites", error) && s.IsAtlasDirty && !s.RemoveSheetFromAtlas("drag.tsprites", error), "remove a sheet");
		s.CloseAtlas();
		Check(s.OpenAtlas(scope $"{outside}/far.tatlas", error) && !s.AddSheetToAtlas(error) && s.atlas.sheets.IsEmpty, "sheets outside the atlas folder are refused");
	}

	static void Scripts(StringView folder)
	{
		let error = scope String();
		WritePicture(scope $"{folder}/script.png");
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let s = scope SpriteEditorSession();
		let script = """
			# Import, edit, animate and pack.
			import "script.png"
			slice auto min 2
			prefix "step"
			default-pivot 0.5 0
			rename 1 "idle"
			rect 1 2 20 10 10
			pivot 1 0.5 0
			border 2 1 1 1 1
			add "extra" 50 0 4 4
			remove 4
			restore 4
			clip "walk" loop 1:0.1 2:0.2
			clip "gone" once 1:1
			unclip "gone"
			remove 3
			remap 3 2
			ppu 16
			undo
			redo
			save
			atlas "script.tatlas"
			atlas-set size 256 padding 4 extrude 1 mips 0 rotation allow trim 0 0
			pack
			list
			""";
		Check(s.RunScript(script, folder, output, error), scope $"a whole script runs {error}");
		let loaded = scope SpriteSheet();
		Check(loaded.Load(scope $"{folder}/script.tsprites", error) && loaded.regions.Count == 3 && loaded.Find(1).name == "idle" &&
			loaded.Follow(3).id == 2 && loaded.pixelsPerUnit == 16 && loaded.clips.Count == 1 && loaded.slicing.prefix == "step",
			scope $"and writes the sheet {error}");
		let cooked = scope SpriteAtlas();
		Check(cooked.Load(scope $"{folder}/script.tatlasc", error) && cooked.entries.Count == 3 && cooked.settings.rotation == .Allow, scope $"and the atlas {error}");
		bool listed = false;
		for (let row in output)
			if (row.StartsWith("removed 3 ")) listed = true;
		Check(listed, "list names removed regions");

		bool Fails(StringView text, StringView expected)
		{
			let session = scope SpriteEditorSession();
			error.Clear();
			return !session.RunScript(text, folder, output, error) && error.Contains(expected);
		}
		Check(Fails("bogus", "line 1: Unknown command"), "unknown commands name their line");
		Check(Fails("open \"script.tsprites\"\nrename 99 \"x\"", "line 2:"), "a failing command stops the script");
		Check(Fails("open \"script.tsprites\"\nrename 1", "malformed") && Fails("open \"script.tsprites\"\nslice grid size 4 4", "malformed") &&
			Fails("open \"script.tsprites\"\nclip \"a\" loop 1", "malformed") && Fails("open \"script", "Unterminated"), "malformed commands fail");
		Check(Fails("open \"script.tsprites\"\nppu 8", "save"), "a script cannot end with unsaved changes");
		Check(SpriteEditorSession.RunScriptFile(scope $"{folder}/none.txt") == 1, "a missing script fails");
		let file = scope $"{folder}/run.txt";
		File.WriteAllText(file, "open \"script.tsprites\"\nppu 8\nsave\n").IgnoreError();
		Check(SpriteEditorSession.RunScriptFile(file) == 0 && loaded.Load(scope $"{folder}/script.tsprites", error) && loaded.pixelsPerUnit == 8,
			"script files resolve paths beside themselves");
	}

	static void DeleteTree(StringView folder)
	{
		for (let entry in Directory.EnumerateFiles(folder)) File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		Directory.Delete(folder).IgnoreError();
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d9-editor-{}", DateTime.UtcNow.Ticks);
		let outside = scope $"{folder}-outside";
		Directory.CreateDirectory(folder).IgnoreError();
		Directory.CreateDirectory(outside).IgnoreError();
		Files(folder); Edits(folder); Slicing(folder); Removed(folder); Animations(folder); Pointer(folder); View();
		Atlas(folder, outside); Scripts(folder);
		DeleteTree(folder);
		DeleteTree(outside);
		Console.WriteLine(scope $"D9.5 sprite-editor {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
