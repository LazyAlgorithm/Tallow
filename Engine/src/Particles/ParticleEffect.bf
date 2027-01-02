using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// A number picked between two for each particle.
struct ParticleRange
{
	public float min, max;
	public this(float min, float max) { this.min = min; this.max = max; }
	public this(float value) { min = max = value; }
	/// `at` from 0 to 1.
	public float At(float at) => min + (max - min) * at;
}

struct ParticleCurveKey
{
	public float time, value;
	public this(float time, float value) { this.time = time; this.value = value; }
}

/// A value over a particle's life: points from time 0 (made) to 1 (gone), eased between.
class ParticleCurve
{
	public const int MaxKeys = 8;
	public List<ParticleCurveKey> keys = new .() ~ delete _;

	public this(params Span<ParticleCurveKey> keys)
	{
		for (let key in keys)
			this.keys.Add(key);
	}

	public void Sort() => keys.Sort(scope (a, b) => a.time <=> b.time);

	public float Evaluate(float time)
	{
		if (keys.IsEmpty)
			return 1;
		if (time <= keys[0].time)
			return keys[0].value;
		for (int i = 1; i < keys.Count; i++)
		{
			if (time > keys[i].time)
				continue;
			let from = keys[i - 1], to = keys[i];
			let t = (time - from.time) / Math.Max(to.time - from.time, 1e-5f);
			return from.value + (to.value - from.value) * (t * t * (3 - 2 * t));
		}
		return keys.Back.value;
	}
}

struct ParticleColorKey
{
	public float time;
	public Color color;
	public this(float time, Color color) { this.time = time; this.color = color; }
}

/// A colour (and how see-through it is) over a particle's life.
class ParticleGradient
{
	public const int MaxKeys = 8;
	public List<ParticleColorKey> keys = new .() ~ delete _;

	public this(params Span<ParticleColorKey> keys)
	{
		for (let key in keys)
			this.keys.Add(key);
	}

	public void Sort() => keys.Sort(scope (a, b) => a.time <=> b.time);

	public Color Evaluate(float time)
	{
		if (keys.IsEmpty)
			return .White;
		if (time <= keys[0].time)
			return keys[0].color;
		for (int i = 1; i < keys.Count; i++)
		{
			if (time > keys[i].time)
				continue;
			let from = keys[i - 1], to = keys[i];
			return Color.Lerp(from.color, to.color, (time - from.time) / Math.Max(to.time - from.time, 1e-5f));
		}
		return keys.Back.color;
	}
}

/// So many particles at once, at a time from the start of the effect.
struct ParticleBurst
{
	public float time;
	public int32 count;
	/// How many times it happens, this many seconds apart.
	public int32 repeats;
	public float interval;
}

enum ParticleShape : int32 { Point, Sphere, Hemisphere, Cone, Box, Circle }
enum ParticleLook : int32 { Billboard, Stretched, Flat, Mesh }
enum ParticleBlend : int32 { Blend, Glow, Solid }
enum ParticleRunOn : int32 { Auto, CPU, GPU }
/// What makes an emitter's particles: itself, or something happening to another emitter's.
enum ParticleTrigger : int32 { Itself, Birth, Death, Collision }

/// One kind of particle in an effect: the flames, the smoke or the sparks of a fire.
class ParticleEmitter
{
	public const int MaxBursts = 16;
	public const int32 MaxParticles = 1000000;
	/// The most one emitter simulates on the processor.
	public const int32 MaxOnCpu = 20000;

	static StringView[?] sShapes = .("Point", "Sphere", "Hemisphere", "Cone", "Box", "Circle");
	static StringView[?] sLooks = .("Billboard", "Stretched", "Flat", "Mesh");
	static StringView[?] sBlends = .("Blend", "Glow", "Solid");
	static StringView[?] sRunOn = .("Auto", "CPU", "GPU");
	static StringView[?] sTriggers = .("Itself", "Birth", "Death", "Collision");

	public String name = new .("Particles") ~ delete _;
	public bool enabled = true;

	// Basics
	public bool looping = true;
	public float duration = 2;
	public float delay = 0;
	public float rate = 20;
	public List<ParticleBurst> bursts = new .() ~ delete _;
	public ParticleRange lifetime = .(1, 1.5f);
	public ParticleRange speed = .(1, 2);
	public ParticleRange size = .(0.2f, 0.4f);
	public int32 maxParticles = 1000;
	public bool worldSpace = true;
	public ParticleRunOn runOn = .Auto;

