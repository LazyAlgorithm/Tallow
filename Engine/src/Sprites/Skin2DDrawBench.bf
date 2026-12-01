using System;
using System.IO;
using System.Collections;
using System.Diagnostics;
using Bgfx;

namespace Tallow;

/// D11a: `--skin2d-bench gpu --skin2d-shader <folder>` (tools/skin2d_bench.py). Draws the generated rigs into an
/// offscreen 1920x1080 target twice over: with the sprite pass (CPU skinning, per camera), and with a prototype that
/// solves each pose once and skins in a vertex shader. Then reads both pictures back and compares them.
///
/// The prototype is the GPU path's best case and is not part of the engine: one indexed draw per skeleton from a
/// buffer built once, in setup draw order, with no attachment or draw order changes, no culling bounds, no sorting
/// against other sprites, no lighting, and at most 64 bones.
class Skin2DDrawBenchApp : Application
{
	const int32 ViewWidth = 1920;
	const int32 ViewHeight = 1080;
	const int WarmFrames = 30;
	const int SampleFrames = 150;
	const uint16 FirstView = 200, BlitView = 204;
	const int MaxBones = 64;

	[CRepr]
	struct GpuVertex
	{
		/// Bone-space positions of the four influences.
		public float[8] local;
		public float[4] weight;
		public float[4] bone;
		public Vector2 uv;
		public uint32 color;
	}

	struct Phase
	{
		public int size;
		public int count;
		public int cameras;
		public bool gpu;
	}

	public int32 Result;

	Skin2DStage.Stage mStage ~ delete _;
	List<Phase> mPhases = new .() ~ delete _;
	int mPhase = -1;
	int mFrame;
	String mDir = new .() ~ delete _;
	String mProject = new .() ~ delete _;
	String mShaders = new .() ~ delete _;
	bool mVsyncOff;

	bgfx.VertexLayout mLayout;
	bgfx.ProgramHandle mProgram = .() { idx = uint16.MaxValue };
	bgfx.UniformHandle mBones = .() { idx = uint16.MaxValue };
	bgfx.UniformHandle mParams = .() { idx = uint16.MaxValue };
	bgfx.FrameBufferHandle mTarget = .() { idx = uint16.MaxValue };
	bgfx.TextureHandle[2] mReadback;
	bgfx.VertexBufferHandle[3] mVertices;
	bgfx.IndexBufferHandle[3] mIndices;
	int32[3] mVertexCounts;
	int32[3] mIndexCounts;
	/// Each actor's bone matrices, two rows a bone, as solved this frame.
	List<Vector4> mPoses = new .() ~ delete _;
	List<uint8>[2] mPixels = .(new .(), new .()) ~ { delete _[0]; delete _[1]; };
	uint32 mReady;

	List<double> mAnimate = new .() ~ delete _;
	List<double> mApp = new .() ~ delete _;
	List<double> mSubmit = new .() ~ delete _;
	List<double> mGpu = new .() ~ delete _;
	double mAnimated;
	List<double> mWhole = new .() ~ delete _;
	int64 mLast;
	int64 mUpload;
	int mDraws;

	protected override bool LoadsPlayerQuality => false;

	public this()
	{
		Title.Set("2D skinning bench");
		Width = 1280;
		Height = 720;
		for (int i < 2)
			mReadback[i] = .() { idx = uint16.MaxValue };
		for (int i < 3)
		{
			mVertices[i] = .() { idx = uint16.MaxValue };
			mIndices[i] = .() { idx = uint16.MaxValue };
		}
	}

	void Fail(StringView what)
	{
		Console.WriteLine(scope $"FAIL: skin2d-draw-bench: {what}");
		Result = 1;
		Close();
	}

