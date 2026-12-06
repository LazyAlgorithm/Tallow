using System;

namespace Stampede2D.Globals;

// Scalar is the simulation floating point type. Same-architecture lockstep uses
// deterministic IEEE-754 float; a fixed-point backend can later replace the
// alias here without touching collision or solver code.
public typealias Scalar = float;

// Deterministic math used by every simulation stage. Trigonometry is implemented
// in pure Beef (Cody-Waite range reduction + polynomials over float) so results
// never depend on the host libm (glibc vs ucrt vs libSystem). Square root uses
// the LLVM/CPU sqrt instruction, which IEEE-754 guarantees is correctly rounded.
public static class PhysicsMath
{
	public const Scalar Pi = 3.14159265358979323846f;
	public const Scalar TwoPi = 6.28318530717958647692f;
	public const Scalar HalfPi = 1.57079632679489661923f;
	public const Scalar TwoOverPi = 0.63661977236758134308f;

	public const Scalar Epsilon = 0.000001f;

	// pi/2 split into three float chunks so range reduction keeps the reduced
	// argument accurate well past one full turn.
	private const Scalar Pio2High = 1.57079625129699707031f;
	private const Scalar Pio2Mid = 7.54978941586159635335e-08f;
	private const Scalar Pio2Low = 5.39030252995776476554e-15f;

	public const uint64 FnvOffsetBasis = 0xCBF29CE484222325;
	public const uint64 FnvPrime = 0x100000001B3;

	public static Scalar Abs(Scalar value) => Math.Abs(value);

	// Deterministic floor used by the ratchet tooth lattice. Ratchet angles are
	// small and finite, so the int32 truncation is exact.
	public static Scalar Floor(Scalar value)
	{
		if (value >= 0.0f)
			return (Scalar)(int32)value;

		int32 truncated = (int32)value;
		if ((Scalar)truncated == value)
			return value;
		return (Scalar)(truncated - 1);
	}

	// -0.0f compares equal to +0.0f; always publish the canonical +0.0f pattern.
	public static Scalar NormalizeZero(Scalar value)
	{
		if (value == 0.0f)
			return 0.0f;
		return value;
	}

	// IEEE-754 correctly rounded square root (hardware/LLVM intrinsic).
	[Inline]
	public static Scalar Sqrt(Scalar value) => Math.Sqrt(value);

	public static Scalar SafeDiv(Scalar numerator, Scalar denominator)
	{
		return SafeDiv(numerator, denominator, Epsilon);
	}

	public static Scalar SafeDiv(Scalar numerator, Scalar denominator, Scalar epsilon)
	{
		if (denominator > epsilon || denominator < -epsilon)
			return numerator / denominator;
		return 0.0f;
	}

	[Inline]
	public static Scalar Sin(Scalar radians)
	{
		Scalar reduced;
		int32 quadrant = ReduceByHalfPi(radians, out reduced) & 3;

		switch (quadrant)
		{
		case 0: return SinPoly(reduced);
		case 1: return CosPoly(reduced);
		case 2: return -SinPoly(reduced);
		default: return -CosPoly(reduced);
		}
	}

	[Inline]
	public static Scalar Cos(Scalar radians)
	{
		Scalar reduced;
		int32 quadrant = ReduceByHalfPi(radians, out reduced) & 3;

		switch (quadrant)
		{
		case 0: return CosPoly(reduced);
		case 1: return -SinPoly(reduced);
		case 2: return -CosPoly(reduced);
		default: return SinPoly(reduced);
		}
	}

	public static Scalar Atan(Scalar value)
	{
		if (Math.Abs(value) <= 1.0f)
			return AtanPoly(value);

		// atan(x) = sign(x) * pi/2 - atan(1 / x) for |x| > 1
		Scalar result = HalfPi - AtanPoly(1.0f / Math.Abs(value));
		return value < 0.0f ? -result : result;
	}

	public static Scalar Atan2(Scalar y, Scalar x)
	{
		// -0.0f compares equal to +0.0f, so the branches below already treat it
		// as the canonical zero without normalizing the arguments.
		if (x == 0.0f)
		{
			if (y > 0.0f)
				return HalfPi;
			if (y < 0.0f)
				return -HalfPi;
			return 0.0f;
		}

		Scalar absX = Math.Abs(x);
		Scalar absY = Math.Abs(y);

		Scalar angle;
		if (absY <= absX)
			angle = AtanPoly(absY / absX);
		else
			angle = HalfPi - AtanPoly(absX / absY);

		if (x < 0.0f)
			angle = Pi - angle;

		return y < 0.0f ? -angle : angle;
	}

