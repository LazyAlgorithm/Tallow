using System;
using System.Collections;
using System.IO;
using Tallow;
using Bgfx;

namespace Tallow.Editor;

/// The Inspector panel.
extension EditorApp
{
	/// Starts a row: its name, then the cursor where its value goes. With resettable, right-clicking the name offers
	/// Reset; true on the frame it is chosen.
	/// changedFrom: what the value differs from ("the prefab"): the name is marked, with a button that sets mResetChanged.
	bool BeginProperty(char8* label, bool resettable = false, StringView changedFrom = default)
	{
		ImGui.TableNextRow();
		ImGui.TableNextColumn();
		ImGui.AlignTextToFramePadding();
		mResetChanged = !changedFrom.IsEmpty && DrawChangedMark(changedFrom);
		if (changedFrom.IsEmpty)
			ImGui.Text(StringView(label));
		else
			ImGui.TextColored(EditorTheme.Info, label);
		let reset = resettable && DrawResetMenu();
		ImGui.TableNextColumn();
		ImGui.SetNextItemWidth(-1);
		return reset;
	}

	bool mResetChanged;

	/// The button before the name of a value that was changed. True when it is pressed.
	bool DrawChangedMark(StringView from)
	{
		let pressed = ImGui.SmallButton(Icons.Undo);
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip(scope $"Changed from {from}. Click to put it back.");
		ImGui.SameLine(0, 4);
		return pressed;
	}

	/// A colour that Day / Night's Auto Colours sets while it is on; picking one by hand turns that off.
	bool DrawDayColor(SceneEnvironment env, char8* label, char8* id, ref Color value, Color standard)
	{
		let automatic = env.dayNight && env.autoColors;
		BeginSetting(label, ref value, automatic ? value : standard);
		let edited = ImGui.ColorEdit3(id, ref value);
		if (automatic && ImGui.IsItemHovered())
			ImGui.SetTooltip("Set by Day / Night's Auto Colours. Picking a colour here turns Auto Colours off.");
		if (automatic && edited)
			env.autoColors = false;
		return edited;
	}

	// What a new scene has, for resetting one of the Scene Settings, and whether one was this frame.
	SceneEnvironment mDefaultEnvironment = new .() ~ delete _;
	bool mSettingReset;

	/// A row of the Scene Settings. Its name is marked when it is not a new scene's; the mark's button, or a right-click on
	/// the name, puts it back.
	void BeginSetting<T>(char8* label, ref T value, T standard) where T : struct
	{
		ImGui.PushID(&value);
		var standard;
		let changed = Internal.MemCmp(&value, &standard, sizeof(T)) != 0;
		if (BeginProperty(label, true, changed ? "a new scene's" : "") | mResetChanged)
		{
			value = standard;
			mSettingReset = true;
		}
		ImGui.PopID();
	}

	void BeginSetting(char8* label, String value)
	{
		ImGui.PushID(Internal.UnsafeCastToPtr(value));
		if (BeginProperty(label, true, value.IsEmpty ? "" : "a new scene's") | mResetChanged)
		{
			value.Clear();
			mSettingReset = true;
		}
		ImGui.PopID();
	}

	/// The right-click menu of the item just drawn (a field's name). True when Reset is chosen.
	bool DrawResetMenu()
	{
		if (!ImGui.BeginPopupContextItem("ResetField"))
			return false;
		let reset = ImGui.MenuItem("Reset");
		ImGui.EndPopup();
		return reset;
	}

	/// The field whose Reset was chosen in DrawFieldList; the component section that drew the list resets it.
	String mResetField = new .() ~ delete _;

	/// A component's fields: the ordinary ones, then any marked [Advanced] under a foldout that starts closed.
	bool DrawFieldList(List<FieldRef> fields, StringView id)
	{
		bool changed = false, anyAdvanced = false;
		if (fields.Count > 0 && BeginPropertyTable(scope String(id)))
		{
			for (let field in fields)
			{
				if (field.advanced)
					anyAdvanced |= !field.hidden;
				else if (!field.hidden)
					changed |= DrawField(field);
			}
			ImGui.EndTable();
		}
		if (anyAdvanced && ImGui.TreeNode(scope $"Advanced###{id}advanced"))
		{
			if (BeginPropertyTable(scope $"{id}advancedtable"))
			{
				for (let field in fields)
				{
					if (field.advanced && !field.hidden)
						changed |= DrawField(field);
				}
				ImGui.EndTable();
			}
			ImGui.TreePop();
		}
		return changed;
	}

	bool BeginPropertyTable(char8* id)
	{
		if (!ImGui.BeginTable(id, 2, ImGui.TableFlags.SizingStretchProp))
			return false;
		ImGui.TableSetupColumn("name", ImGui.ColumnFlags.WidthStretch, 0.38f);
		ImGui.TableSetupColumn("value", ImGui.ColumnFlags.WidthStretch, 0.62f);
		return true;
	}

	/// Turns "moveSpeed" into "Move Speed" for display.
	/// A field's name as the Inspector shows it, as Unity does: a leading "_", "m_" or "k" before a capital is
	/// dropped, other underscores become spaces, words split before capitals (an acronym stays together: "HTTPServer"
	/// is "HTTP Server") and before numbers, and each word starts with a capital. "_testParam" is "Test Param".
	public static void NiceName(StringView name, String outText)
	{
		var name;
		if (name.StartsWith("m_"))
			name = name.Substring(2);
		else if (name.Length > 1 && name[0] == 'k' && name[1].IsUpper)
			name = name.Substring(1);
		while (name.StartsWith('_'))
			name = name.Substring(1);
		let start = outText.Length;
		bool wordStart = true;
		for (int i < name.Length)
		{
			let c = name[i];
			if (c == '_')
			{
				wordStart = true;
				continue;
			}
			if (i > 0 && !wordStart)
			{
				let previous = name[i - 1];
				let next = (i + 1 < name.Length) ? name[i + 1] : '\0';
				// lower -> Upper, a digit after a letter, a letter after a digit, or the last capital of an acronym
				// before a lower-case letter.
				if ((c.IsUpper && (previous.IsLower || previous.IsDigit)) || (c.IsDigit && previous.IsLetter) ||
					(c.IsLetter && previous.IsDigit) || (c.IsUpper && previous.IsUpper && next.IsLower))
					wordStart = true;
			}
			if (wordStart && outText.Length > start)
				outText.Append(' ');
			outText.Append(wordStart ? c.ToUpper : c);
			wordStart = false;
		}
		// A name of underscores alone.
		if (outText.Length == start)
			outText.Append(name);
	}

	// The object the Inspector is locked to (0: it follows the selection), and its name when locked, so that opening
	// another scene, whose object may have the same id, unlocks it.
	uint32 mInspectorLock;
	String mInspectorLockName = new .() ~ delete _;

	/// The object the Inspector shows: the one it is locked to, while it still exists, else the selection.
	GameObject InspectedObject
	{
		get
		{
			if (mInspectorLock == 0)
				return Selected;
			let locked = mScene.FindById(mInspectorLock);
			if (locked == null || locked.Name != mInspectorLockName)
			{
				mInspectorLock = 0;
				return Selected;
			}
			return locked;
		}
	}

	/// The lock button beside an object's name: locked, the Inspector keeps showing it whatever is selected, so things
	/// can be dragged into its fields from the Hierarchy, the Scene view and the Project panel.
	void DrawInspectorLock(GameObject gameObject)
	{
		let locked = mInspectorLock == gameObject.Id;
		if (locked)
			ImGui.PushStyleColor(ImGui.Col.Button, EditorTheme.Accent);
		if (ImGui.Button(locked ? "\u{f023}##inspectorlock" : "\u{f09c}##inspectorlock", .(ImGui.GetFrameHeight(), 0)))
		{
			mInspectorLock = locked ? 0 : gameObject.Id;
			mInspectorLockName.Set(gameObject.Name);
		}
		if (locked)
			ImGui.PopStyleColor();
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip(locked ? "Locked: the Inspector stays on this object whatever is selected. Click to follow the selection again." : "Lock the Inspector to this object, to drag other objects and assets into its fields.");
	}

	void DrawInspector()
	{
		if (ImGui.Begin("Inspector"))
		{
			// Where this panel is docked is where the Model window opens.
			let inspectorDock = ImGui.GetWindowDockID();
			if (inspectorDock != 0)
				mInspectorDock = inspectorDock;
			let selected = InspectedObject;
			let locked = mInspectorLock != 0;
			// Selecting another object takes the Inspector back from an asset clicked in the Project panel.
			if (!locked && mSelectedId != mInspectedObject)
			{
				mInspectedObject = mSelectedId;
				if (mSelectedId != 0)
					mInspectAsset = false;
			}
			if (!locked && mInspectAsset && mSelectedAsset.EndsWith(".tmat"))
			{
				let relative = scope String();
				Assets.MakeRelative(mSelectedAsset, relative);
				let name = scope String();
				Path.GetFileNameWithoutExtension(mSelectedAsset, name);
				ImGui.Text(scope $"{name}  (Material)");
				ImGui.TextDisabled(relative.CStr());
				DrawMaterialInspector(relative);
			}
			else if (!locked && mInspectAsset && mSelectedAsset.EndsWith(".tdata"))
				DrawDataAssetInspector(mSelectedAsset);
			else if (!locked && mInspectAsset && mSelectedAsset.EndsWith(".tasmdef"))
				DrawAssemblyDefinitionInspector(mSelectedAsset);
			else if (!locked && mInspectAsset && Assets.IsConvertedModel(mSelectedAsset))
				DrawModelImportInspector(mSelectedAsset);
			else if (!locked && mInspectAsset && TextureImportSettings.IsPicture(mSelectedAsset))
				DrawTextureImportInspector(mSelectedAsset);
			else if (selected == null)
				DrawSceneSettings();
			else
			{
				DrawObjectInspector(selected);
				// The material its Mesh Renderer uses, under the components, as in Unity.
				let renderer = selected.GetComponent<MeshRenderer>();
				if (renderer && !renderer.material.IsEmpty)
				{
					let name = scope String();
					Path.GetFileNameWithoutExtension(renderer.material, name);
					ImGui.Dummy(.(0, 6));
					if (ImGui.CollapsingHeader(scope $"{name}  (Material)###materialheader" .CStr(), ImGui.TreeFlags.DefaultOpen))
						DrawMaterialInspector(renderer.material);
				}
				DrawInspectorScriptDrop(selected);
			}
		}
		ImGui.End();
	}

