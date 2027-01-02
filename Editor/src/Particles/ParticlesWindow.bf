using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// The Particles tab: edits a `.tparticles` effect. Emitters on the left, the picked one's settings, and a preview.
extension EditorApp
{
	bool mShowParticles, mParticlesWereShown, mDockParticles, mParticleFocus, mParticlesFocused, mParticlesDirty;
	ParticleEffect mParticleEffect ~ delete _;
	String mParticlePath = new .() ~ delete _;
	String mParticleRelative = new .() ~ delete _;
	/// The effect's text as saved, as last sent to the scene, and before the step being made (for undo).
	String mParticleSaved = new .() ~ delete _;
	String mParticleLive = new .() ~ delete _;
	String mParticleBaseline = new .() ~ delete _;
	List<String> mParticleUndo = new .() ~ DeleteContainerAndItems!(_);
	List<String> mParticleRedo = new .() ~ DeleteContainerAndItems!(_);
	int mParticleSelected;
	int mParticleRenaming = -1;
	bool mParticleRenameStarted;
	String mParticleRenameText = new .() ~ delete _;
	ParticleSimulation mParticleSim ~ delete _;
	bool mParticlePaused;
	/// Frames until the tab comes to the front again, once the saved layout has settled (--particles).
	int mParticleFocusAfter;
	bool mParticleLoop = true;
	int mParticleSpeed = 2;
	String mParticleNewName = new .() ~ delete _;
	String mParticleNewPreset = new .() ~ delete _;
	bool mParticleAskName;
	ParticleFieldEditor mParticleFields = new .() ~ delete _;

	static readonly StringView[?] sParticlePresets = .("fire", "smoke", "explosion", "sparks", "rain", "snow", "magic", "dust");
	static readonly StringView[?] sParticlePresetNames = .("Fire", "Smoke", "Explosion", "Sparks", "Rain", "Snow", "Magic", "Dust");

	static void ParticlePresetPath(StringView preset, String path) => path.AppendF("{}/Engine/assets/particles/presets/{}.tparticles", Project.Current.EngineRoot, preset);

	void ShowParticlesWindow()
	{
		// Docked only when it opens, so a window the user moved stays put.
		if (!mShowParticles)
			mDockParticles = true;
		mShowParticles = mParticleFocus = true;
	}

	/// Opens an effect (a full path) in the Particles tab, saving the one open before.
	public void OpenParticles(StringView fullPath)
	{
		ShowParticlesWindow();
		if (mParticleEffect != null && fullPath == mParticlePath)
			return;
		let text = scope String();
		let effect = new ParticleEffect();
		if (File.ReadAllText(fullPath, text, true) case .Err || !effect.Read(text))
		{
			Log.Error(scope $"{fullPath} is not a particle effect that can be read.");
			delete effect;
			return;
		}
		// The one open before must not be lost.
		if (mParticleEffect != null && mParticlesDirty && !SaveParticles())
		{
			delete effect;
			return;
		}
		delete mParticleEffect;
		mParticleEffect = effect;
		mParticlePath.Set(fullPath);
		mParticleRelative.Clear();
		Assets.MakeRelative(fullPath, mParticleRelative);
		effect.path.Set(mParticleRelative);
		if (effect.emitters.IsEmpty)
			effect.emitters.Add(new ParticleEmitter());
		ClearAndDeleteItems!(mParticleUndo);
		ClearAndDeleteItems!(mParticleRedo);
		effect.Write(mParticleBaseline..Clear());
		mParticleSaved.Set(mParticleBaseline);
		mParticleLive.Set(mParticleBaseline);
		mParticlesDirty = false;
		mParticleSelected = 0;
		mParticleRenaming = -1;
		mParticlePaused = false;
		mParticleFields.Forget();
		RestartParticles();
	}

