$input a_position, a_texcoord0, i_data0, i_data1, i_data2, i_data3
$output v_wpos, v_color0, v_texcoord0, v_depth, v_texcoord1, v_surface

// One particle (RenderViewParticles.bf): a square turned to the camera, along its movement, or flat on the ground.
// i_data0: its place and size. i_data1: the way it moves (Stretched) and its angle, in radians. i_data2: its colour.
// i_data3: x the picture of an animated texture it shows, with how far it is to the next after the point; y its stretch
// in metres.
#include <bgfx_shader.sh>
#include "post.sh"

uniform vec4 u_particle; // x how it is drawn (ParticleLook), y soft edge (metres), z columns and w rows of the texture

vec2 sheetUv(vec2 uv, float picture)
{
	float column = mod(picture, u_particle.z);
	float row = floor(picture / u_particle.z + 0.0001);
	return (vec2(column, mod(row, u_particle.w)) + uv) / u_particle.zw;
}

void main()
{
	vec3 center = i_data0.xyz;
	float size = i_data0.w;
	vec3 right = u_postRight.xyz;
	vec3 up = u_postUp.xyz;
	float longer = 0.0;
	float s = sin(i_data1.w);
	float c = cos(i_data1.w);
	if (u_particle.x > 1.5)
	{
		right = vec3(1.0, 0.0, 0.0);
		up = vec3(0.0, 0.0, 1.0);
	}
	else if (u_particle.x > 0.5)
	{
		vec3 toEye = u_postForward.w > 0.5 ? -u_postForward.xyz : u_postEye.xyz - center;
		vec3 side = cross(i_data1.xyz, toEye);
		// Coming straight at the camera, or not moving, it has no side: it is drawn as a plain square then.
		if (dot(side, side) > 1.0e-8)
		{
			right = normalize(side);
			up = normalize(i_data1.xyz);
			longer = i_data3.y;
			s = 0.0;
			c = 1.0;
		}
	}
	vec2 corner = vec2(a_position.x * c - a_position.y * s, a_position.x * s + a_position.y * c) * size;
	corner.y += a_position.y * longer;
	vec3 wpos = center + right * corner.x + up * corner.y;
	gl_Position = mul(u_viewProj, vec4(wpos, 1.0));
	float picture = floor(i_data3.x);
	v_wpos = wpos;
	v_color0 = i_data2;
	v_texcoord0 = sheetUv(a_texcoord0, picture);
	v_texcoord1 = sheetUv(a_texcoord0, picture + 1.0);
	v_depth = gl_Position.w;
	v_surface = vec3(i_data3.x - picture, a_position.xy * 2.0);
}
