using System;
using System.Collections;
using System.IO;

namespace Tallow;

/// Reads and writes scenes as line-based text (.tscene), which diffs and merges cleanly.
///
///   scene "Main"
///   env skyZenith 0.16 0.36 0.72 1
///   object 3 parent 0 active 1 name "Crate"
///   transform 0 1 0  0 0 0 1  1 1 1
///   component Tallow.MeshRenderer enabled 1
///   field mesh "builtin:cube"
static class SceneSerializer
{
	public static void Save(Scene scene, String text)
	{
		SaveSettings(scene, scene.Name, text);
		for (let root in scene.Roots)
			SaveObject(root, text);
	}

	/// Writes a scene file holding only the objects under group (each child as a root) with the scene's environment:
	/// a scene that was loaded into another (SceneManager.LoadAdditive), saved on its own again.
	public static void SaveGroup(Scene scene, GameObject group, StringView name, String text)
	{
		SaveSettings(scene, name, text);
		for (let child in group.Transform.Children)
			SaveObject(child.GameObject, text, true);
	}

	static void SaveSettings(Scene scene, StringView name, String text)
	{
		SceneFormat.Write(scene, text);
		text.AppendF("scene {}\n", Quote(name, .. scope .()));
		let env = scene.Environment;
		WriteColor(text, "skyZenith", env.skyZenith);
		WriteColor(text, "skyHorizon", env.skyHorizon);
		WriteColor(text, "skyGround", env.skyGround);
		WriteColor(text, "ambientSky", env.ambientSky);
		WriteColor(text, "ambientGround", env.ambientGround);
		WriteColor(text, "fogColor", env.fogColor);
		text.AppendF("env ambientIntensity {}\n", env.ambientIntensity);
		text.AppendF("env fogDensity {}\n", env.fogDensity);
		text.AppendF("env exposure {}\n", env.exposure);
		text.AppendF("env bloom {}\n", env.bloom);
		text.AppendF("env bloomThreshold {}\n", env.bloomThreshold);
		text.AppendF("env shadowDistance {}\n", env.shadowDistance);
		// Screen effects and colour grading: written only when changed, so scenes that use none stay as they were.
		let defaults = scope SceneEnvironment();
		Number(text, "reflectionIntensity", env.reflectionIntensity, defaults.reflectionIntensity);
		Number(text, "ambientFromSurroundings", env.ambientFromSurroundings ? 1 : 0, 0);
		Number(text, "ambientOcclusion", env.ambientOcclusion, defaults.ambientOcclusion);
		Number(text, "occlusionRadius", env.occlusionRadius, defaults.occlusionRadius);
		Number(text, "globalIllumination", env.globalIllumination, defaults.globalIllumination);
		Number(text, "depthOfField", env.depthOfField, defaults.depthOfField);
		Number(text, "focusDistance", env.focusDistance, defaults.focusDistance);
		Number(text, "focusRange", env.focusRange, defaults.focusRange);
		Number(text, "autoFocus", env.autoFocus ? 1 : 0, 0);
		Number(text, "motionBlur", env.motionBlur, defaults.motionBlur);
		Number(text, "contrast", env.contrast, defaults.contrast);
		Number(text, "saturation", env.saturation, defaults.saturation);
		Number(text, "temperature", env.temperature, defaults.temperature);
		Number(text, "tint", env.tint, defaults.tint);
		if (env.colorFilter.r != 1 || env.colorFilter.g != 1 || env.colorFilter.b != 1 || env.colorFilter.a != 1)
			WriteColor(text, "colorFilter", env.colorFilter);
		Number(text, "vignette", env.vignette, defaults.vignette);
		if (!env.colorLookup.IsEmpty)
			text.AppendF("env colorLookup {}\n", Quote(env.colorLookup, .. scope .()));
		if (!env.lightProbes.IsEmpty)
			text.AppendF("env lightProbes {}\n", Quote(env.lightProbes, .. scope .()));
		Number(text, "bakeTexelsPerMetre", env.bakeTexelsPerMetre, defaults.bakeTexelsPerMetre);
		Number(text, "bakeSamples", env.bakeSamples, defaults.bakeSamples);
		Number(text, "bakeBounces", env.bakeBounces, defaults.bakeBounces);
		Number(text, "bakeProbes", env.bakeProbes ? 1 : 0, defaults.bakeProbes ? 1 : 0);
		Number(text, "bakeProbeSpacing", env.bakeProbeSpacing, defaults.bakeProbeSpacing);
		Number(text, "colorLookupStrength", env.colorLookupStrength, defaults.colorLookupStrength);
		Number(text, "streaming", env.streaming ? 1 : 0, 0);
		Number(text, "streamCellSize", env.streamCellSize, defaults.streamCellSize);
		Number(text, "streamLoadRadius", env.streamLoadRadius, defaults.streamLoadRadius);
		Number(text, "streamStandInRadius", env.streamStandInRadius, defaults.streamStandInRadius);
		Number(text, "streamEmptyCells", env.streamEmptyCells ? 1 : 0, 0);
		Number(text, "floatingOrigin", env.floatingOrigin, defaults.floatingOrigin);
		Number(text, "dayNight", env.dayNight ? 1 : 0, 0);
		Number(text, "timeOfDay", env.timeOfDay, defaults.timeOfDay);
		Number(text, "dayLengthMinutes", env.dayLengthMinutes, defaults.dayLengthMinutes);
		Number(text, "dayNightPaused", env.dayNightPaused ? 1 : 0, 0);
		Number(text, "latitude", env.latitude, defaults.latitude);
		Number(text, "axisTilt", env.axisTilt, defaults.axisTilt);
		Number(text, "northDirection", env.northDirection, defaults.northDirection);
		Number(text, "dayOfYear", env.dayOfYear, defaults.dayOfYear);
		// Object ids are written whole: a float would round ids above 2^24.
		if (env.sunLight != 0)
			text.AppendF("env sunLight {}\n", env.sunLight);
		if (env.moonLight != 0)
			text.AppendF("env moonLight {}\n", env.moonLight);
		Number(text, "moonShadows", env.moonShadows ? 1 : 0, defaults.moonShadows ? 1 : 0);
		Number(text, "sunIntensity", env.sunIntensity, defaults.sunIntensity);
		Number(text, "moonIntensity", env.moonIntensity, defaults.moonIntensity);
		Number(text, "autoColors", env.autoColors ? 1 : 0, 0);
		Number(text, "skyMode", (int32)env.skyMode, 0);
		Number(text, "skyBrightness", env.skyBrightness, defaults.skyBrightness);
		Number(text, "starBrightness", env.starBrightness, defaults.starBrightness);
		Number(text, "moonSize", env.moonSize, defaults.moonSize);
		Number(text, "sunDiscSize", env.sunDiscSize, defaults.sunDiscSize);
		Number(text, "turbidity", env.turbidity, defaults.turbidity);
		if (!env.skybox.IsEmpty)
			text.AppendF("env skybox {}\n", Quote(env.skybox, .. scope .()));
		Number(text, "skyboxRotation", env.skyboxRotation, defaults.skyboxRotation);
		Number(text, "skyboxExposure", env.skyboxExposure, defaults.skyboxExposure);
		if (env.skyboxTint.r != 1 || env.skyboxTint.g != 1 || env.skyboxTint.b != 1 || env.skyboxTint.a != 1)
			WriteColor(text, "skyboxTint", env.skyboxTint);
		if (!env.nightSkybox.IsEmpty)
			text.AppendF("env nightSkybox {}\n", Quote(env.nightSkybox, .. scope .()));
		Number(text, "skyboxBlend", env.skyboxBlend, defaults.skyboxBlend);
		// Clouds: written only when changed, so older scenes (clouds off) stay exactly as they were.
		Number(text, "clouds", env.clouds ? 1 : 0, 0);
		Number(text, "cloudMode", (int32)env.cloudMode, 0);
		Number(text, "cloudCoverage", env.cloudCoverage, defaults.cloudCoverage);
		Number(text, "cloudDensity", env.cloudDensity, defaults.cloudDensity);
		Number(text, "cloudHeight", env.cloudHeight, defaults.cloudHeight);
		Number(text, "cloudThickness", env.cloudThickness, defaults.cloudThickness);
		Number(text, "cloudWindSpeed", env.cloudWindSpeed, defaults.cloudWindSpeed);
		Number(text, "cloudWindDirection", env.cloudWindDirection, defaults.cloudWindDirection);
		// A whole number: a float would round seeds above 2^24.
		if (env.cloudSeed != 0)
			text.AppendF("env cloudSeed {}\n", env.cloudSeed);
		Number(text, "cloudAnisotropy", env.cloudAnisotropy, defaults.cloudAnisotropy);
		Number(text, "cloudAmbient", env.cloudAmbient, defaults.cloudAmbient);
		if (env.cloudTint.r != 1 || env.cloudTint.g != 1 || env.cloudTint.b != 1 || env.cloudTint.a != 1)
			WriteColor(text, "cloudTint", env.cloudTint);
		Number(text, "cloudDistance", env.cloudDistance, defaults.cloudDistance);
		Number(text, "cloudResolution", env.cloudResolution, defaults.cloudResolution);
		Number(text, "volumetricFog", env.volumetricFog ? 1 : 0, 0);
		Number(text, "vfDensity", env.vfDensity, defaults.vfDensity);
		Number(text, "vfHeight", env.vfHeight, defaults.vfHeight);
		Number(text, "vfFalloff", env.vfFalloff, defaults.vfFalloff);
		Number(text, "vfAnisotropy", env.vfAnisotropy, defaults.vfAnisotropy);
		if (env.vfAlbedo.r != 1 || env.vfAlbedo.g != 1 || env.vfAlbedo.b != 1 || env.vfAlbedo.a != 1)
			WriteColor(text, "vfAlbedo", env.vfAlbedo);
		Number(text, "vfSunScattering", env.vfSunScattering, defaults.vfSunScattering);
		Number(text, "vfAmbient", env.vfAmbient, defaults.vfAmbient);
		Number(text, "vfDistance", env.vfDistance, defaults.vfDistance);
	}

