using System;
using System.Collections;

namespace Tallow;

/// `--animator-test`: no window. An Animator plays the clips a rigged model carries as it does .tanim files, and in a
/// session (a host, a guest and one who joins late, in one process) what one machine does to an object only it has
/// never lands on somebody else's object.
static class AnimatorTest
{
	const uint16 Port = 47843;
	const String Rig = "animator-test/rig.glb", Wave = "animator-test/wave.tanim", Door = "animator-test/door.tcontroller", Layered = "animator-test/layered.tcontroller";

	static int sFailed, sChecks;

	static void Check(bool ok, StringView what)
	{
		sChecks++;
		if (ok)
			return;
		sFailed++;
		Console.WriteLine(scope $"FAIL: animator: {what}");
	}

	/// A model made in code, with its hips at 1 m in "Idle" and at 2 m in "Walk" (both a second long); a .tanim clip
	/// lifting them by 5 m; and a controller going between the three.
	static void MakeAssets()
	{
		let model = new SkinnedModel();
		SkinnedModel.Joint hips = default;
		hips.name = new .("hips");
		hips.parent = -1;
		hips.restRotation = .Identity;
		hips.restScale = .One;
		hips.inverseBind = .Identity;
		hips.parentWorld = .Identity;
		model.Joints.Add(hips);
		for (int height = 1; height <= 2; height++)
		{
			let clip = new SkinnedModel.Clip();
			clip.name.Set(height == 1 ? "Idle" : "Walk");
			clip.duration = 1;
			clip.frames = 31;
			clip.data = new float[31 * 10];
			for (int f < 31)
			{
				clip.data[f * 10 + 1] = height;
				clip.data[f * 10 + 6] = clip.data[f * 10 + 7] = clip.data[f * 10 + 8] = clip.data[f * 10 + 9] = 1;
			}
			model.Clips.Add(clip);
		}
		for (int v < 3)
		{
			model.Positions.Add(.(v, v % 2, 0));
			model.Normals.Add(.(0, 0, 1));
			model.Colors.Add(0xFFFFFFFF);
			model.UVs.Add(.Zero);
			for (int k < 4)
			{
				model.JointIndices.Add(0);
				model.Weights.Add(k == 0 ? 1 : 0);
			}
			model.Indices.Add((uint32)v);
		}
		SkinnedModel.[Friend]sCache[new .(Rig)] = model;

		let wave = AnimationClip.Create(Wave, "wave");
		wave.AddTrack("hips").SetKey(0, .(0, 5, 0), .Zero, .One);

		let door = new AnimatorController();
		door.AddParameter("level", .Float);
		door.AddState("Shut", "Idle");
		door.AddState("Lifted", Wave);
		door.AddState("Open", "Walk");
		AnimatorController.[Friend]sCache[new .(Door)] = door;

		let layered = new AnimatorController();
		layered.AddState("Stand", "Idle");
		layered.AddLayer("Upper").weight = 0.25f;
		layered.AddState("Rest", "Idle").layer = 1;
		layered.AddState("Wave", "Walk").layer = 1;
		AnimatorController.[Friend]sCache[new .(Layered)] = layered;
	}

	static GameObject Person(Scene scene, StringView name, StringView clip = "")
	{
		let person = scene.CreateGameObject(name);
		var skinned = person.AddComponent<SkinnedMeshRenderer>();
		skinned.model = Rig;
		skinned.clip = clip;
		skinned.exposeBones = true;
		person.AddComponent<Animator>();
		return person;
	}

	static Animator AnimatorOf(GameObject person) => person.GetComponent<Animator>();
	static StringView Shown(GameObject person) => person.GetComponent<SkinnedMeshRenderer>().CurrentClip;
	static float Hips(GameObject person) => person.GetComponent<SkinnedMeshRenderer>().Bone("hips").LocalPosition.y;
	static bool Near(float a, float b) => Math.Abs(a - b) < 0.01f;

