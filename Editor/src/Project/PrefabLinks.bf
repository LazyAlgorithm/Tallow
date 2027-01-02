using System;
using System.Collections;
using System.IO;
using Tallow;

namespace Tallow.Editor;

/// Linked prefabs: an object placed from a prefab follows its file (GameObject.PrefabLink). Scenes hold linked objects
/// whole, as any other, so a game needs nothing of this; the editor merges a changed prefab into the scenes, cells and
/// prefabs that use it. What was changed on a placed object itself stays: those values are listed by name with it
/// ("prefabkeep" lines), found by comparing it with the prefab when its scene is saved.
static class PrefabLinks
{
	class Field
	{
		/// The field's name; "=name" for one edited value of a C# script (they are all in one field of the file).
		public String name = new .() ~ delete _;
		public String line = new .() ~ delete _;
	}

	class Block
	{
		/// What the component is, the same in the prefab and the placed object: its type (a script's class), and a number
		/// when the object has several.
		public String key = new .() ~ delete _;
		public String head = new .() ~ delete _;
		public String enabled = new .() ~ delete _;
		public List<Field> fields = new .() ~ DeleteContainerAndItems!(_);
		/// Of a type this build does not have: its references cannot be told from numbers, so it is left alone.
		public bool unknown;

		public Field Find(StringView name)
		{
			for (let field in fields)
				if (field.name == name) return field;
			return null;
		}
	}

	class Entry
	{
		public uint32 id, parent, prefabId;
		public String active = new .() ~ delete _;
		public String name = new .() ~ delete _;
		public String prefab = new .() ~ delete _;
		public List<String> keep = new .() ~ DeleteContainerAndItems!(_);
		/// The lines about the object itself (transform, layer, tags...), by their first word.
		public List<Field> lines = new .() ~ DeleteContainerAndItems!(_);
		public List<Block> blocks = new .() ~ DeleteContainerAndItems!(_);
		/// The object as it is in the file.
		public String raw = new .() ~ delete _;

		public Block Find(StringView key)
		{
			for (let block in blocks)
				if (block.key == key) return block;
			return null;
		}

		public Field FindLine(StringView name)
		{
			for (let line in lines)
				if (line.name == name) return line;
			return null;
		}

		public bool Keeps(StringView key)
		{
			for (let item in keep)
				if (item == key || item == "*") return true;
			return false;
		}

		public void Keep(StringView key)
		{
			if (!Keeps(key)) keep.Add(new .(key));
		}
	}

	/// The prefabs the open scene was last made to follow, as they were then: what its objects are compared with.
	static Dictionary<String, String> sBase = new .() ~ DeleteDictionaryAndKeysAndValues!(_);

	public static void Forget()
	{
		for (let item in sBase)
		{
			delete item.key;
			delete item.value;
		}
		sBase.Clear();
		ForgetNested();
	}

	static bool ReadPrefab(StringView path, String text)
	{
		return AssetPack.ReadAllText(Assets.ResolvePath(path, .. scope .()), text) case .Ok;
	}

	static void SetBase(StringView path, StringView text)
	{
		ForgetNested();
		if (sBase.TryGetValueAlt(path, let old))
			old.Set(text);
		else
			sBase[new .(path)] = new .(text);
	}

	// Reading

