import AppKit
import MetalKit

// Goggles for the dark: a lake at night as a real image intensifier shows it, and the user's own camera seen the same way.

private let nightVisionLight = """
// One tube has one phosphor, so everything here is only a brightness. It gets its color at the very end.
float3 nightVisionPhosphor(float v, float white) {
    v = max(v, 0.);
    v = v < .5 ? v : .5 + .75 * (1 - exp(-(v - .5) / .75));
    float3 green = float3(0, .010, .003) + float3(.17, .76, .19) * v + float3(.62, .42, .54) * pow(saturate(v - .35), 1.6);
    float3 pale = float3(.004, .007, .014) + float3(.50, .68, .88) * v + float3(.45, .34, .22) * pow(saturate(v - .4), 1.5);
    return mix(green, pale, white);
}
// Single photons: the darker, the rougher. `rough` 1 is a tube at its limit.
float nightVisionPhotons(float v, float2 px, float t, float rough, float rate) {
    float n = floor(t * rate);
    float2 jump = floor(hash22(float2(fmod(n, 977.), 3.)) * 911.);
    float fine = hash2(px + jump) - .5, soft = noise2((px + jump.yx) / 2.3) - .5;
    float w = max(v, 0.);
    w += (fine * .55 + soft * .9) * sqrt(w * .10 + .0012) * rough;
    // Now and then a whole burst hits the screen.
    float burst = noise2((px + jump * 1.7) / 1.9);
    return w + smoothstep(.945, .995, burst) * rough * .34 / (1 + w * 7.);
}
// The ends of the glass fibers that carry the picture, in six-sided bundles.
float nightVisionFibers(float2 px) {
    float2 s = float2(1, 1.7320508), p = px / 5.2;
    float2 a = (fract(p / s) - .5) * s, b = (fract(p / s + .5) - .5) * s;
    float2 q = abs(dot(a, a) < dot(b, b) ? a : b);
    return 1 - .055 * smoothstep(.36, .5, max(dot(q, s * .5), q.x));
}

"""

