using System.Numerics;
using System.Runtime.InteropServices;

namespace Tallow;

/// <summary>One point a <see cref="Curve"/> goes through.</summary>
public struct CurvePoint
{
    /// <summary>A point at a place, everything else worked out.</summary>
    public CurvePoint(Vector3 position)
    {
        Position = position;
        Width = 1;
    }

    /// <summary>Where it is.</summary>
    public Vector3 Position;
    /// <summary>Which way and how far the curve leaves the point (it arrives along the same line from the other side). Zero:
    /// worked out from the points either side.</summary>
    public Vector3 Handle;
    /// <summary>Degrees it leans over to its right: a banked bend.</summary>
    public float Roll;
    /// <summary>How wide the curve is here, as a multiple of the width of what is built along it.</summary>
    public float Width;
    /// <summary>A sharp corner, instead of curving through.</summary>
    public bool Corner;

    /// <summary>A place as a point.</summary>
    public static implicit operator CurvePoint(Vector3 position) => new(position);
}

/// <summary>A place along a <see cref="Curve"/>: where it is and which way it faces.</summary>
[StructLayout(LayoutKind.Sequential)]
public readonly struct CurveFrame
{
    /// <summary>Where it is.</summary>
    public readonly Vector3 Position;
    /// <summary>Which way the curve goes here.</summary>
    public readonly Vector3 Forward;
    /// <summary>Which way is up here.</summary>
    public readonly Vector3 Up;
    /// <summary>Metres from the curve's start, along it.</summary>
    public readonly float Distance;
    /// <summary>How wide it is here (<see cref="CurvePoint.Width"/>).</summary>
    public readonly float Width;
    internal readonly float Miter;

    internal CurveFrame(Vector3 position, Vector3 forward, Vector3 up, float distance, float width)
    {
        (Position, Forward, Up, Distance, Width, Miter) = (position, forward, up, distance, width, 1);
    }

    /// <summary>The curve's right-hand side here.</summary>
    public Vector3 Right => Vector3.Cross(Up, Forward);

    /// <summary>The rotation of an object facing along the curve.</summary>
    public Quaternion Rotation
    {
        get
        {
            Vector3 right = Right;
            return Quaternion.Normalize(Quaternion.CreateFromRotationMatrix(new Matrix4x4(
                right.X, right.Y, right.Z, 0, Up.X, Up.Y, Up.Z, 0, Forward.X, Forward.Y, Forward.Z, 0, 0, 0, 0, 1)));
        }
    }

    /// <summary>A place beside the curve: metres to its right, and up.</summary>
    public Vector3 Offset(float right, float up = 0) => Position + Right * right + Up * up;
}

/// <summary>
/// A curve through points, for anything that follows or is built along a line: roads, rivers, fences, pipes, a camera's
/// or a platform's way. It needs no scene, terrain or component.
/// <code>
/// var road = new Curve(new(0, 0, 0), new(20, 2, 10), new(45, 0, 0));
/// Vector3 halfway = road.PointAt(road.Length / 2);
/// foreach (CurveFrame post in road.Every(3)) { /* place a post at post.Offset(2.5f), turned post.Rotation */ }
/// road.BuildRoad(width: 4).ApplyTo(gameObject);
/// </code>
/// Distances are metres along the curve, so moving at an even speed is adding to a distance. A
/// <see cref="CurvePath"/> is the same drawn in the editor: <see cref="CurvePath.GetCurve"/>.
/// </summary>
public sealed class Curve
{
    private readonly List<CurvePoint> _points = [];
    private CurveFrame[]? _frames;
    private bool _closed, _upright = true;
    private float _spacing = 1;

    /// <summary>A curve with no points yet.</summary>
    public Curve() { }

    /// <summary>A curve through some places.</summary>
    public Curve(params ReadOnlySpan<Vector3> places)
    {
        foreach (Vector3 place in places)
            _points.Add(place);
    }

    /// <summary>A curve through some points.</summary>
    public Curve(IEnumerable<CurvePoint> points, bool closed = false)
    {
        _points.AddRange(points);
        _closed = closed;
    }

