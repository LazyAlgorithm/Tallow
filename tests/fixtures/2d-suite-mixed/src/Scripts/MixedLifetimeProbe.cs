using System;
using System.Collections.Generic;
using System.Linq;
using System.Numerics;
using System.Text.RegularExpressions;
using Tallow;
using Act = SuiteBaseline3D.MixedLifetimeActor.ContactAction;

namespace SuiteBaseline3D;

// D12b: persistence and lifetime of the same-entity mixed actor. One host per scene instance runs the stage
// the statics have reached, so the run continues across scene loads and game loads.
public sealed class MixedLifetimeProbe : Script
{
    private const string Main = "Scenes/MixedLifetime.tscene", Away = "Scenes/MixedLifetimeAway.tscene";
    private const string PrefabPath = "Prefabs/MixedActor.tprefab", Slot = "d12b-lifetime";
    private const float Dt = 1f / 60f, Settle = 0.05f;

    private static int _stage, _checks;
    private static readonly List<string> _failed = new();
    private static GameObject _stale;
    private static Vector3 _savedPosition;
    private static float _savedSpeed;
    private static Vector3 _savedPlanar;
    private IEnumerator<int>? _run;

    public override void Start() => _run = Run().GetEnumerator();

    public override void FixedUpdate(float deltaTime)
    {
        if (_run != null && !_run.MoveNext())
            _run = null;
    }

    private void Check(string name, bool passed, string detail = "")
    {
        _checks++;
        if (passed)
            return;
        _failed.Add($"{name}@{_stage}");
        Console.WriteLine($"D12b lifetime FAIL {name} stage={_stage} {detail}");
    }

    private IEnumerable<int> Run() => _stage switch
    {
        0 => First(),
        1 => Reloaded(),
        2 => Gone(),
        3 => SaveAndLoad(),
        4 => LoadFromAway(),
        5 => LoadedFromAway(),
        _ => Enumerable.Empty<int>(),
    };

    private static IEnumerable<int> Wait(int ticks) => Enumerable.Repeat(0, ticks);

    // Rays are cast down the actor's own column: nothing else stands in it.
    private string? Top2D(Vector3 at) =>
        Scene.RaycastHit2D(new Vector2(at.X, at.Y + 2), -Vector2.UnitY, 2.5f)?.HitObject?.Name;
    private GameObject? Top3D(Vector3 at) =>
        Scene.RaycastHit(new Vector3(at.X, at.Y, at.Z + 8), -Vector3.UnitZ, 16)?.HitObject;

    private void Present(string name, GameObject actor)
    {
        var at = actor.Transform.Position;
        var hit2 = Scene.RaycastHit2D(new Vector2(at.X, at.Y + 2), -Vector2.UnitY, 2.5f)?.HitObject;
        Check(name + "-hit2d", hit2 == actor, $"hit={hit2?.Name} at={at}");
        Check(name + "-hit3d", Top3D(at) == actor, $"hit={Top3D(at)?.Name} at={at}");
    }

    private void Absent(string name, Vector3 at)
    {
        Check(name + "-miss2d", Top2D(at) == null, $"hit={Top2D(at)} at={at}");
        Check(name + "-miss3d", Top3D(at) == null, $"hit={Top3D(at)?.Name} at={at}");
    }