	/// Makes a new effect in the Project panel's folder from a preset ("" for a plain one) and opens it.
	public void CreateParticlesAsset(StringView name, StringView preset)
	{
		if (!ValidAssetName(name, "Particle effect"))
			return;
		let path = scope $"{mBrowsePath}/{name}.tparticles";
		if (File.Exists(path))
		{
			Log.Error(scope $"{path} already exists.");
			return;
		}
		let text = scope String();
		if (preset.IsEmpty)
		{
			let effect = scope ParticleEffect();
			effect.emitters.Add(new ParticleEmitter());
			effect.Write(text);
		}
		else if (File.ReadAllText(ParticlePresetPath(preset, .. scope .()), text, true) case .Err)
		{
			Log.Error(scope $"The preset \"{preset}\" is missing from the engine.");
			return;
		}
		// A file of this name deleted while open: what is still held must not stand in for the new one.
		if (path == mParticlePath)
			DeleteAndNullify!(mParticleEffect);
		if (File.WriteAllText(path, text) case .Err)
		{
			Log.Error(scope $"{path} could not be written.");
			return;
		}
		OpenParticles(path);
	}

	public bool SaveParticles()
	{
		if (mParticleEffect == null)
			return true;
		let text = mParticleEffect.Write(.. scope .());
		// Through a second file, so a failed write leaves the old effect whole.
		let temporary = scope $"{mParticlePath}.tmp";
		bool written = File.WriteAllText(temporary, text) case .Ok;
		if (written && File.Move(temporary, mParticlePath) case .Err)
		{
			// Some platforms do not move onto a file that is there.
			File.Delete(mParticlePath).IgnoreError();
			written = File.Move(temporary, mParticlePath) case .Ok;
		}
		if (!written)
		{
			Log.Error(scope $"{mParticlePath} could not be saved.");
			return false;
		}
		mParticleSaved.Set(text);
		mParticlesDirty = false;
		return true;
	}

	/// A new simulation each time: the old one may hold emitters that are gone.
	void RestartParticles()
	{
		delete mParticleSim;
		mParticleSim = new ParticleSimulation();
		mParticleSim.Play(mParticleEffect, 1);
	}

	// ---- undo: the effect's text before each step ----

	void CommitParticleUndo()
	{
		if (ImGui.IsAnyItemActive() || ImGui.IsMouseDown(0))
			return;
		let current = mParticleEffect.Write(.. scope .());
		if (current == mParticleBaseline)
			return;
		mParticleUndo.Add(new String(mParticleBaseline));
		if (mParticleUndo.Count > MaxUndo)
			delete mParticleUndo.PopFront();
		ClearAndDeleteItems!(mParticleRedo);
		mParticleBaseline.Set(current);
	}

	void ParticleUndo(bool redo)
	{
		if (mParticleEffect == null || ImGui.IsMouseDown(0))
			return;
		CommitParticleUndo();
		let from = redo ? mParticleRedo : mParticleUndo;
		if (from.IsEmpty)
			return;
		(redo ? mParticleUndo : mParticleRedo).Add(new String(mParticleBaseline));
		let text = from.PopBack();
		mParticleEffect.Read(text);
		delete text;
		mParticleEffect.Write(mParticleBaseline..Clear());
		mParticleSelected = Math.Min(mParticleSelected, mParticleEffect.emitters.Count - 1);
		mParticleRenaming = -1;
		RestartParticles();
		SendParticles();
	}

	/// Shows a change in the open scene at once, and keeps the unsaved mark right.
	void SendParticles()
	{
		let current = mParticleEffect.Write(.. scope .());
		mParticlesDirty = current != mParticleSaved;
		if (current == mParticleLive)
			return;
		mParticleLive.Set(current);
		ParticleEffect.Changed(mParticleRelative, current);
	}

	/// The keys of the Particles tab. True when the key was its own, so nothing else acts on it.
	bool HandleParticleShortcuts()
	{
		if (!mShowParticles || !mParticlesFocused || mParticleEffect == null || !ImGui.IsKeyDown(ImGui.Key.LeftCtrl))
			return false;
		if (ImGui.IsKeyPressed(ImGui.Key.S))
			SaveParticles();
		else if (ImGui.IsKeyPressed(ImGui.Key.Z, true))
			ParticleUndo(ImGui.IsKeyDown(ImGui.Key.LeftShift));
		else if (ImGui.IsKeyPressed(ImGui.Key.Y, true))
			ParticleUndo(true);
		else
			return false;
		return true;
	}

	// ---- drawing ----

