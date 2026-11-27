using System;

namespace Tallow;

/// Body identity/lifetime integration, not authored planar synchronization.
static class PhysicsBodies2DTest
{
	static int sFailed;
	static void Check(bool ok, StringView what)
	{
		if (!ok) { sFailed++; Console.WriteLine(scope $"FAIL: D3b body-identity: {what}"); }
	}

	static void Identity()
	{
		let scene = scope Scene(), peer = scope Scene();
		let actor = scene.CreateGameObject("mixed actor"), other = scene.CreateGameObject("other");
		let foreign = peer.CreateGameObject("foreign");
		actor.Transform.Position = .(2,3,7);
		actor.AddComponent<BoxCollider>();
		let rigidbody = actor.AddComponent<Rigidbody>();
		rigidbody.useGravity = false;
		scene.StartPlay(); peer.StartPlay();
		if (scene.Physics2D == null || peer.Physics2D == null) { Check(false,"provider"); return; }
		rigidbody.EnsureBody();
		let w = scene.Physics2D;
		PhysicsBodyDesc2D desc = .(); desc.pose.position = .(2,3);
		let body = w.CreateBody(desc), peerBody = peer.Physics2D.CreateBody(desc);
		desc.pose.position = .(8,3);
		let second = w.CreateBody(desc);
		PhysicsBodyReference2D reference = .(), duplicate = .(), foreignReference = .();
		let version = actor.Transform.Version;
		Check(rigidbody.HasBody && scene.Bodies2D.Bind(actor,body,out reference) == .None,
			"bind beside actual 3D Rigidbody on the same object");
		Check(actor.HasComponent<Rigidbody>() && actor.HasComponent<PhysicsBodyBinding2D>() &&
			scene.World.Count<PhysicsBodyBinding2D>() == 1 && actor.Transform.Version == version,
			"one existing entity, both data types, no pose write");
		Check(scene.Bodies2D.TryResolve(reference,let resolved) && resolved == actor.Entity &&
			scene.Bodies2D.ResolveGameObject(reference) == actor && scene.Bodies2D.Count == 1,
			"scoped entity and GameObject lookup");
		Check(scene.Bodies2D.Bind(actor,body,out duplicate) == .None && duplicate.body == reference.body &&
			duplicate.worldGeneration == reference.worldGeneration && scene.Bodies2D.Count == 1,"idempotent bind");
		Check(scene.Bodies2D.Bind(other,body,out duplicate) == .BodyAlreadyBound && duplicate.body == 0 &&
			scene.Bodies2D.Bind(actor,second,out duplicate) == .ObjectAlreadyBound && duplicate.body == 0,
			"duplicate body/object rejected atomically");
		Check(scene.Bodies2D.Bind(foreign,body,out duplicate) == .InvalidObject &&
			scene.Bodies2D.Bind(null,body,out duplicate) == .InvalidObject &&
			scene.Bodies2D.Bind(other,0,out duplicate) == .InvalidBody &&
			scene.Bodies2D.Bind(other,uint32.MaxValue,out duplicate) == .InvalidBody,"invalid objects/bodies");
		scene.World.DeferBegin();
		Check(scene.Bodies2D.Bind(other,second,out duplicate) == .DeferredWorld &&
			!scene.Bodies2D.Unbind(actor.Entity,reference),"deferred mutation refused");
		scene.World.DeferEnd();
		Check(scene.Bodies2D.Count == 1 && scene.Bodies2D.TryResolve(reference,?),"failed calls retain original mapping");
		Check(peer.Bodies2D.Bind(foreign,peerBody,out foreignReference) == .None &&
			foreignReference.worldGeneration != reference.worldGeneration && !peer.Bodies2D.TryResolve(reference,?) &&
			!scene.Bodies2D.TryResolve(foreignReference,?),"independent scene scope");
		var foreignScope = reference; foreignScope.body = peerBody;
		Check(!peer.Bodies2D.TryResolve(foreignScope,?) && !peer.Bodies2D.Unbind(foreign.Entity,foreignScope),
			"foreign scope refuses even a currently bound provider ID");
		PhysicsQueryHit2D hit = .();
		Entity hitEntity = .Null;
		Check(w.RaycastHit(.(-2,3),.(1,0),10,uint32.MaxValue,0,true,out hit) &&
			scene.Bodies2D.TryResolve(hit.body,out hitEntity) && hitEntity == actor.Entity,"real query resolves planar identity");
		Check(!scene.Bodies2D.TryResolve(second,?) && !scene.Bodies2D.TryResolve(0,?),"unbound provider bodies remain usable but unresolved");
		Check(!scene.Bodies2D.Unbind(other.Entity,reference) && scene.Bodies2D.Unbind(actor.Entity,reference) &&
			!scene.Bodies2D.Unbind(actor.Entity,reference) && !actor.HasComponent<PhysicsBodyBinding2D>() &&
			w.BodyStatus(body) >= 0 && rigidbody.HasBody,"exact unbind removes only borrowed ECS mapping");
		Check(scene.Bodies2D.Bind(actor,second,out reference) == .None,"explicit replacement");
		let saved = scope String(); SceneSerializer.Save(scene,saved);
		Check(!saved.Contains("PhysicsBodyBinding2D") && !saved.Contains("worldGeneration") &&
			saved.Contains("Rigidbody"),"runtime identities excluded while authored 3D persists");
		let old = reference;
		scene.StopPlay();
		Check(scene.Bodies2D.Count == 0 && !actor.HasComponent<PhysicsBodyBinding2D>() &&
			!scene.Bodies2D.TryResolve(old,?) && !scene.Bodies2D.Unbind(actor.Entity,old),"stop retires references before provider disposal");
		scene.StartPlay();
		let restarted = scene.Physics2D.CreateBody(desc);
		Check(scene.Bodies2D.Bind(actor,restarted,out reference) == .None &&
			!scene.Bodies2D.TryResolve(old,?) && !scene.Bodies2D.Unbind(actor.Entity,old) &&
			scene.Bodies2D.TryResolve(reference,?),"restart retires old reference");
		var retiredScope = old; retiredScope.body = restarted;
		Check(!scene.Bodies2D.TryResolve(retiredScope,?) && !scene.Bodies2D.Unbind(actor.Entity,retiredScope),
			"retired scope refuses even a currently bound provider ID");
		scene.Clear();
		Check(scene.IsPlaying && scene.Physics2D != null && scene.Bodies2D.Count == 0 &&
			scene.World.Count<PhysicsBodyBinding2D>() == 0 && !scene.Bodies2D.TryResolve(reference,?),"clear while playing resets mapping and provider");
	}

