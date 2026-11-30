$input v_texcoord0, v_color0

// Unlit sprite: the texture times the tint, straight alpha. u_surface.x is the cutout threshold (0: no cutout).
#include <bgfx_shader.sh>

SAMPLER2D(s_albedo, 0);
uniform vec4 u_surface;

void main()
{
	vec4 color = v_color0 * texture2D(s_albedo, v_texcoord0);
	if (u_surface.x > 0.0 && color.a < u_surface.x)
	{
		discard;
	}
	// The picture is colour: decode it to linear light as the mesh shader does, and blend there.
	gl_FragColor = vec4(pow(abs(color.rgb), vec3_splat(2.2)), color.a);
}
