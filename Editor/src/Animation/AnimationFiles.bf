using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// Animations in files of their own (tallowengine.com/docs/retargeting): writing a character's to a .glb, and giving a
/// character those in one, which plays them whatever its proportions, and whatever its bones are called when both are
/// people.
extension EditorApp
{
	/// A clip the Export Animations window can write.
	class ClipToExport
	{
		public String name = new .() ~ delete _;
		/// The .tanim file it is; null for one of the model's own clips.
		public AnimationClip file;
		public bool chosen;
	}

	List<ClipToExport> mClipsToExport = new .() ~ DeleteContainerAndItems!(_);
	String mAnimationFile = new .() ~ delete _;
	uint32 mExportAnimationsOf;
	bool mOpenExportAnimations;

	/// A model file with animations and nothing to draw.
	public static bool IsAnimationFile(StringView relative) =>
		IsModelFile(relative) && Native.tn_gltf_file_animations_only(Assets.ResolvePath(relative, .. scope .()).CStr()) != 0;

	/// Gives the animations in a file to a character, or says what the file is for when the object is none.
	void GiveAnimations(GameObject target, StringView relative)
	{
		if (target != null && target.HasComponent<SkinnedMeshRenderer>())
			AddAnimations(target.GetComponent<SkinnedMeshRenderer>(), relative);
		else
			Log.Info(scope $"{relative} has animations and no model: drop it on a rigged model to give them to it.");
	}

	/// The buttons under the Inspector's list of a model's clips.
	void DrawAnimationFileButtons(SkinnedMeshRenderer skinned)
	{
		if (ImGui.Button("Add Animations..."))
			ImGui.OpenPopup("##addanimations");
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Plays the animations of another file on this model: one saved with Export Animations, or any\nrigged .glb or .fbx. Drop a file here, or on the character in the Scene view, to do the same.");
		if (ImGui.BeginDragDropTarget())
		{
			let payload = ImGui.AcceptDragDropPayload("ASSET");
			if (payload != null)
				AddAnimations(skinned, scope String(StringView((char8*)payload.data, payload.dataSize)));
			ImGui.EndDragDropTarget();
		}
		if (ImGui.BeginPopup("##addanimations"))
		{
			let picked = scope String();
			if (DrawAssetChoices(Assets.ProjectPath, "model", picked))
				AddAnimations(skinned, picked);
			ImGui.EndPopup();
		}
		ImGui.SameLine();
		if (ImGui.Button("Export Animations..."))
			OpenAnimationExport(skinned);
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Saves animations to a file of their own, for other characters and for other tools (Blender).");
	}

	/// Gives a character the animations in a file: its path goes into the Clip Library setting.
	void AddAnimations(SkinnedMeshRenderer skinned, StringView relative)
	{
		var skinned;
		let name = skinned.GameObject.Name;
		let library = IsModelFile(relative) ? SkinnedModel.LoadLibrary(relative) : null;
		if (library == null || library.Clips.IsEmpty)
		{
			Log.Error(scope $"{relative} has no animations of a skeleton or of blend shapes.");
			return;
		}
		if (skinned.Model == null || skinned.model == relative || skinned.clipLibrary.View.Contains(relative))
		{
			Log.Info(skinned.Model == null ? scope $"{name} has no model to play them." : scope $"{name} has the animations of {relative} already.");
			return;
		}
		let before = skinned.Model.Clips.Count;
		skinned.clipLibrary = scope $"{skinned.clipLibrary}{(skinned.clipLibrary.IsEmpty ? "" : ";")}{relative}";
		skinned.Refresh();
		MarkDirty();
		let added = skinned.Model.Clips.Count - before;
		Log.Info(scope $"{name}: {added} of the {library.Clips.Count} animations in {relative} added{(added < library.Clips.Count ? " (it has others of the same names)" : "")}.");
	}

	/// Opens the Export Animations window for a character: with all it can play chosen, or one .tanim clip.
	void OpenAnimationExport(SkinnedMeshRenderer skinned, AnimationClip only = null)
	{
		ClearAndDeleteItems!(mClipsToExport);
		if (skinned.Model == null)
			return;
		void List(StringView name, AnimationClip file)
		{
			for (let listed in mClipsToExport)
			{
				if (listed.name == name)
					return;
			}
			let clip = new ClipToExport();
			clip.name.Set(name);
			clip.file = file;
			clip.chosen = only == null || file == only;
			mClipsToExport.Add(clip);
		}
		// Those of the Animator first: they come before the model's of the same name in play too.
		let animator = AnimatorOf(skinned);
		if (only != null)
			List(only.name, only);
		if (animator.IsValid)
		{
			for (var path in animator.clips.Split(';'))
			{
				path.Trim();
				let clip = path.IsEmpty ? null : AnimationClip.Load(path);
				if (clip != null)
					List(clip.name, clip);
			}
		}
		for (let clip in skinned.Model.Clips)
			List(clip.name, null);
		mExportAnimationsOf = skinned.GameObject.Id;
		mAnimationFile.Set("Animations/");
		if (only != null)
			mAnimationFile.Append(only.name);
		else
			Path.GetFileNameWithoutExtension(skinned.model, mAnimationFile);
		mAnimationFile.Append(".glb");
		mOpenExportAnimations = true;
	}

