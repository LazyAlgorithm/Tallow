$input v_texcoord0, v_color0, v_wpos

// Lit sprite (D8c): the unlit colour times the 2D lights, with an optional tangent-space normal map in the OpenGL
// convention (+Y up the picture). SpriteLighting.Shade (Light2D.bf) is the same shading on the CPU.
#include <bgfx_shader.sh>

#define SPRITE_LIGHTS 16

SAMPLER2D(s_albedo, 0);
SAMPLER2D(s_normalMap, 1);
uniform vec4 u_surface;
// The sprite's frame in the world. u_spriteTangent.w: normal map strength; u_spriteBitangent.w: 1 with a normal map.
uniform vec4 u_spriteTangent;
uniform vec4 u_spriteBitangent;
uniform vec4 u_spriteNormal;
// rgb: the global lights added together; w: how many of the lights below are used.
uniform vec4 u_light2dAmbient;
// Point: xyz position, w range. Directional: xyz direction towards the light, w 0.
uniform vec4 u_light2dPosition[SPRITE_LIGHTS];
// rgb: linear colour times intensity; w: height.
uniform vec4 u_light2dColor[SPRITE_LIGHTS];
// Spot: xy direction it aims, z and w the cosines of half the outer and inner angles (w > z). Else zero.
uniform vec4 u_light2dCone[SPRITE_LIGHTS];

void main()
{
	vec4 color = v_color0 * texture2D(s_albedo, v_texcoord0);
	// Sampled before any discard, where its derivatives (the mip level) are still defined everywhere.
	vec3 mapped = texture2D(s_normalMap, v_texcoord0).xyz * 2.0 - 1.0;
	if (u_surface.x > 0.0 && color.a < u_surface.x)
	{
		discard;
	}
	if (u_spriteBitangent.w > 0.5)
	{
		mapped.xy *= u_spriteTangent.w;
	}
	else
	{
		mapped = vec3(0.0, 0.0, 1.0);
	}
	vec3 normal = normalize(u_spriteTangent.xyz * mapped.x + u_spriteBitangent.xyz * mapped.y + u_spriteNormal.xyz * mapped.z);
	vec3 light = u_light2dAmbient.rgb;
	for (int i = 0; i < SPRITE_LIGHTS; i++)
	{
		if (float(i) < u_light2dAmbient.w)
		{
			vec4 source = u_light2dPosition[i];
			vec3 toLight = source.xyz;
			float fade = 1.0;
			if (source.w > 0.0)
			{
				toLight -= v_wpos;
				float part = length(toLight) / source.w;
				fade = clamp(1.0 - part * part, 0.0, 1.0);
				fade *= fade;
				vec4 cone = u_light2dCone[i];
				float flatLength = length(toLight.xy);
				if (cone.w > cone.z && flatLength > 1.0e-6)
				{
					float inCone = clamp((-dot(toLight.xy, cone.xy) / flatLength - cone.z) / (cone.w - cone.z), 0.0, 1.0);
					fade *= inCone * inCone;
				}
				toLight += u_spriteNormal.xyz * u_light2dColor[i].w;
			}
			float distanceSquared = dot(toLight, toLight);
			if (distanceSquared > 1.0e-12)
			{
				toLight *= inversesqrt(distanceSquared);
				if (dot(u_spriteNormal.xyz, toLight) > 0.0)
				{
					light += u_light2dColor[i].rgb * (max(dot(normal, toLight), 0.0) * fade);
				}
			}
		}
	}
	// The picture is colour: decode it to linear light, as the unlit sprite does.
	gl_FragColor = vec4(pow(abs(color.rgb), vec3_splat(2.2)) * light, color.a);
}
