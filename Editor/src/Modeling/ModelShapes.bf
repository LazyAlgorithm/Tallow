using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// Blend shapes in the modeller (tallowengine.com/docs/blend-shapes): a list on the Edit tab, where each is named, mixed in with a
/// slider, and edited with the same tools as the model itself. Make Animatable has the object play them: the model is
/// written to a file for a Skinned Mesh Renderer, and written again whenever it has been changed.
extension EditorApp
{
	/// The blend shape being edited in the last frame (-1: none), to go on with after an undo, which makes the model again.
	int mModelBlendShape = -1;
	String mModelBlendShapeName = new .() ~ delete _;
	/// A name or a weight has changed since the model was last saved.
	bool mModelShapePending;

	/// Turns to editing a blend shape, or the model itself (-1).
	void EditModelShape(ModelMesh model, int shape)
	{
		if (!mModelEditing)
			StartModelEditing(model.GameObject);
		model.Edit.EditShape(shape);
		ShowModelEdited(model, model.Edit);
	}

	/// After an undo: goes on editing the blend shape that was being edited, if it is still there.
	void RestoreModelShape()
	{
		let model = EditedModel;
		if (!model.IsValid)
			return;
		let mesh = model.Edit;
		if (mModelBlendShape >= 0)
		{
			let named = mesh.FindShape(mModelBlendShapeName);
			mesh.EditShape(named >= 0 ? named : (mModelBlendShape < mesh.shapes.Count ? mModelBlendShape : -1));
		}
		ShowModelEdited(model, mesh);
	}

	void DrawModelShapes(ModelMesh model, EditMesh mesh)
	{
		if (!ModelSection("Blend shapes###groupshapes", !mesh.shapes.IsEmpty))
			return;
		let skinned = model.GameObject.GetComponent<SkinnedMeshRenderer>();
		let plays = skinned && skinned.Rig.Model != null;
		ImGui.BeginDisabled(ModelToolActive);
		if (mesh.shapes.IsEmpty)
			ModelNote("A blend shape is this model with some of its corners moved: a smile, a blink, a bulge. Add one and move corners; its slider then mixes it in, and an animation can move the slider.");
		else if (mesh.shape >= 0)
			ModelNote(scope $"Editing {mesh.shapes[mesh.shape].name}: what you move now moves in this blend shape alone.");
		int remove = -1, edit = mesh.shape;
		for (int s < mesh.shapes.Count)
		{
			let shape = mesh.shapes[s];
			ImGui.PushID((int32)s);
			let buttons = 2 * ImGui.GetFrameHeight() * 1.2f + 8;
			let half = (ImGui.GetContentRegionAvail().x - buttons - 4) * 0.5f;
			let name = scope String(shape.name);
			ImGui.SetNextItemWidth(half);
			if (ImGui.InputText("##name", name))
			{
				mesh.NameShape(s, name);
				mModelShapePending = true;
			}
			ImGui.SameLine(0, 4);
			ImGui.BeginDisabled(mModelEditing || plays);
			ImGui.SetNextItemWidth(half);
			if (ImGui.SliderFloat("##weight", ref shape.weight, 0, 1, "%.2f"))
			{
				model.Preview(true);
				mModelShapePending = true;
			}
			ImGui.EndDisabled();
			ModelHint(plays ? "The object plays its blend shapes now: their sliders are in the Inspector, under Skinned Mesh Renderer." : (mModelEditing ? "How much of it the model has. Leave edit mode (Done) to mix the shapes." : "How much of it the model has."));
			ImGui.SameLine(0, 4);
			if (ModelButton("##edit", "\u{f040}", "", buttons * 0.5f - 4, s == mesh.shape))
				edit = s == mesh.shape ? -1 : s;
			ModelTip(s == mesh.shape ? "Back to the model" : scope $"Edit {shape.name}", "", "Shows the model with all of this blend shape, and has every tool change the shape instead of the model.");
			ImGui.SameLine(0, 4);
			if (ModelButton("##remove", "\u{f1f8}", "", buttons * 0.5f - 4))
				remove = s;
			ModelTip(scope $"Delete {shape.name}", "", "The model itself stays as it is.");
			ImGui.PopID();
		}
		let half = (ImGui.GetContentRegionAvail().x - 4) * 0.5f;
		if (ImGui.Button("Add Blend Shape", .(mesh.shape >= 0 ? half : -1, 0)))
		{
			edit = mesh.AddShape("Shape");
			CommitModel(model);
		}
		ModelHint("Adds one that moves nothing yet, and starts editing it.");
		if (mesh.shape >= 0)
		{
			ImGui.SameLine(0, 4);
			ImGui.BeginDisabled(!ModelHasSelection);
			if (ImGui.Button("Put Picked Back", .(half, 0)))
			{
				let verts = scope HashSet<int32>();
				ModelSelectedVerts(mesh, verts);
				for (let v in verts)
					mesh.SetMove(mesh.shape, v, .Zero);
				CommitModel(model);
			}
			ImGui.EndDisabled();
			ModelHint("The picked corners go back to where the model itself has them: this blend shape no longer moves them.");
		}
		if (!mesh.shapes.IsEmpty)
		{
			// Across the first axis edits are mirrored along, or X.
			let axis = mModelSymmetry[0] ? 0 : (mModelSymmetry[1] ? 1 : (mModelSymmetry[2] ? 2 : 0));
			let axisName = "XYZ"[axis];
			ImGui.BeginDisabled(mesh.shape < 0);
			let copy = ImGui.Button("Duplicate", .(half, 0));
			ModelHint(mesh.shape < 0 ? "Edit a blend shape first, with its pencil." : "Adds a copy of the blend shape you are editing, and starts editing that.");
			ImGui.SameLine(0, 4);
			let mirror = ImGui.Button("Mirrored Copy", .(half, 0));
			ModelHint(mesh.shape < 0 ? "Edit a blend shape first, with its pencil." : scope $"Adds one that does the same on the other side of the model's origin along {axisName}, and starts editing it: a right wink from a left one. Tick another axis at Mirror edits to mirror along that.");
			ImGui.EndDisabled();
			if (copy || mirror)
			{
				edit = mesh.CopyShape(mesh.shape, mirror ? axis : -1);
				CommitModel(model);
			}
		}
		if (remove >= 0)
		{
			mesh.RemoveShape(remove);
			CommitModel(model);
		}
		else if (edit != mesh.shape)
			EditModelShape(model, edit);
		// Saved once, when the slider or the name is let go.
		if (mModelShapePending && !ImGui.IsAnyItemActive())
		{
			mModelShapePending = false;
			CommitModel(model);
		}
		if (!mesh.shapes.IsEmpty)
		{
			if (!plays)
			{
				if (ImGui.Button("Make Animatable", .(-1, 0)))
					MakeModelAnimatable(model);
				ModelHint("Has the object play its blend shapes: adds a Skinned Mesh Renderer, whose sliders the Animation window and scripts can move, and an Animator. The model goes into a .glb file for it.");
			}
			else if (ReadModelFile(skinned.model, .. scope .()).IsEmpty)
				ModelNote(scope $"The object plays {skinned.model}. For it to have what you change here, rig it again (Window > Rigging).");
			else
				ModelNote(scope $"The object plays these from {skinned.model}, which is written again whenever you finish changing the model. Key them in the Animation window.");
		}
		ImGui.EndDisabled();
		ImGui.Spacing();
	}

