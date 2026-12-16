/* MakeUp - shiny_materials.glsl
High quality shading for metal and gem blocks (gbuffers_terrain).

- Surface detail: the block texture is used as a height map, the normal is
  perturbed with screen space derivatives (no extra texture needed).
- Direct light: GGX / Smith / Schlick specular from the sun or moon, shadowed.
- Environment: sky gradient reflection, blurred by roughness and hidden where
  the block can't see the sky.
- Metals tint everything they reflect with their own color, gems reflect white
  with a clear coat on top of their diffuse color.

Javier Garduño - GNU Lesser General Public License v3.0
*/

#define SHINY_PI 3.14159265

vec3 shiny_view_position() {
    vec4 pos = gbufferProjectionInverse * vec4(vec3(gl_FragCoord.xy * vec2(pixelSizeX, pixelSizeY), gl_FragCoord.z) * 2.0 - 1.0, 1.0);
    return pos.xyz / pos.w;
}

// Bump mapping without tangents (Mikkelsen, "Bump Mapping Unparametrized Surfaces on the GPU")
vec3 shiny_bump_normal(vec3 normal, vec3 position, float height) {
    vec3 dpdx = dFdx(position);
    vec3 dpdy = dFdy(position);
    float dhdx = dFdx(height);
    float dhdy = dFdy(height);

    vec3 r1 = cross(dpdy, normal);
    vec3 r2 = cross(normal, dpdx);
    float det = dot(dpdx, r1);

    if (abs(det) < 1e-12) {
        return normal;
    }

    vec3 gradient = sign(det) * (dhdx * r1 + dhdy * r2);
    vec3 bumped = normalize(abs(det) * normal - gradient);

    // Never tilt past the geometry, it would light the back side
    return dot(bumped, normal) > 0.2 ? bumped : normal;
}

float shiny_ggx(float n_dot_h, float alpha) {
    float a2 = alpha * alpha;
    float d = n_dot_h * n_dot_h * (a2 - 1.0) + 1.0;
    return a2 / (SHINY_PI * d * d);
}

float shiny_smith(float n_dot_v, float n_dot_l, float alpha) {
    float k = alpha * 0.5;
    float gv = n_dot_v / (n_dot_v * (1.0 - k) + k);
    float gl = n_dot_l / (n_dot_l * (1.0 - k) + k);
    return gv * gl;
}

vec3 shiny_schlick(vec3 f0, float cos_theta) {
    float f = 1.0 - cos_theta;
    float f2 = f * f;
    return f0 + (1.0 - f0) * (f2 * f2 * f);
}

vec3 shiny_environment(vec3 direction, vec3 up, float roughness, vec3 ground) {
    float elevation = dot(direction, up);

    // Rough surfaces see a softer gradient
    float softness = 0.333 + roughness * 1.5;
    vec3 sky = mix(shinyHorizon, shinyZenith, smoothstep(0.0, 1.0, pow(clamp(elevation, 0.0001, 1.0), softness)));

    // Below the horizon the block reflects the ground around it
    return mix(sky, ground, smoothstep(0.05 + roughness * 0.2, -0.15 - roughness * 0.3, elevation));
}

/*
albedo: unlit block color
lit_color: block color with MakeUp's regular lighting
direct_light: light color reaching the block (shadows included)
ambient: omni light around the block (used as reflection indoors)
*/
vec3 shiny_shade(vec3 albedo, vec3 lit_color, vec3 direct_light, vec3 ambient, vec3 light_dir, float sky_light, float type) {
    bool metal = type < 1.5;

    vec3 position = shiny_view_position();
    vec3 view_dir = normalize(position);
    vec3 geo_normal = normalize(flatNormal);

    // Texture detail as relief, faded with distance to avoid aliasing
    float detail = luma(albedo);
    float bump_strength = (metal ? 0.05 : 0.035) * clamp(1.0 - length(position) / 24.0, 0.0, 1.0);
    vec3 normal = geo_normal;
    if (bump_strength > 0.0) {
        normal = shiny_bump_normal(geo_normal, position, detail * bump_strength);
    }

    // Darker texels (scratches, edges) are rougher
    float roughness = metal ? mix(0.42, 0.16, clamp(detail * 1.3, 0.0, 1.0)) : mix(0.2, 0.06, clamp(detail * 1.5, 0.0, 1.0));
    roughness = mix(roughness, roughness * 0.6, rainStrength * sky_light);  // Wet surfaces
    float alpha = roughness * roughness;

    vec3 f0 = metal ? clamp(albedo * 1.15, 0.0, 1.0) : vec3(0.06);

    float n_dot_v = clamp(dot(normal, -view_dir), 0.001, 1.0);
    vec3 fresnel_v = shiny_schlick(f0, n_dot_v);

    // Direct light (sun or moon)
    vec3 l = normalize(light_dir);
    vec3 h = normalize(l - view_dir);
    float n_dot_l = clamp(dot(normal, l), 0.0, 1.0) * step(0.0, dot(geo_normal, l));
    float n_dot_h = clamp(dot(normal, h), 0.0, 1.0);
    float l_dot_h = clamp(dot(l, h), 0.0, 1.0);

    vec3 specular = shiny_ggx(n_dot_h, alpha) * shiny_smith(n_dot_v, n_dot_l, alpha) * shiny_schlick(f0, l_dot_h) /
        max(4.0 * n_dot_v, 0.001);
    specular = min(specular, vec3(12.0)) * direct_light;

    // Environment
    vec3 reflected = reflect(view_dir, normal);
    vec3 ground = ambient * 0.35;
    vec3 env = shiny_environment(reflected, shinyUp, roughness, ground);
    float sky_visibility = sky_light * sky_light;
    env = mix(ambient * 0.5, env, sky_visibility);

    vec3 reflection = env * fresnel_v + specular;

    if (metal) {
        // Metals barely have diffuse light, reflection carries the color
        return lit_color * 0.35 + reflection;
    } else {
        // Gems: diffuse body below a glossy clear coat
        return lit_color * (1.0 - fresnel_v * 0.9) + reflection * 1.4;
    }
}
