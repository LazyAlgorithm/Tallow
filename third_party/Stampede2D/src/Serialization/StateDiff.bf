using System;
using System.Collections;
using System.Reflection;
using Stampede2D.Collision;
using Stampede2D.Globals;
using Stampede2D.Joints;
using Stampede2D.Serialization;

namespace Stampede2D;

// One hash per part of the state, to narrow down a desync before DiffState.
public struct SubsystemHashes
{
	public uint64 bodies;
	public uint64 shapes;
	public uint64 joints;
	// Touching pairs and warm-start impulses.
	public uint64 pairs;
	// Pending commands; not part of ComputeStateHash.
	public uint64 queue;
	public uint64 softBodies;
	public uint64 fluids;
}

public enum StateDiffKind
{
	Same,
	// Either input is not a loadable state.
	Invalid,
	Tick,
	// index = body slot.
	Body,
	// index = shape slot, or the element of the pool named by field.
	Shape,
	// index = joint slot.
	Joint,
	Contact,
	Pair,
	Settings,
	SoftBody,
	Fluid
}

extension PhysicsWorld
{
	public SubsystemHashes ComputeSubsystemHashes()
	{
		using (syncMonitor.Enter())
		{
			SubsystemHashes hashes;
			hashes.bodies = StateHasher.ComputeBodies(storage, tickCount);
			hashes.shapes = StateHasher.ComputeShapes(shapes);
			hashes.joints = StateHasher.ComputeJoints(joints);
			hashes.pairs = StateHasher.ComputePairs(warmStartImpulses, pairStates);
			hashes.queue = commands.ComputeHash();
			hashes.softBodies = HashSoftState(PhysicsMath.FnvOffsetBasis);
			hashes.fluids = HashFluidState(PhysicsMath.FnvOffsetBasis);
			return hashes;
		}
	}

