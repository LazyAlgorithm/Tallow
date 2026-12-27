using System;
using System.Collections;

namespace Tallow;

/// How 2D objects look, shared without code as a 3D one's materials, animation and lights are: a Sprite Renderer's
/// picture, colour and facing, a Skeleton 2D's skin and colour, a Light 2D's settings, an Animator 2D's clip, state
/// and parameters, and tiles changed while playing. The same rules: from the server for anything, from a client for
/// the objects it owns; the latest of each is kept for players who join later.
extension NetworkSync
{
	enum Look : uint8 { Sprite, Skeleton, Light }

	/// Facing, as bits: a sprite's Flip X and Flip Y, then a mirrored Transform's scale (x, y).
	const uint8 FacingBits = 15;
	/// The owning client's own scripts turn this object. The server's scripts usually run the same controls a moment
	/// later, so without this each turn would come back late and flicker.
	const uint8 OwnerTurns = 128;
	const int MaxLookText = 512;

	/// Writes settings, or reads them back checking each one.
	struct LookStream
	{
		public NetWriter writer;
		public NetReader* reader;
		public bool ok = true;

		public this(NetWriter writer, NetReader* reader)
		{
			this.writer = writer;
			this.reader = reader;
		}

		public void Field<T>(ref T value) mut where T : struct
		{
			if (writer != null)
				writer.Write(value);
			else
				value = reader.Read<T>();
		}

		public void Number(ref float value) mut
		{
			Field(ref value);
			ok &= value.IsFinite;
		}

		public void Pair(ref Vector2 value) mut
		{
			Number(ref value.x);
			Number(ref value.y);
		}

		public void Tint(ref Color value) mut
		{
			Number(ref value.r);
			Number(ref value.g);
			Number(ref value.b);
			Number(ref value.a);
		}

		public void Text(ref SharedString value) mut
		{
			if (writer != null)
			{
				writer.WriteString(value.View);
				return;
			}
			let text = scope String();
			reader.ReadString(text);
			ok &= reader.Ok && text.Length <= MaxLookText;
			if (ok)
				value = .(text);
		}
	}

	/// The frame an Animator 2D is showing is its own business: the clip is shared instead.
	static bool PictureShared(GameObject object) => !object.HasComponent<Animator2D>() || !object.GetComponent<Animator2D>().Runtime.DrivesSprite;

	static void Fields(ref LookStream s, ref SpriteRendererData d, bool picture)
	{
		s.Tint(ref d.color);
		s.Text(ref d.material);
		s.Pair(ref d.size);
		s.Field(ref d.sortingLayer);
		s.Field(ref d.sortingOrder);
		s.Field(ref d.unlit);
		s.Text(ref d.normalMap);
		s.Number(ref d.normalStrength);
		if (!picture)
			return;
		s.Text(ref d.texture);
		s.Number(ref d.region.x);
		s.Number(ref d.region.y);
		s.Number(ref d.region.z);
		s.Number(ref d.region.w);
		s.Pair(ref d.sourceSize);
		s.Pair(ref d.pivot);
		s.Number(ref d.pixelsPerUnit);
		s.Text(ref d.sheet);
		s.Field(ref d.regionId);
		s.Text(ref d.regionName);
		s.Text(ref d.atlas);
		s.Field(ref d.overridePivot);
	}

	static void Fields(ref LookStream s, ref Skeleton2DData d)
	{
		s.Text(ref d.rig);
		s.Text(ref d.skin);
		s.Tint(ref d.color);
		s.Field(ref d.sortingLayer);
		s.Field(ref d.sortingOrder);
	}

	static void Fields(ref LookStream s, ref Light2DData d)
	{
		s.Field(ref d.type);
		s.Tint(ref d.color);
		s.Number(ref d.intensity);
		s.Number(ref d.range);
		s.Number(ref d.height);
		s.Number(ref d.spotAngle);
		s.Number(ref d.innerSpotAngle);
		s.ok &= d.type.Underlying >= 0 && d.type.Underlying <= Light2DType.Spot.Underlying;
	}

