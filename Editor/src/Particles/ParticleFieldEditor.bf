using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

extension EditorApp
{
	/// Draws one emitter's settings, as ParticleEmitter.Visit goes through them.
	class ParticleFieldEditor : ParticleFields
	{
		public const float LabelWidth = 130;

		EditorApp mApp;
		ParticleEffect mEffect;
		ParticleEmitter mEmitter;
		/// The settings under the current header belong to a section that is off.
		bool mOff;
		/// The setting to put back to its default once all are drawn.
		String mReset = new .() ~ delete _;
		/// The ranges whose two numbers were linked or unlinked by hand; others are linked while they are equal.
		Dictionary<String, bool> mLinked = new .() ~ DeleteDictionaryAndKeys!(_);
		public ParticleCurveState mCurve;
		public int mGradientStop;

		public void Forget()
		{
			for (let key in mLinked.Keys)
				delete key;
			mLinked.Clear();
			mGradientStop = 0;
		}

		public void Draw(EditorApp app, ParticleEffect effect, int index)
		{
			mApp = app;
			mEffect = effect;
			mEmitter = effect.emitters[index];
			mOff = false;
			mReset.Clear();
			ImGui.PushID((int32)index);
			ImGui.SeparatorText(scope String(mEmitter.name).CStr());
			ImGui.PopID();
			mEmitter.Visit(this);
			if (!mReset.IsEmpty)
				Reset(mReset);
		}

		/// Takes one setting from a fresh emitter, by way of its line of text.
		void Reset(StringView key)
		{
			let text = scope String();
			scope ParticleEmitter().Visit(scope ParticleFieldWriter(text));
			for (var line in text.Split('\n', .RemoveEmptyEntries))
			{
				line.Trim();
				if (line != key && !line.StartsWith(scope $"{key} "))
					continue;
				let reader = scope ParticleFieldReader();
				reader.Add(line);
				// The reader empties the bursts when it has no line for them.
				let bursts = scope List<ParticleBurst>();
				bursts.AddRange(mEmitter.bursts);
				mEmitter.Visit(reader);
				if (key != "bursts")
				{
					mEmitter.bursts.Clear();
					mEmitter.bursts.AddRange(bursts);
				}
				return;
			}
		}

		/// Settings that do nothing with the other choices as they are.
		bool Hidden(StringView key)
		{
			let e = mEmitter;
			switch (key)
			{
			case "shapeRadius": return e.shape == .Point || e.shape == .Box;
			case "shapeAngle": return e.shape != .Cone;
			case "shapeSize": return e.shape != .Box;
			case "fromSurface": return e.shape == .Point;
			case "mesh": return e.look != .Mesh;
			case "stretch": return e.look != .Stretched;
			case "turbulenceSize": return e.turbulence == 0;
			case "pullPoint": return e.pull == 0;
			case "triggerEmitter", "triggerCount", "inheritSpeed": return e.trigger == .Itself;
			case "rate", "bursts": return !e.StartsItself;
			default: return false;
			}
		}

		public override bool Section(StringView key, StringView label, StringView tip, ref bool on)
		{
			ImGui.PushID(scope String(key).CStr());
			if (ImGui.Checkbox("##on", ref on) && on)
				ImGui.SetNextItemOpen(true, ImGui.Cond.Always);
			ParticleTip(scope String(tip).CStr());
			ImGui.SameLine();
			let dim = !on;
			if (dim)
				ImGui.PushStyleColor(ImGui.Col.Text, EditorTheme.TextDim);
			let open = ImGui.CollapsingHeader(scope String(label).CStr());
			if (dim)
				ImGui.PopStyleColor();
			ParticleTip(scope String(tip).CStr());
			ImGui.PopID();
			mOff = !on;
			return open;
		}

		public override bool Group(StringView key, StringView label)
		{
			mOff = false;
			ImGui.PushID(scope String(key).CStr());
			let open = ImGui.CollapsingHeader(scope String(label).CStr(), key == "shape" ? 0 : ImGui.TreeFlags.DefaultOpen);
			ImGui.PopID();
			return open;
		}

		/// The label with its tip and Reset. False when the setting is hidden; else End must follow.
		bool Begin(StringView key, StringView label, StringView tip)
		{
			if (Hidden(key))
				return false;
			ImGui.PushID(scope String(key).CStr());
			ImGui.BeginDisabled(mOff);
			ImGui.AlignTextToFramePadding();
			ImGui.Text(label);
			if (ImGui.IsItemHovered(ImGui.HoveredFlags.ForTooltip))
				ImGui.SetTooltip(scope $"{tip}\nRight-click to reset.");
			if (ImGui.BeginPopupContextItem("reset"))
			{
				if (ImGui.MenuItem("Reset to default"))
					mReset.Set(key);
				ImGui.EndPopup();
			}
			ImGui.SameLine(LabelWidth);
			ImGui.SetNextItemWidth(-1);
			return true;
		}

