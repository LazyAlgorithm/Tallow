using System;
using System.Collections;

namespace Tallow;

/// One living particle on the processor. Positions are in the world, or in the object's space without Stay Behind.
struct EffectParticle
{
	public Vector3 position;
	public Vector3 velocity;
	/// Seconds since it was made, and how many it lasts.
	public float age, lifetime;
	/// Metres across, before Size over Life.
	public float size;
	/// Degrees, and degrees a second.
	public float angle, spin;
	/// Its own random number, 0 to 1: the same all its life (random start picture, for one).
	public float random;
	/// Which trail it has in EmitterState.trails; -1 for none.
	public int32 trail;
	/// Where it was when last tested for hits, so that one tested every few frames still cannot pass through.
	public Vector3 checkedAt;

	/// 0 when made, 1 when gone.
	public float Life => Math.Min(age / lifetime, 1);
}

/// Where a particle with a trail has been, oldest first.
class ParticleTrail
{
	public struct Point
	{
		public Vector3 position;
		/// Seconds since the particle was here.
		public float age;
	}
	public List<Point> points = new .() ~ delete _;
}

/// Something that happened to a particle that another emitter waits for, in the world.
struct ParticleEvent
{
	public Vector3 position;
	public Vector3 velocity;
	public ParticleTrigger type;
}

/// What one emitter of a playing effect keeps between frames.
class EmitterState
{
	public ParticleEmitter emitter;
	public List<EffectParticle> particles = new .() ~ delete _;
	public List<ParticleTrail> trails = new .() ~ DeleteContainerAndItems!(_);
	/// The box round its particles and trails, sizes included, in the world.
	public Bounds bounds;
	/// Set when the graphics card moves its particles: `particles` then only holds the ones about to be sent over.
	public GpuParticles gpu ~ delete _;
	public int32 AliveCount => gpu != null ? gpu.AliveCount : (int32)particles.Count;

	// The simulation's own.
	public uint32 random;
	public float owed;
	public int32 hitCursor;
	public EmitterState source;
	public bool heard;
	public List<int32> freeTrails = new .() ~ delete _;
	public List<ParticleEvent> events = new .() ~ delete _;
	public List<ParticleEvent> pending = new .() ~ delete _;

	/// 0 up to, not including, 1.
	public float Next()
	{
		random ^= random << 13;
		random ^= random >> 17;
		random ^= random << 5;
		return (random >> 8) * (1.0f / 16777216);
	}

	public int32 Room => Math.Max((gpu != null ? gpu.SpawnRoom : Math.Min(emitter.maxParticles, ParticleEmitter.MaxOnCpu)) - (int32)particles.Count, 0);
}

/// Plays an effect on the processor: makes, moves and ends the particles of every emitter.
class ParticleSimulation
{
	const int MaxRays = 512;
	const int MaxWaves = ParticleEffect.MaxEmitters;

	/// A wind zone, read once a frame: asking the scene for every particle is far too slow.
	struct Air
	{
		public Vector3 wind, center;
		/// 0 or less: blows everywhere.
		public float reach;
	}

	public List<EmitterState> emitters = new .() ~ DeleteContainerAndItems!(_);
	/// Set before Play: a looping emitter makes particles for one round only, so that the effect finishes.
	public bool PlayOnce;
	ParticleEffect mEffect;
	int32 mRevision = -1;
	uint32 mSeed;
	double mTime;
	bool mStopped;
	Bounds mBounds;

	// This frame's.
	List<Air> mAir = new .() ~ delete _;
	List<WindZone> mZones = new .() ~ delete _;
	Scene mScene;
	Matrix4 mOrigin = .Identity;
	/// The object's axes without its scale, for particles in the world.
	Vector3 mRight, mUp, mForward;
	Vector3 mFrom;
	bool mMoved;

