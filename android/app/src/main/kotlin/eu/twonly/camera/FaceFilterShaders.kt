package eu.twonly.camera

/**
 * OpenGL ES 3 twins of the shaders in `FaceFilterRenderer.swift`; keep them the
 * same. Textures are upright with their first row at the bottom, so positions
 * in the picture, which count from the top, are flipped when sampling.
 */
internal object FaceFilterShaders {
    /** One triangle that covers everything. */
    const val SCREEN_VERTEX = """#version 300 es
out vec2 uv;
void main() {
  uv = vec2(gl_VertexID == 1 ? 2.0 : 0.0, gl_VertexID == 2 ? 2.0 : 0.0);
  gl_Position = vec4(uv * 2.0 - 1.0, 0.0, 1.0);
}
"""

    const val CAMERA_FRAGMENT = """#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
precision highp float;
uniform samplerExternalOES source;
uniform mat4 transform;
in vec2 uv;
out vec4 result;
void main() {
  result = vec4(texture(source, (transform * vec4(uv, 0.0, 1.0)).xy).rgb, 1.0);
}
"""

    const val COPY_FRAGMENT = """#version 300 es
precision highp float;
uniform sampler2D source;
in vec2 uv;
out vec4 result;
void main() {
  result = vec4(textureLod(source, uv, 0.0).rgb, 1.0);
}
"""

    /** Its first row is the crop's top, the order glReadPixels returns. */
    const val CROP_FRAGMENT = """#version 300 es
precision highp float;
uniform sampler2D source;
uniform float m[6];
uniform float pixel;
in vec2 uv;
out vec4 result;
void main() {
  vec3 sum = vec3(0.0);
  for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
    vec2 p = uv + (vec2(float(x), float(y)) - 1.5) * 0.25 * pixel;
    vec2 at = vec2(m[0] * p.x + m[1] * p.y + m[2], m[3] * p.x + m[4] * p.y + m[5]);
    if (all(greaterThanEqual(at, vec2(0.0))) && all(lessThanEqual(at, vec2(1.0)))) {
      sum += textureLod(source, vec2(at.x, 1.0 - at.y), 0.0).rgb;
    }
  }
  result = vec4(sum / 16.0, 1.0);
}
"""

    const val PHOTO_FRAGMENT = """#version 300 es
precision highp float;
uniform sampler2D source;
uniform float f[136];
uniform float aspect;
in vec2 uv;
out vec4 result;

vec2 warp(vec2 p) {
  for (int i = 0; i < 8; i++) {
    int w = 24 + i * 8;
    if (f[w + 7] == 0.0) break;
    vec2 center = vec2(f[w], f[w + 1]);
    vec2 radius = vec2(f[w + 4], f[w + 5]);
    float c = f[w + 2], s = f[w + 3], amount = f[w + 6];
    vec2 d = p - center;
    vec2 q = vec2(d.x * c + d.y * s, d.y * c - d.x * s);
    q /= radius;
    float r = length(q);
    if (r >= 1.0) continue;
    q *= 1.0 - amount * (1.0 - r * r) * (1.0 - r * r);
    q *= radius;
    p = center + vec2(q.x * c - q.y * s, q.x * s + q.y * c);
  }
  return p;
}

void main() {
  // Counted from the top.
  vec2 here = vec2(uv.x * aspect, 1.0 - uv.y);
  vec2 p = warp(here);
  // Beyond the picture's edge it is mirrored.
  vec2 from = 1.0 - abs(1.0 - abs(vec2(p.x / aspect, p.y)));
  vec3 color = textureLod(source, vec2(from.x, 1.0 - from.y), 0.0).rgb;
  for (int i = 0; i < 8; i++) {
    int s = 88 + i * 6;
    if (f[s + 4] <= 0.0) break;
    vec2 d = here - vec2(f[s], f[s + 1]);
    float c = cos(f[s + 5]), n = sin(f[s + 5]);
    vec2 q = vec2(d.x * c + d.y * n, d.y * c - d.x * n) / vec2(f[s + 2], f[s + 3]);
    color *= 1.0 - f[s + 4] * exp(-2.2 * dot(q, q));
  }
  result = vec4(color, 1.0);
}
"""