	/// The Animator that plays a rigged model: on its object, or the one above it.
	static Animator AnimatorOf(SkinnedMeshRenderer skinned)
	{
		let own = skinned.GameObject.GetComponent<Animator>();
		let parent = skinned.GameObject.Transform.Parent;
		return own.IsValid || parent == null ? own : parent.GameObject.GetComponent<Animator>();
	}

	void DrawExportAnimations()
	{
		if (mOpenExportAnimations)
		{
			ImGui.OpenPopup("Export Animations");
			mOpenExportAnimations = false;
		}
		if (!BeginAsset2DDialog("Export Animations"))
			return;
		let object = mScene.FindById(mExportAnimationsOf);
		let skinned = object != null ? object.GetComponent<SkinnedMeshRenderer>() : default(SkinnedMeshRenderer);
		if (!skinned || skinned.Model == null)
		{
			ImGui.CloseCurrentPopup();
			ImGui.EndPopup();
			return;
		}
		ImGui.AlignTextToFramePadding();
		ImGui.Text("Save as");
		ImGui.SameLine();
		ImGui.SetNextItemWidth(340);
		ImGui.InputText("##file", mAnimationFile);
		int chosen = 0;
		ImGui.BeginChild("##clips", .(420, Math.Min(mClipsToExport.Count, 12) * (ImGui.GetFrameHeight() + 4) + 12), 1);
		for (let clip in mClipsToExport)
		{
			ImGui.PushID((int32)@clip.Index);
			ImGui.Checkbox(clip.name.CStr(), ref clip.chosen);
			ImGui.PopID();
			chosen += clip.chosen ? 1 : 0;
		}
		ImGui.EndChild();
		for (let choose in scope bool[](true, false))
		{
			if (ImGui.SmallButton(choose ? "All" : "None"))
			{
				for (let clip in mClipsToExport)
					clip.chosen = choose;
			}
			ImGui.SameLine();
		}
		let problem = scope String();
		let file = AnimationFileName(chosen, .. scope .(), problem);
		ImGui.TextDisabled(problem.IsEmpty ? "The skeleton goes with them, without the model." : problem.CStr());
		ImGui.BeginDisabled(!problem.IsEmpty);
		if (ImGui.Button("Export", .(120, 0)))
		{
			ExportAnimations(skinned, file);
			ImGui.CloseCurrentPopup();
		}
		ImGui.EndDisabled();
		ImGui.SameLine();
		if (ImGui.Button("Cancel", .(120, 0)))
			ImGui.CloseCurrentPopup();
		ImGui.EndPopup();
	}

	/// The project file the window's text means, and why it cannot be written, if so.
	void AnimationFileName(int chosen, String file, String problem)
	{
		file.Set(mAnimationFile);
		file.Trim();
		file.Replace('\\', '/');
		if (!file.EndsWith(".glb", .OrdinalIgnoreCase))
			file.Append(".glb");
		let name = Path.GetFileNameWithoutExtension(file, .. scope .());
		if (chosen == 0)
			problem.Set("Choose at least one animation.");
		else if (name.IsEmpty || Path.IsPathRooted(file) || file.Contains(".."))
			problem.Set("Give a file in the project, such as Animations/hero.glb.");
		else if (File.Exists(scope $"{Assets.ProjectPath}/{file}"))
		{
			// Never over a model: only over animations saved before.
			if (IsAnimationFile(file))
				return;
			problem.Set("That file is a model: give another name.");
		}
	}

	void ExportAnimations(SkinnedMeshRenderer skinned, StringView relative)
	{
		let animator = AnimatorOf(skinned);
		let clips = scope List<SkinnedModel.Clip>();
		let baked = scope List<SkinnedModel.Clip>();
		for (let clip in mClipsToExport)
		{
			if (!clip.chosen)
				continue;
			let made = clip.file != null ? AnimationExport.Bake(animator, skinned, clip.file) : skinned.Model.FindClip(clip.name);
			if (made != null)
				clips.Add(made);
			if (clip.file != null && made != null)
				baked.Add(made);
		}
		defer { ClearAndDeleteItems!(baked); }
		if (!baked.IsEmpty)
		{
			// Back to the pose the scene, or the Animation window, had it in.
			animator.SampleClip(scope AnimationClip(), 0);
			mClipPosedTime = -1;
		}
		let full = scope $"{Assets.ProjectPath}/{relative}";
		Directory.CreateDirectory(Path.GetDirectoryPath(full, .. scope .())).IgnoreError();
		if (clips.IsEmpty || !AnimationExport.Write(full, skinned.Model, clips))
		{
			Log.Error(scope $"Could not write {relative}.");
			return;
		}
		// Which bone is which, when that was put right by hand, goes with them: other characters match theirs by it.
		let map = scope String();
		let bones = scope String();
		if (skinned.Model.GetBoneMapPath(map) && Assets.ReadText(map, bones)
			&& File.WriteAllText(scope $"{full.Substring(0, full.Length - 4)}{BoneMap.Extension}", bones) case .Err)
			Log.Error(scope $"Could not write the bone map of {relative}.");
		// Characters that have the file already play what it has now.
		SkinnedModel.Forget(relative);
		RefreshPalette();
		RefreshAssetList();
		Log.Info(scope $"Saved {clips.Count} animation{(clips.Count == 1 ? "" : "s")} as {relative}. Drop the file on another character to use {(clips.Count == 1 ? "it" : "them")} there.");
	}
}