private let nightVisionScene = """
struct nightVisionScene { float cx, t, lit, haze, flash; float4 heli; int fine; };

// The middle of the nearest ruin.
float nightVisionRuinAt(float x) { return -6.5 + 328. * round((x + 6.5) / 328.); }
// The places along the shore: 0 the abbey, 1 a boathouse, 2 a bridge, 3 standing stones and a dead tree.
float nightVisionSiteAt(float x) { return -6.5 + 82. * round((x + 6.5) / 82.); }
int nightVisionSiteKind(float at) { int n = int(round((at + 6.5) / 82.)) % 4; return n < 0 ? n + 4 : n; }
float nightVisionStars(float2 g, float cell, float many, float power, float t) {
    float2 c = g / cell, id = floor(c), h = hash22(id + 71.);
    float r = hash2(id + 7.);
    if (r > many) return 0;
    float2 off = (fract(c) - .18 - .64 * h) * cell * 1080.;
    float b = pow(hash2(id + 31.), power), size = .62 + .75 * b;
    b *= .82 + .18 * sin(t * (2. + 5. * h.x) + h.y * 50.);
    float d = dot(off, off);
    return b * (exp(-d / (size * size)) * 2.6 + .035 * b * b * exp(-d / 90.));
}
// How strong the milky way is here.
float nightVisionMilk(float2 g) {
    float2 q = turn(-.33) * (g - float2(.35, .30));
    float n = fbm2(q * float2(1.6, 3.1) + 9.);
    float band = exp(-pow(abs(q.y + (n - .5) * .16) / .19, 2.));
    if (band < .02) return 0;
    float lane = smoothstep(.10, .0, abs(q.y - .02 + (n - .5) * .30)) * smoothstep(.35, .62, fbm2(q * float2(2.3, 5.) + 31.));
    return band * (.35 + n) * (1 - .75 * lane);
}
float nightVisionSky(float2 g, thread const nightVisionScene &s) {
    float up = max(g.y, 0.);
    float2 far = g + float2(s.t * .0006, 0);
    float v = .040 + .150 * exp(-up * 2.8);
    float milk = nightVisionMilk(far);
    float cloud = smoothstep(.46, .80, fbm2(float2(g.x * .8 + s.t * .006, g.y * 2.6 + s.t * .001) + 3.)) * (.35 + .65 * s.haze);
    float stars = nightVisionStars(far, .0125, .40 + .5 * milk, 5., s.t) * .8 + nightVisionStars(far + 5.3, .034, .55, 5., s.t) * 1.5 + nightVisionStars(far + 9.1, .125, .5, 3., s.t) * 2.6;
    if (s.fine > 0 && milk > .05) stars += nightVisionStars(far + 2.7, .0072, .25 + .75 * milk, 3.5, s.t) * .42;
    v += milk * .26;
    v = mix(v + stars * smoothstep(-.02, .22, up), .15 + .06 * exp(-up * 3.), cloud * .80);
    return v + s.flash * (.10 + .25 * cloud);
}
// A fir. Gives how much it covers, and how bright its needles are.
float2 nightVisionFir(float2 p, float high, float seed, float soft) {
    float y = p.y / high, x = abs(p.x);
    if (y > 1.02 || y < -.05 || x > high * .27) return 0;
    float side = p.x < 0 ? 0. : 40.;
    float along = p.y + x * .42, tier = (along + (noise2(p * .9 + seed * 70.) - .5) * .55) * (1.05 + .3 * hash1(seed)) + seed * 17. + (p.x < 0 ? .43 : 0.);
    float id = floor(tier), f = fract(tier), own = hash1(id + side + seed * 91.);
    float wide = high * .215 * pow(saturate(1 - y), .82) * (.62 + .38 * own) * (1.05 - .52 * f) * smoothstep(-.02, .10, y);
    float needles = noise2(float2(p.x * 4.6 + seed * 50., along * 7.5)) * .68 + noise2(float2(p.x * 13. + seed * 50., (p.y + x * .7) * 21.)) * .32;
    float d = wide - x + (needles - .52) * (.40 + wide * .35);
    float cover = smoothstep(-soft, soft, d) * smoothstep(.18, .40, needles + .75 * (1 - x / max(wide, .01)));
    cover = max(cover, smoothstep(soft, -soft, x - .011 * high * (1 - y)));
    float shade = (.34 + .78 * needles) * (.74 + .36 * (1 - f)) * (.80 + .30 * smoothstep(-1., 1., p.x / (wide + .1)));
    return float2(cover, shade);
}
// A tree with a round, loose crown.
float2 nightVisionCrown(float2 p, float high, float seed, float soft) {
    float2 q = (p - float2(0, high * .60)) / float2(high * .27, high * .40);
    float r = length(q);
    if (r > 1.5) return float2(smoothstep(soft, -soft, abs(p.x) - .018 * high) * step(p.y, high * .6), .3);
    float big = noise2(p * .75 + seed * 90.), small = noise2(p * 3.6 + seed * 30.);
    float d = 1 - r + (big - .5) * .85 + (small - .5) * .42;
    float cover = smoothstep(-soft * .3, soft * .3 + .05, d);
    float trunk = smoothstep(soft, -soft, abs(p.x + sin(p.y * .7 + seed * 9.) * .16) - .018 * high) * step(p.y, high * .6);
    return float2(max(cover, trunk), mix(.30, (.30 + .95 * small) * (.62 + .30 * q.y + .28 * q.x + .3 * big), cover));
}
float2 nightVisionWoods(float x, float y, float row, float soft) {
    float cell = 5.4 + row * .5, n = floor(x / cell);
    float2 all = 0;
    for (int i = 0; i < 3; i++) {
        float id = n + float((i + 1) % 3 - 1);
        float a = hash2(float2(id, row * 13. + 3.)), b = hash2(float2(id, row * 7. + 41.));
        float2 p = float2(x - (id + .5 + (b - .5) * .7) * cell, y);
        if (abs(p.x) > cell * 1.1 || y > (7.5 + 13. * a) * 1.4) continue;
        // Clearings let the sky in.
        float open = noise2(float2(id * .23 + row * 3.7, row * 5.));
        float high = (7.5 + 13. * a) * (.42 + .95 * smoothstep(.22, .72, open));
        float2 one = b > .30 ? nightVisionFir(p, high, a, soft) : nightVisionCrown(p, high * .72, a, soft);
        all = float2(all.x + one.x * (1 - all.x), all.y + one.x * (1 - all.x) * one.y);
    }
    if (y > 3.5) return all;
    // Undergrowth.
    float bush = noise2(float2(x * .55, row * 9.)) * 2.3 + noise2(float2(x * 2.7, y * 2.2 + row)) * 1.1;
    float low = smoothstep(-soft, soft, bush - y) * (1 - all.x);
    return float2(all.x + low, all.y + low * (.28 + .7 * noise2(float2(x, y) * 3.4 + row)));
}

float nightVisionLimb(float2 p, float2 a, float2 b, float ra, float rb) {
    float2 e = b - a, w = p - a;
    float h = saturate(dot(w, e) / dot(e, e));
    return length(w - e * h) - mix(ra, rb, h);
}
float nightVisionMelt(float a, float b, float k) { float h = saturate(.5 + .5 * (b - a) / k); return mix(b, a, h) - k * h * (1 - h); }
// The ruin: the end wall of a long nave, one side of its arches, and what is left of the tower.
float nightVisionArch(float2 p, float wide, float spring) {
    p.x = abs(p.x);
    if (p.y < spring) return max(p.x - wide, -p.y);
    return length(float2(p.x + wide * .9, p.y - spring)) - wide * 1.9;
}
// Where a wall has broken off, in steps of whole blocks.
float nightVisionTop(float n, float wide, float seed, float3 slope) {
    float at = (n + .5 - seed) * wide;
    return floor((slope.x - slope.y * abs(at) + slope.z * (1.5 * noise2(float2(at * .34, seed * 9.)) + .46 * hash2(float2(n, seed)) - .8)) / .44) * .44 - .16 * hash2(float2(n, seed + 5.));
}
// The distance to it from below or above.
float nightVisionBroken(float2 p, float wide, float seed, float3 slope) {
    float least = slope.x - slope.y * (abs(p.x) + wide * 1.5) - slope.z * .8 - .78;
    if (p.y < least - .8) return p.y - least;
    // Nothing breaks along a ruler.
    p += (float2(noise2(p * 2.9), noise2(p * 2.9 + 17.)) - .5) * .20;
    float x = p.x / wide + seed, n = floor(x), f = x - n, by = f < .5 ? -1. : 1.;
    return min(p.y - nightVisionTop(n, wide, seed, slope), max((f < .5 ? f : 1 - f) * wide, p.y - nightVisionTop(n + by, wide, seed, slope)));
}
// Bars of stone in the great window: four lights, a rose, and what is open between them.
float nightVisionTracery(float2 q) {
    float lx = (fract(q.x / 1.175) - .5) * 1.175;
    float light = nightVisionArch(float2(lx, q.y - 3.4), .495, 3.15);
    float2 c = q - float2(0, 8.72);
    float r = length(c), a = (fract(atan2(c.y, c.x) / 6.28318 * 6.) - .5) * 1.0472;
    float foil = min(length(r * float2(cos(a), sin(a)) - float2(.66, 0)) - .285, r - .24);
    // Struts hold the rose in its frame.
    float open = min(light, min(foil, max(max(1.20 - r, .115 - light), .075 - r * sin(.5236 - abs(a)))));
    // One corner has fallen out.
    float2 w = q - float2(1.45, 7.75);
    return min(open, length(w) - .72 - .22 * sin(atan2(w.y, w.x) * 5. + 1.));
}
float nightVisionWalls(float3 p) {
    // Each part is only looked at where it can be near.
    float wall = max(p.x - 9.4, -12.4 - p.x), end = 7.4 - p.x, tower = p.x + 11.9;
    if (wall < 1.) {
        // The nave's side, open arches in two rows.
        float3 a = p - float3(-1.5, 0, 0);
        float ax = (floor(a.x / .57 + .3) + .2) * .57;
        // How it is broken matters only close to it.
        float slab = max(abs(a.x) - 10.5, abs(a.z) - .55);
        float torn = slab > .45 ? a.y - 14. : nightVisionBroken(float2(a.x, a.y + 3.4 * smoothstep(3.5, 5.2, ax) * smoothstep(8.8, 7., ax) + .10 * ax), .57, .3, float3(10.9, 0, 3.6));
        wall = max(max(abs(a.x) - 10.5, abs(a.z) - .55), torn);
        float bay = (fract(a.x / 3.5 + .5) - .5) * 3.5;
        float low = nightVisionArch(float2(bay, a.y), 1.12, 3.3), high = nightVisionArch(float2(bay, a.y - 6.6), .46, 1.5);
        // Each arch steps back twice.
        wall = max(wall, -min(low, max(low - .20, a.z + .28)));
        wall = max(wall, -min(high, max(high - .16, a.z + .34)));
        float ring = max(max(abs(low - .33) - .055, -a.z - .68), max(2.9 - a.y, a.z));
        float ledge = max(abs(a.y - 6.05) - .09, abs(a.z) - .70);
        float2 s = float2(abs(bay) - 1.75, a.z + .52);
        float pillar = length(s) - .30, shafts = min(pillar, length(float2(abs(s.x) - .27, s.y + .15)) - .10);
        shafts = max(shafts, a.y - 3.0);
        // Foot and capital.
        float cap = min(max(abs(a.y - 3.12) - .16, max(abs(s.x), abs(s.y)) - .46 - (a.y - 3.12) * .4), max(a.y - .55, max(abs(s.x), abs(s.y)) - .50));
        float slim = max(max(pillar + .15, a.y - 9.4), 3. - a.y);
        wall = min(wall, max(min(min(ring, ledge), min(min(shafts, cap), slim)), max(torn, abs(a.x) - 10.7)));
    }
    if (end < 1.) {
        // The end wall, with one great window.
        float3 b = p - float3(13.5, 0, -1.5);
        float roof = max(abs(b.x) - 5.2, abs(b.z) - .7) > .45 ? b.y - 18.5 : nightVisionBroken(b.xy, .47, .45, float3(16.4, 1.45, 2.6));
        end = max(max(abs(b.x) - 5.2, abs(b.z) - .7), roof);
        float hole = nightVisionArch(float2(b.x, b.y - 3.4), 2.35, 3.6);
        end = max(end, -min(hole, min(max(hole - .20, b.z + .30), max(hole - .40, b.z + .52))));
        if (hole < .1) end = min(end, max(hole - .05, max(-nightVisionTracery(b.xy) + max(abs(b.z) - .05, 0.) * .45, abs(b.z) - .22)));
        float door = nightVisionArch(float2(b.x, b.y), .85, 1.7);
        end = max(end, -min(door, min(max(door - .18, b.z + .36), max(door - .36, b.z + .54))));
        // A hood over the window, a sill, a string course.
        end = min(end, max(max(abs(hole - .56) - .07, -b.z - .84), max(6.8 - b.y, b.z)));
        end = min(end, max(max(abs(b.y - 3.05) - .10, abs(b.z) - .84), abs(b.x) - 5.2));
        // Buttresses, each step thinner.
        float2 c = float2(abs(b.x) - 5.1, b.z + .4);
        float thin = .82 - .13 * step(4.6, b.y) - .13 * step(8.6, b.y);
        float post = max(max(abs(c.x), abs(c.y) - .15) - thin, b.y - (b.x > 0 ? 12.4 : 10.1) + 2.1 * max(abs(c.x), abs(c.y)));
        end = min(end, min(post, max(max(abs(c.x), abs(c.y) - .15) - thin - .10, min(abs(b.y - 4.5), abs(b.y - 8.5)) - .09)));
    }
    if (tower < 1.) {
        // The tower.
        float3 d = p - float3(-15.5, 0, 1.);
        float2 e = abs(d.xz) - 3.1;
        float crown = max(e.x, e.y) > .5 || max(e.x, e.y) < -1.2 ? d.y - 21. : max(nightVisionBroken(float2(d.x, d.y), .61, .2, float3(18.8, 0, 3.0)), nightVisionBroken(float2(d.x + 3.2, d.y), .53, .6, float3(22., 1.25, 3.4)));
        tower = max(max(e.x, e.y), crown);
        tower = max(tower, -max(max(abs(d.x), abs(d.z)) - 2.3, -d.y));
        float bell = nightVisionArch(float2(abs(d.x) - .72, d.y - 11.2), .48, 2.9), out = nightVisionArch(float2(d.x, d.y - 11.), 1.36, 2.9);
        tower = max(tower, -max(min(bell, max(out, d.z + 2.85)), d.z));
        tower = max(tower, -nightVisionArch(float2(d.z, d.y - 11.5), .7, 2.6));
        float slit = nightVisionArch(float2(d.x, d.y - 4.9), .30, 1.7);
        tower = max(tower, -max(min(slit, max(slit - .22, d.z + 2.88)), d.z));
        tower = min(tower, max(min(abs(d.y - 10.) - .15, abs(d.y - 3.9) - .10), max(e.x, e.y) - .20));
        // Clasping piers on the corners.
        float2 k = abs(abs(d.xz) - 2.85);
        tower = min(tower, max(max(k.x, k.y) - .52, max(crown, d.y - (d.x > 0 ? 9.6 : 17.2))));
    }
    return min(min(wall, end), tower);
}
// One broken block: a turned box with its corners knocked off.
float nightVisionBlock(float3 q, float2 h, float size) {
    q.xz = turn(h.x * 6.3) * q.xz; q.xy = turn((h.y - .5) * 1.5) * q.xy; q.yz = turn((h.x - .5) * 1.1) * q.yz;
    float3 b = abs(q) - size * float3(1., .42 + .34 * h.y, .60 + .3 * h.x);
    float d = max(b.x, max(b.y, b.z));
    d = max(d, dot(q, float3(.62, .62, .48)) - size * (.62 + .2 * h.y));
    d = max(d, dot(q, float3(-.70, .45, -.55)) - size * (.66 + .2 * h.x));
    return max(d, dot(q, float3(.30, .55, -.78)) - size * .60);
}
float nightVisionShore(float3 p, int site) {
    float base = 1.75 * exp(-p.x * p.x / 300. - p.z * p.z / 34.) - .80;
    if (site == 1) base = 2.1 * smoothstep(.5, 6.5, p.z) * smoothstep(24., 15., abs(p.x + 3.)) - .85;
    if (site == 2) base = 3.2 * smoothstep(12.5, 18.5, abs(p.x)) * smoothstep(26., 21., abs(p.x)) * exp(-p.z * p.z / 26.) - .85;
    if (site == 3) base = 2.35 * exp(-p.x * p.x / 150. - p.z * p.z / 34.) - .85;
    float ground = p.y - base - (noise2(p.xz * .7) - .5) * .45 - (p.y < 1.6 ? (noise2(p.xz * 3.1) - .5) * .12 : 0.);
    if (p.y > 2.2 || abs(p.x) > (site == 2 ? 25. : 21.)) return ground;
    float d = ground;
    for (int i = 0; i < 2; i++) {
        float cell = i == 0 ? 2.1 : .86;
        float2 g = p.xz / cell + float(i) * .37, id = floor(g), h = hash22(id + float(i) * 31.), f = (g - id - .5) * cell;
        float many = hash2(id + 9.), size = cell * (i == 0 ? .40 * smoothstep(.35, 1., many) : .16 + .22 * many * many) * exp(-p.x * p.x / 520.);
        f -= (h - .5) * cell * .22;
        float at = max(base, -.35) + size * .25;
        float s = size < .06 ? 9. : nightVisionBlock(float3(f.x, p.y - at, f.y), h, size);
        d = min(d, min(s * .85, cell * .35));
    }
    return d;
}
float nightVisionBox3(float3 p, float3 b) { float3 q = abs(p) - b; return min(max(q.x, max(q.y, q.z)), 0.) + length(max(q, 0.)); }
float nightVisionRod(float3 p, float3 a, float3 b, float ra, float rb) {
    float3 e = b - a, w = p - a;
    float h = saturate(dot(w, e) / dot(e, e));
    return length(w - e * h) - mix(ra, rb, h);
}
float3 nightVisionHouseWay(float3 p) { p.xz = turn(-.42) * (p.xz - float2(-4., 1.2)); return p; }
float nightVisionRoof(float x, float z) { return 7.3 - abs(x) * .86 - .30 * (1 - z * z / 17.) + .05 * sin(z * 2.3 + x); }
// Everything built has its kind: 0 blocks, 1 rock, 2 boards, 3 shingles, 4 beams, 5 bark, 6 feathers.
float2 nightVisionNear(float2 a, float d, float kind) { return d < a.x ? float2(d, kind) : a; }
float2 nightVisionBoathouse(float3 p) {
    float2 all = float2(9, 4);
    float3 h = nightVisionHouseWay(p);
    float away_ = nightVisionBox3(h - float3(-1.6, 3.6, 0), float3(7., 4.2, 4.8));
    if (away_ > .8) all.x = away_ + .2;
    else {
        // Boards under a tired roof, a wide door to the water, a window in the gable.
        float roof = (h.y - nightVisionRoof(h.x, h.z)) * .76, shell = max(max(abs(h.x) - 3.9, abs(h.z) - 3.9), max(roof + .1, .55 - h.y));
        shell = max(shell, -max(max(abs(h.x) - 3.72, abs(h.z) - 3.72), roof + .25));
        shell = max(shell, -max(max(abs(h.x - .4) - 1.95, h.y - 3.05), h.z));
        shell = max(shell, -max(max(abs(h.x) - .55, abs(h.y - 4.95) - .62), h.z));
        shell = max(shell, -max(max(abs(abs(h.z) - 1.7) - .55, abs(h.y - 2.4) - .60), -h.x));
        all = nightVisionNear(all, shell, 2);
        // Two holes where the shingles have gone.
        float hole = min(length(float2(h.x - 2.3, h.z + .9)) - .75 - .22 * sin(atan2(h.z + .9, h.x - 2.3) * 5.), length(float2(h.x + 2.7, h.z - 1.)) - .5);
        all = nightVisionNear(all, max(max(max(roof - .06, -roof - .10), max(abs(h.x) - 4.75, abs(h.z) - 4.45)), -hole), 3);
        // The shed at its side.
        float lean = (h.y - 3.3 - (h.x + 3.9) * .42) * .92;
        all = nightVisionNear(all, max(max(abs(h.x + 5.7) - 1.8, abs(h.z + .3) - 2.6), max(lean, .5 - h.y)), 2);
        all = nightVisionNear(all, max(max(lean - .16, -lean), max(abs(h.x + 5.9) - 2.05, abs(h.z + .3) - 2.95)), 3);
        // Frame: posts, lintel, barge boards, window bars, a hoist beam.
        float beam = max(max(abs(abs(h.x) - 3.9) - .13, abs(abs(h.z) - 3.9) - .13), max(roof, .3 - h.y));
        beam = min(beam, nightVisionBox3(h - float3(.4, 3.17, -3.95), float3(2.25, .14, .12)));
        beam = min(beam, max(abs(abs(h.x - .4) - 2.05) - .10, max(abs(h.z + 3.95) - .12, abs(h.y - 1.7) - 1.5)));
        beam = min(beam, max(abs(roof - .0) - .16, max(abs(abs(h.z) - 4.47) - .06, abs(h.x) - 4.8)));
        beam = min(beam, max(min(abs(h.x) - .035, abs(h.y - 4.95) - .035), max(abs(h.z + 3.9) - .05, max(abs(h.x) - .6, abs(h.y - 4.95) - .65))));
        beam = min(beam, nightVisionBox3(h - float3(0, 6.35, -4.7), float3(.09, .10, 1.0)));
        float2 pile = abs(abs(h.xz) - float2(2.6, 3.2)) ;
        beam = min(beam, max(length(pile) - .15, abs(h.y) - .9));
        all = nightVisionNear(all, beam, 4);
    }
    // The jetty, with some boards gone and one post that leans.
    if (p.y < 3.4) {
        float3 q = p - float3(7.6, .92, -3.6);
        q.y += .012 * q.x * q.x * smoothstep(1., 8., q.x) + .05 * sin(q.x * .9);
        float n = floor(q.x / .34), lost = step(.90, hash1(n + 5.)) + step(6.6, q.x) * step(.45, hash1(n + 2.));
        float deck = max(max(abs(q.y + .04 * (hash1(n) - .5)) - .045, abs(q.z) - 1.05 - .16 * (hash1(n + 9.) - .5)), max(abs(q.x) - 8.6, max(abs((fract(q.x / .34) - .5) * .34) - .152, lost > 0 ? .06 : -9.)));
        float rail = max(max(abs(q.y + .16) - .09, abs(abs(q.z) - .8) - .07), abs(q.x) - 8.7);
        float m = clamp(round(q.x / 2.4), -3., 3.);
        float2 post = float2(q.x - m * 2.4 - (m == 3 ? .14 * q.y : .02 * q.y * m), abs(q.z) - 1.02);
        float posts = max(length(post) - .105, q.y - (hash1(m + 20.) > .4 ? .85 : .02) - .2 * hash1(m + 4.));
        all = nightVisionNear(all, min(min(deck, rail), posts), 4);
        // A boat, tied up.
        float3 b = p - float3(9.4, .28, -6.6); b.xz = turn(.24) * b.xz; b.xy = turn(.03) * b.xy;
        float wide = .82 * sqrt(max(1 - pow(abs(b.x) / 2.5, 2.4), 0.)), lift = .22 * pow(abs(b.x) / 2.5, 3.);
        float hull = max(length(float2(b.z, (b.y - .42 - lift) * 1.15)) - wide, b.y - .42 - lift) * .7;
        hull = max(hull, -(max(length(float2(b.z, (b.y - .46 - lift) * 1.15)) - wide + .10, -b.y - .1)) * .7);
        hull = min(hull, nightVisionBox3(b - float3(-.5, .30, 0), float3(.14, .03, .70)));
        hull = min(hull, nightVisionBox3(b - float3(.9, .30, 0), float3(.13, .03, .66)));
        hull = min(hull, nightVisionRod(b, float3(-1.3, .5, .5), float3(1.6, .56, -.75), .03, .03));
        all = nightVisionNear(all, hull, 4);
    }
    return all;
}
float2 nightVisionBridge(float3 p) {
    float top = 6.9 - .0105 * p.x * p.x - .9 * smoothstep(10., 22., abs(p.x)), far = max(abs(p.x) - 23., max(p.y - top - 1.4, abs(p.z) - 3.6));
    if (far > 1.) return float2(far, 0);
    float side = abs(p.z) - 1.9, wall = max(max(abs(p.x) - 22.5, side), p.y - top);
    // Three arches, the middle one the widest.
    float x = abs(p.x), a = length(float2(p.x, p.y - .35)) - 4.7, b = length(float2(x - 10.6, p.y - .25)) - 3.5, hole = min(max(a, -.5 - p.y - 2.), max(b, -.5 - p.y - 2.));
    wall = max(wall, -hole);
    // Rings of cut stones around them, a ledge, and the walls beside the way.
    float ring = max(max(abs(hole - .30) - .30, abs(p.z) - 2.02), p.y - top + .1);
    float ledge = max(max(abs(p.y - top + .02) - .13, abs(p.z) - 2.12), abs(p.x) - 22.5);
    float gone = nightVisionBroken(float2(p.x, p.y - top + 9.), .62, .4, float3(10.15, 0, .5));
    float bite = nightVisionBroken(float2(p.x + 6., p.y - top + 9.), .62, .1, float3(8.6 + 1.6 * smoothstep(1.8, 4.6, abs(p.x + 6.)), 0, .6));
    float rail = max(max(abs(abs(p.z) - 1.72) - .20, max(gone, bite)), max(top - p.y - .2, abs(p.x) - 22.));
    // Piers with sharp edges against the stream, and their caps.
    float2 c = float2(abs(x - 5.92), abs(p.z) - 1.9);
    float pier = max(max(c.x - .95 + .62 * max(c.y, 0.), c.y - 1.45), p.y - 3.7 + 1.0 * max(c.y, 0.));
    return float2(min(min(wall, ring), min(min(ledge, rail), pier)), 0);
}
constant float4 nightVisionRing[9] = { {-9.4,-.6,3.9,.2}, {-7.0,-2.9,3.5,.5}, {-3.6,-3.6,4.4,.1}, {-.9,-3.7,4.3,-.1}, {8.6,-2.0,3.2,-.6}, {10.2,.6,4.2,.3}, {-5.6,3.0,4.0,.3}, {-1.4,3.6,3.3,-.2}, {7.6,3.0,3.9,.5} };
float nightVisionStones(float3 p) {
    float all = 9;
    if (p.y > 6.) return p.y - 5.2;
    for (int i = 0; i < 9; i++) {
        float4 a = nightVisionRing[i];
        float3 q = p - float3(a.x, 1.0, a.y);
        if (dot(q.xz, q.xz) > 9.) { all = min(all, length(q.xz) - 1.7); continue; }
        float h = hash1(float(i) * 3.1), k = hash1(float(i) * 5.7 + 2.);
        q.xz = turn(a.w) * q.xz; q.xy = turn((h - .5) * (i == 4 ? .8 : .16)) * q.xy;
        float y = q.y / a.z;
        q.x += .10 * sin(q.y * 1.7 + h * 9.);
        float3 b = float3(.80 + .25 * h - .22 * y * y, a.z * .5, .42 + .15 * k - .08 * y);
        float3 e = abs(q - float3(0, a.z * .5, 0)) - b;
        float d = max(max(e.x, e.z), e.y + .35 * q.x * (k - .5));
        d = max(d, dot(float2(q.x * (h > .5 ? 1. : -1.), q.y - a.z), float2(.70, .71)) - .28 - .2 * k);
        d = max(d, (abs(q.x) + abs(q.z)) * .72 - .82);
        all = min(all, d);
    }
    // A lintel on two of them, a fallen stone.
    float3 l = p - float3(-2.25, 5.55, -3.65); l.xy = turn(-.03) * l.xy;
    all = min(all, max(nightVisionBox3(l, float3(2.35, .36, .52)), dot(float2(abs(l.x), abs(l.y)), float2(.72, .69)) - 1.78));
    float3 f = p - float3(4.6, 1.15, -4.2); f.xz = turn(.35) * f.xz; f.xy = turn(.10) * f.xy;
    all = min(all, max(nightVisionBox3(f, float3(1.9, .42, .62)), dot(abs(f), float3(.55, .60, .58)) - 1.12));
    if (all < .5) all += (noise3(p * 1.7) - .5) * .20 + (noise3(p * 5.) - .5) * .07;
    return all * .85;
}
constant float3 nightVisionBoughs[20] = {
    {0,-.3,0}, {.35,2.1,.1}, {-.15,4.3,0}, {.5,6.5,.2}, {.1,8.5,0}, {.65,9.8,.1},
    {-1.9,5.1,-.3}, {-2.6,6.9,-.2}, {-4.0,5.5,-.6}, {2.0,7.1,-.3}, {2.5,8.9,-.2}, {3.9,7.2,-.5},
    {-1.1,8.6,.3}, {1.6,3.75,-.5}, {3.3,3.95,-.7}, {4.3,4.9,-.7}, {-3.4,8.0,-.1}, {-1.8,8.0,.2}, {-5.0,6.4,-.7}, {3.4,9.6,0}
};
float nightVisionDeadTree(float3 p) {
    float3 q = p - float3(3.4, 1.2, .4);
    float far = nightVisionBox3(q - float3(-.3, 4.6, -.1), float3(4.9, 5.6, 1.));
    if (far > .7) return far + .1;
    constant float3 *b = nightVisionBoughs;
    q.x += .10 * sin(q.y * 2.6) * step(q.y, 5.); q.z += .06 * sin(q.x * 3. + q.y * 2.);
    float d = nightVisionRod(q, b[0], b[1], .62, .40);
    d = nightVisionMelt(d, nightVisionRod(q, b[1], b[2], .40, .30), .1);
    d = min(d, nightVisionRod(q, b[2], b[3], .30, .19)); d = min(d, nightVisionRod(q, b[3], b[4], .19, .09)); d = min(d, nightVisionRod(q, b[4], b[5], .09, .015));
    d = nightVisionMelt(d, nightVisionRod(q, b[2], b[6], .20, .12), .12); d = min(d, nightVisionRod(q, b[6], b[7], .12, .05)); d = min(d, nightVisionRod(q, b[6], b[8], .09, .03));
    d = nightVisionMelt(d, nightVisionRod(q, b[3], b[9], .15, .09), .10); d = min(d, nightVisionRod(q, b[9], b[10], .09, .02)); d = min(d, nightVisionRod(q, b[9], b[11], .07, .015));
    d = min(d, nightVisionRod(q, b[3] + float3(0, .6, 0), b[12], .10, .015));
    d = nightVisionMelt(d, nightVisionRod(q, b[1] + float3(-.05, .5, 0), b[13], .18, .11), .12); d = min(d, nightVisionRod(q, b[13], b[14], .11, .06)); d = min(d, nightVisionRod(q, b[14], b[15], .06, .012));
    d = min(d, nightVisionRod(q, b[7], b[16], .05, .012)); d = min(d, nightVisionRod(q, b[7], b[17], .04, .010)); d = min(d, nightVisionRod(q, b[8], b[18], .035, .010)); d = min(d, nightVisionRod(q, b[10] - float3(.2, .8, 0), b[19], .035, .010));
    // Roots.
    float2 a = q.xz; float turn_ = atan2(a.y, a.x), r = length(a);
    d = min(d, max(q.y - .75 * exp(-r * 1.5) * (.55 + .45 * cos(turn_ * 5. + .6)), r - 1.9) * .6);
    return d;
}
// The owl sits on the lowest bough.
constant float3 nightVisionOwl = float3(6.0, 5.42, -.25);
float nightVisionBird(float3 p) {
    float3 q = p - nightVisionOwl;
    if (dot(q, q) > 2.) return length(q) - .75;
    float body = (length((q - float3(0, -.05, 0)) / float3(.27, .44, .25)) - 1) * .25, head = (length((q - float3(0, .42, -.03)) / float3(.255, .215, .22)) - 1) * .2;
    float d = nightVisionMelt(body, head, .06);
    float3 e = float3(abs(q.x), q.yz);
    d = min(d, nightVisionRod(e, float3(.13, .56, -.05), float3(.23, .76, -.02), .055, .008));
    return min(d, nightVisionRod(q, float3(0, -.35, .08), float3(.03, -.80, .16), .13, .07));
}
float2 nightVisionBuilt(float3 p, int site) {
    if (site == 0) return float2(nightVisionWalls(p), 0);
    if (site == 1) return nightVisionBoathouse(p);
    if (site == 2) return nightVisionBridge(p);
    float2 all = float2(nightVisionStones(p), 1);
    all = nightVisionNear(all, nightVisionDeadTree(p), 5);
    return nightVisionNear(all, nightVisionBird(p), 6);
}
float nightVisionRuin(float3 p, int site) { return min(nightVisionBuilt(p, site).x, nightVisionShore(p, site)); }
// Weathered wood: how it stands out, how bright it is.
float2 nightVisionBoards(float2 q, float wide) {
    float n = floor(q.x / wide), f = fract(q.x / wide), id = hash1(n + 3.);
    float gap = smoothstep(.10, .02, min(f, 1 - f)), grain = noise2(float2(q.x * 34., q.y * 1.3 + id * 40.)), stain = noise2(float2(q.x * 7., q.y * .5 + id * 9.));
    // Boards end somewhere, and nails have bled.
    float end = smoothstep(.03, .008, abs(fract(q.y / 2.7 + id) - .5) * 2.7) * .7;
    return float2(max(gap, end), (.50 + .55 * id) * (.62 + .50 * grain) * (.55 + .7 * stain));
}

// Courses of uneven blocks. Gives their relief, how deep the joint is, and a number for the block.
float3 nightVisionCourse(float2 q, float worn) {
    float y = q.y / .44 + .33 * sin(q.y * 2.3) + .16 * sin(q.y * 5.9 + 1.), row = floor(y), fy = y - row;
    float wide = .62 + .62 * hash1(row * 1.7 + 3.), x = q.x / wide + hash1(row + 11.) * 7., n = floor(x), fx = x - n;
    float id = hash2(float2(n, row) + 3.);
    // Some are cut in two.
    if (id > .72) { float cut = .35 + .3 * fract(id * 17.); float two = step(cut, fx); fx = two > 0 ? (fx - cut) / (1 - cut) : fx / cut; wide *= two > 0 ? 1 - cut : cut; id = fract(id * 7.3 + two * .41); }
    float2 e = float2(min(fx, 1 - fx) * wide, min(fy, 1 - fy) * .44);
    // Chipped where two edges meet.
    float chip = worn * (.06 + .10 * fract(id * 29.)), edge = min(min(e.x, e.y), (e.x + e.y) * .75 - chip * .55) - worn * .030;
    float joint = smoothstep(.036, -.006, edge) * (.45 + .55 * worn);
    float lost = step(.945, fract(id * 53.));
    float tilt = ((fx - .5) * (fract(id * 5.) - .5) + (fy - .5) * (fract(id * 11.) - .5)) * .07;
    return float3((fract(id * 3.) - .5) * .06 + tilt - .022 * joint - .10 * lost, max(joint, lost), id);
}
// The lamp at the boathouse, and the eyes of the owl.
constant float3 nightVisionLampAt = float3(-3.13, 2.75, -3.96);
float nightVisionGlints(float2 d, float y0, float at, int site, bool quiet, thread const nightVisionScene &s) {
    if (site != 1 && site != 3) return 0;
    float v = 0;
    if (site == 1) {
        float3 l = nightVisionLampAt;
        float2 q = d - float2((at + l.x - s.cx) / (44. + l.z), (l.y - y0) / (44. + l.z));
        float r = length(q) / .6 * 1080., flick = .85 + .15 * noise2(float2(s.t * 5., 3.));
        return flick * (exp(-r * r / 12.) * 2.6 + .13 * smoothstep(27., 21., r) + .16 * exp(-r / 26.));
    }
    if (quiet) return 0;
    // It looks around, and blinks.
    float slow = s.t * .11, look = (noise2(float2(floor(slow) + smoothstep(.86, 1., fract(slow)), 7.)) - .5) * .16, shut = smoothstep(.96, .97, fract(s.t * .19)) * smoothstep(1., .99, fract(s.t * .19));
    for (int i = 0; i < 2; i++) {
        float3 l = nightVisionOwl + float3((i == 0 ? -.095 : .095) + look * .5, .44, -.22);
        float2 q = (d - float2((at + l.x - s.cx) / (44. + l.z), (l.y - y0) / (44. + l.z))) / .6 * 1080.;
        float r2 = dot(q, q);
        v += (exp(-r2 / 3.2) * 1.5 + .06 * exp(-sqrt(r2) / 7.)) * (1 - shut);
    }
    return v * (.7 + 3. * s.lit + 2. * s.heli.z);
}
// Its brightness, and whether it is there.
float2 nightVisionAbbey(float2 d, float y0, float at, int site, thread const nightVisionScene &s) {
    // The lake's surface hides what is below it.
    float t = y0 < 0 ? max(33.5, -y0 / max(d.y, 1e-4)) : 33.5, last = d.y < 0 ? min(53., y0 / -d.y) : 53.;
    // Above the rocks there is only the building.
    if (min(y0 + d.y * 33.5, y0 + d.y * 53.) > 2.25) { t = max(t, site == 0 ? 40.6 : 37.8); last = min(last, site == 0 ? 48.8 : 50.); }
    if (t >= last) return 0;
    float2 low = float2(s.cx + d.x * 33.5 - at, s.cx + d.x * 53. - at);
    if (min(abs(low.x), abs(low.y)) > 27. || y0 + d.y * 34. > 23.) return 0;
    float3 way = float3(d, 1);
    float long_ = length(way), e = 0;
    float3 p = 0;
    bool fine = y0 > 0 && s.fine > 0;
    int steps = fine ? (t < 37. ? 96 : 64) : 30;
    float before = t;
    for (int i = 0; i < steps; i++) {
        p = float3(s.cx + d.x * t - at, y0 + d.y * t, t - 44.);
        e = nightVisionRuin(p, site);
        if (e < (fine ? .016 : .07) || t > last) break;
        before = t;
        t += max(e * .92, .02) / long_;
    }
    if (t > last || e > .03 + t * .0012) return 0;
    if (e < 0) {
        // One step too far: find the face between the last two.
        float in_ = t;
        for (int i = 0; i < (fine ? 5 : 2); i++) {
            t = (before + in_) * .5;
            p = float3(s.cx + d.x * t - at, y0 + d.y * t, t - 44.);
            e = nightVisionRuin(p, site);
            if (abs(e) < .012) break;
            if (e < 0) in_ = t; else before = t;
        }
    }
    float2 h = float2(.022, 0);
    float2 what = nightVisionBuilt(p, site);
    bool built = what.x <= e + 1e-5;
    int kind = built ? int(what.y) : 1;
    float3 n = built ? float3(nightVisionBuilt(p + h.xyy, site).x, nightVisionBuilt(p + h.yxy, site).x, nightVisionBuilt(p + h.yyx, site).x) : float3(nightVisionShore(p + h.xyy, site), nightVisionShore(p + h.yxy, site), nightVisionShore(p + h.yyx, site));
    n = normalize(n - e + float3(1e-5, 1e-5, -1e-5));
    float3 flat = n, moonAt = normalize(float3(.72, .55, -.50));
    float stone = 1, shut = 1, ivy = 0, wet = 0;
    if (fine) {
        if (kind >= 2) {
            float3 l = site == 1 ? nightVisionHouseWay(p) : p, m = n;
            if (site == 1) m.xz = turn(-.42) * n.xz;
            float dent = 0;
            if (kind == 2) {
                float2 b = nightVisionBoards(float2(abs(m.x) > abs(m.z) ? l.z + 31. : l.x, l.y), .27);
                stone = b.y; dent = b.x; shut = 1 - .80 * b.x;
                stone *= .45 + .55 * smoothstep(.5, 1.6, l.y + .5 * noise2(l.xz * 3.));
            } else if (kind == 3) {
                float down = abs(l.x) * 1.32 / .36, row = floor(down), f = fract(down), across = l.z / .31 + .5 * fmod(row, 2.) + .3 * hash1(row), id = hash2(float2(floor(across), row));
                float e2 = min(fract(across), 1 - fract(across));
                stone = (.42 + .62 * id) * (.6 + .6 * noise2(float2(l.z * 21., down * 2.))) * (.65 + .6 * f);
                shut = 1 - .65 * max(smoothstep(.14, .0, f), smoothstep(.10, .02, e2)) - .3 * step(.93, id);
                float moss = smoothstep(.52, .66, noise2(l.xz * 1.3 + 9.) * .6 + noise2(l.xz * 6.) * .4);
                stone = mix(stone, .55 + .9 * noise2(l.xz * 15.), moss * .8);
                n = normalize(n + float3(id - .5, 0, hash1(id * 91.) - .5) * .35);
            } else if (kind == 4) {
                float grain = noise3(p * float3(5., 26., 26.)), id = hash1(floor(p.x / .34));
                stone = (.55 + .45 * id) * (.55 + .85 * grain);
                wet = smoothstep(.55, .15, p.y); stone *= 1 - .6 * wet;
            } else if (kind == 5) {
                float a = noise3(float3(p.x * 9. + sin(p.y * 2.) * 1.2, p.y * 1.7, p.z * 9.)), b = noise3(p * float3(24., 7., 24.));
                n = normalize(n + float3(a - .5, 0, b - .5) * 1.1);
                stone = .45 + .9 * a * (.5 + b); shut = smoothstep(.12, .42, a);
            } else {
                float3 o = p - nightVisionOwl;
                float bar = .5 + .5 * sin(o.y * 46. + 2.5 * noise2(p.xy * 14.)), face = smoothstep(.20, .13, length(float2(abs(o.x) - .09, o.y - .42)));
                stone = (.55 + .45 * bar) * (.7 + .5 * noise2(p.xy * 40.)); stone = mix(stone, .95, face * .7);
            }
            n = normalize(n);
        } else {
        // The axis along the wall.
        bool turned = abs(n.x) > abs(n.z);
        float2 q = float2(turned ? p.z + 7.3 : p.x, p.y);
        float worn = noise2(q * 3.1 + 4.) * .7 + noise2(q * 9.) * .5;
        if (kind == 0 && abs(n.y) < .8) {
            float2 k = float2(.024, 0);
            float3 c = nightVisionCourse(q, worn), cx = nightVisionCourse(q + k.xy, worn), cy = nightVisionCourse(q + k.yx, worn);
            float2 slope = clamp((float2(cx.x, cy.x) - c.x) / k.x, -.65, .65);
            // Pits in the face of each block.
            float a = noise2(q * 13.), b = noise2(q * 27. + 5.);
            slope += (float2(noise2(q * 13. + float2(.35, 0)), noise2(q * 13. + float2(0, .35))) - a) * .55;
            n = normalize(n + (turned ? float3(0, -slope.y, -slope.x) : float3(-slope.x, -slope.y, 0)) * .85);
            stone = (.72 + .42 * c.z) * (.70 + .22 * a + .14 * b + .34 * noise2(q * .9 + 40.));
            shut = 1 - c.y * mix(.20, .62, smoothstep(.3, .8, worn));
        } else {
            float a = noise3(p * 7.), b = noise3(p * 19.);
            n = normalize(n + (float3(a, noise3(p * 7. + 9.), b) - .5) * (built ? .5 : .42));
            stone = .62 + .40 * a + .26 * b;
        }
        if (built && kind < 2) {
            // Rain has run down from the ledges, lichen has settled.
            float run = noise2(float2(q.x * 4.6, q.y * .32 + 3.)) * .65 + noise2(float2(q.x * 13., q.y * .55)) * .35;
            stone *= 1 - .62 * smoothstep(.50, .74, run) * (.45 + .55 * noise2(q * .6));
            stone += .34 * smoothstep(.66, .76, noise2(q * 2.3 + 20.) * .6 + noise2(q * 8. + 3.) * .4);
            // Ivy shines in infrared.
            float grow = noise2(q * float2(.42, .20) + 1.7) + .34 * noise2(q * float2(1.9, .9)) + .20 * noise2(q * 5.) - .034 * p.y - (kind == 1 ? .95 : .66);
            if (grow > -.1) {
                // The nearest leaf.
                float2 leaf = turn(.5) * q * 9.5, o = floor(leaf), who = 0; float close = 9; float2 from = 0;
                for (int i = 0; i < 9; i++) {
                    float2 c = o + float2(i % 3, i / 3) - 1, w = leaf - c - .5 - (hash22(c + 60.) - .5) * .9;
                    float l = dot(w, w) * (.7 + .6 * hash2(c));
                    if (l < close) { close = l; who = c; from = w; }
                }
                float2 r2 = hash22(who + 90.) - .5;
                ivy = smoothstep(.0, .02, grow + r2.x * .16);
                float clump = noise2(q * 2.6 + 30.) * .6 + noise2(q * 6.5) * .4;
                float3 m = normalize(float3(r2 * .9 + from * .5 + float2(0, .35), -.8));
                n = normalize(mix(n, turned ? float3(sign(flat.x) * -m.z, m.y, m.x) : m, ivy));
                float lit = smoothstep(.62, .12, close);
                stone = mix(stone, (.62 + .40 * hash2(who + 7.)) * (.35 + .95 * clump), ivy);
                shut = mix(shut, (.62 + .38 * lit) * (.25 + .75 * smoothstep(.22, .60, clump)), ivy);
            }
        } else {
            // Moss above, wet and dark at the water.
            wet = smoothstep(.32, .08, p.y + .12 * noise2(p.xz * 2.));
            float moss = smoothstep(.72, .92, flat.y) * smoothstep(.35, .55, noise2(p.xz * 1.6) * .6 + noise2(p.xz * 7.) * .4);
            stone = mix(stone, 1.25 * (.5 + .8 * noise2(p.xz * 17.)), moss * (1 - wet));
            stone *= 1 - .62 * wet;
        }
        }
        // What stands close by takes the light of the sky.
        float open = saturate(nightVisionRuin(p + flat * .30, site) / .30) * .55 + saturate(nightVisionRuin(p + flat * .95, site) / .95) * .45;
        shut *= .30 + .70 * open;
        if (dot(flat, moonAt) > 0) {
            float far = .12, clear = 1;
            for (int i = 0; i < 6; i++) {
                float c = nightVisionBuilt(p + flat * .03 + moonAt * far, site).x;
                clear = min(clear, c * 11. / far + .15);
                if (clear < .02) break;
                far += clamp(c, .14, 2.2);
            }
            e = saturate(clear);
        } else e = 0;
    } else e = .8;
    float moon = saturate(dot(n, moonAt)) * e, sky = .5 + .5 * n.y;
    float v = stone * (shut * (.055 + .13 * sky) + .46 * moon * (.4 + .6 * shut));
    // A wet edge glints.
    v += wet * .35 * pow(saturate(dot(n, normalize(moonAt - normalize(way)))), 30.);
    v += stone * shut * s.lit * saturate(-n.z * .85 + n.x * .35 + n.y * .1) * .60;
    v += stone * shut * s.heli.z * exp(-pow((p.x + at - s.heli.w) / 7., 2.)) * (.25 + saturate(n.y)) * .62;
    // Dark inside the tower and the boathouse, but for its lamp.
    if (site == 1) {
        float3 l = nightVisionHouseWay(p), f = l - float3(2.9, 2.75, -4.35);
        if (max(abs(l.x), abs(l.z)) < 3.76 && kind != 3) v *= .20;
        v += stone * shut * .75 / (.35 + dot(f, f)) * saturate(.25 + .75 * dot(n, normalize(nightVisionLampAt - p)));
    }
    if (site == 0) {
    float2 deep = abs(float2(p.x + 15.5, p.z - 1.));
    if (max(deep.x, deep.y) < 2.45) v *= .22;
    }
    return float2(v + s.flash * stone * shut * .4 * sky, 1);
}

// A stag at the water. `calm` 0 looks at the viewer, 1 drinks.
constant int nightVisionBodyCount = 108;
constant float2 nightVisionBody[nightVisionBodyCount] = {
    {-0.735,1.060}, {-0.704,1.116}, {-0.660,1.165}, {-0.595,1.200}, {-0.520,1.225}, {-0.445,1.241}, {-0.360,1.245}, {-0.292,1.235}, {-0.215,1.217}, {-0.140,1.205}, 
    {-0.066,1.200}, {0.010,1.200}, {0.080,1.205}, {0.144,1.218}, {0.205,1.238}, {0.260,1.255}, {0.331,1.279}, {0.400,1.290}, {0.481,1.278}, {0.560,1.240}, 
    {0.609,1.188}, {0.656,1.120}, {0.690,1.060}, {0.713,0.992}, {0.715,0.930}, {0.698,0.857}, {0.670,0.790}, {0.635,0.750}, {0.600,0.715}, {0.578,0.670}, 
    {0.560,0.620}, {0.543,0.559}, {0.530,0.500}, {0.529,0.459}, {0.528,0.425}, {0.515,0.395}, {0.500,0.360}, {0.488,0.302}, {0.480,0.240}, {0.481,0.184}, 
    {0.488,0.135}, {0.499,0.103}, {0.515,0.075}, {0.542,0.029}, {0.560,0.000}, {0.445,0.000}, {0.444,0.027}, {0.440,0.070}, {0.432,0.098}, {0.425,0.130}, 
    {0.428,0.181}, {0.432,0.240}, {0.429,0.308}, {0.424,0.370}, {0.418,0.402}, {0.412,0.430}, {0.408,0.472}, {0.400,0.520}, {0.380,0.579}, {0.350,0.630}, 
    {0.313,0.648}, {0.260,0.655}, {0.208,0.661}, {0.144,0.666}, {0.080,0.675}, {0.014,0.692}, {-0.057,0.713}, {-0.120,0.735}, {-0.203,0.774}, {-0.270,0.800}, 
    {-0.312,0.791}, {-0.345,0.760}, {-0.379,0.708}, {-0.415,0.650}, {-0.458,0.601}, {-0.500,0.555}, {-0.534,0.512}, {-0.560,0.470}, {-0.573,0.428}, {-0.580,0.380}, 
    {-0.585,0.316}, {-0.585,0.250}, {-0.579,0.191}, {-0.570,0.140}, {-0.559,0.105}, {-0.545,0.075}, {-0.518,0.029}, {-0.500,0.000}, {-0.620,0.000}, {-0.621,0.026}, 
    {-0.625,0.070}, {-0.632,0.102}, {-0.640,0.140}, {-0.644,0.196}, {-0.648,0.260}, {-0.656,0.331}, {-0.668,0.400}, {-0.694,0.468}, {-0.712,0.505}, {-0.693,0.540}, 
    {-0.672,0.600}, {-0.675,0.648}, {-0.690,0.700}, {-0.717,0.764}, {-0.745,0.830}, {-0.766,0.891}, {-0.775,0.950}, {-0.762,1.006}
};
float nightVisionTrunk(float2 p) {
    float near = 1e9, side = 1;
    float2 b = nightVisionBody[nightVisionBodyCount - 1];
    for (int i = 0; i < nightVisionBodyCount; i++) {
        float2 a = nightVisionBody[i], e = b - a, w = p - a, q = w - e * saturate(dot(w, e) / dot(e, e));
        near = min(near, dot(q, q));
        bool3 c = bool3(p.y >= a.y, p.y < b.y, e.x * w.y > e.y * w.x);
        if (all(c) || !any(c)) side = -side;
        b = a;
    }
    return side * sqrt(near);
}
// The head and its antlers are built in space, so that they can turn.
struct nightVisionPose { float2 at; float cy, sy, cp, sp; };
float3 nightVisionJoint(float3 p, thread const nightVisionPose &o) {
    p *= 1.12;
    float f = p.x * o.cp + p.y * o.sp, up = p.y * o.cp - p.x * o.sp;
    return float3(o.at.x + f * o.cy - p.z * o.sy, o.at.y + up, f * o.sy + p.z * o.cy);
}
// The nearest limb so far: how far, how near to the viewer, and its roundness.
void nightVisionBone(float2 p, float3 a, float3 b, float ra, float rb, float melt, thread float &d, thread float3 &n) {
    float2 e = b.xy - a.xy, w = p - a.xy;
    float h = saturate(dot(w, e) / max(dot(e, e), 1e-6)), r = mix(ra, rb, h);
    float2 q = w - e * h;
    float l = length(q), now = l - r;
    float3 m = float3(q / r, sqrt(max(1 - l * l / (r * r), 0.)));
    float k = melt > 0 ? saturate(.5 + .5 * (d - now) / melt) : step(now, d);
    n = mix(n, m, k);
    d = mix(d, now, k) - melt * k * (1 - k);
}
constant float3 nightVisionTines[21] = {
    {-.01,.05,.045}, {-.09,.15,.20}, {-.18,.34,.40}, {-.17,.57,.52}, {-.07,.78,.50},
    {-.01,.07,.07}, {.13,.07,.15}, {.24,.20,.17},  {-.07,.13,.17}, {.10,.17,.29}, {.18,.31,.31},
    {-.18,.38,.42}, {-.01,.42,.58}, {.05,.55,.65},
    {.05,.98,.42}, {-.05,1.04,.55}, {-.15,.97,.36}, {.04,.86,.72},
    {-.10,.90,.50}, {0,0,0}, {0,0,0}
};
// How much of the pixel, its brightness, and what the eyes send back. `calm` 0 looks up, 1 drinks. `look` 1 faces the viewer.
float3 nightVisionStag(float2 p, float calm, float look, float t, float soft) {
    if (abs(p.x - .75) > 1.75 || p.y < -.05 || p.y > 3.0) return 0;
    float breath = sin(t * 1.3) * .006;
    nightVisionPose o;
    float yaw = look * 1.36 + .05 * sin(t * .7) * (1 - look), pitch = mix(.10 + look * .10, .98, calm);
    o.at = mix(float2(.86 - look * .03, 1.73 + breath), float2(1.13, .45), calm);
    o.cy = cos(yaw); o.sy = sin(yaw); o.cp = cos(pitch); o.sp = sin(pitch);
    float3 n = 0, best = 0;
    float cover = 0, shade = 0;
    float3 lamp = normalize(float3(.42, .62, .66));
    // Far legs, in the shade of the near ones.
    float d = 9;
    {
        float3 m = 0;
        nightVisionBone(p, float3(-.40, .86, 0), float3(-.32, .68, 0), .15, .085, .02, d, m);
        nightVisionBone(p, float3(-.32, .68, 0), float3(-.475, .475, 0), .080, .036, .03, d, m);
        nightVisionBone(p, float3(-.475, .475, 0), float3(-.435, .12, 0), .036, .028, .015, d, m);
        nightVisionBone(p, float3(-.435, .12, 0), float3(-.385, .03, 0), .028, .036, .01, d, m);
        nightVisionBone(p, float3(.42, .80, 0), float3(.325, .43, 0), .12, .040, .03, d, m);
        nightVisionBone(p, float3(.325, .43, 0), float3(.275, .12, 0), .036, .027, .015, d, m);
        nightVisionBone(p, float3(.275, .12, 0), float3(.315, .03, 0), .027, .036, .01, d, m);
        d = max(d, -p.y);
        cover = smoothstep(soft, -soft, d);
        shade = .04 + .12 * saturate(dot(m, lamp)) + .10 * exp(-p.y * 5.);
    }
    // The body: its outline, swollen, with the muscles on top.
    float mane = (noise2(float2(p.x * 34. - p.y * 10., p.y * 7.)) - .5) * .05;
    {
        float3 a = float3(.44, 1.04, 0), b = mix(float3(.70, 1.32, 0), float3(.84, .80, 0), calm), c = float3(mix(o.at + float2(-.055, -.055), o.at + float2(-.04, .02), calm), 0);
        float trunk = (p.y > 1.42 || p.x > .85 || p.x < -.9 ? .1 : nightVisionTrunk(p)) - .004, neck = 9;
        float3 m = 0;
        nightVisionBone(p, a, b, .245, .185, 0, neck, m);
        nightVisionBone(p, b, c, .185, .105, .06, neck, m);
        // Long hair hangs from the throat.
        float under = saturate(dot(p - b.xy, normalize(float2(.75, -.6))) * 5.);
        neck -= mane * under * 1.3;
        float all_ = nightVisionMelt(trunk, neck, .07);
        float in_ = smoothstep(soft, -soft, all_);
        if (in_ > 0) {
            // Where the outline is near, the side turns away.
            float2 h = float2(.012, 0), g = float2(nightVisionTrunk(p + h.xy), nightVisionTrunk(p + h.yx)) + .004 - trunk;
            g /= max(length(g), 1e-4);
            float wide = p.y > .72 ? .20 : .045, deep = saturate(-trunk / wide);
            float3 m2 = float3(g * (1 - deep) * sqrt(max(1 - (1 - deep) * .3, 0.)), 0);
            // Haunch, shoulder, ribs.
            float2 q = (p - float2(-.50, .97)) / float2(.24, .29); float k = exp(-dot(q, q) * 1.6);
            m2.xy += q * k * .95;
            q = (p - float2(.44, .96)) / float2(.17, .27); k = exp(-dot(q, q) * 1.6);
            m2.xy += q * k * .85;
            m2.x += .10 * sin(p.x * 42. + p.y * 9.) * exp(-pow((p.x - .06) / .20, 2.) - pow((p.y - .95) / .16, 2.));
            m2.z = sqrt(max(1 - dot(m2.xy, m2.xy), .02));
            float to = smoothstep(.05, -.05, neck - trunk) * smoothstep(.80, .98, p.y + p.x * .1);
            m = normalize(mix(m2, m, to));
            float hair = noise2(float2(p.x * 22. + p.y * 30., p.y * 90. - p.x * 26.)) * .6 + noise2(float2(p.x * 60. - p.y * 16., p.y * 13.)) * (.3 + .7 * to);
            m.xy += (hair - .5 - .2 * to) * float2(.35, .28);
            float s = .05 + .34 * pow(saturate(dot(m, lamp)), 1.6) + 2.3 * exp(min(all_, 0.) * 48.) * saturate(g.y * .9 + g.x * .4 - .05);
            s *= .72 + .5 * hair;
            // A pale rump, a dark belly and dark lower legs.
            s *= 1 + .55 * exp(-dot((p - float2(-.74, 1.0)) / float2(.07, .14), (p - float2(-.74, 1.0)) / float2(.07, .14)));
            s *= mix(.62, 1., smoothstep(.62, .95, p.y)) * mix(1., .74, to * under);
            shade = mix(shade, s, in_); cover = max(cover, in_);
        }
    }
    // Antlers, and the ears below them. The far one first.
    for (int k = 0; k < 2; k++) {
        float side = (k == 0) == (o.cy > 0) ? -1. : 1.;
        float e = 9; float3 m = 0;
        float3 f = float3(1, 1, side), j[19];
        if (dot(p - o.at, p - o.at) < 2.1) {
            for (int i = 0; i < 19; i++) {
                // No two sides are the same.
                float3 q = nightVisionTines[i] * f * 1.06;
                if (side > 0 && i > 13) q += float3(.02, -.05, .03) * float(i - 13) * .5;
                j[i] = nightVisionJoint(q, o);
            }
            for (int i = 0; i < 4; i++) nightVisionBone(p, j[i], j[i + 1], .043 - .004 * float(i), .039 - .004 * float(i), .008, e, m);
            nightVisionBone(p, j[5], j[6], .028, .024, .01, e, m); nightVisionBone(p, j[6], j[7], .024, .006, .006, e, m);
            nightVisionBone(p, j[8], j[9], .025, .021, .01, e, m); nightVisionBone(p, j[9], j[10], .021, .006, .006, e, m);
            nightVisionBone(p, j[11], j[12], .025, .020, .01, e, m); nightVisionBone(p, j[12], j[13], .020, .006, .006, e, m);
            for (int i = 14; i < 17; i++) nightVisionBone(p, j[4], j[i], .028, .007, .012, e, m);
            nightVisionBone(p, j[3], j[17], .024, .006, .01, e, m);
            float in_ = smoothstep(soft, -soft, e);
            if (in_ > 0) {
                float groove = noise2(p * float2(90., 40.));
                float tip = smoothstep(.45, 1.05, length(p - o.at));
                float s = (.06 + .22 * saturate(dot(m, lamp)) + 3.6 * pow(saturate(1 - m.z), 1.1) * saturate(m.y * .8 + m.x * .55 + .02)) * (.70 + .45 * groove + .5 * tip);
                shade = mix(shade, s * (k == 0 ? .8 : 1.), in_); cover = max(cover, in_);
            }
        }
        // An ear like a leaf, dark inside.
        float3 a = nightVisionJoint(float3(-.03, -.005, .07 * side), o), b = nightVisionJoint(float3(-.055, .035, .165 * side), o), c = nightVisionJoint(float3(-.09, .055, .265 * side), o);
        e = 9; m = 0;
        nightVisionBone(p, a, b, .026, .050, .01, e, m); nightVisionBone(p, b, c, .050, .006, .01, e, m);
        float in_ = smoothstep(soft, -soft, e);
        float s = (.10 + .34 * saturate(dot(m, lamp))) * mix(1., .40, smoothstep(-.012, -.030, e) * o.sy) + .5 * exp(min(e, 0.) * 70.) * saturate(m.y + .3);
        shade = mix(shade, s, in_); cover = max(cover, in_);
    }
    // The head.
    d = 9;
    nightVisionBone(p, nightVisionJoint(float3(.01, -.02, 0), o), nightVisionJoint(float3(.13, -.055, 0), o), .097, .086, 0, d, n);
    nightVisionBone(p, nightVisionJoint(float3(.05, -.10, 0), o), nightVisionJoint(float3(.27, -.155, 0), o), .078, .038, .04, d, n);
    nightVisionBone(p, nightVisionJoint(float3(.13, -.055, 0), o), nightVisionJoint(float3(.33, -.130, 0), o), .076, .052, .03, d, n);
    float near = smoothstep(.055, .0, d);
    shade *= 1 - .50 * near;
    float in_ = smoothstep(soft, -soft, d);
    float3 eyes = 0;
    if (in_ > 0) {
        float hair = noise2(p * float2(70., 90.));
        float3 m = normalize(n + float3((hair - .5) * .3, (hair - .5) * .2, .02));
        float s = (.07 + .44 * pow(saturate(dot(m, lamp)), 1.4) + 1.5 * pow(saturate(1 - m.z), 2.) * saturate(m.y * .8 + m.x * .3 + .1)) * (.75 + .5 * hair);
        // Nose, mouth, and the hollows of the eyes.
        float2 lip = p - nightVisionJoint(float3(.30, -.150, 0), o).xy;
        s *= 1 + 1.1 * exp(-dot(lip, lip) / .0022);
        float2 nose = p - nightVisionJoint(float3(.365, -.125, 0), o).xy;
        s *= 1 - .72 * exp(-dot(nose, nose) / .0011);
        s += .30 * exp(-dot(nose - float2(.006, .016), nose - float2(.006, .016)) / .00010);
        for (int k = 0; k < 2; k++) {
            float2 q = p - nightVisionJoint(float3(.115, -.035, k == 0 ? .076 : -.076), o).xy;
            s *= 1 - .55 * exp(-dot(q, q) / .0009);
        }
        shade = mix(shade, s, in_); cover = max(cover, in_);
    }
    // The eyes, where the light comes back.
    float shine = 0;
    for (int k = 0; k < 2; k++) {
        float3 e = nightVisionJoint(float3(.125, -.030, k == 0 ? .080 : -.080), o);
        float2 q = p - e.xy; float l = dot(q, q);
        float seen = k == 0 ? 1. : smoothstep(.25, .8, o.sy);
        shine += seen * (exp(-l / .00022) * 1.3 + .10 * exp(-sqrt(l) / .035)) * (.35 + .65 * o.sy);
    }
    return float3(cover, shade, shine * (1 - calm));
}

// Pairs of eyes that answer the light, on `cells` across. Points are in screen heights.
float nightVisionEyes(float2 g, float wide, float line, float gap, float t, float light) {
    float n = floor(g.x / wide), v = 0;
    float2 h = hash22(float2(n, 17.) + line * 40.);
    float2 c = float2((n + .2 + .6 * h.x) * wide, line + (h.y - .3) * wide * .16);
    float slow = t * .13 + h.x * 9., look = floor(slow), on = hash2(float2(n + 5., fmod(look, 509.)));
    // Without a light only a few, and only for a while.
    float awake = max(smoothstep(.0, .35, light), step(.80, on) * smoothstep(0., .1, fract(slow)) * smoothstep(1., .9, fract(slow)) * .32);
    float blink = 1 - smoothstep(.93, .95, fract(t * .21 + h.y * 7.)) * smoothstep(.99, .97, fract(t * .21 + h.y * 7.));
    float size = gap * (.6 + .6 * h.y), tilt = (h.x - .5) * .5;
    for (int i = 0; i < 2; i++) {
        float2 q = g - c - float2(size, size * tilt) * (i == 0 ? -.5 : .5);
        float r2 = dot(q, q) / (size * size);
        v += exp(-r2 * 42.) * 2.2 + .10 * exp(-r2 * 3.);
    }
    return v * awake * blink * step(.25, h.x * h.y + .2);
}

float nightVisionFog(float2 g, float t) { return fbm2(float2(g.x * 1.5 + t * .016, g.y * 5.2 + t * .005)); }

// The stag on its bar of sand, and the light on it. Takes what it covers from `left`.
float nightVisionBeast(float2 d, float y0, bool lake, thread float &left, constant World &u, thread const nightVisionScene &s) {
    if (u.kind.z == 9) return 0;
    float v = 0, stagX = 11., z = 25.;
    {
        float at = stagX + 164. * round((s.cx + d.x * z - stagX) / 164.);
        float2 p = float2(s.cx + d.x * z - at, y0 + d.y * z);
        float bar = .20 * exp(-p.x * p.x / 11.) + .05 * noise2(float2(p.x * 3., 2.)) - .19;
        float cycle = fract(s.t / 31. + at * .13), calm = u.kind.x == enter ? 1 - ease(5.15, 5.80, u.time.x) : smoothstep(.0, .07, cycle) * smoothstep(.60, .53, cycle);
        // It turns to whoever is watching.
        float look = u.kind.x == enter ? ease(5.62, 6.22, u.time.x) : smoothstep(.62, .67, cycle) * smoothstep(.99, .94, cycle) * (1 - .8 * smoothstep(.77, .80, cycle) * smoothstep(.87, .84, cycle));
        float3 stag = nightVisionStag(p * .54 * float2(at > stagX + 1 ? -1. : 1., 1), calm, look, s.t, z * .00036);
        float sand = smoothstep(z * .001, -z * .001, p.y - bar) * smoothstep(-.12, -.04, p.y);
        float light = .20 + s.lit * .62 + s.flash * .4 + s.heli.z * exp(-pow((at - s.heli.w) / 9., 2.)) * .30;
        v += stag.x * stag.y * light + stag.z * (.35 + s.lit * 3.2);
        // Its breath in the cold.
        if (calm < .4) {
            float2 a = p * .54 * float2(at > stagX + 1 ? -1. : 1., 1) - float2(mix(1.22, .93, look), mix(1.58, 1.52, look));
            for (int i = 0; i < 2; i++) {
                float age = fract(s.t * .42 + .5 * float(i)), size = .05 + .24 * age;
                float2 q = a - float2(.10 + .42 * age, .02 + .10 * age * age - .03);
                q += (float2(noise2(q * 5. + 3. - s.t * .5), noise2(q * 5. + 9. + s.t * .4)) - .5) * .30 * sqrt(age);
                float puff = exp(-dot(q, q) / (size * size)) * smoothstep(0., .08, age) * (1 - age) * (1 - age);
                v += left * puff * (.25 + 1.1 * noise2(q * 9. - s.t * float2(.6, .2) + float(i) * 7.)) * (.10 + s.lit * .55) * (1 - calm * 2.5);
            }
        }
        left *= 1 - stag.x;
        v += left * sand * (.4 + .5 * noise2(p * 9.)) * light;
        left *= 1 - sand;
    }
    return v;
}
// Lamps on the water, one for each AI. `mirror` is their light in the lake.
float nightVisionLamps(float2 g, bool mirror, constant World &u, constant float4 *marks, thread const nightVisionScene &s) {
    float v = 0;
    for (int i = 0; i + 1 < u.count.y; i += 2) {
        float4 a = marks[i], b = marks[i + 1];
        float many = float(u.count.y / 2), place = (b.y + .5) / many - .5, zz = 16. + 13. * hash1(b.y * 3.7 + 1.);
        // They stay in view while the shore passes.
        float2 at = float2(place * u.all.z / min(u.all.w, 1080.) * .9 + .05 * sin(s.t * .05 + b.x * 40.), 0);
        at.y = ((mirror ? .5 : -.5) * 1.1 + .06 * sin(s.t * .9 + b.x * 20.) + (mirror ? 2.2 : -2.2)) / zz / .6;
        if (!mirror) at.y += 1.1 / zz / .6;
        float beat = a.x < .5 ? .35 + .65 * pow(.5 + .5 * sin(s.t * 2.1 + b.x * 30.), 6.) : a.x < 1.5 ? .9 : a.x < 2.5 ? step(.45, hash1(floor(s.t * 7.) + b.y * 9.)) * 1.1 : .28;
        float2 q = (g - at) * 1080. * zz / 30.;
        if (mirror) { q.y *= .30; v += beat * exp(-dot(q, q) / 14.) * 2.4; continue; }
        float r = length(q);
        v += beat * (exp(-r * r / 9.) * 3. + .17 * smoothstep(20., 15., r) + .06 * exp(-r / 34.));
        // The float that carries it.
        float hull = max(length(q * float2(.55, 1) - float2(0, -19.)) - 4.2, -19. - q.y);
        v += (.05 + .5 * beat * exp(-abs(q.y) / 9.)) * smoothstep(.7, -.7, min(max(abs(q.x) - .8, abs(q.y + 9.) - 8.), hull));
    }
    return v;
}

// The trees right in front of the viewer: an oak, a birch, or a dead pine. No two alike.
float nightVisionBarkHigh(float2 q, int kind, float a) {
    if (kind == 1) return .75 + .2 * noise2(q * float2(7., 24.)) - .55 * smoothstep(.60, .70, noise2(float2(q.x * 6. + a * 9., q.y * 34.))) - .5 * smoothstep(.64, .74, noise2(q * float2(5., 2.4) + a * 20.));
    q.x += .035 * (noise2(q * float2(3., 2.6) + a * 7.) - .5) * 4.;
    float split = abs(noise2(float2(q.x * 21., q.y * 2.6) + a * 31.) - .5) * 2., small = abs(noise2(float2(q.x * 47., q.y * 9.) + a * 11.) - .5) * 2.;
    return smoothstep(.0, .42, split) * .62 + smoothstep(.0, .5, small) * .22 + .16 * noise2(q * float2(90., 40.));
}
void nightVisionTrees(float x, float y, thread float &v, thread const nightVisionScene &s) {
    float cell = 8.6, id = floor(x / cell);
    float a = hash2(float2(id, 77.)), b = hash2(float2(id, 21.)), e = hash2(float2(id, 5.));
    if (a < .22 || y < -.4) return;
    int kind = e < .48 ? 0 : e < .76 ? 1 : 2;
    float c = (id + .34 + .32 * a) * cell, dx = x - c;
    if (abs(dx) > 2.75) return;
    float r0 = kind == 0 ? .17 + .08 * b : kind == 1 ? .085 + .035 * b : .13 + .05 * b, lean = (b - .5) * (kind == 1 ? .26 : .14);
    // It bends, swells at knots, and spreads into roots.
    float mid = lean * y + (kind == 0 ? .085 : .05) * sin(y * 1.25 + a * 9.) + .03 * sin(y * 3.1 + b * 20.);
    float knot = 0;
    for (int i = 0; i < 3; i++) knot += (.10 + .16 * hash1(a * 50. + float(i))) * exp(-pow((y - .7 - 1.15 * float(i) - .7 * hash1(b * 40. + float(i))) / .13, 2.)) * (hash1(a * 30. + float(i) * 3.) > .5 == dx > mid ? 1. : .15);
    float foot = exp(-max(y, 0.) * 3.6), r = r0 * (1 + knot + (kind == 1 ? .5 : 1.15) * foot * (.75 + .5 * noise2(float2(dx * 7. + a * 40., 1.)))) * (1 - y * .055);
    float far = abs(dx - mid) - r, side = 9;
    float3 nn = 0;
    float2 p = float2(dx, y), up = 0;
    float leafy = 9;
    int many = kind == 0 ? 6 : kind == 1 ? 6 : 7;
    for (int i = 0; i < many; i++) {
        float h = hash2(float2(id, 100. + float(i))), k = hash2(float2(id, 140. + float(i))), l = hash2(float2(id, 180. + float(i)));
        float way = (i % 2 == 0 ? 1. : -1.) * (b > .5 ? 1. : -1.);
        float at = kind == 2 ? .9 + 2.9 * (float(i) + h) / 7. : 2.25 + 1.7 * (float(i) + .8 * h) / 6.;
        float2 from = float2(lean * at + (kind == 0 ? .085 : .05) * sin(at * 1.25 + a * 9.) + .03 * sin(at * 3.1 + b * 20.), at);
        float long_ = kind == 2 ? .16 + .75 * k * k : .75 + .75 * k, thick = kind == 2 ? .034 + .02 * l : r0 * (.26 + .20 * l);
        // Too far away to matter.
        if (length(p - from) > long_ * 1.45 + .30 || p.y < from.y - long_ * .75 - .30) continue;
        float2 one = from + long_ * .5 * float2(way, kind == 1 ? .75 : kind == 2 ? .12 - .5 * l : .28 + .4 * l), two = one + long_ * .55 * float2(way * .9, kind == 1 ? -.10 : kind == 2 ? -.35 : -.12 + .8 * (l - .4));
        float3 m = 0; float d = 9;
        nightVisionBone(p, float3(from, 0), float3(one, 0), thick * 1.25, thick * .72, 0, d, m);
        nightVisionBone(p, float3(one, 0), float3(two, 0), thick * .72, kind == 2 ? thick * .35 : .010, .02, d, m);
        if (kind != 2) {
            // Twigs that divide again.
            float2 t1 = mix(from, one, .7), t2 = t1 + long_ * float2(way * .34, .42), t3 = mix(one, two, .5), t4 = t3 + long_ * float2(way * .30, -.30 - .2 * k);
            nightVisionBone(p, float3(t1, 0), float3(t2, 0), thick * .42, .006, .01, d, m);
            nightVisionBone(p, float3(t3, 0), float3(t4, 0), thick * .34, .005, .01, d, m);
            float2 q = p - two; leafy = min(leafy, min(length(q * float2(.8, 1.15)) - .20, min(length(p - t2) - .24, length((p - t4) * float2(1., .8)) - .22)));
            leafy = min(leafy, d + .02);
        }
        if (d < side) { side = d; nn = m; up = (from + one) * .5; }
    }
    float px = .0022, light = 1 + s.lit * 4. + s.flash * 2.;
    // The boughs, then the trunk in front.
    if (side < .02) {
        float bark = noise2(p * float2(38., 60.) + a * 9.);
        float shade = (.022 + .12 * saturate(dot(nn, float3(.62, .55, .55))) + .10 * pow(saturate(1 - nn.z), 2.) * saturate(nn.x + nn.y)) * (.5 + .9 * bark) * (kind == 1 ? 1.7 : 1.);
        v = mix(v, shade * light, smoothstep(px, -px, side + (bark - .5) * .012));
    }
    if (far < .08) {
        float q = clamp((dx - mid) / r, -1., 1.), around = asin(q) * r;
        float2 w = float2(around, y);
        float hi = nightVisionBarkHigh(w, kind, a), hx = nightVisionBarkHigh(w + float2(.006, 0), kind, a), hy = nightVisionBarkHigh(w + float2(0, .012), kind, a);
        float cover = smoothstep(px, -px, far - (hi - .6) * (kind == 1 ? .006 : .026)) * smoothstep(-.05, .0, y + .10 * sqrt(1 - q * q) + .05 * (noise2(float2(dx * 16., 3.)) - .5));
        float3 m = normalize(float3(q - (hx - hi) * 2.2, (hi - hy) * 1.2 + .1, sqrt(max(1 - q * q, .02))));
        float lit_ = saturate(dot(m, normalize(float3(.72, .34, .34)))), rim = pow(saturate(1 - sqrt(1 - q * q)), 1.5) * saturate(-q);
        float shade = (.016 + .23 * lit_ + .10 * rim) * (.18 + 1.0 * hi) * (kind == 1 ? 1.45 : 1.);
        // Moss on the shaded side and low down, lichen above.
        float moss = smoothstep(.50, .66, noise2(w * float2(6., 2.2) + a * 50.) * .7 + noise2(w * 30.) * .3 + .18 * foot - .10 * q - .02) * (kind == 1 ? .4 : 1.);
        shade = mix(shade, (.03 + .15 * noise2(p * 70.) * (.4 + .6 * noise2(p * 210.))) * (.5 + .5 * lit_ + .3), moss);
        shade += .07 * smoothstep(.68, .74, noise2(w * 14. + 70.) * .7 + noise2(w * 55.) * .3) * (.3 + lit_);
        // The scar of a lost limb.
        float2 scar = (float2(around, y) - float2(r0 * (b - .5), 1.35 + .8 * a)) / float2(r0 * .42, r0 * .62); float ring = length(scar);
        if (kind != 1 && ring < 1.3) shade = mix(shade, (.02 + .10 * smoothstep(.75, 1.1, ring) * (.6 + .6 * lit_)) * (.7 + .5 * sin(ring * 26.)), smoothstep(1.3, 1.0, ring));
        v = mix(v, shade * light, cover);
    }
    if (kind == 2 || leafy > .22) return;
    // Leaves, each with its own turn.
    for (int layer = 0; layer < 4; layer++) {
        float size = (kind == 0 ? .066 : .046) * (1 - .12 * float(layer));
        float2 w = turn(.45 + 1.15 * float(layer)) * (p + .05 * float2(noise2(p * 4.3 + 3.), noise2(p * 4.3 + 30.)) + .006 * sin(s.t * float2(.9, 1.1) + p.yx * 5.)) + 3.7 * float(layer), o = floor(w / size);
        w.x += size * .5 * fmod(abs(o.y), 2.); o = floor(w / size);
        float2 h = hash22(o + float(layer) * 41. + id * 3.), f = (w / size - o - .5 - (h - .5) * .62);
        float thick = noise2(p * 5.5 + a * 60. + float(layer) * 9.);
        if (h.x * .30 + leafy * 4.2 > thick * 1.15 - .22) continue;
        float big = .62 + .38 * h.y; f = turn(h.y * 6.28) * f / big;
        float lobes = kind == 0 ? .05 * sin(f.x * 34.) : .02 * sin(f.x * 60.);
        float leaf = abs(f.y) - (.24 + lobes) * (1 - f.x * f.x * 4.2);
        float vein = smoothstep(.03, .0, abs(f.y)) * .25;
        float shade = (.022 + .15 * h.x * h.x + .05 * saturate(f.y * 3.)) * (.45 + .24 * float(layer)) + vein * .06;
        v = mix(v, shade * light, smoothstep(.05, -.05, leaf) * smoothstep(.49, .44, max(abs(f.x), abs(f.y))));
    }
}

// The whole view. `g` in screen heights, 0 where the horizon is.
float nightVisionView(float2 g, constant World &u, constant float4 *marks, thread const nightVisionScene &s0) {
    nightVisionScene s = s0;
    float2 d = g * .6;
    const float high = 2.2, shore = 59.;
    float y0 = high, gain = 1, wet = 0, xw = 0, zw = 0;
    float2 sky = g;
    bool lake = d.y < -high / shore;
    float v = 0, left = 1;
    // What stands in the water hides it.
    float front = 0, shows = 1;
    if (lake && s.fine > 0) front = nightVisionBeast(d, high, true, shows, u, s);
    if (lake) {
        zw = high / -d.y; xw = s.cx + d.x * zw;
        if (zw > 33.6 && shows > 0) {
            float where = nightVisionSiteAt(s.cx + d.x * 44.);
            float2 base = nightVisionAbbey(d, high, where, nightVisionSiteKind(where), s);
            // Its foot stands in the same mist as the rest.
            float thin = nightVisionFog(g, s.t), dim = 1 - exp(-(.265 + .55 * thin) * (.55 + s.haze * .7));
            front += shows * base.y * mix(base.x, (.185 + .06 * s.haze + s.flash * .12) * (.62 + .76 * thin) + s.lit * (.10 + .20 * thin), dim); shows *= 1 - base.y;
        }
        float calm = exp(-zw / 26.), a = noise2(float2(xw * .9 + s.t * .22, zw * 2.1 - s.t * .38)), b = noise2(float2(xw * 2.6 - s.t * .3, zw * 6.3 + s.t * .6));
        float ruff = noise2(float2(xw * .05 + 5., zw * .11 + s.t * .02));
        float2 bend = float2(a - .5, (a - .5) * 1.0 + (b - .5) * .75) * (.018 + .058 * calm) * (.30 + 1.2 * ruff);
        wet = (a - .5) * .6 + (b - .5) * .4;
        gain = mix(.34, .86, pow(saturate(1 + d.y * 1.15), 3.));
        // Small waves are finer than a pixel can show.
        bend += (hash22(g * 1080. + fract(s.t) * 9.) - .5) * float2(.004, .016) * calm;
        d = float2(d.x + bend.x * .5, -d.y + bend.y);
        d.y = max(d.y, .002);
        y0 = -high;
        sky = d / .6;
    }
    float soft = lake ? .0011 : .0006;
    float mist = nightVisionFog(g, s.t), veil = .185 + .06 * s.haze + s.flash * .12;
    // How bright the haze is here: by itself, and from the lights in it.
    float glow = veil * (.62 + .76 * mist) + s.lit * (.10 + .20 * mist);

    float z = 0;
    // Nothing behind what already hides the lake.
    if (shows < .01) left = 0;
    if (s.fine > 0 && left > 0) v += nightVisionBeast(d, y0, lake, left, u, s);
    if (lake) v += nightVisionLamps(sky, true, u, marks, s) * left;
    // Mist over the lake, up to the ruin.
    float low = exp(-max(y0 + d.y * 40., 0.) / 3.2);
    float f = 1 - exp(-(.10 + .55 * low * (.3 + mist)) * (.55 + s.haze * .7));
    v += left * f * glow; left *= 1 - f;
    float at = nightVisionSiteAt(s.cx + d.x * 44.);
    int site = nightVisionSiteKind(at);
    float2 stone = left > .02 ? nightVisionAbbey(d, y0, at, site, s) : 0.;
    v += left * nightVisionGlints(d, y0, at, site, u.kind.z == 9, s);
    v += left * stone.x * stone.y; left *= 1 - stone.y;

    // The woods, row behind row, each deeper in the haze.
    int rows = s.fine > 0 ? 5 : 3;
    for (int i = 0; i < rows && left > .02; i++) {
        float k = s.fine > 0 ? float(i) : float(i) * 1.9;
        z = 61. + k * k * 5.2 + k * 9.;
        float x = s.cx + d.x * z, y = y0 + d.y * z;
        low = exp(-max(y, 0.) / (3.6 + k));
        f = 1 - exp(-(.09 + .42 * low * (.35 + 1.1 * mist)) * (.55 + s.haze * .8));
        float up = s.heli.z * exp(-pow((x - s.heli.w) / 9., 2.) - y * .04) * .8 / (1 + k);
        v += left * f * (glow + up * .3); left *= 1 - f;
        if (y > 26.) continue;
        float2 tree = nightVisionWoods(x + k * 37., y, k, z * soft);
        v += left * tree.y * (.155 + .030 * k + s.lit * .50 / (1 + k * .45) + up + s.flash * .55);
        left *= 1 - saturate(tree.x);
    }
    if (left > .01) {
        // Hills.
        for (int i = 0; i < 2 && left > .01; i++) {
            float zz = i == 0 ? 210. : 420., x = s.cx * .7 + d.x * zz, y = y0 + d.y * zz;
            float top = i == 0 ? 8. + 38. * (fbm2(float2(x * .016 + 7., 0)) - .28) + 4.5 * noise2(float2(x * .55, 1.)) + 2. * noise2(float2(x * 1.9, 5.)) : 26. + 190. * (fbm2(float2(x * .0068 + 3., 9.)) - .30);
            float in_ = smoothstep(-zz * .0012, zz * .0012, top - y);
            float h = veil * (i == 0 ? .74 : .82) * (.86 + .3 * exp(-y / 14.)) + s.flash * .15;
            v += left * in_ * h; left *= 1 - in_;
        }
        float vs = nightVisionSky(sky, s);
        // A falling star, and what it leaves behind for a moment.
        float m = 0;
        for (int k = 0; k < 2; k++) {
            float every = k == 0 ? 17. : 213., slot = floor((u.time.x + (k == 0 ? 9. : 150.)) / every), q = (u.time.x + (k == 0 ? 9. : 150.)) - slot * every;
            float lasts = k == 0 ? .7 : 2.6;
            if (q > lasts * 2.2 || u.kind.x != away || u.kind.y != 0) continue;
            float2 r = hash22(float2(fmod(slot, 700.), 4. + float(k))), dir = normalize(float2(r.y > .5 ? 1. : -1., k == 0 ? -.30 - .4 * r.x : -.07 - .11 * r.x));
            float2 from = float2((k == 0 ? r.x - .5 : -.3 * sign(dir.x)) * u.all.z / min(u.all.w, 1080.) * .8, .50 + .12 * r.y), w = sky - from;
            float run = min(q / lasts, 1.) * (k == 0 ? .55 : 2.3), l = dot(w, dir), side = abs(dot(w, float2(-dir.y, dir.x))) * 1080.;
            float tail = step(0., l) * step(l, run) * exp(-(run - l) * (k == 0 ? 7. : 2.6)) * exp(-max(q - lasts, 0.) * 4.) * smoothstep(0., .06, l);
            float thick = k == 0 ? 1.1 : 2.6;
            m += tail * (exp(-side * side / (thick * thick)) * 1.6 + .10 * exp(-side / 9.)) + (q < lasts ? 1. : 0.) * exp(-dot(w - dir * run, w - dir * run) * 1.17e6 / (k == 0 ? 5. : 60.)) * 2.4;
        }
        v += left * (vs + m);
    }

    // The helicopter, its lamp and the light in the haze below it.
    if (s.heli.z > 0) {
        float2 a = float2(s.heli.x, s.heli.y), b = float2((s.heli.w - s.cx) / 47. / .6, -.03);
        if (lake) { b.y = .03; }
        float2 axis = b - a, w = sky - a;
        float l = dot(w, axis) / dot(axis, axis), side = length(w - axis * l), r = .012 + .115 * l;
        float cone = step(0., l) * exp(-side * side / (r * r) * 1.6) * smoothstep(1.18, .92, l) * (.20 / (.18 + l)) * (.35 + mist * 1.1);
        v += s.heli.z * cone * .46 * (lake ? .5 : 1.);
        float spot = s.heli.z * exp(-dot((sky - b) * float2(1, 3.4), (sky - b) * float2(1, 3.4)) / .020) * .20;
        v += spot * (.4 + mist);
        float dir = s.heli.w > s.cx + s.heli.x * 50. ? 1. : -1.;
        float2 q = (sky - a - float2(0, .010)) * float2(dir, 1) * 1080.;
        float hull = min(nightVisionLimb(q, float2(4, 0), float2(-7, 1), 6.5, 5.), nightVisionLimb(q, float2(-7, 3), float2(-34, 6), 3.2, 1.4));
        hull = min(hull, nightVisionLimb(q, float2(-34, 5), float2(-38, 13), 1.6, .9));
        hull = min(hull, nightVisionLimb(q, float2(-9, -9.5), float2(9, -9.5), .8, .6));
        float body = smoothstep(.8, -.8, hull);
        v = mix(v, .045 + .10 * exp(min(hull, 0.) * .5), body * (lake ? .5 : 1.));
        float blade = smoothstep(1.3, .4, abs(q.y - 10. - abs(q.x) * .02)) * step(abs(q.x), 40.) * (.25 + .5 * abs(sin(q.x * .06 + s.t * 41.)));
        v += blade * .16;
        float beat = pow(.5 + .5 * sin(s.t * 6.2), 24.);
        v += (exp(-dot(q - float2(-37, 14), q - float2(-37, 14)) / 7.) * 2.6 + .14 * smoothstep(23., 17., length(q - float2(-37, 14)))) * beat;
        float lamp = length(sky - a) * 1080.;
        v += s.heli.z * (exp(-lamp * lamp / 14.) * 3. + .22 * smoothstep(31., 24., lamp) + .10 * exp(-lamp / 60.));
    }
    // Eyes along the far shore.
    if (s.fine > 0 && u.kind.z != 9) {
        float2 e = float2(g.x + s.cx / 60. / .6, sky.y);
        float light = s.lit + s.heli.z * exp(-pow((s.cx + d.x * 60. - s.heli.w) / 9., 2.));
        v += (nightVisionEyes(e, .23, .010, .0105, s.t, light) + nightVisionEyes(e + 3.3, .31, .032, .0085, s.t * .8, light)) * .55 * (lake ? .35 : 1.);
    }
    if (lake) {
        v = v * gain + max(wet, 0.) * .05 * exp(-zw / 14.) + s.lit * pow(saturate(wet + .5), 6.) * .7;
        // Mist lies on it, thinner near the viewer.
        float lie = smoothstep(9., 48., zw) * (.22 + .8 * mist) * (.4 + .6 * s.haze);
        v = mix(v, glow * 1.05, saturate(lie) * .72);
        v = v * shows + front;
        v += nightVisionLamps(g, false, u, marks, s);
    }

    // The near shore: ground, trunks and reeds, right in front of the viewer.
    float2 n = g * .6;
    if (lake) {
        float edge = 4.6 + (noise2(float2(xw * .55, 3.)) - .5) * 1.5 + (noise2(float2(xw * 3.1, 9.)) - .5) * .4;
        float land = smoothstep(.10, -.10, zw - edge);
        float grass = noise2(float2(xw * 60., zw * 34.)) * .5 + noise2(float2(xw * 17., zw * 11.)) * .5;
        float pebble = smoothstep(.62, .72, noise2(float2(xw * 9. + 4., zw * 7.))) * smoothstep(1.1, .0, edge - zw);
        float near = (.025 + .055 * grass * grass * 2. + .10 * pebble) * (1 + s.lit * 3.2 + s.flash * 2.);
        v = mix(v, near, land);
        v += .11 * exp(-pow((zw - edge - .05) / .035, 2.)) * (1 - land) * smoothstep(.35, .8, noise2(float2(xw * 5., 2. + s.t * .3)));
    }
    nightVisionTrees(s.cx + n.x * 4.6, high + n.y * 4.6, v, s);
    if (g.y < -.10) {
        for (int i = 0; i < (s.fine > 0 ? 4 : 2); i++) {
            float zz = 4.3 - .55 * float(i), x = s.cx + n.x * zz, y = high + n.y * zz;
            if (y > 1.95 || y < 0) continue;
            float cell = .070, thick = noise2(float2(x * .42, float(i) * 7.));
            float wind = (noise2(float2(x * .5 - s.t * .22, s.t * .13 + float(i))) - .5) * .34 + (noise2(float2(x * 3., s.t * .5)) - .5) * .05;
            float bx = x - wind * y * y * .55;
            for (int k = -1; k < 2; k++) {
                float id = floor(bx / cell) + float(k);
                float2 h = hash22(float2(id, float(i) * 31. + 5.));
                if (h.x > .25 + .9 * smoothstep(.35, .7, thick)) continue;
                float tall = (.75 + 1.05 * h.y) * (.55 + .6 * thick), c = (id + .5 + (h.x - .5) * .8) * cell + (h.y - .5) * .16 * y * y;
                float w = .0085 * (1 - y / tall) + .0016, e = abs(bx - c) - w;
                float px = zz * .00062, blade = smoothstep(px, -px, e) * step(y, tall) * smoothstep(.05, .35, y);
                // Some carry a dark, thick head.
                float cob = h.y > .62 ? smoothstep(px, -px, toBox(float2(bx - c, y - tall + .02), float2(.0135, .075), .013)) : 0.;
                float shade = (.040 + .075 * h.x + .09 * smoothstep(-w, w, bx - c)) * (.35 + .75 * y / tall);
                v = mix(v, shade * (1 + s.lit * 5. + s.flash * 3.), blade);
                v = mix(v, (.030 + .11 * smoothstep(-.012, .012, bx - c)) * (1 + s.lit * 4. + s.flash * 3.), cob);
            }
        }
        // Short grass on the ground, in dense rows.
        if (n.y < -.38) for (int i = 0; i < 13; i++) {
            float zz = 4.75 - .19 * float(i), x = s.cx + n.x * zz, y = high + n.y * zz;
            if (y > .52 || y < -.2) continue;
            float meadow = noise2(float2(x * .9, zz * 1.3)), wind = (noise2(float2(x * 1.3 - s.t * .3, zz + s.t * .15)) - .5) * .5;
            if (zz > 4.55 + (noise2(float2(x * .55, 3.)) - .5) * 1.5) continue;
            for (int layer = 0; layer < 2; layer++) {
                float cell = layer == 0 ? .021 : .034, bx = x + float(layer) * .7 - wind * y * y * 1.8;
                for (int k = -1; k < 2; k++) {
                    float id = floor(bx / cell) + float(k);
                    float2 h = hash22(float2(id, float(i * 2 + layer) * 13. + 5.));
                    float tall = (.10 + .34 * h.y * h.y + .10 * h.x) * (.35 + 1.0 * meadow), c = (id + .5 + (h.x - .5) * .9) * cell + (h.x - .5) * 2.4 * y * y;
                    float w = .0052 * saturate(1 - y / tall) + .0007, px = zz * .00062;
                    float blade = smoothstep(px, -px, abs(bx - c) - w) * step(y, tall) * smoothstep(-.20, .08, y - .16 * (h.y - .5));
                    float shade = (.030 + .20 * h.y * smoothstep(-.3, 1., y / tall) + .10 * smoothstep(-w, w, bx - c)) * (.35 + .9 * meadow);
                    v = mix(v, shade * (1 + s.lit * 4. + s.flash * 2.), blade);
                }
            }
        }
        if (s.fine > 0 && u.kind.z != 9) v += nightVisionEyes(float2(n.x + s.cx / 4.4, g.y), .62, -.62, .030, s.t * .7, s.lit * .8) * .5;
    }
    return v;
}

"""

