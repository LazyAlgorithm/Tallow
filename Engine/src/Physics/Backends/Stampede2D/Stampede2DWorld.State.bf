using System;
using System.Collections;
using Stampede2D;
using Stampede2D.Bodies;
using Stampede2D.Joints;

namespace Tallow;

/// Exact state: Stampede's own bytes, then the contacts published last (a sleeping pair keeps its last geometry).
extension Stampede2DPhysicsWorld
{
	const uint32 StateMagic = 0x31533253; // "S2S1"
	const int StateHeader = 8;

	public override bool CanLockstep => true;

	public override bool SaveState(List<uint8> into, bool shared)
	{
		into.Count = Math.Max(into.Capacity, StateHeader);
		var length = mWorld.SaveState(.(into.Ptr + StateHeader, into.Count - StateHeader));
		if (length < 0)
		{
			into.Count = StateHeader + mWorld.StateSize;
			length = mWorld.SaveState(.(into.Ptr + StateHeader, into.Count - StateHeader));
			if (length < 0) return false;
		}
		var magic = StateMagic;
		var size = (uint32)length;
		Internal.MemCpy(into.Ptr, &magic, 4);
		Internal.MemCpy(into.Ptr + 4, &size, 4);
		into.Count = StateHeader + length;
		into.AddRange(.((uint8*)mPublishedContacts.Ptr, mPublishedContacts.Count * sizeof(PhysicsContact2D)));
		return true;
	}

	public override bool RestoreState(Span<uint8> state, Dictionary<uint32, uint32> handles)
	{
		if (state.Length < StateHeader) return false;
		uint32 magic = 0, size = 0;
		Internal.MemCpy(&magic, state.Ptr, 4);
		Internal.MemCpy(&size, state.Ptr + 4, 4);
		let rest = state.Length - StateHeader - (int)size;
		if (magic != StateMagic || rest < 0 || rest % sizeof(PhysicsContact2D) != 0 ||
			!mWorld.RestoreState(state.Slice(StateHeader, (int)size)))
			return false;
		if (handles != null) Adopt(handles);

		mPublishedContacts.Clear();
		mContactSummaries.Clear();
		for (int at = StateHeader + (int)size; at < state.Length; at += sizeof(PhysicsContact2D))
		{
			PhysicsContact2D contact = default;
			Internal.MemCpy(&contact, state.Ptr + at, sizeof(PhysicsContact2D));
			if (handles != null)
			{
				if (!handles.TryGetValue(contact.bodyA, out contact.bodyA) || !handles.TryGetValue(contact.bodyB, out contact.bodyB))
					continue;
				if (contact.bodyA > contact.bodyB)
				{
					Swap!(contact.bodyA, contact.bodyB);
					Swap!(contact.colliderA, contact.colliderB);
					contact.normal = .(-contact.normal.x, -contact.normal.y);
				}
			}
			mPublishedContacts.Add(contact);
			mContactSummaries[.() { bodyA = contact.bodyA, bodyB = contact.bodyB, colliderA = contact.colliderA,
				colliderB = contact.colliderB, sensor = contact.sensor != 0 }] = contact;
		}
		SortContacts();
		return true;
	}

	/// The world is another machine's now: gives its bodies and joints this one's tokens (the solver goes by slots, not
	/// tokens) and points the handles here at them. What only one side had is dropped.
	void Adopt(Dictionary<uint32, uint32> handles)
	{
		let storage = mWorld.[Friend]storage;
		let shapes = mWorld.[Friend]shapes;
		let joints = mWorld.[Friend]joints;
		for (int i < joints.tokens.Count)
			if (joints.metas[i].active && !handles.ContainsKey(joints.tokens[i]))
				mWorld.TryDestroyJoint(JointId((uint32)i, joints.metas[i].generation));
		for (int i < storage.tokens.Count)
			if (storage.active[i] && !handles.ContainsKey(storage.tokens[i]))
				mWorld.TryDestroyBody(storage.GetId(i));

		let bodyAt = scope Dictionary<uint32, int>();
		for (int i < storage.tokens.Count)
		{
			if (!storage.active[i]) continue;
			storage.tokens[i] = handles[storage.tokens[i]];
			bodyAt[storage.tokens[i]] = i;
		}
		let jointAt = scope Dictionary<uint32, int>();
		for (int i < joints.tokens.Count)
		{
			if (!joints.metas[i].active) continue;
			joints.tokens[i] = handles[joints.tokens[i]];
			jointAt[joints.tokens[i]] = i;
		}
		let pairs = mWorld.[Friend]pairStates;
		for (int i < pairs.Count)
		{
			var pair = pairs[i];
			if (handles.TryGetValue(pair.tokenA, let a)) pair.tokenA = a;
			if (handles.TryGetValue(pair.tokenB, let b)) pair.tokenB = b;
			pairs[i] = pair;
		}

		let gone = scope List<uint32>();
		for (let token in mJoints.Keys)
			if (!jointAt.ContainsKey(token)) gone.Add(token);
		for (let token in gone) ForgetJoint(token);
		gone.Clear();
		for (let token in mBodies.Keys)
			if (!bodyAt.ContainsKey(token)) gone.Add(token);
		for (let token in gone)
		{
			let body = mBodies[token];
			while (!body.joints.IsEmpty) ForgetJoint(body.joints.Back);
			mBodies.Remove(token);
			delete body;
		}
		let bodyIn = scope Dictionary<int, Body>();
		for (let (token, body) in mBodies)
		{
			let slot = bodyAt[token];
			body.id = storage.GetId(slot);
			bodyIn[slot] = body;
		}
		for (int i < shapes.metas.Count)
		{
			let meta = shapes.metas[i];
			if (!meta.active) continue;
			if (!bodyIn.TryGetValue(meta.bodyIndex, let body) || meta.colliderIndex >= body.colliders.Count) continue;
			var collider = body.colliders[meta.colliderIndex];
			collider.shape = .((uint32)i, meta.generation);
			body.colliders[meta.colliderIndex] = collider;
		}
		for (let token in scope List<uint32>(mJoints.Keys))
		{
			var joint = mJoints[token];
			let slot = jointAt[token];
			joint.id = .((uint32)slot, joints.metas[slot].generation);
			mJoints[token] = joint;
		}
	}
}
