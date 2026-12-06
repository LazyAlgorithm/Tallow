using System;
using System.Collections;
using Stampede2D.Globals;

namespace Stampede2D.Deformables;

// Peak pre-projection overlap and its geometry for a vertex pair this tick.
public struct ClothSelfContact
{
	public uint64 particleA;
	public uint64 particleB;
	public Vector2D point;
	public Vector2D normal; // A to B
	public float depth;

	private bool Before(ClothSelfContact other)
		=> particleA < other.particleA || (particleA == other.particleA && particleB < other.particleB);
}

class ClothSelfCollision
{
	private struct Interval
	{
		public int slot;
		public double low;
		public double high;
	}

	public readonly uint64[] meshTokens ~ delete _;
	public readonly List<ClothSelfContact> contacts ~ delete _;
	public bool saturated;
	public bool candidateLimitReached;

	private readonly ParticleStorage pool;
	private readonly int contactCapacity;
	private readonly int[] parents ~ delete _;
	private readonly List<uint32> exclusions ~ delete _;
	private readonly List<Interval> sweep ~ delete _;

	public this(ParticleStorage pool, SoftBodySettings settings)
	{
		this.pool = pool;
		contactCapacity = settings.clothContactCapacity;
		meshTokens = new uint64[settings.particleCapacity];
		parents = new int[settings.particleCapacity];
		exclusions = new .(settings.constraintCapacity);
		sweep = new .(settings.particleCapacity);
		contacts = new .(contactCapacity);
	}

	public int ReservedBytes => meshTokens.Count * sizeof(uint64) + parents.Count * sizeof(int)
		+ exclusions.Capacity * sizeof(uint32) + sweep.Capacity * strideof(Interval)
		+ contacts.Capacity * strideof(ClothSelfContact);

	private int Root(int slot)
	{
		var slot;
		while (parents[slot] != slot)
		{
			parents[slot] = parents[parents[slot]];
			slot = parents[slot];
		}
		return slot;
	}

	private static uint32 PairKey(int a, int b)
		=> ((uint32)Math.Min(a, b) << 16) | (uint32)Math.Max(a, b);

	public void BeginTick(SoftConstraints constraints)
	{
		contacts.Clear();
		saturated = false;
		candidateLimitReached = false;
		exclusions.Clear();
		for (int slot in pool.[Friend]activeSlots)
			parents[slot] = slot;

		let rows = constraints.[Friend]rows;
		int count = constraints.[Friend]count;
		// Live welds join the pre-split copies until the last intact seam releases them.
		for (int i < count)
		{
			let row = rows[i];
			if (row.kind == .Weld)
			{
				int a = Root(row.a.index), b = Root(row.b.index);
				parents[Math.Max(a, b)] = Math.Min(a, b);
			}
		}
		for (int i < count)
		{
			let row = rows[i];
			if (row.kind == .Stretch || row.kind == .Bend)
			{
				let mesh = meshTokens[row.a.index];
				if (mesh != 0 && mesh == meshTokens[row.b.index])
					exclusions.Add(PairKey(Root(row.a.index), Root(row.b.index)));
			}
		}
		exclusions.Sort(scope (a, b) => a < b ? -1 : a == b ? 0 : 1);
	}

	private bool Excluded(int a, int b)
	{
		int rootA = Root(a), rootB = Root(b);
		if (rootA == rootB)
			return true;
		uint32 key = PairKey(rootA, rootB);
		int lo = 0, hi = exclusions.Count;
		while (lo < hi)
		{
			int mid = (lo + hi) / 2;
			if (exclusions[mid] < key)
				lo = mid + 1;
			else
				hi = mid;
		}
		return lo < exclusions.Count && exclusions[lo] == key;
	}

