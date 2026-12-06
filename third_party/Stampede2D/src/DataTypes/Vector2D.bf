using System;
using Stampede2D.Globals;

namespace Stampede2D;

public struct Vector2D
{
	public float x;
	public float y;

	public static Self Zero => .(0, 0);
	public static Self One => .(1, 1);

	public this(float x, float y)
	{
		this.x = x;
		this.y = y;
	}

	public float LengthSquared => x * x + y * y;
	public float Length => PhysicsMath.Sqrt(LengthSquared);

	public Self Normalized
	{
		get
		{
			float len = Length;
			if (len > 0.00001f)
				return .(x / len, y / len);
			return .Zero;
		}
	}

	// Counter-clockwise 90 degree rotation.
	public Self Perp => .(-y, x);

	[Inline]
	public static float Dot(Self a, Self b) => a.x * b.x + a.y * b.y;

	// 2D cross product (z component of the 3D cross product).
	[Inline]
	public static float Cross(Self a, Self b) => a.x * b.y - a.y * b.x;

	// Scalar x vector and vector x scalar forms: rotate a vector by +/-90 degrees and scale.
	[Inline]
	public static Self Cross(Scalar scalar, Self value) => .(-scalar * value.y, scalar * value.x);
	[Inline]
	public static Self Cross(Self value, Scalar scalar) => .(scalar * value.y, -scalar * value.x);

	[Inline]
	public Self Rotate(Scalar radians)
	{
		Scalar cos = PhysicsMath.Cos(radians);
		Scalar sin = PhysicsMath.Sin(radians);
		return .(x * cos - y * sin, x * sin + y * cos);
	}

	public Self InvRotate(Scalar radians)
	{
		Scalar cos = PhysicsMath.Cos(radians);
		Scalar sin = PhysicsMath.Sin(radians);
		return .(x * cos + y * sin, -x * sin + y * cos);
	}

	[Inline]
	public static Self Min(Self a, Self b) => .(Math.Min(a.x, b.x), Math.Min(a.y, b.y));
	[Inline]
	public static Self Max(Self a, Self b) => .(Math.Max(a.x, b.x), Math.Max(a.y, b.y));
	public static Self Abs(Self value) => .(Math.Abs(value.x), Math.Abs(value.y));

	public Self Clamp(Self min, Self max) => .(Math.Clamp(x, min.x, max.x), Math.Clamp(y, min.y, max.y));

	public static Self Lerp(Self a, Self b, float t)
	{
		return .(Math.Lerp(a.x, b.x, t), Math.Lerp(a.y, b.y, t));
	}

	[Inline]
	public static Self operator+(Self a, Self b) => .(a.x + b.x, a.y + b.y);
	[Inline]
	public static Self operator-(Self a, Self b) => .(a.x - b.x, a.y - b.y);
	[Inline]
	public static Self operator-(Self a) => .(-a.x, -a.y);
	[Inline]
	public static Self operator*(Self a, float scalar) => .(a.x * scalar, a.y * scalar);
	[Inline]
	public static Self operator*(float scalar, Self a) => .(a.x * scalar, a.y * scalar);
	public static Self operator/(Self a, float scalar) => .(a.x / scalar, a.y / scalar);

	[Inline]
	public void operator+=(Self rhs) mut
	{
		x += rhs.x;
		y += rhs.y;
	}

	[Inline]
	public void operator-=(Self rhs) mut
	{
		x -= rhs.x;
		y -= rhs.y;
	}

	public void operator*=(float scalar) mut
	{
		x *= scalar;
		y *= scalar;
	}
}