    /// <summary>Joins the last point to the first (with three points or more).</summary>
    public bool Closed { get => _closed; set => Set(ref _closed, value); }

    /// <summary>Keeps it level from side to side, as a road is (the default). False: it turns as little as possible, for loops
    /// and pipes that go straight up.</summary>
    public bool Upright { get => _upright; set => Set(ref _upright, value); }

    /// <summary>Metres between the places it is worked out at (1): smaller follows tight bends more closely and makes finer
    /// meshes.</summary>
    public float Spacing
    {
        get => _spacing;
        set
        {
            ArgumentOutOfRangeException.ThrowIfNegativeOrZero(value);
            Set(ref _spacing, value);
        }
    }

    private void Set<T>(ref T field, T value)
    {
        field = value;
        _frames = null;
    }

    /// <summary>How many points it has.</summary>
    public int Count => _points.Count;

    /// <summary>A point; set it to move or change it.</summary>
    public CurvePoint this[int index]
    {
        get => _points[index];
        set
        {
            _points[index] = value;
            _frames = null;
        }
    }

    /// <summary>Adds a point at the end.</summary>
    public void Add(CurvePoint point) => Insert(_points.Count, point);

    /// <summary>Adds a point before another.</summary>
    public void Insert(int index, CurvePoint point)
    {
        _points.Insert(index, point);
        _frames = null;
    }

    /// <summary>Takes a point away.</summary>
    public void RemoveAt(int index)
    {
        _points.RemoveAt(index);
        _frames = null;
    }

    private bool IsLoop => _closed && _points.Count > 2;

    /// <summary>The curve as places close together, about <see cref="Spacing"/> apart: what everything else here is worked
    /// out from.</summary>
    public ReadOnlySpan<CurveFrame> Frames
    {
        get
        {
            if (_frames != null)
                return _frames;
            float[] points = Pack(_points);
            float[] buffer = new float[256 * FrameFloats];
            int count = CSharpCurves.Sample(points, _closed, _upright, _spacing, buffer);
            if (count > buffer.Length)
            {
                buffer = new float[count];
                count = CSharpCurves.Sample(points, _closed, _upright, _spacing, buffer);
            }
            return _frames = MemoryMarshal.Cast<float, CurveFrame>(buffer.AsSpan(0, count)).ToArray();
        }
    }

    private const int FrameFloats = 12;

    internal static float[] Pack(List<CurvePoint> points)
    {
        var values = new float[points.Count * 9];
        for (int i = 0; i < points.Count; i++)
        {
            CurvePoint p = points[i];
            // A point made without its constructor has no width: an ordinary one.
            ReadOnlySpan<float> one = [p.Position.X, p.Position.Y, p.Position.Z, p.Handle.X, p.Handle.Y, p.Handle.Z,
                p.Roll, p.Width == 0 ? 1 : p.Width, p.Corner ? 1 : 0];
            one.CopyTo(values.AsSpan(i * 9));
        }
        return values;
    }

    /// <summary>How long it is, in metres.</summary>
    public float Length => Frames.Length == 0 ? 0 : Frames[^1].Distance;

    /// <summary>The place a distance along it. A closed curve goes round again; an open one stops at its ends.</summary>
    public CurveFrame At(float distance)
    {
        ReadOnlySpan<CurveFrame> frames = Frames;
        if (frames.Length == 0)
            throw new InvalidOperationException("The curve has no points.");
        float total = frames[^1].Distance;
        if (IsLoop && total > 0)
            distance -= MathF.Floor(distance / total) * total;
        if (!(distance > 0) || frames.Length == 1)
            return frames[0];
        if (distance >= total)
            return frames[^1];
        int low = 0, high = frames.Length - 1;
        while (high - low > 1)
        {
            int middle = (low + high) / 2;
            if (frames[middle].Distance <= distance)
                low = middle;
            else
                high = middle;
        }
        CurveFrame a = frames[low], b = frames[high];
        float t = b.Distance > a.Distance ? (distance - a.Distance) / (b.Distance - a.Distance) : 0;
        Vector3 forward = Vector3.Normalize(Vector3.Lerp(a.Forward, b.Forward, t));
        Vector3 up = Vector3.Lerp(a.Up, b.Up, t);
        up = Vector3.Normalize(up - forward * Vector3.Dot(up, forward));
        return new CurveFrame(Vector3.Lerp(a.Position, b.Position, t), forward, up, distance, a.Width + (b.Width - a.Width) * t);
    }