	static bool HasLook(GameObject object, Look look)
	{
		switch (look)
		{
		case .Sprite: return object.HasComponent<SpriteRenderer>();
		case .Skeleton: return object.HasComponent<Skeleton2D>();
		case .Light: return object.HasComponent<Light2D>();
		}
	}

	/// What was last seen of a look.
	static ref LookSeen Seen(GameObject object, Look look)
	{
		switch (look)
		{
		case .Sprite: return ref object.GetComponent<SpriteRendererData>().[Friend]mSeen;
		case .Skeleton: return ref object.GetComponent<Skeleton2DData>().[Friend]mSeen;
		case .Light: return ref object.GetComponent<Light2DData>().[Friend]mSeen;
		}
	}

	static uint8 Facing(GameObject object, Look look)
	{
		if (look == .Light)
			return 0;
		let scale = object.Transform.LocalScale;
		uint8 facing = (scale.x < 0 ? 4 : 0) | (scale.y < 0 ? 8 : 0);
		if (look == .Sprite)
		{
			let sprite = object.GetComponent<SpriteRendererData>();
			facing |= (sprite.flipX ? 1 : 0) | (sprite.flipY ? 2 : 0);
		}
		return facing;
	}

	static void Face(GameObject object, Look look, uint8 facing)
	{
		if (look == .Light)
			return;
		var scale = object.Transform.LocalScale;
		if ((scale.x < 0) != ((facing & 4) != 0) || (scale.y < 0) != ((facing & 8) != 0))
		{
			scale.x = Math.Abs(scale.x) * ((facing & 4) != 0 ? -1 : 1);
			scale.y = Math.Abs(scale.y) * ((facing & 8) != 0 ? -1 : 1);
			object.Transform.LocalScale = scale;
		}
		if (look == .Sprite)
		{
			let sprite = object.GetComponent<SpriteRendererData>();
			sprite.flipX = (facing & 1) != 0;
			sprite.flipY = (facing & 2) != 0;
		}
	}

	/// The facing this machine stands for: on the server, an owner that turns its own object decides.
	static uint8 SharedFacing(NetworkManager network, GameObject object, Look look)
	{
		let seen = Seen(object, look);
		if (network.IsServer && (seen.facing & OwnerTurns) != 0 && !IsMine(object))
			return seen.facing & FacingBits;
		return Facing(object, look);
	}

	static void WriteLook(NetWriter payload, GameObject object, Look look)
	{
		var stream = LookStream(payload, null);
		switch (look)
		{
		case .Sprite:
			let picture = PictureShared(object);
			payload.Write<bool>(picture);
			Fields(ref stream, ref *object.GetComponent<SpriteRendererData>(), picture);
		case .Skeleton: Fields(ref stream, ref *object.GetComponent<Skeleton2DData>());
		case .Light: Fields(ref stream, ref *object.GetComponent<Light2DData>());
		}
	}

	static uint64 HashLook(NetWriter scratch, GameObject object, Look look)
	{
		scratch.Clear();
		WriteLook(scratch, object, look);
		uint64 hash = 14695981039346656037UL;
		for (let byte in scratch.Data)
			hash = (hash ^ byte) * 1099511628211UL;
		// 0 means "not looked at yet".
		return hash == 0 ? 1 : hash;
	}

	static void NoteLook(NetWriter scratch, GameObject object, Look look)
	{
		ref LookSeen seen = ref Seen(object, look);
		seen.hash = HashLook(scratch, object, look);
		seen.facing = Facing(object, look) | (seen.facing & OwnerTurns);
	}

	/// An object that joins the session is, at that moment, the same on every machine: what a script changes from here
	/// on is shared, even in the same tick.
	public static void NoteLooks(GameObject object)
	{
		let scratch = scope NetWriter();
		for (let look in Enum.GetValues<Look>())
		{
			if (HasLook(object, look))
			{
				Seen(object, look) = default;
				NoteLook(scratch, object, look);
			}
		}
		for (let child in object.Transform.Children)
			NoteLooks(child.GameObject);
	}