	static void Parse(StringView text, String preamble, List<Entry> entries)
	{
		let tokens = scope List<StringView>();
		let storage = scope List<String>();
		defer { ClearAndDeleteItems!(storage); }
		Entry entry = null;
		Block block = null;
		for (let rawLine in text.Split('\n'))
		{
			var line = rawLine;
			line.Trim();
			if (line.IsEmpty)
				continue;
			tokens.Clear();
			ClearAndDeleteItems!(storage);
			SceneSerializer.Tokenize(line, tokens, storage);
			if (tokens.Count == 0)
				continue;
			let word = tokens[0];
			if (word == "object" && tokens.Count >= 8)
			{
				entry = new Entry();
				entries.Add(entry);
				block = null;
				entry.id = Id(tokens[1]);
				entry.parent = Id(tokens[3]);
				entry.active.Set(tokens[5]);
				entry.name.Set(tokens[7]);
			}
			if (entry == null)
			{
				preamble..Append(line).Append('\n');
				continue;
			}
			entry.raw..Append(line).Append('\n');
			if (word == "object")
				continue;
			if (word == "prefab" && tokens.Count >= 2)
				entry.prefab.Set(tokens[1]);
			else if (word == "prefabid" && tokens.Count >= 2)
				entry.prefabId = Id(tokens[1]);
			else if (word == "prefabkeep")
			{
				for (int i = 1; i < tokens.Count; i++)
					entry.keep.Add(new .(tokens[i]));
			}
			else if ((word == "component" || word == "data") && tokens.Count >= 2)
			{
				block = new Block();
				entry.blocks.Add(block);
				block.key.Set(tokens[1]);
				block.head.Set(scope $"{word} {tokens[1]}");
				if (word == "component")
				{
					block.enabled.Set(tokens.Count >= 4 ? tokens[3] : "1");
					block.unknown = ComponentRegistry.Find(tokens[1]) == null && HandleComponents.Find(tokens[1]) == null;
				}
				else
					block.unknown = DataComponents.Find(tokens[1]) == null;
			}
			else if (word == "field" && block != null && tokens.Count >= 2)
			{
				if (tokens[1] == "fieldOverrides" && block.head == "component Tallow.CSharpBehaviour")
				{
					// Its place among the lines; the values follow.
					AddField(block.fields, "fieldOverrides", "");
					if (tokens.Count >= 3)
					{
						for (let value in tokens[2].Split('\n', .RemoveEmptyEntries))
						{
							let tab = value.IndexOf('\t');
							AddField(block.fields, scope $"={tab < 0 ? value : value.Substring(0, tab)}", value);
						}
					}
					continue;
				}
				if (tokens[1] == "scriptType" && tokens.Count >= 3 && block.head == "component Tallow.CSharpBehaviour")
					block.key.Set(tokens[2]);
				// The names of a script's references and the objects are one thing: they go by their place.
				if (tokens[1] == "referenceTargets")
				{
					if (let names = block.Find("referenceNames"))
					{
						names.line..Append('\n').Append(line);
						continue;
					}
				}
				AddField(block.fields, tokens[1], line);
			}
			else
				AddField(entry.lines, word, line);
		}
		// Number what an object has several of.
		for (let item in entries)
		{
			for (int i < item.blocks.Count)
			{
				int before = 0;
				for (int j < i)
					if (item.blocks[j].head == item.blocks[i].head && SameKey(item.blocks[j].key, item.blocks[i].key)) before++;
				if (before > 0)
					item.blocks[i].key.AppendF("#{}", before + 1);
			}
		}
	}

	static bool SameKey(StringView numbered, StringView key) =>
		numbered == key || (numbered.StartsWith(key) && numbered[key.Length] == '#');

	static void AddField(List<Field> fields, StringView name, StringView line)
	{
		let field = new Field();
		field.name.Set(name);
		field.line.Set(line);
		fields.Add(field);
	}

	static uint32 Id(StringView text) => uint32.Parse(text) case .Ok(let value) ? value : 0;

	// Comparing and merging

	/// The prefab as this placed object would have it: with the placed objects' ids (new ones for objects it does not have
	/// yet), written by this build, so that the two can be compared line by line. Each entry's prefabId is set.
	static bool Expected(StringView prefab, Dictionary<uint32, uint32> ids, List<Entry> expected)
	{
		let scene = scope Scene();
		let made = scope List<GameObject>();
		if (!SceneSerializer.LoadObjects(scene, prefab, made, ids) || made.IsEmpty)
			return false;
		let text = scope String();
		SceneSerializer.SaveObjectTree(made[0], text);
		Parse(text, scope .(), expected);
		let back = scope Dictionary<uint32, uint32>();
		for (let pair in ids)
			back[pair.value] = pair.key;
		for (let entry in expected)
		{
			entry.prefab.Clear();
			ClearAndDeleteItems!(entry.keep);
			if (!back.TryGetValue(entry.id, out entry.prefabId))
				return false;
		}
		return true;
	}

	/// Which placed object is which of the prefab's, and a new id for each of the prefab's that is not placed.
	static void MatchIds(StringView prefab, List<Entry> members, ref uint32 nextId, Dictionary<uint32, uint32> ids)
	{
		for (let member in members)
			ids[member.prefabId] = member.id;
		for (let line in prefab.Split('\n'))
		{
			if (!line.StartsWith("object "))
				continue;
			var parts = line.Split(' ', .RemoveEmptyEntries);
			parts.GetNext().IgnoreError();
			let id = Id(parts.GetNext().GetValueOrDefault());
			if (!ids.ContainsKey(id))
				ids[id] = nextId++;
		}
	}