	/// For the Project panel's + menu: a new effect, from a preset.
	void DrawParticlesNewMenu()
	{
		if (!ImGui.BeginMenu("Particle Effect"))
			return;
		for (int i < sParticlePresets.Count)
		{
			if (ImGui.MenuItem(scope String(sParticlePresetNames[i]).CStr()))
				AskNewParticles(sParticlePresets[i], sParticlePresetNames[i]);
		}
		if (ImGui.MenuItem("Empty"))
			AskNewParticles("", "Particles");
		ImGui.EndMenu();
	}

	void AskNewParticles(StringView preset, StringView name)
	{
		mParticleNewPreset.Set(preset);
		// The first name that is free.
		mParticleNewName.Set(name);
		for (int i = 2; File.Exists(scope $"{mBrowsePath}/{mParticleNewName}.tparticles"); i++)
			mParticleNewName..Clear().AppendF("{}{}", name, i);
		ShowParticlesWindow();
		mParticleAskName = true;
	}

	void DrawParticlesNamePopup()
	{
		if (mParticleAskName)
		{
			mParticleAskName = false;
			ImGui.OpenPopup("New Particle Effect");
		}
		if (!ImGui.BeginPopupModal("New Particle Effect", null, ImGui.WindowFlags.AlwaysAutoResize))
			return;
		ImGui.Text("Name of the new effect:");
		if (ImGui.IsWindowAppearing())
			ImGui.SetKeyboardFocusHere();
		ImGui.SetNextItemWidth(260);
		var create = ImGui.InputText("##name", mParticleNewName, ImGui.InputFlags.EnterReturnsTrue | ImGui.InputFlags.AutoSelectAll);
		create |= ImGui.Button("Create", .(120, 0));
		if (create)
		{
			ImGui.CloseCurrentPopup();
			CreateParticlesAsset(mParticleNewName, mParticleNewPreset);
		}
		ImGui.SameLine();
		if (ImGui.Button("Cancel", .(120, 0)) || ImGui.IsKeyPressed(ImGui.Key.Escape))
			ImGui.CloseCurrentPopup();
		ImGui.EndPopup();
	}

	void DrawParticlesWindow()
	{
		if (mParticleFocusAfter > 0 && --mParticleFocusAfter == 0)
			mParticleFocus = true;
		mParticlesFocused = false;
		// Closing the tab saves, as the Sequencer does, whichever way it was closed.
		if (mParticlesWereShown && !mShowParticles && mParticlesDirty)
			SaveParticles();
		mParticlesWereShown = mShowParticles;
		if (!mShowParticles)
			return;
		if (mDockParticles && mAssetCenterDock != 0)
		{
			ImGui.SetNextWindowDockID(mAssetCenterDock);
			mDockParticles = false;
		}
		if (mParticleFocus)
		{
			ImGui.SetNextWindowFocus();
			mParticleFocus = false;
		}
		let visible = ImGui.Begin("Particles", &mShowParticles, mParticlesDirty ? ImGui.WindowFlags.UnsavedDocument : 0);
		if (visible)
		{
			// 1: its child windows count too.
			mParticlesFocused = ImGui.IsWindowFocused(1);
			if (mParticleEffect == null)
				DrawParticlesEmpty();
			else
				DrawParticlesEditor();
			DrawParticlesNamePopup();
		}
		ImGui.End();
		if (mParticleEffect != null)
		{
			SendParticles();
			CommitParticleUndo();
		}
	}

	void DrawParticlesEmpty()
	{
		ImGui.TextWrapped("Pick what you want to make. It starts playing at once, and you can change anything about it.");
		ImGui.Spacing();
		let right = ImGui.GetCursorScreenPos().x + ImGui.GetContentRegionAvail().x;
		for (int i <= sParticlePresets.Count)
		{
			let name = i < sParticlePresets.Count ? sParticlePresetNames[i] : "Empty";
			if (ImGui.Button(scope String(name).CStr(), .(130, 60)))
				AskNewParticles(i < sParticlePresets.Count ? sParticlePresets[i] : "", i < sParticlePresets.Count ? name : "Particles");
			if (i < sParticlePresets.Count && ImGui.GetItemRectMax().x + 140 < right)
				ImGui.SameLine();
		}
	}

