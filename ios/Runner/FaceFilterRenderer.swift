import CoreVideo
import Foundation
import Metal
import simd

// Implemented in rust/src/services/face_filter/ffi.rs.
@_silgen_name("twonly_face_filter_output_capacity")
private func faceFilterOutputCapacity() -> Int32
@_silgen_name("twonly_face_filter_create")
private func faceFilterCreate() -> OpaquePointer?
@_silgen_name("twonly_face_filter_destroy")
private func faceFilterDestroy(_ filter: OpaquePointer)
@_silgen_name("twonly_face_filter_spent")
private func faceFilterSpent(_ filter: OpaquePointer, _ seconds: Double)
@_silgen_name("twonly_face_filter_next_crop")
private func faceFilterNextCrop(
  _ filter: OpaquePointer, _ aspect: Float, _ time: Double, _ matrix: UnsafeMutablePointer<Float>
) -> Int32
@_silgen_name("twonly_face_filter_process")
private func faceFilterProcess(
  _ filter: OpaquePointer, _ rgba: UnsafePointer<UInt8>?, _ length: Int, _ id: Int32,
  _ time: Double, _ output: UnsafeMutablePointer<Float>
) -> Int32

/// Draws a face filter onto camera frames with Metal.
///
/// What to draw is decided in Rust, which also finds the face; see
/// `rust/src/services/face_filter/output.rs` for the layout of the numbers.
/// `FaceFilterRenderer.kt` is the same renderer for Android. Used by one
/// thread at a time.
final class FaceFilterRenderer {
  private static let header = 136
  /// Where the numbers of the people start, and how many each has.
  private static let people = 4
  private static let person = 10
  private static let framesInFlight = 3
  private static let samples = 4
  private static let furShells = 14

  private let device: MTLDevice
  private let queue: MTLCommandQueue
  private let cropPipeline: MTLRenderPipelineState
  private let photoPipeline: MTLRenderPipelineState
  private let occluderPipeline: MTLRenderPipelineState
  private let solidPipeline: MTLRenderPipelineState
  private let seeThroughPipeline: MTLRenderPipelineState
  private let picturePipeline: MTLRenderPipelineState
  private let paintPipeline: MTLRenderPipelineState
  private let depthOff: MTLDepthStencilState
  private let depthOn: MTLDepthStencilState
  /// Hidden by what is in front, but hides nothing itself.
  private let depthTest: MTLDepthStencilState
  private let filter: OpaquePointer
  private let buffers: [MTLBuffer]
  /// How many people the last frame's filter found.
  private(set) var people = 0
  private var bufferIndex = 0
  private var textureCache: CVMetalTextureCache?
  private var cropTextures: [Int: MTLTexture] = [:]
  private var cropBytes: [UInt8] = []
  private var pool: CVPixelBufferPool?
  private var colorTarget: MTLTexture?
  private var depthTarget: MTLTexture?
  private var width = 0
  private var height = 0

