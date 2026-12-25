import AppKit
import CoreAudio
import IOKit.pwr_mgt

extension World {
    static var cinema: World {
        World(key: "cinema", color: NSColor(srgbRed: 1, green: 0.70, blue: 0.32, alpha: 1), second: NSColor(srgbRed: 0.80, green: 0.08, blue: 0.10, alpha: 1),
              hello: "The house is open.", voice: (0.92, 0.46), board: "Marquee", shader: cinemaCloth + cinemaHall + cinemaStreet + cinemaPlaces, enter: 9.3, opens: 3,
              dust: [.show: 14000, .back: 600], sounds: cinemaSounds, marks: cinemaMarks, write: writeCinema, writes: [.panel, .show], power: { CinemaPower($0) })
    }

    private static func writeCinema(_ canvas: Canvas, _ content: Board.Content, _ power: Power) {
        canvas.place == .panel ? writeCinemaBoard(canvas, (power as? CinemaPower)?.example ?? content) : writeCinemaSigns(canvas)
    }

    /// Where each AI stands on the board. In points of a screen of 1920 x 1080, y from below.
    private struct CinemaRow { var one: Agents.Session? = nil, head = "", y: CGFloat, high: CGFloat }
    private static func cinemaRows(_ content: Board.Content) -> [CinemaRow] {
        let order: [Agents.State] = [.working, .stopped, .finished]
        let all = order.flatMap { state in content.sessions.filter { $0.state == state } }, shown = Array(all.prefix(12)), more = all.count - shown.count
        let bottom: CGFloat = 266, top: CGFloat = 748, room = top - bottom - (more > 0 ? 30 : 0)
        let groups = order.filter { state in shown.contains { $0.state == state } }, heads = shown.count <= 8 ? CGFloat(groups.count) * 34 : 0
        let high = min(112, (room - heads) / CGFloat(max(shown.count, 1)))
        var rows: [CinemaRow] = [], y = top
        for state in groups {
            if heads > 0 {
                y -= 34
                rows.append(CinemaRow(head: state == .working ? "NOW SHOWING" : state == .finished ? "FINISHED" : "STOPPED WITH AN ERROR", y: y, high: 34))
            }
            for one in shown where one.state == state { y -= high; rows.append(CinemaRow(one: one, y: y, high: high)) }
        }
        if more > 0 { rows.append(CinemaRow(head: "and \(more) more", y: bottom - 6, high: 30)) }
        return rows
    }
    /// Rows of lamps: left end, middle, how long, and how far it is.
    private static func cinemaMarks(_ place: Place, _ content: Board.Content, _ power: Power, _ size: CGSize) -> [SIMD4<Float>] {
        guard place == .panel else { return [] }
        let content = (power as? CinemaPower)?.example ?? content
        var marks = cinemaRows(content).compactMap { row -> SIMD4<Float>? in
            guard let one = row.one, one.state == .working, let progress = one.progress else { return nil }
            return row.high < 58 ? SIMD4(706, Float(row.y + row.high / 2), 150, Float(progress)) : SIMD4(918, Float(row.y + row.high / 2 + (row.high < 90 ? 13 : 20)), 300, Float(progress))
        }
        marks += [SIMD4(1492, 336, 300, Float(content.processor)), SIMD4(1492, 288, 300, Float(content.memory))]
        return marks
    }
    private static func writeCinemaBoard(_ canvas: Canvas, _ content: Board.Content) {
        let unit = canvas.unit, context = canvas.context
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: canvas.size.width / 2 - 960 * unit, y: canvas.size.height / 2 - 540 * unit)
        context.scaleBy(x: unit, y: unit)
        func color(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        func letters(_ size: CGFloat, _ weight: NSFont.Weight = .bold) -> NSFont { NSFont.systemFont(ofSize: size, weight: weight, width: .condensed) }
        let ink = color(0.07, 0.035, 0.03), soft = color(0.17, 0.085, 0.06), red = color(0.66, 0.03, 0.03)
        // The clock.
        canvas.text(Say.time(content.now), Canvas.font(112, .medium, design: .rounded), color(1, 0.74, 0.40), x: 960, y: 912, .center, spread: 4)
        canvas.text(Say.day(content.now).uppercased(), letters(34, .semibold), color(1, 0.80, 0.52), x: 960, y: 856, .center, wide: 700, spread: 4)
        // What runs.
        let rows = cinemaRows(content), left: CGFloat = 118, right: CGFloat = 1226
        if rows.isEmpty {
            canvas.text("THE STAGE IS FREE", letters(64, .heavy), ink, x: 672, y: 530, .center, spread: 3)
            canvas.text("No Claude Code sessions today", letters(30, .semibold), soft, x: 672, y: 474, .center)
        }
        for row in rows {
            guard let one = row.one else {
                let isMore = row.head.hasPrefix("and ")
                canvas.text(row.head, letters(isMore ? 22 : 24, .heavy), red, x: left, y: row.y + 8, spread: isMore ? 0 : 3)
                if !isMore {
                    context.setFillColor(red.withAlphaComponent(0.55).cgColor)
                    context.fill(CGRect(x: left, y: row.y + 1, width: right - left, height: 1.5))
                }
                continue
            }
            let isBad = one.state == .stopped, body = isBad ? red : ink, state = Say.state(one, at: content.now), middle = row.y + row.high / 2
            let share = one.state == .working ? one.progress.map { Say.percent($0) } : nil
            if row.high < 58 {
                // One line for each when there are many.
                canvas.text(one.title, letters(28), body, x: left, y: middle - 10, wide: share == nil && one.state == .working ? 560 : share == nil ? 640 : 560)
                canvas.text(state, letters(21, .semibold), isBad ? red : soft, x: right, y: middle - 8, .right, wide: 340)
            } else if row.high < 90 {
                canvas.text(one.title, letters(33), body, x: left, y: middle + 1, wide: share == nil ? 800 : 780)
                canvas.text([one.project, one.state == .working ? one.doing : nil].compactMap { $0 }.joined(separator: "  \u{2022}  "), letters(22, .semibold), soft, x: left, y: middle - 26, wide: 650)
                if let share { canvas.text(share, letters(24), body, x: 904, y: middle + 5, .right) }
                canvas.text(state, letters(22, .semibold), isBad ? red : soft, x: right, y: middle - 26, .right, wide: 440)
            } else {
                canvas.text(one.title, letters(42), body, x: left, y: middle + 6, wide: share == nil ? 1100 : 740)
                canvas.text([one.project, state].joined(separator: "  \u{2022}  "), letters(25, .semibold), isBad ? red : soft, x: left, y: middle - 26, wide: 1100)
                if let doing = one.doing, one.state == .working { canvas.text(doing, letters(21, .medium), soft, x: right, y: middle - 26, .right, wide: 460) }
                if let share { canvas.text(share, letters(28), body, x: 900, y: middle + 11, .right) }
            }
        }
        // What comes, and how busy the house is.
        let near: CGFloat = 1292, far: CGFloat = 1802
        canvas.text("COMING ATTRACTIONS", letters(24, .heavy), red, x: near, y: 722, spread: 3)
        context.setFillColor(red.withAlphaComponent(0.55).cgColor)
        context.fill(CGRect(x: near, y: 715, width: far - near, height: 1.5))
        if content.events.isEmpty {
            canvas.text(content.knowsCalendar ? "Nothing more today" : "The calendar is not connected", letters(30, .semibold), soft, x: near, y: 664, wide: far - near)
        }
        for (index, event) in content.events.prefix(3).enumerated() {
            let y = 668 - CGFloat(index) * 92
            canvas.text(event.title, letters(36), ink, x: near, y: y, wide: far - near)
            canvas.text(Say.time(event.start), letters(26, .semibold), soft, x: near, y: y - 33)
        }
        canvas.text("THE HOUSE", letters(24, .heavy), red, x: near, y: 376, spread: 3)
        context.fill(CGRect(x: near, y: 369, width: far - near, height: 1.5))
        for (index, (name, value)) in [("Processor", content.processor), ("Memory", content.memory)].enumerated() {
            let y = 328 - CGFloat(index) * 48
            canvas.text(name, letters(25, .semibold), ink, x: near, y: y)
            canvas.text(Say.percent(value), letters(25), ink, x: 1470, y: y, .right)
        }
    }
    /// Letters for the front of the house: a tall sign on the left, and two rows for the marquee.
    private static func writeCinemaSigns(_ canvas: Canvas) {
        let w = canvas.size.width, h = canvas.size.height
        for (index, letter) in "CINEMA".enumerated() {
            let size = h * 0.128
            canvas.text(String(letter), NSFont.systemFont(ofSize: size, weight: .bold, width: .condensed), .white, x: w * 0.06, y: h * (0.93 - 0.143 * Double(index + 1)) + h * 0.027, .center)
        }
        // Signs of the neighbors: tall ones in columns, and names of shops at the right.
        for (column, word) in ["HOTEL", "DINER", "RADIO", "SHOES", "MUSIC", "DANCE", "LAMPS", "ROOMS", "GRILL"].enumerated() {
            for (index, letter) in word.enumerated() {
                canvas.text(String(letter), Canvas.font(h * 0.084, .medium, design: .rounded), .white, x: w * (0.15 + 0.05 * Double(column)), y: h * (0.94 - 0.144 * Double(index + 1) + 0.034), .center)
            }
        }
        for (index, word) in ["Books", "Flowers", "Tailor", "Bakery", "Coffee", "Barber", "Toys", "Hats", "Pianos", "Stamps", "Maps", "Watches",
                              "Umbrellas", "Records", "Cameras", "Silk", "Violins", "Candles", "Gloves", "Chess", "Pens", "Soap", "Tea", "Keys"].enumerated() {
            canvas.text(word, Canvas.font(h * 0.050, .semibold, design: index % 3 == 1 ? .serif : .rounded), .white, x: w * (0.69 + 0.20 * Double(index / 12)), y: h * (0.196 + 0.065 * Double(index % 12) + 0.015), .center, wide: w * 0.18, spread: 2)
        }
        for (index, line) in ["RAIN, STARS AND EMPTY SEATS", "ONE PROJECTOR  \u{2022}  ALL NIGHT LONG"].enumerated() {
            canvas.text(line, NSFont.systemFont(ofSize: h * 0.076, weight: .heavy, width: .condensed), .black, x: w * 0.57, y: h * (0.104 - 0.0815 * Double(index)), .center, wide: w * 0.84, spread: 3)
        }
    }

    /// Velvet, gold and film, which all places use.
    private static let cinemaCloth = """
    constant float3 cinemaLamp = float3(1., .72, .38);

    // How the picture in the projector looks: which one it is (24 a second), and how bright its light is.
    float cinemaFrame(float t) { return floor(fmod(t, 600.) * 24.); }
    float cinemaFlicker(float t) { float n = cinemaFrame(t); return .90 + .10 * hash1(n * .37) - .05 * step(.93, hash1(n * .11 + 4.)); }

    // Folds, 0 deep and 1 near. `s` runs along the cloth and `y` up, in points.
    float cinemaFold(float2 c) {
        float q = c.x / 142.;
        float w = q + .62 * noise2(float2(q * .43, c.y * .00022 + 3.)) + .22 * noise2(float2(q * 1.1, c.y * .0008 + 9.));
        float r = 6.2832 * w;
        // One side of a fold is steeper than the other.
        float a = .5 + .5 * cos(r + .55 * sin(r + 1.) + .5 * noise2(float2(q * .8, 4.)));
        float b = .5 + .5 * cos(r * 2. + 1.3 + 3. * noise2(float2(q * .7, c.y * .0007 + 20.)));
        float d = noise2(float2(q * 6.3 + c.y * .0009, c.y * .0021));
        return sqrt(a + .003) * (.74 - .10 * b) + b * .17 + .13 * d;
    }
    struct CinemaCloth { float3 n; float deep, sheen, pile; };
    // `tight`: how much narrower the cloth is than it was, `size` how large folds are.
    CinemaCloth cinemaCloth(float2 c, float tight, float size) {
        CinemaCloth o;
        float2 q = c / size;
        float h = cinemaFold(q), e = 2.2 * tight;
        float hx = cinemaFold(q + float2(e, 0)), hy = cinemaFold(q + float2(0, 14));
        o.n = normalize(float3(-(hx - h) / 2.2 * 66., -(hy - h) / 14. * 66., 1));
        o.deep = pow(smoothstep(.02, .95, h), 1.25);
        // Hands and brushes leave the pile lying one way or the other.
        float lie = noise2(q * float2(.010, .0035) + 40.) * .6 + noise2(q * float2(.045, .012)) * .4;
        float hair = noise2(c * float2(.9, .20)) * .6 + hash2(floor(c * float2(1., .5))) * .4;
        o.pile = (.45 + 1.1 * lie) * (.72 + .56 * hair);
        o.sheen = pow(1 - o.n.z, 1.25);
        return o;
    }
    // The same for hours of work, with fewer steps: folds hang straight, and the pile is plain.
    CinemaCloth cinemaQuiet(float2 c, float size) {
        CinemaCloth o; float2 q = c / size;
        float h = cinemaFold(q), hx = cinemaFold(q + float2(2.2, 0));
        o.n = normalize(float3(-(hx - h) / 2.2 * 66., 0, 1));
        o.deep = pow(smoothstep(.02, .95, h), 1.25);
        o.pile = (.45 + 1.1 * noise2(q * float2(.018, .006) + 40.)) * (.84 + .32 * hash2(floor(c * float2(1., .5))));
        o.sheen = pow(1 - o.n.z, 1.25);
        return o;
    }
    // Light from the direction `l`, or from in front with l = (0, 0, 1).
    float3 cinemaVelvet(CinemaCloth v, float3 l, float3 light) {
        float to = saturate(dot(v.n, l) * .72 + .28);
        float3 body = float3(.098, .0060, .0125) * to * (.35 + .65 * v.deep);
        float3 shine = float3(.66, .058, .070) * v.sheen * to * v.deep * v.pile * 1.2;
        shine += float3(.62, .25, .17) * pow(v.sheen, 2.4) * to * v.deep * v.pile * .9;
        return (body + shine) * light;
    }
    // Gold thread, plaster and braid: `h` is its shape.
    float3 cinemaGold(float bright) { return mix(float3(.10, .036, .006), float3(1., .63, .23), saturate(bright)) + float3(1., .86, .56) * pow(saturate(bright - .45) * 1.8, 3.) * .8; }

    // The gathered cloth along the top with its fringe. `x` along, `y` down from the top. Returns cover in a.
    float4 cinemaValance(float2 p, float size, float3 light, float sway) {
        float wide = 520. * size, k = floor(p.x / wide), f = fract(p.x / wide) * 2 - 1, deep = 168. * size * (.94 + .12 * hash1(k));
        f += sway * .02;
        // Between two swags hangs a jabot.
        float hang = 1 - f * f;
        float low = (62. * size + deep * pow(hang, .62));
        float v = p.y / low;
        float4 o = float4(0);
        float fringe = 34. * size;
        if (p.y < low + fringe) {
            if (v < 1) {
                float lines = v * 6.2 + 1.3 * noise2(float2(f * 1.6 + k * 7., v * 2.)) + .35 * sin(f * 3.);
                float h = .5 + .5 * cos(6.2832 * lines), up = sin(6.2832 * lines);
                float3 n = normalize(float3(up * f * 1.3, up * 1.15, .75));
                CinemaCloth c; c.n = n; c.deep = pow(h * .92 + .08, .9) * (.45 + .55 * smoothstep(0., .5, v)); c.sheen = pow(1 - n.z, 1.2);
                c.pile = .8 + .5 * noise2(p * .03 / size) + .12 * hash2(floor(p * float2(.5, 1.)));
                o = float4(cinemaVelvet(c, normalize(float3(.1, .5, .8)), light) * 1.25, 1);
                // The braid above the fringe.
                float b = (p.y - low + 15. * size) / (15. * size);
                if (b > 0) {
                    float rope = .5 + .5 * sin((p.x + p.y * 1.2) / size * 1.05);
                    float round = sqrt(max(0., 1 - pow(b * 2 - 1, 2.)));
                    o.rgb = cinemaGold(round * (.25 + .6 * rope)) * light * .62;
                }
            } else {
                float n = floor(p.x / (2.4 * size)), g = fract(p.x / (2.4 * size));
                float strand = hash1(n * .13), length_ = fringe * (.72 + .28 * strand), at = p.y - low;
                float lit = (.22 + .78 * strand * strand) * (1 - pow(abs(g * 2 - 1), 2.) * .7) * (1 - .55 * at / fringe);
                lit *= .75 + .25 * sin(n * .42 + sway * 3.);
                o = float4(cinemaGold(lit * .8) * light * .62, smoothstep(length_, length_ - 2., at));
                o.rgb *= o.a;
            }
        }
        // Its shadow on what hangs behind.
        o.a = max(o.a, .72 * exp(-max(p.y - low - fringe * .8, 0.) / (46. * size)) * step(low, p.y));
        return o;
    }

    // Numbers of our own, as lines.
    float cinemaArc(float2 p, float2 c, float r, float from, float to) {
        float2 q = p - c; float mid = (from + to) * .5, half_ = (to - from) * .5, a = atan2(q.y, q.x) - mid;
        a -= 6.2832 * round(a / 6.2832); a = clamp(a, -half_, half_) + mid;
        return length(q - r * float2(cos(a), sin(a)));
    }
    float cinemaDigit(float2 p, int n) {
        if (n == 3) return min(min(cinemaArc(p, float2(0, .098), .098, -1.571, 2.5), cinemaArc(p, float2(0, -.112), .112, -2.6, 1.571)), toLine(p, float2(-.035, 0), float2(.01, 0)));
        if (n == 2) return min(min(cinemaArc(p, float2(0, .085), .115, -.62, 2.9), toLine(p, float2(.0936, .0182), float2(-.115, -.224))), toLine(p, float2(-.115, -.224), float2(.13, -.224)));
        return min(min(toLine(p, float2(.01, .2), float2(.01, -.224)), toLine(p, float2(.01, .2), float2(-.085, .13))), toLine(p, float2(-.085, -.224), float2(.105, -.224)));
    }
    // The start of the film, thrown at the curtain. `q` from the middle of a screen, in heights; `b` how far this number is, 0 to 1.
    float cinemaLeader(float2 q, int n, float b, float t) {
        float f = cinemaFrame(t), jump = step(.90, hash1(f * .21));
        q += float2(.0022 * sin(t * 2.3) + .003 * (hash1(f * .7) - .5), .004 * (hash1(f * .3) - .5) + jump * .05 * (hash1(f * .5) - .5));
        q += exp(-b * 16.) * float2(0, .12);
        float px = .0011, r = length(q), a = atan2(q.y, q.x);
        // Rays behind.
        float rays = smoothstep(-.12, .12, sin(a * 18. + .4)) * smoothstep(.30, .5, r);
        float c = .10 + rays * .13 * smoothstep(1.3, .3, r);
        // Stepped frames that close in on the number.
        float2 s = abs(q); s.x *= .82;
        float box = max(s.x + s.y * .42, s.y + s.x * .42);
        box = max(box, max(floor(s.x * 14.) / 14. + .07 * step(.2, s.y) , s.y) * .98);
        for (int i = 0; i < 6; i++) {
            float at = mix(1.05 + float(i) * .2, .345 + float(i) * .052, 1 - pow(1 - saturate(b * 1.6 - float(i) * .09), 3.));
            c = max(c, smoothstep(at - .001, at + .001, box) * smoothstep(at + .034 - float(i) * .0045, at + .032 - float(i) * .0045, box) * (.95 - float(i) * .12));
        }
        c *= smoothstep(.31, .325, box) * .999 + .001;
        float grow = 1.10 + .16 * b; float d = cinemaDigit(q / grow, n) * grow;
        float fat = smoothstep(.041 + px, .041 - px, d);
        float inside = stroke(d - .021, .0062, px) + stroke(d, .0062, px);
        c = max(c, fat * (1 - inside * .92));
        // Marks at the edge, as on any strip.
        float2 m = float2(abs(q.x) - .80, fract(q.y * 12.) - .5);
        c += .5 * step(abs(m.x), .012) * step(abs(m.y), .24);
        if (n == 2) c = .92 - c * .88;
        return c;
    }
    // What years did to the film. Multiplies and adds: x, y.
    float2 cinemaAge(float2 q, float t, float much) {
        float f = cinemaFrame(t), dark = 1, light = 0;
        for (int i = 0; i < 4; i++) {
            float life = floor(f / (9. + 7. * float(i))) + float(i) * 37.;
            float x = (hash1(life * .173) - .5) * 1.9 + .0022 * sin(f * .8 + q.y * 5.), on = step(.42, hash1(life * .31 + 2.));
            float line = smoothstep(.0016, .0003, abs(q.x - x)) * (.35 + .65 * noise2(float2(q.y * 7. + f, life)));
            if (i % 2 == 0) light += line * on * .75; else dark *= 1 - line * on * .8;
        }
        for (int i = 0; i < 7; i++) {
            float2 at = (hash22(float2(f * .7, float(i) * 3.1)) - .5) * float2(1.8, 1.);
            float2 w = q - at; float z = hash1(f * .13 + float(i));
            float blob = length(w * float2(1, .7 + z)) + .010 * (noise2(w * 160. + f) - .5);
            float spot = smoothstep(.002 + .011 * z * z * z, .0, blob);
            w = turn(z * 41.) * w;
            float hair = z > .72 ? smoothstep(.0016, .0004, abs(length(w - .02) - .035 * z)) * step(w.x, .02 * z) : 0.;
            dark *= 1 - max(spot, hair) * .85;
        }
        return float2(mix(1., dark, much), light * much);
    }

    """

