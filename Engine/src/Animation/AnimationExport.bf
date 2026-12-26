using System;
using System.Collections;

namespace Tallow;

/// Writes animations to a .glb file of their own (tallowengine.com/docs/retargeting), with the skeleton they were made
/// on and nothing to draw. Any other model plays them with the file in its Skinned Mesh Renderer's Clip Library, and
/// Blender and other tools read it.
static class AnimationExport
{
	/// Writes some of a model's clips, blend shapes and all. fullPath is a path on disk. False when it cannot be written.
	public static bool Write(StringView fullPath, SkinnedModel model, List<SkinnedModel.Clip> clips)
	{
		let file = scope GlbFile();
		let joints = model.Joints.Count;

		// The skeleton: a node a joint, numbered alike, then what the file has above its top joints.
		let nodes = scope List<String>();
		defer { ClearAndDeleteItems!(nodes); }
		let roots = scope List<int>();
		let jointList = scope String();
		let inverseBind = scope List<float>();
		for (int j < joints)
		{
			let joint = model.Joints[j];
			let p = joint.restPosition, s = joint.restScale;
			let r = joint.restRotation.Normalized;
			let node = new String();
			node.AppendF("{{\"name\":\"{}\",\"translation\":[{},{},{}],\"rotation\":[{},{},{},{}],\"scale\":[{},{},{}]", GlbFile.Escape(joint.name, .. scope .()), p.x, p.y, p.z, r.x, r.y, r.z, r.w, s.x, s.y, s.z);
			let children = scope String();
			for (int c < joints)
			{
				if (model.Joints[c].parent == j)
					children.AppendF("{}{}", children.IsEmpty ? "" : ",", c);
			}
			if (!children.IsEmpty)
				node.AppendF(",\"children\":[{}]", children);
			node.Append('}');
			nodes.Add(node);
			jointList.AppendF("{}{}", j > 0 ? "," : "", j);
			for (int i < 16)
				inverseBind.Add(joint.inverseBind.m[i]);
		}
		for (int j < joints)
		{
			if (model.Joints[j].parent >= 0)
				continue;
			let above = model.Joints[j].parentWorld;
			// All zeros for a model made in code: nothing above it.
			if (above.m[15] == 0)
			{
				roots.Add(j);
				continue;
			}
			let matrix = scope String();
			for (int i < 16)
				matrix.AppendF("{}{}", i > 0 ? "," : "", above.m[i]);
			roots.Add(nodes.Count);
			nodes.Add(new $"{{\"name\":\"Armature\",\"matrix\":[{matrix}],\"children\":[{j}]}}");
		}

		// Weights need a mesh to belong to: a triangle all in one place, with the model's blend shapes by name.
		int shapesNode = -1;
		let shapeNames = scope List<StringView>();
		let shapeWeights = scope List<float>();
		for (let shape in model.BlendShapes)
		{
			shapeNames.Add(shape.name);
			shapeWeights.Add(shape.weight);
		}
		let mesh = scope String();
		for (let clip in clips)
		{
			if (clip.movesShape == null || shapesNode >= 0)
				continue;
			let targets = scope String();
			let nowhere = Vector3[3]();
			for (int s < shapeNames.Count)
				file.Target(nowhere, nowhere, targets);
			let corners = float[9]();
			mesh.AppendF(",\"meshes\":[{{\"name\":\"Blend Shapes\",\"primitives\":[{{\"attributes\":{{\"POSITION\":{}}},\"targets\":[{}]}}]", file.Bounded(corners, "VEC3", GlbFile.Vertices), targets);
			GlbFile.Shapes(shapeNames, shapeWeights, mesh);
			mesh.Append("}]");
			shapesNode = nodes.Count;
			roots.Add(shapesNode);
			nodes.Add(new String("{\"name\":\"Blend Shapes\",\"mesh\":0}"));
		}

		let animations = scope String();
		for (let clip in clips)
			AddClip(file, model, clip, shapesNode, animations);

		let json = scope String("\"scene\":0,\"scenes\":[{\"nodes\":[");
		for (let root in roots)
			json.AppendF("{}{}", @root.Index > 0 ? "," : "", root);
		json.Append("]}],\"nodes\":[");
		for (let node in nodes)
			json.Append(@node.Index > 0 ? "," : "", node);
		json.AppendF("],\"skins\":[{{\"inverseBindMatrices\":{},\"joints\":[{}]}}]{},\"animations\":[{}]", file.Floats(inverseBind, "MAT4"), jointList, mesh, animations);
		return file.Save(fullPath, json);
	}