private let nightVisionPictures = """
// Four tubes side by side. `open` 0: four circles, 1: one wide view. `rise` moves them up. Gives the distance to the edge, and which tube.
float2 nightVisionTubes(float2 g, constant World &u, float open, float rise, float4 size) {
    float h = nightVisionTall(u), step_ = u.all.z / h / 4.;
    float best = 1e3, own = 0, r0 = min(.47, step_ * .62);
    bool lower = u.frame.y + u.frame.w < u.all.y + u.all.w - h * .6;
    float2 mid = nightVisionPlace(u.frame.xy + u.frame.zw * .5, u);
    for (int i = 0; i < 4; i++) {
        float2 c = lower ? mid : float2((float(i) - 1.5) * step_, .15);
        float k = lower ? size.w : size[i];
        c.y += rise * (1.25 + .10 * float(i % 2));
        float d = length(g - c) - r0 * (.86 + .14 * k) * step(.001, k) - open * open * 2.6;
        if (k <= 0) d = 1e2;
        if (d < best) { own = float(i); }
        best = nightVisionMelt(d, best, .02 + .34 * open);
    }
    return float2(best, lower ? 4. : own);
}
// How the tube brings it to the eye: dark stays dark, and bright runs into its limit.
float nightVisionBring(float v) { return 2.7 * pow(max(v, 0.), 1.17); }
nightVisionScene nightVisionMake(constant World &u, float cx, float t) {
    nightVisionScene s;
    s.cx = cx; s.t = t; s.lit = 0; s.flash = 0; s.heli = 0; s.fine = 1;
    s.haze = .55 + .45 * sin(t * .0209 + 1.);
    return s;
}
// The light that the viewer holds: a spot at `c`, and the way to it.
float nightVisionBeam(float2 g, float2 c, float t) {
    float2 from = float2(c.x * .35, -1.75), axis = c - from, w = g - from;
    float l = dot(w, axis) / dot(axis, axis), side = length(w - axis * l), r = length(g - c);
    float spot = exp(-pow(r / .33, 4.)) * .75 + .55 * exp(-r * r / .035) + .16 * exp(-pow((r - .345) / .02, 2.));
    float wide = .03 + .31 * saturate(l);
    return spot + step(0., l) * smoothstep(1., .75, l) * exp(-side * side / (wide * wide) * 2.) * (.22 + .16 * fbm2(w * 3. - t * .4));
}
float4 nightVisionOut(float v, float a, constant World &u) { return float4(nightVisionPhosphor(v, u.values.x) * a, a); }

fragment float4 nightVisionShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
    float2 p = globalPoint(in, u), g = nightVisionPlace(p, u), local = in.at * u.frame.zw;
    float t = u.time.x, wide = u.all.z / nightVisionTall(u) * .5, white = u.values.x;
    int kind = u.kind.x;
    if (kind == enter) {
        float t0 = nightVisionFails(u);
        if (t > 9.1) return 0;
        if (t < 2.9) {
            // The mains give up.
            float n = floor(t * 17.), dip = step(.62, hash1(n + 3.)) * ease(.1, .5, t) * .55;
            float after = t - t0;
            if (after < 0) return float4(0, 0, 0, dip * (.7 + .3 * in.at.y) + .18 * ease(0, .5, t));
            float dark = smoothstep(0., .05, after) * (1 - .55 * exp(-pow((after - .17) / .022, 2.)));
            float2 lamp = in.at - float2(.5 + .3 * (hash1(t0 * 91.) - .5), 1.03);
            lamp.x *= u.frame.z / u.frame.w;
            float arc = exp(-after * 17.) + .55 * exp(-pow((after - .17) / .03, 2.));
            float3 light = float3(.80, .90, 1.) * arc * (.16 / (.10 + dot(lamp, lamp) * 3.) + .12);
            // What stays on the eye for a moment.
            light += float3(.10, .055, .025) * exp(-after * 3.4) * smoothstep(.75, 0., abs(in.at.y - .5)) * smoothstep(0., .05, after);
            return float4(light, dark);
        }
        // The tubes.
        float4 size = float4(ease(3.55, 4.1, t), ease(2.9, 3.4, t), ease(2.98, 3.48, t), ease(3.62, 4.17, t));
        float open = ease(4.25, 5.1, t);
        float2 tube = nightVisionTubes(g, u, open, 0, size);
        float inside = smoothstep(.012, -.010, tube.x);
        float began = tube.y < .5 ? 3.55 : tube.y < 1.5 ? 2.9 : tube.y < 2.5 ? 2.98 : 3.62;
        float age = t - began, step_ = wide * .5;
        float2 c = tube.y > 3.5 ? nightVisionPlace(u.frame.xy + u.frame.zw * .5, u) : float2((tube.y - 1.5) * step_, .15), w = g - c;
        // Each looks a little past the others until they agree.
        float2 q = g + (w * dot(w, w) * .35 + (hash22(float2(tube.y, 8.)) - .5) * .16) * (1 - open);
        float shake = exp(-max(t - 6.5, 0.) * 2.4) * step(6.5, t) * .012;
        q += shake * float2(sin(t * 71.), cos(t * 57.));
        nightVisionScene s = nightVisionMake(u, 0, u.time.z);
        float ruin = (nightVisionRuinAt(s.cx) - s.cx) / 44. / .6 + .1, stag = (11. - s.cx) / 25. / .6 + .02;
        float sweep = t < 5.75 ? mix(-wide * 1.15, stag, ease(5.0, 5.75, t)) : mix(stag, ruin, ease(6.38, 6.72, t));
        float on = ease(4.9, 5.1, t) * (1 - ease(7.2, 7.4, t)) * (1 - .45 * smoothstep(5.5, 5.8, t) * smoothstep(6.55, 6.35, t));
        if (inside > 0) {
            s.lit = nightVisionBeam(q, float2(sweep, .10), t) * on * (1 + .12 * sin(t * 43.));
        }
        float v = inside > 0 ? nightVisionBring(nightVisionView(q, u, marks, s)) : 0.;
        // Warming up: too bright, then too dark, then right.
        float gain = 1 + 2.6 * exp(-age * 5.) - .55 * exp(-pow((age - .55) / .16, 2.));
        v = v * gain + .5 * exp(-age * 6.);
        v *= 1 - (1 - open) * .75 * smoothstep(-.20, 0., tube.x);
        v = nightVisionPhotons(v, local, t, 1 + 3.2 * exp(-age * 1.7), 30.) * nightVisionFibers(local);
        v = v * inside + (1 - open) * exp(-abs(tube.x + .004) / .0025) * .22 * saturate(age * 3.) + (1 - inside) * (1 - open) * .07 * exp(-tube.x / .10) * saturate(age * 3.);
        // The light comes back, and the gate has to catch it.
        float back = t - 7.4, alpha = 1;
        if (back > -.05) {
            float r = length(g - float2(ruin, .15)) / max(wide, .9);
            float hit = smoothstep(-.05, .03, back) * exp(-max(back - .06, 0.) * 4.2);
            v = v * (1 + 2.5 * hit) + hit * (.55 + 1.5 * exp(-r * r * 9.));
            v *= 1 - .72 * exp(-pow((back - .30) / .045, 2.)) - .4 * exp(-pow((back - .52) / .05, 2.));
            float grain = hash2(floor(local / 2.)) * .40 + fbm2(g * 3.2) * .55 + r * .30;
            alpha = 1 - smoothstep(-.12, .10, ease(.25, 1.6, back) * 1.5 - grain);
            float edge = alpha * (1 - alpha) * 4.;
            float4 o = nightVisionOut(v, alpha, u);
            o.rgb += nightVisionPhosphor(.65, white) * edge * .55 + nightVisionPhosphor(.12, white) * (1 - alpha) * exp(-back * 2.6);
            o.rgb += hit * alpha * .5 * exp(-r * r * 9.);
            return o * smoothstep(9.1, 8.7, t);
        }
        return nightVisionOut(v, alpha, u);
    }
    if (kind == away || kind == wake) {
        float open, rise, cover;
        if (kind == away) { rise = 1 - ease(.05, .85, t) - .05 * sin(saturate((t - .85) / .5) * 3.14159) * exp(-(t - .85) * 3.); rise = max(rise, 0.); rise *= rise; open = ease(1.05, 2.25, t); cover = ease(.1, 1.7, t); }
        else { open = 1 - ease(.05, .75, t); rise = pow(saturate((t - .75) / .75), 2.6) * 1.35; cover = 1 - ease(.35, 1.1, t); }
        if (kind == wake && t > 1.65) return 0;
        float2 tube = nightVisionTubes(g, u, open, rise, float4(1));
        float inside = smoothstep(.012, -.010, tube.x), v = 0;
        if (inside > 0) {
            // The scene goes on for hours, slowly along the shore.
            float run = kind == away ? t : 60., cx = run * .22 + 2.;
            nightVisionScene s = nightVisionMake(u, cx, run);
            if (kind == away) {
                float turn_ = fract((run + 72.) / 104.), n = floor((run + 72.) / 104.), at = turn_ * 104. / 27.;
                if (at < 1) {
                    float dir = hash1(n) > .5 ? 1. : -1., reach = wide + .25, hx = dir * mix(-reach, reach, at);
                    float look = hx + dir * .16 + .30 * sin(run * .55) * smoothstep(.0, .2, at);
                    s.heli = float4(hx, .43 + .05 * sin(run * .31), smoothstep(0., .06, at) * smoothstep(1., .94, at), cx + look * .6 * 47.);
                }
                float ball = (run + 150.) - floor((run + 150.) / 213.) * 213.;
                s.flash = ball < 3.2 ? pow(saturate(ball / 2.2), 2.) * smoothstep(3.1, 2.3, ball) * .8 : 0.;
            }
            v = nightVisionBring(nightVisionView(g - float2(0, rise * .4), u, marks, s));
            v *= 1 - (1 - open) * .75 * smoothstep(-.20, 0., tube.x);
            // The outer edge of the wide view.
            float2 e = (p - u.all.xy) / u.all.zw;
            v *= 1 - .45 * pow(abs(e.x * 2 - 1), 6.);
            if (kind == wake) v = v * (1 + 2.2 * exp(-pow((t - .18) / .13, 2.))) + .55 * exp(-pow((t - .16) / .11, 2.));
            else v = v * (1 + 1.5 * exp(-t * 2.)) + .1 * exp(-t * 2.);
            v = nightVisionPhotons(v, local, u.time.z, 1, 24.) * nightVisionFibers(local);
        }
        v = v * inside + (1 - open) * exp(-abs(tube.x + .004) / .0025) * .22;
        float a = max(inside, cover);
        return nightVisionOut(v, a, u);
    }
    if (kind == cut) {
        float k = saturate(t / .26), r = length((in.at - .5) * float2(u.frame.z / u.frame.w, 1));
        float hole = mix(1.15, 0., 1 - pow(1 - k, 2.2)), a = max(smoothstep(hole - .10, hole + .02, r), smoothstep(.2, .3, t));
        float v = exp(-abs(r - hole) / .02) * .8 * (1 - k * .5) + exp(-r * r / .0004) * exp(-max(t - .2, 0.) * 5.) * smoothstep(.12, .24, t) * 1.4;
        v = nightVisionPhotons(v, local, t, 2. * exp(-t * 6.), 30.);
        return float4(nightVisionPhosphor(v, white) * step(.004, v), a);
    }
    // From here on the desktop stays in view.
    float2 to = (p - u.origin.xy);
    if (kind == done) {
        // Two tubes fly in, become one picture around the window's middle, and show what they found.
        if (t > 3.1) return 0;
        float meet = ease(.0, .75, t), hit = t - .75, off = ease(2.35, 2.85, t), v = 0, dark = 0;
        float size = 168. * (1 + .10 * exp(-max(hit, 0.) * 7.) * sin(max(hit, 0.) * 22.));
        float2 squeeze = float2(1 + .6 * off, 1 / max(1 - off * .995, .005));
        float part = (1 - meet) * 760., shown = smoothstep(.0, .14, t) * (1 - smoothstep(.93, 1., off));
        float2 l = to + float2(part, 0), k = to - float2(part, 0);
        l *= squeeze; k *= squeeze;
        float r = min(length(l), length(k)), in_ = smoothstep(2., -2., r - size);
        float2 c = length(l) < length(k) ? l : k;
        // Inside: the picture of a tube, over the window but not hiding it.
        float haze = fbm2(p / 90. + float2(t * .5, -t * .2)), spark = hash2(floor(p / 1.6) + floor(t * 30.) * 7.);
        float edge = saturate(r / size);
        float glass = (.10 + .13 * haze + .10 * (spark - .5) + .06 * smoothstep(.985, 1., spark) * 6.) * (1 - .55 * edge * edge * edge) * nightVisionFibers(local);
        v += in_ * (glass + .55 * exp(-max(hit, 0.) * 6.) * step(0., hit) + 1.2 * off * off);
        dark = in_ * .80;
        // Its dark mount, with light on the edge of the glass.
        float mount = smoothstep(2., -2., r - size - 17.) * (1 - in_), ang = atan2(c.y, c.x);
        dark = max(dark, mount * .93);
        v += mount * (.03 + .10 * pow(saturate(cos(ang - 2.1)), 6.) + .05 * step(.80, fract(ang * 38.2 / 6.28318 * 1.0)) * smoothstep(6., 9., r - size));
        v += exp(-abs(r - size) / 1.6) * .75 + .16 * exp(-abs(r - size) / 11.);
        if (hit > 0) {
            // The mark is written by a laser, and glows on for a while.
            float2 a = float2(-62, 2), b = float2(-18, -44), e = float2(70, 56);
            float run = ease(.05, .42, hit) * 1.0, first = saturate(run / .34), then = saturate((run - .34) / .66);
            float2 q = to * squeeze, head = run < .34 ? mix(a, b, first) : mix(b, e, then);
            float d = nightVisionLimb(q, a, mix(a, b, first), 6.5, 6.5);
            if (then > 0) d = min(d, nightVisionLimb(q, b, mix(b, e, then), 6.5, 6.5));
            float on = step(.001, run) * (1 - off);
            v += on * (smoothstep(1.5, -1.5, d) * (1.05 + .3 * spark) + .34 * exp(-max(d, 0.) / 9.) + .10 * exp(-max(d, 0.) / 34.));
            v += (exp(-dot(q - head, q - head) / 90.) * 3. + .35 * exp(-length(q - head) / 22.)) * smoothstep(.62, .40, hit) * on;
            // Marks at the four sides close in on it.
            float2 z = abs(q); float lock = mix(1., .80, ease(.0, .35, hit));
            float bar = min(max(abs(z.y) - 1.4, abs(z.x - size * lock) - 15.), max(abs(z.x) - 1.4, abs(z.y - size * lock) - 15.));
            v += in_ * smoothstep(1.2, -1.2, bar) * .7 * (1 - off);
            // The light runs out over the screens, as grain.
            float wave = length(to) - size - 1700. * (1 - exp(-hit * 1.7)), n = fbm2(to / 80. + 4.);
            float ring = exp(-abs(wave) / (30. + 130. * hit)) * exp(-hit * 1.7) * step(size, length(to));
            v += ring * (.12 + .9 * n * n) * (.30 + .8 * spark + 2.2 * step(.93, spark));
            dark = max(dark, ring * .45 * n);
            // At the end the picture falls into a line and a dot.
            float2 w = to; v += off * smoothstep(3.1, 2.8, t) * (exp(-dot(w, w) / 26.) * 2.4 + exp(-w.y * w.y / 5. - abs(w.x) / (190. * (1.02 - off))) * 1.1);
        }
        v *= t < .8 ? shown : 1.;
        return float4(nightVisionPhosphor(v, white) * step(.004, v), saturate(dark * shown));
    }
    if (kind == alert) {
        // Too much light burns the tube: from the edges in, three times.
        if (t > 3.3) return 0;
        float2 e = abs(in.at - .5) * 2;
        float n = fbm2(p / 170. + float2(0, t * .5)), rim = pow(max(e.x, e.y), 3.) * .7 + pow(e.x * e.y, 1.4) * .7;
        float beat = 0;
        for (int i = 0; i < 3; i++) { float k = t - .02 - float(i) * .72; beat += step(0., k) * smoothstep(0., .07, k) * exp(-k * 4.2); }
        float all_ = smoothstep(3.3, 2.5, t);
        float grain = hash2(floor(local / 1.6) + floor(t * 30.) * 5.), burn = saturate(rim * 1.25 + (n - .5) * .75 - .30);
        // Veins of dead fibers, honeycomb and all.
        float2 cell = local / 11., s6 = float2(1, 1.7320508);
        float2 a = (fract(cell / s6) - .5) * s6, b = (fract(cell / s6 + .5) - .5) * s6;
        bool first = dot(a, a) < dot(b, b);
        float2 id = floor((cell - (first ? a : b)) * 4. + .5), q = abs(first ? a : b);
        float web = smoothstep(.42, .49, max(dot(q, s6 * .5), q.x)), dead = step(hash2(id), burn * (.35 + .65 * beat) * all_ * 1.1);
        float glow = burn * beat * (.55 + .6 * n) + dead * web * (.30 + .7 * beat) * all_ + step(.975, grain) * burn * all_ * .8;
        float3 c = float3(1., .30, .11) * glow + float3(1., .75, .5) * pow(saturate(glow - .55), 2.);
        return float4(c, saturate(burn * all_ * (.35 + .45 * beat) + dead * .45));
    }
    if (kind == ping) {
        // A laser takes the window to its new place, and its light stays on the screen of the tube.
        if (t > 1.5) return 0;
        float2 path = u.origin.xy - u.from.xy;
        float full = max(length(path), 1.);
        float2 ax = path / full, w = p - u.from.xy;
        float run = 1 - pow(1 - saturate(t / .30), 3.), l = dot(w, ax) / full, side = abs(dot(w, float2(-ax.y, ax.x)));
        float spark = hash2(floor(p / 1.6) + floor(t * 30.) * 3.), hit = t - .24, v = 0;
        float trail = step(0., l) * step(l, run) * exp(-(run - l) * 1.4) * exp(-t * 3.8);
        v += trail * (exp(-side * side / 5.) * 1.5 + .22 * exp(-side / 16.) + step(.97, spark) * exp(-side / 34.));
        float2 head = p - u.from.xy - path * run;
        v += (exp(-dot(head, head) / 60.) * 2.5 + .3 * smoothstep(40., 32., length(head))) * smoothstep(.45, .22, t);
        if (hit > 0) {
            float box = toBox(to, u.from.zw + 3., 12.), wave = box - 420. * (1 - exp(-hit * 4.));
            float n = noise2(p / 34. + t);
            v += exp(-abs(box) / 1.5) * exp(-hit * 3.2) * 1.3 + step(0., box) * exp(-box / 26.) * exp(-hit * 5.) * .45;
            v += step(0., box) * exp(-abs(wave) / 26.) * exp(-hit * 4.6) * (.15 + .5 * n * n + .9 * step(.93, spark));
        }
        v *= smoothstep(1.5, 1.1, t);
        return float4(nightVisionPhosphor(v, white) * step(.004, v), 0);
    }
    // `act`: the gain goes up, or the phosphor changes.
    if (t > 1.7) return 0;
    float r = length(to) / max(u.origin.z, 1.), front = r - 1.15 * (1 - pow(1 - saturate(t / 1.1), 2.)), fade = smoothstep(1.65, .7, t);
    float behind = step(front, 0.) * exp(front * 5.);
    float v = nightVisionPhotons(behind * .10, local, t, 2.4 * behind * fade, 30.) * fade + exp(-abs(front) * 26.) * .32 * fade;
    return float4(nightVisionPhosphor(v, white) * step(.012, v), 0);
}

// The view of one screen without what moves, made once. The background only moves it a little, which costs almost nothing.
fragment float4 nightVisionStill(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]]) {
    nightVisionScene s = nightVisionMake(u, 0, 40.);
    return nightVisionView(nightVisionPlace(globalPoint(in, u), u), u, marks, s);
}
fragment float4 nightVisionBack(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d_array<float> still [[texture(0)]]) {
    float2 g = nightVisionPlace(globalPoint(in, u), u), local = in.at * u.frame.zw, off = 0;
    float t = u.time.z, near = saturate((-g.y - .06) * 1.6);
    if (near > 0) {
        // The lake moves in long, flat waves, and the reeds a little with the wind.
        float a = noise2(float2(g.x * 9. / (1 + near * 2.) + t * .10, g.y * 95. / (1 + near * 5.) - t * .32)) - .5;
        off = float2(a * 3., a * 5.) * near * smoothstep(.62, .40, near) + float2(noise2(float2(g.x * 2. - t * .16, t * .11)) - .5, 0) * 7. * smoothstep(.40, .8, near);
    }
    float2 at = (local + off) / u.frame.zw;
    float v = still.sample(smooth, float2(at.x, 1 - at.y), min(uint(u.count.z), still.get_array_size() - 1)).r;
    float mist = nightVisionFog(g, t) - .47;
    v *= 1 + .34 * mist;
    v += .05 * mist * exp(-abs(g.y) * 7.);
    nightVisionScene s = nightVisionMake(u, 0, t);
    v += nightVisionLamps(g, false, u, marks, s) * .8;
    if (g.y < -.05) { float2 m = float2(g.x + off.x * .002, -g.y + off.y * .003); v += nightVisionLamps(m, true, u, marks, s) * .3; }
    // Low and soft, so that windows and icons stay in front.
    v = .95 * max(v, 0.) / (1 + 2.6 * v);
    v += (hash2(local + floor(fract(t * .5) * 8.) * 37.) - .5) * .012;
    return float4(nightVisionPhosphor(v * nightVisionFibers(local), u.values.x), 1);
}
"""