	static void Frames(Scene scene, float seconds)
	{
		for (int i < (int)Math.Round(seconds * 60))
		{
			Time.DeltaTime = 1 / 60.0f;
			scene.Update();
		}
	}

	static void Alone()
	{
		let scene = scope Scene();
		let person = Person(scene, "asked");
		let left = Person(scene, "left alone");
		let named = Person(scene, "renderer's choice", "Walk");
		let chosen = Person(scene, "animator's choice");
		var chosenAnimator = AnimatorOf(chosen);
		chosenAnimator.defaultClip.Set("Walk");
		scene.StartPlay();

		// Before the first frame, as from a script's Start.
		var animator = AnimatorOf(person);
		Check(animator.HasClip("Walk") && animator.HasClip("Idle") && !animator.HasClip("Fly"), "it has the model's clips, and no others");
		animator.Play("Walk");
		Frames(scene, 0.5f);
		Check(Shown(person) == "Walk" && animator.CurrentClip == "Walk" && Near(Hips(person), 2), scope $"a model's clip asked for before the first frame plays ('{animator.CurrentClip}', hips at {Hips(person)})");
		Check(Shown(left) == "Idle", "one nobody asks anything starts with the Animator's default clip");
		Check(Shown(named) == "Walk", "the clip its renderer names is not replaced by the Animator's default");
		Check(Shown(chosen) == "Walk", "a default clip can be the model's");
		animator.Play("Idle");
		Frames(scene, 0.5f);
		Check(animator.CurrentClip == "Idle" && Near(Hips(person), 1), "and another later");
		animator.Play("Fly");
		Check(animator.CurrentClip == "Idle", "a clip nobody has changes nothing");

		// The end of a clip, at the Animator's speed.
		var skinned = person.GetComponent<SkinnedMeshRenderer>();
		skinned.loop = false;
		animator.speed = 0;
		animator.Play("Walk", 0);
		Frames(scene, 2);
		Check(!animator.IsFinished, "at speed 0 a model's clip stands still");
		animator.speed = 2;
		Frames(scene, 0.4f);
		Check(!animator.IsFinished, "at speed 2 a second's clip is not over after 0.4 seconds");
		Frames(scene, 0.2f);
		Check(animator.IsFinished, "but is after 0.6");
		animator.speed = 1;
		skinned.loop = true;

		// Between .tanim clips and the model's.
		let mixed = scene.CreateGameObject("mixed");
		var mixedSkinned = mixed.AddComponent<SkinnedMeshRenderer>();
		mixedSkinned.model = Rig;
		mixedSkinned.exposeBones = true;
		var mixedAnimator = mixed.AddComponent<Animator>();
		mixedAnimator.clips.Set(Wave);
		mixedAnimator.Play("wave", 0);
		Frames(scene, 0.2f);
		Check(mixedAnimator.CurrentClip == "wave" && Hips(mixed) > 4, scope $"a .tanim clip poses a model made while playing (hips at {Hips(mixed)})");
		mixedAnimator.Play("Walk", 0);
		Frames(scene, 0.2f);
		Check(mixedAnimator.CurrentClip == "Walk" && Near(Hips(mixed), 2), scope $"the model's clip takes over from a .tanim one ('{mixedAnimator.CurrentClip}', hips at {Hips(mixed)})");
		mixedAnimator.Play("wave", 0);
		Frames(scene, 0.2f);
		Check(mixedAnimator.CurrentClip == "wave" && Hips(mixed) > 4, "and hands back");

		let door = Person(scene, "door");
		var doorAnimator = AnimatorOf(door);
		doorAnimator.controller.Set(Door);
		doorAnimator.SetFloat("level", 3);
		Frames(scene, 0.2f);
		Check(doorAnimator.CurrentState == "Shut" && doorAnimator.GetFloat("level") == 3, "a parameter set before the first frame is kept");
		doorAnimator.CrossFade("Lifted", 0);
		Frames(scene, 0.2f);
		let lifted = Hips(door);
		doorAnimator.CrossFade("Open", 0);
		Frames(scene, 0.2f);
		Check(lifted > 4 && doorAnimator.CurrentClip == "Walk" && Near(Hips(door), 2), scope $"a controller goes from a .tanim state to one of the model's clips (hips at {lifted}, then {Hips(door)})");
		scene.StopPlay();
	}

