namespace Tallow;

/// <summary>
/// Why an authored planar body, collider or joint is valid but not (or not yet) in
/// the physics world. <see cref="Missing"/> is reported by these managed handles when
/// the object has no component of that kind.
/// </summary>
public enum PhysicsAuthoringError2D
{
    Missing = -1,
    None = 0,
    UnsupportedSchema,
    InvalidMotion,
    InvalidMass,
    InvalidGravity,
    InvalidDamping,
    InvalidShape,
    InvalidGeometry,
    InvalidMaterial,
    InvalidJoint,
    InvalidAnchor,
    InvalidAxis,
    InvalidDistance,
    InvalidControls,
    SynchronizationPending,
    InvalidTransform,
    InvalidParent,
    UnsupportedFrame,
    UnsupportedScale,
    UnsupportedConstraint,
    Synchronized,
}

/// <summary>A 2D body's authored settings and their validation/synchronization state.</summary>
public readonly partial record struct Rigidbody2D
{
    /// <summary>Why the authored settings are invalid; <see cref="PhysicsAuthoringError2D.None"/> when they are valid.</summary>
    public PhysicsAuthoringError2D ValidationError =>
        (PhysicsAuthoringError2D)Physics2D.RigidbodyValidationError(GameObject.SceneId, GameObject.Id);
    /// <summary>Whether the scene holds a live provider body for these settings.</summary>
    public PhysicsAuthoringError2D SimulationStatus =>
        (PhysicsAuthoringError2D)Physics2D.RigidbodySimulationStatus(GameObject.SceneId, GameObject.Id);
}

/// <summary>A 2D collider's authored settings and their validation/synchronization state.</summary>
public readonly partial record struct Collider2D
{
    /// <summary>Why the authored settings are invalid; <see cref="PhysicsAuthoringError2D.None"/> when they are valid.</summary>
    public PhysicsAuthoringError2D ValidationError =>
        (PhysicsAuthoringError2D)Physics2D.ColliderValidationError(GameObject.SceneId, GameObject.Id);
    /// <summary>Whether the owning body's live provider assignment includes this collider.</summary>
    public PhysicsAuthoringError2D SimulationStatus =>
        (PhysicsAuthoringError2D)Physics2D.ColliderSimulationStatus(GameObject.SceneId, GameObject.Id);
}

/// <summary>A 2D joint's authored settings and their validation/synchronization state.</summary>
public readonly partial record struct Joint2D
{
    /// <summary>Why the authored settings are invalid; <see cref="PhysicsAuthoringError2D.None"/> when they are valid.</summary>
    public PhysicsAuthoringError2D ValidationError =>
        (PhysicsAuthoringError2D)Physics2D.JointValidationError(GameObject.SceneId, GameObject.Id);
    /// <summary>Whether the scene holds a live provider joint, without a follower endpoint.</summary>
    public PhysicsAuthoringError2D SimulationStatus =>
        (PhysicsAuthoringError2D)Physics2D.JointSimulationStatus(GameObject.SceneId, GameObject.Id);
}
