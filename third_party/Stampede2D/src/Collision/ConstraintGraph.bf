using System;
using System.Collections;
using Stampede2D.Bodies;

namespace Stampede2D.Collision;

// One colorable unit: a solid contact manifold or one active joint block. Body
// slots are already resolved (a world anchor / destroyed body is -1), so the
// coloring pass never touches handles.
public enum ConstraintItemKind : uint8
{
	Contact = 0,
	Joint = 1
}

public struct ConstraintItem
{
	public int indexA;      // Body slot, -1 for a world anchor or invalid body
	public int indexB;
	public int indexC;      // Extra bodies of a multi-body joint row (Gear)
	public int indexD;
	public int payload;     // Manifold index (Contact) or joint slot (Joint)
	public ConstraintItemKind kind;
}

// Deterministic greedy graph coloring of the combined contact + joint constraint
// list for the per-color parallel velocity and position solvers.
//
// Items are colored in their existing deterministic order: every contact
// manifold in pair-key order, then every active joint in (JointType, jointIndex)
// order. Two items that share a mutable body (invMass or invInertia non-zero)
// never share a color, so every body is written by at most one block per color
// and a color batch can be dispatched across workers without locks. Static
// bodies are never marked busy, which lets every contact against the same floor
// or wall land in color 0.
//
// The hot path keeps one uint64 "used colors" mask per body slot. A mask only
// fills all 64 bits after a body has met 64 differently colored items; that
// pathological case falls back to per-color bucket lists of body slots, which
// stay deterministic because they are filled in the same item order.
//
// All storage is owned and reused: AssignColors() neither allocates in steady
// state nor lets container iteration order influence the result.
public class ConstraintGraph
{
	// Colors below this capacity are tracked in one bitmask per body.
	private const int BitColorCapacity = 64;

	// Per body slot: bit c set when an item of color c (c < 64) already uses
	// this mutable body.
	private List<uint64> bodyColorMasks = new .() ~ delete _;

	// Items in color-major order. The items of color c occupy
	// [colorStarts[c], colorStarts[c + 1]).
	private List<ConstraintItem> colorItems = new .() ~ delete _;
	private List<int> colorStarts = new .() ~ delete _;

	// Scratch used while assigning: the color chosen for each input item and the
	// write cursor of every color during the color-major fill.
	private List<int> itemColors = new .() ~ delete _;
	private List<int> colorFill = new .() ~ delete _;

	// Colors >= 64 keep their member body slots here as one flat range per color.
	private List<int> overflowBodies = new .() ~ delete _;
	private List<int> overflowStarts = new .() ~ delete _;
	private List<int> overflowCounts = new .() ~ delete _;

	// Validation scratch, only touched by Validate().
	private List<int> validationBodyStamps = new .() ~ delete _;
	private List<int> validationItemStamps = new .() ~ delete _;
	private int validationToken = 0;

	public int ColorCount => colorStarts.Count - 1;
	public int ItemCount => colorItems.Count;

	public this()
	{
		// An empty graph has zero colors; AssignColors() rebuilds this list.
		colorStarts.Add(0);
	}

	public int GetColorStart(int color) => colorStarts[color];
	public int GetColorEnd(int color) => colorStarts[color + 1];
	public ConstraintItem GetItem(int position) => colorItems[position];