	/// The effect it plays (not owned). Starts over when it is another one, or was read again.
	public ParticleEffect Effect => mEffect;
	/// Seconds since it started.
	public float Time => (float)mTime;
	/// Nothing is alive and nothing more will be made.
	public bool Finished
	{
		get
		{
			if (AliveCount > 0)
				return false;
			if (mStopped)
				return true;
			for (let state in emitters)
			{
				let e = state.emitter;
				if (e.StartsItself && (Loops(e) || mTime - e.delay <= e.duration))
					return false;
			}
			return true;
		}
	}
	bool Loops(ParticleEmitter e) => e.looping && !PlayOnce;
	/// How many particles are alive, in every emitter.
	public int32 AliveCount
	{
		get
		{
			int32 count = 0;
			for (let state in emitters)
				count += state.AliveCount;
			return count;
		}
	}
	/// The box round every emitter's particles, in the world.
	public Bounds WorldBounds => mBounds;

	/// Starts from the beginning. The same seed gives the same particles.
	public void Play(ParticleEffect effect, uint32 seed)
	{
		ClearAndDeleteItems!(emitters);
		mEffect = effect;
		mSeed = seed;
		mTime = 0;
		mStopped = effect == null;
		mMoved = false;
		mBounds = default;
		if (effect == null)
			return;
		mRevision = effect.revision;
		for (int i < effect.emitters.Count)
		{
			let emitter = effect.emitters[i];
			if (!emitter.enabled)
				continue;
			let state = new EmitterState();
			state.emitter = emitter;
			// Mixed, because nearby seeds would start the generator alike. It must not be 0.
			uint32 mixed = (seed + (uint32)i) * 0x9E3779B9 + 0x6A09E667;
			mixed = (mixed ^ (mixed >> 16)) * 0x85EBCA6B;
			state.random = Math.Max(mixed ^ (mixed >> 13), 1);
			emitters.Add(state);
		}
		for (let state in emitters)
		{
			if (state.emitter.StartsItself)
				continue;
			for (let other in emitters)
			{
				if (other.emitter.name == state.emitter.triggerEmitter)
				{
					state.source = other;
					other.heard = true;
					break;
				}
			}
		}
		for (let state in emitters)
		{
			if (!GpuParticles.Wanted(state.emitter, state.heard))
				continue;
			state.gpu = new GpuParticles(state.emitter);
			if (!state.gpu.Valid)
				DeleteAndNullify!(state.gpu);
		}
	}

	/// Makes no more particles; those alive live on.
	public void Stop()
	{
		mStopped = true;
	}

	/// Moves on by `dt` seconds. `origin` is the object's place in the world; `scene` gives the wind and what particles
	/// hit, and may be null (neither).
	public void Update(Scene scene, Matrix4 origin, float dt)
	{
		if (mEffect == null)
			return;
		if (mEffect.revision != mRevision)
		{
			let stopped = mStopped;
			Play(mEffect, mSeed);
			mStopped = stopped;
		}
		// Also turns away NaN.
		if (!(dt > 0))
			return;
		let step = Math.Min(dt, 0.1f);

		mScene = scene;
		mFrom = mMoved ? mOrigin.Translation : origin.Translation;
		mMoved = true;
		mOrigin = origin;
		mRight = origin.Right.Normalized;
		mUp = origin.Up.Normalized;
		mForward = origin.Forward.Normalized;
		GatherWind();

		let before = mTime;
		mTime += step;
		for (let state in emitters)
		{
			if (state.gpu == null)
				Move(state, step);
			if (!mStopped && state.emitter.StartsItself)
				Emit(state, before - state.emitter.delay, mTime - state.emitter.delay, step);
		}
		Trigger();
		for (let state in emitters)
		{
			if (state.gpu != null)
				MoveOnGpu(state, step);
		}
		Measure();
		mScene = null;
	}

	void GatherWind()
	{
		mAir.Clear();
		if (mScene == null)
			return;
		bool wanted = false;
		for (let state in emitters)
			wanted |= state.emitter.forcesOn && state.emitter.wind > 0;
		if (!wanted)
			return;
		mZones.Clear();
		mScene.Components(mZones);
		for (var zone in mZones)
		{
			if (!zone.GameObject.ActiveInHierarchy)
				continue;
			let transform = zone.Transform;
			Air air = .() { wind = transform.Forward * zone.strength, center = transform.Position };
			if (zone.shape != .Global)
			{
				let scale = transform.LocalScale;
				air.reach = Math.Max(zone.radius * Math.Max(Math.Max(scale.x, scale.y), scale.z), 0.0001f);
			}
			mAir.Add(air);
		}
	}

