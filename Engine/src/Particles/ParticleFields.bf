using System;
using System.Collections;

namespace Tallow;

/// Goes through every setting of a particle emitter, in the order the editor shows them (ParticleEmitter.Visit). The file
/// reader and writer and the editor's window are each one of these, so a setting is declared in one place only.
abstract class ParticleFields
{
	/// A group of settings that can be switched on and off. Returns whether to go through the settings in it.
	public abstract bool Section(StringView key, StringView label, StringView tip, ref bool on);
	/// A group that is always on.
	public abstract bool Group(StringView key, StringView label);

	public abstract void Float(StringView key, StringView label, StringView tip, ref float value, float min, float max);
	public abstract void Int(StringView key, StringView label, StringView tip, ref int32 value, int32 min, int32 max);
	public abstract void Bool(StringView key, StringView label, StringView tip, ref bool value);
	public abstract void Choice(StringView key, StringView label, StringView tip, ref int32 value, Span<StringView> names);
	public abstract void Range(StringView key, StringView label, StringView tip, ref ParticleRange value, float min, float max);
	public abstract void Vector(StringView key, StringView label, StringView tip, ref Vector3 value);
	public abstract void Curve(StringView key, StringView label, StringView tip, ParticleCurve value);
	public abstract void Gradient(StringView key, StringView label, StringView tip, ParticleGradient value);
	public abstract void Bursts(StringView key, StringView label, StringView tip, List<ParticleBurst> value);
	/// A file of the project. `kind` is "texture" or "mesh".
	public abstract void Asset(StringView key, StringView label, StringView tip, String value, StringView kind);
	/// The name of another emitter of the effect.
	public abstract void Emitter(StringView key, StringView label, StringView tip, String value);
}

/// Writes the settings as `key value` lines.
class ParticleFieldWriter : ParticleFields
{
	String mText;
	public this(String text) { mText = text; }

	void Line(StringView key, StringView value) => mText.AppendF("\t{} {}\n", key, value);
	static void Add(String text, float value)
	{
		if (!text.IsEmpty)
			text.Append(' ');
		text.AppendF("{}", value);
	}

	public override bool Section(StringView key, StringView label, StringView tip, ref bool on)
	{
		Line(key, on ? "1" : "0");
		// Written when off too: switching a section off and on again keeps what was set in it.
		return true;
	}
	public override bool Group(StringView key, StringView label) => true;
	public override void Float(StringView key, StringView label, StringView tip, ref float value, float min, float max) => Line(key, Add(.. scope .(), value));
	public override void Int(StringView key, StringView label, StringView tip, ref int32 value, int32 min, int32 max) => Line(key, scope $"{value}");
	public override void Bool(StringView key, StringView label, StringView tip, ref bool value) => Line(key, value ? "1" : "0");
	public override void Choice(StringView key, StringView label, StringView tip, ref int32 value, Span<StringView> names) => Line(key, names[Math.Clamp(value, 0, names.Length - 1)]);
	public override void Range(StringView key, StringView label, StringView tip, ref ParticleRange value, float min, float max)
	{
		let text = scope String();
		Add(text, value.min);
		Add(text, value.max);
		Line(key, text);
	}
	public override void Vector(StringView key, StringView label, StringView tip, ref Vector3 value)
	{
		let text = scope String();
		Add(text, value.x);
		Add(text, value.y);
		Add(text, value.z);
		Line(key, text);
	}
	public override void Curve(StringView key, StringView label, StringView tip, ParticleCurve value)
	{
		let text = scope String();
		for (let point in value.keys)
		{
			Add(text, point.time);
			Add(text, point.value);
		}
		Line(key, text);
	}
	public override void Gradient(StringView key, StringView label, StringView tip, ParticleGradient value)
	{
		let text = scope String();
		for (let point in value.keys)
		{
			Add(text, point.time);
			Add(text, point.color.r);
			Add(text, point.color.g);
			Add(text, point.color.b);
			Add(text, point.color.a);
		}
		Line(key, text);
	}
	public override void Bursts(StringView key, StringView label, StringView tip, List<ParticleBurst> value)
	{
		let text = scope String();
		for (let burst in value)
		{
			Add(text, burst.time);
			Add(text, burst.count);
			Add(text, burst.repeats);
			Add(text, burst.interval);
		}
		Line(key, text);
	}
	public override void Asset(StringView key, StringView label, StringView tip, String value, StringView kind) => Line(key, value);
	public override void Emitter(StringView key, StringView label, StringView tip, String value) => Line(key, value);
}

/// Reads the lines back. A setting the file does not have keeps its default, one it does not know is skipped, and every
/// number is brought into its range, so a damaged file cannot give the simulation a value it does not expect.
class ParticleFieldReader : ParticleFields
{
	Dictionary<String, String> mValues = new .() ~ DeleteDictionaryAndKeysAndValues!(_);

