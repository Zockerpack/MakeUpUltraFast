/* MakeUp - wetness.glsl
Wet surfaces while it rains (gbuffers_terrain).

WET_SURFACES 1: rain exposed blocks get darker (soaked) and a glossy sky sheen,
                top faces get moving rain ripples.
WET_SURFACES 2: + puddles on top faces. Their reflections are ray traced in
                deferred.fsh (mask stored in colortex2, see writebuffers.glsl).

rainWetness (shaders.properties) follows the rain slowly and is zero in biomes
without rain (deserts, savannas, snow).

Javier Garduño - GNU Lesser General Public License v3.0
*/

// How exposed this block is to the rain (0..1)
float wet_exposure() {
    return rainWetness * smoothstep(0.86, 0.97, wetSkyLight);
}

// 0..1, top faces only, grows as the rain goes on
float wet_puddle(float exposure, float up) {
    #if WET_SURFACES == 2
        if (up < 0.9 || exposure < 0.01) {
            return 0.0;
        }
        vec2 pos = mod(wetWorldPos.xz, 1024.0);
        float n = texture2D(noisetex, pos * 0.011).r * 0.65 + texture2D(noisetex, pos * 0.047).g * 0.35;
        float threshold = mix(0.78, 0.5, exposure);
        return smoothstep(threshold, threshold + 0.06, n) * exposure * smoothstep(0.9, 0.98, up);
    #else
        return 0.0;
    #endif
}

// Soaked materials get darker and more saturated (before lighting)
vec3 wet_darken(vec3 albedo, float exposure, float puddle) {
    vec3 soaked = albedo * albedo * 1.35;
    return mix(albedo, min(soaked, albedo), exposure * mix(0.65, 0.4, puddle));
}

// Glossy sky reflection of the wet surface (after lighting)
vec3 wet_sheen(vec3 color, float exposure, float puddle) {
    vec3 view_pos;
    {
        vec4 pos = gbufferProjectionInverse * vec4(vec3(gl_FragCoord.xy * vec2(pixelSizeX, pixelSizeY), gl_FragCoord.z) * 2.0 - 1.0, 1.0);
        view_pos = pos.xyz / pos.w;
    }
    vec3 view_dir = normalize(view_pos);
    vec3 normal = normalize(wetNormal);
    float up = dot(normal, wetUp);

    // Rain drop ripples on top faces, calmer on puddles' edges
    if (up > 0.9) {
        vec2 pos = mod(wetWorldPos.xz, 1024.0);
        float t = frameTimeCounter;
        vec2 ripple = texture2D(noisetex, pos * 0.21 + vec2(t * 0.031, t * 0.053)).rg +
            texture2D(noisetex, pos * 0.37 - vec2(t * 0.047, t * 0.029)).rg - 1.0;
        ripple *= 0.07 * rainStrength;
        normal = normalize(normal + mat3(gbufferModelView) * vec3(ripple.x, 0.0, ripple.y));
    }

    vec3 reflected = reflect(view_dir, normal);
    vec3 sky = mix(wetHorizon, wetZenith, smoothstep(0.0, 1.0, pow(clamp(dot(reflected, wetUp), 0.0001, 1.0), 0.333)));
    // Reflections pointing down see the ground, not the sky
    sky *= smoothstep(-0.1, 0.15, dot(reflected, wetUp));

    float cos_theta = clamp(dot(-view_dir, normal), 0.0, 1.0);
    float f = 1.0 - cos_theta;
    float f2 = f * f;
    float fresnel = 0.02 + 0.98 * f2 * f2 * f;

    // Wet films reflect weaker than standing water, side faces get less water
    float strength = exposure * mix(0.45, 0.65, clamp(up, 0.0, 1.0));
    strength = mix(strength, 1.0, puddle);

    return mix(color, sky, clamp(fresnel * strength, 0.0, 1.0));
}
