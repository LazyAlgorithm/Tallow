$input a_position, a_color0, a_texcoord0
$output v_wpos, v_color0, v_texcoord0, v_depth, v_texcoord1, v_surface

// The trails of an emitter's particles: strips already turned to the camera (RenderViewParticles.bf).
#include <bgfx_shader.sh>

void main()
{
	gl_Position = mul(u_viewProj, vec4(a_position, 1.0));
	v_wpos = a_position;
	v_color0 = a_color0;
	v_texcoord0 = a_texcoord0;
	v_texcoord1 = a_texcoord0;
	v_depth = gl_Position.w;
	v_surface = vec3(0.0, a_texcoord0.x * 2.0 - 1.0, 0.0);
}
