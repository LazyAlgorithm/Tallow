// Voxel terrain's ground (fs_terrain: fs_mesh with TW_TERRAIN): five layers (grass, rock, sand, snow, dirt) in two texture
// arrays, laid on from three sides so that cliffs do not stretch them, meeting along their own bumps.
// The vertex's texture coordinates are the layers' weights: uv grass and rock, uv2 sand and snow, dirt the rest.
SAMPLER2DARRAY(s_albedo, 0);    // rgb colour, a height
SAMPLER2DARRAY(s_texture1, 2);  // normal map (OpenGL)
// u_params: [0..4] each layer's colour (linear) and roughness; [5] x texture repeats per metre, y bump strength.

// One layer's colour and height from three sides.
vec4 tw_layerColor(float layer, vec3 p, vec3 side)
{
	return texture2DArray(s_albedo, vec3(p.zy, layer)) * side.x
		+ texture2DArray(s_albedo, vec3(p.xz, layer)) * side.y
		+ texture2DArray(s_albedo, vec3(p.xy, layer)) * side.z;
}

// How far one layer's bumps lean the surface, as a world direction to add to its normal.
vec3 tw_layerBump(float layer, vec3 p, vec3 side)
{
	// Green is up the picture, which is towards smaller V.
	vec2 x = texture2DArray(s_texture1, vec3(p.zy, layer)).xy * 2.0 - 1.0;
	vec2 y = texture2DArray(s_texture1, vec3(p.xz, layer)).xy * 2.0 - 1.0;
	vec2 z = texture2DArray(s_texture1, vec3(p.xy, layer)).xy * 2.0 - 1.0;
	return vec3(0.0, -x.y, x.x) * side.x + vec3(y.x, 0.0, -y.y) * side.y + vec3(z.x, -z.y, 0.0) * side.z;
}

void tw_ground(vec3 position, vec3 normal, vec4 weights, float distance, out vec3 albedo, out float roughness, out float occlusion, out vec3 bent)
{
	// The two strongest layers. The third's weight is taken off both, so nothing jumps where second and third swap.
	float w[5];
	w[0] = weights.x;
	w[1] = weights.y;
	w[2] = weights.z;
	w[3] = weights.w;
	w[4] = max(1.0 - weights.x - weights.y - weights.z - weights.w, 0.0);
	float first = 0.0, second = 0.0, wa = -1.0, wb = -1.0, wc = 0.0;
	vec4 tintA = u_params[0], tintB = u_params[0];
	for (int i = 0; i < 5; i++)
	{
		if (w[i] > wa)
		{
			wc = max(wb, 0.0);
			wb = wa;
			second = first;
			tintB = tintA;
			wa = w[i];
			first = float(i);
			tintA = u_params[i];
		}
		else if (w[i] > wb)
		{
			wc = max(wb, 0.0);
			wb = w[i];
			second = float(i);
			tintB = u_params[i];
		}
		else
		{
			wc = max(wc, w[i]);
		}
	}
	wa = max(wa - wc, 0.0001);
	wb = max(wb - wc, 0.0);

	vec3 side = pow(abs(normal), vec3_splat(6.0));
	side /= side.x + side.y + side.z;
	vec3 p = position * u_params[5].x;
	vec4 a = tw_layerColor(first, p, side);
	vec4 b = tw_layerColor(second, p, side);
	// The same picture much larger, more of it further away, hides that it repeats.
	vec3 wide = p.yzx * 0.137 + vec3(0.31, 0.67, 0.13);
	float far = mix(0.25, 0.7, clamp(distance / 90.0, 0.0, 1.0));
	vec3 patches = toLinear3(tw_layerColor(first, wide, side.yzx).rgb) / max(toLinear3(texture2DArrayLod(s_albedo, vec3(0.5, 0.5, first), 12.0).rgb), vec3_splat(0.01));
	patches = mix(vec3_splat(1.0), patches, far * 0.6);
	a.rgb = toLinear3(a.rgb) * patches;
	b.rgb = toLinear3(b.rgb) * patches;

	// The layer standing higher at this pixel shows through first.
	float ha = wa + a.a * 0.6 * step(0.001, wb), hb = wb > 0.0 ? wb + b.a * 0.6 : 0.0;
	float base = max(ha, hb) - 0.18;
	ha = max(ha - base, 0.0) * step(0.0, wa);
	hb = max(hb - base, 0.0) * smoothstep(0.0, 0.08, wb);
	float blend = hb / (ha + hb);

	albedo = mix(a.rgb * tintA.rgb, b.rgb * tintB.rgb, blend);
	roughness = mix(tintA.w, tintB.w, blend);
	occlusion = mix(0.72, 1.0, smoothstep(0.1, 0.5, mix(a.a, b.a, blend)));
	vec3 bump = mix(tw_layerBump(first, p, side), tw_layerBump(second, p, side), blend);
	bent = normalize(normal + bump * u_params[5].y);
}