	protected override bool OnInit()
	{
		if (!GetArg("--skin2d-shader", mShaders))
		{
			Console.WriteLine("FAIL: skin2d-draw-bench: --skin2d-shader <folder> is needed (run tools/skin2d_bench.py)");
			Result = 1;
			return false;
		}
		let vertex = Gfx.LoadShaderFile(scope $"{mShaders}/{Gfx.ShaderFolder}/vs_skin2d.bin");
		if (!vertex.Valid)
		{
			Console.WriteLine(scope $"FAIL: skin2d-draw-bench: no vs_skin2d.bin for {Gfx.ShaderFolder}");
			Result = 1;
			return false;
		}
		mProgram = bgfx.create_program(vertex, Gfx.LoadShader("fs_sprite"), true);
		mBones = bgfx.create_uniform("u_bones2d", .Vec4, MaxBones * 2);
		mParams = bgfx.create_uniform("u_skinParams", .Vec4, 1);
		bgfx.vertex_layout_begin(&mLayout, .Noop);
		bgfx.vertex_layout_add(&mLayout, .Position, 4, .Float, false, false);
		bgfx.vertex_layout_add(&mLayout, .TexCoord1, 4, .Float, false, false);
		bgfx.vertex_layout_add(&mLayout, .Weight, 4, .Float, false, false);
		bgfx.vertex_layout_add(&mLayout, .TexCoord2, 4, .Float, false, false);
		bgfx.vertex_layout_add(&mLayout, .TexCoord0, 2, .Float, false, false);
		bgfx.vertex_layout_add(&mLayout, .Color0, 4, .Uint8, true, false);
		bgfx.vertex_layout_end(&mLayout);
		if (!mProgram.Valid || mLayout.stride != sizeof(GpuVertex))
		{
			Console.WriteLine("FAIL: skin2d-draw-bench: could not make the skinning program");
			Result = 1;
			return false;
		}
		mTarget = bgfx.create_frame_buffer((uint16)ViewWidth, (uint16)ViewHeight, .BGRA8, (uint64)bgfx.TextureFlags.Rt);
		for (int i < 2)
		{
			mReadback[i] = bgfx.create_texture_2d((uint16)ViewWidth, (uint16)ViewHeight, false, 1, .BGRA8,
				(uint64)bgfx.TextureFlags.BlitDst | (uint64)bgfx.TextureFlags.ReadBack, null, 0);
			mPixels[i].Count = ViewWidth * ViewHeight * 4;
		}

		mDir.Set(scope $"{Path.GetTempPath(.. scope .())}tallow-d11a-skin2d-draw-{Process.CurrentId}");
		Directory.CreateDirectory(mDir).IgnoreError();
		mProject.Set(Assets.ProjectPath);
		Assets.ProjectPath.Set(mDir);
		SpriteAssets.Invalidate();
		if (!Skin2DStage.WriteInputs(mDir))
		{
			Console.WriteLine("FAIL: skin2d-draw-bench: could not write the rigs");
			Result = 1;
			return false;
		}
		for (int i < 3)
			if (!BuildMesh(i))
			{
				Console.WriteLine("FAIL: skin2d-draw-bench: could not build a mesh");
				Result = 1;
				return false;
			}
		for (int size < 3)
			for (let count in int[3](1, 20, 100))
				for (let cameras in int[3](1, 2, 4))
					for (int gpu < 2)
						mPhases.Add(.() { size = size, count = count, cameras = cameras, gpu = gpu == 1 });
		Tallow.Profiler.Enabled = true;
		bgfx.set_debug((uint32)bgfx.DebugFlags.Profiler, .() { idx = uint16.MaxValue }, 0);
		let caps = bgfx.get_caps();
		Console.WriteLine(scope $"skin2d-draw-bench: adapter vendor {caps.vendorId:X4} device {caps.deviceId:X4}");
		Console.WriteLine(scope $"skin2d-draw-bench: renderer {StringView(bgfx.get_renderer_name(bgfx.get_renderer_type()))}, target {ViewWidth}x{ViewHeight}, median of {SampleFrames} frames");
		Console.WriteLine("| rig | skeletons | cameras | path | animator ms | app CPU ms | whole frame ms | render submit ms | GPU ms | draws | upload KiB | differing / covered pixels |");
		Console.WriteLine("|---|---|---|---|---|---|---|---|---|---|---|---|");
		return true;
	}

