/* MakeUp - underwater.glsl
Underwater look, scaled by UNDERWATER_QUALITY:
1: Per channel light absorption (red fades first, then green), depth based
   scattering color, Snell's window on the water surface, screen ripple.
2: + Caustics on sunlit underwater surfaces.
3: + Volumetric light shafts made of the same caustic pattern.

Javier Garduño - GNU Lesser General Public License v3.0
*/

// Light lost per block, per channel
vec3 uw_absorption() {
    return vec3(0.42, 0.11, 0.075) * (0.5 + WATER_ABSORPTION * 5.0);
}

/* Color of the light scattered by the water itself.
light: sun or moon light color. eye_sky: sky light at the eye (0..1).
up: how much the view looks up (-1..1), water is brighter towards the surface. */
vec3 uw_scatter_color(vec3 light, float eye_sky, float up) {
    float sky_factor = eye_sky * 0.8 + 0.2;
    vec3 base = WATER_COLOR * (light * 1.1 + 0.08) * sky_factor;
    return base * (0.55 + 0.9 * smoothstep(-0.6, 0.9, up));
}

// Applies absorption and scattering over a distance (in blocks)
vec3 uw_fog(vec3 color, float distance, vec3 scatter) {
    vec3 transmittance = exp(-uw_absorption() * distance);
    return color * transmittance + scatter * (1.0 - transmittance);
}

#if UNDERWATER_QUALITY >= 2
    // Tileable water caustic (after joltz0r / Dave Hoskins), period: 12 blocks
    float uw_caustic(vec2 world_xz, float time) {
        vec2 p = mod(world_xz * (6.28318530 / 12.0), 6.28318530) - 250.0;
        vec2 i = p;
        float c = 1.0;
        float inten = 0.005;

        for (int n = 0; n < 4; n++) {
            float t = time * (1.0 - (3.5 / float(n + 1)));
            i = p + vec2(cos(t - i.x) + sin(t + i.y), sin(t - i.y) + cos(t + i.x));
            c += 1.0 / length(vec2(p.x / (sin(i.x + t) / inten), p.y / (cos(i.y + t) / inten)));
        }

        c /= 4.0;
        c = 1.17 - pow(c, 1.4);
        return clamp(pow(abs(c), 8.0), 0.0, 1.5);
    }

    // Caustic at a world position, projected along the light direction
    float uw_caustic_at(vec3 world_pos, vec3 light_dir, float time) {
        vec2 projected = world_pos.xz - light_dir.xz / max(light_dir.y, 0.2) * world_pos.y;
        return uw_caustic(projected, time * 0.6);
    }
#endif
