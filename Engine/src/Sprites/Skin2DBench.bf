using System;
using System.IO;
using System.Collections;
using System.Diagnostics;

namespace Tallow;

/// D11a: generated rigs and a scene of them, shared by the skinning gate and the two benchmarks.
static class Skin2DStage
{
	public struct RigSize
	{
		public StringView name;
		public int bones, slots, rings, influences;

		public this(StringView name, int bones, int slots, int rings, int influences)
		{
			this.name = name;
			this.bones = bones;
			this.slots = slots;
			this.rings = rings;
			this.influences = influences;
		}
	}

	public static RigSize[3] Sizes => .(.("small", 5, 4, 4, 2), .("character", 24, 16, 12, 2), .("detailed", 64, 24, 40, 4));

	/// A rig of limbs four bones long around a root, one strip mesh per slot (`rings` pairs of vertices, each weighted
	/// to `influences` bones) and one two-bone IK constraint.
	public static void RigText(RigSize size, String text)
	{
		text.Append("trig2d 1 0\nppu 100\nbone \"b0\" \"\" 0 0 0 1 1 20\n");
		let world = scope List<Affine2>() { Affine2() };
		for (int i = 1; i < size.bones; i++)
		{
			let first = (i - 1) % 4 == 0;
			let parent = first ? 0 : i - 1;
			Rig2DTransform setup = .();
			setup.x = first ? 0 : 20;
			setup.rotation = first ? (i - 1) / 4 * 67 % 360 : 5;
			world.Add(world[parent].Multiply(Affine2.FromPose(setup)));
			text.AppendF("bone \"b{}\" \"b{}\" {} 0 {} 1 1 20\n", i, parent, setup.x, setup.rotation);
		}
		for (int i < size.slots)
			text.AppendF("slot \"s{}\" \"b{}\" \"m\"\n", i, 1 + i % (size.bones - 1));
		text.Append("skin \"default\"\n");
		for (int i < size.slots)
		{
			let bone = 1 + i % (size.bones - 1);
			text.AppendF("mesh \"s{}\" \"m\" \"\"\n", i);
			for (int ring < size.rings)
			{
				let along = (float)ring / (size.rings - 1);
				for (int side < 2)
				{
					let p = world[bone].Point(.(along * 40, side == 0 ? -4 : 4));
					text.AppendF("v {:0.####} {:0.####} {:0.####} {}", p.x, p.y, along, 1 - side);
					for (int k < size.influences)
						text.AppendF(" \"b{}\" {:0.####}", (bone + k) % size.bones, 1.0f / (k + 1));
					text.Append('\n');
				}
			}
			for (int ring < size.rings - 1)
			{
				let a = ring * 2;
				text.AppendF("tri {} {} {}\ntri {} {} {}\n", a, a + 2, a + 3, a, a + 3, a + 1);
			}
		}
		// The root is the one bone every size has that the constraint does not move.
		text.Append("ik \"ik\" target \"b0\" mix 0.5 bend 1 bones \"b1\" \"b2\"\n");
	}

	/// A one-second loop turning every bone, with three events.
	public static void MotionText(RigSize size, String text)
	{
		text.Append("tmotion2d 1 0\nloop loop\nlength 1\nbone \"b0\" position\nkey 0 0 0\nkey 0.5 6 10\nkey 1 0 0\n");
		for (int i = 1; i < size.bones; i++)
		{
			let rest = ((i - 1) % 4 == 0) ? (i - 1) / 4 * 67 % 360 : 5;
			text.AppendF("bone \"b{}\" rotation\nkey 0 {} bezier 0.4 0 0.6 1\nkey 0.5 {} \nkey 1 {}\n", i, rest, rest + 15 + i % 5 * 5, rest);
		}
		text.Append("event 0 \"start\" 0\nevent 0.25 \"quarter\" 1\nevent 0.5 \"half\" 2\n");
	}

	/// Writes `<name>.trig2d` and `<name>.tmotion2d` for every size into a folder.
	public static bool WriteInputs(StringView folder)
	{
		for (let size in Sizes)
		{
			let rig = scope String();
			RigText(size, rig);
			let motion = scope String();
			MotionText(size, motion);
			if (File.WriteAllText(scope $"{folder}/{size.name}.trig2d", rig) case .Err)
				return false;
			if (File.WriteAllText(scope $"{folder}/{size.name}.tmotion2d", motion) case .Err)
				return false;
		}
		return true;
	}

	/// A playing scene of `count` copies of one rig on a grid ten wide, and a camera that sees all of them.
	public class Stage
	{
		public Scene scene = new .() ~ delete _;
		public RenderView view = new .(11) ~ delete _;
		public List<GameObject> actors = new .() ~ delete _;
		public CameraData camera;
		public Frustum frustum;

		public this(StringView rig, int count, bool events = false)
		{
			for (int i < count)
			{
				let actor = scene.CreateGameObject("actor");
				actor.Transform.Position = .((i % 10) * 3.0f - 13.5f, (i / 10) * 1.6f - 7.2f, 0);
				actor.AddComponent<Skeleton2D>().rig = scope $"{rig}.trig2d";
				var animator = actor.AddComponent<Animator2D>();
				animator.clips = scope $"{rig}.tmotion2d";
				if (events)
					actor.AddComponent<Animator2DTest.Recorder>();
				actors.Add(actor);
			}
			Aim(0, 0, 17.8f, 10, out camera, out frustum);
			scene.StartPlay();
			Advance(0);
		}