    /// The hall, seen from the stage. In meters: z goes from the stage to the projector.
    private static let cinemaHall = """
    // Which way a point of all screens looks. They stand around whoever sits there, so the picture is bent around them too.
    float3 cinemaRay(float2 p, constant World &u) {
        float one = min(u.all.w, 1080.);
        float2 q = (p - float2(u.all.x + u.all.z * .5, u.all.y + u.all.w - one * .5)) / one;
        float a = q.x * .56;
        return normalize(float3(sin(a), (q.y + (u.all.w > one * 1.4 ? .31 : .14)) * .60, cos(a)));
    }
    // The light of a film that nobody sees: its color, and how bright.
    float3 cinemaFilm(float t) {
        float shot = floor(t / 3.7), k = hash1(shot * .317), l = hash1(shot * .731 + 2.);
        // Some shots are cut in two.
        if (fract(t / 3.7) > .55 && l > .55) { k = hash1(shot * .317 + 9.); l = hash1(shot * .5 + 5.); }
        float3 c = mix(float3(.62, .78, 1.), float3(1., .80, .55), smoothstep(.25, .75, k));
        c = mix(c, float3(1., .52, .30), step(.86, k));
        float bright = .40 + .75 * l * l + .22 * noise2(float2(t * 1.3, shot));
        return c * bright * 1.35 * (.93 + .07 * hash1(cinemaFrame(t) * .37));
    }
    float cinemaFloor(float z) { return .085 * max(z - 6., 0.); }
    constant float cinemaBay = 5.4;
    float cinemaArch(float2 q, float half_, float spring) { return q.y > spring ? length(float2(q.x, q.y - spring)) - half_ : abs(q.x) - half_; }
    // x: distance, y: what it is. 1 floor, 2 seat, 3 wall, 4 gold, 5 inside a niche, 6 balcony front, 7 back wall, 8 roof tiles
    float2 cinemaHallMap(float3 p) {
        float2 best = float2(1e3, 0);
        #define CINEMA_PUT(d, m) { float d_ = d; if (d_ < best.x) best = float2(d_, m); }
        float ground = cinemaFloor(p.z);
        CINEMA_PUT(p.y - ground, 1.);
        if (p.y < ground + 1.7) {
            float2 c = float2(p.x, p.z + 30.); float r = length(c);
            float row = clamp(round((r - 38.) / 1.08), 0., 23.), rr = 38. + row * 1.08;
            float arc = atan2(c.x, c.y) * rr, id = round(arc / .62), side = abs(arc), seatAt = abs(id) * .62;
            bool none = abs(seatAt - 5.9) < .8 || seatAt > 13.1;
            float3 q = float3(arc - id * .62, p.y - cinemaFloor(rr - 30.), r - rr);
            if (none) CINEMA_PUT(max(.30 - abs(q.x), max(.78 - abs(side - 5.9), .07)), 0.)
            else {
                float3 w = q;
                // The backs lean, and are round at the top.
                q.z -= (q.y - .5) * .16;
                float top = toBox(q.xy - float2(0, .60), float2(.262, .47), .15), thick = abs(q.z - .13) - .040;
                float back = length(max(float2(top, thick), 0.)) + min(max(top, thick), 0.) - .024;
                float shell = toBox(q.xy - float2(0, .60), float2(.285, .50), .17), rear = abs(q.z - .195) - .018;
                CINEMA_PUT((length(max(float2(shell, rear), 0.)) + min(max(shell, rear), 0.) - .008) * .9, 9.);
                float3 k = abs(q - float3(0, .47, -.02)) - float3(.205, .18, .035);
                CINEMA_PUT(min(back, length(max(k, 0.)) + min(max(k.x, max(k.y, k.z)), 0.) - .055) * .9, 2.);
                // Arms of wood on iron.
                float2 arm = float2(abs(w.x) - .31, w.y - .70 + .10 * smoothstep(0., .30, abs(w.z + .02)));
                CINEMA_PUT(length(max(float3(abs(arm) - float2(.022, .012), abs(w.z + .02) - .23), 0.)) - .016, 9.);
                float2 leg = float2(w.z + .02 - .05 * sin(w.y * 9.), abs(w.x) - .31);
                CINEMA_PUT(max(length(max(abs(leg) - float2(.10 + .05 * cos(w.y * 9.), .008), 0.)) - .008, w.y - .68), 10.);
            }
        } else CINEMA_PUT(p.y - ground - 1.3, 0.);
        // The walls are the fronts of houses around a square.
        float n = floor(p.z / cinemaBay), bz = (fract(p.z / cinemaBay) - .5) * cinemaBay, depth = 15. - abs(p.x);
        if (depth < 3.) {
            float tall = 9.4;
            float2 a = float2(bz, p.y - 1.9);
            float niche = max(cinemaArch(a, 1.35, 3.6), -a.y);
            float wall = max(depth, p.y - tall);
            float rim = max(abs(niche - .16) - .13, depth - .22);
            float hole = max(-niche, depth + 1.1);
            wall = max(wall, min(-niche, depth + 1.1) > 0 ? min(-niche, depth + 1.1) : -max(niche, -(depth + 1.1)));
            CINEMA_PUT(wall, niche < .02 ? 5. : 3.);
            CINEMA_PUT(rim, 4.);
            // Twisted columns between the arches.
            float2 cc = float2(abs(bz) - cinemaBay * .5, depth - .28);
            float an = atan2(cc.y, cc.x), rad = .235 + .022 * cos(an * 6. + p.y * 5.) + .11 * smoothstep(.45, 0., abs(p.y - 7.1)) + .12 * smoothstep(.5, 0., abs(p.y - 1.5));
            CINEMA_PUT(max(length(cc) - rad, max(p.y - 7.3, 1.1 - p.y)) * .8, 4.);
            // An urn with a lamp in it stands in each arch.
            if (abs(bz) < 1.2 && p.y < 4.2) {
                float2 v = float2(length(float2(bz, depth + .52)), p.y - 1.95);
                float w = v.y < .5 ? .30 - .05 * smoothstep(.0, .12, v.y) : v.y < .62 ? .13 : .13 + .34 * sqrt(saturate((v.y - .62) / .55)) - .10 * smoothstep(1.05, 1.22, v.y) + .12 * smoothstep(1.2, 1.32, v.y);
                w += .010 * cos(atan2(bz, depth + .52) * 14.) * step(.62, v.y) * step(v.y, 1.1);
                CINEMA_PUT(max(v.x - w, v.y - 1.34) * .6, 4.);
            }
            // Two ledges, and a roof.
            float led = length(max(abs(float2(depth, p.y - 7.75)) - float2(.42 + .12 * step(7.8, p.y), .42), 0.)) - .04;
            CINEMA_PUT(led, 4.);
            CINEMA_PUT(length(max(abs(float2(depth, p.y - 1.15)) - float2(.18, .22), 0.)) - .03, 3.);
            float slope = (p.y - tall - .25 + (depth) * .42) * .92;
            float roof = max(abs(slope) - .09 - .035 * cos(p.z * 17.), abs(depth) - .85);
            CINEMA_PUT(roof * .8, 8.);
            // A small tower on some of them.
            float m = round(p.z / cinemaBay);
            if (hash1(m * .37 + step(0., p.x) * 5.1) > .5) {
                float2 tc = float2(p.z - m * cinemaBay, depth); float tr = length(tc);
                CINEMA_PUT(max(tr - 1.05, max(p.y - 12.2, 8.6 - p.y)), 3.);
                CINEMA_PUT(length(max(abs(float2(tr - 1.05, p.y - 12.2)) - float2(.12, .10), 0.)) - .03, 4.);
                CINEMA_PUT(max((tr - 1.35 + (p.y - 12.3) * .62) * .8, 12.2 - p.y) - .03 * cos(atan2(tc.y, tc.x) * 18.) * step(12.3, p.y), 8.);
            }
        }
        else CINEMA_PUT(depth - 1.7, 0.);
        // The balcony, and the wall with the projector behind it.
        if (p.z > 24.) {
            float r = length(float2(p.x, p.z + 30.)) - 62.5;
            float y = p.y - 5.3, swell = .22 * sin(clamp(y / 1.5, 0., 1.) * 3.1416);
            float2 b = float2(r + swell, abs(y - .75) - .75);
            CINEMA_PUT(length(max(float2(abs(b.x) - .12, b.y), 0.)) - .05, 6.);
            CINEMA_PUT(max(max(-r, p.y - 5.3 - .30 * max(r, 0.)), 4.7 - p.y + .12 * max(r, 0.)), 7.);
            CINEMA_PUT(max(43. - p.z, p.y - 14.), 7.);
        } else CINEMA_PUT(25.5 - p.z, 0.);
        return best;
    }
    float3 cinemaHallNormal(float3 p, float e) {
        float2 k = float2(1, -1);
        return normalize(k.xyy * cinemaHallMap(p + k.xyy * e).x + k.yyx * cinemaHallMap(p + k.yyx * e).x + k.yxy * cinemaHallMap(p + k.yxy * e).x + k.xxx * cinemaHallMap(p + k.xxx * e).x);
    }
    // Leaves and flowers in plaster, 0 to 1.
    float cinemaScroll(float2 q) {
        float2 id = floor(q), f = fract(q) - .5; f.x *= fmod(abs(id.x), 2.) < .5 ? 1. : -1.;
        // Volutes that turn the other way in each field, a boss in the middle, and leaves where fields meet.
        float r = length(f), a = atan2(f.y, f.x);
        float volute = smoothstep(.10, .80, .5 + .5 * cos(a + r * 27.)) * smoothstep(.45, .37, r) * smoothstep(.05, .13, r);
        float boss = smoothstep(.105, .06, r);
        float2 k = .5 - abs(f); float c = length(k), w = atan2(k.y, k.x);
        float leaf = smoothstep(.04, -.05, c - .20 - .085 * abs(sin(w * 4.))) * (.55 + .45 * abs(sin(w * 4.)));
        return saturate(max(volute * (.65 + .8 * r), max(boss, leaf)));
    }
    constant float3 cinemaLens = float3(0, 10.4, 42.6);

    float3 cinemaSky(float3 o, float3 d, float t) {
        // Where the ray meets a dome that is far wider than the hall.
        float3 s = normalize(d * 60. + o * .8);
        float h = max(s.y, 0.);
        float3 c = mix(float3(.040, .055, .150), float3(.008, .018, .062), smoothstep(.05, .75, h));
        c += float3(.36, .17, .10) * exp(-h * 7.5) * .55 + float3(.10, .06, .16) * exp(-h * 3.2) * .5;
        // Clouds from a lamp with a turning glass.
        float2 q = s.xz / (h + .35);
        float cloud = fbm2(q * 2.1 + float2(t * .013, t * .004));
        cloud = smoothstep(.44, .78, cloud);
        c += float3(.11, .12, .20) * cloud * (.35 + .65 * smoothstep(.1, .5, h));
        // Lamps in the plaster. A third of them flicker.
        float2 g = float2(atan2(s.x, s.z), asin(clamp(s.y, -1., 1.))) * float2(30. * max(.3, cos(asin(clamp(s.y, -1., 1.)))), 34.);
        for (int i = 0; i < 2; i++) {
            float2 w = g * (i == 0 ? 1. : 2.3) + float(i) * 17., id = floor(w), at = hash22(id + 3.) * .7 + .15;
            float k = hash2(id + 9.), on = step(i == 0 ? .52 : .66, k), size = (i == 0 ? .040 : .05) * (.6 + k * .8);
            float r = length(fract(w) - at), shine = (.35 + 1.5 * pow(hash2(id + 12.), 3.)) * exp(-r * r / (size * size)) + .10 * exp(-r / (size * 2.4));
            float twinkle = k > .84 ? .55 + .45 * sin(t * (1.5 + k * 4.) + k * 50.) : 1.;
            c += mix(float3(.75, .88, 1.), float3(1., .86, .62), hash2(id + 5.)) * shine * on * twinkle * (i == 0 ? 1.5 : .55) * (1 - .75 * cloud) * smoothstep(.03, .2, h);
        }
        // Now and then one falls, on a wire.
        float n = floor(t / 47.), f = (t - n * 47.) / 1.6;
        if (f < 1.) {
            float2 a = float2((hash1(n * .3) - .5) * 1.6, .75), b = a + float2(.55 * sign(hash1(n * .7) - .5), -.34);
            float2 w = float2(atan2(s.x, s.z), s.y), head = mix(a, b, f * f);
            c += float3(.8, .9, 1.) * smoothstep(.004, .0, toLine(w, head, mix(a, head, .75))) * 1.4 * (1 - f);
        }
        return c;
    }

    float3 cinemaHallScene(float2 p, float2 pixel, constant World &u, float t) {
        float3 d = cinemaRay(p, u);
        // It floats: along the stage, up to the boxes and down between the seats.
        float w = 6.2832 * t / 600.;
        float3 o = float3(6.5 * sin(w * 3.), 2.5 + 1.5 * (1 - cos(w * 5.)) , 4.2 + 2.6 * sin(w * 4. + 1.));
        float yaw = -.10 * sin(w * 3.) + .05 * sin(w * 7.), pitch = .045 + .05 * sin(w * 6.) - (o.y - 2.5) * .035;
        d.yz = turn(pitch) * d.yz; d.xz = turn(yaw) * d.xz;
        float3 film = cinemaFilm(t);
        // The film tears once in a while: white light, darkness, and it goes on.
        float tear = fmod(t, 171.) - 120.;
        if (tear > 0 && tear < 6.) film = tear < 1.4 ? float3(1.25, 1.18, 1.0) * (.6 + .5 * hash1(cinemaFrame(t))) : film * smoothstep(4.4, 5.2, tear);
        float gain = max(film.x, max(film.y, film.z));

        float far = 0, stepLow = .0009; float2 hit = float2(0);
        for (int i = 0; i < 96; i++) {
            float3 q = o + d * far;
            hit = cinemaHallMap(q);
            if (hit.x < stepLow * far + .0008 || far > 62. || q.y > 16.) break;
            far += hit.x * .92;
        }
        float3 q = o + d * far, c;
        bool sky = far > 60. || q.y > 15.9;
        if (sky) { c = cinemaSky(o, d, t); far = 60.; }
        else {
            float3 n = cinemaHallNormal(q, .002 + far * .0006);
            float m = hit.y;
            float3 body = float3(.05, .045, .045); float gold = 0, plush = 0, rough = noise2(q.zy * 3.) * .5 + noise2(q.xz * 7. + q.y * 5.) * .5;
            float3 glow = float3(0);
            float bz = (fract(q.z / cinemaBay) - .5) * cinemaBay;
            if (m == 1.) { body = float3(.105, .012, .018) * (.7 + .6 * noise2(q.xz * 9.)); plush = .4;
                float s = cinemaScroll(q.xz * 2.1), edge = abs(abs(q.x) - 5.9);
                body = mix(body, float3(.20, .105, .030), s * .55);
                body = mix(body, float3(.02, .035, .035), .6 * smoothstep(.45, .40, abs(fract(q.x * 1.05 + .5 * sin(q.z * 3.3)) - .5)) * (1 - s));
                body = mix(body, float3(.24, .13, .04), smoothstep(.03, .01, abs(edge - .60))); }
            else if (m == 2.) {
                // Buttoned velvet, worn where people sat.
                float3 v = q; float ground = cinemaFloor(q.z);
                float2 g = float2(atan2(q.x, q.z + 30.) * (length(float2(q.x, q.z + 30.))), q.y - ground) * float2(1, 1) / .115;
                g = turn(.7854) * g; float2 f = fract(g) - .5;
                float fine = smoothstep(14., 5., far);
                float seam = min(abs(f.x), abs(f.y)), button = length(f);
                n = normalize(n + fine * .5 * (float3(1, 0, 0) * (f.x + f.y) + float3(0, 1, 0) * (f.x - f.y)) * smoothstep(.02, .30, seam));
                body = float3(.105, .0065, .013) * (.6 + .8 * noise2(q.xy * 5. + q.z * 3.)) * mix(1., .55 + .45 * smoothstep(.0, .10, seam), fine);
                body = mix(body, float3(.30, .16, .05), fine * smoothstep(.10, .07, button) * .0);
                plush = 1.15 * (.65 + .7 * noise2(v.xy * 9. + v.z * 7.));
            }
            else if (m == 9.) { body = float3(.085, .032, .013) * (.6 + .8 * noise2(float2(q.x * 60. + q.y * 50., q.z * 9.))); plush = -1.; }
            else if (m == 10.) { body = float3(.16, .095, .035) * (.7 + .5 * noise2(q.zy * 40.)); gold = .001; plush = -1.; }
            else if (m == 3.) {
                float2 brick = float2(q.z * 1.3, q.y * 2.6); brick.x += .5 * fmod(floor(brick.y), 2.);
                float2 e = min(fract(brick), 1 - fract(brick));
                body = float3(.24, .165, .115) * (.62 + .5 * hash2(floor(brick))) * (.55 + .45 * smoothstep(.0, .06, min(e.x * .8, e.y))) * (.75 + .5 * rough);
            }
            else if (m == 4.) { gold = 1.; }
            else if (m == 5.) { body = float3(.20, .13, .085) * (.8 + .4 * rough); }
            else if (m == 6.) { gold = .9; }
            else if (m == 7.) {
                body = float3(.115, .062, .050) * (.6 + .8 * rough);
                if (q.z > 42.8) {
                    // Gilded screens between pillars, lit from below.
                    float x = (fract(q.x / 4.2 + .5) - .5) * 4.2, y = q.y - 7.2;
                    float open = cinemaArch(float2(x, y), 1.35, 3.6);
                    float2 l = fract(turn(.7854) * float2(x, y) * 1.9) - .5;
                    float grid = smoothstep(.13, .09, min(abs(l.x), abs(l.y))) + smoothstep(.16, .10, length(l));
                    float frame = smoothstep(.16, .11, abs(open - .12));
                    float3 up = float3(1., .46, .16) * exp(-max(y, 0.) * .42) * (.45 + .55 * hash1(floor(q.x / 4.2 + .5) + 40.));
                    float stone = .6 + .4 * smoothstep(.0, .05, min(abs(fract(q.y * 1.6) - .5), abs(fract(q.x * .9 + .5 * floor(q.y * 1.6 + .5)) - .5)));
                    float sill = exp(-max(q.y - 7.1, 0.) * .5) * exp(-abs(x) * .35);
                    // Red cloth behind the lattice.
                    float cloth = pow(.5 + .5 * sin(q.x * 11. + sin(q.y * .7)), 2.);
                    glow = open < 0 ? up * saturate(grid) * .40 + float3(.42, .035, .02) * cloth * exp(-max(y, 0.) * .35) * .45 * (1 - saturate(grid)) : up * .16 * stone * sill + body * .3;
                    glow += up * frame * (.45 + .3 * cinemaScroll(float2(atan2(x, y - 3.) * 3.2, open * 3.)));
                    glow *= step(1.1, abs(q.x)) + .2;
                    body = mix(body, float3(.30, .17, .06), saturate(frame + grid * step(open, 0.)));
                }
            }
            else { body = float3(.20, .075, .045) * (.7 + .5 * hash1(floor(q.z * 2.7))); }
            if (gold > .5) {
                float2 g = m == 6. ? float2(atan2(q.x, q.z + 30.) * 46., (q.y - 5.3) * 1.25) : float2(q.z * 1.9, q.y * 1.9 + .3);
                float2 e = float2(.03, 0);
                float s = cinemaScroll(g);
                bool eggs = m == 4. && q.y > 7.78;
                #define CINEMA_EGG(v) (pow(abs(sin((v).x * 5.2)), .6) * smoothstep(.0, .5, fract((v).y * 1.2)))
                if (eggs) s = CINEMA_EGG(g);
                float2 b = float2(eggs ? CINEMA_EGG(g + e) - s : cinemaScroll(g + e) - s, eggs ? CINEMA_EGG(g + e.yx) - s : cinemaScroll(g + e.yx) - s) / e.x * .10 * smoothstep(40., 8., far * .7);
                float3 along = m == 6. ? normalize(float3(q.z + 30., 0, -q.x)) : float3(0, 0, 1);
                n = normalize(n - along * b.x - float3(0, 1, 0) * b.y);
                body = float3(.40, .225, .075) * (.42 + .75 * s) * (.8 + .3 * rough);
            }
            // The big picture behind us lights all of this.
            float3 to = float3(clamp(q.x * .55, -7., 7.), 5.5, -1.) - q; float dist = length(to); to /= dist;
            float lit = saturate(dot(n, to) * .8 + .2) * 780. / (dist * dist + 260.);
            float ao = saturate(.25 + .75 * cinemaHallMap(q + n * .22).x / .22) * saturate(.35 + .65 * cinemaHallMap(q + n * .9 + float3(0, .2, 0)).x / .8);
            float3 view = -d, halfway = normalize(to + view);
            float shine = gold * pow(saturate(dot(n, halfway)), 22.) * 1.05 + (plush < 0 ? .45 * pow(saturate(dot(n, halfway)), 40.) : 0.);
            if (m == 2. || m >= 9.) ao *= .25 + .75 * smoothstep(.1, .85, q.y - cinemaFloor(q.z));
            float sheen = max(plush, 0.) * pow(1 - saturate(dot(n, view)), 2.);
            c = (body * lit * 1.25 + (float3(1., .72, .34) * shine + float3(.60, .075, .08) * sheen * 1.9) * lit) * film * ao;
            c += glow;
            c += body * float3(.055, .075, .16) * (.5 + .5 * n.y) * ao * 1.3;
            // Lamps that stay on: in the niches, along the aisles and under the balcony.
            float3 lamp = float3(1., .50, .17);
            if (abs(q.x) > 11.) {
                float k = 15.6 - abs(q.x), fl = .8 + .2 * hash1(floor(q.z / cinemaBay) * .7);
                float3 l = float3(sign(q.x) * 15.55, 2.25, (floor(q.z / cinemaBay) + .5) * cinemaBay) - q;
                float away = length(l);
                c += (body + gold * .3 * shine) * lamp * fl * (.35 + .65 * saturate(dot(n, l / away))) * (m == 5. ? 3.4 : 1.1) / (1 + away * away * .62);
                // Lights along the ledge, turned up at the sky.
                c += body * float3(1., .42, .30) * exp(-abs(q.y - 8.6) * 1.6) * step(8.2, q.y) * 1.0;
            }
            // The light in the urns.
            if (m == 5. || m == 3. || m == 4.) { float2 v = float2(bz, q.y - 3.45); c += float3(1., .55, .20) * exp(-length(v) * 2.4) * smoothstep(13.9, 15.2, abs(q.x)) * 1.1 * (body * 3. + .02); }
            if (m == 6.) {
                float x = (fract(atan2(q.x, q.z + 30.) * 62.5 / 3.4) - .5) * 3.4, y = q.y - 6.0;
                c += float3(1., .56, .22) * (exp(-(x * x + y * y) * 90.) * 1.6 + body * 2.4 * exp(-length(float2(x, y)) * 1.5));
            }
            if (m <= 2.) {
                float side = abs(abs(q.x) - 5.9), z = (fract(q.z / 3.24) - .5) * 3.24;
                c += (body + .03) * lamp * exp(-(side * side * 1.3 + z * z * .8)) * (m == 1. ? 1.3 : .7) * smoothstep(1.2, .2, q.y - cinemaFloor(q.z));
            }
            if (q.z > 30. && q.y < 5.) c += body * lamp * .9 * exp(-abs(q.y - 4.6) * .5) * (.5 + .5 * cos(q.x * 1.6)) * .8;
            if (m == 7. && q.z > 42.8) {
                // Small windows of the booth.
                float2 b = float2(abs(q.x) - 1.5 * step(.75, abs(q.x)), q.y - 10.4);
                c += float3(1., .62, .28) * smoothstep(.03, -.02, toBox(b, float2(.20, .15), .03)) * step(.8, abs(q.x)) * .55;
            }
            // Air between us and the back.
            c = mix(c, film * float3(.020, .024, .034) + float3(.006, .006, .012), 1 - exp(-far * .017));
        }

        // The beam: a pyramid from the lens to the picture. In it: smoke, dust, and rays of what is bright and dark in the film.
        float3 lo = float3(-8.2, 1.9, 0), hi = float3(8.2, 10.1, 0);
        float a = 0, b = min(far, 60.);
        for (int i = 0; i < 4; i++) {
            float3 k1 = i == 0 ? float3(lo.x, lo.y, 0) : i == 1 ? float3(hi.x, lo.y, 0) : i == 2 ? hi : float3(lo.x, hi.y, 0);
            float3 k2 = i == 0 ? float3(hi.x, lo.y, 0) : i == 1 ? hi : i == 2 ? float3(lo.x, hi.y, 0) : float3(lo.x, lo.y, 0);
            float3 m = cross(k1 - cinemaLens, k2 - cinemaLens);
            if (dot(m, float3(0, 6, 0) - cinemaLens) < 0) m = -m;
            float v = dot(m, d), s = dot(m, o - cinemaLens);
            if (abs(v) < 1e-5) { if (s < 0) b = -1.; }
            else { float x = -s / v; if (v > 0) a = max(a, x); else b = min(b, x); }
        }
        float shake = hash2(pixel + fract(t * 7.) * 91.);
        if (b > a) {
            float sum = 0; float3 tint = float3(0);
            const int many = 22;
            for (int i = 0; i < many; i++) {
                float x = (float(i) + shake) / float(many); x = a + (b - a) * x;
                float3 q = o + d * x; float k = max((42.6 - q.z) / 42.6, .012);
                float2 at = float2(q.x / (8.2 * k), (q.y - mix(10.4, 6., k)) / (4.1 * k));
                float rays = noise2(at * 2.4 + float2(t * .22, -t * .13) + floor(t / 3.7) * 7.) * .6 + noise2(at * 8. + float2(-t * .31, t * .2)) * .4;
                rays = smoothstep(.28, .80, rays);
                float edge = smoothstep(1., .93, abs(at.x)) * smoothstep(1., .93, abs(at.y));
                float smoke = .30 + 1.35 * noise3(q * float3(.55, .8, .45) + float3(t * .07, -t * .05, t * .04)) * noise3(q * 1.7 - float3(t * .05, t * .09, 0));
                sum += (.10 + rays) * edge * smoke / (pow(k, 1.35) + .020);
            }
            sum *= (b - a) / float(many);
            float face = dot(d, normalize(cinemaLens - o));
            float scatter = .62 + 1.7 * pow(saturate(face), 12.);
            c += film / max(gain, .2) * (gain * .6 + .3) * step(.02, gain) * 1.15 * (1 - exp(-sum * .019)) * min(scatter, 1.55) * float3(.96, .97, 1.);
        }
        // The lens itself looks at us.
        float3 v = cinemaLens - o; float close = dot(d, normalize(v));
        float off = acos(clamp(close, -1., 1.));
        float3 sideways = d - normalize(v) * close; float an = atan2(sideways.y, sideways.x);
        float star = exp(-off * 210.) * 9. + exp(-off * 26.) * .30 * (.7 + .5 * noise2(float2(an * 7., t * .7))) + .0016 / (off + .012);
        c += mix(film / max(gain, .2), float3(1), .5) * gain * star * float3(1., .97, .9);
        return c;
    }

    """