		void End()
		{
			ImGui.EndDisabled();
			ImGui.PopID();
		}

		static float DragSpeed(float value) => Math.Max(Math.Abs(value) * 0.01f, 0.01f);
		static float Checked(float value, float min, float max) => value.IsNaN ? min : Math.Clamp(value, min, max);

		public override void Float(StringView key, StringView label, StringView tip, ref float value, float min, float max)
		{
			if (!Begin(key, label, tip))
				return;
			if (ImGui.DragFloat("##v", ref value, DragSpeed(value), min, max))
				value = Checked(value, min, max);
			End();
		}

		public override void Int(StringView key, StringView label, StringView tip, ref int32 value, int32 min, int32 max)
		{
			if (!Begin(key, label, tip))
				return;
			if (ImGui.DragInt("##v", ref value, Math.Max(value * 0.01f, 0.1f), min, max))
				value = Math.Clamp(value, min, max);
			End();
		}

		public override void Bool(StringView key, StringView label, StringView tip, ref bool value)
		{
			if (!Begin(key, label, tip))
				return;
			ImGui.Checkbox("##v", ref value);
			End();
		}

		public override void Choice(StringView key, StringView label, StringView tip, ref int32 value, Span<StringView> names)
		{
			if (!Begin(key, label, tip))
				return;
			if (ImGui.BeginCombo("##v", scope String(names[Math.Clamp(value, 0, names.Length - 1)]).CStr()))
			{
				for (int i < names.Length)
				{
					if (ImGui.Selectable(scope String(names[i]).CStr(), i == value))
						value = (int32)i;
				}
				ImGui.EndCombo();
			}
			End();
		}

		public override void Range(StringView key, StringView label, StringView tip, ref ParticleRange value, float min, float max)
		{
			if (!Begin(key, label, tip))
				return;
			bool linked = value.min == value.max;
			if (mLinked.TryGetValueAlt(key, let chosen))
				linked = chosen;
			let width = (ImGui.GetContentRegionAvail().x - 52) * 0.5f;
			ImGui.SetNextItemWidth(width);
			if (ImGui.DragFloat("##min", ref value.min, DragSpeed(value.min), min, max))
			{
				value.min = Checked(value.min, min, max);
				value.max = linked ? value.min : Math.Max(value.min, value.max);
			}
			ParticleTip("Lowest");
			ImGui.SameLine(0, 4);
			ImGui.SetNextItemWidth(width);
			if (ImGui.DragFloat("##max", ref value.max, DragSpeed(value.max), min, max))
			{
				value.max = Checked(value.max, min, max);
				value.min = linked ? value.max : Math.Min(value.min, value.max);
			}
			ParticleTip("Highest. Each particle gets a number between the two.");
			ImGui.SameLine(0, 4);
			if (linked)
				ImGui.PushStyleColor(ImGui.Col.Button, EditorTheme.Accent);
			let toggle = ImGui.Button("=", .(40, 0));
			if (linked)
				ImGui.PopStyleColor();
			ParticleTip(linked ? "Every particle gets the same number. Click to pick between two." : "Click to make both the same.");
			if (toggle)
			{
				if (!linked)
					value.max = value.min;
				if (mLinked.TryGetAlt(key, let stored, ?))
					mLinked[stored] = !linked;
				else
					mLinked[new String(key)] = !linked;
			}
			End();
		}

		public override void Vector(StringView key, StringView label, StringView tip, ref Vector3 value)
		{
			if (!Begin(key, label, tip))
				return;
			if (ImGui.DragFloat3("##v", ref value, 0.05f))
				value = .(Checked(value.x, -1e6f, 1e6f), Checked(value.y, -1e6f, 1e6f), Checked(value.z, -1e6f, 1e6f));
			End();
		}

		public override void Curve(StringView key, StringView label, StringView tip, ParticleCurve value)
		{
			if (!Begin(key, label, tip))
				return;
			ParticleCurveEditor(value, ref mCurve, mOff);
			End();
		}

		public override void Gradient(StringView key, StringView label, StringView tip, ParticleGradient value)
		{
			if (!Begin(key, label, tip))
				return;
			ParticleGradientEditor(value, ref mGradientStop, mOff);
			End();
		}