	/// Writes an environment number only when it differs from a new scene's.
	static void Number(String text, StringView name, float value, float standard)
	{
		if (value != standard)
			text.AppendF("env {} {}\n", name, value);
	}

	static void WriteColor(String text, StringView name, Color c)
	{
		text.AppendF("env {} {} {} {} {}\n", name, c.r, c.g, c.b, c.a);
	}

	/// Writes one object and its children; the text can be loaded with Instantiate or LoadObjects.
	public static void SaveObjectTree(GameObject gameObject, String text)
	{
		SceneFormat.Write(gameObject.Scene, text);
		SaveObject(gameObject, text);
	}

	static void SaveObject(GameObject gameObject, String text, bool asRoot = false, HashSet<GameObject> skip = null, Vector3 rootOffset = .Zero)
	{
		if (gameObject.Transient || (skip != null && skip.Contains(gameObject)))
			return;
		let transform = gameObject.Transform;
		let parentId = (transform.Parent != null && !asRoot) ? transform.Parent.GameObject.Id : 0;
		text.AppendF("object {} parent {} active {} name {}\n", gameObject.Id, parentId, gameObject.ActiveSelf ? 1 : 0, Quote(gameObject.Name, .. scope .()));
		if (gameObject.IsFolder)
			text.Append("folder\n");
		// Streamed documents keep absolute root coordinates across origin shifts.
		let p = transform.LocalPosition + (parentId == 0 ? rootOffset : Vector3.Zero);
		let q = transform.LocalRotation;
		let s = transform.LocalScale;
		text.AppendF("transform {} {} {} {} {} {} {} {} {} {}\n", p.x, p.y, p.z, q.x, q.y, q.z, q.w, s.x, s.y, s.z);
		// Written only when set, so existing scenes read and save as they always did.
		if (transform.physicsPoseOwner != .Auto)
			text.AppendF("poseowner {}\n", (int32)transform.physicsPoseOwner);
		// Written only when set, so scenes that use none of them read as they always did.
		if (gameObject.Layer != 0)
			text.AppendF("layer {}\n", gameObject.Layer);
		if (gameObject.TagCount > 0)
		{
			text.Append("tags");
			for (int i < gameObject.TagCount)
			{
				text.Append(' ');
				Quote(gameObject.GetTag(i), text);
			}
			text.Append('\n');
		}
		if (gameObject.WorldStates != uint32.MaxValue)
			text.AppendF("worlds {:X8}\n", gameObject.WorldStates);
		if (gameObject.AlwaysLoaded)
			text.Append("alwaysloaded\n");
		if (let link = gameObject.PrefabLink)
		{
			if (!link.path.IsEmpty)
				text.AppendF("prefab {}\n", Quote(link.path, .. scope .()));
			text.AppendF("prefabid {}\n", link.id);
			if (!link.keep.IsEmpty)
				text..Append(link.keep).Append('\n');
		}

		List<FieldRef> fields = scope .();
		for (let component in gameObject.Components)
		{
			let info = ComponentRegistry.Find(component.GetType());
			if (info == null)
				continue;
			text.AppendF("component {} enabled {}\n", info.fullName, component.Enabled ? 1 : 0);
			fields.Clear();
			ComponentRegistry.GetFields(component, fields);
			for (let field in fields)
			{
				text.AppendF("field {} ", field.name);
				WriteValue(field, text);
				text.Append('\n');
			}
		}
		// Kept blocks of components this build does not have, as they were read.
		if (gameObject.MissingComponents != null)
		{
			for (let block in gameObject.MissingComponents)
				text.Append(block);
		}
		// Built-in components that are handles (Light...): the same lines as a script component.
		let handles = scope List<HandleComponents.Info>();
		HandleComponents.On(gameObject, handles);
		for (let info in handles)
		{
			text.AppendF("component {} enabled {}\n", info.fullName, gameObject.Scene.World.IsEnabled(gameObject.Entity, info.index) ? 1 : 0);
			fields.Clear();
			HandleComponents.GetFields(gameObject, info, fields);
			for (let field in fields)
			{
				text.AppendF("field {} ", field.name);
				WriteValue(field, text);
				text.Append('\n');
			}
		}
		// Data components ([Component] structs in the object's entity), after the scripts.
		SaveData(gameObject, text);
		for (let child in transform.Children)
			SaveObject(child.GameObject, text, false, skip, rootOffset);
	}