private let nightVisionDust = """
// In screen heights, from the middle of all screens. The horizon is in the upper row.
float nightVisionTall(constant World &u) { return u.all.w > 1500. ? 1080. : u.all.w; }
float2 nightVisionPlace(float2 p, constant World &u) { float h = nightVisionTall(u); return (p - float2(u.all.x + u.all.z * .5, u.all.y + u.all.w - .65 * h)) / h; }
// The mains fail one screen after the other, from left to right, and the lowest last.
float nightVisionFails(constant World &u) {
    float2 mid = u.frame.xy + u.frame.zw * .5;
    return mid.y < u.all.y + u.all.w * .45 ? 1.85 : .5 + 1.1 * (mid.x - u.all.x) / u.all.z;
}
vertex Dust nightVisionDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
    float t = u.time.x, i = float(iid);
    float2 a = hash22(float2(i, 3.)), b = hash22(float2(i, 19.)), c = hash22(float2(i, 47.));
    Dust none; none.position = float4(9, 9, 0, 1); none.at = 0; none.color = 0;
    float h = nightVisionTall(u);
    float2 mid = float2(u.all.x + u.all.z * .5, u.all.y + u.all.w - .65 * h);
    if (u.kind.x == enter && t < 3.2) {
        if (iid > 2600) return none;
        // Sparks from two places at the top of the screen.
        float t0 = nightVisionFails(u), wave = iid % 3 == 0 ? .17 : 0., age = t - t0 - wave - a.x * .10, life = .35 + 1.0 * b.x * b.x;
        if (age < 0 || age > life) return none;
        float place = .5 + .3 * (hash1(t0 * 91.) - .5);
        float2 from = float2(place * u.frame.z, u.frame.w * 1.01), v = float2((a.y - .5) * 1500., (b.y - .72) * 1050.) * (.3 + .9 * c.x);
        float drag = (1 - exp(-age * 2.2)) / 2.2;
        float2 at = from + v * drag + float2(0, -760. * age * age), way = v * exp(-age * 2.2) + float2(0, -1520. * age);
        if (at.y < 6.) { at.y = 6. + fract(at.y * .013) * 30. * (1 - age / life); way = float2(way.x, abs(way.y) * .2); }
        float heat = 1 - age / life;
        return piece(vid, at, float2(1.6 + length(way) * .010, 1.5), way, float4(warmth(.35 + .65 * heat) * heat * 2.6 * (.4 + .6 * step(.3, fract(age * 23. + c.y))), 1), u);
    }
    bool burst = u.kind.x == enter && t > 6.1 && t < 8.3, roam = u.kind.x == away && t > 2.;
    if (!burst && !roam) return none;
    float flap = 0, bright = 0, z = 0;
    float2 g = 0, way = 0;
    if (burst) {
        // Out of the ruin and over the viewer.
        if (iid >= 5200) return none;
        float cx = 0, age = t - 6.2 - .75 * a.x, speed = 34. + 34. * b.y;
        if (age < 0) return none;
        z = 43. - speed * age * (.55 + .8 * age);
        if (z < 1.4) return none;
        float gone = 1 - z / 43.;
        float x = nightVisionRuinAt(0) + (b.x - .5) * 26. + (a.y - .5) * 74. * pow(gone, 1.5) + sin(age * 7. + i) * .9 * gone;
        float y = 2. + 9. * c.x + (c.y - .52) * 24. * gone * gone + cos(age * 8. + i * 2.) * .7 * gone;
        g = float2(x - cx, y - 2.2) / z / .6;
        flap = sin(age * (26. + 14. * c.y) + i);
        bright = (.26 + .62 * exp(-pow(z / 20., 2.))) * smoothstep(1.4, 3.5, z) * smoothstep(8.2, 7.6, t) * (.5 + .7 * b.x);
        way = float2(1, (a.y - .5) * .9);
    } else {
        // A few always hunt over the lake, and every two minutes a cloud of them leaves the ruin.
        if (iid < 46) {
            float s = t * (.05 + .03 * a.y) + a.x * 40.;
            z = 9. + 26. * b.x;
            g = float2((fract(s * .5 + b.y) * 2 - 1) * (u.all.z / h * .5 + .2) * (iid % 2 == 0 ? 1. : -1.), .20 + .14 * sin(s * 9. + i) + .07 * sin(s * 23.) + .10 * c.x);
            flap = sin(t * (24. + 9. * c.y) + i); bright = .16; way = float2(1, .3 * cos(s * 9. + i));
        } else if (iid < 1500) {
            float q = fract((t + 88.) / 131.) * 131., age = q - 5. * a.x;
            if (age < 0 || age > 15.) return none;
            float cx = t * .22 + 2., ruin = nightVisionRuinAt(cx);
            z = 44. - 1.1 * age;
            float s = age * .55 + a.x * 3.;
            g = float2((ruin - cx + (b.x - .5) * 8.) / z / .6, .16) + float2(.10 * age * (b.y - .28) + .16 * sin(s * 2.1 + a.y * 5.) * saturate(age * .3), (.03 * age + .10 * cos(s * 1.7 + a.y * 6.) * saturate(age * .3)) + .10 * c.x);
            flap = sin(t * (22. + 9. * c.y) + i); bright = .20 * saturate(age) * smoothstep(15., 11., age); way = float2(1, .4 * cos(s * 2.));
            z *= .8;
        } else if (iid < 3200) {
            // Pollen close to the glass.
            float2 m = float2(fract(a.x + t * (.0012 + .002 * b.x)), fract(a.y + t * .0016 * (b.y - .3) + .01 * sin(t * .3 + i)));
            float twinkle = pow(.5 + .5 * sin(t * (.4 + b.x) + i), 3.);
            return piece(vid, u.all.xy + m * u.all.zw - u.frame.xy, float2(1.1 + 1.8 * c.x * c.x), 0, float4(.20 * twinkle * smoothstep(2., 4., t), -9, 0, 1), u);
        } else return none;
    }
    float size = clamp(.34 / z / .6 * h, 2.2, 330.);
    return piece(vid, mid + g * h - u.frame.xy, float2(size, size * .62), way, float4(bright, flap, z, 1), u);
}
fragment float4 nightVisionDustLight(Dust in [[stage_in]], constant World &u [[buffer(0)]]) {
    float r = length(in.at), glow = exp(-r * r * 5.) * smoothstep(1., .8, r);
    if (u.kind.x == enter && u.time.x < 3.2) return float4(in.color.rgb * glow, 0);
    if (in.color.g < -5) return float4(nightVisionPhosphor(in.color.r * glow, u.values.x) * step(.01, glow), 0);
    // A bat: arms up to the wrist, long fingers from there, and skin between them.
    float2 p = float2(abs(in.at.x), in.at.y);
    float lift = in.color.g, w = p.x, arm = lift * (.85 * w - .40 * w * w) - .04, bend = saturate(w / .40), out = saturate((w - .40) / .60);
    float top = arm + mix(.05, .20, bend * bend) - .30 * out * out;
    float low = arm - mix(.34, .10, w) - .17 * out * out + .15 * abs(sin(3.14159 * (w * 3.1 + .12))) * (1 - .4 * w);
    float px = .02 + .13 * smoothstep(7., 1.8, in.color.b);
    float wing = smoothstep(-px, px, top - p.y) * smoothstep(-px, px, p.y - low) * smoothstep(1., .96, w);
    float2 wrist = float2(.40, lift * .276 + .13);
    float finger = 9;
    for (int k = 0; k < 3; k++) { float x = .27 + .323 * float(k); finger = min(finger, toLine(p, wrist, float2(x, lift * (.85 * x - .40 * x * x) - .04 - mix(.34, .10, x) - .17 * pow(saturate((x - .40) / .60), 2.)))); }
    float bones = .42 + .50 * smoothstep(.030 + px, .0, finger) + .60 * smoothstep(.055 + px, .0, top - p.y);
    float body = smoothstep(px, -px, length((in.at - float2(0, -.06)) * float2(1, .34)) - .058);
    float ear = smoothstep(px, -px, toLine(p, float2(.022, .10), float2(.045, .17)) - .014);
    float v = in.color.r * max(wing * bones * .85, max(body, ear) * 1.0);
    return float4(nightVisionPhosphor(v, u.values.x) * step(.003, v), 0);
}

"""

