using System;
using System.Collections;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Deformables;
using Stampede2D.Globals;
using Stampede2D.Joints;

namespace Stampede2D;

// Motion and mass at the command boundary, before integration and contacts.
// centerOfMass is body-local and inertia is about that center.
public struct FractureFragment
{
	public BodyId body;
	public uint32 token;
	public float mass;
	public float inertia;
	public Vector2D centerOfMass;
	public Vector2D velocity;
	public float angularVelocity;
}

public struct FractureEvent
{
	public uint64 tick;
	public uint32 sequenceId;
	public FractureFragment source;
	public FractureFragment negative;
	public FractureFragment positive;
	public Vector2D origin;
	public float rotation;
	public Vector2D localStart;
	public Vector2D localEnd;
	public float magnitude;
	public float threshold;
	public int firstJointBreak;
	public int jointBreakCount;
}

public struct FractureJointBreak
{
	public JointId joint;
	public uint32 jointToken;
	public BodyId bodyA;
	public BodyId bodyB;
	public uint32 tokenA;
	public uint32 tokenB;
}

extension PhysicsWorld
{
	public const int MaxFracturesPerTick = 4;
	public const int MaxPendingFractures = 256;
	public const int MaxFractureSourceShapes = 16;
	public const int MaxFractureJointBreaks = 1024 - MaxFracturesPerTick;

	private List<FractureEvent> fractureEvents ~ delete _;
	private List<FractureJointBreak> fractureJointBreaks ~ delete _;

	private struct FracturePiece
	{
		public PolygonShape polygon;
		public int sourceShape;
		public int side;
		public float weight;
	}

	// Schedules a cut for the next valid Step. The host supplies an observed
	// damage or impulse magnitude. This command applies no additional impulse.
	public bool TryQueueFracture(Rigidbody body, Vector2D localStart, Vector2D localEnd, float magnitude,
		float threshold, uint32 bodySlots = uint32.MaxValue, uint32 shapeSlots = uint32.MaxValue)
	{
		using (syncMonitor.Enter())
		{
			if (body.world != this || !storage.IsValid(body.id) || !HasFractureQueueSpace())
				return false;
			PhysicsCommand command = .Fracture(body.id, localStart, localEnd, magnitude, threshold,
				tickCount, 0, bodySlots, shapeSlots);
			if (!ValidFractureInput(command))
				return false;
			command.sequenceId = commands.NextSequenceId();
			commands.Enqueue(command);
			return true;
		}
	}

	public int GetFractureEvents(Span<FractureEvent> output)
	{
		using (syncMonitor.Enter())
		{
			int count = fractureEvents?.Count ?? 0;
			for (int i = 0; i < Math.Min(output.Length, count); i++)
				output[i] = fractureEvents[i];
			return count;
		}
	}

	public int GetFractureJointBreaks(Span<FractureJointBreak> output)
	{
		using (syncMonitor.Enter())
		{
			int count = fractureJointBreaks?.Count ?? 0;
			for (int i = 0; i < Math.Min(output.Length, count); i++)
				output[i] = fractureJointBreaks[i];
			return count;
		}
	}

	private void ClearFractureEvents()
	{
		fractureEvents?.Clear();
		fractureJointBreaks?.Clear();
	}

	private bool HasFractureQueueSpace()
	{
		int count = 0;
		for (let command in commands.[Friend]pending)
		{
			if (command.type == .Fracture && ++count == MaxPendingFractures)
				return false;
		}
		return true;
	}

	private static bool ValidFractureInput(PhysicsCommand command)
		=> IsFinite(command.scalar) && command.scalar >= 0.0f && IsFinite(command.scalar2)
			&& command.scalar2 > 0.0f && IsFinite(command.vector.x) && IsFinite(command.vector.y)
			&& IsFinite(command.point.x) && IsFinite(command.point.y) && command.vector != command.point;