	void DrawSceneSettings()
	{
		ImGui.TextDisabled("Scene Settings (right-click a name to reset it)");
		ImGui.Separator();
		let env = mScene.Environment;
		bool changed = false;
		if (ImGui.CollapsingHeader("Lighting", ImGui.TreeFlags.DefaultOpen) && BeginPropertyTable("lighting"))
		{
			changed |= DrawDayColor(env, "Ambient Sky", "##as", ref env.ambientSky, mDefaultEnvironment.ambientSky);
			changed |= DrawDayColor(env, "Ambient Ground", "##ag", ref env.ambientGround, mDefaultEnvironment.ambientGround);
			BeginSetting("Ambient Intensity", ref env.ambientIntensity, mDefaultEnvironment.ambientIntensity);
			changed |= ImGui.SliderFloat("##ai", ref env.ambientIntensity, 0, 2);
			BeginSetting("Ambient From Surroundings", ref env.ambientFromSurroundings, mDefaultEnvironment.ambientFromSurroundings);
			changed |= ImGui.Checkbox("##afs", ref env.ambientFromSurroundings);
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip("Light from all around: the sky, and inside a Reflection Probe's box the room it saw,\ninstead of the Ambient Sky and Ground colours. Ambient Intensity still scales it.");
			BeginSetting("Exposure", ref env.exposure, mDefaultEnvironment.exposure);
			changed |= ImGui.SliderFloat("##ex", ref env.exposure, 0.1f, 4);
			BeginSetting("Bloom", ref env.bloom, mDefaultEnvironment.bloom);
			changed |= ImGui.SliderFloat("##bl", ref env.bloom, 0, 2);
			BeginSetting("Bloom Threshold", ref env.bloomThreshold, mDefaultEnvironment.bloomThreshold);
			changed |= ImGui.SliderFloat("##bt", ref env.bloomThreshold, 0, 4);
			BeginSetting("Shadow Distance", ref env.shadowDistance, mDefaultEnvironment.shadowDistance);
			changed |= ImGui.DragFloat("##sd", ref env.shadowDistance, 1, 10, 1000);
			BeginSetting("Reflections", ref env.reflectionIntensity, mDefaultEnvironment.reflectionIntensity);
			changed |= ImGui.SliderFloat("##ri", ref env.reflectionIntensity, 0, 2);
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip("How strongly surfaces mirror the sky and the reflection probes.\nPut a Reflection Probe in each room so that indoors does not mirror the sky.");
			ImGui.EndTable();
		}
		if (ImGui.CollapsingHeader("Sky and Fog", ImGui.TreeFlags.DefaultOpen) && BeginPropertyTable("sky"))
		{
			BeginSetting("Sky", ref env.skyMode, mDefaultEnvironment.skyMode);
			StringView[3] skyModes = .("Gradient", "Physical", "Custom");
			if (ImGui.BeginCombo("##skymode", scope String(skyModes[Math.Clamp((int)env.skyMode, 0, 2)]).CStr()))
			{
				for (int32 i < 3)
				{
					if (ImGui.Selectable(scope String(skyModes[i]).CStr(), (int32)env.skyMode == i))
					{
						env.skyMode = (SkyMode)i;
						changed = true;
					}
				}
				ImGui.EndCombo();
			}
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip("Gradient: three colours you pick (older scenes).\nPhysical: the air lit by the sun: blue by day, red at sunset, stars and the moon at night.\nCustom: a skybox picture: a 2:1 panorama (.hdr, .exr, .png, .jpg), a cubemap (.ktx, .dds) or a folder of six faces. Drop one on the Scene view or the Hierarchy.");
			if (env.skyMode == .Gradient)
			{
				BeginProperty("");
				if (ImGui.Button("Switch to Physical Sky"))
				{
					env.skyMode = .Physical;
					changed = true;
				}
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("A sky that follows the sun. Turn on Day / Night to move the sun with a clock.");
				BeginSetting("Zenith", ref env.skyZenith, mDefaultEnvironment.skyZenith);
				changed |= ImGui.ColorEdit3("##sz", ref env.skyZenith);
				BeginSetting("Horizon", ref env.skyHorizon, mDefaultEnvironment.skyHorizon);
				changed |= ImGui.ColorEdit3("##sh", ref env.skyHorizon);
				BeginSetting("Ground", ref env.skyGround, mDefaultEnvironment.skyGround);
				changed |= ImGui.ColorEdit3("##sg", ref env.skyGround);
			}
			else
			{
				if (env.skyMode == .Custom)
				{
					BeginSetting("Skybox", env.skybox);
					if (DrawAssetPicker(env.skybox, "skybox"))
					{
						Skybox.MarkMeta(env.skybox);
						changed = true;
					}
					if (ImGui.IsItemHovered())
						ImGui.SetTooltip("A 2:1 panorama (.hdr, .exr, .png, .jpg), a cubemap (.ktx, .dds), or a folder of six faces named px/nx/py/ny/pz/nz or right/left/up/down/front/back. Without one, the physical sky is drawn.");
					BeginSetting("Rotation", ref env.skyboxRotation, mDefaultEnvironment.skyboxRotation);
					changed |= ImGui.SliderFloat("##sbr", ref env.skyboxRotation, 0, 360, "%.0f deg");
					if (ImGui.IsItemHovered())
						ImGui.SetTooltip("Turns the skybox round the vertical axis (clockwise seen from above).");
					BeginSetting("Exposure", ref env.skyboxExposure, mDefaultEnvironment.skyboxExposure);
					changed |= ImGui.SliderFloat("##sbe", ref env.skyboxExposure, -8, 8, "%.2f EV");
					if (ImGui.IsItemHovered())
						ImGui.SetTooltip("Brightness in stops: +1 twice as bright, -1 half.");
					BeginSetting("Tint", ref env.skyboxTint, mDefaultEnvironment.skyboxTint);
					changed |= ImGui.ColorEdit3("##sbt", ref env.skyboxTint);
					BeginSetting("Night Skybox", env.nightSkybox);
					ImGui.PushID("nightSkybox");
					if (DrawAssetPicker(env.nightSkybox, "skybox"))
					{
						if (!env.nightSkybox.IsEmpty)
							Skybox.MarkMeta(env.nightSkybox);
						changed = true;
					}
					let nightHovered = ImGui.IsItemHovered();
					ImGui.PopID();
					if (nightHovered)
						ImGui.SetTooltip("With Day / Night on: a skybox for the night, faded in from sunset until the sun is 8 degrees below the horizon (same rotation, exposure and tint). Without one, the day skybox just darkens. With Day / Night on, the skybox follows the sun: dimmer and redder at sunset.");
					BeginSetting("Physical Sky Under", ref env.skyboxBlend, mDefaultEnvironment.skyboxBlend);
					changed |= ImGui.SliderFloat("##sbb", ref env.skyboxBlend, 0, 1);
					if (ImGui.IsItemHovered())
						ImGui.SetTooltip("0: the skybox replaces the physical sky. Above 0: the physical sky (with its sun, moon and stars) is drawn under the skybox and added to it, so a skybox of clouds on black works.");
				}
				BeginSetting("Sky Brightness", ref env.skyBrightness, mDefaultEnvironment.skyBrightness);
				changed |= ImGui.SliderFloat("##skb", ref env.skyBrightness, 0, 4);
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("How bright the sky is next to the sun light (1: as the air makes it).");
				BeginSetting("Haze", ref env.turbidity, mDefaultEnvironment.turbidity);
				changed |= ImGui.SliderFloat("##tb", ref env.turbidity, 1, 10);
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("How hazy the air is (turbidity). 2.5 is a clear day; higher is whiter, with a wider glow round the sun.");
				BeginSetting("Sun Size", ref env.sunDiscSize, mDefaultEnvironment.sunDiscSize);
				changed |= ImGui.SliderFloat("##sds", ref env.sunDiscSize, 0, 5, "%.2f deg");
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("How wide the sun's disc looks (the real sun: 0.53 degrees).");
				BeginSetting("Moon Size", ref env.moonSize, mDefaultEnvironment.moonSize);
				changed |= ImGui.SliderFloat("##ms", ref env.moonSize, 0, 10, "%.2f deg");
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("How wide the moon looks (the real moon: 0.52 degrees). 0: no moon. Shown with Day / Night on.");
				BeginSetting("Stars", ref env.starBrightness, mDefaultEnvironment.starBrightness);
				changed |= ImGui.SliderFloat("##stb", ref env.starBrightness, 0, 4);
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("How bright the stars are at night. 0: no stars.");
			}
			changed |= DrawDayColor(env, "Fog Color", "##fc", ref env.fogColor, mDefaultEnvironment.fogColor);
			BeginSetting("Fog Density", ref env.fogDensity, mDefaultEnvironment.fogDensity);
			changed |= ImGui.DragFloat("##fd", ref env.fogDensity, 0.0002f, 0, 0.2f, "%.4f");
			if (env.volumetricFog && ImGui.IsItemHovered())
				ImGui.SetTooltip("Not used while Volumetric Fog is on: its fog replaces the distance fog.");
			ImGui.EndTable();
		}
		changed |= DrawVolumetricFogSettings(env);
		changed |= DrawCloudSettings(env);
		changed |= DrawDayNightSettings(env);
		changed |= DrawScreenEffectsSettings(env);
		changed |= DrawStreamingSettings(env);
		if (mSettingReset)
		{
			mSettingReset = false;
			changed = true;
			DayNight.Apply(mScene);
			PostProcess.ForgetLookups();
		}
		if (changed)
			MarkDirty();
		ImGui.Spacing();
		ImGui.TextDisabled("Select an object to edit its components.");
	}

