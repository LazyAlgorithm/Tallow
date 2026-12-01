using System;
using System.Collections;
using Tallow;

namespace Tallow.Editor;

/// --mixed-lifetime-check (2D Suite D12b): the editor's own undo, scene save and reopen, prefab, and Play and Stop
/// paths on the mixed-actor lifetime scene. It saves the open scene and writes a prefab, so run it on a copy of
/// tests/fixtures/2d-suite-mixed with --scene Scenes/MixedLifetime.tscene.
extension EditorApp
{
	int mLifetimeStep = -1;
	int mLifetimeWait;
	int mLifetimePlays;
	int mLifetimeChecks;
	int mLifetimeFailed;
	String mLifetimeBaseline = new .() ~ delete _;
	String mLifetimeBeforePlay = new .() ~ delete _;
	PhysicsBodyReference2D mLifetimeBody;

	void LifetimeCheck(bool passed, StringView name)
	{
		mLifetimeChecks++;
		if (passed)
			return;
		mLifetimeFailed++;
		Console.WriteLine(scope $"D12b editor FAIL {name} play={mLifetimePlays}");
	}

	void LifetimeText(String text)
	{
		text.Clear();
		SceneSerializer.Save(mScene, text);
	}

	/// The scene saves as exactly this text.
	void LifetimeExact(StringView expected, StringView name) => LifetimeCheck(LifetimeText(.. scope .()) == expected, name);

	/// The scene has these settings and these objects, each saved the same, in any order: an undo makes a changed
	/// object again at the end of its siblings.
	void LifetimeSame(StringView expected, StringView name)
	{
		let actual = LifetimeText(.. scope .());
		List<Block> wanted = scope .();
		List<Block> found = scope .();
		SplitBlocks(expected, wanted);
		SplitBlocks(actual, found);
		var same = actual.Length == expected.Length && wanted.Count == found.Count && !wanted.IsEmpty;
		if (same)
			same = StringView(actual, 0, actual.IndexOf("\nobject ")) == expected.Substring(0, expected.IndexOf("\nobject "));
		for (let block in wanted)
		{
			var matched = false;
			for (let other in found)
				matched |= other.id == block.id && other.text == block.text;
			same &= matched;
		}
		LifetimeCheck(same, name);
	}

	GameObject LifetimeActor => mScene.Find("MixedActor");

	/// The authored settings the rows must preserve, on any copy of the actor.
	void LifetimeConfigured(GameObject actor, Vector2 halfExtents, StringView name)
	{
		let body2D = actor.GetComponent<Rigidbody2D>();
		let collider2D = actor.GetComponent<Collider2D>();
		let boxCollider = actor.GetComponent<BoxCollider>();
		let body = actor.GetComponent<Rigidbody>();
		let script = actor.GetComponent<CSharpBehaviour>();
		LifetimeCheck(body2D && body2D.gravityScale == 0 && body2D.freezeRotation && collider2D &&
			collider2D.halfExtents == halfExtents && boxCollider != null && boxCollider.size == Vector3(1, 1, 1) && body &&
			!body.useGravity && script != null && script.scriptType == "SuiteBaseline3D.MixedLifetimeActor" &&
			actor.Transform.physicsPoseOwner == .Physics2D && actor.Transform.Children.Count == 1, name);
		// The script's saved reference names this actor's own child.
		let text = SceneSerializer.SaveObjectTree(actor, .. scope .());
		let reference = scope $"field referenceTargets 1 {actor.Transform.Children[0].GameObject.Id} -1";
		LifetimeCheck(text.Contains(reference), scope $"{name}-reference");
	}

	void LifetimeCounts(int bodies3D, int bodies2D, StringView name)
	{
		let has = mScene.Physics.BodyCount;
		let has2D = mScene.Bodies2D.Count;
		let owned = mScene.OwnedBodies2D.Count;
		Console.WriteLine(scope $"D12b editor counts {name} play={mLifetimePlays} 3d={has} 2d={has2D} owned2d={owned} world2d={mScene.Physics2D != null}");
		LifetimeCheck(has == bodies3D && has2D == bodies2D && owned == bodies2D, name);
	}

	bool LifetimeResolves(PhysicsBodyReference2D reference) => mScene.Bodies2D.TryResolve(reference, ?);