private let nightVisionPanel = """
// The part of the camera's picture that fills the screen, mirrored.
float2 nightVisionSeen(float2 at, float2 size, float2 picture) {
    float k = (size.x / size.y) / (picture.x / picture.y);
    float2 q = (at - .5) * (k > 1 ? float2(1, 1 / k) : float2(k, 1));
    return float2(.5 - q.x, .5 + q.y);
}
float nightVisionEyeLight(texture2d<float> t, float2 at) { return saturate((t.sample(smooth, float2(at.x, 1 - at.y)).r * 255. - 16.) / 219.); }

fragment float4 nightVisionPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]], texture2d<float> bright [[texture(1)]], texture2d<float> tint [[texture(2)]]) {
    float2 size = u.frame.zw, local = in.at * size, picture = float2(bright.get_width(), bright.get_height());
    float k = min(size.x / 1920., size.y / 1080.), t = u.time.z, white = u.values.x, more = u.values.y, v = 0;
    float2 c = centered(in, u);
    float edge = dot(c, c);
    if (picture.x > 16) {
        // Automatic gain: a few places tell how light it is.
        float mean = 0;
        for (int i = 0; i < 12; i++) mean += nightVisionEyeLight(bright, float2(.14 + .24 * float(i % 4), .2 + .3 * float(i / 4))) / 12.;
        // The glass bends the outermost part a little, and is less sharp there.
        float2 at = nightVisionSeen(in.at + (in.at - .5) * smoothstep(.35, 1.0, edge) * .018, size, picture), px = 1. / picture;
        float blur = .6 + 2.6 * smoothstep(.20, .85, edge);
        float mid = nightVisionEyeLight(bright, at), soft = 0, halo = 0;
        for (int i = 0; i < 6; i++) { float a = float(i) * 1.0472; soft += nightVisionEyeLight(bright, at + float2(cos(a), sin(a)) * px * blur) / 6.; }
        // Around everything bright there is a disc of light, always of the same size.
        for (int i = 0; i < 20; i++) {
            float a = float(i) * 2.39996, r = sqrt((float(i) + .5) / 20.) * .052;
            float n = nightVisionEyeLight(bright, at + float2(cos(a) * picture.y / picture.x, sin(a)) * r);
            halo += smoothstep(.80, 1., n) / 20.;
        }
        v = mix(mid, soft, .55);
        float gain = clamp(.40 / (mean + .06), .55, 2.4);
        v = v * v * .45 + v * .55;
        v *= gain * (1 + 1.1 * more);
        v = 1.75 * v / (1 + .85 * v) + halo * .16;
        // "Lights out" lifts what is dark.
        v = mix(v, pow(max(v, 0.), .62), more * .75);
        // The eyes send a little of it back.
        if (u.more.w > 0) {
            float2 here = float2(at.x * picture.x / picture.y, at.y);
            for (int i = 0; i < 2; i++) {
                float2 q = here - (i == 0 ? u.more.xy : u.more.xy + float2(u.more.z * cos(u.values.w), u.more.z * sin(u.values.w)));
                float s = u.more.z * .055;
                v += u.more.w * (exp(-dot(q, q) / (s * s)) * .30 + exp(-dot(q, q) / (s * s * 14.)) * .035);
            }
        }
        float rough = (.55 + 1.0 * saturate(.34 / (mean + .08) - .5)) * (1 + .9 * more);
        v = nightVisionPhotons(v * .92, local, t, rough * .75, 24.);
    } else {
        nightVisionScene s = nightVisionMake(u, 0, t);
        s.fine = 0;
        v = nightVisionPhotons(nightVisionView(nightVisionPlace(local + u.frame.xy, u), u, marks, s) * .8, local, t, .5, 24.);
    }
    v *= nightVisionFibers(local);
    // Dark glass on both sides for the words, as at the edge of a tube.
    float left = smoothstep(.40, .22, in.at.x), right = smoothstep(.69, .82, in.at.x), rim = smoothstep(.34, 1.05, edge);
    v *= (1 - .76 * max(left, right)) * (1 - .55 * rim);

    // The instruments: thin lines in the same glass.
    float ui = 0, warm = 0, clear_ = 0;
    float4 ink = sheet(words, in.at);
    float2 px = 1. / size;
    if (in.at.y < 60. * k / size.y) ink = 0;
    for (int i = 0; i < 6; i++) { float a = float(i) * 1.0472; clear_ += sheet(words, in.at + float2(cos(a), sin(a)) * px * 4. * k).a * step(60. * k / size.y, in.at.y); }
    // The scale that turns with the head. Its numbers wait at the lower end of the sheet.
    float2 tape = local - float2(size.x * .5, size.y - 78. * k);
    float half_ = 300. * k, turned = u.values.z / 6.2831853 * size.x * 1.0;
    if (abs(tape.x) < half_ && tape.y > -40. * k && tape.y < 50. * k) {
        float fade = smoothstep(half_, half_ * .55, abs(tape.x)), x = tape.x + turned, each = size.x / 72.;
        float n = floor(x / each + .5), d = abs(x - n * each);
        float tall = fmod(abs(n), 6.) < .5 ? 20. : fmod(abs(n), 2.) < .5 ? 13. : 7.;
        ui += stroke(d, 1.6, .7) * step(0., tape.y) * step(tape.y, tall * k) * fade * .9;
        ui += stroke(tape.y, 1.2, .7) * fade * .5;
        float2 from = float2(fract(x / size.x + .5), (tape.y + 38. * k) / size.y);
        if (tape.y < -4. * k && from.y > 0) ui += sheet(words, from).a * fade;
        float2 q = float2(abs(tape.x), tape.y - 28. * k);
        ui += smoothstep(.8, -.8, max(q.x * .87 - q.y * .5, q.y - 12. * k)) * 1.1;
        clear_ += fade * .9;
    }
    // Fine marks around the face.
    if (u.more.w > .02) {
        float ratio = picture.x / picture.y, kx = (size.x / size.y) / ratio;
        float2 mid = u.more.xy + .5 * u.more.z * float2(cos(u.values.w), sin(u.values.w));
        float2 at = float2(.5 - (mid.x / ratio - .5) * (kx > 1 ? 1. : 1 / kx), .5 + (mid.y - .5) * (kx > 1 ? kx : 1.)) * size;
        float s = u.more.z * size.y * max(kx, 1.) * 1.75;
        float2 q = abs(turn(-u.values.w) * (local - at + float2(0, s * .28))), b = float2(s, s * 1.22);
        float line = abs(toBox(q, b, s * .16));
        ui += stroke(line, 1.5, .7) * step(b.x - s * .34, q.x) * step(b.y - s * .34, q.y) * .62 * u.more.w;
        ui += stroke(q.y - s * .28, 1.2, .7) * step(b.x - 4. * k, q.x) * step(q.x, b.x + 13. * k) * .6 * u.more.w;
    }
    // One spot of an infrared laser for each AI, and how far it is.
    int many = u.count.y / 2;
    float row = min(98. * k, (size.y - 236. * k) / max(float(many), 1.)), top = size.y - 176. * k, x0 = 74. * k;
    float at_ = (top - local.y) / row;
    int i = int(floor(at_));
    if (local.x < size.x * .40 && at_ > -.4 && many > 0) {
        for (int j = max(i - 1, 0); j <= min(i + 1, many - 1); j++) {
            float4 a = marks[j * 2], b = marks[j * 2 + 1];
            float2 q = local - float2(x0, top - (float(j) + .30) * row);
            float r = length(q) / k, beat = a.x < .5 ? .55 + .45 * sin(t * 2.4 + b.x * 30.) : a.x < 1.5 ? 1. : a.x < 2.5 ? .55 + .45 * step(0., sin(t * 5.)) : .30;
            float speck = .75 + .5 * noise2(q / 1.8 + floor(t * 12.) * 5.);
            float dot_ = (exp(-r * r / 9.) * 2.2 + .28 * smoothstep(15., 11., r) * speck + .10 * exp(-r / 16.)) * beat;
            if (a.x > 1.5 && a.x < 2.5) warm += dot_; else ui += dot_;
            if (a.y >= 0) {
                float2 z = local - float2(x0 + 30. * k, top - float(j) * row - (row < 90. * k ? .30 * row + 38. * k : .985 * row - 3. * k));
                float w = 430. * k, f = z.x / w;
                float seg = step(.18, fract(f * 40.));
                float bar = smoothstep(2.6 * k, 1.6 * k, abs(z.y)) * step(0., f) * step(f, 1.) * seg;
                float on = step(f, a.y);
                if (a.x > 1.5 && a.x < 2.5) warm += bar * mix(.16, .8, on); else ui += bar * mix(.16, .85, on);
                if (a.x < .5) ui += exp(-dot(z - float2(a.y * w, 0), z - float2(a.y * w, 0)) / (14. * k * k)) * (1. + .4 * sin(t * 3.));
            }
        }
    }
    // Two cells, as on a battery: the processor and the memory.
    for (int j = 0; j < 2; j++) {
        float2 b = float2(150., 17.) * k, q = local - float2(size.x - 74. * k - b.x, (104. + 86. * float(1 - j)) * k);
        if (abs(q.x) > b.x + 20. * k || abs(q.y) > b.y + 6. * k) continue;
        float d = toBox(q, b, 5. * k), f = (q.x + b.x - 6. * k) / (2. * b.x - 12. * k), full = j == 0 ? u.look.y : u.look.z;
        float cap = toBox(q - float2(b.x + 5. * k, 0), float2(3.5, 7.) * k, 2. * k);
        ui += stroke(d, 1.7, .7) * .8 + smoothstep(.7, -.7, cap) * .8;
        float cells = 20., on = step(floor(f * cells) + .5, full * cells), in_ = step(0., f) * step(f, 1.) * step(.22, fract(f * cells)) * step(abs(q.y), b.y - 5.5 * k);
        if (full > .9) warm += in_ * mix(.10, .85, on); else ui += in_ * mix(.10, .78, on);
    }
    // Two thin scales at the sides of the open view.
    float2 side = float2(abs(local.x - size.x * .53) - size.x * .172, local.y - size.y * .5);
    if (abs(side.y) < 170. * k) {
        float n = floor(side.y / (17. * k) + .5), wide = fmod(abs(n), 5.) < .5 ? 15. : 7.;
        ui += stroke(side.y - n * 17. * k, 1.3, .7) * step(0., side.x) * step(side.x, wide * k) * .42;
    }
    float amber = saturate((ink.r - ink.b) * 3.);
    ui += ink.g * (1 - amber) * 1.0;
    warm += ink.r * amber;
    v *= 1 - .62 * saturate(clear_ * .5);
    float flicker = .97 + .03 * noise2(float2(t * 9., 2.));
    float3 color = nightVisionPhosphor(v, white);
    float3 glass = mix(float3(.60, 1., .66), float3(.86, .94, 1.), white);
    color = mix(color, glass * .98, saturate(ui * flicker)) + glass * max(ui - 1, 0.) * .5;
    color = mix(color, float3(1., .45, .22), saturate(warm)) + float3(1., .5, .3) * max(warm - 1, 0.) * .4;
    return float4(color, 1);
}

"""

