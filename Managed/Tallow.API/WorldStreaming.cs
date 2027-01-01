namespace Tallow;

/// <summary>A cell of a streamed world: its place in the grid. It covers X to X + 1 and Z to Z + 1 times the cell size
/// (<see cref="SceneEnvironment.StreamingCellSize"/>), in metres from the middle of the world as it was made.</summary>
public readonly record struct StreamingCell(int X, int Z);

/// <summary>
/// Hears a streamed world's cells come and go (Scene Settings > World Streaming). Each event gives the cells it is about,
/// one or more, and the size they all have in metres. They are raised once a frame, on the game thread. Cells with
/// nothing in them are left out unless Stream Empty Cells is on in the Scene Settings. Take your handlers off in
/// <c>OnDestroy</c>.
/// </summary>
public static class WorldStreaming
{
    /// <summary>Handles cells that came in or went out.</summary>
    public delegate void CellsHandler(IReadOnlyList<StreamingCell> cells, float cellSize);

    /// <summary>Handles cells that became relevant to a client, or stopped being.</summary>
    public delegate void RelevanceHandler(int clientId, bool relevant, IReadOnlyList<StreamingCell> cells, float cellSize);

    private static CellsHandler? sIn, sOut;
    private static RelevanceHandler? sRelevance;

    /// <summary>Cells whose objects were added to the scene on this machine. The first time it is raised it has the cells
    /// that were already in.</summary>
    public static event CellsHandler? CellsStreamedIn
    {
        add { sIn += value; Hook(); }
        remove { sIn -= value; Hook(); }
    }

    /// <summary>Cells whose objects were taken out of the scene on this machine.</summary>
    public static event CellsHandler? CellsStreamedOut
    {
        add { sOut += value; Hook(); }
        remove { sOut -= value; Hook(); }
    }

    /// <summary>Server only: cells that came within a client's reach (the Load Radius round the Streaming Sources it
    /// owns, or round its character without one), or left it. A client that disconnects leaves all of its cells. The
    /// host's own player has no events here: see <see cref="CellsStreamedIn"/>.</summary>
    public static event RelevanceHandler? CellRelevanceChanged
    {
        add { sRelevance += value; Hook(); }
        remove { sRelevance -= value; Hook(); }
    }

    /// <summary>A game is unloading: drop its handlers, so nothing keeps its assembly alive.</summary>
    internal static void ClearHandlers()
    {
        sIn = sOut = null;
        sRelevance = null;
        Hook();
    }

    private static void Hook()
    {
        bool any = sIn != null || sOut != null || sRelevance != null;
        CSharpWorldStreaming.Listen(any);
        // Hooked again each time: a game that stopped dropped the hook (GameThread.Stop).
        GameThread.EachFrame -= Raise;
        if (any)
            GameThread.EachFrame += Raise;
    }

    private static void Raise()
    {
        float size = CSharpWorldStreaming.CellSize();
        List<StreamingCell>? went = Take(1), came = Take(0);
        if (went != null)
            sOut?.Invoke(went, size);
        if (came != null)
            sIn?.Invoke(came, size);
        for (int group; (group = CSharpWorldStreaming.NextRelevance()) >= 0;)
        {
            var cells = new List<StreamingCell>();
            do
                cells.Add(Cell(CSharpWorldStreaming.Take(2)));
            while (CSharpWorldStreaming.NextRelevance() == group);
            sRelevance?.Invoke(group >> 1, (group & 1) != 0, cells, size);
        }
    }

    private static List<StreamingCell>? Take(int kind)
    {
        List<StreamingCell>? cells = null;
        for (long key; (key = CSharpWorldStreaming.Take(kind)) != long.MinValue;)
            (cells ??= []).Add(Cell(key));
        return cells;
    }

    private static StreamingCell Cell(long key) => new((int)(key >> 32), (int)key);
}
