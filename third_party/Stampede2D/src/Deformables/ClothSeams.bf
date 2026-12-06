using System;
using Stampede2D.Globals;

namespace Stampede2D.Deformables;

class ClothSeams
{
	public const int MaxSeams = 256;
	public const int MaxTears = 4;
	public const uint8 Pending = 2;
	public const uint8 Torn = 3;

	public struct Seam
	{
		public ParticleHandle a;
		public ParticleHandle b;
		public ParticleHandle copyA;
		public ParticleHandle copyB;
		public float restLength;
		public float openingStrain;
		public float reactionForce;
		public uint8 streak;
	}

	public Seam[] seams ~ delete _;
	private bool[] exceeded ~ delete _;
	public int count;
	public int eventCount;
	public uint32[MaxTears] events;

	public this(int capacity)
	{
		seams = new Seam[capacity];
		exceeded = new bool[capacity];
	}

	public int ReservedBytes => seams.Count * (strideof(Seam) + strideof(bool)) + strideof(uint32[MaxTears]);

	public uint32 Add(ClothSeamDef def, Span<ParticleHandle> handles, float length)
	{
		seams[count++] = .{ a = handles[def.a], b = handles[def.b], copyA = handles[def.copyA],
			copyB = handles[def.copyB], restLength = length, openingStrain = def.openingStrain,
			reactionForce = def.reactionForce };
		return (uint32)count;
	}

	public bool References(ParticleHandle vertex)
	{
		for (int i < count)
		{
			let seam = seams[i];
			if (seam.a.token == vertex.token || seam.b.token == vertex.token
				|| seam.copyA.token == vertex.token || seam.copyB.token == vertex.token)
				return true;
		}
		return false;
	}

	public bool TryGetEvent(int ordinal, out ClothTear tear)
	{
		tear = default;
		if (ordinal < 0 || ordinal >= eventCount)
			return false;
		let id = events[ordinal];
		let seam = seams[(int)id - 1];
		tear = .{ edgeId = id, a = seam.a.token, b = seam.b.token,
			copyA = seam.copyA.token, copyB = seam.copyB.token };
		return true;
	}

	public void BeginTick(SoftConstraints constraints)
	{
		eventCount = 0;
		for (int i < count)
		{
			exceeded[i] = false;
			ref Seam seam = ref seams[i];
			if (seam.streak != Pending || eventCount == MaxTears)
				continue;
			seam.streak = Torn;
			events[eventCount++] = (uint32)(i + 1);
			Release(constraints, seam.a, seam.copyA);
			Release(constraints, seam.b, seam.copyB);
		}
	}

	private static bool Matches(ParticleHandle a, ParticleHandle b, ParticleHandle x, ParticleHandle y)
		=> (a.token == x.token && b.token == y.token) || (a.token == y.token && b.token == x.token);

	public bool HasWeld(ParticleHandle a, ParticleHandle b)
	{
		for (int i < count)
		{
			let seam = seams[i];
			if (seam.streak != Torn && (Matches(a, b, seam.a, seam.copyA) || Matches(a, b, seam.b, seam.copyB)))
				return true;
		}
		return false;
	}

	private void Release(SoftConstraints constraints, ParticleHandle a, ParticleHandle b)
	{
		if (!HasWeld(a, b))
			constraints.[Friend]RemoveWeld(a, b);
	}

	public void SampleStrain(Vector2D[] predicted)
	{
		for (int i < count)
		{
			let seam = seams[i];
			if (seam.streak >= Pending || seam.openingStrain == 0 || exceeded[i])
				continue;
			double threshold = (double)seam.openingStrain * seam.restLength;
			exceeded[i] = SeparationSquared(predicted[seam.a.index], predicted[seam.copyA.index]) > threshold * threshold
				|| SeparationSquared(predicted[seam.b.index], predicted[seam.copyB.index]) > threshold * threshold;
		}
	}

	private static double SeparationSquared(Vector2D a, Vector2D b)
	{
		double x = (double)a.x - b.x, y = (double)a.y - b.y;
		return x * x + y * y;
	}

	public void SampleReaction(SoftConstraints constraints, float delta)
	{
		for (int i < count)
		{
			let seam = seams[i];
			if (seam.streak >= Pending || seam.reactionForce == 0 || exceeded[i])
				continue;
			double threshold = (double)seam.reactionForce * delta * delta;
			exceeded[i] = constraints.[Friend]WeldReactionSquared(seam.a, seam.copyA) > threshold * threshold
				|| constraints.[Friend]WeldReactionSquared(seam.b, seam.copyB) > threshold * threshold;
		}
	}

	public void EndTick()
	{
		for (int i < count)
			if (seams[i].streak < Pending)
				seams[i].streak = exceeded[i] ? seams[i].streak + 1 : 0;
	}
}
