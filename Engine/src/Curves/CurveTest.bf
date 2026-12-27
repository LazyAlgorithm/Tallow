using System;
using System.Collections;

namespace Tallow;

/// `--curve-test`: curves, meshes along them and the Curve Path component, with no window.
static class CurveTest
{
	static int sFailed;

	static void Check(bool ok, StringView what)
	{
		if (!ok)
			sFailed++;
		Console.WriteLine(scope $"{ok ? "ok  " : "FAIL"} {what}");
	}

	public static int Run()
	{
		sFailed = 0;
		let samples = scope List<CurveSample>();
		CurveMath.Sample(CurvePoint[2](.(.(0, 0, 0)), .(.(0, 0, 10))), false, true, 1, samples);
		Check(samples.Count == 11 && Math.Abs(samples.Back.distance - 10) < 1e-3f, "two points: a straight line, a sample a metre");
		Check((samples[3].Right - Vector3(1, 0, 0)).Length < 1e-4f, "right is to the right of going forward");

		// A circle from four points: automatic bends come close to it, evenly all round.
		CurvePoint[4] ring = .(.(.(10, 0, 0)), .(.(0, 0, 10)), .(.(-10, 0, 0)), .(.(0, 0, -10)));
		CurveMath.Sample(ring, true, true, 0.25f, samples);
		float low = 99, high = 0;
		for (let s in samples)
		{
			low = Math.Min(low, s.position.Length);
			high = Math.Max(high, s.position.Length);
		}
		Check(low > 9 && high < 10.4f && Math.Abs(samples.Back.distance - Mathf.PI * 20) < 3, scope $"a closed curve through four points is nearly a circle ({low:0.00} to {high:0.00}, {samples.Back.distance:0.0} m round)");
		Check((samples[0].position - samples.Back.position).Length < 1e-4f && (samples[0].forward - samples.Back.forward).Length < 1e-4f, "it meets itself, going the same way");
		let total = samples.Back.distance;
		Check((CurveMath.At(samples, true, total * 1.25f).position - CurveMath.At(samples, true, total * 0.25f).position).Length < 0.01f, "a loop goes round again");
		bool even = true;
		for (int i < 40)
		{
			let step = (CurveMath.At(samples, true, (i + 1) * 0.5f).position - CurveMath.At(samples, true, i * 0.5f).position).Length;
			even &= Math.Abs(step - 0.5f) < 0.01f;
		}
		Check(even, "equal distances are equal steps");
		let near = CurveMath.At(samples, true, CurveMath.Nearest(samples, .(20, 5, 20)));
		Check((near.position.Normalized - Vector3(1, 0, 1).Normalized).Length < 0.02f, "the nearest place");

		CurveMath.Sample(CurvePoint[5](.(.(0, 1, 0)), .(.(0, 1, 20)), .(.(5, 6, 40)), .(.(5, 9, 45)), .(.(5, 9, 80))), false, true, 0.25f, samples);
		low = 99;
		high = -99;
		float turn = 1;
		for (int i < samples.Count)
		{
			low = Math.Min(low, samples[i].position.y);
			high = Math.Max(high, samples[i].position.y);
			if (i > 0)
				turn = Math.Min(turn, Vector3.Dot(samples[i].forward, samples[i - 1].forward));
		}
		Check(low > 0.999f && high < 9.001f && turn > 0.98f, scope $"a road neither dips before a hill nor rises over its top ({low:0.00} to {high:0.00} m), without a kink ({turn:0.000})");
		CurveMath.Sample(ring, true, true, 0.25f, samples);

		// Outward faces: every triangle's own direction agrees with its normals, and a closed pipe's volume is right.
		let vertices = scope List<MeshVertex>();
		let indices = scope List<uint32>();
		void Outward(StringView what, float volume)
		{
			int wrong = 0;
			float sum = 0;
			for (int t = 0; t + 2 < indices.Count; t += 3)
			{
				let a = vertices[(int)indices[t]], b = vertices[(int)indices[t + 1]], c = vertices[(int)indices[t + 2]];
				let n = Vector3.Cross(b.position - a.position, c.position - a.position);
				if (n.Length > 1e-7f && Vector3.Dot(n, a.normal + b.normal + c.normal) <= 0)
					wrong++;
				sum += Vector3.Dot(a.position, Vector3.Cross(b.position, c.position)) / 6;
			}
			Check(wrong == 0 && indices.Count > 0, scope $"{what}: {indices.Count / 3} triangles, all facing out ({wrong} wrong)");
			if (volume > 0)
				Check(Math.Abs(sum - volume) < volume * 0.03f, scope $"{what}: encloses {sum:0.0} m3 of {volume:0.0}");
		}
		let pipe = scope List<Vector2>();
		for (int i < 32)
			pipe.Add(.(Math.Cos(-i * Mathf.PI / 16), Math.Sin(-i * Mathf.PI / 16)));
		CurveMath.Extrude(samples, true, pipe, true, true, 4, vertices, indices);
		Outward("a ring of pipe", Mathf.PI * samples.Back.distance);
		CurvePoint[3] bend = .(.(.(0, 0, 0)), .(.(0, 3, 20)), .(.(20, 0, 20)));
		bend[1].corner = true;
		CurveMath.Sample(bend, false, true, 1, samples);
		CurveMath.Extrude(samples, false, Vector2[4](.(-2, 0), .(2, 0), .(2, -0.5f), .(-2, -0.5f)), true, false, 4, vertices, indices);
		Outward("a road round a corner", samples.Back.distance * 2);
		int wide = 0;
		for (let s in samples)
			wide += s.miter > 1.3f ? 1 : 0;
		Check(wide == 1, "a sharp corner is widened once, at the corner");
		// Straight up and over: no jumps in which way is up.
		CurveMath.Sample(CurvePoint[4](.(.(0, 0, 0)), .(.(0, 10, 5)), .(.(0, 20, 0)), .(.(0, 10, -5))), true, false, 0.5f, samples);
		float turn = 1;
		for (int i = 1; i < samples.Count; i++)
			turn = Math.Min(turn, Vector3.Dot(samples[i].up, samples[i - 1].up));
		Check(turn > 0.9f && Vector3.Dot(samples[0].up, samples.Back.up) > 0.999f, scope $"a loop the loop turns smoothly and meets itself ({turn:0.000})");
		CurveMath.Sample(CurvePoint[3](.(.(1, 1, 1)), .(.(1, 1, 1)), .(.(1, 1, 1))), false, true, 1, samples);
		bool finite = true;
		for (let s in samples)
			finite &= s.position.x.IsFinite && s.forward.Length > 0.9f && s.up.Length > 0.9f;
		Check(finite, "points on top of each other do no harm");

		// The component: its points survive the scene file, and it draws and collides.
		let scene = scope Scene();
		let path = scene.CreateGameObject("Road").AddComponent<CurvePath>();
		path.Transform.Position = .(100, 0, 0);
		path.Points.AddRange(ring);
		path.Points[1].roll = 15;
		path.Points[2].handle = .(1, 0.25f, 0);
		path.closed = true;
		path.mesh = .Road;
		path.PointsChanged();
		let text = scope String(path.points);
		path.points.Set("");
		Check(path.Points.Count == 0, "no points");
		path.points.Set(text);
		Check(path.Points.Count == 4 && path.Points[1].roll == 15 && path.Points[2].handle.y == 0.25f, "points are read back from the field the scene saves");
		path.points.Set("1 2 nonsense;4 5 6;;7");
		path.Points.Count.ToString(.. scope .());
		Check(path.Points.Count <= 2, "damaged points are left out");
		path.points.Set(text);
		path.Rebuild();
		let renderer = path.GameObject.GetComponent<MeshRenderer>();
		Check(renderer && renderer.RuntimeMesh != null && renderer.RuntimeMesh.Indices.Count > 0, "it draws its road");
		Check(path.GameObject.GetComponent<MeshCollider>() != null, "and has collision");
		Check((path.At(0).position - Vector3(110, 0, 0)).Length < 1e-3f, "places are in the world");
		Console.WriteLine(sFailed == 0 ? "CURVE TEST PASS" : "CURVE TEST FAIL");
		return sFailed == 0 ? 0 : 1;
	}
}