	/// An object's data components as "data" blocks: in scene files, and across a script reload (ScriptReloadStructural)
	/// so that values follow their fields by name if a struct's fields were renamed or moved.
	public static void SaveData(GameObject gameObject, String text)
	{
		let data = scope List<DataComponents.Info>();
		DataComponents.On(gameObject, data);
		let fields = scope List<FieldRef>();
		for (let info in data)
		{
			text.AppendF("data {}\n", info.fullName);
			fields.Clear();
			DataComponents.GetFields(info.type, gameObject.GetData(info.type), fields, gameObject);
			for (let field in fields)
			{
				text.AppendF("field {} ", field.name);
				WriteValue(field, text);
				text.Append('\n');
			}
		}
	}

	/// Puts back data blocks written by SaveData: each data component is set to its type's zero value, then its
	/// fields that still exist are read by name.
	public static void LoadData(GameObject gameObject, StringView text)
	{
		let fields = scope List<FieldRef>();
		let tokens = scope List<StringView>();
		let storage = scope List<String>();
		let references = scope List<(FieldRef field, uint32 id, int index)>();
		defer
		{
			for (let s in storage)
				delete s;
		}
		bool reading = false;
		for (let line in text.Split('\n'))
		{
			tokens.Clear();
			Tokenize(line, tokens, storage);
			if (tokens.Count < 2)
				continue;
			if (tokens[0] == "data")
			{
				fields.Clear();
				reading = false;
				if (let info = DataComponents.Find(tokens[1]))
				{
					let value = gameObject.AddData(info.type);
					Internal.MemSet(value, 0, info.type.Size);
					DataComponents.GetFields(info.type, value, fields, gameObject);
					reading = true;
				}
			}
			else if (tokens[0] == "field" && reading)
				ReadSavedField(fields, tokens, references);
		}
	}

	public static void WriteValue(FieldRef field, String text)
	{
		switch (field.kind)
		{
		case .Float: text.AppendF("{}", *(float*)field.ptr);
		case .Double: (*(double*)field.ptr).ToString(text, "R", null);
		case .Int,.Char:
			if (FieldNumbers.Signed(field))
				text.AppendF("{}", FieldNumbers.ReadSigned(field));
			else
				text.AppendF("{}", FieldNumbers.ReadUnsigned(field));
		case .Vector4:
			let v = *(Vector4*)field.ptr;
			text.AppendF("{} {} {} {}", v.x, v.y, v.z, v.w);
		case .Int3:
			let v = *(Int3*)field.ptr;
			text.AppendF("{} {} {}", v.x, v.y, v.z);
		case .Matrix4:
			let matrix = (Matrix4*)field.ptr;
			for (int i < 16)
			{
				if (i > 0)
					text.Append(' ');
				text.AppendF("{}", matrix.m[i]);
			}
		case .Bool: text.Append(*(bool*)field.ptr ? "1" : "0");
		case .Vector2:
			let v = *(Vector2*)field.ptr;
			text.AppendF("{} {}", v.x, v.y);
		case .Vector3:
			let v = *(Vector3*)field.ptr;
			text.AppendF("{} {} {}", v.x, v.y, v.z);
		case .Quaternion:
			let v = *(Quaternion*)field.ptr;
			text.AppendF("{} {} {} {}", v.x, v.y, v.z, v.w);
		case .Color:
			let v = *(Color*)field.ptr;
			text.AppendF("{} {} {} {}", v.r, v.g, v.b, v.a);
		case .String:
			Quote(StringFields.Get(field.ptr, field.type), text);
		case .ObjectReference:
			let go = ComponentRegistry.ReferenceOwner(field);
			int index = -1;
			if (ObjectRefs.Is(field.type))
			{
				if (let component = ObjectRefs.Target(field))
					index = go.Components.IndexOf(component);
			}
			else if (let component = (*(Object*)field.ptr) as Component)
				index = go.Components.IndexOf(component);
			text.AppendF("{} {}", go != null ? go.Id : 0, index);
		case .Enum:
			let name = scope String();
			Enum.EnumToString(field.type, name, FieldNumbers.EnumValue(field));
			if (!FieldNumbers.Signed(field) && (name.IsEmpty || name[0].IsDigit || name[0] == '-'))
				text.AppendF("{}", FieldNumbers.ReadUnsigned(field));
			else
				text.Append(name);
		case .List,.Array:
			FieldLists.Write(field, text);
		}
	}

