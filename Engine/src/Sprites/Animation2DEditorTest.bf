using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// `--animation2d-editor-test`: D10's headless check of the 2D Animation editor: authoring, undo, safe saves, scrubbing
/// and preview events, scripts, and the controller preview. Uses a temporary project folder and no window.
static class Animation2DEditorTest
{
	static int sChecks, sFailed;

	static void Check(bool condition, StringView what)
	{
		sChecks++;
		if (!condition)
		{
			sFailed++;
			Console.WriteLine(scope $"D10 editor FAIL: {what}");
		}
	}

	static void Succeeds(bool ok, String error, StringView what) => Check(ok, scope $"{what}: {error}");

	static bool Same(float a, float b) => Math.Abs(a - b) < 0.0001f;
	static bool SameTime(double a, double b) => Math.Abs(a - b) < 0.00001;

	static void Joined(List<String> list, String outText)
	{
		outText.Clear();
		for (let item in list)
		{
			if (!outText.IsEmpty) outText.Append('|');
			outText.Append(item);
		}
	}

	static bool Logged(List<String> list, StringView expected) => Joined(list, .. scope .()) == expected;

	static bool Contains(List<String> list, StringView part) => Joined(list, .. scope .()).Contains(part);

	/// An uncompressed 32-bit TGA of one colour.
	static void WritePicture(StringView path, int32 width, int32 height)
	{
		let bytes = scope List<uint8>();
		bytes.Count = 18;
		bytes[2] = 2;
		bytes[12] = (uint8)width; bytes[13] = (uint8)(width >> 8);
		bytes[14] = (uint8)height; bytes[15] = (uint8)(height >> 8);
		bytes[16] = 32;
		bytes[17] = 8;
		for (int i < width * height)
		{
			bytes.Add(40); bytes.Add(80); bytes.Add(200); bytes.Add(255);
		}
		File.WriteAll(path, bytes).IgnoreError();
	}

	static bool WriteInputs(String error)
	{
		WritePicture(Assets.ResolvePath("Assets/strip.tga", .. scope .()), 64, 16);
		WritePicture(Assets.ResolvePath("Assets/tall.tga", .. scope .()), 10, 20);

		let sheet = scope SpriteSheet();
		sheet.source.Set("strip.tga");
		sheet.slicing.mode = .Grid;
		sheet.slicing.cellWidth = 16; sheet.slicing.cellHeight = 16;
		let pixels = scope uint8[64 * 16 * 4];
		for (int i < 64 * 16 * 4)
			pixels[i] = 255;
		if (!SpriteSlicer.Apply(sheet, pixels, 64, 16, "cell", scope .(), scope .()) || sheet.regions.Count != 4)
		{
			error.Set("could not slice the sheet");
			return false;
		}
		for (let region in sheet.regions)
			region.pivot = .(0.5f, 0);
		let walk = new SpriteClip();
		walk.name.Set("walk");
		walk.loop = false;
		walk.frames.Add(.(2, 0.2f));
		walk.frames.Add(.(3, 0.3f));
		sheet.clips.Add(walk);
		return sheet.Save(Assets.ResolvePath("Assets/hero.tsprites", .. scope .()), error);
	}