	/// Lists on a placed object, and the objects in it, what differs from the prefab.
	/// asPrefab: gets the objects as the prefab has them.
	static void Record(Entry root, List<Entry> members, StringView prefab, List<Entry> asPrefab = null)
	{
		uint32 next = 1;
		for (let member in members)
			next = Math.Max(next, member.id + 1);
		let ids = scope Dictionary<uint32, uint32>();
		MatchIds(prefab, members, ref next, ids);
		let own = scope List<Entry>();
		defer { ClearAndDeleteItems!(own); }
		let expected = asPrefab ?? own;
		if (!Expected(prefab, ids, expected))
			return;
		for (let member in members)
			ClearAndDeleteItems!(member.keep);
		for (let wanted in expected)
		{
			let member = Member(members, wanted.prefabId);
			if (member == null)
			{
				root.Keep(scope $"-{wanted.prefabId}");
				continue;
			}
			if (member != root)
			{
				if (member.parent != wanted.parent) member.Keep("parent");
				if (member.name != wanted.name) member.Keep("name");
			}
			if (member.active != wanted.active) member.Keep("active");
			for (let line in wanted.lines)
				if (member.FindLine(line.name)?.line != line.line && !(member == root && line.name == "transform")) member.Keep(line.name);
			for (let line in member.lines)
				if (wanted.FindLine(line.name) == null) member.Keep(line.name);
			for (let block in wanted.blocks)
			{
				let own = member.Find(block.key);
				if (own == null)
				{
					member.Keep(scope $"-{block.key}");
					continue;
				}
				if (own.unknown || block.unknown)
					continue;
				if (own.enabled != block.enabled) member.Keep(scope $"{block.key}/enabled");
				for (let field in block.fields)
					if (own.Find(field.name)?.line != field.line) member.Keep(scope $"{block.key}:{field.name}");
				for (let field in own.fields)
					if (block.Find(field.name) == null) member.Keep(scope $"{block.key}:{field.name}");
			}
			for (let block in member.blocks)
				if (wanted.Find(block.key) == null) member.Keep(scope $"+{block.key}");
		}
	}

	/// What is changed on a placed object, or one in it: the keys that "prefabkeep" has, and for a script's references
	/// ("Class:field") the object that each changed one has in the prefab.
	public static void Changes(GameObject object, HashSet<String> keys, Dictionary<String, uint32> references)
	{
		let placed = RootOf(object);
		if (placed == null)
			return;
		if (!sBase.TryGetValueAlt(placed.PrefabLink.path, let prefab))
			return;
		let entries = scope List<Entry>(), expected = scope List<Entry>();
		defer { ClearAndDeleteItems!(entries); ClearAndDeleteItems!(expected); }
		Parse(SceneSerializer.SaveObjectTree(placed, .. scope .()), scope .(), entries);
		if (entries.IsEmpty)
			return;
		let members = scope List<Entry>();
		Collect(entries, 0, members, scope .());
		Record(entries[0], members, prefab, expected);
		for (let member in members)
		{
			if (member.id != object.Id)
				continue;
			for (let key in member.keep)
				keys.Add(new .(key));
			let wanted = Member(expected, member.prefabId);
			for (let block in member.blocks)
			{
				let other = wanted?.Find(block.key)?.Find("referenceNames");
				let own = block.Find("referenceNames");
				if (other == null || own == null || other.line == own.line)
					continue;
				let here = scope Dictionary<String, uint32>(), there = scope Dictionary<String, uint32>();
				defer { for (let key in here.Keys) delete key; for (let key in there.Keys) delete key; }
				ReadReferences(own.line, here);
				ReadReferences(other.line, there);
				for (let pair in here)
					if (!there.TryGetValue(pair.key, let target) || target != pair.value)
						references[new $"{block.key}:{pair.key}"] = there.GetValueOrDefault(pair.key);
				for (let pair in there)
					if (!here.ContainsKey(pair.key)) references[new $"{block.key}:{pair.key}"] = pair.value;
			}
		}
	}

	/// A script's reference lines ("field referenceNames a;b", "field referenceTargets 2 7 -1 9 -1"): each name's object.
	static void ReadReferences(StringView lines, Dictionary<String, uint32> targets)
	{
		let tokens = scope List<StringView>();
		let storage = scope List<String>();
		defer { ClearAndDeleteItems!(storage); }
		for (let line in lines.Split('\n'))
			SceneSerializer.Tokenize(line, tokens, storage);
		// field referenceNames "a;b" field referenceTargets count id index id index
		if (tokens.Count < 6)
			return;
		int at = 6;
		for (let name in tokens[2].Split(';', .RemoveEmptyEntries))
		{
			targets[new .(name)] = at < tokens.Count ? Id(tokens[at]) : 0;
			at += 2;
		}
	}

	/// The objects in each prefab that are prefabs placed in it.
	static Dictionary<String, HashSet<uint32>> sNested = new .() ~ DeleteDictionaryAndKeysAndValues!(_);