    private void Configured(string name, GameObject actor)
    {
        var half = actor.GetComponent<Collider2D>().HalfExtents;
        var size = actor.GetComponent<BoxCollider>().Size;
        var body2 = actor.GetComponent<Rigidbody2D>();
        var body3 = actor.GetComponent<Rigidbody>();
        var texture = actor.GetComponent<SpriteRenderer>().Texture;
        Check(name + "-config", half == new Vector2(0.5f, 0.25f) && size == Vector3.One && body2.GravityScale == 0 &&
            body2.FreezeRotation && !body3.UseGravity && texture == "Textures/mixed.png",
            $"half={half} size={size} gravity={body2.GravityScale}/{body3.UseGravity} texture={texture}");
        var owner = actor.Name == "Removable" ? PhysicsPoseOwner.Auto : PhysicsPoseOwner.Physics2D;
        Check(name + "-pose-owner", actor.Transform.PhysicsPoseOwner == owner, $"{actor.Transform.PhysicsPoseOwner}");
        var script = actor.GetComponent<MixedLifetimeActor>();
        Check(name + "-one-awake-start", script.Awoke == 1 && script.Started == 1, $"{script.Awoke}/{script.Started}");
        Check(name + "-own-reference", actor.ChildCount == 1 && script.Anchor == actor.GetChild(0) &&
            script.Anchor?.Name == "Anchor", $"anchor={script.Anchor?.Id} child={actor.GetChild(0)?.Id}");
    }

    // The scene file's own objects, as every fresh instance of the scene must have them.
    private void Authored(string name, int sceneInstance)
    {
        var actor = Scene.Find("MixedActor")!.Value;
        var removable = Scene.Find("Removable")!.Value;
        Check(name + "-ids", actor.Id == 3 && removable.Id == 5 && actor.GetChild(0)?.Id == 4,
            $"{actor.Id} {removable.Id} {actor.GetChild(0)?.Id}");
        Configured(name + "-actor", actor);
        Configured(name + "-removable", removable);
        Present(name + "-actor", actor);
        Present(name + "-removable", removable);
        Check(name + "-alive", MixedLifetimeActor.Alive.Count == 2, $"alive={MixedLifetimeActor.Alive.Count}");
        int starts = MixedLifetimeActor.Count(MixedLifetimeActor.Starts, "MixedActor");
        int destroys = MixedLifetimeActor.Count(MixedLifetimeActor.Destroys, "MixedActor");
        Check(name + "-run-counts", starts == sceneInstance && destroys == sceneInstance - 1, $"{starts}/{destroys}");
    }

    private IEnumerable<int> First()
    {
        foreach (var t in Wait(3)) yield return t;
        Authored("first", 1);

        // Switching the actor off takes both bodies out; on again brings back one of each.
        var actor = Scene.Find("MixedActor")!.Value;
        var script = actor.GetComponent<MixedLifetimeActor>();
        var at = actor.Transform.Position;
        for (int i = 1; i <= 2; i++)
        {
            actor.SetActive(false);
            foreach (var t in Wait(2)) yield return t;
            Absent($"inactive{i}", at);
            Check($"inactive{i}-actions", actor.GetComponent<Rigidbody2D>().SetVelocity(Vector2.UnitX) ==
                PhysicsActionError2D.UnknownBody && !actor.GetComponent<Rigidbody>().AddForce(Vector3.UnitX));
            actor.SetActive(true);
            foreach (var t in Wait(2)) yield return t;
            Present($"active{i}", actor);
            Check($"active{i}-lifecycle", script.Awoke == 1 && script.Started == 1 && script.Disables == i &&
                script.Enables == i + 1 && actor.Id == 3, $"{script.Awoke}/{script.Started}/{script.Enables}/{script.Disables}");
        }

        // Taking one dimension's body away leaves the other working; adding it again restores one body.
        actor.RemoveComponent<Rigidbody2D>();
        foreach (var t in Wait(2)) yield return t;
        Check("no-body2d", Top2D(at) == null && Top3D(at) == actor, $"2d={Top2D(at)} 3d={Top3D(at)?.Name}");
        var body2 = actor.AddComponent<Rigidbody2D>();
        body2.GravityScale = 0;
        body2.FreezeRotation = true;
        foreach (var t in Wait(2)) yield return t;
        Present("body2d-again", actor);
        actor.RemoveComponent<Rigidbody>();
        foreach (var t in Wait(2)) yield return t;
        Check("no-body3d", Top2D(at) == actor.Name && Top3D(at) == null, $"2d={Top2D(at)} 3d={Top3D(at)?.Name}");
        actor.AddComponent<Rigidbody>().UseGravity = false;
        foreach (var t in Wait(2)) yield return t;
        Present("body3d-again", actor);
        Configured("rebodied", actor);

        foreach (var t in Callbacks()) yield return t;
        foreach (var t in Prefabs()) yield return t;
        foreach (var t in Additive()) yield return t;

        // Reload with runtime objects present: none of them may survive.
        Prefab.Instantiate(Scene, PrefabPath, new Vector3(-12, 10, 2), Quaternion.Identity);
        foreach (var t in Wait(2)) yield return t;
        _stale = actor;
        _stage = 1;
        SceneManager.Load(Main);
    }