	public static void ReadValue(FieldRef field, Span<StringView> tokens)
	{
		if (tokens.Length == 0)
			return;
		switch (field.kind)
		{
		case .Float: *(float*)field.ptr = ParseFloat(tokens[0]);
		case .Double: if (double.Parse(tokens[0]) case .Ok(let value)) *(double*)field.ptr = value;
		case .Int,.Char: FieldNumbers.ReadText(field, tokens[0]);
		case .Vector4: if (tokens.Length >= 4) *(Vector4*)field.ptr = .(ParseFloat(tokens[0]), ParseFloat(tokens[1]), ParseFloat(tokens[2]), ParseFloat(tokens[3]));
		case .Int3: if (tokens.Length >= 3) *(Int3*)field.ptr = .(ParseInt(tokens[0]), ParseInt(tokens[1]), ParseInt(tokens[2]));
		case .Matrix4:
			if (tokens.Length >= 16)
			{
				let matrix = (Matrix4*)field.ptr;
				for (int i < 16)
					matrix.m[i] = ParseFloat(tokens[i]);
			}
		case .Bool: *(bool*)field.ptr = tokens[0] == "1" || tokens[0] == "true";
		case .Vector2:
			if (tokens.Length >= 2)
				*(Vector2*)field.ptr = .(ParseFloat(tokens[0]), ParseFloat(tokens[1]));
		case .Vector3:
			if (tokens.Length >= 3)
				*(Vector3*)field.ptr = .(ParseFloat(tokens[0]), ParseFloat(tokens[1]), ParseFloat(tokens[2]));
		case .Quaternion:
			if (tokens.Length >= 4)
				*(Quaternion*)field.ptr = .(ParseFloat(tokens[0]), ParseFloat(tokens[1]), ParseFloat(tokens[2]), ParseFloat(tokens[3]));
		case .Color:
			if (tokens.Length >= 4)
				*(Color*)field.ptr = .(ParseFloat(tokens[0]), ParseFloat(tokens[1]), ParseFloat(tokens[2]), ParseFloat(tokens[3]));
		case .String:
			StringFields.Set(field.ptr, field.type, tokens[0], field.name);
		case .ObjectReference:
			let id = (uint32)ParseInt(tokens[0]);
			let scene = field.owner?.Scene ?? Scene.Active;
			ComponentRegistry.AssignReference(field, id == 0 ? null : scene?.FindById(id), tokens.Length > 1 ? ParseInt(tokens[1]) : -1);
		case .Enum:
			if (Enum.Parse(field.type, tokens[0]) case .Ok(let value))
			{
				if (FieldNumbers.Signed(field))
					FieldNumbers.WriteSigned(field, value);
				else
					FieldNumbers.WriteUnsigned(field, (uint64)value);
			}
			else
				FieldNumbers.ReadText(field, tokens[0]);
		case .List,.Array:
			FieldLists.Read(field, tokens);
		}
	}

	public static bool SaveToFile(Scene scene, StringView path)
	{
		if (!SceneFormat.CanOverwrite(path)) return false;
		if (scene.Environment.streaming && !WorldStreaming.Of(scene).CanSave(scene, path)) return false;
		for (let component in scene.Components)
			component.OnBeforeSave();
		let text = scope String();
		// A streamed world: the scene file holds what is always loaded, and each cell goes in a file of its own.
		if (scene.Environment.streaming)
		{
			if (!WorldStreaming.Of(scene).SaveWorld(scene, path, text)) return false;
		}
		else
		{
			Save(scene, text);
			// New semantics are activated before they are persisted: a save that
			// writes a versioned envelope (and, for pose ownership, revision 2)
			// publishes the project's data revision first, and a failed document
			// write restores the previous floor.
			let activationError = scope String();
			uint32 previous = 0;
			if (!ProjectMetadata.Activate(SceneFormat.DataRevision(text), out previous, activationError))
			{
				Log.Error(activationError);
				return false;
			}
			if (!SceneDocumentFile.Write(path, text))
			{
				let rollbackError = scope String();
				if (!ProjectMetadata.Restore(previous, rollbackError)) Log.Error(rollbackError);
				return false;
			}
		}

		scene.Path.Set(path);
		return true;
	}

	/// Writes the scene's settings and its objects but those in skip (and their children): the always-loaded part of
	/// a streamed world. rootOffset restores absolute coordinates without changing live transforms.
	public static void SaveExcept(Scene scene, HashSet<GameObject> skip, String text, Vector3 rootOffset = .Zero)
	{
		SaveSettings(scene, scene.Name, text);
		for (let root in scene.Roots)
			SaveObject(root, text, false, skip, rootOffset);
	}

	/// Writes objects (each with its children) keeping their parents: a streamed world's cell.
	/// rootOffset applies only to scene roots; parented transforms retain their local coordinates.
	public static void SaveObjects(List<GameObject> objects, String text, Vector3 rootOffset = .Zero)
	{
		if (objects.Count > 0) SceneFormat.Write(objects[0].Scene, text);
		for (let object in objects)
			SaveObject(object, text, false, null, rootOffset);
	}