	/// The things that are in the scene file, so on every machine with the same ids.
	static void Furnish(Scene scene)
	{
		Person(scene, "guard");
		AnimatorOf(Person(scene, "waver")).clips.Set(Wave);
		AnimatorOf(Person(scene, "door")).controller.Set(Door);
		AnimatorOf(Person(scene, "sentry")).controller.Set(Layered);
		let radio = scene.CreateGameObject("radio");
		radio.AddComponent<AudioSource>();
		radio.AddComponent<MeshRenderer>();
	}

	/// Something a machine makes for itself once the session is on: everything the host could change by mistake.
	static GameObject Own(Scene scene, StringView name)
	{
		let own = Person(scene, name, "Idle");
		AnimatorOf(own).controller.Set(Door);
		own.AddComponent<AudioSource>();
		if (!own.HasComponent<MeshRenderer>())
			own.AddComponent<MeshRenderer>();
		return own;
	}

	static void Turn(Span<Scene> scenes, int ticks)
	{
		for (int i < ticks)
		{
			for (let scene in scenes)
			{
				if (scene.Network == null)
					continue;
				Time.DeltaTime = Time.FixedDeltaTime;
				scene.FixedUpdate();
				scene.Update();
			}
			SDL.SDL_DelayNS(1000000);
		}
	}

	static NetworkManager Join(Scene scene, bool host)
	{
		scene.StartPlay();
		scene.Update();
		let network = new NetworkManager(scene);
		scene.Network = network;
		Check(host ? network.StartServer(Port, true) : network.StartClient("127.0.0.1", Port), "the session starts");
		return network;
	}

	static void WaitFor(Scene joining, Span<Scene> scenes)
	{
		for (int i = 0; i < 500 && !joining.Network.IsConnected; i++)
			Turn(scenes, 10);
		Check(joining.Network.IsConnected, "somebody joins");
		Turn(scenes, 60);
	}

	static bool Untouched(GameObject own)
	{
		let animator = AnimatorOf(own);
		return Shown(own) == "Idle" && animator.CurrentState == "Shut" && animator.GetFloat("level") == 0
			&& own.GetComponent<AudioSource>().audioClip.IsEmpty && own.GetComponent<MeshRenderer>().material.IsEmpty;
	}

