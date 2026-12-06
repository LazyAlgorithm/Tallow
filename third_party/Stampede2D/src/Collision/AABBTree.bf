using System;
using System.Collections;
using Stampede2D.Colliders;

namespace Stampede2D.Collision;

// Dynamic AABB tree (Box2D-style): leaves hold caller-supplied fat AABBs plus an
// integer user value, insertion picks the sibling with a surface-area heuristic,
// and every insert/remove walks back up applying AVL-style rotations. All ties
// break toward a fixed child, so the structure is a pure function of the call
// sequence. Node arrays only grow while the tree is being populated; queries and
// Move() calls reuse their buffers.
public class AABBTree
{
	private List<AABB> nodeBounds = new .() ~ delete _;
	private List<int> parents = new .() ~ delete _;
	private List<int> children1 = new .() ~ delete _;
	private List<int> children2 = new .() ~ delete _;
	private List<int> heights = new .() ~ delete _;
	private List<int> userValues = new .() ~ delete _;
	private List<int> stack = new .() ~ delete _;
	private int root = -1;
	private int freeList = -1;
	private int leafCount;

	public int LeafCount => leafCount;
	public bool IsEmpty => root == -1;
	public int Height => root == -1 ? 0 : heights[root];

	// Node slots, free ones included; TryGetNodeBounds skips those.
	public int NodeCapacity => nodeBounds.Count;

	public bool TryGetNodeBounds(int node, out AABB bounds)
	{
		bounds = nodeBounds[node];
		return heights[node] >= 0;
	}

	public int GetBufferCapacity()
	{
		return nodeBounds.Capacity + parents.Capacity + children1.Capacity + children2.Capacity
			+ heights.Capacity + userValues.Capacity + stack.Capacity;
	}

	public AABB GetBounds(int proxy)
	{
		return nodeBounds[proxy];
	}

	public void Clear()
	{
		nodeBounds.Clear();
		parents.Clear();
		children1.Clear();
		children2.Clear();
		heights.Clear();
		userValues.Clear();
		root = -1;
		freeList = -1;
		leafCount = 0;
	}

	// Inserts a leaf and returns its proxy handle (a node index).
	public int CreateProxy(AABB bounds, int userValue)
	{
		int leaf = AllocateLeaf(bounds, userValue);
		InsertLeaf(leaf);
		return leaf;
	}

	public void DestroyProxy(int proxy)
	{
		RemoveLeaf(proxy);
		FreeNode(proxy);
		leafCount--;
	}

	public void MoveProxy(int proxy, AABB bounds)
	{
		RemoveLeaf(proxy);
		nodeBounds[proxy] = bounds;
		InsertLeaf(proxy);
	}

	// Bulk insert in O(n log n). On an empty tree the leaves are built top-down by
	// median split (axis of larger centre spread, ties broken on user value);
	// otherwise they are inserted one by one in list order.
	// shortcut: a non-empty tree falls back to incremental inserts, upgrade to a
	// full rebuild if a huge static batch is ever added after the first step.
	// The list holds leaves made by AllocateLeaf; it is reordered in place.
	public void BulkInsert(List<int> leaves)
	{
		if (leaves.Count == 0)
			return;

		if (root != -1)
		{
			for (int leaf in leaves)
				InsertLeaf(leaf);
			return;
		}

		root = Build(leaves, 0, leaves.Count);
		parents[root] = -1;
	}

	// Creates a leaf without linking it into the tree (see BulkInsert).
	public int AllocateLeaf(AABB bounds, int userValue)
	{
		int node = AllocateNode();
		nodeBounds[node] = bounds;
		userValues[node] = userValue;
		heights[node] = 0;
		leafCount++;
		return node;
	}

	// Appends the user value of every leaf whose fat bounds overlap region.
	public void QueryAABB(AABB region, List<int> results)
	{
		if (root == -1 || !nodeBounds[root].Overlaps(region))
			return;

		// Test children before pushing them, so misses never touch the stack.
		stack.Clear();
		int node = root;
		while (true)
		{
			int first = children1[node];
			if (first == -1)
			{
				results.Add(userValues[node]);
			}
			else
			{
				int second = children2[node];
				bool hitFirst = nodeBounds[first].Overlaps(region);
				bool hitSecond = nodeBounds[second].Overlaps(region);
				if (hitFirst)
				{
					if (hitSecond)
						stack.Add(second);
					node = first;
					continue;
				}
				if (hitSecond)
				{
					node = second;
					continue;
				}
			}
			if (stack.Count == 0)
				return;
			node = stack.PopBack();
		}
	}