	static void Authoring()
	{
		let s = scope Animation2DEditorSession();
		let error = scope String();
		Check(!s.AddImage("Assets/tall.tga", -1, error) && !error.IsEmpty, "a command without a clip fails");
		Check(!s.New("../out.tanim2d", error), "a path outside the project is refused");
		Check(!s.New("Assets/idle.png", error), "a clip needs its file type");
		Succeeds(s.New("Assets/idle.tanim2d", error), error, "new");
		Check(s.IsOpen && s.IsDirty && s.clip.frames.IsEmpty && s.selected == -1 && s.clip.name == "idle", "new clip state");
		Check(!s.Save(error) && !File.Exists(Assets.ResolvePath("Assets/idle.tanim2d", .. scope .())), "an empty clip is not saved");

		Check(!s.AddImage("Assets/missing.png", -1, error) && s.clip.frames.IsEmpty && s.UndoCount == 0, "a missing picture adds nothing");
		Check(!s.AddImage("Assets/hero.tsprites", -1, error), "a sheet is not a picture");
		Succeeds(s.AddImage("Assets/tall.tga", -1, error), error, "add image");
		Succeeds(s.AddRegion("Assets/hero.tsprites", 0, "cell_0", -1, error), error, "add region by name");
		Succeeds(s.AddRegion("Assets/hero.tsprites", 4, "", 1, error), error, "add region by ID at 1");
		Check(!s.AddRegion("Assets/hero.tsprites", 9, "", -1, error), "an unknown region is refused");
		Check(!s.AddRegion("Assets/hero.tsprites", 1, "", 7, error), "a position past the end is refused");
		Check(s.clip.frames.Count == 3 && s.clip.frames[1].region == 4 && s.clip.frames[1].regionName == "cell_3" && s.selected == 1,
			"frames are in order and the new one is picked");

		let look = scope Animation2DLook();
		Check(look.Resolve(s.clip.frames[0]) && look.rect.width == 10 && look.rect.height == 20 && Same(look.pivot.y, 0.5f),
			"a picture frame shows the whole picture");
		Check(look.Resolve(s.clip.frames[1]) && look.rect.x == 48 && look.rect.width == 16 && Same(look.pivot.y, 0) &&
			look.picture.EndsWith("strip.tga") && look.imageWidth == 64, "a region frame shows its rectangle and pivot");

		Succeeds(s.SetDuration(-1, 0.25f, error), error, "all durations");
		Succeeds(s.SetDuration(1, 0.5f, error), error, "one duration");
		Check(!s.SetDuration(0, 0, error) && !s.SetDuration(0, float.NaN, error) && !s.SetDuration(5, 1, error), "bad durations are refused");
		Check(SameTime(s.PreviewLength, 1.0) && s.clip.frames[2].duration == 0.25f, "durations");
		let steps = s.UndoCount;
		Succeeds(s.SetDuration(1, 0.5f, error), error, "same duration");
		Check(s.UndoCount == steps, "a command that changes nothing leaves no undo step");

		Succeeds(s.SetPivot(0, .(0.25f, 0.75f), error), error, "pivot");
		Check(look.Resolve(s.clip.frames[0]) && Same(look.pivot.x, 0.25f) && Same(look.pivot.y, 0.75f), "a frame pivot shows");
		Succeeds(s.SetPivotAt(1, 4.2f, 8.1f, error), error, "pivot at");
		Check(s.clip.frames[1].hasPivot && Same(s.clip.frames[1].pivot.x, 0.25f) && Same(s.clip.frames[1].pivot.y, 0.5f),
			"a picked pivot snaps to half texels");
		Succeeds(s.ClearPivot(1, error), error, "clear pivot");
		Check(!s.clip.frames[1].hasPivot && look.Resolve(s.clip.frames[1]) && Same(look.pivot.y, 0), "the region pivot is back");

		Succeeds(s.AddEvent(1, "step", 2, error), error, "event");
		Succeeds(s.AddEvent(1, "dust", 0, error), error, "second event");
		Succeeds(s.SetEvent(1, 1, s.clip.frames[1].events[1].name, 3, error), error, "event value with its own name");
		Check(!s.AddEvent(1, "", 0, error) && !s.AddEvent(1, "a\"b", 0, error) && !s.AddEvent(1, "x", float.PositiveInfinity, error) &&
			!s.RemoveEvent(1, 2, error), "bad events are refused");
		Check(s.clip.frames[1].events.Count == 2 && s.clip.frames[1].events[1].name == "dust" && s.clip.frames[1].events[1].value == 3, "events");

		Succeeds(s.MoveFrame(1, 2, error), error, "move");
		Check(s.selected == 2 && s.clip.frames[2].events.Count == 2 && s.clip.frames[2].duration == 0.5f, "a moved frame keeps its data");
		Succeeds(s.DuplicateFrame(2, error), error, "duplicate");
		Check(s.clip.frames.Count == 4 && s.selected == 3 && s.clip.frames[3].events.Count == 2, "duplicate copies events");
		Succeeds(s.RemoveEvent(3, 0, error), error, "remove event");
		Check(s.clip.frames[2].events.Count == 2 && s.clip.frames[3].events.Count == 1, "the copy is its own");
		Succeeds(s.RemoveFrame(3, error), error, "remove frame");
		Succeeds(s.SetImage(2, "Assets/strip.tga", error), error, "replace picture");
		Check(s.clip.frames[2].sheet.IsEmpty && s.clip.frames[2].events.Count == 2 && s.clip.frames[2].duration == 0.5f, "replacing keeps the rest");
		Succeeds(s.SetRegion(2, "Assets/hero.tsprites", 4, "", error), error, "replace with a region");
		Succeeds(s.SetLoop(.PingPong, error), error, "ping-pong");

		Succeeds(s.Save(error), error, "save");
		Check(!s.IsDirty, "saved is clean");
		let loaded = scope Animation2DClip();
		Check(loaded.Load(Assets.ResolvePath("Assets/idle.tanim2d", .. scope .()), error) && loaded.frames.Count == 3 &&
			loaded.loop == .PingPong && loaded.ToText(.. scope .()) == s.clip.ToText(.. scope .()), "the file round-trips");

		let saved = s.clip.ToText(.. scope .());
		Succeeds(s.RemoveFrame(0, error), error, "remove after save");
		Check(s.IsDirty && !s.Open("Assets/idle.tanim2d", error) && !s.New("Assets/other.tanim2d", error), "unsaved changes are kept");
		Check(s.Undo() && !s.IsDirty && s.clip.ToText(.. scope .()) == saved, "undo returns to the saved clip");
		Check(s.Redo() && s.IsDirty && s.clip.frames.Count == 2, "redo");
		Check(s.Undo(), "undo again");
		while (s.Undo()) { }
		Check(s.clip.frames.IsEmpty && s.selected == -1 && s.PreviewFrame == -1 && s.IsDirty, "undo reaches the empty clip");
		while (s.Redo()) { }
		Check(s.clip.frames.Count == 2 && s.Undo() && s.clip.ToText(.. scope .()) == saved && !s.IsDirty,
			"redo replays every step");

		s.Close();
		Check(!s.IsOpen && !s.IsDirty && s.UndoCount == 0, "close");
		Succeeds(s.Open("Assets/idle.tanim2d", error), error, "open");
		Check(!s.IsDirty && s.clip.frames.Count == 3 && s.selected == 0 && s.clip.name == "idle", "opened");
		s.Close();
		Check(!s.New("Assets/idle.tanim2d", error), "new does not replace a file");

		File.WriteAllText(Assets.ResolvePath("Assets/broken.tanim2d", .. scope .()), "tanim2d 1 0\nloop sideways\n").IgnoreError();
		Succeeds(s.Open("Assets/idle.tanim2d", error), error, "open before a broken file");
		Check(!s.Open("Assets/broken.tanim2d", error) && s.path == "Assets/idle.tanim2d" && s.clip.frames.Count == 3,
			"a broken file leaves the open clip");
	}