	/// Beside WatchLights, as often: looks changed since the last one, sent by the server or the client that owns them.
	public static void WatchLooks(NetworkManager network)
	{
		let scratch = scope NetWriter();
		for (let sprite in network.Scene.Components<SpriteRenderer>(.. scope .()))
			WatchLook(network, scratch, sprite.GameObject, .Sprite);
		for (let skeleton in network.Scene.Components<Skeleton2D>(.. scope .()))
			WatchLook(network, scratch, skeleton.GameObject, .Skeleton);
		for (let light in network.Scene.Components<Light2D>(.. scope .()))
			WatchLook(network, scratch, light.GameObject, .Light);
	}

	static void WatchLook(NetworkManager network, NetWriter scratch, GameObject object, Look look)
	{
		ref LookSeen seen = ref Seen(object, look);
		let hash = HashLook(scratch, object, look);
		let facing = SharedFacing(network, object, look);
		let turned = facing != (seen.facing & FacingBits);
		if (hash == seen.hash && !turned)
			return;
		let known = seen.hash != 0;
		seen.hash = hash;
		seen.facing = facing | (seen.facing & OwnerTurns);
		if (!known || !Everywhere(network, object) || !Decides(network, object))
			return;
		if (turned && !network.IsServer)
			seen.facing |= OwnerTurns;
		let payload = scope NetWriter();
		payload.Write((uint8)StateKind.Look);
		WriteTransform(payload, object.Transform);
		payload.Write((uint8)look);
		let keyLength = payload.Data.Count;
		payload.Write(seen.facing);
		WriteLook(payload, object, look);
		SendState(network, payload, keyLength);
	}

	// ---- Animator 2D ----

	/// A parameter set (kind 0, index is it), a controller state entered (kind 1) or, without a controller, a clip
	/// played (kind 2, by name). value is the parameter's, or the fade in seconds.
	public static void Animator2DChanged(GameObject object, int32 kind, int32 index, float value, StringView clip = default)
	{
		let network = Active(object.Scene);
		if (network == null || sApplying || !Everywhere(network, object) || !Decides(network, object))
			return;
		// Its owner plays it: the server's own scripts, running the same controls a moment later, do not answer back.
		if (network.IsServer && !IsMine(object) && (kind != 2 || object.GetComponent<Animator2D>().Runtime.OwnerPlays))
			return;
		let payload = scope NetWriter();
		payload.Write((uint8)StateKind.Animator2D);
		WriteTransform(payload, object.Transform);
		payload.Write((uint8)kind);
		if (kind == 0)
			payload.Write((int16)index);
		let keyLength = payload.Data.Count;
		if (kind == 1)
			payload.Write((int16)index);
		if (kind == 2)
			payload.WriteString(clip);
		payload.Write(value);
		SendState(network, payload, keyLength);
	}

	// ---- tiles ----

	/// Tilemap.SetTile and ClearTile (id 0). True when the caller must not change the tile now: on a client the server
	/// has been asked, and its answer changes it on every machine.
	public static bool RouteTile(GameObject object, int32 layer, int32 x, int32 y, StringView tileSet, uint32 id)
	{
		let network = Active(object.Scene);
		if (network == null || sApplying || network.IsServer || !Everywhere(network, object))
			return false;
		if (!network.Replaying)
			SendTile(network, object, layer, x, y, tileSet, id);
		return true;
	}

	/// The server changed a tile.
	public static void TileChanged(GameObject object, int32 layer, int32 x, int32 y, StringView tileSet, uint32 id)
	{
		let network = Active(object.Scene);
		if (network != null && !sApplying && network.IsServer && Everywhere(network, object))
			SendTile(network, object, layer, x, y, tileSet, id);
	}

	static void SendTile(NetworkManager network, GameObject object, int32 layer, int32 x, int32 y, StringView tileSet, uint32 id)
	{
		let payload = scope NetWriter();
		payload.Write((uint8)StateKind.Tile);
		WriteTransform(payload, object.Transform);
		payload.Write(layer);
		payload.Write(x);
		payload.Write(y);
		let keyLength = payload.Data.Count;
		payload.Write(id);
		payload.WriteString(tileSet);
		SendState(network, payload, keyLength);
	}