	void DrawParticlesEditor()
	{
		DrawParticlesToolbar();
		ImGui.Separator();
		if (ImGui.BeginChild("emitters", .(200, 0), ImGui.ChildBorders))
			DrawParticleEmitterList();
		ImGui.EndChild();
		ImGui.SameLine();
		let avail = ImGui.GetContentRegionAvail();
		// Beside the settings when there is room, above them otherwise.
		let beside = avail.x > 640;
		if (!beside)
		{
			ImGui.BeginGroup();
			DrawParticlesPreview(.(avail.x, Math.Min(220, avail.y * 0.4f)));
		}
		if (ImGui.BeginChild("settings", .(beside ? Math.Clamp(avail.x * 0.5f, 340, 520) : avail.x, 0), ImGui.ChildBorders))
		{
			// Picked again here: the list may have just removed emitters.
			mParticleSelected = Math.Clamp(mParticleSelected, 0, mParticleEffect.emitters.Count - 1);
			mParticleFields.Draw(this, mParticleEffect, mParticleSelected);
		}
		ImGui.EndChild();
		if (beside)
		{
			ImGui.SameLine();
			let rest = ImGui.GetContentRegionAvail();
			DrawParticlesPreview(.(rest.x, rest.y));
		}
		else
			ImGui.EndGroup();

		float[?] speeds = .(0.25f, 0.5f, 1);
		mParticleSim.Update(null, Matrix4.Identity, mParticlePaused ? 0 : Math.Min(Time.UnscaledDeltaTime, 0.1f) * speeds[mParticleSpeed]);
		if (mParticleLoop && mParticleSim.Finished && mParticleSim.Time > 0.1f)
			RestartParticles();
	}