	// n = round(radians / (pi/2)), reduced = radians - n * (pi/2), returned n.
	[Inline]
	private static int32 ReduceByHalfPi(Scalar radians, out Scalar reduced)
	{
		Scalar scaled = radians * TwoOverPi;
		Scalar rounded = scaled + (scaled >= 0.0f ? 0.5f : -0.5f);
		int32 n = (int32)rounded;
		Scalar nScalar = (Scalar)n;

		reduced = radians - nScalar * Pio2High;
		reduced -= nScalar * Pio2Mid;
		reduced -= nScalar * Pio2Low;
		return n;
	}

	// sin(x) on [-pi/4, pi/4]
	[Inline]
	private static Scalar SinPoly(Scalar value)
	{
		Scalar z = value * value;
		Scalar poly = 2.7557314297e-06f;
		poly = poly * z + -1.9841270114e-04f;
		poly = poly * z + 8.3333337680e-03f;
		poly = poly * z + -1.6666667163e-01f;
		return value + value * z * poly;
	}

	// cos(x) on [-pi/4, pi/4]
	[Inline]
	private static Scalar CosPoly(Scalar value)
	{
		Scalar z = value * value;
		Scalar poly = 2.4801587642e-05f;
		poly = poly * z + -1.3888889225e-03f;
		poly = poly * z + 4.1666667908e-02f;
		poly = poly * z + -5.0e-01f;
		return 1.0f + z * poly;
	}

	// atan(x) minimax polynomial on [-1, 1]
	private static Scalar AtanPoly(Scalar value)
	{
		Scalar z = value * value;
		Scalar poly = 2.866225700e-03f;
		poly = poly * z + -1.616573670e-02f;
		poly = poly * z + 4.290961380e-02f;
		poly = poly * z + -7.528964000e-02f;
		poly = poly * z + 1.065626393e-01f;
		poly = poly * z + -1.420889944e-01f;
		poly = poly * z + 1.999355085e-01f;
		poly = poly * z + -3.333314528e-01f;
		return value + value * z * poly;
	}

	// Canonical IEEE-754 bit pattern for hashing: -0.0f hashes as +0.0f.
	public static uint32 ScalarBits(Scalar value)
	{
		if (value == 0.0f)
			return 0;
		return BitConverter.Convert<float, uint32>(value);
	}

	public static uint64 Fnv1aHash(uint64 hash, uint8 value)
	{
		return (hash ^ (uint64)value) * FnvPrime;
	}

	public static uint64 Fnv1aHash(uint64 hash, uint32 value)
	{
		var result = hash;
		result = (result ^ (uint64)(uint8)value) * FnvPrime;
		result = (result ^ (uint64)(uint8)(value >> 8)) * FnvPrime;
		result = (result ^ (uint64)(uint8)(value >> 16)) * FnvPrime;
		result = (result ^ (uint64)(uint8)(value >> 24)) * FnvPrime;
		return result;
	}

	public static uint64 Fnv1aHash(uint64 hash, int32 value) => Fnv1aHash(hash, (uint32)value);

	// Native int is 32-bit on wasm32: without this overload the one picked, and so
	// the hash, depends on the pointer width.
	public static uint64 Fnv1aHash(uint64 hash, int value) => Fnv1aHash(hash, (uint32)(int32)value);

	public static uint64 Fnv1aHash(uint64 hash, uint64 value)
	{
		var result = hash;
		for (int32 i = 0; i < 8; i++)
			result = (result ^ (uint64)(uint8)(value >> (i * 8))) * FnvPrime;
		return result;
	}

	public static uint64 Fnv1aHash(uint64 hash, Scalar value) => Fnv1aHash(hash, ScalarBits(value));

	// splitmix64 finalizer: cheap avalanche for pair keys and state hashes.
	public static uint64 MixBits(uint64 value)
	{
		var result = value;
		result ^= result >> 33;
		result *= 0xFF51AFD7ED558CCD;
		result ^= result >> 33;
		result *= 0xC4CEB9FE1A85EC53;
		result ^= result >> 33;
		return result;
	}
}
