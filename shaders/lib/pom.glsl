/* MakeUp - pom.glsl
Pixel exact parallax occlusion mapping for selected blocks (gbuffers_terrain).

Vanilla textures have no height maps. Instead of using the brightness as a height
(which turns every texture into noise), a texel is a "groove" only when it is
clearly darker than its texture's average (plank seams, cobblestone gaps, bark
furrows, brick joints); everything else is a flat top surface.

The view ray is walked texel cell by texel cell (DDA) inside the block's own atlas
tile: inside a groove it either reaches the groove floor or hits the side wall of
a neighbouring texel. No layer slicing, no smearing of flat areas.
POM 2 adds deeper grooves and self shadowing.

Javier Garduño - GNU Lesser General Public License v3.0
*/

#if POM == 1
    #define POM_DEPTH 1.25  // Texels
#else
    #define POM_DEPTH 2.25
    #define POM_SELF_SHADOW
#endif

#define POM_GROOVE_THRESHOLD 0.72  // Darker than this fraction of the average: groove
#define POM_FADE_START 14.0
#define POM_FADE_END 28.0
#define POM_MAX_CELLS 10

vec2 pom_tile_min;
vec2 pom_tile_size;
vec2 pom_cells;

vec2 pom_cell_coord(vec2 cell) {
    return pom_tile_min + (mod(cell, pom_cells) + 0.5) / pom_cells * pom_tile_size;
}

bool pom_is_groove(vec2 cell) {
    vec4 texel = texture2DLod(tex, pom_cell_coord(cell), 0.0);
    return dot(texel.rgb, vec3(0.299, 0.587, 0.114)) < pomAverageLuma * POM_GROOVE_THRESHOLD && texel.a > 0.5;
}

#ifdef POM_SELF_SHADOW
    // Walks from a point inside a groove towards the light: is it blocked by a top texel?
    float pom_light_blocked(vec2 p, vec2 cell, float z, vec3 light_ts) {
        if (light_ts.z <= 0.02) {
            return 0.0;
        }
        vec2 step_xy = (light_ts.xy / light_ts.z) * POM_DEPTH;  // Texels per unit of depth upwards
        for (int i = 0; i < POM_MAX_CELLS; i++) {
            vec2 next = cell + step(vec2(0.0), step_xy);
            vec2 t = vec2(
                abs(step_xy.x) > 1e-4 ? (next.x - p.x) / step_xy.x : 1e4,
                abs(step_xy.y) > 1e-4 ? (next.y - p.y) / step_xy.y : 1e4
            );
            float dt = min(t.x, t.y);
            if (z - dt <= 0.0) {
                return 0.0;  // Reached the surface: lit
            }
            p += step_xy * dt;
            z -= dt;
            if (t.x < t.y) {
                cell.x += sign(step_xy.x);
            } else {
                cell.y += sign(step_xy.y);
            }
            if (!pom_is_groove(cell)) {
                return 1.0;  // Wall in the way
            }
        }
        return 0.0;
    }
#endif

/* Samples the block texture with parallax. shadow: self shadow factor for the direct light. */
vec4 pom_sample(out float shadow) {
    shadow = 1.0;

    float fade = 1.0 - smoothstep(POM_FADE_START, POM_FADE_END, gl_FogFragCoord);
    vec3 view_ts = normalize(pomViewTS);

    if (pomFlag < 0.5 || fade <= 0.0 || view_ts.z > -0.02 || pomTileHalf.x <= 0.0 || pomTileHalf.y <= 0.0 || atlasSize.x <= 0) {
        return texture2D(tex, texcoord);
    }

    pom_tile_size = pomTileHalf * 2.0;
    pom_tile_min = pomTileMid - pomTileHalf;
    pom_cells = max(floor(pom_tile_size * vec2(atlasSize) + 0.5), vec2(1.0));

    vec2 p = clamp((texcoord - pom_tile_min) / pom_tile_size, 0.0, 0.9999) * pom_cells;
    vec2 cell = floor(p);

    // Flat top surface: nothing to do
    if (!pom_is_groove(cell)) {
        return texture2D(tex, texcoord);
    }

    // Texels travelled per unit of groove depth
    vec2 step_xy = (view_ts.xy / -view_ts.z) * POM_DEPTH * fade;
    float z = 0.0;
    vec2 hit_cell = cell;
    vec2 hit_p = p;
    float hit_z = 1.0;
    vec2 groove_cell = cell;  // Last groove cell the ray was in
    bool wall = false;

    for (int i = 0; i < POM_MAX_CELLS; i++) {
        vec2 next = cell + step(vec2(0.0), step_xy);
        vec2 t = vec2(
            abs(step_xy.x) > 1e-4 ? (next.x - p.x) / step_xy.x : 1e4,
            abs(step_xy.y) > 1e-4 ? (next.y - p.y) / step_xy.y : 1e4
        );
        float dt = min(t.x, t.y);

        if (z + dt >= 1.0) {
            // Groove floor
            hit_p = p + step_xy * (1.0 - z);
            hit_cell = cell;
            hit_z = 1.0;
            break;
        }

        p += step_xy * dt;
        z += dt;
        groove_cell = cell;
        if (t.x < t.y) {
            cell.x += sign(step_xy.x);
        } else {
            cell.y += sign(step_xy.y);
        }

        if (!pom_is_groove(cell)) {
            // Side wall of the neighbouring texel
            hit_p = p;
            hit_cell = cell;
            hit_z = z;
            wall = true;
            break;
        }
        hit_p = p;
        hit_cell = cell;
        hit_z = z;
        groove_cell = cell;
    }

    vec4 color = texture2DGradARB(tex, pom_cell_coord(hit_cell), dFdx(texcoord), dFdy(texcoord));

    // Deeper is darker (less ambient light reaches it), walls a bit darker still
    float occlusion = mix(1.0, 0.55, hit_z * fade);
    if (wall) {
        occlusion *= 0.85;
    }
    color.rgb *= occlusion;

    #ifdef POM_SELF_SHADOW
        shadow = 1.0 - pom_light_blocked(hit_p, wall ? groove_cell : hit_cell, hit_z, normalize(pomLightTS)) * 0.8 * fade;
    #endif

    return color;
}
