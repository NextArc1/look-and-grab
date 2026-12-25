import AppKit
import CoreLocation

/// The weather where the Mac is, for Iron Man's board. The only thing in this app that uses the internet.
/// Open-Meteo gets the place to about 10 km and nothing else. Apple is asked for the name of that place. Main thread only.
final class Sky: NSObject, CLLocationManagerDelegate {
    struct State: Equatable {
        enum Trouble: Equatable { case waiting, notAllowed, noAnswer }
        var trouble: Trouble? = .waiting
        /// In degrees as the Mac is set to show them.
        var now = 0.0, feels = 0.0, high = 0.0, low = 0.0
        var words = "", symbol = "cloud"
        /// When rain or snow is likely next, within twelve hours. Nil if it is dry, or if it falls already.
        var wet: Date?
        var place = ""
        var date = Date.distantPast
    }
    private(set) var state = State()
    private let manager = CLLocationManager()
    private var spot: (latitude: Double, longitude: Double, date: Date)?
    private var isLooking = false, isAsking = false
    private var next = Date.distantPast
    private static let session: URLSession = {
        let form = URLSessionConfiguration.ephemeral
        form.timeoutIntervalForRequest = 20
        form.httpAdditionalHeaders = ["User-Agent": "weather"]
        return URLSession(configuration: form)
    }()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }
    /// Each second, while the board needs it.
    func tick() {
        // Old weather is wrong weather.
        if state.trouble == nil, Date().timeIntervalSince(state.date) > 3 * 3600 { state.trouble = .noAnswer }
        guard Date() >= next, !isLooking, !isAsking else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            next = Date().addingTimeInterval(60)
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            state = State(trouble: .notAllowed)
            next = Date().addingTimeInterval(30)
        default:
            // A MacBook travels.
            if let spot, Date().timeIntervalSince(spot.date) < 3600 { return ask(spot.latitude, spot.longitude) }
            isLooking = true
            manager.requestLocation()
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { next = .distantPast }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations all: [CLLocation]) {
        isLooking = false
        guard let one = all.last?.coordinate else { return }
        let (latitude, longitude) = (Self.rough(one.latitude), Self.rough(one.longitude))
        spot = (latitude, longitude, Date())
        CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude)) { [weak self] places, _ in
            DispatchQueue.main.async { if let name = places?.first?.locality ?? places?.first?.administrativeArea { self?.state.place = name } }
        }
        ask(latitude, longitude)
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { isLooking = false; fail() }
    /// One place after the point: about 10 km.
    static func rough(_ degrees: Double) -> Double { (degrees * 10).rounded() / 10 }

    private func fail() {
        next = Date().addingTimeInterval(120)
        if state.trouble == .waiting || state.trouble == .notAllowed { state.trouble = .noAnswer }
    }
    private func ask(_ latitude: Double, _ longitude: Double) {
        isAsking = true
        var request = URLRequest(url: URL(string: "https://api.open-meteo.com/v1/forecast")!)
        // In the body, so that the place is in no address.
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(("latitude=\(latitude)&longitude=\(longitude)&current=temperature_2m,apparent_temperature,weather_code,is_day&hourly=precipitation_probability"
            + "&daily=temperature_2m_max,temperature_2m_min&temperature_unit=\(Locale.current.measurementSystem == .us ? "fahrenheit" : "celsius")&timeformat=unixtime&timezone=auto&forecast_days=2").utf8)
        Self.session.dataTask(with: request) { [weak self] data, _, _ in
            let new = data.flatMap { Self.read($0, at: Date()) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isAsking = false
                guard var new else { return self.fail() }
                new.place = self.state.place
                self.state = new
                self.next = Date().addingTimeInterval(900)
            }
        }.resume()
    }

    private struct Answer: Decodable {
        struct Current: Decodable { let temperature_2m, apparent_temperature: Double; let weather_code, is_day: Int }
        struct Hourly: Decodable { let time: [Double]; let precipitation_probability: [Double?] }
        struct Daily: Decodable { let temperature_2m_max, temperature_2m_min: [Double?] }
        let current: Current, hourly: Hourly, daily: Daily
    }
    static func read(_ data: Data, at now: Date) -> State? {
        guard let all = try? JSONDecoder().decode(Answer.self, from: data), let high = all.daily.temperature_2m_max.first ?? nil, let low = all.daily.temperature_2m_min.first ?? nil else { return nil }
        let (words, symbol) = say(all.current.weather_code, isDay: all.current.is_day == 1)
        var state = State(trouble: nil, now: all.current.temperature_2m, feels: all.current.apparent_temperature, high: high, low: low, words: words, symbol: symbol)
        state.date = now
        if all.current.weather_code < 51 {
            state.wet = zip(all.hourly.time, all.hourly.precipitation_probability).first { time, chance in
                time > now.timeIntervalSince1970 && time < now.timeIntervalSince1970 + 12 * 3600 && (chance ?? 0) >= 50
            }.map { Date(timeIntervalSince1970: $0.0) }
        }
        return state
    }
    /// The numbers of the World Meteorological Organization.
    static func say(_ code: Int, isDay: Bool) -> (String, String) {
        switch code {
        case 0: ("Clear", isDay ? "sun.max" : "moon.stars")
        case 1, 2: ("Partly cloudy", isDay ? "cloud.sun" : "cloud.moon")
        case 3: ("Cloudy", "cloud")
        case 45, 48: ("Fog", "cloud.fog")
        case 51...57: ("Drizzle", "cloud.drizzle")
        case 61, 80: ("Light rain", "cloud.rain")
        case 63, 81: ("Rain", "cloud.rain")
        case 65, 82: ("Heavy rain", "cloud.heavyrain")
        case 66, 67: ("Freezing rain", "cloud.sleet")
        case 71...77, 85, 86: ("Snow", "cloud.snow")
        case 95...99: ("Thunderstorm", "cloud.bolt.rain")
        default: ("Cloudy", "cloud")
        }
    }
    static func degrees(_ value: Double) -> String { "\(Int(value.rounded()))\u{00B0}" }
}
