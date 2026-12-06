using System;
using System.Collections;
using System.Threading;
using Stampede2D.Colliders;
using Stampede2D.Globals;

namespace Stampede2D.Deformables;

// An explicitly owned pool for particle stages. Rigid Step does not construct
// or advance a pool. A pool's runtime owner ID is distinct from its tokens.
public class ParticleStorage
{
	public const int MaxCapacity = 2048;
	public const float MaxSubstep = 1.0f / 60.0f;

	private static int64 lastOwner;
	private Monitor syncMonitor = new .() ~ delete _;
	private uint64 owner;
	private uint64 lastToken;
	private int capacity;
	private int slotCount;
	private uint64 capacityRejections;

	private Vector2D[] positions ~ delete _;
	private Vector2D[] previousPositions ~ delete _;
	private Vector2D[] velocities ~ delete _;
	private Vector2D[] forces ~ delete _;
	private float[] radii ~ delete _;
	private float[] inverseMasses ~ delete _;
	private uint32[] generations ~ delete _;
	private uint64[] tokens ~ delete _;
	private Vector2D[] nextPositions ~ delete _;
	private Vector2D[] nextVelocities ~ delete _;
	private List<int> activeSlots = new .() ~ delete _;
	private List<int> freeSlots = new .() ~ delete _;

	private this(int capacity, uint64 owner)
	{
		this.capacity = capacity;
		this.owner = owner;
		positions = new Vector2D[capacity];
		previousPositions = new Vector2D[capacity];
		velocities = new Vector2D[capacity];
		forces = new Vector2D[capacity];
		radii = new float[capacity];
		inverseMasses = new float[capacity];
		generations = new uint32[capacity];
		tokens = new uint64[capacity];
		nextPositions = new Vector2D[capacity];
		nextVelocities = new Vector2D[capacity];
		activeSlots.Reserve(capacity);
		freeSlots.Reserve(capacity);
	}

	public static ParticleResult CreatePool(int reservedCapacity, out ParticleStorage storage)
	{
		storage = null;
		if (reservedCapacity < 0)
			return .InvalidInput;
		if (reservedCapacity > MaxCapacity)
			return .CapacityExceeded;

		int64 current = Interlocked.Load(ref lastOwner);
		while (current < int64.MaxValue)
		{
			int64 seen = Interlocked.CompareExchange(ref lastOwner, current, current + 1);
			if (seen == current)
			{
				storage = new .(reservedCapacity, (uint64)(current + 1));
				return .Success;
			}
			current = seen;
		}
		return .IdentityExhausted;
	}

	// Resize the live limit within the original reservation. Slots and all
	// existing handles retain their identity even when the limit shrinks.
	public ParticleResult Resize(int count)
	{
		using (syncMonitor.Enter())
		{
			if (count < 0)
				return .InvalidInput;
			if (count > positions.Count || count < activeSlots.Count)
				return RejectCapacity();
			capacity = count;
			return .Success;
		}
	}

	public ParticleResult Create(ParticleDef definition, out ParticleHandle handle)
	{
		handle = default;
		using (syncMonitor.Enter())
		{
			if (!Valid(definition))
				return .InvalidInput;
			if (activeSlots.Count == capacity)
				return RejectCapacity();
			if (lastToken == uint64.MaxValue || (freeSlots.Count == 0 && slotCount == positions.Count))
				return .IdentityExhausted;

			int slot = freeSlots.Count > 0 ? freeSlots.PopBack() : slotCount++;
			generations[slot]++;
			tokens[slot] = ++lastToken;
			activeSlots.Add(slot);
			WriteDefinition(slot, definition);
			handle = HandleAt(slot);
			return .Success;
		}
	}

	public ParticleResult Remove(ParticleHandle handle)
	{
		using (syncMonitor.Enter())
		{
			if (!IsLive(handle))
				return .InvalidHandle;
			int slot = handle.index;
			activeSlots.Remove(slot);
			tokens[slot] = 0;
			if (generations[slot] < uint32.MaxValue)
				freeSlots.Add(slot);
			return .Success;
		}
	}

	// Replaces authored state, including position, and clears accumulated force.
	public ParticleResult Set(ParticleHandle handle, ParticleDef definition)
	{
		using (syncMonitor.Enter())
		{
			if (!IsLive(handle))
				return .InvalidHandle;
			if (!Valid(definition))
				return .InvalidInput;
			WriteDefinition(handle.index, definition);
			return .Success;
		}
	}

	public ParticleResult AddForce(ParticleHandle handle, Vector2D force)
	{
		using (syncMonitor.Enter())
		{
			if (!IsLive(handle))
				return .InvalidHandle;
			if (!Finite(force))
				return .InvalidInput;
			int slot = handle.index;
			if (inverseMasses[slot] == 0)
				return .Success;
			Vector2D total = forces[slot] + force;
			if (!Finite(total))
				return .InvalidInput;
			forces[slot] = total;
			return .Success;
		}
	}

