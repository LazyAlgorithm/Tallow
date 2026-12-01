using System;

namespace Tallow;

/// Skeleton2D posing for C# scripts (Tallow.API's Skeleton2D handle): a missing object or one without a Skeleton2D
/// does nothing and reads as false or zero. Its settings are ordinary component fields.
[CSharpExpose]
static class CSharpSkeleton2D
{
	static bool Find(uint64 session, uint64 entity, out Skeleton2D skeleton)
	{
		skeleton = default;
		let obj = CSharpRuntime.PhysicsObject(session, entity);
		if (obj == null || !obj.HasComponent<Skeleton2D>())
			return false;
		skeleton = obj.GetComponent<Skeleton2D>();
		return true;
	}

	[CSharpExpose]
	public static bool SetBonePosition(uint64 session, uint64 entity, StringView bone, Vector2 position) =>
		Find(session, entity, let skeleton) && skeleton.SetBonePosition(bone, position);

	[CSharpExpose]
	public static bool SetBoneRotation(uint64 session, uint64 entity, StringView bone, float degrees) =>
		Find(session, entity, let skeleton) && skeleton.SetBoneRotation(bone, degrees);

	[CSharpExpose]
	public static bool SetBoneScale(uint64 session, uint64 entity, StringView bone, Vector2 scale) =>
		Find(session, entity, let skeleton) && skeleton.SetBoneScale(bone, scale);

	[CSharpExpose]
	public static bool ResetBone(uint64 session, uint64 entity, StringView bone) =>
		Find(session, entity, let skeleton) && skeleton.ResetBone(bone);

	[CSharpExpose]
	public static bool SetIKTarget(uint64 session, uint64 entity, StringView constraint, Vector2 point) =>
		Find(session, entity, let skeleton) && skeleton.SetIKTarget(constraint, point);

	[CSharpExpose]
	public static bool ClearIKTarget(uint64 session, uint64 entity, StringView constraint) =>
		Find(session, entity, let skeleton) && skeleton.ClearIKTarget(constraint);

	[CSharpExpose]
	public static bool SetConstraintWeight(uint64 session, uint64 entity, StringView constraint, float weight) =>
		Find(session, entity, let skeleton) && skeleton.SetConstraintWeight(constraint, weight);

	[CSharpExpose]
	public static void ResetPose(uint64 session, uint64 entity)
	{
		if (Find(session, entity, let skeleton))
			skeleton.ResetPose();
	}

	[CSharpExpose]
	public static bool SetAttachment(uint64 session, uint64 entity, StringView slot, StringView attachment) =>
		Find(session, entity, let skeleton) && skeleton.SetAttachment(slot, attachment);

	[CSharpExpose]
	public static bool ResetAttachment(uint64 session, uint64 entity, StringView slot) =>
		Find(session, entity, let skeleton) && skeleton.ResetAttachment(slot);

	[CSharpExpose]
	public static bool MoveSlot(uint64 session, uint64 entity, StringView slot, int32 index) =>
		Find(session, entity, let skeleton) && skeleton.MoveSlot(slot, index);

	[CSharpExpose]
	public static void ResetDrawOrder(uint64 session, uint64 entity)
	{
		if (Find(session, entity, let skeleton))
			skeleton.ResetDrawOrder();
	}

	/// A bone's posed origin in rig units; z is 1 when there is such a bone, else 0.
	[CSharpExpose]
	public static Vector3 GetBonePosition(uint64 session, uint64 entity, StringView bone)
	{
		if (Find(session, entity, let skeleton) && skeleton.BonePosition(bone, let position))
			return .(position.x, position.y, 1);
		return .Zero;
	}

	/// A bone's posed origin in the scene; w is 1 when there is such a bone, else 0.
	[CSharpExpose]
	public static Vector4 GetBoneWorldPosition(uint64 session, uint64 entity, StringView bone)
	{
		if (Find(session, entity, let skeleton) && skeleton.BoneWorldPosition(bone, let position))
			return .(position.x, position.y, position.z, 1);
		return .(0, 0, 0, 0);
	}

	[CSharpExpose]
	public static Vector2 WorldToRig(uint64 session, uint64 entity, Vector3 world) =>
		Find(session, entity, let skeleton) ? skeleton.WorldToRig(world) : .Zero;
}