	// ------------------------------------------------------------------ playing them

	/// The bytes of a file, if the modeller wrote it (and nothing has written it since), else none.
	static void ReadModelFile(StringView path, List<uint8> bytes)
	{
		if (path.IsEmpty || !(File.ReadAll(Assets.ResolvePath(path, .. scope .()), bytes) case .Ok) || !GlbWriter.Wrote(bytes))
			bytes.Clear();
	}

	/// Whether an object copied from this one, with an editable model of its own, plays the same file.
	bool CopyPlays(GameObject owner, StringView path)
	{
		for (let model in mScene.FindComponents<ModelMesh>(.. scope .()))
		{
			let skinned = model.GameObject.GetComponent<SkinnedMeshRenderer>();
			if (model.GameObject != owner && skinned && skinned.model == path)
				return true;
		}
		return false;
	}

	/// Whether an object's editable model may be written over a file: the modeller wrote that, and no copy of the object
	/// plays it or is rigged from it.
	/// shortcut: sees the open scene only, so models of one name in two scenes are rigged in one file; look through the
	/// project (AssetDatabase.FindReferences) if that bites.
	bool MayRewrite(GameObject owner, StringView path)
	{
		if (ReadModelFile(path, .. scope .()).IsEmpty || CopyPlays(owner, path) || CopyPlays(owner, Rig.PathsFor(path, scope .(), .. scope .())))
			return false;
		let rigs = AssetDatabase.FindRigs(path, .. scope List<String>());
		defer { ClearAndDeleteItems!(rigs); }
		for (let rig in rigs)
		{
			if (CopyPlays(owner, Rig.ModelsOf(rig, scope .(), .. scope .())))
				return false;
		}
		return true;
	}

	/// The first file named after an object that is free, or that `reuse` says will do.
	static void NameModelFile(GameObject owner, String path, delegate bool(StringView path) reuse = null)
	{
		let name = scope String(owner.Name);
		for (var c in ref name.RawChars)
		{
			if (!c.IsLetterOrDigit && c != '_' && c != '-')
				c = '_';
		}
		path.Set(scope $"Models/{name}.glb");
		for (int n = 2; File.Exists(Assets.ResolvePath(path, .. scope .())) && (reuse == null || !reuse(path)); n++)
			path..Clear().AppendF("Models/{}{}.glb", name, n);
	}

