/*
--------------------------------------------------------------------------------

  Photon Shader by SixthSurge

  program/d4_deferred_shading:
  Shade terrain and entities, draw sky

--------------------------------------------------------------------------------
*/

#include "/include/global.glsl"

layout(location = 0) out vec3 fragment_color;
layout(location = 1) out vec4 colortex3_clear;

/* RENDERTARGETS: 0,3 */

in vec2 uv;

flat in vec3 ambient_color;
flat in vec3 light_color;

#if defined WORLD_OVERWORLD
flat in vec3 sun_color;
flat in vec3 moon_color;

#include "/include/fog/overworld/parameters.glsl"
flat in OverworldFogParameters fog_params;

#if defined SH_SKYLIGHT
flat in mat3 sky_sh_0;
flat in mat3 sky_sh_1;
flat in mat3 sky_sh_2;
flat in vec3 skylight_up;
#endif

flat in float rainbow_amount;
#endif

// ------------
//   Uniforms
// ------------

uniform sampler2D noisetex;

uniform sampler2D colortex0; // skytextured output
uniform sampler2D colortex1; // gbuffer 0
uniform sampler2D colortex2; // gbuffer 1
uniform sampler2D colortex3; // OF damage overlay, armor glint
uniform sampler2D colortex4; // sky map
uniform sampler2D colortex5; // previous frame color
uniform sampler2D colortex6; // ambient lighting data
uniform sampler2D colortex7; // previous frame fog scattering
uniform sampler2D colortex11; // clouds history
uniform sampler2D colortex12; // clouds data
uniform sampler2D colortex14; // ambient lighting history data

#if defined WORLD_OVERWORLD && defined GALAXY
uniform sampler2D colortex13;
#define galaxy_sampler colortex13
#endif

#ifdef CLOUD_SHADOWS
uniform sampler2D colortex8; // cloud shadow map
#endif

uniform sampler3D depthtex0; // atmosphere scattering LUT
uniform sampler2D depthtex1;

#ifdef COLORED_LIGHTS
uniform sampler3D light_sampler_a;
uniform sampler3D light_sampler_b;
#endif

#ifdef BLOCKY_CLOUDS
uniform sampler2D depthtex2; // minecraft cloud texture
#endif

#ifndef WORLD_NETHER
#ifdef SHADOW
uniform sampler2D shadowtex0;
uniform sampler2DShadow shadowtex1;

#ifdef SHADOW_COLOR
uniform sampler2D shadowcolor0;
#endif
#endif
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferPreviousModelView;
uniform mat4 gbufferPreviousProjection;

uniform mat4 shadowModelView;
uniform mat4 shadowModelViewInverse;
uniform mat4 shadowProjection;
uniform mat4 shadowProjectionInverse;

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;

uniform float eyeAltitude;
uniform float near;
uniform float far;

uniform int worldTime;
uniform int moonPhase;
uniform float sunAngle;
uniform float rainStrength;
uniform float wetness;

uniform int frameCounter;
uniform float frameTimeCounter;

uniform int isEyeInWater;
uniform float blindness;
uniform float nightVision;
uniform float darknessFactor;

uniform vec3 light_dir;
uniform vec3 sun_dir;
uniform vec3 moon_dir;
uniform vec3 view_light_dir;

uniform vec2 view_res;
uniform vec2 view_pixel_size;
uniform vec2 taa_offset;

uniform float biome_cave;
uniform float biome_may_rain;
uniform float biome_may_snow;

uniform float time_sunrise;
uniform float time_noon;
uniform float time_sunset;
uniform float time_midnight;

uniform float world_age;
uniform float eye_skylight;

/*
const bool colortex5MipmapEnabled = true;
const bool colortex11MipmapEnabled = true;
*/

// ------------
//   Includes
// ------------

#define ATMOSPHERE_SCATTERING_LUT depthtex0
#define TEMPORAL_REPROJECTION

