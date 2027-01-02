using System;
using System.Collections;
using Bgfx;

namespace Tallow;

/// Draws particle effects (Particles/): every emitter is one instanced draw of squares or of a mesh, with a strip for its
/// trails. They are drawn with the see-through things, each emitter in its place from back to front.
extension RenderView
{
	/// One particle's instance data (vs_particle.sc).
	[CRepr]
	struct ParticleInstance
	{
		public Vector4 place;
		public Vector4 axis;
		public Color color;
		public Vector4 picture;
	}

	struct ParticleDraw
	{
		public EmitterState state;
		public Matrix4 origin;
		public Vector3 center;
	}

	/// The most trail points drawn for one emitter, so that it cannot use up the frame's memory for such strips.
	const int TrailVerticesMax = 65000;

	List<ParticleDraw> mParticleDraws = new .() ~ delete _;
	List<(float distance, int32 index)> mParticleOrder = new .() ~ delete _;
	List<SpriteVertex> mTrailVertices = new .() ~ delete _;
	static Mesh sParticleQuad ~ delete _;

	/// Finds the emitters this camera sees (before DrawTransparent).
	void GatherParticles(Scene scene, CameraData camera, Frustum frustum)
	{
		mParticleDraws.Clear();
		if (!camera.SeesMeshes)
			return;
		for (let system in scene.Particles)
		{
			let simulation = system.Simulation;
			if (simulation == null || !system.GameObject.ActiveInHierarchy || !system.GameObject.InActiveWorld || HidesHere(system.GameObject))
				continue;
			AddParticles(simulation, system.Transform.LocalToWorld, frustum);
		}
		for (let played in scene.PlayedEffects)
			AddParticles(played.simulation, played.origin, frustum);
		if (mParticleDraws.IsEmpty)
			return;
		let eye = camera.position;
		mParticleDraws.Sort(scope (a, b) => (b.center - eye).LengthSquared <=> (a.center - eye).LengthSquared);
		// Soft edges read the depth of what is behind.
		EnsureDepthPass(camera);
		SetPostCamera(camera);
		// The first camera's picture is what particles on the graphics card hit, from the next frame on.
		if (ViewBase == 10)
			GpuParticles.DepthView = this;
	}

	public Vector2 DepthTexel => .(1.0f / Math.Max(mWidth, 1), 1.0f / Math.Max(mHeight, 1));

	/// The depth of the frame before and the camera it was seen from, for cs_particle.sc.
	public void BindParticleDepth()
	{
		SetPostUniforms();
		bgfx.set_texture(3, RenderResources.sDepth, mDepthColor, uint32.MaxValue);
	}

	void AddParticles(ParticleSimulation simulation, Matrix4 origin, Frustum frustum)
	{
		for (let state in simulation.emitters)
		{
			if (state.AliveCount > 0 && frustum.Intersects(state.bounds))
				mParticleDraws.Add(.() { state = state, origin = origin, center = state.bounds.Center });
		}
	}

	static Mesh ParticleQuad()
	{
		if (sParticleQuad == null)
		{
			sParticleQuad = new Mesh();
			sParticleQuad.Name.Set("Particle");
			sParticleQuad.AddVertex(.(-0.5f, -0.5f, 0), .Forward, .White, .(0, 1));
			sParticleQuad.AddVertex(.(0.5f, -0.5f, 0), .Forward, .White, .(1, 1));
			sParticleQuad.AddVertex(.(0.5f, 0.5f, 0), .Forward, .White, .(1, 0));
			sParticleQuad.AddVertex(.(-0.5f, 0.5f, 0), .Forward, .White, .(0, 0));
			sParticleQuad.AddTriangle(0, 1, 2);
			sParticleQuad.AddTriangle(0, 2, 3);
			sParticleQuad.RecalculateBounds();
			sParticleQuad.Upload();
		}
		return sParticleQuad;
	}