	static void Sheets()
	{
		let s = scope Animation2DEditorSession();
		let error = scope String();
		Succeeds(s.New("Assets/walk.tanim2d", error), error, "new walk");
		Succeeds(s.AddSheet("Assets/hero.tsprites", "walk", error), error, "add a sheet animation");
		Check(s.clip.frames.Count == 2 && s.clip.loop == .Once && s.clip.frames[0].region == 2 && s.clip.frames[1].duration == 0.3f,
			"an animation brings durations and loop mode");
		Succeeds(s.AddSheet("Assets/hero.tsprites", "", error), error, "add every region");
		Check(s.clip.frames.Count == 6 && s.clip.frames[2].region == 1 && s.selected == 2 && s.clip.frames[5].duration == 0.1f, "every region");
		Check(!s.AddSheet("Assets/hero.tsprites", "run", error) && s.clip.frames.Count == 6, "an unknown animation");
		Check(s.Undo() && s.clip.frames.Count == 2, "adding a sheet is one step");
		Succeeds(s.SetFrameRate(5, error), error, "frame rate");
		Check(Same(s.clip.frames[0].duration, 0.2f) && Same(s.clip.frames[1].duration, 0.2f) && !s.SetFrameRate(0, error), "frames a second");
		let problems = scope List<String>();
		defer { ClearAndDeleteItems!(problems); }
		s.Diagnose(problems);
		Check(problems.IsEmpty, "a good clip has no problems");
		s.clip.frames[0].image.Set("Assets/gone.png");
		s.Diagnose(problems);
		Check(problems.Count == 1 && problems[0].StartsWith("Frame 0:"), "a missing picture is reported");
	}