	// Appends the user value of every leaf whose fat bounds touch the segment
	// start -> end. Candidates only; the caller refines against real shapes.
	public void QueryRay(Vector2D start, Vector2D end, List<int> results)
	{
		if (root == -1)
			return;

		AABB segmentBounds = .(Vector2D.Min(start, end), Vector2D.Max(start, end));
		Vector2D delta = end - start;
		Vector2D normal = .(-delta.y, delta.x);
		Vector2D absNormal = .(Math.Abs(normal.x), Math.Abs(normal.y));

		stack.Clear();
		stack.Add(root);
		while (stack.Count > 0)
		{
			int node = stack.PopBack();
			AABB bounds = nodeBounds[node];
			if (!bounds.Overlaps(segmentBounds))
				continue;

			// Separating-axis test against the segment's normal.
			Vector2D center = bounds.Center;
			Vector2D extents = bounds.Extents;
			Vector2D offset = start - center;
			float separation = Math.Abs(normal.x * offset.x + normal.y * offset.y);
			if (separation > absNormal.x * extents.x + absNormal.y * extents.y)
				continue;

			if (children1[node] == -1)
			{
				results.Add(userValues[node]);
			}
			else
			{
				stack.Add(children2[node]);
				stack.Add(children1[node]);
			}
		}
	}

	private int AllocateNode()
	{
		if (freeList != -1)
		{
			int node = freeList;
			freeList = parents[node];
			parents[node] = -1;
			children1[node] = -1;
			children2[node] = -1;
			heights[node] = 0;
			return node;
		}

		nodeBounds.Add(default);
		parents.Add(-1);
		children1.Add(-1);
		children2.Add(-1);
		heights.Add(0);
		userValues.Add(-1);
		return nodeBounds.Count - 1;
	}

	private void FreeNode(int node)
	{
		parents[node] = freeList;
		heights[node] = -1;
		freeList = node;
	}

	private int Build(List<int> leaves, int start, int end)
	{
		if (end - start == 1)
		{
			int only = leaves[start];
			parents[only] = -1;
			return only;
		}

		AABB centers = .(.(float.MaxValue, float.MaxValue), .(-float.MaxValue, -float.MaxValue));
		for (int i = start; i < end; i++)
		{
			Vector2D center = nodeBounds[leaves[i]].Center;
			centers.min = Vector2D.Min(centers.min, center);
			centers.max = Vector2D.Max(centers.max, center);
		}

		int axis = (centers.max.x - centers.min.x) >= (centers.max.y - centers.min.y) ? 0 : 1;
		int middle = start + (end - start) / 2;
		SelectNth(leaves, start, end - 1, middle, axis);

		int left = Build(leaves, start, middle);
		int right = Build(leaves, middle, end);
		int node = AllocateNode();
		children1[node] = left;
		children2[node] = right;
		parents[left] = node;
		parents[right] = node;
		heights[node] = 1 + Math.Max(heights[left], heights[right]);
		nodeBounds[node] = nodeBounds[left].Combined(nodeBounds[right]);
		return node;
	}

	private bool LeafLess(int a, int b, int axis)
	{
		float ca = axis == 0 ? nodeBounds[a].Center.x : nodeBounds[a].Center.y;
		float cb = axis == 0 ? nodeBounds[b].Center.x : nodeBounds[b].Center.y;
		if (ca != cb)
			return ca < cb;
		return userValues[a] < userValues[b];
	}

	// Quickselect with a total order (centre, user value), so no equal keys exist.
	// shortcut: median-of-three pivot, adversarial input is O(n^2), upgrade to
	// introselect if untrusted layouts ever feed the bulk build.
	private void SelectNth(List<int> leaves, int low, int high, int nth, int axis)
	{
		var low;
		var high;
		while (low < high)
		{
			int mid = low + (high - low) / 2;
			if (LeafLess(leaves[mid], leaves[low], axis)) Swap(leaves, mid, low);
			if (LeafLess(leaves[high], leaves[low], axis)) Swap(leaves, high, low);
			if (LeafLess(leaves[high], leaves[mid], axis)) Swap(leaves, high, mid);

			// Two elements are already ordered by the three swaps above.
			if (high - low < 2)
				return;

			int pivotIndex = high - 1;
			Swap(leaves, mid, pivotIndex);
			int pivot = leaves[pivotIndex];
			int store = low;
			for (int i = low; i < pivotIndex; i++)
			{
				if (LeafLess(leaves[i], pivot, axis))
				{
					Swap(leaves, i, store);
					store++;
				}
			}
			Swap(leaves, store, pivotIndex);

			if (store == nth)
				return;
			if (nth < store)
				high = store - 1;
			else
				low = store + 1;
		}
	}

	private static void Swap(List<int> list, int a, int b)
	{
		int temp = list[a];
		list[a] = list[b];
		list[b] = temp;
	}