    private IEnumerable<int> Reloaded()
    {
        foreach (var t in Wait(3)) yield return t;
        Check("reload-stale-handle", !_stale.IsValid && _stale != Scene.Find("MixedActor")!.Value);
        Check("reload-stale-action",
            _stale.GetComponent<Rigidbody2D>().SetVelocity(Vector2.UnitX) == PhysicsActionError2D.UnknownBody);
        Check("reload-no-runtime-objects", Scene.Find("PrefabActor") == null);
        Absent("reload-runtime-object", new Vector3(-12, 10, 2));
        Authored("reload", 2);
        _stage = 2;
        SceneManager.Load(Away);
    }

    private IEnumerable<int> Gone()
    {
        foreach (var t in Wait(3)) yield return t;
        Absent("away-actor", new Vector3(0, 3, 2));
        Absent("away-removable", new Vector3(6, 3, 2));
        Check("away-all-destroyed", MixedLifetimeActor.Alive.Count == 0 && MixedLifetimeActor.Awakes.All(pair =>
            MixedLifetimeActor.Count(MixedLifetimeActor.Destroys, pair.Key) == pair.Value),
            $"alive={MixedLifetimeActor.Alive.Count}");
        _stage = 3;
        SceneManager.Load(Main);
    }

    // A 3D body that stays put and upright: a tilted frame would take the planar body out (D12a).
    private static void Floating(GameObject go)
    {
        var body = go.AddComponent<Rigidbody>();
        body.UseGravity = false;
        body.FreezeRotation = true;
    }

    // One actor of the callback cases: two overlapping peers in each dimension, then the actor between them.
    private MixedLifetimeActor Victim(string name, float x, Act act)
    {
        for (int side = -1; side <= 1; side += 2)
        {
            var spatial = Scene.CreateGameObject($"{name}-3d{side}");
            spatial.Transform.Position = new Vector3(x + side * 0.9f, 20, 2);
            spatial.AddComponent<BoxCollider>().Size = Vector3.One;
            Floating(spatial);
            var planar = Scene.CreateGameObject($"{name}-2d{side}");
            planar.Transform.Position = new Vector3(x + side * 0.9f, 20, -4);
            planar.AddComponent<Rigidbody2D>().GravityScale = 0;
            planar.AddComponent<Collider2D>().HalfExtents = new Vector2(0.5f, 0.25f);
        }
        var go = Scene.CreateGameObject(name);
        go.Transform.Position = new Vector3(x, 20, 2);
        var body2 = go.AddComponent<Rigidbody2D>();
        body2.GravityScale = 0;
        body2.FreezeRotation = true;
        go.AddComponent<Collider2D>().HalfExtents = new Vector2(0.5f, 0.25f);
        go.AddComponent<BoxCollider>().Size = Vector3.One;
        Floating(go);
        var script = go.AddComponent<MixedLifetimeActor>();
        script.OnContact = act;
        return script;
    }