	/// A direction of the world in the object's own space, its scale undone.
	Vector3 ToLocalDirection(Vector3 d)
	{
		let x = mOrigin.Right, y = mOrigin.Up, z = mOrigin.Forward;
		return .(Vector3.Dot(d, x) / Math.Max(x.LengthSquared, 1e-8f), Vector3.Dot(d, y) / Math.Max(y.LengthSquared, 1e-8f),
			Vector3.Dot(d, z) / Math.Max(z.LengthSquared, 1e-8f));
	}

	Vector3 ToLocalPoint(Vector3 p) => ToLocalDirection(p - mOrigin.Translation);

	/// A direction of the object turned into the world, without its scale.
	Vector3 Turn(Vector3 v) => mRight * v.x + mUp * v.y + mForward * v.z;

	static bool Sane(Vector3 v) => v.LengthSquared < 1e18f;

	void Record(EmitterState state, ParticleTrigger type, Vector3 position, Vector3 velocity)
	{
		if (!state.heard || state.events.Count >= ParticleEmitter.MaxOnCpu)
			return;
		if (state.emitter.worldSpace)
			state.events.Add(.() { type = type, position = position, velocity = velocity });
		else
			state.events.Add(.() { type = type, position = mOrigin.TransformPoint(position), velocity = mOrigin.TransformDirection(velocity) });
	}

	int32 TakeTrail(EmitterState state)
	{
		if (!state.freeTrails.IsEmpty)
			return state.freeTrails.PopBack();
		state.trails.Add(new ParticleTrail());
		return (.)state.trails.Count - 1;
	}

	void FreeTrail(EmitterState state, int32 trail)
	{
		if (trail < 0)
			return;
		state.trails[trail].points.Clear();
		state.freeTrails.Add(trail);
	}

	void Remove(EmitterState state, int index)
	{
		FreeTrail(state, state.particles[index].trail);
		state.particles.RemoveAtFast(index);
	}

	/// Move's forces, as cs_particle.sc takes them.
	void MoveOnGpu(EmitterState state, float dt)
	{
		let e = state.emitter;
		GpuParticles.Forces f = .() { drag = 1, axis = .(0, 1, 0), point = e.pullPoint };
		if (e.worldSpace)
		{
			f.center = mOrigin.Translation;
			f.axis = mUp;
			f.point = f.center + Turn(e.pullPoint);
		}
		if (e.forcesOn)
		{
			f.gravity = (e.worldSpace ? e.gravity : ToLocalDirection(e.gravity)) * dt;
			f.drag = Math.Exp(-Math.Max(e.drag, 0) * dt);
			if (!mAir.IsEmpty)
			{
				// The wind where the emitter is, for all of them.
				f.windBlend = 1 - Math.Exp(-Math.Max(e.wind, 0) * dt);
				for (let zone in mAir)
					f.air += zone.reach <= 0 ? zone.wind : zone.wind * Mathf.Clamp01(1 - (mOrigin.Translation - zone.center).Length / zone.reach);
				if (!e.worldSpace)
					f.air = ToLocalDirection(f.air);
			}
			f.frequency = 3 / Math.Max(e.turbulenceSize, 0.001f);
			f.turbulence = e.turbulence * 0.5f * dt;
			f.swirl = e.swirl * dt;
			f.pull = e.pull * dt;
		}
		state.gpu.Step(e, state.particles, f, mOrigin, mTime, dt);
	}

