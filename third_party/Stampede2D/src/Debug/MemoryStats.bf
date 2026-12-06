using System;
using System.Collections;

// Byte footprint of each subsystem for PhysicsWorld.GetMemoryStats. One block
// namespace per extended type's namespace, which extensions require.

namespace Stampede2D.Bodies
{
	extension BodyStorage
	{
		public int MemoryBytes()
		{
			return MemorySize.Of(positions) + MemorySize.Of(prevPositions) + MemorySize.Of(velocities) + MemorySize.Of(rotations)
				+ MemorySize.Of(prevRotations) + MemorySize.Of(angularVelocities) + MemorySize.Of(masses) + MemorySize.Of(invMasses)
				+ MemorySize.Of(inertias) + MemorySize.Of(invInertias) + MemorySize.Of(centersOfMass) + MemorySize.Of(gravityScales)
				+ MemorySize.Of(linearDampings) + MemorySize.Of(angularDampings) + MemorySize.Of(extras) + MemorySize.Of(forces)
				+ MemorySize.Of(torques) + MemorySize.Of(sleepTimers) + MemorySize.Of(bodyAABBs) + MemorySize.Of(flags)
				+ MemorySize.Of(massModes) + MemorySize.Of(motions) + MemorySize.Of(hasTargets) + MemorySize.Of(targetPositions)
				+ MemorySize.Of(targetRotations) + MemorySize.Of(colliderTypes) + MemorySize.Of(generations) + MemorySize.Of(tokens)
				+ MemorySize.Of(active) + MemorySize.Of(firstJointIndices) + MemorySize.Of(frontBuffer) + MemorySize.Of(backBuffer)
				+ MemorySize.Of(teleported) + MemorySize.Of(freeSlots)
				+ MemorySize.Of(movingSlots);
		}

		public void Reserve(int count)
		{
			positions.Reserve(count);
			prevPositions.Reserve(count);
			velocities.Reserve(count);
			rotations.Reserve(count);
			prevRotations.Reserve(count);
			angularVelocities.Reserve(count);
			masses.Reserve(count);
			invMasses.Reserve(count);
			inertias.Reserve(count);
			invInertias.Reserve(count);
			centersOfMass.Reserve(count);
			gravityScales.Reserve(count);
			linearDampings.Reserve(count);
			angularDampings.Reserve(count);
			extras.Reserve(count);
			forces.Reserve(count);
			torques.Reserve(count);
			sleepTimers.Reserve(count);
			bodyAABBs.Reserve(count);
			flags.Reserve(count);
			massModes.Reserve(count);
			motions.Reserve(count);
			hasTargets.Reserve(count);
			targetPositions.Reserve(count);
			targetRotations.Reserve(count);
			colliderTypes.Reserve(count);
			generations.Reserve(count);
			tokens.Reserve(count);
			active.Reserve(count);
			firstJointIndices.Reserve(count);
			frontBuffer.Reserve(count);
			backBuffer.Reserve(count);
			teleported.Reserve(count);
			movingSlots.Reserve(count);
		}
	}

	extension CommandQueue
	{
		public int MemoryBytes() => MemorySize.Of(pending) + MemorySize.Of(due);
	}
}

namespace Stampede2D.Colliders
{
	extension ShapeStorage
	{
		public int MemoryBytes()
		{
			return MemorySize.Of(circles) + MemorySize.Of(boxes) + MemorySize.Of(capsules) + MemorySize.Of(polygons)
				+ MemorySize.Of(segments) + MemorySize.Of(chains) + MemorySize.Of(metas) + MemorySize.Of(firstShapeIndices)
				+ MemorySize.Of(nextColliderIndices) + MemorySize.Of(chainVertices) + MemorySize.Of(freeMetas) + MemorySize.Of(tokens)
				+ MemorySize.Of(freeCircles) + MemorySize.Of(freeBoxes) + MemorySize.Of(freeCapsules) + MemorySize.Of(freePolygons)
				+ MemorySize.Of(freeSegments) + MemorySize.Of(freeChains) + MemorySize.Of(freeChainStarts) + MemorySize.Of(freeChainCounts);
		}
	}
}

