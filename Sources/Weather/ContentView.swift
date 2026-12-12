import SwiftUI
import CoreLocation

struct Place {
    let name: String
    let lat: Double
    let lon: Double
}

struct WeatherResponse: Decodable {
    struct Current: Decodable {
        let time: String
        let temperature_2m: Double
        let apparent_temperature: Double
        let relative_humidity_2m: Double
        let wind_speed_10m: Double
        let weather_code: Int
    }

    struct Hourly: Decodable {
        let time: [String]
        let temperature_2m: [Double]
        let weather_code: [Int]
    }

    struct Daily: Decodable {
        let time: [String]
        let temperature_2m_max: [Double]
        let temperature_2m_min: [Double]
        let weather_code: [Int]
    }

    let current: Current
    let hourly: Hourly
    let daily: Daily
}

struct GeoResponse: Decodable {
    struct Result: Decodable {
        let name: String
        let latitude: Double
        let longitude: Double
    }

    let results: [Result]?
}

struct Condition {
    let text: String
    let emoji: String
    let colors: [Color]
    let rain: Bool

    init(code: Int) {
        func colors(_ first: String, _ second: String) -> [Color] {
            [Color(hex: first), Color(hex: second)]
        }

        switch code {
        case 0: self = .init("Clear", "☀️", colors("4facfe", "00c6fb"), false)
        case 1...2: self = .init("Partly cloudy", "⛅", colors("6a8fc9", "9bb8e0"), false)
        case 3: self = .init("Overcast", "☁️", colors("6b7b8c", "9aa5b1"), false)
        case 4...48: self = .init("Fog", "🌫️", colors("8e9aa6", "b8c0c8"), false)
        case 49...57: self = .init("Drizzle", "🌦️", colors("5f7a96", "8ea5bd"), true)
        case 58...67: self = .init("Rain", "🌧️", colors("3a4f6b", "5d7794"), true)
        case 68...77: self = .init("Snow", "❄️", colors("a8c0d8", "dfe9f3"), false)
        case 78...82: self = .init("Showers", "🌧️", colors("3a4f6b", "5d7794"), true)
        case 83...86: self = .init("Snow showers", "🌨️", colors("a8c0d8", "dfe9f3"), false)
        default: self = .init("Thunderstorm", "⛈️", colors("2b2f4a", "51567a"), true)
        }
    }

    private init(_ text: String, _ emoji: String, _ colors: [Color], _ rain: Bool) {
        self.text = text
        self.emoji = emoji
        self.colors = colors
        self.rain = rain
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 255) / 255,
            green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255
        )
    }
}

private func degrees(_ value: Double) -> String {
    "\(Int(value.rounded()))°"
}

final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onLocation: ((CLLocation) -> Void)?
    var onFail: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func request() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            onFail?()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            onFail?()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let location = locations.last {
            onLocation?(location)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onFail?()
    }
}

@MainActor
final class WeatherViewModel: ObservableObject {
    @Published var weather: WeatherResponse?
    @Published var place: Place?
    @Published var loading = true
    @Published var error = ""

    private let locationProvider = LocationProvider()

    func start() {
        locationProvider.onLocation = { [weak self] location in
            Task { @MainActor in
                await self?.useLocation(location)
            }
        }
        locationProvider.onFail = { [weak self] in
            Task { @MainActor in
                guard let self, self.weather == nil else { return }
                self.loading = false
                self.error = "Search for a city to begin."
            }
        }
        locationProvider.request()
    }

    private func useLocation(_ location: CLLocation) async {
        var name = "Current location"
        if let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            name = placemark.locality ?? placemark.administrativeArea ?? name
        }
        await load(Place(
            name: name,
            lat: location.coordinate.latitude,
            lon: location.coordinate.longitude
        ))
    }

    func search(_ query: String) async {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty,
              let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search?name=\(encoded)&count=1")
        else { return }

        loading = true
        error = ""
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(GeoResponse.self, from: data)
            guard let result = response.results?.first else {
                loading = false
                error = "City not found."
                return
            }
            await load(Place(name: result.name, lat: result.latitude, lon: result.longitude))
        } catch {
            loading = false
            self.error = "Search failed. Check your connection."
        }
    }

    func reload() async {
        if let place {
            await load(place)
        }
    }

    private func load(_ place: Place) async {
        self.place = place
        error = ""
        let address = "https://api.open-meteo.com/v1/forecast?latitude=\(place.lat)&longitude=\(place.lon)"
            + "&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code"
            + "&hourly=temperature_2m,weather_code"
            + "&daily=temperature_2m_max,temperature_2m_min,weather_code"
            + "&timezone=auto&forecast_days=7"

        do {
            guard let url = URL(string: address) else {
                loading = false
                error = "Could not load weather. Check your connection."
                return
            }
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(WeatherResponse.self, from: data)
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) {
                weather = response
            }
        } catch {
            self.error = "Could not load weather. Check your connection."
        }
        loading = false
    }
}

private struct RainView: View {
    private struct Drop {
        let x = Double.random(in: 0...1)
        let speed = Double.random(in: 0.5...1.0)
        let offset = Double.random(in: 0...1)
        let length = Double.random(in: 12...22)
    }

    @State private var drops = (0..<40).map { _ in Drop() }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                for drop in drops {
                    let progress = (time * drop.speed * 0.8 + drop.offset)
                        .truncatingRemainder(dividingBy: 1)
                    let y = progress * (size.height + 40) - 20
                    let x = drop.x * size.width
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x - 2, y: y + drop.length))
                    context.stroke(path, with: .color(.white.opacity(0.45)), lineWidth: 1.5)
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

