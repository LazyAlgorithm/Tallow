using System;
using System.Collections;
using System.Diagnostics;
using Stampede2D.Threading;

namespace Tallow;

/// Runs Stampede2D's parallel stages on Tallow's `Jobs` workers instead of a second thread pool.
class Stampede2DJobExecutor : IJobExecutor
{
	/// The same split as Stampede's own pool: this many items per claim, and a range of one claim stays inline.
	const int Chunk = 16;

	int32 mThreads;

	public this(int32 threads)
	{
		mThreads = threads;
	}

	public int32 ThreadCount => Math.Min(mThreads, Jobs.ThreadCount);

	public void DispatchRange(int32 start, int32 count, RangeBodyFunc body, void* context)
	{
		Jobs.For(count, scope (index) => body(context, start + (int32)index), Chunk, Chunk + 1, mThreads);
	}
}

extension Stampede2DPhysicsWorld
{
	/// `--physics2d-threads N` for this process; -1 follows ProjectConfig.Physics2DThreads. Read when a world is created.
	public static int32 ThreadsOverride = -1;

	/// `--stampede2d-jobs-test`: the setting, item coverage and thread cap, state parity with serial, and step times.
	public static class JobsTest
	{
		const float Dt = 1.0f / 60;
		const int Warmup = 120, Samples = 600;

		const int32 TestThreads = 4;
		static int32 sOverCap;

		static void Mark(void* context, int32 index)
		{
			System.Threading.Interlocked.Increment(ref ((int32*)context)[index]);
			if (Jobs.ThreadIndex >= TestThreads)
				System.Threading.Interlocked.Increment(ref sOverCap);
		}

		/// Off by default, clamped, and kept through a write and a read of ProjectConfig.
		static bool Setting()
		{
			let before = ProjectConfig.Write(.. scope .());
			defer ProjectConfig.Parse(before);
			ProjectConfig.Reset();
			bool ok = ProjectConfig.Physics2DThreads == 0;
			ProjectConfig.SetPhysics2DThreads(1);
			ok &= ProjectConfig.Physics2DThreads == 0;
			ProjectConfig.SetPhysics2DThreads(99);
			ok &= ProjectConfig.Physics2DThreads == ProjectConfig.MaxPhysics2DThreads;
			ProjectConfig.SetPhysics2DThreads(6);
			ok &= ProjectConfig.Physics2DSolver == .Standard && !ProjectConfig.Write(.. scope .()).Contains("physics2dsolver");
			ProjectConfig.SetPhysics2DSolver(.Balanced);
			let text = ProjectConfig.Write(.. scope .());
			ProjectConfig.Reset();
			ProjectConfig.Parse(text);
			ok &= ProjectConfig.Physics2DSolver == .Balanced;
			ok &= ProjectConfig.Physics2DThreads == 6;
			ProjectConfig.Parse("physics2dsolver nonsense\n");
			ok &= ProjectConfig.Physics2DSolver == .Standard;
			for (let profile in Enum.GetValues<Physics2DSolver>())
				ok &= Stampede2DPhysicsWorld.Solver(profile).IsValid;
			ok &= Stampede2DPhysicsWorld.Solver(.Fast).subSteps == 2 && Stampede2DPhysicsWorld.Solver(.Fast).positionIterations == 1;
			return ok;
		}

		static bool RunsOnce()
		{
			int32[1000] hits = default;
			for (let count in int32[?](1, 16, 17, 33, 900))
			{
				hits = default;
				scope Stampede2DJobExecutor(TestThreads).DispatchRange(7, count, => Mark, &hits);
				for (int i < hits.Count)
					if (hits[i] != ((i >= 7 && i < 7 + count) ? 1 : 0))
						return false;
			}
			return sOverCap == 0;
		}

		/// A walled pile of `count` awake unit boxes. Returns the state hash after the timed steps, 0 on failure.
		static uint64 Pile(PhysicsBackend2D provider, int count, int32 threads, out double p50, out double p99)
		{
			p50 = p99 = 0;
			ThreadsOverride = threads;
			let world = Stampede2DPhysicsBackend.NewWorld(provider);
			if (world == null)
				return 0;
			defer delete world;
			let columns = (int)Math.Sqrt((double)count) * 2;
			bool Add(float x, float y, float hx, float hy, bool moving)
			{
				PhysicsBodyDesc2D desc = .() { pose = .() { position = .(x, y) }, motion = moving ? .Dynamic : .Static, halfExtents = .(hx, hy) };
				return world.CreateConfiguredBody(desc, default, .() { allowSleep = 0 }, 0) != 0;
			}
			bool ok = Add(columns * 0.55f, -1, columns * 0.55f + 2, 1, false) &&
				Add(-1.5f, 100, 1, 100, false) && Add(columns * 1.1f + 0.5f, 100, 1, 100, false);
			for (int i < count)
				ok &= Add((i % columns) * 1.1f + ((i / columns) % 2) * 0.05f, (i / columns) * 1.05f + 0.5f, 0.5f, 0.5f, true);
			for (int i < Warmup)
				ok &= world.Step(Dt);
			let samples = scope List<int64>(Samples);
			for (int i < Samples)
			{
				let start = Stopwatch.GetTimestamp();
				ok &= world.Step(Dt);
				samples.Add(Stopwatch.GetTimestamp() - start);
			}
			samples.Sort();
			// Stopwatch timestamps are microseconds.
			p50 = samples[Samples / 2] / 1000.0;
			p99 = samples[Samples * 99 / 100] / 1000.0;
			return ok ? world.[Friend]mWorld.ComputeStateHash() : 0;
		}

		public static int Run()
		{
			let provider = PhysicsBackends.Find("Stampede2D", .Two) as PhysicsBackend2D;
			if (provider == null || !Setting() || !RunsOnce())
			{
				Console.WriteLine("FAIL: provider, thread setting, item coverage or thread cap");
				return 1;
			}
			let previous = ThreadsOverride;
			defer { ThreadsOverride = previous; }
			let threads = previous >= 2 ? previous : 8;
			Console.WriteLine(scope $"threads={Math.Min(threads, Jobs.ThreadCount)} of {Jobs.ThreadCount} job threads");
			bool passed = true;
			for (let count in int[?](100, 250, 500, 1000, 2000, 5000))
			{
				let serial = Pile(provider, count, 0, let serial50, let serial99);
				let jobs = Pile(provider, count, threads, let jobs50, let jobs99);
				let same = serial != 0 && serial == jobs;
				passed &= same;
				Console.WriteLine(scope $"boxes={count} serial_ms p50={serial50:F3} p99={serial99:F3} jobs_ms p50={jobs50:F3} p99={jobs99:F3} same_state={same}");
			}
			Console.WriteLine(passed ? "stampede2d jobs RESULT PASS" : "stampede2d jobs RESULT FAIL");
			return passed ? 0 : 1;
		}
	}
}
