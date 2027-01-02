using System;
using Tallow;

namespace Tallow.Editor;

/// The small graph for a value over a particle's life, and the bar for its colour.
extension EditorApp
{
	/// What a drag on a curve holds: the point, and the graph's height range, which must not move under the mouse.
	struct ParticleCurveState
	{
		public int point = -1;
		public float low, high;
	}

	static void ParticleCurveEditor(ParticleCurve curve, ref ParticleCurveState state, bool dim)
	{
		if (ImGui.BeginCombo("##shapes", "Ready shapes"))
		{
			if (ImGui.Selectable("Constant"))
				SetCurve(curve, .(0, 1), .(1, 1));
			if (ImGui.Selectable("Grow"))
				SetCurve(curve, .(0, 0), .(1, 1));
			if (ImGui.Selectable("Shrink"))
				SetCurve(curve, .(0, 1), .(1, 0));
			if (ImGui.Selectable("Grow then shrink"))
				SetCurve(curve, .(0, 0), .(0.5f, 1), .(1, 0));
			if (ImGui.Selectable("Pop"))
				SetCurve(curve, .(0, 0), .(0.15f, 1.3f), .(0.35f, 1), .(1, 0));
			ImGui.EndCombo();
		}
		let min = ImGui.GetCursorScreenPos();
		let size = ImGui.Vec2(Math.Max(ImGui.GetContentRegionAvail().x, 60), 90);
		ImGui.InvisibleButton("##graph", size);
		let active = ImGui.IsItemActive();
		ParticleTip("Left is when a particle is made, right is when it is gone.\nClick to add a point, drag to move it, right-click to remove it.");
		float low = state.low, high = state.high;
		// The press itself is still measured by what is shown.
		if (!active || ImGui.IsItemActivated())
		{
			low = 0;
			high = 1;
			for (let key in curve.keys)
			{
				low = Math.Min(low, key.value);
				high = Math.Max(high, key.value);
			}
			// Room above the highest point, to drag it higher.
			high = Math.Max(high * 1.25f, 1.5f);
		}
		ImGui.Vec2 Place(float time, float value) => .(min.x + time * size.x, min.y + size.y - (value - low) / (high - low) * size.y);
		let mouse = ImGui.GetMousePos();
		int Near()
		{
			for (int i < curve.keys.Count)
			{
				let at = Place(curve.keys[i].time, curve.keys[i].value);
				if (Math.Abs(at.x - mouse.x) < 8 && Math.Abs(at.y - mouse.y) < 8)
					return i;
			}
			return -1;
		}
		let time = Math.Clamp((mouse.x - min.x) / size.x, 0, 1);
		let value = Math.Clamp(low + (min.y + size.y - mouse.y) / size.y * (high - low), low, high);
		if (ImGui.IsItemActivated())
		{
			state.low = low;
			state.high = high;
			state.point = Near();
			if (state.point < 0 && curve.keys.Count < ParticleCurve.MaxKeys)
			{
				int at = 0;
				while (at < curve.keys.Count && curve.keys[at].time < time)
					at++;
				curve.keys.Insert(at, ParticleCurveKey(time, value));
				state.point = at;
			}
		}
		else if (active && state.point >= 0 && state.point < curve.keys.Count && ImGui.IsMouseDragging(0, 1))
		{
			// Held between its neighbours, so the points keep their order.
			let from = state.point > 0 ? curve.keys[state.point - 1].time : 0;
			let to = (state.point + 1 < curve.keys.Count) ? curve.keys[state.point + 1].time : 1;
			curve.keys[state.point] = .(Math.Clamp(time, from, Math.Max(from, to)), value);
		}
		if (ImGui.IsItemClicked(1) && curve.keys.Count > 1)
		{
			let near = Near();
			if (near >= 0)
				curve.keys.RemoveAt(near);
		}

		ImGui.DrawRectFilled(min, .(min.x + size.x, min.y + size.y), .(0.5f, 0.5f, 0.5f, 0.15f), 2);
		ImGui.DrawLine(Place(0, 1), Place(1, 1), .(0.5f, 0.5f, 0.5f, 0.4f));
		var ink = EditorTheme.Accent;
		if (dim)
			ink.a = 0.4f;
		var from = Place(0, curve.Evaluate(0));
		for (int i = 1; i <= 64; i++)
		{
			let to = Place(i / 64.0f, curve.Evaluate(i / 64.0f));
			ImGui.DrawLine(from, to, ink, 2);
			from = to;
		}
		for (let key in curve.keys)
			ImGui.DrawCircleFilled(Place(key.time, key.value), 4.5f, dim ? ink : EditorTheme.Text);
		ImGui.DrawText(.(min.x + 3, min.y + 1), EditorTheme.TextDim, scope $"{high:0.##}");
	}

	static void SetCurve(ParticleCurve curve, params Span<ParticleCurveKey> keys)
	{
		curve.keys.Clear();
		for (let key in keys)
			curve.keys.Add(key);
	}

	static void SetGradient(ParticleGradient gradient, params Span<ParticleColorKey> keys)
	{
		gradient.keys.Clear();
		for (let key in keys)
			gradient.keys.Add(key);
	}

