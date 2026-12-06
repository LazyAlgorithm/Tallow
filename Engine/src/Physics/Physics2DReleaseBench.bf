#if BF_PLATFORM_LINUX
using System;
using System.Collections;
using System.Diagnostics;
using System.IO;
using Stampede2D.Globals;

namespace Tallow;

/// Linux release measurements of the two real worlds through the same Tallow API.
static class Physics2DReleaseBench
{
	const float Dt = 1.0f / 60;
	const int Warmup = 240, Samples = 240, Grid = 16;
	enum Workload { SleepingPile, DenseContacts, SmallIslands, Raycasts, CompoundJoints }

	[CLink] static extern void* dlsym(void* handle, char8* name);
	[CLink] static extern int32 tn_physics2d_benchmark_budget(void* world, uint32 velocity, uint32 stabilization);
	static function void() sStart;
	static function uint64() sStop;

	static PhysicsBodyDesc2D Box(float x, float y, bool moving, float hx = 0.5f, float hy = 0.5f)
		=> .() { pose = .() { position = .(x, y) }, motion = moving ? .Dynamic : .Static, halfExtents = .(hx, hy) };

	static uint32 Add(PhysicsWorld2D world, List<uint32> bodies, PhysicsBodyDesc2D desc, bool sleep)
	{
		let body = world.CreateConfiguredBody(desc, default, .() { allowSleep = sleep ? 1 : 0 }, 0);
		if (body != 0 && desc.motion == .Dynamic)
			bodies.Add(body);
		return body;
	}

	static bool Populate(PhysicsWorld2D world, List<uint32> bodies, Workload workload)
	{
		if (Add(world, bodies, Box(38, -0.5f, false, 40), true) == 0)
			return false;
		for (int i < Grid * Grid)
		{
			let x = i % Grid;
			let y = i / Grid;
			switch (workload)
			{
			case .SleepingPile, .DenseContacts:
				let sleep = workload == .SleepingPile;
				if (Add(world, bodies, Box(x * 1.02f, y + 0.5f, true), sleep) == 0)
					return false;
			case .SmallIslands:
				if (Add(world, bodies, Box(x * 4, y * 4 - 0.5f, false, 1), true) == 0 ||
					Add(world, bodies, Box(x * 4, y * 4 + 0.5f, true), false) == 0)
					return false;
			case .Raycasts:
				if (Add(world, bodies, Box(x * 4, y * 4 + 0.5f, false), true) == 0)
					return false;
			case .CompoundJoints:
				let at = x * 4.0f;
				let high = y * 4.0f + 2;
				let a = Add(world, bodies, Box(at, high, false, 0.4f, 0.4f), true);
				let b = Add(world, bodies, Box(at, high - 1, true, 0.4f, 0.4f), false);
				if (a == 0 || b == 0 || world.AddCollider(b, Box(0, 0, true, 0.25f, 0.2f), .(0.5f, 0), .(), 0) < 0 ||
					world.CreateJoint(a, b, .Hinge, .(0, -0.5f), .(0, 0.5f), 0, 0, 0, false) == 0)
					return false;
			}
		}
		return true;
	}

	static bool Tick(PhysicsWorld2D world, Workload workload)
	{
		if (workload != .Raycasts)
			return world.Step(Dt);
		for (int i < 512)
		{
			if (!world.RaycastHit(.((i % Grid) * 4, 64), .(0, -1), 70, uint32.MaxValue, 0, false, ?))
				return false;
		}
		return true;
	}

	static bool Measure(PhysicsBackend2D provider, Workload workload, bool matchBudget)
	{
		let world = provider.CreateWorld2D();
		if (world == null)
			return false;
		defer delete world;
		if (matchBudget && world is Rapier2DPhysicsWorld)
		{
			let rapier = (Rapier2DPhysicsWorld)world;
			if (tn_physics2d_benchmark_budget(rapier.[Friend]mWorld, PhysicsSettings.VelocityIterations,
				PhysicsSettings.PositionIterations) != 1)
				return false;
		}
		let bodies = scope List<uint32>();
		if (!Populate(world, bodies, workload) || !world.SetGravity(.(0, -9.81f)) || !world.Step(Dt))
			return false;
		if (workload == .SleepingPile)
		{
			// Compare an established sleeping workload with the same number of sleepers.
			for (let body in bodies)
				if (!world.SleepOperation(body, 0))
					return false;
		}
		for (int i < Warmup)
			if (!Tick(world, workload))
				return false;
		let samples = scope List<int64>(Samples);
		for (int i < Samples)
		{
			let start = Stopwatch.GetTimestamp();
			if (!Tick(world, workload))
				return false;
			samples.Add(Stopwatch.GetTimestamp() - start);
		}
		samples.Sort();
		int asleep = 0;
		for (let body in bodies)
			if (world.SleepOperation(body, 2))
				asleep++;
		if (workload == .SleepingPile && asleep != bodies.Count)
			return false;
		sStart();
		bool ok = true;
		for (int i < Samples)
			ok &= Tick(world, workload);
		let allocations = sStop();
		Console.WriteLine(scope $"{workload} p50_us={samples[Samples / 2 - 1]} p95_us={samples[(Samples * 95 + 99) / 100 - 1]} heap_calls={allocations} samples={Samples} asleep={asleep}");
		return ok;
	}

