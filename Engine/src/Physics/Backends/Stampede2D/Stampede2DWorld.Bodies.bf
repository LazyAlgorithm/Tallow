using System;
using Stampede2D;
using Stampede2D.Bodies;
using Stampede2D.Colliders;

namespace Tallow;

extension Stampede2DPhysicsWorld
{
	/// Radius of the hidden disc that gives an empty body its own rotational inertia (as Rapier2D does).
	const float cEmptyBodyRadius = 0.5f;

	/// A validated collider, ready to attach without a failure path.
	struct Geometry
	{
		public ColliderDesc desc;
		public Vector2D centre;
		public float angle, area;
		public double reach;
		public bool chain;
		public int32 count;
		public Vector2D[PhysicsPoints2D.Capacity] chainPoints;
	}

	public override uint32 CreateBody(PhysicsBodyDesc2D desc) => CreateConfiguredBody(desc, .(0, 0), .(), 0);

	public override uint32 CreateConfiguredBody(PhysicsBodyDesc2D desc, Vector2 center, PhysicsBodySettings2D settings, float localAngle) =>
		Create(desc, center, settings, localAngle, false);

	public override uint32 CreateConfiguredPolygonBody(PhysicsBodyDesc2D desc, Vector2 center, PhysicsBodySettings2D settings, float localAngle) =>
		Create(desc, center, settings, localAngle, true);

	public override uint32 CreateEmptyBody(PhysicsBodyDesc2D desc, PhysicsBodySettings2D settings)
	{
		if (!ValidPlacement(desc) || !ValidSettings(settings)) return 0;
		Geometry disc = default;
		disc.desc = .Circle(cEmptyBodyRadius);
		disc.area = Math.PI_f * cEmptyBodyRadius * cEmptyBodyRadius;
		disc.reach = cEmptyBodyRadius;
		if (!Positive(settings.mass / disc.area)) return 0;
		PhysicsColliderSettings2D none = .();
		none.mass = settings.mass;
		none.friction = 0;
		none.membership = none.mask = 0;
		let body = NewBody(desc, settings);
		if (body == null) return 0;
		if (!Attach(body, disc, none, false, true)) { Discard(body); return 0; }
		return Register(body, desc.motion);
	}

	public override int32 AddCollider(uint32 body, PhysicsBodyDesc2D shape, Vector2 center, PhysicsColliderSettings2D settings, float localAngle) =>
		Add(body, shape, center, settings, localAngle, false);

	public override int32 AddPolygonCollider(uint32 body, PhysicsBodyDesc2D shape, Vector2 center, PhysicsColliderSettings2D settings, float localAngle) =>
		Add(body, shape, center, settings, localAngle, true);

	public override int32 ColliderCount(uint32 body)
	{
		let found = Find(body);
		return found == null ? -1 : (.)found.colliders.Count;
	}

	/// Immediate; Stampede destroys the body's joints with it and publishes the stop events on the next step.
	public override bool DestroyBody(uint32 body)
	{
		let found = Find(body);
		if (found == null || !mWorld.TryDestroyBody(found.id)) return false;
		while (found.joints.Count > 0)
			ForgetJoint(found.joints.Back);
		mBodies.Remove(body);
		delete found;
		return true;
	}

	uint32 Create(PhysicsBodyDesc2D desc, Vector2 center, PhysicsBodySettings2D settings, float localAngle, bool points)
	{
		Geometry geometry = default;
		if (!ValidPlacement(desc) || !ValidSettings(settings) ||
			!Prepare(desc, center, localAngle, settings.mass, points, out geometry)) return 0;
		if (!Representable(desc.pose.position, center)) return 0;
		PhysicsColliderSettings2D collider = .();
		collider.mass = settings.mass;
		collider.friction = settings.friction;
		collider.restitution = settings.restitution;
		collider.membership = settings.membership;
		collider.mask = settings.mask;
		let body = NewBody(desc, settings);
		if (body == null) return 0;
		if (!Attach(body, geometry, collider, desc.sensor != 0, false)) { Discard(body); return 0; }
		return Register(body, desc.motion);
	}