	void Move(EmitterState state, float dt)
	{
		let e = state.emitter;
		let particles = state.particles;
		if (particles.IsEmpty)
			return;
		let world = e.worldSpace;

		Vector3 gravity = .Zero, center = .Zero, axis = .(0, 1, 0), point = e.pullPoint;
		if (world)
		{
			center = mOrigin.Translation;
			axis = mUp;
			point = center + Turn(e.pullPoint);
		}
		float drag = 1, windBlend = 0, frequency = 0;
		if (e.forcesOn)
		{
			gravity = (world ? e.gravity : ToLocalDirection(e.gravity)) * dt;
			drag = Math.Exp(-Math.Max(e.drag, 0) * dt);
			if (!mAir.IsEmpty)
				windBlend = 1 - Math.Exp(-Math.Max(e.wind, 0) * dt);
			frequency = 3 / Math.Max(e.turbulenceSize, 0.001f);
		}
		let time = (float)mTime;

		// The particles tested for hits this frame: `rays` of them from `first`, going round.
		// shortcut: 512 rays an emitter a frame, so more particles are each tested every few frames (along the straight
		// line since the last test); batch the rays or use the GPU's depth buffer when that shows.
		let colliding = e.collisionOn && mScene?.Physics != null;
		let count = particles.Count;
		let rays = colliding ? Math.Min(count, MaxRays) : 0;
		let first = state.hitCursor % count;
		if (colliding)
			state.hitCursor = (.)((first + rays) % count);
		// An impact slower than this is a particle resting on the surface, not hitting it again.
		let resting = 0.2f + (e.forcesOn ? e.gravity.Length * dt * 1.5f : 0);

		// Backwards, so that the one swapped into a removed one's place has already moved.
		for (int i = count - 1; i >= 0; i--)
		{
			EffectParticle* p = &particles.Ptr[i];
			p.age += dt;
			if (p.age >= p.lifetime)
			{
				Record(state, .Death, p.position, p.velocity);
				Remove(state, i);
				continue;
			}
			var velocity = p.velocity;
			if (e.forcesOn)
			{
				velocity = velocity * drag + gravity;
				if (windBlend > 0)
				{
					let at = world ? p.position : mOrigin.TransformPoint(p.position);
					var air = Vector3.Zero;
					for (let zone in mAir)
						air += zone.reach <= 0 ? zone.wind : zone.wind * Mathf.Clamp01(1 - (at - zone.center).Length / zone.reach);
					if (!world)
						air = ToLocalDirection(air);
					velocity += (air - velocity) * windBlend;
				}
				if (e.turbulence != 0)
				{
					// An ABC flow: swirls that neither gather particles nor spread them.
					let q = p.position * frequency;
					velocity += Vector3(
						Math.Sin(q.z + time) + Math.Cos(q.y - time * 0.7f),
						Math.Sin(q.x + time * 1.1f) + Math.Cos(q.z + time * 0.6f),
						Math.Sin(q.y - time * 0.9f) + Math.Cos(q.x + time * 0.8f)) * (e.turbulence * 0.5f * dt);
				}
				if (e.swirl != 0)
					velocity += Vector3.Cross(axis, p.position - center).Normalized * (e.swirl * dt);
				if (e.pull != 0)
					velocity += (point - p.position).Normalized * (e.pull * dt);
			}
			float scale = e.speedOn ? e.speedOverLife.Evaluate(p.Life) : 1;
			var position = p.position + velocity * (scale * dt);
			if (e.turnOn)
				p.angle += p.spin * dt;

			var offset = i - first;
			if (offset < 0)
				offset += count;
			if (offset < rays)
			{
				var from = world ? p.checkedAt : mOrigin.TransformPoint(p.checkedAt);
				let to = world ? position : mOrigin.TransformPoint(position);
				let path = to - from;
				let length = path.Length;
				let radius = Math.Max(e.collisionRadius, 0);
				if (length > 1e-6f && mScene.Physics.Raycast(from, path, length + radius, let hit) &&
					Vector3.Dot(path, hit.normal) < 0)
				{
					let normal = hit.normal.Normalized;
					var speed = world ? velocity : mOrigin.TransformDirection(velocity);
					let into = Vector3.Dot(speed, normal);
					if (into < 0)
						speed = (speed - normal * into) * Mathf.Clamp01(e.slide) - normal * (into * Mathf.Clamp01(e.bounce));
					let at = hit.point + normal * radius;
					position = world ? at : ToLocalPoint(at);
					velocity = world ? speed : ToLocalDirection(speed);
					if (-into > resting || e.hitLifeLoss >= 1)
					{
						p.age += p.lifetime * Math.Max(e.hitLifeLoss, 0);
						Record(state, .Collision, position, velocity);
						if (p.age >= p.lifetime)
						{
							Record(state, .Death, position, velocity);
							Remove(state, i);
							continue;
						}
					}
				}
				p.checkedAt = position;
			}

			if (!Sane(position) || !Sane(velocity))
			{
				Remove(state, i);
				continue;
			}
			p.position = position;
			p.velocity = velocity;

			if (!e.trailOn)
			{
				if (p.trail >= 0)
				{
					FreeTrail(state, p.trail);
					p.trail = -1;
				}
				continue;
			}
			if (p.trail < 0)
				p.trail = TakeTrail(state);
			let points = state.trails[p.trail].points;
			int old = 0;
			for (var trailPoint in ref points)
			{
				trailPoint.age += dt;
				if (trailPoint.age > e.trailTime)
					old++;
			}
			if (old > 0)
				points.RemoveRange(0, old);
			if (points.IsEmpty || points.Back.age >= e.trailTime / 12)
				points.Add(.() { position = position });
		}
	}