    private IEnumerable<int> Callbacks()
    {
        var acts = new[] { Act.Destroy3D, Act.Destroy2D, Act.Disable3D, Act.Disable2D, Act.RemoveBody3D, Act.RemoveBody2D };
        var victims = new List<(Act act, GameObject go, MixedLifetimeActor script, Rigidbody2D body2, Rigidbody body3)>();
        for (int i = 0; i < acts.Length; i++)
        {
            var script = Victim($"Victim-{acts[i]}", -15 + i * 6, acts[i]);
            var go = script.GameObject;
            victims.Add((acts[i], go, script, go.GetComponent<Rigidbody2D>(), go.GetComponent<Rigidbody>()));
        }
        foreach (var t in Wait(10)) yield return t;

        for (int i = 0; i < victims.Count; i++)
        {
            var (act, go, script, body2, body3) = victims[i];
            string name = act.ToString();
            float x = -15 + i * 6;
            var column = new Vector3(x, 20, 2);
            Console.WriteLine($"D12b contact {name} actedAt={script.ActedAt} events={string.Join(",", script.Events)}");
            Check(name + "-reached", script.ActedAt > 0);
            var after = script.Events.Skip(Math.Max(script.ActedAt, 0)).ToList();
            Check(name + "-one-lifecycle", script.Awoke == 1 && script.Started <= 1, $"{script.Awoke}/{script.Started}");
            if (act == Act.Destroy3D)
                // Existing 3D dispatch: a contact captured in the same tick for another pair still arrives. The planar
                // stays that would follow in that tick, and everything later, do not.
                Check(name + "-only-captured-3d", after.Count <= 1 && after.All(e => e.StartsWith("3D-enter")),
                    string.Join(",", after));
            if (act is Act.Destroy3D or Act.Destroy2D)
            {
                if (act == Act.Destroy2D)
                    Check(name + "-no-later-callback", after.Count == 0, string.Join(",", after));
                Check(name + "-destroyed-once", script.Deaths == 1 && !go.IsValid &&
                    MixedLifetimeActor.Count(MixedLifetimeActor.Destroys, $"Victim-{act}") == 1,
                    $"destroys={script.Deaths} valid={go.IsValid}");
                Check(name + "-stale-handles", body2.SetVelocity(Vector2.UnitX) == PhysicsActionError2D.UnknownBody &&
                    body2.LinearVelocity == Vector2.Zero && !body3.AddForce(Vector3.UnitX) && Scene.Find($"Victim-{act}") == null);
                Absent(name + "-actor", column);
            }
            else if (act is Act.Disable3D or Act.Disable2D)
            {
                Check(name + "-no-later-callback", after.Count == 0, string.Join(",", after));
                Check(name + "-disabled", go.IsValid && !go.ActiveSelf && script.Disables == 1 && script.Deaths == 0,
                    $"valid={go.IsValid} disabled={script.Disables}");
                Check(name + "-stale-handles", body2.SetVelocity(Vector2.UnitX) == PhysicsActionError2D.UnknownBody &&
                    !body3.AddForce(Vector3.UnitX));
                var where = go.Transform.Position;
                Absent(name + "-actor", where);
                script.OnContact = Act.None;
                go.SetActive(true);
            }
            else
            {
                bool planar = act == Act.RemoveBody2D;
                var later = after.Where(e => e.StartsWith(planar ? "2D" : "3D")).ToList();
                // The removed body's other contact of the same tick was already captured and may still arrive; after
                // that the removed body reports only exits, if anything.
                Check(name + "-only-captured", later.Count(e => e.Contains("-enter")) <= 1 &&
                    !later.Any(e => e.Contains("-stay")), string.Join(",", later));
                Check(name + "-alive", go.IsValid && go.ActiveSelf && script.Deaths == 0 && script.Disables == 0);
                var where = go.Transform.Position;
                if (planar)
                    Check(name + "-queries", Top2D(where) == null && Top3D(where) == go, $"2d={Top2D(where)} 3d={Top3D(where)?.Name}");
                else
                    Check(name + "-queries", Top2D(where) == go.Name && Top3D(where) == null, $"2d={Top2D(where)} 3d={Top3D(where)?.Name}");
                script.OnContact = Act.None;
            }
        }
        foreach (var t in Wait(2)) yield return t;
        foreach (var (act, go, script, _, _) in victims)
        {
            if (act is not (Act.Disable3D or Act.Disable2D))
                continue;
            Present(act + "-again", go);
            Check(act + "-again-lifecycle", script.Awoke == 1 && script.Started == 1 && script.Enables == 2 &&
                script.Disables == 1, $"{script.Awoke}/{script.Started}/{script.Enables}/{script.Disables}");
        }
        // Clear the case objects away; each must leave once.
        for (int i = 0; i < victims.Count; i++)
        {
            string name = $"Victim-{victims[i].act}";
            if (victims[i].go.IsValid)
                victims[i].go.Destroy();
            for (int side = -1; side <= 1; side += 2)
            {
                Scene.Find($"{name}-3d{side}")?.Destroy();
                Scene.Find($"{name}-2d{side}")?.Destroy();
            }
        }
        foreach (var t in Wait(2)) yield return t;
        foreach (var victim in victims)
            Check(victim.act + "-left-once", victim.script.Deaths == 1, $"destroys={victim.script.Deaths}");
        Check("callbacks-cleared", MixedLifetimeActor.Alive.Count == 2, $"alive={MixedLifetimeActor.Alive.Count}");
        Authored("after-callbacks", 1);
    }

