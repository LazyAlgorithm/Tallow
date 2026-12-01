using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D11a headless gate (`--skin2d-test`): how linear blend skinning deforms a bending joint, and that posed vertices
/// and animation events are the same however time is divided into updates and however many cameras draw them.
static class Skin2DTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D11a skin2d: {what}"); }
	}

	// ---- deformation ----

	/// The strip runs x 0..200 (a ring every 10) and is 40 high; the joint is at x 100.
	const int Rings = 21, JointRing = 10;

	/// "hard": each ring on one bone. "ring": the joint ring half and half. "smooth": a smoothstep from x 60 to 140.
	/// "helper": a bone at the joint turning half as far (a transform constraint), blended towards from each side.
	static void StripText(StringView weights, String text)
	{
		text.Append("trig2d 1 0\nppu 100\nbone \"upper\" \"\" 0 0 0 1 1 100\nbone \"lower\" \"upper\" 100 0 0 1 1 100\n");
		let helper = weights == "helper";
		if (helper)
			text.Append("bone \"elbow\" \"upper\" 100 0 0 1 1 0\n");
		text.Append("slot \"arm\" \"upper\" \"m\"\nskin \"default\"\nmesh \"arm\" \"m\" \"\"\n");
		for (int ring < Rings)
		{
			let x = ring * 10;
			for (int side < 2)
			{
				text.AppendF("v {} {} {} {}", x, side == 0 ? -20 : 20, (float)ring / (Rings - 1), 1 - side);
				void Weigh(StringView bone, float weight)
				{
					if (weight > 0)
						text.AppendF(" \"{}\" {:0.######}", bone, weight);
				}
				switch (weights)
				{
				case "hard":
					Weigh(x <= 100 ? "upper" : "lower", 1);
				case "ring":
					let w = x < 100 ? 0.0f : x > 100 ? 1.0f : 0.5f;
					Weigh("upper", 1 - w);
					Weigh("lower", w);
				case "smooth":
					let t = Math.Clamp((x - 60) / 80.0f, 0, 1);
					let w = t * t * (3 - 2 * t);
					Weigh("upper", 1 - w);
					Weigh("lower", w);
				default:
					if (x <= 100)
					{
						let w = Math.Clamp((x - 60) / 40.0f, 0, 1);
						Weigh("upper", 1 - w);
						Weigh("elbow", w);
					}
					else
					{
						let w = Math.Clamp((x - 100) / 40.0f, 0, 1);
						Weigh("elbow", 1 - w);
						Weigh("lower", w);
					}
				}
				text.Append('\n');
			}
		}
		for (int ring < Rings - 1)
		{
			let a = ring * 2;
			text.AppendF("tri {} {} {}\ntri {} {} {}\n", a, a + 2, a + 3, a, a + 3, a + 1);
		}
		if (helper)
			text.Append("transform \"half\" bone \"elbow\" target \"lower\" mix 0.5 0 0 offset 0 0 0\n");
	}

	static float Area(List<Vector2> p, int a, int b, int c) =>
		((p[b].x - p[a].x) * (p[c].y - p[a].y) - (p[c].x - p[a].x) * (p[b].y - p[a].y)) * 0.5f;

	static void Deformation()
	{
		Console.WriteLine("Widths and areas are shares of the setup strip's; inverted counts triangles turned over (of 40).");
		Console.WriteLine("| weights | bend | joint width | narrowest ring | area | inverted |");
		Console.WriteLine("|---|---|---|---|---|---|");
		for (let weights in StringView[4]("hard", "ring", "smooth", "helper"))
		{
			let text = scope String();
			StripText(weights, text);
			let rig = scope Rig2D();
			let error = scope String();
			if (!rig.Compile(text, error))
			{
				Check(false, scope $"the {weights} strip compiles: {error}");
				continue;
			}
			let attachment = rig.skins[0].attachments[0];
			let pose = scope Rig2DPose();
			let rest = scope List<Vector2>();
			pose.Reset(rig);
			pose.Solve(rig);
			pose.Skin(attachment, rest);
			Check(rest.Count == Rings * 2 && Near(rest[JointRing * 2].x, 100) && Near(rest[Rings * 2 - 1].x, 200), "the setup pose is the strip");
			for (let bend in int[5](30, 60, 90, 120, 150))
			{
				pose.Reset(rig);
				pose.local[1].rotation = bend;
				pose.Solve(rig);
				let posed = scope List<Vector2>();
				pose.Skin(attachment, posed);
				float Width(int ring) => (posed[ring * 2 + 1] - posed[ring * 2]).Length / 40;
				let joint = Width(JointRing);
				var narrowest = 1.0f;
				for (int ring < Rings)
					narrowest = Math.Min(narrowest, Width(ring));
				float area = 0, setup = 0;
				int inverted = 0;
				for (int i = 0; i < attachment.triangles.Count; i += 3)
				{
					let a = attachment.triangles[i], b = attachment.triangles[i + 1], c = attachment.triangles[i + 2];
					let before = Area(rest, a, b, c), after = Area(posed, a, b, c);
					setup += before;
					area += after;
					if (before * after < 0)
						inverted++;
				}
				Console.WriteLine(scope $"| {weights} | {bend} | {joint:0.000} | {narrowest:0.000} | {area / setup:0.000} | {inverted} |");
				// Blending two turns that differ by an angle shrinks a cross-section to at least the cosine of half of it.
				let half = Math.Cos(bend * Math.PI_f / 360), quarter = Math.Cos(bend * Math.PI_f / 720);
				switch (weights)
				{
				case "hard":
					Check(Near(narrowest, 1), scope $"rigid rings keep their width at {bend}");
				case "ring","smooth":
					Check(Near(joint, half) && narrowest >= half - 0.001f, scope $"{weights} narrows to cos(bend / 2) at {bend}: {joint}");
				default:
					Check(Near(joint, 1) && narrowest >= quarter - 0.001f, scope $"a half-angle bone keeps cos(bend / 4) at {bend}: {joint} {narrowest}");
				}
			}
		}
	}

	static bool Near(float a, float b) => Math.Abs(a - b) < 0.001f;

	// ---- determinism and events ----

	/// What a run showed: the vertices at each checkpoint and every event.
	class Trace
	{
		public List<float> positions = new .() ~ delete _;
		public uint64 hash = 0xCBF29CE484222325UL;
		public String events = new .() ~ delete _;

		public void Take(Skin2DStage.Stage stage)
		{
			stage.Gather();
			for (int32 i < SpritePass.VertexCount)
			{
				var p = SpritePass.VertexPositionAt(i);
				positions.Add(p.x);
				positions.Add(p.y);
				let bytes = (uint8*)&p;
				for (int b < sizeof(Vector3))
					hash = (hash ^ bytes[b]) * 0x100000001B3UL;
			}
		}
	}

	const int Actors = 3;

	/// Plays the character rig for 3.125 s in steps taken in turn from `steps`, sampling every 7/16 s (between the
	/// motion's keys, where the pose is moving) and at the end, and gathering `cameras` further views after each update.
	static void Play(Span<float> steps, int cameras, Trace trace)
	{
		let stage = scope Skin2DStage.Stage("character", Actors, true);
		Skin2DStage.Stage.Aim(-12, -7, 3, 3, let near, let nearFrustum);
		double done = 0;
		int at = 0;
		for (int mark = 1; mark <= 8; mark++)
		{
			let until = mark <= 7 ? mark * 0.4375 : 3.125;
			while (until - done > 1.0e-6)
			{
				let step = (float)Math.Min((double)steps[at++ % steps.Length], until - done);
				stage.Advance(step);
				done += step;
				for (int i < cameras)
				{
					if (i % 2 == 0)
						SpritePass.Gather(stage.scene, near, nearFrustum, stage.view);
					else
						stage.Gather();
				}
			}
			trace.Take(stage);
		}
		for (let actor in stage.actors)
			actor.GetComponent<Animator2DTest.Recorder>().Joined(trace.events);
		stage.scene.StopPlay();
	}

	static float Deviation(Trace a, Trace b)
	{
		if (a.positions.Count != b.positions.Count)
			return float.MaxValue;
		float most = 0;
		for (int i < a.positions.Count)
			most = Math.Max(most, Math.Abs(a.positions[i] - b.positions[i]));
		return most;
	}

	static void Cameras()
	{
		let stage = scope Skin2DStage.Stage("character", Actors);
		stage.Advance(0.3125f);
		let first = scope Trace(), again = scope Trace(), after = scope Trace();
		first.Take(stage);
		again.Take(stage);
		Check(first.positions.Count > 0 && first.hash == again.hash, "gathering twice gives the same vertices");
		Skin2DStage.Stage.Aim(-13.5f, -7.2f, 1, 1, let near, let nearFrustum);
		Check(SpritePass.Gather(stage.scene, near, nearFrustum, stage.view) && SpritePass.VertexCount * 2 < first.positions.Count,
			"a second camera gathers only what it sees");
		after.Take(stage);
		Check(first.hash == after.hash, "another camera leaves the first one's vertices alone");
		stage.scene.StopPlay();
	}

	static void Determinism(StringView folder)
	{
		// Steps that add up exactly in binary, so every run reaches the same times.
		float[1] reference = .(1.0f / 64);
		let first = scope Trace();
		Play(reference, 1, first);
		int events = 0;
		for (int i < first.events.Length)
			if (first.events[i] == ';')
				events++;
		// Per actor: start, quarter and half in each of three passes, and the fourth start.
		Check(events == Actors * 10, scope $"ten events an actor: {events}");

		let again = scope Trace();
		Play(reference, 1, again);
		Check(first.hash == again.hash && first.events == again.events, "the same steps give the same bits");

		for (let cameras in int[2](0, 4))
		{
			let trace = scope Trace();
			Play(reference, cameras, trace);
			Check(first.hash == trace.hash && first.events == trace.events, scope $"{cameras} cameras an update change nothing");
		}

		float[1] coarse = .(1.0f / 8);
		float[1] fine = .(1.0f / 256);
		float[4] mixed = .(1.0f / 16, 1.0f / 128, 3.0f / 64, 5.0f / 256);
		for (let steps in Span<float>[3](coarse, fine, mixed))
		{
			let trace = scope Trace();
			Play(steps, 1, trace);
			Check(first.hash == trace.hash && first.events == trace.events, scope $"binary steps from {steps[0]} give the same bits");
		}

		Console.WriteLine("| steps | largest vertex difference from 1/64 s steps (m) | events |");
		Console.WriteLine("|---|---|---|");
		float[1] thirty = .(1.0f / 30);
		float[1] sixty = .(1.0f / 60);
		float[1] fast = .(1.0f / 144);
		float[4] ragged = .(0.003f, 0.14f, 0.0571f, 0.02f);
		let labels = StringView[4]("1/30", "1/60", "1/144", "ragged");
		int index = 0;
		for (let steps in Span<float>[4](thirty, sixty, fast, ragged))
		{
			let trace = scope Trace();
			Play(steps, 1, trace);
			let most = Deviation(first, trace);
			let same = first.events == trace.events;
			Console.WriteLine(scope $"| {labels[index]} | {most:0.00000000} | {(same ? "same" : "differ")} |");
			Check(most < 0.0001f && same, scope $"{labels[index]} steps match within 0.1 mm with the same events");
			index++;
		}

		// The cooked rig and motion alone must pose exactly as the sources do.
		let cooked = scope $"{folder}/cooked";
		let assets = scope $"{cooked}/Assets";
		Directory.CreateDirectory(cooked).IgnoreError();
		Directory.CreateDirectory(assets).IgnoreError();
		let names = StringView[2]("character.trig2d", "character.tmotion2d");
		for (let name in names)
			Check(File.Copy(scope $"{folder}/{name}", scope $"{assets}/{name}") case .Ok, scope $"copy {name}");
		Check(Rig2D.CookFolder(cooked) == 0 && Motion2D.CookFolder(cooked) == 0, "cook the inputs");
		for (let name in names)
			Check(File.Delete(scope $"{assets}/{name}") case .Ok && File.Exists(scope $"{assets}/{name}c"), scope $"leave only {name}c");
		Assets.ProjectPath.Set(assets);
		SpriteAssets.Invalidate();
		let loaded = scope Trace();
		Play(reference, 1, loaded);
		Check(first.hash == loaded.hash && first.events == loaded.events, "cooked files alone give the same bits");
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();
		Console.WriteLine(scope $"D11a skin2d vertex hash {first.hash:X16} (compare across runs of one build)");
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d11a-skin2d-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		let project = scope String(Assets.ProjectPath);
		let deltaTime = Time.DeltaTime;
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();
		Check(Skin2DStage.WriteInputs(folder), "write the rigs and motions");
		Deformation();
		Cameras();
		Determinism(folder);
		Time.DeltaTime = deltaTime;
		Assets.ProjectPath.Set(project);
		SpriteAssets.Invalidate();
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"D11a skin2d {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