	static PhysicsContactTransition2D Transition(Scene scene, int index) =>
		*scene.World.Get<PhysicsContactTransition2D>(scene.Contacts2D.TransitionAt(index));

	static void ContactsAndRemoval()
	{
		let scene = scope Scene(); scene.StartPlay();
		let w = scene.Physics2D;
		if (w == null) { Check(false,"contact provider"); return; }
		w.SetGravity(.Zero);
		let actor = scene.CreateGameObject("actor"), sensorObject = scene.CreateGameObject("sensor");
		PhysicsBodyDesc2D desc = .(); desc.sensor = 1;
		let sensor = w.CreateBody(desc);
		desc.sensor = 0; desc.motion = .Dynamic;
		let body = w.CreateBody(desc);
		PhysicsBodyReference2D sensorRef = .(), bodyRef = .();
		Check(scene.Bodies2D.Bind(actor,body,out bodyRef) == .None &&
			scene.Bodies2D.Bind(sensorObject,sensor,out sensorRef) == .None,"reverse registration order");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 1,"mapped Enter count");
		if (scene.Contacts2D.TransitionCount == 1)
		{
			let enter = Transition(scene,0);
			Check(enter.phase == .Enter && enter.contact.bodyA == sensor && enter.entities.a == sensorObject.Entity &&
				enter.entities.b == actor.Entity,"canonical contact entities follow body order");
		}
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 1,"mapped Stay count");
		if (scene.Contacts2D.TransitionCount == 1)
		{
			let stay = Transition(scene,0);
			Check(stay.phase == .Stay && stay.entities.a == sensorObject.Entity && stay.entities.b == actor.Entity,"mapped Stay");
		}
		Check(scene.Bodies2D.Unbind(sensorObject.Entity,sensorRef),"unbind touching endpoint");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 2,"unbind splits assignment lifetime");
		if (scene.Contacts2D.TransitionCount == 2)
			Check(Transition(scene,0).phase == .Exit && Transition(scene,0).entities.a == sensorObject.Entity &&
				Transition(scene,0).entities.referenceA.bindingGeneration == sensorRef.bindingGeneration &&
				Transition(scene,1).phase == .Enter && Transition(scene,1).entities.a.IsNull &&
				Transition(scene,1).entities.referenceA.body == 0 && Transition(scene,1).entities.b == actor.Entity,
				"old assignment exits before unbound endpoint enters");
		Check(scene.Bodies2D.Bind(sensorObject,sensor,out sensorRef) == .None,"bind touching endpoint again");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 2,"rebind splits unbound lifetime");
		if (scene.Contacts2D.TransitionCount == 2)
			Check(Transition(scene,0).phase == .Exit && Transition(scene,0).entities.a.IsNull &&
				Transition(scene,1).phase == .Enter && Transition(scene,1).entities.a == sensorObject.Entity &&
				Transition(scene,1).entities.referenceA.bindingGeneration == sensorRef.bindingGeneration,
				"rebound assignment starts with Enter");
		let prior = sensorRef;
		Check(scene.Bodies2D.Unbind(sensorObject.Entity,prior) &&
			scene.Bodies2D.Bind(sensorObject,sensor,out sensorRef) == .None,"reassign same body to same entity between captures");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 2,"same-entity assignment change splits lifetime");
		if (scene.Contacts2D.TransitionCount == 2)
		{
			let exit = Transition(scene,0), enter = Transition(scene,1);
			Check(exit.phase == .Exit && enter.phase == .Enter && !exit.removed && exit.hasEndpoint && enter.hasEndpoint &&
				exit.entities.a == enter.entities.a && exit.entities.referenceA.bindingGeneration == prior.bindingGeneration &&
				enter.entities.referenceA.bindingGeneration == sensorRef.bindingGeneration && exit.sequence == 0 && enter.sequence == 1,
				"historical reference exits before same-entity replacement enters without claiming native removal");
		}
		PhysicsBodyReference2D repeated = .();
		Check(scene.Bodies2D.Bind(sensorObject,sensor,out repeated) == .None,"contact idempotent bind");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 1 && Transition(scene,0).phase == .Stay &&
			Transition(scene,0).entities.referenceA.bindingGeneration == repeated.bindingGeneration,
			"idempotent assignment continues Stay");
		let reassigned = scene.CreateGameObject("new sensor assignment");
		let beforeReassign = sensorRef;
		Check(scene.Bodies2D.Unbind(sensorObject.Entity,sensorRef) &&
			scene.Bodies2D.Bind(reassigned,sensor,out sensorRef) == .None,"reassign touching body to another entity");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 2,"different entity splits lifetime");
		if (scene.Contacts2D.TransitionCount == 2)
			Check(Transition(scene,0).phase == .Exit && Transition(scene,0).entities.a == sensorObject.Entity &&
				Transition(scene,0).entities.referenceA.bindingGeneration == beforeReassign.bindingGeneration &&
				Transition(scene,1).phase == .Enter && Transition(scene,1).entities.a == reassigned.Entity,
				"old entity exits before replacement receives Enter");
		Check(scene.Bodies2D.Unbind(reassigned.Entity,sensorRef) &&
			scene.Bodies2D.Bind(sensorObject,sensor,out sensorRef) == .None,"restore sensor assignment");
		scene.FixedUpdate();
		Entity snapshotEntity = .Null;
		PhysicsBodyReference2D snapshotReference = .();
		Check(scene.Bodies2D.TrySnapshot(sensor,out snapshotEntity,out snapshotReference) && snapshotEntity == sensorObject.Entity &&
			snapshotReference.bindingGeneration == sensorRef.bindingGeneration && snapshotReference.worldGeneration == sensorRef.worldGeneration &&
			snapshotReference.body == sensor,"snapshot includes complete current assignment");
		Check(!scene.Bodies2D.TrySnapshot(0,out snapshotEntity,out snapshotReference) && snapshotEntity.IsNull &&
			snapshotReference.body == 0 && snapshotReference.bindingGeneration == 0 && snapshotReference.worldGeneration == 0,
			"failed snapshot clears all identity outputs");
		Console.WriteLine(scope $"D3b contact-assignments RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
		let oldEntity = actor.Entity;
		Check(w.DestroyBody(body) && !scene.Bodies2D.TryResolve(bodyRef,?),"destroyed body immediately unresolvable");
		scene.DestroyImmediate(actor);
		let replacement = scene.CreateGameObject("replacement");
		scene.FixedUpdate();
		Check(scene.Contacts2D.TransitionCount == 1 && scene.Bodies2D.Count == 1,"removal Exit and stale binding cleanup");
		if (scene.Contacts2D.TransitionCount == 1)
		{
			let exit = Transition(scene,0);
			Check(exit.phase == .Exit && exit.removed && exit.entities.b == oldEntity &&
				!scene.World.IsAlive(exit.entities.b) && exit.entities.b.id != replacement.Entity.id,
				"Exit retains historical generation without resolving a replacement object");
		}
		let replacementBody = w.CreateBody(desc);
		Check(scene.Bodies2D.Bind(replacement,replacementBody,out bodyRef) == .None,"bind replacement");
		replacement.RemoveComponent<PhysicsBodyBinding2D>();
		Check(!scene.Bodies2D.TryResolve(bodyRef,?),"external ECS removal invalidates immediately");
		scene.Bodies2D.Prune();
		Check(scene.Bodies2D.Count == 1 && w.BodyStatus(replacementBody) >= 0,"prune leaves borrowed native body alive");
		Check(scene.Bodies2D.Bind(replacement,replacementBody,out bodyRef) == .None,"rebind after prune");
		let deletedEntity = replacement.Entity;
		scene.DestroyImmediate(replacement);
		Check(!scene.Bodies2D.TryResolve(bodyRef,?) && !scene.World.IsAlive(deletedEntity),"deleted object rejected without dereferencing stale GameObject");
		scene.Bodies2D.Prune();
		Check(scene.Bodies2D.Count == 1 && w.BodyStatus(replacementBody) >= 0,"object deletion does not claim body ownership");
		sensorObject.SetActive(false);
		Check(scene.Bodies2D.TryResolve(sensorRef,?),"identity does not enforce authored activation policy");
		scene.StopPlay();
		Check(scene.Bodies2D.Count == 0 && scene.World.Count<PhysicsBodyBinding2D>() == 0,"stop cleans surviving bindings");
	}

	static void BindingLifetime()
	{
		let scene = scope Scene(); scene.StartPlay();
		let w = scene.Physics2D;
		if (w == null) { Check(false,"binding generation provider"); return; }
		let actor = scene.CreateGameObject("rebound"), other = scene.CreateGameObject("reassigned");
		let body = w.CreateBody(.());
		PhysicsBodyReference2D first = .(), current = .(), repeated = .();
		Check(scene.Bodies2D.Bind(actor,body,out first) == .None && first.bindingGeneration != 0,
			"first assignment has nonzero generation");
		Check(scene.Bodies2D.Unbind(actor.Entity,first) && scene.Bodies2D.Bind(actor,body,out current) == .None &&
			current.bindingGeneration != first.bindingGeneration && current.worldGeneration == first.worldGeneration,
			"same body/object rebind retires assignment within one world");
		Entity resolved = actor.Entity;
		Check(!scene.Bodies2D.TryResolve(first,out resolved) && resolved.IsNull &&
			scene.Bodies2D.ResolveGameObject(first) == null && !scene.Bodies2D.Unbind(actor.Entity,first),
			"delayed lookup and teardown reject prior assignment");
		Check(scene.Bodies2D.Bind(actor,body,out repeated) == .None &&
			repeated.bindingGeneration == current.bindingGeneration && scene.Bodies2D.TryResolve(current,?) &&
			scene.Bodies2D.Count == 1 && w.BodyStatus(body) >= 0,
			"idempotence and failed stale teardown retain live assignment");
		var missingGeneration = current; missingGeneration.bindingGeneration = 0;
		Check(!scene.Bodies2D.TryResolve(missingGeneration,?) && !scene.Bodies2D.Unbind(actor.Entity,missingGeneration),
			"world and body alone do not authorize retained references");
		Check(scene.Bodies2D.Unbind(actor.Entity,current) && scene.Bodies2D.Bind(other,body,out repeated) == .None,
			"same native body can be explicitly reassigned");
		Check(!scene.Bodies2D.Unbind(other.Entity,current) && !scene.Bodies2D.TryResolve(current,?) &&
			scene.Bodies2D.TryResolve(body,out resolved) && resolved == other.Entity &&
			scene.Bodies2D.ResolveGameObject(repeated) == other,
			"old reference cannot release new object even with its correct entity");
		Check(scene.Bodies2D.Unbind(other.Entity,repeated) && scene.Bodies2D.Bind(actor,body,out current) == .None,
			"return assignment to original object");
		// Replacing ECS bytes with a retired assignment must not resurrect its
		// reference or make the registry accept a mismatched live assignment.
		scene.World.Set<PhysicsBodyBinding2D>(actor.Entity,.() { reference = first });
		Check(!scene.Bodies2D.TryResolve(first,?) && !scene.Bodies2D.TryResolve(current,?) &&
			!scene.Bodies2D.TryResolve(body,?),"stale ECS replacement cannot resurrect any lookup");
		scene.Bodies2D.Prune();
		Check(scene.Bodies2D.Count == 0 && w.BodyStatus(body) >= 0 &&
			scene.World.Get<PhysicsBodyBinding2D>(actor.Entity).reference.bindingGeneration == first.bindingGeneration,
			"prune removes registry assignment without deleting unrelated ECS bytes or borrowed body");
		actor.RemoveComponent<PhysicsBodyBinding2D>();
		Check(scene.Bodies2D.Bind(actor,body,out current) == .None && current.bindingGeneration != first.bindingGeneration,
			"explicit ECS repair permits fresh binding");
		scene.Bodies2D.Clear();
		Check(!actor.HasComponent<PhysicsBodyBinding2D>() && !scene.Bodies2D.TryResolve(current,?) &&
			scene.Bodies2D.Bind(actor,body,out repeated) == .None && repeated.worldGeneration != current.worldGeneration &&
			!scene.Bodies2D.Unbind(actor.Entity,current),"clear retires scope and preserves borrowed body");
		scene.StopPlay();
		Console.WriteLine(scope $"D3b binding-generation RESULT {(sFailed == 0 ? "PASS" : "FAIL")}");
	}

	public static int Run()
	{
		sFailed = 0; Identity(); ContactsAndRemoval(); BindingLifetime();
		Console.WriteLine(scope $"D3b body-identity RESULT {(sFailed == 0 ? "PASS" : "FAIL")} (authored synchronizer not installed)");
		return sFailed;
	}
}