	void SubmitParticleDraw(uint16 view, ParticleDraw draw, Vector3 eye)
	{
		if (draw.state.emitter.trailOn)
			SubmitParticleTrails(view, draw, eye);
		if (draw.state.emitter.look == .Mesh)
			SubmitParticleMeshes(view, draw);
		else
			SubmitParticleSquares(view, draw, eye);
	}

	/// The blending of an emitter: only Solid writes depth.
	static uint64 ParticleState(ParticleBlend blend)
	{
		let common = Gfx.StateWriteRGB | Gfx.StateDepthLess | Gfx.StateMsaa;
		switch (blend)
		{
		case .Blend: return common | Gfx.StateBlendAlpha;
		// Source alpha, one: how see-through it is still dims the light it adds.
		case .Glow: return common | 0x0000000002525000;
		case .Solid: return common | Gfx.StateWriteZ;
		}
	}

	bgfx.ProgramHandle BindParticles(ParticleEmitter emitter, Vector3 center, bool trail)
	{
		SetFrameUniforms();
		SetPostUniforms();
		if (emitter.lit)
		{
			Reflections.Bind(-1, mReflectionIntensity, mCubeAmbient);
			let grid = LightGridAt(center);
			if (grid > 0)
				LightProbes.Bind(mProbeGrid, grid);
			bgfx.set_texture(1, RenderResources.sShadowMap, RenderResources.ShadowMap, uint32.MaxValue);
		}
		let columns = emitter.sheetOn ? emitter.sheetColumns : 1, rows = emitter.sheetOn ? emitter.sheetRows : 1;
		Vector4 particle = .((int32)emitter.look, emitter.softness, columns, rows);
		Vector4 second = .(emitter.brightness, (emitter.sheetOn && emitter.sheetBlend) ? 1 : 0, (int32)emitter.blend, trail ? 1 : 0);
		bgfx.set_uniform(RenderResources.uParticle, &particle, 1);
		bgfx.set_uniform(RenderResources.uParticle2, &second, 1);
		bgfx.set_texture(0, RenderResources.sAlbedo, trail ? Gfx.WhiteTexture : Assets.GetTexture(emitter.texture), uint32.MaxValue);
		bgfx.set_texture(3, RenderResources.sDepth, mDepthColor, uint32.MaxValue);
		let volumetric = mVolumetricFogActive && mFogSums.Valid && RenderResources.VFogReady;
		if (volumetric)
			BindVolumetricFogSampling();
		return RenderResources.ParticlePrograms[(trail ? 4 : 0) + (volumetric ? 2 : 0) + (emitter.lit ? 1 : 0)];
	}

	/// Size and colour of a particle now.
	static void ParticleNow(ParticleEmitter emitter, EffectParticle p, out float size, out Color color)
	{
		size = emitter.sizeOn ? p.size * Math.Max(emitter.sizeOverLife.Evaluate(p.Life), 0) : p.size;
		color = emitter.color.Evaluate(p.Life);
	}