    /// The front of the house at night, in the rain.
    private static let cinemaStreet = """
    // Bulbs on a line: `x` in bulbs, `y` from the line in bulbs, `n` for the turn of each. Three wires, so a third is dark.
    float cinemaBulbs(float2 q, float t, float px) {
        float n = floor(q.x), r = length(float2(fract(q.x) - .5, q.y));
        float on = .22 + .78 * smoothstep(.0, .35, abs(fract((n - t) / 3.) - .5) * 2. - .15);
        on *= .85 + .15 * hash1(n * .73);
        return on * (smoothstep(.30 + px, .22, r) * 1.6 + .30 * exp(-r * 3.6));
    }
    // A car of long ago from the side, as black as the night. Meters, wheels on y = 0, front at +x.
    float cinemaCar(float2 p) {
        float hood = toBox(p - float2(1.25, .80), float2(.92, .30), .24), trunk = toBox(p - float2(-1.45, .72), float2(.80, .30), .28);
        float cab = toBox(p - float2(-.35, 1.18) - float2(-.10 * (p.y - 1.1), 0), float2(1.02 - .22 * saturate(p.y - 1.), .44), .30);
        float low = toBox(p - float2(0, .52), float2(2.1, .16), .12);
        float f1 = max(length((p - float2(1.45, .42)) * float2(.82, 1)) - .50, .22 - p.y), f2 = max(length((p - float2(-1.45, .42)) * float2(.78, 1)) - .52, .22 - p.y);
        float w = min(length(p - float2(1.45, .33)), length(p - float2(-1.45, .33))) - .33;
        return min(min(min(hood, trunk), min(cab, low)), min(min(f1, f2), w));
    }
    struct CinemaHit { float3 c; float far; };
    constant float3 cinemaNight = float3(.066, .072, .105);

    // Everything but the street itself.
    CinemaHit cinemaTown(float3 o, float3 d, float t, float flash, float px, texture2d<float> words) {
        CinemaHit h; h.far = 400.;
        // Low clouds, lit by the town.
        float up = max(d.y, 0.);
        float cloud = fbm2(d.xz / (up + .22) * 1.2 + float2(t * .02, 0));
        h.c = mix(float3(.205, .150, .150), float3(.036, .046, .084), smoothstep(.0, .55, up)) * (.35 + 1.5 * cloud) + float3(.17, .085, .035) * exp(-up * 7.) + float3(.55, .62, .85) * flash * (.2 + cloud);
        float run = t * 1.6;

        // Both sides of the street.
        float side = d.z > 0 ? 1. : -1., wallAt = (d.z > 0 ? 0. : -38.) - o.z, x = wallAt / (abs(d.z) < 1e-4 ? 1e-4 * side : d.z);
        float3 q = o + d * x;
        if (x > 0 && x < 260.) {
            float3 c = float3(0); bool solid = false; float wet = px * x;
            if (side > 0 && abs(q.x) < 13.) {
                float ax = abs(q.x), crest = 17.4 - 2.6 * smoothstep(4.6, 4.7, ax) - 2.2 * smoothstep(9., 9.1, ax) + .5 * step(ax, 2.2);
                if (q.y < crest) {
                    solid = true;
                    // Piers of glazed clay with flutes, lit from the roof of the marquee.
                    float flute = sin(q.x * 6.2832 / .52), pier = smoothstep(.10, .0, abs(fract(q.x / 2.6) - .5) - .32);
                    float3 n = normalize(float3(cos(q.x * 6.2832 / .52) * .9 * pier, 0, -1));
                    float2 tile = abs(fract(float2(q.x / .52, q.y / .78)) - .5);
                    float seam = smoothstep(.5, .485, max(tile.x, tile.y));
                    float3 clay = mix(float3(.38, .29, .21), float3(.46, .37, .28), noise2(q.xy * 2.)) * (.72 + .28 * seam) * (.62 + .38 * noise2(q.xy * float2(1.8, .35)));
                    float band = smoothstep(.04, .0, abs(abs(q.y - crest + .85) - .55)) + smoothstep(.04, .0, abs(abs(q.y - 8.) - .3));
                    float s = (abs(q.y - crest + .85) < .5 || abs(q.y - 8.) < .27) ? cinemaScroll(float2(q.x * 1.05, (q.y - crest + .85) * 1.05 + .5)) : 0;
                    clay *= 1 + band * .7 + s * 1.0;
                    float rise = max(q.y - 7., 0.);
                    float3 l = normalize(float3(-sin(q.x * 1.2) * .5, -.8, -.6));
                    float wash = (.35 + .65 * saturate(dot(n, l) * .5 + .65)) * exp(-rise * .115) * (.65 + .5 * pow(.5 + .5 * cos(q.x * 6.2832 / 5.2), 2.));
                    c = clay * float3(1., .56, .24) * wash * 1.35 * mix(.38, 1., smoothstep(6.6, 7.2, q.y));
                    c += clay * float3(.10, .20, .30) * .22 * (.5 + .5 * flute * pier);
                    // A tall window with lead in it, warm inside.
                    float2 w = float2(ax - 6.9, q.y - 9.6); float arch = cinemaArch(w, 1.35, 3.0);
                    if (arch < .16 && w.y > 0) {
                        float2 g = abs(fract(float2(w.x * 1.45 + .5, w.y * 1.15)) - .5); float lead = smoothstep(.46, .43, max(g.x, g.y)) * smoothstep(.03, .06, abs(length(fract(float2(w.x * 1.45 + .5, w.y * .575)) - .5) - .36));
                        float3 pane = mix(float3(1., .55, .20), float3(1., .30, .12), hash2(floor(float2(w.x * 1.45 + .5, w.y * 1.15)) + 3.)) * (.35 + .5 * noise2(w * 3.));
                        c = arch < 0 ? pane * lead * .75 + .01 : clay * float3(1., .56, .24) * .8 * exp(-rise * .08);
                    }
                    // Glass tubes up the piers.
                    float tube = min(abs(ax - 4.62), abs(ax - 9.05));
                    float buzz = .92 + .08 * hash1(floor(t * 30.) * .1);
                    if (q.y > 7.6 && q.y < crest - 1.) c += float3(.08, .95, .78) * (smoothstep(.055 + wet, .02, tube) * 1.5 + .10 / (1 + tube * tube * 26.)) * buzz;
                    // Doors, brass, and the light of the lobby.
                    if (q.y < 4.6) {
                        float2 dq = float2((fract(q.x / 1.35) - .5) * 1.35, q.y);
                        float frame = max(smoothstep(.50, .54, abs(dq.x)), max(smoothstep(3.0, 3.04, q.y), smoothstep(.22, .18, q.y)));
                        float3 lobby = float3(1., .60, .27) * (.55 + .9 * exp(-pow(q.y - 2.7, 2.) * .8)) * (.7 + .5 * noise2(float2(q.x * 1.1 + o.x * .16, q.y * .8)));
                        float stairs = step(.6, fract((q.y + abs(q.x) * .0) * 3.)) * step(q.y, 1.5);
                        lobby *= 1 - .22 * stairs;
                        float handle = smoothstep(.03, .015, abs(abs(dq.x) - .10)) * step(abs(q.y - 1.25), .32);
                        c = mix(lobby * .85, float3(.42, .25, .08) * (.35 + .5 * exp(-abs(q.y - 4.4))), saturate(frame + handle));
                        if (ax > 8.1) {
                            // Bills behind glass, too far away to read.
                            float2 b = float2(abs(ax - 10.6) - 1.05, q.y - 2.1); float box = toBox(b, float2(.82, 1.25), .04), k = floor(q.x / 2.1);
                            c = clay * float3(1., .60, .30) * .40;
                            if (box < .12) {
                                float k2 = hash1(k * .3), a = atan2(b.x, b.y + 1.);
                                float3 back = mix(float3(.52, .06, .04), float3(.03, .17, .24), step(.5, k2)), front = mix(float3(1., .74, .36), float3(.95, .60, .42), k2);
                                float rays = smoothstep(-.2, .2, sin(a * 22.)) * smoothstep(1.9, .3, length(b + float2(0, 1.)));
                                float moon = smoothstep(.02, -.02, length(b - float2(.18 - .4 * k2, .42)) - .30), roofs = step(b.y, -.62 + .45 * hash1(floor(b.x * 7.) + k));
                                float3 bill = mix(mix(back * (.6 + .5 * b.y), front * .75, rays * .55), front, moon) * (1 - .9 * roofs);
                                c = box > 0 ? float3(.75, .48, .18) * .8 : bill * (.55 + .45 * smoothstep(-1.2, 1.3, b.y));
                            }
                        }
                    }
                    c += clay * float3(.6, .7, 1.) * flash * .5;
                }
            } else {
                float wide = 11.5, k = floor(q.x / wide) + (side > 0 ? 0. : 50.), f = fract(q.x / wide);
                // No name twice: houses are counted from the theater, and only the near ones have signs.
                int k0 = int(floor(q.x / wide)), left = k0 < 0 ? 1 : 0, away_ = left ? -2 - k0 : k0 - 1, word = -1;
                if (side > 0) word = left ? (away_ == 0 ? 3 : away_ == 1 ? 1 : away_ == 2 ? 5 : away_ == 4 ? 6 : -1) : (away_ == 0 ? 2 : away_ == 1 ? 0 : away_ == 3 ? 4 : -1);
                else word = away_ == 2 ? 7 + left : -1;
                float tall = 9. + 17. * hash1(k * .417 + 3.); if (word >= 0) tall = max(tall, 12.5); if (hash1(k * .9) > .5 && abs(f - .5) < .3) tall += 2.5;
                if (q.y < tall) {
                    solid = true;
                    float3 brick = mix(float3(.075, .045, .038), float3(.060, .056, .060), hash1(k * .77)) * (.7 + .5 * noise2(q.xy * float2(.7, 2.)));
                    c = brick * (.34 + .8 * exp(-abs(abs(q.x) - 13.) * .06) * side);
                    // What the lamps on the pavement throw up the walls.
                    float2 post = float2(abs(fract((q.x + 3. * sign(q.x)) / 21.) - .5) * 21., q.y - 4.); c += brick * float3(1., .66, .34) * 3.2 * exp(-length(post) * .32);
                    float2 cell = float2(q.x / 1.55, q.y / 3.1), id = floor(cell), g = fract(cell);
                    // The glass lies back in the wall, so its frame hides some of it and throws a shadow.
                    float2 into = clamp(d.xy / max(abs(d.z), .12), -2., 2.) * .22 / float2(1.55, 3.1);
                    float2 course = float2(q.x * 3.6, q.y * 9.); course.x += .5 * fmod(floor(course.y), 2.);
                    float2 joint = abs(fract(course) - .5); float fineness = smoothstep(.45, .1, wet * 9.);
                    c *= 1 + fineness * (.28 * hash2(floor(course)) - .34 * smoothstep(.40, .47, max(joint.x, joint.y)));
                    float ledge = smoothstep(.10, .06, abs(tall - q.y - .32)) + .6 * smoothstep(.06, .03, abs(tall - q.y - .95));
                    c += brick * ledge * 1.6 + float3(.05, .06, .09) * smoothstep(.14, .02, tall - q.y);
                    c *= 1 - .45 * smoothstep(.0, .35, tall - q.y - .42) * smoothstep(.9, .45, tall - q.y);
                    float opening = smoothstep(.17, .19, g.x) * smoothstep(.83, .81, g.x) * smoothstep(.21, .23, g.y) * smoothstep(.83, .81, g.y) * step(4.2, q.y);
                    c *= 1 - .72 * opening; g += into;
                    c += brick * 1.5 * smoothstep(.05, .03, abs(fract(cell.y) - .185)) * step(abs(fract(cell.x) - .5), .38) * step(4.2, q.y);
                    float pane = smoothstep(.20, .23, g.x) * smoothstep(.80, .77, g.x) * smoothstep(.24, .26, g.y) * smoothstep(.80, .78, g.y) * step(4.2, q.y);
                    float bar = smoothstep(.0, .03, abs(g.x - .5)) * smoothstep(.0, .02, abs(g.y - .54));
                    float on = step(.80, hash2(id + k * 7.));
                    float shade = smoothstep(.0, .02, g.y - .24 - .4 * hash2(id + 2.));
                    float3 room = mix(float3(1., .62, .28), float3(.65, .75, .85), step(.75, hash2(id + 8.)));
                    c = mix(c, on > 0 ? room * (.14 + .32 * hash2(id + 4.)) * (1 - .55 * shade) * bar : float3(.012, .015, .022) + brick * .1, pane);
                    
                    // Shops, some with a light left on.
                    if (q.y < 3.6) {
                        float2 z = float2((f - .5) * wide, q.y - 1.75); float win = toBox(float2(abs(z.x) - 2.6, z.y), float2(2.1, 1.1), .05);
                        float lit = hash1(k * .3 + 1.);
                        float3 tone = mix(float3(1., .58, .26), float3(.62, .86, .80), step(.72, lit)) * (.75 + 1.3 * lit * lit);
                        if (win < 0) {
                            // Look into the shop: a room three meters deep, with shelves at its back.
                            float3 v = float3(d.xy / max(abs(d.z), .08), 1), o3 = float3(z.x, q.y, 0);
                            float3 wall = float3(sign(v.x) * 4.9 - o3.x, (v.y > 0 ? 3.15 : .1) - o3.y, 3.2) / float3(abs(v.x) < 1e-4 ? 1e-4 : v.x, abs(v.y) < 1e-4 ? 1e-4 : v.y, 1);
                            float deep = min(wall.x, min(wall.y, wall.z)); float3 r3 = o3 + v * deep;
                            float2 lamp = float2((fract(r3.x / 2.4) - .5) * 2.4, r3.z - 1.6);
                            float shine = .35 + .65 * exp(-length(float2(lamp.x, 3.1 - r3.y)) * .75);
                            c = tone * shine * .62;
                            if (deep == wall.z) {
                                float2 sh = float2(r3.x * 3.1, r3.y * 1.75), si = floor(sh), sf = fract(sh); float tallness = .35 + .5 * hash2(si + k * 3.);
                                float goods = step(sf.y, tallness) * step(.10 + .1 * hash2(si), sf.x) * step(sf.x, .92);
                                c = tone * shine * (.22 + .10 * noise2(r3.xy * 4.)) + tone * shine * goods * mix(float3(.9, .35, .25), float3(.55, .75, .8), hash2(si + 7.)) * (.35 + .55 * hash2(si + 11.));
                                c = mix(c, tone * .75 * shine, smoothstep(.09, .05, sf.y));
                            } else if (deep == wall.y && v.y > 0) c = tone * (.25 + 1.1 * exp(-dot(lamp, lamp) * 7.));
                            // The street mirrors in the glass, and rain runs down it.
                            float runs = smoothstep(.70, .78, noise2(float2(q.x * 14., q.y * 1.4 + t * .35)));
                            c = c * (.86 - .22 * runs) + float3(.05, .06, .085) * (.5 + runs);
                            c *= smoothstep(.0, -.05, win + .02) * smoothstep(.02, .05, abs(abs(z.x) - 2.6));
                        } else c = c * .8 + cinemaGold(.3) * .10 * smoothstep(.12, .04, win);
                        c += brick * .8 * smoothstep(.05, .0, abs(q.y - .42)) * step(win, .4);
                        // Its name in glass tubes.
                        float3 tube = lit > .5 ? float3(1., .16, .10) : float3(.20, .55, 1.);
                        int which = away_ < (side > 0 ? 7 : 5) ? (side > 0 ? 0 : 14) + 2 * away_ + left : 99; bool named = which < 24;
                        float2 nm = float2(z.x / 4.6 + .5, (z.y - 1.55) / .62 + .5);
                        if (named && all(nm > 0.) && all(nm < 1.)) { float l = sheet(words, float2(.59 + .20 * float(which / 12) + .20 * (side > 0 ? nm.x : 1 - nm.x), .196 + .065 * float(which % 12) + .058 * nm.y)).a; c += mix(tube, float3(1), .25) * l * 1.15; }
                        if (named) c += tube * .16 * exp(-length(float2(max(abs(z.x) - 1.6, 0.), z.y - 1.55)) * 1.9);
                    }
                    // A tall sign on some of them.
                    float high = min(9.4, tall - 4.6);
                    if (word >= 0) {
                        float2 z = float2((f - .72) * wide, q.y - high); float b = toBox(z, float2(.62, 2.9), .22);
                        float3 tint = word % 3 == 1 ? float3(1., .16, .12) : word % 3 == 0 ? float3(1., .58, .18) : float3(.12, .85, .72);
                        c *= 1 - .55 * smoothstep(.5, .0, toBox(z + float2(-.18 * sign(q.x), .16), float2(.62, 2.9), .2)) * step(0., b);
                        if (b < 0) {
                            c = float3(.035, .022, .030) * (.7 + .6 * noise2(z * 5.)) + tint * .07;
                            float l = sheet(words, float2(.15 + .05 * float(word) + .0245 * z.x * side / .62, .58 + .36 * z.y / 2.9)).a;
                            c += mix(tint, float3(1), .30) * l * 1.2 * (word == 1 ? .72 + .28 * step(.12, hash1(floor(t * 9.) * .17)) : 1.);
                        }
                        c += tint * (smoothstep(.035 + wet, .012, abs(b + .09)) * .85 + .16 * exp(-max(b, 0.) * 1.1));
                    }
                    c += float3(.6, .7, 1.) * brick * flash * 3.;
                }
            }
            if (solid) { h.c = c; h.far = x; }
        }

        // The tall sign, and the roof over the entrance.
        for (int i = 0; i < 2; i++) {
            float3 mid = i == 0 ? float3(0, 11.75, -1.3) : float3(0, 5.75, -2.3), half_ = i == 0 ? float3(1.02, 4.35, .42) : float3(8., 1.35, 2.3);
            float3 a = (mid - half_ - o) / d, b = (mid + half_ - o) / d, lo = min(a, b), hi = max(a, b);
            float in_ = max(lo.x, max(lo.y, lo.z)), out = min(hi.x, min(hi.y, hi.z));
            if (in_ < 0 || in_ > out || in_ > h.far) continue;
            float3 w = o + d * in_ - mid; float3 c;
            float soft_ = px * in_;
            if (i == 0) {
                bool front = in_ == lo.z;
                float2 e = float2(front ? w.x / half_.x : w.z / half_.z, w.y);
                float edge = front ? half_.x - abs(w.x) : half_.z - abs(w.z);
                float3 enamel = float3(.17, .010, .014) * (.7 + .5 * noise2(w.xy * 3.));
                c = enamel * (.8 + 1.6 * exp(-(w.y + 4.35) * .30));
                if (front) {
                    float l = sheet(words, float2(.06 + e.x * .058 * .92, .5 + w.y / 4.35 * .43)).a;
                    // Letters of glass tubes in gold troughs.
                    c += float3(1., .74, .38) * l * (1.15 + .1 * sin(t * 40.));
                    c += float3(1., .18, .10) * smoothstep(.035 + soft_, .01, abs(edge - .30)) * step(abs(w.y), 4.05) * 1.4;
                    c += float3(1., .70, .32) * cinemaBulbs(float2(w.y / .30 + (w.x > 0 ? 0. : 100.), (edge - .13) / .30), -run * 1.4, soft_ * 3.);
                } else c += float3(1., .18, .10) * smoothstep(.05 + soft_, .01, abs(edge - .25)) * 1.1;
                float cap = abs(abs(w.y) - 4.26); c += float3(1., .70, .32) * smoothstep(.12, .06, cap) * .5;
            } else if (in_ == lo.y || d.y > 0 && in_ == max(lo.x, max(lo.y, lo.z)) && w.y < -half_.y + .01) {
                // Its underside: rows of bulbs over the pavement.
                float2 g = w.xz / .52, id = floor(g), f = fract(g) - .5; float r = length(f);
                float on = .72 + .28 * hash2(id) + .12 * sin(t * .8 + (id.x + id.y) * 1.3);
                float blur = min(soft_ * 6., .4);
                c = float3(.62, .42, .20) * (.42 + .5 * exp(-r * 2.6)) + float3(1., .76, .42) * on * smoothstep(.27 + blur, .15 - blur * .3, r) * 1.7;
            } else {
                bool front = in_ == lo.z; float x_ = front ? w.x : w.z, hx = front ? half_.x : half_.z;
                float2 z = float2(abs(x_) - hx, abs(w.y) - half_.y); float edge = -max(z.x, z.y);
                float glass = smoothstep(.36, .38, edge);
                float tubes = .84 + .10 * sin(w.y * 7.) + .12 * noise2(float2(x_ * .8, w.y));
                float rail = smoothstep(.0, .025, abs(fract((w.y + half_.y) / .49) - .5) - .012);
                c = mix(float3(.16, .035, .025), float3(.94, .80, .56) * tubes * (.86 + .14 * rail), glass);
                if (front) { float l = sheet(words, float2(.14 + .86 * (w.x / (half_.x - .4) * .5 + .5), .175 * (w.y / (half_.y - .37) * .5 + .5))).a; c = mix(c, float3(.03, .015, .015), l * glass); }
                c += float3(1., .16, .10) * smoothstep(.03 + soft_, .008, abs(edge - .30)) * 1.2;
                float along = z.x > z.y ? w.y : x_;
                c += float3(1., .72, .36) * cinemaBulbs(float2(along / .27 + (z.x > z.y ? 0. : 50.), (edge - .15) / .27), run * (w.y > 0 ? 1. : -1.), soft_ * 3.5) * 1.1;
            }
            h.c = c; h.far = in_;
        }

        // People under umbrellas, on their way along the pavement.
        if (d.z > 0) {
            float far = (-4.9 - o.z) / d.z; float3 q2 = o + d * far;
            if (far > 0 && far < h.far && q2.y > 0 && q2.y < 2.5 && abs(q2.x) < 34.) for (int i = 0; i < 6; i++) {
                float k = hash1(float(i) * 3.7 + 1.), way = i % 2 ? -1. : 1., pace = 1.05 + .4 * k;
                // Two of them walk together.
                float from = i == 5 ? 4. : float(i), k_ = i == 5 ? hash1(15.8) : k; way = i == 5 ? 1. : way; pace = i == 5 ? 1.05 + .4 * k_ : pace;
                float at = way * (fmod(t * pace + from * 13.7, 68.) - 34.) + (i == 5 ? .95 : 0.);
                float2 c2 = float2((q2.x - at) * way, q2.y); if (abs(c2.x) > .85) continue;
                float size = i == 5 ? .92 : .96 + .08 * k; c2 /= size;
                float step_ = t * pace * 4.4 + k * 6., soft_ = px * far, bob = .022 * abs(cos(step_)); float2 b = c2 - float2(0, bob);
                float swing = sin(step_) * .24;
                float legs = min(toLine(c2, float2(0, .85), float2(swing, .06 + .10 * max(cos(step_), 0.))), toLine(c2, float2(0, .85), float2(-swing, .06 + .10 * max(-cos(step_), 0.)))) - mix(.055, .085, saturate(c2.y));
                legs = min(legs, min(length((c2 - float2(swing + .05, .05 + .10 * max(cos(step_), 0.))) * float2(.6, 1.2)), length((c2 - float2(.05 - swing, .05 + .10 * max(-cos(step_), 0.))) * float2(.6, 1.2))) - .055);
                // A long coat, wider below, a head with a hat, and the arm that holds the umbrella.
                float coat = max(abs(b.x + .02) - mix(.23, .15, smoothstep(.45, 1.0, b.y)) - .035 * smoothstep(1.05, 1.32, b.y) + .10 * smoothstep(1.34, 1.52, b.y), abs(b.y - .96) - .52) - .035;
                float head = min(length((b - float2(.03, 1.60)) * float2(1.05, .9)) - .115, max(abs(b.x - .03) - mix(.19, .115, smoothstep(1.665, 1.69, b.y)), abs(b.y - 1.72) - .06));
                float arm = min(toLine(b, float2(.02, 1.33), float2(.24, 1.24)) - .06, toLine(b, float2(.24, 1.18), float2(.15, 2.16)) - .012);
                float2 roof = turn(.09) * (b - float2(.12, 1.76)); float scallop = .035 * abs(sin(roof.x * 9.));
                float dome = max(length(roof * float2(.92, 1.)) - .58, .10 + scallop - roof.y * .9 - .02);
                float body_ = min(min(legs, coat), min(head, arm)), all_ = min(body_, dome), cover = smoothstep(soft_, -soft_, all_);
                if (cover <= 0) continue;
                float toward = exp(-abs(at) * .06);
                float3 cloth = i == 1 ? float3(.34, .030, .035) : i == 4 ? float3(.05, .11, .17) : float3(.030, .032, .040);
                float3 c = float3(.020, .017, .019) + float3(1., .60, .28) * toward * .09 * smoothstep(-.045, .0, body_) + (i == 1 ? float3(.05, .02, .02) : i == 3 ? float3(.05, .04, .03) : float3(.02, .025, .035)) * toward * (.6 + .6 * saturate(b.x * 4. + .5));
                if (dome < 0) {
                    float rib = smoothstep(.02, .0, abs(fract(roof.x * 2.86 + .5) - .5) * .35), wet_ = smoothstep(-.10, .0, dome);
                    c = cloth * (.35 + .9 * toward) * (1 - .4 * rib) * (.7 + .9 * smoothstep(.1, .6, roof.y)) + float3(1., .70, .42) * wet_ * toward * .38;
                }
                h.c = mix(h.c, c, cover); if (cover > .5) h.far = far;
            }
        }
        // Street lamps on both sides of the house.
        for (int i = 0; i < 10; i++) {
            float3 post = float3((float(i) - 4.5) * 21. + (i < 5 ? -3. : 3.), 0, -5.4);
            float2 v = post.xz - o.xz; float along = dot(v, normalize(d.xz)), off = (v.x * d.z - v.y * d.x) / length(d.xz);
            float far = along / length(d.xz), y = o.y + d.y * far;
            if (along < 0 || far > h.far) continue;
            float w = .06 + .10 * smoothstep(.9, .0, y) + .05 * smoothstep(.12, .0, abs(y - 3.6)), soft_ = px * far;
            if (y < 4. && y > 0) h.c = mix(h.c, float3(.012, .012, .014) + float3(.5, .32, .16) * .10 * smoothstep(-w, w, off * sign(post.x)), smoothstep(w + soft_, w - soft_, abs(off)));
            float r = length(float2(off, y - 4.35));
            h.c += float3(1., .74, .44) * (smoothstep(.21 + soft_, .13, r) * 1.7 + .30 * exp(-r * 1.1) + .05 / (.12 + r * r) * .5 + .05 * exp(-r * .28));
        }

        // Cars that stay, and one that comes by.
        for (int i = 0; i < 5; i++) {
            bool goes = i == 4; float z = goes ? -10.5 : -7.2;
            float far = (z - o.z) / d.z; if (d.z <= 0 || far > h.far) continue;
            float3 q2 = o + d * far; float n = floor(t / 23.), way = hash1(n * .61) > .5 ? 1. : -1.;
            float at = goes ? way * (fract(t / 23.) * 23. * 13. - 150.) : i == 0 ? -17.5 : i == 1 ? -11.8 : i == 2 ? 13.2 : 25.;
            float2 c2 = float2((q2.x - at) * (goes ? way : i % 2 ? -1. : 1.), q2.y);
            if (abs(c2.x) < 14. && goes) {
                // Its lamps reach ahead through the rain.
                float2 v = c2 - float2(2.15, .72);
                float cone = v.x > 0 ? exp(-abs(v.y + v.x * .05) / (.10 + v.x * .13)) * exp(-v.x * .30) : 0;
                h.c += float3(1., .86, .60) * (cone * .55 + .09 / (.03 + dot(v, v)) * .35);
                float2 b = c2 - float2(-2.15, .72); h.c += float3(1., .05, .02) * .035 / (.03 + dot(b, b));
            }
            if (abs(c2.x) > 2.6 || c2.y > 1.8) continue;
            float dd = cinemaCar(c2), soft_ = px * far, body = smoothstep(soft_, -soft_, dd);
            if (body > 0) {
                float up_ = cinemaCar(c2 + float2(0, .10)) - dd, wide = cinemaCar(c2 + float2(.10, 0)) - dd;
                float3 paint = i == 1 ? float3(.030, .012, .014) : float3(.012, .015, .020);
                float3 c = paint;
                float round = smoothstep(-.16, .0, dd);
                float toward = exp(-abs(q2.x) * .07);
                c += (float3(1., .62, .30) * toward * 1.1 + float3(.16, .17, .22)) * round * saturate(up_ * 9.) * .75;
                c += float3(1., .62, .30) * toward * round * saturate(wide * 9. * sign(q2.x) * (goes ? way : i % 2 ? -1. : 1.)) * .35;
                // Windows with rain on them, and the bright strip along the side.
                float win = min(toBox(c2 - float2(-.02, 1.27), float2(.36, .19), .09), toBox(c2 - float2(-.86, 1.27), float2(.32, .18), .09));
                float drops = noise2(c2 * 15. + 7.) * .7 + noise2(c2 * 31.) * .3;
                c = mix(c, float3(.05, .055, .07) + float3(1., .65, .35) * toward * (.10 + .35 * smoothstep(.62, .75, drops)), smoothstep(.015, -.015, win));
                c += float3(.9, .7, .5) * smoothstep(.02, .0, abs(c2.y - .78 - .03 * c2.x)) * step(abs(c2.x), 1.9) * (.06 + .4 * toward);
                float rim = min(length(c2 - float2(1.45, .33)), length(c2 - float2(-1.45, .33)));
                c = mix(c, float3(.10, .09, .08) + float3(.6, .4, .2) * toward * .4, smoothstep(.17, .15, rim)); c = mix(c, float3(.004), smoothstep(.02, .01, abs(rim - .27) - .045));
                h.c = mix(h.c, c, body); if (body > .5) h.far = far;
            }
        }
        // Rain hangs in the air between here and there.
        float haze = 1 - exp(-h.far * .0125);
        h.c = mix(h.c, cinemaNight + float3(.30, .15, .06) * exp(-length(float2(d.x * 2.2, d.y - .22)) * 2.4) * step(0., d.z) + float3(.4, .45, .6) * flash * .4, haze * .85);
        return h;
    }

    float cinemaDrops(float2 q, float t) {
        // Rings where drops hit, as a slope.
        float s = 0;
        for (int i = 0; i < 2; i++) {
            float2 w = q * (i == 0 ? 2.1 : 3.3) + float(i) * 7.3, id = floor(w); float k = hash2(id), age = fract(t * (1.1 + k * .5) + k * 9.);
            float2 at = hash22(id + floor(t * (1.1 + k * .5) + k * 9.) * 3.1) * .5 + .25;
            float r = length(fract(w) - at);
            s += sin((r - age * .42) * 60.) * exp(-abs(r - age * .42) * 26.) * (1 - age);
        }
        return s;
    }

    float3 cinemaStreetScene(float2 p, float2 pixel, constant World &u, float t, texture2d<float> words) {
        float3 d = cinemaRay(p, u); float w = 6.2832 * t / 600.;
        float3 o = float3(7. * sin(w * 4.), 2.6 + 1.3 * sin(w * 5. + 2.), -27. + 3. * sin(w * 3.));
        d.xz = turn(-.16 * sin(w * 4.)) * d.xz;
        float n = floor(t / 31.), f = t - n * 31. - 12.;
        float flash = f > 0 && f < 1.2 && hash1(n * .37) > .35 ? (exp(-f * 9.) + .8 * exp(-abs(f - .24) * 22.) + .3 * exp(-abs(f - .55) * 9.)) * .8 : 0;
        float px = .60 / 1080.;
        float ground = d.y < -1e-4 ? -o.y / d.y : 1e4;
        CinemaHit h = cinemaTown(o, d, t, flash, px, words);
        float3 c = h.c;
        if (ground < h.far) {
            float3 q = o + d * ground;
            float walk = smoothstep(-5.62, -5.58, q.z) , curb = smoothstep(.16, .10, abs(q.z + 5.72));
            // Dark asphalt, with water standing in it.
            float pool = smoothstep(.42, .62, fbm2(q.xz * float2(.22, .5)));
            float rough = fbm2(q.xz * 9.);
            float near = smoothstep(46., 6., ground);
            float2 slope = float2(cinemaDrops(q.xz, t), cinemaDrops(q.xz + .013, t)) * .10 * near * (.3 + .7 * pool);
            slope += (float2(noise2(q.xz * 9.), noise2(q.xz * 9. + 40.)) - .5) * mix(.12, .03, pool) * near;
            float2 g = abs(fract(q.xz / 1.4) - .5); float seams = walk * smoothstep(.485, .495, max(g.x, g.y));
            float face = saturate(-d.y), mirror = .05 + .95 * pow(1 - face, 5.);
            float strong = mix(.60, 1., pool) * saturate(mirror * 1.7 + .30);
            float3 sum = float3(0);
            for (int i = 0; i < 4; i++) {
                float2 j = hash22(pixel + float(i) * 31.7 + fract(t * 5.) * 17.) - .5;
                float3 m = normalize(float3(slope.x + j.x * mix(.036, .010, pool), 1, slope.y + (float(i) + j.y - 1.) / 4. * mix(.62, .10, pool) * saturate(-d.y * 1.6 + .15)));
                float3 r = reflect(d, m); r.y = abs(r.y) + .002;
                sum += min(cinemaTown(float3(q.x, .02, q.z), r, t, flash, px * 3., words).c, 1.8) * 1.5;
            }
            sum /= 4.;
            // The light under the marquee falls on the pavement.
            float2 v = float2(max(abs(q.x) - 7., 0.), max(-q.z - 3.6, 0.));
            float3 lit = float3(1., .62, .28) * (.95 * exp(-dot(v, v) * .10) + .10 * exp(-length(v) * .10));
            float2 lampAt = float2((fract((q.x + 3. * sign(q.x)) / 21.) - .5) * 21., q.z + 5.4); lit += float3(1., .70, .38) * .42 * exp(-dot(lampAt, lampAt) * .045);
            float3 stone = mix(float3(.030, .030, .034), float3(.115, .100, .085), walk) * (.6 + .8 * rough) * (1 - .5 * seams);
            c = stone * (lit * 2.2 + .25) * mix(1., .45, pool) + sum * strong * (1 - .6 * seams) * mix(1., .8, walk);
            c = mix(c, c * .45, curb);
            c = mix(c, cinemaNight, (1 - exp(-ground * .0125)) * .8);
        }
        // Rain, near and far. It is bright where light is behind it.
        float2 q = (p - float2(u.all.x + u.all.z * .5, u.all.y + u.all.w - 540.)) / 1080.;
        float glow = .13 + .75 * exp(-dot(q * float2(.75, 1.1) + float2(0, .05), q * float2(.75, 1.1) + float2(0, .05)) * 1.5) + flash * 1.4;
        for (int i = 0; i < 4; i++) {
            float s = pow(1.75, float(i)); float2 z = float2(q.x + q.y * (.05 + .02 * sin(t * .3 + float(i))), q.y) * float2(170. / pow(1.28, float(i)), 3.4 / s) + float(i) * 13.;
            float col = floor(z.x), speed = (6.2 + 2. * hash1(col * .17 + float(i))) , fall = z.y + t * speed / s * 1.5 + hash1(col * .37 + float(i) * 3.) * 60.;
            float k = hash2(float2(col, floor(fall))), y = fract(fall);
            float line = smoothstep(.5, .1, abs(fract(z.x) - .5)) * smoothstep(0., .08, y) * smoothstep(.50, .08, y);
            c += float3(.95, .82, .68) * line * step(.80 + .03 * float(i), k) * glow * (.075 + .03 * float(i));
        }
        return c;
    }

    """

