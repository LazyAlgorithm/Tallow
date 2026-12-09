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
	private List<uint64> mergeScratch = new .() ~ delete _;
	// Sorted (dynamic, any) pairs whose fat proxies overlap; Update filters it per step.
	private List<uint64> candidatePairs = new .() ~ delete _;
	private List<uint64> freshPairs = new .() ~ delete _;
	// Proxies created, moved, retyped or removed since the last Update.
	private List<bool> dirty = new .() ~ delete _;
	private List<int> dirtySlots = new .() ~ delete _;
	private bool candidatesValid;
	private bool fullRebuildNeeded;

	public void Update(BodyStorage storage)
	{
		Update(storage, null);
	}

	public void Update(BodyStorage storage, JointStorage joints)
	{
		Sync(storage);
		RefreshCandidatePairs(storage);

		// Candidates are sorted fat-proxy overlaps; the exact test and the filters run
		// every step, so the output set matches a full rebuild and stays ascending.
		float margin = PhysicsSettings.BroadphaseMargin;
		pairs.Clear();
		for (uint64 key in candidatePairs)
		{
			int low = PairLowIndex(key);
			int high = PairHighIndex(key);
			if (!Exact(storage, low, margin).Overlaps(Exact(storage, high, margin)))
				continue;

			// Sleeping bodies only pair with an awake non-static partner.
			bool restLow = kinds[low] == 1 || storage.flags[low].HasFlag(.IsSleeping);
			bool restHigh = kinds[high] == 1 || storage.flags[high].HasFlag(.IsSleeping);
			if (restLow && restHigh)
				continue;

			// The dynamic body (or lower slot of a dynamic pair) comes first.
			int slot = kinds[low] == 1 ? high : low;
			int other = kinds[low] == 1 ? low : high;
			if (!storage.MayCollide(slot, other))
				continue;

			if (joints != null && joints.SuppressesContact(slot, other))
				continue;

			pairs.Add(key);
		}
	}

	// Reference implementation: queries the trees for every non-static body and
	// sorts. Update() must produce exactly this set; tests compare the two.
	public void BuildPairsFull(BodyStorage storage, JointStorage joints, List<uint64> output)
	{
		Sync(storage);
		float margin = PhysicsSettings.BroadphaseMargin;

		output.Clear();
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
				if (other == slot || (!otherStatic && other < slot) || !exactA.Overlaps(Exact(storage, other, margin)))
					continue;

				if (sleepingA && (otherStatic || storage.flags[other].HasFlag(.IsSleeping)))
					continue;

				if (!storage.MayCollide(slot, other))
					continue;

				if (joints != null && joints.SuppressesContact(slot, other))
					continue;

				output.Add(MakePairKey(slot, other));
			}
		}

		List<uint64> scratch = scope .();
		RadixSort(output, scratch);
	}

	// Keeps candidatePairs equal to every (dynamic, any) pair of proxies whose fat
	// bounds overlap, ascending. Only slots whose proxy changed since the last call
	// are re-queried; a restructure (static change, many moved proxies) rebuilds.
	private void RefreshCandidatePairs(BodyStorage storage)
	{
		int movingCount = storage.MovingSlots.Count;
		if (!candidatesValid || fullRebuildNeeded || dirtySlots.Count * 4 > movingCount)
		{
			candidatePairs.Clear();
			for (int slot in storage.MovingSlots)
			{
				if (kinds[slot] == 2)
					QueryProxyPairs(slot, false, candidatePairs);
			}
			SortKeys(candidatePairs);
			candidatesValid = true;
		}
		else if (dirtySlots.Count > 0)
		{
			// Drop every pair that touches a changed proxy, then merge in the fresh ones.
			int write = 0;
			for (int read = 0; read < candidatePairs.Count; read++)
			{
				uint64 key = candidatePairs[read];
				if (!dirty[PairLowIndex(key)] && !dirty[PairHighIndex(key)])
					candidatePairs[write++] = key;
			}
			candidatePairs.Resize(write);

			freshPairs.Clear();
			for (int slot in dirtySlots)
			{
				if (kinds[slot] == 2)
					QueryProxyPairs(slot, true, freshPairs);
			}
			SortKeys(freshPairs);
			MergeKeys(candidatePairs, freshPairs);
		}

		for (int slot in dirtySlots)
			dirty[slot] = false;
		dirtySlots.Clear();
		fullRebuildNeeded = false;
	}

	// Appends the pair of slot with every proxy its fat bounds overlap. With
	// skipDirtyLower, a dynamic partner that is also dirty and lower emits it instead.
	private void QueryProxyPairs(int slot, bool skipDirtyLower, List<uint64> output)
	{
		AABB fat = dynamicTree.GetBounds(proxies[slot]);
		candidates.Clear();
		dynamicTree.QueryAABB(fat, candidates);
		staticTree.QueryAABB(fat, candidates);
		for (int other in candidates)
		{
			if (other == slot)
				continue;

			if (kinds[other] == 2)
			{
				if (other < slot && (!skipDirtyLower || dirty[other]))
					continue;
			}
			output.Add(MakePairKey(slot, other));
		}
	}

	private void MarkDirty(int slot, bool isStatic)
	{
		// A static proxy changing can add or remove pairs for bodies that never moved.
		if (isStatic)
			fullRebuildNeeded = true;
		if (!dirty[slot])
		{
			dirty[slot] = true;
			dirtySlots.Add(slot);
		}
	}

	private void SortKeys(List<uint64> keys)
	{
		if (sortScratch.Capacity < keys.Count)
			sortScratch.Reserve(keys.Count * 2);
		RadixSort(keys, sortScratch);
	}

	// Merges two ascending lists into target (ascending, no duplicates by construction).
	private void MergeKeys(List<uint64> target, List<uint64> extra)
	{
		int total = target.Count + extra.Count;
		if (mergeScratch.Capacity < total)
			mergeScratch.Reserve(total * 2);
		mergeScratch.Resize(total);
		uint64* output = mergeScratch.Ptr;
		int a = 0, b = 0, n = 0;
		while (a < target.Count && b < extra.Count)
			output[n++] = target[a] < extra[b] ? target[a++] : extra[b++];
		while (a < target.Count)
			output[n++] = target[a++];
		while (b < extra.Count)
			output[n++] = extra[b++];
		target.Resize(total);
		Internal.MemCpy(target.Ptr, output, total * sizeof(uint64));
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
			dirty.Add(false);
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
			fullRebuildNeeded = true;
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
			{
				tree.MoveProxy(proxies[slot], exact.Expanded(FatSlack));
				MarkDirty(slot, want == 1);
			}
			return;
		}

		Remove(slot);
		MarkDirty(slot, want == 1);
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
			+ bulkLeaves.Capacity + sortScratch.Capacity + mergeScratch.Capacity + candidatePairs.Capacity
			+ freshPairs.Capacity + dirty.Capacity + dirtySlots.Capacity + staticTree.GetBufferCapacity() + dynamicTree.GetBufferCapacity();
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

		MarkDirty(slot, kinds[slot] == 1);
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
