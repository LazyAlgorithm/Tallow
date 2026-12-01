using System;
using System.IO;
using System.Collections;

namespace Tallow;

/// D11 headless gate (`--skeleton2d-test`): the `.trig2d` and `.trig2dc` formats, cooking and loading (loose and
/// packed), known-answer poses (hierarchy, weights, IK, transform and limit constraints), skins, draw order,
/// Skeleton2D and the vertices the sprite pass draws.
static class Skeleton2DTest
{
	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D11 skeleton2d: {what}"); }
	}

	static bool Near(float a, float b) => Math.Abs(a - b) < 0.001f;
	static bool Near(Vector2 a, float x, float y) => Near(a.x, x) && Near(a.y, y);
	/// Near, treating angles a whole turn apart as equal.
	static bool Angle(float a, float b) => Math.Abs(Rig2DPose.Wrap(a - b)) < 0.001f;

	// A two-bone arm reaching for (50, 50), a weighted triangle over its elbow and a square on its forearm.
	const String Hero =
		"""
		trig2d 1 0
		ppu 100
		bone "root" "" 0 0 0 1 1 0
		bone "upper" "root" 0 0 0 1 1 50
		bone "lower" "upper" 50 0 0 1 1 50
		bone "reach" "root" 50 50 0 1 1 0
		slot "back" "root" "plate" color 1 0 0 1
		slot "arm" "upper" "arm" color 0 1 0 1
		slot "front" "lower" "plate" color 0 0 1 1
		skin "default"
		region "back" "plate" "" uv 0 0 1 1 at 0 0 0 size 40 20 pivot 0.5 0.5
		mesh "arm" "arm" ""
		v 0 -10 0 1 "upper" 1
		v 100 -10 1 1 "lower" 1
		v 50 10 0.5 0 "upper" 1 "lower" 1
		tri 0 1 2
		region "front" "plate" "" uv 0.25 0.5 0.75 1 at 50 0 0 size 10 10 pivot 0.5 0.5
		skin "gold"
		region "back" "plate" "" uv 0 0 1 1 at 0 0 0 size 60 60 pivot 0.5 0.5
		skin "painted"
		region "back" "badge" "Art/badge.png" uv 0 0 1 1 at 0 0 0 size 8 8 pivot 0 0
		ik "arm" target "reach" mix 1 bend 1 bones "upper" "lower"
		""";

	static String sFolder;
	static void Absolute(StringView name, String path) => path.AppendF("{}/{}", sFolder, name);

	static bool Same(List<uint8> a, List<uint8> b) => a.Count == b.Count && Internal.MemCmp(a.Ptr, b.Ptr, a.Count) == 0;

	static bool Compile(Rig2D rig, StringView text)
	{
		let error = scope String();
		if (rig.Compile(text, error))
			return true;
		Console.WriteLine(scope $"  {error}");
		return false;
	}

	/// The text with one part replaced (which must be in it).
	static void With(StringView text, StringView from, StringView to, String result)
	{
		result.Set(text);
		Check(result.Contains(from), scope $"the test text holds: {from}");
		result.Replace(from, to);
	}

	static void Format()
	{
		let rig = scope Rig2D();
		Check(Compile(rig, Hero), "the rig compiles");
		if (rig.bones.Count != 4 || rig.slots.Count != 3 || rig.skins.Count != 3)
		{
			Check(false, "the rig has its bones, slots and skins");
			return;
		}
		Check(rig.constraints.Count == 1 && rig.pixelsPerUnit == 100 && rig.bones[2].parent == 1 && rig.slots[1].color == Color(0, 1, 0, 1),
			"names, parents and colours are read");
		let mesh = rig.FindSkin("default").Find(1, "arm");
		Check(mesh != null && mesh.vertices.Count == 3 && mesh.vertices[2].count == 2 && mesh.influences[2].weight == 0.5f &&
			Near(mesh.influences[3].local, 0, 10), "weights are normalized and vertices kept in each bone's space");

		let cooked = scope List<uint8>();
		rig.Serialize(cooked);
		let again = scope Rig2D();
		Compile(again, Hero);
		let second = scope List<uint8>();
		again.Serialize(second);
		Check(Same(cooked, second), "cooking is deterministic");
		let windows = scope String("\u{FEFF}");
		windows.Append(Hero);
		windows.Replace("\n", "\r\n");
		let other = scope Rig2D();
		second.Clear();
		Check(Compile(other, windows), "a byte order mark and carriage returns are accepted");
		other.Serialize(second);
		Check(Same(cooked, second), "line endings do not change the cooked rig");

		let loaded = scope Rig2D();
		let error = scope String();
		second.Clear();
		Check(loaded.Parse(cooked, error), scope $"the cooked rig parses: {error}");
		loaded.Serialize(second);
		Check(Same(cooked, second), "cooked round trip is exact");

		bool refused = true;
		for (int i < cooked.Count)
		{
			cooked[i] ^= 0x41;
			refused &= !loaded.Parse(cooked, scope .());
			cooked[i] ^= 0x41;
		}
		Check(refused, "every changed byte is refused");
		for (int length < cooked.Count)
			refused &= !loaded.Parse(.(cooked.Ptr, length), scope .());
		Check(refused, "every truncation is refused");
		// Damage behind a correct checksum must fail or load a rig that is still sound.
		bool sound = true;
		for (int i = 8; i < cooked.Count - 4; i++)
		{
			let changed = scope List<uint8>();
			changed.AddRange(cooked);
			changed[i] ^= 0xFF;
			SealChecksum(changed);
			let probe = scope Rig2D();
			if (probe.Parse(changed, scope .()))
			{
				let pose = scope Rig2DPose();
				pose.Reset(probe);
				pose.Solve(probe);
				let positions = scope List<Vector2>();
				for (let skin in probe.skins)
					for (let attachment in skin.attachments)
						pose.Skin(attachment, positions);
				let bytes = scope List<uint8>();
				probe.Serialize(bytes);
				sound &= scope Rig2D().Parse(bytes, scope .());
			}
		}
		Check(sound, "no changed byte yields an unsound rig");
		let future = scope List<uint8>();
		future.AddRange(cooked);
		future[4] = 2;
		SealChecksum(future);
		error.Clear();
		Check(!loaded.Parse(future, error) && error.Contains("newer"), "a newer cooked format is refused by name");
		second.Clear();
		loaded.Serialize(second);
		Check(Same(cooked, second), "a refused cooked rig changes nothing");

		error.Clear();
		Check(!rig.Compile("trig2d 2 0\nppu 100\n", error) && error.Contains("newer"), "a newer source format is refused by name");
		(StringView, StringView)[?] bad = .(
			("trig2d 1 0", "trig2 1 0"), ("ppu 100", "ppu 0"), ("ppu 100\n", ""),
			("bone \"lower\" \"upper\"", "bone \"lower\" \"missing\""), ("bone \"lower\" \"upper\"", "bone \"upper\" \"root\""),
			("bone \"root\" \"\" 0", "bone \"root\" \"upper\" 0"), ("bone \"root\" \"\" 0 0", "bone \"root\" \"\" nan 0"),
			("slot \"arm\" \"upper\"", "slot \"back\" \"upper\""), ("slot \"arm\" \"upper\"", "slot \"arm\" \"missing\""),
			("\"arm\" color", "\"nothing\" color"), ("skin \"default\"", "skin \"basic\""), ("skin \"gold\"", "skin \"default\""),
			("region \"front\"", "region \"missing\""), ("size 40 20", "size 0 20"), ("\"Art/badge.png\"", "\"../badge.png\""),
			("tri 0 1 2", "tri 0 1 3"), ("tri 0 1 2\n", ""), ("v 50 10 0.5 0 \"upper\" 1", "v 50 10 0.5 0 \"upper\" -1"),
			("v 50 10 0.5 0 \"upper\" 1", "v 50 10 0.5 0 \"lower\" 1"),
			("v 50 10 0.5 0 \"upper\" 1", "v 50 10 0.5 0 \"root\" 1 \"reach\" 1 \"upper\" 1 \"upper\" 1"),
			("v 100 -10 1 1 \"lower\" 1", "v 100 -10 1 1 \"gone\" 1"), ("bone \"reach\" \"root\" 50 50 0 1", "bone \"reach\" \"root\" 50 50 0 0\nwobble"),
			("target \"reach\"", "target \"lower\""), ("target \"reach\"", "target \"missing\""), ("mix 1 bend", "mix 2 bend"),
			("bend 1", "bend 0"), ("bones \"upper\" \"lower\"", "bones \"upper\" \"reach\""),
			("bones \"upper\" \"lower\"", "bones \"upper\" \"missing\""), ("\"upper\" \"root\" 0 0 0 1 1", "\"upper\" \"root\" 0 0 0 2 1"),
			("ik \"arm\"", "limit \"l\" bone \"upper\" range 10 -10\nik \"arm\""),
			("ik \"arm\"", "limit \"l\" bone \"upper\" range 0 361\nik \"arm\""),
			("ik \"arm\"", "transform \"t\" bone \"root\" target \"reach\" mix 1 1 1 offset 0 0 0\nik \"arm\""),
			("ik \"arm\"", "limit \"arm\" bone \"upper\" range 0 1\nik \"arm\""),
			("ik \"arm\"", "slot \"late\" \"root\" \"\"\nik \"arm\""));
		let changed = scope String();
		for (let (from, to) in bad)
		{
			With(Hero, from, to, changed);
			Check(!rig.Compile(changed, scope .()), scope $"rejects '{to}' for '{from}'");
		}
		// A weighted bone with no area cannot bind a vertex.
		With(Hero, "\"lower\" \"upper\" 50 0 0 1 1", "\"lower\" \"upper\" 50 0 0 0 1", changed);
		error.Clear();
		Check(!rig.Compile(changed, error) && error.Contains("no area"), "a flat bone cannot take weights");
		second.Clear();
		rig.Serialize(second);
		Check(Same(cooked, second), "a failed compile changes nothing");
	}

	static void SealChecksum(List<uint8> data)
	{
		let crc = PackFile.Crc32(.(data.Ptr, data.Count - 4));
		for (int i < 4)
			data[data.Count - 4 + i] = (uint8)(crc >> (i * 8));
	}

	static void Poses()
	{
		let rig = scope Rig2D();
		let pose = scope Rig2DPose();
		Check(Compile(rig, "trig2d 1 0\nppu 1\nbone \"a\" \"\" 10 0 90 1 1 0\nbone \"b\" \"a\" 20 0 0 1 1 0\n" +
			"bone \"c\" \"b\" 0 5 -90 1 1 0\nskin \"default\"\n"), "a chain compiles");
		pose.Reset(rig);
		pose.Solve(rig);
		Check(Near(.(pose.world[1].tx, pose.world[1].ty), 10, 20) && Near(.(pose.world[2].tx, pose.world[2].ty), 5, 20) &&
			Near(pose.world[2].Point(.(1, 0)), 6, 20), "children follow their parents' position and rotation");
		pose.local[0].scaleX = 2; pose.local[0].scaleY = 2;
		pose.Solve(rig);
		Check(Near(.(pose.world[1].tx, pose.world[1].ty), 10, 40) && Near(.(pose.world[2].tx, pose.world[2].ty), 0, 40),
			"a parent's scale reaches its children");

		// Linear blend skinning: weights 1:1, 1:3 and a pivot's rotation.
		Check(Compile(rig, "trig2d 1 0\nppu 1\nbone \"left\" \"\" 0 0 0 1 1 0\nbone \"right\" \"\" 100 0 0 1 1 0\n" +
			"slot \"s\" \"left\" \"m\"\nskin \"default\"\nmesh \"s\" \"m\" \"\"\nv 50 0 0 0 \"left\" 1 \"right\" 1\n" +
			"v 50 0 0 0 \"left\" 1 \"right\" 3\nv 50 10 0 0\ntri 0 1 2\n"), "a weighted mesh compiles");
		let mesh = rig.skins[0].attachments[0];
		let positions = scope List<Vector2>();
		pose.Reset(rig);
		pose.Solve(rig);
		pose.Skin(mesh, positions);
		Check(Near(positions[0], 50, 0) && Near(positions[1], 50, 0) && Near(positions[2], 50, 10), "the setup pose gives the authored vertices");
		pose.local[1].y = 40;
		pose.Solve(rig);
		positions.Clear();
		pose.Skin(mesh, positions);
		Check(Near(positions[0], 50, 20) && Near(positions[1], 50, 30) && Near(positions[2], 50, 10),
			"vertices move by their bone weights; one without weights follows the slot's bone");
		pose.local[1].y = 0;
		pose.local[0].rotation = 90;
		pose.Solve(rig);
		positions.Clear();
		pose.Skin(mesh, positions);
		Check(Near(positions[0], 25, 25) && Near(positions[1], 37.5f, 12.5f) && Near(positions[2], -10, 50), "weights blend rotation about each pivot");

		OneBone();
		TwoBone();
		Constraints();
	}

	static void OneBone()
	{
		let rig = scope Rig2D();
		Check(Compile(rig, "trig2d 1 0\nppu 1\nbone \"a\" \"\" 0 0 0 1 1 50\nbone \"t\" \"\" 0 80 0 1 1 0\nskin \"default\"\n" +
			"ik \"i\" target \"t\" mix 1 bend 1 bones \"a\"\n"), "one-bone IK compiles");
		let pose = scope Rig2DPose();
		pose.Reset(rig);
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 90), "one-bone IK turns the bone to its target");
		pose.Reset(rig);
		pose.weights[0] = 0.5f;
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 45), "the weight takes part of the turn");
		pose.Reset(rig);
		pose.local[0].scaleX = -1;
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, -90) && Near(pose.world[0].Point(.(50, 0)), 0, 50), "a mirrored bone still points at the target");
		pose.Reset(rig);
		pose.targets[0] = Vector2(-10, 0);
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 180), "a set point replaces the target bone");
		pose.Reset(rig);
		pose.local[0].rotation = 170;
		pose.targets[0] = Vector2(-10, -1.7633f);
		pose.weights[0] = 0.5f;
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 180), "a partial turn goes the short way round");
	}

	static void TwoBone()
	{
		let rig = scope Rig2D();
		let text = "trig2d 1 0\nppu 1\nbone \"a\" \"\" 0 0 0 1 1 50\nbone \"b\" \"a\" 50 0 0 1 1 50\nbone \"t\" \"\" 50 50 0 1 1 0\n" +
			"skin \"default\"\nik \"i\" target \"t\" mix 1 bend 1 bones \"a\" \"b\"\n";
		Check(Compile(rig, text), "two-bone IK compiles");
		let pose = scope Rig2DPose();
		pose.Reset(rig);
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 0) && Angle(pose.local[1].rotation, 90) && Near(pose.world[1].Point(.(50, 0)), 50, 50),
			"bend 1 turns the second bone counterclockwise");
		let flipped = scope String();
		With(text, "bend 1", "bend -1", flipped);
		Check(Compile(rig, flipped), "the other bend compiles");
		pose.Reset(rig);
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 90) && Angle(pose.local[1].rotation, -90) && Near(pose.world[1].Point(.(50, 0)), 50, 50),
			"bend -1 turns it clockwise");
		pose.Reset(rig);
		pose.targets[0] = Vector2(0, 200);
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 90) && Angle(pose.local[1].rotation, 0) && Near(pose.world[1].Point(.(50, 0)), 0, 100),
			"a point out of reach is pointed at");
		pose.Reset(rig);
		pose.targets[0] = Vector2.Zero;
		pose.Solve(rig);
		Check(Near(pose.world[1].Point(.(50, 0)), 0, 0), "a chain folds onto its own start");
		pose.Reset(rig);
		pose.weights[0] = 0.5f;
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 45) && Angle(pose.local[1].rotation, -45), "the weight mixes both turns");

		// A target moved by the chain it steers is refused.
		let looped = With(text, "target \"t\"", "target \"b\"", .. scope .());
		Check(!rig.Compile(looped, scope .()), "a chain cannot target a bone it moves");
		// The tip reaches the point under mirrored and scaled bones and any parent, bending the way asked.
		float[3] parentRotation = .(0, 35, -120);
		Vector2[3] parentScale = .(.(1, 1), .(2, 0.5f), .(-1.5f, 1));
		bool reached = true, bent = true;
		for (let bend in float[2](1, -1))
		{
			let chain = scope String();
			chain.AppendF("trig2d 1 0\nppu 1\nbone \"base\" \"\" 7 -3 0 1 1 0\nbone \"a\" \"base\" 10 5 20 1 1 30\n" +
				"bone \"b\" \"a\" 30 4 15 1 1 40\nbone \"t\" \"\" 0 0 0 1 1 0\nskin \"default\"\nik \"i\" target \"t\" mix 1 bend {} bones \"a\" \"b\"\n", (int)bend);
			if (!Compile(rig, chain))
			{
				Check(false, "the general chain compiles");
				return;
			}
			for (int parent < 3)
				for (int signs < 16)
					for (let scale in float[2](1, 1.75f))
						for (let angle in float[3](0.3f, 2.0f, -2.5f))
						{
							pose.Reset(rig);
							pose.local[0].rotation = parentRotation[parent];
							pose.local[0].scaleX = parentScale[parent].x;
							pose.local[0].scaleY = parentScale[parent].y;
							pose.local[1].scaleX = (signs & 1) != 0 ? -scale : scale;
							pose.local[1].scaleY = (signs & 2) != 0 ? -scale : scale;
							pose.local[2].scaleX = (signs & 4) != 0 ? -0.8f : 0.8f;
							pose.local[2].scaleY = (signs & 8) != 0 ? -1.3f : 1.3f;
							pose.UpdateWorld(rig);
							let first = scale * Math.Sqrt(30.0f * 30 + 4 * 4);
							let second = scale * 0.8f * 40;
							let near = Math.Abs(first - second);
							let distance = near + 0.6f * (first + second - near);
							// Chosen in the chain's parent space, so it is within reach under any parent.
							let wanted = pose.world[0].Point(.(10 + distance * Math.Cos(angle), 5 + distance * Math.Sin(angle)));
							pose.targets[0] = wanted;
							pose.Solve(rig);
							let tip = pose.world[2].Point(.(40, 0));
							reached &= Math.Abs(tip.x - wanted.x) < 0.01f && Math.Abs(tip.y - wanted.y) < 0.01f;
							pose.world[0].TryInvert(let inverse);
							let joint = inverse.Point(.(pose.world[2].tx, pose.world[2].ty));
							let end = inverse.Point(tip);
							let cross = (joint.x - 10) * (end.y - joint.y) - (joint.y - 5) * (end.x - joint.x);
							bent &= cross * bend > 0;
						}
		}
		Check(reached, "the tip reaches the point whatever the signs, scales and parent");
		Check(bent, "the chain bends the way asked in its parent's space");
	}

	static void Constraints()
	{
		let rig = scope Rig2D();
		let text = "trig2d 1 0\nppu 1\nbone \"p\" \"\" 5 5 30 2 2 0\nbone \"f\" \"p\" 10 0 0 1 1 0\n" +
			"bone \"t\" \"\" 100 40 50 3 1.5 0\nskin \"default\"\ntransform \"copy\" bone \"f\" target \"t\" mix 1 1 1 offset 10 5 -5\n";
		Check(Compile(rig, text), "a transform constraint compiles");
		let pose = scope Rig2DPose();
		pose.Reset(rig);
		pose.Solve(rig);
		let m = pose.world[1];
		Check(Near(.(m.tx, m.ty), 105, 35) && Angle(Math.Atan2(m.b, m.a) * 180 / Math.PI_f, 60) &&
			Near(Math.Sqrt(m.a * m.a + m.b * m.b), 3) && Near(Math.Sqrt(m.c * m.c + m.d * m.d), 1.5f),
			"a transform constraint takes the target's rotation, position and scale with its offsets");
		pose.Reset(rig);
		pose.weights[0] = 0;
		pose.Solve(rig);
		let rest = Vector2(pose.world[1].tx, pose.world[1].ty);
		pose.Reset(rig);
		pose.weights[0] = 0.5f;
		pose.Solve(rig);
		Check(Near(.(pose.world[1].tx, pose.world[1].ty), (rest.x + 105) * 0.5f, (rest.y + 35) * 0.5f) &&
			Near(pose.local[1].scaleX, 1.25f), "a half weight goes half way");

		let limited = "trig2d 1 0\nppu 1\nbone \"a\" \"\" 0 0 0 1 1 10\nbone \"c\" \"a\" 10 0 0 1 1 0\nbone \"t\" \"\" 0 80 0 1 1 0\n" +
			"skin \"default\"\nik \"i\" target \"t\" mix 1 bend 1 bones \"a\"\nlimit \"l\" bone \"a\" range -30 30\n";
		Check(Compile(rig, limited), "a limit compiles");
		pose.Reset(rig);
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 30) && Near(.(pose.world[1].tx, pose.world[1].ty), 8.6603f, 5),
			"constraints apply in file order and children follow");
		pose.Reset(rig);
		pose.weights[0] = 0;
		pose.local[0].rotation = -100;
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, -30), "a limit holds the low end");
		pose.Reset(rig);
		pose.weights[0] = 0;
		pose.local[0].rotation = 380;
		pose.Solve(rig);
		Check(pose.local[0].rotation == 380, "a rotation within the range, a turn on, is left alone");
		pose.Reset(rig);
		pose.weights[0] = 0;
		pose.weights[1] = 0.5f;
		pose.local[0].rotation = 100;
		pose.Solve(rig);
		Check(Angle(pose.local[0].rotation, 65), "a half-weight limit goes half way back");
	}

	static bool WriteFile(StringView name, StringView text)
	{
		return File.WriteAllText(Absolute(name, .. scope .()), text) case .Ok;
	}

	static void Files()
	{
		let error = scope String();
		let path = Absolute("hero.trig2d", .. scope .());
		let cookedPath = scope $"{path}c";
		Check(WriteFile("hero.trig2d", Hero) && Rig2D.Cook(path, error), scope $"cook: {error}");
		let rig = scope Rig2D();
		Compile(rig, Hero);
		let expected = scope List<uint8>();
		rig.Serialize(expected);
		let bytes = scope List<uint8>();
		Check(File.ReadAll(cookedPath, bytes) case .Ok && Same(bytes, expected), "the cooked file is the compiled rig");
		Check(Rig2D.Cook(path, error), "cooking again succeeds");

		// A cooked rig that claims this source but differs shows which of the two was read.
		let marked = scope Rig2D();
		let wide = With(Hero, "ppu 100", "ppu 64", .. scope .());
		Compile(marked, wide);
		marked.sourceCrc = Rig2D.SourceChecksum(Hero);
		let markedBytes = scope List<uint8>();
		marked.Serialize(markedBytes);
		File.WriteAll(cookedPath, markedBytes).IgnoreError();
		let loaded = scope Rig2D();
		error.Clear();
		Check(loaded.Load(path, error) && loaded.pixelsPerUnit == 64 && error.IsEmpty, "a cooked rig matching its source is used");
		WriteFile("hero.trig2d", With(Hero, "ppu 100", "ppu 50", .. scope .()));
		Check(loaded.Load(path, error) && loaded.pixelsPerUnit == 50 && error.IsEmpty, "a stale cooked rig gives way to the source");
		File.WriteAll(cookedPath, Span<uint8>(markedBytes.Ptr, markedBytes.Count / 2)).IgnoreError();
		Check(loaded.Load(path, error) && loaded.pixelsPerUnit == 50 && !error.IsEmpty, "a damaged cooked rig gives way to the source, with a reason");
		File.Delete(path).IgnoreError();
		error.Clear();
		Check(!loaded.Load(path, error) && !error.IsEmpty && loaded.pixelsPerUnit == 50, "a damaged cooked rig alone does not load");
		File.WriteAll(cookedPath, expected).IgnoreError();
		error.Clear();
		Check(loaded.Load(path, error) && loaded.pixelsPerUnit == 100, "a cooked rig loads without its source");

		SpriteAssets.Invalidate();
		let warnings = SpriteAssets.WarningCount;
		Check(Rig2D.Get("missing.trig2d") == null && Rig2D.Get("missing.trig2d") == null && SpriteAssets.WarningCount == warnings + 1,
			"a missing rig warns once");
		Check(Rig2D.Get("hero.trig2d") != null && Rig2D.Get("hero.trig2d") === Rig2D.Get("hero.trig2d"), "rigs are cached");

		let staging = Absolute("staging", .. scope .());
		Directory.CreateDirectory(scope $"{staging}/Assets/Rigs").IgnoreError();
		WriteFile("staging/Assets/Rigs/good.trig2d", Hero);
		Check(Rig2D.CookFolder(staging) == 0 && File.Exists(scope $"{staging}/Assets/Rigs/good.trig2dc"), "the export step cooks every rig");
		WriteFile("staging/Assets/Rigs/bad.trig2d", "trig2d 1 0\n");
		Check(Rig2D.CookFolder(staging) == 1 && !File.Exists(scope $"{staging}/Assets/Rigs/bad.trig2dc"), "a rig that does not compile fails the step");
	}

	/// The camera the render checks use, and everything it needs to gather.
	class Stage
	{
		public Scene scene = new .() ~ delete _;
		public RenderView view = new .(11) ~ delete _;
		public CameraData camera = .();
		public Frustum frustum;
		public GameObject actor;

		public this(StringView rig)
		{
			camera.view = Matrix4.LookAt(.(0, 0, -10), .Zero, .(0, 1, 0));
			camera.projection = Matrix4.Ortho(-5, 5, -5, 5, 0.1f, 100, false);
			frustum = Frustum(camera.projection * camera.view, false);
			actor = scene.CreateGameObject("hero");
			actor.Transform.Position = .(1, 2, 0);
			actor.AddComponent<Skeleton2D>().rig = rig;
		}

		public Skeleton2D Skeleton => actor.GetComponent<Skeleton2D>();
		public bool Gather() => SpritePass.Gather(scene, camera, frustum, view);
	}

	/// The gathered vertex at a rig-space point of the actor at (1, 2, 0), 100 units a metre.
	static bool At(int32 vertex, float x, float y)
	{
		if (vertex >= SpritePass.VertexCount)
			return false;
		let p = SpritePass.VertexPositionAt(vertex);
		return Near(p.x, 1 + x / 100) && Near(p.y, 2 + y / 100) && Near(p.z, 0);
	}

	static bool Colored(int32 vertex, Color color) => vertex < SpritePass.VertexCount && SpritePass.VertexColorAt(vertex) == color.ToABGR();

	/// The draw order as the first vertex colour of each of three draws: r back, g arm, b front.
	static void Order(String result)
	{
		for (int32 i < SpritePass.GatheredCount)
		{
			let slot = SpritePass.SortKeyAt(i).slot;
			result.AppendF("{};", slot - (1 << 20));
		}
		int32 vertex = 0;
		while (vertex < SpritePass.VertexCount)
		{
			if (Colored(vertex, .(1, 0, 0, 1))) { result.Append('r'); vertex += 6; }
			else if (Colored(vertex, .(0, 1, 0, 1))) { result.Append('g'); vertex += 3; }
			else if (Colored(vertex, .(0, 0, 1, 1))) { result.Append('b'); vertex += 6; }
			else { result.Append('?'); break; }
		}
	}

	/// The posed hero's fifteen vertices, with skin weights applied and the slots in setup order.
	static void CheckHero(StringView what)
	{
		Check(SpritePass.GatheredCount == 3 && SpritePass.VertexCount == 15 && SpritePass.BatchCount == 1, scope $"{what}: three draws in one batch");
		if (SpritePass.VertexCount != 15)
			return;
		Check(At(0, -20, -10) && At(1, 20, -10) && At(2, 20, 10) && At(5, -20, 10), scope $"{what}: the region on the root");
		Check(At(6, 0, -10) && At(7, 60, 50) && At(8, 45, 5), scope $"{what}: the mesh follows the IK arm by its weights");
		Check(At(9, 55, 45) && At(10, 55, 55) && At(11, 45, 55) && At(14, 45, 45), scope $"{what}: the region rides the forearm");
		Check(Near(SpritePass.VertexUvAt(7).x, 1) && Near(SpritePass.VertexUvAt(8).y, 0) && SpritePass.VertexUvAt(9) == Vector2(0.25f, 1) &&
			SpritePass.VertexUvAt(11) == Vector2(0.75f, 0.5f), scope $"{what}: texture coordinates");
		let order = Order(.. scope .());
		Check(order == "0;1;2;rgb", scope $"{what}: draw order {order}");
	}

	static void Rendering()
	{
		WriteFile("hero.trig2d", Hero);
		SpriteAssets.Invalidate();
		let stage = scope Stage("hero.trig2d");
		Check(stage.Gather(), "the gather finds the skeleton");
		CheckHero("loose");
		let first = scope List<Vector3>();
		for (int32 i < SpritePass.VertexCount)
			first.Add(SpritePass.VertexPositionAt(i));
		stage.Gather();
		bool same = first.Count == SpritePass.VertexCount;
		for (int32 i = 0; same && i < SpritePass.VertexCount; i++)
			same = first[i] == SpritePass.VertexPositionAt(i);
		Check(same, "posing again gives the same vertices");

		var skeleton = stage.Skeleton;
		Check(skeleton.BonePosition("lower", let bone) && Near(bone, 50, 0), "a bone's posed position");
		Check(skeleton.BoneWorldPosition("lower", let world) && Near(world.x, 1.5f) && Near(world.y, 2), "a bone's scene position");
		Check(Near(skeleton.WorldToRig(.(1.5f, 2.5f, 0)), 50, 50), "a scene point in rig units");
		let bounds = skeleton.WorldBounds;
		Check(Near(bounds.min.x, 0.8f) && Near(bounds.min.y, 1.9f) && Near(bounds.max.x, 1.6f) && Near(bounds.max.y, 2.55f), "the posed bounds");

		Check(skeleton.SetIKTarget("arm", .(200, 0)) && stage.Gather() && At(7, 100, -10), "a set IK point moves the arm");
		Check(skeleton.ClearIKTarget("arm") && stage.Gather() && At(7, 60, 50), "clearing it follows the bone again");
		Check(skeleton.SetBonePosition("reach", .(0, 100)) && stage.Gather() && At(7, 10, 100), "moving the target bone steers the IK");
		Check(skeleton.ResetBone("reach") && !skeleton.ResetBone("reach") && skeleton.SetConstraintWeight("arm", 0) &&
			stage.Gather() && At(7, 100, -10), "a constraint can be switched off");
		Check(skeleton.SetBoneRotation("upper", 90) && stage.Gather() && At(6, 10, 0) && At(7, 10, 100), "a bone can be turned");
		Check(skeleton.SetBoneScale("root", .(2, 2)) && stage.Gather() && At(6, 20, 0), "a bone can be scaled");
		skeleton.ResetPose();
		stage.Gather();
		CheckHero("after reset");
		Check(!skeleton.SetBoneRotation("missing", 0) && !skeleton.SetBoneRotation("upper", float.NaN) && !skeleton.SetIKTarget("missing", .Zero) &&
			!skeleton.SetConstraintWeight("missing", 1) && !skeleton.SetAttachment("missing", "") && !skeleton.SetAttachment("arm", "plate") &&
			!skeleton.MoveSlot("missing", 0) && !skeleton.BonePosition("missing", ?), "unknown names and bad numbers are refused");

		skeleton.skin = "gold";
		Check(stage.Gather() && At(0, -30, -30) && At(2, 30, 30) && At(7, 60, 50) && SpritePass.VertexCount == 15,
			"a skin swaps its attachment and takes the rest from the default");
		skeleton.skin = "painted";
		Check(stage.Gather() && SpritePass.VertexCount == 15 && At(0, -20, -10) && skeleton.SetAttachment("back", "badge"),
			"an attachment another skin has can be chosen");
		skeleton.skin = "";
		Check(stage.Gather() && SpritePass.VertexCount == 9, "a skin without the chosen attachment shows nothing in the slot");
		Check(skeleton.ResetAttachment("back") && stage.Gather() && SpritePass.VertexCount == 15, "the setup attachment returns");
		Check(skeleton.SetAttachment("arm", "") && stage.Gather() && SpritePass.VertexCount == 12 && Order(.. scope .()) == "0;2;rb",
			"a slot can be emptied");
		skeleton.ResetAttachment("arm");
		let warnings = SpriteAssets.WarningCount;
		skeleton.skin = "silver";
		Check(stage.Gather() && stage.Gather() && At(0, -20, -10) && SpriteAssets.WarningCount == warnings + 1,
			"an unknown skin warns once and shows the default");
		skeleton.skin = "";

		Check(skeleton.MoveSlot("front", 0) && stage.Gather() && Order(.. scope .()) == "0;1;2;brg" && At(0, 55, 45), "a slot moves behind the rest");
		Check(skeleton.MoveSlot("back", 2) && stage.Gather() && Order(.. scope .()) == "0;1;2;bgr", "moves apply in order");
		Check(skeleton.MoveSlot("front", 99) && stage.Gather() && Order(.. scope .()) == "0;1;2;grb", "moving a slot again replaces its move");
		skeleton.ResetDrawOrder();
		stage.Gather();
		CheckHero("setup order");

		skeleton.color = .(0.5f, 1, 1, 0.5f);
		Check(stage.Gather() && Colored(0, .(0.5f, 0, 0, 0.5f)) && Colored(6, .(0, 1, 0, 0.5f)), "the colour multiplies each slot's");
		skeleton.color = .(1, 1, 1, 0);
		Check(!stage.Gather(), "a transparent skeleton draws nothing");
		skeleton.color = .White;

		// The whole skeleton sorts with sprites by layer and order.
		let sprite = stage.scene.CreateGameObject("sprite");
		sprite.AddComponent<SpriteRenderer>().sortingOrder = 1;
		sprite.GetComponent<SpriteRenderer>().size = .(1, 1);
		Check(stage.Gather() && SpritePass.GatheredCount == 4 && SpritePass.SortKeyAt(3).id == sprite.Id, "a higher sprite draws over it");
		skeleton.sortingOrder = 2;
		Check(stage.Gather() && SpritePass.SortKeyAt(0).id == sprite.Id, "raising its order draws it over the sprite");
		skeleton.sortingLayer = -1;
		Check(stage.Gather() && SpritePass.SortKeyAt(3).id == sprite.Id, "a lower layer draws first");
		skeleton.sortingLayer = 0;
		skeleton.sortingOrder = 0;
		stage.scene.Destroy(sprite);

		stage.actor.Transform.Position = .(30, 0, 0);
		Check(!stage.Gather() && SpritePass.VertexCount == 0, "a skeleton out of view is culled");
		// Culling follows the pose, not the object.
		skeleton.SetBonePosition("root", .(-3000, 0));
		Check(stage.Gather() && SpritePass.VertexCount == 15, "a pose that reaches into view is drawn");
		skeleton.ResetPose();
		stage.actor.Transform.Position = .(1, 2, 0);
		stage.camera.renderMask = .Meshes;
		Check(!stage.Gather(), "a Meshes-only camera draws no skeleton");
		stage.camera.renderMask = .Sprites;
		stage.actor.SetActive(false);
		Check(!stage.Gather(), "an inactive object draws nothing");
		stage.actor.SetActive(true);

		// Changes are by name and survive a reload; play stop drops them.
		skeleton.SetConstraintWeight("arm", 0);
		skeleton.MoveSlot("front", 0);
		WriteFile("hero.trig2d", With(Hero, "\"lower\" \"upper\" 50 0", "\"lower\" \"upper\" 40 0", .. scope .()));
		SpriteAssets.Invalidate();
		Check(stage.Gather() && Order(.. scope .()) == "0;1;2;brg" && At(0, 85, -5) && At(13, 100, -10), "changes hold across a reload of the rig");
		Skeleton2D.StopAll(stage.scene);
		WriteFile("hero.trig2d", Hero);
		SpriteAssets.Invalidate();
		stage.Gather();
		CheckHero("after play stops");

		skeleton.skin = "gold";
		skeleton.sortingOrder = 4;
		skeleton.textureFilter = .Point;
		let saved = SceneSerializer.Save(stage.scene, .. scope .());
		let restored = scope Scene();
		Check(SceneSerializer.Load(restored, saved), "load the saved scene");
		let back = restored.Find("hero").GetComponent<Skeleton2D>();
		Check(back && back.rig == "hero.trig2d" && back.skin == "gold" && back.sortingOrder == 4 && back.textureFilter == .Point,
			"the settings survive a scene round trip");

		let states = ComponentState<Skeleton2DState>.Count;
		stage.actor.RemoveComponent<Skeleton2D>();
		Check(ComponentState<Skeleton2DState>.Count == states - 1 && !stage.Gather(), "removing the component frees its state");
	}

	/// The cooked rig loaded from a mounted pack, posed and drawn.
	static void Packed()
	{
		if (AssetPack.Mounted)
		{
			Console.WriteLine("D11 skeleton2d packed checks SKIP: packs are already mounted");
			return;
		}
		let rig = scope Rig2D();
		Compile(rig, Hero);
		let cooked = scope List<uint8>();
		rig.Serialize(cooked);
		let source = scope String(Hero);
		let files = scope List<(StringView name, Span<uint8> data)>();
		// Cooked alone, and beside its source.
		files.Add(("only.trig2dc", Span<uint8>(cooked.Ptr, cooked.Count)));
		files.Add(("both.trig2dc", Span<uint8>(cooked.Ptr, cooked.Count)));
		files.Add(("both.trig2d", Span<uint8>((uint8*)source.Ptr, source.Length)));
		let pack = Absolute("rigs.tpak", .. scope .());
		Check(PackFile.Write(pack, files) case .Ok, "write the pack");
		// Nothing exists loose under this folder.
		let root = Absolute("packed-root", .. scope .());
		Check(AssetPack.Mount(pack, root), "mount the pack");
		defer AssetPack.UnmountAll();
		let project = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(root);
		SpriteAssets.Invalidate();
		for (let name in StringView[2]("only.trig2d", "both.trig2d"))
		{
			let error = scope String();
			let loaded = scope Rig2D();
			let bytes = scope List<uint8>();
			Check(loaded.Load(scope $"{root}/{name}", error) && error.IsEmpty, scope $"load {name} from the pack: {error}");
			loaded.Serialize(bytes);
			Check(Same(bytes, cooked), scope $"{name} is the cooked rig");
			let stage = scope Stage(name);
			stage.Gather();
			CheckHero(name);
		}
		Assets.ProjectPath.Set(project);
		SpriteAssets.Invalidate();
	}

	public static int Run()
	{
		sFailed = 0; sChecks = 0;
		let folder = Path.GetTempPath(.. scope .());
		folder.AppendF("tallow-d11-skeleton2d-{}", DateTime.UtcNow.Ticks);
		Directory.CreateDirectory(folder).IgnoreError();
		sFolder = folder;
		let project = scope String(Assets.ProjectPath);
		Assets.ProjectPath.Set(folder);
		SpriteAssets.Invalidate();
		Format();
		Poses();
		Files();
		Rendering();
		Packed();
		Assets.ProjectPath.Set(project);
		SpriteAssets.Invalidate();
		Directory.DelTree(folder).IgnoreError();
		Console.WriteLine(scope $"D11 skeleton2d {sChecks} checks RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		return sFailed;
	}
}
