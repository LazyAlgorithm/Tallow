using System.Numerics;

namespace Tallow;

/// <summary>What a driver meets at the next junction (<see cref="RoadNetwork.GetSignal"/>).</summary>
public enum RoadSignal
{
    /// <summary>Nothing to stop for.</summary>
    Free,
    /// <summary>Let others go first: a give way sign, or a roundabout.</summary>
    GiveWay,
    /// <summary>A stop sign.</summary>
    Stop,
    /// <summary>A red light.</summary>
    Red,
    /// <summary>A yellow light: green is over.</summary>
    Yellow,
    /// <summary>A green light.</summary>
    Green,
}

/// <summary>A junction a <see cref="RoadNetwork"/> found.</summary>
/// <param name="Position">Its middle, in the world.</param>
/// <param name="Radius">How far it reaches from there.</param>
/// <param name="Roads">How many roads leave it.</param>
/// <param name="Control">Who goes first there; what Automatic came to.</param>
public readonly record struct RoadJunction(Vector3 Position, float Radius, int Roads, JunctionControl Control);

/// <summary>A place beside a road with room for a building.</summary>
/// <param name="Position">Its middle, level with the pavement.</param>
/// <param name="Forward">Towards the road.</param>
/// <param name="Width">Metres along the road.</param>
/// <param name="Depth">Metres away from it.</param>
/// <param name="Ground">The height of the lowest ground under it: a building's walls should reach down to there.</param>
/// <param name="Central">0 at the edge of the network, 1 in its middle: for taller buildings there.</param>
public readonly record struct RoadLot(Vector3 Position, Vector3 Forward, float Width, float Depth, float Ground, float Central)
{
    /// <summary>The rotation that faces the road.</summary>
    public Quaternion Rotation => Quaternion.CreateFromAxisAngle(Vector3.UnitY, MathF.Atan2(Forward.X, Forward.Z));
}

public readonly partial record struct RoadNetwork
{
    /// <summary>Adds a road along a curve in the world. Junctions, bridges and tunnels follow from where it goes. In multiplayer
    /// call it on every machine: the same roads make the same network everywhere.</summary>
    /// <param name="curve">Where it goes.</param>
    /// <param name="lanes">Lanes in all, both ways together.</param>
    /// <param name="oneWay">Traffic goes only the way the curve does.</param>
    /// <param name="pavement">Metres of pavement on each side; 0 for none.</param>
    /// <returns>The road's object. Change its Curve Path or Road and the network follows; destroy it to take the road away.</returns>
    public GameObject AddRoad(Curve curve, int lanes = 2, bool oneWay = false, float pavement = 2)
    {
        ArgumentNullException.ThrowIfNull(curve);
        GameObject made = GameObject.Scene.CreateGameObject("Road");
        made.Transform.SetParent(GameObject.Transform, false);
        CurvePath path = made.AddComponent<CurvePath>();
        path.Mesh = CurveMeshShape.None;
        path.Closed = curve.Closed;
        path.Spacing = 1;
        Transform space = made.Transform;
        path.SetPoints(Enumerable.Range(0, curve.Count).Select(i => curve[i]).Select(p => p with { Position = space.InverseTransformPoint(p.Position), Handle = space.InverseTransformDirection(p.Handle) }));
        Road road = made.AddComponent<Road>();
        road.Lanes = lanes;
        road.OneWay = oneWay;
        road.Pavement = pavement;
        return made;
    }

    /// <summary>Adds a road through points in the world, bending smoothly.</summary>
    public GameObject AddRoad(params ReadOnlySpan<Vector3> points)
    {
        var curve = new Curve();
        foreach (Vector3 point in points)
            curve.Add(new CurvePoint(point));
        return AddRoad(curve);
    }

    /// <summary>Makes everything again now, and reads the ground again. Changed roads do this by themselves before the next
    /// frame; the ground having been dug does not.</summary>
    public void Rebuild()
    {
        if (!CSharpRoads.Rebuild(GameObject.SceneId, GameObject.Id))
            throw Missing;
    }

    /// <summary>Fits the ground to the roads: level beds, banks and cuttings, and tunnels through hills. The scene's terrain,
    /// unless one is given. It stays when a road moves on. False when there is nothing to do. In multiplayer it happens on
    /// every machine: call it on the server only.</summary>
    public bool ShapeTerrain(VoxelTerrain? terrain = null)
    {
        int result = CSharpRoads.ShapeTerrain(GameObject.SceneId, GameObject.Id, terrain?.GameObject.Id ?? 0);
        return result < 0 ? throw Missing : result > 0;
    }

    /// <summary>The junctions there are now.</summary>
    public RoadJunction[] GetJunctions()
    {
        float[] v = Fill(CSharpRoads.Junctions);
        var made = new RoadJunction[v.Length / 11];
        for (int i = 0; i < made.Length; i++)
        {
            int n = i * 11;
            made[i] = new RoadJunction(new Vector3(v[n + 1], v[n + 2], v[n + 3]), v[n + 4], (int)v[n + 5], (JunctionControl)(int)v[n + 6]);
        }
        return made;
    }

    /// <summary>Sets who goes first at the junction at a place. False when there is no junction there. In multiplayer call it on
    /// every machine.</summary>
    /// <param name="position">In the world, on the junction or within 10 metres of it.</param>
    /// <param name="control">Lights, signs, a roundabout, or nothing.</param>
    /// <param name="crossings">Paints pedestrian crossings.</param>
    /// <param name="island">A roundabout's island, in metres from its middle; 0 works it out.</param>
    /// <param name="green">Seconds of green for each direction.</param>
    /// <param name="yellow">Seconds of yellow.</param>
    public bool SetJunction(Vector3 position, JunctionControl control, bool crossings = true, float island = 0, float green = 12, float yellow = 3) =>
        CSharpRoads.SetJunction(GameObject.SceneId, GameObject.Id, position.X, position.Y, position.Z, 10, (int)control, crossings, island, green, yellow);

    /// <summary>What a driver at a place, heading a way, meets at the junction just ahead. The lights change at the same time on
    /// every machine.</summary>
    public RoadSignal GetSignal(Vector3 position, Vector3 heading)
    {
        int signal = CSharpRoads.Signal(GameObject.SceneId, GameObject.Id, position.X, position.Y, position.Z, heading.X, heading.Y, heading.Z);
        return signal < 0 ? throw Missing : (RoadSignal)signal;
    }

    /// <summary>Places for buildings beside the roads with a pavement, clear of roads, junctions and each other: put your own
    /// prefabs there.</summary>
    public RoadLot[] GetLots()
    {
        float[] v = Fill(CSharpRoads.Lots);
        var made = new RoadLot[v.Length / 10];
        for (int i = 0; i < made.Length; i++)
        {
            int n = i * 10;
            made[i] = new RoadLot(new Vector3(v[n], v[n + 1], v[n + 2]), new Vector3(v[n + 3], v[n + 4], v[n + 5]), v[n + 6], v[n + 7], v[n + 8], v[n + 9]);
        }
        return made;
    }

    private Exception Missing => ActionText.Missing(GameObject, "Road Network");

    private delegate int Filler(ulong scene, ulong entity, Span<float> buffer);

    private float[] Fill(Filler call)
    {
        int count = call(GameObject.SceneId, GameObject.Id, []);
        if (count < 0)
            throw Missing;
        float[] values = new float[count];
        if (count > 0)
            call(GameObject.SceneId, GameObject.Id, values);
        return values;
    }
}