	// Colors the given items. Item order is the deterministic input order; body
	// slots were resolved by the world, so stale handles simply contribute no
	// conflict.
	public void AssignColors(BodyStorage storage, List<ConstraintItem> items)
	{
		colorItems.Clear();
		colorStarts.Clear();
		colorFill.Clear();
		overflowBodies.Clear();
		overflowStarts.Clear();
		overflowCounts.Clear();

		int slotCount = storage.generations.Count;
		bodyColorMasks.Resize(slotCount);
		for (int i = 0; i < slotCount; i++)
			bodyColorMasks[i] = 0;

		itemColors.Resize(items.Count);

		int maxColor = -1;
		for (int itemIndex = 0; itemIndex < items.Count; itemIndex++)
		{
			ConstraintItem item = items[itemIndex];

			bool mutableA = item.indexA >= 0 && IsMutable(storage, item.indexA);
			bool mutableB = item.indexB >= 0 && IsMutable(storage, item.indexB);
			bool mutableC = item.indexC >= 0 && IsMutable(storage, item.indexC);
			bool mutableD = item.indexD >= 0 && IsMutable(storage, item.indexD);

			uint64 forbidden = 0;
			if (mutableA)
				forbidden = forbidden | bodyColorMasks[item.indexA];
			if (mutableB)
				forbidden = forbidden | bodyColorMasks[item.indexB];
			if (mutableC)
				forbidden = forbidden | bodyColorMasks[item.indexC];
			if (mutableD)
				forbidden = forbidden | bodyColorMasks[item.indexD];

			int color;
			if (forbidden != ~(uint64)0)
			{
				color = 0;
				while ((forbidden & ((uint64)1 << color)) != 0)
					color++;
			}
			else
			{
				// Every color below 64 is taken by one of the bodies; look in the
				// overflow buckets instead.
				color = FindOverflowColor(mutableA, item.indexA, mutableB, item.indexB,
					mutableC, item.indexC, mutableD, item.indexD);
			}

			itemColors[itemIndex] = color;
			if (color > maxColor)
				maxColor = color;

			if (mutableA)
				MarkBodyColor(item.indexA, color);
			if (mutableB)
				MarkBodyColor(item.indexB, color);
			if (mutableC && item.indexC != item.indexA && item.indexC != item.indexB)
				MarkBodyColor(item.indexC, color);
			if (mutableD && item.indexD != item.indexA && item.indexD != item.indexB && item.indexD != item.indexC)
				MarkBodyColor(item.indexD, color);
		}

		// Colors are assigned from the lowest free index up, so the used colors are
		// exactly [0, maxColor].
		int colorCount = maxColor + 1;
		colorStarts.Resize(colorCount + 1);
		colorFill.Resize(colorCount);
		for (int color = 0; color < colorCount; color++)
			colorFill[color] = 0;
		for (int itemIndex = 0; itemIndex < items.Count; itemIndex++)
			colorFill[itemColors[itemIndex]]++;

		int total = 0;
		for (int color = 0; color < colorCount; color++)
		{
			colorStarts[color] = total;
			total += colorFill[color];
		}
		colorStarts[colorCount] = total;

		colorItems.Resize(total);
		for (int color = 0; color < colorCount; color++)
			colorFill[color] = 0;
		for (int itemIndex = 0; itemIndex < items.Count; itemIndex++)
		{
			int color = itemColors[itemIndex];
			colorItems[colorStarts[color] + colorFill[color]] = items[itemIndex];
			colorFill[color]++;
		}
	}

	// Verifies the coloring invariant for a test: every item appears exactly once
	// and no mutable body appears twice within one color batch.
	public bool Validate(BodyStorage storage, List<ConstraintItem> items)
	{
		if (itemColors.Count != items.Count)
			return false;
		if (ItemCount != items.Count)
			return false;

		int slotCount = storage.generations.Count;
		validationBodyStamps.Resize(slotCount);

		// Contact payloads are manifold indices and joint payloads are joint
		// slots; (kind, payload) uniquely identifies one input item. Size the
		// stamp array to the highest key instead of the item count because joint
		// slots may have holes from free-list reuse.
		int maxKey = 0;
		for (int i = 0; i < items.Count; i++)
		{
			int key = ItemKey(items[i]);
			if (key > maxKey)
				maxKey = key;
		}
		validationItemStamps.Resize(maxKey + 1);

		int itemToken = NextValidationToken();
		for (int color = 0; color < ColorCount; color++)
		{
			// A fresh stamp token per color: bodies may legitimately appear in
			// several colors, just never twice within one color batch.
			int bodyToken = NextValidationToken();
			int start = GetColorStart(color);
			int end = GetColorEnd(color);
			for (int position = start; position < end; position++)
			{
				ConstraintItem item = colorItems[position];
				int key = ItemKey(item);
				if (validationItemStamps[key] == itemToken)
					return false;
				validationItemStamps[key] = itemToken;

				if (item.indexA >= 0 && IsMutable(storage, item.indexA))
				{
					if (validationBodyStamps[item.indexA] == bodyToken)
						return false;
					validationBodyStamps[item.indexA] = bodyToken;
				}

				if (item.indexB >= 0 && IsMutable(storage, item.indexB))
				{
					if (validationBodyStamps[item.indexB] == bodyToken)
						return false;
					validationBodyStamps[item.indexB] = bodyToken;
				}

				if (item.indexC >= 0 && IsMutable(storage, item.indexC))
				{
					if (validationBodyStamps[item.indexC] == bodyToken)
						return false;
					validationBodyStamps[item.indexC] = bodyToken;
				}

				if (item.indexD >= 0 && IsMutable(storage, item.indexD))
				{
					if (validationBodyStamps[item.indexD] == bodyToken)
						return false;
					validationBodyStamps[item.indexD] = bodyToken;
				}
			}
		}

		return true;
	}