	/// Makes one particle round `at` (in its emitter's space), `age` seconds ago.
	void Spawn(EmitterState state, Vector3 at, Vector3 extra, float age)
	{
		let e = state.emitter;
		Vector3 position = .Zero, direction = .(0, 1, 0);
		let radius = e.shapeRadius;
		switch (e.shape)
		{
		case .Point, .Sphere, .Hemisphere:
			var y = state.Next() * 2 - 1;
			let around = state.Next() * Math.PI_f * 2;
			let across = Math.Sqrt(Math.Max(1 - y * y, 0));
			if (e.shape == .Hemisphere)
				y = Math.Abs(y);
			direction = .(across * Math.Cos(around), y, across * Math.Sin(around));
			if (e.shape != .Point)
				position = direction * (e.fromSurface ? radius : radius * Math.Pow(state.Next(), 1 / 3.0f));
		case .Cone, .Circle:
			// How far out from the middle; in a cone it also says how far the particle leans.
			let out_ = e.fromSurface ? 1 : Math.Sqrt(state.Next());
			let around = state.Next() * Math.PI_f * 2;
			let side = Vector3(Math.Cos(around), 0, Math.Sin(around));
			position = side * (radius * out_);
			if (e.shape == .Circle)
				direction = side;
			else
			{
				let lean = e.shapeAngle * (Math.PI_f / 180) * out_;
				direction = side * Math.Sin(lean) + Vector3(0, Math.Cos(lean), 0);
			}
		case .Box:
			let size = Vector3.Abs(e.shapeSize);
			var unit = Vector3(state.Next(), state.Next(), state.Next()) - .(0.5f);
			if (e.fromSurface)
			{
				// A face, larger ones more often.
				let x = size.y * size.z, y = size.x * size.z, z = size.x * size.y;
				let pick = state.Next() * (x + y + z);
				let side = state.Next() < 0.5f ? -0.5f : 0.5f;
				if (pick < x)
					unit.x = side;
				else if (pick < x + y)
					unit.y = side;
				else
					unit.z = side;
			}
			position = unit * size;
		}
		position += e.offset;
		var velocity = direction * e.speed.At(state.Next());
		if (e.worldSpace)
		{
			position = Turn(position);
			velocity = Turn(velocity);
		}
		position += at;
		velocity += extra;

		EffectParticle p = default;
		p.lifetime = Math.Max(e.lifetime.At(state.Next()), 0.001f);
		p.size = e.size.At(state.Next());
		if (e.turnOn)
		{
			p.angle = e.startAngle.At(state.Next());
			p.spin = e.spin.At(state.Next());
		}
		p.random = state.Next();
		p.age = age;
		p.velocity = velocity;
		p.position = position + velocity * age;
		p.checkedAt = position;
		p.trail = -1;
		if (!Sane(p.position) || !Sane(velocity) || !p.lifetime.IsFinite || !p.size.IsFinite)
			return;
		if (e.trailOn)
		{
			p.trail = TakeTrail(state);
			state.trails[p.trail].points.Add(.() { position = position, age = age });
		}
		state.particles.Add(p);
		Record(state, .Birth, p.position, velocity);
	}