	public static bool LoadFromFile(Scene scene, StringView path)
	{
		// Finish or undo an interrupted streamed-world save before its main document is read.
		if (!WorldSaveTransaction.Recover(path)) return false;
		let text = scope String();
		if (AssetPack.ReadAllText(path, text) case .Err)
		{
			Log.Error(scope $"Could not read scene {path}");
			return false;
		}
		if (!Load(scene, text)) return false;
		scene.Path.Set(path);
		// A streamed world: which cells there are, read from the scene file; the cells near the view load next.
		if (scene.Environment.streaming)
			WorldStreaming.Of(scene).Open(scene, path, text);
		else if (scene.Streamer != null)
			DeleteAndNullify!(scene.Streamer);
		return true;
	}

	/// Replaces the contents of the scene with the serialized text.
	public static bool Load(Scene scene, StringView text)
	{
		if (!SceneFormat.Accept(text, var major)) return false;
		LoadInternal(scene, text, major, true, false);
		return true;
	}

	/// Adds the objects in the text to the scene, keeping their saved ids (the editor's undo uses this).
	public static bool LoadObjects(Scene scene, StringView text) => LoadObjects(scene, text, null);

	/// LoadObjects, listing every object it made.
	/// ids: the id each object is made with, by its saved id.
	public static bool LoadObjects(Scene scene, StringView text, List<GameObject> created, Dictionary<uint32, uint32> ids = null)
	{
		if (!SceneFormat.Accept(text, var major)) return false;
		LoadInternal(scene, text, major, false, false, created, false, ids);
		return true;
	}

	/// Validate streamed hierarchy before creating any entities or waking components.
	/// External parents must remain in the always-loaded folder tree used by baking.
	public static bool CanLoadCell(Scene scene, StringView text)
	{
		if (!SceneFormat.Accept(text, var major)) return false;
		let parents = scope Dictionary<uint32, uint32>();
		let tokens = scope List<StringView>();
		let storage = scope List<String>();
		defer { for (let value in storage) delete value; }
		for (let line in text.Split('\n'))
		{
			tokens.Clear();
			Tokenize(line, tokens, storage);
			if (tokens.IsEmpty || tokens[0] != "object") continue;
			if (tokens.Count < 8 || tokens[2] != "parent")
			{
				Log.Error("Streamed cell refused: malformed object header.");
				return false;
			}
			uint32 id = 0, parent = 0;
			if (uint32.Parse(tokens[1]) case .Ok(let value)) id = value;
			if (id == 0)
			{
				Log.Error("Streamed cell refused: invalid object identity.");
				return false;
			}
			if (uint32.Parse(tokens[3]) case .Ok(let parentId)) parent = parentId;
			else
			{
				Log.Error("Streamed cell refused: invalid parent identity.");
				return false;
			}
			if (parents.ContainsKey(id) || scene.FindById(id) != null)
			{
				Log.Error(scope $"Streamed cell refused: duplicate or live object id {id}.");
				return false;
			}
			parents[id] = parent;
		}
		for (let id in parents.Keys)
		{
			var cursor = id;
			let visited = scope HashSet<uint32>();
			while (cursor != 0)
			{
				if (!visited.Add(cursor))
				{
					Log.Error(scope $"Streamed cell refused: parent cycle at object {cursor}.");
					return false;
				}
				if (parents.TryGetValue(cursor, let parent)) { cursor = parent; continue; }
				let external = scene.FindById(cursor);
				if (external == null)
				{
					Log.Error(scope $"Streamed cell refused: missing external parent {cursor} for object {id}.");
					return false;
				}
				for (var ancestor = external.Transform; ancestor != null; ancestor = ancestor.Parent)
				{
					let folder = ancestor.GameObject;
					if (!folder.IsFolder || folder.Transient || folder.IsDestroyed)
					{
						Log.Error(scope $"Streamed cell refused: external parent {cursor} is outside the persistent folder hierarchy.");
						return false;
					}
				}
				break;
			}
		}
		return true;
	}

	/// Stand-in baking needs only hierarchy, pose and saved mesh settings. Never
	/// instantiate scripts, physics or other components just to save held content.
	public static bool LoadStandInObjects(Scene scene, StringView text)
	{
		if (!SceneFormat.Accept(text, var major)) return false;
		LoadInternal(scene, text, major, false, false, null, true);
		return true;
	}

	/// Adds a copy of saved objects with fresh ids and returns the first (root) object.
	public static GameObject Instantiate(Scene scene, StringView text, List<GameObject> made = null)
	{
		if (!SceneFormat.Accept(text, var major)) return null;
		return LoadInternal(scene, text, major, false, true, made);
	}

	/// Reads the environment lines of a serialized scene into the scene's settings.
	public static void LoadEnvironment(Scene scene, StringView text)
	{
		if (!SceneFormat.Accept(text, var major)) return;
		scene.SerializedFormat = Math.Max(scene.SerializedFormat, major);
		List<StringView> tokens = scope .();
		List<String> storage = scope .();
		defer
		{
			for (let s in storage)
				delete s;
		}
		for (let line in text.Split('\n'))
		{
			if (!line.StartsWith("env "))
				continue;
			tokens.Clear();
			Tokenize(line, tokens, storage);
			if (tokens.Count >= 3)
				ReadEnvironment(scene.Environment, tokens);
		}
	}

