namespace Stampede2D.Joints;

// Every joint kind the engine exposes. Distance (P6a), Revolute and Mouse (P6b),
// DampedRotarySpring/RotaryLimit/SimpleMotor (P6c), Prismatic and Wheel (P7a),
// Weld/Friction/Motor (P7b), Pulley/Gear (P7c) and Groove/Ratchet/Generic
// (P7d) are implemented. The numeric order is the deterministic sort key used
// to order joint constraint blocks by (type, jointIndex) during assembly, so
// adding a type later never reorders existing ones.
public enum JointType : uint8
{
	None = 0,
	Distance = 1,
	Revolute = 2,
	Prismatic = 3,
	Wheel = 4,
	Weld = 5,
	Friction = 6,
	Mouse = 7,
	Pulley = 8,
	Gear = 9,
	Motor = 10,
	Groove = 11,
	RotaryLimit = 12,
	Ratchet = 13,
	DampedRotarySpring = 14,
	SimpleMotor = 15,
	Generic = 16
}

// Per-joint configuration flags. Enabled and CollideConnected describe the
// pair-level behavior; EnableLimit/EnableMotor/UseSpring keep the connected
// bodies awake and drive the extra limit/motor/soft rows during assembly.
public enum JointFlags : uint16
{
	None = 0,
	Enabled = 1,
	CollideConnected = 2,
	EnableLimit = 4,
	EnableMotor = 8,
	UseSpring = 16,
	Breakable = 32,
	IsWorldAnchor = 64,
	ForceBased = 128       // Spring / motor row uses stiffness and damping coefficients
}