    private const val TO_CLIP = """
vec4 toClip(vec2 uv, float z) {
  // OpenGL's depth runs from -1 to 1, Metal's from 0 to 1.
  return vec4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, clamp(-z, -0.998, 0.998), 1.0);
}
"""

    const val OCCLUDER_VERTEX = """#version 300 es
layout(location = 0) in vec3 position;
$TO_CLIP
void main() {
  gl_Position = toClip(position.xy, position.z);
}
"""

    const val OCCLUDER_FRAGMENT = """#version 300 es
precision mediump float;
out vec4 result;
void main() {
  result = vec4(0.0);
}
"""

    const val SOLID_VERTEX = """#version 300 es
layout(location = 0) in vec3 position;
layout(location = 1) in vec3 normalIn;
layout(location = 2) in vec3 colorIn;
layout(location = 3) in vec3 placeIn;
layout(location = 4) in vec2 surface;
uniform float furLength;
uniform float aspect;
out vec3 normal;
out vec3 color;
out vec2 place;
out float gloss;
out float fur;
out float shell;
$TO_CLIP
void main() {
  float t = float(gl_InstanceID) / 13.0;
  normal = normalize(normalIn);
  vec3 off = normal * t + vec3(0.0, -0.55, 0.0) * t * t;
  off *= furLength * surface.y;
  vec3 p = position + vec3(off.x / aspect, -off.y, off.z);
  gl_Position = toClip(p.xy, p.z);
  // Bare parts are drawn once.
  if (gl_InstanceID > 0 && surface.y < 0.01) gl_Position = vec4(0.0, 0.0, -2.0, 1.0);
  color = colorIn;
  place = placeIn.xy;
  gloss = surface.x;
  fur = surface.y;
  shell = t;
}
"""

    const val SOLID_FRAGMENT = """#version 300 es
precision highp float;
uniform vec3 light;
uniform vec3 lightDirection;
in vec3 normal;
in vec3 color;
in vec2 place;
in float gloss;
in float fur;
in float shell;
out vec4 result;

float hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

void main() {
  float alpha = 1.0;
  vec3 base = color;
  vec2 cell = place * vec2(2.0, 2.6);
  float strand = hash(floor(cell));
  // Thin hair: the skin shows through, darker where more of it grows.
  float thin = max(-gloss - 1.0, 0.0);
  // Hair too small for the picture becomes an even tone and does not flicker.
  vec2 blur = fwidth(cell);
  float detail = 1.0 - smoothstep(0.7, 1.6, max(blur.x, blur.y));
  if (fur > 0.01) {
    if (shell > 0.0) {
      vec2 c = fract(cell) - 0.5;
      float room = (0.35 + 0.65 * strand) - shell;
      if (room <= 0.0) discard;
      alpha = clamp((0.62 * sqrt(room) + 0.12 - length(c)) * 5.0, 0.0, 1.0);
      if (gloss < 0.0) {
        if (hash(floor(cell) + 31.0) > thin * 1.2) discard;
        c += (vec2(hash(floor(cell) + 5.0), hash(floor(cell) + 9.0)) - 0.5) * 0.5;
        float wide = mix(0.26, 0.6, thin * thin);
        alpha = clamp((wide * sqrt(room) + 0.06 - length(c)) * 5.0, 0.0, 0.7) * detail;
      }
      if (alpha < 0.05) discard;
    } else if (gloss < 0.0) {
      alpha = thin * thin * 0.72 + (1.0 - detail) * thin * 0.2;
    }
    float tone = mix(0.42, 1.12, shell) * (0.82 + 0.36 * hash(floor(cell) + 17.0));
    base *= mix(1.0, tone, clamp(fur * 1.4, 0.0, 1.0));
  }
  vec3 n = normalize(normal);
  if (n.z < 0.0) n.z = -n.z * 0.3;
  n = normalize(n);
  vec3 toLight = normalize(lightDirection);
  float wrap = clamp((dot(n, toLight) + 0.35) / 1.35, 0.0, 1.0);
  float sky = 0.5 + 0.5 * n.y;
  vec3 lit = base * (0.30 + 0.16 * sky + 0.80 * wrap);
  vec3 halfway = normalize(toLight + vec3(0.0, 0.0, 1.0));
  float facing = clamp(dot(n, halfway), 0.0, 1.0);
  float sharp = pow(facing, 70.0) * 0.75;
  float broad = pow(facing, 9.0) * 0.16;
  float rim = pow(1.0 - clamp(n.z, 0.0, 1.0), 3.0) * 0.16;
  lit += max(gloss, 0.0) * (sharp + broad + rim * sky);
  lit += fur * rim * 0.35 * base;
  result = vec4(lit * light, alpha);
}
"""

