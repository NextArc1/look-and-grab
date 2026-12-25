import AppKit
import MetalKit

/// Makes the storm. It is far too much work for each picture, so a whole sky all around is made now and then,
/// a few rows at a time. It knows how each point looks lit from six sides, so that lightning can light it from where it is.
@MainActor final class ThunderSky {
    private final class Sky { var a, b: MTLTexture; var rows = 0; var last: MTLCommandBuffer?
        init(_ a: MTLTexture, _ b: MTLTexture) { (self.a, self.b) = (a, b) }
        var isReady: Bool { rows >= ThunderSky.high && last?.status == .completed }
    }
    static let wide = 7168, high = 704
    /// Storm seconds between two skies.
    static let span = 12.0
    private struct Ask { var a = SIMD4<Float>(), b = SIMD4<Float>() }
    private let queue: MTLCommandQueue, noise: MTLTexture
    private var states: [String: MTLComputePipelineState] = [:]
    private var skies: [Sky] = [], extra: [MTLTexture] = []
    private var number = 0, clock: Double?
    /// How far it is from one sky to the next.
    private(set) var phase = 0.0
    /// 1 while it is the show, less behind windows.
    var pace = 1.0

    private static var made: ThunderSky?
    static func one(_ device: MTLDevice) -> ThunderSky? { if made == nil { made = ThunderSky(device) }; return made }
    static func drop() { made = nil }