	// First difference between two SaveState outputs, bit for bit. `field` is
	// replaced with its name; index is -1 where there is no slot. Identity tokens
	// for rigid objects are ignored except for soft references to them.
	// Diagnostics only: builds two worlds.
	public static StateDiffKind DiffState(Span<uint8> first, Span<uint8> second, String field, out int index)
	{
		field.Clear();
		index = -1;
		PhysicsWorld a = scope .(0);
		PhysicsWorld b = scope .(0);
		if (!a.RestoreState(first) || !b.RestoreState(second))
			return .Invalid;

		if (a.tickCount != b.tickCount)
		{
			field.Set("tickCount");
			return .Tick;
		}

		if (a.storage.positions.Count != b.storage.positions.Count)
		{
			field.Set("positions.Count");
			return .Body;
		}
		for (int i < a.storage.positions.Count)
		{
			index = i;
			if (Differs(&a.storage.positions[i], &b.storage.positions[i], "positions", field))
				return .Body;
			if (Differs(&a.storage.rotations[i], &b.storage.rotations[i], "rotations", field))
				return .Body;
			if (Differs(&a.storage.velocities[i], &b.storage.velocities[i], "velocities", field))
				return .Body;
			if (Differs(&a.storage.angularVelocities[i], &b.storage.angularVelocities[i], "angularVelocities", field))
				return .Body;
			if (Differs(&a.storage.prevPositions[i], &b.storage.prevPositions[i], "prevPositions", field))
				return .Body;
			if (Differs(&a.storage.prevRotations[i], &b.storage.prevRotations[i], "prevRotations", field))
				return .Body;
			if (Differs(&a.storage.active[i], &b.storage.active[i], "active", field))
				return .Body;
			if (Differs(&a.storage.generations[i], &b.storage.generations[i], "generations", field))
				return .Body;
			if (Differs(&a.storage.flags[i], &b.storage.flags[i], "flags", field))
				return .Body;
			if (Differs(&a.storage.massModes[i], &b.storage.massModes[i], "massModes", field))
				return .Body;
			if (Differs(&a.storage.motions[i], &b.storage.motions[i], "motions", field))
				return .Body;
			if (Differs(&a.storage.hasTargets[i], &b.storage.hasTargets[i], "hasTargets", field))
				return .Body;
			if (Differs(&a.storage.targetPositions[i], &b.storage.targetPositions[i], "targetPositions", field))
				return .Body;
			if (Differs(&a.storage.targetRotations[i], &b.storage.targetRotations[i], "targetRotations", field))
				return .Body;
			if (Differs(&a.storage.colliderTypes[i], &b.storage.colliderTypes[i], "colliderTypes", field))
				return .Body;
			if (Differs(&a.storage.masses[i], &b.storage.masses[i], "masses", field))
				return .Body;
			if (Differs(&a.storage.invMasses[i], &b.storage.invMasses[i], "invMasses", field))
				return .Body;
			if (Differs(&a.storage.inertias[i], &b.storage.inertias[i], "inertias", field))
				return .Body;
			if (Differs(&a.storage.invInertias[i], &b.storage.invInertias[i], "invInertias", field))
				return .Body;
			if (Differs(&a.storage.centersOfMass[i], &b.storage.centersOfMass[i], "centersOfMass", field))
				return .Body;
			if (Differs(&a.storage.gravityScales[i], &b.storage.gravityScales[i], "gravityScales", field))
				return .Body;
			if (Differs(&a.storage.linearDampings[i], &b.storage.linearDampings[i], "linearDampings", field))
				return .Body;
			if (Differs(&a.storage.angularDampings[i], &b.storage.angularDampings[i], "angularDampings", field))
				return .Body;
			if (Differs(&a.storage.extras[i], &b.storage.extras[i], "extras", field))
				return .Body;
			if (Differs(&a.storage.forces[i], &b.storage.forces[i], "forces", field))
				return .Body;
			if (Differs(&a.storage.torques[i], &b.storage.torques[i], "torques", field))
				return .Body;
			if (Differs(&a.storage.sleepTimers[i], &b.storage.sleepTimers[i], "sleepTimers", field))
				return .Body;
			if (Differs(&a.storage.bodyAABBs[i], &b.storage.bodyAABBs[i], "bodyAABBs", field))
				return .Body;
			if (Differs(&a.storage.frontBuffer[i], &b.storage.frontBuffer[i], "frontBuffer", field))
				return .Body;
			if (Differs(&a.storage.backBuffer[i], &b.storage.backBuffer[i], "backBuffer", field))
				return .Body;
			if (Differs(&a.storage.teleported[i], &b.storage.teleported[i], "teleported", field))
				return .Body;
		}
		if (ListDiffers(a.storage.freeSlots, b.storage.freeSlots, "freeSlots", field, out index))
			return .Body;
		if (ListDiffers(a.storage.firstJointIndices, b.storage.firstJointIndices, "firstJointIndices", field, out index))
			return .Body;
		if (ListDiffers(a.shapes.metas, b.shapes.metas, "metas", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.circles, b.shapes.circles, "circles", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.boxes, b.shapes.boxes, "boxes", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.capsules, b.shapes.capsules, "capsules", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.polygons, b.shapes.polygons, "polygons", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.segments, b.shapes.segments, "segments", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.chains, b.shapes.chains, "chains", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.chainVertices, b.shapes.chainVertices, "chainVertices", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.firstShapeIndices, b.shapes.firstShapeIndices, "firstShapeIndices", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.nextColliderIndices, b.shapes.nextColliderIndices, "nextColliderIndices", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freeMetas, b.shapes.freeMetas, "freeMetas", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freeCircles, b.shapes.freeCircles, "freeCircles", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freeBoxes, b.shapes.freeBoxes, "freeBoxes", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freeCapsules, b.shapes.freeCapsules, "freeCapsules", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freePolygons, b.shapes.freePolygons, "freePolygons", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freeSegments, b.shapes.freeSegments, "freeSegments", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freeChains, b.shapes.freeChains, "freeChains", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freeChainStarts, b.shapes.freeChainStarts, "freeChainStarts", field, out index))
			return .Shape;
		if (ListDiffers(a.shapes.freeChainCounts, b.shapes.freeChainCounts, "freeChainCounts", field, out index))
			return .Shape;
		if (ListDiffers(a.joints.metas, b.joints.metas, "metas", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.distanceJoints, b.joints.distanceJoints, "distanceJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Distance:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.revoluteJoints, b.joints.revoluteJoints, "revoluteJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Revolute:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.prismaticJoints, b.joints.prismaticJoints, "prismaticJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Prismatic:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.wheelJoints, b.joints.wheelJoints, "wheelJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Wheel:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.mouseJoints, b.joints.mouseJoints, "mouseJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Mouse:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.auxJoints, b.joints.auxJoints, "auxJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .DampedRotarySpring, .RotaryLimit, .SimpleMotor:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.weldJoints, b.joints.weldJoints, "weldJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Weld:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.frictionJoints, b.joints.frictionJoints, "frictionJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Friction:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.motorJoints, b.joints.motorJoints, "motorJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Motor:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.pulleyJoints, b.joints.pulleyJoints, "pulleyJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Pulley:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.gearJoints, b.joints.gearJoints, "gearJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Gear:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.grooveJoints, b.joints.grooveJoints, "grooveJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Groove:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.ratchetJoints, b.joints.ratchetJoints, "ratchetJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Ratchet:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.genericJoints, b.joints.genericJoints, "genericJoints", field, out index))
		{
			// Report the joint slot that owns the pool element.
			for (int slot < a.joints.metas.Count)
			{
				var meta = ref a.joints.metas[slot];
				if (meta.active && meta.poolIndex == index)
				{
					switch (meta.type)
					{
					case .Generic:
						index = slot;
						return .Joint;
					default:
					}
				}
			}
			return .Joint;
		}
		if (ListDiffers(a.joints.freeMetas, b.joints.freeMetas, "freeMetas", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeDistanceJoints, b.joints.freeDistanceJoints, "freeDistanceJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeRevoluteJoints, b.joints.freeRevoluteJoints, "freeRevoluteJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freePrismaticJoints, b.joints.freePrismaticJoints, "freePrismaticJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeWheelJoints, b.joints.freeWheelJoints, "freeWheelJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeMouseJoints, b.joints.freeMouseJoints, "freeMouseJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeAuxJoints, b.joints.freeAuxJoints, "freeAuxJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeWeldJoints, b.joints.freeWeldJoints, "freeWeldJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeFrictionJoints, b.joints.freeFrictionJoints, "freeFrictionJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeMotorJoints, b.joints.freeMotorJoints, "freeMotorJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freePulleyJoints, b.joints.freePulleyJoints, "freePulleyJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeGearJoints, b.joints.freeGearJoints, "freeGearJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeGrooveJoints, b.joints.freeGrooveJoints, "freeGrooveJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeRatchetJoints, b.joints.freeRatchetJoints, "freeRatchetJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.joints.freeGenericJoints, b.joints.freeGenericJoints, "freeGenericJoints", field, out index))
			return .Joint;
		if (ListDiffers(a.warmStartImpulses, b.warmStartImpulses, "warmStartImpulses", field, out index))
			return .Contact;
		if (a.pairStates.Count != b.pairStates.Count)
		{
			field.Set("pairStates.Count");
			index = -1;
			return .Pair;
		}
		for (int i < a.pairStates.Count)
		{
			PairState left = a.pairStates[i];
			PairState right = b.pairStates[i];
			right.tokenA = left.tokenA;
			right.tokenB = left.tokenB;
			index = i;
			if (Differs(&left, &right, "pairStates", field))
				return .Pair;
		}

		index = -1;
		if (Differs(&a.worldGravity, &b.worldGravity, "worldGravity", field))
			return .Settings;
		if (Differs(&a.stepDeltaTime, &b.stepDeltaTime, "stepDeltaTime", field))
			return .Settings;
		if (Differs(&a.worldBounds, &b.worldBounds, "worldBounds", field))
			return .Settings;
		if (Differs(&a.useWorldBounds, &b.useWorldBounds, "useWorldBounds", field))
			return .Settings;
		if (Differs(&a.worldBoundsMode, &b.worldBoundsMode, "worldBoundsMode", field))
			return .Settings;
		if (Differs(&a.maxCoordinate, &b.maxCoordinate, "maxCoordinate", field))
			return .Settings;
		if (Differs(&a.fixedOnlyAutomaticCcd, &b.fixedOnlyAutomaticCcd, "fixedOnlyAutomaticCcd", field))
			return .Settings;
		if (Differs(&a.solverTunables.velocityIterations, &b.solverTunables.velocityIterations, "velocityIterations", field))
			return .Settings;
		if (Differs(&a.solverTunables.positionIterations, &b.solverTunables.positionIterations, "positionIterations", field))
			return .Settings;
		if (Differs(&a.solverTunables.subSteps, &b.solverTunables.subSteps, "subSteps", field))
			return .Settings;
		if (Differs(&a.solverTunables.contactHertz, &b.solverTunables.contactHertz, "contactHertz", field))
			return .Settings;
		if (Differs(&a.solverTunables.contactDampingRatio, &b.solverTunables.contactDampingRatio, "contactDampingRatio", field))
			return .Settings;
		if (Differs(&a.solverTunables.maxCorrection, &b.solverTunables.maxCorrection, "maxCorrection", field))
			return .Settings;
		if (Differs(&a.solverTunables.restitutionThreshold, &b.solverTunables.restitutionThreshold, "restitutionThreshold", field))
			return .Settings;
		if (Differs(&a.solverTunables.jointRecovery, &b.solverTunables.jointRecovery, "jointRecovery", field))
			return .Settings;
		if (Differs(&a.solverTunables.linearSleepThreshold, &b.solverTunables.linearSleepThreshold, "linearSleepThreshold", field))
			return .Settings;
		if (Differs(&a.solverTunables.angularSleepThreshold, &b.solverTunables.angularSleepThreshold, "angularSleepThreshold", field))
			return .Settings;
		if (Differs(&a.solverTunables.speculativeDistance, &b.solverTunables.speculativeDistance, "speculativeDistance", field))
			return .Settings;
		if (Differs(&a.solverTunables.internalEdgeRemoval, &b.solverTunables.internalEdgeRemoval, "internalEdgeRemoval", field))
			return .Settings;
		ReadStateSections(first.Slice(StateHeaderSize), ?, let softA, let fluidA, ?);
		ReadStateSections(second.Slice(StateHeaderSize), ?, let softB, let fluidB, ?);
		if (softA.Length != softB.Length)
		{
			field.Set("softBodyBytes");
			return .SoftBody;
		}
		for (int i < softA.Length)
		{
			if (softA[i] != softB[i])
			{
				field.Set("softBodyByte");
				index = i;
				return .SoftBody;
			}
		}
		if (fluidA.Length != fluidB.Length)
		{
			field.Set("fluidBytes");
			return .Fluid;
		}
		for (int i < fluidA.Length)
		{
			if (fluidA[i] != fluidB[i])
			{
				field.Set("fluidByte");
				index = i;
				return .Fluid;
			}
		}
		return .Same;
	}

	private static bool ListDiffers<T>(List<T> a, List<T> b, StringView name, String field, out int index)
	{
		for (index = 0; index < Math.Min(a.Count, b.Count); index++)
			if (Differs(a.Ptr + index, b.Ptr + index, name, field))
				return true;
		if (a.Count == b.Count)
		{
			index = -1;
			return false;
		}
		field.Set(name);
		field.Append(".Count");
		return true;
	}

	private static bool Differs<T>(T* a, T* b, StringView name, String field)
	{
		field.Set(name);
		if (MemberDiffers(typeof(T), (uint8*)a, (uint8*)b, field))
			return true;
		field.Clear();
		return false;
	}

	// Walks [Reflect] structs member by member (so padding is never
	// compared and the member can be named); anything else is compared as bytes.
	private static bool MemberDiffers(Type type, uint8* a, uint8* b, String path)
	{
		if (type.IsStruct && !type.IsPrimitive && !type.IsEnum)
		{
			if (let instance = type as TypeInstance)
			{
				bool reflected = false;
				for (let member in instance.GetFields())
				{
					if (member.IsStatic || member.IsConst)
						continue;
					reflected = true;
					int length = path.Length;
					path.Append('.');
					path.Append(member.Name);
					if (MemberDiffers(member.FieldType, a + member.MemberOffset, b + member.MemberOffset, path))
						return true;
					path.RemoveToEnd(length);
				}
				if (reflected)
					return false;
			}
		}
		return Internal.MemCmp(a, b, type.Size) != 0;
	}
}