	int32 Add(uint32 token, PhysicsBodyDesc2D shape, Vector2 center, PhysicsColliderSettings2D settings, float localAngle, bool points)
	{
		let body = Find(token);
		Geometry geometry = default;
		if (body == null) return -1;
		Vector2D position = default;
		if (!mWorld.TryGetPosition(body.id, out position) || !Representable(.(position.x, position.y), center)) return -1;
		double total = settings.mass;
		for (let c in body.colliders) total += c.mass;
		if (!(total <= float.MaxValue) || !Positive(settings.mass) ||
			!NonNegative(settings.friction) || !(settings.restitution >= 0 && settings.restitution <= 1) ||
			!Prepare(shape, center, localAngle, settings.mass, points, out geometry) ||
			!Attach(body, geometry, settings, shape.sensor != 0, false)) return -1;
		mInsertPending = true;
		return (.)body.colliders.Count - 1;
	}

	/// The world-space collider centre must stay a float.
	static bool Representable(Vector2 position, Vector2 center) => Math.Abs((double)position.x) + Math.Abs((double)position.y) +
		Math.Abs((double)center.x) + Math.Abs((double)center.y) <= float.MaxValue;

	static bool ValidPlacement(PhysicsBodyDesc2D desc) => Finite(desc.pose.position) && Finite(desc.pose.angle) &&
		(desc.motion == .Static || desc.motion == .Kinematic || desc.motion == .Dynamic);

	static bool ValidSettings(PhysicsBodySettings2D s) => Positive(s.mass) && Finite(s.gravityScale) &&
		NonNegative(s.linearDamping) && NonNegative(s.angularDamping) && NonNegative(s.friction) &&
		s.restitution >= 0 && s.restitution <= 1;

	/// All geometry rejection happens here, before anything is created.
	static bool Prepare(PhysicsBodyDesc2D d, Vector2 center, float localAngle, float mass, bool points, out Geometry g)
	{
		g = default;
		if (!Finite(center) || !Finite(localAngle) || (d.sensor != 0 && d.sensor != 1)) return false;
		g.centre = ToStampede(center);
		g.angle = localAngle;
		double extent = 0;
		if (points)
		{
			if ((d.shape != .Polygon && d.shape != .EdgeChain) || d.points.count < (d.shape == .Polygon ? 3 : 2) ||
				d.points.count > PhysicsPoints2D.Capacity) return false;
			Vector2D[PhysicsPoints2D.Capacity] input = default;
			for (int i < d.points.count)
			{
				let p = d.points.points[i];
				if (!Finite(p)) return false;
				input[i] = ToStampede(p);
				extent = Math.Max(extent, Math.Abs((double)p.x) + Math.Abs((double)p.y));
			}
			if (d.shape == .EdgeChain)
			{
				// Chains take no centre/angle in Stampede, so place the points here.
				let c = Math.Cos(localAngle), s = Math.Sin(localAngle);
				g.chain = true;
				g.count = d.points.count;
				for (int i < g.count)
					g.chainPoints[i] = .(center.x + input[i].x * c - input[i].y * s, center.y + input[i].x * s + input[i].y * c);
			}
			else
			{
				PolygonShape hull;
				if (!PolygonShape.FromPoints(.(&input[0], d.points.count), out hull)) return false;
				g.desc = .Polygon(.(&hull.vertices[0], hull.count));
				g.area = hull.ComputeArea();
				if (!Placeable(.(&hull.vertices[0], hull.count), g.centre, localAngle)) return false;
			}
		}
		else if (d.shape == .Box)
		{
			let half = d.halfExtents;
			if (!Positive(half.x) || !Positive(half.y)) return false;
			g.desc = .Box(half.x * 2, half.y * 2);
			g.area = 4 * half.x * half.y;
			extent = (double)half.x + half.y;
			Vector2D[4] corners = .(.(-half.x, -half.y), .(half.x, -half.y), .(half.x, half.y), .(-half.x, half.y));
			// Stampede turns a rotated box into a polygon, which can reject slivers.
			if (localAngle != 0 && !Placeable(.(&corners[0], 4), g.centre, localAngle)) return false;
		}
		else if (d.shape == .Circle)
		{
			if (!Positive(d.radius)) return false;
			g.desc = .Circle(d.radius);
			g.area = Math.PI_f * d.radius * d.radius;
			extent = d.radius;
		}
		else if (d.shape == .Capsule)
		{
			let halfLength = d.halfExtents.y;
			if (!Positive(d.radius) || !NonNegative(halfLength)) return false;
			g.desc = .Capsule(halfLength, d.radius);
			g.area = Math.PI_f * d.radius * d.radius + 4 * d.radius * halfLength;
			extent = (double)d.radius + halfLength;
			// Stampede's capsule lies along +X, Tallow's along +Y.
			g.angle += Math.PI_f * 0.5f;
		}
		else return false;

		// Density carries the mass, and the inertia about the body origin must not overflow.
		let reach = extent + Math.Abs((double)center.x) + Math.Abs((double)center.y);
		g.reach = reach;
		return ValidMass(mass, g.chain ? 0 : g.area, reach) && (g.chain || Positive(g.area));
	}

