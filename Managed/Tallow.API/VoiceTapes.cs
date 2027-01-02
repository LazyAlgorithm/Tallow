using System.Numerics;

namespace Tallow;

/// <summary>
/// What a <see cref="VoiceRecorder"/> heard in the world. It is plain bytes (about 3 kB for each second of one person
/// talking, and little for the game's sounds, which are kept by name), to keep in memory, a file or a save.
/// </summary>
public sealed class VoiceRecording
{
    internal readonly byte[] Bytes;

    private VoiceRecording(byte[] bytes, float length) => (Bytes, Length) = (bytes, length);

    /// <summary>How long it is, in seconds.</summary>
    public float Length { get; }

    /// <summary>A copy of its bytes, to store.</summary>
    public byte[] ToArray() => (byte[])Bytes.Clone();

    /// <summary>A recording from bytes that <see cref="ToArray"/> gave.</summary>
    /// <exception cref="ArgumentException">The bytes are not a whole recording.</exception>
    public static VoiceRecording FromArray(byte[] bytes)
    {
        ArgumentNullException.ThrowIfNull(bytes);
        float length = CSharpVoiceTapes.Length(bytes);
        if (length < 0)
            throw new ArgumentException("These bytes are not a voice recording.", nameof(bytes));
        return new((byte[])bytes.Clone(), length);
    }
}

/// <summary>
/// Records what is heard near a point of the world: what players say, in a session with voice chat on, and the sounds the
/// game plays there (Audio Sources with Spatial on, and <see cref="Audio.PlayOneShot(string, Vector3, float)"/>). Server
/// only, or a game without a session. Each is as loud as it is at that point. A recording ends by itself after an hour.
/// </summary>
public sealed class VoiceRecorder
{
    private readonly int mId;

    private VoiceRecorder(int id) =>
        mId = id != 0 ? id : throw new InvalidOperationException("Voices are recorded on the server, at an object that exists.");

    /// <summary>Starts recording at a point. Voices and sounds fade with distance and are silent at
    /// <paramref name="range"/> metres. Without <paramref name="sounds"/> it records voices only.</summary>
    public static VoiceRecorder Start(Scene scene, Vector3 position, float range = 15, bool sounds = true) =>
        new(CSharpVoiceTapes.Record(scene.SessionId, 0, position, range, sounds));

    /// <summary>Starts recording at an object, such as the recorder a player carries, as it moves.</summary>
    public static VoiceRecorder Start(GameObject gameObject, float range = 15, bool sounds = true) =>
        new(CSharpVoiceTapes.Record(gameObject.SceneId, gameObject.Id, default, range, sounds));

    /// <summary>Ends the recording and gives it back.</summary>
    /// <exception cref="InvalidOperationException">It was ended before, or its scene is gone.</exception>
    public VoiceRecording Stop()
    {
        int size = CSharpVoiceTapes.Finish(mId);
        if (size < 0)
            throw new InvalidOperationException("This recorder has stopped.");
        var bytes = new byte[size];
        CSharpVoiceTapes.CopyFinished(bytes);
        return VoiceRecording.FromArray(bytes);
    }
}

/// <summary>
/// A <see cref="VoiceRecording"/> in the world, heard by the players near it. Made on the server, which keeps the
/// recording: a client is sent only what it is about to need, while it is within <see cref="BufferRange"/>. It goes
/// with the object it is on.
/// </summary>
public sealed class VoiceTape
{
    private readonly int mId;
    private float mVolume = 1, mMinDistance = 1, mAudibleRange = 20, mBufferRange = 40;
    private Vector3 mBufferOffset;

    /// <summary>Puts a recording at a point.</summary>
    public VoiceTape(Scene scene, Vector3 position, VoiceRecording recording) :
        this(CSharpVoiceTapes.Place(scene.SessionId, 0, position, recording.Bytes)) { }

    /// <summary>Puts a recording on an object, which it follows.</summary>
    public VoiceTape(GameObject gameObject, VoiceRecording recording) :
        this(CSharpVoiceTapes.Place(gameObject.SceneId, gameObject.Id, default, recording.Bytes)) { }

    private VoiceTape(int id) =>
        mId = id != 0 ? id : throw new InvalidOperationException("Voice tapes are made on the server, on an object that exists.");

    /// <summary>How loud it is (1 as recorded).</summary>
    public float Volume { get => mVolume; set { mVolume = value; Set(); } }

    /// <summary>It is at full volume up to this distance, in metres.</summary>
    public float MinDistance { get => mMinDistance; set { mMinDistance = value; Set(); } }

    /// <summary>It is silent from this distance on, in metres.</summary>
    public float AudibleRange { get => mAudibleRange; set { mAudibleRange = value; Set(); } }

    /// <summary>Players within this distance are sent the recording, so that it is there before they can hear it. Never
    /// less than <see cref="AudibleRange"/>.</summary>
    public float BufferRange { get => mBufferRange; set { mBufferRange = value; Set(); } }

    /// <summary>Moves the middle of the buffer range away from the tape, towards where players come from.</summary>
    public Vector3 BufferOffset { get => mBufferOffset; set { mBufferOffset = value; Set(); } }

    /// <summary>Whether it is playing.</summary>
    public bool IsPlaying => CSharpVoiceTapes.Time(mId) >= 0;

    /// <summary>Where it is in the recording, in seconds; 0 when it is not playing.</summary>
    public float Time => Math.Max(CSharpVoiceTapes.Time(mId), 0);

    /// <summary>Whether it is still in the world.</summary>
    public bool Exists => CSharpVoiceTapes.Time(mId) != -2;

    /// <summary>Sends its first five seconds to the players in range now, before it plays: when someone picks it up, say.
    /// It stays so until <see cref="StopBuffering"/>. Playing sends it in any case.</summary>
    public void Buffer() => CSharpVoiceTapes.Command(mId, 2, 0);

    /// <summary>Players have nothing of it again once it is not playing.</summary>
    public void StopBuffering() => CSharpVoiceTapes.Command(mId, 3, 0);

    /// <summary>Plays it for everyone in range, from a place in the recording.</summary>
    public void Play(float fromSeconds = 0) => CSharpVoiceTapes.Command(mId, 1, fromSeconds);

    /// <summary>Stops it.</summary>
    public void Stop() => CSharpVoiceTapes.Command(mId, 0, 0);

    /// <summary>Takes it out of the world.</summary>
    public void Remove() => CSharpVoiceTapes.Command(mId, 4, 0);

    private void Set() => CSharpVoiceTapes.Set(mId, mVolume, mMinDistance, mAudibleRange, mBufferRange, mBufferOffset);
}
