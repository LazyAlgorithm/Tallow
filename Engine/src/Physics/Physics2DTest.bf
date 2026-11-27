using System;
using System.IO;

namespace Tallow;

/// D3a host integration gate. Uses real scene Tick.Physics, provider selection and stop/unload paths.
/// Bodies are made through the planar contract until D3b supplies authoring components.
static class Physics2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: {what}"); }
	}

	static uint32 Ball(PhysicsWorld2D w, float y)
	{
		PhysicsBodyDesc2D d = .();
		d.motion = .Dynamic; d.shape = .Circle; d.radius = 0.25f; d.pose.position = .(0,y);
		return w.CreateBody(d);
	}

	public static int Run()
	{
		sFailed = 0;
		ProjectConfig.EnsureLoaded();
		let saved = scope String(); ProjectConfig.Write(saved);
		defer { ProjectConfig.Parse(saved); PhysicsBackends.Override2D(""); }
		PhysicsBackends.Override2D("");
		let provider = PhysicsBackends.Find("Rapier2D", .Two);
		if (provider == null) { Console.WriteLine("FAIL: Rapier2D is not linked on this target"); return 1; }
		Check(PhysicsBackends.Find("Rapier2D", .Three) == null, "provider is planar only");
		ProjectConfig.SetPhysics2DBackend("Rapier2D");
		let path = scope String(); path.AppendF("{}tallow-d3a-project.tconfig", Path.GetTempPath(.. scope .()));
		Check(ProjectConfig.Save(path), "save project provider to disk");
		defer File.Delete(path);
		let text = scope String();
		Check(File.ReadAllText(path, text) case .Ok, "read project config from disk");
		ProjectConfig.Parse(""); ProjectConfig.Parse(text);
		Check(ProjectConfig.Physics2DBackendId == "Rapier2D" && PhysicsBackends.Selected2D == provider,
			"provider setting round-trip selects same provider");
		Check(ProjectConfig.Physics3DBackendId == "Jolt", "2D config leaves 3D selection alone");
		ProjectConfig.SetPhysics2DBackend("Missing2D");
		Check(PhysicsBackends.Selected2D == null && ProjectConfig.Physics2DBackendId == "Missing2D", "missing provider retained, no fallback");
		PhysicsBackends.Override2D("Rapier2D");
		Check(PhysicsBackends.Selected2D == provider && ProjectConfig.Physics2DBackendId == "Missing2D", "CLI override does not rewrite project");
		PhysicsBackends.Override2D("");
		let unavailable = scope Scene(); unavailable.StartPlay();
		Check(unavailable.Physics2D == null && unavailable.Physics != null, "missing planar provider leaves 3D operational");
		unavailable.StopPlay();
		ProjectConfig.SetPhysics2DBackend("");
		Check(PhysicsBackends.Selected2D == provider, "legacy empty provider uses planar default");
		ProjectConfig.SetPhysics2DBackend("Rapier2D");

		let a = scope Scene(); let b = scope Scene();
		Check(a.Physics2D == null && b.Physics2D == null, "edit scenes have no planar worlds");
		a.StartPlay(); b.StartPlay();
		Check(a.Physics2D != null && b.Physics2D != null && a.Physics2D != b.Physics2D, "independent worlds on play");
		if (a.Physics2D == null || b.Physics2D == null) return 1;
		Check(a.Physics2D.BackendProvider == provider && a.Physics.BackendProvider.Id == "Jolt", "each scene has selected 2D and 3D providers");
		PhysicsBodyDesc2D d = .();
		d.pose.position = .(0,-0.5f); d.halfExtents = .(5,0.5f);
		let floor = a.Physics2D.CreateBody(d);
		d.pose.position = .(0,1.5f); d.halfExtents = .(1,0.1f); d.sensor = 1;
		let trigger = a.Physics2D.CreateBody(d);
		let ball = Ball(a.Physics2D,3);
		let peer = Ball(b.Physics2D,7);
		Check(floor != 0 && trigger != 0 && ball != 0 && peer != 0, "create bodies through planar contract");
		Check(b.Physics2D.SetGravity(.Zero), "independent gravity");
		Check(!b.Physics2D.GetPose(ball, var wrongPose) && !b.Physics2D.DestroyBody(ball), "cross-world handles rejected");
		Check(a.Physics2D.PrepareQueries() && !a.Physics2D.RefreshContacts(), "queries before solve preserve insertion flags; early contact refresh refused");
		bool touched = false; int enters = 0, exits = 0;
		for (int tick = 0; tick < 240; tick++)
		{
			a.FixedUpdate(); b.FixedUpdate();
			let overlap = a.Physics2D.PairTouching(ball,trigger,true);
			if (overlap && !touched) enters++;
			if (!overlap && touched) exits++;
			touched = overlap;
			if (tick == 29)
			{
				Check(a.Physics2D.GetPose(ball, var pose) && pose.position.y < 2.0f && pose.position.y > 1.5f, "falling in fixed-step scene at tick 30");
				Console.WriteLine(scope $"D3a tick30 y={pose.position.y:F6}");
			}
		}
		Check(a.Physics2D.GetPose(ball, var finalPose) && Math.Abs(finalPose.position.y - 0.25f) < 0.05f, "settled on planar floor");
		Check(a.Physics2D.PairTouching(ball,floor,false) && enters == 1 && exits == 1, "floor contact and one trigger enter/exit");
		Check(b.Physics2D.GetPose(peer, var peerPose) && Math.Abs(peerPose.position.y - 7) < 0.0001f, "other scene remains stationary");
		Check(a.Physics2D.Raycast(.(0,4), .(0,-1), 20, var distance) == ball && distance > 3.4f && distance < 3.6f, "planar ray ignores trigger");
		Check(a.Physics2D.RefreshContacts(), "post-solve contact refresh");
		Console.WriteLine(scope $"D3a tick240 y={finalPose.position.y:F6} enter={enters} exit={exits} peerY={peerPose.position.y:F6}");

		// Late insertion must survive a pre-solve query and fail unsafe full refresh explicitly.
		let late = Ball(a.Physics2D,4);
		Check(a.Physics2D.PrepareQueries() && !a.Physics2D.RefreshContacts(), "late insertion query safe; full refresh guarded");
		for (int tick = 0; tick < 30; tick++) a.FixedUpdate();
		Check(a.Physics2D.GetPose(late, var latePose) && latePose.position.y < 3, "late body falls after query refresh");
		Check(a.Physics2D.DestroyBody(late) && !a.Physics2D.GetPose(late, var gone) && !a.Physics2D.DestroyBody(late), "destroyed body handle rejected");
		a.StopPlay(); a.StopPlay();
		Check(a.Physics2D == null && b.Physics2D.GetPose(peer, var stillThere), "stop disposes one world only");
		a.StartPlay();
		Check(!a.Physics2D.GetPose(ball, var stale), "restart rejects previous run handles");
		let beforeLoad = Ball(a.Physics2D,3);
		let scenePath = scope String(path); scenePath.Append(".tscene");
		Check(File.WriteAllText(scenePath, "scene \"D3a reload\"\n") case .Ok, "write load fixture");
		defer File.Delete(scenePath);
		SceneManager.Load(scenePath);
		Check(SceneManager.ApplyPending(a) && a.IsPlaying && a.Physics2D != null, "scene transition starts a fresh planar world");
		Check(a.Name == "D3a reload", "scene transition read the fixture");
		Check(!a.Physics2D.GetPose(beforeLoad, var unloaded) && b.Physics2D.GetPose(peer, var independent), "load disposes old world and preserves other scene");
		a.Clear();
		Check(a.IsPlaying && a.Physics2D != null, "clear while playing recreates an empty world");
		Check(a.Physics2D.Raycast(.(0,4), .(0,-1), 20, var emptyDistance) == 0, "recreated world is empty");
		// Destruction while playing exercises scene-unload disposal; repeat to expose leaks/stale worlds.
		for (int i = 0; i < 20; i++)
		{
			let reload = scope Scene(); reload.StartPlay();
			Check(Ball(reload.Physics2D,3) != 0, "scene reload body"); reload.FixedUpdate();
		}
		a.StopPlay(); b.StopPlay();
		Console.WriteLine(sFailed == 0 ? "D3a RESULT PASS" : scope $"D3a RESULT FAIL ({sFailed})");
		return sFailed == 0 ? 0 : 1;
	}
}