    private init?(_ device: MTLDevice) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.queue = queue
        func texture(_ w: Int, _ h: Int) -> MTLTexture? {
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
            form.usage = [.shaderRead, .shaderWrite]
            form.storageMode = .private
            return device.makeTexture(descriptor: form)
        }
        let form = MTLTextureDescriptor()
        (form.textureType, form.pixelFormat, form.width, form.height, form.depth, form.mipmapLevelCount) = (.type3D, .rgba8Unorm, 128, 128, 128, 6)
        form.usage = [.shaderRead, .shaderWrite]
        form.storageMode = .private
        guard let noise = device.makeTexture(descriptor: form), let start = queue.makeCommandBuffer() else { return nil }
        self.noise = noise
        do {
            let library = try device.makeLibrary(source: Self.source, options: nil)
            for name in ["thunderNoise", "thunderBake", "thunderVeil", "thunderCell"] {
                guard let function = library.makeFunction(name: name) else { return nil }
                states[name] = try device.makeComputePipelineState(function: function)
            }
        } catch { NSLog("the storm cannot be made: \(error)"); print("the storm cannot be made: \(error)"); return nil }
        for _ in 0..<3 {
            guard let a = texture(Self.wide, Self.high), let b = texture(Self.wide, Self.high) else { return nil }
            skies.append(Sky(a, b))
        }
        for (w, h) in [(2048, 1024), (2048, 1024), (2048, 1024), (2048, 1024)] { guard let one = texture(w, h) else { return nil }; extra.append(one) }
        if let encoder = start.makeComputeCommandEncoder() {
            encoder.setComputePipelineState(states["thunderNoise"]!)
            encoder.setTexture(noise, index: 0)
            encoder.dispatchThreads(MTLSize(width: 128, height: 128, depth: 128), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 4))
            encoder.endEncoding()
        }
        if let encoder = start.makeBlitCommandEncoder() { encoder.generateMipmaps(for: noise); encoder.endEncoding() }
        start.commit()
        // In short pieces, so that the rest of the Mac can draw in between.
        for from in stride(from: 0, to: 1024, by: 64) { cloud("thunderVeil", 0, from, 64) }
        if Self.isStill { cloud("thunderCell", 2, 0, 1024) }
    }
    private func cloud(_ name: String, _ first: Int, _ from: Int, _ rows: Int) {
        guard let piece = queue.makeCommandBuffer() else { return }
        run(name, piece, [extra[first], extra[first + 1]], from, rows, Ask())
        piece.commit()
    }
    private var cells = 0, isBegun = false
    /// The first sky is there before the near clouds open, then come the single storms of the live screen, then the second sky.
    /// One thin strip for each picture, so that the start never waits for them.
    private func begin() {
        Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, !self.isBegun else { return timer.invalidate() }
                if self.skies[0].rows < Self.high { self.bake(self.skies[0], self.number, to: self.skies[0].rows + 6) }
                else if self.cells < 1024 { self.cloud("thunderCell", 2, self.cells, 16); self.cells += 16 }
                else if self.skies[1].rows < Self.high { self.bake(self.skies[1], self.number + 1, to: self.skies[1].rows + 3) }
                else if self.skies[1].isReady { self.isBegun = true }
            }
        }
    }
    private func run(_ name: String, _ buffer: MTLCommandBuffer, _ to: [MTLTexture], _ from: Int, _ rows: Int, _ ask: Ask) {
        guard let encoder = buffer.makeComputeCommandEncoder(), let state = states[name] else { return }
        var ask = ask
        ask.b = SIMD4(Float(to[0].width), Float(to[0].height), Float(from), 0)
        encoder.setComputePipelineState(state)
        encoder.setTexture(noise, index: 0)
        encoder.setTexture(to[0], index: 1)
        encoder.setTexture(to[1], index: 2)
        encoder.setBytes(&ask, length: MemoryLayout<Ask>.stride, index: 0)
        encoder.dispatchThreads(MTLSize(width: to[0].width, height: rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
        encoder.endEncoding()
    }
    private func bake(_ sky: Sky, _ number: Int, to rows: Int) {
        let rows = min(rows, Self.high)
        guard rows > sky.rows, let buffer = queue.makeCommandBuffer() else { return }
        let time = Double(number) * Self.span
        var ask = Ask()
        ask.a = SIMD4(Float((time * 2 * .pi / Self.turn).truncatingRemainder(dividingBy: 2 * .pi)), Float(time.truncatingRemainder(dividingBy: 100_000)), 0, 0)
        run("thunderBake", buffer, [sky.a, sky.b], sky.rows, rows - sky.rows, ask)
        buffer.commit()
        (sky.rows, sky.last) = (rows, buffer)
    }
    /// Storm seconds for one turn of the storm.
    static let turn = 620.0

    /// Before each picture.
    func tick(_ now: Double) {
        guard let last = clock else {
            number = Int((now * 0.2 / Self.span).rounded(.down)) % 5000
            phase = (now * 0.2 / Self.span).truncatingRemainder(dividingBy: 1)
            clock = now
            // The clouds hold their shape until the second sky is there.
            guard Self.isStill else { phase = 0; return begin() }
            isBegun = true
            for index in 0..<2 {
                for rows in stride(from: 64, through: Self.high, by: 64) { bake(skies[index], number + index, to: rows) }
            }
            return
        }
        guard now > last else { return }
        clock = now
        guard isBegun else { return }
        phase += min(now - last, 0.1) * pace / Self.span
        if skies[2].rows < Self.high, phase * 1.2 * Double(Self.high) > Double(skies[2].rows) { bake(skies[2], number + 2, to: skies[2].rows + 8) }
        guard phase >= 1 else { return }
        guard skies[2].isReady else { phase = 1; return }
        skies.append(skies.removeFirst())
        skies[2].rows = 0
        number += 1
        phase -= 1
    }
    /// Only checks wait for the sky. In the show it gets ready behind the near clouds.
    private static let isStill = CommandLine.arguments.contains("--check-world")
    /// Two skies, two pictures each, and then the cloud that comes close, and single storms seen from far.
    var textures: [MTLTexture] {
        if Self.isStill { for sky in skies.prefix(2) where sky.last?.status != .completed { sky.last?.waitUntilCompleted() } }
        return [skies[0].a, skies[0].b, skies[1].a, skies[1].b] + extra
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Ask { float4 a, b; };
    constexpr sampler tile(filter::linear, mip_filter::linear, address::repeat);

    float th3(int3 p) { uint3 q = uint3(p) * uint3(1597334673u, 3812015801u, 2798796415u); uint n = (q.x ^ q.y ^ q.z) * 1597334673u; n ^= n >> 15; n *= 2246822519u; n ^= n >> 13; return float(n >> 8) / 16777216.; }
    float3 th33(int3 p) { return float3(th3(p), th3(p + int3(71, 13, 5)), th3(p + int3(7, 113, 59))); }
    // Both repeat after `n`.
    float tperlin(float3 p, int n) {
        int3 i = int3(floor(p)); float3 f = fract(p), w = f * f * f * (f * (f * 6 - 15) + 10); float r = 0;
        for (int k = 0; k < 8; k++) {
            int3 o = int3(k & 1, (k >> 1) & 1, k >> 2), c = ((i + o) % n + n) % n;
            float3 g = normalize(th33(c + n * 31) * 2 - 1 + 1e-4), t = mix(1 - w, w, float3(o));
            r += dot(g, f - float3(o)) * t.x * t.y * t.z;
        }
        return r;
    }
    float tworley(float3 p, int n) {
        int3 i = int3(floor(p)); float3 f = fract(p); float d = 1e3;
        for (int x = -1; x <= 1; x++) for (int y = -1; y <= 1; y++) for (int z = -1; z <= 1; z++) {
            int3 o = int3(x, y, z), c = ((i + o) % n + n) % n;
            float3 v = float3(o) + th33(c + n * 17) - f; d = min(d, dot(v, v));
        }
        return 1 - saturate(sqrt(d));
    }
    kernel void thunderNoise(texture3d<float, access::write> to [[texture(0)]], uint3 id [[thread_position_in_grid]]) {
        float3 p = (float3(id) + .5) / 128.;
        float f = tperlin(p * 4, 4) * .55 + tperlin(p * 8, 8) * .28 + tperlin(p * 16, 16) * .14 + tperlin(p * 32, 32) * .07;
        float w1 = tworley(p * 4, 4) * .625 + tworley(p * 8, 8) * .25 + tworley(p * 16, 16) * .125;
        float w2 = tworley(p * 10, 10) * .625 + tworley(p * 20, 20) * .25 + tworley(p * 40, 40) * .125;
        float s = tperlin(p * 24, 24) * .6 + tperlin(p * 48, 48) * .4;
        to.write(float4(f * .9 + .5, w1, w2, s * .8 + .5), id);
    }

    struct Storm { float turn, time; float3 home; float2 wind; };
    constant float TAU = 6.2831853;
    constant float ROUND = 9.; // screen heights all around
    float3 way(float u) { float a = u / ROUND * TAU; return float3(sin(a), 0, cos(a)); }
    float angleTo(float3 p, float u) { float3 w = way(u); return atan2(p.x * w.z - p.z * w.x, p.x * w.x + p.z * w.z); }

    // Four storms for the live screen, each on its own, seen from an airplane. Six-way light as well.
    float lone(float3 p, float seed, float detail, texture3d<float> n) {
        float3 o = p + seed * float3(3.7, 1.9, 7.1);
        float4 a = n.sample(tile, o / 5.6), b = n.sample(tile, o / 2.3), c = n.sample(tile, o / 1.02);
        if (seed > 3.5) {
            // The last picture: small clouds of fair weather.
            float e = -1, f = (b.g - .55) * .75 + (c.g - .55) * .34;
            for (int k = 0; k < 7; k++) {
                float3 m = float3(-1.9 + .62 * float(k) + .2 * sin(float(k) * 5.), 0, .5 * sin(float(k) * 2.7)); float w = .42 + .22 * sin(float(k) * 1.9 + .6), up = .85 + .75 * w * (1. + sin(float(k) * 3.1));
                e = max(e, min(w - length(p.xz - m.xz) + f, min(up * .9 - p.y + f * .8, (p.y - .34 - (b.r - .5) * .10) * 1.5)));
            }
            return saturate((e - (1 - n.sample(tile, o / .46).b) * .085 * detail) / .075);
        }
        float r = length(p.xz * float2(1, 1.15)), y = p.y, puff = (b.g - .55) * .85 + (c.g - .55) * .36, side = fmod(seed, 2.) < 1. ? 1. : -1.;
        // The tower, wide at the foot and again under the anvil.
        float R = 1.42 - .34 * smoothstep(.3, 1.5, y) + .75 * pow(smoothstep(1.5, 2.75, y), 2.) + (a.r - .5) * .9;
        float e = min(R - r + puff, (2.95 - y) + puff * .5);
        e = min(e, (y - .30 - (b.r - .5) * .22) * 1.2);
        // Smaller ones beside it, lower and lower.
        for (int k = 0; k < 3; k++) {
            float3 m = float3(side * (1.35 + .52 * float(k)), 0, -.25 + .3 * sin(seed * 3. + float(k) * 2.)); float top = 1.75 - .42 * float(k), w = .58 - .09 * float(k);
            float g = min(w - length(p.xz - m.xz) + puff * .8 + .10, top - y + puff * .7); e = max(e, min(g, (y - .34) * 1.2));
        }
        // The anvil: flat, drawn out by the wind, thick near the tower, with a dome where the air shoots through.
        float2 f = p.xz - float2(-side * .75, 0); float out = length(f * float2(.80, 1.2)), streak = n.sample(tile, float3(o.x / 7., o.y / 2., o.z / 2.6)).g;
        float low = 2.62 + .13 * out - .55 * smoothstep(1.7, .9, r), top = 3.02 + .34 * smoothstep(.85, .25, r + puff * .9) + .16 * smoothstep(1., .5, r) * (c.g - .5);
        float anvil = min(min(y - low + (b.g - .5) * .22, top - y + (c.g - .5) * .10), (2.35 + (a.r - .5) * 1.5 + (streak - .5) * 1.7 - out) * .32);
        e = max(e, anvil) - (1 - n.sample(tile, o / .46).b) * .085 * detail;
        return saturate(e / .075);
    }
    // How thick the cloud is at a point (in km), and the rain there.
    float2 storm(float3 p, float detail, float lod, thread const Storm &s, texture3d<float> n) {
        float3 blown = p - float3(s.wind.x, 0, s.wind.y);
        float d = -1, rain = 0, wisp = 1;
        float2 q = p.xz - s.home.xz; float r = length(q);
        float4 big = n.sample(tile, blown / 9., level(lod));
        float4 mid = n.sample(tile, blown * float3(1, 1.25, 1) / 3.1 + .37, level(lod));
        float far = length(p.xz);
        // The turning tower, with stripes that wind up around it.
        if (r < 8.5) {
            float c = cos(-s.turn), k = sin(-s.turn);
            float3 t = float3(q.x * c - q.y * k, p.y, q.x * k + q.y * c);
            float ang = atan2(t.x, t.z) / TAU;
            float4 a = n.sample(tile, t * float3(1, .8, 1) / 4.2, level(lod)), b = n.sample(tile, t * float3(1, 2.2, 1) / 1.7 + .2, level(lod));
            float y = p.y + (a.r - .5) * .35;
            float wall = 1.15 * smoothstep(.46, .62, y + (b.g - .5) * .35);
            float R = mix(wall, 2.75, smoothstep(.86, 1.08, y));
            R = mix(R, 2.35, smoothstep(1.2, 3., y));
            R += 4.6 * pow(smoothstep(2.7, 5.4, y), 2.2);
            float lift = y * 1.75 - ang * 2.;
            float saw = fract(lift), lip = pow(1 - saw, 1.7) * smoothstep(0., .10, saw);
            float fine = fract(lift * 3. + .3);
            R += (.62 * lip + .10 * (1 - fine) * smoothstep(0., .15, fine)) * smoothstep(.8, 1.2, y) * smoothstep(5.2, 3.6, y);
            float e = (R - r) / .42 + (a.r - .5) * 1.7 + (b.g - .55) * 1.15;
            e -= (1 - mid.b) * .25 * detail;
            e = min(e, (p.y - .40) * 9);
            d = max(d, e);
            // The core of rain and hail beside it.
            float2 core = q - (way(2.7).zx * float2(1, -1) * 2.3 + way(2.7).xz * 1.2);
            float fall = n.sample(tile, float3(t.x * .55, p.y * .035, t.z * .55), level(lod)).r;
            rain = max(rain, smoothstep(2.3, .9, length(core)) * smoothstep(1.4, .9, p.y) * smoothstep(.36, .62, fall) * 1.0);
        }
        // The anvil over everything, with pouches below.
        float2 out = p.xz - s.home.xz * .55; float ra = length(out);
        if (p.y > 3.6 && p.y < 6.6 && ra < 16.) {
            float edge = smoothstep(14.5, 9.5, ra + (big.r - .5) * 2.4); float comb = n.sample(tile, float3(blown.x * .16, blown.y * .5, blown.z * .9) + .11, level(lod)).g, comb2 = n.sample(tile, float3(blown.x * .45, blown.y, blown.z * 2.3) + .53, level(lod)).g;
            float3 m = float3(blown.x, 0, blown.z);
            float lobe = n.sample(tile, m / 5.2 + float3(0, .31, 0), level(lod + 1.)).g, small = n.sample(tile, m / 2.6 + float3(0, .63, 0), level(lod + .5)).g;
            float bag = (smoothstep(.30, .80, lobe) * .95 + smoothstep(.4, .85, small) * .36) * edge * edge;
            float base = 5.35 + (1 - edge) * .8 - bag * smoothstep(2.6, 5.5, r) - .5 * smoothstep(8., 3., r);
            float e = (p.y - base) / .16 + (mid.b - .5) * .5 * detail;
            e = min(e, (6.45 - p.y) / .3) - (1 - edge) * 5. - (2.5 + (1 - comb) * 6. + (1 - comb2) * 4.) * (1 - edge);
            if (e > d) { d = e; wisp = mix(.03, 1., smoothstep(.45, .98, edge)); }
        }
        // The shelf: a layered wedge that runs ahead of the rain.
        float a = angleTo(p, 5.55);
        if (abs(a) < 1.5 && far < 14.) {
            float line = 2.7 / max(cos(a * 1.02), .2) + (big.r - .5) * .9, b = far - line;
            float ends = smoothstep(1.22, .88, abs(a) + (mid.r - .5) * .55 + (big.g - .5) * .7);
            // Plate over plate, each one a little further back than the one below.
            float up = saturate((p.y - .46) / 1.8), back = 3. * pow(up, 1.65), plate = p.y * 3.9 + (big.r - .5) * 2.6 + a * .5, saw = fract(plate), fine = fract(plate * 2.7 + .4);
            back -= (.52 * pow(1 - saw, 1.6) * smoothstep(0., .14, saw) + .13 * (1 - fine) * smoothstep(0., .2, fine)) * smoothstep(.02, .15, up) * (1.2 - .4 * up);
            back += (mid.r - .5) * .45;
            float under = .40 + .13 * b + (mid.g - .5) * .55 * smoothstep(.0, .8, b) + .22 * (n.sample(tile, blown * float3(1, .5, 1) / 1.1, level(lod)).b - .5);
            float e = min((b - max(back, 0.)) / .12, (p.y - under) / .10);
            e = min(e, (2.25 + (mid.g - .5) * .5 - p.y) / .12);
            e = min(e, (6.5 - b) / .8);
            e -= (1 - mid.b) * .7 * detail + (1 - ends) * 9.;
            if (e > d) { d = e; wisp = mix(.06, 1., smoothstep(.35, .95, ends)); }
            float fall = n.sample(tile, float3(blown.x * .5, p.y * .03, blown.z * .5), level(lod)).r;
            rain = max(rain, ends * smoothstep(1.4, 3.2, b) * smoothstep(6.8, 5., b) * smoothstep(.42, .66, fall + .05) * smoothstep(1.3, .5, p.y) * .75);
        }
        // Torn low clouds, not where the far tower stands.
        float open = smoothstep(.75, 1.05, abs(angleTo(p, 8.05)));
        if (p.y > 1.2 && p.y < 3.2 && far < 30. && r > 3.) {
            float home = max(smoothstep(8.5, 4.5, r), smoothstep(1.7, 1.0, abs(angleTo(p, 5.55))) * smoothstep(13., 6., far)), cover = smoothstep(.40, .70, big.r + (big.g - .5) * .35 + .03) * open * smoothstep(3.2, 5.5, r) * home;
            float h = (p.y - 1.45) / 1.6;
            float4 puff = n.sample(tile, blown * float3(.30, 1.1, .75) + .7, level(lod)), rag = n.sample(tile, blown * float3(.9, 3., 2.4) + .2, level(lod));
            float e = cover * 2.1 - max(h, 0.) * 1.9 - (1 - mid.g) * 1.15 - (1 - puff.g) * 1.5 - (1 - rag.g) * .8 + .62;
            e = min(e * 2.6, (p.y - 1.40 - (mid.r - .5) * .5 - (puff.b - .5) * .35) * 5.);
            if (e > d) { d = e; wisp = .10 + .45 * smoothstep(.3, 1., cover); }
        }
        // A tower far away in the clear.
        float3 tower = way(8.05) * 25.;
        float2 w = p.xz - tower.xz; float rt = length(w);
        if (rt < 15. && p.y < 11.) {
            float3 side = way(8.05 + 2.25);
            d = max(d, lone(float3(dot(w, side.xz), p.y, dot(w, way(8.05).xz)) / 3.5, 2., detail, n));
            rain = max(rain, smoothstep(3.6, 1.2, rt) * smoothstep(2., 1., p.y) * .10);
        }
        if (detail > .5 && d > 0 && d < 3.) {
            // Small billows, only where it can be seen.
            float near = far < 13. ? 1. : 3.2; float4 f = n.sample(tile, blown / (1.05 * near) + .13, level(lod)), g = n.sample(tile, blown / (.37 * near) + .41, level(lod));
            d -= (1 - f.g) * 1.0 + (1 - g.b) * .62 - .50;
            if (far < 7.) d -= (1 - n.sample(tile, blown / .15 + .77, level(lod)).b) * .55 * smoothstep(7., 4., far) - .16;
        }
        return float2(saturate(d) * wisp, rain);
    }

    // What reaches a point from six sides. `s` are the ways to the right, up, and into the picture.
    float through(float3 p, float3 v, float jump, thread const Storm &s, texture3d<float> n) {
        float sum = 0, at = jump * .35, last = 0, thin = length(p.xz) > 13. ? .26 : 1.;
        for (int i = 0; i < 5; i++) { float2 k = storm(p + v * at, i < 2 ? 1. : 0., i < 2 ? .3 : 1.4, s, n); sum += (k.x * 4.2 * thin + k.y * .25) * (at - last) * 1.25; last = at; at *= 2.2; }
        return .84 * exp(-sum) + .16 * exp(-sum * .22);
    }

    kernel void thunderBake(texture3d<float> n [[texture(0)]], texture2d<float, access::write> toA [[texture(1)]], texture2d<float, access::write> toB [[texture(2)]],
                            constant Ask &ask [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        uint2 at = id + uint2(0, uint(ask.b.z));
        float u = (float(at.x) + .5) / ask.b.x * ROUND, y = (float(at.y) + .5) / ask.b.y * .87 - .02;
        Storm s; s.turn = ask.a.x; s.time = ask.a.y; s.home = way(2.7) * 7.; s.wind = float2(.011, .006) * s.time;
        float3 flat = way(u), side = way(u + ROUND / 4), dir = flat + float3(0, y * 1.1, 0);
        float gap = fract(52.9829189 * fract(dot(float2(at), float2(.06711056, .00583715))));
        float t = .8, clear = 1, deep = 0, sum = 0, front = 0, inner = 0, step_ = 0; float4 light = 0; bool empty = false;
        t += gap * .03;
        for (int i = 0; i < 190 && t < 42. && clear > .01; i++) {
            float dt = t < 13. ? .055 + t * .0085 : .25;
            float3 p = dir * t + float3(0, .06, 0);
            if (p.y > 11.2) break;
            float lod = max(0., log2(t * .06)); float2 k = storm(p, 1, lod, s, n);
            if (empty && k.x > .004) {
                // Finds the edge, so that no steps can be seen in it.
                float lo = t - step_, hi = t;
                for (int j = 0; j < 4; j++) { float m = (lo + hi) * .5; float2 q = storm(dir * m + float3(0, .06, 0), 1, lod, s, n); if (q.x > .004) { hi = m; k = q; } else lo = m; }
                t = hi; p = dir * t + float3(0, .06, 0);
            }
            empty = k.x <= .004;
            if (k.x + k.y > .004) {
                float thick = k.x * (t > 13. ? 1.6 : 4.6) + k.y * .30, a = 1 - exp(-thick * dt), w = clear * a, jump = t > 13. ? .50 : .14;
                if (w > .003) {
                    float4 l;
                    l.x = through(p, -side, jump, s, n); l.y = through(p, side, jump, s, n);
                    l.z = through(p, normalize(float3(0, 1, 0) + flat * -.15), jump, s, n); l.w = through(p, float3(0, -1, 0), jump, s, n);
                    light += l * w; inner += w * (dot(l, float4(.25)) * .6 + .4 * (1 - k.x));
                    front += w * (.25 + .75 * through(p, -dir / length(dir), jump, s, n));
                }
                deep += w * t; sum += w; clear *= 1 - a;
            }
            step_ = dt * mix(1.6, 1., saturate(k.x * 4. + k.y * 4.)); t += step_;
        }
        float a = 1 - clear; sum = max(sum, 1e-4);
        // Multiplied with how thick it is, so that edges stay clean when they are blurred.
        toA.write(sqrt(saturate(light / sum * a)), at);
        toB.write(float4(sqrt(saturate(float2(front, inner) / sum * a)), a, sqrt(saturate(deep / sum / 42.)) * a), at);
    }

    // The cloud that rolls over the screens and tears open: a wall seen from the front, that repeats sideways and up.
    float wall(float3 p, float lod, texture3d<float> n) {
        // The picture is 2 wide and 1 high, so all steps must be whole numbers.
        float4 a = n.sample(tile, float3(p.x, p.y, p.z + .1), level(lod)), b = n.sample(tile, p * float3(3, 3, 3) + float3(0, 0, .4), level(lod)), c = n.sample(tile, p * 7., level(lod));
        float h = .26 + (a.r - .5) * .95 + (a.g - .5) * .30 + (b.g - .5) * .16 + (b.b - .5) * .05 + (c.b - .5) * .028;
        return (h - p.z) * 14.;
    }
    kernel void thunderVeil(texture3d<float> n [[texture(0)]], texture2d<float, access::write> toA [[texture(1)]], texture2d<float, access::write> toB [[texture(2)]], constant Ask &ask [[buffer(0)]], uint2 spot [[thread_position_in_grid]]) {
        uint2 id = spot + uint2(0, uint(ask.b.z));
        float3 p = float3((float2(id) + .5) / ask.b.y, .75);
        float clear = 1, front = 0, sum = 0, high = 0; float4 light = 0;
        for (int i = 0; i < 110 && clear > .01; i++) {
            float d = saturate(wall(p, 0, n));
            if (d > .002) {
                float a = 1 - exp(-d * 1.0), w = clear * a; float4 dark = 0;
                float3 ways[4] = { float3(-1, 0, .35), float3(1, 0, .35), float3(0, 1, .35), float3(0, -1, .35) };
                for (int k = 0; k < 4; k++) { float o = 0, st = .008; for (int j = 0; j < 5; j++) { o += saturate(wall(p + ways[k] * st, 1, n)) * st; st *= 1.9; } dark[k] = .75 * exp(-o * 26.) + .25 * exp(-o * 5.); }
                light += dark * w; front += w * exp(-(1 - clear) * 1.2); high += w * p.z; sum += w; clear *= 1 - a;
            }
            p.z -= .0075;
        }
        sum = max(sum, 1e-4);
        toA.write(sqrt(saturate(light / sum)), id);
        toB.write(float4(sqrt(saturate(front / sum)), saturate(high / sum / .6), 0, 1), id);
    }

    kernel void thunderCell(texture3d<float> n [[texture(0)]], texture2d<float, access::write> toA [[texture(1)]], texture2d<float, access::write> toB [[texture(2)]], constant Ask &ask [[buffer(0)]], uint2 spot [[thread_position_in_grid]]) {
        uint2 id = spot + uint2(0, uint(ask.b.z));
        // Two by two pictures, 1024 x 512 each.
        float2 px = float2(id), part = floor(px / float2(1024, 512)), q = fract(px / float2(1024, 512));
        float seed = part.x + part.y * 2. + 1.;
        // From above, a little.
        float tilt = .20; float3 fwd = float3(0, -sin(tilt), cos(tilt)), up = float3(0, cos(tilt), sin(tilt));
        float3 eye = float3((q.x - .5) * 7.6, 0, 0) + up * (q.y * 3.8 - .05) - fwd * 5.;
        float gap = fract(52.9829189 * fract(dot(px, float2(.06711056, .00583715))));
        float clear = 1, front = 0, inner = 0, sum = 0, core = 0; float4 light = 0;
        for (int i = 0; i < 200 && clear > .01; i++) {
            float3 p = eye + fwd * (float(i) + gap) * .05;
            float d = p.y < 0 ? 0 : lone(p, seed, 1, n);
            if (d > .003) {
                float a = 1 - exp(-d * .55), w = clear * a; float4 dark = 0;
                float3 ways[4] = { float3(-1, .1, -.1), float3(1, .1, -.1), float3(0, 1, -.1), float3(0, -1, -.3) };
                for (int k = 0; k < 4; k++) { float o = 0, st = .05; for (int j = 0; j < 6; j++) { o += lone(p + ways[k] * st, seed, j < 2 ? 1. : 0., n) * st; st *= 1.8; } dark[k] = .86 * exp(-o * 3.4) + .14 * exp(-o * .5); }
                light += dark * w; sum += w;
                front += w * exp(-(1 - clear) * 1.5);
                // How near the middle of the tower is, where its own lightning is.
                float o = 0; float3 to = float3(0, clamp(p.y, .6, 2.9), 0) - p; for (int j = 1; j < 5; j++) o += lone(p + to * float(j) / 5., seed, 0, n);
                o *= length(to) / 5.;
                inner += w * exp(-o * 1.9); core += w * exp(-dot(p.xz, p.xz) * .5);
                clear *= 1 - a;
            }
        }
        sum = max(sum, 1e-4);
        // Nothing may touch the edge of its part.
        float2 rim = min(q, 1 - q); float keep = smoothstep(0., .03, rim.x) * smoothstep(0., .02, 1 - q.y);
        toA.write(sqrt(saturate(light / sum)), id);
        toB.write(float4(sqrt(saturate(float2(front, inner) / sum)), (1 - clear) * keep, saturate(core / sum)), id);
    }
    """
}

extension World {
    fileprivate static let thunderTools = """
    // Pictures: 0 the words (live screen only), 1 to 4 two skies, 5 and 6 the near cloud, 7 and 8 single storms.
    // A place in the sky: x in screen heights all around (9 is once around), y in screen heights above the horizon.
    float3 thunderWay(float u) { float a = u * .6981317; return float3(sin(a), 0, cos(a)); }
    constant float thunderShore = .20;
    // The storm lives in rounds of four and a half minutes: last orange light, then green and black, then wild, then violet.
    struct ThunderMood { float wild, green, violet, dusk, wet; };
    ThunderMood thunderMood(float t) {
        ThunderMood m; float p = fract(t / 270.);
        m.wild = smoothstep(.35, .47, p) * smoothstep(.80, .70, p);
        m.green = smoothstep(.16, .32, p) * smoothstep(.66, .52, p); m.violet = smoothstep(.48, .64, p) * smoothstep(1., .92, p);
        m.dusk = max(0., 1 - m.green - m.violet); m.wet = saturate(m.wild + .35 * smoothstep(.27, .40, p) * smoothstep(.93, .8, p)); return m;
    }
    ThunderMood thunderNow(constant World &u) {
        if (u.kind.y == 0 && u.kind.x == away) return thunderMood(u.time.x);
        if (u.kind.y == 0 && u.kind.x == wake) return thunderMood(u.values.y);
        ThunderMood m; m.wild = 0; m.green = .20; m.violet = .30; m.dusk = .17; m.wet = 0; return m;
    }
    // The storm comes nearer when it is wild.
    float thunderClose(constant World &u) { return 1 + .32 * smoothstep(0., 1., thunderNow(u).wild); }
    float2 thunderAt(float2 g, float pan, constant World &u) {
        bool alone = u.all.z < u.frame.z + 4, below = u.all.w > u.frame.w * 1.5 && u.frame.y < u.all.y + u.all.w * .3;
        float x = (alone || below ? g.x - u.frame.x : g.x - u.all.x) / u.frame.w;
        float z = thunderClose(u), mid = (alone || below ? u.frame.z : u.all.z) * .5 / u.frame.w;
        return float2((alone ? 1.80 : below ? 7.17 + float(u.count.z) * 1.8 : 0.) + pan + u.values.w + mid + (x - mid) / z, ((g.y - u.frame.y) / u.frame.w - thunderShore) / z);
    }
    // And back, for the pieces of light. Far outside if it is not on this screen.
    float2 thunderOn(float2 s, float pan, constant World &u) {
        float2 low = thunderAt(u.frame.xy, pan, u); float z = thunderClose(u), x = s.x - low.x;
        x -= 9. * round((x - .5 * u.frame.z / u.frame.w / z) / 9.);
        return float2(x, s.y - low.y) * u.frame.w * z;
    }

    // Lightning over time: the channel, the light in the sky, and how far the leader has come. The strike is 0.3 s after the start.
    float3 thunderPulse(float age, float seed) {
        if (age < 0) return float3(0);
        float a = age - .3, channel = 0, sky = 0, at = 0, w = 1; int many = 2 + int(hash1(seed + 3.) * 2.99);
        for (int k = 0; k < many; k++) {
            float s = a - at;
            if (s >= 0) { channel += w * (exp(-s / .040) + .22 * exp(-s / .16)); sky += w * (exp(-s / .075) * .8 + .28 * exp(-s / .30)) * saturate(s / .012 + .4); }
            at += .075 + .10 * hash1(seed + float(k) * 7.); w *= .55 + .4 * hash1(seed + float(k) * 5. + 1.);
        }
        return float3(channel, sky, saturate(age / .3));
    }
    struct ThunderHit { float age, u, y, dist, seed; };
    // 0 to 2 strike the ground, 3 crawls, from 4 on it only flickers inside.
    ThunderHit thunderHit(int i, float t, constant World &u) {
        const float every[8] = { 3.4, 4.6, 7.7, 9.7, 3.3, 4.1, 5.3, 7.9 };
        float slot = every[i], n = floor(t / slot + float(i) * .31), age = (fract(t / slot + float(i) * .31)) * slot;
        n = fmod(n, 911.) + float(i) * 37.;
        ThunderHit h; h.seed = n * .731 + float(i);
        h.age = age - hash1(n + .5) * (slot - 2.8);
        // Few in the quiet stretches, many when it is wild. The flat ones like the violet end.
        ThunderMood m = thunderMood(t - h.age); float keep = i < 3 ? mix(.16, 1., m.wild) : i == 3 ? max(max(m.wild, m.violet), .25) : mix(.55, 1., m.wild);
        if (hash1(n + 7.7) > keep) h.age = -1;
        // Where a screen shows the sky: along the row, or on the screen below it.
        bool alone = u.all.z < u.frame.z + 4, two = u.all.w > u.frame.w * 1.5; float mid = u.all.z * .5 / u.frame.w, place = hash1(n + 9.3), z = 1 + .32 * m.wild;
        h.u = two && hash1(n + 3.9) < .28 ? 7.17 + .9 + (place - .5) * 1.7 / z : (alone ? 1.80 : 0.) + mid + (place - .5) * 2. * mid / z;
        h.u += (u.time.z - h.age) * .005 + u.values.w; h.u -= 9. * floor(h.u / 9.);
        h.dist = mix(2.3, 9.5, hash1(n + 4.1)); h.y = 0;
        // In the gap only the far tower can strike.
        if (abs(h.u - 8.05) < .75) { h.u = 8.05 + (h.u - 8.05) * .22; h.dist = 24.; }
        if (i == 3) { h.dist = 7.5; h.y = .52; }
        // Now and then a big one close by.
        if (i == 2 && m.wild > .5) h.dist = 1.5;
        if (i > 3) { h.y = h.dist > 20 ? .20 + .2 * hash1(n + 1.) : mix(.12, .55, hash1(n + 2.2)); if (h.dist < 20) h.dist = mix(5., 12., hash1(n + 6.)); }
        return h;
    }

    // Light is already multiplied with `a`, how much of the sky the cloud hides.
    struct ThunderAir { float4 side; float front, inner, a, dist; };
    // What moves how fast across the sky.
    float2 thunderFlow(float2 s, float dist) {
        float3 w = thunderWay(s.x), q = w * dist - thunderWay(2.7) * 7.; float r = length(q.xz);
        float2 v = mix(float2(.011, .006), .0101342 * float2(-q.z, q.x), smoothstep(6.5, 3.6, r) * smoothstep(5.2, 4.2, s.y * 1.1 * dist));
        return float2((v.x * w.z - v.y * w.x) * 1.4323945, -s.y * (v.x * w.x + v.y * w.z)) / max(dist, 1.);
    }
    float2 thunderSpot(float2 s) { return float2(s.x / 9., (s.y + .02) / .87); }
    constexpr sampler thunderRound(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    ThunderAir thunderAir(float2 s, float phase, texture2d<float> a0, texture2d<float> b0, texture2d<float> a1, texture2d<float> b1) {
        float4 first = b1.sample(thunderRound, thunderSpot(s)); float far = mix(.45, first.a / max(first.b, .02), smoothstep(0., .1, first.b)); far *= far * 42.;
        float2 f = thunderFlow(s, far) * 12.;
        float2 p = thunderSpot(s - f * phase), q = thunderSpot(s + f * (1 - phase));
        float4 b = b0.sample(thunderRound, p), d = b1.sample(thunderRound, q); float w = smoothstep(0., 1., phase);
        float4 m = mix(b, d, w), l = mix(a0.sample(thunderRound, p), a1.sample(thunderRound, q), w);
        ThunderAir o; o.side = l * l; o.front = m.x * m.x; o.inner = m.y * m.y; o.a = m.z; float z = m.w / max(m.z, .02); o.dist = max(z * z * 42., .5); return o;
    }
    // Light from a place in the sky on the cloud at another.
    float thunderLit(thread const ThunderAir &c, float2 s, float2 l, float dist, float reach) {
        float3 w = thunderWay(s.x), p = w * c.dist + float3(0, s.y * 1.1 * c.dist, 0), q = thunderWay(l.x) * dist + float3(0, l.y * 1.1 * dist, 0), d = q - p;
        float m = max(length(d), .05); float3 n = d / m; float x = n.x * w.z - n.z * w.x, z = n.x * w.x + n.z * w.z;
        float4 k = float4(max(-x, 0.), max(x, 0.), max(n.y, 0.), max(-n.y, 0.)); k *= k;
        float lit = dot(k, c.side) + (z > 0 ? z * z * c.inner * .7 : z * z * c.front);
        lit = lit * .85 + c.inner * .55 * exp(-m * m / (reach * reach * .12));
        float fall = 1 + m * m / (reach * reach); return lit / (fall * sqrt(fall));
    }
    float3 thunderStars(float2 s) {
        float2 g = s * 95., id = floor(g), q = fract(g) - .5; float h = hash2(id + 7.);
        float2 o = (hash22(id) - .5) * .7; float d = length(q - o);
        return mix(float3(.7, .8, 1), float3(1, .85, .7), hash2(id + 3.)) * step(.90, h) * exp(-d * d * 190.) * pow((h - .90) * 10., 3.) * .9;
    }
    float3 thunderBehind(float2 s, ThunderMood m) {
        float y = max(s.y, 0.), gx = s.x - 8.05, gap = exp(-pow((gx - 9. * round(gx / 9.)) / 1.1, 2.));
        float3 c = mix(float3(.040, .062, .082), float3(.006, .010, .021), smoothstep(0., .55, y));
        float broad = exp(-pow((gx - 9. * round(gx / 9.)) / 2.6, 2.));
        c += (float3(.13, .085, .050) * exp(-y * 15.) + float3(.018, .050, .054) * exp(-y * 5.5)) * (.55 + .8 * gap);
        c += m.dusk * (float3(.62, .235, .060) * exp(-y * 11.) + float3(.19, .070, .055) * exp(-y * 4.2)) * (.16 + .95 * broad);
        c += m.green * (float3(.050, .150, .085) * exp(-y * 9.) + float3(.012, .070, .046) * exp(-y * 3.)) * (.35 + .75 * broad);
        c += m.violet * (float3(.200, .105, .185) * exp(-y * 9.) + float3(.050, .038, .105) * exp(-y * 3.2)) * (.30 + .80 * broad);
        return c + thunderStars(s) * smoothstep(.06, .4, y);
    }
    // Rain in thin threads, `l` is the light on it.
    float thunderRain(float2 p, float t, float lean) {
        float r = 0;
        for (int i = 0; i < 3; i++) {
            float k = mix(.75, 1.9, float(i) / 2.); float2 q = float2(p.x + p.y * lean, p.y) / (float2(3.6, 120.) * k);
            float col = floor(q.x), h = hash2(float2(col, float(i) * 9.)), fall = q.y + t * (7.5 + 2.5 * h) + h * 40.;
            float x = fract(q.x) - .5, y = fract(fall);
            r += exp(-x * x * 30.) * smoothstep(0., .1, y) * smoothstep(.55, .1, y) * step(.80, hash2(float2(col, fmod(floor(fall), 997.) + 31. * float(i)))) * mix(.9, .55, float(i) / 2.);
        }
        return r * (.45 + .9 * noise2(p / 420. + float2(t * .5, t * .9)));
    }
    float3 thunderPale(float seed) { return mix(float3(.50, .60, 1.), float3(.74, .58, 1.), hash1(seed + 11.)); }
    """
    fileprivate static let thunderScene = """

    // The storm over the plain under water. `hits` more lights: place in the sky (x, y, distance) and how strong; `drama` from 0 (work) to 1.
    float3 thunderLand(float2 s, float2 px, float drama, float wet, thread const float4 *hits, thread const float3 *tints, int many, constant World &u,
                       texture2d<float> a0, texture2d<float> b0, texture2d<float> a1, texture2d<float> b1) {
        ThunderMood m = thunderNow(u); float t = u.time.z; float2 look = s; bool water = s.y < 0; float shine = 1, ripple = 0, deep = 0;
        if (water) {
            deep = -s.y; float z = .030 / (deep + .0035);
            float2 w = float2(s.x * z * 26., z * 60.);
            float n1 = noise2(w * float2(1., 1.) + float2(t * .5, -t * 1.1)) - .5, n2 = noise2(w * float2(2.7, 2.3) + float2(-t * .8, -t * 1.7)) - .5;
            float calm = smoothstep(.35, .7, noise2(float2(s.x * z * 2.2 + 5., z * 5. - t * .03)));
            float gust = noise2(w * float2(1.6, 1.2) + float2(-t * 2.4, -t * 2.9)) - .5; calm *= 1 - m.wild;
            ripple = (n1 + n2 * .6) * mix(1., .25, calm) + gust * m.wild * 1.1; float rough = min(deep * 2.2, .10);
            look = float2(s.x + ripple * rough * .25, deep * 1.25 + .004 + abs(ripple) * rough + ripple * rough * .8);
            shine = mix(.78, .30, smoothstep(0., .2, deep)) * (.85 + .5 * ripple);
        }
        ThunderAir c = thunderAir(look, u.values.x, a0, b0, a1, b1);
        float un = look.x - 9. * floor(look.x / 9.), high = look.y * 1.1 * c.dist;
        float3 sky = thunderBehind(look, m);
        // The moon is behind the storm, on the right, and towns shine up from below.
        float towns = .35 + .65 * noise2(float2(un * 3.1, 4.));
        // Harder light: what is half in shadow gets darker.
        float4 lit = c.side * (.14 + 1.25 * c.side / max(c.a, .08));
        float3 above = float3(.070, .100, .150) * (1 - .55 * m.green) + float3(.020, .004, .050) * m.violet, right = float3(.080, .110, .155) * (1 - .6 * m.green) + float3(.045, .004, .060) * m.violet;
        float3 col = (lit.z * above + lit.y * right) * 1.25 + lit.x * float3(.006, .010, .018)
            + c.side.w * float3(.200, .108, .046) * towns * exp(-high * .55) + c.side.w * float3(.016, .022, .030) + c.inner * float3(.008, .011, .017);
        // The last light comes flat from the gap at the horizon.
        float turn_ = (8.05 - un) * .6981317, sx = sin(turn_), cz = cos(turn_), low = exp(-high * .16);
        float gapLit = max(sx, 0.) * lit.y + max(-sx, 0.) * lit.x + max(cz, 0.) * c.inner * .45 + max(-cz, 0.) * c.front * .55 + .22 * lit.w;
        col += gapLit * low * (float3(.56, .200, .070) * m.dusk + float3(.022, .120, .080) * m.green + float3(.185, .090, .205) * m.violet);
        col += c.inner * m.green * float3(.004, .050, .030);
        // Green light in the hail.
        float hail = exp(-pow((un - 3.12) / .42, 2.) - pow((look.y - .07) / .16, 2.)) + .45 * exp(-pow((un - 5.6) / .7, 2.) - pow((look.y - .05) / .10, 2.));
        col += float3(.016, .115, .080) * hail * (.35 + c.inner) * (.35 + .9 * m.green);
        col *= 1 / (1 + 2.2 * max(col.r, max(col.g, col.b)));
        col *= 1.75 + .60 * drama; sky *= .85 + .85 * drama;
        float3 flash = float3(0); float behind = 0;
        for (int i = 0; i < many; i++) {
            float4 h = hits[i]; if (h.w <= .002) continue;
            flash += tints[i] * h.w * thunderLit(c, look, h.xy, h.z, h.z > 20 ? 6.5 : 3.6);
            float2 o = float2(look.x - h.x - 9. * round((look.x - h.x) / 9.), look.y - h.y);
            behind += h.w * exp(-length(o * float2(1, .8)) * 3.2);
        }
        col += flash;
        sky += float3(.35, .45, .75) * behind * .22;
        // Air in between.
        float haze = 1 - exp(-c.dist * .020); float3 air = float3(.040, .062, .078) + float3(.09, .055, .028) * exp(-look.y * 14.) + float3(.3, .4, .7) * behind * .10;
        col = mix(col, air * c.a, haze * .75);
        float3 r = sky * (1 - c.a) + col;
        // Curtains of rain below the clouds, that pass from right to left.
        if (m.wet > .01 && drama > .5) {
            float x = un * 1.25 + t * .022 + look.y * .22, veil = smoothstep(.42, .80, noise2(float2(x, 3.)) * .75 + .35 * noise2(float2(x * 3.1, 8.)));
            veil *= (.62 + .38 * noise2(float2(un * 34. + look.y * 9. + t * .3, look.y * 2. + t * .5))) * smoothstep(.46, .10, look.y) * m.wet;
            r = mix(r, air * 1.15 + float3(.34, .42, .68) * behind * .34 + flash * .30, veil * .78);
        }
        // The far shore with its towns.
        float along = s.x - 9. * floor(s.x / 9.), land = .0035 + .010 * noise2(float2(along * 9., 2.)) + .0035 * noise2(float2(along * 70., 5.)) + .0022 * noise2(float2(along * 330., 8.));
        if (!water && s.y < land) r = float3(.006, .008, .011) + air * .12;
        float unit = 1 / u.frame.w, group = smoothstep(.45, .80, noise2(float2(along * 2.4, 11.)));
        for (int k = 0; k < 2; k++) {
            float cell = k == 0 ? .011 : .0047, id = floor(along / cell), h = hash2(float2(id, float(k) * 5. + 1.));
            if (h > mix(.10, .62, group)) continue;
            float2 o = float2(along - (id + .2 + .6 * hash2(float2(id, 7.))) * cell, s.y - (.0012 + .0030 * hash2(float2(id, 9.))));
            float3 lamp = mix(float3(1., .55, .20), float3(.80, .88, 1.), step(.75, hash2(float2(id, 3.)))) * (.5 + .9 * hash2(float2(id, 4.))) * (.85 + .15 * sin(t * (1. + 3. * h) + h * 40.));
            if (!water) r += lamp * exp(-dot(o, o) / (unit * unit * 1.3)) * (k == 0 ? 1.1 : .6);
            else { float wide = unit * 1.6 + deep * .035; float x = o.x + ripple * deep * .10; r += lamp * exp(-x * x / (wide * wide)) * exp(-deep * 15.) * (.22 + .5 * max(ripple, 0.)) * (k == 0 ? .75 : .35) * min(1., unit * 5. / wide); }
        }
        r += float3(.20, .105, .040) * group * exp(-abs(s.y) * 26.) * .42 * (water ? .5 : 1.);
        if (water) { r = r * shine + float3(.004, .007, .010); r += float3(.25, .32, .5) * behind * .05 * exp(-deep * 9.); }
        // Crests that the wind tears open.
        if (water && m.wild > .01) { float z = .030 / (deep + .0035), crest = noise2(float2(s.x * z * 60. + t * 2., z * 130. - t * 5.)); r += (float3(.10, .125, .15) + float3(.5, .6, .9) * behind * .25) * smoothstep(.80, .97, crest) * m.wild * smoothstep(.004, .05, deep); }
        if (wet > 0) {
            float rain = thunderRain(px, t, .10 + .16 * m.wild);
            r += rain * wet * (float3(.050, .062, .076) + (float3(.42, .50, .78) * behind * .5 + flash * .25) * drama);
            r = mix(r, air * .9 + flash * .18, wet * .16);
        }
        return r;
    }

    fragment float4 thunderBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], texture2d<float> a0 [[texture(1)]], texture2d<float> b0 [[texture(2)]], texture2d<float> a1 [[texture(3)]], texture2d<float> b1 [[texture(4)]]) {
        float2 g = globalPoint(in, u), s = thunderAt(g, u.time.z * .00125, u); float t = u.time.z;
        // Far lightning, softened to slow breaths of light.
        float4 hits[3]; float3 tints[3];
        for (int i = 0; i < 3; i++) {
            float slot = 17. + float(i) * 6., n = floor(t / slot + float(i) * .37), age = fract(t / slot + float(i) * .37) * slot; n += float(i) * 41.;
            float place = hash1(n + 2.) * 9.; bool far = abs(place - 8.05) < .75;
            float beat = smoothstep(0., 1.6, age) * exp(-max(age - 1.6, 0.) / 2.4) * (.8 + .2 * sin(age * 7. + n));
            hits[i] = float4(far ? 8.05 : place, far ? .25 : .18 + .3 * hash1(n + 5.), far ? 25.5 : 8.5, beat * .34); tints[i] = float3(.40, .50, .85);
        }
        float3 c = thunderLand(s, g, 0, 0, hits, tints, 3, u, a0, b0, a1, b1);
        float2 v = in.at - .5; c *= 1.30 * (1 - dot(v, v) * .45);
        return float4(c, 1);
    }
    """
}

extension World {
    fileprivate static let thunderBolts = """

    // Lightning is drawn from pieces: 512 for the channel, 16 branches of 64, and 48 twigs of 26. Each line is broken in the middle, again and again.
    float2 thunderBent(float2 a, float2 b, float t, float seed, float rough) {
        float2 e = b - a, n = float2(-e.y, e.x); float push = 0, along = 0, size = rough * .62, x = t;
        for (int l = 0; l < 9; l++) {
            float id = floor(x), f = x - id, tent = 1 - abs(f * 2 - 1);
            float2 h = hash22(float2(id + seed * 13.7, float(l) * 17.3 + seed)) - .5;
            float hard = hash1(id * 1.7 + seed * 5.1 + float(l) * 9.7); push += h.x * tent * size * (.45 + 1.9 * hard * hard * hard); along += h.y * tent * size * .5; x *= 2; size *= l < 2 ? .66 : .545;
        }
        return a + e * (t + along) + n * push;
    }
    struct ThunderPiece { float2 a, b; float when, size; int rank; };
    ThunderPiece thunderPiece(int j, float2 a, float2 b, float seed, float rough, float spread, float more = 0.) {
        ThunderPiece o; float2 e = b - a;
        if (j < 512) {
            float s = float(j) / 512.; o.a = thunderBent(a, b, s, seed, rough); o.b = thunderBent(a, b, s + 1. / 512., seed, rough);
            o.when = s; o.size = 1; o.rank = 0; return o;
        }
        int k = j < 1536 ? (j - 512) / 64 : ((j - 1536) / 26) / 3 % 16; float id = float(k) + seed * 3.1 + more;
        float s = .06 + .80 * (float(k) + hash1(id + .3)) / 16., side = hash1(id + 5.7) > .5 ? 1. : -1., far = (.10 + .34 * pow(hash1(id + 2.1), 1.6)) * spread * (1 - .45 * s);
        float2 p = thunderBent(a, b, s, seed, rough), q = p + turn(side * (.22 + .50 * hash1(id + 8.8))) * e * far;
        if (j < 1536) {
            float t = float((j - 512) % 64) / 64.; o.a = thunderBent(p, q, t, id, rough * .80); o.b = thunderBent(p, q, t + 1. / 64., id, rough * .80);
            o.when = s + t * far; o.size = .60 * pow(1 - t, .8) * (.45 + .55 * hash1(id + 6.6)); o.rank = 1; return o;
        }
        int m = (j - 1536) / 26; float id2 = float(m) * 1.7 + seed * 5.3 + more, t0 = .15 + .75 * hash1(id2 + 1.), t = float((j - 1536) % 26) / 26.;
        float2 c = thunderBent(p, q, t0, id, rough * .80), d = c + turn((hash1(id2 + 2.) > .5 ? 1. : -1.) * (.25 + .5 * hash1(id2 + 3.))) * (q - p) * (.2 + .5 * hash1(id2 + 4.));
        o.a = thunderBent(c, d, t, id2, rough * .85); o.b = thunderBent(c, d, t + 1. / 26., id2, rough * .85);
        o.when = s + t0 * far + t * far * .4; o.size = .30 * (1 - t) * (.5 + .5 * hash1(id2 + 6.)); o.rank = 2; return o;
    }
    // One piece as light. `grow`: how far the leader is, `power`: the strokes, `code`: how far away it is in km, or 100 for in front of everything.
    Dust thunderGlow(uint vid, ThunderPiece p, float grow, float power, float wide, float3 tint, float code, constant World &u) {
        float bright = 0, tip = grow - p.when;
        // The leader comes in steps, with a bright end.
        if (tip > 0) bright = p.rank == 0 ? .085 : .05;
        if (tip > 0 && grow < 1) bright += .34 * exp(-tip * 26.);
        bright += power * (p.rank == 0 ? 1. : p.rank == 1 ? .42 : .24) * (grow >= 1 ? 1. : 0.);
        float2 d = p.b - p.a; bright *= length(d) / (length(d) + .7) * 1.2; float w = max(wide * p.size, .75), dimmer = min(1., wide * p.size / .75);
        return piece(vid, (p.a + p.b) * .5, float2(length(d) * .5 + .35, w * 6.), d, float4(tint * bright * dimmer * 5.5, bright > .003 ? code : 0.), u);
    }
    // Branches end in the air, only the channel comes down.
    ThunderPiece thunderAired(ThunderPiece p, float low, float high) { if (p.rank > 0) p.size *= smoothstep(0., .16 * high, p.a.y - low); return p; }
    // The leader waits after each step.
    float thunderSteps(float x) { float n = 22.; float i = floor(x * n), f = x * n - i; return (i + smoothstep(.35, 1., f)) / n; }

    // Color.a: up to 99 a line this far away, 100 a line in front, 101 the same without white, 200 a round spark, 300 a drop.
    fragment float4 thunderDustLight(Dust in [[stage_in]], constant World &u [[buffer(0)]], texture2d<float> b0 [[texture(2)]]) {
        float code = in.color.a;
        if (code >= 199.) { float r = code > 299 ? abs(in.at.y) : length(in.at); return float4(in.color.rgb * exp(-r * r * 5.) * smoothstep(1., .75, max(abs(in.at.x), r)), 0); }
        float r = abs(in.at.y), core = exp(-r * r * 42.), halo = exp(-r * 5.2) * .13 * smoothstep(1., .7, r), l = max(in.color.r, max(in.color.g, in.color.b));
        // The core has a top, so that a brighter stroke glows more and is not a thicker line.
        float3 c = in.color.rgb * min(1., 5.5 / max(l, .001)) * halo + mix(in.color.rgb / max(l, .001), float3(1), code > 100.5 ? .06 : .72) * 2.4 * (1 - exp(-min(l, 5.) * core * .5)) * smoothstep(0., .25, r < 1 ? l : 0.);
        if (code < 99.) {
            float2 g = u.frame.xy + float2(in.position.x, u.frame.w * u.time.w - in.position.y) / u.time.w;
            float pan = u.kind.x == enter ? 0. : u.time.z * .005; float2 s = thunderAt(g, pan, u); s.y = abs(s.y);
            float4 b = b0.sample(thunderRound, thunderSpot(s)); float far = b.a / max(b.b, .02); far *= far * 42.;
            c *= mix(1., .20, smoothstep(.15, .85, b.b) * smoothstep(-1.2, .3, code - far));
        }
        return float4(c, 0);
    }
    """
    fileprivate static let thunderShows = """

    struct ThunderVeil { float4 side; float front, high; };
    ThunderVeil thunderVeil(float2 q, texture2d<float> a, texture2d<float> b) {
        constexpr sampler tile(filter::linear, address::repeat); q.x *= .5;
        float4 l = a.sample(tile, q), m = b.sample(tile, q); ThunderVeil v; v.side = l * l; v.front = m.r * m.r; v.high = m.g; return v;
    }
    // The close cloud, lit by a light at `l` (in screen heights from here, z towards us).
    float3 thunderNear(ThunderVeil v, float3 l, float3 tint, float reach) {
        float m = length(l) + 1e-3; float3 n = l / m; float4 k = float4(max(-n.x, 0.), max(n.x, 0.), max(n.y, 0.), max(-n.y, 0.));
        float lit = dot(k * k, v.side) + n.z * n.z * v.front; return tint * lit / (1 + m * m / (reach * reach));
    }
    float3 thunderCalm(ThunderVeil v) { return v.side.z * float3(.060, .082, .115) + v.side.y * float3(.040, .055, .078) + v.side.w * float3(.050, .034, .024) + v.front * float3(.008, .011, .016); }

    // How torn an edge is: threads along the wind, finer and finer.
    float thunderRag(float2 q, float t) {
        float2 w = float2(noise2(q * 2.3 + 4.), noise2(q * 2.1 + 17.)) - .5; q += w * .22;
        return .62 * fbm2(q * float2(2.6, 5.) - float2(t * .7, 0)) + .38 * fbm2(q * float2(8., 19.) + 7. - float2(t * 1.5, 0));
    }
    // Where the great strike meets the water.
    float2 thunderFoot(constant World &u) {
        bool here = length((u.frame.xy + u.frame.zw * .5 - u.origin.xy) / u.frame.w) < 1.02 && u.origin.y > u.frame.y && u.origin.y < u.frame.y + u.frame.w;
        return float2(u.origin.x + .03 * u.frame.w, here ? u.frame.y + .125 * u.frame.w : u.origin.y - .375 * u.frame.w);
    }
    // When the start's strike comes.
    constant float thunderBang = 5.6;
    // How bright its light is over all, at most three times and never white for long.
    float thunderBlast(float t) { return t < 0 ? 0. : .80 * exp(-t / .030) + .13 * step(.19, t) * exp(-(t - .19) / .05) + .09 * step(.36, t) * exp(-(t - .36) / .06) + .13 * exp(-t / .42); }

    fragment float4 thunderShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]],
                                texture2d<float> a0 [[texture(1)]], texture2d<float> b0 [[texture(2)]], texture2d<float> a1 [[texture(3)]], texture2d<float> b1 [[texture(4)]],
                                texture2d<float> va [[texture(5)]], texture2d<float> vb [[texture(6)]]) {
        float2 g = globalPoint(in, u); float t = u.time.x, high = u.frame.w; float2 to = (g - u.origin.xy) / high; float d = length(to);
        float mine = 1 - smoothstep(.2, 1.2, length((u.frame.xy + u.frame.zw * .5 - u.origin.xy) / high) - .5);
        int kind = u.kind.x;
        if (kind == away) {
            float cover = smoothstep(0., 1., t / 2.2), low_ = u.frame.y;
            ThunderVeil v = thunderVeil(g / 1080. * .8 + float2(-t * .05, t * .02), va, vb);
            float gone = smoothstep(0., .25, cover * 1.35 - (1 - v.high) * .6 - .1 + .35 * smoothstep(.7, 1., cover));
            if (gone <= 0) return float4(0, 0, 0, cover * .6);
            float4 hits[13]; float3 tints[13];
            ThunderMood m = thunderMood(t); float busy = m.wild;
            for (int i = 0; i < 8; i++) {
                ThunderHit h = thunderHit(i, t, u); float3 p = thunderPulse(h.age, h.seed); tints[i] = thunderPale(h.seed);
                float far = h.dist > 20 ? 1.5 : 1.;
                if (i < 3) hits[i] = float4(h.u, h.dist < 2 ? .45 : .16, max(h.dist, 3.2), p.y * (h.dist < 2 ? 4.2 * mix(1., .35, smoothstep(.20, .24, h.age - .3)) : 3.2) * far);
                else if (i == 3) { float x = saturate(h.age / 1.5); hits[i] = float4(h.u + mix(-.9, .9, x), .55, h.dist, h.age > 0 ? 1.5 * smoothstep(0., .15, h.age) * exp(-max(h.age - 1.2, 0.) / .3) * (.7 + .3 * sin(h.age * 47.) * sin(h.age * 31.)) : 0.); tints[i] = float3(.80, .60, 1.); }
                else hits[i] = float4(h.u, h.y, h.dist, p.y * (.9 + 1.4 * busy) * far);
            }
            // Glow that never quite stops deep in the three storms.
            for (int i = 0; i < 3; i++) {
                float n = noise2(float2(t * .7, float(i) * 9.)), k = noise2(float2(t * 9., float(i) * 5. + 2.)); float glow = (.25 + .9 * n * n + .9 * smoothstep(.55, .9, n) * k) * (.75 + 1.1 * m.wild);
                hits[8 + i] = i == 0 ? float4(2.7 + .5 * (noise2(float2(t * .21, 7.)) - .5), .40, 6.6, glow * .62) : i == 1 ? float4(5.2 + 1.2 * (noise2(float2(t * .17, 3.)) - .5), .30, 5.6, glow * .50) : float4(8.05, .27, 25., glow * 1.0);
                tints[8 + i] = i == 0 ? float3(.52, .62, 1.) : i == 1 ? float3(.46, .72, .92) : float3(.80, .66, .92);
            }
            // Sheet lightning beyond the horizon, always somewhere.
            for (int i = 0; i < 2; i++) {
                float slot = 3.1 + 1.6 * float(i), n = floor(t / slot + float(i) * .4), age = fract(t / slot + float(i) * .4) * slot; n = fmod(n, 887.) + float(i) * 53.;
                float3 p = thunderPulse(age - hash1(n + 2.) * (slot - 1.6), n * .37); float soft = p.y * (.5 + .5 * hash1(n + 4.));
                hits[11 + i] = float4(hash1(n + 6.) * 9., .10 + .12 * hash1(n + 7.), 21., soft * mix(2.1, 1.2, m.wild)); tints[11 + i] = mix(float3(.50, .60, 1.), float3(.95, .70, .75), hash1(n + 8.) * .6);
            }
            float wet = m.wet;
            float3 c = thunderLand(thunderAt(g, u.time.z * .005, u), g, 1, wet, hits, tints, 13, u, a0, b0, a1, b1);
            // The shelf goes over us: its torn underside hangs in from above, lit from inside.
            if (m.wild > .02) {
                float2 q = (g - u.all.xy) / high; float arch = .69 - .11 * sin(q.x * .8 + t * .006) - .05 * sin(q.x * 2.1 - t * .013), up = (g.y - low_) / high;
                float2 vq = float2(q.x * .42 - t * .012, 1.4 * sqrt(max(up - arch + .62, .01)) + t * .004); ThunderVeil n = thunderVeil(vq, va, vb);
                float hang = up - arch - (1 - m.wild) * .62 + (n.high - .5) * .13 + (thunderRag(q * float2(.5, .8), t * .06) - .5) * .55, body = smoothstep(-.02, .20, hang);
                if (body > 0) {
                    float3 dark = thunderCalm(n) * float3(1.05, 1.25, 1.20) + n.side.w * (float3(.035, .150, .100) * m.green + float3(.13, .065, .13) * m.violet) * exp(-hang * 3.);
                    float2 here = thunderAt(g, u.time.z * .005, u);
                    for (int i = 0; i < 9; i++) { if (hits[i].w <= .01) continue; float dx = hits[i].x - here.x; dx -= 9. * round(dx / 9.); dark += thunderNear(n, float3(dx, hits[i].y - here.y, -.30), tints[i] * hits[i].w * .60, .75); }
                    dark /= 1 + .7 * max(dark.r, max(dark.g, dark.b)); c = mix(c, dark, body * .96);
                }
            }
            float2 w = in.at - .5; c *= 1 - dot(w, w) * .45;
            float near = 1 - smoothstep(.9, 1.6, t / 2.2);
            c = mix(c, thunderCalm(v), near * .8);
            return float4(c * gone, max(gone, cover * .6));
        }
        if (kind == cut) {
            float b = smoothstep(0., .26, t), x = (g.x - u.frame.x - u.frame.z * .5) / high;
            float line = exp(-abs(x - .05 * (noise2(float2(g.y / 60., 3.)) - .5)) * 90.) * exp(-t / .07) * .8;
            return float4(float3(.5, .6, 1.) * line * (1 - b), b);
        }
        if (kind == enter) {
            float shake = t > thunderBang ? exp(-(t - thunderBang) / .35) * .010 : 0.; float2 move = shake * float2(sin(t * 61.), cos(t * 47.));
            // The wave of the strike bends what is behind it.
            float2 foot = (g - thunderFoot(u)) / high; float fd = length(foot * float2(1, 1.25)); float s = t - thunderBang, ring = s > 0 ? exp(-pow((fd - s * 2.9) / (.03 + s * .10), 2.)) * exp(-s / .55) : 0.;
            float2 q = g / high - u.all.xy / high + move - (fd > .01 ? foot / fd : float2(0)) * ring * .055;
            float2 far = u.all.zw / high; bool alone = u.all.z < u.frame.z + 4;
            // Where the front of the clouds is: from the left over everything, and a little from above.
            float lie = q.x + (far.y - q.y) * .42, whole = far.x + far.y * .42, e = saturate((t - .30) / 2.35);
            float front = mix(-.9, whole + 1.5, pow(e, 1.45)) ;
            // Pushed about, so that nobody sees it repeat.
            float2 vq = float2(q.x * .52 - t * .08, q.y * .52 + .04 * t) + .40 * float2(noise2(q * .55 + 3.), noise2(q * .47 + 9.));
            ThunderVeil v = thunderVeil(vq, va, vb), v2 = thunderVeil(vq * .55 + float2(.31 - t * .11, .4), va, vb);
            float x = front - lie, tall = v.high * .75 + v2.high * .45;
            float edge = x + (tall - .55) * 1.0 + (noise2(q * 1.3 + 5.) - .5) * .9 + (thunderRag(q * .8, t) - .5) * .9, cover = smoothstep(-.05, .42, edge);
            // First the light goes.
            float dark = .34 * smoothstep(0., .5, t) + .42 * smoothstep(-2.4, 0., x);
            float3 c = float3(0), veil = thunderCalm(v) * (.35 + .95 * noise2(q * .9 + float2(-t * .3, 2.)) + .8 * exp(-max(edge, 0.) * 1.3));
            veil += v.side.x * float3(.035, .075, .085) * exp(-max(x, 0.) * .9) + v.side.w * float3(.10, .085, .06) * exp(-max(edge, 0.) * 2.2);
            // Flickers in the front itself.
            for (int i = 0; i < 4; i++) {
                float at = 1.05 + float(i) * .52, seed = float(i) * 3.3 + 1.; float3 p = thunderPulse(t - at + .3, seed);
                float2 where_ = float2((.16 + .25 * float(i)) * far.x, far.y - .35 - .3 * hash1(seed)); if (alone) where_.x = (.2 + .2 * float(i)) * far.x;
                veil += thunderNear(v, float3(where_ - q, -.35), thunderPale(seed) * p.y * 1.9, .55);
            }
            // Behind the front stands the storm.
            float thin = smoothstep(2.5, 3.6, t), hole = smoothstep(.0, .35, thin * 1.5 - tall * .95);
            float again = smoothstep(thunderBang + .42, thunderBang + 1.05, t);
            if (thin > 0) {
                float4 hits[6]; float3 tints[6]; float2 here = thunderAt(g, 0, u);
                for (int i = 0; i < 4; i++) {
                    float seed = float(i) * 5.1 + 2.; float3 p = thunderPulse(t - 2.35 - float(i) * .30, seed); tints[i] = thunderPale(seed);
                    float2 at = i == 0 ? float2(2.7, .30) : i == 1 ? float2(5.3, .25) : i == 2 ? float2(8.05, .28) : float2(1., .4);
                    if (alone && i == 1) at = float2(2.3, .5);
                    hits[i] = float4(at, i == 2 ? 25. : i == 0 ? 6.4 : 6., p.y * (i == 2 ? 2.8 : 1.6));
                }
                float run = saturate((t - 3.40) / 1.0), head = u.all.x + u.all.z * run;
                hits[4] = float4(thunderAt(float2(head, g.y), 0, u).x, .56, 6.5, 1.5 * smoothstep(3.35, 3.5, t) * exp(-max(t - 4.4, 0.) / .16)); tints[4] = float3(.74, .66, 1.);
                hits[5] = float4(thunderAt(u.origin.xy, 0, u).x, .45, 4., min(thunderBlast(s), .42) * 4.2 + .6 * smoothstep(5.05, 5.6, t) * step(s, 0.)); tints[5] = float3(.66, .74, 1.);
                float hush = 1 - .45 * smoothstep(4.85, 5.2, t) * step(s, 0.);
                c = thunderLand(here + move * .6 - (fd > .01 ? foot / fd : float2(0)) * ring * .035, g, 1, thin * .8, hits, tints, 6, u, a0, b0, a1, b1) * hush;
                // The water below the strike is lit, in long broken lines.
                if (here.y < 0 && s > 0) {
                    float power = exp(-s / .13) + .7 * step(.19, s) * exp(-(s - .19) / .08) + .5 * step(.36, s) * exp(-(s - .36) / .09) + .16 * exp(-s / .5);
                    float deep = -here.y, wave = noise2(float2(foot.x * 9. / (.05 + deep), deep * 900. / (1. + deep * 14.) - t * 3.)); wave = smoothstep(.35, .85, wave);
                    c += float3(.50, .64, 1.) * min(power, .7) * (exp(-abs(foot.x) / (.05 + deep * .55)) * (.12 + 1.1 * wave) + .10 * wave * exp(-foot.x * foot.x * 2.));
                }
            }
            // After the strike the near cloud is there again, and is torn open.
            float shut = max(1 - hole, 0.);
            float open = 0, gap = 0;
            if (s > .15) {
                float go = saturate((s - .15) / 2.25), R = -.35 + pow(go, 1.9) * (u.origin.z / high + 1.3);
                float2 tq = q * .78 - to * go * .22 - float2(t * .10, 0); ThunderVeil w = thunderVeil(tq + float2(.2, .1), va, vb);
                float2 a = d > 1e-3 ? to / d : float2(0); float arms = (noise2(a * 2.4 + float2(9., 5. + s * .6)) - .5) * 1.0;
                float rag = thunderRag(q * .75, t) - .5; gap = d - R + (w.high - .5) * .42 + rag * 1.7 + arms * .45 * min(d, 1.5);
                open = smoothstep(.36, -.20, gap);
                float body = smoothstep(1.25, .15, gap) * again;
                float3 torn = thunderCalm(w) * 1.1 + thunderNear(w, float3(-to, .30), float3(.58, .70, 1.) * (.9 * exp(-s / .6) + .18 + thunderBlast(s) * 1.6), 1.0);
                torn += float3(.55, .68, 1.) * exp(-abs(gap - .10) * 6.) * (.35 + rag) * .75 * exp(-s / 1.3) * smoothstep(-.2, .45, R) * (.3 + 1.2 * w.side.x + 1.2 * w.side.y);
                c = mix(c, torn, body);
            }
            c = mix(c, veil, shut);
            float a = max(cover, dark); c = c * cover;
            // The flash: white only here, and only for a moment.
            float white = thunderBlast(s);
            float2 stem = float2(foot.x - .05, min(foot.y, 0.)); float close = exp(-dot(stem, stem) * 1.1); c += mix(float3(.30, .38, .62), float3(.95, .97, 1.), close) * white * mix(.24, 1.25, close);
            c += float3(.62, .74, 1.) * ring * (.20 + .5 * tall) * .55;
            float keep = 1 - open; float last = 1 - smoothstep(7.9, 8.25, t);
            return float4(c * keep * last, a * keep * last);
        }
        if (kind == wake) {
            // Two flashes, and the storm goes apart to the sides.
            float go = saturate((t - .25) / 1.9), R = -.4 + pow(go, 1.6) * (u.origin.z / high + 1.4);
            ThunderVeil v = thunderVeil(g / 1080. * .8 - to * go * .22 + .3, va, vb); float rag = thunderRag(g / 1080. * .75, t) - .5;
            float gap = d - R + (v.high - .5) * .42 + rag * 1.7, open = smoothstep(.36, -.20, gap); if (open >= 1) return float4(0);
            float blast = thunderBlast(t - .12); float4 hits[1] = { float4(thunderAt(u.origin.xy, u.time.z * .005, u).x, .4, 5., blast * 4.5) }; float3 tints[1] = { float3(.66, .74, 1.) };
            float3 c = thunderLand(thunderAt(g, u.time.z * .005, u), g, 1, .3, hits, tints, 1, u, a0, b0, a1, b1);
            float3 torn = thunderCalm(v) + thunderNear(v, float3(-to, .12), float3(1., .82, .64) * (.28 + go * .45) + float3(.5, .6, 1.) * blast, 1.1);
            torn += float3(1., .82, .60) * exp(-abs(gap - .10) * 6.) * (.35 + rag) * .40 * (.3 + 1.2 * v.side.x + 1.2 * v.side.y);
            c = mix(c, torn, smoothstep(1.25, .2, gap) * smoothstep(.1, .5, t)) + float3(.5, .6, .9) * blast * .35 * exp(-d);
            float last = 1 - smoothstep(2.5, 2.9, t); return float4(c, 1) * (1 - open) * last;
        }
        // From here on the desktop stays in sight.
        float2 at = in.at; float3 light = float3(0); float cover = 0;
        if (kind == ping) {
            float2 a = u.from.xy, b = u.origin.xy; float l = toLine(g, a, b);
            float in_ = smoothstep(0., .05, t) * exp(-t / .38);
            float3 p = thunderPulse(t + .22, 4.); float box = toBox(g - b, u.from.zw, 12.);
            cover = .50 * in_ * exp(-l / 60.) + .42 * in_ * exp(-abs(box) / 40.);
            light = float3(.40, .52, 1.) * (exp(-l / 46.) * .16 * p.x + smoothstep(3., 0., box) * p.y * .10 + exp(-max(box, 0.) / 40.) * step(0., box) * p.y * .42);
            return float4(light, cover * smoothstep(1.5, 1.0, t));
        }
        bool bad = kind == alert; float all = bad ? 3.4 : kind == act ? 3.4 : 3.4;
        float in_ = smoothstep(0., .22, t) * (1 - smoothstep(all - 1.3, all, t));
        // A bank of cloud hangs in from above.
        ThunderVeil v = thunderVeil(g / 1080. * float2(.85, 1.05) + float2(-t * .035, .25), va, vb);
        float bank = (1 - at.y) - (bad ? .30 : .26) * (.25 + .75 * smoothstep(0., .5, t)) * (1 - .8 * smoothstep(all - 1.2, all, t)), thick = smoothstep(.10, -.10, bank + (v.high - .5) * -.42);
        float base = (bad ? .52 : .46) * in_;
        float2 mid = (g - u.frame.xy) / high - float2(.5 * u.frame.z / high, 0);
        float3 c = thunderCalm(v);
        if (bad) {
            float beat = 0; for (int k = 0; k < 3; k++) { float a = t - .12 - float(k) * .62; beat += a > 0 ? smoothstep(0., .03, a) * exp(-a / .20) * (1 - .22 * float(k)) : 0.; }
            float2 h = (at - float2(.5, .90)) * float2(u.frame.z / high, 1); float halo = exp(-pow(h.x / .55, 2.) - pow((h.y + .05 + h.x * h.x * .16) / .055, 2.));
            c = c * float3(.9, .5, .5) + thunderNear(v, float3(mid.x * -1., at.y < 0 ? 0. : .85 - at.y, -.25), float3(1., .10, .07) * (beat * 1.1 + .22), .8);
            light = float3(1., .11, .08) * halo * beat * (.32 + .2 * mine) * (.6 + .8 * v.high);
        } else {
            float when = kind == act ? .18 : .22 + .16 * hash1(float(u.count.z) * 3.7 + 1.) * (1 - mine); float3 p = thunderPulse(t - when + .3 - .12, 7. + float(u.count.z) * (1 - mine));
            float x = mine > .5 ? (u.origin.x - g.x) / high : -mid.x + (hash1(float(u.count.z) + 4.) - .5) * .8;
            c += thunderNear(v, float3(x, at.y - .80, .28), float3(.60, .70, 1.) * p.y * (kind == act ? 1.7 : 1.5) * mix(.6, 1., mine), .55);
            light = float3(.45, .56, .95) * p.y * .16 * mix(.5, 1., mine) * exp(-abs(x) * 1.6);
            if (kind == act) {
                float s = t - .36; if (s > 0) { float r = exp(-pow((length((g - thunderFoot(u)) / high) - s * 1.5) / (.012 + s * .05), 2.)) * exp(-s / .28); light += float3(.6, .72, 1.) * r * .75 * (.12 + 1.5 * v.high * v.high); }
                }
            if (mine > .3) { float2 f = (g - thunderFoot(u)) / high; light += float3(.6, .72, 1.) * p.y * mine * (.75 * exp(-length(f) * 9.) + .5 * exp(-abs(f.y) * 40. - abs(f.x) * 5.)); }
            // The edges of the windows catch it.
            for (int i = 0; i < min(u.count.x, 16); i++) {
                float box = abs(toBox(g - windows[i].xy, windows[i].zw, 12.)); if (box > 12) continue;
                light += float3(.6, .72, 1.) * exp(-box / 1.6) * p.y * .8 * exp(-abs(x) * 1.3) * step(windows[i].y, g.y);
            }
        }
        cover = max(base * (.75 + .25 * at.y), thick * .93 * in_);
        return float4(c * thick * .93 * in_ + light, cover);
    }

    vertex Dust thunderDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float t = u.time.x, high = u.frame.w; int i = int(iid), kind = u.kind.x; float2 low = u.frame.xy; Dust none = piece(vid, float2(0), float2(1), float2(1, 0), float4(0), u);
        if (u.kind.y == 2) return thunderPanelDust(vid, i, u, marks);
        float2 o = u.origin.xy - low; float mine = length((u.frame.xy + u.frame.zw * .5 - u.origin.xy) / high) < 1.02 ? 1. : 0.;
        const int one = 2816; bool line = i < 15872;
        int bolt = i < 4 * one ? i / one : 4 + (i - 4 * one) / 1536, j = i < 4 * one ? i % one : (i - 4 * one) % 1536;
        if (kind == away) {
            if (line) {
                bool mirror = bolt > 3; ThunderHit h = thunderHit(mirror ? bolt - 4 : bolt, t, u); if (h.age < 0 || h.age > 2.6) return none;
                float3 p = thunderPulse(h.age, h.seed); float pan = u.time.z * .005;
                if (bolt == 3) {
                    // Crawlers: slow, long, with much more branches.
                    float grow = saturate(h.age / 1.35), side = hash1(h.seed + 2.) > .5 ? 1. : -1.;
                    float2 a = thunderOn(float2(h.u - side * 1.25, .42 + .22 * hash1(h.seed + 1.)), pan, u), b = thunderOn(float2(h.u + side * 1.25, .44 + .25 * hash1(h.seed + 3.)), pan, u);
                    if (max(a.x, b.x) < -900 || min(a.x, b.x) > u.frame.z + 900) return none;
                    ThunderPiece q = thunderPiece(j, a, b, h.seed, .24, .75); q.size *= smoothstep(.34, .52, q.a.y / high); float old = max(grow - q.when, 0.);
                    float power = h.age > 1.35 ? (exp(-(h.age - 1.35) / .10) + .5 * step(1.62, h.age) * exp(-(h.age - 1.62) / .09)) : 0.;
                    Dust z = thunderGlow(vid, q, min(grow, .999), 0, 1.5, float3(.85, .66, 1.), 5.2, u); float k = (.35 + 1.4 * exp(-old * 5.)) * exp(-max(h.age - 1.35, 0.) / .25) + power * 2.4 * (q.rank == 0 ? 1. : .5);
                    z.color.rgb *= k; return z;
                }
                float2 a = thunderOn(float2(h.u + (hash1(h.seed + 1.) - .5) * (bolt % 4 == 1 ? 1.7 : .5), h.dist > 20 ? .16 : min(.86, 3.4 / h.dist + .22)), pan, u), b = thunderOn(float2(h.u, h.dist < 2 ? -.055 : .004), pan, u);
                if (max(a.x, b.x) < -500 || min(a.x, b.x) > u.frame.z + 500) return none;
                float near = clamp(4.6 / h.dist, .28, 1.8), grow = h.age < .3 ? thunderSteps(p.z) * .985 : 1.;
                ThunderPiece q = thunderPiece(j, a, b, h.seed, .40, h.dist < 2 ? 1.35 : 1.); if (h.dist < 2) q = thunderAired(q, b.y + .10 * high, high); float w = 1.25 * clamp(near, .6, 1.5), dim = 1; float3 tint = thunderPale(h.seed);
                if (h.dist > 9) tint = mix(tint, float3(1., .74, .60), .45);
                if (mirror) {
                    float shore = b.y; float2 m = (q.a + q.b) * .5; float deep = (m.y - shore) * .8;
                    // Broken by the waves, and gone near us.
                    float wave = (noise2(float2(deep * .35 + h.seed, u.time.z * 3.)) - .5) * (4. + deep * .10);
                    q.a = float2(q.a.x + wave, shore - (q.a.y - shore) * .8); q.b = float2(q.b.x + wave, shore - (q.b.y - shore) * .8); w = w * 1.5 + deep * .012; dim = .13 * exp(-deep / (high * .16)) * (hash1(floor(deep / 2.5)) > .35 ? 1. : .25);
                }
                // A flash where it meets the ground.
                if (j > 2813 && !mirror) { float k = j == 2814 ? 1. : 3.4; return piece(vid, b, float2(20. * k * k, 15. * k) * near, float2(1, 0), float4(tint * p.x * (j == 2814 ? 2. : .35), 200), u); }
                if (q.rank == 0 && h.dist < 20) tint *= smoothstep(0., .07, q.when);
                Dust z = thunderGlow(vid, q, grow, p.x * dim, w, tint, h.dist, u); if (mirror && h.age < .3) z.color.rgb *= .2; z.color.rgb *= smoothstep(1.3, .6, h.age); return z;
            }
            // Near drops.
            int k = i - 15872; float wet = thunderMood(t).wet, lean = .10 + .16 * thunderMood(t).wild; if (float(k) > 3100. * wet || t < 1.5) return none;
            float h1 = hash1(float(k) + .5), h2 = hash1(float(k) + 77.), z = mix(.35, 1., h2), fall = fract(h1 * 7. + u.time.z * (1.5 + .5 * h1) * z);
            float2 at = float2((hash1(floor(h1 * 7. + u.time.z * (1.5 + .5 * h1) * z) * .13 + float(k)) * 1.2 - .1) * u.frame.z, high * (1.08 - 1.2 * fall)); at.x -= at.y * lean;
            return piece(vid, at, float2(13. + 22. * z, .8 + .5 * z), float2(lean, 1), float4(float3(.055, .066, .082) * z, 300), u);
        }
        if (kind == enter) {
            float s = t - thunderBang;
            float2 foot = thunderFoot(u) - low;
            if (bolt < 4 && line && t >= 4.95) {
                if (s > 1.1) return none;
                // The one great strike: a thin channel with very many branches, a weaker second one, their glow and their picture in the water.
                float top = u.all.w > high * 1.5 ? min(u.all.y + u.all.w - low.y + 60., foot.y + 2.1 * high) : high * 1.10; bool second = bolt == 1;
                float2 a = float2(foot.x + (second ? -.46 : .20) * high, top), b = second ? foot + float2(-.60, .078) * high : foot;
                float grow = s < 0 ? thunderSteps(saturate((t - 4.95) / .65)) * .985 : 1.; if (second && s < 0) grow *= .6;
                float power = s < 0 ? 0. : exp(-s / .10) + .75 * step(.19, s) * exp(-(s - .19) / .07) + .6 * step(.36, s) * exp(-(s - .36) / .08) + .35 * exp(-s / .28); float left = smoothstep(.95, .55, s);
                float3 tint = float3(.52, .62, 1.);
                if (bolt == 2) return j < 512 ? none : thunderGlow(vid, thunderAired(thunderPiece(j, a, b, 3.7, .36, .95, 40.), foot.y + .08 * high, high), grow, power * 1.7, 1.2, tint * left, 100, u);
                if (bolt == 3 && j >= 1536) {
                    int k = j - 1536; if (s < 0 || k >= 210) return none;
                    if (k < 200) {
                        bool wide_ = k >= 150; float x = wide_ ? (float(k - 150) + .5) / 50. : (float(k) + .5) / 150., size = (wide_ ? .30 : .075) * high;
                        return piece(vid, thunderBent(a, b, x, 3.7, .36), float2(size), float2(1, 0), float4(tint * min(power, .55) * (wide_ ? .012 : .024), 200), u);
                    }
                    // The flash on the water.
                    float n = float(k - 200) / 10., out = 1 - n; return piece(vid, foot, float2(.02 + .50 * n * n, .012 + .085 * n) * high, float2(1, 0), float4(mix(float3(1.), tint, n) * min(power, .7) * (.10 + 1.3 * out * out), 200), u);
                }
                ThunderPiece q = thunderPiece(j, a, b, second ? 8.1 : 3.7, .36, second ? 1.0 : 1.35); if (bolt != 3) q = thunderAired(q, foot.y + .08 * high, high);
                if (bolt == 3) {
                    if (s < 0) return none; float deep = ((q.a.y + q.b.y) * .5 - foot.y) * .8; if (deep > foot.y + 20.) return none;
                    float wave = (noise2(float2(deep * .22, t * 5.)) - .5) * (5. + deep * .22) + (noise2(float2(deep * .05, t * 2.)) - .5) * deep * .3;
                    q.a = float2(q.a.x + wave, foot.y - (q.a.y - foot.y) * .8); q.b = float2(q.b.x + wave, foot.y - (q.b.y - foot.y) * .8);
                    return thunderGlow(vid, q, 1, power * .55 * (hash1(floor(deep / 3.)) > .4 ? 1. : .15), 1.7 + deep * .010, tint * left, 100, u);
                }
                return thunderGlow(vid, q, grow, min(power, 1.) * (second ? .9 : 2.8), second ? .85 : 1.05, tint * left, 100, u);
            }
            if (bolt < 6 && line && t < 4.95) {
                // The crawler over all screens, as one part for each screen. The parts beside this one reach over its edges.
                float age = t - 3.40; if (age < 0) return none;
                int which = bolt < 2 ? 0 : bolt == 2 || bolt == 4 ? -1 : 1, line_ = bolt == 1 || bolt > 3 ? 1 : 0;
                float many = max(1., round(u.all.z / u.frame.z)), part = floor((u.frame.x + u.frame.z * .5 - u.all.x) / u.all.z * many) + float(which); if (part < 0 || part >= many) return none;
                float rise = line_ == 0 ? .76 : .61, l = u.all.x - low.x, x0 = part / many, x1 = (part + 1.) / many;
                float2 pa = float2(l + u.all.z * x0, high * (rise + .16 * (hash1(part + float(line_) * 7.) - .5))), pb = float2(l + u.all.z * x1, high * (rise + .16 * (hash1(part + 1. + float(line_) * 7.) - .5)));
                float head = (min(age / 1.0, 1.5) - x0) * many - (line_ == 1 ? .30 : 0.); if (head <= 0) return none;
                ThunderPiece q = thunderPiece(j, pa, pb, 5.5 + part * 1.7 + float(line_) * 9.1, .25, 1.6); if (head < q.when) return none; float old = head - q.when;
                Dust z = thunderGlow(vid, q, min(head, .999), 0, line_ == 0 ? 2.6 : 1.5, float3(.78, .66, 1.), 100, u);
                float again = step(1.10, age) * exp(-(age - 1.10) / .10) + .6 * step(1.27, age) * exp(-(age - 1.27) / .08);
                z.color.rgb = float3(.78, .66, 1.) * 5.5 * q.size * ((.75 * exp(-old * 1.6) + .8 * exp(-old * 9.) + .10) * exp(-max(age - 1.0, 0.) / .16) + again * 1.0) * (line_ == 0 ? .8 : .45); return z;
            }
            int k = (i - 4 * one); if (k < 0) return none; float h1 = hash1(float(k) + .5), h2 = hash1(float(k) * 1.3 + 77.), h3 = hash1(float(k) * .7 + 31.);
            if (k < 3600) {
                // Spray thrown up from the water, and sparks in it.
                if (k < 2300) {
                    float life = .45 + .75 * h3; if (s < .01 || s > life) return none; float side = (h1 * 2 - 1), up = (1 - .55 * abs(side)) * (.25 + 1.25 * h2 * h2) * high, x = side * (.10 + .75 * h3) * .55 * high;
                    float2 v = float2(x, up * 1.15), p = foot + float2(side * .012 * high, 0) + v * (1 - exp(-s * 2.2)) / 2.2 - float2(0, .95 * high * s * s), speed = v * exp(-s * 2.2) - float2(0, 1.9 * high * s); if (p.y < foot.y - .03 * high) return none;
                    float lit = .16 + thunderBlast(s) * 2.2 + .5 * exp(-s / .12); return piece(vid, p, float2(max(1.4, length(speed) * .007), .8 + 1.1 * h2), speed, float4(float3(.66, .78, 1.) * lit * (1 - s / life), 200), u);
                }
                float life = .5 + 1.3 * h3; if (s < 0 || s > life || h2 < .30) return none; float a = h1 * 6.2831853, v = (.06 * h3 + 3.4 * h2 * h2 * h2 * (.35 + 1.3 * noise2(float2(cos(a), sin(a)) * 4. + 7.))) * high, slow = 1.6;
                float2 way = float2(cos(a), abs(sin(a)) * .9 + .1), p = foot + way * v * (1 - exp(-s * slow)) / slow - float2(0, .55 * high * s * s), speed = way * v * exp(-s * slow) - float2(0, 1.1 * high * s);
                float heat = 1 - s / life; return piece(vid, p, float2(max(1.6, length(speed) * .010), 1.1 + .8 * h3), speed, float4(mix(warmth(heat), float3(.7, .8, 1.), smoothstep(.75, 1., heat)) * heat * 2.6 * smoothstep(.02, .16, s), 200), u);
            }
            // Dust and leaves in the gust, then rain.
            k -= 3600; float gust = smoothstep(.05, .5, t) * smoothstep(3.0, 2.2, t), z = mix(.3, 1., h2);
            if (k < 1500) {
                if (gust <= 0) return none; float run = h1 * 1.3 + (t * (.55 + .7 * z)); float2 p = float2(fract(run) * 1.3 - .15, h3 + .05 * sin(t * 5. + h1 * 40.) - .10 * fract(run)) * u.frame.zw;
                return piece(vid, p, float2(10. + 46. * z * z, .7 + 1.0 * z), float2(1., -.10 + .22 * cos(t * 5. + h1 * 40.)), float4(float3(.30, .29, .26) * gust * z * .8, 300), u);
            }
            float wet = smoothstep(2.4, 3.4, t) * smoothstep(6.6, 5.9, t); if (wet <= 0 || h3 > .45) return none;
            float fall = h1 * 7. + t * (1.6 + .5 * h1) * z; float2 at = float2((hash1(floor(fall) * .13 + float(k)) * 1.3 - .1) * u.frame.z, high * (1.08 - 1.2 * fract(fall))); at.x -= at.y * .22;
            return piece(vid, at, float2(16. + 26. * z, .8 + .6 * z), float2(.22, 1), float4((float3(.07, .085, .105) + float3(.6, .7, 1.) * thunderBlast(s)) * z * wet, 300), u);
        }
        if (kind == ping) {
            float2 a = u.from.xy - low, b = o; if (bolt > 2 || !line) {
                int k = i - 15872; if (k < 0 || k > 900) return none; float h1 = hash1(float(k) + .5), h2 = hash1(float(k) + 77.), life = .3 + .5 * h2, s = t - .1; if (s < 0 || s > life) return none;
                float2 half_ = u.from.zw, c = float2(h1 * 2 - 1, step(.5, fract(h1 * 13.)) * 2 - 1); if (fract(h1 * 29.) > .6) c = c.yx;
                float2 p = b + c * half_, v = c * half_ * .5 * h2 + float2(0, 60.) ; p += v * s - float2(0, 420. * s * s); float heat = 1 - s / life;
                return piece(vid, p, float2(2. + 5. * heat, 1.2), v - float2(0, 840. * s), float4(mix(float3(.4, .5, 1.), float3(1), heat) * heat * 1.5, 200), u);
            }
            float seed = 2.3 + float(bolt) * 4.1 + floor(t / .085), power = 0; if (t > .50) return none;
            if (bolt < 2) { if (j > 1535) return none; power = exp(-t / .13) * (bolt == 0 ? .8 : .35); if (length(b - a) < 60) return none; return thunderGlow(vid, thunderPiece(j, a, b, seed, .34, .55), 1, power, bolt == 0 ? 2.6 : 1.4, float3(.50, .62, 1.), 100, u); }
            // Around the window.
            if (j > 1023) return none; int side = j / 256; float2 half_ = u.from.zw, c0 = side == 0 ? float2(-1, 1) : side == 1 ? float2(1, 1) : side == 2 ? float2(1, -1) : float2(-1, -1), c1 = side == 0 ? float2(1, 1) : side == 1 ? float2(1, -1) : side == 2 ? float2(-1, -1) : float2(-1, 1);
            float x = float(j % 256) / 256.; ThunderPiece q; q.a = thunderBent(b + c0 * half_, b + c1 * half_, x, seed + float(side), .05); q.b = thunderBent(b + c0 * half_, b + c1 * half_, x + 1. / 256., seed + float(side), .05); q.when = 0; q.size = 1; q.rank = 0;
            return thunderGlow(vid, q, 1, exp(-t / .16) * .8, 1.7, float3(.50, .62, 1.), 100, u);
        }
        if (kind == alert) {
            // Red sprites: many threads down from a halo, short and faint, three times.
            if (i >= 24 * 256 * 3 || u.frame.z < 1) return none; if (i >= 18000) return none;
            int beat = i / 6144, m = i % 6144, thread_ = m / 256, k = m % 256; float age = t - .12 - float(beat) * .62; if (age < 0 || age > .75) return none;
            float seed = float(thread_) + float(beat) * 31. + float(u.count.z) * 7., x = mix((float(thread_) + hash1(seed)) / 24. * 2 - 1, floor(hash1(seed + 8.) * 5.) / 2.5 - .8 + .16 * (hash1(seed + 9.) - .5), .65), wide = u.frame.z * .23;
            float2 a = float2(u.frame.z * .5 + x * wide, high * (.92 - .15 * x * x - .05 * hash1(seed + 12.))), b = a + float2(x * wide * .75 * (hash1(seed + 4.) - .1), -high * (.16 + .38 * hash1(seed + 2.)) * (1 - .45 * x * x)); float s = float(k) / 256.;
            ThunderPiece q; q.a = thunderBent(a, b, s, seed, .13); q.b = thunderBent(a, b, s + 1. / 256., seed, .13); q.when = s * .9; q.rank = 0; q.size = (1 - .7 * s) * (.5 + .8 * hash1(seed + 6.));
            float bead = .55 + .9 * pow(noise2(float2(s * 26., seed)), 2.); float3 tint = mix(float3(1., .13, .10), float3(.52, .20, .95), smoothstep(.45, 1., s));
            return thunderGlow(vid, q, 1.2, step(q.when, age / .10) * exp(-age / .17) * bead * .62 * (1 - .22 * float(beat)), 2.2, tint, 101, u);
        }
        if (kind == done || kind == act) {
            if (!line || bolt > 1) {
                int k = i - 15872; if (k < 0 || k > 1600 || mine < .5) return none; float s = t - .37, h1 = hash1(float(k) + .5), h2 = hash1(float(k) + 77.), life = .35 + .8 * hash1(float(k) + 9.); if (s < 0 || s > life || h2 < .25) return none;
                float a = h1 * 6.2831853, v = (.04 * h1 + 1.5 * h2 * h2 * h2) * high * (kind == act ? 1. : .6); float2 way = float2(cos(a), abs(sin(a)) * .9 + .1), p = thunderFoot(u) - low + way * v * (1 - exp(-s * 2.)) * .5 - float2(0, .6 * high * s * s), speed = way * v * exp(-s * 2.) - float2(0, 1.2 * high * s); float heat = 1 - s / life;
                return piece(vid, p, float2(max(1.5, length(speed) * .009), 1.2), speed, float4(mix(warmth(heat), float3(.7, .8, 1.), smoothstep(.7, 1., heat)) * heat * 2., 200), u);
            }
            float when = kind == act ? .18 : .22 + .16 * hash1(float(u.count.z) * 3.7 + 1.) * (1 - mine), seed = 7. + float(u.count.z) * (1 - mine), age = t - when + .18; if (age < 0 || age > 1.6) return none;
            float3 p = thunderPulse(age, seed); if (mine < .5 && bolt == 1) return none;
            float x = mine > .5 ? o.x : u.frame.z * .5 - (hash1(float(u.count.z) + 4.) - .5) * .8 * high * -1.; float2 b = mine > .5 ? thunderFoot(u) - low : float2(x, -20), a = float2(x + (bolt == 0 ? .16 : -.30) * high, high * 1.06); if (bolt == 1) b = mix(a, b, .8) + float2(-.14, 0) * high;
            float grow = age < .3 ? thunderSteps(p.z) * .985 : 1.;
            ThunderPiece q = thunderPiece(j, a, b, seed + float(bolt) * 3.3, .38, 1.2); if (bolt == 1 && q.rank == 0) q.size *= smoothstep(1., .45, q.when);
            return thunderGlow(vid, q, grow, p.x * (bolt == 0 ? 1.7 : .6) * mix(.55, 1., mine), (bolt == 0 ? kind == act ? 1.1 : 1.0 : .8) * mix(.8, 1., mine), float3(.54, .64, 1.), 100, u);
        }
        return none;
    }
    """
}

extension World {
    /// Where the storms stand on the live screen: the middle of the foot from 0 to 1, how wide in screen heights, and whether there is room for a third line.
    fileprivate static func thunderPlaces(_ count: Int, _ size: CGSize) -> [(x: CGFloat, y: CGFloat, wide: CGFloat, column: CGFloat, lines: Int)] {
        let count = min(count, 12), rows = count <= 3 ? 1 : count <= 8 ? 2 : 3
        guard count > 0 else { return [] }
        let feet: [CGFloat] = rows == 1 ? [0.30] : rows == 2 ? [0.520, 0.178] : [0.600, 0.362, 0.124]
        var all: [(x: CGFloat, y: CGFloat, wide: CGFloat, column: CGFloat, lines: Int)] = [], left = count
        for row in 0..<rows {
            let here = left / (rows - row), column = 0.96 / CGFloat(here), most: CGFloat = rows == 1 ? (count == 1 ? 1.16 : count == 2 ? 0.86 : 0.58) : rows == 2 ? (row == 0 ? 0.52 : 0.50) : 0.335
            for index in 0..<here {
                let shift = CGFloat(World.seed("\(row) \(index)") - 0.5) * 0.02
                all.append((0.02 + column * (CGFloat(index) + 0.5) + (count > 1 ? shift : 0), feet[row], min(most, column * size.width / size.height * 1.02), column, rows == 3 ? 2 : 3))
            }
            left -= here
        }
        return all
    }
    /// The AIs, or as many as a check wants to see.
    private static func thunderSessions(_ content: Board.Content, _ power: Power) -> [Agents.Session] {
        guard let count = (power as? ThunderPower)?.shown, !content.sessions.isEmpty else { return content.sessions }
        return (0..<count).map { index in
            let one = content.sessions[index % content.sessions.count]
            return Agents.Session(id: "\(one.id)\(index)", title: one.title, project: one.project, state: one.state, date: one.date, helpers: one.helpers, left: one.left, isWaiting: one.isWaiting, progress: one.progress, doing: one.doing)
        }
    }
    fileprivate static func thunderMarks(_ place: Place, _ content: Board.Content, _ power: Power, _ size: CGSize) -> [SIMD4<Float>] {
        guard place == .panel else { return [] }
        let now = CACurrentMediaTime(), struck = (power as? ThunderPower)?.struck ?? [:]
        let sessions = thunderSessions(content, power)
        return zip(sessions, thunderPlaces(sessions.count, size)).flatMap { one, at -> [SIMD4<Float>] in
            let state: Float = one.isWaiting ? 3 : one.state == .working ? 0 : one.state == .finished ? 1 : 2
            return [SIMD4(state, Float(one.progress ?? -1), Float(min(999, struck[one.id].map { now - $0 } ?? 999)), Float(one.helpers)), SIMD4(seed(one.id), Float(at.x), Float(at.y), Float(at.wide))]
        }
    }
    fileprivate static func thunderWords(_ canvas: Canvas, _ content: Board.Content, _ power: Power) {
        let u = canvas.unit, w = canvas.size.width, h = canvas.size.height
        var content = content
        content.sessions = thunderSessions(content, power)
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
        let white = color(0.96, 0.98, 1), soft = color(0.70, 0.78, 0.88)
        for (one, at) in zip(content.sessions, thunderPlaces(content.sessions.count, canvas.size)) {
            let x = at.x * w, y = at.y * h, wide = at.column * w - 26 * u
            canvas.text(one.title, Canvas.font(26 * u, .semibold), white, x: x, y: y - 40 * u, .center, wide: wide)
            let tint = one.isWaiting ? color(0.83, 0.72, 1) : one.state == .working ? color(0.62, 0.80, 1) : one.state == .finished ? color(1, 0.83, 0.52) : color(1, 0.50, 0.43)
            // The project goes first, and stays whole if there is little room.
            let state = one.project + "  \u{00b7}  " + Say.state(one, at: content.now)
            canvas.text(state, Canvas.font(19 * u, .medium), tint, x: x, y: y - 67 * u, .center, wide: wide)
            if at.lines > 2, one.state == .working, let doing = one.doing { canvas.text(doing, Canvas.font(18 * u), soft, x: x, y: y - 93 * u, .center, wide: wide) }
        }
        let top = h - 26 * u
        let clock = canvas.text(Say.clock(content.now), Canvas.font(104 * u, .thin), white, x: 44 * u, y: top - 82 * u, spread: -2 * u)
        canvas.text(Say.day(content.now), Canvas.font(25 * u, .medium), soft, x: 50 * u, y: top - 124 * u)
        let middle = max(44 * u + clock + 90 * u, w * 0.33), right = w - 48 * u, most = right - middle
        let more = content.sessions.count - 12
        canvas.text(content.sessions.isEmpty ? "Clear sky" : Say.summary(content) + (more > 0 ? ", \(more) not shown" : ""), Canvas.font(26 * u, .semibold), white, x: middle, y: top - 34 * u, wide: most * 0.50)
        for (index, (name, share)) in [("Processor", content.processor), ("Memory", content.memory)].enumerated() {
            let y = top - (78 + 38 * CGFloat(index)) * u
            canvas.text(name, Canvas.font(20 * u), soft, x: middle, y: y)
            canvas.text(Say.percent(share), Canvas.font(20 * u, .semibold), white, x: middle + 168 * u, y: y, .right)
            // A thin glass tube with a bright end.
            let tube = CGRect(x: middle + 186 * u, y: y + 5 * u, width: 210 * u, height: 4 * u), c = canvas.context
            c.setFillColor(CGColor(srgbRed: 0.5, green: 0.6, blue: 0.75, alpha: 0.22)); c.fill(tube)
            let full = CGRect(x: tube.minX, y: tube.minY, width: tube.width * min(1, max(0, share)), height: tube.height)
            c.setFillColor(share > 0.88 ? CGColor(srgbRed: 1, green: 0.62, blue: 0.36, alpha: 1) : CGColor(srgbRed: 0.55, green: 0.74, blue: 1, alpha: 0.9)); c.fill(full)
        }
        let events = content.events.prefix(3)
        if events.isEmpty, content.knowsCalendar { canvas.text("No more appointments today", Canvas.font(22 * u), soft, x: right, y: top - 34 * u, .right, wide: most * 0.46) }
        for (index, event) in events.enumerated() {
            let y = top - (34 + 42 * CGFloat(index)) * u, time = canvas.text(Say.time(event.start), Canvas.font(22 * u, .medium), soft, x: right, y: y, .right)
            canvas.text(event.title, Canvas.font(24 * u, .semibold), white, x: right - time - 16 * u, y: y, .right, wide: most * 0.46 - time - 16 * u)
        }
        if content.sessions.isEmpty {
            canvas.text("No AI is working", Canvas.font(52 * u, .light), white, x: w / 2, y: h * 0.40, .center)
            canvas.text("The next one starts a new storm here.", Canvas.font(24 * u), soft, x: w / 2, y: h * 0.40 - 46 * u, .center)
        }
    }

    fileprivate static let thunderCells = """

    // Lightning inside one storm: more often and brighter the further it is. x: the light, y: how old the latest flash is, z: its number.
    float3 thunderCharge(float4 a, float4 b, float t) {
        float far = a.y < 0 ? .35 : a.y, sum = 0, age = 0, number = 0;
        for (int k = 0; k < 2; k++) {
            float slot = mix(6.5, 1.9, far) * (k == 0 ? 1. : 1.37), x = t / slot + b.x * 19. + float(k) * .43, n = fmod(floor(x), 877.) + b.x * 53., s = fract(x) * slot - hash1(n) * slot * .35;
            sum += thunderPulse(s + .3, n + float(k) * 7.).y * (.45 + .55 * hash1(n + 2.)) * step(0., s); if (k == 0) { age = s; number = n; }
        }
        return float3(sum * mix(.55, 1.25, far), age, number);
    }
    // One of the lone storms at `q`, 0 to 1 over its picture.
    float4 thunderLone(float2 q, float seed, texture2d<float> t) {
        // 1 is the picture with fair weather.
        float n = seed >= 1 ? 3. : floor(seed * 2.999); q = clamp(q, .004, .996); return t.sample(smooth, float2((q.x + fmod(n, 2.)) * .5, (q.y + floor(n * .5)) * .5));
    }
    // 448 pieces for each storm.
    Dust thunderPanelDust(uint vid, int i, constant World &u, constant float4 *marks) {
        Dust none = piece(vid, float2(0), float2(1), float2(1, 0), float4(0), u); int c = i / 448, j = i % 448; if (c * 2 + 1 >= u.count.y) return none;
        float4 a = marks[c * 2], b = marks[c * 2 + 1]; float high = u.frame.w, t = u.time.z, w = b.w * high; float2 foot = b.yz * u.frame.zw;
        if (a.x == 2.) {
            // Red sprites stand over a storm that failed.
            int m = j / 32, k = j % 32; float beat = fract(t / 4.3 + b.x * 7.) * 4.3, light = .16 + exp(-beat / .16) + .7 * step(.38, beat) * exp(-(beat - .38) / .22) * .8, seed = float(m) + b.x * 91.;
            float x = mix((float(m) + hash1(seed)) / 14. * 2 - 1, floor(hash1(seed + 8.) * 4.) / 2. - .75 + .22 * (hash1(seed + 9.) - .5), .7); float2 p = foot + float2(x * w * .17, w * (.475 - .035 * x * x - .018 * hash1(seed + 12.))), q = p + float2(x * w * .07, -w * (.035 + .17 * hash1(seed + 2.) * hash1(seed + 3.)) * (1 - .4 * x * x));
            float s = float(k) / 32.; ThunderPiece z; z.a = thunderBent(p, q, s, seed, .16); z.b = thunderBent(p, q, s + 1. / 32., seed, .16); z.when = 0; z.rank = 0; z.size = 1 - .6 * s;
            return thunderGlow(vid, z, 1, light * .30 * (.4 + .9 * hash1(seed + float(k) * .7)), 1.0, mix(float3(1., .12, .09), float3(.55, .18, .95), smoothstep(.4, 1., s)), 101, u);
        }
        float power = 0, seed = b.x * 97., grow = 1, wide = 1.7;
        if (a.z < 2.) { float3 p = thunderPulse(a.z, seed); power = p.x * 1.4; grow = a.z < .3 ? thunderSteps(p.z) * .985 : 1.; wide = 2.6; }
        else if (a.x == 0.) { float3 k = thunderCharge(a, b, t); if (hash1(k.z + 5.) > .30 + .5 * max(a.y, 0.) || k.y < 0 || k.y > .8) return none; power = thunderPulse(k.y + .3, k.z).x * .55; seed = k.z; }
        else return none;
        float side = (hash1(seed + 1.) - .5) * .12 * w; float2 p = foot + float2(side, w * .15), q = foot + float2(side * 1.8, 0) + float2((hash1(seed + 3.) - .5) * .05 * w, 0); ThunderPiece z;
        if (j < 256) { float s = float(j) / 256.; z.a = thunderBent(p, q, s, seed, .42); z.b = thunderBent(p, q, s + 1. / 256., seed, .42); z.when = s; z.rank = 0; z.size = 1; }
        else { int k = (j - 256) / 32; float id = float(k) + seed, s0 = .1 + .7 * hash1(id), s = float((j - 256) % 32) / 32.; float2 o = thunderBent(p, q, s0, seed, .42), e = o + turn((hash1(id + 4.) - .5) * 2.2) * (q - p) * (.2 + .3 * hash1(id + 8.));
            z.a = thunderBent(o, e, s, id, .5); z.b = thunderBent(o, e, s + 1. / 32., id, .5); z.when = s0 + s * .3; z.rank = 1; z.size = .6 * (1 - .7 * s); }
        return thunderGlow(vid, z, grow, power, wide, float3(.56, .66, 1.), 100, u);
    }
    """
    fileprivate static let thunderPanels = """

    fragment float4 thunderPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]],
                                 texture2d<float> a0 [[texture(1)]], texture2d<float> b0 [[texture(2)]], texture2d<float> a1 [[texture(3)]], texture2d<float> b1 [[texture(4)]],
                                 texture2d<float> ca [[texture(7)]], texture2d<float> cb [[texture(8)]]) {
        float2 at = in.at; float wide = u.frame.z / u.frame.w, t = u.time.z, px = 1. / u.frame.w; const float sky = .800; float2 p = float2(at.x * wide, at.y);
        int many = min(u.count.y / 2, 12); float3 c;
        float3 pools = float3(0), gold = float3(0); float quiet = 1;
        for (int i = 0; i < many; i++) {
            float4 a = marks[i * 2], b = marks[i * 2 + 1]; float2 o = p - float2(b.y * wide, b.z); float s = b.w;
            float2 e = float2(o.x, o.y * 3.0) / s; float near = exp(-dot(e, e) * 9.);
            float light = a.x == 0. ? thunderCharge(a, b, t).x * .55 + .05 : a.x == 3. ? .22 + .12 * sin(t * 1.1 + b.x * 9.) : 0.;
            if (a.z < 3.) light += thunderPulse(a.z, b.x * 97.).y * 2.2;
            pools += (a.x == 3. ? float3(.55, .38, 1.) : float3(.42, .54, .95)) * near * light * .30;
            if (a.x == 1.) gold += float3(1., .66, .30) * smoothstep(2., 5., a.z) * exp(-dot(e, e) * 14.) * .34;
            if (a.x == 2.) pools += float3(.75, .05, .03) * near * .085;
            // Little may shine behind the words.
            quiet *= 1 - .92 * exp(-pow(max(abs(o.x) - s * .42, 0.) / .04, 2.)) * smoothstep(-.115, -.085, o.y) * smoothstep(.012, -.01, o.y);
        }
        if (at.y > sky) {
            float y = at.y - sky; c = mix(float3(.052, .078, .098), float3(.007, .011, .022), smoothstep(0., .20, y)) + float3(.06, .040, .016) * exp(-y * 34.) + thunderStars(float2(p.x, at.y) * 1.2) * smoothstep(.03, .12, y);
            // Other storms, far off.
            for (int k = 0; k < 7; k++) {
                float h = hash1(float(k) * 3.7 + 1.), w = .15 + .13 * h; float2 q = float2((p.x - wide * (float(k) + .2 + .6 * h) / 7.) / w + .5, (y + .002) / (w * .42)); if (q.x < 0 || q.x > 1 || q.y > 1) continue;
                float4 l = thunderLone(q, h, ca), m = thunderLone(q, h, cb); l *= l; float slot = 7. + 5. * h, x = t / slot + h * 9., n = fmod(floor(x), 877.) + h * 31.;
                float light = thunderPulse(fract(x) * slot - 1. - 2. * hash1(n), n).y;
                float3 d = l.z * float3(.050, .066, .085) + l.y * float3(.045, .058, .072) + float3(.030, .042, .052) + m.y * m.y * light * float3(.34, .42, .72);
                c = mix(c, d, m.z * .80);
            }
        } else {
            // The land from an airplane at night: fields, a river, and towns.
            float down = sky - at.y, z = .11 / (down + .022); float2 g = float2((at.x - .5) * wide * z, z) * 3.; g.y += 7.;
            float each = z * 3. * px, fade = smoothstep(.0, .14, down); float2 r = turn(.3) * g;
            // Moonlit hills and woods.
            float2 warp = g + .35 * float2(fbm2(g * 1.3), fbm2(g * 1.3 + 31.)); float near = smoothstep(.030, .004, each * z * 9.);
            float hill = fbm2(warp * 1.7), slope = hill - fbm2(warp * 1.7 + float2(.10, .07)), woods = fbm2(warp * 7.3 + 3.), rough = mix(hill, woods, .45);
            c = float3(.040, .061, .078) * (.45 + 1.0 * rough) + float3(.075, .108, .140) * max(slope, 0.) * 4.2;
            c *= 1 - .50 * near * smoothstep(.50, .62, woods);
            // The river holds the light of the sky.
            float bend = abs(warp.x - .9 * sin(warp.y * .52 + .6) - .30 * sin(warp.y * 1.9) + .25), size = .030 + .014 * sin(warp.y * 2.1);
            float river = smoothstep(size + each * 2., size - each, bend); c = mix(c, float3(.10, .145, .18) * (.8 + .4 * noise2(g * float2(9., 3.) + t * .05)) + pools * .9 + gold * .7, river * .85);
            c += (pools + gold * .55) * (.30 + .75 * rough);
            // Towns: one in some of the big squares, thinner outward.
            float2 tid = floor(g / .95); float town = 0;
            for (int k = 0; k < 9; k++) {
                float2 id = tid + float2(k % 3 - 1, k / 3 - 1); float h = hash2(id + 3.); if (h < .30) continue;
                float2 o = g / .95 - id - .2 - .6 * hash22(id + 11.); float l = length(o) + (noise2(g * 5. + h * 9.) - .5) * .10; town += exp(-max(l, 0.) * mix(26., 11., h * h)) * mix(.8, 1.9, h);
            }
            town = min(town, 1.3) * (1 - river); float lamps = saturate(town + gold.r * 2.2);
            c += float3(.34, .185, .075) * town * .26 * mix(.30, 1., quiet) * (.3 + .7 * fade);
            // Streets, as far as they can still be told apart.
            for (int k = 0; k < 2; k++) {
                float cell = k == 0 ? .046 : .0145, tall = cell / each * min(1., .11 / z), clear = smoothstep(4., 9., tall); if (clear <= 0 || lamps < .03) continue;
                float2 q = r / cell + .25 * noise2(r * 6.), l = (abs(fract(q) - .5)) * cell / each * float2(1., min(1., .15 / z)); float2 on = exp(-l * l * .9) * float2(step(.35, hash2(float2(floor(q.x), floor(q.y * .25)))), step(.35, hash2(float2(floor(q.x * .25), floor(q.y) + 50.))));
                c += float3(1., .56, .22) * max(on.x, on.y) * lamps * lamps * (k == 0 ? .42 : .20) * clear * mix(.10, 1., quiet) * (.5 + .5 * noise2(r / cell * 1.7));
            }
            const float cells[4] = { .090, .034, .0135, .0055 };
            for (int k = 0; k < 4; k++) {
                float cell = cells[k], tall = cell / each * min(1., .11 / z), clear = smoothstep(2.6, 5., tall) * smoothstep(60., 26., tall); if (clear <= 0) continue;
                float2 q = r / cell, id = floor(q); float h = hash2(id + float(k) * 17.); if (h > lamps * .85 + .004) continue;
                float2 o = (fract(q) - .3 - .4 * hash22(id + 3.)) * cell; o = o * turn(.3); float2 on = float2(o.x, o.y * .11 / z) / each;
                c += mix(float3(1., .60, .27), float3(.88, .94, 1.), step(.74, hash2(id + 9.))) * exp(-dot(on, on) * .80) * (.25 + .85 * hash2(id + 5.)) * mix(.12, 1., quiet) * clear * (.93 + .07 * sin(t * 2. + h * 90.));
            }
            // Low mist drifts over the land.
            float mist = smoothstep(.52, .85, fbm2(float2(g.x * .9 + t * .008, g.y * 1.6) + 9.)); c = mix(c, float3(.060, .080, .098) + pools * .8 + gold * .4 + float3(.10, .055, .022) * town, mist * .38);
            // Haze toward the horizon.
            c = mix(c, float3(.098, .108, .108), exp(-down * 15.) * .96);
        }
        for (int k = 0; k < (many == 0 ? 7 : 0); k++) {
            float h = hash1(float(k) + 4.), w = .34 + .13 * float(k), y = .70 - .115 * float(k); float2 q = float2((p.x - wide * fract(h * 3.1 + t * .0009 * w)) / w + .5, (y - at.y) / (-w * .5)); if (q.x < 0 || q.x > 1 || q.y < 0 || q.y > 1) continue;
            float4 l = thunderLone(q, 1, ca), m = thunderLone(q, 1, cb); l *= l; c = mix(c, l.z * float3(.24, .29, .35) + l.y * float3(.14, .17, .21) + l.w * float3(.10, .065, .035), m.z * .9);
        }
        for (int i = 0; i < many; i++) {
            float4 a = marks[i * 2], b = marks[i * 2 + 1]; float2 o = (p - float2(b.y * wide, b.z)) / b.w; if (abs(o.x) > .82 || o.y < -.16 || o.y > .80) continue;
            bool done_ = a.x == 1., dead = a.x == 2., waits = a.x == 3.; float far = a.y < 0 ? .4 : a.y; float3 charge = a.x == 0. ? thunderCharge(a, b, t) : float3(0);
            float hit = a.z < 3. ? thunderPulse(a.z, b.x * 97.).y : 0., clear = done_ ? smoothstep(2., 6., a.z) : 0.;
            // Small ones around it for its sub-agents, the far ones first.
            int small = dead ? 0 : done_ ? 4 : int(min(a.w, 6.));
            for (int k = small; k >= 0; k--) {
                float s = 1; float2 q = o; float seed = b.x, light = charge.x;
                if (k > 0) {
                    s = .30 + .07 * hash1(float(k) + b.x * 31.); float side = k % 2 == 0 ? -1. : 1.; q -= float2(side * (.24 + .115 * float((k - 1) / 2)), .012 - .028 * float(k % 3)); q /= s; seed = fract(b.x * 7.3 + float(k) * .27);
                    float4 a2 = float4(0, .6, 0, 0); light = thunderCharge(a2, float4(seed), t).x * .9;
                }
                if (done_ && k > 0) { if (k > 2) continue; s = k == 1 ? .62 : .44; seed = 1; q = (o - float2(k == 1 ? -.10 : .16, k == 1 ? .15 : .27) - .012 * float2(sin(t * .05 + b.x * 9.), 0)) / s; if (k == 2) q.x = -q.x; }
                q = float2(q.x + .5, q.y * 2.); if (q.x < 0 || q.x > 1 || q.y > 1) continue;
                // Rain below it.
                if (q.y < .20 && !dead && !(done_ && k > 0)) {
                    float x = (q.x - .5 - (.2 - q.y) * .10) / .115, r = exp(-x * x) * (.45 + .55 * noise2(float2(q.x * 95. + q.y * 6., q.y * 3. + t * 1.6))) * smoothstep(-.02, .03, q.y) * smoothstep(.20, .14, q.y) * (1 - clear);
                    c = mix(c, float3(.050, .066, .084) + float3(.45, .56, .95) * (light * .22 + hit * .5), r * .55);
                }
                if (q.y < 0) continue;
                // It breathes and drifts a little.
                float2 bent = q + (float2(noise2(q * 5. + t * .05 + seed * 9.), noise2(q * 5. - t * .04 + 7.)) - .5) * .016;
                float4 l = thunderLone(bent, seed, ca), m = thunderLone(bent, seed, cb); l *= l; m.xy *= m.xy; float body = m.z;
                float3 d = l.z * float3(.125, .165, .220) + l.y * float3(.105, .135, .175) + l.x * float3(.018, .026, .038) + l.w * float3(.090, .055, .028) + m.x * float3(.010, .014, .020);
                float inner = m.y * (.35 + .85 * m.w);
                if (dead) d = d * float3(.42, .33, .35) + inner * float3(.40, .03, .02) * (.35 + .2 * sin(t * .8 + b.x * 9.));
                else if (waits) d = d * .85 + inner * float3(.50, .30, 1.) * (.62 + .30 * sin(t * 1.1 + b.x * 9.));
                else if (!done_ || clear < 1) {
                    float2 spot = float2(.5 + .10 * sin(charge.z * 3.), .30 + .45 * hash1(charge.z + 8.)), e = q - spot; float close = exp(-dot(e, e) * 14.);
                    d += inner * (float3(.24, .32, .62) * (.30 + 1.05 * far) + float3(.62, .72, 1.) * light * (.5 + 1.3 * close) + float3(.7, .8, 1.) * hit * 1.5);
                    d += (l.w * .5 + l.x * .2) * float3(.4, .5, .9) * light * .5;
                }
                if (done_) {
                    // It has cleared: the storm is gone, a few small clouds stay in the moonlight.
                    float3 fair = l.z * float3(.44, .43, .42) + l.y * float3(.26, .25, .25) + l.w * float3(.40, .24, .10) + l.x * float3(.05, .05, .06);
                    d = mix(d, fair, clear); body *= k == 0 ? 1 - clear : clear * .92;
                }
                c = c * (1 - body) + d * body;
            }
            if (dead) { float2 h = float2(o.x / .30, (o.y - .47 + o.x * o.x * .4) / .045); c += float3(1., .10, .07) * exp(-dot(h, h)) * (.07 + .20 * exp(-fract(t / 4.3 + b.x * 7.) * 4.3 / .3)); }
            // The calm sky shines down through the hole.
            if (clear > 0) { float x = o.x / (.20 + (.5 - o.y) * .16); c += float3(.95, .80, .58) * exp(-x * x * 2.) * smoothstep(-.03, .10, o.y) * smoothstep(.75, .15, o.y) * .060 * clear * (.7 + .6 * noise2(float2(o.x * 14. / (1.2 - o.y), t * .07))); }
            // How far it is: a bright thread at its foot.
            if (a.y >= 0 && !done_) {
                float2 q = p - float2(b.y * wide, b.z - .0115); float half_ = min(b.w * .36, .16), x = (q.x + half_) / (2 * half_);
                if (x > -.02 && x < 1.05 && abs(q.y) < .02) {
                    float3 tint = dead ? float3(.9, .22, .16) : waits ? float3(.72, .52, 1.) : float3(.52, .72, 1.); float line = exp(-pow(q.y / (px * 1.1), 2.));
                    c += float3(.32, .40, .50) * line * .26 * step(0., x) * step(x, 1.);
                    float jag = (noise2(float2(x * 60., floor(t * 9.))) - .5) * px * (dead ? 0. : 3.5), on = step(0., x) * smoothstep(a.y + .004, a.y - .004, x);
                    c += tint * exp(-pow((q.y - jag) / (px * 1.3), 2.)) * on * 1.0 + tint * exp(-abs(q.y) / (px * 5.)) * on * .16;
                    float2 end = q - float2((a.y * 2 - 1) * half_, 0); c += mix(tint, float3(1), .5) * exp(-dot(end, end) / (px * px * 10.)) * (dead ? .5 : 1.3);
                }
            }
        }
        float2 v = at - .5; c *= 1 - dot(v, v) * .35;
        // The words, on a little shade.
        float2 e = px * float2(1 / wide, 1) * 4.; float shade = 0;
        for (int k = 0; k < 6; k++) { float r = float(k) * 1.0472; shade += sheet(words, at + float2(cos(r), sin(r)) * e).a + .6 * sheet(words, at + float2(cos(r + .5), sin(r + .5)) * e * 2.4).a; }
        c *= 1 - .62 * saturate(shade * .22);
        float4 w = sheet(words, at); return float4(over(float4(w.rgb * .97, w.a), float4(c, 1)).rgb, 1);
    }
    """
}

extension World {
    static var thunder: World {
        var world = World(key: "thunder", color: NSColor(srgbRed: 0.62, green: 0.76, blue: 1, alpha: 1), second: NSColor(srgbRed: 1, green: 0.62, blue: 0.30, alpha: 1), board: "Storm Map",
                          shader: thunderTools + thunderScene + thunderBolts + thunderCells + thunderShows + thunderPanels, power: { ThunderPower($0) })
        world.hello = "The storm is yours."
        world.voice = (0.86, 0.47)
        (world.enter, world.wake, world.done, world.alert, world.ping, world.act, world.opens) = (8.6, 3.0, 3.5, 3.5, 1.6, 3.5, 4.6)
        (world.backRate, world.panelRate) = (20, 30)
        world.glow = ([0.9, 0.5], [0.35, 0.25], [0.7, 0.35])
        world.dust = [.show: 19000, .panel: 5376]
        world.marks = thunderMarks
        world.write = thunderWords
        world.sounds = ThunderSound.all
        return world
    }
}

/// An AI that finishes calls down lightning, and a command does too.
@MainActor final class ThunderPower: Power {
    /// When lightning struck a storm on the live screen, by the AI's id.
    private(set) var struck: [String: Double] = [:]
    private var before: [String: Agents.State] = [:]
    private var content = Board.Content(), pan: Float = 0, wasAway = 0
    /// When the user left, and how long they were gone, so that the storm looks the same as they come back.
    private var leftAt: Double?, gone = 0.0
    private(set) var shown: Int?
    private var sky: ThunderSky? { Painter.shared.flatMap { ThunderSky.one($0.device) } }

    required init(_ host: Host) {
        super.init(host)
        // So that the sky is ready when the start begins.
        sky?.tick(CACurrentMediaTime())
    }
    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        guard let sky else { return (SIMD4(), SIMD4()) }
        sky.tick(time)
        return (SIMD4(Float(sky.phase), Float(gone), 0, pan), SIMD4())
    }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] {
        guard let all = ThunderSky.one(device)?.textures else { return [] }
        // The live screen has its words first.
        return (place == .panel ? [] : [all[0]]) + all
    }
    override func start() { sky?.pace = 0.2 }
    override func stop() { wasAway += 1; ThunderSky.drop() }
    override func left() {
        leftAt = CACurrentMediaTime()
        sky?.pace = 1
        wasAway += 1
        // It rolls on for a while, and then the house is quiet.
        let mine = wasAway
        var at = 14.0
        while at < 200 {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { [weak self] in if let self, self.wasAway == mine { self.host.sound("roll", volume: 0.22) } }
            at += Double.random(in: 16...38)
        }
    }
    override func back() { gone = leftAt.map { CACurrentMediaTime() - $0 } ?? 0; leftAt = nil; wasAway += 1; sky?.pace = 0.2 }
    override func update(_ content: Board.Content) {
        self.content = content
        for one in content.sessions {
            if one.state == .finished, before[one.id] == .working { struck[one.id] = CACurrentMediaTime() }
            before[one.id] = one.state
        }
        let ids = Set(content.sessions.map(\.id))
        (struck, before) = (struck.filter { ids.contains($0.key) }, before.filter { ids.contains($0.key) })
    }
    override var commands: [Command] {
        [Command(title: "Call the Lightning", heard: ["call the lightning", "call down the lightning", "bring the lightning"]) { [weak self] in self?.call() }]
    }
    private func call() {
        host.effect(.act, at: nil, from: nil, size: .zero)
        host.sound("act", volume: 0.8)
        let words = sentence()
        // After the clap.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.host.speak(words); self?.host.tell(words) }
    }
    private func sentence() -> String {
        func many(_ state: Agents.State) -> Int { content.sessions.filter { $0.state == state }.count }
        func said(_ count: Int, _ one: String, _ more: String) -> String? { count == 0 ? nil : count == 1 ? "one \(one)" : "\(count) \(more)" }
        let parts = [said(many(.working), "is working", "are working"), said(many(.finished), "has finished", "have finished"), said(many(.stopped), "stopped with an error", "stopped with an error")].compactMap { $0 }
        guard !parts.isEmpty else { return "The sky is clear, no AI is working." }
        let line = ListFormatter.localizedString(byJoining: parts)
        return "Of your AIs, \(line)."
    }
    override func pretend(_ what: String) {
        if let number = Float(what) { pan = number }
        if what == "strike" { for one in content.sessions where one.state == .finished { struck[one.id] = CACurrentMediaTime() - 0.33 } }
        if what == "call" { call() }
        // Any other number of AIs, for pictures.
        if what.hasPrefix("many"), let count = Int(what.dropFirst(4)) { shown = count }
    }
}

/// Thunder as it comes about: each piece of a crooked channel sends one push of air, and those from far away come later and duller.
enum ThunderSound {
    static let all: [String: @Sendable () -> [Float]] = ["enter": enter, "wake": wake, "away": away, "done": done, "alert": alert, "ping": ping, "on": on, "lock": lock, "act": act, "roll": roll]

    /// `near` in km. `spread`: how long the far end takes, 1 is real.
    private static func channel(_ out: inout [Double], at start: Double, near: Double, tall: Double = 3.2, spread: Double = 1, gain: Double, seed: UInt64) {
        var noise = Tone.Noise(seed), x = near, y = 0.0, z = 0.0, turnX = 0.0, turnZ = 0.0
        let pieces = 1100, first = near / 0.343 * spread
        for i in 0..<pieces {
            // It runs up, and then sideways through the cloud.
            let up = Double(i) / Double(pieces) < 0.55 ? 1.0 : 0.12, step = tall / Double(pieces) * 1.6
            if i % 40 == 0 { turnX = noise.next() * 1.5; turnZ = noise.next() * 1.5 }
            x += (turnX * (up < 1 ? 1.6 : 0.8) + noise.next() * 0.9) * step
            z += (turnZ * (up < 1 ? 1.6 : 0.8) + noise.next() * 0.9) * step
            y += up * step
            let far = max(0.05, sqrt(x * x + y * y + z * z)), at = start + max(0, far / 0.343 * spread - first), long = 0.0035 + 0.0085 * min(1.6, sqrt(far))
            let count = Int(long * Tone.rate), from = Int(at * Tone.rate), loud = gain * pow(near / far, 1.1) * (0.35 + 0.65 * abs(noise.next())) * (noise.next() > -0.6 ? 1 : -1)
            guard from + count < out.count else { continue }
            for k in 0..<count { let s = Double(k) / Double(count); out[from + k] += loud * (1 - 2 * s) * min(1, s * 12) * min(1, (1 - s) * 12) }
        }
    }
    /// Clicks that come ever faster or slower, as a spark that jumps on.
    private static func crackle(_ out: inout [Double], from: Double, to: Double, rate: (Double, Double), gain: (Double, Double), seed: UInt64) {
        var noise = Tone.Noise(seed), t = from
        while t < to {
            let s = (t - from) / (to - from), n = Int((0.0006 + 0.003 * abs(noise.next())) * Tone.rate), i = Int(t * Tone.rate), loud = (gain.0 + (gain.1 - gain.0) * s) * (0.2 + 0.8 * abs(noise.next()))
            for k in 0..<n where i + k < out.count { out[i + k] += noise.next() * loud * exp(-4 * Double(k) / Double(n)) }
            t += (0.3 + 1.4 * abs(noise.next())) / (rate.0 + (rate.1 - rate.0) * s)
        }
    }
    /// The tearing right before and at a near strike.
    private static func crack(_ out: inout [Double], at: Double, gain: Double, seed: UInt64) {
        var noise = Tone.Noise(seed), band = Tone.Filter(), low = Tone.Filter(), boom = Tone.Voice(), start = Int(at * Tone.rate)
        start = max(0, start)
        for i in start..<min(out.count, start + Int(1.6 * Tone.rate)) {
            let t = Double(i - start) / Tone.rate, x = noise.next()
            _ = band.next(x, 2600 * exp(-t * 3) + 500, ring: 0.3)
            let rip = band.middle * (exp(-t / 0.035) + 0.5 * exp(-abs(t - 0.07) / 0.02) + 0.35 * exp(-t / 0.22))
            let body = low.next(x, 240, ring: 0.2) * exp(-t / 0.30) * 1.8
            out[i] += gain * (rip * 0.9 + body + boom.next(34 + 46 * exp(-t * 7)) * Tone.pluck(t, up: 0.004, down: 0.42) * 0.9)
        }
    }
    private static func noiseBed(_ out: inout [Double], seed: UInt64, _ shape: (Double) -> (gain: Double, pitch: Double, ring: Double, middle: Bool)) {
        var noise = Tone.Noise(seed), filter = Tone.Filter()
        for i in out.indices { let s = shape(Double(i) / Tone.rate); if s.gain < 1e-4 { _ = noise.next(); continue }; let low = filter.next(noise.next(), s.pitch, ring: s.ring); out[i] += (s.middle ? filter.middle : low) * s.gain }
    }
    private static func bump(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double { t <= a || t >= d ? 0 : t < b ? (t - a) / (b - a) : t < c ? 1 : (d - t) / (d - c) }
    /// Dulls what is far, sets the loudest point, and puts it in a wide room.
    private static func finish(_ raw: [Double], dull: Double = 9000, peak: Double = 0.85, room: Double = 1.6, wet: Float = 0.3) -> [Float] {
        var a = Tone.Filter(), slow = 0.0
        var out = raw.map { x -> Double in let y = dull < 7000 ? a.next(x, dull) : x; slow += (y - slow) * 0.0018; return y - slow }
        // Loud peaks are pressed together, as an ear does near thunder.
        let top = max(1e-6, out.map(abs).max()!)
        out = out.map { tanh($0 / top * 2.6) }
        let long = Double(raw.count) / Tone.rate
        let dry = out.enumerated().map { Float($0.element * min(1, (long - Double($0.offset) / Tone.rate) / 0.4)) }
        var all = room > 0 ? Tone.room(dry, size: room, wet: wet) : dry
        let most = max(1e-6, all.map(abs).max()!), scale = Float(peak) / most
        for i in all.indices { all[i] *= scale }
        return all
    }
    private static func blank(_ seconds: Double) -> [Double] { [Double](repeating: 0, count: Int(seconds * Tone.rate)) }

    @Sendable static func enter() -> [Float] {
        var far = blank(7.6), near = blank(7.6)
        // Wind that rises with the cloud front, and rain after it.
        noiseBed(&far, seed: 3) { t in (0.55 * bump(t, 0, 1.8, 2.6, 4.2) * (0.75 + 0.25 * sin(t * 5.1) * sin(t * 2.3)), 240 + 420 * bump(t, 0.2, 2.0, 2.4, 4.4) + 90 * sin(t * 3.7), 0.72, true) }
        noiseBed(&far, seed: 5) { t in (0.20 * bump(t, 2.3, 3.4, 4.9, 7.4), 5200, 0, false) }
        for (index, at) in [1.05, 1.57, 2.09, 2.61].enumerated() { channel(&far, at: at + 0.25, near: 2.2, spread: 0.25, gain: 0.16, seed: UInt64(11 + index)) }
        // The crawler.
        crackle(&far, from: 3.40, to: 4.45, rate: (90, 330), gain: (0.25, 0.75), seed: 21)
        channel(&far, at: 3.75, near: 1.6, spread: 0.30, gain: 0.20, seed: 23)
        // Hush, and the leader ticks downward.
        crackle(&far, from: 4.95, to: 5.58, rate: (34, 260), gain: (0.10, 0.55), seed: 25)
        crack(&near, at: 5.60, gain: 3.2, seed: 31)
        crack(&near, at: 5.79, gain: 1.2, seed: 33)
        channel(&near, at: 5.61, near: 0.12, tall: 2.6, spread: 0.55, gain: 0.8, seed: 35)
        channel(&near, at: 5.95, near: 0.7, tall: 3.4, spread: 0.45, gain: 0.55, seed: 37)
        return finish(zip(far, near).map { $0 * 0.55 + $1 }, peak: 0.93, room: 2.4, wet: 0.34)
    }
    @Sendable static func done() -> [Float] {
        var out = blank(3.6)
        crackle(&out, from: 0, to: 0.12, rate: (120, 320), gain: (0.4, 0.9), seed: 41)
        crack(&out, at: 0.12, gain: 1.6, seed: 43)
        channel(&out, at: 0.16, near: 0.4, tall: 2.6, spread: 0.5, gain: 0.7, seed: 45)
        return finish(out, dull: 5200, peak: 0.80, room: 2.0, wet: 0.36)
    }
    @Sendable static func act() -> [Float] {
        var out = blank(4.0)
        crackle(&out, from: 0, to: 0.32, rate: (60, 340), gain: (0.2, 0.8), seed: 51)
        crack(&out, at: 0.32, gain: 3.0, seed: 53)
        channel(&out, at: 0.33, near: 0.15, tall: 2.8, spread: 0.55, gain: 0.8, seed: 55)
        return finish(out, peak: 0.90, room: 2.2, wet: 0.34)
    }
    @Sendable static func alert() -> [Float] {
        var out = blank(3.0), a = Tone.Voice(), b = Tone.Voice(), low = Tone.Filter()
        channel(&out, at: 0.02, near: 1.2, spread: 0.3, gain: 0.5, seed: 61)
        // Two low tones that rub, three times, sinking.
        for i in out.indices { let t = Double(i) / Tone.rate; var g = 0.0; for k in 0..<3 { g += Tone.pluck(t - 0.02 - 0.62 * Double(k), up: 0.02, down: 0.34) * (1 - 0.2 * Double(k)) }
            out[i] += low.next(a.saw(87 - 6 * t) + b.saw(92.4 - 6 * t), 420, ring: 0.3) * g * 0.35 }
        return finish(out, dull: 2400, peak: 0.72, room: 1.8, wet: 0.36)
    }
    @Sendable static func ping() -> [Float] {
        var out = blank(0.75)
        crackle(&out, from: 0, to: 0.30, rate: (420, 120), gain: (0.9, 0.15), seed: 71)
        crack(&out, at: 0.0, gain: 0.8, seed: 73)
        return finish(out, dull: 5600, peak: 0.62, room: 0.8, wet: 0.25)
    }
    @Sendable static func on() -> [Float] {
        var out = blank(0.9)
        crackle(&out, from: 0, to: 0.42, rate: (60, 420), gain: (0.15, 0.7), seed: 81)
        channel(&out, at: 0.40, near: 0.9, spread: 0.12, gain: 0.5, seed: 83)
        return finish(out, dull: 4200, peak: 0.55, room: 1.0)
    }
    @Sendable static func lock() -> [Float] {
        var out = blank(1.0)
        crack(&out, at: 0, gain: 1.0, seed: 91)
        channel(&out, at: 0.03, near: 1.0, spread: 0.16, gain: 0.5, seed: 93)
        return finish(out, dull: 1500, peak: 0.62, room: 1.6, wet: 0.4)
    }
    @Sendable static func away() -> [Float] {
        var out = blank(6.0)
        noiseBed(&out, seed: 101) { t in (0.30 * bump(t, 0, 1.6, 3.6, 6.0), 260 + 160 * sin(t * 1.3 + 1), 0.6, true) }
        noiseBed(&out, seed: 103) { t in (0.12 * bump(t, 0.8, 2.4, 4.0, 6.0), 4600, 0, false) }
        channel(&out, at: 0.6, near: 2.6, tall: 3.6, spread: 0.42, gain: 0.55, seed: 105)
        return finish(out, dull: 3600, peak: 0.66, room: 2.6, wet: 0.42)
    }
    @Sendable static func roll() -> [Float] {
        var out = blank(6.5)
        channel(&out, at: 0.05, near: 3.4, tall: 4.4, spread: 0.55, gain: 0.6, seed: 111)
        channel(&out, at: 1.3, near: 4.0, tall: 4.0, spread: 0.60, gain: 0.5, seed: 113)
        return finish(out, dull: 260, peak: 0.70, room: 2.8, wet: 0.45)
    }
    @Sendable static func wake() -> [Float] {
        var out = blank(3.0)
        crack(&out, at: 0.12, gain: 1.4, seed: 121)
        channel(&out, at: 0.14, near: 0.6, spread: 0.32, gain: 0.6, seed: 123)
        // Air opens.
        noiseBed(&out, seed: 125) { t in (0.35 * bump(t, 0.3, 0.9, 1.3, 2.9), 300 + 900 * bump(t, 0.3, 1.4, 1.5, 3), 0.5, true) }
        return finish(out, dull: 4800, peak: 0.80, room: 1.8, wet: 0.34)
    }
}