	/// The default skin's attachments in setup draw order as one indexed mesh.
	bool BuildMesh(int size)
	{
		let rig = Rig2D.Get(scope $"{Skin2DStage.Sizes[size].name}.trig2d");
		if (rig == null || rig.bones.Count > MaxBones)
			return false;
		let state = scope Rig2DPose();
		state.Reset(rig);
		let vertices = scope List<GpuVertex>();
		let indices = scope List<uint32>();
		for (let slot in state.order)
		{
			// The generated rigs have one skin holding one attachment per slot, in slot order.
			let attachment = rig.skins[0].attachments[slot];
			let first = (uint32)vertices.Count;
			let tint = rig.slots[slot].color;
			let color = (uint32)(tint.r * 255) | ((uint32)(tint.g * 255) << 8) | ((uint32)(tint.b * 255) << 16) | ((uint32)(tint.a * 255) << 24);
			for (let vertex in attachment.vertices)
			{
				GpuVertex v = default;
				for (int i < vertex.count)
				{
					let influence = attachment.influences[vertex.start + i];
					v.local[i * 2] = influence.local.x;
					v.local[i * 2 + 1] = influence.local.y;
					v.weight[i] = influence.weight;
					v.bone[i] = influence.bone;
				}
				v.uv = vertex.uv;
				v.color = color;
				vertices.Add(v);
			}
			for (let index in attachment.triangles)
				indices.Add(first + (uint32)index);
		}
		mVertexCounts[size] = (int32)vertices.Count;
		mIndexCounts[size] = (int32)indices.Count;
		mVertices[size] = bgfx.create_vertex_buffer(bgfx.copy(vertices.Ptr, (uint32)(vertices.Count * sizeof(GpuVertex))), &mLayout, 0);
		mIndices[size] = bgfx.create_index_buffer(bgfx.copy(indices.Ptr, (uint32)(indices.Count * 4)), (uint16)bgfx.BufferFlags.Index32);
		return mVertices[size].Valid && mIndices[size].Valid;
	}

	protected override void OnShutdown()
	{
		DeleteAndNullify!(mStage);
		for (int i < 3)
		{
			if (mVertices[i].Valid) bgfx.destroy_vertex_buffer(mVertices[i]);
			if (mIndices[i].Valid) bgfx.destroy_index_buffer(mIndices[i]);
		}
		for (let texture in mReadback)
			if (texture.Valid) bgfx.destroy_texture(texture);
		if (mTarget.Valid) bgfx.destroy_frame_buffer(mTarget);
		if (mBones.Valid) bgfx.destroy_uniform(mBones);
		if (mParams.Valid) bgfx.destroy_uniform(mParams);
		if (mProgram.Valid) bgfx.destroy_program(mProgram);
		if (!mDir.IsEmpty)
		{
			Assets.ProjectPath.Set(mProject);
			SpriteAssets.Invalidate();
			Directory.DelTree(mDir).IgnoreError();
		}
	}

	protected override void OnUpdate()
	{
		if (!mVsyncOff)
		{
			Gfx.SetVsync(false);
			mVsyncOff = true;
		}
		// The comparison frames hold the last pose still.
		if (mStage == null || mFrame >= WarmFrames + SampleFrames)
			return;
		let from = Stopwatch.GetTimestamp();
		mStage.Advance(1.0f / 60);
		mAnimated = (Stopwatch.GetTimestamp() - from) / 1000.0;
	}

	/// Camera `index` of `cameras`: its part of the target and a view of the grid with square pixels. Each looks from a
	/// little further along, so a path that drew one camera's vertices for another would not match.
	void SetCamera(int index, int cameras, out CameraData camera, out Frustum frustum)
	{
		let width = cameras == 1 ? ViewWidth : ViewWidth / 2;
		let height = cameras == 4 ? ViewHeight / 2 : ViewHeight;
		let halfWidth = 17.8f;
		Skin2DStage.Stage.Aim(index * 1.5f, index * -0.7f, halfWidth, halfWidth * height / width, out camera, out frustum);
		let view = (uint16)(FirstView + index);
		let name = StringView("Skin2D");
		bgfx.set_view_name(view, name.Ptr, (int32)name.Length);
		bgfx.set_view_frame_buffer(view, mTarget);
		bgfx.set_view_rect(view, (int16)((index % 2) * width), (int16)((index / 2) * height), (uint16)width, (uint16)height, 0, 1);
		bgfx.set_view_clear(view, (uint16)bgfx.ClearFlags.Color, 0x000000FF, 1, 0);
		var viewMatrix = camera.view;
		var projection = camera.projection;
		bgfx.set_view_transform(view, &viewMatrix, &projection);
		bgfx.set_view_mode(view, .Sequential);
		bgfx.touch(view);
	}