	void DrawObjectInspector(GameObject gameObject)
	{
		DrawObjectHeader(gameObject);
		if (gameObject.IsFolder)
		{
			DrawFolderInspector(gameObject);
			return;
		}
		UpdatePrefabChanges(gameObject);
		DrawObjectConfig(gameObject);
		DrawTransformSection(gameObject.Transform);

		// What the components' menus asked for is done after they are all drawn.
		Component remove = null;
		int move = 0;
		int moveIndex = -1;
		List<FieldRef> fields = scope .();
		for (int index = 0; index < gameObject.Components.Count; index++)
		{
			let component = gameObject.Components[index];
			ImGui.PushID(Internal.UnsafeCastToPtr(component));
			switch (DrawComponentSection(gameObject, index, fields))
			{
			case .Remove:
				remove = component;
			case .MoveUp:
				move = -1;
				moveIndex = index;
			case .MoveDown:
				move = 1;
				moveIndex = index;
			case .None:
			}
			ImGui.PopID();
		}
		if (moveIndex >= 0)
		{
			Swap!(gameObject.Components[moveIndex], gameObject.Components[moveIndex + move]);
			MarkDirty();
		}
		if (remove != null)
		{
			gameObject.RemoveComponent(remove);
			MarkDirty();
		}
		DrawHandleSections(gameObject, fields);
		DrawDataSections(gameObject, fields);
		mPrefabBlock.Clear();
		DrawMissingComponents(gameObject);
		DrawAddComponent(gameObject);
	}

	/// Components the scene names but this build does not have: kept as saved (SceneSerializer), shown so they
	/// are not a surprise, and removable on purpose.
	void DrawMissingComponents(GameObject gameObject)
	{
		if (gameObject.MissingComponents == null || gameObject.MissingComponents.IsEmpty)
			return;
		int remove = -1;
		for (int i < gameObject.MissingComponents.Count)
		{
			let block = gameObject.MissingComponents[i];
			let type = scope String();
			GameObject.MissingComponentType(block, type);
			ImGui.PushID(scope $"missing{i}" .CStr());
			ImGui.Dummy(.(0, 2));
			ImGui.TextColored(.(1.0f, 0.62f, 0.3f, 1), scope $"Missing: {type}" .CStr());
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip(block.CStr());
			ImGui.SameLine();
			if (ImGui.SmallButton("Remove"))
				remove = i;
			ImGui.TextDisabled("This build has no such component (a Beef script, a script that does not compile, or a newer engine's).");
			ImGui.TextDisabled("Its saved values are kept and written back when the scene is saved.");
			ImGui.PopID();
		}
		if (remove >= 0)
		{
			delete gameObject.MissingComponents[remove];
			gameObject.MissingComponents.RemoveAt(remove);
			MarkDirty();
		}
	}

	// ---- Built-in components that are handles (Light..., HandleComponents) ----

	void DrawHandleSections(GameObject gameObject, List<FieldRef> fields)
	{
		let handles = scope List<HandleComponents.Info>();
		HandleComponents.On(gameObject, handles);
		HandleComponents.Info remove = null;
		for (let info in handles)
		{
			ImGui.PushID(info.index + 100000);
			if (DrawHandleSection(gameObject, info, fields))
				remove = info;
			ImGui.PopID();
		}
		if (remove != null)
		{
			gameObject.RemoveData(remove.dataType);
			MarkDirty();
		}
	}

	/// A handle component, drawn like a script component: enable toggle, icon, menu and fields. True when its menu
	/// asked to remove it.
	bool DrawHandleSection(GameObject gameObject, HandleComponents.Info info, List<FieldRef> fields)
	{
		let world = gameObject.Scene.World;
		mPrefabBlock.Set(info.fullName);
		let title = scope String();
		NiceName(info.name, title);
		ImGui.Separator();
		let open = ImGui.CollapsingHeader(scope String()..AppendF("            {}###handle", title).CStr(), ImGui.TreeFlags.DefaultOpen | ImGui.TreeFlags.AllowOverlap);
		bool remove = false;
		let size = info.dataType.Size;
		if (ImGui.BeginPopupContextItem("HandleMenu"))
		{
			let value = (uint8*)gameObject.GetData(info.dataType);
			if (ImGui.MenuItem("Reset"))
			{
				HandleComponents.Reset(gameObject, info);
				MarkDirty();
			}
			if (ImGui.MenuItem("Copy Component"))
			{
				ClearDataClipboard();
				mDataClipboardType = info.dataType;
				mDataClipboardHandle = info;
				mDataClipboard.AddRange(Span<uint8>(value, size));
				// The clipboard keeps lists of its own, so the copy outlives the component.
				HandleComponents.OwnLists(mDataClipboard.Ptr, info);
			}
			if (ImGui.MenuItem("Paste Component Values", null, false, mDataClipboardType == info.dataType))
			{
				HandleComponents.Assign(value, mDataClipboard.Ptr, info);
				MarkDirty();
			}
			ImGui.Separator();
			if (ImGui.MenuItem("Remove Component"))
				remove = true;
			ImGui.EndPopup();
		}
		ImGui.SameLine(30);
		ImGui.PushStyleVar(ImGui.StyleVar.FramePadding, ImGui.Vec2(1, 1));
		bool enabled = world.IsEnabled(gameObject.Entity, info.index);
		if (ImGui.Checkbox("##enabled", ref enabled))
		{
			world.Enable(gameObject.Entity, info.index, enabled);
			MarkDirty();
		}
		ImGui.PopStyleVar();
		ImGui.SameLine(54);
		ImGui.TextColored(Icons.ComponentColor, ComponentIcon(info.name));
		ImGui.SameLine(ImGui.GetWindowWidth() - 30);
		if (ImGui.SmallButton(Icons.Menu))
			ImGui.OpenPopup("HandleMenu");
		if (!open || remove)
			return remove;
		if (!ComponentAvailability.CanAdd(info.handleType, gameObject.Scene, let unavailable))
		{
			let line = scope String();
			line.AppendF("Unavailable: {}. The selected physics backend does not provide it; its saved settings are kept.", unavailable);
			ImGui.TextColored(EditorTheme.Warning, line);
			ImGui.Separator();
		}
		fields.Clear();
		HandleComponents.GetFields(gameObject, info, fields);
		// The cone angles are a spot light's only.
		if (info.fullName == "Tallow.Light2D" && gameObject.GetComponent<Light2D>().type != .Spot)
		{
			for (var field in ref fields)
				if (field.name == "spotAngle" || field.name == "innerSpotAngle")
					field.hidden = true;
		}
		bool changed = false;
		int32 custom = FindExtensionComponentInspector(info.fullName);
		if (custom >= 0)
			changed |= DrawManagedComponentSection(gameObject, custom, info.fullName, fields);
		else
			changed |= DrawFieldList(fields, "handlefields");
		if (!mResetField.IsEmpty)
		{
			let defaults = scope List<FieldRef>();
			DataComponents.GetFields(info.dataType, info.defaults.Ptr, defaults, gameObject);
			CopyFields(defaults, fields, mResetField);
			mResetField.Clear();
			changed = true;
		}
		if (changed)
		{
			MarkDirty();
			if (info.onValidate != null)
				info.onValidate(gameObject);
		}
		DrawHandleTools(gameObject, info);
		return false;
	}

	/// The extra tools under a built-in component's fields (Stick to Surface, Bake...).
	void DrawHandleTools(GameObject gameObject, HandleComponents.Info info)
	{
		if (info.handleType == typeof(Decal))
			DrawDecalTools(gameObject.GetComponent<Decal>());
		else if (info.handleType == typeof(AudioSource))
			DrawAudioTools(gameObject.GetComponent<AudioSource>());
		else if (info.handleType == typeof(ReflectionProbe))
			DrawReflectionProbeTools(gameObject.GetComponent<ReflectionProbe>());
		else if (info.handleType == typeof(SkinnedMeshRenderer))
			DrawSkinnedClips(gameObject.GetComponent<SkinnedMeshRenderer>());
		else if (info.handleType == typeof(Foliage))
			DrawFoliageTools(gameObject.GetComponent<Foliage>());
		else if (info.handleType == typeof(VoxelObject))
			DrawVoxelObjectTools(gameObject.GetComponent<VoxelObject>());
		else if (info.handleType == typeof(LODGroup))
			DrawLODGroupTools(gameObject.GetComponent<LODGroup>());
		else if (info.handleType == typeof(ViewmodelPose))
			DrawViewmodelPoseTools(gameObject.GetComponent<ViewmodelPose>());
		else if (info.handleType == typeof(SequencePlayer))
			DrawSequencePlayerTools(gameObject.GetComponent<SequencePlayer>());
		else if (info.handleType == typeof(DialogueRunner))
			DrawDialogueRunnerTools(gameObject.GetComponent<DialogueRunner>());
	}

	// ---- Data components ([Component] structs in the object's entity, DataComponents) ----

	/// The copied data component: its type and bytes (data components hold plain values only).
	Type mDataClipboardType;
	List<uint8> mDataClipboard = new .() ~ delete _;
	/// The built-in component the clipboard was copied from, whose lists it owns (null for a data component).
	HandleComponents.Info mDataClipboardHandle;

	/// Empties the component clipboard, freeing the lists a built-in component's copy owned.
	void ClearDataClipboard()
	{
		if (mDataClipboardHandle != null && mDataClipboard.Count >= mDataClipboardHandle.defaults.Count)
			HandleComponents.FreeLists(mDataClipboard.Ptr, mDataClipboardHandle);
		mDataClipboardHandle = null;
		mDataClipboardType = null;
		mDataClipboard.Clear();
	}

