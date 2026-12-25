import AppKit
import simd

// How Batman mode begins: a batarang in the middle of each black screen. They spin up, fly across all screens, and cut the black away.

struct Fling {
    /// They wait, spin up, and then fly this long from one screen to the next.
    static let shown = 0.4, spins = 1.15, flies = 1.6, leg = 0.40, steps = 8, length = 3.3
    static let most = 6

    /// The path of each one: where it is, and when. In AppKit's coordinates.
    let paths: [[SIMD3<Float>]]

    /// From the left to the right, each to the next two screens, and the last ones around to the first.
    init(_ frames: [CGRect]) {
        let all = frames.sorted { ($0.midX, $0.midY) < ($1.midX, $1.midY) }.prefix(Self.most)
        let middles = all.map { SIMD2<Double>(Double($0.midX), Double($0.midY)) }
        paths = all.indices.map { index in
            var stops = [middles[index]]
            if middles.count == 1 {
                // Alone it leaves to the right and comes back.
                let wide = Double(all[index].width), high = Double(all[index].height)
                stops += [stops[0] + SIMD2(wide * 0.62, high * 0.22), stops[0] + SIMD2(-wide * 0.72, -high * 0.12)]
            } else {
                stops += [1, 2].map { middles[(index + $0) % middles.count] }
                // And out of the last one, on the way it came.
                stops[2] += simd_normalize(stops[2] - stops[1] + SIMD2(0.001, 0)) * 700
            }
            var path: [SIMD3<Float>] = []
            for leg in 0..<2 {
                let from = stops[leg], to = stops[leg + 1], way = to - from, side = SIMD2(-way.y, way.x) * (leg % 2 == 0 ? 0.13 : -0.13) * (index % 2 == 0 ? 1 : -1)
                for step in (leg == 0 ? 0 : 1)...Self.steps {
                    let share = Double(step) / Double(Self.steps)
                    // It starts slowly, and then does not stop between the legs.
                    let time = leg == 0 ? pow(share, 0.62) : 1 + share
                    let at = from + way * share + side * sin(share * .pi)
                    path.append(SIMD3(Float(at.x), Float(at.y), Float(Self.flies + time * Self.leg)))
                }
            }
            return path
        }
    }

    /// For the shader: for each one where it is, its turn and how bright, and then its path.
    func marks(at time: Double) -> [SIMD4<Float>] {
        paths.flatMap { path -> [SIMD4<Float>] in
            let now = Float(time)
            var at = path[0]
            if let next = path.firstIndex(where: { $0.z > now }), next > 0 {
                let a = path[next - 1], b = path[next]
                at = a + (b - a) * ((now - a.z) / (b.z - a.z))
            } else if now >= path[path.count - 1].z { at = path[path.count - 1] }
            // Faster and faster, until it leaves.
            let spin = max(0, time - Self.spins), up = Self.flies - Self.spins
            let turn = spin < up ? 17 * spin * spin / up : 17 * up + 34 * (spin - up)
            let end = Double(path[path.count - 1].z)
            let light = min(max((time - Self.shown) / 0.35, 0), 1) * min(max((end + 0.12 - time) / 0.12, 0), 1)
            return [SIMD4(at.x, at.y, Float(-turn), Float(light))] + path.map { SIMD4($0.x, $0.y, $0.z, 0) }
        }
    }

