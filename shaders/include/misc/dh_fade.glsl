#ifndef INCLUDE_MISC_DH_FADE
#define INCLUDE_MISC_DH_FADE

#include "/include/utility/dithering.glsl"

// Finish the vanilla fade a chunk before the nominal render boundary, where
// the loaded chunk edge moves as the player crosses a chunk.
float dh_water_takeover(vec3 scene_pos, float render_distance) {
    float end = max(0.0, render_distance - DH_OVERDRAW_DISTANCE);
    float start = max(0.0, end - DH_OVERDRAW_FADE_LENGTH);
    float distance_squared = dot(scene_pos.xz, scene_pos.xz);
    if (start == end || distance_squared <= start * start) {
        return 0.0;
    }
    if (distance_squared >= end * end) {
        return 1.0;
    }
    return smoothstep(start, end, sqrt(distance_squared));
}

// DH's vanilla renderer finishes the fade at 1.9 * (near clip + 16).
// Iris lets DH render much closer. Keep the detailed terrain through most
// of the vanilla range while still reaching full LOD before the chunk edge.
float dh_opaque_fade_end(float render_distance, float lod_near) {
    float end = max(0.0, render_distance - DH_OVERDRAW_DISTANCE);
    return min(end, max(0.75 * render_distance, 1.9 * (lod_near + 16.0)));
}

float dh_opaque_takeover(float distance, float render_distance, float lod_near) {
    float end = dh_opaque_fade_end(render_distance, lod_near);
    float start = max(0.0, end - DH_OVERDRAW_FADE_LENGTH);
    return start < end ? smoothstep(start, end, distance) : 0.0;
}

float dh_water_overlap(vec3 scene_pos, float render_distance) {
    // Make DH fully available throughout the vanilla fade band.
    float end = max(0.0, render_distance - DH_OVERDRAW_DISTANCE
        - DH_OVERDRAW_FADE_LENGTH);
    float start = max(0.0, end - DH_OVERDRAW_FADE_LENGTH);
    float distance_squared = dot(scene_pos.xz, scene_pos.xz);
    if (distance_squared >= end * end) {
        return 1.0;
    }
    if (distance_squared <= start * start) {
        return 0.0;
    }
    return smoothstep(start, end, sqrt(distance_squared));
}

// Combine the distance fade with the incoming chunk's opacity.
float dh_water_replacement(float takeover, float chunk_opacity) {
    return mix(1.0, takeover, chunk_opacity);
}

// Store the water fade in the six low bits of refraction X. Zero means
// no matching DH water. Values 1-63 encode a blend weight of 0-1.
const uint dh_water_fade_mask = 63u;

float dh_fade_dither(vec2 pixel, int frame) {
#ifdef TAA
    return interleaved_gradient_noise(pixel, frame);
#else
    return interleaved_gradient_noise(pixel);
#endif
}

bool dh_water_overdraw_discard(
    vec3 scene_pos,
    float render_distance,
    vec2 pixel,
    int frame
) {
    float coverage = dh_water_overlap(scene_pos, render_distance);
    // Retain high thresholds, which are the first pixels vanilla gives up.
    return coverage <= 0.0 || (coverage < 1.0
        && dh_fade_dither(pixel, frame) < 1.0 - coverage);
}

#endif
