using System;
using System.Collections;
using Bgfx;

namespace Tallow;

/// One emitter's particles on the graphics card (cs_particle.sc). The processor makes the new ones, with every shape and
/// burst, and sends them over; the card moves them all and writes what RenderViewParticles draws.
class GpuParticles
{
	/// From about this many at once, Auto runs an emitter on the card.
	const float WorthIt = 3000;
	/// The most particles sent over in one frame.
	const int32 MaxSpawn = 65536;

	static bgfx.ProgramHandle sProgram = .() { idx = uint16.MaxValue };
	static bgfx.UniformHandle uParticles, uOrigin, uLife;
	static bgfx.VertexLayout sInstanceLayout, sStateLayout;
	static bool sTried;

	/// The view whose depth the particles hit, last frame's: cleared when it frees it (RenderView).
	public static RenderView DepthView;

	public int32 Capacity;
	public bgfx.DynamicVertexBufferHandle Instances;
	bgfx.DynamicVertexBufferHandle mState, mSpawn;
	int32 mHead, mSpawnSize;
	bool mFresh = true;
	/// When the particles made in a frame are all gone, at the latest, and how many they were.
	List<(double until, int32 count)> mAlive = new .() ~ delete _;
	/// Where the emitter has been while its particles live: this lifetime's box and the one before.
	Bounds mPath = .Empty, mPathBefore = .Empty;
	double mPathSince;

	public int32 AliveCount
	{
		get
		{
			int32 count = 0;
			for (let made in mAlive)
				count += made.count;
			return Math.Min(count, Capacity);
		}
	}

	static bool Ready()
	{
		if (!Compute.Supported)
			return false;
		if (!sTried)
		{
			sTried = true;
			let path = scope String()..AppendF("{}/shaders/{}/cs_particle.bin", Gfx.EngineAssetPath, Gfx.ShaderFolder);
			if (AssetPack.Exists(path))
			{
				let shader = Gfx.LoadShaderFile(path);
				if (shader.Valid)
					sProgram = bgfx.create_compute_program(shader, true);
			}
			if (sProgram.Valid)
			{
				uParticles = bgfx.create_uniform("u_gpuParticles", .Vec4, 10);
				uOrigin = bgfx.create_uniform("u_gpuOrigin", .Mat4, 1);
				uLife = bgfx.create_uniform("u_gpuLife", .Vec4, 64);
				bgfx.vertex_layout_begin(&sStateLayout, .Noop);
				bgfx.vertex_layout_add(&sStateLayout, .TexCoord0, 4, .Float, false, false);
				bgfx.vertex_layout_end(&sStateLayout);
				bgfx.vertex_layout_begin(&sInstanceLayout, .Noop);
				bgfx.vertex_layout_add(&sInstanceLayout, .TexCoord7, 4, .Float, false, false);
				bgfx.vertex_layout_add(&sInstanceLayout, .TexCoord6, 4, .Float, false, false);
				bgfx.vertex_layout_add(&sInstanceLayout, .TexCoord5, 4, .Float, false, false);
				bgfx.vertex_layout_add(&sInstanceLayout, .TexCoord4, 4, .Float, false, false);
				bgfx.vertex_layout_end(&sInstanceLayout);
			}
		}
		return sProgram.Valid;
	}

	public static void Shutdown()
	{
		if (sProgram.Valid)
		{
			bgfx.destroy_program(sProgram);
			bgfx.destroy_uniform(uParticles);
			bgfx.destroy_uniform(uOrigin);
			bgfx.destroy_uniform(uLife);
		}
		sProgram.idx = uint16.MaxValue;
		sTried = false;
		DepthView = null;
	}

	/// How many particles the emitter can have at once by its settings.
	static float Most(ParticleEmitter e)
	{
		float most = e.rate * e.lifetime.max;
		let rounds = e.looping ? Math.Ceiling(e.lifetime.max / Math.Max(e.duration, 0.01f)) + 1 : 1;
		for (let burst in e.bursts)
			most += (float)burst.count * Math.Max(burst.repeats, 1) * rounds;
		return Math.Min(most * 1.05f + 64, e.maxParticles);
	}