	/// The frames' region IDs, a character each.
	static bool Regions(Animation2DEditorSession s, StringView expected)
	{
		let row = scope String();
		for (let frame in s.clip.frames) row.AppendF("{}", frame.region);
		return row == expected;
	}

	static bool Picks(Animation2DEditorSession s, params int32[] expected)
	{
		if (s.picked.Count != expected.Count || !s.picked.Contains(s.selected)) return false;
		for (int i < expected.Count)
			if (s.picked[i] != expected[i]) return false;
		return true;
	}

	static void Groups()
	{
		let s = scope Animation2DEditorSession();
		let error = scope String();
		Succeeds(s.New("Assets/group.tanim2d", error), error, "new group");
		Succeeds(s.AddRegions("Assets/hero.tsprites", scope .() { 1, 2, 3, 4 }, -1, error), error, "add regions");
		Check(Regions(s, "1234") && Picks(s, 0, 1, 2, 3) && s.UndoCount == 1, "regions are one step and picked");
		s.Select(1);
		Check(Picks(s, 1), "a plain pick is alone");
		s.TogglePick(3);
		Check(Picks(s, 1, 3) && s.selected == 3, "toggle adds");
		Succeeds(s.MovePicked(0, error), error, "move two to the front");
		Check(Regions(s, "2413") && Picks(s, 0, 1) && s.selected == 1, "moved together, in order");
		Succeeds(s.MovePicked(4, error), error, "move to the end");
		Check(Regions(s, "1324") && Picks(s, 2, 3), "at the end");
		let steps = s.UndoCount;
		Succeeds(s.MovePicked(3, error), error, "a drop inside itself");
		Check(Regions(s, "1324") && s.UndoCount == steps, "changes nothing");
		s.TogglePick(2);
		s.TogglePick(3);
		Check(Picks(s, 3), "the last pick stays");
		s.Select(0);
		s.PickTo(2);
		Check(Picks(s, 0, 1, 2), "a range");
		s.PickTo(1);
		Check(Picks(s, 0, 1), "a range starts again from its anchor");
		Succeeds(s.CopyPicked(error), error, "copy");
		Succeeds(s.Paste(4, error), error, "paste");
		Check(Regions(s, "132413") && Picks(s, 4, 5), "pasted frames are picked");
		Succeeds(s.DuplicatePicked(error), error, "duplicate");
		Check(Regions(s, "13241313") && Picks(s, 6, 7), "copies follow");
		Succeeds(s.CutPicked(error), error, "cut");
		Check(Regions(s, "132413") && Picks(s, 5), "cut leaves the neighbour picked");
		s.Select(1);
		s.PickTo(3);
		Succeeds(s.ReversePicked(error), error, "reverse");
		Check(Regions(s, "142313"), "only the picked frames turn around");
		let before = s.UndoCount;
		s.BeginGesture();
		s.SetPickedDuration(0.2f, error);
		s.SetPickedDuration(0.4f, error);
		s.EndGesture();
		Check(s.UndoCount == before + 1 && Same(s.clip.frames[3].duration, 0.4f) && Same(s.clip.frames[4].duration, 0.1f), "a drag is one step");
		Check(s.Undo() && Same(s.clip.frames[3].duration, 0.1f) && Picks(s, s.selected), "undone whole");
		s.Select(1);
		s.TogglePick(2);
		Succeeds(s.SetPivotAt(2, 4, 8, error), error, "pivot");
		Check(s.clip.frames[1].hasPivot && s.clip.frames[2].hasPivot && !s.clip.frames[3].hasPivot && Same(s.clip.frames[1].pivot.x, 0.25f), "the picked frames share it");
		Succeeds(s.AddSheet("Assets/hero.tsprites", "walk", error, 1), error, "a sheet animation in the middle");
		Check(Regions(s, "12342313"), "goes where asked");
		s.PickAll();
		Succeeds(s.RemovePicked(error), error, "remove all");
		Check(s.clip.frames.IsEmpty && s.picked.IsEmpty && s.selected == -1 && !s.RemovePicked(error), "an empty clip has no pick");

		for (let name in StringView[?]("run_10.tga", "run_2.tga", "run_1.tga", "runs.tga", "jump_3.tga"))
			WritePicture(Assets.ResolvePath(scope $"Assets/{name}", .. scope .()), 4, 4);
		Succeeds(s.AddSequence("Assets/run_2.tga", -1, error), error, "a sequence");
		Check(s.clip.frames.Count == 3 && s.clip.frames[0].image == "Assets/run_1.tga" && s.clip.frames[2].image == "Assets/run_10.tga", "in number order");
		Succeeds(s.AddSequence("Assets/runs.tga", 0, error), error, "a lone picture");
		Check(s.clip.frames.Count == 4 && s.clip.frames[0].image == "Assets/runs.tga", "is just itself");
	}