	/// Writes an object's editable model out to be rigged, as it is now. An object rigged before gets it in the same
	/// file, so that its rig goes on with it. False (with why in the Console) when it cannot be written.
	bool WriteModelToRig(ModelMesh model, String path)
	{
		let owner = model.GameObject;
		let skinned = owner.GetComponent<SkinnedMeshRenderer>();
		path.Set(skinned ? (StringView)skinned.model : "");
		// What it plays is its rigged copy, and this the still model that was made from.
		let rigs = AssetDatabase.FindRigs(path, .. scope List<String>());
		defer { ClearAndDeleteItems!(rigs); }
		if (!rigs.IsEmpty)
			Rig.ModelsOf(rigs[0], path..Clear(), scope .());
		if (!MayRewrite(owner, path))
			NameModelFile(owner, path, scope (file) => MayRewrite(owner, file));
		let bytes = scope List<uint8>();
		if (WriteModelFile(model, bytes) && SaveModelFile(path, bytes))
			return true;
		Log.Error(scope $"Could not write {path}.");
		return false;
	}

	static bool SaveModelFile(StringView path, List<uint8> bytes)
	{
		let full = Assets.ResolvePath(path, .. scope .());
		Directory.CreateDirectory(Path.GetDirectoryPath(full, .. scope .())).IgnoreError();
		return File.WriteAll(full, bytes) case .Ok;
	}

	/// The bytes of a model's file as it should be. They are made from the model's text, so that the same model always
	/// gives the same file.
	static bool WriteModelFile(ModelMesh model, List<uint8> bytes)
	{
		let mesh = scope EditMesh();
		return mesh.Read(model.data) && GlbWriter.Write(bytes, mesh, ModelMaterialNames(model, .. scope .()), model.UVScale);
	}

	/// Has a model's object play its blend shapes, from a file written for it.
	void MakeModelAnimatable(ModelMesh model)
	{
		let owner = model.GameObject;
		var skinned = owner.GetComponent<SkinnedMeshRenderer>();
		if (!skinned)
			skinned = owner.AddComponent<SkinnedMeshRenderer>();
		if (!WriteAnimatedModel(model, skinned))
			return;
		if (!owner.GetComponent<Animator>().IsValid)
			owner.AddComponent<Animator>();
		ShowModelEdited(model, model.Edit);
		MarkDirty();
		RefreshPalette();
		Log.Info(scope $"{owner.Name} plays its blend shapes from {skinned.model}. Their sliders are in the Inspector; key them in the Animation window.");
	}

	/// Writes a model to a file of its own and has its object play that.
	bool WriteAnimatedModel(ModelMesh model, SkinnedMeshRenderer skinned)
	{
		let path = NameModelFile(model.GameObject, .. scope .());
		let bytes = scope List<uint8>();
		if (!WriteModelFile(model, bytes) || !SaveModelFile(path, bytes))
		{
			Log.Error(scope $"Could not write {path}.");
			return false;
		}
		skinned.model = path;
		GiveModelMaterials(model, skinned);
		skinned.Refresh();
		return true;
	}

	/// The parts of a model's file keep the materials of its slots. Those without get the Mesh Renderer's.
	static void GiveModelMaterials(ModelMesh model, SkinnedMeshRenderer skinned)
	{
		for (var path in model.materials.Split(';'))
		{
			path.Trim();
			if (!path.IsEmpty)
				SkinnedRig.SetEntry(ref skinned.materials, path, path);
		}
	}

	/// Writes a model's file again, if its object plays one and the model has changed since.
	void UpdateAnimatedModel(ModelMesh model)
	{
		let skinned = model.GameObject.GetComponent<SkinnedMeshRenderer>();
		if (!skinned)
			return;
		let before = ReadModelFile(skinned.model, .. scope .());
		let after = scope List<uint8>();
		if (before.IsEmpty || !WriteModelFile(model, after))
			return;
		if (before.Count == after.Count && Internal.MemCmp(before.Ptr, after.Ptr, after.Count) == 0)
			return;
		// Another object, copied from this one, plays the file as it was: this one gets a file of its own.
		if (CopyPlays(model.GameObject, skinned.model))
		{
			if (WriteAnimatedModel(model, skinned))
				MarkDirty();
			return;
		}
		if (!SaveModelFile(skinned.model, after))
		{
			Log.Error(scope $"Could not write {skinned.model}.");
			return;
		}
		GiveModelMaterials(model, skinned);
		SkinnedModel.Forget(skinned.model);
	}

	/// The same for every model in the scene, after an undo.
	void UpdateAnimatedModels()
	{
		for (let model in mScene.FindComponents<ModelMesh>(.. scope .()))
			UpdateAnimatedModel(model);
	}
}
