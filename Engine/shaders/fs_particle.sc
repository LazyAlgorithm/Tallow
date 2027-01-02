$input v_wpos, v_color0, v_texcoord0, v_depth, v_texcoord1, v_surface

// A particle or a trail: its picture times its colour, softened where it meets a surface. TW_LIT: the scene's lights and
// shadows fall on it. TW_VFOG: drawn after the volumetric fog, whose sums it reads at its own depth.
#include <bgfx_shader.sh>
#include "post.sh"
#include "lighting.sh"
#ifdef TW_VFOG
SAMPLER3D(s_vfog, 10);
#include "vfog.sh"
#endif

SAMPLER2D(s_albedo, 0);
SAMPLER2D(s_depth, 3);
uniform vec4 u_particle;  // y soft edge (metres; 0: hard)
uniform vec4 u_particle2; // x brightness, y 1 to fade between pictures, z blending (ParticleBlend), w 1 for a trail

void main()
{
	vec4 picture = vec4_splat(1.0);
	if (u_particle2.w < 0.5)
	{
		picture = texture2D(s_albedo, v_texcoord0);
		if (u_particle2.y > 0.5)
			picture = mix(picture, texture2D(s_albedo, v_texcoord1), v_surface.x);
	}
	else
	{
		// A trail fades out at its sides.
		picture.a = 1.0 - v_surface.y * v_surface.y;
	}
	float alpha = v_color0.a * picture.a;
	if (u_particle2.z > 1.5)
	{
		if (alpha < 0.5)
			discard;
		alpha = 1.0;
	}
	else if (u_particle.y > 0.0)
	{
		float behind = texture2D(s_depth, gl_FragCoord.xy * u_viewTexel.xy).x;
		// Below 0 is the viewmodel, which is drawn over particles anyway.
		if (behind > 0.0)
			alpha *= clamp((behind - v_depth) / u_particle.y, 0.0, 1.0);
	}
	if (alpha < 0.002)
		discard;
	vec3 color = pow(abs(v_color0.rgb * picture.rgb), vec3_splat(2.2));
#ifdef TW_LIT
	// Lit as a ball that faces the camera, so that one side of a puff is brighter.
	vec3 v = normalize(u_camPos.xyz - v_wpos);
	vec2 bulge = u_particle2.w > 0.5 ? vec2_splat(0.0) : v_surface.yz * 0.7;
	vec3 n = normalize(v + u_postRight.xyz * bulge.x + u_postUp.xyz * bulge.y);
	color = shadeSurface(v_wpos, n, v, v_depth, color, 0.0, 1.0, 0.0, 1.0, hemisphereAmbient(n), vec4_splat(1.0), false);
#endif
	color *= u_particle2.x;
	bool glow = u_particle2.z > 0.5 && u_particle2.z < 1.5;
#ifdef TW_VFOG
	vec4 fog = vfogSampleWorld(v_wpos);
	color = glow ? color * fog.a : color * fog.a + fog.rgb;
#else
	// Glow is added to what is there, which has the fog in it already: the fog only dims it.
	color = glow ? applyFog(color, v_wpos) - applyFog(vec3_splat(0.0), v_wpos) : applyFog(color, v_wpos);
#endif
	gl_FragColor = vec4(color, alpha);
}