	void DrawCpu(Phase phase)
	{
		mUpload = 0;
		mDraws = 0;
		for (int i < phase.cameras)
		{
			SetCamera(i, phase.cameras, let camera, let frustum);
			if (!SpritePass.Gather(mStage.scene, camera, frustum, mStage.view))
				continue;
			SpritePass.Submit((uint16)(FirstView + i));
			mUpload += SpritePass.VertexCount * sizeof(SpriteVertex);
			mDraws += SpritePass.BatchCount;
		}
	}

	void DrawGpu(Phase phase)
	{
		mUpload = 0;
		mDraws = 0;
		int bones = Skin2DStage.Sizes[phase.size].bones;
		float metres = 0;
		mPoses.Clear();
		for (let actor in mStage.actors)
		{
			let state = actor.GetComponent<Skeleton2D>().Runtime;
			let rig = state.Evaluate();
			metres = 1.0f / rig.pixelsPerUnit;
			for (let m in state.Pose.world)
			{
				mPoses.Add(.(m.a, m.c, m.tx, 0));
				mPoses.Add(.(m.b, m.d, m.ty, 0));
			}
		}
		for (int i < phase.cameras)
		{
			SetCamera(i, phase.cameras, ?, ?);
			for (int actor < mStage.actors.Count)
			{
				var world = mStage.actors[actor].Transform.LocalToWorld;
				Vector4 parameters = .(metres, 0, 0, 0);
				Vector4 surface = .(0, 0, 0, 0);
				bgfx.set_transform(&world, 1);
				bgfx.set_uniform(mBones, &mPoses[actor * bones * 2], (uint16)(bones * 2));
				bgfx.set_uniform(mParams, &parameters, 1);
				bgfx.set_uniform(RenderResources.uSurface, &surface, 1);
				bgfx.set_vertex_buffer(0, mVertices[phase.size], 0, (uint32)mVertexCounts[phase.size]);
				bgfx.set_index_buffer(mIndices[phase.size], 0, (uint32)mIndexCounts[phase.size]);
				bgfx.set_texture(0, RenderResources.sAlbedo, Gfx.WhiteTexture, uint32.MaxValue);
				bgfx.set_state(SpritePass.StateFor(.Straight), 0);
				bgfx.submit((uint16)(FirstView + i), mProgram, 0, 0xff);
				mUpload += bones * 2 * sizeof(Vector4);
				mDraws++;
			}
		}
	}

	protected override void OnRender()
	{
		if (Result != 0)
			return;
		if (mStage == null)
		{
			Start();
			return;
		}
		let phase = mPhases[mPhase];
		let compared = mFrame - WarmFrames - SampleFrames;
		if (compared < 0)
		{
			let from = Stopwatch.GetTimestamp();
			if (phase.gpu)
				DrawGpu(phase);
			else
				DrawCpu(phase);
			let app = (Stopwatch.GetTimestamp() - from) / 1000.0;
			if (mFrame++ >= WarmFrames)
				Sample(app);
			else
				mLast = Stopwatch.GetTimestamp();
			return;
		}
		// CPU phases end here. A GPU phase draws both paths at the same pose and compares the pictures.
		if (!phase.gpu)
		{
			Report(phase, "-");
			Start();
			return;
		}
		mFrame++;
		switch (compared)
		{
		case 0, 1:
			let uploaded = mUpload;
			let draws = mDraws;
			if (compared == 0)
				DrawCpu(phase);
			else
				DrawGpu(phase);
			if (compared == 0)
			{
				mUpload = uploaded;
				mDraws = draws;
			}
			Copy(compared);
		case 2:
			mReady = 0;
			for (int i < 2)
			{
				var region = Whole(mReadback[i]);
				let ready = bgfx.read_texture(&region, mPixels[i].Ptr);
				if (ready > mReady)
					mReady = ready;
			}
		default:
			if (bgfx.get_stats().gpuFrameNum >= mReady && compared > 6)
				Compare(phase);
			else if (compared > 600)
				Fail("the pictures were never read back");
		}
	}