    static let shader = """
    // An own batarang: long blades, bent back. 2 wide.
    float blade(float2 p) {
        const int n = 18;
        const float2 v[n] = {
            float2(0, .115), float2(.040, .115), float2(.066, .205), float2(.096, .100), float2(.190, .118), float2(.330, .190),
            float2(.520, .212), float2(.720, .150), float2(.880, .020), float2(1., -.200), float2(.840, -.075), float2(.690, -.030),
            float2(.560, -.105), float2(.430, -.040), float2(.290, -.060), float2(.170, -.150), float2(.075, -.140), float2(0, -.270) };
        p.x = abs(p.x);
        float d = 1e9; bool in = false;
        for (int i = 0; i < n; i++) {
            float2 a = v[i], b = v[(i + 1) % n], e = b - a, w = p - a;
            if (i < n - 1) d = min(d, length_squared(w - e * clamp(dot(w, e) / dot(e, e), 0., 1.)));
            if ((a.y > p.y) != (b.y > p.y) && p.x < e.x * (p.y - a.y) / e.y + a.x) in = !in;
        }
        return in ? -sqrt(d) : sqrt(d);
    }
    // White gold, ground to an edge all around. px: one point. Returns its color and how much it covers.
    float4 steel(float2 p, float px, float shine) {
        float d = blade(p);
        float cover = smoothstep(px, -px, d);
        if (cover <= 0) return float4(0);
        float2 e = float2(.006, 0);
        float2 n = float2(blade(p + e.xy) - blade(p - e.xy), blade(p + e.yx) - blade(p - e.yx)) / (2 * e.x);
        float bevel = smoothstep(-.036, -.026, d);
        float lit = dot(n, normalize(float2(-.45, .85)));
        float brush = .5 + .5 * soft(float2(p.x * 9., p.y * 260.));
        float3 flat = mix(float3(.46, .40, .29), float3(1., .93, .76), smoothstep(-.30, .26, p.y + .10 * brush)) * (.80 + .20 * brush);
        float3 slope = mix(float3(.30, .23, .12), float3(1.15, 1.08, .92), smoothstep(-.7, .9, lit));
        float3 c = mix(flat, slope, bevel);
        c += float3(1., .97, .88) * exp(-pow((p.x * .8 + p.y * .6 - shine) * 9., 2.)) * .75;
        return float4(c, 1) * cover;
    }

    fragment float4 fling(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float4 *marks [[buffer(1)]]) {
        float2 size = u.frame.zw, local = in.at * size, p = u.frame.xy + local;
        float t = u.look.x, unit = size.y;
        const float spins = \(Fling.spins), flies = \(Fling.flies);
        const int many = u.count.x, points = u.count.z;
        float3 gold = float3(1., .84, .54), white = float3(1., .96, .86), light = float3(0);
        float cover = smoothstep(0., .4, t);
        // Where one has passed, the black opens, wider and wider.
        float cut = 1e6;
        if (t > flies) for (int i = 0; i < many; i++) {
            constant float4 *path = marks + i * (points + 1) + 1;
            for (int k = 0; k + 1 < points; k++) {
                float4 a = path[k], b = path[k + 1];
                if (a.z > t) break;
                float2 e = b.xy - a.xy, w = p - a.xy;
                float s = clamp(dot(w, e) / max(dot(e, e), 1.), 0., clamp((t - a.z) / (b.z - a.z), 0., 1.));
                float age = max(t - mix(a.z, b.z, s), 0.), off = length(w - e * s);
                float wide = 2100. * age * age + 60. * age;
                // The edges are not quite straight.
                cut = min(cut, off - wide - (soft(p / 34.) - .5) * min(wide, 7.));
                light += (white * exp(-off / 1.6) + gold * .30 * exp(-off / 15.)) * exp(-age * 9.) * step(.0001, wide) * .9;
            }
        }
        cover *= smoothstep(-1., 2., cut) * (1 - smoothstep(2.75, 3.1, t));
        light = min(light, 1.);
        light += gold * (exp(-abs(cut) / 2.) * .85 + exp(-abs(cut) / 22.) * .20) * (1 - smoothstep(2.3, 2.9, t));
        float4 blades = float4(0);
        float glow = 0;
        for (int i = 0; i < many; i++) {
            float4 at = marks[i * (points + 1)];
            if (at.w <= 0) continue;
            float come = 1 - exp(-max(t - \(Fling.shown), 0.) * 5.), s = unit * mix(.30, .235, come);
            // Smaller while it flies.
            s *= mix(1., .70, smoothstep(spins, flies + .2, t));
            float2 q = p - at.xy;
            float far = length(q);
            glow += (exp(-far / (s * .55)) * .17 + exp(-far / (s * 1.6)) * .05) * at.w;
            if (far > s * 1.1) continue;
            float fast = t < spins ? 0. : min((t - spins) / (flies - spins), 1.) * .52;
            int parts = fast > .02 ? 15 : 1;
            float4 sum = float4(0);
            for (int k = 0; k < parts; k++) {
                float a = -at.z + (parts > 1 ? fast * (float(k) / 14. - .5) : 0.) + .10 * sin(t * 1.7) * step(t, spins);
                float2 r = float2(q.x * cos(a) - q.y * sin(a), q.x * sin(a) + q.y * cos(a)) / s;
                sum += steel(r, 1.1 / s, mix(-1.5, 1.6, smoothstep(.62, 1.12, t)));
            }
            sum = sum / float(parts) * at.w;
            blades = sum + blades * (1 - sum.a);
        }
        light += gold * glow;
        light = min(light, 1.);
        float dust = (spark(floor(local) + floor(t * 24.)) - .5) * .012;
        float4 result = float4(max(float3(.006, .006, .007) + dust, 0.) * cover + light, max(cover, max(light.r, max(light.g, light.b))));
        result = blades + result * (1 - blades.a);
        result.rgb = min(result.rgb, result.a);
        return min(result, 1.);
    }
    """
}
