#include "/lib/config.glsl"
const bool colortex1MipmapEnabled = true;

/* Color utils */

#ifdef THE_END
    #include "/lib/color_utils_end.glsl"
#elif defined NETHER
    #include "/lib/color_utils_nether.glsl"
#else
    #include "/lib/color_utils.glsl"
#endif

/* Uniforms */

uniform sampler2D colortex1;
uniform float far;
uniform float near;
uniform float blindness;
uniform float rainStrength;
uniform sampler2D depthtex0;
uniform int isEyeInWater;
uniform ivec2 eyeBrightnessSmooth;

#if MC_VERSION >= 11900
    uniform float darknessFactor;
#endif

#if VOL_LIGHT == 1 && !defined NETHER
    uniform sampler2D depthtex1;
    uniform vec3 sunPosition;
    uniform vec3 moonPosition;
    uniform float dayNightMix;
    uniform mat4 gbufferProjectionInverse;
    uniform mat4 gbufferModelViewInverse;
    uniform mat4 gbufferModelView;
    uniform float volumetricDayMixer;
#endif

#if VOL_LIGHT == 2 && defined SHADOW_CASTING && !defined NETHER
    uniform float dayNightMix;
    uniform mat4 gbufferProjectionInverse;
    uniform mat4 gbufferModelViewInverse;
    uniform mat4 gbufferModelView;
    uniform float volumetricDayMixer;
    uniform vec3 shadowLightPosition;
    uniform mat4 shadowModelView;
    uniform mat4 shadowProjection;
    uniform sampler2DShadow shadowtex1;

    #if defined COLORED_SHADOW
        uniform sampler2DShadow shadowtex0;
        uniform sampler2D shadowcolor0;
    #endif
#endif

#if UNDERWATER_QUALITY > 0
    uniform float frameTimeCounter;
    uniform vec3 cameraPosition;
    #if !(VOL_LIGHT == 1 && !defined NETHER) && !(VOL_LIGHT == 2 && defined SHADOW_CASTING && !defined NETHER)
        uniform mat4 gbufferProjectionInverse;
        uniform mat4 gbufferModelViewInverse;
    #endif
    #if !(VOL_LIGHT == 1 && !defined NETHER)
        uniform sampler2D depthtex1;
    #endif
    #if UNDERWATER_QUALITY >= 2 && !(VOL_LIGHT == 2 && defined SHADOW_CASTING && !defined NETHER)
        uniform vec3 shadowLightPosition;
        #if defined SHADOW_CASTING && !defined NETHER
            uniform mat4 shadowModelView;
            uniform mat4 shadowProjection;
            uniform sampler2DShadow shadowtex1;
        #endif
    #endif
#endif

/* Ins / Outs */

varying vec2 texcoord;
varying vec3 directLightColor;
varying float exposure;

#if VOL_LIGHT == 1 && !defined NETHER
    varying vec3 volumetricLightColor;
    varying vec2 lightpos;
    varying vec3 astroLightPos;
#endif

#if VOL_LIGHT == 2 && defined SHADOW_CASTING && !defined NETHER
    varying vec3 volumetricLightColor;
#endif

#if (VOL_LIGHT == 1 && !defined NETHER) || (VOL_LIGHT == 2 && defined SHADOW_CASTING && !defined NETHER)
    varying mat4 modeli_times_projectioni;
#endif

/* Utility functions */

#include "/lib/basic_utils.glsl"
#include "/lib/depth.glsl"

#if UNDERWATER_QUALITY > 0
    #include "/lib/underwater.glsl"

    #if UNDERWATER_QUALITY >= 2
        // Is the sun or moon reaching this point (player space)? 1.0 without shadows.
        float uw_sun_visibility(vec3 player_pos) {
            #if defined SHADOW_CASTING && !defined NETHER
                vec3 pos = mat3(shadowModelView) * player_pos + shadowModelView[3].xyz;
                pos = vec3(shadowProjection[0].x, shadowProjection[1].y, shadowProjection[2].z) * pos + shadowProjection[3].xyz;
                if (abs(pos.x) > 1.0 || abs(pos.y) > 1.0) {
                    return 1.0;
                }
                float distortion = length(pos.xy) * SHADOW_DIST + (1.0 - SHADOW_DIST);
                pos.xy /= distortion;
                pos.z *= 0.2;
                pos = pos * 0.5 + 0.5;
                return shadow2D(shadowtex1, vec3(pos.xy, pos.z - 0.0005)).r;
            #else
                return 1.0;
            #endif
        }
    #endif