	private void InsertLeaf(int leaf)
	{
		parents[leaf] = -1;
		if (root == -1)
		{
			root = leaf;
			return;
		}

		AABB leafBounds = nodeBounds[leaf];
		int index = root;
		while (children1[index] != -1)
		{
			int child1 = children1[index];
			int child2 = children2[index];

			float area = nodeBounds[index].Perimeter;
			float combinedArea = nodeBounds[index].Combined(leafBounds).Perimeter;
			float cost = 2.0f * combinedArea;
			float inheritance = 2.0f * (combinedArea - area);

			float cost1 = DescentCost(child1, leafBounds) + inheritance;
			float cost2 = DescentCost(child2, leafBounds) + inheritance;
			if (cost < cost1 && cost < cost2)
				break;

			index = cost1 < cost2 ? child1 : child2;
		}

		int sibling = index;
		int oldParent = parents[sibling];
		int newParent = AllocateNode();
		parents[newParent] = oldParent;
		nodeBounds[newParent] = leafBounds.Combined(nodeBounds[sibling]);
		heights[newParent] = heights[sibling] + 1;

		if (oldParent != -1)
		{
			if (children1[oldParent] == sibling)
				children1[oldParent] = newParent;
			else
				children2[oldParent] = newParent;
		}
		else
		{
			root = newParent;
		}

		children1[newParent] = sibling;
		children2[newParent] = leaf;
		parents[sibling] = newParent;
		parents[leaf] = newParent;

		Refit(parents[leaf]);
	}

	private float DescentCost(int child, AABB leafBounds)
	{
		float combined = leafBounds.Combined(nodeBounds[child]).Perimeter;
		if (children1[child] == -1)
			return combined;
		return combined - nodeBounds[child].Perimeter;
	}

	private void RemoveLeaf(int leaf)
	{
		if (leaf == root)
		{
			root = -1;
			return;
		}

		int parent = parents[leaf];
		int grandParent = parents[parent];
		int sibling = children1[parent] == leaf ? children2[parent] : children1[parent];

		if (grandParent != -1)
		{
			if (children1[grandParent] == parent)
				children1[grandParent] = sibling;
			else
				children2[grandParent] = sibling;
			parents[sibling] = grandParent;
			FreeNode(parent);
			Refit(grandParent);
		}
		else
		{
			root = sibling;
			parents[sibling] = -1;
			FreeNode(parent);
		}
	}

	// Walks from index to the root, rotating where unbalanced and refreshing
	// heights and bounds.
	private void Refit(int start)
	{
		int index = start;
		while (index != -1)
		{
			index = Balance(index);
			int child1 = children1[index];
			int child2 = children2[index];
			heights[index] = 1 + Math.Max(heights[child1], heights[child2]);
			nodeBounds[index] = nodeBounds[child1].Combined(nodeBounds[child2]);
			index = parents[index];
		}
	}

	private void ReplaceInParent(int oldNode, int newNode)
	{
		int parent = parents[newNode];
		if (parent == -1)
			root = newNode;
		else if (children1[parent] == oldNode)
			children1[parent] = newNode;
		else
			children2[parent] = newNode;
	}

	private int Balance(int a)
	{
		if (children1[a] == -1 || heights[a] < 2)
			return a;

		int b = children1[a];
		int c = children2[a];
		int balance = heights[c] - heights[b];

		if (balance > 1)
		{
			// Rotate C up.
			int f = children1[c];
			int g = children2[c];
			children1[c] = a;
			parents[c] = parents[a];
			parents[a] = c;
			ReplaceInParent(a, c);

			if (heights[f] > heights[g])
			{
				children2[c] = f;
				children2[a] = g;
				parents[g] = a;
				nodeBounds[a] = nodeBounds[b].Combined(nodeBounds[g]);
				nodeBounds[c] = nodeBounds[a].Combined(nodeBounds[f]);
				heights[a] = 1 + Math.Max(heights[b], heights[g]);
				heights[c] = 1 + Math.Max(heights[a], heights[f]);
			}
			else
			{
				children2[c] = g;
				children2[a] = f;
				parents[f] = a;
				nodeBounds[a] = nodeBounds[b].Combined(nodeBounds[f]);
				nodeBounds[c] = nodeBounds[a].Combined(nodeBounds[g]);
				heights[a] = 1 + Math.Max(heights[b], heights[f]);
				heights[c] = 1 + Math.Max(heights[a], heights[g]);
			}
			return c;
		}

		if (balance < -1)
		{
			// Rotate B up.
			int d = children1[b];
			int e = children2[b];
			children1[b] = a;
			parents[b] = parents[a];
			parents[a] = b;
			ReplaceInParent(a, b);

			if (heights[d] > heights[e])
			{
				children2[b] = d;
				children1[a] = e;
				parents[e] = a;
				nodeBounds[a] = nodeBounds[c].Combined(nodeBounds[e]);
				nodeBounds[b] = nodeBounds[a].Combined(nodeBounds[d]);
				heights[a] = 1 + Math.Max(heights[c], heights[e]);
				heights[b] = 1 + Math.Max(heights[a], heights[d]);
			}
			else
			{
				children2[b] = e;
				children1[a] = d;
				parents[d] = a;
				nodeBounds[a] = nodeBounds[c].Combined(nodeBounds[d]);
				nodeBounds[b] = nodeBounds[a].Combined(nodeBounds[e]);
				heights[a] = 1 + Math.Max(heights[c], heights[d]);
				heights[b] = 1 + Math.Max(heights[a], heights[e]);
			}
			return b;
		}

		return a;
	}
}
