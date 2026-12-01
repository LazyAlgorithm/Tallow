using System;

namespace Tallow;

/// Animator2D for C# scripts (Tallow.API's Animator2D handle), as CSharpAnimation is for Animator: a missing object
/// or one without an Animator2D does nothing and reads as zero. Its settings are ordinary component fields.
[CSharpExpose]
static class CSharpAnimation2D
{
	static bool Find(uint64 session, uint64 entity, out Animator2D animator)
	{
		animator = default;
		let obj = CSharpRuntime.PhysicsObject(session, entity);
		if (obj == null || !obj.HasComponent<Animator2D>())
			return false;
		animator = obj.GetComponent<Animator2D>();
		return true;
	}

	static int32 Copy(StringView text, Span<uint8> buffer)
	{
		let count = Math.Min(text.Length, buffer.Length);
		for (int i < count)
			buffer[i] = (uint8)text[i];
		return (int32)text.Length;
	}

	[CSharpExpose]
	public static void Play(uint64 session, uint64 entity, StringView clip)
	{
		if (Find(session, entity, let animator))
			animator.Play(clip);
	}

	[CSharpExpose]
	public static void CrossFade(uint64 session, uint64 entity, StringView state, float seconds)
	{
		if (Find(session, entity, let animator))
			animator.CrossFade(state, seconds);
	}

	[CSharpExpose]
	public static void Seek(uint64 session, uint64 entity, float normalizedTime)
	{
		if (Find(session, entity, let animator))
			animator.Seek(normalizedTime);
	}

	[CSharpExpose]
	public static bool HasClip(uint64 session, uint64 entity, StringView clip) => Find(session, entity, let animator) && animator.HasClip(clip);

	/// The clip showing (UTF-8 into buffer; returns its full length, -1 without an Animator2D).
	[CSharpExpose]
	public static int32 CopyCurrentClip(uint64 session, uint64 entity, Span<uint8> buffer) =>
		Find(session, entity, let animator) ? Copy(animator.CurrentClip, buffer) : -1;

	/// The controller state playing (as CopyCurrentClip).
	[CSharpExpose]
	public static int32 CopyCurrentState(uint64 session, uint64 entity, Span<uint8> buffer) =>
		Find(session, entity, let animator) ? Copy(animator.CurrentState, buffer) : -1;

	[CSharpExpose]
	public static int32 GetCurrentFrame(uint64 session, uint64 entity) => Find(session, entity, let animator) ? animator.CurrentFrame : -1;

	[CSharpExpose]
	public static bool IsFinished(uint64 session, uint64 entity) => Find(session, entity, let animator) && animator.IsFinished;

	[CSharpExpose]
	public static bool IsInTransition(uint64 session, uint64 entity) => Find(session, entity, let animator) && animator.IsInTransition;

	[CSharpExpose]
	public static float GetNormalizedTime(uint64 session, uint64 entity) => Find(session, entity, let animator) ? animator.NormalizedTime : 0;

	[CSharpExpose]
	public static float GetStateTime(uint64 session, uint64 entity) => Find(session, entity, let animator) ? animator.StateTime : 0;

	[CSharpExpose]
	public static void SetFloat(uint64 session, uint64 entity, StringView name, float value)
	{
		if (Find(session, entity, let animator))
			animator.SetFloat(name, value);
	}

	[CSharpExpose]
	public static float GetFloat(uint64 session, uint64 entity, StringView name) => Find(session, entity, let animator) ? animator.GetFloat(name) : 0;
}