	/// What the emitter makes by itself between two times since its delay ended.
	void Emit(EmitterState state, double from, double to, float dt)
	{
		let e = state.emitter;
		if (to <= 0)
			return;
		let duration = (double)Math.Max(e.duration, 0.001f);
		// Where the object was `age` seconds ago, so that a fast one leaves an even trail.
		Vector3 Origin(float age) => e.worldSpace ? Vector3.Lerp(mOrigin.Translation, mFrom, Mathf.Clamp01(age / dt)) : .Zero;

		let start = Math.Max(from, 0);
		let looping = Loops(e);
		let end = looping ? to : Math.Min(to, duration);
		if (end > start && e.rate > 0)
		{
			state.owed += e.rate * (float)(end - start);
			let due = (int32)state.owed;
			state.owed -= due;
			let late = (float)(to - end);
			// The newest ones when there is no room for all.
			for (int32 i = Math.Min(due, state.Room) - 1; i >= 0; i--)
			{
				let age = late + (state.owed + i) / e.rate;
				Spawn(state, Origin(age), .Zero, age);
			}
		}

		var round = (int64)(start / duration);
		for (; round * duration < to && (looping || round == 0); round++)
		{
			for (let burst in e.bursts)
			{
				for (int32 r < Math.Max(burst.repeats, 1))
				{
					let at = (double)burst.time + r * (double)Math.Max(burst.interval, 0);
					if (at > duration || (looping && at >= duration))
						break;
					let moment = round * duration + at;
					if (moment < from || moment >= to)
						continue;
					let age = (float)(to - moment);
					for (int32 i = Math.Min(burst.count, state.Room); i > 0; i--)
						Spawn(state, Origin(age), .Zero, age);
				}
			}
		}
	}

	/// Makes the particles that other emitters' particles started. In waves, all of one read before any is made, so the
	/// order of the emitters does not matter. Emitters that start each other have nothing to set them off, each having one
	/// source; Most at Once and the number of waves hold in what a chain can make.
	void Trigger()
	{
		for (int wave < MaxWaves)
		{
			bool any = false;
			for (let state in emitters)
			{
				Swap!(state.events, state.pending);
				state.events.Clear();
				any |= !state.pending.IsEmpty;
			}
			if (!any || mStopped)
				break;
			for (let state in emitters)
			{
				let e = state.emitter;
				if (state.source == null)
					continue;
				for (let event in state.source.pending)
				{
					if (event.type != e.trigger)
						continue;
					let at = e.worldSpace ? event.position : ToLocalPoint(event.position);
					let velocity = e.worldSpace ? event.velocity : ToLocalDirection(event.velocity);
					for (int32 i = Math.Min(e.triggerCount, state.Room); i > 0; i--)
						Spawn(state, at, velocity * e.inheritSpeed, 0);
				}
			}
		}
		for (let state in emitters)
		{
			state.events.Clear();
			state.pending.Clear();
		}
	}

	void Measure()
	{
		let here = mOrigin.Translation;
		let grown = Math.Max(Math.Max(Math.Max(mOrigin.Right.Length, mOrigin.Up.Length), mOrigin.Forward.Length), 1);
		var all = Bounds.Empty;
		for (let state in emitters)
		{
			let e = state.emitter;
			if (state.gpu != null)
			{
				state.bounds = state.gpu.Reach(e, mOrigin, mTime);
				all.EncapsulateBounds(state.bounds);
				continue;
			}
			if (state.particles.IsEmpty)
			{
				state.bounds = .(here, here);
				continue;
			}
			float largest = 1;
			if (e.sizeOn && !e.sizeOverLife.keys.IsEmpty)
			{
				largest = 0;
				for (let key in e.sizeOverLife.keys)
					largest = Math.Max(largest, Math.Abs(key.value));
			}
			if (e.trailOn)
				largest *= Math.Max(e.trailWidth, 1);
			let stretch = e.look == .Stretched ? Math.Max(e.stretch, 0) : 0;
			var hull = Bounds.Empty;
			float pad = 0;
			for (let p in ref state.particles)
			{
				hull.Encapsulate(p.position);
				var reach = Math.Abs(p.size) * largest;
				if (stretch > 0)
					reach += p.velocity.Length * stretch;
				pad = Math.Max(pad, reach);
				if (p.trail >= 0)
				{
					for (let point in ref state.trails[p.trail].points)
						hull.Encapsulate(point.position);
				}
			}
			if (!e.worldSpace)
			{
				hull = hull.Transformed(mOrigin);
				pad *= grown;
			}
			state.bounds = .(hull.min - .(pad), hull.max + .(pad));
			all.EncapsulateBounds(state.bounds);
		}
		mBounds = all.IsValid ? all : .(here, here);
	}
}