    // Scene text with its ids replaced by their order of appearance, so two copies can be compared.
    private static string WithoutIds(string text)
    {
        var ids = new Dictionary<string, int>();
        foreach (Match match in Regex.Matches(text, @"^object (\d+)", RegexOptions.Multiline))
            ids[match.Groups[1].Value] = ids.Count + 1;
        string Map(string id) => ids.TryGetValue(id, out int n) ? $"#{n}" : id;
        text = Regex.Replace(text, @"^object (\d+) parent (\d+)",
            m => $"object {Map(m.Groups[1].Value)} parent {Map(m.Groups[2].Value)}", RegexOptions.Multiline);
        return Regex.Replace(text, @"^field referenceTargets 1 (\d+)",
            m => $"field referenceTargets 1 {Map(m.Groups[1].Value)}", RegexOptions.Multiline);
    }

    private IEnumerable<int> Prefabs()
    {
        Vector3 left = new(-6, 10, 2), right = new(6, 10, 2);
        var one = Prefab.Instantiate(Scene, PrefabPath, left, Quaternion.Identity)!.Value;
        var two = Prefab.Instantiate(Scene, PrefabPath, right, Quaternion.Identity)!.Value;
        foreach (var t in Wait(3)) yield return t;
        Check("prefab-distinct", one.Id != two.Id && one.GetChild(0)?.Id != two.GetChild(0)?.Id);
        Configured("prefab-one", one);
        Configured("prefab-two", two);
        Present("prefab-one", one);
        Present("prefab-two", two);

        string text = SceneText.SaveObjectTree(one);
        var oldScript = one.GetComponent<MixedLifetimeActor>();
        var oldBody = one.GetComponent<Rigidbody2D>();
        one.Destroy();
        foreach (var t in Wait(2)) yield return t;
        Absent("prefab-destroyed", left);
        Check("prefab-destroyed-once", oldScript.Deaths == 1 && !one.IsValid &&
            oldBody.SetVelocity(Vector2.UnitX) == PhysicsActionError2D.UnknownBody);
        Present("prefab-other-stays", two);

        var copy = SceneText.Instantiate(Scene, text)!.Value;
        foreach (var t in Wait(3)) yield return t;
        Check("text-new-ids", copy.Id != one.Id && copy.Id != two.Id);
        Configured("text-copy", copy);
        Present("text-copy", copy);
        string again = SceneText.SaveObjectTree(copy);
        Check("text-round-trip", WithoutIds(text) == WithoutIds(again), $"\n{text}\n---\n{again}");

        copy.Destroy();
        two.Destroy();
        foreach (var t in Wait(2)) yield return t;
        var third = Prefab.Instantiate(Scene, PrefabPath, left, Quaternion.Identity)!.Value;
        foreach (var t in Wait(3)) yield return t;
        Configured("prefab-again", third);
        Present("prefab-again", third);
        Absent("prefab-right-gone", right);
        third.Destroy();
        foreach (var t in Wait(2)) yield return t;
        Absent("prefab-left-gone", left);
        Check("prefabs-cleared", MixedLifetimeActor.Alive.Count == 2, $"alive={MixedLifetimeActor.Alive.Count}");
    }

