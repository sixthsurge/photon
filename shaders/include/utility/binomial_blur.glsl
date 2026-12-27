#ifndef INCLUDE_UTILITY_BINOMIAL_BLUR
#define INCLUDE_UTILITY_BINOMIAL_BLUR

vec3 binomial_blur_9(
    sampler2D image,
    ivec2 texel,
    ivec2 axis,
    int min_tap,
    int max_tap
) {
    const float weights[5] = float[5](70.0, 56.0, 28.0, 8.0, 1.0);

    if (min_tap == -4 && max_tap == 4) {
        // Linear sampling pairs adjacent taps without changing their weights.
        vec2 pixel_size = 1.0 / vec2(textureSize(image, 0));
        vec2 uv = (vec2(texel) + 0.5) * pixel_size;
        vec2 inner_offset = vec2(axis) * pixel_size * (1.0 + 28.0 / 84.0);
        vec2 outer_offset = vec2(axis) * pixel_size * (3.0 + 1.0 / 9.0);
        vec3 center = texelFetch(image, texel, 0).rgb;
        vec3 inner = textureLod(image, uv - inner_offset, 0).rgb
            + textureLod(image, uv + inner_offset, 0).rgb;
        vec3 outer = textureLod(image, uv - outer_offset, 0).rgb
            + textureLod(image, uv + outer_offset, 0).rgb;
        return (70.0 * center + 84.0 * inner + 9.0 * outer) * (1.0 / 256.0);
    }

    // Tile borders truncate the kernel instead of sampling across tiles.
    vec3 color = vec3(0.0);
    float weight_sum = 0.0;
    for (int tap = min_tap; tap <= max_tap; ++tap) {
        float weight = weights[abs(tap)];
        color += texelFetch(image, texel + tap * axis, 0).rgb * weight;
        weight_sum += weight;
    }

    // A very small tile can have no interior samples after applying padding.
    return weight_sum > 0.0 ? color / weight_sum : texelFetch(image, texel, 0).rgb;
}

#endif