    private static let cinemaPlaces = """
    float cinemaIn(float x) { return x * x * x * (x * (x * 6 - 15) + 10); }

    // Both halves of the curtain. How far each edge is from the middle at the time `t` after they began to open, `up` 0 at the hem and 1 at the rail.
    float cinemaEdge(float t, float up, float wide, float y) {
        float u = t - .34 * pow(1 - up, 1.6);
        float go = cinemaIn(saturate(u / 2.5));
        float swing = sin(u * 5.2) * exp(-max(u, 0.) * .9) * step(0., u) * (1 - up) * 90. * smoothstep(0., .5, u);
        return go * (wide + 260.) + swing + go * (1 - go) * 4 * 40. * sin(y * .006 + t * 4.);
    }

    float4 cinemaEnter(Corner in, constant World &u) {
        float t = u.time.x;
        float2 p = globalPoint(in, u), q = centered(in, u);
        float2 mid = u.all.xy + u.all.zw * .5; float top = u.all.y + u.all.w, H = u.all.w, W = u.all.z * .5;
        // The heavy cloth falls.
        float fallen = saturate(t / .72 - .10 * noise2(float2(p.x * .0021, 3.)));
        float hem = u.all.y + (H + 60.) * (1 - fallen * fallen) - 60. * fallen;
        float hit = t - .72;
        if (hit > 0) hem += 46. * exp(-hit * 5.) * abs(sin(hit * 11.)) * (.6 + .8 * noise2(float2(p.x * .003, 8.)));
        hem += 14. * sin(p.x * .009 + t * 7.) * (1 - fallen);
        float up = saturate((p.y - u.all.y) / H);

        // And later it opens.
        float ot = t - 5.95, X = abs(p.x - mid.x), side = p.x < mid.x ? -1. : 1.;
        float e = ot > 0 ? cinemaEdge(ot, up, W, p.y) : 0;
        float w = max(W - e, W * .20), s = (X - e) / w * W, tight = W / w;
        float2 cloth = float2(s * side + 9000., p.y - hem);
        // Waves that run through the cloth.
        float wave = hit > 0 ? exp(-hit * 2.2) * 26. * sin(cloth.y * .010 - hit * 13. + noise2(float2(cloth.x * .004, 1.)) * 4.) : 0;
        if (ot > 0) wave += 30. * exp(-ot * .5) * smoothstep(0., .3, ot) * sin(s * .0045 - ot * 9. + cloth.y * .002);
        cloth.x += wave;
        float cover = smoothstep(-1.2, 1.2, X - e) * (ot > 0 ? 1. : 1.) * smoothstep(-1., 1., cloth.y);
        if (ot <= 0) cover = smoothstep(-1., 1., cloth.y);

        CinemaCloth v = cinemaCloth(cloth, tight, 1.);
        // The house lights go in three steps.
        float house = 1 - .42 * ease(1.6, 1.78, t) - .32 * ease(2.0, 2.18, t) - .235 * ease(2.4, 2.62, t);
        house *= smoothstep(-.3, .5, t);
        float3 warm = cinemaLamp * mix(float3(1., .55, .35), float3(1), house) * house;
        // Lamps on the balcony throw pools of light; the footlights shine from below.
        float pool = .55 + .75 * pow(.5 + .5 * cos((p.x - mid.x) / 640. * 3.1416), 2.) * smoothstep(-.1, .9, (p.y - top + 1080.) / 1080.);
        float3 c = cinemaVelvet(v, normalize(float3(.35 * sin(p.x * .0049), .55, .8)), warm * pool * 2.5);
        float foot = exp(-(p.y - u.all.y) / 620.);
        float footLight = (ot > 0 ? exp(-ot * 2.) : 1.) * (.25 + .75 * house) * smoothstep(.75, 1.2, t);
        c += cinemaVelvet(v, normalize(float3(0, -.75, .6)), float3(1., .52, .2) * foot * 3.6 * footLight);
        // Two seams of gold: along the hem, and where the halves meet.
        float trim = cloth.y - 34.;
        if (trim < 46. && trim > 0) c = cinemaGold(pow(sin(trim / 46. * 3.1416), .7) * (.3 + .4 * v.deep) * (.7 + .3 * sin((cloth.x + trim) * .5))) * (warm * pool * .9 + float3(1., .55, .22) * foot * 1.4 * footLight) * (.25 + .75 * v.deep);

        // The projector.
        float lamp = smoothstep(2.75, 2.80, t) * (t < 3.05 ? step(.35, hash1(cinemaFrame(t) * .7)) : 1.) * cinemaFlicker(t);
        if (lamp > 0) {
            float n = (t - 3.5) / .75, b = fract(n);
            // Each screen is a little later than the one beside it.
            float image;
            float2 bent = q + v.n.xy * .010;
            if (n < 0) image = .50 + .30 * noise2(q * 3. + t);
            else if (n < 3) image = cinemaLeader(bent, 3 - int(n), b, t);
            else image = .16 * exp(-max(ot - .1, 0.) * 1.6);
            float flash = n >= 0 && n < 3 ? exp(-b * 13.) * .22 : 0;
            flash += exp(-max(t - 2.75, 0.) * 5.) * .35;
            // The strip has run out: a warm pool of light swells and fades, brightest where the curtains meet.
            float end = smoothstep(5.70, 5.95, t) * exp(-max(ot, 0.) * .55), pool_ = exp(-dot(p - mid, p - mid) / (W * W * .20));
            flash += end * (.12 + .32 * pool_);
            float amber = smoothstep(5.70, 5.80, t);
            float2 age = cinemaAge(q, t + float(u.count.z) * 3.17, 1 - amber);
            image = (image + flash) * age.x + age.y;
            float grain = hash2(floor(in.position.xy / 1.5) + cinemaFrame(t) * 7.3);
            image *= .82 + .36 * grain;
            image *= 1.08 - .55 * dot(q * float2(.62, 1.), q * float2(.62, 1.)) * 1.6;
            float3 white = mix(float3(1., .90, .74) * .72, float3(1., .66, .34), amber) * image * lamp;
            // A curtain is a bad screen, which is the beauty of it.
            float3 on = cinemaVelvet(v, float3(0, 0, 1), white * 2.1) + white * float3(.95, .49, .37) * (.20 + .80 * v.deep) * (.62 + .5 * v.sheen);
            c = c * .8 + on;
        }
        // The cloth along the top.
        float gone = ot > 0 ? cinemaIn(saturate((ot - .55) / 1.5)) * 330. : 0;
        float drop = top + (1 - min(1., fallen * 1.6)) * 300.;
        float4 val = cinemaValance(float2(p.x - mid.x, drop - p.y + gone), 1., warm * (.55 + .6 * pool) * 1.9 + float3(1., .9, .75) * lamp * .35 , sin(p.x * .003 + t * 3.) * (exp(-max(hit, 0.) * 2.) + (ot > 0 ? exp(-ot) : 0.)));

        // The gold edge that leads each half.
        if (ot > -.2) {
            float a = X - e;
            if (a > 0 && a < 30.) c = mix(c, cinemaGold(sin(a / 30. * 3.1416) * (.45 + .35 * sin((p.y + a) * .55))) * .75, step(0., ot));
        }
        float4 r = float4(c * cover, cover);
        // The shadow of the cloth on what it uncovers, and the light that breaks through.
        float out = max(e - X, 0.);
        float over_ = ot > 0 ? .55 * exp(-out / 70.) * (1 - cover) : t < .75 ? .45 * exp(-max(-cloth.y, 0.) / 90.) * (1 - cover) : 0;
        r.a = max(r.a, over_);
        if (ot > 0) {
            float burst = .36 * exp(-ot * 1.9) * smoothstep(0., .25, ot);
            float slit = exp(-abs(X - e) / (18. + 130. * ot)) * burst * 1.1;
            float2 dir = normalize(p - mid + .01); float shafts = (.3 + 1.1 * noise2(dir * 9. + t * .8)) * exp(-X / (300. + ot * 2600.)) * burst * 1.5 * smoothstep(40., 800., length(p - mid));
            r.rgb += float3(1., .68, .36) * (slit + shafts * (cover > .5 ? .45 : .9));
        }
        r = over(float4(val.rgb, val.a), r);
        if (ot > 0) r *= 1 - smoothstep(2.6, 2.95, ot);
        // The beam over the heads.
        if (lamp > 0) {
            float2 d = p - float2(mid.x, top + 420.);
            float a = d.x / max(-d.y, 1.), far = length(d);
            float ray = noise2(float2(a * 26., cinemaFrame(t) * .05)) * .6 + noise2(float2(a * 90. + 5., t * .8)) * .4;
            float smoke = .5 + .9 * fbm2(p * .0016 + float2(t * .1, -t * .05));
            float strong = smoothstep(.30, 1., ray) * exp(-far / 1500.) * smoke * (ot > 0 ? exp(-ot * 2.2) : 1.);
            r.rgb += float3(1., .88, .66) * strong * lamp * .42;
        }
        return r;
    }

    // A pair of curtains with the light of the house on it, or with a picture thrown at it. `ot`: seconds since they began to open.
    float4 cinemaPair(float2 p, constant World &u, float ot, float house, float3 image, thread float &cover) {
        float2 mid = u.all.xy + u.all.zw * .5; float W = u.all.z * .5, up = saturate((p.y - u.all.y) / u.all.w);
        float X = abs(p.x - mid.x), side = p.x < mid.x ? -1. : 1., e = ot > 0 ? cinemaEdge(ot, up, W, p.y) : 0;
        float w = max(W - e, W * .20), s = (X - e) / w * W;
        float2 cloth = float2(s * side + 9000. + 30. * smoothstep(0., .3, ot) * sin(s * .0045 - ot * 9. + p.y * .002), p.y - u.all.y + 300.);
        cover = ot > 0 ? smoothstep(-1.2, 1.2, X - e) : 1.;
        float4 r = float4(0);
        if (cover > 0) {
            CinemaCloth v = cinemaCloth(cloth, W / w, 1.);
            float pool = .6 + .6 * pow(.5 + .5 * cos((p.x - mid.x) / 640. * 3.1416), 2.);
            float3 c = cinemaVelvet(v, normalize(float3(.3, .55, .8)), cinemaLamp * pool * 2.3 * house);
            c += cinemaVelvet(v, normalize(float3(0, -.75, .6)), float3(1., .52, .2) * exp(-(p.y - u.all.y) / 620.) * 3. * house);
            c += image * (float3(.80, .62, .52) * (.20 + .80 * v.deep) * (.62 + .5 * v.sheen)) + cinemaVelvet(v, float3(0, 0, 1), image * 2.);
            float a = X - e;
            if (ot > 0 && a < 30.) c = cinemaGold(sin(max(a, 0.) / 30. * 3.1416) * (.45 + .35 * sin((p.y + a) * .55))) * (.35 + .8 * house);
            r = float4(c * cover, cover);
        }
        if (ot > 0) r.a = max(r.a, .55 * exp(-max(e - X, 0.) / 70.) * (1 - cover));
        return r;
    }

    // Bulbs run around every screen.
    float4 cinemaDone(Corner in, constant World &u) {
        float t = u.time.x; float2 size = u.frame.zw, l = in.at * size, h = size * .5, q = l - h;
        float2 e = h - abs(q); float edge = min(e.x, e.y), pitch = 46.;
        // Along the edge from the middle below, up both sides.
        float along = e.y < e.x ? (q.y < 0 ? abs(q.x) : size.x * .5 + size.y + (h.x - abs(q.x))) : h.x + q.y + h.y;
        float whole = size.x + size.y, front = whole * 1.25 * smoothstep(0., .95, t);
        float on = smoothstep(front + 60., front - 60., along) * smoothstep(3.3, 2.5, t);
        float head = exp(-abs(along - front) / 90.) * step(t, 1.1);
        float2 path = size - 50.; float p = e.y < e.x ? path.x / round(path.x / pitch) : path.y / round(path.y / pitch);
        float2 b = float2((e.y < e.x ? path.x * .5 - abs(q.x) : l.y - 25.) / p + 300.5, (edge - 25.) / p);
        float bulbs = cinemaBulbs(b, t * 7., .03);
        float back = smoothstep(50., 47., edge), rim = smoothstep(2.4, .8, abs(edge - 48.)) + smoothstep(2.4, .8, abs(edge - 3.));
        float3 c = back * float3(.13, .012, .014) * (.6 + .5 * sin(edge * .13)) + cinemaGold(.62 + .3 * sin(along * .02 + t * 3.)) * rim * .8;
        c += float3(1., .72, .34) * bulbs * back * 1.25;
        c *= on;
        c += float3(1., .60, .24) * (.16 * exp(-max(edge - 48., 0.) / 120.) * on * (.8 + .2 * sin(t * 14.)) + head * exp(-edge / 60.) * .9);
        return float4(c, max(back, saturate(rim)) * on * .96);
    }
    // The film stops in front of the lamp, and burns from the edges.
    float4 cinemaAlert(Corner in, constant World &u) {
        float t = u.time.x; float2 size = u.frame.zw, l = in.at * size; float f = cinemaFrame(t);
        float2 jerk = (float2(hash1(f * .3), hash1(f * .7)) - .5) * float2(8., 26.) * exp(-t * 3.);
        float2 g = l + u.frame.xy * .7 + jerk, e = min(l, size - l) / size.y;
        float corner = length(max(.30 - e, 0.)) / .42, edge = max(max(.12 - e.x, .12 - e.y), 0.) / .12;
        float want = smoothstep(.0, .95, t) * (1 - smoothstep(2.2, 3.3, t));
        float lump = fbm2(g / 210. + float2(0, t * .05)), fine = noise2(turn(.5) * g / 13.) * .34 + noise2(turn(1.1) * g / 29.) * .40 + noise2(turn(2.) * g / 6.1) * .26;
        float b = (corner * .62 + edge * .40) * (.72 + .8 * lump) + (fine - .5) * .10 - (1.12 - .80 * want);
        float hole = smoothstep(.0, .012, b), rim = exp(-abs(b) * 58.), melt = smoothstep(-.20, .0, b) * (1 - hole);
        // Bubbles in the part that is about to go.
        float2 cell = g / 34., id = floor(cell); float2 at = hash22(id) * .6 + .2; float br = length(fract(cell) - at), bz = .10 + .28 * hash2(id + 4.) * smoothstep(-.2, 0., b);
        float bubble = smoothstep(.05, .0, abs(br - bz)) * melt;
        float ember = pow(noise2(turn(.7) * g / 4.3 + float2(0, t * 2.)) * .5 + noise2(turn(1.9) * g / 7.7) * .5, 3.) * 1.6 * exp(-b * 13.) * hole;
        float flick = .82 + .3 * hash1(f * .9);
        float3 c = float3(.016, .008, .005) * hole + (float3(1., .33, .05) * rim * 1.5 + float3(1., .82, .45) * exp(-abs(b) * 210.) * 1.6 + float3(1., .28, .04) * ember * 1.6) * flick * smoothstep(0., .12, want);
        c += float3(.55, .20, .03) * melt * (.35 + .4 * fine) + float3(1., .62, .2) * bubble * .30;
        // One white picture, and red light along the edges.
        c += float3(1., .55, .32) * .28 * exp(-t * 7.) + float3(.75, .05, .015) * .30 * want * exp(-min(e.x, e.y) * 7.) * flick;
        return float4(c, max(hole * .86, melt * .5) * smoothstep(0., .06, want));
    }
    // A beam swings to where the window lands.
    float4 cinemaPing(Corner in, constant World &u) {
        float t = u.time.x; float2 p = globalPoint(in, u), a = u.from.xy, b = u.origin.xy, half_ = max(u.from.zw, float2(120, 90));
        float2 way = b - a; float far = max(length(way), 1.), go = 1 - pow(1 - saturate(t / .30), 3.);
        float2 d = way / far, v = p - a; float x = dot(v, d), y = dot(v, float2(-d.y, d.x)), k = saturate(x / far);
        float wide = mix(8., min(half_.x, half_.y) * .92, k), tip = far * go;
        float ray = .35 + .9 * noise2(float2(y / wide * 7. + 3., cinemaFrame(t) * .11)) * noise2(float2(y / wide * 19., 2.));
        float beam = smoothstep(1., .80, abs(y) / wide) * step(0., x) * smoothstep(tip + 40., tip - 60., x) * ray * mix(1., .30, k) * exp(-max(t - .22, 0.) * 4.5);
        float box = toBox(p - b, half_, 12.), land = max(t - .24, 0.);
        float flick = .8 + .3 * hash1(cinemaFrame(t) * .7), on = step(.24, t);
        float line = smoothstep(2.2, .6, abs(box - 2.)) * exp(-land * 2.6) + exp(-abs(box) / 11.) * exp(-land * 4.) * .55 + exp(-max(box, 0.) / 120.) * step(0., box) * exp(-land * 5.) * .40;
        float inside = step(box, 0.) * exp(-land * 8.) * .42 * (.8 + .4 * hash2(floor(p / 1.5) + cinemaFrame(t)));
        float3 c = float3(1., .86, .62) * (beam * .85 + (line + inside) * on * flick);
        return float4(c * smoothstep(1.6, 1.2, t), 0);
    }
    // The house lights come up.
    float4 cinemaLights(Corner in, constant World &u) {
        float t = u.time.x; float2 l = in.at * u.frame.zw, p = globalPoint(in, u); float down = u.frame.w - l.y;
        float on = smoothstep(0., .9, t) * smoothstep(2.9, 1.3, t);
        float x = (fract(p.x / 480.) - .5) * 480., cone = exp(-abs(x) / (30. + down * .42)) * exp(-down / 330.);
        float lamp = exp(-length(float2(x, down)) / 26.);
        return float4(float3(1., .66, .32) * (cone * .42 + lamp * 1.1 + .05 * exp(-down / 700.)) * on, 0);
    }

    float4 cinemaCut(Corner in, constant World &u) {
        float2 q = centered(in, u); float r = length(q) / 1.05, t = u.time.x / .28;
        float open = 1 - t * t * (3 - 2 * min(t, 1.));
        float d = r - open;
        return float4(float3(1., .8, .5) * exp(-abs(d) * 60.) * .35 * saturate(1 - t), t >= 1 ? 1. : smoothstep(-.012, .012, d));
    }

    float3 cinemaScene(float2 p, float2 pixel, constant World &u, texture2d<float> words) {
        // Offset by a minute, only so that the pictures of a check begin inside.
        float T = u.time.z + 60., f = fmod(T, 150.);
        float dip = smoothstep(0., 2.2, f) * smoothstep(90., 88., f) + smoothstep(90., 92.5, f) * smoothstep(150., 148., f);
        float3 c = f < 90. ? cinemaHallScene(p, pixel, u, T) : cinemaStreetScene(p, pixel, u, T, words);
        c *= dip;
        // Of film: grain that is weak in the shadows, and soft corners.
        float g = hash2(floor(pixel) + cinemaFrame(T) * 5.7) - .5, l = dot(c, float3(.3, .6, .1));
        return max(c * (1 + g * .16) + g * .010 * sqrt(l + .001), 0.);
    }
    float4 cinemaAway(Corner in, constant World &u, texture2d<float> words) {
        float t = u.time.x; float2 p = globalPoint(in, u);
        // The curtains close over the desktop, wait, and open on the hall.
        float ot = t < 2.1 ? 2.75 * (1 - t / 2.0) : (t - 2.7) * .85;
        if (ot > 2.95) return float4(cinemaScene(p, in.position.xy, u, words), 1);
        float cover; float4 r = cinemaPair(p, u, ot, smoothstep(3.2, 1.6, t) * .9 + .12, float3(0), cover);
        if (t < 2.4) return r;
        return cover > .999 ? r : over(r, float4(cinemaScene(p, in.position.xy, u, words), 1));
    }
    float4 cinemaWake(Corner in, constant World &u, texture2d<float> words) {
        float t = u.time.x, ot = t - .55; float2 p = globalPoint(in, u);
        if (ot > 2.95) return float4(0);
        float cover; float house = smoothstep(.1, 1., t);
        float3 image = float3(0);
        // The scene was only light on the cloth all the time.
        float X = abs(p.x - u.all.x - u.all.z * .5);
        if (ot < 1.4 && (ot <= 0 || X > cinemaEdge(ot, saturate((p.y - u.all.y) / u.all.w), u.all.z * .5, p.y) - 4.)) image = cinemaScene(p, in.position.xy, u, words) * smoothstep(1.4, .3, ot);
        float4 r = cinemaPair(p, u, ot, house * .8, image * (1 + .6 * smoothstep(0., .5, t)), cover);
        r.rgb = mix(image, r.rgb, smoothstep(.0, .5, t));
        if (ot > 0) {
            float e = cinemaEdge(ot, saturate((p.y - u.all.y) / u.all.w), u.all.z * .5, p.y);
            r.rgb += float3(1., .78, .46) * exp(-abs(X - e) / (18. + 110. * ot)) * exp(-ot * 1.7) * smoothstep(0., .1, ot) * 1.5;
            r *= 1 - smoothstep(2.55, 2.9, ot);
        }
        return r;
    }

    fragment float4 cinemaShow(Corner in [[stage_in]], constant World &u [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
        switch (u.kind.x) {
        case enter: return cinemaEnter(in, u);
        case cut: return cinemaCut(in, u);
        case away: return cinemaAway(in, u, t);
        case wake: return cinemaWake(in, u, t);
        case done: return cinemaDone(in, u);
        case alert: return cinemaAlert(in, u);
        case ping: return cinemaPing(in, u);
        default: return cinemaLights(in, u);
        }
    }
    fragment float4 cinemaBack(Corner in [[stage_in]], constant World &u [[buffer(0)]]) {
        float2 p = globalPoint(in, u), local = in.at * u.frame.zw; float t = u.time.z;
        // It breathes, as if a door were open somewhere.
        float sway = 9. * sin(p.x * .0011 + t * .21) * sin(t * .09) + 5. * sin(local.y * .0021 - t * .17 + p.x * .003);
        CinemaCloth v = cinemaQuiet(float2(p.x + 9000. + sway * (1 - in.at.y), local.y + 200.), 1.05);
        float pool = .35 + .65 * noise2(float2(p.x / 900. + t * .008, 2.)) * smoothstep(-.3, 1.1, in.at.y);
        float3 c = cinemaVelvet(v, normalize(float3(.4 * sin(p.x * .0011 + t * .02), .6, .8)), float3(1., .76, .60) * pool * 1.7);
        c += cinemaVelvet(v, normalize(float3(0, -.75, .6)), float3(1., .52, .2) * exp(-local.y / 210.) * .75);
        float4 val = cinemaValance(float2(p.x + 260., u.frame.w - local.y), .62, float3(1., .72, .5) * .52, sin(t * .2 + p.x * .002));
        c = over(val, float4(c, 1)).rgb;
        float2 q = in.at - .5;
        return float4(c * (1 - dot(q, q) * .9) * (1 - .8 * u.values.x), 1);
    }
    // The front of the house from near: a sign with the clock, the big board of milk glass, and the pavement below.
    fragment float4 cinemaPanel(Corner in [[stage_in]], constant World &u [[buffer(0)]], constant float4 *marks [[buffer(2)]], texture2d<float> words [[texture(0)]]) {
        float one = min(u.frame.z / 1920., u.frame.w / 1080.), t = u.time.z, px = 1. / (one * u.time.w);
        float2 p = (in.at - .5) * u.frame.zw / one + float2(960, 540);
        float dark = 1 - .72 * u.values.x;
        // How bright bulbs are at rest. Once in a while a slow ripple goes over them.
        float ripple = (p.x - 960.) / 912. - mix(-1.5, 1.5, saturate(fmod(t, 60.) / 9.));
        float calm = .46 + .16 * exp(-ripple * ripple * 14.);
        float3 c;
        float ax = abs(p.x - 960.);
        // The wall: clay with flutes, tubes, and a night above it.
        float flute = p.x * 6.2832 / 34., pier = smoothstep(.02, .0, abs(fract((p.x - 960.) / 240. + .5) - .5) - .30);
        float3 n = normalize(float3(cos(flute) * .9 * pier, 0, 1));
        float2 tile = abs(fract(float2(p.x / 34., p.y / 58.)) - .5);
        float3 clay = float3(.30, .215, .150) * (.55 + .65 * fbm2(p * float2(.012, .004))) * (.70 + .30 * smoothstep(.5, .47, max(tile.x, tile.y)));
        float rise = max(p.y - 800., 0.);
        float wash = exp(-rise / 190.) * (.30 + .70 * saturate(n.x * (.6 * sin(p.x * .013)) + n.z * .55)) * (.5 + .6 * pow(.5 + .5 * cos((p.x - 960.) / 240. * 6.2832), 2.));
        c = clay * float3(1., .56, .24) * wash * 2.3 + clay * float3(.10, .16, .28) * .55;
        // A ledge of gold leaf over the board.
        float led = (p.y - 806.) / 46.;
        if (led > 0 && led < 1) {
            float egg = pow(abs(sin(p.x * 3.1416 / 26.)), .7) * smoothstep(.12, .5, led) * smoothstep(.98, .8, led), bead = smoothstep(.30, .1, abs(led - .06) * 3.) * (.5 + .5 * cos(p.x * .7));
            c = cinemaGold(.12 + .62 * egg * (.55 + .45 * smoothstep(.9, .2, led)) + .3 * bead) * (.55 + .3 * sin(p.x * .021)) * .8;
        }
        c *= 1 - .5 * smoothstep(12., 0., abs(p.y - 860.));
        float tube = min(abs(ax - 520.), abs(ax - 880.)), buzz = .95 + .05 * hash1(floor(t * 20.) * .13);
        if (p.y > 800.) c += float3(.07, .85, .70) * (smoothstep(3.5 + px, 1.5, tube) * 1.0 + .16 * exp(-tube / 16.)) * buzz;
        // Rain in front of the wall, only a little.
        for (int i = 0; i < 2; i++) {
            float2 z = float2(p.x + p.y * .06, p.y) / (float2(9., 260.) * (1. + float(i) * .8)); float col = floor(z.x), fall = z.y + t * (1.3 + .5 * hash1(col * .31)) + hash1(col * .77) * 40.;
            c += float3(.9, .75, .55) * .05 * step(.86, hash2(float2(col, floor(fall)))) * smoothstep(.5, .1, abs(fract(z.x) - .5)) * smoothstep(0., .1, fract(fall)) * smoothstep(.5, .1, fract(fall));
        }

        // Below: the doors of the lobby and wet stone.
        if (p.y < 215.) {
            float floor_ = 62.; bool wet = p.y < floor_; float2 q = p;
            if (wet) { q.y = floor_ + (floor_ - p.y) * 1.25; q.x += 7. * (noise2(float2(p.x * .03, p.y * .22 + t * .25)) - .5) * (1 + (floor_ - p.y) * .06); }
            float2 d = float2((fract(q.x / 160.) - .5) * 160., q.y);
            float frame = max(smoothstep(66., 69., abs(d.x)), smoothstep(floor_ + 14., floor_ + 11., q.y));
            float3 lobby = float3(1., .56, .23) * (.30 + .60 * smoothstep(floor_, 215., q.y)) * (.75 + .5 * noise2(float2(q.x * .012, q.y * .02 + 4.)));
            lobby += float3(1., .70, .38) * .30 * exp(-length((float2(fract(q.x / 320. + .25) - .5, 0) * 320. + float2(0, q.y - 196.)) * float2(1, 1.6)) / 24.);
            float handle = smoothstep(2.5, 1.2, abs(abs(d.x) - 9.)) * step(abs(q.y - 125.), 22.);
            float3 below = mix(lobby, cinemaGold(.22 + .3 * smoothstep(80., 66., abs(d.x))) * .6, saturate(frame + handle));
            c = wet ? below * mix(.75, .32, saturate((floor_ - p.y) / 62.)) + float3(.02, .016, .016) : below;
            c *= 1 - .75 * smoothstep(8., 0., abs(p.y - floor_));
            c *= smoothstep(1500., 700., ax) * .85 + .15;
        }

        // The sign with the clock, in steps like a crown.
        float2 z = p - float2(960, 916.);
        float crown = min(min(toBox(z, float2(420, 92), 14.), toBox(z - float2(0, 8), float2(360, 118), 14.)), toBox(z - float2(0, 14), float2(300, 140), 14.));
        c *= 1 - .6 * exp(-max(crown, 0.) / 34.) * step(0., crown);
        if (crown < 0) {
            float3 enamel = float3(.105, .010, .016) * (.75 + .5 * noise2(p * .01)) * (1 + .8 * exp(-(z.y + 92.) / 60.));
            float rays = smoothstep(-.15, .15, sin(atan2(z.x, z.y + 170.) * 40.));
            c = enamel * (.72 + .28 * rays) + float3(.30, .05, .03) * .25 * exp(-length(z) / 260.);
            c = mix(c, cinemaGold(.30 + .35 * smoothstep(-8., -1., crown) + .15 * sin(p.x * .01)) * .75, smoothstep(-9., -8., crown));
            c += float3(1., .15, .10) * (smoothstep(2.6 + px, 1.0, abs(crown + 20.)) * 1.05 + .12 * exp(-abs(crown + 20.) / 9.));
        }
        // The board: a deep box with a border of bulbs.
        float2 b = p - float2(960, 508.); float box = toBox(b, float2(912, 296), 10.);
        c *= 1 - .7 * exp(-max(box, 0.) / 26.) * step(0., box);
        if (box < 0) {
            float2 z2 = abs(b) - float2(912, 296); float edge = -max(z2.x, z2.y);
            c = float3(.135, .014, .018) * (.8 + .4 * sin(edge * .16)) ;
            bool side = z2.x > z2.y; float len = side ? 550. : 1782., pitch = len / round(len / 30.4);
            float2 row = float2(((side ? b.y : b.x) + len * .5) / pitch + 200.5, (edge - 21.) / pitch);
            float soft_ = px / pitch * 2., near = length(float2(fract(row.x) - .5, row.y));
            // They run when it begins and when there is news. Else they only glow.
            float chase = cinemaBulbs(row, t * 1.6 * (side ? (b.x > 0 ? 1. : -1.) : (b.y > 0 ? -1. : 1.)), soft_) * .85;
            float bulb = mix((smoothstep(.30 + soft_, .22, near) * 1.6 + .30 * exp(-near * 3.6)) * calm, chase, u.values.y);
            // The one in the corner belongs to both rows, so it stays lit.
            float2 corner = (z2 + 21.) / pitch;
            if (length(corner) < .5) bulb = smoothstep(.30 + px / pitch * 2., .22, length(corner)) * 1.6 * calm + .30 * calm * exp(-length(corner) * 3.6);
            c += float3(1., .68, .32) * bulb * .78 * dark;
            c = mix(c, cinemaGold(.55 + .2 * sin((b.x + b.y) * .02)) * .6, smoothstep(3.4, 2.2, edge) + smoothstep(2.2, 1., abs(edge - 41.)));
            if (edge > 42.) {
                // Milk glass with tubes behind it, rails for the letters, and years of dust in the corners.
                float2 l = b + float2(870, 254);
                bool right = p.x > 1262.; float seam = abs(p.x - 1262.);
                float panes = smoothstep(1.6, .4, abs(fract((l.x) / 194. + .0) - .5) * 194. - 96.2);
                float back = .80 + .055 * sin(l.y / 42.3 * 6.2832) + .06 * noise2(l * float2(.004, .01)) + .03 * noise2(l * .06);
                back *= .74 + .26 * smoothstep(0., 90., edge - 42.);
                float3 glass = float3(.93, .805, .585) * back * (.93 + .07 * panes);
                float rail = fract(l.y / 42.3);
                glass *= 1 - .10 * smoothstep(.055, .02, abs(rail - .5)) + .05 * smoothstep(.05, .01, abs(rail - .56));
                glass = mix(glass, float3(.16, .03, .025), smoothstep(6., 4.6, seam)); glass = mix(glass, cinemaGold(.7) * .7, smoothstep(2., .8, seam));
                glass *= .64 * mix(.42, 1., dark);
                // Letters stand a little in front of it.
                float4 w = sheet(words, in.at); float shadow = sheet(words, in.at + float2(-1.6, 2.0) * one / u.frame.zw).a;
                glass *= 1 - .12 * shadow * (1 - w.a);
                c = glass * (1 - w.a) + w.rgb * (.28 + .16 * dark);
                // Rows of small lamps for how far something is.
                for (int i = 0; i < u.count.y; i++) {
                    float4 m = marks[i]; float2 k = p - m.xy;
                    if (k.x < -14. || k.x > m.z + 14. || abs(k.y) > 15.) continue;
                    float slot = toBox(k - float2(m.z * .5, 0), float2(m.z * .5 + 9., 10.5), 10.);
                    float many = round(m.z / 17.), x = k.x / m.z * many, id = floor(clamp(x, 0., many - 1.));
                    float r_ = length(float2(x - id - .5, k.y / (m.z / many)));
                    float lit = saturate(m.w * many - id);
                    // The next one breathes while the work goes on.
                    if (m.w < 1. && lit < 1. && id == floor(m.w * many)) lit = .25 + .35 * (.5 + .5 * sin(t * 1.6));
                    float3 lamp = float3(.16, .085, .045) * smoothstep(.40, .30, r_) + float3(1., .66, .26) * lit * (smoothstep(.40, .24, r_) * 1.25 + .28 * exp(-r_ * 3.));
                    c = mix(c, float3(.070, .020, .016) + lamp, smoothstep(.8, -.8, slot));
                }
            }
        }
        // Its underside, seen a little from below.
        if (p.y < 212. && p.y > 150.) {
            float k = (212. - p.y) / 62., deep = 1 + k * .10; float half_ = 912. / deep;
            if (ax < half_) {
                float2 g = float2((p.x - 960.) * deep / 38., 5.5 * k / (1.45 - .45 * k)); float2 f = fract(g) - .5; f.y *= .62;
                float on = (.75 + .25 * hash2(floor(g) + 3.)) * calm * 1.35;
                c = float3(.27, .17, .075) * (.50 + .5 * k) + float3(1., .70, .36) * on * (smoothstep(.27, .17, length(f)) * 1.0 + .22 * exp(-length(f) * 4.));
                c *= dark;
            }
        }
        // The words of the clock are glass tubes.
        if (crown < 0) { float4 w = sheet(words, in.at); c = c * (1 - w.a * .8) + w.rgb * 1.22 * mix(.55, 1., dark) * buzz; }
        c *= 1 - .22 * dot(in.at - .5, in.at - .5) * 2.;
        return float4(c, 1);
    }

    vertex Dust cinemaDust(uint vid [[vertex_id]], uint iid [[instance_id]], constant World &u [[buffer(0)]], constant float4 *windows [[buffer(1)]], constant float4 *marks [[buffer(2)]]) {
        float a = hash1(float(iid) * .0137), b = hash1(float(iid) * .0211 + 3.), c = hash1(float(iid) * .0173 + 7.), z = hash1(float(iid) * .0311 + 11.);
        if (u.kind.y == 1) {
            float t = u.time.z;
            float2 at = float2(fract(a + .004 * sin(t * .05 + b * 40.) + t * .0004 * (z - .5)), fract(b + t * .0011 * (.4 + z))) * u.frame.zw;
            float glint = pow(.5 + .5 * sin(t * (.2 + c * .5) + c * 90.), 6.);
            return piece(vid, at, .7 + 1.4 * z, float2(1, 0), float4(float3(1., .72, .42) * .28 * glint * (1 - .8 * u.values.x), 1), u);
        }
        float t = u.time.x;
        if (u.kind.x == enter) {
            float4 all = u.all; float2 mid = all.xy + all.zw * .5;
            float2 at = float2(all.x + a * all.z, all.y + b * all.w);
            float ot = max(t - 5.95, 0.), hit = max(t - .75, 0.);
            // Motes turn over in the beam, and the opening curtains pull them along.
            at += float2(sin(t * .7 + c * 50.), cos(t * .5 + z * 50.)) * 26. * (z + .3) + float2(0, -t * 9.);
            float side = at.x < mid.x ? -1. : 1.;
            at.x += side * ot * ot * 260. * z;
            float2 d = at - float2(mid.x, all.y + all.w + 420.);
            float ray = noise2(float2(d.x / max(-d.y, 1.) * 26., floor(t * 24.) * .05));
            float lamp = smoothstep(2.75, 2.9, t) * (.25 + ray * 1.3) * exp(-length(d) / 1900.) * 1.5 * exp(-ot * 1.1);
            float puff = exp(-hit * 1.3) * step(.75, t) * exp(-(at.y - all.y) / 700.) * .5;
            float flat_ = .3 + .7 * abs(sin(t * (2. + 5. * c) + c * 60.));
            float size = .8 + 1.5 * z * z + (z > .985 ? 7. : 0.);
            return piece(vid, at - u.frame.xy, size, float2(1, 0), float4(float3(1., .86, .62) * (lamp + puff) * flat_ * (z > .985 ? .16 : 1.1), lamp + puff), u);
        }
        if (u.kind.x == done && iid < 5000) {
            // Gold paper.
            float age = t - .35 - .9 * c; float2 at = float2(a * u.frame.z + 30. * sin(age * 3. + b * 40.), u.frame.w + 30. - age * (230. + 300. * z));
            float turn_ = sin(age * (7. + 9. * b) + c * 60.); float lit = pow(abs(turn_), 5.) * step(0., age) * smoothstep(3.4, 2.4, t);
            return piece(vid, at, float2(2.8, 1.4 + .8 * abs(turn_)), float2(cos(age * 4. + a * 50.), sin(age * 4. + a * 50.)), float4(float3(1., .74, .32) * (lit * 1.3 + .10), age > 0 && t < 3.4 ? 1. : 0.), u);
        }
        if (u.kind.x == alert && iid < 5000) {
            // Sparks from the burning edge.
            float age = fract(t * .8 + c) * 1.25; bool left = a < .5; float2 at = float2(left ? a * .22 : 1 - (1 - a) * .22, b < .5 ? b * .3 : 1 - (1 - b) * .3) * u.frame.zw;
            at += float2(40. * sin(age * 5. + z * 30.) + (left ? 60. : -60.) * age, age * (120. + 160. * z));
            float lit = exp(-age * 3.) * smoothstep(.3, .8, t) * smoothstep(3.1, 2.1, t);
            return piece(vid, at, float2(1. + 2.2 * z * z, .8 + .5 * z), float2(.3 * sin(age * 9.), 1), float4(float3(1., .42, .09) * lit * 1.5, lit), u);
        }
        if (u.kind.x == ping && iid < 3000) {
            float2 mid = u.origin.xy, half_ = max(u.from.zw, float2(120, 90)); float age = max(t - .24, 0.);
            bool flat_ = a < .6; float k = fract(a * 7.) * 2 - 1, sgn = b < .5 ? -1. : 1.;
            float2 at = flat_ ? float2(k * half_.x, sgn * half_.y) : float2(sgn * half_.x, k * half_.y), out = flat_ ? float2(k * .5, sgn) : float2(sgn, k * .5);
            at += out * (1 - exp(-age * 5.)) * 150. * z * z + float2(sin(age * 4. + c * 30.) * 9., -30. * age);
            float lit = exp(-age * 3.6) * step(.24, t) * (.3 + .7 * c);
            return piece(vid, mid + at - u.frame.xy, .8 + 1.6 * z, float2(1, 0), float4(float3(1., .84, .58) * lit, lit * step(t, 1.4)), u);
        }
        return piece(vid, float2(0), 1, float2(1, 0), float4(0), u);
    }
    """

