using System;
using System.Collections;

namespace Tallow;

/// --particle-effect-test: effects read back as they were written, and a damaged file gives no value out of range.
static class ParticleEffectTest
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

		let effect = scope ParticleEffect();
		let fire = new ParticleEmitter();
		effect.emitters.Add(fire);
		fire.name.Set("Big flames");
		fire.rate = 33.5f;
		fire.blend = .Glow;
		fire.gravity = .(0, 2, 0.25f);
		fire.size = .(0.1f, 0.9f);
		fire.bursts.Add(.() { time = 0.5f, count = 12, repeats = 3, interval = 0.25f });
		let sparks = new ParticleEmitter();
		effect.emitters.Add(sparks);
		sparks.enabled = false;
		sparks.triggerOn = true;
		sparks.triggerEmitter.Set("Big flames");

		let first = effect.Write(.. scope .());
		let read = scope ParticleEffect();
		Check(read.Read(first), "reads its own file");
		Check(read.Write(.. scope .()) == first, "writes back the same file");
		Check(read.emitters.Count == 2 && read.emitters[0].name == "Big flames" && !read.emitters[1].enabled, "emitters");
		Check(read.emitters[0].blend == .Glow && read.emitters[0].bursts.Count == 1 && read.emitters[0].bursts[0].repeats == 3, "settings");
		Check(!read.emitters[1].StartsItself && read.Find("Big flames") == read.emitters[0], "triggers");

		Check(!read.Read("something else\n") && read.emitters.Count == 2, "another file changes nothing");
		Check(read.Read("tallow-particles 1\nemitter 1 Bad\nrate nan\nmax -5\nlifetime 9 2\nshape Nonsense\nsizeOverLife 1 2 0 inf\nunknown 1\nbursts 1 2\n"), "reads a damaged file");
		let bad = read.emitters[0];
		Check(bad.rate >= 0 && bad.maxParticles == 1 && bad.lifetime.max >= bad.lifetime.min && bad.shape == .Cone, "values in range");
		Check(bad.sizeOverLife.keys[0].time == 0 && bad.sizeOverLife.Evaluate(0.5f).IsFinite && bad.bursts.IsEmpty, "curve sorted and finite");

		let curve = scope ParticleCurve(.(0, 0), .(1, 10));
		Check(curve.Evaluate(-1) == 0 && curve.Evaluate(2) == 10 && Math.Abs(curve.Evaluate(0.5f) - 5) < 0.001f, "curve values");
		let gradient = scope ParticleGradient(.(0, .(0, 0, 0, 0)), .(1, .(1, 1, 1, 1)));
		Check(Math.Abs(gradient.Evaluate(0.25f).a - 0.25f) < 0.001f, "gradient values");

		Console.WriteLine(failed == 0 ? "PASS: particle effects" : scope $"{failed} particle effect checks failed");
		return failed == 0 ? 0 : 1;
	}
}