	static void Preview()
	{
		let s = scope Animation2DEditorSession();
		let error = scope String();
		Succeeds(s.New("Assets/play.tanim2d", error), error, "new play");
		for (int32 i < 3)
			Succeeds(s.AddRegion("Assets/hero.tsprites", (uint32)i + 1, "", -1, error), error, "frame");
		Succeeds(s.SetDuration(-1, 0.25f, error), error, "quarter seconds");
		for (int32 i < 3)
			Succeeds(s.AddEvent(i, scope $"e{i}", i, error), error, "event");
		Succeeds(s.SetLoop(.Once, error), error, "once");

		s.Rewind();
		s.Advance(1);
		Check(s.PreviewFrame == 0 && s.fired.IsEmpty, "a stopped preview does not move");
		s.Play();
		Check(Logged(s.fired, "0:e0 0"), "playing enters the first frame");
		s.Advance(0.3);
		Check(s.PreviewFrame == 1 && s.selected == 1 && SameTime(s.PreviewTime, 0.3) && Logged(s.fired, "0:e0 0|1:e1 1"), "advance");
		s.Pause();
		s.Advance(1);
		s.Play();
		Check(s.PreviewFrame == 1 && s.fired.Count == 2, "pause and resume");
		s.Advance(10);
		Check(s.IsFinished && !s.IsPlaying && s.PreviewFrame == 2 && Logged(s.fired, "0:e0 0|1:e1 1|2:e2 2"), "once ends on the last frame");
		s.Play();
		Check(s.PreviewFrame == 0 && s.FiredCount == 4, "a finished clip starts again");

		// The same events however the time is divided.
		Succeeds(s.SetLoop(.PingPong, error), error, "ping-pong");
		s.Rewind();
		s.Play();
		s.Advance(2.0);
		let whole = Joined(s.fired, .. scope .());
		let wholeFrame = s.PreviewFrame;
		s.Rewind();
		s.Play();
		for (int i < 200) s.Advance(0.01);
		Check(Joined(s.fired, .. scope .()) == whole && s.PreviewFrame == wholeFrame, "playback does not depend on the step size");
		Check(whole == "0:e0 0|1:e1 1|2:e2 2|1:e1 1|0:e0 0|1:e1 1|2:e2 2|1:e1 1|0:e0 0", scope $"ping-pong order: {whole}");

		s.Rewind();
		s.Scrub(0.6);
		Check(s.PreviewFrame == 2 && s.selected == 2 && s.fired.IsEmpty && SameTime(s.PreviewTime, 0.6), "scrubbing is silent and picks the frame");
		s.Scrub(1.0 + 0.1);
		Check(s.PreviewFrame == 0 && SameTime(s.PreviewTime, 0.1), "a repeating clip wraps");
		s.StepFrames(-1);
		Check(s.PreviewFrame == 1 && SameTime(s.PreviewTime, 0.75) && s.selected == 1, "stepping back wraps to the pass's last step");
		s.StepFrames(1);
		Check(s.PreviewFrame == 0 && s.fired.IsEmpty, "stepping forward");
		s.Select(2);
		Check(SameTime(s.PreviewTime, 0.5) && s.PreviewFrame == 2, "picking a frame shows its start");
		Succeeds(s.SetDuration(0, 1, error), error, "edit while stopped");
		Check(s.PreviewFrame == 2 && SameTime(s.PreviewTime, 1.25), "a stopped preview stays on the picked frame");
		s.previewSpeed = 2;
		s.Scrub(0);
		s.Play();
		s.Advance(0.5);
		Check(s.PreviewFrame == 1 && s.clip.frames[0].duration == 1, "preview speed does not change the clip");
		Succeeds(s.RemoveFrame(1, error), error, "edit while playing");
		Check(s.IsPlaying && s.PreviewFrame >= 0 && SameTime(s.PreviewTime, 1.0), "a playing preview keeps its time");
	}

