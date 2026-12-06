using System;
using Stampede2D.Bodies;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D;

// Kinematic move-and-slide for an upright capsule (+y is up), built only on
// public queries. All state is in this struct: copy it alongside the world
// snapshot to roll back. Call Move once after each Step. The caller owns the
// velocity, including gravity and jumping (zero velocity.y while grounded or on
// a ceiling hit). It is not a body; to let others see it, drive a kinematic one
// to position and put its token in bodyToken so the queries skip it.
[System.Reflect(.NonStaticFields)]
public struct CharacterController2D
{
	private const int MaxSlides = 4;
	private const int MaxRecoveries = 8;
	private const int MaxHits = 16;
	private const float MinMove = 0.00001f;
	private static readonly Vector2D Up = .(0.0f, 1.0f);

	// Configuration.
	public float radius = 0.3f;
	public float halfLength = 0.5f;
	// Gap kept to every surface.
	public float skinWidth = 0.01f;
	// Radians from flat; steeper ground cannot be walked up or stood on.
	public float slopeLimit = PhysicsMath.Pi * 0.25f;
	// shortcut: must stay below radius; taller steps need a separate climb move.
	public float stepHeight = 0.25f;
	public float groundSnap = 0.2f;
	// Used only to share momentum with pushed dynamic bodies.
	public float mass = 80.0f;
	public uint32 mask = 0xFFFFFFFF;
	public uint32 bodyToken = 0;
	// Move with the kinematic ground (or snapped body on one) stood on. Off: the
	// ground slides out from under the character.
	public bool snapToPlatform = true;

	// State and outputs.
	public Vector2D position = .Zero;
	public bool grounded = false;
	public bool onWall = false;
	public bool onCeiling = false;
	public uint32 groundBody = 0;
	public Vector2D groundNormal = .Zero;
	// Pose of a kinematic ground body at the end of the last Move.
	private Vector2D groundPosition = .Zero;
	private float groundRotation = 0.0f;
	private bool riding = false;

	// Moves by velocity * deltaTime, sliding along whatever is in the way.
	// False (and no change) for non-finite input or deltaTime <= 0.
	public bool Move(PhysicsWorld world, Vector2D velocity, float deltaTime) mut
	{
		if (!(deltaTime > 0.0f && Math.Abs(velocity.x * deltaTime) <= 1e6f && Math.Abs(velocity.y * deltaTime) <= 1e6f))
			return false;

		bool wasGrounded = grounded;
		onWall = false;
		onCeiling = false;
		Carry(world);

		Vector2D side = .(velocity.x * deltaTime, 0.0f);
		Vector2D vertical = .(0.0f, velocity.y * deltaTime);
		bool rising = vertical.y > 0.0f;
		// Follow the ground without changing horizontal speed.
		if (wasGrounded && !rising && groundNormal.y > 0.0f)
			side.y = -side.x * groundNormal.x / groundNormal.y;

		uint32 pushed = 0;
		Slide(world, side, velocity, wasGrounded && !rising, false, ref pushed);
		Slide(world, vertical, velocity, false, true, ref pushed);

		if (wasGrounded && !rising)
		{
			RayHit hit;
			Vector2D normal;
			if (Cast(world, position, -Up * groundSnap, 0, out hit) && Walkable(world, hit, out normal))
				position -= Up * hit.distance;
		}

		Recover(world, wasGrounded && !rising);
		FindGround(world, rising);
		return true;
	}

	private ColliderDesc Shape(float inflate) => .Capsule(halfLength, radius + inflate);

	private float MinGroundY => PhysicsMath.Cos(slopeLimit);

	private void Carry(PhysicsWorld world) mut
	{
		BodyId id = default;
		Vector2D newPosition = .Zero;
		float newRotation = 0.0f;
		if (!snapToPlatform || !riding || !world.TryGetBodyId(groundBody, out id)
			|| !world.TryGetPosition(id, out newPosition) || !world.TryGetRotation(id, out newRotation))
			return;

		Vector2D delta = newPosition + (position - groundPosition).Rotate(newRotation - groundRotation) - position;
		RayHit hit;
		// Walls still stop a rider; the platform itself must not.
		if (Cast(world, position, delta, groundBody, out hit))
			position += delta.Normalized * hit.distance;
		else
			position += delta;
	}