	/// Density (zero area: chain) and inertia about the body origin stay representable.
	static bool ValidMass(float mass, float area, double reach) => Positive(mass) &&
		(area == 0 || Positive(mass / area)) && (double)mass * reach * reach <= float.MaxValue;

	/// Whether the transformed outline survives Stampede's strict convex polygon check.
	static bool Placeable(Span<Vector2D> outline, Vector2D centre, float angle)
	{
		Vector2D[PolygonShape.MaxVertices] placed = default;
		let c = Math.Cos(angle), s = Math.Sin(angle);
		for (int i < outline.Length)
			placed[i] = .(centre.x + outline[i].x * c - outline[i].y * s, centre.y + outline[i].x * s + outline[i].y * c);
		PolygonShape shape;
		return PolygonShape.TryCreate(.(&placed[0], outline.Length), out shape);
	}

	/// A shapeless body in density mode; Register sets the final motion once colliders are on.
	Body NewBody(PhysicsBodyDesc2D desc, PhysicsBodySettings2D settings)
	{
		let id = mWorld.CreateEmptyBody(ToStampede(desc.pose.position), settings.mass, desc.motion == .Static,
			settings.gravityScale, settings.freezeRotation != 0, true);
		if (!id.IsValid) return null;
		mWorld.SetRotation(id, desc.pose.angle);
		mWorld.SetLinearDamping(id, settings.linearDamping);
		// Stampede defaults angular damping to 0.5; Tallow to 0.
		mWorld.SetAngularDamping(id, settings.angularDamping);
		mWorld.SetAllowSleep(id, settings.allowSleep != 0);
		mWorld.SetContinuous(id, settings.continuous != 0);
		let body = new Body();
		body.id = id;
		return body;
	}

	void Discard(Body body)
	{
		mWorld.TryDestroyBody(body.id);
		delete body;
	}

	uint32 Register(Body body, PhysicsMotion motion)
	{
		if (motion == .Kinematic) mWorld.SetMotion(body.id, .Kinematic);
		let token = mWorld.GetBodyToken(body.id);
		mBodies[token] = body;
		mInsertPending = true;
		return token;
	}

	// Stampede reads all-zero membership and mask as "default"; a negative group means nothing.
	static CollisionFilter Filter(uint32 membership, uint32 mask) =>
		.(membership, mask, (membership == 0 && mask == 0) ? -1 : 0);

	void UpdateChainMass(Body body)
	{
		float chainMass = 0;
		for (let c in body.colliders)
			if (c.area == 0) chainMass += c.mass;
		mWorld.SetAdditionalMass(body.id, chainMass);
	}

	/// Appends one collider; on false the body is unchanged.
	bool Attach(Body body, Geometry geometry, PhysicsColliderSettings2D settings, bool sensor, bool reserved)
	{
		var g = geometry;
		let filter = Filter(settings.membership, settings.mask);
		Collider collider = default;
		collider.mass = settings.mass;
		collider.area = g.area;
		collider.reserved = reserved;
		collider.reach = g.reach;
		collider.friction = settings.friction;
		collider.restitution = settings.restitution;
		collider.membership = settings.membership;
		collider.mask = settings.mask;
		collider.sensor = sensor;
		if (g.chain)
			collider.shape = mWorld.AddChainShape(body.id, .(&g.chainPoints[0], g.count), false,
				settings.restitution, settings.friction, filter, 1, true);
		else
		{
			ColliderSettings engine = .();
			engine.friction = settings.friction;
			engine.restitution = settings.restitution;
			engine.density = settings.mass / g.area;
			engine.filter = filter;
			collider.shape = mWorld.AddCollider(body.id, g.desc, g.centre, engine, g.angle);
		}
		if (!collider.shape.IsValid) return false;
		if (sensor) mWorld.SetShapeSensor(collider.shape, true);
		body.colliders.Add(collider);
		if (!reserved && IsMotion(body, .Static))
			mStaticContactInsertions.Add(mWorld.GetBodyToken(body.id));
		if (g.chain)
		{
			// A chain has no area: its mass is a point mass (no inertia) on the body.
			// shortcut: sits at the area colliders' centre of mass, not the chain centre.
			UpdateChainMass(body);
		}
		return true;
	}
}