  init?() {
    guard let device = MTLCreateSystemDefaultDevice(),
      let queue = device.makeCommandQueue(),
      let library = try? device.makeLibrary(source: faceFilterShaders, options: nil)
    else { return nil }

    func pipeline(_ vertex: String, _ fragment: String?, screen: Bool, fur: Bool = false,
      blend: Bool = false)
      -> MTLRenderPipelineState?
    {
      let descriptor = MTLRenderPipelineDescriptor()
      descriptor.vertexFunction = library.makeFunction(name: vertex)
      descriptor.fragmentFunction = fragment.flatMap(library.makeFunction(name:))
      descriptor.colorAttachments[0].pixelFormat = screen ? .bgra8Unorm : .rgba8Unorm
      if screen {
        descriptor.depthAttachmentPixelFormat = .depth32Float
        descriptor.rasterSampleCount = Self.samples
        descriptor.isAlphaToCoverageEnabled = fur
        if blend, let color = descriptor.colorAttachments[0] {
          color.isBlendingEnabled = true
          color.sourceRGBBlendFactor = .sourceAlpha
          color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        }
        // Only the photo writes alpha, which is 1 everywhere. Soft edges and fur
        // would leave holes in it, which end up in the captured picture.
        if fur || blend { descriptor.colorAttachments[0].writeMask = [.red, .green, .blue] }
        if fragment == nil { descriptor.colorAttachments[0].writeMask = [] }
      }
      return try? device.makeRenderPipelineState(descriptor: descriptor)
    }
    func depth(_ on: Bool, write: Bool? = nil) -> MTLDepthStencilState? {
      let descriptor = MTLDepthStencilDescriptor()
      descriptor.depthCompareFunction = on ? .lessEqual : .always
      descriptor.isDepthWriteEnabled = write ?? on
      return device.makeDepthStencilState(descriptor: descriptor)
    }

    let bytes = Int(faceFilterOutputCapacity()) * MemoryLayout<Float>.stride
    let buffers = (0..<Self.framesInFlight).compactMap { _ in
      device.makeBuffer(length: bytes, options: .storageModeShared)
    }
    guard let crop = pipeline("screenVertex", "cropFragment", screen: false),
      let photo = pipeline("screenVertex", "photoFragment", screen: true),
      let occluder = pipeline("occluderVertex", nil, screen: true),
      let solid = pipeline("solidVertex", "solidFragment", screen: true, fur: true),
      // Coverage has too few steps for hair the skin shows through.
      let seeThrough = pipeline("solidVertex", "solidFragment", screen: true, blend: true),
      let picture = pipeline("pictureVertex", "pictureFragment", screen: true, blend: true),
      let paint = pipeline("paintVertex", "paintFragment", screen: true, blend: true),
      let depthOff = depth(false), let depthOn = depth(true),
      let depthTest = depth(true, write: false),
      buffers.count == Self.framesInFlight,
      CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache) == kCVReturnSuccess,
      let filter = faceFilterCreate()
    else { return nil }