    /** A face on another head: the solid's vertices with the camera's picture. */
    const val PICTURE_VERTEX = """#version 300 es
layout(location = 0) in vec3 position;
layout(location = 1) in vec3 liftIn;
layout(location = 2) in vec3 colorIn;
layout(location = 3) in vec3 placeIn;
layout(location = 4) in vec2 surface;
out vec3 contrast;
out vec3 lift;
out vec2 place;
out float skin;
out float opacity;
$TO_CLIP
void main() {
  gl_Position = toClip(position.xy, position.z);
  contrast = colorIn;
  lift = liftIn;
  skin = surface.x;
  place = placeIn.xy;
  opacity = surface.y;
}
"""

    const val PICTURE_FRAGMENT = """#version 300 es
precision highp float;
uniform sampler2D source;
in vec3 contrast;
in vec3 lift;
in vec2 place;
in float skin;
in float opacity;
out vec4 result;
void main() {
  vec3 color = textureLod(source, vec2(place.x, 1.0 - place.y), 0.0).rgb;
  // Eyes, brows and beards stay dark.
  float bright = smoothstep(0.1, 0.9, dot(color, vec3(0.333)) / max(skin, 0.02));
  color = color * contrast + lift * bright;
  result = vec4(color, smoothstep(0.0, 1.0, opacity));
}
"""

    const val PAINT_VERTEX = """#version 300 es
layout(location = 0) in vec3 position;
layout(location = 1) in vec3 kindIn;
layout(location = 2) in vec3 colorIn;
layout(location = 3) in vec3 placeIn;
layout(location = 4) in vec2 surface;
out vec3 kind;
out vec3 color;
out vec2 place;
out vec2 uv;
out float skin;
out float opacity;
$TO_CLIP
void main() {
  gl_Position = toClip(position.xy, position.z);
  kind = kindIn;
  color = colorIn;
  place = placeIn.xy;
  uv = position.xy;
  skin = surface.x;
  opacity = surface.y;
}
"""

    const val PAINT_FRAGMENT = """#version 300 es
precision highp float;
uniform sampler2D source;
in vec3 kind;
in vec3 color;
in vec2 place;
in vec2 uv;
in float skin;
in float opacity;
out vec4 result;

float hash(vec2 p) {
  vec3 q = fract(p.xyx * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

void main() {
  vec3 below = textureLod(source, vec2(uv.x, 1.0 - uv.y), 0.0).rgb;
  // The skin's own light and shadow stay on the paint.
  float shade = clamp(dot(below, vec3(0.3333)) / max(skin, 0.02), 0.0, 1.6);
  vec3 painted = mix(color * mix(1.0, shade, 0.85), below * color, min(kind.x, 1.0));
  float alpha = smoothstep(0.0, 1.0, opacity);
  if (kind.y > 0.01) {
    vec2 cell = place * 7.0;
    float grain = hash(floor(cell) + 61.0);
    vec2 middle = fract(cell) - 0.25 - 0.5 * vec2(hash(floor(cell) + 3.0), hash(floor(cell) + 7.0));
    float size = 0.10 + 0.16 * hash(floor(cell) + 13.0);
    float twinkle = 0.25 + 0.75 * pow(0.5 + 0.5 * sin(grain * 90.0 + kind.z * 6.0), 3.0);
    float dotted = (1.0 - smoothstep(size * 0.4, size, length(middle))) * step(0.62, grain);
    float sparkle = dotted * twinkle * kind.y * 0.8;
    if (kind.x > 1.5) {
      // Glitter only: what lies below stays.
      painted = vec3(1.0, 0.95, 0.86);
      alpha *= min(sparkle, 1.0);
    } else {
      painted += vec3(1.0, 0.93, 0.80) * sparkle;
    }
  }
  result = vec4(painted, alpha);
}
"""
}