	static void Scripts()
	{
		let script = scope Animation2DScript();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		let error = scope String();
		Succeeds(script.Run("""
			# A clip from scratch
			new "Assets/script.tanim2d"
			default-duration 0.2
			add-sheet "Assets/hero.tsprites"
			add-image "Assets/tall.tga" at 0
			add-region "Assets/hero.tsprites" "cell_2"
			add-region "Assets/hero.tsprites" 1 at 1
			remove 1
			duplicate 0
			move 1 5
			set-image 0 "Assets/strip.tga"
			set-region 0 "Assets/hero.tsprites" 4
			duration all 0.1
			duration 0 0.3
			loop once
			pivot all 0.5 0
			pivot 1 none
			pivot-at 2 8 8
			event 0 "begin"
			event 1 "hit" 2
			event-set 1 0 "hit" 4
			event 1 "gone" 1
			event-remove 1 1
			undo
			redo
			save
			list
			diagnose
			rewind
			play
			advance 0.35
			show
			events
			scrub 0
			step 1
			show
			""", output, error), error, "script");
		Check(script.session.clip.frames.Count == 7 && Contains(output, "preview time 0.35 frame 1 playing") &&
			Contains(output, "event 0:begin 0|event 1:hit 4") && Contains(output, "preview time 0.3 frame 1 stopped"),
			scope $"script output: {Joined(output, .. scope .())}");
		Check(script.session.clip.frames[2].pivot == .(0.5f, 0.5f) && !script.session.clip.frames[1].hasPivot, "script pivots");

		Check(!script.Run("add-region \"Assets/hero.tsprites\" cell_0", output, error) && error.StartsWith("line 1:"), "a bare region name is malformed");
		Check(!script.Run("duration x 1", output, error) && !script.Run("pivot 0 1", output, error) &&
			!script.Run("nonsense", output, error) && !script.Run("save now", output, error), "malformed commands fail");
		Check(!script.Run("loop pingpong", output, error) && error.Contains("unsaved"), "a script must save");
		Check(!script.Run("close", output, error), "close does not drop changes");
		Succeeds(script.Run("save\nclose", output, error), error, "save and close");
	}

