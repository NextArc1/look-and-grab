import AppKit
import CoreVideo
import IOKit.ps
import MetalKit
import MetalPerformanceShaders
import VideoToolbox
import Vision

// The view inside an iron helmet: the user's own face, close, lit by what floats in front of it. The camera's pictures go to the screen and nowhere else.
// It is drawn in layers, like a shot: the display, then its glow, then the face in that light with the display in front.

/// Where the face is in a camera picture. Everything in picture heights, from the bottom left.
struct FacePlace {
    /// The middle of each eye, the left one in the picture first, and its pupil.
    var eyes: (CGPoint, CGPoint)
    var pupils: (CGPoint, CGPoint)
    var yaw: Double
    var pitch: Double
    /// The lines along the brows, eyes, nose, lips and jaw.
    var lines: [[CGPoint]] = []

    var middle: CGPoint { CGPoint(x: (eyes.0.x + eyes.1.x) / 2, y: (eyes.0.y + eyes.1.y) / 2) }
    var roll: Double { atan2(eyes.1.y - eyes.0.y, eyes.1.x - eyes.0.x) }
    /// As if the face looked straight at the camera.
    var width: Double { hypot(eyes.1.x - eyes.0.x, eyes.1.y - eyes.0.y) / max(cos(yaw), 0.6) }
}

enum Helmet {
    /// Where the eyes are on the screen and how far apart, in screen heights from its middle. The face fills the picture.
    static let eyes = CGPoint(x: 0, y: 0.085), eyeWidth = 0.285
    /// The gauges and the curve are here, and the words are written around them.
    static let dial = CGPoint(x: 0.605, y: -0.235), graph = CGRect(x: -0.728, y: -0.045, width: 0.25, height: 0.065)
    static let history = 48
    /// The start, in seconds after the plate has closed: the light reads the face, the mark looks for the eye, has it, and measures. Then everything else opens.
    static let reads = 1.3, seeks = 2.7, locks = 4.9, measures = 5.1, opens = 6.7
    /// What is said while it starts, at the left.
    static let report = CGRect(x: -0.728, y: -0.16, width: 0.31, height: 0.40)