    /// <summary>The point a distance along it, in metres.</summary>
    public Vector3 PointAt(float distance) => At(distance).Position;

    /// <summary>The point a part of the way along it: 0 the start, 0.5 halfway, 1 the end.</summary>
    public Vector3 PointAtPart(float part) => At(part * Length).Position;

    /// <summary>How far along it (metres) the place nearest a point is: <c>curve.At(curve.Nearest(player))</c>.</summary>
    public float Nearest(Vector3 point)
    {
        ReadOnlySpan<CurveFrame> frames = Frames;
        float best = float.MaxValue, at = 0;
        for (int i = 0; i + 1 < frames.Length; i++)
        {
            Vector3 from = frames[i].Position, way = frames[i + 1].Position - from;
            float length = way.LengthSquared();
            float t = length > 1e-12f ? Math.Clamp(Vector3.Dot(point - from, way) / length, 0, 1) : 0;
            float away = Vector3.DistanceSquared(from + way * t, point);
            if (away >= best)
                continue;
            best = away;
            at = frames[i].Distance + (frames[i + 1].Distance - frames[i].Distance) * t;
        }
        return at;
    }

    /// <summary>Places evenly spread from the start to the end, as near to <paramref name="spacing"/> metres apart as comes out
    /// even: posts, lamps, trees. A closed curve does not get its start twice.</summary>
    public CurveFrame[] Every(float spacing)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(spacing);
        return Divide(Math.Max((int)MathF.Round(Length / spacing), 1) + (IsLoop ? 0 : 1));
    }

    /// <summary>That many places, evenly spread from the start to the end.</summary>
    public CurveFrame[] Divide(int count)
    {
        ArgumentOutOfRangeException.ThrowIfLessThan(count, 1);
        var places = new CurveFrame[count];
        float step = count == 1 ? 0 : Length / (IsLoop ? count : count - 1);
        for (int i = 0; i < count; i++)
            places[i] = At(i * step);
        return places;
    }

    /// <summary>Puts every point on the ground (<paramref name="above"/> metres over it), after adding points so that there is
    /// one at least every <paramref name="spacing"/> metres. A smaller spacing follows the ground more closely; a larger one
    /// makes a smoother road. Points with no ground under them stay where they are. Handles go back to automatic.</summary>
    public void FollowGround(VoxelTerrain terrain, float spacing = 10, float above = 0)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(spacing);
        if (_points.Count == 0)
            return;
        var onGround = new List<CurvePoint>();
        var starts = new List<float>();
        // Where along the curve each of its points is, in order.
        float from = 0;
        ReadOnlySpan<CurveFrame> frames = Frames;
        foreach (CurvePoint point in _points)
        {
            float best = float.MaxValue, at = from;
            foreach (CurveFrame frame in frames)
            {
                if (frame.Distance < from)
                    continue;
                float away = Vector3.DistanceSquared(frame.Position, point.Position);
                if (away < best)
                    (best, at) = (away, frame.Distance);
                if (away < 1e-8f)
                    break;
            }
            starts.Add(from = at);
        }
        int pieces = IsLoop ? _points.Count : _points.Count - 1;
        for (int i = 0; i < _points.Count; i++)
        {
            onGround.Add(_points[i] with { Handle = default });
            if (i >= pieces)
                break;
            float end = i + 1 < _points.Count ? starts[i + 1] : Length;
            int parts = Math.Max((int)MathF.Ceiling((end - starts[i]) / spacing), 1);
            for (int part = 1; part < parts; part++)
            {
                CurveFrame place = At(starts[i] + (end - starts[i]) * part / parts);
                onGround.Add(new CurvePoint(place.Position) { Width = place.Width });
            }
        }
        _points.Clear();
        foreach (CurvePoint point in onGround)
            _points.Add(terrain.HeightAt(point.Position) is { } height
                ? point with { Position = new Vector3(point.Position.X, height + above, point.Position.Z) } : point);
        _frames = null;
    }

    /// <summary>The same curve that much higher: 0.05 keeps a road's surface just clear of the path levelled for it.</summary>
    public Curve Raised(float metres) => Transformed(Matrix4x4.CreateTranslation(0, metres, 0));

    /// <summary>The same curve, moved, turned and scaled (an object's own space to the world, say).</summary>
    public Curve Transformed(Matrix4x4 matrix)
    {
        var moved = new Curve { Closed = _closed, Upright = _upright, Spacing = _spacing };
        foreach (CurvePoint point in _points)
            moved._points.Add(point with { Position = Vector3.Transform(point.Position, matrix), Handle = Vector3.TransformNormal(point.Handle, matrix) });
        return moved;
    }

    // ---- meshes ----

    /// <summary>A flat strip with its top on the curve: a road, a river, a rail. With a thickness it is solid.</summary>
    public CurveMesh BuildRoad(float width, float thickness = 0, float textureLength = 4)
    {
        float half = width / 2;
        return thickness > 0
            ? Build([new(-half, 0), new(half, 0), new(half, -thickness), new(-half, -thickness)], true, false, textureLength)
            : Build([new(-half, 0), new(half, 0)], false, false, textureLength);
    }

    /// <summary>A round pipe with the curve down its middle.</summary>
    public CurveMesh BuildPipe(float radius, int sides = 16, float textureLength = 4)
    {
        ArgumentOutOfRangeException.ThrowIfLessThan(sides, 3);
        var outline = new Vector2[sides];
        for (int i = 0; i < sides; i++)
        {
            (float sine, float cosine) = MathF.SinCos(-i * MathF.Tau / sides);
            outline[i] = new Vector2(cosine, sine) * radius;
        }
        return Build(outline, true, true, textureLength);
    }

    /// <summary>A wall standing on the curve.</summary>
    public CurveMesh BuildWall(float height, float thickness = 0.2f, float textureLength = 4)
    {
        float half = thickness / 2;
        return Build([new(-half, 0), new(-half, height), new(half, height), new(half, 0)], true, false, textureLength);
    }

    /// <summary>
    /// Any outline run along the curve: gutters, rails, a tunnel's lining. X is across (to the curve's right) and Y up,
    /// listed clockwise as seen looking along the curve (left to right over the top): that side of it is the outside.
    /// <paramref name="closed"/> joins its end to its start and closes the ends of an open curve. <paramref name="smooth"/>
    /// shades round its corners. One repeat of the texture covers <paramref name="textureLength"/> metres of curve.
    /// </summary>
    public CurveMesh Build(ReadOnlySpan<Vector2> outline, bool closed = true, bool smooth = false, float textureLength = 4)
    {
        if (outline.Length < 2)
            throw new ArgumentException("An outline needs two points or more.", nameof(outline));
        if (_points.Count < 2)
            throw new InvalidOperationException("The curve needs two points or more.");
        float[] frames = MemoryMarshal.Cast<CurveFrame, float>(Frames).ToArray();
        float[] shape = MemoryMarshal.Cast<Vector2, float>(outline).ToArray();
        float[] sizes = new float[2];
        float[] values = new float[CSharpCurves.Extrude(frames, IsLoop, shape, closed, smooth, textureLength, sizes, [])];
        CSharpCurves.Extrude(frames, IsLoop, shape, closed, smooth, textureLength, sizes, values);
        int vertices = (int)sizes[0], indices = (int)sizes[1];
        var mesh = new CurveMesh(new Vector3[vertices], new Vector3[vertices], new Vector2[vertices], new int[indices]);
        for (int i = 0; i < vertices; i++)
        {
            ReadOnlySpan<float> v = values.AsSpan(i * 8, 8);
            mesh.Positions[i] = new Vector3(v[0], v[1], v[2]);
            mesh.Normals[i] = new Vector3(v[3], v[4], v[5]);
            mesh.Uvs[i] = new Vector2(v[6], v[7]);
        }
        for (int i = 0; i < indices; i++)
            mesh.Triangles[i] = (int)values[vertices * 8 + i];
        return mesh;
    }
}

