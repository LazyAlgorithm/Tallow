// Moves one emitter's particles on the graphics card, as ParticleSimulation.Move does on the processor (keep the two alike).
// The processor makes the new ones: they arrive in b_spawn and take the places from `head` on, going round, so a place is
// used again once every particle before it has gone. Each particle's instance data for vs_particle.sc is written too; a dead
// one has no size, so nothing of it is drawn.
#include "bgfx_compute.sh"
#include "post.sh"

// Three in a row for each: place and age, speed and lifetime, then size, angle, spin and its own random number.
BUFFER_RW(b_state, vec4, 0);
BUFFER_WO(b_instances, vec4, 1);
BUFFER_RO(b_spawn, vec4, 2);
// Last frame's depth, for Collision: u_post* say where its camera was.
SAMPLER2D(s_depth, 3);

uniform vec4 u_gpuParticles[10];
uniform mat4 u_gpuOrigin;      // from the particles' space to the world
uniform vec4 u_gpuLife[64];    // over life: 32 colours, then 32 of x size, y speed

vec3 towards(vec3 d)
{
	float l = length(d);
	return l > 1.0e-6 ? d / l : vec3_splat(0.0);
}

NUM_THREADS(64, 1, 1)
void main()
{
	int i = int(gl_GlobalInvocationID.x);
	int capacity = int(u_gpuParticles[0].x);
	if (i >= capacity)
		return;
	int born = i - int(u_gpuParticles[0].y);
	if (born < 0)
		born += capacity;
	float dt = u_gpuParticles[0].w;
	vec4 a;
	vec4 b;
	vec4 c;
	if (born < int(u_gpuParticles[0].z))
	{
		a = b_spawn[born * 3];
		b = b_spawn[born * 3 + 1];
		c = b_spawn[born * 3 + 2];
	}
	else
	{
		a = b_state[i * 3];
		b = b_state[i * 3 + 1];
		c = b_state[i * 3 + 2];
		// A new buffer holds anything at all.
		if (u_gpuParticles[9].y > 0.5)
			b.w = 0.0;
		a.w += dt;
		if (a.w < b.w)
		{
			vec3 p = a.xyz;
			vec3 v = b.xyz * u_gpuParticles[1].w + u_gpuParticles[1].xyz;
			v += (u_gpuParticles[2].xyz - v) * u_gpuParticles[2].w;
			float time = u_gpuParticles[3].z;
			vec3 q = p * u_gpuParticles[3].y;
			v += vec3(sin(q.z + time) + cos(q.y - time * 0.7), sin(q.x + time * 1.1) + cos(q.z + time * 0.6),
				sin(q.y - time * 0.9) + cos(q.x + time * 0.8)) * u_gpuParticles[3].x;
			v += towards(cross(u_gpuParticles[4].xyz, p - u_gpuParticles[5].xyz)) * u_gpuParticles[3].w;
			v += towards(u_gpuParticles[6].xyz - p) * u_gpuParticles[4].w;
			float at = clamp(a.w / b.w, 0.0, 1.0) * 31.0;
			int key = int(min(at, 30.0));
			float speed = mix(u_gpuLife[32 + key].y, u_gpuLife[33 + key].y, at - float(key));
			vec3 next = p + v * (speed * dt);
			c.y += c.z * dt;
			if (u_gpuParticles[6].w > 0.5)
			{
				// Behind what the camera saw there, by a little: it hit that surface. Far behind: it is hidden, not inside.
				vec3 rel = next - u_postEye.xyz;
				vec3 view = vec3(dot(rel, u_postRight.xyz), dot(rel, u_postUp.xyz), dot(rel, u_postForward.xyz));
				vec2 uv = viewToUv(view);
				if (view.z > 0.05 && all(greaterThan(uv, vec2_splat(0.002))) && all(lessThan(uv, vec2_splat(0.998))))
				{
					float seen = texture2DLod(s_depth, uv, 0.0).x;
					float radius = u_gpuParticles[7].w;
					float thick = max(0.5, length(v) * dt * 2.0);
					if (seen > 0.0 && !isSky(seen) && view.z + radius > seen && view.z - seen < thick)
					{
						vec2 dx = vec2(u_gpuParticles[9].z * 2.0, 0.0);
						vec2 dy = vec2(0.0, u_gpuParticles[9].w * 2.0);
						vec3 here = viewPosition(uv, seen);
						vec3 alongX = viewPosition(uv + dx, texture2DLod(s_depth, uv + dx, 0.0).x) - here;
						vec3 alongY = viewPosition(uv + dy, texture2DLod(s_depth, uv + dy, 0.0).x) - here;
						vec3 n = towards(cross(alongX, alongY));
						n = dot(n, here) > 0.0 ? -n : n;
						vec3 normal = u_postRight.xyz * n.x + u_postUp.xyz * n.y + u_postForward.xyz * n.z;
						float into = dot(v, normal);
						if (into < 0.0)
						{
							v = (v - normal * into) * u_gpuParticles[7].y - normal * (into * u_gpuParticles[7].x);
							next = p + v * dt * 0.5;
							a.w += b.w * u_gpuParticles[7].z;
						}
					}
				}
			}
			a.xyz = next;
			b.xyz = v;
		}
	}

	bool alive = a.w < b.w;
	vec4 place = vec4_splat(0.0);
	vec4 axis = vec4_splat(0.0);
	vec4 color = vec4_splat(0.0);
	vec4 picture = vec4_splat(0.0);
	if (alive)
	{
		float life = a.w / b.w;
		float at = clamp(life, 0.0, 1.0) * 31.0;
		int key = int(min(at, 30.0));
		float part = at - float(key);
		color = mix(u_gpuLife[key], u_gpuLife[key + 1], part);
		float size = c.x * max(mix(u_gpuLife[32 + key].x, u_gpuLife[33 + key].x, part), 0.0);
		place = vec4(mul(u_gpuOrigin, vec4(a.xyz, 1.0)).xyz, size * u_gpuParticles[9].x);
		vec3 moving = mul(u_gpuOrigin, vec4(b.xyz, 0.0)).xyz;
		axis = vec4(moving, c.y * 0.01745329);
		float pictures = u_gpuParticles[8].x;
		if (pictures > 1.5)
		{
			bool anywhere = u_gpuParticles[8].z > 0.5;
			float shown = (anywhere ? floor(c.w * pictures) : 0.0) + life * u_gpuParticles[8].y * pictures;
			picture.x = anywhere || u_gpuParticles[8].y > 1.0 ? mod(shown, pictures) : min(shown, pictures - 1.0);
		}
		picture.y = length(moving) * u_gpuParticles[8].w;
	}
	else
	{
		b.w = 0.0;
		a.w = 1.0;
	}
	b_state[i * 3] = a;
	b_state[i * 3 + 1] = b;
	b_state[i * 3 + 2] = c;
	b_instances[i * 4] = place;
	b_instances[i * 4 + 1] = axis;
	b_instances[i * 4 + 2] = color;
	b_instances[i * 4 + 3] = picture;
}