	/// Whether an object of a placed prefab is itself a prefab, placed in that one's file.
	public static bool IsNested(StringView path, uint32 id)
	{
		if (!sNested.TryGetValueAlt(path, var nested))
		{
			nested = new .();
			sNested[new .(path)] = nested;
			if (sBase.TryGetValueAlt(path, let text))
			{
				uint32 current = 0;
				for (let line in text.Split('\n'))
				{
					if (line.StartsWith("object "))
					{
						var parts = line.Split(' ', .RemoveEmptyEntries);
						parts.GetNext().IgnoreError();
						current = Id(parts.GetNext().GetValueOrDefault());
					}
					else if (line.StartsWith("prefab "))
						nested.Add(current);
				}
			}
		}
		return nested.Contains(id);
	}

	static void ForgetNested()
	{
		for (let item in sNested)
		{
			delete item.key;
			delete item.value;
		}
		sNested.Clear();
	}

	static Entry Member(List<Entry> members, uint32 prefabId)
	{
		for (let member in members)
			if (member.prefabId == prefabId) return member;
		return null;
	}

	/// The placed object as the prefab has it now, but for what it keeps.
	static void Merge(Entry root, List<Entry> members, List<Entry> others, StringView prefab, ref uint32 nextId, String output)
	{
		let ids = scope Dictionary<uint32, uint32>();
		MatchIds(prefab, members, ref nextId, ids);
		let expected = scope List<Entry>();
		defer { ClearAndDeleteItems!(expected); }
		if (!Expected(prefab, ids, expected))
		{
			for (let member in members) output.Append(member.raw);
			return;
		}
		// What the prefab no longer has goes, and what was deleted here (with all it had under it) does not come back.
		let there = scope HashSet<uint32>();
		there.Add(root.id);
		for (let wanted in expected)
		{
			if (wanted.prefabId == root.prefabId)
				continue;
			let member = Member(members, wanted.prefabId);
			if (member == null && (root.Keeps(scope $"-{wanted.prefabId}") || !there.Contains(wanted.parent)))
				continue;
			there.Add(wanted.id);
		}
		for (let other in others)
			there.Add(other.id);
		for (let wanted in expected)
		{
			if (!there.Contains(wanted.id))
				continue;
			let member = Member(members, wanted.prefabId);
			let isRoot = member == root;
			let keeps = member != null ? member : scope:: Entry();
			var parent = isRoot ? root.parent : keeps.Keeps("parent") ? member.parent : wanted.parent;
			if (!isRoot && !there.Contains(parent))
				parent = root.id;
			output.AppendF("object {} parent {} active {} name {}\n", wanted.id, parent, keeps.Keeps("active") ? member.active : wanted.active,
				SceneSerializer.Quote(isRoot || keeps.Keeps("name") ? member.name : wanted.name, .. scope .()));
			// The order SceneSerializer writes them in.
			for (let name in StringView[?]("folder", "transform", "poseowner", "layer", "tags", "worlds", "alwaysloaded"))
			{
				let own = keeps.Keeps(name) || (isRoot && name == "transform");
				if (let line = (own ? member : wanted).FindLine(name))
					output..Append(line.line).Append('\n');
			}
			if (isRoot)
				output.AppendF("prefab {}\n", SceneSerializer.Quote(root.prefab, .. scope .()));
			output.AppendF("prefabid {}\n", wanted.prefabId);
			WriteKeep(keeps, output);
			for (let block in wanted.blocks)
			{
				let own = member?.Find(block.key);
				if (own == null)
				{
					if (!keeps.Keeps(scope $"-{block.key}"))
						WriteBlock(block, null, null, output);
				}
				else if (own.unknown || block.unknown)
					WriteBlock(own, null, null, output);
				else
					WriteBlock(block, own, keeps, output);
			}
			if (member != null)
			{
				for (let block in member.blocks)
					if (wanted.Find(block.key) == null && (block.unknown || member.Keeps(scope $"+{block.key}")))
						WriteBlock(block, null, null, output);
			}
		}
		for (let other in others)
		{
			if (!there.Contains(other.parent))
			{
				other.raw.Replace(scope $"object {other.id} parent {other.parent} ", scope $"object {other.id} parent {root.id} ");
				other.parent = root.id;
			}
		}
	}

	static void WriteKeep(Entry entry, String output)
	{
		if (entry.keep.IsEmpty)
			return;
		output.Append("prefabkeep");
		for (let key in entry.keep)
		{
			output.Append(' ');
			SceneSerializer.Quote(key, output);
		}
		output.Append('\n');
	}

