using System.Numerics;
using System.Text;

namespace Tallow;

/// <summary>
/// An object's Animator: plays its clips on the bones below it, or a rigged model's own clips, blending when the clip
/// changes, or runs its Animator Controller (set parameters, and the transitions pick the clip). It can be used from
/// Start on. A value handle like Rigidbody: get one
/// with GetComponent&lt;Animator&gt;() or GetComponentInChildren&lt;Animator&gt;(); on an object without an
/// Animator it does nothing and reads zero.
/// </summary>
[NativeComponent("Tallow.Animator")]
public readonly partial record struct Animator(GameObject GameObject) : IComponent
{
    /// <summary>Whether the object still has an Animator.</summary>
    public bool IsValid => CSharpAnimation.HasAnimator(GameObject.SceneId, GameObject.Id);

    /// <summary>Plays a clip by name, fading from the one playing: a .tanim file in Clips, or a clip of the rigged
    /// model on this object or a child of it (in the model's file or its Clip Library). With a controller, a state.</summary>
    public void Play(string clip, float fadeSeconds = 0.15f) =>
        CSharpAnimation.Play(GameObject.SceneId, GameObject.Id, clip, fadeSeconds);

    /// <summary>With a controller: moves to a state by name, fading.</summary>
    public void CrossFade(string state, float fadeSeconds = 0.15f) =>
        CSharpAnimation.CrossFade(GameObject.SceneId, GameObject.Id, state, fadeSeconds);

    /// <summary>Whether Play can find a clip of that name, in Clips or in the model.</summary>
    public bool HasClip(string clip) => CSharpAnimation.HasClip(GameObject.SceneId, GameObject.Id, clip);

    /// <summary>The clip playing ("" without an Animator).</summary>
    public string CurrentClip => Read(static (scene, id, buffer) => CSharpAnimation.CopyCurrentClip(scene, id, buffer));

    /// <summary>The controller state playing ("" without one).</summary>
    public string CurrentState => Read(static (scene, id, buffer) => CSharpAnimation.CopyCurrentState(scene, id, buffer));

    /// <summary>Whether a clip that does not loop has reached its end.</summary>
    public bool IsFinished => CSharpAnimation.IsFinished(GameObject.SceneId, GameObject.Id);
    /// <summary>Whether one state's clip is still fading into the next.</summary>
    public bool IsInTransition => CSharpAnimation.IsInTransition(GameObject.SceneId, GameObject.Id);
    /// <summary>How far through its clip the current state is: 0 at the start, 1 at the end, more than 1 once it
    /// has looped.</summary>
    public float NormalizedTime => CSharpAnimation.GetNormalizedTime(GameObject.SceneId, GameObject.Id);
    /// <summary>Seconds spent in the current state, scaled by the state's speed.</summary>
    public float StateTime => CSharpAnimation.GetStateTime(GameObject.SceneId, GameObject.Id);

    /// <summary>Playback speed (1 is normal).</summary>
    public float Speed
    {
        get => CSharpAnimation.GetSpeed(GameObject.SceneId, GameObject.Id);
        set => CSharpAnimation.SetSpeed(GameObject.SceneId, GameObject.Id, value);
    }

    /// <summary>Sets a controller parameter that transitions and blend trees read.</summary>
    public void SetFloat(string name, float value) => CSharpAnimation.SetFloat(GameObject.SceneId, GameObject.Id, name, value);
    /// <summary>Sets a whole-number controller parameter.</summary>
    public void SetInteger(string name, int value) => CSharpAnimation.SetInteger(GameObject.SceneId, GameObject.Id, name, value);
    /// <summary>Sets a true/false controller parameter.</summary>
    public void SetBool(string name, bool value) => CSharpAnimation.SetBool(GameObject.SceneId, GameObject.Id, name, value);
    /// <summary>Sets a trigger: it stays set until a transition uses it (or ResetTrigger).</summary>
    public void SetTrigger(string name) => CSharpAnimation.SetTrigger(GameObject.SceneId, GameObject.Id, name);
    /// <summary>Clears a trigger no transition has used yet.</summary>
    public void ResetTrigger(string name) => CSharpAnimation.ResetTrigger(GameObject.SceneId, GameObject.Id, name);
    /// <summary>A controller parameter's value.</summary>
    public float GetFloat(string name) => CSharpAnimation.GetFloat(GameObject.SceneId, GameObject.Id, name);
    /// <summary>A whole-number controller parameter's value.</summary>
    public int GetInteger(string name) => CSharpAnimation.GetInteger(GameObject.SceneId, GameObject.Id, name);
    /// <summary>A true/false controller parameter's value.</summary>
    public bool GetBool(string name) => CSharpAnimation.GetBool(GameObject.SceneId, GameObject.Id, name);
    /// <summary>How many layers the controller has (1 without layers).</summary>
    public int LayerCount => CSharpAnimation.GetLayerCount(GameObject.SceneId, GameObject.Id);
    /// <summary>How much a layer counts, 0 to 1 (layer 0 is the base).</summary>
    public void SetLayerWeight(int layer, float weight) => CSharpAnimation.SetLayerWeight(GameObject.SceneId, GameObject.Id, layer, weight);
    /// <summary>A layer's weight, 0 to 1.</summary>
    public float GetLayerWeight(int layer) => CSharpAnimation.GetLayerWeight(GameObject.SceneId, GameObject.Id, layer);

    private delegate int Copier(ulong scene, ulong id, Span<byte> buffer);

    private string Read(Copier copy)
    {
        Span<byte> buffer = stackalloc byte[128];
        int length = copy(GameObject.SceneId, GameObject.Id, buffer);
        if (length <= 0)
            return "";
        if (length > buffer.Length)
        {
            buffer = new byte[length];
            length = Math.Min(length, copy(GameObject.SceneId, GameObject.Id, buffer));
        }
        return Encoding.UTF8.GetString(buffer[..length]);
    }
}

