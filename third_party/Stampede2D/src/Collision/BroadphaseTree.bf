using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D.Collision;

// Broadphase over two AABBTrees (static / non-static) keyed by body slot. A
// proxy stores a fat AABB (the exact interval, BroadphaseMargin around the body,
// plus FatSlack) and is only reinserted once the exact interval leaves it.
// Candidates from the tree are re-tested against the exact interval, and the
// final sort emits ascending canonical pairKeys, independent of tree shape.
public class BroadphaseTree
{
	// Extra room around the exact interval before a proxy must be reinserted.
	public const float FatSlack = 0.15f;

	// Canonical pair key: lower slot index in the high half, higher in the low
	// half, matching ContactManifold.ComputePairKey's packing.
	public static uint64 MakePairKey(int indexA, int indexB)
	{
		uint32 lowIndex = indexA <= indexB ? (uint32)indexA : (uint32)indexB;
		uint32 highIndex = indexA <= indexB ? (uint32)indexB : (uint32)indexA;
		return ((uint64)lowIndex << 32) | (uint64)highIndex;
	}

	public static int PairLowIndex(uint64 pairKey)
	{
		return (int)(pairKey >> 32);
	}

	public static int PairHighIndex(uint64 pairKey)
	{
		return (int)(pairKey & 0xFFFFFFFF);
	}

	public List<uint64> pairs = new .() ~ delete _;
	public int PairCount => pairs.Count;

	public AABBTree staticTree = new .() ~ delete _;
	public AABBTree dynamicTree = new .() ~ delete _;

	private BodyStorage queryStorage;
	private int syncedRevision;
	private List<int> proxies = new .() ~ delete _;
	// 0 = not in a tree, 1 = static tree, 2 = dynamic tree.
	private List<uint8> kinds = new .() ~ delete _;
	private List<int> candidates = new .() ~ delete _;
	private List<int> bulkLeaves = new .() ~ delete _;
	private List<uint64> sortScratch = new .() ~ delete _;

	public void Update(BodyStorage storage)
	{
		Update(storage, null);
	}

	public void Update(BodyStorage storage, JointStorage joints)
	{
		Sync(storage);
		float margin = PhysicsSettings.BroadphaseMargin;

		// 2. Every non-static body asks both trees; slot order x sorted output
		// keeps the result independent of tree shape.
		pairs.Clear();
		for (int slot in storage.MovingSlots)
		{
			if (kinds[slot] != 2)
				continue;

			AABB exactA = Exact(storage, slot, margin);
			bool sleepingA = storage.flags[slot].HasFlag(.IsSleeping);

			candidates.Clear();
			dynamicTree.QueryAABB(exactA, candidates);
			staticTree.QueryAABB(exactA, candidates);

			for (int other in candidates)
			{
				bool otherStatic = kinds[other] == 1;
				// Each dynamic pair is found from both sides; keep the lower slot.
				if (other == slot || (!otherStatic && other < slot) || !exactA.Overlaps(Exact(storage, other, margin)))
					continue;

				// Sleeping bodies only pair with an awake non-static partner.
				if (sleepingA && (otherStatic || storage.flags[other].HasFlag(.IsSleeping)))
					continue;

				if (!storage.MayCollide(slot, other))
					continue;

				if (joints != null && joints.SuppressesContact(slot, other))
					continue;

				pairs.Add(MakePairKey(slot, other));
			}
		}

		// Sized from the body count up front, so contacts building up don't grow it.
		if (sortScratch.Capacity < storage.MovingSlots.Count * 8)
			sortScratch.Reserve(storage.MovingSlots.Count * 8);
		RadixSort(pairs, sortScratch);
	}

	// Brings every proxy in line with its body (storage.bodyAABBs must be current)
	// without generating pairs; queries use this between steps. Static proxies are
	// only revisited after storage.staticRevision changed.
	public void Sync(BodyStorage storage)
	{
		bool full = queryStorage != storage || syncedRevision != storage.staticRevision;
		queryStorage = storage;
		syncedRevision = storage.staticRevision;
		int slotCount = storage.generations.Count;
		while (proxies.Count < slotCount)
		{
			proxies.Add(-1);
			kinds.Add(0);
		}

		float margin = PhysicsSettings.BroadphaseMargin;

		// A restored snapshot may hold fewer slots than were ever proxied.
		for (int slot = slotCount; slot < proxies.Count; slot++)
			Remove(slot);

		// 1. Bring every proxy in line with its body: add, remove, switch tree,
		// or reinsert when the exact interval escaped the fat bounds.
		bulkLeaves.Clear();
		if (full)
		{
			for (int slot = 0; slot < slotCount; slot++)
				SyncSlot(storage, slot, margin);
		}
		else
		{
			for (int slot in storage.MovingSlots)
				SyncSlot(storage, slot, margin);
		}
		staticTree.BulkInsert(bulkLeaves);
	}