	/// A component as the prefab has it, with the placed object's own values where it keeps them.
	static void WriteBlock(Block block, Block own, Entry keeps, String output)
	{
		output.Append(block.head);
		if (!block.enabled.IsEmpty)
			output.AppendF(" enabled {}", (own != null && keeps.Keeps(scope $"{block.key}/enabled")) ? own.enabled : block.enabled);
		output.Append('\n');
		bool Kept(Field field) => own != null && keeps.Keeps(scope $"{block.key}:{field.name}");
		for (let field in block.fields)
		{
			if (field.name.StartsWith('='))
				continue;
			if (field.name == "fieldOverrides")
			{
				// In the order they have here, so that an object nothing changed on reads the same.
				let values = scope String();
				if (own != null)
				{
					for (let value in own.fields)
					{
						if (!value.name.StartsWith('='))
							continue;
						if (let used = Kept(value) ? value : block.Find(value.name))
							values..Append(used.line).Append('\n');
					}
				}
				for (let value in block.fields)
					if (value.name.StartsWith('=') && (own == null || (own.Find(value.name) == null && !Kept(value))))
						values..Append(value.line).Append('\n');
				output.AppendF("field fieldOverrides {}\n", SceneSerializer.Quote(values, .. scope .()));
				continue;
			}
			if (let used = Kept(field) ? own.Find(field.name) : field)
				output..Append(used.line).Append('\n');
		}
	}

	/// The objects under entries[at], which come right after it; and of those, which are of its prefab.
	static int Collect(List<Entry> entries, int at, List<Entry> members, List<Entry> others)
	{
		let root = entries[at];
		let inside = scope HashSet<uint32>();
		// Those of a prefab placed inside this one are its own.
		let foreign = scope HashSet<uint32>();
		let seen = scope HashSet<uint32>();
		inside.Add(root.id);
		members.Add(root);
		seen.Add(root.prefabId);
		int end = at + 1;
		for (; end < entries.Count && inside.Contains(entries[end].parent); end++)
		{
			let entry = entries[end];
			inside.Add(entry.id);
			// A duplicate of one of them was added here: the first is the prefab's.
			if (!entry.prefab.IsEmpty || foreign.Contains(entry.parent) || entry.prefabId == 0 || !seen.Add(entry.prefabId))
			{
				if (!entry.prefab.IsEmpty || foreign.Contains(entry.parent))
					foreign.Add(entry.id);
				others.Add(entry);
			}
			else
				members.Add(entry);
		}
		return end;
	}

	static void RecordAll(List<Entry> entries)
	{
		for (int i < entries.Count)
		{
			let root = entries[i];
			if (root.prefab.IsEmpty)
				continue;
			if (!sBase.TryGetValueAlt(root.prefab, let prefab))
				continue;
			let members = scope List<Entry>();
			Collect(entries, i, members, scope .());
			Record(root, members, prefab);
		}
	}

	static void MergeAll(List<Entry> entries, ref uint32 nextId, bool remember, String output)
	{
		for (int i = 0; i < entries.Count;)
		{
			let root = entries[i];
			let prefab = scope String();
			if (root.prefab.IsEmpty || !ReadPrefab(root.prefab, prefab))
			{
				output.Append(root.raw);
				i++;
				continue;
			}
			if (remember)
				SetBase(root.prefab, prefab);
			let members = scope List<Entry>();
			let others = scope List<Entry>();
			i = Collect(entries, i, members, others);
			Merge(root, members, others, prefab, ref nextId, output);
			// Objects added to it, which may be placed prefabs themselves.
			MergeAll(others, ref nextId, remember, output);
		}
	}

	/// Makes the linked objects in a scene, cell or prefab file's text follow their prefabs. True when it changed.
	/// reset: a placed object that is to keep nothing that was changed on it, but for its name, its place and the objects
	/// added to it. resetKey: the object, which may be one in a placed one, only stops keeping this value.
	public static bool Update(String text, ref uint32 nextId, bool remember = false, uint32 reset = 0, StringView resetKey = default)
	{
		if (!text.Contains("\nprefab "))
			return false;
		let preamble = scope String();
		let entries = scope List<Entry>();
		defer { ClearAndDeleteItems!(entries); }
		Parse(text, preamble, entries);
		let before = scope Dictionary<uint32, String>();
		for (let entry in entries)
		{
			nextId = Math.Max(nextId, entry.id + 1);
			before[entry.id] = scope:: String(entry.raw);
		}
		for (int i < entries.Count)
		{
			if (reset == 0 || entries[i].id != reset)
				continue;
			if (!resetKey.IsEmpty)
			{
				for (let key in entries[i].keep)
				{
					if (key != resetKey)
						continue;
					delete key;
					@key.Remove();
				}
				break;
			}
			let members = scope List<Entry>();
			Collect(entries, i, members, scope .());
			for (let member in members)
				ClearAndDeleteItems!(member.keep);
		}
		let merged = scope String(preamble);
		MergeAll(entries, ref nextId, remember, merged);
		// Only another order of the same objects is no change.
		let after = scope List<Entry>();
		defer { ClearAndDeleteItems!(after); }
		Parse(merged, scope .(), after);
		bool same = after.Count == before.Count;
		for (let entry in after)
		{
			if (!same)
				break;
			same = before.TryGetValue(entry.id, let old) && old == entry.raw;
		}
		if (same)
			return false;
		text.Set(merged);
		return true;
	}

