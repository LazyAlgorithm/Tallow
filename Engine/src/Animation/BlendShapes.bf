using System;
using System.Collections;

namespace Tallow;

/// Blend shapes (tallowengine.com/docs/blend-shapes): shapes saved with a model (a smile, a blink, a flexed arm) that
/// its vertices move towards, each by a weight from 0 to 1, before the bones bend them.
///
/// Where a weight comes from, each over the one before: the Blend Shapes setting, SetBlendShapeWeight, the clip playing
/// (its fade and layer too), and an Animator's clips. A clip leaves the shapes it does not move to the others.
///
/// shortcut: the CPU moves the vertices and sends them again in every frame a weight changes, move this into cs_skin.sc
/// if crowds of animated faces show up in a profile.
extension SkinnedRig
{
	/// The weights set, by the setting or by code; null when the model has no blend shapes.
	float[] mShapeSet;
	/// An Animator's weights, and how much of each it has (0: it leaves that shape alone).
	float[] mShapeAnimated;
	float[] mShapeAmount;
	/// The weights the vertices are at now.
	float[] mShapeNow;
	/// The model's vertices with the shapes in them, and the first and the end of those that any shape moves.
	Vector3[] mShapedPositions;
	Vector3[] mShapedNormals;
	int mShapedFirst, mShapedEnd;
	/// The vertices have moved since the graphics card was last sent them.
	bool mShapesMoved;
	/// The Blend Shapes setting as it was last taken over.
	String mShapesRead;

	public int BlendShapeCount => mShapeSet != null ? mShapeSet.Count : 0;
	public StringView BlendShapeName(int shape) => shape >= 0 && shape < BlendShapeCount ? (StringView)mModel.BlendShapes[shape].name : "";
	public int BlendShapeIndex(StringView name) => mShapeSet != null ? mModel.FindBlendShape(name) : -1;

	/// The weight a blend shape has now, wherever it comes from.
	public float GetBlendShapeWeight(int shape)
	{
		if (shape < 0 || shape >= BlendShapeCount)
			return 0;
		var weight = mShapeSet[shape];
		if (mAtRest)
			return weight;
		if (!posedByAnimator)
		{
			let set = weight;
			weight = mModel.SampleShape(mCurrent, mTime, loop, shape, set);
			if (mPrevious != null && mFade < mFadeDuration)
				weight = Math.Lerp(mModel.SampleShape(mPrevious, mPreviousTime, loop, shape, set), weight, Mathf.SmoothStep(0, 1, mFade / mFadeDuration));
			if (mLayer != null && mLayerWeight > 0)
			{
				let under = weight;
				weight = mModel.SampleShape(mLayer, mLayerTime, true, shape, under);
				if (mLayerPrevious != null && mLayerFade < mLayerFadeDuration)
					weight = Math.Lerp(mModel.SampleShape(mLayerPrevious, mLayerPreviousTime, true, shape, under), weight, Mathf.SmoothStep(0, 1, mLayerFade / mLayerFadeDuration));
				weight = Math.Lerp(under, weight, Mathf.SmoothStep(0, 1, mLayerWeight));
			}
		}
		return Math.Lerp(weight, mShapeAnimated[shape], mShapeAmount[shape]);
	}

	/// Sets a blend shape's weight, on this machine only. A clip or an Animator that moves the shape wins while it plays.
	public void SetBlendShapeWeight(int shape, float weight)
	{
		if (shape < 0 || shape >= BlendShapeCount || !weight.IsFinite)
			return;
		mShapeSet[shape] = weight;
		mShapeAmount[shape] = 0;
	}

	/// The weight set for a shape, under whatever a clip or an Animator makes of it.
	public float BlendShapeSetWeight(int shape) => shape >= 0 && shape < BlendShapeCount ? mShapeSet[shape] : 0;

	/// Whether a clip or an Animator moves the shape now, so that setting its weight does not show.
	public bool BlendShapeAnimated(int shape)
	{
		if (shape < 0 || shape >= BlendShapeCount)
			return false;
		return mShapeAmount[shape] > 0 || (!posedByAnimator && ((mCurrent != null && mCurrent.MovesShape(shape)) || (mLayer != null && mLayerWeight > 0 && mLayer.MovesShape(shape))));
	}

	/// An Animator's weight for a shape, and how much of it to use; kept until it gives another.
	public void AnimateBlendShape(int shape, float weight, float amount)
	{
		mShapeAnimated[shape] = weight;
		mShapeAmount[shape] = amount;
	}

