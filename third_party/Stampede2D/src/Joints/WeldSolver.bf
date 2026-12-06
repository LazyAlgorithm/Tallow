using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Collision;

namespace Stampede2D.Joints;

extension JointSolver
{
	// Positive entries own an anchored two-weld block, negative entries are its
	// second weld. Each joint still owns its rows, cache and published reactions.
	private List<int> weldPartners = new .() ~ delete _;
	private List<int> weldRootsByBody = new .() ~ delete _;

	public void BuildWeldPairs()
	{
		weldPartners.Clear();
		weldRootsByBody.Clear();
		if (joints.weldJoints.Count < 2)
			return;

		for (int joint in assemblyOrder)
		{
			if (!IsFullRigidWeld(joint))
				continue;

			ConstraintRow row = rows[rowStarts[joint]];
			bool fixedA = IsWeldAnchor(row.indexA);
			bool fixedB = IsWeldAnchor(row.indexB);
			if (fixedA == fixedB)
				continue;
			int link = fixedA ? row.indexB : row.indexA;
			if (!HasWeldMobility(link))
				continue;

			if (weldRootsByBody.Count == 0)
			{
				weldRootsByBody.Resize(storage.generations.Count);
				weldPartners.Resize(joints.metas.Count);
			}
			if (weldRootsByBody[link] == 0)
				weldRootsByBody[link] = joint + 1;
		}

		if (weldRootsByBody.Count == 0)
			return;

		for (int joint in assemblyOrder)
		{
			if (!IsFullRigidWeld(joint))
				continue;
			ConstraintRow row = rows[rowStarts[joint]];
			if (!HasWeldMobility(row.indexA) || !HasWeldMobility(row.indexB))
				continue;
			int root = weldRootsByBody[row.indexA] - 1;
			if (root < 0 || weldPartners[root] != 0)
				root = weldRootsByBody[row.indexB] - 1;
			if (root < 0 || weldPartners[root] != 0)
				continue;
			weldPartners[root] = joint + 1;
			weldPartners[joint] = -(root + 1);
		}
	}

	private bool IsFullRigidWeld(int joint)
	{
		return joints.metas[joint].type == .Weld && rowCounts[joint] == 3
			&& rowInfos[rowStarts[joint]].positionSolve;
	}

	private int WeldPartner(int joint) => joint < weldPartners.Count ? weldPartners[joint] : 0;

	private bool IsWeldAnchor(int index)
	{
		return index < 0 || (storage.invMasses[index] == 0.0f && storage.invInertias[index] == 0.0f);
	}

	private bool HasWeldMobility(int index)
	{
		return index >= 0 && storage.invMasses[index] > Epsilon && storage.invInertias[index] > Epsilon
			&& !storage.IsSleeping(index);
	}

	// A weld side maps a COM twist to the two point rows and the angle row.
	private struct WeldSide
	{
		public int index;
		public float sign;
		public float angleSign;
		public Vector2D lever;

		public this(int index, float sign, float angleSign, Vector2D lever)
		{
			this.index = index;
			this.sign = sign;
			this.angleSign = angleSign;
			this.lever = lever;
		}

		public WeldDelta Project(WeldDelta twist)
		{
			return .((twist.linear + lever * twist.angular) * sign, twist.angular * angleSign);
		}

		public WeldDelta Invert(WeldDelta error)
		{
			float angular = error.angular / angleSign;
			return .(error.linear * sign - lever * angular, angular);
		}

		public WeldDelta Transpose(WeldDelta impulse)
		{
			Vector2D linear = impulse.linear * sign;
			return .(linear, Vector2D.Dot(lever, linear) + angleSign * impulse.angular);
		}

		public WeldDelta InvertTranspose(WeldDelta momentum)
		{
			return .(momentum.linear * sign, (momentum.angular - Vector2D.Dot(lever, momentum.linear)) / angleSign);
		}
	}

	private struct WeldDelta
	{
		public Vector2D linear;
		public float angular;

