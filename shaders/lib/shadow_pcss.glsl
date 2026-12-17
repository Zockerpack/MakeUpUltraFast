/* MakeUp - shadow_pcss.glsl
Ultra quality shadows: percentage closer soft shadows (PCSS).

Shadows are sharp where an object touches the receiver and get softer the further
the blocker is, like real sunlight. The blocker distance is estimated with hardware
depth comparisons at several depth offsets (no raw depth needed), then a rotated
Poisson disk filter of the matching size is applied.

Javier Garduño - GNU Lesser General Public License v3.0
*/

// Shadow map depth per block: OptiFine's shadow far plane is 256, MakeUp scales z by 0.2
#define PCSS_DEPTH_PER_BLOCK (0.2 / 256.0)
#define PCSS_BLOCKER_SAMPLES 8
#define PCSS_FILTER_SAMPLES 20
#define PCSS_SEARCH_RADIUS 1.2  // Blocks
#define PCSS_SUN_SIZE 0.045  // Penumbra width per block of blocker distance

const vec2 pcss_disk[20] = vec2[20](
    vec2(-0.2268, 0.9150), vec2(0.4851, 0.7880), vec2(-0.7652, 0.3863), vec2(0.0861, 0.4436),
    vec2(0.9370, 0.2632), vec2(-0.4106, -0.0306), vec2(0.4433, 0.0640), vec2(-0.9651, -0.2264),
    vec2(0.0302, -0.2312), vec2(0.7314, -0.3540), vec2(-0.5546, -0.5862), vec2(0.3141, -0.5737),
    vec2(-0.1150, -0.9285), vec2(0.6466, -0.8079), vec2(-0.2006, 0.1951), vec2(0.2181, 0.9786),
    vec2(-0.6826, 0.7208), vec2(0.9902, -0.0614), vec2(-0.8946, -0.4430), vec2(0.1340, -0.6302)
);

// Shadow texture units per block at a (distorted) shadow position
float pcss_tex_per_block(vec2 shadow_coord) {
    float r_distorted = clamp(length(shadow_coord * 2.0 - 1.0), 0.0, 0.999);
    float r = r_distorted * (1.0 - SHADOW_DIST) / (1.0 - SHADOW_DIST * r_distorted);
    float distortion = r * SHADOW_DIST + (1.0 - SHADOW_DIST);
    return 1.0 / (2.0 * shadowDistance * distortion);
}

mat2 pcss_rotation(float dither) {
    float angle = dither * 6.283185307179586;
    float c = cos(angle);
    float s = sin(angle);
    return mat2(c, s, -s, c);
}

/* Average blocker distance in blocks. Returns -1.0 when nothing blocks the light,
and a negative value below -1.0 when everything does (full umbra). */
float pcss_blocker_distance(vec3 pos, mat2 rotation, float tex_per_block) {
    float search = PCSS_SEARCH_RADIUS * tex_per_block;
    float any = 0.0;
    float above_1 = 0.0;
    float above_3 = 0.0;
    float above_8 = 0.0;

    for (int i = 0; i < PCSS_BLOCKER_SAMPLES; i++) {
        vec2 coord = pos.xy + rotation * pcss_disk[i * 2] * search;
        any += 1.0 - shadow2D(shadowtex1, vec3(coord, pos.z - PCSS_DEPTH_PER_BLOCK * 0.1)).r;
        above_1 += 1.0 - shadow2D(shadowtex1, vec3(coord, pos.z - PCSS_DEPTH_PER_BLOCK * 1.0)).r;
        above_3 += 1.0 - shadow2D(shadowtex1, vec3(coord, pos.z - PCSS_DEPTH_PER_BLOCK * 3.0)).r;
        above_8 += 1.0 - shadow2D(shadowtex1, vec3(coord, pos.z - PCSS_DEPTH_PER_BLOCK * 8.0)).r;
    }

    if (any < 0.01) {
        return -1.0;
    }
    if (any > float(PCSS_BLOCKER_SAMPLES) - 0.01 && above_1 > float(PCSS_BLOCKER_SAMPLES) - 0.01) {
        return -2.0;
    }

    // Integral of the survival function: E[d] = sum of P(d > x) dx
    float distance = any * 1.0 + above_1 * 2.0 + above_3 * 5.0 + above_8 * 8.0;
    return distance / any;
}

float pcss_filter(sampler2DShadow shadow_tex, vec3 pos, mat2 rotation, float radius, float z_bias) {
    float lit = 0.0;
    for (int i = 0; i < PCSS_FILTER_SAMPLES; i++) {
        vec2 coord = pos.xy + rotation * pcss_disk[i] * radius;
        lit += shadow2D(shadow_tex, vec3(coord, pos.z - z_bias)).r;
    }
    return lit / float(PCSS_FILTER_SAMPLES);
}

/* Shadow value (1.0: lit). Also returns the filter radius and bias used,
so the colored shadow can reuse them. */
float pcss_shadow(vec3 pos, float dither, out float radius, out float z_bias) {
    mat2 rotation = pcss_rotation(dither);
    float tex_per_block = pcss_tex_per_block(pos.xy);
    float texel = 1.0 / float(shadowMapResolution);

    radius = texel * 0.75;
    z_bias = 0.0;

    float blocker = pcss_blocker_distance(pos, rotation, tex_per_block);
    if (blocker == -1.0) {
        return 1.0;
    }

    float penumbra_blocks = blocker < 0.0 ? 0.05 : blocker * PCSS_SUN_SIZE * SHADOW_BLUR * 0.5;
    radius = clamp(penumbra_blocks * tex_per_block, texel * 0.75, PCSS_SEARCH_RADIUS * tex_per_block);

    // Wider filters reach further across sloped receivers: bias with the radius
    z_bias = (radius / tex_per_block) * PCSS_DEPTH_PER_BLOCK * 0.6;

    if (blocker < 0.0) {
        // Umbra: a small filter is enough to keep the edge clean
        return pcss_filter(shadowtex1, pos, rotation, radius, z_bias) * 0.999;
    }

    return pcss_filter(shadowtex1, pos, rotation, radius, z_bias);
}