	void LifetimeEdits()
	{
		// The scene's stage runner loads scenes and writes saves: not part of an editor session.
		mScene.DestroyImmediate(mScene.Find("Lifetime"));
		ResetUndo();
		LifetimeText(mLifetimeBaseline);
		LifetimeConfigured(LifetimeActor, .(0.5f, 0.25f), "opened");

		// Undo and redo of component edits, a removed component included.
		var collider = LifetimeActor.GetComponent<Collider2D>();
		collider.halfExtents = .(0.75f, 0.25f);
		CommitSceneStep();
		LifetimeActor.GetComponent<BoxCollider>().size = .(2, 1, 1);
		CommitSceneStep();
		LifetimeActor.RemoveComponent<Rigidbody2D>();
		CommitSceneStep();
		let edited = LifetimeText(.. scope .());
		LifetimeCheck(!LifetimeActor.GetComponent<Rigidbody2D>() && edited != mLifetimeBaseline, "edited");
		for (int i < 3)
			Undo();
		LifetimeSame(mLifetimeBaseline, "undo-all");
		LifetimeConfigured(LifetimeActor, .(0.5f, 0.25f), "undone");
		for (int i < 3)
			Redo();
		LifetimeSame(edited, "redo-all");
		// One step at a time: the removed body comes back with its settings, then the box's size.
		Undo();
		let returned = LifetimeActor.GetComponent<Rigidbody2D>();
		LifetimeCheck(returned && returned.gravityScale == 0 && returned.freezeRotation &&
			LifetimeActor.GetComponent<BoxCollider>().size == Vector3(2, 1, 1), "removal-undone");
		Undo();
		LifetimeConfigured(LifetimeActor, .(0.75f, 0.25f), "size-undone");
		Undo();
		LifetimeSame(mLifetimeBaseline, "undo-again");

		// Save and reopen: an edit persists, and putting it back saves the first text again.
		let path = scope String(mScene.Path);
		collider = LifetimeActor.GetComponent<Collider2D>();
		collider.halfExtents = .(0.75f, 0.25f);
		let changed = LifetimeText(.. scope .());
		SaveScene(false);
		OpenScene(path);
		LifetimeExact(changed, "reopen-edit");
		LifetimeConfigured(LifetimeActor, .(0.75f, 0.25f), "reopened");
		LifetimeCheck(LifetimeActor.Id == 3 && LifetimeActor.Transform.Children[0].GameObject.Id == 4, "reopen-ids");
		collider = LifetimeActor.GetComponent<Collider2D>();
		collider.halfExtents = .(0.5f, 0.25f);
		SaveScene(false);
		OpenScene(path);
		LifetimeSame(mLifetimeBaseline, "reopen-restored");

		// Prefab: save the actor, place two copies, keep them over a save and reopen, then undo the placing.
		let folder = scope $"{Assets.ProjectPath}/Prefabs";
		LifetimeCheck(SaveSceneObjectAsPrefab(LifetimeActor, folder), "prefab-saved");
		let prefab = scope $"{folder}/MixedActor_2.tprefab";
		let one = Prefab.Instantiate(mScene, prefab, .(-6, 8, 2), .Identity);
		let two = Prefab.Instantiate(mScene, prefab, .(6, 8, 2), .Identity);
		LifetimeCheck(one != null && two != null && one.Id != two.Id && one.Id != LifetimeActor.Id, "prefab-placed");
		if (one == null || two == null)
			return;
		LifetimeConfigured(one, .(0.5f, 0.25f), "prefab-one");
		LifetimeConfigured(two, .(0.5f, 0.25f), "prefab-two");
		let oneId = one.Id, twoId = two.Id;
		CommitSceneStep();
		let placed = LifetimeText(.. scope .());
		SaveScene(false);
		Prefab.ClearCache();
		OpenScene(path);
		LifetimeExact(placed, "prefab-reopened");
		let first = mScene.FindById(oneId), second = mScene.FindById(twoId);
		LifetimeCheck(first != null && second != null, "prefab-ids-kept");
		if (first == null || second == null)
			return;
		LifetimeConfigured(first, .(0.5f, 0.25f), "prefab-one-reopened");
		LifetimeConfigured(second, .(0.5f, 0.25f), "prefab-two-reopened");
		mScene.DestroyImmediate(first);
		mScene.DestroyImmediate(second);
		CommitSceneStep();
		LifetimeSame(mLifetimeBaseline, "prefab-removed");
		Undo();
		LifetimeSame(placed, "prefab-removal-undone");
		Redo();
		SaveScene(false);
		OpenScene(path);
		LifetimeSame(mLifetimeBaseline, "prefab-final");
	}