#ifdef PHOTONICS_IN_USE
#define PHOTONICS_DIFFUSE
#endif

#include "/include/fog/simple_fog.glsl"
#include "/include/lighting/diffuse_lighting.glsl"
#include "/include/lighting/shadows/common.glsl"
#include "/include/lighting/shadows/pcss.glsl"
#include "/include/lighting/shadows/ssrt.glsl"
#include "/include/lighting/specular_lighting.glsl"
#include "/include/misc/lod_mod_support.glsl"
#ifdef DISTANT_HORIZONS
#include "/include/misc/dh_fade.glsl"
#endif
#include "/include/misc/purkinje_shift.glsl"
#include "/include/sky/sky.glsl"
#include "/include/surface/edge_highlight.glsl"
#include "/include/surface/material.glsl"
#include "/include/surface/rain_puddles.glsl"
#include "/include/utility/bicubic.glsl"
#include "/include/utility/color.glsl"
#include "/include/utility/encoding.glsl"
#include "/include/utility/space_conversion.glsl"

#if defined WORLD_OVERWORLD
#include "/include/sky/clouds/sampling.glsl"
#include "/include/sky/rainbow.glsl"
#if defined BLOCKY_CLOUDS
#include "/include/sky/blocky_clouds.glsl"
#endif
#endif

#if defined CLOUD_SHADOWS
#include "/include/lighting/cloud_shadows.glsl"
#endif

