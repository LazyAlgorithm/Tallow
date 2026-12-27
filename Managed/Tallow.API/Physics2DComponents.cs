using System;
using System.Numerics;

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

/// <summary>Why a planar body action was or was not applied.</summary>
public enum PhysicsActionError2D
{
    /// <summary>Applied.</summary>
    None = 0,
    /// <summary>The body only follows the shared pose another owner drives (<see cref="Transform.PhysicsPoseOwner"/>).</summary>
    NotAuthoritative,
    /// <summary>No live planar body (not playing, not yet started, disabled or destroyed).</summary>
    UnknownBody,
    /// <summary>Refused: a nonfinite value, or a push on a body that is not dynamic.</summary>
    Refused,
}

/// <summary>What a network session does with a 2D body. With a <see cref="NetworkIdentity"/> it is shared as a 3D one
/// is; a dynamic body in the scene is given one when the session starts.</summary>
public enum PhysicsNetworkSupport2D
{
    /// <summary>The object has no <see cref="Rigidbody2D"/>.</summary>
    Missing = -1,
    /// <summary>No session is running.</summary>
    NoSession = 0,
    /// <summary>A session is running and this body has no Network Identity: each machine simulates its own.</summary>
    Unsupported,
    /// <summary>The session shares this body: replicated, predicted and, in lockstep, simulated by everyone.</summary>
    Shared,
}

/// <summary>Who drives an object's world pose when physics is attached. A pose policy, not a dimension.</summary>
public enum PhysicsPoseOwner
{
    /// <summary>An enabled 3D body, else an enabled 2D one, else the Transform.</summary>
    Auto = 0,
    /// <summary>Scripts and animation; both bodies follow.</summary>
    Transform,
    /// <summary>The planar body drives XY and angle; Z and tilt are kept.</summary>
    Physics2D,
    /// <summary>The 3D body drives the full pose.</summary>
    Physics3D,
}

/// <summary>What drove an object's pose on the last fixed tick.</summary>
public enum PhysicsPoseSource
{
    /// <summary>Scripts and animation, or an object with no coordinated body.</summary>
    Transform = 0,
    /// <summary>The planar body.</summary>
    Physics2D,
    /// <summary>The 3D body.</summary>
    Physics3D,
}

/// <summary>A planar ray hit, in world XY.</summary>
public readonly record struct PhysicsHit2D(Vector2 Point, Vector2? Normal, float Distance, GameObject? HitObject, int Collider);

public sealed partial class Transform
{
    /// <summary>The saved shared pose policy; a change takes effect on the next fixed tick.</summary>
    public PhysicsPoseOwner PhysicsPoseOwner
    {
        get
        {
            int value = Physics2D.PoseOwner(GameObject.SceneId, GameObject.Id);
            return value < 0 ? throw new ObjectDisposedException(nameof(GameObject)) : (PhysicsPoseOwner)value;
        }
        set
        {
            if (!Physics2D.SetPoseOwner(GameObject.SceneId, GameObject.Id, (int)value))
                throw new InvalidOperationException("Cannot set the pose owner of a destroyed object or to an unknown value.");
        }
    }

    /// <summary>What drove the pose on the last fixed tick; <see cref="PhysicsPoseSource.Transform"/> when no
    /// live physics body takes part or the shared pose was refused.</summary>
    public PhysicsPoseSource ResolvedPhysicsPoseOwner =>
        (PhysicsPoseSource)Math.Max(0, Physics2D.ResolvedPoseOwner(GameObject.SceneId, GameObject.Id));
}

public readonly partial record struct Scene
{
    /// <summary>Sets this running scene's 2D gravity (m/s²); 3D gravity (<see cref="PhysicsSettings"/>) is
    /// separate. False without a live 2D world or for a nonfinite value.</summary>
    public bool SetGravity2D(Vector2 gravity) => Physics2D.SetGravity(SessionId, gravity);

    /// <summary>The closest solid 2D collider along a ray in world XY, or null. 3D colliders are never hit.
    /// <paramref name="layerMask"/> selects collider membership bits.</summary>
    public PhysicsHit2D? RaycastHit2D(Vector2 origin, Vector2 direction, float maxDistance, uint layerMask = uint.MaxValue)
    {
        PhysicsQueryHit hit = Physics2D.RaycastDetails(SessionId, origin, direction, maxDistance, layerMask);
        if ((hit.Flags & 1) == 0)
            return null;
        Vector2? normal = (hit.Flags & 2) != 0 ? new Vector2(hit.NormalX, hit.NormalY) : null;
        GameObject? obj = (hit.Flags & 4) != 0 ? new GameObject(SessionId, hit.EntityId) : null;
        return new PhysicsHit2D(new Vector2(hit.PointX, hit.PointY), normal, hit.Distance, obj, hit.Part);
    }
}

/// <summary>A 2D body's authored settings and their validation/synchronization state.</summary>
public readonly partial record struct Rigidbody2D
{
    /// <summary>Linear velocity in m/s; zero without a live body.</summary>
    public Vector2 LinearVelocity => Physics2D.LinearVelocity(GameObject.SceneId, GameObject.Id);
    /// <summary>Angular velocity in degrees/s, positive turning +X toward +Y; zero without a live body.</summary>
    public float AngularVelocity => Physics2D.AngularVelocity(GameObject.SceneId, GameObject.Id);
    /// <summary>A force in newtons through the centre of mass for one fixed tick.</summary>
    public PhysicsActionError2D AddForce(Vector2 force) => Act(0, force, 0);
    /// <summary>An immediate change of momentum (newton-seconds) through the centre of mass.</summary>
    public PhysicsActionError2D AddImpulse(Vector2 impulse) => Act(1, impulse, 0);
    /// <summary>Sets linear (m/s) and angular (degrees/s) velocity.</summary>
    public PhysicsActionError2D SetVelocity(Vector2 linear, float angularDegrees = 0) => Act(2, linear, angularDegrees);
    private PhysicsActionError2D Act(int operation, Vector2 value, float angular) =>
        (PhysicsActionError2D)Physics2D.BodyAction(GameObject.SceneId, GameObject.Id, operation, value, angular);

    /// <summary>What the running network session does with this body.</summary>
    public PhysicsNetworkSupport2D NetworkSupport =>
        (PhysicsNetworkSupport2D)Physics2D.RigidbodyNetworkSupport(GameObject.SceneId, GameObject.Id);

    /// <summary>Why the authored settings are invalid; <see cref="PhysicsAuthoringError2D.None"/> when they are valid.</summary>
    public PhysicsAuthoringError2D ValidationError =>
        (PhysicsAuthoringError2D)Physics2D.RigidbodyValidationError(GameObject.SceneId, GameObject.Id);
    /// <summary>Whether the scene holds a live provider body for these settings, or why it cannot (for example
    /// UnsupportedFrame for a tilted or sheared object, InvalidParent under a singular one).</summary>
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