	/// One frame of the check: edits, then Play and Stop twice with the bodies counted in between.
	void UpdateMixedLifetimeCheck()
	{
		if (mLifetimeStep < 0 || mLifetimeWait-- > 0)
			return;
		switch (mLifetimeStep)
		{
		case 0:
			// The first C# build also names each script's asset in the scene.
			if (!mManagedBuildReady)
				return;
			LifetimeEdits();
			mLifetimeStep = 1;
		case 1:
			mLifetimePlays++;
			Console.WriteLine(scope $"D12b editor play {mLifetimePlays}");
			LifetimeText(mLifetimeBeforePlay);
			StartPlay();
			mLifetimeStep = 2;
		case 2:
			// Play may wait for the C# build first.
			if (mPlay != .Playing)
				return;
			mLifetimeWait = 60;
			mLifetimeStep = 3;
		case 3:
			LifetimeCounts(2, 3, "playing");
			let binding = mScene.World.Get<PhysicsBodyBinding2D>(LifetimeActor.Entity);
			LifetimeCheck(binding != null && LifetimeResolves(binding.reference), "body-bound");
			if (mLifetimePlays > 1)
				LifetimeCheck(!LifetimeResolves(mLifetimeBody), "earlier-play-stale");
			if (binding != null)
				mLifetimeBody = binding.reference;
			var body = LifetimeActor.GetComponent<Rigidbody>();
			body.enabled = false;
			var body2D = LifetimeActor.GetComponent<Rigidbody2D>();
			body2D.enabled = false;
			var collider = LifetimeActor.GetComponent<Collider2D>();
			collider.enabled = false;
			mLifetimeWait = 10;
			mLifetimeStep = 4;
		case 4:
			LifetimeCounts(1, 2, "components-off");
			LifetimeCheck(!LifetimeResolves(mLifetimeBody), "disabled-stale");
			var body = LifetimeActor.GetComponent<Rigidbody>();
			body.enabled = true;
			var body2D = LifetimeActor.GetComponent<Rigidbody2D>();
			body2D.enabled = true;
			var collider = LifetimeActor.GetComponent<Collider2D>();
			collider.enabled = true;
			mLifetimeWait = 10;
			mLifetimeStep = 5;
		case 5:
			LifetimeCounts(2, 3, "components-on");
			LifetimeCheck(!LifetimeResolves(mLifetimeBody), "replaced-stale");
			LifetimeActor.SetActive(false);
			mLifetimeWait = 10;
			mLifetimeStep = 6;
		case 6:
			LifetimeCounts(1, 2, "object-off");
			LifetimeActor.SetActive(true);
			mLifetimeWait = 10;
			mLifetimeStep = 7;
		case 7:
			LifetimeCounts(2, 3, "object-on");
			let binding = mScene.World.Get<PhysicsBodyBinding2D>(LifetimeActor.Entity);
			if (binding != null)
				mLifetimeBody = binding.reference;
			LifetimeCheck(LifetimeResolves(mLifetimeBody), "body-bound-again");
			StopPlay();
			mLifetimeWait = 10;
			mLifetimeStep = 8;
		case 8:
			LifetimeCounts(0, 0, "stopped");
			LifetimeCheck(mPlay == .Edit && mScene.Physics2D == null && !LifetimeResolves(mLifetimeBody), "world-retired");
			LifetimeExact(mLifetimeBeforePlay, "scene-restored");
			LifetimeSame(mLifetimeBaseline, "scene-unchanged");
			mLifetimeStep = mLifetimePlays < 2 ? 1 : 9;
		case 9:
			Console.WriteLine(scope $"D12b editor RESULT {mLifetimeFailed == 0 ? "PASS" : "FAIL"} checks={mLifetimeChecks} failed={mLifetimeFailed}");
			mLifetimeStep = -1;
		}
	}
}
