namespace Stampede2D.Colliders;

// How two colliders' friction (or restitution) merge into one pair value. When
// the two sides disagree the higher-priority rule wins: Maximum > Multiply >
// Minimum > Average (the enum order below is the priority order).
public enum CombineRule : uint8
{
	Average,
	Minimum,
	Multiply,
	Maximum
}

public static class CombineRules
{
	public static float Combine(float a, CombineRule ruleA, float b, CombineRule ruleB)
	{
		CombineRule rule = (uint8)ruleA >= (uint8)ruleB ? ruleA : ruleB;
		switch (rule)
		{
		case .Minimum: return a < b ? a : b;
		case .Multiply: return a * b;
		case .Maximum: return a > b ? a : b;
		default: return (a + b) * 0.5f;
		}
	}
}