	// Stamp tokens avoid clearing the whole stamp lists on every call. On the
	// (practically unreachable) wrap the lists are zeroed and the token restarts.
	private int NextValidationToken()
	{
		validationToken++;
		if (validationToken <= 0)
		{
			for (int i = 0; i < validationBodyStamps.Count; i++)
				validationBodyStamps[i] = 0;
			for (int i = 0; i < validationItemStamps.Count; i++)
				validationItemStamps[i] = 0;
			validationToken = 1;
		}
		return validationToken;
	}

	public int GetBufferCapacity()
	{
		return bodyColorMasks.Capacity + colorItems.Capacity + colorStarts.Capacity
			+ itemColors.Capacity + colorFill.Capacity
			+ overflowBodies.Capacity + overflowStarts.Capacity + overflowCounts.Capacity
			+ validationBodyStamps.Capacity + validationItemStamps.Capacity;
	}

	private static int ItemKey(ConstraintItem item)
	{
		return (int)item.kind * 1000003 + item.payload;
	}

	private static bool IsMutable(BodyStorage storage, int index)
	{
		if (index < 0 || index >= storage.invMasses.Count)
			return false;
		return storage.invMasses[index] != 0.0f || storage.invInertias[index] != 0.0f;
	}

	private void MarkBodyColor(int bodyIndex, int color)
	{
		if (color < BitColorCapacity)
		{
			bodyColorMasks[bodyIndex] = bodyColorMasks[bodyIndex] | ((uint64)1 << color);
			return;
		}

		int bucket = color - BitColorCapacity;
		while (overflowCounts.Count <= bucket)
		{
			overflowStarts.Add(overflowBodies.Count);
			overflowCounts.Add(0);
		}

		overflowBodies.Add(bodyIndex);
		overflowCounts[bucket] = overflowCounts[bucket] + 1;
	}

	private int FindOverflowColor(bool mutableA, int indexA, bool mutableB, int indexB,
		bool mutableC, int indexC, bool mutableD, int indexD)
	{
		int bucket = 0;
		while (bucket < overflowCounts.Count)
		{
			bool conflict = false;
			if (mutableA && OverflowContains(bucket, indexA))
				conflict = true;
			if (!conflict && mutableB && OverflowContains(bucket, indexB))
				conflict = true;
			if (!conflict && mutableC && OverflowContains(bucket, indexC))
				conflict = true;
			if (!conflict && mutableD && OverflowContains(bucket, indexD))
				conflict = true;

			if (!conflict)
				return BitColorCapacity + bucket;
			bucket++;
		}

		return BitColorCapacity + bucket;
	}

	private bool OverflowContains(int bucket, int bodyIndex)
	{
		int start = overflowStarts[bucket];
		int count = overflowCounts[bucket];
		for (int i = 0; i < count; i++)
		{
			if (overflowBodies[start + i] == bodyIndex)
				return true;
		}
		return false;
	}
}