	private void ApplyFracture(PhysicsCommand command, SoftRigidCoupling coupling)
	{
		if (!ValidFractureInput(command) || command.scalar < command.scalar2)
			return;

		int source = (int)command.body.index;
		BodyExtras extra = storage.extras[source];
		if (storage.motions[source] != .Dynamic || storage.hasTargets[source]
			|| storage.flags[source].HasFlag(.OutOfWorld) || extra.massOverrides != 0 || extra.additionalMass != 0.0f)
			return;

		FracturePiece[2 * MaxFractureSourceShapes] pieces = default;
		int pieceCount = CollectFracturePieces(source, command.vector, command.point, pieces, coupling);
		if (pieceCount == 0 || !FitsFractureSlots(command, pieceCount))
			return;

		FractureFragment parent = ReadFractureMotion(command.body);
		float angle = storage.rotations[source];
		bool densityMode = storage.massModes[source] == .Density;
		Span<FracturePiece> cutPieces = Span<FracturePiece>(&pieces[0], pieceCount);
		if (!MeasureFragments(cutPieces, parent, angle, densityMode, var negative, var positive))
			return;

		int[MaxFractureJointBreaks] breaks = default;
		int jointBreakCount = CollectFractureJoints(command.body, breaks);
		if (jointBreakCount < 0)
			return;
		if (!TokenSource.TryReserve((uint32)pieceCount + 2u, var token))
			return;

		// The topology changes only after all deterministic failure checks. The
		// parent stays live while children copy its settings and shape metadata.
		CreateFragment(source, cutPieces, 0, ref token, ref negative);
		CreateFragment(source, cutPieces, 1, ref token, ref positive);
		if (fractureEvents == null)
			fractureEvents = new .(MaxFracturesPerTick);
		int firstBreak = fractureJointBreaks?.Count ?? 0;
		for (int i = 0; i < jointBreakCount; i++)
			PublishFractureJoint(breaks[i]);

		fractureEvents.Add(.() { tick = tickCount + 1, sequenceId = command.sequenceId, source = parent,
			negative = negative, positive = positive, origin = storage.positions[source], rotation = angle,
			localStart = command.vector, localEnd = command.point, magnitude = command.scalar, threshold = command.scalar2,
			firstJointBreak = firstBreak, jointBreakCount = jointBreakCount });

		joints.DestroyJointsOfBody(command.body);
		storage.Destroy(command.body);
		queryTreeStale = true;
		softBodies?.PruneRigidReferences(this);
		fluids?.Prune();
	}

	private int CollectFracturePieces(int body, Vector2D start, Vector2D end, Span<FracturePiece> pieces, SoftRigidCoupling coupling)
	{
		int sourceCount = 0;
		int pieceCount = 0;
		bool crossed = false;
		for (int shape = shapes.GetFirstShapeIndex(body); shape >= 0; shape = shapes.GetNextShapeIndex(shape))
		{
			if (++sourceCount > MaxFractureSourceShapes)
				return 0;
			uint32 token = shapes.tokens[shape];
			if (shapes.metas[shape].isSensor || (coupling?.[Friend]HasBoundary(token) ?? false) || (fluids?.HasBoundary(token) ?? false))
				return 0;
			if (!shapes.TryGetPolygonAt(shape, var polygon) || !polygon.IsValid() || polygon.radius != 0.0f)
				return 0;

			double dx = (double)end.x - start.x;
			double dy = (double)end.y - start.y;
			double offset = (double)start.x * end.y - (double)start.y * end.x;
			bool hasNegative = false;
			bool hasPositive = false;
			for (int i = 0; i < polygon.count; i++)
			{
				double side = dx * polygon.vertices[i].y - dy * polygon.vertices[i].x + offset;
				hasNegative |= side < 0.0;
				hasPositive |= side > 0.0;
			}

			float density = shapes.metas[shape].density;
			if (hasNegative && hasPositive)
			{
				if (!FractureGeometry.TrySplit(polygon, start, end, var negative, var positive))
					return 0;
				pieces[pieceCount++] = .() { polygon = negative, sourceShape = shape, side = 0, weight = negative.ComputeArea() * density };
				pieces[pieceCount++] = .() { polygon = positive, sourceShape = shape, side = 1, weight = positive.ComputeArea() * density };
				crossed = true;
			}
			else if (hasNegative || hasPositive)
				pieces[pieceCount++] = .() { polygon = polygon, sourceShape = shape, side = hasNegative ? 0 : 1, weight = polygon.ComputeArea() * density };
			else
				return 0;
		}
		return crossed ? pieceCount : 0;
	}

	private bool FitsFractureSlots(PhysicsCommand command, int pieces)
	{
		int bodySlots = storage.active.Count + Math.Max(0, 2 - storage.freeSlots.Count);
		int shapeSlots = shapes.metas.Count + Math.Max(0, pieces - shapes.freeMetas.Count);
		int polygonSlots = shapes.polygons.Count + Math.Max(0, pieces - shapes.freePolygons.Count);
		return (uint32)bodySlots <= command.fractureBodySlots && (uint32)shapeSlots <= command.fractureShapeSlots
			&& (uint32)polygonSlots <= command.fractureShapeSlots;
	}

	private static bool MeasureFragments(Span<FracturePiece> pieces, FractureFragment parent, float angle, bool densityMode,
		out FractureFragment negative, out FractureFragment positive)
	{
		negative = default;
		positive = default;
		float[2] weights = default;
		for (let piece in pieces)
			weights[piece.side] += piece.weight;

		float totalWeight = weights[0] + weights[1];
		if (!IsFinite(totalWeight) || !IsPositive(weights[0]) || !IsPositive(weights[1]))
			return false;
		if (!MeasureFragment(pieces, parent, angle, 0, weights[0], densityMode ? weights[0] : parent.mass * (weights[0] / totalWeight), out negative)
			|| !MeasureFragment(pieces, parent, angle, 1, weights[1], densityMode ? weights[1] : parent.mass * (weights[1] / totalWeight), out positive))
			return false;

		Vector2D a = negative.centerOfMass - parent.centerOfMass;
		Vector2D b = positive.centerOfMass - parent.centerOfMass;
		float am = negative.mass;
		float bm = positive.mass;
		float central = negative.inertia + am * a.LengthSquared + positive.inertia + bm * b.LengthSquared;
		Vector2D moment = a * am + b * bm;
		float separation = Math.Max(a.Length, b.Length);
		const float tolerance = 0.00001f;
		return Math.Abs(am + bm - parent.mass) <= tolerance * parent.mass
			&& Math.Abs(central - parent.inertia) <= tolerance * parent.inertia
			&& moment.Length <= tolerance * parent.mass * separation;
	}

