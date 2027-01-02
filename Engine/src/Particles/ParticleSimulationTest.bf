using System;
using System.Collections;
using System.Diagnostics;

namespace Tallow;

/// --particle-sim-test: particles are made when and where they should be, the same each time, and stay finite.
static class ParticleSimulationTest
{
	public static int32 Run()
	{
		int failed = 0;
		void Check(bool good, StringView what)
		{
			if (good)
				return;
			failed++;
			Console.WriteLine(scope $"FAIL: {what}");
		}

		ParticleEmitter Add(ParticleEffect effect, StringView name)
		{
			let emitter = new ParticleEmitter();
			emitter.name.Set(name);
			effect.emitters.Add(emitter);
			return emitter;
		}

		void Run(ParticleSimulation sim, float seconds, float dt, Scene scene = null)
		{
			for (int i < (int)Math.Round(seconds / dt))
				sim.Update(scene, .Identity, dt);
		}

		// Every particle finite, and every living one's trail its own and starting where it should.
		bool Sound(ParticleSimulation sim)
		{
			for (let state in sim.emitters)
			{
				let used = scope HashSet<int32>();
				for (let p in state.particles)
				{
					if (!(p.position.LengthSquared < 1e30f) || !(p.velocity.LengthSquared < 1e30f))
						return false;
					if (!state.emitter.trailOn)
						continue;
					if (p.trail < 0 || p.trail >= state.trails.Count || !used.Add(p.trail))
						return false;
					let points = state.trails[p.trail].points;
					if (points.IsEmpty || Vector3.Distance(points.Back.position, p.position) > 3)
						return false;
				}
				if (state.emitter.trailOn && used.Count + state.freeTrails.Count != state.trails.Count)
					return false;
			}
			let bounds = sim.WorldBounds;
			return bounds.min.x.IsFinite && bounds.max.x.IsFinite;
		}

		{
			let effect = scope ParticleEffect();
			let e = Add(effect, "a");
			e.forcesOn = true;
			e.turbulence = 2;
			e.turnOn = true;
			let a = scope ParticleSimulation(), b = scope ParticleSimulation(), c = scope ParticleSimulation();
			a.Play(effect, 7);
			b.Play(effect, 7);
			c.Play(effect, 8);
			Run(a, 2, 0.02f);
			Run(b, 2, 0.02f);
			Run(c, 2, 0.02f);
			bool same = a.AliveCount == b.AliveCount && a.AliveCount > 0;
			for (int i = 0; same && i < a.AliveCount; i++)
				same = a.emitters[0].particles[i].position == b.emitters[0].particles[i].position;
			Check(same, "same seed, same particles");
			Check(a.emitters[0].particles[0].position != c.emitters[0].particles[0].position, "another seed, other particles");
			effect.revision++;
			a.Update(null, .Identity, 0.02f);
			Check(a.Time < 0.03f, "read again starts over");
			a.Play(null, 0);
			a.Update(null, .Identity, 0.02f);
			Check(a.Finished && a.AliveCount == 0, "no effect");
		}

		{
			let effect = scope ParticleEffect();
			let e = Add(effect, "bursts");
			e.rate = 0;
			e.duration = 1;
			e.lifetime = .(100);
			e.bursts.Add(.() { time = 0, count = 3, repeats = 1, interval = 0.1f });
			e.bursts.Add(.() { time = 0.45f, count = 10, repeats = 3, interval = 0.2f });
			for (let dt in float[?](0.007f, 0.033f, 0.1f))
			{
				let sim = scope ParticleSimulation();
				sim.Play(effect, 1);
				for (int i = 0; sim.Time < 2.9f; i++)
					sim.Update(null, .Identity, dt);
				// Rounds at 0, 1 and 2; the third burst of each is at 0.85.
				Check(sim.AliveCount == 99, scope $"bursts at dt {dt}: {sim.AliveCount}");
			}
			e.looping = false;
			e.lifetime = .(0.5f);
			let once = scope ParticleSimulation();
			once.Play(effect, 1);
			Check(!once.Finished, "not finished at the start");
			Run(once, 2, 0.05f);
			Check(once.Finished && once.AliveCount == 0, "one round finishes");
			e.looping = true;
			once.PlayOnce = true;
			once.Play(effect, 1);
			Run(once, 0.2f, 0.05f);
			Check(once.AliveCount == 3 && !once.Finished, "once: the first round plays");
			Run(once, 2, 0.05f);
			Check(once.Finished && once.AliveCount == 0, "once: a looping emitter finishes");
		}

		{
			let effect = scope ParticleEffect();
			let e = Add(effect, "rate");
			e.rate = 33;
			e.lifetime = .(100);
			e.delay = 1;
			let sim = scope ParticleSimulation();
			sim.Play(effect, 1);
			Run(sim, 11, 0.013f);
			let expected = (sim.Time - 1) * 33;
			Check(Math.Abs(sim.AliveCount - expected) <= 2, scope $"rate: {sim.AliveCount} of {expected}");
			e.maxParticles = 50;
			sim.Play(effect, 1);
			Run(sim, 5, 0.05f);
			Check(sim.AliveCount == 50, "most at once");
			sim.Stop();
			Run(sim, 1, 0.05f);
			Check(sim.AliveCount == 50 && !sim.Finished, "stopped ones live on");
			e.lifetime = .(0.2f);
			sim.Play(effect, 1);
			Run(sim, 2, 0.05f);
			sim.Stop();
			Run(sim, 1, 0.05f);
			Check(sim.AliveCount == 0 && sim.Finished, "stop");
		}

		for (let world in bool[?](true, false))
		{
			let effect = scope ParticleEffect();
			let e = Add(effect, "space");
			e.worldSpace = world;
			e.shape = .Point;
			e.speed = .(0);
			e.rate = 100;
			e.lifetime = .(100);
			let sim = scope ParticleSimulation();
			sim.Play(effect, 1);
			for (int i = 1; i <= 20; i++)
				sim.Update(null, Matrix4.Translate(.(i, 0, 0)), 0.05f);
			var hull = Bounds.Empty;
			for (let p in sim.emitters[0].particles)
				hull.Encapsulate(p.position);
			if (world)
				Check(hull.min.x < 1.5f && hull.max.x > 19.5f, "world particles stay behind, spread along the way");
			else
				Check(hull.min.x == 0 && hull.max.x == 0 && sim.WorldBounds.Center.x == 20, "local particles move with it");
		}

		for (let shape in ParticleShape[?](.Point, .Sphere, .Hemisphere, .Cone, .Box, .Circle))
		{
			for (let surface in bool[?](false, true))
			{
				let effect = scope ParticleEffect();
				let e = Add(effect, "shape");
				e.shape = shape;
				e.fromSurface = surface;
				e.shapeRadius = 2;
				e.shapeSize = .(2, 4, 6);
				e.shapeAngle = 30;
				e.speed = .(1);
				e.rate = 0;
				e.lifetime = .(10);
				e.bursts.Add(.() { count = 500, repeats = 1 });
				let sim = scope ParticleSimulation();
				sim.Play(effect, 3);
				sim.Update(null, .Identity, 0.001f);
				bool good = sim.AliveCount == 500;
				for (let p in sim.emitters[0].particles)
				{
					let direction = p.velocity;
					let at = p.position - direction * p.age;
					good &= Math.Abs(direction.Length - 1) < 0.001f;
					switch (shape)
					{
					case .Point: good &= at.Length < 0.001f;
					case .Sphere, .Hemisphere: good &= at.Length < 2.001f && (!surface || at.Length > 1.999f);
					case .Cone, .Circle: good &= at.Length < 2.001f && Math.Abs(at.y) < 0.001f && (!surface || at.Length > 1.999f);
					case .Box:
						let a = Vector3.Abs(at);
						good &= a.x < 1.001f && a.y < 2.001f && a.z < 3.001f && (!surface || a.x > 0.999f || a.y > 1.999f || a.z > 2.999f);
					}
					if (shape == .Hemisphere)
						good &= direction.y >= 0;
					if (shape == .Cone)
						good &= direction.y >= 0.865f;
				}
				Check(good, scope $"shape {(int32)shape} surface {surface}");
			}
		}

		for (let parentFirst in bool[?](true, false))
		{
			let effect = scope ParticleEffect();
			let child = parentFirst ? null : Add(effect, "sparks");
			let parent = Add(effect, "rocket");
			let sparks = child ?? Add(effect, "sparks");
			parent.rate = 0;
			parent.bursts.Add(.() { count = 4, repeats = 1 });
			parent.lifetime = .(0.2f);
			parent.looping = false;
			sparks.triggerOn = true;
			sparks.triggerEmitter.Set("rocket");
			sparks.triggerCount = 5;
			sparks.lifetime = .(10);
			let sim = scope ParticleSimulation();
			sim.Play(effect, 1);
			Run(sim, 0.5f, 0.05f);
			Check(sim.AliveCount == 20, scope $"on death, parent first {parentFirst}: {sim.AliveCount}");
		}

		{
			// A chain that multiplies a thousandfold each step, last first, and two that start each other.
			let effect = scope ParticleEffect();
			let c = Add(effect, "c"), b = Add(effect, "b"), a = Add(effect, "a");
			for (let e in ParticleEmitter[?](b, c))
			{
				e.triggerOn = true;
				e.trigger = .Birth;
				e.triggerCount = 1000;
				e.maxParticles = ParticleEmitter.MaxParticles;
				e.lifetime = .(10);
			}
			b.triggerEmitter.Set("a");
			c.triggerEmitter.Set("b");
			a.rate = 0;
			a.bursts.Add(.() { count = 100, repeats = 1 });
			let sim = scope ParticleSimulation();
			sim.Play(effect, 1);
			Run(sim, 0.05f, 0.05f);
			Check(sim.AliveCount == 100 + 2 * ParticleEmitter.MaxOnCpu, scope $"a chain is capped: {sim.AliveCount}");
			a.triggerOn = true;
			a.trigger = .Birth;
			a.triggerEmitter.Set("c");
			sim.Play(effect, 1);
			Run(sim, 0.2f, 0.05f);
			Check(sim.AliveCount == 0 && sim.Finished, "a ring has nothing to start it");
		}

		{
			let effect = scope ParticleEffect();
			let e = Add(effect, "trails");
			e.trailOn = true;
			e.rate = 400;
			e.lifetime = .(0.05f, 1);
			let sim = scope ParticleSimulation();
			sim.Play(effect, 5);
			bool good = true;
			for (int i < 200)
			{
				sim.Update(null, .Identity, 0.02f);
				good &= Sound(sim);
			}
			Check(good && sim.emitters[0].trails.Count <= 500, "trails stay with their particles and are used again");
		}

		{
			let effect = scope ParticleEffect();
			let e = Add(effect, "extreme");
			e.forcesOn = true;
			e.gravity = .(1e6f, -1e6f, 0);
			e.drag = 1e6f;
			e.wind = 10;
			e.turbulence = 1e6f;
			e.turbulenceSize = 0;
			e.swirl = 1000;
			e.pull = -1000;
			e.shapeRadius = 0;
			e.speed = .(-1000, 1000);
			e.speedOn = true;
			e.sizeOn = true;
			e.collisionOn = true;
			e.trailOn = true;
			e.duration = 0;
			e.rate = 200000;
			e.maxParticles = 200;
			for (let world in bool[?](true, false))
			{
				e.worldSpace = world;
				let sim = scope ParticleSimulation();
				sim.Play(effect, 1);
				sim.Update(null, default, 1000);
				sim.Update(null, default, float.NaN);
				sim.Update(null, .Identity, 0.1f);
				sim.Update(null, Matrix4.Scale(.(0, 5, 1)), 0.1f);
				bool finite = true;
				for (let p in sim.emitters[0].particles)
					finite &= p.position.LengthSquared < 1e30f && p.velocity.LengthSquared < 1e30f;
				Check(finite && sim.WorldBounds.max.y.IsFinite, "extreme settings stay finite");
			}
		}

		{
			let scene = scope Scene();
			let floor = scene.CreateGameObject("Floor");
			floor.AddComponent<BoxCollider>().size = .(50, 1, 50);
			floor.Transform.Position = .(0, -0.5f, 0);
			scene.StartPlay();
			scene.FixedUpdate();
			let effect = scope ParticleEffect();
			let e = Add(effect, "rain");
			e.shape = .Box;
			e.shapeSize = .(4, 0, 4);
			e.offset = .(0, 2, 0);
			e.speed = .(-5);
			e.rate = 100;
			e.lifetime = .(3);
			e.collisionOn = true;
			let sim = scope ParticleSimulation();
			sim.Play(effect, 1);
			Run(sim, 2, 0.02f, scene);
			bool above = sim.AliveCount > 0;
			for (let p in sim.emitters[0].particles)
				above &= p.position.y > -0.05f;
			Check(above, "particles stay on the floor");
		}

		{
			let effect = scope ParticleEffect();
			let e = Add(effect, "many");
			e.rate = 0;
			e.lifetime = .(100);
			e.maxParticles = 20000;
			e.bursts.Add(.() { count = 20000, repeats = 1 });
			e.forcesOn = true;
			e.turbulence = 1;
			e.drag = 0.5f;
			let sim = scope ParticleSimulation();
			sim.Play(effect, 1);
			sim.Update(null, .Identity, 0.016f);
			let watch = scope Stopwatch(true);
			for (int i < 10)
				sim.Update(null, .Identity, 0.016f);
			// Not checked: this build is not optimised.
			Console.WriteLine(scope $"20000 particles: {watch.Elapsed.TotalMilliseconds / 10:0.00} ms a step");
		}

		Console.WriteLine(failed == 0 ? "PASS: particle simulation" : scope $"{failed} particle simulation checks failed");
		return failed == 0 ? 0 : 1;
	}
}