	void DrawDataSections(GameObject gameObject, List<FieldRef> fields)
	{
		let data = scope List<DataComponents.Info>();
		DataComponents.On(gameObject, data);
		DataComponents.Info remove = null;
		for (let info in data)
		{
			ImGui.PushID(info.index);
			if (DrawDataSection(gameObject, info, fields))
				remove = info;
			ImGui.PopID();
		}
		if (remove != null)
		{
			gameObject.RemoveData(remove.type);
			MarkDirty();
		}
	}

	/// One data component: a header with its menu, and its fields. True when its menu asked to remove it.
	bool DrawDataSection(GameObject gameObject, DataComponents.Info info, List<FieldRef> fields)
	{
		mPrefabBlock.Set(info.fullName);
		let title = scope String();
		NiceName(info.name, title);
		ImGui.Separator();
		let open = ImGui.CollapsingHeader(scope String()..AppendF("      {}###data", title).CStr(), ImGui.TreeFlags.DefaultOpen | ImGui.TreeFlags.AllowOverlap);
		bool remove = false;
		let size = info.type.Size;
		if (ImGui.BeginPopupContextItem("DataMenu"))
		{
			let value = (uint8*)gameObject.GetData(info.type);
			if (ImGui.MenuItem("Reset"))
			{
				Internal.MemSet(value, 0, size);
				MarkDirty();
			}
			if (ImGui.MenuItem("Copy Component"))
			{
				ClearDataClipboard();
				mDataClipboardType = info.type;
				mDataClipboard.AddRange(Span<uint8>(value, size));
			}
			if (ImGui.MenuItem("Paste Component Values", null, false, mDataClipboardType == info.type))
			{
				Internal.MemCpy(value, mDataClipboard.Ptr, size);
				MarkDirty();
			}
			ImGui.Separator();
			if (ImGui.MenuItem("Remove Component"))
				remove = true;
			ImGui.EndPopup();
		}
		ImGui.SameLine(30);
		ImGui.TextColored(Icons.ComponentColor, Icons.Transform);
		ImGui.SameLine(ImGui.GetWindowWidth() - 30);
		if (ImGui.SmallButton(Icons.Menu))
			ImGui.OpenPopup("DataMenu");
		if (!open || remove)
			return remove;
		fields.Clear();
		DataComponents.GetFields(info.type, gameObject.GetData(info.type), fields, gameObject);
		bool changed = false;
		changed |= DrawFieldList(fields, "datafields");
		if (!mResetField.IsEmpty)
		{
			// A data component starts as zeros, as its Reset does.
			let zeros = scope List<uint8>();
			zeros.Resize(info.type.Size);
			let defaults = scope List<FieldRef>();
			DataComponents.GetFields(info.type, zeros.Ptr, defaults, gameObject);
			CopyFields(defaults, fields, mResetField);
			mResetField.Clear();
			changed = true;
		}
		if (changed)
			MarkDirty();
		return false;
	}

	/// The object's icon, active toggle and name.
	void DrawObjectHeader(GameObject gameObject)
	{
		ImGui.AlignTextToFramePadding();
		ImGui.TextColored(gameObject.IsFolder ? Icons.FolderColor : Icons.ObjectColor, ObjectIcon(gameObject));
		ImGui.SameLine();
		bool active = gameObject.ActiveSelf;
		if (ImGui.Checkbox("##active", ref active))
		{
			gameObject.SetActive(active);
			MarkDirty();
		}
		ImGui.SameLine();
		ImGui.SetNextItemWidth(-(ImGui.GetFrameHeight() + 6));
		if (ImGui.InputText("##name", gameObject.Name))
		{
			if (mInspectorLock == gameObject.Id)
				mInspectorLockName.Set(gameObject.Name);
			MarkDirty();
		}
		ImGui.SameLine();
		DrawInspectorLock(gameObject);
		DrawStreamingObject(gameObject);
		ImGui.Spacing();
	}

	void DrawFolderInspector(GameObject gameObject)
	{
		ImGui.Separator();
		ImGui.Spacing();
		ImGui.TextWrapped("Folder. It only groups objects in the Hierarchy: it has no transform or components and does not affect its children.");
		ImGui.Spacing();
		if (ImGui.Button("Convert to GameObject"))
		{
			gameObject.IsFolder = false;
			MarkDirty();
		}
	}

	void DrawTransformSection(Transform transform)
	{
		ImGui.Separator();
		if (!ImGui.CollapsingHeader(scope String()..AppendF("{}  Transform", StringView(Icons.Transform)).CStr(), ImGui.TreeFlags.DefaultOpen) || !BeginPropertyTable("transform"))
			return;
		var position = transform.LocalPosition;
		var euler = transform.LocalEulerAngles;
		var scale = transform.LocalScale;
		bool folder = transform.GameObject.IsFolder;
		if (mPrefabChanges.Contains(scope String("transform")))
		{
			BeginProperty("Placement", false, "the prefab");
			if (mResetChanged)
				ResetPrefabValue("transform");
			ImGui.TextDisabled("Not as in the prefab");
		}
		ImGui.PushID("position");
		let resetPosition = BeginProperty("Position", true);
		ImGui.PopID();
		if (resetPosition)
			position = .Zero;
		if (DrawVector3("pos", ref position, 0.05f) || resetPosition)
		{
			transform.LocalPosition = position;
			MarkDirty();
			if (folder) StreamingFolderMoved();
		}
		ImGui.PushID("rotation");
		let resetRotation = BeginProperty("Rotation", true);
		ImGui.PopID();
		if (resetRotation)
			euler = .Zero;
		if (DrawVector3("rot", ref euler, 0.5f) || resetRotation)
		{
			transform.LocalEulerAngles = euler;
			MarkDirty();
			if (folder) StreamingFolderMoved();
		}
		ImGui.PushID("scale");
		let resetScale = BeginProperty("Scale", true);
		ImGui.PopID();
		if (resetScale)
			scale = .One;
		if (DrawVector3("scl", ref scale, 0.02f) || resetScale)
		{
			transform.LocalScale = scale;
			MarkDirty();
			if (folder) StreamingFolderMoved();
		}
		ImGui.EndTable();
	}

	/// What a component's menu asked to be done with it.
	enum ComponentRequest
	{
		None,
		Remove,
		MoveUp,
		MoveDown
	}

	/// A component's header (enable toggle, icon, menu) and, unfolded, its fields and tools.
	ComponentRequest DrawComponentSection(GameObject gameObject, int index, List<FieldRef> fields)
	{
		let component = gameObject.Components[index];
		let info = ComponentRegistry.Find(component.GetType());
		SetPrefabBlock(gameObject, index);
		let title = scope String();
		if (let managed = component as CSharpBehaviour)
		{
			let fullName = (StringView)managed.scriptType;
			let dot = fullName.LastIndexOf('.');
			NiceName(dot >= 0 ? fullName.Substring(dot + 1) : fullName, title);
		}
		else
			NiceName(info != null ? (StringView)info.name : "Component", title);
		ImGui.Separator();
		// The label leaves room for the enable checkbox and icon drawn over the header.
		let open = ImGui.CollapsingHeader(scope String()..AppendF("            {}###header", title).CStr(), ImGui.TreeFlags.DefaultOpen | ImGui.TreeFlags.AllowOverlap);
		let request = DrawComponentMenu(gameObject, index);
		ImGui.SameLine(30);
		ImGui.PushStyleVar(ImGui.StyleVar.FramePadding, ImGui.Vec2(1, 1));
		bool enabled = component.Enabled;
		if (ImGui.Checkbox("##enabled", ref enabled))
		{
			component.Enabled = enabled;
			MarkDirty();
		}
		ImGui.PopStyleVar();
		ImGui.SameLine(54);
		ImGui.TextColored(Icons.ComponentColor, ComponentIcon(info != null ? (StringView)info.name : ""));
		ImGui.SameLine(ImGui.GetWindowWidth() - 30);
		if (ImGui.SmallButton(Icons.Menu))
			ImGui.OpenPopup("ComponentMenu");
		if (let script = component as CSharpBehaviour)
		{
			ImGui.SameLine(ImGui.GetWindowWidth() - 60);
			if (ImGui.SmallButton(Icons.Script))
				OpenScriptOf(script);
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip("Open this script");
		}
		if (!open)
			return request;

		if (!ComponentAvailability.IsAvailable(component, let unavailable))
		{
			let line = scope String();
			line.AppendF("Unavailable: {}. The selected physics backend does not provide it; its saved settings are kept.", unavailable);
			ImGui.TextColored(EditorTheme.Warning, line);
			ImGui.Separator();
		}
		fields.Clear();
		ComponentRegistry.GetFields(component, fields);
		if (let soft = component as SoftBody)
		{
			if (RapierJelly(soft))
				for (var field in ref fields)
					if (field.name == "bendStiffness")
						field.hidden = true;
		}
		bool changed = false;
		// A built-in component can bring an Inspector of its own (a C# editor script); a script's is DrawManagedSection.
		int32 custom = -1;
		if (!(component is CSharpBehaviour) && info != null)
			custom = FindExtensionComponentInspector(info.fullName);
		if (custom >= 0)
			changed |= DrawManagedComponentSection(gameObject, custom, info.fullName, fields);
		else
			changed |= DrawFieldList(fields, "fields");
		if (!mResetField.IsEmpty)
		{
			ResetComponent(component, mResetField);
			mResetField.Clear();
			changed = true;
		}
		if (let managed = component as CSharpBehaviour)
			changed |= DrawManagedSection(managed);
		if (changed)
		{
			component.OnValidate();
			MarkDirty();
		}
		DrawComponentTools(component);
		return request;
	}

	/// Opens the file a script component comes from (its graph, if it is made from one).
	void OpenScriptOf(CSharpBehaviour script)
	{
		if (script.scriptAsset.IsEmpty)
			CSharpScriptIdentity.Stamp(script);
		let relative = scope String();
		if (!AssetDatabase.GetPath(script.scriptAsset, relative))
		{
			Log.Warning(scope $"The file of {script.scriptType} is not known yet: compile the scripts first.");
			return;
		}
		let path = scope $"{Assets.ProjectPath}/{relative}";
		let graph = scope String();
		if (FindSourceGraph(path, graph))
			mPendingGraph.Set(graph);
		else
			OpenScript(path);
	}