		/// An orthographic camera at (x, y) seeing `halfWidth` by `halfHeight` metres each side.
		public static void Aim(float x, float y, float halfWidth, float halfHeight, out CameraData camera, out Frustum frustum)
		{
			camera = .();
			camera.view = Matrix4.LookAt(.(x, y, -10), .(x, y, 0), .(0, 1, 0));
			let homogeneous = Gfx.Initialized && Gfx.HomogeneousDepth;
			camera.projection = Matrix4.Ortho(-halfWidth, halfWidth, -halfHeight, halfHeight, 0.1f, 100, homogeneous);
			frustum = Frustum(camera.projection * camera.view, homogeneous);
		}

		public void Advance(float seconds)
		{
			Time.DeltaTime = seconds;
			scene.Update();
		}

		public bool Gather() => SpritePass.Gather(scene, camera, frustum, view);
	}
}

/// D11a measurements (`--skin2d-bench`, no window): what the CPU skinning path costs per frame, by stage, for one,
/// two and four cameras. `--skin2d-bench gpu` (Skin2DDrawBench.bf) compares it with a GPU skinning prototype.
static class Skin2DBench
{
	static double Us(int64 from) => (double)(Stopwatch.GetTimestamp() - from);

	public static int Run()
	{
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d11a-skin2d-bench-{}", Process.CurrentId);
		Directory.CreateDirectory(folder).IgnoreError();
		let project = scope String(Assets.ProjectPath);
		let deltaTime = Time.DeltaTime;
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();
		defer
		{
			Time.DeltaTime = deltaTime;
			Assets.ProjectPath.Set(project);
			SpriteAssets.Invalidate();
			Directory.DelTree(folder).IgnoreError();
		}
		if (!Skin2DStage.WriteInputs(folder))
		{
			Console.WriteLine("D11a skin2d-bench RESULT FAIL: could not write the rigs");
			return 1;
		}
#if DEBUG
		Console.WriteLine("skin2d-bench: Debug build (use Release for the recorded timings)");
#endif
		Console.WriteLine("Median milliseconds per frame. evaluate = sample, blend and solve every pose once, first straight after the");
		Console.WriteLine("animators update and then again with the data cached; skin = all attachments once; build = one camera's gather less");
		Console.WriteLine("the cached evaluate and skin (vertex expansion, sort, batch); upload = vertex bytes per camera.");
		Console.WriteLine("| rig | bones | skeletons | skinned vertices | drawn vertices | animator ms | first evaluate ms | evaluate ms | skin ms | build ms | 1 camera ms | 2 cameras ms | 4 cameras ms | upload KiB |");
		Console.WriteLine("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|");
		int failures = 0;
		for (let size in Skin2DStage.Sizes)
			for (let count in int[3](1, 20, 100))
			{
				let stage = scope Skin2DStage.Stage(size.name, count);
				let positions = scope List<Vector2>();
				let animate = scope List<double>(), evaluate = scope List<double>(), skin = scope List<double>();
				let cold = scope List<double>();
				let one = scope List<double>(), two = scope List<double>(), four = scope List<double>();
				let started = Stopwatch.GetTimestamp();
				// 10 warm frames, then at least 30 samples and as many as fit in two seconds (at most 300).
				for (int frame = 0; frame < 310 && (frame < 40 || Us(started) < 2000000); frame++)
				{
					var from = Stopwatch.GetTimestamp();
					stage.Advance(1.0f / 60);
					let animated = Us(from) / 1000;
					double[2] evaluated = default;
					for (int pass < 2)
					{
						from = Stopwatch.GetTimestamp();
						for (let actor in stage.actors)
							actor.GetComponent<Skeleton2D>().Evaluate();
						evaluated[pass] = Us(from) / 1000;
					}
					from = Stopwatch.GetTimestamp();
					for (let actor in stage.actors)
					{
						let state = actor.GetComponent<Skeleton2D>().Runtime;
						let rig = state.Rig;
						for (let slot in state.Pose.order)
						{
							let attachment = state.Attachment(rig, slot);
							if (attachment == null)
								continue;
							positions.Clear();
							state.Pose.Skin(attachment, positions);
						}
					}
					let skinned = Us(from) / 1000;
					double[3] gathered = default;
					for (int i < 3)
					{
						from = Stopwatch.GetTimestamp();
						for (int camera < 1 << i)
							stage.Gather();
						gathered[i] = Us(from) / 1000;
					}
					if (frame < 10)
						continue;
					animate.Add(animated);
					cold.Add(evaluated[0]);
					evaluate.Add(evaluated[1]);
					skin.Add(skinned);
					one.Add(gathered[0]);
					two.Add(gathered[1]);
					four.Add(gathered[2]);
				}
				if (SpritePass.GatheredCount != count * size.slots)
				{
					failures++;
					Console.WriteLine(scope $"FAIL: {size.name} x {count}: {SpritePass.GatheredCount} draws gathered");
				}
				let e = VectorBench.Median(evaluate), s = VectorBench.Median(skin), g = VectorBench.Median(one);
				Console.WriteLine(scope $"| {size.name} | {size.bones} | {count} | {size.slots * size.rings * 2 * count} | {SpritePass.VertexCount} | {VectorBench.Median(animate):0.000} | {VectorBench.Median(cold):0.000} | {e:0.000} | {s:0.000} | {Math.Max(g - e - s, 0):0.000} | {g:0.000} | {VectorBench.Median(two):0.000} | {VectorBench.Median(four):0.000} | {SpritePass.VertexCount * sizeof(SpriteVertex) / 1024} |");
			}
		Console.WriteLine(scope $"D11a skin2d-bench RESULT {(failures == 0 ? "PASS" : "FAIL")}");
		return failures == 0 ? 0 : 1;
	}
}