		public override void Bursts(StringView key, StringView label, StringView tip, List<ParticleBurst> value)
		{
			if (!Begin(key, label, tip))
				return;
			ImGui.BeginDisabled(value.Count >= ParticleEmitter.MaxBursts);
			if (ImGui.Button("Add"))
				value.Add(.() { time = 0, count = 20, repeats = 1, interval = 0.5f });
			ImGui.EndDisabled();
			int remove = -1;
			if (!value.IsEmpty && ImGui.BeginTable("bursts", 5))
			{
				ImGui.TableSetupColumn("At (s)");
				ImGui.TableSetupColumn("How many");
				ImGui.TableSetupColumn("Times");
				ImGui.TableSetupColumn("Every (s)");
				ImGui.TableSetupColumn("##remove", ImGui.ColumnFlags.WidthFixed, 64);
				ImGui.TableHeadersRow();
				for (int i < value.Count)
				{
					var burst = ref value[i];
					ImGui.PushID((int32)i);
					ImGui.TableNextColumn();
					ImGui.SetNextItemWidth(-1);
					if (ImGui.DragFloat("##time", ref burst.time, 0.01f, 0, 1000, "%.2f"))
						burst.time = Checked(burst.time, 0, 1000);
					ImGui.TableNextColumn();
					ImGui.SetNextItemWidth(-1);
					if (ImGui.DragInt("##count", ref burst.count, 1, 0, 100000))
						burst.count = Math.Clamp(burst.count, 0, 100000);
					ImGui.TableNextColumn();
					ImGui.SetNextItemWidth(-1);
					if (ImGui.DragInt("##repeats", ref burst.repeats, 0.1f, 1, 1000))
						burst.repeats = Math.Clamp(burst.repeats, 1, 1000);
					ImGui.TableNextColumn();
					ImGui.SetNextItemWidth(-1);
					ImGui.BeginDisabled(burst.repeats <= 1);
					if (ImGui.DragFloat("##every", ref burst.interval, 0.01f, 0.01f, 1000, "%.2f"))
						burst.interval = Checked(burst.interval, 0.01f, 1000);
					ImGui.EndDisabled();
					ImGui.TableNextColumn();
					if (ImGui.Button("Remove"))
						remove = i;
					ImGui.PopID();
				}
				ImGui.EndTable();
			}
			if (remove >= 0)
				value.RemoveAt(remove);
			End();
		}

		public override void Asset(StringView key, StringView label, StringView tip, String value, StringView kind)
		{
			if (!Begin(key, label, tip))
				return;
			if (kind == "texture")
				TextureChoice(value);
			else
				mApp.DrawAssetPicker(value, kind);
			End();
		}

		/// The engine's particle pictures and the project's images in one list; images can be dragged onto it.
		void TextureChoice(String value)
		{
			let open = ImGui.BeginCombo("##v", value.IsEmpty ? (char8*)"None" : value.CStr());
			if (open)
			{
				if (ImGui.Selectable("None", value.IsEmpty))
					value.Clear();
				let folder = scope $"{Project.Current.EngineRoot}/Engine/assets/particles";
				for (let entry in System.IO.Directory.EnumerateFiles(folder))
				{
					let file = entry.GetFileName(.. scope .());
					if (!IsImageFile(file))
						continue;
					let name = scope $"builtin:particle/{System.IO.Path.GetFileNameWithoutExtension(file, .. scope .())}";
					if (ImGui.Selectable(name.CStr(), value == name))
						value.Set(name);
				}
				ImGui.Separator();
				mApp.DrawAssetChoices(Assets.ProjectPath, "texture", value);
				ImGui.EndCombo();
			}
			else if (ImGui.BeginDragDropTarget())
			{
				let payload = ImGui.AcceptDragDropPayload("ASSET");
				if (payload != null && IsImageFile(.((char8*)payload.data, payload.dataSize)))
					value.Set(.((char8*)payload.data, payload.dataSize));
				ImGui.EndDragDropTarget();
			}
		}

		public override void Emitter(StringView key, StringView label, StringView tip, String value)
		{
			if (!Begin(key, label, tip))
				return;
			if (ImGui.BeginCombo("##v", value.IsEmpty ? (char8*)"Pick one" : value.CStr()))
			{
				for (let other in mEffect.emitters)
				{
					if (other != mEmitter && ImGui.Selectable(other.name.CStr(), value == other.name))
						value.Set(other.name);
				}
				ImGui.EndCombo();
			}
			End();
		}
	}
}