/// <summary>A mesh built along a <see cref="Curve"/>, in the space the curve's points are in: change it, or give it to an
/// object.</summary>
public sealed record CurveMesh(Vector3[] Positions, Vector3[] Normals, Vector2[] Uvs, int[] Triangles)
{
    /// <summary>Draws it with an object's Mesh Renderer (added if there is none). The points count from that object: for a curve
    /// in world space, one at the origin.</summary>
    /// <param name="gameObject">The object.</param>
    /// <param name="collider">Gives it collision too, so that things can stand and drive on it.</param>
    public void ApplyTo(GameObject gameObject, bool collider = false)
    {
        MeshRenderer renderer = gameObject.TryGetComponent(out MeshRenderer has) ? has : gameObject.AddComponent<MeshRenderer>();
        renderer.SetMesh(Positions, Triangles, Normals, Uvs);
        if (!collider)
            return;
        // It collides as whatever the renderer draws.
        MeshCollider shape = gameObject.TryGetComponent(out MeshCollider found) ? found : gameObject.AddComponent<MeshCollider>();
        shape.Refresh();
    }
}

public readonly partial record struct CurvePath
{
    /// <summary>The curve as it is now, in the world: a copy, for following it, placing things along it and building meshes.
    /// Keep it rather than asking each frame.</summary>
    public Curve GetCurve() => Read(true);

    /// <summary>The curve in the object's own space.</summary>
    public Curve GetLocalCurve() => Read(false);

    private Curve Read(bool world)
    {
        float[] buffer = new float[32 * 9];
        int count = CSharpCurves.PathPoints(GameObject.SceneId, GameObject.Id, world, buffer);
        if (count > buffer.Length)
            count = CSharpCurves.PathPoints(GameObject.SceneId, GameObject.Id, world, buffer = new float[count]);
        if (count < 0)
            throw ActionText.Missing(GameObject, "Curve Path");
        var curve = new Curve { Closed = Closed, Upright = Upright, Spacing = Math.Max(Spacing, 0.01f) };
        for (int i = 0; i < count; i += 9)
        {
            ReadOnlySpan<float> v = buffer.AsSpan(i, 9);
            curve.Add(new CurvePoint(new Vector3(v[0], v[1], v[2])) { Handle = new Vector3(v[3], v[4], v[5]), Roll = v[6], Width = v[7], Corner = v[8] != 0 });
        }
        return curve;
    }

    /// <summary>Gives it other points, in the object's own space, and draws its road, pipe or wall again.</summary>
    public void SetPoints(IEnumerable<CurvePoint> points)
    {
        if (!CSharpCurves.SetPathPoints(GameObject.SceneId, GameObject.Id, Curve.Pack([.. points])))
            throw ActionText.Missing(GameObject, "Curve Path");
    }

    /// <summary>Shapes the ground under it as its Ground setting says: a path, a tunnel, or a path that tunnels through hills. The
    /// scene's terrain, unless one is given. It stays when the curve moves on. False when there is nothing to do. In
    /// multiplayer it happens on every machine: call it on the server only.</summary>
    public bool ShapeTerrain(VoxelTerrain? terrain = null)
    {
        int result = CSharpCurves.PathShapeTerrain(GameObject.SceneId, GameObject.Id, terrain?.GameObject.Id ?? 0);
        return result < 0 ? throw ActionText.Missing(GameObject, "Curve Path") : result > 0;
    }
}