	static bool WriteController(String error)
	{
		for (let name in StringView[3]("idle_c", "walk_c", "run_c"))
		{
			let clip = scope Animation2DClip();
			clip.loop = .Loop;
			for (int32 i < 2)
			{
				let frame = new Animation2DFrame();
				frame.sheet.Set("Assets/hero.tsprites");
				frame.region = (uint32)i + 1;
				frame.duration = 0.25f;
				clip.frames.Add(frame);
			}
			clip.frames[1].events.Add(new .(name, 1));
			if (!clip.Save(Assets.ResolvePath(scope $"Assets/{name}.tanim2d", .. scope .()), error))
				return false;
		}
		let controller = scope AnimatorController();
		controller.AddParameter("speed", .Float);
		controller.AddParameter("jump", .Trigger);
		controller.AddState("Idle", "idle_c");
		let move = controller.AddState("Move", "walk_c");
		move.blend = new .();
		move.blend.type = .Simple1D;
		move.blend.parameterX = controller.FindParameter("speed");
		for (int i < 2)
		{
			let motion = new AnimatorController.Motion();
			motion.clip.Set(i == 0 ? "walk_c" : "run_c");
			motion.threshold = i == 0 ? 1 : 3;
			move.blend.motions.Add(motion);
		}
		let jump = controller.AddState("Jump", "run_c");
		jump.loop = false;
		controller.defaultState = 0;
		let go = controller.AddTransition(0, 1);
		controller.AddCondition(go, "speed", .Greater, 0.5f);
		go.hasExitTime = false;
		go.duration = 0.2f;
		let leap = controller.AddTransition(-1, 2);
		controller.AddCondition(leap, "jump", .If);
		leap.hasExitTime = false;
		leap.duration = 0;
		let land = controller.AddTransition(2, 0);
		land.hasExitTime = true;
		land.exitTime = 1;
		land.duration = 0;
		controller.Save(Assets.ResolvePath("Assets/hero.tcontroller", .. scope .()));
		if (AnimatorController.Load("Assets/hero.tcontroller") == null)
		{
			error.Set("could not save the controller");
			return false;
		}
		return true;
	}

