using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D;

// Edits and teleports of live joints. Edits are queued, never move a body by
// themselves and start the joint cold; the position solver closes any new error
// without turning it into velocity.
extension PhysicsWorld
{
	private List<int> carriedBodies = new .() ~ delete _;

	// Body-local anchors of a two-body fixed, hinge, slider, rope or spring joint.
	public JointConfigError SetJointAnchors(JointId id, Vector2D anchorA, Vector2D anchorB)
	{
		return QueueJointEdit(JointEdit(.SetJointAnchors, id, anchorA, anchorB));
	}

	// Slider only. As at creation, relative rotation is locked where axisB is
	// parallel to axisA.
	public JointConfigError SetJointAxis(JointId id, Vector2D axisA, Vector2D axisB)
	{
		return QueueJointEdit(JointEdit(.SetJointAxis, id, axisA, axisB));
	}

	// Fixed joint only: both local anchor poses.
	public JointConfigError SetJointFrames(JointId id, BodyTransform frameA, BodyTransform frameB)
	{
		PhysicsCommand command = JointEdit(.SetJointFrames, id, frameA.position, frameB.position);
		command.scalar = frameA.rotation;
		command.scalar2 = frameB.rotation;
		return QueueJointEdit(command);
	}

	// 1 live, 0 absent, -1 unavailable. Magnitudes of the last solve (N, Nm).
	public int JointReaction(JointId id, out float force, out float torque)
	{
		force = 0.0f;
		torque = 0.0f;
		using (syncMonitor.Enter())
		{
			int index;
			if (!joints.TryGetMeta(id, out index))
				return joints.IsPending(id) ? -1 : 0;
			force = joints.metas[index].reactionForce;
			torque = joints.metas[index].reactionTorque;
			return 1;
		}
	}

	// Breaks reported by the last Step, in JointId order. Writes the first
	// events.Length and returns the total; reading does not consume.
	public int JointBreakEvents(Span<JointBreakEvent> events)
	{
		using (syncMonitor.Enter())
		{
			int total = jointEvents.breakEvents.Count;
			for (int i = 0; i < Math.Min(total, events.Length); i++)
				events[i] = jointEvents.breakEvents[i];
			return total;
		}
	}

	private static PhysicsCommand JointEdit(PhysicsCommandType type, JointId id, Vector2D a, Vector2D b)
	{
		PhysicsCommand command = .();
		command.type = type;
		command.joint = id;
		command.vector = a;
		command.point = b;
		return command;
	}

	private JointConfigError QueueJointEdit(PhysicsCommand command)
	{
		using (syncMonitor.Enter())
		{
			JointConfigError error = ValidateJointEdit(command);
			if (error == .None)
				QueueLocal(command);
			return error;
		}
	}

	private JointConfigError ValidateJointEdit(PhysicsCommand command)
	{
		int index;
		if (!joints.TryGetMeta(command.joint, out index))
			return .InvalidJoint;

		JointMeta meta = joints.metas[index];
		bool supported;
		switch (command.type)
		{
		case .SetJointAnchors:
			supported = meta.type == .Weld || meta.type == .Revolute || meta.type == .Prismatic || meta.type == .Distance;
		case .SetJointAxis:
			supported = meta.type == .Prismatic;
		default:
			supported = meta.type == .Weld;
		}
		// World-anchored joints store a world point instead of anchor B.
		if (!supported || !meta.bodyB.IsValid)
			return .UnsupportedKind;

		if (!Finite(command.vector.x) || !Finite(command.vector.y) || !Finite(command.point.x) || !Finite(command.point.y)
			|| !Finite(command.scalar) || !Finite(command.scalar2))
			return .InvalidSettings;
		if (command.type == .SetJointAxis)
		{
			Vector2D axisA = command.vector;
			Vector2D axisB = command.point;
			if (!TryUnitAxis(ref axisA) || !TryUnitAxis(ref axisB))
				return .InvalidSettings;
		}
		return .None;
	}