#endif

#ifdef BLOOM
    #include "/lib/luma.glsl"
#endif

#if VOL_LIGHT == 1 && !defined NETHER
    #include "/lib/dither.glsl"
    #include "/lib/volumetric_light.glsl"
#endif

#if VOL_LIGHT == 2 && defined SHADOW_CASTING && !defined NETHER
    #include "/lib/dither.glsl"
    #include "/lib/volumetric_light.glsl"
#endif

// MAIN FUNCTION ------------------

void main() {
    #if UNDERWATER_QUALITY > 0
        // Underwater ripple
        vec2 sample_coord = texcoord;
        if(isEyeInWater == 1) {
            float ripple_time = frameTimeCounter * 1.7;
            sample_coord += vec2(
                sin(texcoord.y * 23.0 + ripple_time) + sin(texcoord.y * 41.0 - ripple_time * 1.3) * 0.5,
                cos(texcoord.x * 19.0 + ripple_time * 0.8) + cos(texcoord.x * 37.0 - ripple_time * 1.1) * 0.5
            ) * 0.0012;
            sample_coord = clamp(sample_coord, vec2(0.001), vec2(0.999));
        }
        vec4 blockColor = texture2DLod(colortex1, sample_coord, 0);
        float d = texture2DLod(depthtex0, sample_coord, 0).r;
    #else
        vec4 blockColor = texture2DLod(colortex1, texcoord, 0);
        float d = texture2DLod(depthtex0, texcoord, 0).r;
    #endif
    float linearDepth = ld(d);

    vec2 eyeBrightSmoothFloat = vec2(eyeBrightnessSmooth);

    // Depth to distance
    float screen_distance = linearDepth * far * 0.5;

    // Underwater fog
    #if UNDERWATER_QUALITY > 0
    if(isEyeInWater == 1) {
        float eye_sky = eyeBrightSmoothFloat.y * 0.004166666666666667;

        vec4 uw_view = gbufferProjectionInverse * vec4(vec3(sample_coord, d) * 2.0 - 1.0, 1.0);
        uw_view.xyz /= uw_view.w;
        vec3 uw_player = mat3(gbufferModelViewInverse) * uw_view.xyz;
        vec3 uw_dir = normalize(uw_player);
        float uw_distance = d < 1.0 ? length(uw_view.xyz) : 1000.0;

        #if UNDERWATER_QUALITY >= 2 && !defined NETHER && !defined THE_END
            vec3 uw_light_dir = normalize(mat3(gbufferModelViewInverse) * shadowLightPosition);
            float uw_daylight = clamp(uw_light_dir.y * 4.0, 0.0, 1.0) * (1.0 - rainStrength * 0.8);

            // Caustics on underwater surfaces (not on the water surface itself)
            float uw_depth1 = texture2DLod(depthtex1, sample_coord, 0).r;
            if(d < 1.0 && uw_depth1 - d < 0.00001) {
                vec3 uw_world = uw_player + cameraPosition;
                float caustic = uw_caustic_at(uw_world, uw_light_dir, frameTimeCounter);
                float caustic_light = caustic * uw_daylight * eye_sky * uw_sun_visibility(uw_player);
                blockColor.rgb += blockColor.rgb * directLightColor * caustic_light * 1.2;
            }
        #endif

        vec3 uw_scatter = uw_scatter_color(directLightColor, eye_sky, uw_dir.y);
        blockColor.rgb = uw_fog(blockColor.rgb, uw_distance, uw_scatter);

        #if UNDERWATER_QUALITY >= 3 && !defined NETHER && !defined THE_END
            // Light shafts: march the view ray through the caustic pattern
            float shaft_distance = min(uw_distance, 48.0);
            float shaft_step = shaft_distance / 12.0;
            float shaft_dither = fract(dot(gl_FragCoord.xy, vec2(0.7548776662, 0.56984029)) + frameTimeCounter * 7.0);
            vec3 shaft_absorption = uw_absorption();
            vec3 shafts = vec3(0.0);

            for(int i = 0; i < 12; i++) {
                float t = (float(i) + shaft_dither) * shaft_step;
                vec3 sample_player = uw_dir * t;
                float c = uw_caustic_at(sample_player + cameraPosition, uw_light_dir, frameTimeCounter);
                c *= uw_sun_visibility(sample_player);
                shafts += c * exp(-shaft_absorption * t);
            }

            float shaft_phase = 0.35 + 1.4 * pow(clamp(dot(uw_dir, uw_light_dir), 0.0, 1.0), 4.0);
            blockColor.rgb += shafts * shaft_step * 0.012 * shaft_phase * uw_daylight * eye_sky *
                directLightColor * (WATER_COLOR * 4.0 + 0.15);
        #endif
    } else if(isEyeInWater == 2) {
        blockColor = mix(blockColor, vec4(1.0, .1, 0.0, 1.0), clamp(sqrt(linearDepth * far * 0.125), 0.0, 1.0));
    }
    #else
    if(isEyeInWater == 1) {
        float waterAbsorption = clamp(1.0 - pow(1.001 - linearDepth, 5.0 + (4.0 * WATER_ABSORPTION)), 0.0, 1.0);

        blockColor.rgb =
            mix(blockColor.rgb, WATER_COLOR * directLightColor * ((eyeBrightSmoothFloat.y * .8 + 48) * 0.004166666666666667), waterAbsorption);

    } else if(isEyeInWater == 2) {
        blockColor = mix(blockColor, vec4(1.0, .1, 0.0, 1.0), clamp(sqrt(linearDepth * far * 0.125), 0.0, 1.0));
    }
    #endif

    #if MC_VERSION >= 11900
        // if((blindness > .01 || darknessFactor > .01) && linearDepth > 0.999) {
        if((blindness > .01 || darknessFactor > .01) && linearDepth > 0.9) {
            blockColor.rgb = vec3(0.0);
        }
    #else
        if(blindness > .01 && linearDepth > 0.999) {
            blockColor.rgb = vec3(0.0);
        }
    #endif

    #if (VOL_LIGHT == 1 && !defined NETHER) || (VOL_LIGHT == 2 && defined SHADOW_CASTING && !defined NETHER)
        #if AA_TYPE > 0
           float dither = shiftedDither17(gl_FragCoord.xy);
        #else
            float dither = rDither(gl_FragCoord.xy);
        #endif
    #endif

    #if VOL_LIGHT == 1 && !defined NETHER
        #if defined THE_END
            float volumetricLight = 0.1;
            if(d > 0.9999) {
                volumetricLight = 0.5;
            }
        #else
            float volumetricLight = ssGodrays(dither);
        #endif

        vec4 centerFarPlanePos = modeli_times_projectioni * (vec4(0.5, 0.5, 1.0, 1.0) * 2.0 - 1.0);
        vec3 centerEyeDirection = normalize(centerFarPlanePos.xyz);

        vec4 farPlaneClipPos = modeli_times_projectioni * (vec4(texcoord, 1.0, 1.0) * 2.0 - 1.0);
        vec3 eyeDirection = normalize(farPlaneClipPos.xyz);

        #if defined THE_END
            // Fixed light source position in sky for intensity calculation
            vec3 auxVector =
                normalize((gbufferModelViewInverse * gbufferModelView * vec4(0.0, 0.89442719, 0.4472136, 0.0)).xyz);
            float volumetricIntensity =
                clamp(dot(centerEyeDirection, auxVector), 0.0, 1.0);

            volumetricIntensity *= clamp(dot(eyeDirection, auxVector), 0.0, 1.0);

            volumetricIntensity *= 0.666;

            blockColor.rgb += (volumetricLightColor * volumetricLight * volumetricIntensity * 2.0);
        #else
            // Light source position for depth based godrays intensity calculation
            vec3 auxVector =
                normalize((gbufferModelViewInverse * vec4(astroLightPos, 0.0)).xyz);
            float volumetricIntensity =
                clamp(dot(centerEyeDirection, auxVector), 0.0, 1.0);
            volumetricIntensity *= dot(eyeDirection, auxVector);
            volumetricIntensity =
                pow(clamp(volumetricIntensity, 0.0, 1.0), volumetricDayMixer) * 0.5 * abs(dayNightMix * 2.0 - 1.0);

            blockColor.rgb =
                mix(blockColor.rgb, volumetricLightColor * volumetricLight, volumetricIntensity * (volumetricLight * 0.5 + 0.5) * (1.0 - rainStrength));
        #endif
    #endif

    #if VOL_LIGHT == 2 && defined SHADOW_CASTING && !defined NETHER
        #if defined COLORED_SHADOW
            vec3 volumetricLight = get_volumetric_color_light(dither, screen_distance, modeli_times_projectioni);
        #else
            float volumetricLight = get_volumetric_light(dither, screen_distance, modeli_times_projectioni);
        #endif

        // Volumetric intensity adjustments

        vec4 farPlaneClipPos = modeli_times_projectioni * (vec4(texcoord, 1.0, 1.0) * 2.0 - 1.0);
        vec3 eyeDirection = normalize(farPlaneClipPos.xyz);

        #if defined THE_END
            // Fixed light source position in sky for volumetrics intensity calculation (The End)
            float volumetricIntensity = dot(eyeDirection, normalize((gbufferModelViewInverse * gbufferModelView * vec4(0.0, 0.89442719, 0.4472136, 0.0)).xyz));
        #else
            // Light source position for volumetrics intensity calculation
            float volumetricIntensity = dot(eyeDirection, normalize((gbufferModelViewInverse * vec4(shadowLightPosition, 0.0)).xyz));
        #endif

        #if defined THE_END
            volumetricIntensity =
                ((squarePow(clamp((volumetricIntensity + .666667) * 0.6, 0.0, 1.0)) * 0.5));
            blockColor.rgb += (volumetricLightColor * volumetricLight * volumetricIntensity * 2.0);
        #else
            volumetricIntensity =
                pow(clamp((volumetricIntensity + 0.5) * 0.666666666666666, 0.0, 1.0), volumetricDayMixer) * 0.6 * abs(dayNightMix * 2.0 - 1.0);

            blockColor.rgb =
                mix(blockColor.rgb, volumetricLightColor * volumetricLight, volumetricIntensity * (volumetricLight * 0.5 + 0.5) * (1.0 - rainStrength));
        #endif
    #endif

    // Dentro de la nieve
    #ifdef BLOOM
        if(isEyeInWater == 3) {
            blockColor.rgb =
                mix(blockColor.rgb, vec3(0.7, 0.8, 1.0) / exposure, clamp(screen_distance, 0.0, 1.0));
        }
    #else
        if(isEyeInWater == 3) {
            blockColor.rgb =
                mix(blockColor.rgb, vec3(0.85, 0.9, 0.6), clamp(screen_distance, 0.0, 1.0));
        }
    #endif

    #ifdef BLOOM
        // Bloom source
        float bloom_luma = smoothstep(0.85, 1.0, luma(blockColor.rgb * exposure)) * 0.5;

        blockColor = clamp(blockColor, vec4(0.0), vec4(vec3(50.0), 1.0));
        /* DRAWBUFFERS:016 */
        gl_FragData[0] = blockColor * bloom_luma;
        gl_FragData[1] = blockColor;
        gl_FragData[2] = vec4(exposure, 0.0, 0.0, 0.0);
    #else
        blockColor = clamp(blockColor, vec4(0.0), vec4(vec3(50.0), 1.0));
        /* DRAWBUFFERS:16 */
        gl_FragData[0] = blockColor;
        gl_FragData[1] = vec4(exposure, 0.0, 0.0, 0.0);
    #endif
}