private struct FadeIn: ViewModifier {
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 20)
            .onAppear {
                withAnimation(.easeOut(duration: 0.5).delay(delay)) {
                    shown = true
                }
            }
    }
}

private extension View {
    func fadeIn(_ delay: Double = 0) -> some View {
        modifier(FadeIn(delay: delay))
    }

    func glass() -> some View {
        padding(16)
            .background(
                Color.white.opacity(0.18),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
    }
}

struct ContentView: View {
    @StateObject private var viewModel = WeatherViewModel()
    @State private var query = ""
    @State private var floatUp = false

    private var condition: Condition {
        Condition(code: viewModel.weather?.current.weather_code ?? 0)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: condition.colors, startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.8), value: condition.text)

            if condition.rain && viewModel.weather != nil {
                RainView()
            }

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    searchBar

                    if viewModel.loading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .scaleEffect(1.6)
                            .padding(.top, 100)
                    } else if !viewModel.error.isEmpty {
                        Text(viewModel.error)
                            .foregroundColor(.white)
                            .padding(.top, 80)
                    }

                    if let weather = viewModel.weather, !viewModel.loading {
                        hero(weather)
                        stats(weather).fadeIn(0.2)
                        hourly(weather).fadeIn(0.35)
                        daily(weather).fadeIn(0.5)
                    }
                }
                .padding(20)
            }
        }
        .preferredColorScheme(.dark)
        .task { viewModel.start() }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                floatUp = true
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .leading) {
                if query.isEmpty {
                    Text("Search city...").foregroundColor(.white.opacity(0.7))
                }
                TextField("", text: $query)
                    .foregroundColor(.white)
                    .submitLabel(.search)
                    .onSubmit {
                        let search = query
                        query = ""
                        Task { await viewModel.search(search) }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                Color.white.opacity(0.18),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )

            Button {
                Task { await viewModel.reload() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .foregroundColor(.white)
                    .padding(12)
                    .background(Color.white.opacity(0.18), in: Circle())
            }
            .accessibilityLabel("Refresh weather")
        }
    }

    private func hero(_ weather: WeatherResponse) -> some View {
        VStack(spacing: 2) {
            Text(viewModel.place?.name ?? "")
                .font(.system(size: 28, weight: .semibold))
            Text(condition.emoji)
                .font(.system(size: 110))
                .offset(y: floatUp ? -14 : 0)
                .padding(.vertical, 6)
            Text(degrees(weather.current.temperature_2m))
                .font(.system(size: 88, weight: .ultraLight))
            Text(condition.text)
                .font(.system(size: 22, weight: .medium))
            if let high = weather.daily.temperature_2m_max.first,
               let low = weather.daily.temperature_2m_min.first {
                Text("H \(degrees(high))   L \(degrees(low))")
                    .font(.system(size: 16))
                    .opacity(0.85)
                    .padding(.top, 4)
            }
        }
        .foregroundColor(.white)
        .padding(.top, 24)
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    private func stats(_ weather: WeatherResponse) -> some View {
        HStack {
            stat("Feels like", degrees(weather.current.apparent_temperature))
            Spacer()
            stat("Humidity", "\(Int(weather.current.relative_humidity_2m.rounded()))%")
            Spacer()
            stat("Wind", "\(Int(weather.current.wind_speed_10m.rounded())) km/h")
        }
        .padding(.horizontal, 12)
        .glass()
        .padding(.top, 28)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.system(size: 13)).opacity(0.8)
            Text(value).font(.system(size: 20, weight: .semibold))
        }
        .foregroundColor(.white)
    }

    private func hourly(_ weather: WeatherResponse) -> some View {
        let key = String(weather.current.time.prefix(13)) + ":00"
        let start = weather.hourly.time.firstIndex(where: { $0 >= key }) ?? 0
        let end = min(start + 24, weather.hourly.time.count)

        return VStack(alignment: .leading, spacing: 12) {
            Text("NEXT 24 HOURS")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.8))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(start..<end, id: \.self) { index in
                        VStack(spacing: 6) {
                            Text(index == start ? "Now" : String(weather.hourly.time[index].suffix(5)))
                                .font(.system(size: 14))
                            Text(Condition(code: weather.hourly.weather_code[index]).emoji)
                                .font(.system(size: 26))
                            Text(degrees(weather.hourly.temperature_2m[index]))
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundColor(.white)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
        .padding(.top, 16)
    }

    private func daily(_ weather: WeatherResponse) -> some View {
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        let dayName = DateFormatter()
        dayName.dateFormat = "EEE"

        return VStack(alignment: .leading, spacing: 4) {
            Text("7-DAY FORECAST")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.8))
                .padding(.bottom, 8)
            ForEach(Array(weather.daily.time.enumerated()), id: \.offset) { index, date in
                HStack {
                    Text(index == 0 ? "Today" : dayName.string(from: parser.date(from: date) ?? Date()))
                        .frame(width: 70, alignment: .leading)
                    Text(Condition(code: weather.daily.weather_code[index]).emoji)
                        .font(.system(size: 22))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(degrees(weather.daily.temperature_2m_min[index]))
                        .opacity(0.7)
                        .frame(width: 48, alignment: .trailing)
                    Text(degrees(weather.daily.temperature_2m_max[index]))
                        .fontWeight(.semibold)
                        .frame(width: 48, alignment: .trailing)
                }
                .font(.system(size: 16))
                .foregroundColor(.white)
                .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
        .padding(.top, 16)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