	// Revalidated here: queued (networked) commands skip the public setters.
	private void ApplyJointEdit(PhysicsCommand command)
	{
		if (ValidateJointEdit(command) != .None)
		{
			Report(.InvalidJointSettings, "command ignored: invalid joint edit");
			return;
		}

		int index = (int)command.joint.index;
		JointMeta meta = joints.metas[index];
		if (command.type == .SetJointAnchors)
		{
			if (meta.type == .Weld)
			{
				var joint = ref joints.weldJoints[meta.poolIndex];
				joint.localAnchorA = command.vector;
				joint.localAnchorB = command.point;
			}
			else if (meta.type == .Revolute)
			{
				var joint = ref joints.revoluteJoints[meta.poolIndex];
				joint.localAnchorA = command.vector;
				joint.localAnchorB = command.point;
			}
			else if (meta.type == .Prismatic)
			{
				var joint = ref joints.prismaticJoints[meta.poolIndex];
				joint.localAnchorA = command.vector;
				joint.localAnchorB = command.point;
			}
			else
			{
				var joint = ref joints.distanceJoints[meta.poolIndex];
				joint.localAnchorA = command.vector;
				joint.localAnchorB = command.point;
			}
		}
		else if (command.type == .SetJointAxis)
		{
			Vector2D axisA = command.vector;
			Vector2D axisB = command.point;
			TryUnitAxis(ref axisA);
			TryUnitAxis(ref axisB);
			var joint = ref joints.prismaticJoints[meta.poolIndex];
			joint.localAxisA = axisA;
			joint.referenceAngle = NearestAngle(PhysicsMath.Atan2(axisA.y, axisA.x) - PhysicsMath.Atan2(axisB.y, axisB.x), meta.bodyA, meta.bodyB);
		}
		else
		{
			var joint = ref joints.weldJoints[meta.poolIndex];
			joint.localAnchorA = command.vector;
			joint.localAnchorB = command.point;
			joint.referenceAngle = NearestAngle(command.scalar - command.scalar2, meta.bodyA, meta.bodyB);
		}

		joints.ClearImpulses(index);
		WakeJointBodies(command.joint);
	}

	// SetPose with carry: every body reachable from this one through enabled
	// joints and dynamic bodies gets the same rigid motion, velocities included.
	// World anchors stay put.
	private void TeleportCarrying(BodyId id, Vector2D position, float rotation)
	{
		int root;
		if (!storage.TryGetIndex(id, out root))
			return;

		// shortcut: Contains makes this O(n^2); use a mark array for huge assemblies.
		carriedBodies.Clear();
		carriedBodies.Add(root);
		for (int i = 0; i < carriedBodies.Count; i++)
		{
			int index = carriedBodies[i];
			for (int jointIndex = joints.FirstJoint(index); jointIndex >= 0; jointIndex = joints.NextJoint(jointIndex, index))
			{
				JointMeta meta = joints.metas[jointIndex];
				if (!meta.flags.HasFlag(.Enabled) || !meta.bodyB.IsValid)
					continue;
				BodyId other = (int)meta.bodyA.index == index ? meta.bodyB : meta.bodyA;
				if (joints.IsDynamic(other) && !carriedBodies.Contains((int)other.index))
					carriedBodies.Add((int)other.index);
			}
		}

		Vector2D pivot = storage.positions[root];
		float turn = rotation - storage.rotations[root];
		for (int index in carriedBodies)
		{
			BodyId body = storage.GetId(index);
			Vector2D target = position + (storage.positions[index] - pivot).Rotate(turn);
			float angle = storage.rotations[index] + turn;
			storage.velocities[index] = storage.velocities[index].Rotate(turn);
			TeleportBody(body, target, angle);
		}
	}

	// A teleport starts the body's joints cold and keeps each joint angle on the
	// turn nearest its old value, so a large rotation never unwinds a limit.
	private void ReanchorJoints(int index, float turn)
	{
		for (int jointIndex = joints.FirstJoint(index); jointIndex >= 0; jointIndex = joints.NextJoint(jointIndex, index))
		{
			JointMeta meta = joints.metas[jointIndex];
			// The joint angle is B - A, or A alone for a world anchor.
			float change = (meta.bodyB.IsValid && (int)meta.bodyA.index == index) ? -turn : turn;
			float shift = PhysicsMath.TwoPi * (float)Math.Round(change / PhysicsMath.TwoPi);
			if (meta.type == .Revolute)
				joints.revoluteJoints[meta.poolIndex].referenceAngle += shift;
			else if (meta.type == .Prismatic)
				joints.prismaticJoints[meta.poolIndex].referenceAngle += shift;
			else if (meta.type == .Weld)
				joints.weldJoints[meta.poolIndex].referenceAngle += shift;
			joints.ClearImpulses(jointIndex);
			WakeJointBodies(.((uint32)jointIndex, meta.generation));
		}
	}

	// Pending break destroys are not part of a snapshot, but the reactions that
	// caused them are: drop the stale ones and derive them again.
	private void RequeueJointBreaks()
	{
		commands.RemoveJointBreaks();
		for (int i = 0; i < joints.metas.Count; i++)
		{
			JointMeta meta = joints.metas[i];
			if (meta.active && meta.flags.HasFlag(.Breakable)
				&& (meta.reactionForce > meta.breakForce || meta.reactionTorque > meta.breakTorque))
				QueueJointBreak(.((uint32)i, meta.generation), tickCount); // already advanced
		}
	}

	private void QueueJointBreak(JointId id, uint64 targetTick)
	{
		PhysicsCommand command = PhysicsCommand.DestroyJoint(id, targetTick, commands.NextSequenceId());
		command.boolValue = true; // marks a break, see RemoveJointBreaks
		commands.Enqueue(command);
	}
}