    // MARK: Sounds

    /// Pipes of an organ, all with the same slow shake.
    nonisolated private static func cinemaOrgan(_ notes: [(frequency: Double, gain: Double)], _ t: Double) -> Double {
        let shake = 1 + 0.0032 * sin(2 * .pi * 5.9 * t), breath = 1 + 0.10 * sin(2 * .pi * 5.9 * t + 0.7)
        return notes.reduce(0) { sum, note in
            let p = 2 * .pi * note.frequency * (t + 0.0032 / (2 * .pi * 5.9) * (1 - cos(2 * .pi * 5.9 * t)))
            return sum + note.gain * (sin(p) + 0.34 * sin(2 * p + 0.4) + 0.15 * sin(3 * p) + 0.07 * sin(4 * p + 1)) * breath * shake
        }
    }
    /// A gate that pulls the film on, 24 times a second: a click, the claw, and the loop that slaps.
    nonisolated private struct CinemaProjector {
        private var noise = Tone.Noise(77), click = Tone.Filter(), slap = Tone.Filter(), motor = Tone.Voice(), hum = Tone.Voice()
        mutating func next(_ t: Double, speed: Double) -> Double {
            let beat = (t * 24 * speed), f = beat - beat.rounded(.down), n = noise.next(), odd = Int(beat) % 4 == 0 ? 1.25 : 1.0
            _ = click.next(n * (exp(-f * 26) + 0.55 * exp(-abs(f - 0.42) * 40)) * odd, 2300, ring: 0.62)
            let low = slap.next(n * exp(-f * 13), 420, ring: 0.45)
            return click.middle * 0.50 + low * 0.55 + motor.next(96 * speed) * 0.030 + hum.next(192 * speed) * 0.018 + n * 0.012
        }
    }
    /// Heavy cloth that moves, and the hooks that run along the rail above it.
    nonisolated private struct CinemaCurtain {
        private var noise = Tone.Noise(31), low = Tone.Filter(), high = Tone.Filter(), hook = Tone.Filter(), clock = 0.0, last = -1.0, ring = 0.0
        mutating func next(_ speed: Double) -> Double {
            let n = noise.next(), s = min(max(speed, 0), 1)
            _ = low.next(n, 170 + 380 * s, ring: 0.25)
            _ = high.next(n, 1100 + 1500 * s, ring: 0.1)
            clock += s * 46 / Tone.rate
            if clock.rounded(.down) != last { last = clock.rounded(.down); ring = 0.5 + 0.5 * abs(sin(last * 12.9)) }
            ring *= 0.9975
            _ = hook.next(n * ring, 3300 + 500 * sin(last * 3.7), ring: 0.8)
            return (low.middle * 0.95 + high.middle * 0.20) * s + hook.middle * 0.13 * s
        }
    }
    nonisolated private static func cinemaThud(_ t: Double, _ frequency: Double, _ down: Double) -> Double {
        t < 0 ? 0 : sin(2 * .pi * (frequency * t + frequency * 0.045 * (1 - exp(-t * 26)))) * exp(-t / down) * min(1, t / 0.003)
    }
    nonisolated private static func cinemaRise(_ from: Double, _ to: Double, _ x: Double) -> Double { let v = min(max((x - from) / (to - from), 0), 1); return v * v * (3 - 2 * v) }