/// <summary>An event of a 2D clip, as <see cref="Script.OnAnimationEvent"/> is told it.</summary>
/// <param name="Name">The event's name.</param>
/// <param name="Value">The event's number.</param>
/// <param name="Clip">The clip that carries it.</param>
/// <param name="Frame">The clip's frame (from 0) that carries it; -1 for a skeletal clip.</param>
public readonly record struct AnimationEvent(string Name, float Value, string Clip, int Frame);

/// <summary>
/// An object's Animator2D: plays frame clips on its SpriteRenderer and skeletal clips (.tmotion2d) on its
/// <see cref="Skeleton2D"/>, directly (<see cref="Play"/>) or by an Animator Controller's states, parameters and
/// transitions, and calls <see cref="Script.OnAnimationEvent"/>. A value handle
/// like <see cref="Animator"/>; on an object without an Animator2D it does nothing and reads zero.
/// </summary>
[NativeComponent("Tallow.Animator2D")]
public readonly partial record struct Animator2D(GameObject GameObject) : IComponent
{
    /// <summary>Whether the object still exists and has this component.</summary>
    public bool IsValid => new NativeComponent(GameObject, "Tallow.Animator2D").IsValid;

    /// <summary>Plays a clip by name from its start; the clip already playing carries on unless it has finished. With
    /// a controller: enters the state of that name at once.</summary>
    public void Play(string clip) => CSharpAnimation2D.Play(GameObject.SceneId, GameObject.Id, clip);

    /// <summary>With a controller: enters a state, holding off other transitions for a time, during which skeletal
    /// clips blend (frames do not). Without one: <see cref="Play"/>, blending when both clips are skeletal.</summary>
    public void CrossFade(string state, float seconds = 0.15f) =>
        CSharpAnimation2D.CrossFade(GameObject.SceneId, GameObject.Id, state, seconds);

    /// <summary>Moves the playing clip to a time (1 is one pass) without firing events.</summary>
    public void Seek(float normalizedTime) => CSharpAnimation2D.Seek(GameObject.SceneId, GameObject.Id, normalizedTime);

    /// <summary>Whether Clips holds a clip of that name, or the name is a clip asset that loads.</summary>
    public bool HasClip(string clip) => CSharpAnimation2D.HasClip(GameObject.SceneId, GameObject.Id, clip);

    /// <summary>The clip showing ("" without one).</summary>
    public string CurrentClip => Read(static (scene, id, buffer) => CSharpAnimation2D.CopyCurrentClip(scene, id, buffer));
    /// <summary>The controller state playing ("" without one).</summary>
    public string CurrentState => Read(static (scene, id, buffer) => CSharpAnimation2D.CopyCurrentState(scene, id, buffer));
    /// <summary>The frame showing, from 0; -1 without a clip and for a skeletal clip.</summary>
    public int CurrentFrame => CSharpAnimation2D.GetCurrentFrame(GameObject.SceneId, GameObject.Id);
    /// <summary>Whether a clip that does not repeat has reached its end.</summary>
    public bool IsFinished => CSharpAnimation2D.IsFinished(GameObject.SceneId, GameObject.Id);
    /// <summary>Whether a transition's duration is still running.</summary>
    public bool IsInTransition => CSharpAnimation2D.IsInTransition(GameObject.SceneId, GameObject.Id);
    /// <summary>0 at the clip's start, 1 after one pass, more once it has repeated.</summary>
    public float NormalizedTime => CSharpAnimation2D.GetNormalizedTime(GameObject.SceneId, GameObject.Id);
    /// <summary>Seconds the current state or clip has run, scaled by speed.</summary>
    public float StateTime => CSharpAnimation2D.GetStateTime(GameObject.SceneId, GameObject.Id);

    /// <summary>Sets a controller parameter that transitions and blend trees read.</summary>
    public void SetFloat(string name, float value) => CSharpAnimation2D.SetFloat(GameObject.SceneId, GameObject.Id, name, value);
    /// <summary>Sets a whole-number controller parameter.</summary>
    public void SetInteger(string name, int value) => SetFloat(name, value);
    /// <summary>Sets a true/false controller parameter.</summary>
    public void SetBool(string name, bool value) => SetFloat(name, value ? 1 : 0);
    /// <summary>Sets a trigger: it stays set until a transition uses it (or ResetTrigger).</summary>
    public void SetTrigger(string name) => SetFloat(name, 1);
    /// <summary>Clears a trigger no transition has used yet.</summary>
    public void ResetTrigger(string name) => SetFloat(name, 0);
    /// <summary>A controller parameter's value.</summary>
    public float GetFloat(string name) => CSharpAnimation2D.GetFloat(GameObject.SceneId, GameObject.Id, name);
    /// <summary>A whole-number controller parameter's value.</summary>
    public int GetInteger(string name) => (int)MathF.Round(GetFloat(name));
    /// <summary>A true/false controller parameter's value.</summary>
    public bool GetBool(string name) => GetFloat(name) != 0;

    private delegate int Copier(ulong scene, ulong id, Span<byte> buffer);

    private string Read(Copier copy)
    {
        Span<byte> buffer = stackalloc byte[128];
        int length = copy(GameObject.SceneId, GameObject.Id, buffer);
        if (length <= 0)
            return "";
        if (length > buffer.Length)
        {
            buffer = new byte[length];
            length = Math.Min(length, copy(GameObject.SceneId, GameObject.Id, buffer));
        }
        return Encoding.UTF8.GetString(buffer[..length]);
    }
}