	// Shape
	public ParticleShape shape = .Cone;
	public float shapeRadius = 0.2f;
	public float shapeAngle = 20;
	public Vector3 shapeSize = .(1, 1, 1);
	public bool fromSurface = false;
	public Vector3 offset = .Zero;

	// Look
	public ParticleLook look = .Billboard;
	public ParticleBlend blend = .Blend;
	public String texture = new .("builtin:particle/soft") ~ delete _;
	public String mesh = new .("builtin:cube") ~ delete _;
	public ParticleGradient color = new .(.(0, .(1, 1, 1, 0)), .(0.15f, .White), .(1, .(1, 1, 1, 0))) ~ delete _;
	public float brightness = 1;
	public float stretch = 0.1f;
	public float softness = 0.3f;
	public bool lit = false;

	// Over life
	public bool sizeOn = false;
	public ParticleCurve sizeOverLife = new .(.(0, 0.5f), .(1, 1)) ~ delete _;
	public bool speedOn = false;
	public ParticleCurve speedOverLife = new .(.(0, 1), .(1, 0.2f)) ~ delete _;

	// Turning
	public bool turnOn = false;
	public ParticleRange startAngle = .(0, 360);
	public ParticleRange spin = .(-45, 45);

	// Animated texture
	public bool sheetOn = false;
	public int32 sheetColumns = 4;
	public int32 sheetRows = 4;
	public float sheetCycles = 1;
	public bool sheetRandomStart = false;
	public bool sheetBlend = true;

	// Forces
	public bool forcesOn = false;
	public Vector3 gravity = .(0, -9.81f, 0);
	public float drag = 0;
	public float wind = 0;
	public float turbulence = 0;
	public float turbulenceSize = 1;
	public float swirl = 0;
	public float pull = 0;
	public Vector3 pullPoint = .Zero;

	// Collision
	public bool collisionOn = false;
	public float bounce = 0.4f;
	public float slide = 0.8f;
	public float hitLifeLoss = 0;
	public float collisionRadius = 0.05f;

	// Trails
	public bool trailOn = false;
	public float trailTime = 0.3f;
	public float trailWidth = 0.5f;

	// Started by another emitter
	public bool triggerOn = false;
	public ParticleTrigger trigger = .Death;
	public String triggerEmitter = new .() ~ delete _;
	public int32 triggerCount = 5;
	public float inheritSpeed = 0;

