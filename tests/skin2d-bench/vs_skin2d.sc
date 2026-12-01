$input a_position, a_texcoord1, a_weight, a_texcoord2, a_texcoord0, a_color0
$output v_texcoord0, v_color0

// D11a measurement prototype, not an engine shader: linear blend skinning of 2D attachments, four influences a vertex,
// two rows of a 2x3 matrix per bone. tools/skin2d_bench.py compiles it for --skin2d-bench gpu.
#include <bgfx_shader.sh>

uniform vec4 u_bones2d[128];
// x: metres per rig unit.
uniform vec4 u_skinParams;

vec2 posed(vec2 local, float bone)
{
	int row = int(bone) * 2;
	vec3 p = vec3(local, 1.0);
	return vec2(dot(u_bones2d[row].xyz, p), dot(u_bones2d[row + 1].xyz, p));
}

void main()
{
	vec2 p = posed(a_position.xy, a_texcoord2.x) * a_weight.x
		+ posed(a_position.zw, a_texcoord2.y) * a_weight.y
		+ posed(a_texcoord1.xy, a_texcoord2.z) * a_weight.z
		+ posed(a_texcoord1.zw, a_texcoord2.w) * a_weight.w;
	vec3 world = mul(u_model[0], vec4(p * u_skinParams.x, 0.0, 1.0)).xyz;
	gl_Position = mul(u_viewProj, vec4(world, 1.0));
	v_texcoord0 = a_texcoord0;
	v_color0 = a_color0;
}