	/// Notes on each linked object of the open scene what was changed on it, by its scene's text.
	public static void RecordLive(Scene scene, StringView text)
	{
		if (!text.Contains("\nprefab "))
			return;
		let entries = scope List<Entry>();
		defer { ClearAndDeleteItems!(entries); }
		Parse(text, scope .(), entries);
		RecordAll(entries);
		for (let entry in entries)
		{
			let link = scene.FindById(entry.id)?.PrefabLink;
			if (link == null)
				continue;
			link.keep.Clear();
			WriteKeep(entry, link.keep);
			link.keep.TrimEnd();
		}
	}

	// Placing and files

	/// Places a prefab that stays linked to its file.
	public static GameObject Place(Scene scene, StringView path)
	{
		let text = scope String();
		if (!ReadPrefab(path, text))
		{
			Log.Error(scope $"Prefab not found: {path}");
			return null;
		}
		let made = scope List<GameObject>();
		let root = SceneSerializer.Instantiate(scene, text, made);
		if (root == null)
			return null;
		if (root.Transform.Parent != null)
			root.Transform.SetParent(null, false);
		int at = 0;
		for (let line in text.Split('\n'))
		{
			if (!line.StartsWith("object ") || at >= made.Count)
				continue;
			var parts = line.Split(' ', .RemoveEmptyEntries);
			parts.GetNext().IgnoreError();
			Link(made[at++], "", Id(parts.GetNext().GetValueOrDefault()));
		}
		root.PrefabLink.path.Set(path);
		SetBase(path, text);
		return root;
	}

	static void Link(GameObject gameObject, StringView path, uint32 id)
	{
		delete gameObject.PrefabLink;
		gameObject.PrefabLink = new .();
		gameObject.PrefabLink.path.Set(path);
		gameObject.PrefabLink.id = id;
	}

	/// An object just saved as a prefab becomes the first one placed from it.
	public static void LinkSaved(GameObject root, StringView path)
	{
		void Add(GameObject gameObject)
		{
			if (gameObject.Transient)
				return;
			Link(gameObject, "", gameObject.Id);
			for (let child in gameObject.Transform.Children)
				Add(child.GameObject);
		}
		Add(root);
		root.PrefabLink.path.Set(path);
		let text = scope String();
		if (ReadPrefab(path, text))
			SetBase(path, text);
	}

	/// Links an object that is a copy of a prefab to its file, as it is: what differs is taken as changed on it. Objects in
	/// it go by their names, and by their order where several under one parent share a name.
	public static bool LinkTo(GameObject root, StringView path)
	{
		let text = scope String();
		if (!ReadPrefab(path, text))
		{
			Log.Error(scope $"Prefab not found: {path}");
			return false;
		}
		let entries = scope List<Entry>();
		defer { ClearAndDeleteItems!(entries); }
		Parse(text, scope .(), entries);
		if (entries.IsEmpty)
			return false;
		void Match(GameObject gameObject, uint32 id)
		{
			Link(gameObject, "", id);
			let used = scope HashSet<GameObject>();
			for (let entry in entries)
			{
				if (entry.parent != id)
					continue;
				for (let child in gameObject.Transform.Children)
				{
					let inner = child.GameObject;
					// One with a link of its own stays what it is.
					if (inner.Transient || inner.PrefabLink != null || inner.Name != entry.name || !used.Add(inner))
						continue;
					Match(inner, entry.id);
					break;
				}
			}
		}
		Match(root, entries[0].id);
		root.PrefabLink.path.Set(path);
		SetBase(path, text);
		return true;
	}

	/// The object becomes one of its own, as it is. Prefabs placed inside it stay linked.
	public static void Unlink(GameObject root)
	{
		DeleteAndNullify!(root.PrefabLink);
		void Clear(GameObject gameObject)
		{
			for (let child in gameObject.Transform.Children)
			{
				let inner = child.GameObject;
				if (inner.PrefabLink != null && !inner.PrefabLink.path.IsEmpty)
					continue;
				DeleteAndNullify!(inner.PrefabLink);
				Clear(inner);
			}
		}
		Clear(root);
	}