namespace Stampede2D.Joints
{
	extension JointStorage
	{
		public int MemoryBytes()
		{
			return MemorySize.Of(metas) + MemorySize.Of(distanceJoints) + MemorySize.Of(revoluteJoints) + MemorySize.Of(prismaticJoints)
				+ MemorySize.Of(wheelJoints) + MemorySize.Of(mouseJoints) + MemorySize.Of(auxJoints) + MemorySize.Of(weldJoints)
				+ MemorySize.Of(frictionJoints) + MemorySize.Of(motorJoints) + MemorySize.Of(pulleyJoints) + MemorySize.Of(gearJoints)
				+ MemorySize.Of(grooveJoints) + MemorySize.Of(ratchetJoints) + MemorySize.Of(genericJoints) + MemorySize.Of(freeMetas)
				+ MemorySize.Of(tokens) + MemorySize.Of(freeDistanceJoints) + MemorySize.Of(freeRevoluteJoints)
				+ MemorySize.Of(freePrismaticJoints) + MemorySize.Of(freeWheelJoints) + MemorySize.Of(freeMouseJoints)
				+ MemorySize.Of(freeAuxJoints) + MemorySize.Of(freeWeldJoints) + MemorySize.Of(freeFrictionJoints)
				+ MemorySize.Of(freeMotorJoints) + MemorySize.Of(freePulleyJoints) + MemorySize.Of(freeGearJoints)
				+ MemorySize.Of(freeGrooveJoints) + MemorySize.Of(freeRatchetJoints) + MemorySize.Of(freeGenericJoints)
				+ MemorySize.Of(destroyScratch) + MemorySize.Of(dependentGears);
		}
	}

	extension JointSolver
	{
		public int MemoryBytes() => MemorySize.Of(rows) + MemorySize.Of(rowInfos) + MemorySize.Of(rowStarts)
			+ MemorySize.Of(rowCounts) + MemorySize.Of(assemblyOrder) + MemorySize.Of(weldPartners) + MemorySize.Of(weldRootsByBody);
	}
}

namespace Stampede2D.Collision
{
	extension ImpulseSolver
	{
		public int MemoryBytes() => MemorySize.Of(constraints) + MemorySize.Of(blocks);
	}

	extension ConstraintGraph
	{
		public int MemoryBytes() => MemorySize.Of(bodyColorMasks) + MemorySize.Of(colorItems) + MemorySize.Of(colorStarts)
			+ MemorySize.Of(itemColors) + MemorySize.Of(colorFill) + MemorySize.Of(overflowBodies) + MemorySize.Of(overflowStarts)
			+ MemorySize.Of(overflowCounts) + MemorySize.Of(validationBodyStamps) + MemorySize.Of(validationItemStamps);
	}

	extension BroadphaseTree
	{
		public int MemoryBytes() => MemorySize.Of(pairs) + MemorySize.Of(proxies) + MemorySize.Of(kinds) + MemorySize.Of(candidates)
			+ MemorySize.Of(bulkLeaves) + staticTree.MemoryBytes() + dynamicTree.MemoryBytes();
	}

	extension AABBTree
	{
		// A binary tree with n leaves has 2n - 1 nodes.
		public int LiveNodeCount => leafCount > 0 ? leafCount * 2 - 1 : 0;

		public int MemoryBytes() => MemorySize.Of(nodeBounds) + MemorySize.Of(parents) + MemorySize.Of(children1)
			+ MemorySize.Of(children2) + MemorySize.Of(heights) + MemorySize.Of(userValues) + MemorySize.Of(stack);
	}
}

namespace Stampede2D.Deformables
{
	extension ParticleStorage
	{
		public ParticleStorageStats GetStats()
		{
			using (syncMonitor.Enter())
			{
				ParticleStorageStats stats = .();
				stats.count = activeSlots.Count;
				stats.capacity = capacity;
				stats.reservedCapacity = positions.Count;
				stats.reservedBytes = MemorySize.Of(positions) + MemorySize.Of(previousPositions)
					+ MemorySize.Of(velocities) + MemorySize.Of(forces) + MemorySize.Of(radii)
					+ MemorySize.Of(inverseMasses) + MemorySize.Of(generations) + MemorySize.Of(tokens)
					+ MemorySize.Of(nextPositions) + MemorySize.Of(nextVelocities)
					+ MemorySize.Of(activeSlots) + MemorySize.Of(freeSlots);
				stats.capacityRejections = capacityRejections;
				return stats;
			}
		}
	}
}
