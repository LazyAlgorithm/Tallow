using System;

namespace Stampede2D;

// A selected solid CCD path cutoff, in chronological order within the tick.
// A confirmed cast can still end in a safe stop. appliedImpact records whether
// the response changed velocity. Geometry samples the selected path at cutoff
// in world space, with the normal pointing from B toward A.
public struct CcdWitness
{
	public uint32 bodySlotA;
	public uint32 bodySlotB;
	public uint32 generationA;
	public uint32 generationB;
	public int shapeSlotA;
	public int shapeSlotB;
	public int partA;
	public int partB;
	public double fraction;
	public bool confirmed;
	public bool appliedImpact;
	public bool impactLimit;
	public bool hasGeometry;
	public Vector2D pointA;
	public Vector2D pointB;
	public Vector2D normal;
}

public struct StepDebugStats
{
	public uint64 tick; // Completed tick (same as TickCount after Step).
	public uint64 toiCasts;
	public uint64 toiIterations;
	public uint64 toiIterationLimits;
	public int impacts;
	public int unresolved;
	public bool impactLimit;
	public int droppedWitnesses;
	// Final discrete substep, after position correction and velocity
	// relaxation and before CCD. Contact points each carry two solver rows.
	public int contactPoints;
	public int jointRows;
	public int blocks;
	public int colors;
	public float maxNormalVelocityError;
	public float maxPenetrationBeyondSlop;
}

extension PhysicsWorld
{
	public const int MaxCcdWitnesses = MaxCcdImpactsPerTick + 1;

	private CcdWitness[] ccdWitnesses ~ delete _;
	private int ccdWitnessCount;
	private StepDebugStats stepDebugStats;

	// A positive capacity enables both CCD and solver diagnostics. Zero
	// disables them and releases the buffer. Configuration clears old results.
	public bool ConfigureStepDebug(int witnessCapacity)
	{
		if (witnessCapacity < 0 || witnessCapacity > MaxCcdWitnesses)
			return false;

		using (syncMonitor.Enter())
		{
			if ((ccdWitnesses?.Count ?? 0) != witnessCapacity)
			{
				delete ccdWitnesses;
				ccdWitnesses = witnessCapacity == 0 ? null : new CcdWitness[witnessCapacity];
			}
			stepDebugStats = default;
			ccdWitnessCount = 0;
			return true;
		}
	}

	// Copies the prefix that fits and returns the full retained count.
	// Stats and witnesses are copied under the same lock.
	public int GetStepDebug(Span<CcdWitness> output, out StepDebugStats stats)
	{
		using (syncMonitor.Enter())
		{
			stats = stepDebugStats;
			for (int i < Math.Min(output.Length, ccdWitnessCount))
				output[i] = ccdWitnesses[i];
			return ccdWitnessCount;
		}
	}

	private void NoteToiWork(int iterations, bool limit)
	{
		if (ccdWitnesses == null)
			return;
		stepDebugStats.toiCasts++;
		stepDebugStats.toiIterations += (uint64)iterations;
		if (limit)
			stepDebugStats.toiIterationLimits++;
	}

	private int NoteCcdWitness(double fraction, bool impactLimit)
	{
		if (ccdWitnesses == null)
			return -1;

		stepDebugStats.impactLimit |= impactLimit;
		if (ccdWitnessCount == ccdWitnesses.Count)
		{
			stepDebugStats.droppedWitnesses++;
			return -1;
		}

		let pair = ccdHit.pair;
		CcdWitness witness = .()
		{
			bodySlotA = pair.slotA, bodySlotB = pair.slotB,
			generationA = pair.generationA, generationB = pair.generationB,
			shapeSlotA = ccdHit.shapeA, shapeSlotB = ccdHit.shapeB,
			partA = ccdHit.partA, partB = ccdHit.partB, fraction = fraction,
			confirmed = ccdHit.confirmed, impactLimit = impactLimit
		};
		if (witness.confirmed)
		{
			let motionA = ccdBodies[(int)pair.slotA].motion;
			let motionB = ccdBodies[(int)pair.slotB].motion;
			let contact = SweepDistance(ccdHit.shapeA, ccdHit.partA, motionA,
				ccdHit.shapeB, ccdHit.partB, motionB, ccdHit.time, let upper);
			let pivot = SweepPivot(motionA, ccdHit.time);
			witness.pointA = pivot + contact.pointA;
			witness.pointB = pivot + contact.pointB;
			witness.normal = contact.normal;
			witness.hasGeometry = witness.normal.LengthSquared > 0.5f && witness.normal.LengthSquared < 1.5f
				&& Math.Abs(witness.pointA.x) <= float.MaxValue && Math.Abs(witness.pointA.y) <= float.MaxValue
				&& Math.Abs(witness.pointB.x) <= float.MaxValue && Math.Abs(witness.pointB.y) <= float.MaxValue;
		}
		ccdWitnesses[ccdWitnessCount] = witness;
		return ccdWitnessCount++;
	}
}