	/// The object placed from a prefab that this one is, or is in. Null: none.
	public static GameObject RootOf(GameObject gameObject)
	{
		for (var at = gameObject?.Transform; at != null; at = at.Parent)
			if (at.GameObject.PrefabLink != null && !at.GameObject.PrefabLink.path.IsEmpty)
				return at.GameObject;
		return null;
	}

	/// Makes every scene, streamed cell and prefab file of the project follow the prefabs placed in it.
	public static void UpdateProject()
	{
		let files = scope List<String>();
		defer { ClearAndDeleteItems!(files); }
		AssetDatabase.GetReferencingFiles(files);
		// Prefabs first, until those placed in others have gone all the way up (ones placed in each other stop it).
		for (int pass < 8)
		{
			bool changed = false;
			for (let file in files)
				if (file.EndsWith(".tprefab", .OrdinalIgnoreCase) && UpdateFile(file, null)) changed = true;
			if (!changed)
				break;
		}
		for (let file in files)
		{
			if (!file.EndsWith(".tscene", .OrdinalIgnoreCase))
				continue;
			uint32 next = 0;
			UpdateFile(file, &next);
			let folder = scope String(file, 0, file.Length - ".tscene".Length);
			folder.Append(".cells/");
			for (let cell in files)
				if (cell.EndsWith(".tcell", .OrdinalIgnoreCase) && cell.StartsWith(folder)) UpdateCell(file, cell, ref next);
		}
	}

	/// nextId: of a scene, the id its next object gets (0 to begin with; it is read from the file).
	static bool UpdateFile(StringView path, uint32* nextId)
	{
		let text = scope String();
		if (File.ReadAllText(path, text, true) case .Err)
			return false;
		uint32 next = NextIdIn(text);
		let changed = Update(text, ref next);
		if (nextId != null)
			*nextId = next;
		if (!changed)
			return false;
		SetNextIdIn(text, next);
		return Write(path, text);
	}

	static void UpdateCell(StringView scene, StringView cell, ref uint32 next)
	{
		let text = scope String();
		if (File.ReadAllText(cell, text, true) case .Err)
			return;
		let before = next;
		if (!Update(text, ref next))
			return;
		// The scene first: an id must never be given out twice, should the cell then not be written.
		if (next != before)
		{
			let main = scope String();
			if (File.ReadAllText(scene, main, true) case .Err)
				return;
			SetNextIdIn(main, next);
			if (!Write(scene, main))
				return;
		}
		if (!Write(cell, text))
			return;
		// What is seen of the cell from afar.
		let world = scope String();
		if (File.ReadAllText(scene, world, true) case .Err || !WorldStreamer.RemakeStandIn(world, cell, text))
			Log.Error(scope $"Could not make the distant stand-in of {cell} again; save its world to do so.");
	}

	static bool Write(StringView path, StringView text)
	{
		if (SceneFormat.CanOverwrite(path) && SceneDocumentFile.Write(path, text))
			return true;
		Log.Error(scope $"Could not update the prefabs placed in {path}.");
		return false;
	}

	static uint32 NextIdIn(StringView text)
	{
		for (let line in text.Split('\n'))
			if (line.StartsWith("nextid ")) return Id(line.Substring(7)..Trim());
		return 1;
	}

	static void SetNextIdIn(String text, uint32 next)
	{
		for (let line in text.Split('\n'))
		{
			if (!line.StartsWith("nextid "))
				continue;
			let start = line.Ptr - text.Ptr;
			let length = line.Length;
			text.Remove(start, length);
			text.Insert(start, scope $"nextid {next}");
			return;
		}
	}
}

extension EditorApp
{
	uint32 mStashedNextId;
	List<String> mLinkablePrefabs = new .() ~ DeleteContainerAndItems!(_);

	/// Makes the open scene's placed prefabs follow their files, after noting what was changed on them.
	void UpdateLinkedPrefabs()
	{
		bool any = false;
		for (let object in mScene.Objects)
		{
			if (object.PrefabLink != null && !object.PrefabLink.path.IsEmpty && !object.IsDestroyed)
			{
				any = true;
				break;
			}
		}
		if (!any || mPlay != .Edit)
			return;
		RecordLinkedPrefabs();
		let before = scope String();
		SceneSerializer.Save(mScene, before);
		let after = scope String(before);
		uint32 next = mScene.NextId;
		if (!PrefabLinks.Update(after, ref next, true))
			return;
		mScene.NextId = next;
		ApplySnapshot(before, after);
		mDirty = true;
		ResetUndo();
	}

