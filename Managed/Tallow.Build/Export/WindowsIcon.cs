using System.Buffers.Binary;

namespace Tallow.ManagedBuild.Export;

/// <summary>Gives a Windows game its icon, the one Explorer, the taskbar and its window show.</summary>
internal static class WindowsIcon
{
    /// <summary>Adds a PNG of up to 256x256 to a program that has no resources yet (the player), as a new section.</summary>
    /// <returns>Null, or why the program was left without one.</returns>
    public static string? Embed(string program, string picture)
    {
        // shortcut: one picture, which Windows scales to every size; add 16, 32 and 48 pixel ones if small icons look rough.
        byte[] png = File.ReadAllBytes(picture);
        if (png.Length < 24 || !png.AsSpan(1, 3).SequenceEqual("PNG"u8))
            return "it is not a PNG";
        uint width = BinaryPrimitives.ReadUInt32BigEndian(png.AsSpan(16)), height = BinaryPrimitives.ReadUInt32BigEndian(png.AsSpan(20));
        if (width is 0 or > 256 || height is 0 or > 256)
            return $"it is {width}x{height}, and Windows takes at most 256x256";

        byte[] old = File.ReadAllBytes(program);
        int pe = (int)U32(old, 0x3C), sections = U16(old, pe + 6), optional = pe + 24, table = optional + U16(old, pe + 20);
        int header = table + sections * 40, last = header - 40, resources = optional + 112 + 2 * 8;
        uint sectionAlign = U32(old, optional + 32), fileAlign = U32(old, optional + 36);
        if (U16(old, optional) != 0x20B || U32(old, resources) != 0 || header + 40 > U32(old, optional + 60))
            return "the player already has resources, or no room for them";
        uint address = Align(U32(old, last + 12) + Math.Max(U32(old, last + 8), U32(old, last + 16)), sectionAlign);

        // Type, name and language, each a directory: 16 bytes and 8 for every entry. Type 3 is a picture and 14 a group of them.
        byte[] group = [0, 0, 1, 0, 1, 0, (byte)width, (byte)height, 0, 0, 1, 0, 32, 0, .. BitConverter.GetBytes(png.Length), 1, 0];
        var data = new List<byte>();
        void Directory(params (uint Id, uint At)[] entries)
        {
            data.AddRange(new byte[14]);
            data.AddRange(BitConverter.GetBytes((ushort)entries.Length));
            foreach ((uint id, uint at) in entries)
                data.AddRange([.. BitConverter.GetBytes(id), .. BitConverter.GetBytes(at)]);
        }
        const uint Below = 0x80000000;
        Directory((3, Below | 32), (14, Below | 56));
        Directory((1, Below | 80));
        Directory((1, Below | 104));
        Directory((0, 128));
        Directory((0, 144));
        uint pictureAt = 160 + Align((uint)group.Length, 8);
        foreach ((uint at, int length) in new[] { (pictureAt, png.Length), (160u, group.Length) })
            data.AddRange([.. BitConverter.GetBytes(address + at), .. BitConverter.GetBytes(length), .. new byte[8]]);
        data.AddRange(group);
        data.AddRange(new byte[pictureAt - data.Count]);
        data.AddRange(png);

        uint start = Align((uint)old.Length, fileAlign), size = Align((uint)data.Count, fileAlign);
        var made = new byte[start + size];
        old.CopyTo(made, 0);
        data.CopyTo(made, (int)start);
        void Set(int at, uint value) => BitConverter.TryWriteBytes(made.AsSpan(at), value);
        BitConverter.TryWriteBytes(made.AsSpan(pe + 6), (ushort)(sections + 1));
        Set(optional + 8, U32(old, optional + 8) + size);
        Set(optional + 56, Align(address + (uint)data.Count, sectionAlign));
        Set(resources, address);
        Set(resources + 4, (uint)data.Count);
        ".rsrc"u8.CopyTo(made.AsSpan(header));
        Set(header + 8, (uint)data.Count);
        Set(header + 12, address);
        Set(header + 16, size);
        Set(header + 20, start);
        Set(header + 36, 0x40000040); // readable data
        File.WriteAllBytes(program, made);
        return null;
    }

    static uint Align(uint value, uint to) => (value + to - 1) / to * to;
    static uint U32(byte[] data, int at) => BitConverter.ToUInt32(data, at);
    static ushort U16(byte[] data, int at) => BitConverter.ToUInt16(data, at);
}
