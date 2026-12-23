struct ChromaFrame {
    time: f32,
    aspect: f32,
    resolution: vec4<f32>,
    paramSlots: array<vec4<f32>, 4>,
    paramSlotsMore: array<vec4<f32>, 4>,
};
@group(0) @binding(0) var<uniform> frame: ChromaFrame;
@group(0) @binding(1) var chromaSampler: sampler;
@group(0) @binding(2) var chromaArtworkTexture: texture_2d<f32>;
@group(0) @binding(3) var chromaLyricsTexture: texture_2d<f32>;
@group(0) @binding(4) var chromaSoundTexture: texture_2d<f32>;
@group(0) @binding(5) var chromaPreviousTexture: texture_2d<f32>;
@group(0) @binding(6) var chromaTextTexture: texture_2d<f32>;
@group(0) @binding(7) var chromaStateTexture: texture_2d<f32>;

@vertex
fn chromaVertex(@builtin(vertex_index) i: u32) -> @builtin(position) vec4<f32> {
    let p = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    return vec4<f32>(p * 2.0 - 1.0, 0.0, 1.0);
}
@fragment
fn chromaFragment(@builtin(position) p: vec4<f32>) -> @location(0) vec4<f32> {
    let uv = p.xy / frame.resolution.xy;
    return (textureSample(chromaArtworkTexture, chromaSampler, uv)
        + textureSample(chromaLyricsTexture, chromaSampler, uv)
        + textureSample(chromaSoundTexture, chromaSampler, uv)
        + textureSample(chromaPreviousTexture, chromaSampler, uv)
        + textureSample(chromaTextTexture, chromaSampler, uv)
        + textureSample(chromaStateTexture, chromaSampler, uv)) / 6.0
        + frame.paramSlots[0] + frame.paramSlotsMore[3] * frame.time;
}
@fragment
fn chromaStateFragment(@builtin(position) p: vec4<f32>) -> @location(0) vec4<f32> {
    return textureLoad(chromaStateTexture, vec2<i32>(p.xy), 0) + frame.paramSlots[1];
}