	/// Makes or frees `gpu` so that the emitter runs where it should, with room for what it makes now.
	public static void Choose(ref GpuParticles gpu, ParticleEmitter e, bool heard)
	{
		let wanted = Wanted(e, heard);
		if (gpu != null && (!wanted || gpu.Capacity < Room(e)))
			DeleteAndNullify!(gpu);
		if (!wanted || gpu != null)
			return;
		gpu = new GpuParticles(e);
		if (!gpu.Valid)
			DeleteAndNullify!(gpu);
	}

	static int32 Room(ParticleEmitter e) => (int32)Math.Clamp(Most(e), 64, ParticleEmitter.MaxParticles);

	/// Whether the card should run this emitter. Trails, models and emitters that set off others need the processor.
	public static bool Wanted(ParticleEmitter e, bool heard)
	{
		if (e.runOn == .CPU || e.trailOn || e.look == .Mesh || heard || !e.StartsItself || !Ready())
			return false;
		if (e.runOn == .GPU)
			return true;
		// The card does not sort (Blend), and only knows what is on screen (Collision): for those, only when there are more
		// than the processor takes.
		let inexact = e.blend == .Blend || e.collisionOn;
		return Most(e) > (inexact ? ParticleEmitter.MaxOnCpu : WorthIt);
	}

	public this(ParticleEmitter e)
	{
		Capacity = Room(e);
		mSpawnSize = Math.Min(Capacity, MaxSpawn);
		let write = (uint16)bgfx.BufferFlags.ComputeReadWrite;
		mState = bgfx.create_dynamic_vertex_buffer((uint32)Capacity * 3, &sStateLayout, write);
		Instances = bgfx.create_dynamic_vertex_buffer((uint32)Capacity, &sInstanceLayout, write);
		mSpawn = bgfx.create_dynamic_vertex_buffer((uint32)mSpawnSize * 3, &sStateLayout, (uint16)bgfx.BufferFlags.ComputeRead);
	}

	public ~this()
	{
		// An effect can outlive the graphics device when the program closes.
		if (!Gfx.Initialized)
			return;
		for (let buffer in bgfx.DynamicVertexBufferHandle[?](mState, Instances, mSpawn))
		{
			if (buffer.Valid)
				bgfx.destroy_dynamic_vertex_buffer(buffer);
		}
	}

	public bool Valid => mState.Valid && Instances.Valid && mSpawn.Valid;
	/// How many more can be made this frame.
	public int32 SpawnRoom => mSpawnSize;

	/// What moves the particles this frame, worked out by the simulation in the particles' own space.
	public struct Forces
	{
		public Vector3 gravity, air, axis, center, point;
		public float drag, windBlend, turbulence, frequency, swirl, pull;
	}