	/// The menu on a component's header (right-click, or its ≡ button).
	ComponentRequest DrawComponentMenu(GameObject gameObject, int index)
	{
		if (!ImGui.BeginPopupContextItem("ComponentMenu"))
			return .None;
		let component = gameObject.Components[index];
		var request = ComponentRequest.None;
		if (ImGui.MenuItem("Reset"))
		{
			if (let script = component as CSharpBehaviour)
				ResetManagedFields(script);
			else
				ResetComponent(component);

			MarkDirty();
		}
		if (ImGui.MenuItem("Copy Component"))
			mComponentClipboard.Copy(component);
		if (ImGui.MenuItem("Paste Component Values", null, false, mComponentClipboard.CanPaste(component)))
		{
			mComponentClipboard.PasteValues(component);
			MarkDirty();
		}
		if (ImGui.MenuItem("Paste Component As New", null, false, mComponentClipboard.HasData))
		{
			mComponentClipboard.PasteNew(gameObject);
			MarkDirty();
		}
		if (ImGui.MenuItem("Move Up", null, false, index > 0))
			request = .MoveUp;
		if (ImGui.MenuItem("Move Down", null, false, index < gameObject.Components.Count - 1))
			request = .MoveDown;
		ImGui.Separator();
		if (ImGui.MenuItem("Remove Component"))
			request = .Remove;
		ImGui.EndPopup();
		return request;
	}

	/// The extra buttons and lists some components have under their fields.
	void DrawComponentTools(Component component)
	{
		if (let surface = component as NavigationSurface)
			DrawNavigationTools(surface);
		if (let limb = component as LimbIK)
			DrawLimbIKTools(limb);
		if (let link = component as NavigationLink)
			DrawNavigationLinkTools(link);
		if (let obstacle = component as NavigationObstacle)
			DrawNavigationObstacleTools(obstacle);
		if (let area = component as NavigationArea)
			DrawNavigationAreaTools(area);
		if (let hand = component as HandPose)
			DrawHandPoseTools(hand);
		if (let feet = component as FootPlacement)
			DrawFootPlacementTools(feet);
		if (let soft = component as SoftBody)
			DrawSoftBodyTools(soft);
		if (let terrain = component as VoxelTerrain)
			DrawTerrainTools(terrain);
		if (let path = component as CurvePath)
			DrawCurveTools(path);
		if (let roads = component as RoadNetwork)
			DrawRoadTools(roads);
		if (let boxCollider = component as BoxCollider)
			DrawBoxColliderTools(boxCollider);
		if (let vehicle = component as Vehicle)
			DrawVehicleTools(vehicle);
	}

	/// The four wheels in collapsible sections, so the component is not a wall of fields. The values are ordinary
	/// saved fields; the generic list hides them because they are drawn here.
	void DrawVehicleTools(Vehicle vehicle)
	{
		ImGui.SeparatorText("Vehicle");
		ImGui.TextWrapped("Changes apply from the next Play. The wheel positions are from the chassis body's centre; suspension sets the ride height.");
		DrawVehicleKind(vehicle);
		DrawVehicleWheel(0, "Front Left", ref vehicle.frontLeftPosition, ref vehicle.frontLeftRadius, ref vehicle.frontLeftWidth,
			ref vehicle.frontLeftSuspensionMin, ref vehicle.frontLeftSuspensionMax, ref vehicle.frontLeftSuspensionFrequency,
			ref vehicle.frontLeftSuspensionDamping, ref vehicle.frontLeftSteerDegrees, ref vehicle.frontLeftBrakeTorque,
			ref vehicle.frontLeftHandBrakeTorque, ref vehicle.frontLeftDriven);
		DrawVehicleWheel(1, "Front Right", ref vehicle.frontRightPosition, ref vehicle.frontRightRadius, ref vehicle.frontRightWidth,
			ref vehicle.frontRightSuspensionMin, ref vehicle.frontRightSuspensionMax, ref vehicle.frontRightSuspensionFrequency,
			ref vehicle.frontRightSuspensionDamping, ref vehicle.frontRightSteerDegrees, ref vehicle.frontRightBrakeTorque,
			ref vehicle.frontRightHandBrakeTorque, ref vehicle.frontRightDriven);
		DrawVehicleWheel(2, "Rear Left", ref vehicle.rearLeftPosition, ref vehicle.rearLeftRadius, ref vehicle.rearLeftWidth,
			ref vehicle.rearLeftSuspensionMin, ref vehicle.rearLeftSuspensionMax, ref vehicle.rearLeftSuspensionFrequency,
			ref vehicle.rearLeftSuspensionDamping, ref vehicle.rearLeftSteerDegrees, ref vehicle.rearLeftBrakeTorque,
			ref vehicle.rearLeftHandBrakeTorque, ref vehicle.rearLeftDriven);
		DrawVehicleWheel(3, "Rear Right", ref vehicle.rearRightPosition, ref vehicle.rearRightRadius, ref vehicle.rearRightWidth,
			ref vehicle.rearRightSuspensionMin, ref vehicle.rearRightSuspensionMax, ref vehicle.rearRightSuspensionFrequency,
			ref vehicle.rearRightSuspensionDamping, ref vehicle.rearRightSteerDegrees, ref vehicle.rearRightBrakeTorque,
			ref vehicle.rearRightHandBrakeTorque, ref vehicle.rearRightDriven);
		if (vehicle.kind == .Motorcycle)
			ImGui.TextDisabled("A motorcycle uses Front Left as its front wheel and Rear Left as its rear wheel.");
		else if (vehicle.kind == .Tracked)
			ImGui.TextDisabled("A tracked vehicle uses wheels 0/2 on the left track and 1/3 on the right; the track settings are below.");
		if (vehicle.IsReady)
			ImGui.TextDisabled(scope $"Running: {vehicle.WheelCount} wheels, engine {vehicle.EngineRPM:0} RPM, gear {vehicle.Gear}.");
	}

	/// The kind dropdown only lists kinds the selected backend implements.
	void DrawVehicleKind(Vehicle vehicle)
	{
		let features = PhysicsComponentRules.FeaturesFor(vehicle.Scene);
		PhysicsVehicleKind[3] kinds = .(.Wheeled, .Motorcycle, .Tracked);
		ImGui.AlignTextToFramePadding();
		ImGui.Text("Kind");
		ImGui.SameLine(130);
		ImGui.SetNextItemWidth(-1);
		if (ImGui.BeginCombo("##vehiclekind", scope String(PhysicsVehicleKinds.Name(vehicle.kind)).CStr()))
		{
			for (let kind in kinds)
			{
				if (!features.Has(PhysicsVehicleKinds.Feature(kind)))
					continue;
				if (ImGui.Selectable(scope String(PhysicsVehicleKinds.Name(kind)).CStr(), kind == vehicle.kind))
				{
					vehicle.kind = kind;
					MarkDirty();
				}
			}
			ImGui.EndCombo();
		}
		if (!features.Has(PhysicsVehicleKinds.Feature(vehicle.kind)))
			ImGui.TextColored(EditorTheme.Warning, "The selected physics backend does not provide this kind of vehicle.");
	}

	void DrawVehicleWheel(int32 wheel, StringView title, ref Vector3 position, ref float radius, ref float width,
		ref float suspensionMin, ref float suspensionMax, ref float frequency, ref float damping,
		ref float steerDegrees, ref float brakeTorque, ref float handBrakeTorque, ref bool driven)
	{
		// Every wheel repeats the same labels, so scope them to the wheel, and each row to its own id.
		ImGui.PushID(wheel);
		defer ImGui.PopID();
		if (!ImGui.CollapsingHeader(scope $"{title}###vehiclewheel{title}".CStr()))
			return;
		bool changed = false;
		void Row(StringView label, ref float value, int32 id, float speed = 0.01f)
		{
			ImGui.PushID(id);
			defer ImGui.PopID();
			ImGui.AlignTextToFramePadding();
			ImGui.Text(label);
			ImGui.SameLine(130);
			ImGui.SetNextItemWidth(-1);
			changed |= ImGui.DragFloat("##value", ref value, speed);
		}
		ImGui.AlignTextToFramePadding();
		ImGui.Text("Position");
		ImGui.SameLine(130);
		ImGui.SetNextItemWidth(-1);
		changed |= ImGui.DragFloat3("##position", ref position, 0.01f);
		Row("Radius", ref radius, 0);
		Row("Width", ref width, 1);
		Row("Suspension Min", ref suspensionMin, 2);
		Row("Suspension Max", ref suspensionMax, 3);
		Row("Spring Hz", ref frequency, 4, 0.02f);
		Row("Spring Damping", ref damping, 5, 0.02f);
		Row("Steer (deg)", ref steerDegrees, 6, 0.5f);
		Row("Brake (Nm)", ref brakeTorque, 7, 10);
		Row("Handbrake (Nm)", ref handBrakeTorque, 8, 10);
		ImGui.AlignTextToFramePadding();
		ImGui.Text("Driven");
		ImGui.SameLine(130);
		changed |= ImGui.Checkbox("##driven", ref driven);
		if (changed)
			MarkDirty();
	}
	/// Fits a Box Collider to the meshes its object draws, as adding one does.
	void DrawBoxColliderTools(BoxCollider boxCollider)
	{
		if (ImGui.Button("Size to Bounds"))
		{
			if (boxCollider.FitToMesh())
				MarkDirty();
			else
				Log.Warning("Size to Bounds: the object draws nothing to fit to.");
		}
		if (ImGui.IsItemHovered())
			ImGui.SetTooltip("Matches the box's size and centre to the meshes of the object and its children.");
		ImGui.SameLine();
		ImGui.TextDisabled("Fits the box to the meshes it draws.");
	}