	static void Controllers()
	{
		let error = scope String();
		Succeeds(WriteController(error), error, "controller inputs");
		let preview = scope Animator2DPreview();
		let clips = "Assets/idle_c.tanim2d;Assets/walk_c.tanim2d;Assets/run_c.tanim2d";
		Check(!preview.Start(clips, "Assets/none.tcontroller", "", error) && !preview.IsRunning, "a missing controller");
		Succeeds(preview.Start(clips, "Assets/hero.tcontroller", "", error), error, "start");
		Check(preview.CurrentState == "Idle" && preview.CurrentClip == "idle_c" && preview.CurrentFrame == 0 && preview.Frame != null, "first state");
		let lines = scope List<String>();
		defer { ClearAndDeleteItems!(lines); }
		preview.DescribeTransitions(lines);
		Check(Contains(lines, "Idle -> Move, speed > 0.5 (no)") && Contains(lines, "Any -> Jump, jump (no)"), scope $"transitions: {Joined(lines, .. scope .())}");
		preview.Update(0.3f);
		Check(preview.CurrentFrame == 1 && Logged(preview.events, "idle_c:1:idle_c 1"), "frame events are logged");
		Check(!preview.SetFloat("none", 1) && preview.SetFloat("speed", 1.5f), "parameters");
		preview.Update(0.05f);
		Check(preview.CurrentState == "Move" && preview.CurrentClip == "walk_c" && preview.IsInTransition, "the condition takes the transition");
		let weights = scope List<float>();
		preview.BlendWeights(weights);
		Check(weights.Count == 2 && Same(weights[0], 0.75f) && Same(weights[1], 0.25f), "blend weights");
		preview.SetFloat("speed", 2.8f);
		preview.Update(0.3f);
		Check(preview.CurrentClip == "run_c" && !preview.IsInTransition, "the heaviest motion shows");
		preview.SetFloat("jump", 1);
		preview.Update(0.05f);
		Check(preview.CurrentState == "Jump" && preview.GetFloat("jump") == 0, "a trigger is consumed");
		preview.Update(0.6f);
		preview.Update(0.05f);
		Check(preview.CurrentState != "Jump", "an exit time leaves a finished state");
		preview.SetFloat("speed", 0);
		Check(preview.Play("Idle") && !preview.Play("Nowhere") && preview.CurrentState == "Idle", "go to a state");
		for (int i < 400) preview.Update(0.25f);
		Check(preview.events.Count == Animator2DPreview.MaxLog && preview.EventCount > Animator2DPreview.MaxLog, "the event log is bounded");

		Succeeds(preview.Start("Assets/idle_c.tanim2d;Assets/run_c.tanim2d", "", "run_c", error), error, "without a controller");
		Check(preview.CurrentClip == "run_c" && preview.CurrentState == "" && preview.events.IsEmpty, "the default clip plays");
		Check(preview.Play("idle_c") && preview.CurrentClip == "idle_c" && !preview.Play("walk_c"), "direct play");
		preview.SetSpeed(2);
		preview.Update(0.15f);
		Check(preview.CurrentFrame == 1, "preview speed");
		preview.Seek(0);
		Check(preview.CurrentFrame == 0, "seek");
		Check(!preview.Start("", "", "", error) && !error.IsEmpty, "no clips");
		preview.Stop();
		Check(!preview.IsRunning && preview.CurrentFrame == -1 && preview.Frame == null, "stop");

		let script = scope Animation2DScript();
		let output = scope List<String>();
		defer { ClearAndDeleteItems!(output); }
		Succeeds(script.Run(scope $"""
			controller "Assets/hero.tcontroller" "{clips}"
			param "speed" 2
			controller-update 0.5 10
			controller-show
			state "Idle" 0
			controller-speed 1
			controller-seek 0.5
			""", output, error), error, "controller script");
		Check(Contains(output, "controller state \"Move\"") && Contains(output, "blend \"run_c\" 0.5") && Contains(output, "event "),
			scope $"controller script output: {Joined(output, .. scope .())}");
		Check(!script.Run("param \"none\" 1", output, error) && !script.Run("state \"none\"", output, error), "unknown names fail");
	}

	public static int Run()
	{
		sChecks = sFailed = 0;
		let folder = scope String();
		Path.GetTempPath(folder);
		folder.AppendF("/tallow-d10-editor-{}", Guid.Create());
		Directory.CreateDirectory(scope $"{folder}/Assets").IgnoreError();
		let oldProject = scope String(Assets.ProjectPath);
		let oldDelta = Time.DeltaTime;
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();

		let error = scope String();
		let ready = WriteInputs(error);
		Succeeds(ready, error, "inputs");
		if (ready)
		{
			Authoring();
			Sheets();
			Groups();
			Preview();
			Scripts();
			Controllers();
		}

		Assets.ProjectPath.Set(oldProject);
		Time.DeltaTime = oldDelta;
		SpriteAssets.Invalidate();
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"D10 animation2d editor {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed == 0 ? 0 : 1;
	}
}
