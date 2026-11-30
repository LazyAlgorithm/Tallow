using System;
using System.Collections;

namespace Tallow;

/// Exact physics snapshots C# gameplay can hold: a handle per snapshot, made from the scene's physics world and
/// put back later. The engine's own network rollback uses the same PhysicsWorld.SaveExact/RestoreExact machinery.
/// Handles belong to one Play session and are freed when the scene stops.
[CSharpExpose]
static class PhysicsSnapshots
{
	/// Snapshots in capture order; handle is index + 1. A freed slot stays (null) so old handles never alias new
	/// snapshots.
	static List<void*> sStates = new .() ~ delete _;
	static Scene sOwner;
	static uint64 sSession;

	/// Takes an exact snapshot of the scene's physics world, or 0 when it has none or is mid-step.
	[CSharpExpose]
	public static int32 Capture(uint64 session)
	{
		let scene = CSharpRuntime.PhysicsScene(session);
		if (scene == null || scene.Physics == null)
			return 0;
		EnsureOwner(scene, session);
		let state = scene.Physics.SaveExact(null);
		if (state == null)
			return 0;
		sStates.Add(state);
		return (int32)sStates.Count;
	}

	/// Whether the handle still names a snapshot in this session.
	[CSharpExpose]
	public static bool Exists(uint64 session, int32 handle) => StateAt(session, handle) != null;

	/// The snapshot's size in bytes in the backend's byte form.
	[CSharpExpose]
	public static int32 Size(uint64 session, int32 handle)
	{
		let state = StateAt(session, handle);
		let scene = CSharpRuntime.PhysicsScene(session);
		return state != null && scene != null && scene.Physics != null ? (int32)scene.Physics.ExactSize(state) : 0;
	}

	/// Puts the snapshot's bodies, contacts and constraints back, and every body's transform with them. False when
	/// the snapshot has gone, the body configuration changed, or the physics world is mid-step.
	[CSharpExpose]
	public static bool Restore(uint64 session, int32 handle)
	{
		let state = StateAt(session, handle);
		let scene = CSharpRuntime.PhysicsScene(session);
		return state != null && scene != null && scene.Physics != null && scene.Physics.RestoreExact(state);
	}

	/// Writes the snapshot in the backend's byte form into `into`, returning the whole snapshot's size: the first
	/// `into.Length` bytes are written when that is smaller.
	[CSharpExpose]
	public static int32 WriteBytes(uint64 session, int32 handle, Span<uint8> into)
	{
		let state = StateAt(session, handle);
		let scene = CSharpRuntime.PhysicsScene(session);
		return state != null && scene != null && scene.Physics != null ?
			(int32)scene.Physics.ExactToBytes(state, into) : 0;
	}

	/// A snapshot from bytes WriteBytes wrote, or 0 when they are damaged or use another backend's form.
	[CSharpExpose]
	public static int32 FromBytes(uint64 session, Span<uint8> data)
	{
		let scene = CSharpRuntime.PhysicsScene(session);
		if (scene == null || scene.Physics == null || data.Length == 0)
			return 0;
		EnsureOwner(scene, session);
		let state = scene.Physics.ExactFromBytes(data);
		if (state == null)
			return 0;
		sStates.Add(state);
		return (int32)sStates.Count;
	}

	/// Frees the handle's snapshot; later calls with it do nothing.
	[CSharpExpose]
	public static void Free(uint64 session, int32 handle)
	{
		let scene = CSharpRuntime.PhysicsScene(session);
		if (scene == null || scene.Physics == null || session != sSession ||
			handle <= 0 || handle > sStates.Count)
			return;
		let state = sStates[handle - 1];
		if (state == null)
			return;
		scene.Physics.FreeExact(state);
		sStates[handle - 1] = null;
	}

	/// Frees every snapshot before the scene stops or is emptied. Called by CSharpRuntime.
	public static void Forget(Scene scene)
	{
		if (sStates.Count > 0 && scene != null && scene.Physics != null)
		{
			for (let state in sStates)
				if (state != null)
					scene.Physics.FreeExact(state);
		}
		sStates.Clear();
		sOwner = null;
		sSession = 0;
	}

	static void EnsureOwner(Scene scene, uint64 session)
	{
		if (sOwner == scene && sSession == session)
			return;
		// Forget normally runs before the scene changes. If it was missed, drop the handles rather than touch a
		// scene that may already be gone; the physics world's own teardown releases its state recorder.
		sStates.Clear();
		sOwner = scene;
		sSession = session;
	}

	static void* StateAt(uint64 session, int32 handle)
	{
		if (session != sSession || handle <= 0 || handle > sStates.Count)
			return null;
		return sStates[handle - 1];
	}
}
