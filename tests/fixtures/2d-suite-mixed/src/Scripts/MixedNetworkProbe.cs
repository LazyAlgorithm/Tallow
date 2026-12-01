using System;
using System.Numerics;
using Tallow;

namespace SuiteBaseline3D;

// D12e: networked 2D bodies are unsupported, and say so. In a session the mixed actor's Rigidbody2D reports
// Unsupported while its Rigidbody and the 3D peer are shared as usual; offline it reports NoSession.
public sealed class MixedNetworkProbe : Script
{
    private const int ReportTick = 150;
    private int _ticks;

    public override void FixedUpdate(float deltaTime)
    {
        if (++_ticks != ReportTick)
            return;
        var actor = Scene.Find("MixedActor")!.Value;
        var peer = Scene.Find("Peer3D")!.Value;
        bool session = Network.InSession(Scene);
        PhysicsNetworkSupport2D support = actor.GetComponent<Rigidbody2D>().NetworkSupport;
        PhysicsNetworkSupport2D missing = peer.GetComponent<Rigidbody2D>().NetworkSupport;
        bool shared = actor.GetComponent<NetworkIdentity>().IsValid && peer.GetComponent<NetworkIdentity>().IsValid;
        bool pass = support == (session ? PhysicsNetworkSupport2D.Unsupported : PhysicsNetworkSupport2D.NoSession) &&
            missing == PhysicsNetworkSupport2D.Missing && shared == session;
        Vector3 at = actor.Transform.Position;
        Console.WriteLine($"D12e network RESULT {(pass ? "PASS" : "FAIL")} session={session} connected={Network.IsConnected(Scene)} " +
            $"support={support} missing={missing} shared={shared} actor=({at.X:0.00},{at.Y:0.00},{at.Z:0.00})");
    }
}