	/// A rigged model's parts, and the clips found in its file: click one to play it.
	void DrawSkinnedClips(SkinnedMeshRenderer skinned)
	{
		if (skinned.Model == null)
			return;
		ImGui.TextDisabled(scope String()..AppendF("{} bones, {} clips, {} vertices bent on the {}", skinned.Model.Joints.Count, skinned.Model.Clips.Count, skinned.Model.Positions.Count, skinned.SkinnedOnGpu ? "GPU" : "CPU").CStr());
		DrawBoneMapLine(skinned);
		DrawSkinnedParts(skinned);
		DrawBlendShapes(skinned);
		for (let animation in skinned.Model.Clips)
		{
			// Clips from a Clip Library are marked, since they are fitted to this model rather than made for it.
			let label = skinned.Model.IsImported(animation) ? scope String()..AppendF("{}  (library)", animation.name) : scope String(animation.name);
			if (ImGui.Selectable(label.CStr(), skinned.CurrentClip == animation.name))
			{
				skinned.clip.Set(animation.name);
				skinned.Play(animation.name);
				MarkDirty();
			}
		}
		DrawAnimationFileButtons(skinned);
	}

	/// Display only successfully compiled [Component] C# classes.
	/// The catalog is produced by the trusted managed build, never by loading a
	/// user assembly inside the editor just to inspect its types.
	void DrawManagedComponentChoices(GameObject gameObject, bool searching)
	{
		let catalog = scope $"{Project.Current.Path}/.tallow-csharp/components.tsv";
		let contents = scope String();
		if (File.ReadAllText(catalog, contents) case .Err)
		{
			if (!searching)
				ImGui.TextDisabled("Compile your C# scripts to discover components.");
			return;
		}
		for (let line in contents.Split('\n', .RemoveEmptyEntries))
		{
			let fullName = scope String(line);
			fullName.Trim();
			if (fullName.IsEmpty)
				continue;
			let dot = fullName.LastIndexOf('.');
			let name = dot >= 0 ? StringView(fullName).Substring(dot + 1) : StringView(fullName);
			if (searching && !fullName.Contains(mComponentSearch, true) &&
				!name.Contains(mComponentSearch, true) && !StringView("Scripts").Contains(mComponentSearch, true))
				continue;
			if (ImGui.Selectable(scope $"{StringView(Icons.Transform)}  {name}##managed{fullName}"))
			{
				let component = gameObject.AddComponent<CSharpBehaviour>();
				if (component != null)
				{
					component.SetScriptType(fullName);
					CSharpScriptIdentity.Stamp(component);
					MarkDirty();
				}
				ImGui.CloseCurrentPopup();
			}
		}
	}

	/// The Add Component button and its menu: components by category, or those matching what is typed.
	void DrawAddComponent(GameObject gameObject)
	{
		ImGui.Separator();
		ImGui.Spacing();
		ImGui.Spacing();
		let width = Math.Min(ImGui.GetContentRegionAvail().x, 230);
		ImGui.SetCursorPosX((ImGui.GetWindowWidth() - width) * 0.5f);
		if (ImGui.Button("Add Component", .(width, 26)))
		{
			mScriptCatalog.Refresh(Assets.ProjectPath, Project.Current.Name);
			mComponentSearch.Clear();
			mFocusComponentSearch = true;
			ImGui.OpenPopup("AddComponent");
		}
		if (!ImGui.BeginPopup("AddComponent"))
			return;
		ImGui.SetNextItemWidth(260);
		if (mFocusComponentSearch)
		{
			ImGui.SetKeyboardFocusHere();
			mFocusComponentSearch = false;
		}
		ImGui.InputText("##filter", mComponentSearch, 0, "Search");
		ImGui.BeginChild("list", .(260, 320), ImGui.ChildNavFlattened);
		let searching = !mComponentSearch.IsEmpty;
		for (let category in StringView[?]("Rendering", "Physics", "Animation", "Audio", "UI", "Particles", "World", "Networking", "AI", "Scripts"))
		{
			if (!searching && !ImGui.BeginMenu(scope String(category).CStr()))
				continue;
			if (searching || category == "Scripts")
				AddComponentChoices(gameObject, category, searching, "");
			else
			{
				// Components for either kind of scene first, then 3D and 2D ones in their own submenus; a submenu is left out when it would be empty.
				for (let dimension in StringView[?]("Both", "3D", "2D"))
				{
					if (!HasComponents(category, dimension))
						continue;
					if (dimension == "Both")
					{
						AddComponentChoices(gameObject, category, false, dimension);
						continue;
					}
					if (ImGui.BeginMenu(scope String(dimension).CStr()))
					{
						AddComponentChoices(gameObject, category, false, dimension);
						ImGui.EndMenu();
					}
				}
			}
			if (!searching)
				ImGui.EndMenu();
		}
		// Data components: [Component] structs, for systems.
		if (!DataComponents.Types.IsEmpty && (searching || ImGui.BeginMenu("Data")))
		{
			for (let info in DataComponents.Types)
			{
				if (!ComponentAvailability.CanAdd(info.type, gameObject.Scene, let unavailable))
					continue;
				let label = scope String();
				NiceName(info.name, label);
				if (searching && !info.name.Contains(mComponentSearch, true) && !label.Contains(mComponentSearch, true) && !StringView("Data").Contains(mComponentSearch, true))
					continue;
				let has = gameObject.GetData(info.type) != null;
				if (ImGui.Selectable(scope $"{StringView(Icons.Transform)}  {label}##data{info.fullName}" , false, has ? ImGui.SelectableFlags.Disabled : 0))
				{
					gameObject.AddData(info.type);
					MarkDirty();
					ImGui.CloseCurrentPopup();
				}
			}
			if (!searching)
				ImGui.EndMenu();
		}
		if (mComponentClipboard.HasData)
		{
			ImGui.Separator();
			if (ImGui.Selectable("Paste Copied Component"))
			{
				mComponentClipboard.PasteNew(gameObject);
				MarkDirty();
				ImGui.CloseCurrentPopup();
			}
		}
		ImGui.EndChild();
		ImGui.EndPopup();
	}

	/// The components of one category that can be added (those matching the search, when searching).
	void AddComponentChoices(GameObject gameObject, StringView category, bool searching, StringView dimension)
	{
		// Built-in components that are handles (Light...): one of each per object.
		for (let info in HandleComponents.Types)
		{
			if (ComponentCategory(info.fullName, info.name) != category || !InDimension(info.name, dimension))
				continue;
			if (!ComponentAvailability.CanAdd(info.handleType, gameObject.Scene, let unavailable))
				continue;
			let label = scope String();
			NiceName(info.name, label);
			if (searching && !info.name.Contains(mComponentSearch, true) && !label.Contains(mComponentSearch, true) && !category.Contains(mComponentSearch, true))
				continue;
			let has = gameObject.GetData(info.dataType) != null;
			if (ImGui.Selectable(scope $"{StringView(ComponentIcon(info.name))}  {label}##{info.fullName}" , false, has ? ImGui.SelectableFlags.Disabled : 0))
			{
				HandleComponents.Add(gameObject, info);
				MarkDirty();
				ImGui.CloseCurrentPopup();
			}
		}
		for (let info in ComponentRegistry.Types)
		{
			// Native adapter is an implementation detail; users choose their C# type.
			if (info.name == "CSharpBehaviour")
				continue;
			if (!mScriptCatalog.IsVisible(info) || ComponentCategory(info.fullName, info.name) != category || !InDimension(info.name, dimension))
				continue;
			if (!ComponentAvailability.CanAdd(info.type, gameObject.Scene, let unavailable))
				continue;
			let label = scope String();
			NiceName(info.name, label);
			if (searching && !info.name.Contains(mComponentSearch, true) && !label.Contains(mComponentSearch, true) && !category.Contains(mComponentSearch, true))
				continue;
			if (ImGui.Selectable(scope $"{StringView(ComponentIcon(info.name))}  {label}##{info.fullName}"))
			{
				gameObject.AddComponent(info.type);
				MarkDirty();
				ImGui.CloseCurrentPopup();
			}
		}
		if (category == "Scripts")
			DrawManagedComponentChoices(gameObject, searching);
	}

	/// Puts every field of a component, or only the one named, back to the value a new one would have.
	void ResetComponent(Component component, StringView only = default)
	{
		let fresh = ComponentRegistry.Create(component.GetType());
		if (fresh == null)
			return;
		defer delete fresh;
		List<FieldRef> from = scope .();
		List<FieldRef> to = scope .();
		ComponentRegistry.GetFields(fresh, from);
		ComponentRegistry.GetFields(component, to);
		CopyFields(from, to, only);
		component.OnValidate();
	}

	/// Copies the values of one component's fields to another of the same type: all of them, or only the one named.
	void CopyFields(List<FieldRef> from, List<FieldRef> to, StringView only)
	{
		List<StringView> tokens = scope .();
		List<String> storage = scope .();
		defer
		{
			for (let s in storage)
				delete s;
		}
		for (int i < Math.Min(from.Count, to.Count))
		{
			if (!only.IsEmpty && to[i].name != only)
				continue;
			let text = scope String();
			SceneSerializer.WriteValue(from[i], text);
			tokens.Clear();
			SceneSerializer.Tokenize(text, tokens, storage);
			SceneSerializer.ReadValue(to[i], Span<StringView>(tokens.Ptr, tokens.Count));
		}
	}

