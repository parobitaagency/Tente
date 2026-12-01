import Combine
import CoreLocation
import Foundation

/// Current weather from Open-Meteo (free, no key), for the location from
/// Core Location or a city typed in Settings. Refreshed every 30 minutes.
@MainActor
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherService()

    struct Hour: Identifiable, Equatable {
        let id: Date
        let temperature: Double
        let symbol: String
    }

    struct Report: Equatable {
        var place: String
        var temperature: Double
        var high: Double
        var low: Double
        var code: Int
        var isDay: Bool
        var hours: [Hour]

        var symbol: String { WeatherService.symbol(for: code, day: isDay) }
        var summary: String { WeatherService.summary(for: code) }
    }

    @Published private(set) var report: Report?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()
    private var coordinate: CLLocationCoordinate2D?
    private var placeName = ""
    private var timer: Timer?
    private var watch: AnyCancellable?
    private var lastCity = ""

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        authorization = manager.authorizationStatus
        lastCity = Prefs.shared.weatherCity
        refresh()
        let timer = Timer(timeInterval: 30 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 120
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        watch = Prefs.shared.didChange.sink { [weak self] in
            MainActor.assumeIsolated {
                guard let self, Prefs.shared.weatherCity != self.lastCity else { return }
                self.lastCity = Prefs.shared.weatherCity
                self.refresh()
            }
        }
    }

    func requestLocation() {
        manager.requestWhenInUseAuthorization()
        manager.requestLocation()
    }

    func refresh() {
        guard Prefs.shared.weather else { return }
        let city = Prefs.shared.weatherCity.trimmingCharacters(in: .whitespaces)
        if !city.isEmpty {
            Task { await geocode(city) }
        } else if manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorized {
            manager.requestLocation()
        } else if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.authorization = status
                if status == .authorizedAlways || status == .authorized { self.refresh() }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.coordinate = location.coordinate
                Task {
                    self.placeName = await Self.reverseGeocode(location) ?? ""
                    await self.fetch()
                }
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        NSLog("Tente: location failed: \(error.localizedDescription)")
    }

    // MARK: Fetching

    private func geocode(_ city: String) async {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [.init(name: "name", value: city), .init(name: "count", value: "1")]
        guard let url = components.url,
              let data = try? await URLSession.shared.data(from: url).0,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["results"] as? [[String: Any]])?.first,
              let lat = first["latitude"] as? Double, let lon = first["longitude"] as? Double else { return }
        coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        placeName = first["name"] as? String ?? city
        await fetch()
    }

    private static func reverseGeocode(_ location: CLLocation) async -> String? {
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location)
        return placemarks?.first?.locality ?? placemarks?.first?.administrativeArea
    }

    private func fetch() async {
        guard let coordinate else { return }
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(coordinate.latitude)),
            .init(name: "longitude", value: String(coordinate.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            .init(name: "forecast_days", value: "2"),
            .init(name: "timezone", value: "auto"),
        ]
        guard let url = components.url,
              let data = try? await URLSession.shared.data(from: url).0,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = json["current"] as? [String: Any] else { return }
        let daily = json["daily"] as? [String: Any]
        let hourly = json["hourly"] as? [String: Any]

        var hours: [Hour] = []
        if let times = hourly?["time"] as? [String],
           let temps = hourly?["temperature_2m"] as? [Double],
           let codes = hourly?["weather_code"] as? [Int],
           let days = hourly?["is_day"] as? [Int] {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
            if let offset = json["utc_offset_seconds"] as? Int { formatter.timeZone = TimeZone(secondsFromGMT: offset) }
            let now = Date().addingTimeInterval(-3600)
            for i in times.indices where i < temps.count && i < codes.count && i < days.count {
                guard let date = formatter.date(from: times[i]), date > now else { continue }
                hours.append(Hour(id: date, temperature: temps[i], symbol: Self.symbol(for: codes[i], day: days[i] == 1)))
                if hours.count == 6 { break }
            }
        }
        report = Report(
            place: placeName,
            temperature: current["temperature_2m"] as? Double ?? 0,
            high: (daily?["temperature_2m_max"] as? [Double])?.first ?? 0,
            low: (daily?["temperature_2m_min"] as? [Double])?.first ?? 0,
            code: current["weather_code"] as? Int ?? 0,
            isDay: (current["is_day"] as? Int ?? 1) == 1,
            hours: hours
        )
    }

    // MARK: Formatting

    static func format(_ celsius: Double) -> String {
        let value = Prefs.shared.weatherUnit == "f" ? celsius * 9 / 5 + 32 : celsius
        return "\(Int(value.rounded()))°"
    }

    nonisolated static func symbol(for code: Int, day: Bool) -> String {
        switch code {
        case 0: day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }

    nonisolated static func summary(for code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly Clear"
        case 2: "Partly Cloudy"
        case 3: "Cloudy"
        case 45, 48: "Fog"
        case 51...57: "Drizzle"
        case 61...67: "Rain"
        case 71...77: "Snow"
        case 80...82: "Showers"
        case 85, 86: "Snow Showers"
        case 95...99: "Thunderstorm"
        default: "—"
        }
    }
}