	// One explicit kick-drift substep. Commit only after every candidate is
	// finite, then consume forces. Fixed particles remain in world space.
	public ParticleResult Integrate(float delta, Vector2D gravity)
	{
		if (!ValidSubstep(delta, gravity))
			return .InvalidInput;
		using (syncMonitor.Enter())
		{
			if (!Predict(delta, gravity))
				return .InvalidInput;
			CommitPrediction();
			return .Success;
		}
	}

	private static bool ValidSubstep(float delta, Vector2D gravity)
		=> delta > 0 && delta <= MaxSubstep && Finite(gravity);

	// The caller holds syncMonitor across prediction, projection and commit.
	private bool Predict(float delta, Vector2D gravity)
	{
		for (int slot in activeSlots)
		{
			if (inverseMasses[slot] == 0)
			{
				nextPositions[slot] = positions[slot];
				nextVelocities[slot] = .Zero;
				continue;
			}
			Vector2D acceleration = gravity + forces[slot] * inverseMasses[slot];
			Vector2D velocity = velocities[slot] + acceleration * delta;
			Vector2D position = positions[slot] + velocity * delta;
			if (!Finite(velocity) || !FiniteBounds(position, radii[slot]))
				return false;
			nextVelocities[slot] = velocity;
			nextPositions[slot] = position;
		}
		return true;
	}

	private void CommitPrediction()
	{
		for (int slot in activeSlots)
		{
			previousPositions[slot] = positions[slot];
			if (inverseMasses[slot] == 0)
				continue;
			positions[slot] = nextPositions[slot];
			velocities[slot] = nextVelocities[slot];
			forces[slot] = .Zero;
		}
	}

	public bool TryGet(ParticleHandle handle, out ParticleState state)
	{
		state = default;
		using (syncMonitor.Enter())
		{
			if (!IsLive(handle))
				return false;
			state = ReadState(handle.index);
			return true;
		}
	}

	// Reads a single ordinal in ascending token order.
	public bool TryGetAt(int ordinal, out ParticleHandle handle, out ParticleState state)
	{
		handle = default;
		state = default;
		using (syncMonitor.Enter())
		{
			if (ordinal < 0 || ordinal >= activeSlots.Count)
				return false;
			int slot = activeSlots[ordinal];
			handle = HandleAt(slot);
			state = ReadState(slot);
			return true;
		}
	}

	public bool TryResolve(uint64 token, out ParticleHandle handle)
	{
		handle = default;
		using (syncMonitor.Enter())
		{
			for (int slot in activeSlots)
			{
				if (tokens[slot] == token)
				{
					handle = HandleAt(slot);
					return true;
				}
				if (tokens[slot] > token)
					break;
			}
			return false;
		}
	}

	public bool TryGetBounds(out AABB bounds)
	{
		bounds = default;
		using (syncMonitor.Enter())
		{
			if (activeSlots.Count == 0)
				return false;
			bounds = BoundsAt(activeSlots[0]);
			for (int i = 1; i < activeSlots.Count; i++)
				bounds = bounds.Combined(BoundsAt(activeSlots[i]));
			return true;
		}
	}

	private ParticleResult RejectCapacity()
	{
		if (capacityRejections < uint64.MaxValue)
			capacityRejections++;
		return .CapacityExceeded;
	}

	private bool IsLive(ParticleHandle handle)
	{
		int slot = handle.index;
		return handle.[Friend]owner == owner && slot >= 0 && slot < slotCount && handle.token != 0
			&& tokens[slot] == handle.token && generations[slot] == handle.generation;
	}

	private ParticleHandle HandleAt(int slot) => ParticleHandle.[Friend]Create(owner, slot, generations[slot], tokens[slot]);

	private ParticleState ReadState(int slot)
	{
		ParticleState state = .();
		state.definition.position = positions[slot];
		state.definition.velocity = velocities[slot];
		state.definition.radius = radii[slot];
		state.definition.inverseMass = inverseMasses[slot];
		state.previousPosition = previousPositions[slot];
		state.force = forces[slot];
		return state;
	}

	private void WriteDefinition(int slot, ParticleDef definition)
	{
		positions[slot] = definition.position;
		previousPositions[slot] = definition.position;
		velocities[slot] = definition.inverseMass == 0 ? .Zero : definition.velocity;
		forces[slot] = .Zero;
		radii[slot] = definition.radius;
		inverseMasses[slot] = definition.inverseMass;
	}

	private AABB BoundsAt(int slot) => AABB.FromCenterExtents(positions[slot], .(radii[slot], radii[slot]));

	private static bool Valid(ParticleDef definition)
	{
		return definition.radius > 0 && FiniteBounds(definition.position, definition.radius)
			&& Finite(definition.velocity) && definition.inverseMass >= 0 && definition.inverseMass <= float.MaxValue;
	}

	private static bool FiniteBounds(Vector2D position, float radius)
	{
		AABB bounds = AABB.FromCenterExtents(position, .(radius, radius));
		return Finite(bounds.min) && Finite(bounds.max);
	}

	private static bool Finite(Vector2D value)
	{
		return PhysicsMath.Abs(value.x) <= float.MaxValue && PhysicsMath.Abs(value.y) <= float.MaxValue;
	}
}