	// ---- arriving ----

	/// The rest of OnState for the kinds above; `start` is where the message began.
	static void OnState2D(NetworkManager network, int32 sender, StateKind kind, ref NetReader reader, int start)
	{
		if (!ReadTransform(ref reader, network, let transform) || transform == null)
			return;
		let object = transform.GameObject;
		if (kind == .Tile)
		{
			OnTile(network, object, ref reader);
			return;
		}
		if (network.IsServer && !Owns(sender, transform))
			return;
		let which = reader.Read<uint8>();
		int keyLength = 0;
		let wasApplying = sApplying;
		if (kind == .Animator2D)
		{
			if (which > 2 || !object.HasComponent<Animator2D>())
				return;
			int32 index = which == 0 ? reader.Read<int16>() : 0;
			keyLength = reader.Position - start;
			if (which == 1)
				index = reader.Read<int16>();
			let clip = scope String();
			if (which == 2)
				reader.ReadString(clip);
			let value = reader.Read<float>();
			if (!reader.Ok || !value.IsFinite || clip.Length > MaxLookText)
				return;
			let animator = object.GetComponent<Animator2D>().Runtime;
			if (network.IsServer)
				animator.OwnerPlays = true;
			sApplying = true;
			animator.ApplyRemote(which, index, value, clip);
			sApplying = wasApplying;
		}
		else
		{
			if (which > Look.Light.Underlying || !HasLook(object, (Look)which))
				return;
			let look = (Look)which;
			keyLength = reader.Position - start;
			let facing = reader.Read<uint8>();
			var stream = LookStream(null, &reader);
			sApplying = true;
			defer:: { sApplying = wasApplying; }
			switch (look)
			{
			case .Sprite:
				let data = object.GetComponent<SpriteRendererData>();
				var copy = *data;
				Fields(ref stream, ref copy, reader.Read<bool>());
				if (!stream.ok || !reader.Ok)
					return;
				*data = copy;
			case .Skeleton:
				let data = object.GetComponent<Skeleton2DData>();
				var copy = *data;
				Fields(ref stream, ref copy);
				if (!stream.ok || !reader.Ok)
					return;
				*data = copy;
			case .Light:
				let data = object.GetComponent<Light2DData>();
				var copy = *data;
				Fields(ref stream, ref copy);
				if (!stream.ok || !reader.Ok)
					return;
				*data = copy;
			}
			ref LookSeen seen = ref Seen(object, look);
			let mine = !network.IsServer && IsMine(object) && (seen.facing & OwnerTurns) != 0;
			if (!mine)
				Face(object, look, facing & FacingBits);
			if (network.IsServer)
				seen.facing = facing & OwnerTurns;
			NoteLook(scope NetWriter(), object, look);
		}
		// Passed on to the other players, and kept for later ones, as it was applied here.
		if (network.IsServer)
		{
			let payload = scope NetWriter();
			payload.Data.AddRange(Span<uint8>(reader.Start + start, reader.Position - start));
			SendState(network, payload, keyLength, sender);
		}
	}

	static void OnTile(NetworkManager network, GameObject object, ref NetReader reader)
	{
		let layer = reader.Read<int32>();
		let x = reader.Read<int32>();
		let y = reader.Read<int32>();
		let id = reader.Read<uint32>();
		let tileSet = scope String();
		reader.ReadString(tileSet);
		if (!reader.Ok || tileSet.Length > MaxLookText || !object.HasComponent<Tilemap>() || (network.IsServer && !ClientCarves))
			return;
		let tilemap = object.GetComponent<Tilemap>();
		// On the server this is a client's request: changing the tile here sends it on to everyone.
		let wasApplying = sApplying;
		sApplying = !network.IsServer;
		if (id == 0)
			tilemap.ClearTile(layer, x, y);
		else
			tilemap.SetTile(layer, x, y, tileSet, id);
		sApplying = wasApplying;
	}
}

/// What NetworkSync last saw of a 2D look (hash 0: not looked at yet).
struct LookSeen
{
	public uint64 hash;
	public uint8 facing;
}