	/// Adds a clip: a key on each of its frames for whatever leaves its rest pose.
	static void AddClip(GlbFile file, SkinnedModel model, SkinnedModel.Clip clip, int shapesNode, String output)
	{
		let samplers = scope String();
		let channels = scope String();
		int count = 0;
		// Frames are a 30th of a second apart, but for the last, which is the clip's end.
		let times = scope List<float>();
		for (int f < clip.frames)
		{
			let time = Math.Min(f / 30.0f, clip.duration);
			if (f == 0 || time > times.Back)
				times.Add(time);
		}
		let input = file.Bounded(times);
		void Channel(int node, StringView path, int values)
		{
			samplers.AppendF("{}{{\"input\":{},\"output\":{}}}", count > 0 ? "," : "", input, values);
			channels.AppendF("{}{{\"sampler\":{},\"target\":{{\"node\":{},\"path\":\"{}\"}}}}", count > 0 ? "," : "", count, node, path);
			count++;
		}
		let values = scope List<float>();
		let joints = model.Joints.Count;
		for (int j < joints)
		{
			let joint = model.Joints[j];
			let p = joint.restPosition, s = joint.restScale;
			let r = joint.restRotation;
			let rest = float[10](p.x, p.y, p.z, r.x, r.y, r.z, r.w, s.x, s.y, s.z);
			// One of position, rotation and size: `width` of the ten numbers, from `first`.
			void Track(StringView path, StringView type, int first, int width, bool always)
			{
				values.Clear();
				bool moves = always;
				for (int f < times.Count)
				{
					for (int i = first; i < first + width; i++)
					{
						let value = clip.data[(f * joints + j) * 10 + i];
						// Less than a thousandth of a degree, or a hundredth of a millimetre, is rounding.
						moves |= Math.Abs(value - rest[i]) > 0.00001f;
						values.Add(value);
					}
				}
				if (moves)
					Channel(j, path, file.Floats(values, type));
			}
			Track("translation", "VEC3", 0, 3, false);
			// An animation has to have something in it.
			Track("rotation", "VEC4", 3, 4, j == 0);
			Track("scale", "VEC3", 7, 3, false);
		}
		if (clip.movesShape != null)
		{
			let shapes = model.BlendShapes.Count;
			Channel(shapesNode, "weights", file.Floats(.(clip.shapes, 0, times.Count * shapes)));
		}
		output.AppendF("{}{{\"name\":\"{}\",\"samplers\":[{}],\"channels\":[{}]}}", output.IsEmpty ? "" : ",", GlbFile.Escape(clip.name, .. scope .()), samplers, channels);
	}

	/// A .tanim clip as the rigged model it is posed on plays it, for Write. The caller owns it. Null when the Animator
	/// has no model with its bones as objects (Expose Bones). It leaves the model in the clip's last pose.
	public static SkinnedModel.Clip Bake(Animator animator, SkinnedMeshRenderer skinned, AnimationClip clip)
	{
		let model = skinned.Model;
		if (model == null || (skinned.BoneCount == 0 && model.BlendShapes.IsEmpty))
			return null;
		let baked = new SkinnedModel.Clip();
		baked.name.Set(clip.name);
		baked.duration = Math.Max(clip.duration, 0.001f);
		baked.frames = (int32)(baked.duration * 30) + 2;
		let joints = model.Joints.Count, shapes = model.BlendShapes.Count;
		baked.data = new float[baked.frames * joints * 10];
		baked.shapes = shapes > 0 ? new float[baked.frames * shapes] : null;
		for (int f < baked.frames)
		{
			let time = Math.Min(f / 30.0f, baked.duration);
			animator.SampleClip(clip, time);
			for (int j < joints)
				skinned.Rig.BonePose(j, baked.data.Ptr + (f * joints + j) * 10);
			for (int s < shapes)
			{
				// Not the weight it has now: the model's own clip may be playing under this one.
				let track = clip.FindShape(model.BlendShapes[s].name);
				var weight = Vector3(model.BlendShapes[s].weight, 0, 0);
				if (track != null && !track.keys.IsEmpty)
					track.Sample(time, out weight, ?, ?);
				baked.shapes[f * shapes + s] = weight.x;
			}
		}
		model.FindMovedShapes(baked);
		return baked;
	}
}