	static void Together()
	{
		NetworkManager.RegisterPrefab("Animator Test Player", new (scene) => Person(scene, "player"));
		let hostScene = scope Scene(), guestScene = scope Scene(), lateScene = scope Scene();
		let scenes = Scene[?](hostScene, guestScene, lateScene);
		for (let scene in scenes)
			Furnish(scene);
		Join(hostScene, true);
		Join(guestScene, false);
		WaitFor(guestScene, scenes);

		// Each makes something of its own: the ids are the same, the things are not.
		let hostOwn = Own(hostScene, "the host's own"), guestOwn = Own(guestScene, "the guest's own");
		Check(hostOwn.Id == guestOwn.Id, scope $"they have the same id ({hostOwn.Id}, {guestOwn.Id})");
		Turn(scenes, 20);
		Check(Untouched(guestOwn), "the guest's own starts as it was made");

		// What everybody has follows the host.
		AnimatorOf(hostScene.Find("guard")).Play("Walk");
		AnimatorOf(hostScene.Find("waver")).Play("wave", 0);
		Turn(scenes, 30);
		Check(Hips(guestScene.Find("waver")) > 4, "a .tanim clip plays everywhere");
		AnimatorOf(hostScene.Find("waver")).Play("Walk", 0);
		AnimatorOf(hostScene.Find("door")).CrossFade("Open");
		AnimatorOf(hostScene.Find("door")).SetFloat("level", 7);
		AnimatorOf(hostScene.Find("sentry")).CrossFade("Wave");
		AnimatorOf(hostScene.Find("sentry")).SetLayerWeight(1, 0.75f);
		hostScene.Find("radio").GetComponent<MeshRenderer>().SetMaterial("animator-test/red.tmat");
		hostScene.Find("radio").GetComponent<AudioSource>().Play("animator-test/song.ogg");
		// What only the host has stays with the host.
		AnimatorOf(hostOwn).CrossFade("Open");
		AnimatorOf(hostOwn).SetFloat("level", 5);
		hostOwn.GetComponent<MeshRenderer>().SetMaterial("animator-test/red.tmat");
		hostOwn.GetComponent<AudioSource>().Play("animator-test/song.ogg");
		Turn(scenes, 60);
		Shared(guestScene, "the guest");
		Check(Untouched(guestOwn), scope $"the guest's own is left alone (clip '{Shown(guestOwn)}', state '{AnimatorOf(guestOwn).CurrentState}', level {AnimatorOf(guestOwn).GetFloat("level")}, sound '{guestOwn.GetComponent<AudioSource>().audioClip}', material '{guestOwn.GetComponent<MeshRenderer>().material}')");

		// A player is a prefab everybody makes; what a machine hangs on it afterwards is that machine's.
		let player = hostScene.Network.Spawn("Animator Test Player", .Zero, .Identity, 0);
		Turn(scenes, 30);
		let shown = guestScene.Find("player");
		let hostArms = Person(hostScene, "arms", "Idle"), guestHat = Person(guestScene, "hat", "Idle");
		hostArms.Transform.SetParent(player.Transform);
		guestHat.Transform.SetParent(shown.Transform);
		Turn(scenes, 5);
		AnimatorOf(player).Play("Walk");
		AnimatorOf(hostArms).Play("Walk");
		Turn(scenes, 30);
		Check(Shown(shown) == "Walk", "a clip on a networked object plays everywhere");
		Check(Shown(guestHat) == "Idle", "one on what only the host has on it does not");

		// Somebody joins late, with something of their own as well.
		Join(lateScene, false);
		let lateOwn = Own(lateScene, "the latecomer's own");
		Check(lateOwn.Id == hostOwn.Id, "the same id again");
		WaitFor(lateScene, scenes);
		Shared(lateScene, "the latecomer");
		Check(Untouched(lateOwn), scope $"the latecomer's own is left alone (clip '{Shown(lateOwn)}', state '{AnimatorOf(lateOwn).CurrentState}')");
		for (let scene in scenes)
			scene.StopPlay();
	}

	static void Shared(Scene scene, StringView who)
	{
		let door = AnimatorOf(scene.Find("door"));
		Check(Shown(scene.Find("guard")) == "Walk", scope $"{who} sees the guard walk ('{Shown(scene.Find("guard"))}')");
		let waver = scene.Find("waver");
		Check(AnimatorOf(waver).CurrentClip == "Walk" && Near(Hips(waver), 2), scope $"{who} sees the .tanim clip give way to the model's ('{AnimatorOf(waver).CurrentClip}', hips at {Hips(waver)})");
		Check(door.CurrentState == "Open" && door.GetFloat("level") == 7, scope $"{who} has the door's state and parameter ('{door.CurrentState}', {door.GetFloat("level")})");
		let sentry = AnimatorOf(scene.Find("sentry"));
		Check(sentry.StateIndexOn(1) == 2 && sentry.GetLayerWeight(1) == 0.75f, scope $"{who} has the sentry's layer (state {sentry.StateIndexOn(1)}, weight {sentry.GetLayerWeight(1)})");
		Check(scene.Find("radio").GetComponent<MeshRenderer>().material == "animator-test/red.tmat", scope $"{who} has the radio's material");
	}

	public static int Run()
	{
		MakeAssets();
		Alone();
		Together();
		Console.WriteLine(scope $"Animator RESULT {(sFailed == 0 ? "PASS" : "FAIL")}: {sChecks - sFailed} of {sChecks}");
		return sFailed == 0 ? 0 : 1;
	}
}
