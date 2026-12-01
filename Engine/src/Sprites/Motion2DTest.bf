using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D11a headless gate (`--motion2d-test`): the `.tmotion2d` and `.tmotion2dc` formats, cooking and loading (loose and
/// packed), curves, partition-independent playback and events, pose blending, and Animator2D driving a Skeleton2D by
/// itself and through a controller.
static class Motion2DTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D11a motion2d: {what}"); }
	}

	static bool Near(float a, float b) => Math.Abs(a - b) < 0.001f;

	const String Hero =
		"""
		trig2d 1 0
		ppu 100
		bone "root" "" 0 0 0 1 1 0
		bone "upper" "root" 0 0 0 1 1 50
		bone "lower" "upper" 50 0 0 1 1 50
		bone "reach" "root" 50 50 0 1 1 0
		slot "back" "root" "plate" color 1 1 1 1
		slot "front" "lower" "plate" color 1 1 1 1
		skin "default"
		region "back" "plate" "" uv 0 0 1 1 at 0 0 0 size 40 20 pivot 0.5 0.5
		region "back" "star" "" uv 0 0 1 1 at 0 0 0 size 10 10 pivot 0.5 0.5
		region "front" "plate" "" uv 0 0 1 1 at 0 0 0 size 10 10 pivot 0.5 0.5
		ik "arm" target "reach" mix 1 bend 1 bones "upper" "lower"
		""";

	const String Wave =
		"""
		tmotion2d 1 0
		loop loop
		length 1
		bone "upper" rotation
		key 0 0
		key 0.5 90
		key 1 0
		bone "root" position
		key 0 0 0 stepped
		key 0.5 10 20
		bone "ghost" scale
		key 0 2 2
		weight "arm"
		key 0 0
		slot "back"
		key 0 "plate"
		key 0.5 "star"
		order
		key 0
		key 0.5 "back" 1
		event 0 "start" 1
		event 0.25 "quarter" 2
		event 1 "end" 3
		""";

	const String Bend =
		"""
		tmotion2d 1 0
		loop loop
		length 2
		bone "upper" rotation
		key 0 -30
		bone "root" position
		key 0 100 0
		weight "arm"
		key 0 0
		slot "back"
		key 0 ""
		event 0 "bent" 0
		""";

	const String Jump =
		"""
		tmotion2d 1 0
		loop once
		length 0.4
		bone "upper" rotation
		key 0 0
		key 0.4 40
		weight "arm"
		key 0 0
		event 0.1 "up" 0
		event 0.4 "land" 0
		""";

	const String Curves =
		"""
		tmotion2d 1 0
		loop pingpong
		length 2
		bone "root" rotation
		key 0.5 0 bezier 0.5 0 1 1
		key 1.5 720
		bone "upper" rotation
		key 0 0 bezier 0.33333334 0.33333334 0.6666667 0.6666667
		key 2 100
		target "arm"
		key 0 0 0
		key 2 80 40
		event 2 "far" 0
		event 0.5 "near" 0
		event 0 "home" 0
		""";

	static String sFolder;
	static void Absolute(StringView name, String path) => path.AppendF("{}/{}", sFolder, name);

	static bool Same(List<uint8> a, List<uint8> b) => a.Count == b.Count && Internal.MemCmp(a.Ptr, b.Ptr, a.Count) == 0;

	static bool Compile(Motion2D motion, StringView text)
	{
		let error = scope String();
		if (motion.Compile(text, error))
			return true;
		Console.WriteLine(scope $"  {error}");
		return false;
	}

	static void SealChecksum(List<uint8> data)
	{
		let crc = PackFile.Crc32(.(data.Ptr, data.Count - 4));
		for (int i < 4)
			data[data.Count - 4 + i] = (uint8)(crc >> (i * 8));
	}

	static void Format()
	{
		let motion = scope Motion2D();
		Check(Compile(motion, Wave), "the motion compiles");
		Check(motion.length == 1 && motion.loop == .Loop && motion.tracks.Count == 6 && motion.events.Count == 3, "tracks and events are read");
		let curves = scope Motion2D();
		Check(Compile(curves, Curves), "curves and targets compile");
		for (let source in StringView[2](Wave, Curves))
		{
			let first = scope Motion2D();
			Compile(first, source);
			let text = first.ToText(.. scope .());
			let second = scope Motion2D();
			Check(Compile(second, text) && second.ToText(.. scope .()) == text, "the written text reads back the same");
			let a = scope List<uint8>();
			let b = scope List<uint8>();
			first.Serialize(a);
			// Only the source checksum differs between two texts of one motion.
			second.sourceCrc = first.sourceCrc;
			second.Serialize(b);
			Check(Same(a, b), "the written text cooks to the same motion");
		}

		let cooked = scope List<uint8>();
		motion.Serialize(cooked);
		let windows = scope String("\u{FEFF}");
		windows.Append(Wave);
		windows.Replace("\n", "\r\n");
		let other = scope Motion2D();
		let second = scope List<uint8>();
		Check(Compile(other, windows), "a byte order mark and carriage returns are accepted");
		other.Serialize(second);
		Check(Same(cooked, second), "line endings do not change the cooked motion");
		let loaded = scope Motion2D();
		let error = scope String();
		second.Clear();
		Check(loaded.Parse(cooked, error), scope $"the cooked motion parses: {error}");
		loaded.Serialize(second);
		Check(Same(cooked, second), "cooked round trip is exact");

		bool refused = true;
		for (int i < cooked.Count)
		{
			cooked[i] ^= 0x41;
			refused &= !loaded.Parse(cooked, scope .());
			cooked[i] ^= 0x41;
		}
		Check(refused, "every changed byte is refused");
		for (int length < cooked.Count)
			refused &= !loaded.Parse(.(cooked.Ptr, length), scope .());
		Check(refused, "every truncation is refused");
		// Damage behind a correct checksum must fail or load a motion that is still sound.
		let rig = scope Rig2D();
		rig.Compile(Hero, scope .());
		bool sound = true;
		for (int i = 8; i < cooked.Count - 4; i++)
		{
			let changed = scope List<uint8>();
			changed.AddRange(cooked);
			changed[i] ^= 0xFF;
			SealChecksum(changed);
			let probe = scope Motion2D();
			if (probe.Parse(changed, scope .()))
			{
				sound &= probe.Validate(scope .());
				let pose = scope Rig2DPose();
				pose.Reset(rig);
				probe.ApplyPose(rig, pose, probe.length * 0.5f);
				probe.ApplyOrder(rig, pose, probe.length);
				pose.Solve(rig);
				let fired = scope List<Animation2DFired>();
				probe.Collect(.PingPong, 0, probe.length * 3, false, false, fired);
				sound &= fired.Count <= probe.events.Count * 4;
			}
		}
		Check(sound, "damage behind the checksum stays sound");

		let bad = StringView[?](
			"tmotion2d 2 0\nloop loop\nlength 1\n",
			"loop loop\nlength 1\n",
			"tmotion2d 1 0\nloop loop\n",
			"tmotion2d 1 0\nloop sometimes\nlength 1\n",
			"tmotion2d 1 0\nloop loop\nlength 0\n",
			"tmotion2d 1 0\nloop loop\nlength nan\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nkey 0 1\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nwobble \"a\"\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nbone \"a\" rotation\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nbone \"a\" shear\nkey 0 1\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nbone \"a\" rotation\nkey 0.5 1\nkey 0.5 2\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nbone \"a\" rotation\nkey 2 1\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nbone \"a\" rotation\nkey 0 1 2\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nbone \"a\" rotation\nkey 0 1 bezier 2 0 1 1\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nbone \"a\" rotation\nkey 0 1\nbone \"a\" rotation\nkey 0 2\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nweight \"a\"\nkey 0 2\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nslot \"a\"\nkey 0 \"b\" stepped\n",
			"tmotion2d 1 0\nloop loop\nlength 1\norder\nkey 0 \"a\" -1\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nevent 2 \"late\" 0\n",
			"tmotion2d 1 0\nloop loop\nlength 1\nevent 0 \"\" 0\n");
		let kept = scope Motion2D();
		Compile(kept, Wave);
		for (let text in bad)
		{
			let why = scope String();
			Check(!kept.Compile(text, why) && !why.IsEmpty, scope $"refused: {text}");
		}
		Check(kept.tracks.Count == 6, "a failed compile changes nothing");
	}

	static void Sampling()
	{
		let rig = scope Rig2D();
		rig.Compile(Hero, scope .());
		let wave = scope Motion2D();
		Compile(wave, Wave);
		let curves = scope Motion2D();
		Compile(curves, Curves);
		let pose = scope Rig2DPose();
		void At(Motion2D motion, float time)
		{
			pose.Reset(rig);
			motion.ApplyPose(rig, pose, time);
			motion.ApplyOrder(rig, pose, time);
		}
		At(wave, 0.25f);
		Check(Near(pose.local[1].rotation, 45) && pose.local[0].x == 0 && pose.local[0].y == 0, "linear, and a stepped key holds");
		Check(pose.order[0] == 0 && pose.weights[0] == 0 && pose.local[2].scaleX == 1, "order, weight, and unknown bones ignored");
		At(wave, 0.5f);
		Check(Near(pose.local[1].rotation, 90) && pose.local[0].x == 10 && pose.local[0].y == 20 && pose.order[1] == 0, "on a key");
		At(wave, 1);
		Check(Near(pose.local[1].rotation, 0), "the last key");
		StringView attachment;
		Check(wave.AttachmentAt("back", 0.49f, out attachment) && attachment == "plate" && wave.AttachmentAt("back", 0.5f, out attachment) &&
			attachment == "star" && !wave.AttachmentAt("front", 0, out attachment), "attachment keys");

		At(curves, 0.25f);
		Check(pose.local[0].rotation == 0, "the first key holds before its time");
		Check(Near(pose.local[1].rotation, 12.5f), "a straight bezier is linear");
		Check(pose.targets[0] != null && Near(pose.targets[0].Value.x, 10) && Near(pose.targets[0].Value.y, 5), "an IK target");
		At(curves, 1);
		Check(pose.local[0].rotation > 0 && pose.local[0].rotation < 360, scope $"ease in is behind at the middle: {pose.local[0].rotation}");
		At(curves, 1.5f);
		Check(pose.local[0].rotation == 720, "rotation keys turn as far as written");
		At(curves, 1.75f);
		Check(pose.local[0].rotation == 720, "the last key holds after its time");
		let straight = scope Motion2DKey();
		straight.curve = .Bezier;
		straight.x1 = 0.42f; straight.x2 = 0.58f; straight.y2 = 1;
		Check(Near(straight.Ease(0), 0) && Near(straight.Ease(0.5f), 0.5f) && Near(straight.Ease(1), 1) && straight.Ease(0.25f) < 0.25f, "ease in and out");

		Check(wave.SampleTime(.Once, 3) == 1 && Near(wave.SampleTime(.Loop, 2.25), 0.25f) && wave.SampleTime(.Loop, 3) == 0, "once and loop times");
		Check(Near(wave.SampleTime(.PingPong, 0.75), 0.75f) && Near(wave.SampleTime(.PingPong, 1.25), 0.75f) &&
			wave.SampleTime(.PingPong, 1) == 1 && wave.SampleTime(.PingPong, 2) == 0, "ping-pong times");
	}

	static Animation2DClip Clip(StringView text)
	{
		let clip = new Animation2DClip();
		clip.motion = new Motion2D();
		Compile(clip.motion, text);
		clip.loop = clip.motion.loop;
		clip.name.Set("clip");
		return clip;
	}

	/// Plays a clip for `total` seconds in updates of the given sizes; each event as "name@" the update's end is left
	/// out, so the result must not depend on the sizes.
	static void Drive(Animation2DClip clip, Animation2DLoop mode, Span<double> sizes, double total, String outResult)
	{
		Animation2DCursor cursor = default;
		let fired = scope List<Animation2DFired>();
		cursor.Start(clip, fired);
		double done = 0;
		for (int i = 0; done < total - Animation2DCursor.Epsilon; i++)
		{
			let step = Math.Min(sizes[i % sizes.Length], total - done);
			cursor.Advance(clip, mode, step, fired);
			done += step;
		}
		for (let event in fired)
			outResult.AppendF("{};", clip.motion.events[event.event].name);
		outResult.AppendF("|{:0.###}{}", clip.motion.SampleTime(mode, cursor.elapsed), cursor.finished ? " finished" : "");
	}

	static void Playback()
	{
		let wave = Clip(Wave);
		defer delete wave;
		let curves = Clip(Curves);
		defer delete curves;
		double[1] whole = .(100);
		double[1] sixty = .(1.0 / 60);
		double[1] tenth = .(0.1);
		double[4] ragged = .(0.003, 0.74, 0.0571, 0.2);
		void Expect(Animation2DClip clip, Animation2DLoop mode, double total, StringView expected)
		{
			let a = Drive(clip, mode, whole, total, .. scope .());
			let b = Drive(clip, mode, sixty, total, .. scope .());
			let c = Drive(clip, mode, tenth, total, .. scope .());
			let d = Drive(clip, mode, ragged, total, .. scope .());
			Check(a == expected && b == expected && c == expected && d == expected, scope $"{mode} {total}: {a} / {b} / {c} / {d}, not {expected}");
		}
		Expect(wave, .Loop, 2.25, "start;quarter;end;start;quarter;end;start;quarter;|0.25");
		Expect(wave, .Once, 2.25, "start;quarter;end;|1 finished");
		Expect(wave, .PingPong, 2, "start;quarter;end;quarter;start;|0");
		Expect(curves, .PingPong, 4, "home;near;far;near;home;|0");
		Expect(curves, .PingPong, 6.5, "home;near;far;near;home;near;far;|1.5");

		Animation2DCursor cursor = default;
		let fired = scope List<Animation2DFired>();
		cursor.Start(wave, null);
		cursor.Advance(wave, .Loop, 10000.5, fired);
		Check(fired.Count > 100 && fired.Count <= (Motion2D.MaxPassesPerAdvance + 2) * 3 && Near(wave.motion.SampleTime(.Loop, cursor.elapsed), 0.5f),
			scope $"a long jump is bounded: {fired.Count}");
		fired.Clear();
		cursor.Seek(wave, .Loop, 0.9);
		Check(fired.IsEmpty && cursor.elapsed == 0.9, "seeking is silent");
		cursor.Advance(wave, .Loop, 0.1, fired, true);
		Check(fired.Count == 1 && wave.motion.events[fired[0].event].name == "end", "held at the end: the next pass waits");
		fired.Clear();
		cursor.Advance(wave, .Loop, 0.1, fired);
		Check(fired.Count == 1 && wave.motion.events[fired[0].event].name == "start", "and arrives with the next advance");
		fired.Clear();
		cursor.Seek(wave, .Once, 5);
		cursor.Advance(wave, .Once, 1, fired);
		Check(cursor.finished && cursor.elapsed == 1 && fired.IsEmpty, "a finished clip stays");
	}

	static bool WriteMotion(StringView file, StringView text)
	{
		let motion = scope Motion2D();
		return motion.Compile(text, scope .()) && AtomicFile.Write(Absolute(file, .. scope .()), text, "motion");
	}

	static bool WriteInputs()
	{
		let error = scope String();
		bool ok = AtomicFile.Write(Absolute("hero.trig2d", .. scope .()), Hero, "rig");
		ok &= WriteMotion("wave.tmotion2d", Wave);
		ok &= WriteMotion("bend.tmotion2d", Bend);
		ok &= WriteMotion("jump.tmotion2d", Jump);
		let frames = scope Animation2DClip();
		ok &= frames.Parse("tanim2d 1 0\nloop loop\nframe image \"a.png\" 0.1\n", error) && frames.Save(Absolute("flat.tanim2d", .. scope .()), error);

		let controller = scope AnimatorController();
		controller.AddParameter("speed", .Float);
		controller.AddParameter("jump", .Trigger);
		controller.AddState("Wave", "wave");
		controller.AddState("Bend", "bend");
		let jump = controller.AddState("Jump", "jump");
		jump.loop = false;
		let blend = controller.AddState("Move", "wave");
		blend.blend = new .();
		blend.blend.type = .Simple1D;
		blend.blend.parameterX = 0;
		for (int i < 2)
		{
			let item = new AnimatorController.Motion();
			item.clip.Set(i == 0 ? "wave" : "bend");
			item.threshold = i == 0 ? 0 : 10;
			blend.blend.motions.Add(item);
		}
		controller.defaultState = 0;
		let toBend = controller.AddTransition(0, 1);
		toBend.duration = 0.2f;
		controller.AddCondition(toBend, "speed", .Greater, 0.5f);
		let toJump = controller.AddTransition(-1, 2);
		toJump.duration = 0;
		controller.AddCondition(toJump, "jump", .If);
		let back = controller.AddTransition(2, 0);
		back.duration = 0.1f;
		back.hasExitTime = true;
		back.exitTime = 1;
		controller.Save(Absolute("hero.tcontroller", .. scope .()));
		return ok;
	}

	static void Files()
	{
		let clip = Animation2DClip.Get("wave.tmotion2d");
		Check(clip != null && clip.motion != null && clip.name == "wave" && clip.frames.IsEmpty && clip.Steps(.Loop) == 0 &&
			clip.Length(.Loop) == 1 && clip.Length(.PingPong) == 2, "a motion is a clip without frames");
		Check(Animation2DClip.Get("none.tmotion2d") == null, "a missing motion");

		let staging = Absolute("staging", .. scope .());
		let assets = scope $"{staging}/Assets/Motions";
		Directory.CreateDirectory(assets).IgnoreError();
		let source = scope $"{assets}/wave.tmotion2d";
		AtomicFile.Write(source, Wave, "motion");
		Check(Motion2D.CookFolder(staging) == 0 && File.Exists(scope $"{source}c"), "the export step cooks");
		let expected = scope List<uint8>();
		File.ReadAll(scope $"{source}c", expected);
		let loaded = scope Motion2D();
		let bytes = scope List<uint8>();
		let error = scope String();
		AtomicFile.Write(source, Bend, "motion");
		Check(loaded.Load(source, error) && loaded.length == 2, scope $"a changed source wins over a stale cooked file: {error}");
		File.Delete(source).IgnoreError();
		error.Clear();
		Check(loaded.Load(source, error) && error.IsEmpty, scope $"the cooked file loads alone: {error}");
		loaded.Serialize(bytes);
		Check(Same(bytes, expected), "and is the cooked motion");
		AtomicFile.Write(source, "tmotion2d 1 0\n", "motion");
		File.Delete(scope $"{source}c").IgnoreError();
		Check(Motion2D.CookFolder(staging) != 0, "the export step reports a bad motion");

		if (AssetPack.Mounted)
		{
			Console.WriteLine("D11a motion2d packed checks SKIP: packs are already mounted");
			return;
		}
		let files = scope List<(StringView name, Span<uint8> data)>();
		files.Add(("only.tmotion2dc", Span<uint8>(expected.Ptr, expected.Count)));
		let pack = Absolute("motions.tpak", .. scope .());
		Check(PackFile.Write(pack, files) case .Ok, "write the pack");
		let root = Absolute("packed-root", .. scope .());
		Check(AssetPack.Mount(pack, root), "mount the pack");
		defer AssetPack.UnmountAll();
		let project = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(root);
		SpriteAssets.Invalidate();
		let packed = Animation2DClip.Get("only.tmotion2d");
		Check(packed != null && packed.motion != null && packed.motion.events.Count == 3, "a cooked motion plays from a pack");
		Assets.ProjectPath.Set(project);
		SpriteAssets.Invalidate();
	}

	static GameObject Actor(Scene scene, StringView name, StringView controller, Animator2DUpdate update, out Animator2DTest.Recorder recorder)
	{
		let actor = scene.CreateGameObject(name);
		var renderer = actor.AddComponent<SpriteRenderer>();
		renderer.texture = "base.png";
		var skeleton = actor.AddComponent<Skeleton2D>();
		skeleton.rig = "hero.trig2d";
		var animator = actor.AddComponent<Animator2D>();
		animator.clips = "wave.tmotion2d;bend.tmotion2d;jump.tmotion2d;flat.tanim2d";
		animator.controller = controller;
		animator.update = update;
		recorder = actor.AddComponent<Animator2DTest.Recorder>();
		return actor;
	}

	static void Frame(Scene scene, float seconds)
	{
		Time.DeltaTime = seconds;
		scene.Update();
	}

	static float Upper(GameObject actor)
	{
		var skeleton = actor.GetComponent<Skeleton2D>();
		return skeleton.Evaluate() != null ? skeleton.Runtime.Pose.local[1].rotation : float.NaN;
	}

	static StringView Shown(GameObject actor)
	{
		var skeleton = actor.GetComponent<Skeleton2D>();
		let rig = skeleton.Evaluate();
		let attachment = rig != null ? skeleton.Runtime.Attachment(rig, 0) : null;
		return attachment != null ? (StringView)attachment.name : "";
	}

	static void Components()
	{
		let scene = new Scene();
		defer delete scene;
		let actor = Actor(scene, "hero", "", .Frame, let recorder);
		var animator = actor.GetComponent<Animator2D>();
		var skeleton = actor.GetComponent<Skeleton2D>();
		var renderer = actor.GetComponent<SpriteRenderer>();
		Check(Upper(actor) == 0 && animator.CurrentClip == "", "edit mode leaves the skeleton alone");
		scene.StartPlay();
		Frame(scene, 0);
		Check(animator.CurrentClip == "wave" && animator.CurrentFrame == -1 && Upper(actor) == 0 && Shown(actor) == "plate", "the first pose");
		Check(recorder.events.Count == 1 && recorder.events[0] == "wave:-1:start", "the event at the start");
		Frame(scene, 0.25f);
		Check(Near(Upper(actor), 45) && recorder.events.Count == 2 && recorder.events[1] == "wave:-1:quarter" &&
			Near(animator.NormalizedTime, 0.25f), "a quarter of the way");
		Frame(scene, 0.25f);
		Check(Near(Upper(actor), 90) && Shown(actor) == "star" && skeleton.Runtime.Pose.order[1] == 0 && skeleton.Runtime.Pose.local[0].x == 10,
			"bones, attachment and draw order");
		Check(renderer.texture == "base.png", "the sprite renderer is left alone");

		skeleton.SetBoneRotation("upper", 5);
		skeleton.SetAttachment("back", "plate");
		skeleton.MoveSlot("back", 0);
		Check(Upper(actor) == 5 && Shown(actor) == "plate" && skeleton.Runtime.Pose.order[0] == 0, "a script overrides the animation");
		skeleton.ResetBone("upper");
		skeleton.ResetAttachment("back");
		skeleton.ResetDrawOrder();
		Check(Near(Upper(actor), 90) && Shown(actor) == "star", "and gives it back");
		Check(skeleton.BonePosition("lower", let tip) && Near(tip.x, 10) && Near(tip.y, 70), "bone positions follow the animation");
		skeleton.ResetPose();
		Check(Near(Upper(actor), 90), "resetting script changes keeps the animation");

		animator.CrossFade("bend", 0.2f);
		Check(animator.IsInTransition && animator.CurrentClip == "bend" && Near(Upper(actor), 90), "a fade starts at the old pose");
		recorder.events.ClearAndDeleteItems();
		Frame(scene, 0.1f);
		// Wave went on to 0.6 s (72 degrees); half way to bend's -30.
		Check(Near(Upper(actor), 21) && Shown(actor) == "" && recorder.events.Count == 1 && recorder.events[0] == "bend:-1:bent",
			scope $"half faded: {Upper(actor)}");
		Frame(scene, 0.15f);
		Check(!animator.IsInTransition && Near(Upper(actor), -30) && skeleton.Runtime.FadingAnimation.Count == 0, "faded");

		animator.Play("flat");
		Check(animator.CurrentClip == "flat" && animator.CurrentFrame == 0 && renderer.texture == "a.png" && Upper(actor) == 0 &&
			skeleton.Runtime.Animation.Count == 0, "a frame clip takes over the renderer");
		animator.CrossFade("jump", 1);
		Check(!animator.IsInTransition && animator.CurrentClip == "jump", "nothing blends from a frame clip");
		Frame(scene, 1);
		Check(animator.IsFinished && Near(Upper(actor), 40) && Near(animator.NormalizedTime, 1), "a clip that does not repeat");
		animator.Seek(0.5f);
		Check(Near(Upper(actor), 20) && !animator.IsFinished, "seek");
		skeleton.Runtime.Reset();
		Check(Upper(actor) == 0, "Reset drops the animation");
		Frame(scene, 0);
		Check(Near(Upper(actor), 20), "until the animator's next update");
		scene.StopPlay();
		Check(Upper(actor) == 0 && animator.CurrentClip == "", "stopping play gives the setup pose back");

		let bare = scene.CreateGameObject("bare");
		var lonely = bare.AddComponent<Animator2D>();
		lonely.clips = "wave.tmotion2d";
		scene.StartPlay();
		Frame(scene, 0);
		Frame(scene, 0.1f);
		Check(lonely.CurrentClip == "wave", "an animator without a skeleton only warns");
		scene.StopPlay();

		let preview = scope Animator2DPreview();
		let error = scope String();
		Check(preview.Start("wave.tmotion2d", "", "", error), scope $"a preview plays a motion: {error}");
		preview.Update(0.3f);
		Check(preview.Frame == null && preview.EventCount == 2, "with its events and no frame");
	}

	/// The default state, a fade to Bend, then Jump and back, in updates of the given sizes.
	static void Script(Span<float> sizes, String outResult)
	{
		let scene = new Scene();
		defer delete scene;
		let actor = Actor(scene, "hero", "hero.tcontroller", .Frame, let recorder);
		var animator = actor.GetComponent<Animator2D>();
		scene.StartPlay();
		Frame(scene, 0);
		int at = 0;
		void Run(float total)
		{
			float done = 0;
			while (done < total - 1.0e-5f)
			{
				let step = Math.Min(sizes[at++ % sizes.Length], total - done);
				Frame(scene, step);
				done += step;
			}
			outResult.AppendF("{} {:0.##} {:0.##};", animator.CurrentState, Upper(actor), animator.NormalizedTime);
		}
		Run(0.3f);
		animator.SetTrigger("jump");
		Run(0.45f);
		Run(0.3f);
		animator.SetFloat("speed", 1);
		Run(0.07f);
		Run(0.51f);
		scene.StopPlay();
		recorder.Joined(outResult);
	}

	static void Controllers()
	{
		float[1] whole = .(10);
		float[1] sixty = .(1.0f / 60);
		float[1] twenty = .(0.05f);
		float[4] ragged = .(0.003f, 0.14f, 0.0571f, 0.02f);
		let a = Script(whole, .. scope .());
		let b = Script(sixty, .. scope .());
		let c = Script(twenty, .. scope .());
		let d = Script(ragged, .. scope .());
		Check(a == b && a == c && a == d, scope $"frame rate: {a} / {b} / {c} / {d}");

		let scene = new Scene();
		defer delete scene;
		let actor = Actor(scene, "hero", "hero.tcontroller", .Frame, let recorder);
		let fixedActor = Actor(scene, "fixed", "", .Fixed, let fixedRecorder);
		var animator = actor.GetComponent<Animator2D>();
		scene.StartPlay();
		Frame(scene, 0);
		Check(animator.CurrentState == "Wave" && Upper(actor) == 0, "the default state");
		Frame(scene, 0.25f);
		Check(Upper(fixedActor) == 0, "a fixed animator waits for the fixed tick");
		scene.FixedUpdate();
		scene.FixedUpdate();
		Check(Upper(fixedActor) > 0, "and moves with it");
		animator.SetTrigger("jump");
		Frame(scene, 0);
		Check(animator.CurrentState == "Jump" && Upper(actor) == 0, "Any State");
		recorder.events.ClearAndDeleteItems();
		Frame(scene, 0.45f);
		// Jump's end events, once, then Wave 0.05 s in, half faded from Jump's held pose (40 degrees, Wave at 9).
		let joined = scope String();
		recorder.Joined(joined);
		Check(animator.CurrentState == "Wave" && animator.IsInTransition && joined == "jump:-1:up;jump:-1:land;wave:-1:start;" &&
			Near(Upper(actor), 24.5f), scope $"the exit time: {joined} {Upper(actor)}");
		Frame(scene, 0.1f);
		Check(!animator.IsInTransition, "the fade ends");

		animator.CrossFade("Move", 0);
		animator.SetFloat("speed", 2.5f);
		Frame(scene, 0.25f);
		var skeleton = actor.GetComponent<Skeleton2D>();
		// Three parts Wave at 45 degrees to one part Bend at -30.
		Check(animator.CurrentClip == "wave" && skeleton.Runtime.Animation.Count == 2 && Near(Upper(actor), 26.25f) &&
			Near((float)skeleton.Runtime.Animation[1].time, 0.5f), scope $"a blend tree mixes poses: {Upper(actor)}");
		Check(Near(skeleton.Runtime.Pose.local[0].x, 25) && Shown(actor) == "plate", "positions mix; the heavier motion picks attachments");
		recorder.events.ClearAndDeleteItems();
		animator.SetFloat("speed", 7.5f);
		Frame(scene, 0);
		Check(animator.CurrentClip == "bend" && recorder.events.IsEmpty && Near(animator.NormalizedTime, 0.25f) && Near(Upper(actor), -11.25f) &&
			Shown(actor) == "", scope $"the other motion leads, at the same point: {Upper(actor)}");
		scene.StopPlay();
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d11a-motion2d-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		sFolder = folder;
		let project = scope String(Assets.ProjectPath);
		let deltaTime = Time.DeltaTime;
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();
		Check(WriteInputs(), "write the rig, motions and controller");
		Format();
		Sampling();
		Playback();
		Files();
		Components();
		Controllers();
		Time.DeltaTime = deltaTime;
		Assets.ProjectPath.Set(project);
		SpriteAssets.Invalidate();
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"D11a motion2d {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