	private void Slide(PhysicsWorld world, Vector2D move, Vector2D velocity, bool canStep, bool isVertical, ref uint32 pushed) mut
	{
		Vector2D remaining = move;
		Vector2D previous = .Zero;
		for (int iteration = 0; iteration < MaxSlides; iteration++)
		{
			float length = remaining.Length;
			if (length <= MinMove)
				return;

			RayHit hit;
			if (!Cast(world, position, remaining, 0, out hit))
			{
				position += remaining;
				return;
			}

			position += remaining * (hit.distance / length);
			remaining = remaining * (1.0f - hit.distance / length);

			Vector2D normal = hit.normal;
			bool flat = normal.y >= MinGroundY;
			if (normal.y < -0.1f)
				onCeiling = true;
			else if (!flat)
			{
				Vector2D surface;
				bool ledge = Walkable(world, hit, out surface);
				// Landing: stay put instead of sliding off.
				if (isVertical && ledge && move.y < 0.0f)
					return;
				if (!ledge && Math.Abs(normal.y) < 0.1f)
					onWall = true;
			}
			else if (isVertical && move.y < 0.0f)
				return;

			BodyId id;
			BodyMotion motion = .Static;
			if (world.TryGetBodyId(hit.bodyToken, out id))
				world.TryGetMotion(id, out motion);
			if (motion == .Dynamic && pushed != hit.bodyToken)
			{
				pushed = hit.bodyToken;
				Push(world, id, hit, velocity);
			}

			if (!isVertical && !flat)
			{
				if (canStep && motion != .Dynamic && normal.y >= -0.1f && TryStep(world, ref remaining))
					continue;
				// A steep face blocks like a wall, so walking cannot climb it.
				if (normal.y > 0.0f && normal.x != 0.0f)
					normal = .(Math.Sign(normal.x), 0.0f);
			}

			remaining -= normal * Vector2D.Dot(remaining, normal);
			// Turning back, or into the face before this one, means a crease: stop
			// rather than bounce between faces.
			if (Vector2D.Dot(remaining, move) <= 0.0f || Vector2D.Dot(remaining, previous) < -MinMove)
				return;
			previous = normal;
		}
	}

	// Up, across, down. Succeeds only onto a walkable surface within stepHeight.
	private bool TryStep(PhysicsWorld world, ref Vector2D remaining) mut
	{
		Vector2D across = .(remaining.x, 0.0f);
		float length = Math.Abs(across.x);
		if (length <= MinMove)
			return false;

		RayHit hit;
		float lift = Cast(world, position, Up * stepHeight, 0, out hit) ? hit.distance : stepHeight;
		Vector2D raised = position + Up * lift;
		float travel = Cast(world, raised, across, 0, out hit) ? hit.distance : length;
		if (travel <= MinMove)
			return false;

		Vector2D over = raised + across * (travel / length);
		Vector2D surface = .Zero;
		float surfaceY = 0.0f;
		if (!Cast(world, over, -Up * (lift + skinWidth), 0, out hit) || !Walkable(world, hit, out surface, out surfaceY))
			return false;

		float feet = position.y - halfLength - radius - skinWidth;
		if (surfaceY - feet > stepHeight + skinWidth)
			return false;

		position = over - Up * hit.distance;
		remaining = across * (1.0f - travel / length);
		return true;
	}

	private bool Walkable(PhysicsWorld world, RayHit hit, out Vector2D surface)
	{
		float surfaceY;
		return Walkable(world, hit, out surface, out surfaceY);
	}

	// A flat enough normal, or a ledge corner low on the capsule with walkable
	// ground on top (a rounded bottom meets a step edge at a steep angle).
	private bool Walkable(PhysicsWorld world, RayHit hit, out Vector2D surface, out float surfaceY)
	{
		surface = hit.normal;
		surfaceY = hit.point.y;
		if (hit.normal.y >= MinGroundY)
			return true;
		if (hit.normal.y <= 0.0f || hit.point.y > position.y - halfLength - radius + stepHeight)
			return false;

		RayHit top = default;
		Vector2D origin = hit.point + .(-Math.Sign(hit.normal.x) * 0.01f, 0.05f);
		// Distance 0 means the ray started inside a wall.
		if (world.Raycast(origin, -Up, 0.1f, ref top, mask, bodyToken) != 1 || top.distance <= 0.0f || top.normal.y < MinGroundY)
			return false;
		surface = top.normal;
		surfaceY = origin.y - top.distance;
		return true;
	}

	// How far the capsule inflated by inflate sinks into the hit surface.
	private float Depth(RayHit hit, Vector2D at, float inflate)
	{
		float lowest = Vector2D.Dot(at, hit.normal) - halfLength * Math.Abs(hit.normal.y) - radius - inflate;
		return Vector2D.Dot(hit.point, hit.normal) - lowest;
	}