	private void SyncSlot(BodyStorage storage, int slot, float margin)
	{
		if (!IsEligible(storage, slot))
		{
			Remove(slot);
			return;
		}

		uint8 want = storage.flags[slot].HasFlag(.IsStatic) ? 1 : 2;
		AABB exact = Exact(storage, slot, margin);
		AABBTree tree = want == 1 ? staticTree : dynamicTree;

		if (kinds[slot] == want)
		{
			if (!tree.GetBounds(proxies[slot]).Contains(exact))
				tree.MoveProxy(proxies[slot], exact.Expanded(FatSlack));
			return;
		}

		Remove(slot);
		kinds[slot] = want;
		if (want == 1)
		{
			proxies[slot] = tree.AllocateLeaf(exact.Expanded(FatSlack), slot);
			bulkLeaves.Add(proxies[slot]);
		}
		else
		{
			proxies[slot] = tree.CreateProxy(exact.Expanded(FatSlack), slot);
		}
	}

	// Slots whose tight body AABB overlaps region, ascending. Valid after Update().
	public void QueryAABB(AABB region, List<int> slots)
	{
		slots.Clear();
		dynamicTree.QueryAABB(region, slots);
		staticTree.QueryAABB(region, slots);

		int write = 0;
		for (int read = 0; read < slots.Count; read++)
		{
			if (queryStorage.bodyAABBs[slots[read]].Overlaps(region))
				slots[write++] = slots[read];
		}
		slots.Resize(write);
		HeapSort<int>(slots);
	}

	// Slots whose fat proxy touches the segment (candidates for a ray cast), ascending.
	public void QueryRay(Vector2D start, Vector2D end, List<int> slots)
	{
		slots.Clear();
		dynamicTree.QueryRay(start, end, slots);
		staticTree.QueryRay(start, end, slots);
		HeapSort<int>(slots);
	}

	public int GetBufferCapacity()
	{
		return pairs.Capacity + proxies.Capacity + kinds.Capacity + candidates.Capacity
			+ bulkLeaves.Capacity + sortScratch.Capacity + staticTree.GetBufferCapacity() + dynamicTree.GetBufferCapacity();
	}

	[Inline]
	private static AABB Exact(BodyStorage storage, int slot, float margin)
	{
		AABB aabb = storage.bodyAABBs[slot];
		return .(.(aabb.min.x - margin, aabb.min.y - margin), .(aabb.max.x + margin, aabb.max.y + margin));
	}

	private void Remove(int slot)
	{
		if (kinds[slot] == 0)
			return;

		(kinds[slot] == 1 ? staticTree : dynamicTree).DestroyProxy(proxies[slot]);
		kinds[slot] = 0;
		proxies[slot] = -1;
	}

	private static bool IsEligible(BodyStorage storage, int index)
	{
		return storage.active[index]
			&& storage.colliderTypes[index] != .None
			&& !storage.flags[index].HasFlag(.OutOfWorld);
	}

	// Ascending byte-wise radix sort, O(n); bytes equal in every key are skipped.
	// scratch only grows, so a steady pair count allocates nothing.
	private static void RadixSort(List<uint64> keys, List<uint64> scratch)
	{
		int count = keys.Count;
		if (count < 2)
			return;

		uint64 any = 0;
		uint64 all = uint64.MaxValue;
		for (uint64 key in keys)
		{
			any |= key;
			all &= key;
		}

		// Headroom, so a slowly growing pair count rarely reallocates.
		if (scratch.Capacity < count)
			scratch.Reserve(count * 2);
		scratch.Resize(count);
		uint64* source = keys.Ptr;
		uint64* target = scratch.Ptr;
		int[256] offsets = ?;
		for (int shift = 0; shift < 64; shift += 8)
		{
			if ((((any ^ all) >> shift) & 0xFF) == 0)
				continue;

			offsets = default;
			for (int i < count)
				offsets[(int)((source[i] >> shift) & 0xFF)]++;
			int total = 0;
			for (int digit < 256)
			{
				int size = offsets[digit];
				offsets[digit] = total;
				total += size;
			}
			for (int i < count)
				target[offsets[(int)((source[i] >> shift) & 0xFF)]++] = source[i];
			Swap!(source, target);
		}

		if (source != keys.Ptr)
			Internal.MemCpy(keys.Ptr, source, count * sizeof(uint64));
	}

	// In-place, allocation-free O(n log n) sort.
	public static void HeapSort<T>(List<T> list) where bool : operator T < T
	{
		int count = list.Count;
		for (int start = count / 2 - 1; start >= 0; start--)
			SiftDown<T>(list, start, count);
		for (int end = count - 1; end > 0; end--)
		{
			T temp = list[0];
			list[0] = list[end];
			list[end] = temp;
			SiftDown<T>(list, 0, end);
		}
	}

	private static void SiftDown<T>(List<T> list, int start, int count) where bool : operator T < T
	{
		int root = start;
		while (true)
		{
			int child = root * 2 + 1;
			if (child >= count)
				return;
			if (child + 1 < count && list[child] < list[child + 1])
				child++;
			if (!(list[root] < list[child]))
				return;
			T temp = list[root];
			list[root] = list[child];
			list[child] = temp;
			root = child;
		}
	}
}
