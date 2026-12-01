using System;
using System.Collections.Generic;
using Tallow;

namespace SuiteBaseline3D;

// D12b: the script on every lifetime actor. It counts its own lifecycle and contacts, and can end, switch off
// or take a body from its actor inside the first contact callback of one dimension.
public sealed class MixedLifetimeActor : Script
{
    public enum ContactAction { None, Destroy3D, Destroy2D, Disable3D, Disable2D, RemoveBody3D, RemoveBody2D }

    // Totals over the whole run, by object name; they outlive scene loads.
    public static readonly Dictionary<string, int> Awakes = new(), Starts = new(), Destroys = new();
    public static readonly List<MixedLifetimeActor> Alive = new();

    public GameObject? Anchor;
    [Saved] public int Charge;
    public ContactAction OnContact;
    public readonly List<string> Events = new();
    public int Awoke, Started, Enables, Disables, Deaths, ActedAt = -1;
    // What OnLoaded saw: how often it ran, and the saved value and Awake count at that moment.
    public int Loadeds, ChargeAtLoad = -1, AwokeAtLoad = -1, StartedAtLoad = -1;
    private string _name = "";

    public static int Count(Dictionary<string, int> counts, string name) => counts.GetValueOrDefault(name);
    private void Add(Dictionary<string, int> counts) => counts[_name] = Count(counts, _name) + 1;

    public override void Awake()
    {
        _name = GameObject.Name;
        Awoke++;
        Add(Awakes);
        Alive.Add(this);
        Console.WriteLine($"D12b life awake {_name}");
    }

    public override void Start()
    {
        Started++;
        Add(Starts);
        Console.WriteLine($"D12b life start {_name}");
    }

    public override void OnLoaded()
    {
        Loadeds++;
        ChargeAtLoad = Charge;
        AwokeAtLoad = Awoke;
        StartedAtLoad = Started;
    }

    public override void OnEnable() => Enables++;
    public override void OnDisable() => Disables++;

    public override void OnDestroy()
    {
        Deaths++;
        Add(Destroys);
        Alive.Remove(this);
        Console.WriteLine($"D12b life destroy {_name}");
    }

    public override void OnCollisionEnter(Collision collision) => Contact("3D-enter", collision.GameObject, 3);
    public override void OnCollisionStay(Collision collision) => Contact("3D-stay", collision.GameObject, 3);
    public override void OnCollisionExit(Collision collision) => Contact("3D-exit", collision.GameObject, 3);
    public override void OnCollisionEnter2D(Collision2D collision) => Contact("2D-enter", collision.GameObject, 2);
    public override void OnCollisionStay2D(Collision2D collision) => Contact("2D-stay", collision.GameObject, 2);
    public override void OnCollisionExit2D(Collision2D collision) => Contact("2D-exit", collision.GameObject, 2);

    private void Contact(string kind, GameObject other, int dimension)
    {
        if (OnContact == ContactAction.None)
            return;
        Events.Add($"{kind}:{(other.IsValid ? other.Name : "?")}");
        int wanted = OnContact is ContactAction.Destroy3D or ContactAction.Disable3D or ContactAction.RemoveBody3D ? 3 : 2;
        if (ActedAt >= 0 || dimension != wanted || !kind.EndsWith("enter"))
            return;
        ActedAt = Events.Count;
        switch (OnContact)
        {
            case ContactAction.Destroy3D or ContactAction.Destroy2D: GameObject.Destroy(); break;
            case ContactAction.Disable3D or ContactAction.Disable2D: GameObject.SetActive(false); break;
            case ContactAction.RemoveBody3D: GameObject.RemoveComponent<Rigidbody>(); break;
            case ContactAction.RemoveBody2D: GameObject.RemoveComponent<Rigidbody2D>(); break;
        }
    }
}