	/// X / Y / Z fields with coloured axis letters, as in Unity's Inspector.
	bool DrawVector3(char8* id, ref Vector3 value, float speed)
	{
		bool changed = false;
		ImGui.PushID(id);
		let spacing = 4.0f;
		let letter = ImGui.CalcTextSize("X").x + 4;
		let width = Math.Max((ImGui.GetContentRegionAvail().x - letter * 3 - spacing * 2) / 3, 24);
		ImGui.AlignTextToFramePadding();
		ImGui.TextColored(EditorTheme.Error, "X");
		ImGui.SameLine(0, 4);
		ImGui.SetNextItemWidth(width);
		changed |= ImGui.DragFloat("##x", ref value.x, speed);
		ImGui.SameLine(0, spacing);
		ImGui.TextColored(EditorTheme.Good, "Y");
		ImGui.SameLine(0, 4);
		ImGui.SetNextItemWidth(width);
		changed |= ImGui.DragFloat("##y", ref value.y, speed);
		ImGui.SameLine(0, spacing);
		ImGui.TextColored(EditorTheme.Info, "Z");
		ImGui.SameLine(0, 4);
		ImGui.SetNextItemWidth(width);
		changed |= ImGui.DragFloat("##z", ref value.z, speed);
		ImGui.PopID();
		return changed;
	}

	/// "2D" or "3D" for components made for one kind of scene, "Both" for those used in either (Camera, text, audio...).
	static StringView Dimension(StringView name)
	{
		if (name.EndsWith("2D") || name == "SpriteRenderer" || name.StartsWith("Tilemap"))
			return "2D";
		if (name == "Light" || name == "MeshRenderer" || name == "SkinnedMeshRenderer" || name == "Animator" || name == "Decal" || name == "LODGroup" ||
			name == "ReflectionProbe" || name == "LightProbeVolume" || name == "FogVolume" || name == "Rigidbody" || name == "SoftBody" ||
			name == "Rope" || name.EndsWith("Collider") || name == "CharacterController" || name == "Ragdoll" || name == "Vehicle" ||
			name == "Water" || name == "Floater" || name.StartsWith("Voxel") || name.StartsWith("Navigation"))
			return "3D";
		return "Both";
	}

	/// An empty dimension matches everything (searching).
	static bool InDimension(StringView name, StringView dimension) => dimension.IsEmpty || Dimension(name) == dimension;

	static bool HasComponents(StringView category, StringView dimension)
	{
		for (let info in HandleComponents.Types)
			if (ComponentCategory(info.fullName, info.name) == category && InDimension(info.name, dimension))
				return true;
		for (let info in ComponentRegistry.Types)
			if (info.name != "CSharpBehaviour" && ComponentCategory(info.fullName, info.name) == category && InDimension(info.name, dimension))
				return true;
		return false;
	}

	static StringView ComponentCategory(StringView fullName, StringView name)
	{
		if (!fullName.StartsWith("Tallow.")) return "Scripts";
		if (name == "Camera" || name == "Light" || name == "MeshRenderer" || name == "WorldText" || name == "Decal" || name == "LODGroup" || name == "ReflectionProbe" || name == "LightProbeVolume" || name == "FogVolume" || name == "SpriteRenderer" || name == "Skeleton2D" || name == "Light2D") return "Rendering";
		if (name == "Rigidbody" || name == "Rigidbody2D" || name == "SoftBody" || name == "Rope" || name.EndsWith("Collider") || name == "Collider2D" || name == "Joint2D" || name == "ScreenEdges2D" || name == "CharacterController" || name == "Ragdoll" || name == "Vehicle" || name == "Water" || name == "Floater") return "Physics";
		if (name == "SkinnedMeshRenderer" || name == "Animator" || name == "SequencePlayer") return "Animation";
		if (name == "UIDocument") return "UI";
		if (name.StartsWith("Audio") || name == "DialogueRunner") return "Audio";
		if (name.StartsWith("Navigation") || name.StartsWith("BehaviorTree")) return "AI";
		if (name == "ParticleSystem") return "Particles";
		if (name.StartsWith("Voxel") || name == "SpawnPoint" || name == "CurvePath" || name == "Road" || name == "RoadNetwork") return "World";
		if (name.StartsWith("Network") || name == "CharacterMotor") return "Networking";
		return "Scripts";
	}

	static char8* ComponentIcon(StringView typeName)
	{
		if (typeName == "Camera") return Icons.Camera;
		if (typeName == "Light" || typeName == "Light2D") return Icons.Light;
		if (typeName == "MeshRenderer") return Icons.Cube;
		if (typeName == "WorldText") return Icons.Text;
		if (typeName == "SkinnedMeshRenderer" || typeName == "Animator") return Icons.Character;
		if (typeName == "UIDocument") return Icons.Script;
		if (typeName == "Rigidbody" || typeName == "Rigidbody2D" || typeName == "SoftBody" || typeName == "Rope") return Icons.Body;
		if (typeName.EndsWith("Collider") || typeName == "Collider2D") return Icons.Collider;
		if (typeName == "VoxelTerrain") return Icons.Terrain;
		if (typeName == "VoxelObject") return Icons.Voxel;
		if (typeName == "ParticleSystem") return Icons.Particles;
		if (typeName.StartsWith("Network")) return Icons.Network;
		if (typeName == "CharacterMotor" || typeName == "CharacterController") return Icons.Character;
		return Icons.Script;
	}

	static char8* ObjectIcon(GameObject gameObject)
	{
		if (gameObject.IsFolder) return Icons.Folder;
		if (gameObject.HasComponent<Camera>()) return Icons.Camera;
		for (let component in gameObject.Components)
		{
			if (component is VoxelTerrain) return Icons.Terrain;
		}
		if (gameObject.HasComponent<ParticleSystem>()) return Icons.Particles;
		for (let component in gameObject.Components)
		{
			if (component is NetworkSession) return Icons.Network;
		}
		if (gameObject.HasComponent<Light>()) return Icons.Light;
		return Icons.Cube;
	}

	bool DrawField(FieldRef field)
	{
		let label = scope String();
		NiceName(field.name, label);
		if (field.kind == .List || field.kind == .Array)
			return DrawCollection(field, label);
		ImGui.PushID(field.ptr);
		defer ImGui.PopID();
		if (BeginProperty(label.CStr(), true, PrefabChange(field.name)))
			mResetField.Set(field.name);
		if (mResetChanged)
			ResetPrefabValue(scope $"{mPrefabBlock}:{field.name}");
		return DrawValue(field);
	}

	/// Lists and arrays opened or closed by hand in the Inspector, by their field's address: short ones start open,
	/// long ones closed.
	HashSet<int> mToggledCollections = new .() ~ delete _;

	/// A List or array field: its size on its own row, then a row for each element when opened, each with buttons to
	/// move it up and remove it.
	bool DrawCollection(FieldRef field, StringView label)
	{
		let key = (int)field.ptr;
		let count = FieldLists.Count(field);
		var open = (count <= 16) != mToggledCollections.Contains(key);
		let resizable = FieldLists.CanResize(field);
		bool changed = false;
		ImGui.TableNextRow();
		ImGui.TableNextColumn();
		ImGui.PushID(field.ptr);
		defer ImGui.PopID();
		let from = PrefabChange(field.name);
		if (!from.IsEmpty && DrawChangedMark(from))
			ResetPrefabValue(scope $"{mPrefabBlock}:{field.name}");
		if (ImGui.TreeNode(scope $"{label}###list" , open ? 1 << 5 : 0) != open)
		{
			open = !open;
			if (!mToggledCollections.Remove(key))
				mToggledCollections.Add(key);
		}
		if (DrawResetMenu())
			mResetField.Set(field.name);
		if (open)
			ImGui.TreePop();
		ImGui.TableNextColumn();
		if (resizable)
		{
			var size = (int32)count;
			ImGui.SetNextItemWidth(-1);
			if (ImGui.InputInt("##size", ref size))
			{
				// Growing copies the last element into the new ones, as Unity's Inspector does.
				size = Math.Clamp(size, 0, (int32)count + 1000);
				if (size > count)
				{
					for (int i = count; i < size; i++)
						changed |= FieldLists.Duplicate(field, i - 1);
				}
				else
					changed |= FieldLists.Resize(field, size);
			}
			if (ImGui.IsItemHovered())
				ImGui.SetTooltip("How many elements: + adds a copy of the last, - removes the last");
		}
		else
			ImGui.TextDisabled(scope $"{count} (fixed size)");
		if (!open || changed)
			return changed;

		for (int i < FieldLists.Count(field))
		{
			ImGui.TableNextRow();
			ImGui.TableNextColumn();
			ImGui.PushID((int32)i);
			ImGui.AlignTextToFramePadding();
			ImGui.TextDisabled(scope $"    {i}");
			ImGui.TableNextColumn();
			var action = 0;
			if (resizable)
			{
				if (ImGui.SmallButton("^") && i > 0)
					action = 1;
				ImGui.SameLine(0, 2);
				if (ImGui.SmallButton("x"))
					action = 2;
				if (ImGui.IsItemHovered())
					ImGui.SetTooltip("Remove");
				ImGui.SameLine(0, 4);
			}
			ImGui.SetNextItemWidth(-1);
			changed |= DrawValue(FieldLists.Element(field, i));
			ImGui.PopID();
			if (action == 1)
			{
				FieldLists.Move(field, i, i - 1);
				changed = true;
				break;
			}
			if (action == 2)
			{
				changed |= FieldLists.RemoveAt(field, i);
				break;
			}
		}
		return changed;
	}