    private IEnumerable<int> Additive()
    {
        var at = new Vector3(12, 3, 2);
        for (int i = 1; i <= 2; i++)
        {
            var group = Scene.LoadAdditive("Scenes/MixedLifetimeAdd.tscene")!.Value;
            foreach (var t in Wait(3)) yield return t;
            var added = group.GetChild(0)!.Value;
            Configured($"additive{i}", added);
            Present($"additive{i}", added);
            Check($"additive{i}-unload", Scene.Unload(group) && !added.IsValid);
            foreach (var t in Wait(2)) yield return t;
            Absent($"additive{i}-unloaded", at);
            int awakes = MixedLifetimeActor.Count(MixedLifetimeActor.Awakes, "Additive");
            int destroys = MixedLifetimeActor.Count(MixedLifetimeActor.Destroys, "Additive");
            Check($"additive{i}-counts", awakes == i && destroys == i, $"{awakes}/{destroys}");
        }
    }

    private MixedLifetimeActor? Spawned() =>
        MixedLifetimeActor.Alive.SingleOrDefault(a => a.GameObject.Name == "PrefabActor");

    // What every load of the slot must give: the saved values, once.
    private void Loaded(string name, int ticks)
    {
        var actor = Scene.Find("MixedActor")!.Value;
        var speed = actor.GetComponent<Rigidbody2D>().LinearVelocity;
        var expected = _savedPosition + new Vector3(_savedSpeed * Dt * ticks, 0, 0);
        Check(name + "-position", Vector3.Distance(actor.Transform.Position, expected) <= Settle,
            $"pos={actor.Transform.Position} expected={expected}");
        Check(name + "-velocity", MathF.Abs(speed.X - _savedSpeed) <= 1e-3f && MathF.Abs(speed.Y) <= 1e-3f, $"v={speed}");
        Check(name + "-charge", actor.GetComponent<MixedLifetimeActor>().Charge == 7,
            $"charge={actor.GetComponent<MixedLifetimeActor>().Charge}");
        Check(name + "-removed", Scene.Find("Removable") == null);
        Absent(name + "-removed", new Vector3(6, 3, 2));
        var spawned = MixedLifetimeActor.Alive.Where(a => a.GameObject.Name == "PrefabActor").ToList();
        Check(name + "-spawned-once", spawned.Count == 1 && spawned[0].Charge == 11,
            $"count={spawned.Count} charges={string.Join(",", spawned.Select(a => a.Charge))}");
        if (spawned.Count == 1)
        {
            Configured(name + "-spawned", spawned[0].GameObject);
            Present(name + "-spawned", spawned[0].GameObject);
        }
        Present(name + "-actor", actor);
        var planar = Scene.Find("Planar")!.Value;
        var moving = planar.GetComponent<Rigidbody2D>();
        var there = _savedPlanar + new Vector3(0.5f * Dt * ticks, 0, 0);
        Check(name + "-planar-position", Vector3.Distance(planar.Transform.Position, there) <= Settle,
            $"pos={planar.Transform.Position} expected={there}");
        Check(name + "-planar-velocity", Vector2.Distance(moving.LinearVelocity, new Vector2(0.5f, 0)) <= 1e-3f &&
            MathF.Abs(moving.AngularVelocity - 30) <= 0.1f, $"v={moving.LinearVelocity} spin={moving.AngularVelocity}");
        Check(name + "-alive", MixedLifetimeActor.Alive.Count == 2, $"alive={MixedLifetimeActor.Alive.Count}");
        // OnLoaded sees the saved value after Awake: before Start on a scene loaded for the save, once per load.
        var script = actor.GetComponent<MixedLifetimeActor>();
        int loads = name == "inplace-twice" ? 2 : 1, started = name == "from-away" ? 0 : 1;
        Check(name + "-on-loaded", script.Loadeds == loads && script.ChargeAtLoad == 7 && script.AwokeAtLoad == 1 &&
            script.StartedAtLoad == started, $"{script.Loadeds} {script.ChargeAtLoad} {script.AwokeAtLoad} {script.StartedAtLoad}");
        Check(name + "-config", actor.Id == 3 && actor.GetComponent<Collider2D>().HalfExtents == new Vector2(0.5f, 0.25f) &&
            actor.GetComponent<MixedLifetimeActor>().Anchor == actor.GetChild(0));
    }