    private static let cinemaSounds: [String: @Sendable () -> [Float]] = [
        "enter": {
            var film = CinemaProjector(), cloth = CinemaCurtain(), noise = Tone.Noise(5), air = Tone.Noise(9)
            var throats = (0..<7).map { _ in Tone.Filter() }, boom = Tone.Filter(), dust = Tone.Filter()
            let chord: [(frequency: Double, gain: Double)] = [(36.71, 0.30), (73.42, 0.26), (110, 0.17), (146.83, 0.15), (185, 0.13), (246.94, 0.085), (329.63, 0.075), (440, 0.035)]
            return Tone.room(Tone.make(8.7, fade: 0.5) { t in
                // The cloth falls and lands.
                var x = cloth.next(t < 0.72 ? pow(t / 0.72, 1.4) : t < 1.2 ? 0.5 * exp(-(t - 0.72) * 6) : t > 5.95 ? cinemaRise(5.95, 6.6, t) * (1 - cinemaRise(7.4, 8.5, t)) : 0) * 0.95
                x += cinemaThud(t - 0.72, 44, 0.32) * 0.75 + dust.next(air.next() * Tone.pluck(t - 0.72, down: 0.16), 240) * 0.9
                // People talk, and stop as the lights go.
                let crowd = cinemaRise(0.3, 1.1, t) * (1 - 0.35 * cinemaRise(1.6, 1.9, t) - 0.35 * cinemaRise(2.0, 2.3, t) - 0.30 * cinemaRise(2.4, 2.9, t))
                if crowd > 0.001 {
                    let n = noise.next()
                    var talk = 0.0
                    for k in throats.indices {
                        let d = Double(k), word = max(0, sin(t * (7.1 + d * 1.37) + d * 2.1) * 0.6 + sin(t * (3.3 + d * 0.71) + d) * 0.5)
                        _ = throats[k].next(n, 260 + d * 118 + 90 * sin(t * (5 + d) + d * 3), ring: 0.80)
                        talk += throats[k].middle * word
                    }
                    x += talk * crowd * 0.085
                }
                // Each step of the lights is a big switch.
                for at in [1.6, 2.0, 2.4] where t > at { x += cinemaThud(t - at, 92, 0.055) * 0.42 + air.next() * exp(-(t - at) * 190) * 0.28 }
                // The projector runs up to speed.
                if t > 2.7 {
                    let on = cinemaRise(2.7, 3.0, t) * (1 - cinemaRise(6.8, 8.4, t))
                    x += film.next(t - 2.7, speed: 1) * on * 0.62 + cinemaThud(t - 2.75, 120, 0.06) * 0.4
                }
                // Three, two, one: a felt hammer on a low string.
                for (index, at) in [3.5, 4.25, 5.0].enumerated() where t > at {
                    let s = t - at, f = [73.42, 82.41, 98][index]
                    x += (Tone.sine(f, s) + 0.5 * Tone.sine(f * 2.003, s) * exp(-s * 3) + 0.25 * Tone.sine(f * 3.01, s) * exp(-s * 7)) * Tone.pluck(s, up: 0.004, down: 0.42) * 0.42 + cinemaThud(s, 52, 0.12) * 0.40
                }
                // White light, and the organ that comes up with the curtains.
                x += boom.next(air.next() * (t > 5.72 ? exp(-(t - 5.72) * 3.2) : 0.35 * pow(cinemaRise(5.1, 5.72, t), 3)), 330) * 0.85 + cinemaThud(t - 5.72, 38, 0.75) * 0.62
                x += cinemaOrgan(chord, t) * cinemaRise(5.75, 7.3, t) * (1 - 0.92 * cinemaRise(7.6, 8.7, t)) * 0.50
                return x * 0.80
            }, size: 2.2, wet: 0.30)
        },
        "wake": {
            var cloth = CinemaCurtain()
            let chord: [(frequency: Double, gain: Double)] = [(73.42, 0.26), (146.83, 0.20), (185, 0.15), (220, 0.13), (329.63, 0.09)]
            return Tone.room(Tone.make(3.0, fade: 0.5) { t in
                cinemaThud(t, 70, 0.10) * 0.34 + cloth.next(cinemaRise(0.4, 1.0, t) * (1 - cinemaRise(2.0, 2.9, t))) * 0.95 + cinemaOrgan(chord, t) * cinemaRise(0.0, 1.3, t) * (1 - cinemaRise(1.7, 3.0, t)) * 0.52
            }, size: 2, wet: 0.32)
        },
        "away": {
            var cloth = CinemaCurtain(), film = CinemaProjector()
            return Tone.room(Tone.make(6.5, fade: 1.6) { t in
                cloth.next(cinemaRise(0, 0.4, t) * (1 - cinemaRise(1.4, 2.0, t)) + 0.7 * cinemaRise(2.7, 3.4, t) * (1 - cinemaRise(4.4, 5.6, t))) * 0.8 + cinemaThud(t - 1.95, 46, 0.25) * 0.5
                    + film.next(t, speed: 1) * cinemaRise(2.2, 3.4, t) * (1 - cinemaRise(4.4, 6.5, t)) * 0.30
            }, size: 2.4, wet: 0.4)
        },
        // A small sweet run up on bells and pipes.
        "done": {
            let steps: [(at: Double, frequency: Double)] = [(0, 293.66), (0.10, 369.99), (0.20, 440), (0.32, 587.33), (0.32, 739.99)]
            return Tone.room(Tone.make(1.9, fade: 0.4) { t in
                steps.reduce(0) { sum, step in
                    let s = t - step.at
                    guard s > 0 else { return sum }
                    return sum + (Tone.sine(step.frequency, s) * 0.7 + Tone.sine(step.frequency * 2, s) * 0.18 * exp(-s * 5) + Tone.sine(step.frequency * 2.76, s) * 0.13 * exp(-s * 12)) * Tone.pluck(s, up: 0.006, down: 0.50) * 0.23
                } + cinemaOrgan([(146.83, 0.10), (220, 0.07)], t) * cinemaRise(0, 0.1, t) * exp(-t * 2.4)
            }, size: 1.7, wet: 0.38)
        },
        // The film jams, the motor sinks, and it burns.
        "alert": {
            var film = CinemaProjector(), noise = Tone.Noise(13), fire = Tone.Filter(), low = Tone.Voice(), other = Tone.Voice(), spark = 0.0
            return Tone.room(Tone.make(2.6, fade: 0.5) { t in
                let speed = t < 0.12 ? 1 : max(0.12, exp(-(t - 0.12) * 1.5)), n = noise.next()
                if n > 0.9985 { spark = 1 }
                spark *= 0.992
                let fall = 98 * (0.55 + 0.45 * speed)
                return film.next(t, speed: speed) * 0.62 * exp(-t * 1.0) + cinemaThud(t - 0.1, 58, 0.35) * 0.62 + cinemaThud(t - 0.1, 131, 0.07) * 0.4
                    + (low.next(fall) + 0.8 * other.next(fall * 1.0595)) * 0.17 * exp(-t * 1.3) + (fire.next(n, 700) * 0.16 + noise.next() * spark * 0.16) * cinemaRise(0.1, 0.7, t) * (1 - cinemaRise(1.6, 2.6, t))
            }, size: 1.4, wet: 0.28)
        },
        // Two frames go through the gate, and the picture lands.
        "ping": {
            var film = CinemaProjector(), noise = Tone.Noise(21), air = Tone.Filter()
            return Tone.room(Tone.make(0.75, fade: 0.2) { t in
                film.next(t, speed: 1.6) * exp(-t * 11) * 0.8 + air.next(noise.next() * exp(-pow((t - 0.14) / 0.09, 2)), 900) * 0.30 + cinemaThud(t - 0.24, 78, 0.13) * 0.55 + Tone.sine(293.66, t) * Tone.pluck(t - 0.24, down: 0.16) * 0.13
            }, size: 0.8, wet: 0.24)
        },
        "on": {
            var film = CinemaProjector()
            return Tone.room(Tone.make(0.9, fade: 0.35) { t in cinemaThud(t, 110, 0.05) * 0.5 + film.next(t, speed: min(1, 0.4 + t * 1.6)) * 0.55 * min(1, t * 6 + 0.3) }, size: 0.8, wet: 0.25)
        },
        "lock": {
            let chord: [(frequency: Double, gain: Double)] = [(73.42, 0.3), (110, 0.2), (146.83, 0.13)]
            return Tone.room(Tone.make(1.3, fade: 0.3) { t in cinemaThud(t, 92, 0.06) * 0.55 + cinemaThud(t - 0.02, 46, 0.3) * 0.6 + cinemaOrgan(chord, t) * exp(-t * 3.4) * 0.35 }, size: 1.6, wet: 0.36)
        },
        // The lights go down for a film, and come up after it.
        "curtain": {
            var cloth = CinemaCurtain()
            return Tone.room(Tone.make(3.2, fade: 0.8) { t in cinemaThud(t, 88, 0.05) * 0.22 + cloth.next(0.75 * cinemaRise(0, 0.9, t) * (1 - cinemaRise(1.7, 3.2, t))) * 0.60 }, size: 1.8, wet: 0.35)
        },
        "lights": {
            let chord: [(frequency: Double, gain: Double)] = [(146.83, 0.2), (220, 0.15), (293.66, 0.1)]
            return Tone.room(Tone.make(1.9, fade: 0.6) { t in cinemaThud(t, 96, 0.05) * 0.4 + cinemaThud(t - 0.22, 90, 0.05) * 0.3 + cinemaOrgan(chord, t) * cinemaRise(0, 0.7, t) * (1 - cinemaRise(0.8, 1.9, t)) * 0.30 }, size: 1.5, wet: 0.32)
        },
    ]
}