	/// The editor for one value of a field (the field itself, or one element of a list).
	bool DrawValue(FieldRef field)
	{
		switch (field.kind)
		{
		case .Float:
			if (field.hasRange)
				return ImGui.SliderFloat("##v", ref *(float*)field.ptr, field.rangeMin, field.rangeMax);
			return ImGui.DragFloat("##v", ref *(float*)field.ptr, 0.02f);
		case .Int:
			if (field.isLayer && field.type == typeof(int32))
				return DrawLayerChoice((int32*)field.ptr);
			return DrawInteger(field);
		case .Bool:
			return ImGui.Checkbox("##v", ref *(bool*)field.ptr);
		case .Double: return DrawDouble(field);
		case .Char:
			let text = scope String();
			let value = FieldNumbers.ReadUnsigned(field);
			if (value != 0)
				text.Append((char32)value);
			if (ImGui.InputText("##v", text)) return FieldNumbers.WriteUnsigned(field, text.IsEmpty ? 0 : (uint64)text.GetChar32(0).c);
			return false;
		case .Vector2: return DragVector("##v", &((Vector2*)field.ptr).x, 2, 0.02f);
		case .Vector4: return DragVector("##v", &((Vector4*)field.ptr).x, 4, 0.02f);
		case .Int3: return DragIntegerVector("##v", &((Int3*)field.ptr).x, 3);
		case .Matrix4:
			bool changed = false;
			let matrix = (Matrix4*)field.ptr;
			for (int i < 4)
			{
				ImGui.PushID((int32)i);
				changed |= DragVector("##row", &matrix.m[i * 4], 4, 0.02f);
				ImGui.PopID();
			}
			return changed;
		case .Vector3:
			return DrawVector3("v", ref *(Vector3*)field.ptr, 0.05f);
		case .Quaternion:
			var euler = ((Quaternion*)field.ptr).EulerAngles;
			if (ImGui.DragFloat3("##v", ref euler, 0.5f))
			{
				*(Quaternion*)field.ptr = Quaternion.Euler(euler);
				return true;
			}
			return false;
		case .Color:
			return ImGui.ColorEdit4("##v", ref *(Color*)field.ptr, ImGui.ColorFlags.Float);
		case .String:
			if (field.type == typeof(SharedString))
			{
				let edited = scope String(((SharedString*)field.ptr).View);
				if (!DrawStringField(edited, field.name, field.multiline))
					return false;
				*(SharedString*)field.ptr = edited;
				return true;
			}
			// A field given a text literal gets its own copy before it can be typed into.
			let original = StringFields.Writable(field.ptr, field.name);
			let temporary = scope String();
			let text = original != null ? original : temporary;
			let changed = DrawStringField(text, field.name, field.multiline);
			if (changed && original == null)
				*(String*)field.ptr = new String(text);
			return changed;
		case .ObjectReference:
			return DrawObjectPicker(field);

		case .Enum:
			bool hasNames = false;
			for (let entry in Enum.GetEnumerator(field.type))
			{
				hasNames = true;
				break;
			}
			if (!hasNames) return DrawInteger(field);
			let current = scope String();
			Enum.EnumToString(field.type, current, FieldNumbers.EnumValue(field));
			bool changed = false;
			if (ImGui.BeginCombo("##v", current.CStr()))
			{
				for (let (name, value) in Enum.GetEnumerator(field.type))
				{
					if (ImGui.Selectable(scope String(name).CStr(), value == FieldNumbers.EnumValue(field)))
					{
						changed = FieldNumbers.Signed(field) ? FieldNumbers.WriteSigned(field, value) : FieldNumbers.WriteUnsigned(field, (uint64)value);
					}
				}
				ImGui.EndCombo();
			}
			return changed;
		case .List,.Array:
			// Not nested: a list's elements are single values.
			return false;
		}
	}

	bool AcceptAssetKind(StringView path, StringView kind)
	{
		if (kind == "mesh" || kind == "model") return IsModelFile(path);
		if (kind == "texture" || kind == "normalMap" || kind.EndsWith("Texture") || kind.EndsWith("NormalMap")) return IsImageFile(path);
		if (kind == "skybox") return Skybox.IsSkyboxFile(path) || Skybox.IsSkyboxAsset(path);
		if (kind == "bakedData") return HasExtension(path, ".tnav");
		if (kind == "audioClip") return IsAudioFile(path);
		if (kind == "tree") return HasExtension(path, ".tbt");
		if (kind == "controller") return HasExtension(path, ".tcontroller");
		if (kind == "avatarMask") return HasExtension(path, ".tmask");
		if (kind == "material" || kind == "interiorMaterial") return HasExtension(path, ".tmat");
		if (kind == "shader") return HasExtension(path, ".tcompute");
		if (kind == "document") return HasExtension(path, ".tui");
		if (kind == "font") return HasExtension(path, ".ttf") || HasExtension(path, ".otf");
		if (kind == "dialogue") return HasExtension(path, ".tdialogue");
		if (kind == "effect") return HasExtension(path, ".tparticles");
		if (kind == "sequence") return HasExtension(path, ".tsequence");
		if (kind == "scene") return HasExtension(path, ".tscene");
		return HasExtension(path, ".tprefab");
	}

	bool DrawAssetChoices(StringView folder, StringView kind, String path)
	{
		bool changed = false;
		for (let entry in Directory.EnumerateFiles(folder))
		{
			let name = scope String();
			entry.GetFileName(name);
			if (IsHidden(name) || !AcceptAssetKind(name, kind)) continue;
			let relative = scope String();
			ToRelative(scope $"{folder}/{name}" , relative);
			if (ImGui.Selectable(relative.CStr(), path == relative))
			{
				path.Set(relative);
				changed = true;
				ImGui.CloseCurrentPopup();
			}
		}
		for (let entry in Directory.EnumerateDirectories(folder))
		{
			let name = scope String();
			entry.GetFileName(name);
			if (!IsHidden(name))
				changed |= DrawAssetChoices(scope $"{folder}/{name}" , kind, path);
		}
		return changed;
	}

	bool DrawAssetPicker(String path, StringView kind)
	{
		ImGui.SetNextItemWidth(-28);
		bool changed = ImGui.InputText("##v", path);
		// The text field is the drop target; begin it before drawing another item.
		let drag = ImGui.GetDragDropPayload();
		if (drag != null && ImGui.PayloadIsType(drag, "ASSET") && AcceptAssetKind(StringView((char8*)drag.data, drag.dataSize), kind)
			&& ImGui.BeginDragDropTarget())
		{
			let payload = ImGui.AcceptDragDropPayload("ASSET");
			if (payload != null && AcceptAssetKind(StringView((char8*)payload.data, payload.dataSize), kind))
			{
				path.Set(StringView((char8*)payload.data, payload.dataSize));
				changed = true;
			}
			ImGui.EndDragDropTarget();
		}
		ImGui.SameLine();
		if (ImGui.Button("..."))
			ImGui.OpenPopup("AssetPicker");
		if (ImGui.BeginPopup("AssetPicker"))
		{
			if (ImGui.Selectable("None", path.IsEmpty))
			{
				path.Clear();
				changed = true;
			}
			if (kind == "mesh")
			{
				for (let name in Assets.BuiltinMeshes)
				{
					if (ImGui.Selectable(scope String(name).CStr(), path == name))
					{
						path.Set(name);
						changed = true;
					}
				}
			}
			ImGui.Separator();
			changed |= DrawAssetChoices(Assets.ProjectPath, kind, path);
			ImGui.EndPopup();
		}
		return changed;
	}

	/// A text field's editor: an asset picker for fields named like asset paths, otherwise a text box.
	bool DrawStringField(String text, StringView name, bool multiline = false)
	{
		if (name == "mesh" || name == "model" || name == "texture" || name == "normalMap" || name == "document" || name == "prefab" || name == "tree" || name == "controller" || name == "material" || name == "interiorMaterial" || name == "scene" || name == "shader" || name == "bakedData" || name == "audioClip" || name == "dialogue" || name == "sequence" || name == "effect" || name == "font" || name.EndsWith("Prefab") || name.EndsWith("Texture") || name.EndsWith("NormalMap"))
			return DrawAssetPicker(text, name);
		if (multiline)
			return ImGui.InputTextMultiline("##v", text, .(0, 72));
		return ImGui.InputText("##v", text);
	}

	bool DrawObjectPicker(FieldRef field)
	{
		bool changed = false;
		let target = ComponentRegistry.ReferenceOwner(field);
		ImGui.SetNextItemWidth(-28);
		let text = scope String(target != null ? (StringView)target.Name : "None");
		ImGui.InputText("##v", text, ImGui.InputFlags.ReadOnly);
		if (ImGui.BeginDragDropTarget())
		{
			let payload = ImGui.AcceptDragDropPayload("GAMEOBJECT");
			if (payload != null && payload.dataSize == sizeof(uint32))
			{
				let go = mScene.FindById(*(uint32*)payload.data);
				if (go != null)
					changed = ComponentRegistry.AssignReference(field, go);
			}
			ImGui.EndDragDropTarget();
		}
		ImGui.SameLine();
		if (ImGui.Button("..."))
			ImGui.OpenPopup("ObjectPicker");
		if (ImGui.BeginPopup("ObjectPicker"))
		{
			if (ImGui.Selectable("None", target == null))
				changed = ComponentRegistry.AssignReference(field, null);
			// An ObjectRef in a built-in component's data names what it refers to by its T.
			let refType = ObjectRefs.TargetOf(field.type) ?? field.type;
			let current = ObjectRefs.Is(field.type) ? ObjectRefs.Target(field) : *(Object*)field.ptr;
			for (let go in mScene.Objects)
			{
				ImGui.PushID((int32)go.Id);
				let handle = HandleComponents.Find(refType);
				if (handle != null)
				{
					// A built-in component handle: objects that have one.
					if (go.GetData(handle.dataType) != null && ImGui.Selectable(scope $"{go.Name} ({handle.name})" .CStr(), target == go))
						changed = ComponentRegistry.AssignReference(field, go);
				}
				else if (refType == typeof(GameObject) || refType == typeof(Transform))
				{
					if (ImGui.Selectable(go.Name.CStr(), target == go))
						changed = ComponentRegistry.AssignReference(field, go);
				}
				else for (int i < go.Components.Count)
					{
						let component = go.Components[i];
						if (component.GetType() != refType && !component.GetType().IsSubtypeOf(refType)) continue;
						ImGui.PushID((int32)i);
						if (ImGui.Selectable(scope $"{go.Name} ({component.GetType()})" .CStr(), current == component))
							changed = ComponentRegistry.AssignReference(field, go, i);
						ImGui.PopID();
					}
				ImGui.PopID();
			}
			ImGui.EndPopup();
		}
		return changed;
	}
}