extension World {
    fileprivate static let nightVisionSource = CameraFeed.shader + nightVisionLight + nightVisionScene + nightVisionDust + nightVisionPictures + nightVisionPanel
    static var nightVision: World {
        World(key: "nightVision", color: NSColor(srgbRed: 0.36, green: 0.95, blue: 0.48, alpha: 1), second: NSColor(srgbRed: 1, green: 0.45, blue: 0.22, alpha: 1),
              hello: "Night vision is on.", voice: (0.86, 0.47), board: "Goggles",
              shader: nightVisionSource,
              enter: 9.6, wake: 2.2, done: 3.2, alert: 3.4, ping: 1.6, act: 1.8, opens: 6.0, backRate: 15, panelRate: 24,
              glow: ([0.85, 0.42], [0.30, 0.18], [0.30, 0.16]), dust: [.show: 5200], usesCamera: true,
              sounds: ["enter": NightVisionSound.enter, "wake": NightVisionSound.wake, "away": NightVisionSound.away, "done": NightVisionSound.done, "alert": NightVisionSound.alert,
                       "ping": NightVisionSound.ping, "on": NightVisionSound.on, "lock": NightVisionSound.lock, "gain": NightVisionSound.gain],
              write: { canvas, content, power in if canvas.place == .panel { NightVision.write(canvas, content, power as? NightVision) } },
              power: { NightVision($0) })
    }
}