    static let shader = """
    // A line of a given half width, soft over one pixel.
    float line1(float d, float w, float px) { return 1 - smoothstep(max(w - px * .5, 0.), w + px, abs(d)); }
    float blur1(float d, float w, float s) { return exp(-pow(max(abs(d) - w, 0.) / s, 2.)); }
    float turn1(float2 p) { return fract(atan2(p.x, p.y) / 6.2831853 + 1.); }

    // The display is glass around the face: it comes nearer at the sides.
    float2 bend(float2 p) { return float2(p.x, p.y / (1 + .50 * max(abs(p.x) - .38, 0.))); }

    float3 dial(float2 p, float value, float t, float px, float3 white, float3 cold, float3 gold) {
        float come = smoothstep(0., .9, t);
        if (come <= 0) return float3(0);
        float r = length(p), a = turn1(p), g = fract(a + .39) / .78;
        float3 c = float3(0);
        float in1 = step(g, come);
        // Fine marks that fill up.
        float lit = step(g, value * come), mark = 1 - smoothstep(.20, .30, abs(fract(g * 72.) - .5));
        c += mix(cold * .16, mix(cold, white, g), lit) * mark * line1(r - .0800, .0068, px) * in1;
        c += white * line1(r - .0925, .0004, px) * .55 * in1;
        c += white * line1(r - .0965, .0030, px) * step(abs(fract(g * 9. + .5) - .5), .012) * in1;
        // Where it stands.
        float at = (value * come * .78 - .39) * 6.2831853;
        float2 tip = float2(sin(at), cos(at));
        c += (value > .85 ? gold : white) * smoothstep(.0042, .0018, length(p - tip * .0925)) * 1.6;
        c += (value > .85 ? gold : cold) * line1(r - .0925, .0015, px) * lit * .9 * in1;
        // Rings that turn slowly, inside and outside.
        c += cold * line1(r - .0635, .0003, px) * step(fract(a * 3. + t * .04), .70) * .7;
        c += cold * line1(r - .0605, .0011, px) * step(fract(a * 2. - t * .07), .16) * .9;
        c += cold * line1(r - .1110, .0003, px) * step(fract(a * 2. - t * .03), .36) * .6 * come;
        c += white * line1(r - .1135, .0009, px) * step(fract(a + t * .05), .07) * .8 * come;
        return c;
    }

    // Where the mark is while it looks for the eye: it jumps, waits, and jumps again.
    float2 seek(float b, float2 eye) {
        float2 way[4] = { float2(-.27, -.20), float2(.24, .23), float2(-.13, .02), eye };
        float f = clamp((b - \(seeks)) / .62, 0., 2.999);
        int i = int(f);
        return mix(way[i], way[i + 1], 1 - pow(1 - smoothstep(0., .62, fract(f)), 2.));
    }
    // The power comes on: rings that build up around the face, and then leave.
    float3 power(float2 p, float b, float px, float3 white, float3 cold) {
        float on = smoothstep(.05, .5, b) * smoothstep(2.6, 1.7, b);
        if (on <= 0) return float3(0);
        float r = length(p), a = turn1(p), full = smoothstep(.1, 1.5, b), away = 1 + .55 * smoothstep(1.7, 2.6, b) + .5 * exp(-b * 5.);
        r /= away;
        float3 c = float3(0);
        c += white * line1(r - .300, .0012, px) * step(a, full) * 1.2;
        c += cold * line1(r - .318, .0075, px) * step(a, full) * (1 - smoothstep(.22, .32, abs(fract(a * 90.) - .5))) * .8;
        c += cold * line1(r - .272, .0035, px) * step(fract(a * 3. - b * .5), .24) * 1.1;
        c += white * line1(r - .248, .0005, px) * step(fract(a * 4. + b * .35), .7) * .8;
        c += cold * line1(r - .225, .0020, px) * step(fract(a * 6. - b * .8), .12);
        c += cold * line1(r - .345, .0004, px) * step(fract(a * 2. + b * .3), .55) * .8;
        c += white * line1(r - .350, .0022, px) * step(fract(a - b * .6), .05) * 1.4;
        // The end of the line that builds the ring.
        float2 tip = float2(sin(full * 6.2831853), cos(full * 6.2831853)) * .300;
        c += white * exp(-length(p / away - tip) * 160.) * 2. * step(full, .999);
        return c * on;
    }

    // Follows the user's eye.
    float3 aim(float2 p, float t, float px, float3 white, float3 cold, float3 gold) {
        if (t <= 0) return float3(0);
        float grow = 1 + 1.6 * exp(-t * 5.), come = 1 - exp(-t * 4.);
        p /= grow;
        float r = length(p), a = turn1(p);
        float3 c = float3(0);
        c += white * line1(r - .0500, .0005, px) * step(fract(a * 4. + .06 + t * .03), .80) * .8;
        c += white * line1(r - .0780, .0019, px) * step(fract(a * 2. - t * .055), .17) * 1.0;
        c += cold * line1(r - .0780, .0003, px) * .6;
        c += cold * line1(r - .0850, .0026, px) * (1 - smoothstep(.10, .20, abs(fract(a * 150.) - .5))) * .55 * step(.18, fract(a * 2. + t * .02));
        c += cold * line1(r - .1010, .0003, px) * step(fract(a * 3. + t * .025), .55) * .55;
        c += gold * line1(r - .1010, .0014, px) * step(fract(a - t * .045), .045) * 1.1;
        c += white * line1(r - .1045, .0007, px) * step(fract(a * 2. + t * .035), .11) * .7;
        float2 k = abs(p);
        c += white * line1(min(k.x, k.y), .0004, px) * step(.058, max(k.x, k.y)) * step(max(k.x, k.y), .070) * .9;
        c += white * smoothstep(.0030, .0012, r) * .7;
        return c * come;
    }

    // The display alone, on black. Brighter than 1 is what glows.
    // more: the eyes; how full the gauges are; then the curve.
    fragment float4 visor(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]], constant float4 *more [[buffer(1)]],
                          texture2d<float> words [[texture(0)]], texture2d<float> report [[texture(1)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_zero);
        float2 size = u.frame.zw, v = (in.at - .5) * float2(size.x / size.y, 1);
        // `b` since the plate closed, `t` since the start is over.
        float px = 1 / size.y, b = u.look.x - 1.15, t = b - \(opens), leave = u.look.y;
        if (b <= 0) return float4(0);
        float3 white = float3(.80, .95, 1.), cold = float3(.22, .66, .95), gold = float3(1., .56, .16), c = float3(0);
        const float2 S = float2(\(eyes.x), \(eyes.y)), D = float2(\(dial.x), \(dial.y));
        float2 turn = float2(-u.way.x, u.way.y) * .13;
        float2 p = bend(v - turn * .5), side = float2(sign(p.x), 1);
        // The words and the gauges.
        float2 at = float2(p.x * size.y / size.x + .5, .5 - p.y);
        float4 text = words.sample(smooth, at);
        float open = smoothstep(.0, .12, (t - .55) * 1.1 - (.36 - p.y) * .9);
        float edge = exp(-pow(((t - .55) * 1.1 - (.36 - p.y) * .9) * 16., 2.)) * step(.42, abs(p.x)) * step(abs(p.x), .73);
        c += text.rgb * text.rgb * 1.25 * open + cold * edge * .06 * step(.5, fract(p.y * 160.));
        c += dial(p - D * side, p.x < 0 ? more[1].x : more[1].y, t - .75 - .15 * step(0., p.x), px, white, cold, gold);
        // The processor in the last minutes.
        const float2 G = float2(\(graph.minX), \(graph.minY)), W = float2(\(graph.width), \(graph.height));
        float2 g = (p - G) / W;
        if (g.x > 0 && g.x < 1 && g.y > -.1 && g.y < 1.1) {
            float x = g.x * \(history - 1)., f = fract(x);
            int i = int(x);
            float a = more[2 + i / 4][i % 4], b = more[2 + (i + 1) / 4][(i + 1) % 4], h = mix(a, b, f), slope = (b - a) * W.y / (W.x / \(history - 1).);
            float d = (g.y - h) * W.y / sqrt(1 + slope * slope), on = step(g.x, smoothstep(.9, 2.2, t)) * smoothstep(0., .25, g.x);
            c += white * line1(d, .0007, px) * on;
            c += cold * step(g.y, h) * step(0., g.y) * (.05 + .30 * g.y / max(h, .1)) * on * (.55 + .45 * step(.5, fract(g.x * 95.)));
            c += smoothstep(.7, 1.1, t) * (cold * line1(p.y - G.y, .0003, px) * .5 + cold * step(abs(fract(g.x * 12.) - .5), .012) * step(g.y, .10) * .6);
        }
        // The right eye has the big mark, the other a small one.
        float2 eye = more[0].xy, spot = seek(b, eye);
        float has = b - \(locks), size1 = 1 + .85 * smoothstep(\(locks), \(locks - 0.45), b) + .16 * exp(-max(has, 0.) * 9.) * step(0., has);
        c += aim((v - spot) / size1, b - \(seeks), px, white, cold, gold) * mix(1., u.wave.w, step(0., has));
        if (b > \(seeks) && b < \(measures + 0.9)) {
            // Lines over the whole display follow it.
            float2 l1 = abs(v - spot);
            float lines = smoothstep(\(seeks), \(seeks + 0.2), b) * smoothstep(\(locks + 0.5), \(locks), b);
            c += cold * (line1(l1.x, .0004, px) + line1(l1.y, .0004, px)) * step(.13, max(l1.x, l1.y)) * .55 * lines;
            // Corners close around it.
            float half1 = mix(.235, .128, smoothstep(\(locks - 0.7), \(locks), b)), box = max(l1.x, l1.y);
            c += mix(cold, white, step(0., has)) * line1(box - half1, .0011, px) * step(half1 - .030, min(l1.x, l1.y)) * smoothstep(\(seeks), \(seeks + 0.3), b) * smoothstep(\(measures + 0.9), \(measures + 0.4), b) * 1.2;
            // It has the eye.
            if (has > 0) {
                float r = length(v - eye);
                c += white * line1(r - .10 - has * .85, .0016, px) * exp(-has * 5.) * 1.8 + cold * exp(-r * 9.) * exp(-has * 9.) * .55;
            }
        }
        // It measures: a ring that fills.
        float done = clamp((b - \(measures)) / \(opens - measures - 0.15), 0., 1.), stays = smoothstep(\(opens + 0.7), \(opens + 0.1), b);
        if (b > \(measures) && stays > 0) {
            float2 m = v - eye;
            float r = length(m), a = turn1(m);
            c += white * line1(r - .1210, .0022, px) * step(a, done) * 1.3 * stays;
            c += cold * line1(r - .1210, .0004, px) * .7 * stays;
            c += cold * line1(r - .1295, .0040, px) * step(a, done) * (1 - smoothstep(.15, .25, abs(fract(a * 100.) - .5))) * .8 * stays;
        }
        c += power(v - float2(0, -.02), b, px, white, cold);
        // What it reports, until the words take its place.
        const float2 Q = float2(\(report.minX), \(report.minY)), Z = float2(\(report.width), \(report.height));
        float2 z1 = (p - Q) / Z;
        if (all(z1 > 0) && all(z1 < 1)) { float3 w = report.sample(smooth, float2(z1.x, 1 - z1.y)).rgb; c += w * w * 1.25 * smoothstep(\(opens + 0.45), \(opens + 0.15), b); }
        float2 o = v - more[0].zw;
        float r = length(o), a = turn1(o);
        c += (white * line1(r - .0340, .0004, px) * step(fract(a * 3. + .1 + t * .04), .55) + white * line1(r - .0375, .0013, px) * step(abs(fract(a * 3.) - .5), .02)) * smoothstep(.6, 1.2, t) * u.wave.w * .75;
        // From the mark a thin line leads to the words.
        float2 from = more[0].xy + float2(.108, 0), l = v - from;
        float reach = smoothstep(1.1, 1.7, t), knee = .075, along = l.x / max(.40 - from.x, .05);
        if (along > 0 && along < reach) {
            float y = min(l.x, knee) * .9;
            c += cold * line1((l.y - y) * (l.x < knee ? .743 : 1.), .0004, px) * .75 * u.wave.w;
        }
        // The horizon stays level while the head tilts.
        float lean = u.look.z, s = sin(lean), k = cos(lean);
        float2 n = v - turn * .5 - S;
        n = float2(n.x * k + n.y * s, -n.x * s + n.y * k);
        float far = abs(n.x), up = n.y - u.way.y * .22 + .02, wide = smoothstep(.7, 1.3, t);
        c += white * line1(up, .0005, px) * step(.352, far) * step(far, .352 + .050 * wide) * .8;
        for (int i = 1; i < 4; i++) c += cold * line1(abs(up) - .036 * i, .0003, px) * step(.352, far) * step(far, .352 + (i == 2 ? .022 : .013) * wide) * .7;
        // Where the head points: marks that slide along a bow.
        float2 bow = v - turn - float2(0, .452);
        bow.y += bow.x * bow.x * .30;
        float slide = bow.x - u.way.x * .55, five = step(abs(fract(slide * 10.) - .5), .5 / 10.), band = smoothstep(.30, .10, abs(bow.x)) * smoothstep(.75, 1.3, t);
        c += mix(cold, white, five) * line1((fract(slide * 50.) - .5) / 50., .0004, px) * step(0., bow.y) * step(bow.y, .008 + .008 * five) * band * .8;
        c += cold * line1(bow.y + .004, .0003, px) * band * .5;
        c += gold * step(abs(bow.x), (-.006 - bow.y) * .5) * step(-.017, bow.y) * band * 1.3;
        // Hairlines around the face, many and fine, each at its own depth.
        float show = smoothstep(.3, 1.7, t);
        float2 h1 = (v - turn * .8 - float2(0, -.02)) * float2(1.06, 1.), h2 = (v - turn * 1.2 - float2(0, -.02)) * float2(1.02, 1.);
        float r1 = length(h1), a1 = turn1(h1), r2 = length(h2), a2 = turn1(h2);
        // Only at the sides, so that brow and chin stay free.
        float s1 = smoothstep(.17, .11, abs(abs(a1 - .5) - .25)), s2 = smoothstep(.20, .13, abs(abs(a2 - .5) - .25));
        c += cold * line1(r1 - .436, .0003, px) * s1 * .8 * show;
        c += cold * line1(r1 - .4425, .0030, px) * (1 - smoothstep(.10, .22, abs(fract(a1 * 720.) - .5))) * s1 * .40 * show;
        c += white * line1(r1 - .4445, .0050, px) * step(abs(fract(a1 * 72.) - .5), .018) * s1 * .55 * show;
        c += white * line1(r1 - .4300, .0012, px) * step(fract(a1 * 2. + t * .006), .035) * s1 * .9 * show;
        c += cold * line1(r2 - .4660, .0003, px) * step(fract(a2 * 5. - t * .008), .62) * s2 * .55 * show;
        c += cold * line1(r2 - .4710, .0016, px) * step(fract(a2 * 5. - t * .008 + .2), .10) * s2 * .75 * show;
        c += gold * line1(r2 - .4660, .0010, px) * step(fract(a2 * 2. + t * .012), .016) * s2 * 1.4 * show;
        // Between the face and the words a few short bars that breathe, one for each step of the processor's curve.
        float bar = (p.y + .12) * 90., row = floor(bar);
        if (row >= 0 && row < 22) {
            int n = int(row) * 2;
            float long1 = more[2 + n / 4][n % 4];
            float2 b2 = float2(abs(p.x) - .452, fract(bar) - .5);
            c += cold * step(0., b2.x) * step(b2.x, .004 + .026 * long1) * step(abs(b2.y), .16) * step(p.x, 0.) * .55 * show;
        }
        // Close to the lens, far out of focus: a breath of light.
        float2 q = v - turn * 2.4;
        float R = length(q * float2(.90, 1.)), A = turn1(q);
        c += cold * blur1(R - .585, .004, .022) * smoothstep(.0, .12, .40 - abs(fract(A * 2. + t * .008) - .5)) * .022 * show;
        c += white * blur1(length(q - float2(.47, .33)) - .150, .001, .016) * smoothstep(.0, .12, .30 - abs(fract(turn1(q - float2(.47, .33)) - t * .012) - .5)) * .022 * show;
        c += cold * blur1(length(q - float2(-.42, -.43)) - .190, .002, .020) * smoothstep(.0, .12, .32 - abs(fract(turn1(q - float2(-.42, -.43)) + t * .01) - .5)) * .022 * show;
        // At the start a line of light reads the face.
        float scan = .47 - (b - \(reads)) * .66;
        if (b > \(reads) && b < \(reads + 1.5)) {
            float over = smoothstep(.40, .28, abs(v.x));
            c += white * exp(-abs(v.y - scan) * 420.) * over * 1.3 + cold * exp(-max(v.y - scan, 0.) * 16.) * step(scan, v.y) * .16 * over;
        }
        // It starts with a flicker, and is never quite still.
        float start = b < .5 ? .5 + .5 * step(.42, fract(b * 9.3)) : 1.;
        c *= start * (.96 + .04 * sin(b * 37.)) * (leave >= 0 ? smoothstep(.16, 0., leave) : 1.);
        return float4(c, 1);
    }

    // Lines on the face, from what the camera's code knows of it.
    struct Trace { float4 position [[position]]; float2 at; float strong; float wide; };
    vertex Trace trail(uint i [[vertex_id]], uint n [[instance_id]], constant Uniforms &u [[buffer(0)]], constant float4 *ends [[buffer(1)]]) {
        float2 a = ends[n].xy, b = ends[n].zw, e = b - a;
        float len = length(e), w = len < .0001 ? .0034 : .0016;
        float2 d = len < .0001 ? float2(1, 0) : e / len, s = float2(-d.y, d.x);
        float2 corner = float2(i == 1 || i == 3 || i == 4 ? 1 : -1, i >= 2 && i != 3 ? 1 : -1);
        float2 p = (a + b) * .5 + d * corner.x * (len * .5 + w) + s * corner.y * w;
        Trace o;
        o.position = float4(p.x * 2 * u.frame.w / u.frame.z, p.y * 2, 0, 1);
        o.at = corner; o.strong = u.span.x; o.wide = len < .0001 ? 1 : 0;
        return o;
    }
    fragment float4 trace(Trace in [[stage_in]]) {
        float d = in.wide > .5 ? length(in.at) : abs(in.at.y);
        float a = in.wide > .5 ? smoothstep(.75, .35, d) * 1.2 : smoothstep(.55, .10, d) * .55;
        return float4(float3(.55, .86, 1.) * a * in.strong, 0);
    }

    fragment float4 shrink(Corner in [[stage_in]], texture2d<float> from [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float2 uv = float2(in.at.x, 1 - in.at.y), d = 1. / float2(from.get_width(), from.get_height());
        float3 c = float3(0);
        for (int y = 0; y < 2; y++) for (int x = 0; x < 2; x++) c += from.sample(smooth, uv + (float2(x, y) * 2 - 1) * d).rgb;
        return float4(c / 4, 1);
    }

    // Softer than the four nearest points, for a small part of a camera's picture that fills the screen.
    float4 cubic(texture2d<float> from, float2 uv) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float2 size = float2(from.get_width(), from.get_height()), p = uv * size - .5, f = fract(p); p -= f;
        float2 w0 = f * (-.5 + f * (1 - .5 * f)), w1 = 1 + f * f * (-2.5 + 1.5 * f), w2 = f * (.5 + f * (2 - 1.5 * f)), w3 = f * f * (-.5 + .5 * f);
        float2 w12 = w1 + w2, a = (p - .5) / size, b = (p + .5 + w2 / w12) / size, c = (p + 2.5) / size;
        return from.sample(smooth, float2(b.x, a.y)) * w12.x * w0.y + from.sample(smooth, float2(a.x, b.y)) * w0.x * w12.y
            + from.sample(smooth, b) * w12.x * w12.y + from.sample(smooth, float2(c.x, b.y)) * w3.x * w12.y
            + from.sample(smooth, float2(b.x, c.y)) * w12.x * w3.y
            + from.sample(smooth, b) * (1 - (w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y));
    }

    fragment float4 helmet(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                           texture2d<float> light [[texture(0)]], texture2d<float> color [[texture(1)]],
                           texture2d<float> display [[texture(2)]], texture2d<float> glow [[texture(3)]], texture2d<float> haze [[texture(4)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float2 size = u.frame.zw, q = (in.at - .5) * float2(size.x / size.y, 1);
        float t = u.look.x, leave = u.look.y;
        const float2 S = float2(\(eyes.x), \(eyes.y));
        const float E = \(eyeWidth);
        float hitAt = t - .84, shake = hitAt > 0 ? exp(-hitAt * 14.) * sin(hitAt * 95.) * .010 : 0;
        float2 v = q + float2(0, shake);

        // The camera's picture: first all of it, then the face, held still as if the camera sat in the helmet.
        float near = smoothstep(0., .6, t), roll = u.look.z * near, k = mix(1., u.wave.z, near), aspect = u.look.w;
        float2 middle = mix(float2(aspect * .5, .5), u.wave.xy, near), d = (v - S * near) * float2(-1, 1);
        d = float2(d.x * cos(roll) - d.y * sin(roll), d.x * sin(roll) + d.y * cos(roll));
        float2 I = middle + d * k, uv = float2(I.x / aspect, 1 - I.y);
        // The face is an egg around the eyes, nose and mouth. Outside of it, it gets dark and out of focus, so nothing has to be cut out.
        float2 e = (v - S - float2(-u.way.x * .10, -.40 * E)) / float2(1.34 * E, 1.66 * E);
        // Narrower at the jaw, where the room would show.
        e.x *= 1 + .42 * smoothstep(.05, -.85, e.y);
        float round = length(e), away = smoothstep(.62, 1.05, round) * step(1.15, t);
        float y = cubic(light, uv).r;
        float2 h = color.sample(smooth, uv).rg;
        if (away > .01) {
            float sum = y; float2 sumH = h;
            for (int i = 1; i < 14; i++) {
                float a = float(i) * 2.39996, r = sqrt(float(i) / 13.) * .030 * away * k;
                float2 o = uv + float2(cos(a) / aspect, sin(a)) * r;
                sum += light.sample(smooth, o).r; sumH += color.sample(smooth, o).rg;
            }
            y = sum / 14; h = sumH / 14;
        } else {
            // A little sharper, since it is enlarged.
            float2 o = float2(1.6 / light.get_width(), 1.6 / light.get_height());
            float around = (light.sample(smooth, uv + float2(o.x, 0)).r + light.sample(smooth, uv - float2(o.x, 0)).r + light.sample(smooth, uv + float2(0, o.y)).r + light.sample(smooth, uv - float2(0, o.y)).r) * .25;
            y += clamp((y - around) * .55, -.05, .05);
        }
        y = (y - .0627) * 1.164; h -= .5;
        float3 seen = clamp(float3(y + 1.793 * h.y, y - .213 * h.x - .533 * h.y, y + 2.112 * h.x), 0., 1.);
        float there = step(0., uv.x) * step(uv.x, 1.) * step(0., uv.y) * step(uv.y, 1.);

        float inside = t - 1.15;
        float3 c = float3(0);
        if (inside > 0) {
            // As bright as it should be, in any room.
            float3 raw = pow(seen, 2.2) * u.way.z;
            float l = dot(raw, float3(.2126, .7152, .0722));
            float3 skin = mix(float3(l), raw, .72);
            // The light in here comes from the display: from both sides, soft from the front, and moving with what it shows.
            float3 N = float3(e.x * .92, e.y * .80, 0); N.z = sqrt(max(1 - dot(N, N), .02));
            float2 at = float2(in.at.x, 1 - in.at.y);
            float3 spill = haze.sample(smooth, at).rgb;
            float left = max(dot(N, normalize(float3(-.86, .06, .50))), 0.), right = max(dot(N, normalize(float3(.86, .06, .50))), 0.);
            float top = max(dot(N, normalize(float3(.0, .42, .91))), 0.), low = max(dot(N, normalize(float3(0, -.86, .50))), 0.);
            float live = .94 + .06 * sin(inside * 1.9 + v.y * 7.);
            // Not from straight ahead but a little from above, so that brows, nose and chin have shape.
            float3 lamp = float3(1., .93, .86) * pow(top, 3.2) * .60 + float3(.10, .46, .92) * (pow(left, 2.6) * 1.25 + pow(right, 2.6) * .85) * live
                + float3(1., .50, .18) * pow(low, 3.) * .10 + spill * 2.4;
            c = skin * lamp * 1.55;
            // Skin shines where it bends towards the lights, and its own highlights stay.
            c += float3(.30, .70, 1.) * smoothstep(.12, .55, l) * (pow(left, 7.) * 1.1 + pow(right, 7.) * .8) * .16;
            c += float3(.75, .90, 1.) * smoothstep(.42, .95, l) * top * .10;
            c *= smoothstep(1.06, .60, round) * there * u.wave.w;
            // The padding, only just there.
            float wall = smoothstep(.98, 1.25, round);
            float2 w = float2(abs(v.x), v.y);
            float rib = length((w - float2(-.10, .02)) * float2(1., .74));
            c += float3(.010, .017, .024) * wall * (.45 + .8 * cloud(v * float2(5., 3.))) * smoothstep(.95, .45, rib);
            c += float3(.030, .062, .085) * wall * (exp(-abs(rib - .665) * 90.) + .5 * exp(-abs(rib - .715) * 60.)) * smoothstep(.50, .1, abs(v.y + .02));
            // Hardly any light at first. The line that reads the face leaves some, and all of it comes when the eye is found.
            float read = smoothstep(-.03, .03, q.y - (.47 - (inside - \(reads)) * .66));
            c *= .20 + .38 * read + .42 * smoothstep(\(locks - 0.05), \(locks + 0.5), inside);
            c *= smoothstep(0., .9, inside) * (inside < .5 ? .55 + .45 * step(.45, fract(inside * 9.3)) : 1.);

            // The display is in front. Its colors part a little towards the edges, as in a lens.
            float2 m = in.at - .5, part = float2(m.x, -m.y) * dot(m, m) * .0032;
            float3 sharp = float3(display.sample(smooth, at + part).r, display.sample(smooth, at).g, display.sample(smooth, at - part).b);
            c = c * (1 - min(max(sharp.r, max(sharp.g, sharp.b)) * .35, .6)) + sharp + glow.sample(smooth, at).rgb * .75 + spill * .60;
            // Bright turns to white softly, as on film.
            c = c * (1 + c * .16) / (1 + c * .72);
            c = pow(max(c, 0.), 1 / 2.2);
            c = mix(c, c * c * (3 - 2 * c), .62);
            // Shadows a little blue, like the film stock of such shots.
            c = mix(c, c * float3(.94, 1.01, 1.05), .7);
        } else if (t < 1.0) c = seen * there;

        // The plate: from above when it closes, back up when it opens.
        float line = leave >= 0 ? mix(-.56, .60, smoothstep(.22, .55, leave)) : .60 - 1.16 * pow(clamp((t - .56) / .28, 0., 1.), 2.2);
        if (leave >= 0 || t < 1.15) {
            if (leave >= 0) { c *= smoothstep(.20, .0, leave); if (leave > .2) c = seen * there; }
            // Lower in the middle, as the front of a helmet is.
            float x = abs(q.x), edge = line + .10 * smoothstep(.0, .5, x) * step(-.55, line), over = q.y - edge;
            if (leave < 0 ? t > .5 : leave > .2) {
                // Its shadow comes first.
                c *= smoothstep(-.0, -.30, over) * .75 + .25;
                if (over > 0) {
                    float brush = soft(float2(q.x * 7., over * 900.)) * .5 + soft(float2(q.x * 70., over * 70.)) * .5;
                    float3 metal = float3(.050, .056, .064) * (.55 + .6 * brush) * (1.15 - .6 * x);
                    // Ribs and joints on its inside.
                    float rib = abs(fract(over * 5.5 + x * .8) - .5);
                    metal *= .45 + .55 * smoothstep(.0, .05, rib) + .35 * smoothstep(.10, .05, rib);
                    metal *= .3 + .7 * smoothstep(.0, .006, min(abs(x - .235), abs(x - .52)));
                    metal += float3(.55, .66, .75) * exp(-over * 520.) + float3(.10, .13, .16) * exp(-over * 34.);
                    c = metal * (leave < 0 && hitAt > 0 ? exp(-hitAt * 9.) : 1.);
                }
            }
        }
        float2 m = in.at - .5;
        c *= 1 - dot(m, m) * .55;
        c += (spark(floor(in.at * size) + floor(t * 24.) * 7.) - .5) * .020 * step(1.15, t);
        float fade = leave >= 0 ? smoothstep(.85, .55, leave) : smoothstep(0., .18, t);
        return float4(clamp(c, 0., 1.) * fade, fade);
    }
    """
}