/// Decides when the lights go down. No clock and no screen in here, so that it can be checked.
struct CinemaUsher: Equatable {
    enum Change: Equatable { case down(Int), up }
    /// The screen with the film, while the others are dark.
    private(set) var screen: Int?
    /// Asked for by the user, and not by a film.
    private(set) var isByHand = false
    /// The user wanted light during this film.
    private(set) var isRefused = false
    private var film: (screen: Int, since: Double)?, quietSince: Double?, sawFilm = false
    static let pause = 5.0

    static func == (a: Self, b: Self) -> Bool { a.screen == b.screen && a.isByHand == b.isByHand && a.isRefused == b.isRefused }

    /// What was found just now: the screen a film runs on, or nil.
    mutating func see(_ found: Int?, at now: Double) -> Change? {
        if let found {
            quietSince = nil
            sawFilm = true
            if film?.screen != found { film = (found, now) }
            guard !isRefused, let film, now - film.since >= Self.pause, !isByHand, screen != found else { return nil }
            screen = found
            return .down(found)
        }
        // A film that is not seen for one look has not ended.
        let since = quietSince ?? now
        quietSince = since
        guard now - since >= Self.pause else { return nil }
        film = nil
        isRefused = false
        // Lights put down by hand stay so until a film has come and gone.
        guard screen != nil, !isByHand || sawFilm else { return nil }
        (screen, isByHand, sawFilm) = (nil, false, false)
        return .up
    }
    mutating func putDown(_ on: Int) -> Change {
        (screen, isByHand, isRefused, sawFilm) = (on, true, false, film != nil)
        return .down(on)
    }
    mutating func putUp() -> Change {
        (screen, isByHand, isRefused) = (nil, false, film != nil)
        return .up
    }
}