	public bool Project()
	{
		sweep.Clear();
		let positions = pool.[Friend]nextPositions;
		let radii = pool.[Friend]radii;
		let masses = pool.[Friend]inverseMasses;
		let tokens = pool.[Friend]tokens;
		for (int slot in pool.[Friend]activeSlots)
		{
			if (meshTokens[slot] == 0)
				continue;
			let position = positions[slot];
			let radius = radii[slot];
			if (!ParticleStorage.[Friend]FiniteBounds(position, radius))
				return false;
			sweep.Add(Interval { slot = slot, low = (double)position.x - radius, high = (double)position.x + radius });
		}
		sweep.Sort(scope (a, b) =>
		{
			if (a.low < b.low)
				return -1;
			if (a.low > b.low)
				return 1;
			return tokens[a.slot] < tokens[b.slot] ? -1 : tokens[a.slot] == tokens[b.slot] ? 0 : 1;
		});
		// A dense or vertically aligned mesh can otherwise require quadratic work.
		int remaining = 64 * sweep.Count + 8 * contactCapacity;
		for (int i < sweep.Count)
		{
			let entry = sweep[i];
			for (int j = i + 1; j < sweep.Count && sweep[j].low <= entry.high; j++)
			{
				if (remaining-- == 0)
				{
					candidateLimitReached = true;
					return true;
				}
				int a = entry.slot, b = sweep[j].slot;
				if (meshTokens[a] != meshTokens[b] || (masses[a] == 0 && masses[b] == 0)
					|| Math.Abs((double)positions[a].y - positions[b].y) >= (double)radii[a] + radii[b]
					|| Excluded(a, b))
					continue;
				if (tokens[a] > tokens[b])
					(a, b) = (b, a);
				if (!ProjectPair(a, b))
					return false;
			}
		}
		return true;
	}

	private bool ProjectPair(int a, int b)
	{
		let positions = pool.[Friend]nextPositions;
		let velocities = pool.[Friend]nextVelocities;
		let radii = pool.[Friend]radii;
		let masses = pool.[Friend]inverseMasses;
		double reach = (double)radii[a] + radii[b];
		double dx = ((double)positions[b].x - positions[a].x) / reach;
		double dy = ((double)positions[b].y - positions[a].y) / reach;
		double q = dx * dx + dy * dy;
		if (!(q < 1))
			return true;
		double scale = Math.Max(Math.Abs(dx), Math.Abs(dy));
		double distance = 0;
		if (scale > 0)
			distance = scale * PhysicsMath.Sqrt((float)((dx / scale) * (dx / scale) + (dy / scale) * (dy / scale)));
		Vector2D normal = .(1, 0);
		if (distance > 0)
			normal = .((float)(dx / distance), (float)(dy / distance));
		else if (pool.[Friend]positions[b] != pool.[Friend]positions[a])
		{
			// Use the previous side for coincident predictions when it is defined.
			let old = pool.[Friend]positions[b] - pool.[Friend]positions[a];
			float oldScale = Math.Max(PhysicsMath.Abs(old.x), PhysicsMath.Abs(old.y));
			if (oldScale > 0 && oldScale <= float.MaxValue)
			{
				let axis = old / oldScale;
				normal = axis / axis.Length;
			}
		}
		double depth = reach * (1 - distance);
		double fractionA = masses[a] / ((double)masses[a] + masses[b]);
		double fractionB = 1 - fractionA;
		Remember(ClothSelfContact { particleA = pool.[Friend]tokens[a], particleB = pool.[Friend]tokens[b],
			point = positions[a] + normal * radii[a], normal = normal, depth = (float)Math.Min(depth, float.MaxValue) });
		positions[a] -= normal * (float)(depth * fractionA);
		positions[b] += normal * (float)(depth * fractionB);
		double approach = ((double)velocities[a].x - velocities[b].x) * normal.x
			+ ((double)velocities[a].y - velocities[b].y) * normal.y;
		if (approach > 0)
		{
			velocities[a] -= normal * (float)(approach * fractionA);
			velocities[b] += normal * (float)(approach * fractionB);
		}
		return ParticleStorage.[Friend]FiniteBounds(positions[a], radii[a])
			&& ParticleStorage.[Friend]FiniteBounds(positions[b], radii[b]);
	}

	private void Remember(ClothSelfContact contact)
	{
		int lo = 0, hi = contacts.Count;
		while (lo < hi)
		{
			int mid = (lo + hi) / 2;
			if (contacts[mid].[Friend]Before(contact))
				lo = mid + 1;
			else
				hi = mid;
		}
		if (lo < contacts.Count && !contact.[Friend]Before(contacts[lo]))
		{
			if (contact.depth > contacts[lo].depth)
				contacts[lo] = contact;
			return;
		}
		if (contacts.Count < contactCapacity)
			contacts.Add(default);
		else
			saturated = true;
		if (lo == contacts.Count)
			return;
		for (int i = contacts.Count - 1; i > lo; i--)
			contacts[i] = contacts[i - 1];
		contacts[lo] = contact;
	}
}
