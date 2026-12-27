/*
--------------------------------------------------------------------------------

  Photon Shader by SixthSurge

  program/dh_terrain:
  Distant Horizons terrain

--------------------------------------------------------------------------------
*/

#include "/include/global.glsl"

layout(
    location = 0
) out vec4 gbuffer_data_0; // albedo, block ID, flat normal, light levels

/* RENDERTARGETS: 16 */

in vec2 light_levels;
in vec3 scene_pos;
in vec3 normal;
in vec3 color;

flat in uint material_mask;

uniform vec2 view_pixel_size;
uniform int frameCounter;

#include "/include/misc/dh_fade.glsl"
#include "/include/utility/encoding.glsl"

// ------------
//   Uniforms
// ------------

uniform sampler2D noisetex;

uniform vec3 cameraPosition;
uniform float far;
uniform float dhNearPlane;
uniform mat4 gbufferModelViewInverse;

#ifdef NOISE_ON_DH_TERRAIN
mat3 get_tbn_matrix(vec3 normal) {
    vec3 tangent = abs(normal.y) > 0.999
        ? vec3(1.0, 0.0, 0.0)
        : normalize(cross(vec3(0.0, 1.0, 0.0), normal));
    vec3 bitangent = normalize(cross(tangent, normal));
    return mat3(tangent, bitangent, normal);
}
#endif

void main() {
    // Clip to TAAU viewport

#if defined TAA && defined TAAU
    vec2 coord = gl_FragCoord.xy * view_pixel_size * rcp(taau_render_scale);
    if (clamp01(coord) != coord) {
        discard;
    }
#endif

    // Make the opaque LOD available by the start of the color fade.
    float overlap_end = max(0.0, dh_opaque_fade_end(far, dhNearPlane)
        - DH_OVERDRAW_FADE_LENGTH);
    float overlap_start = max(0.0, overlap_end - DH_OVERDRAW_FADE_LENGTH);
    vec2 camera_relative_xz = scene_pos.xz - gbufferModelViewInverse[3].xz;
    float distance_squared = dot(camera_relative_xz, camera_relative_xz);
    if (distance_squared < sqr(overlap_end)) {
        if (distance_squared <= sqr(overlap_start)) {
            discard;
        }
        float coverage = smoothstep(
            overlap_start, overlap_end, sqrt(distance_squared)
        );
        if (dh_fade_dither(gl_FragCoord.xy, frameCounter) < 1.0 - coverage) {
            discard;
        }
    }

    vec3 adjusted_color = color;
#ifdef DISTANT_HORIZONS_TEXTURES
    if (dh_hasTexture()) {
        vec4 tile = dh_sampleTexture();
        adjusted_color = mix(color, clamp01(color * tile.rgb * 2.0), tile.a);
    }
#endif

#ifdef NOISE_ON_DH_TERRAIN
#ifdef DISTANT_HORIZONS_TEXTURES
    else
#endif
    {
        mat3 tbn = get_tbn_matrix(normal);
        vec3 world_pos = scene_pos + cameraPosition;
        vec2 noise_pos = (world_pos * tbn).xy;
        float noise = texture(noisetex, noise_pos * 0.2).x;
        adjusted_color = clamp01(color * (noise * 0.25 + 0.85));
    }
#endif

    gbuffer_data_0.x = pack_unorm_2x8(adjusted_color.rg);
    gbuffer_data_0.y = pack_unorm_2x8(
        adjusted_color.b,
        clamp01(float(material_mask) * rcp(255.0))
    );
    gbuffer_data_0.z = pack_unorm_2x8(encode_unit_vector(normal));
    gbuffer_data_0.w = pack_unorm_2x8(light_levels);
}