	static GameObject LoadInternal(Scene scene, StringView text, int32 major, bool clear, bool remap, List<GameObject> made = null, bool standInOnly = false, Dictionary<uint32, uint32> ids = null)
	{
		// During play, nothing read here wakes until every field and reference is in.
		scene.HoldWakes();
		defer scene.ReleaseWakes();
		// Keep components the current backend cannot run: the file is valid, and the Inspector explains why they
		// are inert. They become available again if the project switches back to a backend that has them.
		let wasLoading = ComponentAvailability.Loading;
		ComponentAvailability.Loading = true;
		defer
		{
			ComponentAvailability.Loading = wasLoading;
		}
		if (clear)
		{
			scene.Clear();
			// A scene file lists only the settings it changed from these.
			scene.Environment.Reset();
		}
		scene.SerializedFormat = Math.Max(scene.SerializedFormat, major);
		GameObject first = null;
		Dictionary<uint32, GameObject> created = scope .();
		GameObject current = null;
		Component component = null;
		// Reading the fields of a data component: fields point into the entity, valid until its next change.
		bool readingData = false;
		List<FieldRef> fields = scope .();
		List<StringView> tokens = scope .();
		List<String> storage = scope .();
		defer
		{
			for (let s in storage)
				delete s;
		}
		List<(GameObject object, uint32 parent)> parents = scope .();
		List<Component> loaded = scope .();
		let validateHandles = scope List<(GameObject, HandleComponents.Info)>();
		List<(FieldRef field, uint32 id, int index)> references = scope .();
		// The block of an unknown component being kept: its "component"/"data" line and the "field" lines after it.
		String missing = null;
		let missingTypes = scope HashSet<String>();
		defer
		{
			ClearAndDeleteItems!(missingTypes);
		}
		void KeepMissing(StringView kind, StringView type, StringView line)
		{
			if (current.MissingComponents == null)
				current.MissingComponents = new .();
			missing = new String();
			missing.Append(line);
			missing.TrimEnd();
			missing.Append('\n');
			current.MissingComponents.Add(missing);
			if (!missingTypes.ContainsAlt(type))
			{
				missingTypes.Add(new .(type));
				Log.Warning(scope $"Scene uses {kind} {type}, which this build does not have. It is kept as saved and shown as missing in the Inspector.");
			}
		}

		bool standInFields = false;
		for (let rawLine in text.Split('\n'))
		{
			tokens.Clear();
			Tokenize(rawLine, tokens, storage);
			if (tokens.Count == 0)
				continue;
			let key = tokens[0];
			if (standInOnly)
			{
				if (key != "field")
					standInFields = key == "component" && tokens.Count >= 4 && tokens[1] == "Tallow.MeshRenderer";
				if (key != "object" && key != "transform" &&
					!(key == "component" && standInFields) && !(key == "field" && standInFields)) continue;
			}
			if (missing != null)
			{
				if (key == "field")
				{
					var line = rawLine;
					line.Trim();
					missing.AppendF("{}\n", line);
					continue;
				}
				missing = null;
			}
			if (key == "scene" && tokens.Count >= 2 && clear)
			{
				scene.Name.Set(tokens[1]);
			}
			else if (key == "env" && tokens.Count >= 3 && clear)
			{
				ReadEnvironment(scene.Environment, tokens);
			}
			else if (key == "object" && tokens.Count >= 8)
			{
				let id = ParseId(tokens[1]);
				uint32 makeId = remap ? 0 : id;
				if (ids != null && ids.TryGetValue(id, let given))
					makeId = given;
				current = scene.CreateGameObjectWithId(tokens[7], makeId);
				created[id] = current;
				made?.Add(current);
				if (first == null)
					first = current;
				current.SetActive(tokens[5] == "1");
				parents.Add((current, ParseId(tokens[3])));
				component = null;
				readingData = false;
			}
			else if (key == "folder" && current != null)
			{
				current.IsFolder = true;
			}
			else if (key == "alwaysloaded" && current != null)
				current.AlwaysLoaded = true;
			else if (Prefab.KeepLinks && key.StartsWith("prefab") && current != null && tokens.Count >= 2)
			{
				if (current.PrefabLink == null)
					current.PrefabLink = new .();
				if (key == "prefab")
					current.PrefabLink.path.Set(tokens[1]);
				else if (key == "prefabid")
					current.PrefabLink.id = ParseId(tokens[1]);
				else if (key == "prefabkeep")
					current.PrefabLink.keep..Set(rawLine).Trim();
			}
			else if (key == "layer" && current != null && tokens.Count >= 2)
				current.Layer = ParseInt(tokens[1]);
			else if (key == "tags" && current != null)
			{
				for (int i = 1; i < tokens.Count; i++)
					current.AddTag(tokens[i]);
			}
			else if (key == "worlds" && current != null && tokens.Count >= 2)
			{
				if (uint32.Parse(tokens[1], .HexNumber) case .Ok(let mask))
					current.WorldStates = mask;
			}
			else if (key == "transform" && current != null && tokens.Count >= 11)
			{
				let t = current.Transform;
				t.LocalPosition = .(ParseFloat(tokens[1]), ParseFloat(tokens[2]), ParseFloat(tokens[3]));
				t.LocalRotation = .(ParseFloat(tokens[4]), ParseFloat(tokens[5]), ParseFloat(tokens[6]), ParseFloat(tokens[7]));
				t.LocalScale = .(ParseFloat(tokens[8]), ParseFloat(tokens[9]), ParseFloat(tokens[10]));
			}
			else if (key == "poseowner" && current != null && tokens.Count >= 2)
			{
				let owner = ParseInt(tokens[1]);
				if (owner >= 0 && owner <= (int32)PhysicsPosePolicy.Physics3D)
					current.Transform.physicsPoseOwner = (PhysicsPosePolicy)owner;
			}
			else if (key == "data" && current != null && tokens.Count >= 2)
			{
				component = null;
				fields.Clear();
				readingData = false;
				if (let info = DataComponents.Find(tokens[1]))
				{
					DataComponents.GetFields(info.type, current.AddData(info.type), fields, current);
					readingData = true;
				}
				else
				{
					var line = rawLine;
					line.Trim();
					KeepMissing("data component", tokens[1], line);
				}
			}
			else if (key == "component" && current != null && tokens.Count >= 4)
			{
				readingData = false;
				// A built-in component that is a handle (Light...): its fields are its data's.
				if (let handle = HandleComponents.Find(tokens[1]))
				{
					component = null;
					HandleComponents.Add(current, handle);
					if (handle.onValidate != null)
						validateHandles.Add((current, handle));
					current.Scene.World.Enable(current.Entity, handle.index, tokens[3] == "1");
					fields.Clear();
					HandleComponents.GetFields(current, handle, fields);
					readingData = true;
					continue;
				}
				if (ComponentRegistry.Find(tokens[1]) == null)
				{
					component = null;
					var line = rawLine;
					line.Trim();
					KeepMissing("component", tokens[1], line);
					continue;
				}
				component = AddSavedComponent(current, tokens);
				if (component != null)
				{
					fields.Clear();
					ComponentRegistry.GetFields(component, fields);
					loaded.Add(component);
				}
			}
			else if (key == "field" && (component != null || readingData) && tokens.Count >= 2)
				ReadSavedField(fields, tokens, references);
		}

		LinkParents(scene, parents, created, remap);
		ResolveReferences(scene, references, created);
		for (let c in loaded)
			c.OnValidate();
		for (let (gameObject, handle) in validateHandles)
			handle.onValidate(gameObject);
		return first;
	}

