namespace Stampede2D;

public enum EffectorType : uint8
{
	None,
	Force,
	Radial,
	Gravity,
	Fluid
}

public enum EffectorFalloff : uint8
{
	Constant,
	// 1 at the centre, 0 from `distance` outward.
	Linear,
	// Full inside `distance`, then distance / d.
	Inverse,
	// Full inside `distance`, then (distance / d)^2.
	InverseSquare
}

// A region effect carried by a sensor collider; build one with the factories and
// attach it with PhysicsWorld.SetShapeEffector.
[System.Reflect(.NonStaticFields)]
public struct Effector2D
{
	public EffectorType type;
	// Bodies whose effector mask shares a bit with this are affected.
	public uint32 layers;
	// Force: newtons. Gravity: m/s^2. Fluid: flow velocity.
	public Vector2D vector;
	// Radial: newtons toward the region centre (negative repels), or m/s^2 when
	// massIndependent. Fluid: density in kg/m^2.
	public float strength;
	public EffectorFalloff falloff;
	public float distance;
	public bool massIndependent;
	// Fluid drag per square metre submerged: force per m/s and torque per rad/s.
	public float linearDrag;
	public float angularDrag;
	// World y of the fluid surface; float.MaxValue = the region's own outline.
	public float surfaceLevel;

	private static Effector2D Of(EffectorType type)
	{
		Effector2D effector = .();
		effector.type = type;
		effector.layers = 1;
		effector.surfaceLevel = float.MaxValue;
		return effector;
	}

	public static Effector2D Wind(Vector2D force)
	{
		Effector2D effector = Of(.Force);
		effector.vector = force;
		return effector;
	}

	public static Effector2D Radial(float strength, EffectorFalloff falloff = .Constant, float distance = 1.0f, bool massIndependent = false)
	{
		Effector2D effector = Of(.Radial);
		effector.strength = strength;
		effector.falloff = falloff;
		effector.distance = distance;
		effector.massIndependent = massIndependent;
		return effector;
	}

	// Replaces world gravity inside (still scaled by the body's gravity scale).
	public static Effector2D Gravity(Vector2D gravity)
	{
		Effector2D effector = Of(.Gravity);
		effector.vector = gravity;
		return effector;
	}

	public static Effector2D Fluid(float density, float linearDrag = 0.0f, float angularDrag = 0.0f,
		Vector2D flow = default, float surfaceLevel = float.MaxValue)
	{
		Effector2D effector = Of(.Fluid);
		effector.strength = density;
		effector.linearDrag = linearDrag;
		effector.angularDrag = angularDrag;
		effector.vector = flow;
		effector.surfaceLevel = surfaceLevel;
		return effector;
	}
}