    self.device = device
    self.queue = queue
    cropPipeline = crop
    photoPipeline = photo
    occluderPipeline = occluder
    solidPipeline = solid
    seeThroughPipeline = seeThrough
    picturePipeline = picture
    paintPipeline = paint
    self.depthOff = depthOff
    self.depthOn = depthOn
    self.depthTest = depthTest
    self.buffers = buffers
    self.filter = filter
  }

  deinit {
    faceFilterDestroy(filter)
  }

  /// The frame with the filter on it, or nil when there is nothing to change.
  func render(_ frame: CVPixelBuffer, filter id: Int32, time: Double) -> CVPixelBuffer? {
    guard id != 0,
      CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA,
      let source = texture(for: frame)
    else { return nil }

    // How long it took decides whether a second person gets the filter.
    let start = DispatchTime.now().uptimeNanoseconds
    defer {
      faceFilterSpent(filter, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
    }
    let aspect = Float(source.width) / Float(source.height)
    bufferIndex = (bufferIndex + 1) % buffers.count
    let buffer = buffers[bufferIndex]
    let output = buffer.contents().assumingMemoryBound(to: Float.self)

    // At most the whole picture and two faces, one of them found just now.
    for _ in 0..<4 {
      var matrix = [Float](repeating: 0, count: 6)
      let size = Int(faceFilterNextCrop(filter, aspect, time, &matrix))
      if size > 0 {
        guard readCrop(of: source, size: size, matrix: matrix) else { return nil }
      }
      let step = cropBytes.withUnsafeBufferPointer {
        faceFilterProcess(
          filter, $0.baseAddress, size == 0 ? 0 : size * size * 4, id, time, output)
      }
      if step == 0 { break }
      if step < 0 { return nil }
    }
    people = Int(output[2])
    guard output[0] > 0 else { return nil }
    return draw(source, buffer: buffer, aspect: aspect)
  }

  // MARK: - Reading the crop

  private func readCrop(of source: MTLTexture, size: Int, matrix: [Float]) -> Bool {
    if cropTextures[size] == nil {
      let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: false)
      descriptor.usage = .renderTarget
      descriptor.storageMode = .shared
      cropTextures[size] = device.makeTexture(descriptor: descriptor)
    }
    guard let target = cropTextures[size], let commands = queue.makeCommandBuffer() else {
      return false
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store
    guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }
    var uniforms = matrix + [1 / Float(size), 0]
    encoder.setRenderPipelineState(cropPipeline)
    encoder.setFragmentTexture(source, index: 0)
    encoder.setFragmentBytes(&uniforms, length: uniforms.count * 4, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
    guard commands.status == .completed else { return false }

    if cropBytes.count < size * size * 4 {
      cropBytes = [UInt8](repeating: 0, count: size * size * 4)
    }
    target.getBytes(
      &cropBytes, bytesPerRow: size * 4,
      from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
    return true
  }

  // MARK: - Drawing

  private func draw(_ source: MTLTexture, buffer: MTLBuffer, aspect: Float) -> CVPixelBuffer? {
    guard prepareTargets(width: source.width, height: source.height), let pool else { return nil }
    var result: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &result)
    guard let result, let target = texture(for: result),
      let commands = queue.makeCommandBuffer()
    else { return nil }

    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = colorTarget
    pass.colorAttachments[0].resolveTexture = target
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .multisampleResolve
    pass.depthAttachment.texture = depthTarget
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 1
    pass.depthAttachment.storeAction = .dontCare
    guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }

    let numbers = buffer.contents().assumingMemoryBound(to: Float.self)
    let stride = MemoryLayout<Float>.stride
    var end = Self.header * stride
    let parts = (0..<Int(numbers[0])).map { index in
      let person = numbers + Self.people + index * Self.person
      let paint = end + Int(person[0]) * 3 * stride
      let solid = paint + Int(person[9]) * 14 * stride
      let part = (person: person, occluder: end, paint: paint, solid: solid)
      end = solid + Int(person[1]) * 14 * stride
      return part
    }
    var aspect = aspect

    encoder.setDepthStencilState(depthOff)
    encoder.setRenderPipelineState(photoPipeline)
    encoder.setFragmentTexture(source, index: 0)
    encoder.setFragmentBuffer(buffer, offset: 0, index: 0)
    encoder.setFragmentBytes(&aspect, length: 4, index: 1)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    if parts.contains(where: { $0.person[1] > 0 || $0.person[9] > 0 }) {
      encoder.setDepthStencilState(depthOn)
      encoder.setRenderPipelineState(occluderPipeline)
      // All of them first: people also hide what is on each other.
      for part in parts where part.person[0] > 0 {
        encoder.setVertexBuffer(buffer, offset: part.occluder, index: 0)
        encoder.drawPrimitives(
          type: .triangle, vertexStart: 0, vertexCount: Int(part.person[0]))
      }

      encoder.setDepthStencilState(depthTest)
      encoder.setRenderPipelineState(paintPipeline)
      for part in parts where part.person[9] > 0 {
        encoder.setVertexBuffer(buffer, offset: part.paint, index: 0)
        encoder.drawPrimitives(
          type: .triangle, vertexStart: 0, vertexCount: Int(part.person[9]))
      }
      encoder.setDepthStencilState(depthOn)

      let look = numbers[1]
      encoder.setRenderPipelineState(
        look == 2 ? picturePipeline : look == 1 ? seeThroughPipeline : solidPipeline)
      encoder.setVertexBytes(&aspect, length: 4, index: 2)
      for part in parts where part.person[1] > 0 {
        encoder.setVertexBuffer(buffer, offset: part.solid, index: 0)
        encoder.setVertexBytes(part.person, length: Self.person * stride, index: 1)
        encoder.setFragmentBytes(part.person, length: Self.person * stride, index: 0)
        encoder.drawPrimitives(
          type: .triangle, vertexStart: 0, vertexCount: Int(part.person[1]),
          instanceCount: look == 2 ? 1 : Self.furShells)
      }
    }
    encoder.endEncoding()
    commands.commit()
    // The next reader may be the video encoder, which does not wait for Metal.
    commands.waitUntilCompleted()
    return commands.status == .completed ? result : nil
  }

  private func prepareTargets(width: Int, height: Int) -> Bool {
    if width == self.width, height == self.height, pool != nil { return true }
    let attributes: [CFString: Any] = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey: width,
      kCVPixelBufferHeightKey: height,
      kCVPixelBufferMetalCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
    ]
    pool = nil
    CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)

    func target(_ format: MTLPixelFormat) -> MTLTexture? {
      let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: format, width: width, height: height, mipmapped: false)
      descriptor.textureType = .type2DMultisample
      descriptor.sampleCount = Self.samples
      descriptor.usage = .renderTarget
      // Never leaves the GPU's tile memory.
      descriptor.storageMode = .memoryless
      return device.makeTexture(descriptor: descriptor)
    }
    colorTarget = target(.bgra8Unorm)
    depthTarget = target(.depth32Float)
    self.width = width
    self.height = height
    return pool != nil && colorTarget != nil && depthTarget != nil
  }

  private func texture(for buffer: CVPixelBuffer) -> MTLTexture? {
    guard let textureCache else { return nil }
    var texture: CVMetalTexture?
    CVMetalTextureCacheCreateTextureFromImage(
      nil, textureCache, buffer, nil, .bgra8Unorm,
      CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &texture)
    return texture.flatMap(CVMetalTextureGetTexture)
  }
}