	/// A "component <type> <id> <enabled>" line: adds that component to the object, or warns that the type is unknown.
	static Component AddSavedComponent(GameObject current, List<StringView> tokens)
	{
		let info = ComponentRegistry.Find(tokens[1]);
		if (info == null)
		{
			Log.Warning(scope $"Scene references unknown component type {tokens[1]}; it was skipped.");
			return null;
		}
		let component = current.AddComponent(info.type);
		// Terrain saved before it had a mode was endless; a scene that says nothing keeps that. Scenes saved
		// since always state the mode on the lines that follow.
		if (let terrain = component as VoxelTerrain)
			terrain.mode = .Endless;
		if (component != null)
			component.[Friend]mEnabled = tokens[3] == "1";
		return component;
	}

	/// A "field <name> <values...>" line for the component being read. A reference to another object is kept to be
	/// resolved once every object is made.
	static void ReadSavedField(List<FieldRef> fields, List<StringView> tokens, List<(FieldRef field, uint32 id, int index)> references)
	{
		for (let field in fields)
		{
			if (field.name != tokens[1])
				continue;
			if (field.kind == .ObjectReference && tokens.Count >= 3)
				references.Add((field, (uint32)ParseInt(tokens[2]), (tokens.Count > 3 ? ParseInt(tokens[3]) : -1)));
			else if (field.kind == .List || field.kind == .Array)
				FieldLists.Read(field, Span<StringView>(tokens.Ptr + 2, tokens.Count - 2), references);
			else
				ReadValue(field, Span<StringView>(tokens.Ptr + 2, tokens.Count - 2));
			return;
		}
	}

	/// Puts each object read under its parent: one read with it, or (unless the objects are copies) one in the scene.
	static void LinkParents(Scene scene, List<(GameObject object, uint32 parent)> parents, Dictionary<uint32, GameObject> created, bool remap)
	{
		for (let entry in parents)
		{
			if (entry.parent == 0)
				continue;
			GameObject parent = null;
			if (!created.TryGetValue(entry.parent, out parent) && !remap)
				parent = scene.FindById(entry.parent);
			if (parent != null)
				entry.object.Transform.SetParent(parent.Transform, false);
		}
	}

	/// Points each saved reference at its object: one read with it, else one already in the scene.
	static void ResolveReferences(Scene scene, List<(FieldRef field, uint32 id, int index)> references, Dictionary<uint32, GameObject> created)
	{
		let again = scope List<FieldRef>();
		for (var reference in references)
		{
			GameObject target = null;
			if (reference.id != 0 && !created.TryGetValue(reference.id, out target))
				target = scene.FindById(reference.id);
			// A field of a built-in component's data: the entity has likely moved tables since it was read, so the
			// field is found again.
			if (reference.field.owner != null && reference.field.ownerType != null)
			{
				let data = reference.field.owner.GetData(reference.field.ownerType);
				if (data == null)
					continue;
				again.Clear();
				DataComponents.GetFields(reference.field.ownerType, data, again, reference.field.owner);
				bool found = false;
				for (let field in again)
				{
					if (field.name == reference.field.name)
					{
						reference.field = field;
						found = true;
						break;
					}
				}
				if (!found)
					continue;
			}
			ComponentRegistry.AssignReference(reference.field, target, reference.index);
		}
	}