/// Finds the screen a film runs on, without asking for any permission.
enum CinemaFinder {
    struct Window { let owner: pid_t, name: String, frame: CGRect }

    /// Programs that keep the screens awake, such as players and browsers while they play.
    static func awake() -> Set<pid_t> {
        var list: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&list) == kIOReturnSuccess, let all = list?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let mine = ProcessInfo.processInfo.processIdentifier, kinds = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]
        var found: Set<pid_t> = []
        for (process, held) in all where process.int32Value != mine {
            for one in held where kinds.contains(one["AssertType"] as? String ?? "") && (one["AssertLevel"] as? Int ?? 255) != 0 {
                // Some let a helper hold it for them.
                found.insert((one["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value ?? process.int32Value)
            }
        }
        return found.subtracting([mine])
    }
    /// Who hears the microphone. A call is not a film.
    static func listeners() -> Set<pid_t> {
        guard #available(macOS 14.4, *) else { return [] }
        func read<T: FixedWidthInteger>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ empty: T) -> [T] {
            var address = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
            var values = [T](repeating: empty, count: Int(size) / MemoryLayout<T>.stride)
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values) == noErr ? values : []
        }
        let all: [AudioObjectID] = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, 0)
        return Set(all.compactMap { one -> pid_t? in
            let isOn: [UInt32] = read(one, kAudioProcessPropertyIsRunningInput, 0)
            guard isOn.first == 1 else { return nil }
            return (read(one, kAudioProcessPropertyPID, 0) as [pid_t]).first
        })
    }
    /// The outermost app that a program is part of, so that a helper and its app are the same.
    static func home(_ process: pid_t) -> String {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(process, &path, UInt32(path.count)) > 0 else { return "" }
        let whole = String(cString: path)
        return whole.range(of: ".app/").map { String(whole[..<$0.lowerBound]) } ?? whole
    }
    static func windows() -> [Window] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { one in
            guard let owner = one[kCGWindowOwnerPID as String] as? pid_t, owner != ProcessInfo.processInfo.processIdentifier,
                  let layer = one[kCGWindowLayer as String] as? Int, (0..<20).contains(layer), one[kCGWindowAlpha as String] as? Double ?? 1 > 0.1,
                  let bounds = one[kCGWindowBounds as String], let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary), frame.width >= 320, frame.height >= 180 else { return nil }
            return Window(owner: owner, name: one[kCGWindowOwnerName as String] as? String ?? "", frame: frame)
        }
    }
    /// `screens` as the windows count them, from the upper left. `looked` decides if there are several films.
    static func screen(_ screens: [CGRect], looked: Int?) -> Int? {
        let awake = awake()
        guard !awake.isEmpty else { return nil }
        let windows = windows(), listeners = listeners()
        let calls = Set(listeners.map(home)), names = Dictionary(awake.map { ($0, name($0)) }, uniquingKeysWith: { a, _ in a })
        let films = awake.compactMap { film -> Window? in
            let place = home(film), title = names[film] ?? ""
            guard !calls.contains(place) else { return nil }
            // Its own windows, those of its app, or of the app whose name its own begins with.
            let own = windows.filter { window in
                window.owner == film || (place.isEmpty ? false : home(window.owner) == place) || (window.name.count > 2 && title.hasPrefix(window.name + " "))
            }
            guard !own.contains(where: { calls.contains(home($0.owner)) }) else { return nil }
            return own.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        }
        return choose(films.map(\.frame), screens, looked: looked)
    }
    private static func name(_ process: pid_t) -> String {
        NSRunningApplication(processIdentifier: process)?.localizedName ?? ""
    }
    static func choose(_ films: [CGRect], _ screens: [CGRect], looked: Int?) -> Int? {
        func size(_ one: CGRect) -> CGFloat { one.isNull ? 0 : one.width * one.height }
        let places = films.sorted { size($0) > size($1) }.compactMap { film in
            screens.indices.max { size(screens[$0].intersection(film)) < size(screens[$1].intersection(film)) }.flatMap { size(screens[$0].intersection(film)) > 0 ? $0 : nil }
        }
        return looked.flatMap { places.contains($0) ? $0 : nil } ?? places.first
    }
}

/// Makes all screens dark but the one with the film.
@MainActor final class CinemaPower: Power {
    private let queue = DispatchQueue(label: "look.cinema", qos: .utility)
    private var usher = CinemaUsher(), timer: Timer?, turn = 0, isLooking = false
    private var isAutomatic: Bool {
        get { UserDefaults.standard.object(forKey: "cinemaAutomatic") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "cinemaAutomatic") }
    }
    private var held: [Agents.Session] = [], count = 0
    private var fade = (from: 0.0, to: 0.0, began: 0.0, long: 1.0), lively = 0.0
    fileprivate var example: Board.Content?
    static let dark = 0.92

    override func start() {
        stop()
        turn += 1
        count = host.screens.count
        lively = CACurrentMediaTime()
        // Pictures in a check start it too, but nothing may come of what really runs.
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.find() } }
        timer?.tolerance = 0.5
        find()
    }
    override func stop() {
        turn += 1
        timer?.invalidate()
        (timer, isLooking) = (nil, false)
        if usher.screen != nil { host.shade([], over: 0.3) }
        usher = CinemaUsher()
        fade = (0, 0, 0, 1)
        held = []
    }
    private func find() {
        guard isAutomatic, !isLooking else { return }
        isLooking = true
        let high = host.screens.first?.frame.maxY ?? 0, looked = host.looked, mine = turn
        // Windows count from the upper left end of the first screen.
        let screens = host.screens.map { CGRect(x: $0.frame.minX, y: high - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
        queue.async { [weak self] in
            let found = CinemaFinder.screen(screens, looked: looked)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.turn == mine else { return }
                self.isLooking = false
                // What this found belongs to the screens as they were.
                guard self.isAutomatic, self.host.screens.count == screens.count else { return }
                self.follow(self.usher.see(found, at: CACurrentMediaTime()))
            } }
        }
    }
    private func follow(_ change: CinemaUsher.Change?) {
        switch change {
        case .down(let screen):
            shade(screen, over: 3)
            host.sound("curtain", volume: 0.30)
            move(to: 1, over: 3)
            host.refresh()
        case .up:
            host.shade([], over: 2)
            host.sound("lights", volume: 0.30)
            move(to: 0, over: 2)
            tellHeld()
            host.refresh()
        case nil: break
        }
    }
    private func shade(_ screen: Int, over seconds: Double) { host.shade(host.screens.indices.map { $0 == screen ? 0 : Self.dark }, over: seconds) }
    private func move(to: Double, over seconds: Double) { fade = (level(CACurrentMediaTime()), to, CACurrentMediaTime(), seconds) }
    private func level(_ now: Double) -> Double { fade.from + (fade.to - fade.from) * min(max((now - fade.began) / fade.long, 0), 1) }

    override func update(_ content: Board.Content) {
        guard host.screens.count != count else { return }
        // Which screen is which has changed, so it begins anew.
        count = host.screens.count
        guard usher.screen != nil else { return }
        usher = CinemaUsher()
        follow(.up)
    }
    override func back() { if let screen = usher.screen { shade(screen, over: 1) } }
    override var staysAwake: Bool { usher.screen != nil }
    override func values(at time: Double) -> (SIMD4<Float>, SIMD4<Float>) { 
        // The bulbs run for ten seconds, and then settle.
        let now = CACurrentMediaTime()
        return (SIMD4(Float(level(now)), Float(min(max((lively + 13 - now) / 3, 0), 1)), 0, 0), SIMD4())
    }

    /// Nothing disturbs a film. All of it is told once, after.
    override func news(_ sessions: [Agents.Session]) -> Bool {
        guard usher.screen != nil else {
            lively = CACurrentMediaTime()
            return false
        }
        held = held.filter { old in !sessions.contains { $0.id == old.id } } + sessions
        return true
    }
    private func tellHeld() {
        guard !held.isEmpty else { return }
        let done = held.filter { $0.state == .finished }, bad = held.filter { $0.state == .stopped }
        held = []
        func part(_ all: [Agents.Session], _ word: String) -> String? { all.isEmpty ? nil : all.count == 1 ? "\u{201c}\(all[0].title)\u{201d} \(word)" : "\(all.count) AIs \(word)" }
        let words = [part(done, "finished"), part(bad, "stopped with an error")].compactMap { $0 }.joined(separator: ", ")
        if !words.isEmpty { lively = CACurrentMediaTime(); host.tell("While the lights were down: \(words)") }
    }

    private func lightsDown() { follow(usher.putDown(host.looked ?? usher.screen ?? 0)) }
    private func lightsUp() {
        guard usher.screen != nil else { return host.tell("The house lights are on") }
        follow(usher.putUp())
        host.effect(.act, at: nil, from: nil, size: .zero)
    }
    override var commands: [Command] {
        [Command(title: "Lights Down", heard: ["lights down", "house lights down"], isOn: usher.screen != nil) { [weak self] in self?.lightsDown() },
         Command(title: "House Lights", heard: ["house lights", "house lights up"]) { [weak self] in self?.lightsUp() },
         Command(title: "Dark When a Film Runs", isOn: isAutomatic) { [weak self] in
             guard let self else { return }
             self.isAutomatic.toggle()
             if !self.isAutomatic, self.usher.screen != nil, !self.usher.isByHand { self.follow(self.usher.putUp()) }
             self.usher = self.usher.screen == nil ? CinemaUsher() : self.usher
             self.host.refresh()
         }]
    }

    override func pretend(_ what: String) {
        var content = exampleContent()
        switch what {
        case "dark": fade = (1, 1, 0, 1)
        case "calm": lively = 0
        case "none": content.sessions = []; content.events = []
        case "one": content.sessions = [content.sessions[0]]
        case "many":
            let some = content.sessions
            content.sessions = (0..<14).map { index in
                let one = some[index % some.count]
                return .init(id: "\(index)", title: one.title + (index % 4 == 1 ? " and the long words that come after it, which nobody can read from there" : ""), project: one.project, state: one.state, date: one.date, helpers: one.helpers, left: one.left, isWaiting: one.isWaiting, progress: one.progress, doing: one.doing)
            }
        case "rules": return checkRules()
        default: break
        }
        example = content
    }
    /// Prints if a rule is broken.
    private func checkRules() {
        var usher = CinemaUsher()
        func want(_ isTrue: Bool, _ what: String) { print(isTrue ? "  rule holds:" : "  RULE BROKEN:", what) }
        want(usher.see(2, at: 0) == nil && usher.see(2, at: 3) == nil && usher.see(2, at: 6) == .down(2), "dark after five seconds of film")
        want(usher.see(nil, at: 9) == nil && usher.see(2, at: 12) == nil && usher.screen == 2, "a short gap changes nothing")
        want(usher.see(1, at: 15) == nil && usher.see(1, at: 21) == .down(1), "it follows the film to another screen")
        want(usher.see(nil, at: 24) == nil && usher.see(nil, at: 30) == .up && usher.screen == nil, "bright five seconds after the film")
        want(usher.putDown(3) == .down(3) && usher.see(nil, at: 33) == nil && usher.see(nil, at: 60) == nil && usher.screen == 3, "by hand it stays dark without a film")
        want(usher.putUp() == .up && usher.see(0, at: 63) == nil && usher.see(0, at: 69) == .down(0), "after light by hand the next film counts")
        want(usher.putUp() == .up && usher.see(0, at: 72) == nil && usher.see(0, at: 90) == nil, "light by hand holds for this film")
        want(usher.see(nil, at: 93) == nil && usher.see(nil, at: 99) == nil && usher.see(0, at: 102) == nil && usher.see(0, at: 108) == .down(0), "and ends with it")
        let screens = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 100, y: 0, width: 100, height: 100)]
        want(CinemaFinder.choose([CGRect(x: 90, y: 0, width: 60, height: 60)], screens, looked: 0) == 1, "the screen with most of the window")
        want(CinemaFinder.choose([CGRect(x: 0, y: 0, width: 90, height: 90), CGRect(x: 110, y: 0, width: 50, height: 50)], screens, looked: 1) == 1, "of two films the one that is looked at")
        want(CinemaFinder.choose([], screens, looked: 1) == nil, "no window, no film")
        print("  programs that keep the screens awake:", CinemaFinder.awake().count, " that listen:", CinemaFinder.listeners().count, " windows:", CinemaFinder.windows().count)
    }
}