vec3 shade_terrain(
    ivec2 texel,
    vec4 gbuffer_data_0,
    vec3 position_view,
    vec3 direction_world,
    float depth,
#ifdef LOD_MOD_ACTIVE
    float depth_lod,
#endif
    bool is_hand,
    bool is_lod,
    vec4 ambient_upscaled,
    out vec2 light_levels
) {
    vec3 position_scene = view_to_scene_space(position_view);
    vec3 position_world = position_scene + cameraPosition;

    // Unpack gbuffer data

    mat4x2 data = mat4x2(
        unpack_unorm_2x8(gbuffer_data_0.x),
        unpack_unorm_2x8(gbuffer_data_0.y),
        unpack_unorm_2x8(gbuffer_data_0.z),
        unpack_unorm_2x8(gbuffer_data_0.w)
    );

    vec3 albedo = vec3(data[0], data[1].x);
    uint material_mask = uint(255.0 * data[1].y);
    vec3 flat_normal = decode_unit_vector(data[2]);
    light_levels = data[3];

    vec4 overlays = is_lod ? vec4(0.0) : texelFetch(colortex3, texel, 0);
    uint overlay_id = uint(255.0 * overlays.a);
    albedo = overlay_id == 0u ? albedo + overlays.rgb
                              : albedo; // enchantment glint
    albedo = overlay_id == 1u && !is_hand
        ? 2.0 * albedo * overlays.rgb
        : albedo; // damage overlay

    // Get material and normal

    Material material = material_from(
        albedo,
        material_mask,
        position_world,
        flat_normal,
        light_levels
    );

    vec3 normal = flat_normal;
    bool parallax_shadow = false;

#ifdef LOD_MOD_ACTIVE
    if (!is_lod) {
#endif

#if defined NORMAL_MAPPING || defined SPECULAR_MAPPING
        vec4 gbuffer_data_1 = texelFetch(colortex2, texel, 0);
#endif

#ifdef NORMAL_MAPPING
        normal = decode_unit_vector(gbuffer_data_1.xy);
#endif

#ifdef SPECULAR_MAPPING
        vec4 specular_map = vec4(
            unpack_unorm_2x8(gbuffer_data_1.z),
            unpack_unorm_2x8(gbuffer_data_1.w)
        );
        decode_specular_map(specular_map, material, parallax_shadow);
#elif defined NORMAL_MAPPING
    parallax_shadow = gbuffer_data_1.z >= 0.5;
#endif

#ifdef LOD_MOD_ACTIVE
    }
#endif

    // Rain puddles

#if defined WORLD_OVERWORLD && defined RAIN_PUDDLES
    if (wetness > eps && biome_may_rain > eps) {
        bool puddle = get_rain_puddles(
            position_world,
            flat_normal,
            light_levels,
            material.porosity,
            material_mask,
            normal,
            material.albedo,
            material.f0,
            material.roughness,
            material.ssr_multiplier
        );
    }
#endif

    float ao = ambient_upscaled.x;
    float ambient_sss = ambient_upscaled.y;
    vec3 bent_normal;
    bent_normal.xy = ambient_upscaled.zw * 2.0 - 1.0;
    bent_normal.z
        = sqrt(clamp01(1.0 - dot(bent_normal.xy, bent_normal.xy)));
    bent_normal = mat3(gbufferModelViewInverse) * bent_normal;

    // Sense check bent normal
    if (dot(bent_normal, normal) < eps) {
        bent_normal = normal;
    }

    // No AO/bent normal on hand
    if (is_hand) {
        ao = 1.0;
        bent_normal = normal;
    }

    // Calculate lighting dot products

    float NoL = dot(normal, light_dir);
    float NoV = clamp01(dot(normal, -direction_world));
    float LoV = dot(light_dir, -direction_world);
    float halfway_norm = inversesqrt(2.0 * LoV + 2.0);
    float NoH = (NoL + NoV) * halfway_norm;
    float LoH = LoV * halfway_norm + halfway_norm;

    // Cloud shadows

#if defined WORLD_OVERWORLD && defined CLOUD_SHADOWS
    float cloud_shadows = get_cloud_shadows(colortex8, position_scene);
#else
    const float cloud_shadows = 1.0;
#endif

    // Shadows

#if defined WORLD_OVERWORLD || defined WORLD_END
    vec3 shadows = vec3(0.0);
    float shadow_distance_fade = 1.0;
    float sss_depth = 0.0;

    if (NoL > 1e-3 || material.sss_amount > 1e-3) {
        // Calculate near shadows
        vec3 shadow_near = vec3(0.0);
        float shadow_distant = 0.0;
        float sss_depth_near = 0.0;
        float sss_depth_distant = 0.0;

#ifdef SHADOW
        shadow_near = get_filtered_shadows(
            position_scene,
            flat_normal,
            light_levels.y,
            cloud_shadows,
            material.sss_amount,
            shadow_distance_fade,
            sss_depth_near
        );
#endif

        // Calculate distant shadows
        if (shadow_distance_fade >= eps) {
#ifdef SHADOW_SSRT
            shadow_distant = get_screen_space_shadows(
                uv,
                position_view,
                depth,
#ifdef LOD_MOD_ACTIVE
                depth_lod,
#endif
                light_levels.y,
                material.sss_amount > eps,
                sss_depth_distant
            );
#else
            shadow_distant = get_lightmap_shadows(light_levels.y);
#endif
        }

        shadows = mix(
            shadow_near,
            vec3(shadow_distant),
            clamp01(shadow_distance_fade)
        );

        sss_depth = mix(
            sss_depth_near,
            sss_depth_distant,
            clamp01(shadow_distance_fade)
        );

        // Apply parallax shadow
#if defined POM && defined POM_SHADOW \
&& (defined SPECULAR_MAPPING || defined NORMAL_MAPPING)
        shadows *= float(!parallax_shadow);
#endif
    }
#else
    const vec3 shadows = vec3(1.0);
    const float shadow_distance_fade = 1.0;
    const float sss_depth = 0.0;
#endif

    // Diffuse lighting

    vec3 color = get_diffuse_lighting(
        material,
        position_scene,
        normal,
        flat_normal,
        bent_normal,
        shadows,
        light_levels,
        ao,
        ambient_sss,
        sss_depth,
#ifdef CLOUD_SHADOWS
        cloud_shadows,
#endif
#ifdef SHADOW_SSRT
        0.0,
#else
        shadow_distance_fade,
#endif
#ifdef PHOTONICS_DIFFUSE
        is_lod,
#endif
        NoL,
        NoV,
        NoH,
        LoV
    );

    // Specular highlight

#if defined WORLD_OVERWORLD || defined WORLD_END
    color
        += get_specular_highlight(material, NoL, NoV, NoH, LoV, LoH)
        * light_color * shadows * cloud_shadows * ao;
#endif

    // Specular reflections

#if defined ENVIRONMENT_REFLECTIONS || defined SKY_REFLECTIONS
    if (material.ssr_multiplier > eps) {
        mat3 tbn = get_tbn_matrix(normal);

        color += get_specular_reflections(
            material,
            tbn,
            vec3(uv, depth),
            position_view,
            position_world,
            normal,
            flat_normal,
            direction_world,
            direction_world * tbn,
            light_levels.y,
            false
        );
    }
#endif
    // Edge highlight

#ifdef EDGE_HIGHLIGHT
    color *= 1.0
        + 0.5
            * get_edge_highlight(
                position_scene,
                flat_normal,
                depth,
                material_mask
            );
#endif

    return color;
}

