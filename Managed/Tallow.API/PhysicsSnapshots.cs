using System;

namespace Tallow;

/// <summary>
/// An exact snapshot of a scene's physics world: every body's pose, velocities and sleep state, and — on the Jolt
/// backend — contacts and constraints too. Capture one with <see cref="Scene.CapturePhysicsSnapshot"/>, put it back
/// with <see cref="Restore"/>, and free it when done. It goes by itself when Play stops.
/// </summary>
/// <remarks>
/// Stepping again after a Jolt restore reproduces the original tick bit for bit. Rapier restores poses and
/// velocities only, so continuing the simulation from its snapshot is approximate. Restoring rewrites every body's
/// Transform. The set of bodies must be the same as at capture (adding or removing one makes the restore fail);
/// restore from Update, FixedUpdate or LateUpdate, not from inside a physics callback.
/// </remarks>
public readonly record struct PhysicsSnapshot(ulong SessionId, int Handle)
{
    /// <summary>Whether this is a handle (it may still belong to an earlier Play session).</summary>
    public bool IsValid => Handle > 0;

    /// <summary>Whether the snapshot is still held; it goes when Play stops or it is freed.</summary>
    public bool IsAlive => Handle > 0 && PhysicsSnapshots.Exists(SessionId, Handle);

    /// <summary>The number of bytes <see cref="ToBytes"/> writes (0 when it has gone).</summary>
    public int Size => Handle > 0 ? PhysicsSnapshots.Size(SessionId, Handle) : 0;

    /// <summary>
    /// Puts the physics world back exactly as it was when captured, every body's transform with it. False when the
    /// snapshot has gone, bodies were added or removed since, or a physics step is in progress.
    /// </summary>
    public bool Restore() => Handle > 0 && PhysicsSnapshots.Restore(SessionId, Handle);

    /// <summary>Frees the snapshot; nothing when it has already gone.</summary>
    public void Free()
    {
        if (Handle > 0)
            PhysicsSnapshots.Free(SessionId, Handle);
    }

    /// <summary>
    /// The snapshot in the physics backend's byte form, for a file or another machine. The bytes restore on a build
    /// with the same backend. Empty when the snapshot has gone.
    /// </summary>
    public byte[] ToBytes()
    {
        int size = Size;
        if (size <= 0)
            return [];
        byte[] data = new byte[size];
        int written = PhysicsSnapshots.WriteBytes(SessionId, Handle, data);
        return written == size ? data : [];
    }

    /// <summary>
    /// A snapshot from bytes <see cref="ToBytes"/> wrote; call <see cref="Restore"/> to put it back. Invalid when
    /// the bytes are damaged or use another backend's form.
    /// </summary>
    public static PhysicsSnapshot FromBytes(Scene scene, byte[] data) =>
        new(scene.SessionId, data.Length == 0 ? 0 : PhysicsSnapshots.FromBytes(scene.SessionId, data));

    /// <summary>Takes an exact snapshot of the scene's physics world.</summary>
    public static PhysicsSnapshot Capture(Scene scene) =>
        new(scene.SessionId, PhysicsSnapshots.Capture(scene.SessionId));
}

public readonly partial record struct Scene
{
    /// <summary>Whether the physics backend can take and put back exact snapshots (both current 3D backends can).</summary>
    public bool SupportsPhysicsSnapshots =>
        (Physics.FeatureBits(SessionId) & (ulong)PhysicsFeature.SaveRestoreExact) != 0;

    /// <summary>
    /// Takes an exact snapshot of the physics world. On Jolt it includes contacts and constraints, so stepping
    /// again from a restore repeats the same tick. Call it from Update, FixedUpdate or LateUpdate, never from a
    /// collision or trigger callback. Free it with <see cref="PhysicsSnapshot.Free"/>; Play stopping frees it too.
    /// </summary>
    public PhysicsSnapshot CapturePhysicsSnapshot() => PhysicsSnapshot.Capture(this);
}