	static int64 Lookup(Stampede2DPhysicsWorld world, List<uint32> tokens, List<Stampede2D.Bodies.BodyId> raw, bool throughAdapter)
	{
		let start = Stopwatch.GetTimestamp();
		for (int pass < 8)
		{
			for (int i < tokens.Count)
			{
				let index = (i * 191) % tokens.Count;
				if (throughAdapter)
				{
					if (!world.GetPose(tokens[index], ?))
						return -1;
				}
				else if (!world.[Friend]mWorld.TryGetPosition(raw[index], ?) || !world.[Friend]mWorld.TryGetRotation(raw[index], ?))
					return -1;
			}
		}
		return Stopwatch.GetTimestamp() - start;
	}

	static bool TokenMap(Stampede2DPhysicsWorld world)
	{
		const int Count = 50000;
		let tokens = scope List<uint32>(Count);
		let raw = scope List<Stampede2D.Bodies.BodyId>(Count);
		for (int i < Count)
		{
			let token = world.CreateBody(Box(i % 250, i / 250, false));
			if (token == 0)
				return false;
			tokens.Add(token);
			raw.Add(world.[Friend]Find(token).id);
		}
		for (int pass < 3)
		{
			let adapter = Lookup(world, tokens, raw, true);
			let direct = Lookup(world, tokens, raw, false);
			if (adapter < 0 || direct < 0)
				return false;
			Console.WriteLine(scope $"token_map bodies={Count} lookups={Count * 8} adapter_us={adapter} raw_us={direct}");
		}
		return true;
	}

	static bool ProcessStats(int cycle, out int threads)
	{
		threads = 0;
		let status = scope String();
		if (File.ReadAllText("/proc/self/status", status) case .Err)
			return false;
		for (let line in status.Split('\n'))
		{
			if (line.StartsWith("VmRSS:"))
				Console.WriteLine(scope $"play_stop={cycle} {line}");
			if (line.StartsWith("Threads:"))
			{
				var value = line.Substring(8);
				value.Trim();
				if (int.Parse(value) case .Ok(let count))
					threads = count;
			}
		}
		Console.WriteLine(scope $"play_stop={cycle} threads={threads}");
		return threads > 0;
	}

	static bool PlayStop(PhysicsBackend2D provider)
	{
		let scene = scope Scene();
		int baseline = 0;
		uint32 prior = 0;
		for (int cycle < 101)
		{
			scene.StartPlay();
			let world = scene.Physics2D;
			if (world == null || world.BackendProvider != provider)
				return false;
			let bodies = scope List<uint32>();
			if (!Populate(world, bodies, .CompoundJoints))
				return false;
			var invalid = Box(0, 0, true);
			invalid.halfExtents.x = float.NaN;
			for (int retry < 64)
				if (world.CreateConfiguredBody(invalid, default, .(), 0) != 0)
					return false;
			if ((prior != 0 && world.GetPose(prior, ?)) || !world.Step(Dt))
				return false;
			prior = bodies[0];
			scene.StopPlay();
			if (scene.Physics2D != null)
				return false;
			if (cycle % 10 == 0)
			{
				if (!ProcessStats(cycle, let threads))
					return false;
				if (cycle == 0)
					baseline = threads;
				else if (threads != baseline)
					return false;
			}
		}
		return true;
	}

	public static int Run(PhysicsBackend2D provider, bool matchBudget)
	{
		sStart = (function void())dlsym(null, "tallow_release_alloc_start");
		sStop = (function uint64())dlsym(null, "tallow_release_alloc_stop");
		if (provider == null || sStart == null || sStop == null)
		{
			Console.WriteLine("FAIL: specify an available 2D provider and preload the release allocation counter");
			return 1;
		}
		StringView budget = matchBudget ? scope $"one-substep, {PhysicsSettings.VelocityIterations} velocity/PGS and {PhysicsSettings.PositionIterations} position/stabilization" : "production defaults";
		Console.WriteLine(scope $"provider={provider.Id} dt={Dt} solver={budget}");
		for (let workload in Workload[5](.SleepingPile, .DenseContacts, .SmallIslands, .Raycasts, .CompoundJoints))
			if (!Measure(provider, workload, matchBudget))
			{
				Console.WriteLine(scope $"FAIL: {workload}");
				return 1;
			}
		let world = provider.CreateWorld2D();
		let mapPassed = world != null && (!(world is Stampede2DPhysicsWorld) || TokenMap((Stampede2DPhysicsWorld)world));
		delete world;
		if (!mapPassed || !PlayStop(provider))
		{
			Console.WriteLine("FAIL: token lookup or play/stop");
			return 1;
		}
		Console.WriteLine("release benchmark RESULT PASS");
		return 0;
	}
}
#endif
