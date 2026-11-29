import SwiftUI
import CoreLocation

/// Current weather where the phone is, from Open-Meteo (free, no account).
final class WeatherModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Now {
        var place: String
        var temp: Int
        var high: Int
        var low: Int
        var code: Int
        var isDay: Bool
    }

    @Published var now: Now?
    @Published var problem: String?

    private let manager = CLLocationManager()
    private var lastFetch = Date.distantPast
    private var place = ""

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Ask for a fresh reading if the last one is older than 10 minutes.
    func refresh(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastFetch) > 600 else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            problem = "Turn on Location for F+L Remote in Settings to see the weather."
        default:
            manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        switch m.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            problem = nil
            m.requestLocation()
        case .denied, .restricted:
            problem = "Turn on Location for F+L Remote in Settings to see the weather."
        default:
            break
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        lastFetch = Date()
        Task { @MainActor in await self.load(loc) }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        if now == nil { problem = "Couldn't find your location." }
    }

    @MainActor
    private func load(_ loc: CLLocation) async {
        if let marks = try? await CLGeocoder().reverseGeocodeLocation(loc), let p = marks.first {
            let city = p.locality ?? p.subAdministrativeArea ?? p.name ?? ""
            let state = p.administrativeArea ?? ""
            place = [city, state].filter { !$0.isEmpty }.joined(separator: ", ")
        }
        let lat = String(format: "%.2f", loc.coordinate.latitude)
        let lon = String(format: "%.2f", loc.coordinate.longitude)
        let address = "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)"
            + "&current=temperature_2m,weather_code,is_day"
            + "&daily=temperature_2m_max,temperature_2m_min"
            + "&temperature_unit=fahrenheit&timezone=auto&forecast_days=1"
        guard let url = URL(string: address) else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let r = try JSONDecoder().decode(MeteoReply.self, from: data)
            now = Now(place: place.isEmpty ? "Your location" : place,
                      temp: Int(r.current.temperature_2m.rounded()),
                      high: Int((r.daily.temperature_2m_max.first ?? r.current.temperature_2m).rounded()),
                      low: Int((r.daily.temperature_2m_min.first ?? r.current.temperature_2m).rounded()),
                      code: r.current.weather_code,
                      isDay: r.current.is_day == 1)
            problem = nil
        } catch {
            if now == nil { problem = "Couldn't load the weather." }
            lastFetch = .distantPast
        }
    }
}

private struct MeteoReply: Decodable {
    struct Current: Decodable {
        let temperature_2m: Double
        let weather_code: Int
        let is_day: Int
    }
    struct Daily: Decodable {
        let temperature_2m_max: [Double]
        let temperature_2m_min: [Double]
    }
    let current: Current
    let daily: Daily
}

/// WMO weather codes -> words and SF Symbols.
enum Sky {
    static func words(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Foggy"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing drizzle"
        case 61, 63: return "Rain"
        case 65: return "Heavy rain"
        case 66, 67: return "Freezing rain"
        case 71, 73, 75, 77: return "Snow"
        case 80, 81: return "Rain showers"
        case 82: return "Heavy showers"
        case 85, 86: return "Snow showers"
        case 95: return "Thunderstorms"
        case 96, 99: return "Thunderstorms with hail"
        default: return "—"
        }
    }

    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: return day ? "sun.max.fill" : "moon.stars.fill"
        case 1: return day ? "sun.max.fill" : "moon.fill"
        case 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 66, 67: return "cloud.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 80, 81: return day ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

struct WeatherTile: View {
    @StateObject private var weather = WeatherModel()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let w = weather.now {
                HStack(spacing: 14) {
                    Image(systemName: Sky.symbol(w.code, day: w.isDay))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 40))
                        .frame(width: 56)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(w.temp)°").font(Bodoni.regular(40)).foregroundStyle(Ink.text)
                        Text(Sky.words(w.code)).font(Bodoni.regular(16)).foregroundStyle(Ink.muted)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: "location.fill").font(.system(size: 11))
                            Text(w.place).font(Bodoni.regular(16)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(Ink.text)
                        Text("H \(w.high)°   L \(w.low)°")
                            .font(Bodoni.regular(16))
                            .foregroundStyle(Ink.muted)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    if weather.problem == nil { ProgressView().tint(Ink.brown) }
                    Text(weather.problem ?? "Getting the weather…")
                        .font(.system(size: 14))
                        .foregroundStyle(Ink.muted)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(Ink.stage, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onAppear { weather.refresh() }
        .onChange(of: phase) { _, p in if p == .active { weather.refresh() } }
        .onTapGesture { weather.refresh(force: true) }
    }
}
