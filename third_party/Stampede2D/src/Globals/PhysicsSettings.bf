namespace Stampede2D.Globals;

public class PhysicsSettings
{
	// Defaults for a new PhysicsWorld. Each world carries its own gravity vector
	// and fixed timestep, so these constants only seed world creation and never
	// override a world that has been retuned.
	public const float GravityConstant = -9.81f;
	public const float DeltaTime = 1.0f / 60.0f;
	public const double MaxFrameTime = 0.25;

	// Sequential impulse solver iteration counts.
	public const int VelocityIterations = 8;
	public const int PositionIterations = 3;

	// Collision stabilization (meters).
	public const float LinearSlop = 0.005f;
	public const float BroadphaseMargin = 0.05f;

	// Joint stabilization: the length error a rigid distance joint may keep, and
	// the angular equivalent for limit rows added by later joint types.
	public const float JointLinearSlop = 0.005f;
	public const float JointAngularSlop = 0.01f;

	// Sleeping thresholds.
	public const float TimeToSleep = 0.5f;
	public const float LinearSleepTolerance = 0.05f;
	public const float AngularSleepTolerance = 0.05f;

	// Fraction of the per-tick rest time a moving body loses from its sleep timer.
	// Motion bleeds the timer instead of zeroing it, so one noisy contact tick no
	// longer keeps an otherwise-still body awake, while sustained motion drains it.
	public const float SleepTimerDecay = 0.5f;

	// Every dynamic body starts with this angular damping so spin bleeds off like
	// air drag. The contact solver only applies friction while a contact slips, so
	// without this a purely rolling ball would roll forever. Callers can override
	// per body with SetAngularDamping / Rigidbody.angularDamping (0 restores the
	// ideal frictionless spin).
	public const float DefaultAngularDamping = 0.5f;

	// Contact rolling resistance. A grounded contact dissipates spin with an
	// angular impulse bounded by `RollingResistanceScale * angularDrag *
	// normalImpulse * contactLever`. Because the bound grows with the normal
	// impulse, a hard impact bleeds spin quickly while a light resting contact
	// only drags gently; because it scales with angularDrag, setting a body's
	// angular damping to 0 keeps it free-spinning.
	public const float RollingResistanceScale = 0.1f;
}
