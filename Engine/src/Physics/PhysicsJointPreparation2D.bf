using System;

namespace Tallow;

/// Transient inputs only: endpoint resolution, effective motion, creation and
/// transactional publication belong to the pending authored synchronizer.
struct PhysicsPreparedJoint2D
{
	public PhysicsJointKind2D kind;
	public PhysicsPose2D frameA, frameB;
	public Vector2 axisA, axisB;
	public float distance, stiffness, damping;
	public bool collideConnected;
	public PhysicsJointControls2D controls;
}

static class PhysicsJointPreparation2D
{
	static PhysicsAuthoringError2D Endpoint(Transform transform, Vector2 anchor,
		Vector2 direction, out PhysicsPose2D frame, out Vector2 axis)
	{
		frame = default; axis = .Zero;
		// Reuse full planar frame/parent/shear validation and signed anchor mapping.
		PhysicsColliderGeometry2D geometry = .(); geometry.center = anchor;
		let error = PhysicsColliderTransform2D.Prepare(transform,geometry,var body,var center,var localAngle);
		switch (error)
		{
		case .None: break;
		case .InvalidTransform: return .InvalidTransform;
		case .InvalidParent: return .InvalidParent;
		case .UnsupportedFrame: return .UnsupportedFrame;
		case .UnsupportedScale: return .UnsupportedScale;
		case .InvalidGeometry: return .InvalidAnchor;
		}
		let matrix = transform.LocalToWorld;
		// Double intermediates normalize even extreme finite directions safely.
		let x = (double)matrix.Right.x*direction.x + (double)matrix.Up.x*direction.y;
		let y = (double)matrix.Right.y*direction.x + (double)matrix.Up.y*direction.y;
		let length = Math.Sqrt(x*x+y*y);
		if (!length.IsFinite || length <= 0) return .InvalidAxis;
		let world = Vector3((float)(x/length),(float)(y/length),0);
		let local = PhysicsPoseMath.PlanarRotation(-body.pose.angle)*world;
		axis = .(local.x,local.y);
		frame = .() { position = center, angle = Math.Atan2(local.y,local.x) };
		return .None;
	}

	/// Anchors/directions use each endpoint's full signed world basis, then its
	/// body-local frame. Distance/slider travel remain world metres; hinge controls
	/// convert degrees to radians. Saved values and shared poses are never edited.
	public static PhysicsAuthoringError2D Prepare(Transform a, Transform b, Joint2DData data,
		out PhysicsPreparedJoint2D prepared)
	{
		prepared = default;
		let error = PhysicsAuthoring2D.Validate(data);
		if (error != .None) return error;
		var result = PhysicsPreparedJoint2D();
		let directionA = data.kind == .Slider ? data.axis :
			Vector2(Math.Cos(data.angle*Mathf.Deg2Rad),Math.Sin(data.angle*Mathf.Deg2Rad));
		let directionB = data.kind == .Slider ? data.connectedAxis :
			Vector2(Math.Cos(data.connectedAngle*Mathf.Deg2Rad),Math.Sin(data.connectedAngle*Mathf.Deg2Rad));
		let errorA = Endpoint(a,data.anchor,directionA,out result.frameA,out result.axisA);
		if (errorA != .None) return errorA;
		let errorB = Endpoint(b,data.connectedAnchor,directionB,out result.frameB,out result.axisB);
		if (errorB != .None) return errorB;
		result.kind = data.kind; result.distance = data.distance;
		result.stiffness = data.stiffness; result.damping = data.damping;
		result.collideConnected = data.collideConnected;
		let units = data.kind == .Hinge ? Mathf.Deg2Rad : 1.0f;
		result.controls = .() { limitEnabled = data.limitEnabled ? 1 : 0, motorEnabled = data.motorEnabled ? 1 : 0,
			minimum = data.minimum*units, maximum = data.maximum*units,
			targetPosition = data.targetPosition*units, targetVelocity = data.targetVelocity*units,
			stiffness = data.motorStiffness, damping = data.motorDamping, maxForce = data.maxForce };
		prepared = result;
		return .None;
	}
}