		public this(Vector2D linear, float angular)
		{
			this.linear = linear;
			this.angular = angular;
		}

		public static WeldDelta operator+(WeldDelta a, WeldDelta b) => .(a.linear + b.linear, a.angular + b.angular);
		public static WeldDelta operator-(WeldDelta a, WeldDelta b) => .(a.linear - b.linear, a.angular - b.angular);
		public static WeldDelta operator-(WeldDelta value) => .(-value.linear, -value.angular);
	}

	private void GetWeldSides(int start, out WeldSide a, out WeldSide b)
	{
		var x = ref rows[start];
		var y = ref rows[start + 1];
		var angle = ref rows[start + 2];
		a = .(x.indexA, -1.0f, angle.angularA, .(-x.angularA, -y.angularA));
		b = .(x.indexB, 1.0f, angle.angularB, .(x.angularB, y.angularB));
	}

	private void GetWeldPose(int jointIndex, out WeldSide a, out WeldSide b, out WeldDelta correction)
	{
		JointMeta meta = joints.metas[jointIndex];
		var joint = ref joints.weldJoints[meta.poolIndex];
		BuildJointFrame(meta, joint.localAnchorA, joint.localAnchorB, joint.worldAnchorB, let frame);
		a = .(frame.indexA, -1.0f, frame.hasBodyB ? -1.0f : 1.0f, frame.rA.Perp);
		b = .(frame.indexB, 1.0f, frame.hasBodyB ? 1.0f : 0.0f, frame.rB.Perp);
		float angle = frame.hasBodyB ? frame.rotationB - frame.rotationA : frame.rotationA;
		float length = frame.d.Length;
		float scale = length > maxCorrection ? maxCorrection / length : 1.0f;
		correction = .(-frame.d * (scale * jointRecovery),
			Math.Clamp((joint.referenceAngle - angle) * jointRecovery, -maxCorrection, maxCorrection));
	}

	private WeldDelta WeldVelocity(WeldSide side)
	{
		if (side.index < 0)
			return default;
		return side.Project(.(storage.velocities[side.index], storage.angularVelocities[side.index]));
	}

	// Eliminate the angular row first. The Schur complement of the point rows
	// is translation plus a positive rank-one term from the difference of the
	// two COM levers. This avoids subtracting large angular terms from K.
	private WeldDelta SolveWeldImpulse(WeldSide a, WeldSide b, WeldDelta rhs)
	{
		float mass = storage.SolverInvMass(a.index) + (b.index < 0 ? 0.0f : storage.SolverInvMass(b.index));
		if (mass <= 0.0f)
			return default;

		float inertiaA = storage.SolverInvInertia(a.index);
		float inertiaB = b.index < 0 ? 0.0f : storage.SolverInvInertia(b.index);
		float inertia = inertiaA + inertiaB;
		if (inertia <= 0.0f)
			return .(rhs.linear / mass, 0.0f);

		Vector2D leverA = a.lever * (a.sign * a.angleSign);
		Vector2D leverB = b.lever * (b.sign * b.angleSign);
		Vector2D mean = leverA * (inertiaA / inertia) + leverB * (inertiaB / inertia);
		Vector2D lever = leverA - leverB;
		float extra = inertiaA * (inertiaB / inertia);
		Vector2D point = rhs.linear - mean * rhs.angular;
		float lengthSquared = lever.LengthSquared;
		float leverage = extra * lengthSquared;
		float stretch = mass + leverage;
		Vector2D impulse;
		if (leverage > mass)
		{
			Vector2D cross = lever.Perp;
			impulse = (lever * (Vector2D.Dot(lever, point) / stretch)
				+ cross * (Vector2D.Dot(cross, point) / mass)) / lengthSquared;
		}
		else
			impulse = (point - lever * ((extra / stretch) * Vector2D.Dot(lever, point))) / mass;
		return .(impulse, rhs.angular / inertia - Vector2D.Dot(mean, impulse));
	}