	private static bool MeasureFragment(Span<FracturePiece> pieces, FractureFragment parent, float angle, int side,
		float weight, float mass, out FractureFragment fragment)
	{
		fragment = default;
		if (!IsPositive(mass) || !IsFinite(1.0f / mass))
			return false;

		Vector2D moment = .Zero;
		float originInertia = 0.0f;
		for (let piece in pieces)
		{
			if (piece.side != side)
				continue;
			// Same order and expressions as BodyStorage.RecalculateMassData.
			float shapeMass = mass * piece.weight / weight;
			Vector2D centroid = piece.polygon.ComputeCentroid();
			moment += centroid * shapeMass;
			originInertia += piece.polygon.ComputeInertia(shapeMass) + shapeMass * centroid.LengthSquared;
		}
		Vector2D center = .(moment.x / mass, moment.y / mass);
		float inertia = originInertia - mass * center.LengthSquared;
		Vector2D velocity = parent.velocity + Vector2D.Cross(parent.angularVelocity, (center - parent.centerOfMass).Rotate(angle));
		if (!(inertia > 0.00001f) || !IsFinite(inertia) || !IsFinite(velocity.x) || !IsFinite(velocity.y))
			return false;
		fragment = .() { mass = mass, centerOfMass = center, velocity = velocity,
			angularVelocity = parent.angularVelocity, inertia = inertia };
		return true;
	}

	private FractureFragment ReadFractureMotion(BodyId body)
	{
		int index = (int)body.index;
		float mass = storage.masses[index];
		Vector2D center = storage.centersOfMass[index];
		return .() { body = body, token = storage.tokens[index], mass = mass, centerOfMass = center,
			inertia = storage.inertias[index] - mass * center.LengthSquared,
			velocity = storage.velocities[index], angularVelocity = storage.angularVelocities[index] };
	}

	private void CreateFragment(int source, Span<FracturePiece> pieces, int side, ref uint32 token, ref FractureFragment fragment)
	{
		BodyId body = storage.[Friend]CreateWithToken(storage.positions[source], fragment.mass, false, storage.gravityScales[source],
			storage.flags[source].HasFlag(.FreezeRotation), storage.massModes[source] == .Density, ++token);
		int index = (int)body.index;
		for (let piece in pieces)
		{
			if (piece.side != side)
				continue;

			ShapeMeta previous = shapes.metas[piece.sourceShape];
			ShapeId shape = shapes.[Friend]AddPolygonWithToken(index, piece.polygon, previous.filter, previous.density, ++token);
			ref ShapeMeta child = ref shapes.metas[(int)shape.index];
			previous.bodyIndex = child.bodyIndex;
			previous.nextShapeIndex = child.nextShapeIndex;
			previous.poolIndex = child.poolIndex;
			previous.generation = child.generation;
			previous.colliderIndex = child.colliderIndex;
			child = previous;
		}
		storage.FinishFractureChild(source, body, fragment.velocity, fragment.mass, fragment.inertia);
		fragment.body = body;
		fragment.token = storage.tokens[index];
	}

	private int CollectFractureJoints(BodyId source, Span<int> breaks)
	{
		int count = 0;
		int remaining = breaks.Length - (fractureJointBreaks?.Count ?? 0);
		for (int i = 0; i < joints.metas.Count; i++)
		{
			JointMeta meta = joints.metas[i];
			if (!meta.active)
				continue;
			bool attached = meta.bodyA == source || meta.bodyB == source;
			if (meta.type == .Gear && !attached)
			{
				let gear = joints.gearJoints[meta.poolIndex];
				attached = FractureJointTouches(gear.jointA, source) || FractureJointTouches(gear.jointB, source);
			}
			if (!attached)
				continue;
			if (count == remaining)
				return -1;
			breaks[count++] = i;
		}
		return count;
	}

	private bool FractureJointTouches(JointId joint, BodyId body)
		=> joints.TryGetMeta(joint, let index) && (joints.metas[index].bodyA == body || joints.metas[index].bodyB == body);

	private void PublishFractureJoint(int index)
	{
		if (fractureJointBreaks == null)
			fractureJointBreaks = new .();
		JointMeta meta = joints.metas[index];
		JointId id = .((uint32)index, meta.generation);
		fractureJointBreaks.Add(.() { joint = id, jointToken = joints.tokens[index],
			bodyA = meta.bodyA, bodyB = meta.bodyB,
			tokenA = storage.IsValid(meta.bodyA) ? storage.tokens[(int)meta.bodyA.index] : 0,
			tokenB = storage.IsValid(meta.bodyB) ? storage.tokens[(int)meta.bodyB.index] : 0 });
		WakeJointBodies(id);
	}
}
