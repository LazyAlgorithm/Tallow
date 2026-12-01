using System.Text;

namespace Tallow;

/// <summary>
/// An object's Animator: plays its clips on the bones below it, blending when the clip changes, or runs its
/// Animator Controller (set parameters, and the transitions pick the clip). A value handle like Rigidbody: get one
/// with GetComponent&lt;Animator&gt;() or GetComponentInChildren&lt;Animator&gt;(); on an object without an
/// Animator it does nothing and reads zero.
/// </summary>
[NativeComponent("Tallow.Animator")]
public readonly partial record struct Animator(GameObject GameObject) : IComponent
{
    /// <summary>Whether the object still has an Animator.</summary>
    public bool IsValid => CSharpAnimation.HasAnimator(GameObject.SceneId, GameObject.Id);

    /// <summary>Plays a clip by name, fading from the one playing.</summary>
    public void Play(string clip, float fadeSeconds = 0.15f) =>
        CSharpAnimation.Play(GameObject.SceneId, GameObject.Id, clip, fadeSeconds);

    /// <summary>With a controller: moves to a state by name, fading.</summary>
    public void CrossFade(string state, float fadeSeconds = 0.15f) =>
        CSharpAnimation.CrossFade(GameObject.SceneId, GameObject.Id, state, fadeSeconds);

    /// <summary>Whether the model has a clip of that name.</summary>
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

/// <summary>An event of a frame clip, as <see cref="Script.OnAnimationEvent"/> is told it.</summary>
/// <param name="Name">The event's name.</param>
/// <param name="Value">The event's number.</param>
/// <param name="Clip">The clip that carries it.</param>
/// <param name="Frame">The clip's frame (from 0) that carries it.</param>
public readonly record struct AnimationEvent(string Name, float Value, string Clip, int Frame);

/// <summary>
/// An object's Animator2D: plays frame clips on its SpriteRenderer, directly (<see cref="Play"/>) or by an Animator
/// Controller's states, parameters and transitions, and calls <see cref="Script.OnAnimationEvent"/>. A value handle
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

    /// <summary>With a controller: enters a state, holding off other transitions for a time (frames are not
    /// blended).</summary>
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
    /// <summary>The frame showing, from 0; -1 without a clip.</summary>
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