	static void ReadEnvironment(SceneEnvironment env, List<StringView> tokens)
	{
		let name = tokens[1];
		Color color = default;
		if (tokens.Count >= 6)
			color = .(ParseFloat(tokens[2]), ParseFloat(tokens[3]), ParseFloat(tokens[4]), ParseFloat(tokens[5]));
		let value = ParseFloat(tokens[2]);
		switch (name)
		{
		case "skyZenith": env.skyZenith = color;
		case "skyHorizon": env.skyHorizon = color;
		case "skyGround": env.skyGround = color;
		case "ambientSky": env.ambientSky = color;
		case "ambientGround": env.ambientGround = color;
		case "fogColor": env.fogColor = color;
		case "ambientIntensity": env.ambientIntensity = value;
		case "fogDensity": env.fogDensity = value;
		case "exposure": env.exposure = value;
		case "bloom": env.bloom = value;
		case "bloomThreshold": env.bloomThreshold = value;
		case "shadowDistance": env.shadowDistance = value;
		case "ambientOcclusion": env.ambientOcclusion = value;
		case "occlusionRadius": env.occlusionRadius = value;
		case "globalIllumination": env.globalIllumination = value;
		case "depthOfField": env.depthOfField = value;
		case "focusDistance": env.focusDistance = value;
		case "focusRange": env.focusRange = value;
		case "autoFocus": env.autoFocus = value != 0;
		case "motionBlur": env.motionBlur = value;
		case "contrast": env.contrast = value;
		case "saturation": env.saturation = value;
		case "temperature": env.temperature = value;
		case "tint": env.tint = value;
		case "colorFilter": env.colorFilter = color;
		case "vignette": env.vignette = value;
		case "reflectionIntensity": env.reflectionIntensity = value;
		case "ambientFromSurroundings": env.ambientFromSurroundings = value != 0;
		case "colorLookup": env.colorLookup.Set(tokens[2]);
		case "lightProbes": env.lightProbes.Set(tokens[2]);
		case "bakeTexelsPerMetre": env.bakeTexelsPerMetre = value;
		case "bakeSamples": env.bakeSamples = (int32)value;
		case "bakeBounces": env.bakeBounces = (int32)value;
		case "bakeProbes": env.bakeProbes = value != 0;
		case "bakeProbeSpacing": env.bakeProbeSpacing = value;
		case "colorLookupStrength": env.colorLookupStrength = value;
		case "streaming": env.streaming = value != 0;
		case "streamCellSize": env.streamCellSize = Math.Max(value, 1);
		case "streamLoadRadius": env.streamLoadRadius = value;
		case "streamStandInRadius": env.streamStandInRadius = value;
		case "streamEmptyCells": env.streamEmptyCells = value != 0;
		case "floatingOrigin": env.floatingOrigin = value;
		case "dayNight": env.dayNight = value != 0;
		case "timeOfDay": env.timeOfDay = DayNight.WrapHours(value);
		case "dayLengthMinutes": env.dayLengthMinutes = Math.Max(value, 0);
		case "dayNightPaused": env.dayNightPaused = value != 0;
		case "latitude": env.latitude = Math.Clamp(value, -90, 90);
		case "axisTilt": env.axisTilt = Math.Clamp(value, 0, 90);
		case "northDirection": env.northDirection = value;
		case "dayOfYear": env.dayOfYear = Math.Clamp((int32)value, 1, 365);
		case "sunLight": env.sunLight = ParseId(tokens[2]);
		case "moonLight": env.moonLight = ParseId(tokens[2]);
		case "moonShadows": env.moonShadows = value != 0;
		case "sunIntensity": env.sunIntensity = Math.Max(value, 0);
		case "moonIntensity": env.moonIntensity = Math.Max(value, 0);
		case "autoColors": env.autoColors = value != 0;
		case "skyMode": env.skyMode = (SkyMode)(int32)Math.Clamp(value, 0, 2);
		case "skyBrightness": env.skyBrightness = Math.Max(value, 0);
		case "starBrightness": env.starBrightness = Math.Max(value, 0);
		case "moonSize": env.moonSize = Math.Clamp(value, 0, 20);
		case "sunDiscSize": env.sunDiscSize = Math.Clamp(value, 0, 20);
		case "turbidity": env.turbidity = Math.Clamp(value, 1, 10);
		case "skybox": env.skybox.Set(tokens[2]);
		case "skyboxRotation": env.skyboxRotation = value;
		case "skyboxExposure": env.skyboxExposure = Math.Clamp(value, -16, 16);
		case "skyboxTint": env.skyboxTint = color;
		case "nightSkybox": env.nightSkybox.Set(tokens[2]);
		case "skyboxBlend": env.skyboxBlend = Math.Clamp(value, 0, 1);
		case "clouds": env.clouds = value != 0;
		case "cloudMode": env.cloudMode = (CloudMode)(int32)Math.Clamp(value, 0, 1);
		case "cloudCoverage": env.cloudCoverage = Math.Clamp(value, 0, 1);
		case "cloudDensity": env.cloudDensity = Math.Max(value, 0);
		case "cloudHeight": env.cloudHeight = value;
		case "cloudThickness": env.cloudThickness = Math.Max(value, 1);
		case "cloudWindSpeed": env.cloudWindSpeed = Math.Max(value, 0);
		case "cloudWindDirection": env.cloudWindDirection = value;
		case "cloudSeed": env.cloudSeed = (int32)value;
		case "cloudAnisotropy": env.cloudAnisotropy = Math.Clamp(value, -0.9f, 0.9f);
		case "cloudAmbient": env.cloudAmbient = Math.Clamp(value, 0, 1);
		case "cloudTint": env.cloudTint = color;
		case "cloudDistance": env.cloudDistance = Math.Clamp(value, 500, 100000);
		case "cloudResolution": env.cloudResolution = Math.Clamp(value, 0.25f, 1);
		case "volumetricFog": env.volumetricFog = value != 0;
		case "vfDensity": env.vfDensity = Math.Max(value, 0);
		case "vfHeight": env.vfHeight = value;
		case "vfFalloff": env.vfFalloff = Math.Max(value, 0);
		case "vfAnisotropy": env.vfAnisotropy = Math.Clamp(value, -0.9f, 0.9f);
		case "vfAlbedo": env.vfAlbedo = color;
		case "vfSunScattering": env.vfSunScattering = Math.Max(value, 0);
		case "vfAmbient": env.vfAmbient = Math.Max(value, 0);
		case "vfDistance": env.vfDistance = Math.Clamp(value, 8, 4096);
		}
	}

	public static float ParseFloat(StringView token)
	{
		if (float.Parse(token) case .Ok(let value))
			return value;
		return 0;
	}

	static uint32 ParseId(StringView token)
	{
		if (uint32.Parse(token) case .Ok(let value))
			return value;
		return 0;
	}

	public static int32 ParseInt(StringView token)
	{
		if (int32.Parse(token) case .Ok(let value))
			return value;
		return 0;
	}

	/// Appends the text as a double-quoted token with \" \\ and \n escapes.
	public static void Quote(StringView value, String text)
	{
		text.Append('"');
		for (let c in value.RawChars)
		{
			if (c == '"' || c == '\\')
			{
				text.Append('\\');
				text.Append(c);
			}
			else if (c == '\n')
				text.Append("\\n");
			else if (c != '\r')
				text.Append(c);
		}
		text.Append('"');
	}

	/// Splits a line on whitespace. Quoted tokens are unescaped into storage, which owns them.
	public static void Tokenize(StringView line, List<StringView> tokens, List<String> storage)
	{
		int i = 0;
		let n = line.Length;
		while (i < n)
		{
			let c = line[i];
			if (c == ' ' || c == '\t' || c == '\r')
			{
				i++;
				continue;
			}
			if (c == '"')
			{
				let unescaped = new String();
				storage.Add(unescaped);
				i++;
				while (i < n && line[i] != '"')
				{
					if (line[i] == '\\' && i + 1 < n)
					{
						i++;
						unescaped.Append(line[i] == 'n' ? '\n' : line[i]);
					}
					else
						unescaped.Append(line[i]);
					i++;
				}
				i++;
				tokens.Add(unescaped);
			}
			else
			{
				let start = i;
				while (i < n && line[i] != ' ' && line[i] != '\t' && line[i] != '\r')
					i++;
				tokens.Add(line.Substring(start, i - start));
			}
		}
	}
}
