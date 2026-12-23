/* MakeUp - ssr_hq.glsl
High quality screen space ray tracing.

The reflected ray is projected to screen space once and marched there, which keeps
every step useful (no samples wasted outside the screen or behind the camera).
Steps are denser close to the origin, a thickness test avoids false hits behind
objects, and hits are refined with a binary search.

With Distant Horizons the LOD depth buffer is traced too, so far terrain is found.

Needs: camera_to_screen(), gbufferProjection, near, far, pixelSizeX, pixelSizeY
(and dhDepthTex1, dhNearPlane, dhFarPlane with Distant Horizons).

Javier Garduño - GNU Lesser General Public License v3.0
*/

// Exact for any projection (in 1.12 the far plane is not the "far" uniform)
float ssr_view_distance(float depth) {
    return gbufferProjection[3][2] / (gbufferProjection[2][2] + 2.0 * depth - 1.0);
}

// Distance to the closest surface (vanilla or LOD) at a screen position
float ssr_scene_distance(sampler2D depth_tex, vec2 coord) {
    float depth = texture2DLod(depth_tex, coord, 0.0).r;
    float distance = depth < 1.0 ? ssr_view_distance(depth) : 1e7;

    #if defined DISTANT_HORIZONS
        float dh_depth = texture2DLod(dhDepthTex1, coord, 0.0).r;
        if (dh_depth < 1.0) {
            float dh_distance = (2.0 * dhNearPlane * dhFarPlane) /
                (dhFarPlane + dhNearPlane - (2.0 * dh_depth - 1.0) * (dhFarPlane - dhNearPlane));
            distance = min(distance, dh_distance);
        }
    #endif

    return distance;
}

/* Traces a ray against a depth buffer.
origin and direction are in view space.
Returns: xy = screen position of the hit (on miss: where the ray leaves the screen or ends),
z = 1.0 on hit (0.0 on miss), w = confidence (fades at the screen borders). */
vec4 hq_raytrace(sampler2D depth_tex, vec3 origin, vec3 direction, float dither) {
    direction = normalize(direction);

    // Keep the ray in front of the near plane
    #if defined DISTANT_HORIZONS
        float ray_length = max(far * 1.5, dhFarPlane);
    #else
        float ray_length = far * 1.5;
    #endif
    if (direction.z > 0.0 && origin.z + direction.z * ray_length > -near) {
        ray_length = (-near * 1.05 - origin.z) / direction.z;
    }
    if (ray_length <= 0.0) {
        return vec4(0.0);
    }

    vec3 start = camera_to_screen(origin);
    vec3 delta = camera_to_screen(origin + direction * ray_length) - start;

    // Clip the screen space ray to the screen borders
    float t_exit = 1.0;
    if (delta.x > 0.0) {
        t_exit = min(t_exit, (1.0 - start.x) / delta.x);
    } else if (delta.x < 0.0) {
        t_exit = min(t_exit, -start.x / delta.x);
    }
    if (delta.y > 0.0) {
        t_exit = min(t_exit, (1.0 - start.y) / delta.y);
    } else if (delta.y < 0.0) {
        t_exit = min(t_exit, -start.y / delta.y);
    }
    delta *= max(t_exit, 0.0);

    // Start a couple of pixels away from the surface to avoid self intersection
    float length_px = length(delta.xy / vec2(pixelSizeX, pixelSizeY));
    if (length_px < 1.0) {
        return vec4(start.xy, 0.0, 0.0);
    }
    float t_min = min(2.0 / length_px, 1.0);

    vec2 end = start.xy + delta.xy;
    vec2 edge_end = abs(end * 2.0 - 1.0);
    float miss_confidence = clamp((1.0 - max(edge_end.x, edge_end.y)) * 10.0, 0.0, 1.0);
    // The miss color is only meaningful if what is on screen at the ray end is far away
    // (distant terrain or sky). A near object there (e.g. a tree in front of the water)
    // would otherwise be smeared into the reflection.
    float end_ratio = ssr_scene_distance(depth_tex, end) / ssr_view_distance(start.z + delta.z);
    miss_confidence *= smoothstep(0.3, 0.6, end_ratio);
    vec4 miss = vec4(end, 0.0, miss_confidence);

    float prev_t = t_min;
    float prev_distance = ssr_view_distance(start.z + delta.z * t_min);

    for (int i = 0; i < SSR_HQ_STEPS; i++) {
        // Quadratic distribution: dense near the origin where details matter most
        float k = (float(i) + dither) / float(SSR_HQ_STEPS);
        float t = mix(t_min, 1.0, k * k);
        vec3 pos = start + delta * t;

        float ray_distance = ssr_view_distance(pos.z);
        float scene_distance = ssr_scene_distance(depth_tex, pos.xy);

        if (ray_distance > scene_distance) {  // Ray went behind the scene
            float thickness = abs(ray_distance - prev_distance) + 0.3 + ray_distance * 0.01;

            if (ray_distance - scene_distance < thickness) {
                // Binary search between the last two samples
                float lo = prev_t;
                float hi = t;
                for (int j = 0; j < SSR_HQ_REFINE; j++) {
                    float mid = (lo + hi) * 0.5;
                    vec3 mid_pos = start + delta * mid;
                    if (ssr_view_distance(mid_pos.z) > ssr_scene_distance(depth_tex, mid_pos.xy)) {
                        hi = mid;
                    } else {
                        lo = mid;
                    }
                }

                // Validate the refined hit: on a continuous surface the ray is now just behind it.
                // A large gap means the ray passed behind a foreground object (depth
                // discontinuity), so it is not a hit: keep marching.
                vec3 hit_pos = start + delta * hi;
                float hit_ray_distance = ssr_view_distance(hit_pos.z);
                float hit_gap = hit_ray_distance - ssr_scene_distance(depth_tex, hit_pos.xy);
                float hit_thickness =
                    abs(hit_ray_distance - ssr_view_distance(start.z + delta.z * lo)) +
                    0.3 + hit_ray_distance * 0.02;
                if (hit_gap > hit_thickness) {
                    prev_t = t;
                    prev_distance = ray_distance;
                    continue;
                }

                vec2 hit = hit_pos.xy;

                // Fade near screen borders, where the missing information is most visible
                vec2 edge = abs(hit * 2.0 - 1.0);
                float confidence = clamp((1.0 - max(edge.x, edge.y)) * 10.0, 0.0, 1.0);

                return vec4(hit, 1.0, confidence);
            }
        }

        prev_t = t;
        prev_distance = ray_distance;
    }

    return miss;
}