	static void ParticleGradientEditor(ParticleGradient gradient, ref int stop, bool dim)
	{
		if (ImGui.BeginCombo("##ready", "Ready colors"))
		{
			if (ImGui.Selectable("Fade in and out"))
				SetGradient(gradient, .(0, .(1, 1, 1, 0)), .(0.15f, .White), .(0.85f, .White), .(1, .(1, 1, 1, 0)));
			if (ImGui.Selectable("Fade out"))
				SetGradient(gradient, .(0, .White), .(1, .(1, 1, 1, 0)));
			if (ImGui.Selectable("Fire"))
				SetGradient(gradient, .(0, .(1, 0.9f, 0.5f, 1)), .(0.3f, .(1, 0.5f, 0.1f, 1)), .(0.7f, .(0.6f, 0.1f, 0.05f, 0.7f)), .(1, .(0.2f, 0.2f, 0.2f, 0)));
			if (ImGui.Selectable("Smoke"))
				SetGradient(gradient, .(0, .(0.5f, 0.5f, 0.5f, 0)), .(0.2f, .(0.45f, 0.45f, 0.45f, 0.6f)), .(1, .(0.25f, 0.25f, 0.25f, 0)));
			ImGui.EndCombo();
		}
		let min = ImGui.GetCursorScreenPos();
		let width = Math.Max(ImGui.GetContentRegionAvail().x, 60);
		const float Bar = 22;
		ImGui.InvisibleButton("##bar", .(width, Bar + 14));
		let active = ImGui.IsItemActive();
		ParticleTip("Left is when a particle is made, right is when it is gone.\nClick to add a color, drag a marker to move it, right-click to remove it.");
		let mouse = ImGui.GetMousePos();
		let time = Math.Clamp((mouse.x - min.x) / width, 0, 1);
		int Near()
		{
			for (int i < gradient.keys.Count)
			{
				if (Math.Abs(min.x + gradient.keys[i].time * width - mouse.x) < 7)
					return i;
			}
			return -1;
		}
		if (ImGui.IsItemActivated())
		{
			let near = Near();
			if (near >= 0)
				stop = near;
			else if (gradient.keys.Count < ParticleGradient.MaxKeys)
			{
				let color = gradient.Evaluate(time);
				int at = 0;
				while (at < gradient.keys.Count && gradient.keys[at].time < time)
					at++;
				gradient.keys.Insert(at, ParticleColorKey(time, color));
				stop = at;
			}
		}
		else if (active && stop >= 0 && stop < gradient.keys.Count && ImGui.IsMouseDragging(0, 1))
		{
			let from = stop > 0 ? gradient.keys[stop - 1].time : 0;
			let to = (stop + 1 < gradient.keys.Count) ? gradient.keys[stop + 1].time : 1;
			gradient.keys[stop].time = Math.Clamp(time, from, Math.Max(from, to));
		}
		if (ImGui.IsItemClicked(1) && gradient.keys.Count > 1)
		{
			let near = Near();
			if (near >= 0)
				gradient.keys.RemoveAt(near);
		}
		stop = Math.Clamp(stop, 0, Math.Max(gradient.keys.Count - 1, 0));

		// A checkerboard behind, so what is see-through shows.
		ImGui.PushClipRect(min, .(min.x + width, min.y + Bar));
		ImGui.DrawRectFilled(min, .(min.x + width, min.y + Bar), .(0.8f, 0.8f, 0.8f, 1));
		for (int i = 0; i * Bar / 2 < width; i++)
		{
			let x = min.x + i * Bar / 2, y = min.y + (i % 2) * Bar / 2;
			ImGui.DrawRectFilled(.(x, y), .(x + Bar / 2, y + Bar / 2), .(0.5f, 0.5f, 0.5f, 1));
		}
		for (int i < 64)
		{
			var color = gradient.Evaluate((i + 0.5f) / 64);
			if (dim)
				color.a *= 0.4f;
			ImGui.DrawRectFilled(.(min.x + width * i / 64, min.y), .(min.x + width * (i + 1) / 64, min.y + Bar), color);
		}
		ImGui.PopClipRect();
		for (int i < gradient.keys.Count)
		{
			let key = gradient.keys[i];
			let x = min.x + key.time * width;
			let edge = i == stop ? EditorTheme.Accent : EditorTheme.TextDim;
			ImGui.DrawRectFilled(.(x - 6, min.y + Bar + 1), .(x + 6, min.y + Bar + 13), edge, 2);
			ImGui.DrawRectFilled(.(x - 4, min.y + Bar + 3), .(x + 4, min.y + Bar + 11), .(key.color.r, key.color.g, key.color.b, 1));
		}
		if (stop < gradient.keys.Count)
		{
			ImGui.SetCursorPosX(ImGui.GetCursorPosX() + ParticleFieldEditor.LabelWidth - 8);
			ImGui.SetNextItemWidth(-1);
			ImGui.ColorEdit4("##stop", ref gradient.keys[stop].color, ImGui.ColorFlags.Float | ImGui.ColorFlags.AlphaBar);
			ParticleTip("Color of the marked point. The last number is how solid it is: 0 cannot be seen.");
		}
	}
}