	// One-way colliders block only from their solid side, and never a capsule
	// already well inside them.
	private bool Blocks(PhysicsWorld world, RayHit hit, Vector2D at, Vector2D direction)
	{
		BodyId id;
		Vector2D solid = .Zero;
		float arcCos = 0.0f;
		if (!world.TryGetBodyId(hit.bodyToken, out id)
			|| !world.TryGetShapeOneWay(world.GetColliderShape(id, hit.colliderIndex), out solid, out arcCos))
			return true;

		return Vector2D.Dot(hit.normal, solid) >= arcCos - 0.0001f && Vector2D.Dot(direction, solid) <= 0.0f
			&& (hit.distance > 0.0f || Depth(hit, at, skinWidth) <= skinWidth * 2.0f);
	}

	// First blocking hit along delta. The cast shape carries half the skin, so a
	// capsule resting at the full gap never starts its sweep already touching.
	private bool Cast(PhysicsWorld world, Vector2D from, Vector2D delta, uint32 ignore, out RayHit result)
	{
		result = default;
		float length = delta.Length;
		if (length <= MinMove)
			return false;

		Vector2D direction = delta / length;
		RayHit[MaxHits] hits = default;
		int count = world.QueryShape(Shape(skinWidth * 0.5f), from, PhysicsMath.Pi * 0.5f, direction, length,
			.(&hits[0], MaxHits), mask, bodyToken);
		for (int i = 0; i < Math.Min(count, MaxHits); i++)
		{
			// Moving along or away from something already touched is free.
			if (hits[i].bodyToken == ignore && ignore != 0 || Vector2D.Dot(direction, hits[i].normal) >= -0.0001f)
				continue;
			// Depth is judged where the sweep starts.
			if (!Blocks(world, hits[i], from, direction))
				continue;
			result = hits[i];
			return true;
		}
		return false;
	}

	// Restores the skin gap, deepest surface first.
	private void Recover(PhysicsWorld world, bool standing) mut
	{
		for (int iteration = 0; iteration < MaxRecoveries; iteration++)
		{
			RayHit[MaxHits] hits = default;
			int count = world.QueryShape(Shape(skinWidth), position, PhysicsMath.Pi * 0.5f, .Zero, 0.0f,
				.(&hits[0], MaxHits), mask, bodyToken);
			float deepest = 0.0002f;
			int best = -1;
			for (int i = 0; i < Math.Min(count, MaxHits); i++)
			{
				float depth = Depth(hits[i], position, skinWidth);
				if (depth > deepest && Blocks(world, hits[i], position, .Zero))
				{
					deepest = depth;
					best = i;
				}
			}
			if (best < 0)
				return;

			// Straight up off walkable ground, so standing never creeps downhill, and
			// level off a steep face while standing, so pushing into it never climbs.
			Vector2D normal = hits[best].normal;
			if (normal.y >= MinGroundY)
				position += Up * (deepest / normal.y);
			else if (standing && normal.y > 0.1f && Math.Abs(normal.x) > 0.1f)
				position.x += deepest / normal.x;
			else
				position += normal * deepest;
		}
	}

	private void FindGround(PhysicsWorld world, bool rising) mut
	{
		grounded = false;
		riding = false;
		groundBody = 0;
		groundNormal = .Zero;

		RayHit hit = default;
		Vector2D surface = .Zero;
		if (rising || !Cast(world, position, -Up * (skinWidth * 2.0f), 0, out hit) || !Walkable(world, hit, out surface))
			return;

		grounded = true;
		groundBody = hit.bodyToken;
		groundNormal = surface;

		BodyId id;
		BodyMotion motion;
		BodyId platform;
		if (world.TryGetBodyId(hit.bodyToken, out id) && world.TryGetMotion(id, out motion)
			&& (motion == .Kinematic || world.TryGetPlatform(id, out platform)))
			riding = world.TryGetPosition(id, out groundPosition) && world.TryGetRotation(id, out groundRotation);
	}

	// Perfectly inelastic share of the closing speed (reduced mass), queued like
	// any other impulse.
	private void Push(PhysicsWorld world, BodyId id, RayHit hit, Vector2D velocity)
	{
		Vector2D direction = -hit.normal;
		// Side contacts push level, so walking into a crate neither lifts nor pins it.
		if (hit.normal.y < MinGroundY && hit.normal.y > -MinGroundY)
			direction = .(Math.Sign(direction.x), 0.0f);

		float bodyMass;
		Vector2D bodyVelocity = .Zero;
		if (!world.TryGetMass(id, out bodyMass) || !world.TryGetVelocityAtPoint(id, hit.point, out bodyVelocity) || !(bodyMass > 0.0f && mass > 0.0f))
			return;

		float closing = Vector2D.Dot(velocity - bodyVelocity, direction);
		if (closing <= 0.0f)
			return;

		Vector2D impulse = direction * (closing * mass * bodyMass / (mass + bodyMass));
		world.ApplyImpulseAtPoint(id, impulse, hit.point);
	}
}