	void ReleaseBlendShapes()
	{
		DeleteAndNullify!(mShapeSet);
		DeleteAndNullify!(mShapeAnimated);
		DeleteAndNullify!(mShapeAmount);
		DeleteAndNullify!(mShapeNow);
		DeleteAndNullify!(mShapedPositions);
		DeleteAndNullify!(mShapedNormals);
		DeleteAndNullify!(mShapesRead);
	}

	/// For a newly loaded model: every shape at the weight its file, then the setting, gives it.
	void MakeBlendShapes()
	{
		ReleaseBlendShapes();
		let count = mModel.BlendShapes.Count;
		if (count == 0)
			return;
		mShapeSet = new float[count];
		mShapeAnimated = new float[count];
		mShapeAmount = new float[count];
		mShapeNow = new float[count];
		mShapesRead = new String();
		mShapedPositions = new Vector3[mModel.Positions.Count];
		mShapedNormals = new Vector3[mModel.Positions.Count];
		mModel.Positions.CopyTo(mShapedPositions);
		mModel.Normals.CopyTo(mShapedNormals);
		mShapedFirst = mModel.Positions.Count;
		mShapedEnd = 0;
		for (int s < count)
		{
			let shape = mModel.BlendShapes[s];
			mShapeSet[s] = shape.weight;
			for (let v in shape.vertices)
			{
				mShapedFirst = Math.Min(mShapedFirst, v);
				mShapedEnd = Math.Max(mShapedEnd, v + 1);
			}
		}
		ReadBlendShapes();
	}

	/// The weight a text like the Blend Shapes setting ("Smile=0.5;Blink=1") gives a shape, else `otherwise`.
	public static float WeightIn(StringView text, StringView shape, float otherwise)
	{
		for (let entry in text.Split(';'))
		{
			let equals = entry.LastIndexOf('=');
			if (equals > 0 && entry.Substring(0, equals) == shape)
			{
				let weight = SceneSerializer.ParseFloat(entry.Substring(equals + 1));
				return weight.IsFinite ? weight : otherwise;
			}
		}
		return otherwise;
	}

	/// Takes over the entries of the Blend Shapes setting that have changed, leaving what code has set of the others.
	void ReadBlendShapes()
	{
		if (mShapeSet == null || blendShapes == mShapesRead)
			return;
		for (int s < mShapeSet.Count)
		{
			let shape = mModel.BlendShapes[s];
			let weight = WeightIn(blendShapes, shape.name, shape.weight);
			if (weight != WeightIn(mShapesRead, shape.name, shape.weight))
				SetBlendShapeWeight(s, weight);
		}
		mShapesRead.Set(blendShapes);
	}

	/// Moves the vertices to where the weights put them now, if one has changed. Also runs on a job thread (SkinOnCpu).
	[Optimize]
	void ShapeVertices()
	{
		if (mShapeNow == null)
			return;
		bool changed = false;
		for (int s < mShapeNow.Count)
		{
			let weight = GetBlendShapeWeight(s);
			if (weight == mShapeNow[s])
				continue;
			mShapeNow[s] = weight;
			changed = true;
		}
		if (!changed || mShapedEnd <= mShapedFirst)
			return;
		mShapesMoved = true;
		let positions = mShapedPositions.Ptr;
		let normals = mShapedNormals.Ptr;
		let size = (mShapedEnd - mShapedFirst) * strideof(Vector3);
		Internal.MemCpy(positions + mShapedFirst, mModel.Positions.Ptr + mShapedFirst, size);
		Internal.MemCpy(normals + mShapedFirst, mModel.Normals.Ptr + mShapedFirst, size);
		for (int s < mShapeNow.Count)
		{
			let weight = mShapeNow[s];
			if (weight == 0)
				continue;
			let shape = mModel.BlendShapes[s];
			let vertices = shape.vertices.Ptr;
			let moves = shape.positions.Ptr;
			let turns = shape.normals.Ptr;
			for (int i < shape.vertices.Count)
			{
				let v = vertices[i];
				positions[v].x += moves[i].x * weight;
				positions[v].y += moves[i].y * weight;
				positions[v].z += moves[i].z * weight;
				normals[v].x += turns[i].x * weight;
				normals[v].y += turns[i].y * weight;
				normals[v].z += turns[i].z * weight;
			}
		}
	}
}