    private IEnumerable<int> SaveAndLoad()
    {
        foreach (var t in Wait(3)) yield return t;
        Authored("fresh", 3);
        SaveGame.Delete(Slot);
        var actor = Scene.Find("MixedActor")!.Value;
        var script = actor.GetComponent<MixedLifetimeActor>();
        Check("save-velocity-set", actor.GetComponent<Rigidbody2D>().SetVelocity(Vector2.UnitX) == PhysicsActionError2D.None);
        script.Charge = 7;
        // A 2D-only object keeps its planar velocity and spin.
        var planar = Scene.Find("Planar")!.Value;
        Check("planar-velocity-set",
            planar.GetComponent<Rigidbody2D>().SetVelocity(new Vector2(0.5f, 0), 30) == PhysicsActionError2D.None);
        Scene.Find("Removable")!.Value.Destroy();
        var made = Prefab.Instantiate(Scene, PrefabPath, new Vector3(-8, 3, 2), Quaternion.Identity)!.Value;
        made.GetComponent<MixedLifetimeActor>().Charge = 11;
        foreach (var t in Wait(30)) yield return t;
        _savedPosition = actor.Transform.Position;
        _savedSpeed = actor.GetComponent<Rigidbody2D>().LinearVelocity.X;
        _savedPlanar = planar.Transform.Position;
        var save = SaveGame.Save(Slot);
        while (!save.Done) yield return 0;
        Check("save", save.Succeeded && SaveGame.Exists(Slot));

        // Change everything that was saved, then load in place.
        script.Charge = 0;
        actor.GetComponent<Rigidbody2D>().SetVelocity(new Vector2(0, 1));
        planar.GetComponent<Rigidbody2D>().SetVelocity(new Vector2(0, 1), -60);
        made.Destroy();
        foreach (var t in Wait(30)) yield return t;
        foreach (var load in new[] { "inplace", "inplace-twice" })
        {
            var task = SaveGame.Load(Slot);
            while (!task.Done) yield return 0;
            Check(load + "-found", task.Succeeded && task.Found);
            // The load applies at a frame; look two ticks later.
            foreach (var t in Wait(2)) yield return t;
            Loaded(load, 2);
            foreach (var t in Wait(10)) yield return t;
        }
        _stage = 4;
        SceneManager.Load(Away);
    }

    private IEnumerable<int> LoadFromAway()
    {
        foreach (var t in Wait(3)) yield return t;
        Check("away-again", MixedLifetimeActor.Alive.Count == 0, $"alive={MixedLifetimeActor.Alive.Count}");
        _stage = 5;
        SaveGame.Load(Slot);
    }

    private IEnumerable<int> LoadedFromAway()
    {
        foreach (var t in Wait(2)) yield return t;
        Loaded("from-away", 2);
        SaveGame.Delete(Slot);
        Check("slot-deleted", !SaveGame.Exists(Slot));
        _stage = 6;
        string result = _failed.Count == 0 ? "PASS" : "FAIL";
        Console.WriteLine($"D12b lifetime RESULT {result} checks={_checks} failed={_failed.Count} {string.Join(",", _failed)}");
    }
}
