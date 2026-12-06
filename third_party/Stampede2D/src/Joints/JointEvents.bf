using System;
using System.Collections;

namespace Stampede2D.Joints;

// One break reported by the joint solver after the velocity solve. Events are
// collected serially, sorted by JointId, and converted into DestroyJoint
// commands stamped tickCount + 1 so a break never changes the current tick's
// state hash on any worker count.
public struct JointBreakEvent
{
	public JointId joint;
	public float reactionForce;
	public float reactionTorque;
	public uint32 jointToken;
	public uint32 tokenA;
	public uint32 tokenB; // 0 for a world anchor
}

// Reusable per-tick break-event buffer. Cleared at the start of every Step().
public class JointEventBuffer
{
	public List<JointBreakEvent> breakEvents = new .() ~ delete _;

	public void Clear()
	{
		breakEvents.Clear();
	}

	public void Add(JointId joint, float reactionForce, float reactionTorque)
	{
		JointBreakEvent event = .();
		event.joint = joint;
		event.reactionForce = reactionForce;
		event.reactionTorque = reactionTorque;
		breakEvents.Add(event);
	}

	// Sorts events by JointId so downstream destroy commands are deterministic.
	public void SortByJointId()
	{
		for (int i = 1; i < breakEvents.Count; i++)
		{
			JointBreakEvent value = breakEvents[i];
			int j = i - 1;
			while (j >= 0 && Compare(breakEvents[j], value) > 0)
			{
				breakEvents[j + 1] = breakEvents[j];
				j--;
			}
			breakEvents[j + 1] = value;
		}
	}

	private static int Compare(JointBreakEvent lhs, JointBreakEvent rhs)
	{
		if (lhs.joint.index < rhs.joint.index)
			return -1;
		if (lhs.joint.index > rhs.joint.index)
			return 1;
		if (lhs.joint.generation < rhs.joint.generation)
			return -1;
		if (lhs.joint.generation > rhs.joint.generation)
			return 1;
		return 0;
	}

	public int GetBufferCapacity()
	{
		return breakEvents.Capacity;
	}
}