	void SubmitParticleSquares(uint16 view, ParticleDraw draw, Vector3 eye)
	{
		let emitter = draw.state.emitter;
		let gpu = draw.state.gpu;
		if (gpu != null)
		{
			let square = ParticleQuad();
			bgfx.set_vertex_buffer(0, square.VertexBuffer, 0, 4);
			bgfx.set_index_buffer(square.IndexBuffer, 0, 6);
			bgfx.set_instance_data_from_dynamic_vertex_buffer(gpu.Instances, 0, (uint32)gpu.Capacity);
			let shader = BindParticles(emitter, draw.center, false);
			bgfx.set_state(ParticleState(emitter.blend), 0);
			bgfx.submit(view, shader, 0, 0xff);
			DrawCalls++;
			Instances += gpu.AliveCount;
			Triangles += gpu.AliveCount * 2;
			return;
		}
		let particles = draw.state.particles;
		let stride = (uint16)sizeof(ParticleInstance);
		let count = (int)bgfx.get_avail_instance_data_buffer((uint32)particles.Count, stride);
		InstancesDropped += particles.Count - count;
		if (count <= 0)
			return;
		// Blended ones have to be drawn back to front; the order of glowing and solid ones does not show.
		mParticleOrder.Clear();
		let localEye = emitter.worldSpace ? eye : draw.origin.Inverse.TransformPoint(eye);
		for (int32 i < (int32)count)
			mParticleOrder.Add((emitter.blend == .Blend ? (particles[i].position - localEye).LengthSquared : 0, i));
		if (emitter.blend == .Blend)
			mParticleOrder.Sort(scope (a, b) => b.distance <=> a.distance);

		bgfx.InstanceDataBuffer buffer = default;
		bgfx.alloc_instance_data_buffer(&buffer, (uint32)count, stride);
		let data = (ParticleInstance*)buffer.data;
		let pictures = emitter.sheetColumns * emitter.sheetRows;
		// An object's scale goes for particles that move with it.
		let scale = emitter.worldSpace ? 1 : draw.origin.TransformDirection(.Up).Length;
		for (int i < count)
		{
			let p = particles[mParticleOrder[i].index];
			ParticleNow(emitter, p, let size, let color);
			let place = emitter.worldSpace ? p.position : draw.origin.TransformPoint(p.position);
			let velocity = (emitter.look != .Stretched || emitter.worldSpace) ? p.velocity : draw.origin.TransformDirection(p.velocity);
			float picture = 0;
			if (emitter.sheetOn)
			{
				picture = (emitter.sheetRandomStart ? Math.Floor(p.random * pictures) : 0) + p.Life * emitter.sheetCycles * pictures;
				// Played once, it stays on its last picture instead of starting again.
				picture = (emitter.sheetRandomStart || emitter.sheetCycles > 1) ? picture % pictures : Math.Min(picture, pictures - 1);
			}
			data[i] = .()
				{
					place = .(place.x, place.y, place.z, size * scale),
					axis = .(velocity.x, velocity.y, velocity.z, p.angle * Mathf.Deg2Rad),
					color = color,
					picture = .(picture, velocity.Length * emitter.stretch, 0, 0)
				};
		}
		let quad = ParticleQuad();
		bgfx.set_vertex_buffer(0, quad.VertexBuffer, 0, 4);
		bgfx.set_index_buffer(quad.IndexBuffer, 0, 6);
		bgfx.set_instance_data_buffer(&buffer, 0, (uint32)count);
		let program = BindParticles(emitter, draw.center, false);
		bgfx.set_state(ParticleState(emitter.blend), 0);
		bgfx.submit(view, program, 0, 0xff);
		DrawCalls++;
		Instances += (int32)count;
		Triangles += (int32)count * 2;
	}

