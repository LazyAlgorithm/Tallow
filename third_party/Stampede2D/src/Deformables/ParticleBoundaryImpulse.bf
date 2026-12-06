using System;

namespace Stampede2D;

struct ParticleBoundaryMotion
{
	public int body;
	public Vector2D com;
	public Vector2D inverseMass;
	public float inverseInertia;
	public Vector2D velocity;
	public float spin;
	public bool changed;
}

static class ParticleBoundaryImpulse
{
	private static float EffectiveMass(ParticleBoundaryMotion* motion, float inverseMass, Vector2D arm, Vector2D direction)
	{
		float lever = Vector2D.Cross(arm, direction);
		return inverseMass + motion.inverseMass.x * direction.x * direction.x
			+ motion.inverseMass.y * direction.y * direction.y + motion.inverseInertia * lever * lever;
	}

	private static void Apply(ref ParticleBoundaryMotion motion, ref Vector2D velocity, float inverseMass, Vector2D arm, Vector2D impulse)
	{
		velocity += impulse * inverseMass;
		Vector2D linear = .(impulse.x * motion.inverseMass.x, impulse.y * motion.inverseMass.y);
		float angular = Vector2D.Cross(arm, impulse) * motion.inverseInertia;
		motion.velocity -= linear;
		motion.spin -= angular;
		motion.changed |= linear != .Zero || angular != 0;
	}

	public static Vector2D Exchange(ref ParticleBoundaryMotion motion, ref Vector2D velocity, float inverseMass,
		Vector2D arm, Vector2D normal, float friction)
	{
		Vector2D relative = velocity - motion.velocity - Vector2D.Cross(motion.spin, arm);
		float approach = -Vector2D.Dot(relative, normal);
		if (approach <= 0)
			return .Zero;
		float normalImpulse = approach / EffectiveMass(&motion, inverseMass, arm, normal);
		Vector2D impulse = normal * normalImpulse;
		Apply(ref motion, ref velocity, inverseMass, arm, impulse);
		if (friction > 0)
		{
			Vector2D tangent = normal.Perp;
			relative = velocity - motion.velocity - Vector2D.Cross(motion.spin, arm);
			float bound = friction * normalImpulse;
			float sliding = -Vector2D.Dot(relative, tangent) / EffectiveMass(&motion, inverseMass, arm, tangent);
			Vector2D tangentImpulse = tangent * Math.Clamp(sliding, -bound, bound);
			Apply(ref motion, ref velocity, inverseMass, arm, tangentImpulse);
			impulse += tangentImpulse;
		}
		return impulse;
	}
}