	/// What is changed on the object in the Inspector (PrefabLinks.Changes), found again once an edit to it is finished.
	HashSet<String> mPrefabChanges = new .() ~ DeleteContainerAndItems!(_);
	Dictionary<String, uint32> mPrefabReferences = new .() ~ DeleteDictionaryAndKeys!(_);
	uint32 mPrefabChangesFor;
	bool mPrefabChangesStale;
	/// The component whose fields are being drawn, by its name there.
	String mPrefabBlock = new .() ~ delete _;

	void UpdatePrefabChanges(GameObject gameObject)
	{
		let edit = mPlay == .Edit;
		if (edit && mPrefabChangesFor == gameObject.Id && (!mPrefabChangesStale || ImGui.IsAnyItemActive()))
			return;
		mPrefabChangesFor = edit ? gameObject.Id : 0;
		mPrefabChangesStale = false;
		ClearAndDeleteItems!(mPrefabChanges);
		for (let key in mPrefabReferences.Keys)
			delete key;
		mPrefabReferences.Clear();
		if (!edit || PrefabLinks.RootOf(gameObject) == null)
			return;
		Foliage.SyncAll(mScene);
		PrefabLinks.Changes(gameObject, mPrefabChanges, mPrefabReferences);
	}

	/// What BeginProperty marks a field of the component being drawn with.
	StringView PrefabChange(StringView field) =>
		(!mPrefabBlock.IsEmpty && !mPrefabChanges.IsEmpty && mPrefabChanges.Contains(scope $"{mPrefabBlock}:{field}")) ? "the prefab" : "";

	void SetPrefabBlock(GameObject gameObject, int index)
	{
		StringView Name(Component component)
		{
			if (let script = component as CSharpBehaviour)
				return script.scriptType;
			return ComponentRegistry.Find(component.GetType())?.fullName ?? "";
		}
		mPrefabBlock.Set(Name(gameObject.Components[index]));
		int before = 0;
		for (int i < index)
			if (Name(gameObject.Components[i]) == mPrefabBlock) before++;
		if (before > 0)
			mPrefabBlock.AppendF("#{}", before + 1);
	}

	/// One value of the object in the Inspector goes back to the prefab's, before the next frame is drawn: it makes the
	/// object again.
	void ResetPrefabValue(StringView key)
	{
		mPrefabToReset = mPrefabChangesFor;
		mPrefabKeyToReset.Set(key);
	}

	/// A placed prefab takes its file's values for all that was changed on it; with a key, one object for that value.
	void ResetToPrefab(GameObject placed, StringView key = default)
	{
		RecordLinkedPrefabs();
		let before = scope String();
		SceneSerializer.Save(mScene, before);
		let after = scope String(before);
		uint32 next = mScene.NextId;
		if (!PrefabLinks.Update(after, ref next, true, placed.Id, key))
			return;
		mScene.NextId = next;
		ApplySnapshot(before, after);
		MarkDirty();
	}

	/// The project's prefabs; choosing one links the selected objects that are not linked yet.
	void DrawLinkToPrefabMenu()
	{
		if (!ImGui.BeginMenu("Link to Prefab"))
			return;
		if (ImGui.IsWindowAppearing())
		{
			ClearAndDeleteItems!(mLinkablePrefabs);
			let files = scope List<String>();
			defer { ClearAndDeleteItems!(files); }
			AssetDatabase.GetReferencingFiles(files);
			for (let file in files)
				if (file.EndsWith(".tprefab", .OrdinalIgnoreCase)) mLinkablePrefabs.Add(Assets.MakeRelative(file, .. new .()));
			mLinkablePrefabs.Sort(scope (a, b) => a.CompareTo(b, true));
		}
		if (mLinkablePrefabs.IsEmpty)
			ImGui.TextDisabled("This project has no prefabs.");
		for (let path in mLinkablePrefabs)
		{
			if (!ImGui.MenuItem(path))
				continue;
			let ids = scope List<uint32>(mAlsoSelected.GetEnumerator());
			ids.Add(mSelectedId);
			for (let id in ids)
			{
				let object = mScene.FindById(id);
				if (object != null && !object.IsFolder && PrefabLinks.RootOf(object) == null && PrefabLinks.LinkTo(object, path))
					MarkDirty();
			}
			RecordLinkedPrefabs();
		}
		ImGui.EndMenu();
	}

	void RecordLinkedPrefabs()
	{
		let text = scope String();
		Foliage.SyncAll(mScene);
		SceneSerializer.Save(mScene, text);
		PrefabLinks.RecordLive(mScene, text);
	}
}