	/// The trails of an emitter's particles, as strips turned to the camera.
	void SubmitParticleTrails(uint16 view, ParticleDraw draw, Vector3 eye)
	{
		let emitter = draw.state.emitter;
		mTrailVertices.Clear();
		for (let p in draw.state.particles)
		{
			if (p.trail < 0 || p.trail >= draw.state.trails.Count)
				continue;
			let points = draw.state.trails[p.trail].points;
			if (points.Count < 1 || mTrailVertices.Count + points.Count * 6 > TrailVerticesMax)
				continue;
			ParticleNow(emitter, p, let size, var color);
			let width = size * emitter.trailWidth * 0.5f;
			Vector3 lastLeft = default, lastRight = default;
			uint32 lastColor = 0;
			float lastAlong = 0;
			for (int i <= points.Count)
			{
				// The strip ends at the particle itself.
				let here = i < points.Count ? points[i].position : p.position;
				let other = i > 0 ? points[i - 1].position : (points.Count > 1 ? points[1].position : p.position);
				let at = emitter.worldSpace ? here : draw.origin.TransformPoint(here);
				let from = emitter.worldSpace ? other : draw.origin.TransformPoint(other);
				var side = Vector3.Cross(i > 0 ? at - from : from - at, eye - at);
				let length = side.Length;
				side = length > 1e-6f ? side * (1 / length) : .Zero;
				let along = i < points.Count ? 1 - Math.Clamp(points[i].age / emitter.trailTime, 0, 1) : 1;
				var faded = color;
				faded.a *= along;
				let packed = Color(Math.Clamp(faded.r, 0, 1), Math.Clamp(faded.g, 0, 1), Math.Clamp(faded.b, 0, 1), Math.Clamp(faded.a, 0, 1)).ToABGR();
				let left = at - side * (width * along), right = at + side * (width * along);
				if (i > 0)
				{
					mTrailVertices.Add(.(lastLeft, lastColor, .(0, lastAlong)));
					mTrailVertices.Add(.(lastRight, lastColor, .(1, lastAlong)));
					mTrailVertices.Add(.(right, packed, .(1, along)));
					mTrailVertices.Add(.(lastLeft, lastColor, .(0, lastAlong)));
					mTrailVertices.Add(.(right, packed, .(1, along)));
					mTrailVertices.Add(.(left, packed, .(0, along)));
				}
				lastLeft = left;
				lastRight = right;
				lastColor = packed;
				lastAlong = along;
			}
		}
		let count = (uint32)Math.Min(mTrailVertices.Count, (int)bgfx.get_avail_transient_vertex_buffer((uint32)mTrailVertices.Count, &Gfx.SpriteLayout)) / 3 * 3;
		if (count == 0)
			return;
		bgfx.TransientVertexBuffer buffer = default;
		bgfx.alloc_transient_vertex_buffer(&buffer, count, &Gfx.SpriteLayout);
		Internal.MemCpy(buffer.data, mTrailVertices.Ptr, (int)count * sizeof(SpriteVertex));
		bgfx.set_transient_vertex_buffer(0, &buffer, 0, count);
		let program = BindParticles(emitter, draw.center, true);
		// A trail fades along its length, so a solid emitter's are blended too.
		bgfx.set_state(ParticleState(emitter.blend == .Glow ? .Glow : .Blend), 0);
		bgfx.submit(view, program, 0, 0xff);
		DrawCalls++;
		Triangles += (int32)count / 3;
	}

	/// Particles that are models: drawn as the simple particles are (SubmitMeshInstances), with the emitter's texture.
	void SubmitParticleMeshes(uint16 view, ParticleDraw draw)
	{
		let emitter = draw.state.emitter;
		let mesh = Assets.GetMesh(emitter.mesh);
		if (mesh == null || !mesh.HasGpuData)
			return;
		let particles = draw.state.particles;
		let count = (int32)bgfx.get_avail_instance_data_buffer((uint32)particles.Count, (uint16)sizeof(InstanceData));
		InstancesDropped += particles.Count - count;
		if (count <= 0)
			return;
		bgfx.InstanceDataBuffer buffer = default;
		bgfx.alloc_instance_data_buffer(&buffer, (uint32)count, (uint16)sizeof(InstanceData));
		let data = (InstanceData*)buffer.data;
		for (int i < count)
		{
			let p = particles[i];
			ParticleNow(emitter, p, let size, var color);
			// It tumbles round an axis of its own.
			let axis = Vector3(Math.Sin(p.random * 40), Math.Cos(p.random * 70), Math.Sin(p.random * 110 + 1)).Normalized;
			var world = Matrix4.TRS(p.position, Quaternion.AngleAxis(p.angle, axis), .(size));
			if (!emitter.worldSpace)
				world = draw.origin * world;
			color.r *= emitter.brightness;
			color.g *= emitter.brightness;
			color.b *= emitter.brightness;
			data[i] = .() { world = world, color = color };
		}
		let texture = emitter.texture == "builtin:particle/soft" ? Gfx.WhiteTexture : Assets.GetTexture(emitter.texture);
		SubmitMeshInstances(view, mesh, &buffer, count, draw.center, !emitter.lit, texture, ParticleState(emitter.blend));
	}
}
