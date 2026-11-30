$input a_position, a_texcoord0, a_color0
$output v_texcoord0, v_color0, v_wpos

// Lit sprite quad: as vs_sprite, and the world position for the 2D lights.
#include <bgfx_shader.sh>

void main()
{
	gl_Position = mul(u_viewProj, vec4(a_position, 1.0));
	v_texcoord0 = a_texcoord0;
	v_color0 = a_color0;
	v_wpos = a_position;
}
