using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D10 headless gate (`--animator2d-test`): the `.tanim2d` format, playback that does not depend on how time is
/// divided into updates, Animator2D on a SpriteRenderer (frames, pivots, events, both update modes, play stop) and
/// controller states, parameters, transitions and blend trees.
static class Animator2DTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D10 animator2d: {what}"); }
	}

	[Component]
	public class Recorder : Component
	{
		/// "clip:frame:name" per event, in order.
		public List<String> events = new .() ~ DeleteContainerAndItems!(_);
		/// On the event of this name: "remove" the animator, "destroy" the object, or Play this clip.
		public String on = new .() ~ delete _;
		public String then = new .() ~ delete _;

		public override void OnAnimationEvent(AnimationEvent info)
		{
			events.Add(new $"{info.clip}:{info.frame}:{info.name}");
			if (info.name != on)
				return;
			if (then == "remove")
				GameObject.RemoveComponent<Animator2D>();
			else if (then == "destroy")
				GameObject.Scene.Destroy(GameObject);
			else
				GameObject.GetComponent<Animator2D>().Play(then);
		}

		public void Joined(String output)
		{
			for (let event in events)
				output.AppendF("{};", event);
		}
	}

	static String sFolder;
	static void Absolute(StringView name, String path) => path.AppendF("{}/{}", sFolder, name);

	// Three frames of different lengths; the last has its own pivot.
	const String Walk = "tanim2d 1 0\nloop loop\nframe image \"a.png\" 0.1\nevent \"start\" 1\nframe image \"b.png\" 0.05\n" +
		"event \"step\" 2\nevent \"dust\" 0.5\nframe image \"c.png\" 0.2 pivot 0.25 0.75\n";

	static bool WriteClip(StringView file, StringView text)
	{
		let error = scope String();
		let clip = scope Animation2DClip();
		return clip.Parse(text, error) && clip.Save(Absolute(file, .. scope .()), error);
	}

	static bool WriteInputs()
	{
		bool ok = WriteClip("walk.tanim2d", Walk);
		ok &= WriteClip("idle.tanim2d", "tanim2d 1 0\nloop loop\nframe image \"i.png\" 0.25\nevent \"breathe\" 0\n");
		ok &= WriteClip("attack.tanim2d", "tanim2d 1 0\nloop once\nframe image \"x.png\" 0.1\nevent \"swing\" 0\n" +
			"frame image \"y.png\" 0.1\nevent \"hit\" 10\n");
		ok &= WriteClip("sneak.tanim2d", "tanim2d 1 0\nloop loop\nframe image \"s.png\" 0.3\nevent \"hush\" 0\nframe image \"t.png\" 0.3\n");

		let sheet = scope SpriteSheet();
		sheet.source.Set("hero.png");
		sheet.pixelsPerUnit = 8;
		sheet.slicing.mode = .Grid;
		sheet.slicing.cellWidth = 8; sheet.slicing.cellHeight = 8;
		let pixels = scope uint8[16 * 8 * 4];
		for (int i < 16 * 8 * 4)
			pixels[i] = 255;
		let error = scope String();
		if (!SpriteSlicer.Apply(sheet, pixels, 16, 8, "hero", scope .(), scope .()))
			return false;
		sheet.regions[0].pivot = .(0.5f, 0);
		let blink = new SpriteClip();
		blink.name.Set("blink");
		blink.loop = false;
		for (let region in sheet.regions)
		{
			SpriteClipFrame frame = default;
			frame.region = region.id;
			frame.duration = 0.1f;
			blink.frames.Add(frame);
		}
		sheet.clips.Add(blink);
		ok &= sheet.Save(Absolute("hero.tsprites", .. scope .()), error);

		let controller = scope AnimatorController();
		controller.AddParameter("speed", .Float);
		controller.AddParameter("attack", .Trigger);
		controller.AddState("Idle", "idle");
		let run = controller.AddState("Run", "walk");
		let attack = controller.AddState("Attack", "attack");
		attack.loop = false;
		let blend = controller.AddState("Move", "walk");
		blend.blend = new .();
		blend.blend.type = .Simple1D;
		blend.blend.parameterX = 0;
		for (int i < 2)
		{
			let motion = new AnimatorController.Motion();
			motion.clip.Set(i == 0 ? "sneak" : "walk");
			motion.threshold = i == 0 ? 0 : 10;
			blend.blend.motions.Add(motion);
		}
		controller.defaultState = 0;
		let toRun = controller.AddTransition(0, 1);
		toRun.duration = 0.1f;
		controller.AddCondition(toRun, "speed", .Greater, 0.5f);
		let toIdle = controller.AddTransition(1, 0);
		toIdle.duration = 0;
		controller.AddCondition(toIdle, "speed", .Less, 0.5f);
		let toAttack = controller.AddTransition(-1, 2);
		toAttack.duration = 0;
		controller.AddCondition(toAttack, "attack", .If);
		let back = controller.AddTransition(2, 0);
		back.duration = 0;
		back.hasExitTime = true;
		back.exitTime = 1;
		run.speed = 1;
		controller.Save(Absolute("hero.tcontroller", .. scope .()));

		// Two states that hand over to each other at once.
		let spin = scope AnimatorController();
		spin.AddParameter("on", .Bool);
		spin.parameters[0].defaultValue = 1;
		spin.AddState("A", "walk");
		spin.AddState("B", "idle");
		for (int32 i < 2)
		{
			let transition = spin.AddTransition(i, 1 - i);
			transition.duration = 0;
			spin.AddCondition(transition, "on", .If);
		}
		spin.Save(Absolute("spin.tcontroller", .. scope .()));
		return ok;
	}

	static void Format()
	{
		let error = scope String();
		let clip = scope Animation2DClip();
		Check(clip.Parse(Walk, error) && clip.frames.Count == 3 && clip.frames[1].events.Count == 2 && clip.frames[2].hasPivot, scope $"parse: {error}");
		let first = clip.ToText(.. scope .());
		let again = scope Animation2DClip();
		Check(again.Parse(first, error) && again.ToText(.. scope .()) == first, "text round trip is deterministic");
		Check(Math.Abs(clip.Length(.Loop) - 0.35) < 0.00001 && Math.Abs(clip.Length(.PingPong) - 0.4) < 0.00001, "lengths");
		Check(clip.Steps(.PingPong) == 4 && clip.FrameAt(0) == 0 && clip.FrameAt(2) == 2 && clip.FrameAt(3) == 1, "ping-pong steps");
		Check(clip.StepAt(0.12, .Loop, ?) == 1 && clip.StepAt(0.36, .Loop, ?) == 0 && clip.StepAt(9, .Once, ?) == 2 && clip.StepAt(0.36, .PingPong, ?) == 3, "step at a time");
		StringView[?] bad = .("", "tanim2d 2 0\nloop loop\nframe image \"a.png\" 1\n", "tanim2d 1 0\nloop loop\n",
			"tanim2d 1 0\nloop sometimes\nframe image \"a.png\" 1\n", "tanim2d 1 0\nloop loop\nframe image \"a.png\" 0\n",
			"tanim2d 1 0\nloop loop\nevent \"x\" 0\nframe image \"a.png\" 1\n", "tanim2d 1 0\nloop loop\nframe image \"../a.png\" 1\n",
			"tanim2d 1 0\nloop loop\nframe image \"a.png\" 1 pivot 0\n", "tanim2d 1 0\nloop loop\nframe image \"a.png\" nan\n",
			"tanim2d 1 0\nloop loop\nframe image \"a.png\" 1\nwobble\n");
		for (let text in bad)
			Check(!clip.Parse(text, scope .()), scope $"rejects: {text}");
		Check(clip.ToText(.. scope .()) == first, "a failed parse changes nothing");
		let loaded = scope Animation2DClip();
		Check(loaded.Load(Absolute("walk.tanim2d", .. scope .()), error) && loaded.name == "walk" && loaded.ToText(.. scope .()) == first, "load takes the file's name");
		let sheetClip = Animation2DClip.Get("hero.tsprites#blink");
		Check(sheetClip != null && sheetClip.name == "blink" && sheetClip.loop == .Once && sheetClip.frames.Count == 2 && sheetClip.frames[0].region > 0, "a sheet's animation");
		Check(Animation2DClip.Get("walk.tanim2d") === Animation2DClip.Get("walk.tanim2d"), "clips are cached");
		let warnings = SpriteAssets.WarningCount;
		Check(Animation2DClip.Get("missing.tanim2d") == null && Animation2DClip.Get("missing.tanim2d") == null && SpriteAssets.WarningCount == warnings + 1, "a missing clip warns once");
	}

	/// Plays a clip in updates of the given sizes (cycled) up to `total` seconds, listing the events' frames.
	static void Drive(Animation2DClip clip, Animation2DLoop mode, Span<double> sizes, double total, String outResult)
	{
		let fired = scope List<Animation2DFired>();
		Animation2DCursor cursor = default;
		cursor.Start(clip, fired);
		double time = 0;
		for (int i = 0; time < total - 1.0e-9; i++)
		{
			let step = Math.Min(sizes[i % sizes.Length], total - time);
			cursor.Advance(clip, mode, step, fired);
			time += step;
		}
		for (let event in fired)
			outResult.AppendF("{}.{};", event.frame, event.event);
		outResult.AppendF("|{} {}", cursor.step, cursor.finished);
	}

	static void Playback()
	{
		let clip = scope Animation2DClip();
		clip.Parse(Walk, scope .());
		for (let mode in Animation2DLoop[3](.Once, .Loop, .PingPong))
		{
			double[1] whole = .(10.0);
			let expected = Drive(clip, mode, whole, 2.125, .. scope .());
			double[1] sixty = .(1.0 / 60);
			double[1] fast = .(1.0 / 144);
			double[1] slow = .(1.0 / 7);
			double[5] ragged = .(0.001, 0.09, 0.0501, 0.31, 0.007);
			Check(Drive(clip, mode, sixty, 2.125, .. scope .()) == expected, scope $"{mode} at 60 Hz");
			Check(Drive(clip, mode, fast, 2.125, .. scope .()) == expected, scope $"{mode} at 144 Hz");
			Check(Drive(clip, mode, slow, 2.125, .. scope .()) == expected, scope $"{mode} at 7 Hz");
			Check(Drive(clip, mode, ragged, 2.125, .. scope .()) == expected, scope $"{mode} with uneven updates");
		}
		double[1] exact = .(1.0f / 60);
		// 0.35 s is one pass: the event of the first frame fires again exactly at the boundary.
		Check(Drive(clip, .Loop, exact, (double)0.1f + (double)0.05f + (double)0.2f, .. scope .()) == "0.0;1.0;1.1;0.0;|0 False", "a boundary counts as reached");
		Check(Drive(clip, .Once, exact, 5, .. scope .()) == "0.0;1.0;1.1;|2 True", "once finishes on the last frame");
		Check(Drive(clip, .PingPong, exact, 0.401, .. scope .()) == "0.0;1.0;1.1;1.0;1.1;0.0;|0 False", "ping-pong enters the middle frame both ways");
		let fired = scope List<Animation2DFired>();
		Animation2DCursor cursor = default;
		cursor.Start(clip, fired);
		fired.Clear();
		cursor.Seek(clip, .Loop, 0.55);
		Check(fired.IsEmpty && cursor.step == 2 && Math.Abs(cursor.into - 0.05) < 0.0001 && !cursor.finished, "seek is silent");
		cursor.Seek(clip, .Once, 99);
		Check(cursor.step == 2 && cursor.finished, "seek past a once clip finishes it");
		cursor.Start(clip, null);
		cursor.Advance(clip, .Loop, 1.0e7, fired);
		Check(fired.Count <= Animation2DCursor.MaxStepsPerUpdate && fired.Count > 0 && cursor.step < 3, "a huge jump is bounded");
		cursor.Start(clip, null);
		fired.Clear();
		cursor.Advance(clip, .Loop, 0.1f, fired, true);
		Check(cursor.step == 0 && fired.IsEmpty, "a held boundary is not crossed");
	}

	static GameObject Actor(Scene scene, StringView name, StringView controller, Animator2DUpdate update, out Recorder recorder)
	{
		let actor = scene.CreateGameObject(name);
		var renderer = actor.AddComponent<SpriteRenderer>();
		renderer.texture = "base.png";
		renderer.pivot = .(0.5f, 0.5f);
		var animator = actor.AddComponent<Animator2D>();
		animator.clips = "walk.tanim2d;idle.tanim2d; attack.tanim2d ;sneak.tanim2d;hero.tsprites#blink";
		animator.controller = controller;
		animator.update = update;
		recorder = actor.AddComponent<Recorder>();
		return actor;
	}

	static void Frame(Scene scene, float seconds)
	{
		Time.DeltaTime = seconds;
		scene.Update();
	}

	static void Components()
	{
		let scene = new Scene();
		defer delete scene;
		let actor = Actor(scene, "hero", "", .Frame, let recorder);
		let fixedActor = Actor(scene, "fixed", "", .Fixed, let fixedRecorder);
		var animator = actor.GetComponent<Animator2D>();
		var renderer = actor.GetComponent<SpriteRenderer>();
		Check(animator.CurrentClip == "" && renderer.texture == "base.png", "edit mode leaves the renderer alone");
		scene.StartPlay();
		Frame(scene, 0.07f);
		Check(animator.CurrentClip == "walk" && animator.CurrentFrame == 0 && renderer.texture == "a.png", "the first update shows the first frame");
		Check(recorder.events.Count == 1 && recorder.events[0] == "walk:0:start", "the first frame's event");
		Check(fixedRecorder.events.IsEmpty, "a fixed animator waits for a tick");
		Frame(scene, 0.12f);
		Check(animator.CurrentFrame == 1 && renderer.texture == "b.png" && recorder.events.Count == 3 && recorder.events[2] == "walk:1:dust", "frame and events");
		Frame(scene, 0.05f);
		Check(animator.CurrentFrame == 2 && renderer.pivot == .(0.25f, 0.75f), "a frame's own pivot");
		Frame(scene, 0.2f);
		Check(animator.CurrentFrame == 0 && renderer.pivot == .(0.5f, 0.5f), "the authored pivot returns");
		animator.speed = 0;
		Frame(scene, 5);
		Check(animator.CurrentFrame == 0 && recorder.events.Count == 4, "speed 0 pauses");
		animator.speed = -3;
		Frame(scene, 5);
		Check(animator.CurrentFrame == 0, "a negative speed plays as 0");
		animator.speed = 2;
		Frame(scene, 0.06f);
		Check(animator.CurrentFrame == 1, "speed scales time");
		animator.speed = 1;

		// Fixed: 0.35 s is 21 ticks; the first tick only shows frame 0.
		for (int i < 22)
			scene.FixedUpdate();
		var ticking = fixedActor.GetComponent<Animator2D>();
		Check(ticking.CurrentFrame == 0 && fixedRecorder.events.Count == 4, scope $"fixed ticks: frame {ticking.CurrentFrame}, {fixedRecorder.events.Count} events");
		Frame(scene, 0.2f);
		Check(ticking.CurrentFrame == 0 && fixedRecorder.events.Count == 4, "frames do not move a fixed animator");

		recorder.events.ClearAndDeleteItems();
		animator.Play("blink");
		Check(animator.CurrentClip == "blink" && renderer.sheet == "hero.tsprites" && renderer.regionId > 0, "a sheet frame");
		SpriteAssets.Resolve(renderer.Data, var source);
		Check(source.valid && source.pivot == .(0.5f, 0) && !renderer.overridePivot, "the region's pivot is kept");
		renderer.pivot = .(0.1f, 0.2f);
		renderer.overridePivot = true;
		SpriteAssets.Resolve(renderer.Data, out source);
		Check(source.pivot == .(0.1f, 0.2f), "an overriding pivot replaces the region's");
		Frame(scene, 0.15f);
		animator.Play("blink");
		Check(animator.CurrentFrame == 1, "playing the playing clip carries on");
		Frame(scene, 1);
		Check(animator.IsFinished && animator.CurrentFrame == 1 && animator.NormalizedTime == 1, "a once clip finishes");
		animator.Play("blink");
		Check(!animator.IsFinished && animator.CurrentFrame == 0, "a finished clip plays again");
		animator.Play("nothing");
		Check(animator.CurrentClip == "blink", "an unknown name keeps the clip");
		Check(animator.HasClip("attack") && animator.HasClip("walk.tanim2d") && !animator.HasClip("nothing"), "HasClip");
		animator.Play("walk");
		Check(renderer.texture == "a.png" && renderer.sheet.IsEmpty, "from a sheet frame to a picture");
		Frame(scene, 0.01f);
		recorder.events.ClearAndDeleteItems();
		animator.Seek(0.5f);
		Frame(scene, 0);
		Check(animator.CurrentFrame == 2 && recorder.events.IsEmpty, "seek scrubs without events");

		recorder.on.Set("hit");
		recorder.then.Set("idle");
		animator.Play("attack");
		Frame(scene, 0.15f);
		Check(animator.CurrentClip == "idle" && renderer.texture == "i.png", "a callback can play another clip");
		Frame(scene, 0);
		Check(recorder.events.Back == "idle:0:breathe", "its events arrive at the next update");

		scene.StopPlay();
		Check(renderer.texture == "base.png" && renderer.sheet.IsEmpty && renderer.pivot == .(0.5f, 0.5f) && !renderer.overridePivot, "stop restores the renderer");
		recorder.events.ClearAndDeleteItems();
		recorder.on.Clear();
		scene.StartPlay();
		Frame(scene, 0.3f);
		Check(animator.CurrentClip == "walk" && animator.CurrentFrame == 0 && recorder.events.Count == 1, "play starts again from the beginning");

		recorder.on.Set("step");
		recorder.then.Set("remove");
		recorder.events.ClearAndDeleteItems();
		Frame(scene, 0.4f);
		Check(!actor.HasComponent<Animator2D>() && recorder.events.Count > 0, "a callback can remove the animator");
		Frame(scene, 0.1f);
		fixedRecorder.on.Set("step");
		fixedRecorder.then.Set("destroy");
		for (int i < 12)
			scene.FixedUpdate();
		Frame(scene, 0.1f);
		Check(scene.Components<Animator2D>(.. scope .()).IsEmpty, "a callback can destroy the object");
		scene.StopPlay();
	}

	/// Runs a controller scene in frames of the given sizes up to `total` seconds.
	static void Script(Span<float> sizes, float total, String outResult)
	{
		let scene = new Scene();
		defer delete scene;
		let actor = Actor(scene, "hero", "hero.tcontroller", .Frame, let recorder);
		var animator = actor.GetComponent<Animator2D>();
		scene.StartPlay();
		Frame(scene, 0);
		animator.SetTrigger("attack");
		float time = 0;
		for (int i = 0; time < total - 0.00001f; i++)
		{
			let step = Math.Min(sizes[i % sizes.Length], total - time);
			Frame(scene, step);
			time += step;
		}
		recorder.Joined(outResult);
		outResult.AppendF("|{} {} {}", animator.CurrentState, animator.CurrentFrame, (int)Math.Round(animator.StateTime * 1000));
		scene.StopPlay();
	}

	static void Controllers()
	{
		float[1] whole = .(10);
		let expected = Script(whole, 0.62f, .. scope .());
		// Idle's start, Attack's two frames, then Idle again exactly at the exit time (0.2 s) and one repeat of it.
		Check(expected == "idle:0:breathe;attack:0:swing;attack:1:hit;idle:0:breathe;idle:0:breathe;|Idle 0 420", scope $"exit time: {expected}");
		float[1] sixty = .(1.0f / 60);
		float[1] twenty = .(0.05f);
		float[4] ragged = .(0.003f, 0.14f, 0.0571f, 0.02f);
		let a = Script(sixty, 0.62f, .. scope .());
		let b = Script(twenty, 0.62f, .. scope .());
		let c = Script(ragged, 0.62f, .. scope .());
		Check(a == expected && b == expected && c == expected, scope $"frame rate: {a} / {b} / {c}");

		let scene = new Scene();
		defer delete scene;
		let actor = Actor(scene, "hero", "hero.tcontroller", .Frame, let recorder);
		var animator = actor.GetComponent<Animator2D>();
		var renderer = actor.GetComponent<SpriteRenderer>();
		scene.StartPlay();
		Frame(scene, 0);
		Check(animator.CurrentState == "Idle" && animator.CurrentClip == "idle" && animator.Controller != null, "the default state");
		animator.SetFloat("speed", 2);
		Check(animator.GetFloat("speed") == 2 && animator.GetInteger("speed") == 2 && animator.GetBool("speed") && animator.GetFloat("none") == 0, "parameters");
		Frame(scene, 0.01f);
		Check(animator.CurrentState == "Run" && animator.IsInTransition && renderer.texture == "a.png", "a condition");
		animator.SetFloat("speed", 0);
		Frame(scene, 0.05f);
		Check(animator.CurrentState == "Run", "no other transition during one");
		Frame(scene, 0.1f);
		Check(animator.CurrentState == "Idle" && !animator.IsInTransition, "taken when it ends");
		animator.SetTrigger("attack");
		animator.ResetTrigger("attack");
		Frame(scene, 0.01f);
		Check(animator.CurrentState == "Idle", "a reset trigger");
		animator.SetTrigger("attack");
		Frame(scene, 0.01f);
		Check(animator.CurrentState == "Attack" && !animator.GetBool("attack"), "Any State uses up the trigger");
		Frame(scene, 0.5f);
		Check(animator.CurrentState == "Idle", "back after the exit time");

		animator.CrossFade("Move", 0);
		animator.SetFloat("speed", 2);
		// The condition for Idle to Run does not leave Move.
		Frame(scene, 0.35f);
		Check(animator.CurrentState == "Move" && animator.CurrentClip == "sneak" && animator.CurrentFrame == 1, "a blend tree shows its strongest motion");
		recorder.events.ClearAndDeleteItems();
		animator.SetFloat("speed", 9);
		Frame(scene, 0);
		Check(animator.CurrentClip == "walk" && recorder.events.IsEmpty && Math.Abs(animator.NormalizedTime - 0.35f / 0.6f) < 0.001f,
			"another motion carries on at the same point, silently");
		animator.CrossFade("Nowhere");
		Check(animator.CurrentState == "Move", "an unknown state");
		animator.Play("Run");
		Check(animator.CurrentState == "Run" && !animator.IsInTransition, "Play enters a state at once");
		scene.StopPlay();

		let spinScene = new Scene();
		defer delete spinScene;
		let spinner = Actor(spinScene, "spin", "spin.tcontroller", .Frame, let spinRecorder);
		spinScene.StartPlay();
		Frame(spinScene, 0);
		Frame(spinScene, 1);
		Check(spinRecorder.events.Count > 0 && spinRecorder.events.Count < 64 && spinner.GetComponent<Animator2D>().CurrentStateIndex >= 0,
			scope $"endless transitions are bounded: {spinRecorder.events.Count}");
		spinScene.StopPlay();
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d10-animator2d-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		sFolder = folder;
		let project = scope String(Assets.ProjectPath);
		let deltaTime = Time.DeltaTime;
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();
		Check(WriteInputs(), "write the clips, sheet and controllers");
		Format();
		Playback();
		Components();
		Controllers();
		Time.DeltaTime = deltaTime;
		Assets.ProjectPath.Set(project);
		SpriteAssets.Invalidate();
		for (let entry in Directory.EnumerateFiles(folder)) File.Delete(entry.GetFilePath(.. scope .())).IgnoreError();
		Directory.Delete(folder).IgnoreError();
		Console.WriteLine(scope $"D10 animator2d {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