/// The GLSL twins are in `FaceFilterShaders.kt`.
private let faceFilterShaders = """
  #include <metal_stdlib>
  using namespace metal;

  constexpr sampler linear(filter::linear, address::clamp_to_edge);

  static float4 toClip(float2 uv, float z) {
    // Depth: 1 picture height in front of the face is near, 1 behind is far.
    return float4(uv.x * 2 - 1, 1 - uv.y * 2, clamp(0.5 - z * 0.5, 0.001, 0.999), 1);
  }

  struct ScreenOut { float4 position [[position]]; float2 uv; };

  vertex ScreenOut screenVertex(uint id [[vertex_id]]) {
    float2 uv = float2(id == 1 ? 2 : 0, id == 2 ? 2 : 0);
    return { float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), uv };
  }

  fragment float4 cropFragment(ScreenOut in [[stage_in]], constant float *m [[buffer(0)]],
      texture2d<float> source [[texture(0)]]) {
    // The crop is much smaller than the frame, so each pixel averages 4x4.
    float3 sum = float3(0);
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
      float2 p = in.uv + (float2(x, y) - 1.5) * 0.25 * m[6];
      float2 uv = float2(m[0] * p.x + m[1] * p.y + m[2], m[3] * p.x + m[4] * p.y + m[5]);
      // Black outside of the picture.
      if (all(uv >= 0) && all(uv <= 1)) sum += source.sample(linear, uv, level(0)).rgb;
    }
    return float4(sum / 16, 1);
  }

  static float2 warp(float2 p, constant float *f) {
    for (int i = 0; i < 8; i++) {
      constant float *w = f + 24 + i * 8;
      if (w[7] == 0) break;
      float2 d = p - float2(w[0], w[1]);
      float2 q = float2(d.x * w[2] + d.y * w[3], d.y * w[2] - d.x * w[3]);
      float2 radius = float2(w[4], w[5]);
      q /= radius;
      float r = length(q);
      if (r >= 1) continue;
      q *= 1 - w[6] * (1 - r * r) * (1 - r * r);
      q *= radius;
      p = float2(w[0], w[1]) + float2(q.x * w[2] - q.y * w[3], q.x * w[3] + q.y * w[2]);
    }
    return p;
  }

  fragment float4 photoFragment(ScreenOut in [[stage_in]], constant float *f [[buffer(0)]],
      constant float &aspect [[buffer(1)]], texture2d<float> source [[texture(0)]]) {
    float2 here = float2(in.uv.x * aspect, in.uv.y);
    float2 p = warp(here, f);
    // Beyond the picture's edge it is mirrored.
    float2 uv = 1 - abs(1 - abs(float2(p.x / aspect, p.y)));
    float3 color = source.sample(linear, uv, level(0)).rgb;
    for (int i = 0; i < 8; i++) {
      constant float *s = f + 88 + i * 6;
      if (s[4] <= 0) break;
      float2 d = here - float2(s[0], s[1]);
      float c = cos(s[5]), n = sin(s[5]);
      float2 q = float2(d.x * c + d.y * n, d.y * c - d.x * n) / float2(s[2], s[3]);
      color *= 1 - s[4] * exp(-2.2 * dot(q, q));
    }
    return float4(color, 1);
  }

  vertex float4 occluderVertex(uint id [[vertex_id]], const device packed_float3 *in [[buffer(0)]]) {
    float3 v = in[id];
    return toClip(v.xy, v.z);
  }

  struct SolidIn {
    packed_float3 position; packed_float3 normal; packed_float3 color; packed_float3 place;
    float gloss; float fur;
  };
  struct SolidOut {
    float4 position [[position]];
    float3 normal; float3 color; float2 place; float gloss; float fur; float shell;
  };

  vertex SolidOut solidVertex(uint id [[vertex_id]], uint shell [[instance_id]],
      const device SolidIn *in [[buffer(0)]], constant float *f [[buffer(1)]],
      constant float &aspect [[buffer(2)]]) {
    SolidIn v = in[id];
    float t = float(shell) / 13;
    float3 normal = normalize(float3(v.normal));
    // Each shell lies a little further out; the tips hang down.
    float3 out = normal * t + float3(0, -0.55, 0) * t * t;
    out *= f[2] * v.fur;
    float3 p = float3(v.position) + float3(out.x / aspect, -out.y, out.z);
    SolidOut o;
    o.position = toClip(p.xy, p.z);
    // Bare parts are drawn once.
    if (shell > 0 && v.fur < 0.01) o.position = float4(0, 0, -1, 1);
    o.normal = normal;
    o.color = v.color;
    o.place = float2(v.place[0], v.place[1]);
    o.gloss = v.gloss;
    o.fur = v.fur;
    o.shell = t;
    return o;
  }

  // A face on another head: the solid's vertices with the camera's picture.
  struct PictureOut {
    float4 position [[position]];
    float3 contrast; float3 lift; float2 place; float skin; float opacity;
  };

  vertex PictureOut pictureVertex(uint id [[vertex_id]], const device SolidIn *in [[buffer(0)]]) {
    SolidIn v = in[id];
    return {
      toClip(float2(v.position[0], v.position[1]), v.position[2]), v.color, v.normal,
      float2(v.place[0], v.place[1]), v.gloss, v.fur
    };
  }

  fragment float4 pictureFragment(PictureOut in [[stage_in]],
      texture2d<float> source [[texture(0)]]) {
    float3 color = source.sample(linear, in.place, level(0)).rgb;
    // Eyes, brows and beards stay dark.
    float bright = smoothstep(0.1, 0.9, dot(color, float3(0.333)) / max(in.skin, 0.02));
    color = color * in.contrast + in.lift * bright;
    return float4(color, smoothstep(0.0, 1.0, in.opacity));
  }

  static float hash(float2 p) {
    float3 q = fract(float3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
  }

  // Make-up and wrinkles on the skin.
  struct PaintOut {
    float4 position [[position]];
    float3 kind; float3 color; float2 place; float2 uv; float skin; float opacity;
  };

  vertex PaintOut paintVertex(uint id [[vertex_id]], const device SolidIn *in [[buffer(0)]]) {
    SolidIn v = in[id];
    float2 uv = float2(v.position[0], v.position[1]);
    return {
      toClip(uv, v.position[2]), v.normal, v.color, float2(v.place[0], v.place[1]), uv, v.gloss,
      v.fur
    };
  }

  fragment float4 paintFragment(PaintOut in [[stage_in]], texture2d<float> source [[texture(0)]]) {
    float3 below = source.sample(linear, in.uv, level(0)).rgb;
    // The skin's own light and shadow stay on the paint.
    float shade = clamp(dot(below, float3(0.3333)) / max(in.skin, 0.02), 0.0, 1.6);
    float3 painted = mix(in.color * mix(1.0, shade, 0.85), below * in.color, min(in.kind.x, 1.0));
    float alpha = smoothstep(0.0, 1.0, in.opacity);
    if (in.kind.y > 0.01) {
      float2 cell = in.place * 7;
      float grain = hash(floor(cell) + 61);
      float2 middle = fract(cell) - 0.25
        - 0.5 * float2(hash(floor(cell) + 3), hash(floor(cell) + 7));
      float size = 0.10 + 0.16 * hash(floor(cell) + 13);
      float twinkle = 0.25 + 0.75 * pow(0.5 + 0.5 * sin(grain * 90 + in.kind.z * 6), 3.0);
      float dotted = (1 - smoothstep(size * 0.4, size, length(middle))) * step(0.62, grain);
      float sparkle = dotted * twinkle * in.kind.y * 0.8;
      if (in.kind.x > 1.5) {
        // Glitter only: what lies below stays.
        painted = float3(1.0, 0.95, 0.86);
        alpha *= min(sparkle, 1.0);
      } else {
        painted += float3(1.0, 0.93, 0.80) * sparkle;
      }
    }
    return float4(painted, alpha);
  }

  fragment float4 solidFragment(SolidOut in [[stage_in]], constant float *f [[buffer(0)]],
      bool front [[front_facing]]) {
    float alpha = 1;
    float3 color = in.color;
    float2 cell = in.place * float2(2.0, 2.6);
    float strand = hash(floor(cell));
    // Thin hair: the skin shows through, darker where more of it grows.
    float thin = max(-in.gloss - 1, 0.0);
    // Hair too small for the picture becomes an even tone and does not flicker.
    float2 blur = fwidth(cell);
    float detail = 1 - smoothstep(0.7, 1.6, max(blur.x, blur.y));
    if (in.fur > 0.01) {
      if (in.shell > 0) {
        float2 c = fract(cell) - 0.5;
        // Each hair has its own length and gets thinner towards its tip.
        float room = (0.35 + 0.65 * strand) - in.shell;
        if (room <= 0) discard_fragment();
        alpha = clamp((0.62 * sqrt(room) + 0.12 - length(c)) * 5, 0.0, 1.0);
        if (in.gloss < 0) {
          if (hash(floor(cell) + 31) > thin * 1.2) discard_fragment();
          c += (float2(hash(floor(cell) + 5), hash(floor(cell) + 9)) - 0.5) * 0.5;
          float wide = mix(0.26, 0.6, thin * thin);
          alpha = clamp((wide * sqrt(room) + 0.06 - length(c)) * 5, 0.0, 0.7) * detail;
        }
        if (alpha < 0.05) discard_fragment();
      } else if (in.gloss < 0) {
        alpha = thin * thin * 0.72 + (1 - detail) * thin * 0.2;
      }
      float tone = mix(0.42, 1.12, in.shell) * (0.82 + 0.36 * hash(floor(cell) + 17));
      color *= mix(1.0, tone, saturate(in.fur * 1.4));
    }
    float3 n = normalize(in.normal);
    if (n.z < 0) n.z = -n.z * 0.3;
    n = normalize(n);
    float3 light = normalize(float3(f[6], f[7], f[8]));
    float3 view = float3(0, 0, 1);
    float wrap = saturate((dot(n, light) + 0.35) / 1.35);
    float sky = 0.5 + 0.5 * n.y;
    float3 lit = color * (0.30 + 0.16 * sky + 0.80 * wrap);
    float3 halfway = normalize(light + view);
    float sharp = pow(saturate(dot(n, halfway)), 70.0) * 0.75;
    float broad = pow(saturate(dot(n, halfway)), 9.0) * 0.16;
    float rim = pow(1 - saturate(n.z), 3.0) * 0.16;
    lit += max(in.gloss, 0.0) * (sharp + broad + rim * sky);
    lit += in.fur * rim * 0.35 * color;
    return float4(lit * float3(f[3], f[4], f[5]), alpha);
  }
  """