void main() {
    colortex3_clear = vec4(0.0);

    ivec2 texel = ivec2(gl_FragCoord.xy);

    // Sample textures

    float depth = texelFetch(combined_depth_tex, texel, 0).x;

    // Check for LoD terrain

#ifdef LOD_MOD_ACTIVE
    float depth_mc = texelFetch(depthtex1, texel, 0).x;
    float depth_lod = texelFetch(lod_depth_tex_shading, texel, 0).x;
    bool is_lod = is_lod_terrain(depth_mc, depth_lod);
#else
    const bool is_lod = false;
#define depth_mc depth
#endif

#ifndef DISTANT_HORIZONS
    vec4 gbuffer_data_0 = texelFetch(colortex1, texel, 0);
#endif

    // Space conversions

    bool is_hand;
    fix_hand_depth(depth_mc, is_hand);

    vec3 position_view = screen_to_view_space(
        combined_projection_matrix_inverse,
        vec3(uv, depth),
        true
    );
    vec3 position_scene = view_to_scene_space(position_view);
    vec3 direction_world
        = normalize(position_scene - gbufferModelViewInverse[3].xyz);

#if defined WORLD_OVERWORLD
    // Atmosphere

    vec3 atmosphere = atmosphere_scattering(
        direction_world,
        sun_color,
        sun_dir,
        moon_color,
        moon_dir,
        /* use_klein_nishina_phase */ depth == 1.0
    );

    // Read clouds/aurora/crepuscular rays

    float clouds_apparent_distance;
    vec4 clouds_and_aurora
        = read_clouds_and_aurora(uv, clouds_apparent_distance);

    // Blocky clouds

#ifdef BLOCKY_CLOUDS
    vec3 world_start_pos = gbufferModelViewInverse[3].xyz + cameraPosition;
    vec3 world_end_pos = position_scene + cameraPosition;

    float dither = texelFetch(noisetex, texel & 511, 0).b;
    dither = r1(frameCounter, dither);

    vec4 blocky_clouds = raymarch_blocky_clouds(
        world_start_pos,
        world_end_pos,
        depth == 1.0,
        blocky_clouds_altitude_l0,
        dither
    );

#ifdef BLOCKY_CLOUDS_LAYER_2
    float visibility = pow4(blocky_clouds.a);
    vec4 blocky_clouds_l2 = raymarch_blocky_clouds(
        world_start_pos,
        world_end_pos,
        depth == 1.0,
        blocky_clouds_altitude_l1,
        dither
    );
    blocky_clouds.rgb += blocky_clouds_l2.xyz * visibility;
    blocky_clouds.a *= mix(1.0, blocky_clouds_l2.a, visibility);
#endif

    float new_alpha = sqr(sqr(blocky_clouds.a));
    blocky_clouds.rgb
        += atmosphere * (1.0 - new_alpha) * (blocky_clouds.a - new_alpha);
    blocky_clouds.a = new_alpha;
#endif
#endif

    if (depth == 1.0) { // Sky
#if defined WORLD_OVERWORLD
        fragment_color = draw_sky(
            direction_world,
            atmosphere,
            clouds_and_aurora,
            clouds_apparent_distance
        );
#else
        fragment_color = draw_sky(direction_world);
#endif

        // Apply blocky clouds
#if defined WORLD_OVERWORLD && defined BLOCKY_CLOUDS
        fragment_color = fragment_color * blocky_clouds.w + blocky_clouds.xyz;
#endif

        // Apply common fog
        vec4 fog = common_fog(far, true);
        fragment_color = mix(fog.rgb, fragment_color.rgb, fog.a);

        // Apply purkinje shift
        fragment_color = purkinje_shift(fragment_color, vec2(0.0, 1.0));
    } else { // Terrain
        // Sample ambient occlusion a while before using it (latency hiding)

        vec2 half_res_pos = gl_FragCoord.xy * (0.5 / taau_render_scale) - 0.5;

        ivec2 i = ivec2(half_res_pos);
        vec2 f = fract(half_res_pos);

        ivec2 p10 = i + ivec2(1, 0);
        ivec2 p01 = i + ivec2(0, 1);
        ivec2 p11 = i + ivec2(1, 1);

        vec4 ambient_00 = texelFetch(colortex6, i, 0);
        vec4 ambient_10 = texelFetch(colortex6, p10, 0);
        vec4 ambient_01 = texelFetch(colortex6, p01, 0);
        vec4 ambient_11 = texelFetch(colortex6, p11, 0);
        float ambient_depth_00 = texelFetch(colortex14, i, 0).x;
        float ambient_depth_10 = texelFetch(colortex14, p10, 0).x;
        float ambient_depth_01 = texelFetch(colortex14, p01, 0).x;
        float ambient_depth_11 = texelFetch(colortex14, p11, 0).x;

        // Upscale ambient occlusion

        float lin_z = screen_to_view_space_depth(
            combined_projection_matrix_inverse,
            depth
        );

#define depth_weight(reversed_depth) \
    exp2( \
        -10.0 \
        * abs( \
            screen_to_view_space_depth( \
                combined_projection_matrix_inverse, \
                1.0 - reversed_depth \
            ) \
            - lin_z \
        ) \
    )
        float w00 = depth_weight(ambient_depth_00) * (1.0 - f.x) * (1.0 - f.y);
        float w10 = depth_weight(ambient_depth_10) * (f.x - f.x * f.y);
        float w01 = depth_weight(ambient_depth_01) * (f.y - f.x * f.y);
        float w11 = depth_weight(ambient_depth_11) * (f.x * f.y);
#undef depth_weight

        vec4 ambient_upscaled;
        float weight_sum = w00 + w10 + w01 + w11;

        if (abs(weight_sum) > eps) {
            ambient_upscaled = ambient_00 * w00 + ambient_10 * w10
                + ambient_01 * w01 + ambient_11 * w11;

            ambient_upscaled *= rcp(weight_sum);
        } else {
            ambient_upscaled = ambient_00;
        }

        vec2 light_levels;
#ifdef DISTANT_HORIZONS
        vec3 lod_position_view = position_view;
        float lod_weight = 0.0;
        if (!is_lod && !is_hand && depth_lod < 1.0) {
            // Use scene space for horizontal distance, independent of camera pitch.
            float distance = length((position_scene - gbufferModelViewInverse[3].xyz).xz);
            lod_weight = dh_opaque_takeover(distance, far, dhNearPlane);
            if (lod_weight > 0.0) {
                lod_position_view = screen_to_view_space(
                    dhProjectionInverse, vec3(uv, depth_lod), true
                );
                float depth_gap = length(lod_position_view) - length(position_view);
                // A much deeper LOD can be a valley or cave behind solid terrain.
                lod_weight *= 1.0 - smoothstep(4.0, 12.0, depth_gap);
                lod_weight *= 1.0 - smoothstep(8.0, 24.0, -depth_gap);
            }
        }

        // Preserve the selected scene depth for fog, transparency and later passes.
        // Shade both surfaces only where each contributes to the final color.
        fragment_color = vec3(0.0);
        light_levels = vec2(0.0);
        for (int layer = 0; layer < 2; ++layer) {
            float weight = layer == 0 ? 1.0 - lod_weight : lod_weight;
            if (weight <= 0.0) {
                continue;
            }
            bool use_lod = is_lod || layer == 1;
            vec3 layer_pos = layer == 0 ? position_view : lod_position_view;
            float layer_depth = layer == 0 ? depth : view_to_screen_space_depth(
                combined_projection_matrix, -layer_pos.z
            );
            vec4 data = use_lod ? texelFetch(colortex16, texel, 0)
                                : texelFetch(colortex1, texel, 0);
            vec2 layer_light_levels;
            fragment_color += weight * shade_terrain(
                texel, data, layer_pos, direction_world, layer_depth,
                depth_lod, is_hand, use_lod, ambient_upscaled, layer_light_levels
            );
            light_levels += weight * layer_light_levels;
        }
#else
        fragment_color = shade_terrain(
            texel, gbuffer_data_0, position_view, direction_world, depth,
#ifdef VOXY
            depth_lod,
#endif
            is_hand, is_lod, ambient_upscaled, light_levels
        );
#endif

        // Apply fog

        float view_distance = length(position_view);

#ifdef BORDER_FOG
#if defined WORLD_OVERWORLD
        vec3 horizon_dir = normalize(
            vec3(direction_world.xz, min(direction_world.y, -0.1)).xzy
        );
        vec3 horizon_color = texture(colortex4, project_sky(horizon_dir)).rgb;

        float horizon_factor
            = linear_step(0.1, 1.0, exp(-75.0 * sqr(sun_dir.y + 0.0496)));
        horizon_factor = clamp01(horizon_factor + step(0.01, rainStrength));
        horizon_factor = max(
            horizon_factor,
            dampen(linear_step(0.15, 0.05, direction_world.y))
        );

        vec3 border_fog_color
            = mix(atmosphere, horizon_color, sqr(horizon_factor))
            * (1.0 - biome_cave);
#else
        vec3 border_fog_color
            = texture(colortex4, project_sky(direction_world)).rgb;
#endif

        float border_fog = border_fog(position_scene, direction_world);
        fragment_color = mix(border_fog_color, fragment_color, border_fog);
#endif

        vec4 fog = common_fog(view_distance, false);
        fragment_color = fragment_color * fog.a + fog.rgb;

#if defined WORLD_OVERWORLD
        // Apply clouds in front of terrain

#ifdef BLOCKY_CLOUDS
        fragment_color = fragment_color * blocky_clouds.w + blocky_clouds.xyz;
#else
        if (sqr(clouds_apparent_distance) < length_squared(position_view)) {
            fragment_color
                = fragment_color * clouds_and_aurora.w + clouds_and_aurora.xyz;
        }
#endif

        // Apply rainbows in front of terrain

#ifdef RAINBOWS
        fragment_color = draw_rainbows(
            fragment_color,
            direction_world,
            min(view_distance,
                mix(clouds_apparent_distance,
                    1e6,
                    linear_step(1.0, 0.95, clouds_and_aurora.w)))
        );
#endif
#endif

        // Apply purkinje shift

        fragment_color = purkinje_shift(fragment_color, light_levels);
    }
}