extension Vitals {
    /// Nil on a Mac without one.
    static func battery() -> (level: Double, isCharging: Bool)? {
        guard let all = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(all)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for one in list {
            guard let info = IOPSGetPowerSourceDescription(all, one)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = info[kIOPSCurrentCapacityKey] as? Double, let most = info[kIOPSMaxCapacityKey] as? Double, most > 0 else { continue }
            return (now / most, info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

@MainActor final class Mask: NSObject, MTKViewDelegate {
    enum Order { case on, off }
    /// "Iron Man mask", and nothing else. Said again, it takes it off.
    nonisolated static func said(_ text: String) -> Order? {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init).filter { !["hey", "ok", "okay", "please", "the", "my", "put"].contains($0) }
        switch words.joined() {
        case "ironmanmask", "onironmanmask", "ironmansmask", "ironmask", "ironmanmasks", "ironmanmaskon", "maskon": return .on
        case "maskoff", "takeoffmask", "takemaskoff", "removemask", "closemask", "ironmanmaskoff": return .off
        default: return nil
        }
    }

    /// The latest picture, from the camera's queue.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var latest: (image: CVPixelBuffer, face: FacePlace?, count: Int)?
        func put(_ image: CVPixelBuffer, _ face: FacePlace?) { lock.withLock { latest = (image, face, (latest?.count ?? 0) + 1) } }
        func take() -> (image: CVPixelBuffer, face: FacePlace?, count: Int)? { lock.withLock { latest } }
        func clear() { lock.withLock { latest = nil } }
    }
    private let box = Box()
    private let painter = Painter.shared
    private var cache: CVMetalTextureCache?
    private var changer: VTPixelTransferSession?
    private var textures: [CVMetalTexture] = []
    private var used = 0
    private var sheet: Overlay?
    private var picture: MTKView?
    private var began = 0.0, left: Double?
    private var turn = 0
    private(set) var screen: NSScreen?
    private(set) var count = 0
    /// What the start comes to, so that the sounds fit.
    enum Stage: Int, CaseIterable {
        case shut, light, read, seek, lock, ready
        var time: Double { [0.84, 1.15, 1.15 + Helmet.reads, 1.15 + Helmet.seeks, 1.15 + Helmet.locks, 1.15 + Helmet.opens][rawValue] }
    }
    var onStage: ((Stage) -> Void)?
    private var stages: [Stage] = [], waited = 0.0
    var isOn: Bool { sheet != nil && left == nil }
    /// For checks.
    var isInvisible = false

    /// The display, its glow, and its haze. And the words, which change rarely.
    private struct Layers { let size: CGSize; let display, small, glow, haze, words, report: MTLTexture }
    private var layers: Layers?
    private var written = "", reported = ""

    // What moves, a little behind the face so that it does not tremble.
    private var middle = CGPoint(x: 0.89, y: 0.5), width = 0.12, roll = 0.0, yaw = 0.0, pitch = 0.0, seen = 0.0
    private var pupils = (CGPoint.zero, CGPoint.zero)
    private var lines: [[CGPoint]] = []
    private var isFirst = true, lastSeen = -Double.infinity, lastDraw = 0.0
    private var levels = (processor: 0.0, memory: 0.0)
    private var wanted = (processor: 0.0, memory: 0.0)
    private var history: [Double] = []
    /// How much brighter the face must be to be as bright as it should.
    private var gain = 1.0

    /// To be called on the camera's queue.
    nonisolated var intake: @Sendable (CVPixelBuffer, FacePlace?) -> Void { { [box] in box.put($0, $1) } }

    override init() {
        super.init()
        if let device = painter?.device { CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) }
    }

    func open(on screen: NSScreen) -> Bool {
        let scale = screen.backingScaleFactor, size = CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)
        guard let painter, cache != nil, prepare(size) else { return false }
        close(isQuick: true)
        (count, stages, waited) = (0, Stage.allCases, 0)
        self.screen = screen
        let sheet = Overlay(screen.frame, fontSize: 10)
        // Over the board.
        sheet.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        let view = MTKView(frame: CGRect(origin: .zero, size: screen.frame.size), device: painter.device)
        view.delegate = self
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = false
        view.preferredFramesPerSecond = 60
        view.drawableSize = size
        view.layer?.isOpaque = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        sheet.contentView = view
        (self.sheet, picture) = (sheet, view)
        turn += 1
        began = CACurrentMediaTime()
        if isInvisible { sheet.alphaValue = 0 }
        if isBehind { sheet.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1) }
        sheet.orderFrontRegardless()
        view.isPaused = false
        return true
    }
    func close(isQuick: Bool = false, then: (() -> Void)? = nil) {
        guard sheet != nil else { return }
        if !isQuick {
            guard left == nil else { return }
            left = CACurrentMediaTime()
            let mine = turn
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self, self.turn == mine else { return }
                self.close(isQuick: true)
                then?()
            }
            return
        }
        turn += 1
        picture?.isPaused = true
        sheet?.close()
        (sheet, picture, left, screen, layers, written) = (nil, nil, nil, nil, nil, "")
        (textures, lines) = ([], [])
        used = 0
        (isFirst, lastSeen, seen) = (true, -.infinity, 0)
        box.clear()
    }
    private func prepare(_ size: CGSize) -> Bool {
        guard let device = painter?.device else { return false }
        func make(_ part: Double, _ format: MTLPixelFormat, _ usage: MTLTextureUsage) -> MTLTexture? {
            let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Int(size.width * part), height: Int(size.height * part), mipmapped: false)
            form.usage = usage
            form.storageMode = format == .bgra8Unorm ? .shared : .private
            return device.makeTexture(descriptor: form)
        }
        guard let display = make(1, .rgba16Float, [.renderTarget, .shaderRead]), let small = make(0.25, .rgba16Float, [.renderTarget, .shaderRead, .shaderWrite]),
              let glow = make(0.25, .rgba16Float, [.shaderRead, .shaderWrite]), let haze = make(0.25, .rgba16Float, [.shaderRead, .shaderWrite]),
              let words = make(1, .bgra8Unorm, [.shaderRead]) else { return false }
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.height * Helmet.report.width), height: Int(size.height * Helmet.report.height), mipmapped: false)
        guard let report = device.makeTexture(descriptor: form) else { return false }
        layers = Layers(size: size, display: display, small: small, glow: glow, haze: haze, words: words, report: report)
        (written, reported) = ("", "")
        write(content)
        return true
    }

    // MARK: The words

    private static let dayForm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"; return f }()
    private static let timeForm: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("jmm"); return f }()
    private var content = Board.Content()
    private var drawnAt = 0.0

    func update(_ content: Board.Content) {
        self.content = content
        wanted = (content.processor, content.memory)
        history.append(content.processor)
        if history.count > Helmet.history { history.removeFirst(history.count - Helmet.history) }
        write(content)
    }
    /// All words on one sheet, which the shader bends. In screen heights from the middle, like everything here.
    private func write(_ content: Board.Content) {
        guard let layers else { return }
        let size = layers.size, u = size.height
        let time = Self.timeForm.string(from: content.now).replacingOccurrences(of: "\u{202f}", with: " ")
        let clock = time.split(separator: " ").first.map(String.init) ?? time, day = Self.dayForm.string(from: content.now)
        let battery = Vitals.battery().map { "Battery \(Int(($0.level * 100).rounded()))%\($0.isCharging ? ", plugged in" : "")" } ?? ""
        let next = content.events.first.map { ($0.title, Self.timeForm.string(from: $0.start)) }
        let rows = content.sessions.prefix(4).map { (title: $0.title, state: Board.ago($0, at: content.now), kind: $0.state) }
        let all = "\(clock)\(day)\(battery)\(String(describing: next))\(rows)\(Int(content.processor * 100)) \(Int(content.memory * 100))"
        guard all != written else { return }
        written = all
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info), let data = context.data else { return }
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = before }
        let white = NSColor(red: 0.86, green: 0.96, blue: 1, alpha: 1), cold = NSColor(red: 0.42, green: 0.74, blue: 0.95, alpha: 1)
        // `points` as on a screen 1117 high. `y`: the line the letters stand on.
        func put(_ text: String, _ points: Double, _ weight: NSFont.Weight, _ color: NSColor, _ x: Double, _ y: Double, _ side: NSTextAlignment, wide: Double = 0.31, spread: Double = 0) {
            let style = NSMutableParagraphStyle()
            style.alignment = side
            style.lineBreakMode = .byTruncatingTail
            let font = NSFont.systemFont(ofSize: points / 1117 * u, weight: weight)
            let words = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style, .kern: spread * points / 1117 * u])
            let w = wide * u, left = size.width / 2 + x * u - (side == .left ? 0 : side == .right ? w : w / 2)
            words.draw(with: CGRect(x: left, y: size.height / 2 + y * u, width: w, height: font.ascender - font.descender), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
        func rule(_ x: Double, _ y: Double, _ w: Double, _ alpha: Double) {
            context.setFillColor(cold.withAlphaComponent(alpha).cgColor)
            context.fill(CGRect(x: size.width / 2 + x * u, y: size.height / 2 + y * u, width: w * u, height: max(1, u * 0.0007)))
        }
        put(clock, 84, .thin, white, -0.732, 0.255, .left, spread: -0.02)
        rule(-0.728, 0.246, 0.25, 0.55)
        put(day, 17, .regular, white, -0.728, 0.213, .left)
        put(battery, 14, .regular, cold, -0.728, 0.188, .left)
        if let next {
            put("Next, at \(next.1)", 14, .regular, cold, -0.728, 0.128, .left)
            put(next.0, 18, .medium, white, -0.728, 0.100, .left)
        }
        put("Processor, last \(Helmet.history) seconds", 13, .regular, cold, -0.728, 0.030, .left)
        put("\(Int((content.processor * 100).rounded()))", 50, .thin, white, -Helmet.dial.x, Helmet.dial.y - 0.026, .center, spread: -0.02)
        put("Processor", 14, .regular, cold, -Helmet.dial.x, Helmet.dial.y - 0.138, .center)
        put("\(Int((content.memory * 100).rounded()))", 50, .thin, white, Helmet.dial.x, Helmet.dial.y - 0.026, .center, spread: -0.02)
        put("Memory", 14, .regular, cold, Helmet.dial.x, Helmet.dial.y - 0.138, .center)

        put("Your AIs", 26, .light, white, 0.728, 0.258, .right)
        rule(0.728 - 0.29, 0.246, 0.29, 0.55)
        if rows.isEmpty { put("No Claude Code sessions today", 16, .regular, cold, 0.728, 0.205, .right) }
        for (index, row) in rows.enumerated() {
            let y = 0.206 - Double(index) * 0.074
            let color = row.kind == .working ? NSColor(red: 1, green: 0.70, blue: 0.30, alpha: 1) : row.kind == .stopped ? NSColor(red: 1, green: 0.32, blue: 0.24, alpha: 1) : cold
            put(row.title, 17, .medium, white, 0.716, y, .right, wide: 0.28)
            put(row.state, 14, .regular, color, 0.716, y - 0.024, .right, wide: 0.28)
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: size.width / 2 + 0.7235 * u, y: size.height / 2 + (y - 0.019) * u, width: 0.0028 * u, height: 0.040 * u))
        }
        layers.words.replace(region: MTLRegionMake2D(0, 0, Int(size.width), Int(size.height)), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
    }
    /// What happens while it starts. All of it is so: the size of the camera's picture, and whether there is a face. Only the measuring is for show.
    private func report(at time: Double) {
        guard let layers, time > 0, time < Helmet.opens + 0.6 else { return }
        let hasFace = lastSeen > -.infinity, share = min(max((time - Helmet.measures) / (Helmet.opens - Helmet.measures - 0.15), 0), 1)
        let title = time < Helmet.reads ? "Starting up" : time < Helmet.seeks ? "Reading your face" : time < Helmet.locks ? "Finding your eye" : time < Helmet.measures ? "Eye locked" : share < 1 ? "Calibrating" : "Ready"
        var rows: [(String, String)] = []
        if time > 0.35 { rows.append(("Display", time > 0.7 ? "on" : "…")) }
        if time > 0.75 { rows.append(("Camera", time > 1.1 ? "\(sharpness.0) × \(sharpness.1)" : "…")) }
        if time > Helmet.reads { rows.append(("Face", hasFace && time > Helmet.reads + 1.1 ? "found" : "looking")) }
        if time > Helmet.seeks { rows.append(("Targeting", "on")) }
        if time > Helmet.seeks + 0.2 { rows.append(("Your eye", time > Helmet.locks ? "locked" : "looking")) }
        if time > Helmet.measures { rows.append(("Calibration", "\(Int(share * 100))%")) }
        let all = title + rows.map { $0.0 + $0.1 }.joined()
        guard all != reported else { return }
        reported = all
        let w = layers.report.width, h = layers.report.height, u = layers.size.height, info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info), let data = context.data else { return }
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = before }
        let white = NSColor(red: 0.86, green: 0.96, blue: 1, alpha: 1), cold = NSColor(red: 0.42, green: 0.74, blue: 0.95, alpha: 1)
        func put(_ text: String, _ points: Double, _ weight: NSFont.Weight, _ color: NSColor, x: Double, y: Double) {
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: points / 1117 * u, weight: weight), .foregroundColor: color]).draw(at: CGPoint(x: x * u, y: y * u))
        }
        put(title, 30, .light, white, x: 0, y: 0.345)
        context.setFillColor(cold.withAlphaComponent(0.55).cgColor)
        context.fill(CGRect(x: 0, y: 0.335 * u, width: 0.27 * u, height: max(1, u * 0.0007)))
        for (index, row) in rows.enumerated() {
            let y = 0.290 - Double(index) * 0.036
            put(row.0, 16, .regular, cold, x: 0, y: y)
            put(row.1, 16, .medium, white, x: 0.135, y: y)
        }
        layers.report.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
    }
    private var sharpness = (0, 0)
    /// Behind the wallpaper, for a check.
    fileprivate var isBehind = false
    fileprivate var window: Int { sheet?.windowNumber ?? 0 }

    // MARK: Drawing

    private func follow(_ face: FacePlace?, isNew: Bool, at now: Double) {
        let step = min(now - lastDraw, 0.1)
        lastDraw = now
        /// Slow when it only trembles, fast when it moves. `size`: an eye width.
        func go(_ from: Double, _ to: Double, _ size: Double, _ least: Double = 2.5) -> Double {
            isFirst ? to : from + (to - from) * (1 - exp(-step * (least + 80 * abs(to - from) / size)))
        }
        func go(_ from: CGPoint, _ to: CGPoint, _ size: Double, _ least: Double = 2.5) -> CGPoint { CGPoint(x: go(from.x, to.x, size, least), y: go(from.y, to.y, size, least)) }
        levels = (levels.processor + (wanted.processor - levels.processor) * 0.06, levels.memory + (wanted.memory - levels.memory) * 0.06)
        if face != nil, isNew { lastSeen = now }
        // Turned away for a moment, the face stays. Only when nobody is there it fades.
        seen += ((now - lastSeen < 2.5 ? 1 : 0.25) - seen) * (1 - exp(-step * 3))
        guard let face else { return }
        middle = go(middle, face.middle, face.width)
        width = go(width, face.width, face.width, 1.2)
        roll = go(roll, face.roll, 0.6)
        yaw = go(yaw, face.yaw, 0.8)
        pitch = go(pitch, face.pitch, 0.8)
        pupils = (go(pupils.0, place(face.pupils.0), Helmet.eyeWidth, 6), go(pupils.1, place(face.pupils.1), Helmet.eyeWidth, 6))
        let new = face.lines.map { $0.map(place) }
        lines = isFirst || lines.map(\.count) != new.map(\.count) ? new : zip(lines, new).map { zip($0, $1).map { go($0, $1, Helmet.eyeWidth, 6) } }
        isFirst = false
    }
    /// The face still tilts a little in its helmet.
    private var held: Double { roll * 0.8 }
    private var zoom: Double { max(width, 0.03) / Helmet.eyeWidth }
    /// From the camera's picture to the screen, in screen heights from its middle, as in a mirror.
    private func place(_ point: CGPoint) -> CGPoint {
        let x = (point.x - middle.x) / zoom, y = (point.y - middle.y) / zoom, c = cos(-held), s = sin(-held)
        return CGPoint(x: Helmet.eyes.x - (x * c - y * s), y: Helmet.eyes.y + (x * s + y * c))
    }

    private func uniforms(_ time: Double, leave: Double, aspect: Double) -> (Uniforms, [SIMD4<Float>]) {
        var all = Uniforms()
        let size = layers?.size ?? .zero, inside = time - 1.15
        all.frame = SIMD4(0, 0, Float(size.width), Float(size.height))
        all.look = SIMD4(Float(time), Float(leave), Float(held), Float(aspect))
        all.wave = SIMD4(Float(middle.x), Float(middle.y), Float(zoom), Float(seen))
        all.way = SIMD4(Float(yaw), Float(pitch), Float(gain), 0)
        // The lines on the face come with the light that reads it, and then almost go.
        func ease(_ a: Double, _ b: Double) -> Double { let x = min(max((inside - a) / (b - a), 0), 1); return x * x * (3 - 2 * x) }
        all.span.x = Float((ease(Helmet.reads + 0.3, Helmet.reads + 1.3) - 0.93 * ease(Helmet.locks + 0.3, Helmet.opens)) * seen * (leave >= 0 ? 0 : 1))
        // The right one on the screen has the big mark.
        let (a, b) = pupils.0.x > pupils.1.x ? pupils : (pupils.1, pupils.0)
        var curve = [Double](repeating: history.first ?? 0, count: max(0, Helmet.history - history.count)) + history
        curve = curve.map { min(max($0, 0.02), 1) }
        return (all, [SIMD4(Float(a.x), Float(a.y), Float(b.x), Float(b.y)), SIMD4(Float(levels.processor), Float(levels.memory), 0, 0)]
            + stride(from: 0, to: curve.count, by: 4).map { SIMD4(Float(curve[$0]), Float(curve[$0 + 1]), Float(curve[$0 + 2]), Float(curve[$0 + 3])) })
    }
    /// Lines, and a dot where two meet. In one packet, so not more than fit.
    private var trail: [SIMD4<Float>] {
        var all: [SIMD4<Float>] = []
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) { all.append(SIMD4(Float(a.x), Float(a.y), Float(b.x), Float(b.y))) }
            for a in line { all.append(SIMD4(Float(a.x), Float(a.y), Float(a.x), Float(a.y))) }
        }
        return Array(all.prefix(250))
    }
    /// The whole shot, in the order in which light goes.
    private func paint(_ time: Double, leave: Double, aspect: Double, to pass: MTLRenderPassDescriptor, wait: Bool = false, then: (MTLCommandBuffer) -> Void = { _ in }) {
        guard let painter, let layers, let buffer = painter.start() else { return }
        let (all, more) = uniforms(time, leave: leave, aspect: aspect), kept = textures
        func onto(_ texture: MTLTexture) -> MTLRenderPassDescriptor {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            return pass
        }
        report(at: time - 1.15)
        painter.add("visor", all, more, [layers.words, layers.report], to: onto(layers.display), in: buffer, also: all.span.x > 0.001 ? ("trace", trail) : nil)
        painter.add("shrink", all, [], [layers.display], to: onto(layers.small), in: buffer)
        let u = Float(layers.small.height)
        MPSImageGaussianBlur(device: painter.device, sigma: u * 0.0045).encode(commandBuffer: buffer, sourceTexture: layers.small, destinationTexture: layers.glow)
        MPSImageGaussianBlur(device: painter.device, sigma: u * 0.045).encode(commandBuffer: buffer, sourceTexture: layers.small, destinationTexture: layers.haze)
        painter.add("helmet", all, [], kept.compactMap(CVMetalTextureGetTexture) + [layers.display, layers.glow, layers.haze], to: pass, in: buffer)
        // They must stay until the graphics chip is done with them.
        buffer.addCompletedHandler { _ in _ = kept }
        then(buffer)
        painter.finish(buffer, wait: wait)
    }

    /// The shader reads one format only. Cameras have others too.
    private func readable(_ image: CVPixelBuffer) -> CVPixelBuffer? {
        let format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        if CVPixelBufferGetPixelFormatType(image) == format { return image }
        if changer == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &changer) }
        guard let changer, let new = Self.buffer(CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image), format),
              VTPixelTransferSessionTransferImage(changer, from: image, to: new) == noErr else { return nil }
        return new
    }
    static func buffer(_ width: Int, _ height: Int, _ format: OSType) -> CVPixelBuffer? {
        var new: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, [kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &new)
        return new
    }
    /// What it got, for the log.
    var state: String {
        guard let latest = box.take() else { return "no pictures came" }
        return "\(latest.count) pictures came, format \(CVPixelBufferGetPixelFormatType(latest.image)), face \(latest.face != nil), textures \(textures.count)"
    }
    private func load(_ image: CVPixelBuffer) {
        guard let cache, let image = readable(image) else { return }
        let new = [(0, MTLPixelFormat.r8Unorm), (1, .rg8Unorm)].compactMap { plane, format -> CVMetalTexture? in
            var one: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, image, nil, format, CVPixelBufferGetWidthOfPlane(image, plane), CVPixelBufferGetHeightOfPlane(image, plane), plane, &one)
            return one
        }
        if new.count == 2 { textures = new }
        sharpness = (CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image))
        // How bright the cheeks, the nose and the forehead are.
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0)?.assumingMemoryBound(to: UInt8.self) else { return }
        let wide = CVPixelBufferGetWidth(image), high = CVPixelBufferGetHeight(image), row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        var sum = 0.0, many = 0.0
        for y in stride(from: -1.1, through: 0.5, by: 0.1) { for x in stride(from: -0.6, through: 0.6, by: 0.1) {
            let i = Int((middle.x + x * width) * Double(high)), j = Int((1 - middle.y - y * width) * Double(high))
            guard i >= 0, i < wide, j >= 0, j < high else { continue }
            sum += pow(min(max((Double(base[j * row + i]) - 16) / 219, 0), 1), 2.2)
            many += 1
        } }
        guard many > 20 else { return }
        let should = min(max(0.30 / max(sum / many, 0.004), 0.5), 5)
        gain = isFirst ? should : gain + (should - gain) * 0.06
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let latest = box.take() else {
            // It begins with the first picture.
            began = CACurrentMediaTime()
            return
        }
        let now = CACurrentMediaTime(), isNew = latest.count != used
        follow(latest.face, isNew: isNew, at: now)
        if isNew { load(latest.image); used = latest.count }
        // It cannot lock on an eye that it does not see, so there it waits, but not forever.
        if abs(now - began - 1.15 - (Helmet.locks - 0.5)) < 0.05, now - lastSeen > 0.5, waited < 10 { began += now - drawnAt; waited += now - drawnAt }
        drawnAt = now
        guard textures.count == 2, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        paint(now - began, leave: left.map { now - $0 } ?? -1, aspect: Double(CVPixelBufferGetWidth(latest.image)) / Double(CVPixelBufferGetHeight(latest.image)), to: pass) { $0.present(drawable) }
        count += 1
        while left == nil, let next = stages.first, now - began >= next.time { stages.removeFirst(); onStage?(next) }
    }

    /// One moment with a given picture, for a check.
    fileprivate func still(_ image: CVPixelBuffer, _ face: FacePlace, at time: Double, leave: Double = -1, size: CGSize) -> (CGImage, Double) {
        if layers == nil { precondition(prepare(size)) }
        for _ in 0..<2 { isFirst = true; follow(face, isNew: true, at: time) }
        isFirst = true
        load(image)
        isFirst = false
        (seen, levels, lastSeen) = (1, wanted, time)
        let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        form.usage = [.renderTarget, .shaderRead]
        form.storageMode = .shared
        let texture = painter!.device.makeTexture(descriptor: form)!, pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        var costs: [Double] = []
        for _ in 0..<8 {
            paint(time, leave: leave, aspect: Double(CVPixelBufferGetWidth(image)) / Double(CVPixelBufferGetHeight(image)), to: pass, wait: true)
            costs.append(painter!.cost)
        }
        return (picture(of: texture), median(costs))
    }
    private func picture(of texture: MTLTexture) -> CGImage {
        let w = texture.width, h = texture.height, info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
        texture.getBytes(context.data!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return context.makeImage()!
    }

    /// As if a camera saw it, so that none is needed: a photo from a file, or a drawn face.
    static func dummy(_ photo: CGImage? = nil) -> (CVPixelBuffer, FacePlace) {
        let w = 1280, h = 720, image = buffer(w, h, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)!, colors = buffer(w, h, kCVPixelFormatType_32BGRA)!
        CVPixelBufferLockBaseAddress(colors, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(colors), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(colors), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(red: 0.55, green: 0.58, blue: 0.55, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ r: Double, _ g: Double, _ b: Double) {
            context.setFillColor(red: r, green: g, blue: b, alpha: 1)
            context.fillEllipse(in: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry))
        }
        if let photo {
            context.interpolationQuality = .high
            let wide = Double(photo.width) / Double(photo.height) * Double(h)
            context.draw(photo, in: CGRect(x: (Double(w) - wide) / 2, y: 0, width: wide, height: Double(h)))
        } else {
            oval(640, 60, 260, 170, 0.2, 0.25, 0.4)
            oval(640, 250, 62, 110, 0.62, 0.45, 0.36)
            oval(640, 440, 128, 165, 0.22, 0.15, 0.11)
            oval(640, 395, 112, 150, 0.80, 0.60, 0.49)
            oval(640, 372, 17, 34, 0.72, 0.51, 0.41)
            oval(640, 305, 42, 11, 0.62, 0.30, 0.28)
            for x in [592.0, 688] {
                oval(x, 452, 30, 6, 0.24, 0.16, 0.12)
                oval(x, 425, 21, 10, 0.95, 0.95, 0.95)
                oval(x + 4, 425, 8, 8, 0.2, 0.14, 0.1)
            }
        }
        CVPixelBufferUnlockBaseAddress(colors, [])
        var changer: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &changer)
        precondition(VTPixelTransferSessionTransferImage(changer!, from: colors, to: image) == noErr)
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x / 720, y: y / 720) }
        var face = FacePlace(eyes: (at(592, 425), at(688, 425)), pupils: (at(596, 425), at(692, 425)), yaw: 0.05, pitch: 0.02)
        if photo != nil {
            let find = VNDetectFaceLandmarksRequest()
            try? VNImageRequestHandler(cvPixelBuffer: image).perform([find])
            if let one = find.results?.first, let place = Eye.place(one, yaw: one.yaw?.doubleValue ?? 0, pitch: one.pitch?.doubleValue ?? 0, in: CGSize(width: w, height: h)) { face = place } else { print("no face in the photo") }
        }
        return (image, face)
    }
    /// The photo a check should use, if one is given.
    static var photo: CGImage? {
        ProcessInfo.processInfo.environment["MASK_PHOTO"].flatMap { NSImage(contentsOfFile: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    }
    static func example(_ now: Date) -> Board.Content {
        var content = Board.Content(knowsCalendar: true, processor: 0.44, memory: 0.88, now: now)
        content.sessions = [
            .init(id: "1", title: "Fix the login screen", project: "shop", state: .working, date: now, left: 1300),
            .init(id: "4", title: "Photos for the front page", project: "site", state: .working, date: now, helpers: 3, left: 280),
            .init(id: "2", title: "Invoices as PDF files with the new logo", project: "billing", state: .finished, date: now.addingTimeInterval(-240)),
            .init(id: "3", title: "Faster search", project: "shop", state: .stopped, date: now.addingTimeInterval(-4000)),
        ]
        content.events = [.init(title: "Call with the studio", start: now.addingTimeInterval(3000))]
        return content
    }
}

/// Pictures of the mask.
@MainActor func checkMask(_ folder: String) {
    let mask = Mask(), size = CGSize(width: 3456, height: 2234), (image, face) = Mask.dummy(Mask.photo)
    var content = Mask.example(Date())
    for i in 0..<Helmet.history {
        content.processor = 0.40 + 0.16 * sin(Double(i) * 0.5) * sin(Double(i) * 0.21) + 0.10 * sin(Double(i) * 1.7)
        mask.update(content)
    }
    for (name, time, leave) in [("mask-1", 0.72, -1.0), ("mask-2", 2.1, -1), ("mask-3", 3.2, -1), ("mask-4", 5.35, -1), ("mask-5", 6.10, -1), ("mask-6", 7.2, -1), ("mask-7", 8.7, -1), ("mask-8", 15, -1), ("mask-9", 18, 0.4)] {
        let (picture, cost) = mask.still(image, face, at: time, leave: leave, size: size)
        save(picture, "\(folder)/\(name).png")
        print(String(format: "%@: %.2f ms", name, cost * 1000))
    }
    exit(0)
}
/// The whole way: a camera's picture in the format cameras give by themselves, what the camera's code makes of it, and a real window, behind the wallpaper.
@MainActor func checkMaskWay(_ folder: String) {
    let mask = Mask(), eye = Eye(), (image, _) = Mask.dummy(Mask.photo), screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map(CGDisplayIsBuiltin) == 1 } ?? NSScreen.screens[0]
    var changer: VTPixelTransferSession?
    let other = Mask.buffer(1280, 720, kCVPixelFormatType_422YpCbCr8)!
    VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &changer)
    precondition(VTPixelTransferSessionTransferImage(changer!, from: image, to: other) == noErr)
    typealias Take = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    let take = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Take.self)
    for (name, picture) in [("way-2vuy", other), ("way-420v", image)] {
        mask.isBehind = true
        precondition(mask.open(on: screen))
        eye.hand(to: mask.intake)
        mask.update(Mask.example(Date()))
        let feed = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in eye.check(picture) }
        var heard: [Mask.Stage] = []
        mask.onStage = { heard.append($0) }
        RunLoop.main.run(until: Date().addingTimeInterval(11.5))
        precondition(heard == Mask.Stage.allCases, "\(heard)")
        // Only this window, not what is in front of it.
        if let shot = take(.null, 8, UInt32(mask.window), 1)?.takeRetainedValue() { save(shot, "\(folder)/\(name).png") } else { print("no picture of the window") }
        print("\(name): drawn \(mask.count) times, \(mask.state)")
        precondition(mask.count > 60, "the mask must draw")
        feed.invalidate()
        mask.close(isQuick: true)
    }
    exit(0)
}