	/// Every setting, in the order the editor shows them. This is the one list of them: see ParticleFields.
	public void Visit(ParticleFields f)
	{
		if (f.Group("basics", "Basics"))
		{
			f.Bool("looping", "Loop", "Keep making particles. Off: stop after Duration.", ref looping);
			f.Float("duration", "Duration", "How long one round lasts, in seconds. Bursts happen again each round.", ref duration, 0.05f, 1000);
			f.Float("delay", "Start Delay", "Wait this many seconds before starting.", ref delay, 0, 1000);
			f.Float("rate", "Per Second", "How many particles to make each second.", ref rate, 0, 200000);
			f.Bursts("bursts", "Bursts", "Make many particles at once, at a set time.", bursts);
			f.Range("lifetime", "Lifetime", "How many seconds each particle lasts.", ref lifetime, 0.01f, 1000);
			f.Range("speed", "Speed", "How fast particles leave, in metres a second.", ref speed, -1000, 1000);
			f.Range("size", "Size", "How big particles are, in metres.", ref size, 0, 1000);
			f.Int("max", "Most at Once", "No more than this many particles are alive at a time.", ref maxParticles, 1, MaxParticles);
			f.Bool("world", "Stay Behind", "Particles stay where they were made when the object moves. Off: they move with it.", ref worldSpace);
			int32 value = (int32)runOn;
			f.Choice("runOn", "Run On", "Auto uses the graphics card for large numbers of particles, where it can.", ref value, sRunOn);
			runOn = (.)value;
		}
		if (f.Group("shape", "Shape"))
		{
			int32 value = (int32)shape;
			f.Choice("shape", "Shape", "Where particles start, and which way they go.", ref value, sShapes);
			shape = (.)value;
			f.Float("shapeRadius", "Radius", "The radius of the sphere, cone or circle, in metres.", ref shapeRadius, 0, 1000);
			f.Float("shapeAngle", "Angle", "How wide the cone opens, in degrees.", ref shapeAngle, 0, 90);
			f.Vector("shapeSize", "Box Size", "The size of the box, in metres.", ref shapeSize);
			f.Bool("fromSurface", "Surface Only", "Start on the outside of the shape, not inside it.", ref fromSurface);
			f.Vector("offset", "Offset", "Moves the shape away from the object, in metres.", ref offset);
		}
		if (f.Group("look", "Look"))
		{
			int32 value = (int32)look;
			f.Choice("look", "Draw As", "Billboard faces the camera, Stretched points the way it moves, Flat lies on the ground, Mesh is a 3D model.", ref value, sLooks);
			look = (.)value;
			value = (int32)blend;
			f.Choice("blend", "Blending", "Blend for fire, smoke and dust. Glow for magic and sparks: bright at night, faint by day. Solid for debris and leaves.", ref value, sBlends);
			blend = (.)value;
			f.Asset("texture", "Texture", "The picture on each particle.", texture, "texture");
			f.Asset("mesh", "Mesh", "The model, when drawn as Mesh.", mesh, "mesh");
			f.Gradient("color", "Color", "The colour over each particle's life, and how see-through it is.", color);
			f.Float("brightness", "Brightness", "Above 1 glows, with Bloom on.", ref brightness, 0, 100);
			f.Float("stretch", "Stretch", "How much longer a Stretched particle gets with speed.", ref stretch, 0, 10);
			f.Float("softness", "Soft Edges", "Fades particles out this close to a surface, in metres, so they do not cut into it.", ref softness, 0, 100);
			f.Bool("lit", "Lit by Lights", "The scene's lights and shadows fall on the particles.", ref lit);
		}
		if (f.Section("sizeOn", "Size over Life", "Particles grow or shrink as they age.", ref sizeOn))
			f.Curve("sizeOverLife", "Size", "Times the particle's own size.", sizeOverLife);
		if (f.Section("speedOn", "Speed over Life", "Particles speed up or slow down as they age.", ref speedOn))
			f.Curve("speedOverLife", "Speed", "Times the particle's own speed.", speedOverLife);
		if (f.Section("turnOn", "Rotation", "Particles start turned, and spin.", ref turnOn))
		{
			f.Range("startAngle", "Start Angle", "How far each is turned when made, in degrees.", ref startAngle, -360, 360);
			f.Range("spin", "Spin", "How fast each turns, in degrees a second.", ref spin, -3600, 3600);
		}
		if (f.Section("sheetOn", "Animated Texture", "The texture is a grid of pictures, played one after the other.", ref sheetOn))
		{
			f.Int("sheetColumns", "Columns", "How many pictures across.", ref sheetColumns, 1, 64);
			f.Int("sheetRows", "Rows", "How many pictures down.", ref sheetRows, 1, 64);
			f.Float("sheetCycles", "Times Played", "How often they are all shown during a particle's life. 0 keeps one picture.", ref sheetCycles, 0, 100);
			f.Bool("sheetRandomStart", "Random Start", "Each particle starts at a picture of its own.", ref sheetRandomStart);
			f.Bool("sheetBlend", "Smooth", "Fades from each picture to the next.", ref sheetBlend);
		}
		if (f.Section("forcesOn", "Forces", "Gravity, air, wind and swirls.", ref forcesOn))
		{
			f.Vector("gravity", "Gravity", "How particles are pulled, in metres a second squared. Up for smoke, down for debris.", ref gravity);
			f.Float("drag", "Air Drag", "How quickly particles slow down.", ref drag, 0, 100);
			f.Float("wind", "Wind", "How much the scene's wind carries them.", ref wind, 0, 10);
			f.Float("turbulence", "Turbulence", "How strongly the air tumbles them about.", ref turbulence, 0, 100);
			f.Float("turbulenceSize", "Turbulence Size", "How big the tumbles are, in metres.", ref turbulenceSize, 0.01f, 1000);
			f.Float("swirl", "Swirl", "How strongly they circle round the object's up axis.", ref swirl, -1000, 1000);
			f.Float("pull", "Pull to Point", "How strongly they are drawn to a point. Below 0 pushes away.", ref pull, -1000, 1000);
			f.Vector("pullPoint", "Point", "Where that point is, measured from the object.", ref pullPoint);
		}
		if (f.Section("collisionOn", "Collision", "Particles hit the world instead of going through it.", ref collisionOn))
		{
			f.Float("bounce", "Bounce", "0 stops dead, 1 bounces back as fast as it came.", ref bounce, 0, 1);
			f.Float("slide", "Slide", "How much speed along the surface is kept.", ref slide, 0, 1);
			f.Float("hitLifeLoss", "Life Lost", "How much of its life a hit takes. 1: gone when it hits.", ref hitLifeLoss, 0, 1);
			f.Float("collisionRadius", "Radius", "How far from a surface a particle stops, in metres.", ref collisionRadius, 0, 10);
		}
		if (f.Section("trailOn", "Trails", "Each particle leaves a trail behind it.", ref trailOn))
		{
			f.Float("trailTime", "Length", "How many seconds of its path the trail shows.", ref trailTime, 0.02f, 10);
			f.Float("trailWidth", "Width", "Times the particle's size.", ref trailWidth, 0, 10);
		}
		if (f.Section("triggerOn", "Started by Another", "Particles come from another emitter's particles, such as sparks where one lands.", ref triggerOn))
		{
			int32 value = (int32)trigger;
			f.Choice("trigger", "When", "What has to happen to the other emitter's particle.", ref value, sTriggers);
			trigger = (.)value;
			f.Emitter("triggerEmitter", "Emitter", "The other emitter.", triggerEmitter);
			f.Int("triggerCount", "How Many", "How many particles to make each time.", ref triggerCount, 1, 1000);
			f.Float("inheritSpeed", "Keep Speed", "How much of the other particle's speed they start with.", ref inheritSpeed, -10, 10);
		}
	}