	private void AccumulateWeldImpulse(int start, WeldDelta impulse)
	{
		rows[start].accumulatedImpulse += impulse.linear.x;
		rows[start + 1].accumulatedImpulse += impulse.linear.y;
		rows[start + 2].accumulatedImpulse += impulse.angular;
	}

	private void ApplyWeldVelocity(int index, WeldDelta delta)
	{
		storage.velocities[index] += delta.linear;
		storage.angularVelocities[index] += delta.angular;
	}

	private void ApplyWeldPosition(int index, WeldDelta delta)
	{
		storage.positions[index] += delta.linear;
		storage.RotateAboutCom(index, storage.rotations[index] + delta.angular);
	}

	private WeldDelta WeldMassTimes(int index, WeldDelta delta)
	{
		return .(delta.linear / storage.invMasses[index], delta.angular / storage.invInertias[index]);
	}

	// With one prescribed anchor, the six equations are triangular in the
	// link twists. Solve outwards, then recover the row impulses in reverse
	// order so the anchor reaction includes the downstream load.
	private void SolveWeldPair(int root, int leaf, bool position)
	{
		int rootStart = rowStarts[root];
		int leafStart = rowStarts[leaf];
		WeldSide a, b, c, d;
		WeldDelta rootError, leafError;
		if (position)
		{
			GetWeldPose(root, out a, out b, out rootError);
			GetWeldPose(leaf, out c, out d, out leafError);
		}
		else
		{
			GetWeldSides(rootStart, out a, out b);
			GetWeldSides(leafStart, out c, out d);
			rootError = -(WeldVelocity(a) + WeldVelocity(b));
			leafError = -(WeldVelocity(c) + WeldVelocity(d));
		}

		WeldSide inner = IsWeldAnchor(a.index) ? b : a;
		WeldSide shared = c.index == inner.index ? c : d;
		WeldSide outer = c.index == inner.index ? d : c;
		WeldDelta innerDelta = inner.Invert(rootError);
		WeldDelta outerDelta = outer.Invert(leafError - shared.Project(innerDelta));
		if (position)
		{
			ApplyWeldPosition(inner.index, innerDelta);
			ApplyWeldPosition(outer.index, outerDelta);
			return;
		}

		WeldDelta leafImpulse = outer.InvertTranspose(WeldMassTimes(outer.index, outerDelta));
		WeldDelta rootImpulse = inner.InvertTranspose(WeldMassTimes(inner.index, innerDelta) - shared.Transpose(leafImpulse));
		AccumulateWeldImpulse(rootStart, rootImpulse);
		AccumulateWeldImpulse(leafStart, leafImpulse);
		ApplyWeldVelocity(inner.index, innerDelta);
		ApplyWeldVelocity(outer.index, outerDelta);
	}

	private void SolveRigidWeldVelocity(int start)
	{
		GetWeldSides(start, let a, let b);
		WeldDelta impulse = SolveWeldImpulse(a, b, -(WeldVelocity(a) + WeldVelocity(b)));
		AccumulateWeldImpulse(start, impulse);
		ApplyRowImpulse(storage, rows[start], impulse.linear.x);
		ApplyRowImpulse(storage, rows[start + 1], impulse.linear.y);
		ApplyRowImpulse(storage, rows[start + 2], impulse.angular);
	}

	private void SolveWeldPosition(int jointIndex)
	{
		GetWeldPose(jointIndex, let a, let b, let error);
		WeldDelta impulse = SolveWeldImpulse(a, b, error);
		ApplyWeldPositionImpulse(a, impulse);
		if (b.index >= 0)
			ApplyWeldPositionImpulse(b, impulse);
	}

	private void ApplyWeldPositionImpulse(WeldSide side, WeldDelta impulse)
	{
		float mass = storage.SolverInvMass(side.index);
		float inertia = storage.SolverInvInertia(side.index);
		if (mass == 0.0f && inertia == 0.0f)
			return;
		WeldDelta momentum = side.Transpose(impulse);
		ApplyWeldPosition(side.index, .(momentum.linear * mass, momentum.angular * inertia));
	}
}