	bgfx.TextureRegion Whole(bgfx.TextureHandle texture)
	{
		bgfx.TextureRegion region = default;
		region.handle = texture;
		region.width = (uint16)ViewWidth;
		region.height = (uint16)ViewHeight;
		region.depth = 1;
		return region;
	}

	void Copy(int into)
	{
		var to = Whole(mReadback[into]);
		var from = Whole(bgfx.get_texture(mTarget, 0));
		bgfx.touch(BlitView);
		bgfx.blit(BlitView, &to, &from);
	}

	void Compare(Phase phase)
	{
		int covered = 0, differing = 0;
		for (int pixel < ViewWidth * ViewHeight)
		{
			bool lit = false, differs = false;
			for (int c < 3)
			{
				int a = mPixels[0][pixel * 4 + c], b = mPixels[1][pixel * 4 + c];
				lit |= a > 8 || b > 8;
				differs |= Math.Abs(a - b) > 8;
			}
			if (lit)
				covered++;
			if (differs)
				differing++;
		}
		Report(phase, scope $"{differing} / {covered}");
		if (covered == 0 || differing * 1000 > covered)
		{
			Fail("the GPU prototype does not draw what the sprite pass draws");
			return;
		}
		Start();
	}

	void Sample(double app)
	{
		mAnimate.Add(mAnimated);
		mApp.Add(app);
		let now = Stopwatch.GetTimestamp();
		mWhole.Add((now - mLast) / 1000.0);
		mLast = now;
		let stats = bgfx.get_stats();
		if (stats == null)
			return;
		if (stats.cpuTimerFreq > 0)
			mSubmit.Add((double)(stats.cpuTimeEnd - stats.cpuTimeBegin) * 1000.0 / stats.cpuTimerFreq);
		if (stats.gpuTimerFreq <= 0 || stats.viewStats == null)
			return;
		double gpu = 0;
		bool any = false;
		for (int i < stats.numViews)
		{
			var view = ref stats.viewStats[i];
			if (view.view >= FirstView && view.view < BlitView)
			{
				gpu += (double)(view.gpuTimeEnd - view.gpuTimeBegin) * 1000.0 / stats.gpuTimerFreq;
				any = true;
			}
		}
		if (any)
			mGpu.Add(gpu);
	}

	void Report(Phase phase, StringView pixels)
	{
		if (mGpu.Count < SampleFrames / 2)
		{
			Fail("no GPU timing");
			return;
		}
		let expected = phase.cameras * (phase.gpu ? phase.count : 1);
		if (mDraws != expected)
		{
			Fail(scope $"{mDraws} draws, expected {expected}");
			return;
		}
		Console.WriteLine(scope $"| {Skin2DStage.Sizes[phase.size].name} | {phase.count} | {phase.cameras} | {phase.gpu ? "GPU prototype" : "CPU"} | {VectorBench.Median(mAnimate):0.000} | {VectorBench.Median(mApp):0.000} | {VectorBench.Median(mWhole):0.000} | {VectorBench.Median(mSubmit):0.000} | {VectorBench.Median(mGpu):0.0000} | {mDraws} | {mUpload / 1024.0:0.0} | {pixels} |");
	}

	void Start()
	{
		DeleteAndNullify!(mStage);
		if (++mPhase >= mPhases.Count)
		{
			Console.WriteLine("D11a skin2d-draw-bench RESULT PASS");
			Close();
			return;
		}
		let phase = mPhases[mPhase];
		mStage = new Skin2DStage.Stage(Skin2DStage.Sizes[phase.size].name, phase.count);
		mAnimate.Clear();
		mApp.Clear();
		mSubmit.Clear();
		mGpu.Clear();
		mWhole.Clear();
		mFrame = 0;
		mAnimated = 0;
	}
}