	/// Whether it makes its own particles, rather than waiting for another emitter's.
	public bool StartsItself => !triggerOn || trigger == .Itself || triggerEmitter.IsEmpty;
}

/// A particle effect (`.tparticles`): one or more emitters that play together. Made in the Particles window, played by a
/// Particle System component.
class ParticleEffect
{
	public const int MaxEmitters = 16;
	const StringView Header = "tallow-particles 1";

	public String path = new .() ~ delete _;
	public List<ParticleEmitter> emitters = new .() ~ DeleteContainerAndItems!(_);
	/// Goes up whenever it is read again, so that what plays it starts over.
	public int32 revision;

	static Dictionary<String, ParticleEffect> sCache = new .() ~ DeleteDictionaryAndKeysAndValues!(_);

	public ParticleEmitter Find(StringView name)
	{
		for (let emitter in emitters)
		{
			if (emitter.name == name)
				return emitter;
		}
		return null;
	}

	public void Write(String text)
	{
		text.AppendF("{}\n", Header);
		let writer = scope ParticleFieldWriter(text);
		for (let emitter in emitters)
		{
			text.AppendF("emitter {} {}\n", emitter.enabled ? 1 : 0, emitter.name);
			emitter.Visit(writer);
		}
	}

	/// Reads a file's text in place of what is here. False, changing nothing, when it is not a particle effect.
	public bool Read(StringView text)
	{
		let lines = scope List<StringView>();
		for (var line in text.Split('\n'))
			lines.Add(line..Trim());
		if (lines.IsEmpty || lines[0] != Header)
			return false;
		ClearAndDeleteItems!(emitters);
		for (int i = 1; i < lines.Count;)
		{
			let line = lines[i++];
			if (!line.StartsWith("emitter ") || emitters.Count >= MaxEmitters)
				continue;
			let emitter = new ParticleEmitter();
			emitters.Add(emitter);
			emitter.enabled = !line.StartsWith("emitter 0");
			emitter.name.Set(line.Length > 10 ? line.Substring(10) : "Particles");
			let reader = scope ParticleFieldReader();
			while (i < lines.Count && !lines[i].StartsWith("emitter "))
				reader.Add(lines[i++]);
			emitter.Visit(reader);
		}
		revision++;
		return true;
	}

	/// The effect of a file, read once and shared. Null, with a warning the first time, when it cannot be read.
	public static ParticleEffect Load(StringView path)
	{
		if (path.IsEmpty)
			return null;
		if (sCache.TryGetValueAlt(path, let cached))
			return cached;
		var effect = new ParticleEffect();
		effect.path.Set(path);
		let text = scope String();
		if (!Assets.ReadText(path, text) || !effect.Read(text))
		{
			Log.Warning(scope $"Could not read the particle effect {path}.");
			DeleteAndNullify!(effect);
		}
		sCache[new String(path)] = effect;
		return effect;
	}

	/// Takes a file's new text for everything that is playing it, before or after it is saved.
	public static void Changed(StringView path, StringView text)
	{
		if (sCache.TryGetValueAlt(path, let cached) && cached != null)
		{
			cached.Read(text);
			return;
		}
		// Not loaded, or it could not be read before: read it when it is next wanted.
		if (sCache.GetAndRemoveAlt(path) case .Ok(let old))
			delete old.key;
	}
}