/// The lake for all screens, drawn once on the side while the start still runs.
private final class NightVisionStill: @unchecked Sendable {
    let frames: [CGRect]
    private let done = DispatchGroup()
    private var made: [MTLTexture] = []
    /// Waits, but it is long finished when the background is first seen.
    var textures: [MTLTexture] { done.wait(); return made }

    @MainActor init(_ frames: [CGRect]) {
        self.frames = frames
        guard let device = Painter.shared?.device else { return }
        let source = WorldPainter.tools + World.nightVisionSource
        done.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            made = Self.draw(frames, device, source)
            done.leave()
        }
    }
    private static func draw(_ frames: [CGRect], _ device: MTLDevice, _ source: String) -> [MTLTexture] {
        let form = MTLTextureDescriptor(), look = MTLRenderPipelineDescriptor(), whole = frames.reduce(frames.first ?? .zero) { $0.union($1) }
        form.textureType = .type2DArray
        form.pixelFormat = .r16Float
        (form.width, form.height, form.arrayLength) = (Int(frames.map(\.width).max() ?? 16), Int(frames.map(\.height).max() ?? 16), max(frames.count, 1))
        form.usage = [.renderTarget, .shaderRead]
        form.storageMode = .private
        guard let texture = device.makeTexture(descriptor: form) else { return [] }
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            look.vertexFunction = library.makeFunction(name: "worldCorner")
            look.fragmentFunction = library.makeFunction(name: "nightVisionStill")
            look.colorAttachments[0].pixelFormat = .r16Float
            let state = try device.makeRenderPipelineState(descriptor: look)
            guard let buffer = device.makeCommandQueue()?.makeCommandBuffer() else { return [texture] }
            for (index, frame) in frames.enumerated() {
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = texture
                pass.colorAttachments[0].slice = index
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .store
                guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { continue }
                var all = WorldUniforms(), none = SIMD4<Float>()
                all.frame = SIMD4(Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
                all.all = SIMD4(Float(whole.minX), Float(whole.minY), Float(whole.width), Float(whole.height))
                // 9: without animals.
                all.kind = SIMD4(1, 1, 9, 0)
                encoder.setRenderPipelineState(state)
                encoder.setFragmentBytes(&all, length: MemoryLayout<WorldUniforms>.stride, index: 0)
                encoder.setFragmentBytes(&none, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
            }
            buffer.commit()
            buffer.waitUntilCompleted()
        } catch { NSLog("the lake cannot be drawn: \(error)") }
        return [texture]
    }
}