public readonly partial record struct Skeleton2D
{
    /// <summary>Replaces a bone's local position (rig units from its parent), over any animation. False for an unknown
    /// bone.</summary>
    public bool SetBonePosition(string bone, Vector2 position) =>
        CSharpSkeleton2D.SetBonePosition(GameObject.SceneId, GameObject.Id, bone, position);

    /// <summary>Replaces a bone's local rotation (degrees counterclockwise), over any animation. Constraints still
    /// apply.</summary>
    public bool SetBoneRotation(string bone, float degrees) =>
        CSharpSkeleton2D.SetBoneRotation(GameObject.SceneId, GameObject.Id, bone, degrees);

    /// <summary>Replaces a bone's local scale, over any animation.</summary>
    public bool SetBoneScale(string bone, Vector2 scale) =>
        CSharpSkeleton2D.SetBoneScale(GameObject.SceneId, GameObject.Id, bone, scale);

    /// <summary>Gives a bone back to the animation and setup pose. False when it had not been changed.</summary>
    public bool ResetBone(string bone) => CSharpSkeleton2D.ResetBone(GameObject.SceneId, GameObject.Id, bone);

    /// <summary>Makes an IK constraint reach for a point in rig units (see <see cref="WorldToRig"/>).</summary>
    public bool SetIKTarget(string constraint, Vector2 point) =>
        CSharpSkeleton2D.SetIKTarget(GameObject.SceneId, GameObject.Id, constraint, point);

    /// <summary>Drops a point set by <see cref="SetIKTarget"/>.</summary>
    public bool ClearIKTarget(string constraint) =>
        CSharpSkeleton2D.ClearIKTarget(GameObject.SceneId, GameObject.Id, constraint);

    /// <summary>Scales a constraint's effect, 0 (off) to 1 (as authored).</summary>
    public bool SetConstraintWeight(string constraint, float weight) =>
        CSharpSkeleton2D.SetConstraintWeight(GameObject.SceneId, GameObject.Id, constraint, weight);

    /// <summary>Drops every bone change, IK point and constraint weight a script made.</summary>
    public void ResetPose() => CSharpSkeleton2D.ResetPose(GameObject.SceneId, GameObject.Id);

    /// <summary>Shows an attachment in a slot, or nothing for "", over any animation.</summary>
    public bool SetAttachment(string slot, string attachment) =>
        CSharpSkeleton2D.SetAttachment(GameObject.SceneId, GameObject.Id, slot, attachment);

    /// <summary>Gives a slot back to the animation and setup attachment.</summary>
    public bool ResetAttachment(string slot) =>
        CSharpSkeleton2D.ResetAttachment(GameObject.SceneId, GameObject.Id, slot);

    /// <summary>Moves a slot to a place in the draw order (0 draws first).</summary>
    public bool MoveSlot(string slot, int index) => CSharpSkeleton2D.MoveSlot(GameObject.SceneId, GameObject.Id, slot, index);

    /// <summary>Drops the moves made by <see cref="MoveSlot"/>.</summary>
    public void ResetDrawOrder() => CSharpSkeleton2D.ResetDrawOrder(GameObject.SceneId, GameObject.Id);

    /// <summary>A bone's posed origin in rig units.</summary>
    public bool TryGetBonePosition(string bone, out Vector2 position)
    {
        Vector3 result = CSharpSkeleton2D.GetBonePosition(GameObject.SceneId, GameObject.Id, bone);
        position = new Vector2(result.X, result.Y);
        return result.Z != 0;
    }

    /// <summary>A bone's posed origin in the scene.</summary>
    public bool TryGetBoneWorldPosition(string bone, out Vector3 position)
    {
        Vector4 result = CSharpSkeleton2D.GetBoneWorldPosition(GameObject.SceneId, GameObject.Id, bone);
        position = new Vector3(result.X, result.Y, result.Z);
        return result.W != 0;
    }

    /// <summary>A scene point as rig units on the skeleton's plane. Zero without a rig.</summary>
    public Vector2 WorldToRig(Vector3 world) => CSharpSkeleton2D.WorldToRig(GameObject.SceneId, GameObject.Id, world);
}