	/// One `key value` line of the emitter.
	public void Add(StringView line)
	{
		let space = line.IndexOf(' ');
		let key = space < 0 ? line : line.Substring(0, space);
		if (!key.IsEmpty && !mValues.ContainsKeyAlt(key))
			mValues[new String(key)] = new String(space < 0 ? "" : line.Substring(space + 1)..Trim());
	}

	bool Get(StringView key, out StringView value)
	{
		value = default;
		if (!mValues.TryGetValueAlt(key, let text))
			return false;
		value = text;
		return true;
	}

	static float Number(StringView text, float min, float max)
	{
		let value = SceneSerializer.ParseFloat(text);
		return value.IsNaN ? min : Math.Clamp(value, min, max);
	}

	/// The numbers of a line, none of them NaN or infinite.
	bool Numbers(StringView key, List<float> numbers)
	{
		if (!Get(key, let text))
			return false;
		for (let part in text.Split(' ', .RemoveEmptyEntries))
			numbers.Add(Number(part, -1e6f, 1e6f));
		return true;
	}

	public override bool Section(StringView key, StringView label, StringView tip, ref bool on)
	{
		Bool(key, label, tip, ref on);
		return true;
	}
	public override bool Group(StringView key, StringView label) => true;
	public override void Float(StringView key, StringView label, StringView tip, ref float value, float min, float max)
	{
		if (Get(key, let text))
			value = Number(text, min, max);
	}
	public override void Int(StringView key, StringView label, StringView tip, ref int32 value, int32 min, int32 max)
	{
		if (Get(key, let text))
			value = (int32)Number(text, min, max);
	}
	public override void Bool(StringView key, StringView label, StringView tip, ref bool value)
	{
		if (Get(key, let text))
			value = text == "1";
	}
	public override void Choice(StringView key, StringView label, StringView tip, ref int32 value, Span<StringView> names)
	{
		if (!Get(key, let text))
			return;
		for (int i < names.Length)
		{
			if (names[i] == text)
				value = (int32)i;
		}
	}
	public override void Range(StringView key, StringView label, StringView tip, ref ParticleRange value, float min, float max)
	{
		let numbers = Numbers(key, .. scope List<float>());
		if (numbers.IsEmpty)
			return;
		value.min = Math.Clamp(numbers[0], min, max);
		value.max = Math.Clamp(numbers.Count > 1 ? numbers[1] : numbers[0], value.min, max);
	}
	public override void Vector(StringView key, StringView label, StringView tip, ref Vector3 value)
	{
		let numbers = Numbers(key, .. scope List<float>());
		if (numbers.Count >= 3)
			value = .(numbers[0], numbers[1], numbers[2]);
	}
	public override void Curve(StringView key, StringView label, StringView tip, ParticleCurve value)
	{
		let numbers = Numbers(key, .. scope List<float>());
		if (numbers.Count < 2)
			return;
		value.keys.Clear();
		for (int i = 0; i + 1 < numbers.Count && value.keys.Count < ParticleCurve.MaxKeys; i += 2)
			value.keys.Add(.(Math.Clamp(numbers[i], 0, 1), numbers[i + 1]));
		value.Sort();
	}
	public override void Gradient(StringView key, StringView label, StringView tip, ParticleGradient value)
	{
		let numbers = Numbers(key, .. scope List<float>());
		if (numbers.Count < 5)
			return;
		value.keys.Clear();
		for (int i = 0; i + 4 < numbers.Count && value.keys.Count < ParticleGradient.MaxKeys; i += 5)
			value.keys.Add(.(Math.Clamp(numbers[i], 0, 1), .(numbers[i + 1], numbers[i + 2], numbers[i + 3], numbers[i + 4])));
		value.Sort();
	}
	public override void Bursts(StringView key, StringView label, StringView tip, List<ParticleBurst> value)
	{
		let numbers = Numbers(key, .. scope List<float>());
		value.Clear();
		for (int i = 0; i + 3 < numbers.Count && value.Count < ParticleEmitter.MaxBursts; i += 4)
			value.Add(.()
				{
					time = Math.Clamp(numbers[i], 0, 1000), count = (int32)Math.Clamp(numbers[i + 1], 0, 100000),
					repeats = (int32)Math.Clamp(numbers[i + 2], 1, 1000), interval = Math.Clamp(numbers[i + 3], 0.01f, 1000)
				});
	}
	public override void Asset(StringView key, StringView label, StringView tip, String value, StringView kind)
	{
		if (Get(key, let text))
			value.Set(text);
	}
	public override void Emitter(StringView key, StringView label, StringView tip, String value)
	{
		if (Get(key, let text))
			value.Set(text);
	}
}