	/// Sends the new particles over and moves all of them on. Empties `born`.
	public void Step(ParticleEmitter e, List<EffectParticle> born, Forces f, Matrix4 origin, double now, float dt, bool inScene)
	{
		let count = (int32)Math.Min(born.Count, mSpawnSize);
		if (count > 0)
		{
			let memory = bgfx.alloc((uint32)(count * 3 * sizeof(Vector4)));
			let data = (Vector4*)memory.data;
			for (int i < count)
			{
				let p = ref born[i];
				data[i * 3] = .(p.position.x, p.position.y, p.position.z, p.age);
				data[i * 3 + 1] = .(p.velocity.x, p.velocity.y, p.velocity.z, p.lifetime);
				data[i * 3 + 2] = .(p.size, p.angle, p.spin, p.random);
			}
			bgfx.update_dynamic_vertex_buffer(mSpawn, 0, memory);
			mAlive.Add((now + e.lifetime.max, count));
		}
		born.Clear();
		while (!mAlive.IsEmpty && mAlive[0].until < now)
			mAlive.RemoveAt(0);

		let world = e.worldSpace;
		let collides = inScene && e.collisionOn && world && DepthView != null;
		let texel = collides ? DepthView.DepthTexel : Vector2(0, 0);
		Vector4[10] settings = .(
			.(Capacity, mHead, count, dt),
			.(f.gravity.x, f.gravity.y, f.gravity.z, f.drag),
			.(f.air.x, f.air.y, f.air.z, f.windBlend),
			.(f.turbulence, f.frequency, (float)now, f.swirl),
			.(f.axis.x, f.axis.y, f.axis.z, f.pull),
			.(f.center.x, f.center.y, f.center.z, 0),
			.(f.point.x, f.point.y, f.point.z, collides ? 1 : 0),
			.(e.bounce, e.slide, e.hitLifeLoss, e.collisionRadius),
			.(e.sheetOn ? e.sheetColumns * e.sheetRows : 1, e.sheetCycles, e.sheetRandomStart ? 1 : 0, e.look == .Stretched ? e.stretch : 0),
			.(world ? 1 : origin.TransformDirection(.Up).Length, mFresh ? 1 : 0, texel.x, texel.y));
		Vector4[64] life = ?;
		for (int i < 32)
		{
			let at = i / 31.0f;
			let color = e.color.Evaluate(at);
			life[i] = .(color.r, color.g, color.b, color.a);
			life[32 + i] = .(e.sizeOn ? e.sizeOverLife.Evaluate(at) : 1, e.speedOn ? e.speedOverLife.Evaluate(at) : 1, 0, 0);
		}
		var matrix = world ? Matrix4.Identity : origin;
		bgfx.set_uniform(uParticles, &settings, 10);
		bgfx.set_uniform(uLife, &life, 64);
		bgfx.set_uniform(uOrigin, &matrix, 1);
		if (DepthView != null)
			DepthView.BindParticleDepth();
		else
			bgfx.set_texture(3, RenderResources.sDepth, Gfx.WhiteTexture, uint32.MaxValue);
		bgfx.set_compute_dynamic_vertex_buffer(0, mState, .ReadWrite, 0, uint32.MaxValue);
		bgfx.set_compute_dynamic_vertex_buffer(1, Instances, .Write, 0, uint32.MaxValue);
		bgfx.set_compute_dynamic_vertex_buffer(2, mSpawn, .Read, 0, uint32.MaxValue);
		bgfx.dispatch(Compute.View, sProgram, (uint32)(Capacity + 63) / 64, 1, 1, 0xff);
		mHead = (mHead + count) % Capacity;
		mFresh = false;
	}

	/// The box its particles can be in: worked out from the settings, since where they really are is only known to the card.
	public Bounds Reach(ParticleEmitter e, Matrix4 origin, double now)
	{
		let life = e.lifetime.max;
		let here = origin.Translation;
		if (!mPath.IsValid || now - mPathSince > life)
		{
			mPathBefore = mPath;
			mPath = .Empty;
			mPathSince = now;
		}
		mPath.Encapsulate(here);
		float fastest(ParticleCurve curve)
		{
			float most = 0;
			for (let key in curve.keys)
				most = Math.Max(most, Math.Abs(key.value));
			return curve.keys.IsEmpty ? 1 : most;
		}
		var far = Math.Max(Math.Abs(e.speed.min), Math.Abs(e.speed.max)) * life;
		if (e.forcesOn)
		{
			let push = e.gravity.Length + Math.Abs(e.turbulence) + Math.Abs(e.swirl) + Math.Abs(e.pull);
			// Air drag holds the speed to push / drag.
			far += e.drag > 0.01f ? Math.Min(0.5f * push * life * life, push / e.drag * life) : 0.5f * push * life * life;
			far += e.wind > 0 ? 20 * life : 0;
		}
		if (e.speedOn)
			far *= fastest(e.speedOverLife);
		far += Math.Max(e.shapeRadius, e.shapeSize.Length * 0.5f) + e.offset.Length + e.size.max * (e.sizeOn ? fastest(e.sizeOverLife) : 1);
		if (!e.worldSpace)
			far *= Math.Max(Math.Max(origin.Right.Length, origin.Up.Length), Math.Max(origin.Forward.Length, 1));
		var hull = mPath;
		if (e.worldSpace && mPathBefore.IsValid)
			hull.EncapsulateBounds(mPathBefore);
		else if (!e.worldSpace)
			hull = .(here, here);
		return .(hull.min - .(far), hull.max + .(far));
	}
}
