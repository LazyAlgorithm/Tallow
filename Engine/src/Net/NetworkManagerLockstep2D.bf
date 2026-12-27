using System;
using System.Collections;

namespace Tallow;

/// Lockstep for 2D physics. The 2D engines number their bodies themselves, differently on every machine, so the server
/// sends its whole 2D world with a name for each body and joint that is the same everywhere, and a client takes the
/// world up under its own numbers (PhysicsWorld2D.RestoreState).
///
/// Screen Edges 2D follow each machine's own camera and window, so they only suit lockstep games in which every machine
/// sees the same picture.
extension NetworkManager
{
	/// Whether a lockstep session can run this scene's 2D bodies (true with none).
	public static bool Lockstep2D(Scene scene) => !PhysicsNetwork2D.HasBodies(scene) || (scene.Physics2D?.CanLockstep ?? true);

	/// Changes when bodies or joints come or go, in either world: snapshots from before no longer fit.
	uint32 LockstepGeneration => mScene.Physics.BodyGeneration + mScene.Bodies2D.Changes;

	/// What to call one body (0), extra body (1) or joint (2) of an object on every machine. False for an object only
	/// this machine has.
	bool SharedName(Entity entity, uint8 kind, uint64 sub, out uint64 name)
	{
		name = 0;
		uint64 hash = 14695981039346656037UL;
		let link = mScene.World.IsAlive(entity) ? mScene.World.Get<ObjectLink>(entity) : null;
		if (link == null || link.gameObject == null || link.gameObject.IsDestroyed || !NetworkSync.[Friend]Everywhere(this, link.gameObject))
			return false;
		void Add(uint64 value)
		{
			for (int shift = 0; shift < 64; shift += 8)
				hash = (hash ^ (uint8)(value >> shift)) * 1099511628211UL;
		}
		Add(kind);
		Add(sub);
		var at = link.gameObject.Transform;
		for (; at != null; at = at.Parent)
		{
			let identity = at.GameObject.GetComponent<NetworkIdentity>();
			if (identity.IsValid)
			{
				Add(identity.NetId);
				name = hash;
				return true;
			}
			if (at.GameObject.Id < SceneIdLimit)
				break;
			Add(at.Parent != null ? (uint64)at.Parent.Children.IndexOf(at) + 1 : 0);
		}
		if (at == null)
			return false;
		Add((uint64)1 << 32 | at.GameObject.Id);
		name = hash;
		return true;
	}

	void SharedHandles(List<(uint64 name, uint32 handle)> into)
	{
		let bodies = mScene.Bodies2D;
		for (let (body, binding) in bodies.[Friend]mBodies)
			if (SharedName(binding.entity, 0, 0, let name))
				into.Add((name, body));
		for (let (body, binding) in bodies.[Friend]mAuxiliary)
			if (SharedName(binding.entity, 1, binding.key, let name))
				into.Add((name, body));
		for (let (joint, owned) in mScene.OwnedJoints2D.[Friend]mOwned)
			if (SharedName(owned.entity, 2, 0, let name))
				into.Add((name, joint));
	}

	/// Server: the whole 2D world, after the 3D state (SendLockstepState).
	void WriteLockstep2D()
	{
		List<uint8> state = scope .();
		if (mScene.Physics2D == null || !mScene.Physics2D.CanLockstep || !PhysicsNetwork2D.HasBodies(mScene) || !mScene.Physics2D.SaveState(state, true))
		{
			mWriter.Write<int32>(0);
			return;
		}
		List<(uint64 name, uint32 handle)> names = scope .();
		SharedHandles(names);
		mWriter.Write((int32)state.Count);
		mWriter.Data.AddRange(state);
		mWriter.Write((int32)names.Count);
		for (let entry in names)
		{
			mWriter.Write(entry.name);
			mWriter.Write(entry.handle);
		}
	}

	/// Client: reads what WriteLockstep2D wrote. False when it is not whole.
	static bool ReadLockstep2D(ref NetReader reader, List<uint8> state, Dictionary<uint64, uint32> names)
	{
		let size = reader.Read<int32>();
		if (!reader.Ok || size < 0 || size > reader.Remaining)
			return false;
		if (size == 0)
			return true;
		state.AddRange(Span<uint8>(reader.Start + reader.Position, size));
		reader.Skip(size);
		let count = reader.Read<int32>();
		if (!reader.Ok || count < 0 || count > reader.Remaining / 12)
			return false;
		for (int i < count)
		{
			let name = reader.Read<uint64>();
			names[name] = reader.Read<uint32>();
		}
		return reader.Ok;
	}

	/// Client: takes the server's 2D world up in place of its own.
	bool TakeLockstep2D(List<uint8> state, Dictionary<uint64, uint32> names)
	{
		if (state.IsEmpty)
			return true;
		if (mScene.Physics2D == null)
			return false;
		List<(uint64 name, uint32 handle)> mine = scope .();
		SharedHandles(mine);
		Dictionary<uint32, uint32> handles = scope .();
		for (let entry in mine)
			if (names.TryGetValue(entry.name, let theirs))
				handles[theirs] = entry.handle;
		if (!mScene.Physics2D.RestoreState(state, handles))
			return false;
		mScene.PoseCoordinator.PublishPlanar();
		return true;
	}

	/// This machine's own 2D world as it was after a tick (see SaveExactAt).
	bool RestorePlanar(List<uint8> state)
	{
		if (state == null || state.IsEmpty)
			return true;
		if (mScene.Physics2D == null || !mScene.Physics2D.RestoreState(state))
			return false;
		mScene.PoseCoordinator.PublishPlanar();
		return true;
	}
}