	static void ParticleTip(char8* tip)
	{
		if (ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip))
			ImGui.SetTooltip(tip);
	}

	void DrawParticlesToolbar()
	{
		if (ImGui.Button(mParticlePaused ? Icons.Play : Icons.Pause, .(34, 0)))
			mParticlePaused = !mParticlePaused;
		ParticleTip(mParticlePaused ? "Play" : "Pause");
		ImGui.SameLine();
		if (ImGui.Button("Restart"))
		{
			mParticlePaused = false;
			RestartParticles();
		}
		ImGui.SameLine();
		char8*[?] speeds = .("0.25x", "0.5x", "1x");
		ImGui.SetNextItemWidth(80);
		if (ImGui.BeginCombo("##speed", speeds[mParticleSpeed]))
		{
			for (int i < speeds.Count)
			{
				if (ImGui.Selectable(speeds[i], i == mParticleSpeed))
					mParticleSpeed = i;
			}
			ImGui.EndCombo();
		}
		ParticleTip("Playing speed of the preview");
		ImGui.SameLine();
		ImGui.Checkbox("Loop preview", ref mParticleLoop);
		ParticleTip("Start the preview again when the effect is over.");
		ImGui.SameLine(0, 12);
		ImGui.Text(scope String()..AppendF("{0:0.0} s   {1} particles", mParticleSim.Time, mParticleSim.AliveCount));
		ImGui.SameLine(0, 16);
		ImGui.BeginDisabled(!mParticlesDirty);
		if (ImGui.Button("Save"))
			SaveParticles();
		ImGui.EndDisabled();
		ParticleTip("Ctrl+S");
		ImGui.SameLine();
		ImGui.BeginDisabled(mParticleUndo.IsEmpty);
		if (ImGui.Button("Undo"))
			ParticleUndo(false);
		ImGui.EndDisabled();
		ParticleTip("Ctrl+Z");
		ImGui.SameLine();
		ImGui.BeginDisabled(mParticleRedo.IsEmpty);
		if (ImGui.Button("Redo"))
			ParticleUndo(true);
		ImGui.EndDisabled();
		ParticleTip("Ctrl+Y");
		ImGui.SameLine(0, 16);
		ImGui.TextDisabled(scope String(Path.GetFileName(mParticleRelative, .. scope .())).CStr());
	}

	// ---- emitters ----

	/// Gives an emitter about to be added (or renamed) a name none of the others has.
	void UniqueEmitterName(ParticleEmitter emitter, String name)
	{
		let wanted = scope String(name)..Trim();
		if (wanted.IsEmpty)
			wanted.Set("Particles");
		name.Set(wanted);
		for (int i = 2; ; i++)
		{
			let other = mParticleEffect.Find(name);
			if (other == null || other == emitter)
				return;
			name..Clear().AppendF("{} {}", wanted, i);
		}
	}

	static ParticleEmitter CopyEmitter(ParticleEmitter from)
	{
		let text = scope String();
		from.Visit(scope ParticleFieldWriter(text));
		let reader = scope ParticleFieldReader();
		for (var line in text.Split('\n', .RemoveEmptyEntries))
			reader.Add(line..Trim());
		let copy = new ParticleEmitter();
		copy.Visit(reader);
		copy.enabled = from.enabled;
		copy.name.Set(from.name);
		return copy;
	}

	/// Adds copies of a preset's emitters, keeping what started what among them.
	void AddPresetEmitters(StringView preset)
	{
		let text = scope String();
		let source = scope ParticleEffect();
		if (File.ReadAllText(ParticlePresetPath(preset, .. scope .()), text, true) case .Err || !source.Read(text))
		{
			Log.Error(scope $"The preset \"{preset}\" is missing from the engine.");
			return;
		}
		let added = scope List<ParticleEmitter>();
		for (let emitter in source.emitters)
		{
			if (mParticleEffect.emitters.Count >= ParticleEffect.MaxEmitters)
				break;
			let copy = CopyEmitter(emitter);
			UniqueEmitterName(copy, copy.name);
			mParticleEffect.emitters.Add(copy);
			added.Add(copy);
		}
		// From the preset's own names, in one pass, so a new name is never renamed again.
		for (let copy in added)
		{
			for (int i < added.Count)
			{
				if (copy.triggerEmitter == source.emitters[i].name)
				{
					copy.triggerEmitter.Set(added[i].name);
					break;
				}
			}
		}
		if (!added.IsEmpty)
			mParticleSelected = mParticleEffect.emitters.IndexOf(added[0]);
		RestartParticles();
	}

	void DuplicateEmitter(int index)
	{
		if (mParticleEffect.emitters.Count >= ParticleEffect.MaxEmitters)
			return;
		let copy = CopyEmitter(mParticleEffect.emitters[index]);
		UniqueEmitterName(copy, copy.name);
		mParticleEffect.emitters.Insert(index + 1, copy);
		mParticleSelected = index + 1;
		RestartParticles();
	}

	void DeleteEmitter(int index)
	{
		if (mParticleEffect.emitters.Count <= 1)
			return;
		let gone = mParticleEffect.emitters[index];
		mParticleEffect.emitters.RemoveAt(index);
		for (let emitter in mParticleEffect.emitters)
		{
			if (emitter.triggerEmitter == gone.name)
				emitter.triggerEmitter.Clear();
		}
		delete gone;
		if (mParticleSelected > index || mParticleSelected >= mParticleEffect.emitters.Count)
			mParticleSelected--;
		mParticleRenaming = -1;
		RestartParticles();
	}

	void StartEmitterRename(int index)
	{
		mParticleRenaming = index;
		mParticleRenameStarted = true;
		mParticleRenameText.Set(mParticleEffect.emitters[index].name);
	}

	void FinishEmitterRename()
	{
		let emitter = mParticleEffect.emitters[mParticleRenaming];
		mParticleRenaming = -1;
		UniqueEmitterName(emitter, mParticleRenameText);
		for (let other in mParticleEffect.emitters)
		{
			if (other.triggerEmitter == emitter.name)
				other.triggerEmitter.Set(mParticleRenameText);
		}
		emitter.name.Set(mParticleRenameText);
	}

	void DrawParticleEmitterList()
	{
		let emitters = mParticleEffect.emitters;
		let full = emitters.Count >= ParticleEffect.MaxEmitters;
		ImGui.BeginDisabled(full);
		if (ImGui.Button("+ Add"))
			ImGui.OpenPopup("addEmitter");
		ImGui.EndDisabled();
		ParticleTip("Add another kind of particle: smoke over a fire, say.");
		if (ImGui.BeginPopup("addEmitter"))
		{
			if (ImGui.Selectable("Empty"))
			{
				let emitter = new ParticleEmitter();
				UniqueEmitterName(emitter, emitter.name);
				emitters.Add(emitter);
				mParticleSelected = emitters.Count - 1;
				RestartParticles();
			}
			ImGui.SeparatorText("Copied from");
			for (int i < sParticlePresets.Count)
			{
				if (ImGui.Selectable(scope String(sParticlePresetNames[i]).CStr()))
					AddPresetEmitters(sParticlePresets[i]);
			}
			ImGui.EndPopup();
		}
		ImGui.SameLine();
		ImGui.BeginDisabled(full);
		if (ImGui.Button("Duplicate"))
			DuplicateEmitter(mParticleSelected);
		ImGui.EndDisabled();
		ImGui.SameLine();
		ImGui.BeginDisabled(emitters.Count <= 1);
		if (ImGui.Button("Delete"))
			DeleteEmitter(mParticleSelected);
		ImGui.EndDisabled();
		ImGui.Separator();

		int remove = -1, duplicate = -1, moveFrom = -1, moveTo = -1;
		for (int i < emitters.Count)
		{
			let emitter = emitters[i];
			ImGui.PushID((int32)i);
			ImGui.Checkbox("##on", ref emitter.enabled);
			ParticleTip("Switch this emitter on or off.");
			ImGui.SameLine();
			if (mParticleRenaming == i)
			{
				let first = mParticleRenameStarted;
				mParticleRenameStarted = false;
				if (first)
					ImGui.SetKeyboardFocusHere();
				ImGui.SetNextItemWidth(-1);
				let entered = ImGui.InputText("##name", mParticleRenameText, ImGui.InputFlags.EnterReturnsTrue | ImGui.InputFlags.AutoSelectAll);
				if (ImGui.IsKeyPressed(ImGui.Key.Escape))
					mParticleRenaming = -1;
				else if (entered || (!first && ImGui.IsItemDeactivated()))
					FinishEmitterRename();
			}
			else
			{
				if (ImGui.Selectable(scope $"{emitter.name}##row", i == mParticleSelected, ImGui.SelectableFlags.AllowDoubleClick))
				{
					mParticleSelected = i;
					if (ImGui.IsMouseDoubleClicked(0))
						StartEmitterRename(i);
				}
				if (ImGui.BeginDragDropSource())
				{
					int32 index = (int32)i;
					ImGui.SetDragDropPayload("PEMITTER", &index, sizeof(int32));
					ImGui.Text(emitter.name);
					ImGui.EndDragDropSource();
				}
				if (ImGui.BeginDragDropTarget())
				{
					let payload = ImGui.AcceptDragDropPayload("PEMITTER");
					if (payload != null)
					{
						moveFrom = *(int32*)payload.data;
						moveTo = i;
					}
					ImGui.EndDragDropTarget();
				}
				if (ImGui.BeginPopupContextItem("menu"))
				{
					mParticleSelected = i;
					if (ImGui.MenuItem("Rename", "F2"))
						StartEmitterRename(i);
					if (ImGui.MenuItem("Duplicate", null, false, !full))
						duplicate = i;
					if (ImGui.MenuItem("Delete", null, false, emitters.Count > 1))
						remove = i;
					ImGui.EndPopup();
				}
			}
			ImGui.PopID();
		}
		if (mParticleRenaming < 0 && ImGui.IsWindowFocused() && (ImGui.tn_imgui_capture_flags() & 4) == 0)
		{
			if (ImGui.IsKeyPressed(ImGui.Key.F2))
				StartEmitterRename(mParticleSelected);
			if (ImGui.IsKeyPressed(ImGui.Key.Delete))
				remove = mParticleSelected;
		}
		if (duplicate >= 0)
			DuplicateEmitter(duplicate);
		else if (remove >= 0)
			DeleteEmitter(remove);
		else if (moveFrom >= 0 && moveFrom < emitters.Count && moveFrom != moveTo)
		{
			let moved = emitters[moveFrom];
			emitters.RemoveAt(moveFrom);
			emitters.Insert(moveTo, moved);
			mParticleSelected = moveTo;
			RestartParticles();
		}
	}
}
