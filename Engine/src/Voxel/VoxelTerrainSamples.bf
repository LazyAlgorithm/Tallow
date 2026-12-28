using System;
using System.Collections;

namespace Tallow;

/// How the ground is held: 16-bit samples while a chunk is loaded, packed by column when it is only kept.
extension VoxelTerrain
{
	/// What a sample one cell inside the surface holds. 24 of these steps of 1/256 to a cell keep gentle slopes smooth.
	const int32 Unit = 24 * 256;
	/// The deepest a sample goes, a little over five cells from the surface; everything further holds the same.
	const int16 Full = 127 * 256;
	/// What a sample holds where there is no ground at all: outside the tiles.
	const int16 Air = -Full;

	/// The samples of every chunk that is all ground or all air (most of them), so those take no memory of their own.
	static int16[] sSolid = Uniform(Full) ~ delete _;
	static int16[] sEmpty = Uniform(Air) ~ delete _;

	static int16[] Uniform(int16 value)
	{
		let samples = new int16[SampleCount];
		for (var sample in ref samples)
			sample = value;
		return samples;
	}

	static bool Shared(int16[] samples) => samples == sSolid || samples == sEmpty;

	/// A chunk's samples, or its paint, packed without loss: each column keeps only the part between the value it starts
	/// with and the one it ends with, which for ground is a few samples either side of the surface.
	public class PackedSamples
	{
		uint8[] mFirst = new uint8[FaceCount] ~ delete _;
		uint8[] mCount = new uint8[FaceCount] ~ delete _;
		uint16[] mStart = new uint16[FaceCount] ~ delete _;
		int16[] mValues ~ delete _;

		public int Bytes => FaceCount * 4 + mValues.Count * 2;

		this() { }

		/// Packs SampleCount values, read by index.
		public this(delegate int16(int index) at)
		{
			let values = scope List<int16>();
			for (int z < Samples)
			{
				for (int x < Samples)
				{
					int first = 0, last = ChunkCells;
					let bottom = at(SampleIndex(x, 0, z)), top = at(SampleIndex(x, ChunkCells, z));
					while (first < ChunkCells && at(SampleIndex(x, first + 1, z)) == bottom)
						first++;
					while (last > first && at(SampleIndex(x, last - 1, z)) == top)
						last--;
					let column = x + z * Samples;
					mFirst[column] = (uint8)first;
					mCount[column] = (uint8)(last - first + 1);
					mStart[column] = (uint16)values.Count;
					for (int y = first; y <= last; y++)
						values.Add(at(SampleIndex(x, y, z)));
				}
			}
			mValues = new int16[values.Count];
			values.CopyTo(mValues);
		}

		public this(int16[] samples) : this(scope (index) => samples[index]) { }
		public this(uint8[] paint) : this(scope (index) => paint[index]) { }

		public int16 this[int x, int y, int z]
		{
			[Inline]
			get
			{
				let column = x + z * Samples;
				return mValues[mStart[column] + Math.Clamp(y - mFirst[column], 0, mCount[column] - 1)];
			}
		}

		public bool Same(PackedSamples other)
		{
			bool Equal(void* a, void* b, int bytes) => Internal.MemCmp(a, b, bytes) == 0;
			return mValues.Count == other.mValues.Count && Equal(mFirst.Ptr, other.mFirst.Ptr, FaceCount) && Equal(mCount.Ptr, other.mCount.Ptr, FaceCount)
				&& Equal(mValues.Ptr, other.mValues.Ptr, mValues.Count * 2);
		}

		public void Unpack(int16[] samples)
		{
			for (int z < Samples)
				for (int y < Samples)
					for (int x < Samples)
						samples[SampleIndex(x, y, z)] = this[x, y, z];
		}

		public void Unpack(uint8[] paint)
		{
			for (int z < Samples)
				for (int y < Samples)
					for (int x < Samples)
						paint[SampleIndex(x, y, z)] = (uint8)this[x, y, z];
		}

		public void Write(List<uint8> data)
		{
			void Bytes(void* from, int count)
			{
				let start = data.Count;
				data.Count += count;
				Internal.MemCpy(data.Ptr + start, from, count);
			}
			Put(data, (int32)mValues.Count);
			Bytes(mFirst.Ptr, FaceCount);
			Bytes(mCount.Ptr, FaceCount);
			Bytes(mValues.Ptr, mValues.Count * 2);
		}

		/// Reads what Write wrote and moves offset past it. Null when the bytes are cut short or make no sense.
		public static PackedSamples Read(Span<uint8> data, ref int offset)
		{
			if (offset < 0 || data.Length - offset < 4 + FaceCount * 2)
				return null;
			int32 count = 0;
			Internal.MemCpy(&count, data.Ptr + offset, 4);
			if (count < FaceCount || count > SampleCount || data.Length - offset < 4 + FaceCount * 2 + (int)count * 2)
				return null;
			offset += 4;
			let packed = new PackedSamples();
			Internal.MemCpy(packed.mFirst.Ptr, data.Ptr + offset, FaceCount);
			Internal.MemCpy(packed.mCount.Ptr, data.Ptr + offset + FaceCount, FaceCount);
			offset += FaceCount * 2;
			int start = 0;
			for (int column < FaceCount)
			{
				packed.mStart[column] = (uint16)start;
				start += packed.mCount[column];
				if (packed.mCount[column] == 0 || packed.mFirst[column] + packed.mCount[column] > Samples)
				{
					delete packed;
					return null;
				}
			}
			if (start != count)
			{
				delete packed;
				return null;
			}
			packed.mValues = new int16[count];
			Internal.MemCpy(packed.mValues.Ptr, data.Ptr + offset, count * 2);
			offset += count * 2;
			return packed;
		}
	}

	class SavedChunk
	{
		public PackedSamples density ~ delete _;
		/// Null: nothing painted.
		public PackedSamples paint ~ delete _;
		public int32 appliedBrushes;

		public this() { }
		public this(int16[] density, uint8[] paint)
		{
			this.density = new .(density);
			if (paint != null)
				this.paint = new .(paint);
		}

		public bool Same(SavedChunk other) => density.Same(other.density) && (paint == null) == (other.paint == null) && (paint == null || paint.Same(other.paint));
	}
}