/// The camera through the tube, with two phosphors and more gain for the dark.
@MainActor final class NightVision: Power {
    private static let kept = "nightVisionWhite"
    private let feed = CameraFeed()
    private var none: [MTLTexture] = [], still: NightVisionStill?
    private(set) var isWhite = UserDefaults.standard.bool(forKey: kept), isDark = false
    private var white = 0.0, gain = 0.0, yaw = 0.0, roll = 0.0, eye = SIMD2(0.9, 0.6), apart = 0.13, seen = 0.0, last: Double?

    override func start() {
        white = isWhite ? 1 : 0
        still = NightVisionStill(host.screens.map(\.frame))
        host.camera(feed.intake)
    }
    override func stop() {
        host.camera(nil)
        still = nil
    }
    override func update(_ content: Board.Content) {
        let frames = host.screens.map(\.frame)
        if let still, still.frames != frames { self.still = NightVisionStill(frames) }
    }

    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) {
        // Every screen asks, so this goes by the clock and not by the count.
        let step = min(max(time - (last ?? time), 0), 0.2)
        last = time
        func near(_ value: inout Double, _ to: Double, _ seconds: Double) { value += (to - value) * (1 - exp(-step / seconds)) }
        near(&white, isWhite ? 1 : 0, 0.25)
        near(&gain, isDark ? 1 : 0, 0.35)
        if let face = feed.face {
            if seen < 0.02 { place(face) }
            near(&yaw, face.yaw, 0.18)
            near(&roll, face.roll, 0.12)
            near(&eye.x, face.eyes.0.x, 0.07)
            near(&eye.y, face.eyes.0.y, 0.07)
            near(&apart, hypot(face.eyes.1.x - face.eyes.0.x, face.eyes.1.y - face.eyes.0.y), 0.12)
            near(&seen, 1, 0.3)
        } else {
            near(&yaw, 0, 0.9)
            near(&seen, 0, 0.25)
        }
        return (SIMD4(Float(white), Float(gain), Float(yaw), Float(roll)), SIMD4(Float(eye.x), Float(eye.y), Float(apart), Float(seen)))
    }
    private func place(_ face: FacePlace) {
        (eye, roll) = (SIMD2(face.eyes.0.x, face.eyes.0.y), face.roll)
        apart = hypot(face.eyes.1.x - face.eyes.0.x, face.eyes.1.y - face.eyes.0.y)
    }
    override func textures(_ place: Place, _ device: MTLDevice) -> [MTLTexture] {
        if place == .back { return (still ?? NightVisionStill(host.screens.map(\.frame))).textures }
        guard place == .panel else { return [] }
        feed.load(device)
        if feed.textures.count == 2 { return feed.textures }
        if none.isEmpty {
            none = [(MTLPixelFormat.r8Unorm, [UInt8(16)]), (.rg8Unorm, [128, 128])].compactMap { format, bytes in
                let one = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: format, width: 1, height: 1, mipmapped: false))
                one?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: bytes, bytesPerRow: bytes.count)
                return one
            }
        }
        return none
    }
    private func use(white: Bool) {
        guard white != isWhite else { return }
        isWhite = white
        UserDefaults.standard.set(white, forKey: Self.kept)
        changed(white ? "White phosphor" : "Green phosphor")
    }
    private func changed(_ words: String) {
        host.tell(words)
        host.sound("gain", volume: 0.6)
        host.effect(.act, at: nil, from: nil, size: .zero)
        host.refresh()
    }
    override var commands: [Command] {
        [Command(title: "White phosphor", heard: ["white phosphor"], isOn: isWhite) { [weak self] in self?.use(white: true) },
         Command(title: "Green phosphor", heard: ["green phosphor"], isOn: !isWhite) { [weak self] in self?.use(white: false) },
         Command(title: "Lights out", heard: ["lights out"], isOn: isDark) { [weak self] in
             guard let self else { return }
             isDark.toggle()
             changed(isDark ? "Lights out: more gain" : "Normal gain")
         }]
    }
    override func pretend(_ what: String) {
        switch what {
        case "white": (isWhite, white) = (true, 1)
        case "dark": (isDark, gain) = (true, 1)
        case "face":
            if let device = Painter.shared?.device { feed.load(device) }
            if let face = feed.face { place(face); (yaw, seen) = (face.yaw, 1) }
        default: break
        }
    }

    /// The words. Their places must fit the lines in `nightVisionPanel`.
    static func write(_ canvas: Canvas, _ content: Board.Content, _ power: NightVision?) {
        let k = canvas.unit, w = canvas.size.width, h = canvas.size.height, edge = 74 * k
        let full = NSColor.white, soft = NSColor(white: 0.80, alpha: 1), amber = NSColor(srgbRed: 1, green: 0.5, blue: 0.2, alpha: 1)
        let shown = Array(content.sessions.prefix(12))
        // The AIs.
        canvas.text(Say.summary(content), Canvas.font(22 * k, .semibold), soft, x: edge - 12 * k, y: h - 126 * k, wide: w * 0.36)
        let row = min(98 * k, (h - 236 * k) / CGFloat(max(shown.count, 1))), top = h - 176 * k, x = edge + 30 * k, wide = w * 0.36 - 40 * k
        let isTight = row < 90 * k
        for (index, one) in shown.enumerated() {
            let y = top - CGFloat(index) * row, isBad = one.state == .stopped
            canvas.text(one.title, Canvas.font(27 * k, .bold), full, x: x, y: y - 0.30 * row - 9 * k + (isTight ? 5 * k : 6 * k), wide: wide)
            var words = one.project + ", " + Say.state(one, at: content.now)
            if isTight, let doing = one.doing, shown.count < 10 { words += ", " + doing }
            canvas.text(words, Canvas.font(21 * k, .medium), isBad ? amber : soft, x: x, y: y - (isTight ? 0.30 * row + 27 * k : 56 * k), wide: wide)
            if !isTight, let doing = one.doing { canvas.text(doing, Canvas.font(20 * k, .regular), soft, x: x, y: y - 79 * k, wide: wide) }
        }
        // The time, and what is next.
        let right = w - edge
        canvas.text(Say.time(content.now), Canvas.font(74 * k, .light), full, x: right, y: h - 150 * k, .right)
        canvas.text(Say.day(content.now), Canvas.font(25 * k, .medium), soft, x: right, y: h - 192 * k, .right)
        var y = h - 274 * k
        for event in content.events.prefix(4) {
            canvas.text(event.title, Canvas.font(27 * k, .semibold), full, x: right, y: y, .right, wide: w * 0.24)
            canvas.text(Say.time(event.start), Canvas.font(22 * k, .medium), soft, x: right, y: y - 30 * k, .right)
            y -= 82 * k
        }
        if content.events.isEmpty, content.knowsCalendar { canvas.text("No more appointments", Canvas.font(22 * k, .medium), soft, x: right, y: y, .right) }
        // The two cells.
        for (name, share, low) in [("Processor", content.processor, 104 + 86.0), ("Memory", content.memory, 104.0)] {
            canvas.text(name, Canvas.font(21 * k, .medium), soft, x: right - 300 * k, y: (low + 26) * k)
            canvas.text(Say.percent(share), Canvas.font(23 * k, .bold), full, x: right, y: (low + 26) * k, .right)
        }
        // The state of the tube.
        if let power {
            canvas.text((power.isWhite ? "White phosphor" : "Green phosphor") + (power.isDark ? ", high gain" : ""), Canvas.font(20 * k, .medium), soft, x: w * 0.53, y: 76 * k, .center)
        }
        // The numbers of the scale, in degrees. The shader takes them from here.
        for step in -5...6 {
            let degrees = step * 30
            canvas.text(degrees == 0 ? "0" : "\(abs(degrees))\(degrees == 180 ? "" : degrees < 0 ? " L" : " R")", Canvas.font(20 * k, .semibold), full, x: w * (0.5 + CGFloat(degrees) / 360) - (degrees == 180 ? 24 * k : 0), y: 10 * k, .center)
        }
    }
}

private enum NightVisionSound {
    /// Air that moves: noise around one pitch.
    private struct Air { var noise: Tone.Noise, filter = Tone.Filter()
        init(_ seed: UInt64) { noise = Tone.Noise(seed) }
        mutating func next(_ pitch: Double, _ ring: Double) -> Double { _ = filter.next(noise.next(), pitch, ring: ring); return filter.middle }
    }
    private static func bell(_ t: Double, _ middle: Double, _ wide: Double) -> Double { exp(-pow((t - middle) / wide, 2)) }
    private static func rise(_ a: Double, _ b: Double, _ t: Double) -> Double { let x = min(max((t - a) / (b - a), 0), 1); return x * x * (3 - 2 * x) }

    @Sendable static func enter() -> [Float] {
        var hum = Tone.Voice(), low = Tone.Voice(), whine = Tone.Voice(), second = Tone.Voice(), sub = Tone.Voice(), deep = Tone.Voice()
        var crackle = Tone.Noise(5), breath = Air(7), sweep = Air(11), wings = Air(13), water = Air(17), wash = Air(23), thudAir = Air(29)
        let fails = [0.64, 0.91, 1.19, 1.46, 1.85]
        let dry = Tone.make(9.0) { t in
            var s = 0.0
            // The mains, which sag with each screen that goes.
            let left = fails.reduce(1.0) { $0 - 0.2 * rise($1, $1 + 0.05, t) }
            if t < 2.2 {
                let h = hum.next(100 - 16 * (1 - left)), l = low.next(50 - 8 * (1 - left))
                s += (0.13 * l + 0.09 * tanh(3 * h)) * left * min(t / 0.05, 1)
            }
            let air = thudAir.next(240, 0.2)
            for (index, at) in fails.enumerated() where t >= at && t < at + 1.4 {
                let q = t - at, heavy = index == 4 ? 1.5 : 1.0
                s += heavy * (0.75 * sin(2 * .pi * (46 * q + 26 * (1 - exp(-q * 22)) / 22 * 4)) * Tone.pluck(q, up: 0.002, down: 0.14) + 1.6 * air * Tone.pluck(q, up: 0.001, down: 0.035))
                let grit = crackle.next()
                if abs(grit) > 0.985 - 0.03 * exp(-q * 5) { s += grit * 0.34 * exp(-q * 4.5) }
            }
            // One breath in the dark.
            let mouth = breath.next(t < 2.62 ? 900 + 500 * (t - 2.1) : 620, 0.35)
            s += mouth * (0.20 * bell(t, 2.38, 0.16) + 0.26 * bell(t, 2.95, 0.20))
            // The tubes wind up, far above everything.
            if t > 2.85 {
                let up = rise(2.85, 4.3, t), hold = rise(2.9, 3.3, t) * (1 - rise(7.3, 7.42, t))
                s += hold * (0.020 * whine.next(1900 + 5200 * up) + 0.014 * second.next(2860 + 7700 * up)) * (0.5 + 0.5 * (1 - rise(4.6, 5.4, t)))
                for at in [2.9, 3.55] where t > at { s += 0.42 * Tone.sine(62, t - at) * Tone.pluck(t - at, up: 0.02, down: 0.28) }
                // The circles become one.
                s += 0.50 * sub.next(34 + 20 * rise(4.2, 5.1, t)) * bell(t, 4.95, 0.42)
                s += 0.42 * wash.next(260 + 1500 * rise(4.2, 5.05, t), 0.4) * bell(t, 4.85, 0.33)
                // The beam goes by.
                s += 0.34 * sweep.next(420 + 900 * bell(t, 5.55, 0.35), 0.72) * bell(t, 5.55, 0.42)
            }
            // Thousands of wings.
            if t > 6.2, t < 8.6 {
                let near = bell(t, 7.12, 0.42), beat = 0.55 + 0.45 * sin(2 * .pi * 27 * t + 3 * sin(9 * t)) * sin(2 * .pi * 19 * t)
                s += wings.next(500 + 1900 * near, 0.25) * near * beat * 1.05 + 0.28 * Tone.sine(41, t) * near
            }
            // The light is back.
            if t > 7.38 {
                let q = t - 7.38
                s += 0.95 * deep.next(38 + 44 * exp(-q * 9)) * Tone.pluck(q, up: 0.004, down: 0.55)
                for (n, pitch) in [73.4, 110, 146.8, 220, 329.6].enumerated() { s += 0.070 * Tone.sine(pitch, q) * Tone.pluck(q, up: 0.12 + 0.05 * Double(n), down: 0.75) }
                s += 0.16 * water.next(700, 0.3) * exp(-q * 1.8)
            }
            return s * 0.86
        }
        return Tone.room(dry, size: 1.5, wet: 0.30).prefix(Int(9.6 * Tone.rate)).enumerated().map { $1 * min(1, Float(Int(9.6 * Tone.rate) - $0) / 12000) * 0.92 }
    }
    @Sendable static func wake() -> [Float] {
        var air = Air(3), whine = Tone.Voice()
        return Tone.room(Tone.make(1.6) { t in
            0.55 * Tone.sine(52, t) * Tone.pluck(t, up: 0.004, down: 0.20) + 0.40 * air.next(500 + 1700 * t, 0.4) * bell(t, 0.95, 0.26) + 0.022 * whine.next(6200 - 3400 * t) * exp(-t * 2)
                + 0.09 * (Tone.sine(146.8, t) + Tone.sine(220, t) + 0.6 * Tone.sine(329.6, t)) * bell(t, 0.75, 0.38)
        }, size: 1.2, wet: 0.3)
    }
    @Sendable static func away() -> [Float] {
        var air = Air(9), whine = Tone.Voice(), wind = Air(31), sub = Tone.Voice()
        return Tone.room(Tone.make(4.2, fade: 1.2) { t in
            0.5 * Tone.sine(48, t) * Tone.pluck(t, up: 0.01, down: 0.25) + 0.36 * air.next(1500 - 900 * min(t, 1), 0.4) * bell(t, 0.5, 0.25)
                + 0.45 * Tone.sine(70, t - 0.85) * Tone.pluck(t - 0.85, up: 0.004, down: 0.12) + 0.014 * whine.next(1800 + 4600 * rise(0.9, 2.2, t)) * rise(0.8, 1.2, t) * (1 - rise(2.2, 3.6, t))
                + 0.26 * wind.next(260 + 120 * sin(t * 1.7), 0.5) * rise(1, 2.4, t) + 0.20 * sub.next(36.7) * rise(1, 2, t)
        }, size: 2, wet: 0.35)
    }
    @Sendable static func done() -> [Float] {
        var air = Air(15)
        return Tone.room(Tone.make(1.9) { t in
            var s = 0.10 * air.next(900 + 1500 * t, 0.7) * bell(t, 0.45, 0.24)
            for (at, pitch, loud) in [(0.02, 110.0, 0.20), (0.75, 293.7, 0.20), (0.75, 440, 0.14), (0.86, 587.3, 0.13), (0.75, 73.4, 0.34)] { s += loud * (Tone.sine(pitch, t - at) + 0.2 * Tone.sine(pitch * 2.01, t - at)) * Tone.pluck(t - at, up: 0.012, down: 0.42) }
            return s
        }, size: 1.8, wet: 0.4)
    }
    @Sendable static func alert() -> [Float] {
        var air = Air(19), low = Tone.Voice(), other = Tone.Voice(), grit = Tone.Noise(4)
        return Tone.room(Tone.make(2.5) { t in
            var s = 0.0
            let a = low.next(58.3), b = other.next(61.7), n = air.next(420, 0.4), g = grit.next()
            for at in [0.0, 0.72, 1.44] where t >= at {
                let q = t - at
                s += (0.48 * a + 0.34 * b) * Tone.pluck(q, up: 0.006, down: 0.26) + 0.55 * n * Tone.pluck(q, up: 0.002, down: 0.07) + (abs(g) > 0.988 ? g * 0.26 * exp(-q * 6) : 0)
                s += 0.09 * (Tone.sine(174.6, q) + Tone.sine(185, q)) * Tone.pluck(q, up: 0.01, down: 0.22)
            }
            return s
        }, size: 1.2, wet: 0.28)
    }
    @Sendable static func ping() -> [Float] {
        var air = Air(21), glide = Tone.Voice()
        return Tone.room(Tone.make(0.8) { t in
            0.45 * air.next(2600 * exp(-t * 5) + 300, 0.5) * bell(t, 0.13, 0.09) + 0.07 * glide.next(900 * exp(-t * 4) + 160) * Tone.pluck(t, up: 0.004, down: 0.16)
                + 0.62 * Tone.sine(66, t - 0.24) * Tone.pluck(t - 0.24, up: 0.003, down: 0.13)
        }, size: 0.6, wet: 0.2)
    }
    @Sendable static func on() -> [Float] {
        var whine = Tone.Voice()
        return Tone.room(Tone.make(0.8) { t in 0.45 * Tone.sine(74, t) * Tone.pluck(t, up: 0.003, down: 0.09) + 0.045 * whine.next(1500 + 3200 * min(t * 2, 1)) * bell(t, 0.3, 0.18) + 0.14 * Tone.sine(293.7, t - 0.1) * Tone.pluck(t - 0.1, up: 0.02, down: 0.2) }, size: 0.7, wet: 0.25)
    }
    @Sendable static func gain() -> [Float] {
        var air = Air(27), whine = Tone.Voice()
        return Tone.room(Tone.make(1.2) { t in 0.40 * Tone.sine(58, t) * Tone.pluck(t, up: 0.003, down: 0.12) + 0.30 * air.next(700 + 2400 * t, 0.45) * bell(t, 0.4, 0.22) + 0.03 * whine.next(2200 + 2600 * min(t, 1)) * bell(t, 0.5, 0.25) }, size: 0.8, wet: 0.25)
    }
    @Sendable static func lock() -> [Float] {
        var whine = Tone.Voice()
        return Tone.room(Tone.make(0.7) { t in 0.05 * whine.next(5200 * exp(-t * 6) + 90) * exp(-t * 4) + 0.7 * Tone.sine(50, t) * Tone.pluck(t, up: 0.002, down: 0.13) + 0.4 * Tone.sine(43, t - 0.17) * Tone.pluck(t - 0.17, up: 0.002, down: 0.16) }, size: 0.8, wet: 0.25)
    }
}
