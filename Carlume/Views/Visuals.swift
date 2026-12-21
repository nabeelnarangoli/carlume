import SwiftUI

// Animated visuals for each part of the dashboard. All drawn in SwiftUI (no image
// files). Continuous motion (liquid, fan, radar, pulses) stops when the iPhone's
// Reduce Motion setting is on; value changes still glide smoothly.

// MARK: - Building blocks

/// A filled area with a moving wavy top, used for coolant, fuel and battery liquid.
struct WaveFill: Shape {
    var level: Double          // 0...1
    var phase: Double
    var amplitude: Double = 3

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = Double(rect.width)
        let top = Double(rect.maxY) - Double(rect.height) * min(1, max(0, level))
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        var x = 0.0
        while x <= w {
            let y = top + sin(x / max(w, 1) * 2 * Double.pi * 1.5 + phase) * amplitude
            p.addLine(to: CGPoint(x: Double(rect.minX) + x, y: y))
            x += 2
        }
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Gives its content a time value for continuous motion (paused with Reduce Motion).
struct Animated<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let content: (Double) -> Content

    init(@ViewBuilder content: @escaping (Double) -> Content) {
        self.content = content
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { ctx in
            content(reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate)
        }
    }
}

/// Gently grows and fades its content while `active` (warnings, charging bolt).
struct Pulse: ViewModifier {
    let active: Bool
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let moving = active && on && !reduceMotion
        return content
            .scaleEffect(moving ? 1.12 : 1)
            .opacity(moving ? 0.65 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

extension View {
    func pulsing(_ active: Bool) -> some View { modifier(Pulse(active: active)) }
}

/// A rounded card with an icon and title.
struct Card<Content: View>: View {
    let title: String
    let icon: String
    var tint: Color = .accentColor
    var alert: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(alert ? Color.red : Color.clear, lineWidth: 2))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// Number that rolls to its new value.
struct RollingNumber: View {
    let value: Double?
    var decimals: Int = 0
    var font: Font = .title2.bold()

    var body: some View {
        Text(value.map { String(format: "%.\(decimals)f", $0) } ?? "–")
            .font(font)
            .monospacedDigit()
            .contentTransition(.numericText())
            .animation(.easeOut(duration: 0.4), value: value)
    }
}

// MARK: - Gauges (RPM, speed)

/// Part of a 270° dial, from `start` to `end` (0...1).
struct ArcShape: Shape {
    var start: Double
    var end: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start, end) }
        set { start = newValue.first; end = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.addArc(center: c, radius: r,
                 startAngle: .degrees(135 + 270 * start),
                 endAngle: .degrees(135 + 270 * max(start, end)),
                 clockwise: false)
        return p
    }
}

struct DialGauge: View {
    let title: String
    let value: Double?
    let unit: String
    let maxValue: Double
    var redFrom: Double? = nil
    var tint: Color = .blue

    private var fraction: Double { min(1, max(0, (value ?? 0) / maxValue)) }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                ArcShape(start: 0, end: 1)
                    .stroke(Color.gray.opacity(0.2), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                if let redFrom {
                    ArcShape(start: redFrom / maxValue, end: 1)
                        .stroke(Color.red.opacity(0.35), style: StrokeStyle(lineWidth: 10, lineCap: .butt))
                }
                ArcShape(start: 0, end: fraction)
                    .stroke(AngularGradient(colors: [tint.opacity(0.5), tint, (redFrom != nil ? Color.red : tint)],
                                            center: .center, startAngle: .degrees(135), endAngle: .degrees(405)),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .animation(.spring(response: 0.6, dampingFraction: 0.7), value: fraction)
                // needle
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 3, height: 34)
                    .offset(y: -17)
                    .rotationEffect(.degrees(-135 + 270 * fraction))
                    .animation(.spring(response: 0.6, dampingFraction: 0.6), value: fraction)
                Circle().fill(Color.primary).frame(width: 8, height: 8)
                VStack(spacing: 0) {
                    RollingNumber(value: value, font: .title3.bold())
                    Text(unit).font(.caption2).foregroundStyle(.secondary)
                }
                .offset(y: 34)
            }
            .frame(height: 120)
            .padding(.horizontal, 8)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Coolant and other temperatures

enum TempState {
    case cold, normal, hot, danger

    init(_ v: Double, warn: Double, danger: Double, warmAt: Double = 80) {
        if v >= danger { self = .danger } else if v >= warn { self = .hot } else if v < warmAt { self = .cold } else { self = .normal }
    }

    var color: Color {
        switch self {
        case .cold: return .blue
        case .normal: return .green
        case .hot: return .orange
        case .danger: return .red
        }
    }

    var label: String {
        switch self {
        case .cold: return "Warming up"
        case .normal: return "Normal"
        case .hot: return "Hot"
        case .danger: return "Overheating"
        }
    }
}

/// Thermometer with moving liquid. Bubbles rise when it's hot.
struct Thermometer: View {
    let value: Double?
    var range: ClosedRange<Double> = 20...130
    var warn: Double = 108
    var danger: Double = 115
    var width: CGFloat = 26
    var height: CGFloat = 110

    private var level: Double {
        guard let v = value else { return 0 }
        return (v - range.lowerBound) / (range.upperBound - range.lowerBound)
    }
    private var state: TempState { TempState(value ?? 0, warn: warn, danger: danger) }

    var body: some View {
        Animated { t in
            VStack(spacing: -6) {
                ZStack(alignment: .bottom) {
                    Capsule().fill(Color.gray.opacity(0.18))
                    WaveFill(level: level, phase: t * 3, amplitude: 2)
                        .fill(LinearGradient(colors: [state.color.opacity(0.75), state.color],
                                             startPoint: .top, endPoint: .bottom))
                        .animation(.easeInOut(duration: 0.8), value: level)
                    if state == .hot || state == .danger {
                        bubbles(t)
                    }
                    Capsule().stroke(Color.gray.opacity(0.5), lineWidth: 1.5)
                }
                .frame(width: width, height: height)
                .clipShape(Capsule())
                Circle()
                    .fill(state.color)
                    .frame(width: width * 1.6, height: width * 1.6)
                    .overlay(Circle().stroke(Color.gray.opacity(0.5), lineWidth: 1.5))
                    .pulsing(state == .danger)
            }
        }
    }

    private func bubbles(_ t: Double) -> some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                let speed = 0.6 + Double(i) * 0.25
                let p = (t * speed + Double(i) * 0.37).truncatingRemainder(dividingBy: 1)
                Circle()
                    .fill(Color.white.opacity(0.7 * (1 - p)))
                    .frame(width: 4, height: 4)
                    .offset(x: CGFloat([-5.0, 4.0, -2.0, 6.0][i]), y: -CGFloat(p * Double(height) * min(1, level)))
            }
        }
        .frame(width: width, height: height, alignment: .bottom)
    }
}

/// Small horizontal thermometer for secondary temperatures.
struct MiniTemp: View {
    let title: String
    let value: Double?
    var warn: Double = 100
    var danger: Double = 115
    var note: String? = nil

    var body: some View {
        let state = TempState(value ?? 0, warn: warn, danger: danger, warmAt: -100)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                } else {
                    RollingNumber(value: value.map(Units.temp), font: .subheadline.bold())
                    Text(Units.tempUnit).font(.caption2).foregroundStyle(.secondary)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.18))
                    Capsule()
                        .fill(LinearGradient(colors: [.blue, .green, state.color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * min(1, max(0.02, ((value ?? 0) + 20) / 150)))
                        .animation(.easeInOut(duration: 0.8), value: value)
                }
            }
            .frame(height: 8)
        }
    }
}

// MARK: - Battery

enum BatteryState {
    case charging, engineOff, notCharging, low, high, unknown

    init(volts: Double?, engineRunning: Bool, chargeMin: Double) {
        guard let v = volts else { self = .unknown; return }
        if v > 15.2 { self = .high }
        else if engineRunning { self = v >= chargeMin ? .charging : .notCharging }
        else { self = v < 12.2 ? .low : .engineOff }
    }

    var label: String {
        switch self {
        case .charging: return "Charging"
        case .engineOff: return "Engine off"
        case .notCharging: return "Not charging"
        case .low: return "Battery low"
        case .high: return "Voltage too high"
        case .unknown: return "–"
        }
    }

    var color: Color {
        switch self {
        case .charging, .engineOff: return .green
        case .notCharging, .high: return .orange
        case .low: return .red
        case .unknown: return .gray
        }
    }
}

/// Battery that fills with charge, with a pulsing bolt while the alternator charges it.
struct BatteryVisual: View {
    let volts: Double?
    let state: BatteryState

    private var level: Double { min(1, max(0.05, ((volts ?? 11.5) - 11.5) / 3.3)) }   // 11.5 V empty, 14.8 V full

    var body: some View {
        HStack(spacing: 2) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.15))
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 5)
                            .fill(LinearGradient(colors: [state.color.opacity(0.7), state.color],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * level)
                            .animation(.easeInOut(duration: 0.8), value: level)
                    }
                    .padding(4)
                    Image(systemName: "bolt.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .opacity(state == .charging ? 1 : 0)
                        .pulsing(state == .charging)
                    RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.6), lineWidth: 2)
                }
                .frame(width: 96, height: 46)
                RoundedRectangle(cornerRadius: 2).fill(Color.gray.opacity(0.6)).frame(width: 5, height: 16)
        }
        .pulsing(state == .low || state == .notCharging)
    }
}

// MARK: - Fuel

struct FuelTank: View {
    let percent: Double?

    var body: some View {
        Animated { t in
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.15))
                WaveFill(level: (percent ?? 0) / 100, phase: t * 2.2, amplitude: 3)
                    .fill(LinearGradient(colors: [Color.yellow.opacity(0.8), Color.orange],
                                         startPoint: .top, endPoint: .bottom))
                    .animation(.easeInOut(duration: 1), value: percent)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Image(systemName: "fuelpump.fill").font(.title3).foregroundStyle(.white.opacity(0.9))
                RoundedRectangle(cornerRadius: 12).stroke(Color.gray.opacity(0.5), lineWidth: 1.5)
            }
            .frame(width: 70, height: 80)
            .pulsing((percent ?? 100) < 12)
        }
    }
}

// MARK: - Engine: bars, airflow fan

/// Vertical bar that springs to its value (load, throttle).
struct LevelBar: View {
    let title: String
    let percent: Double?
    var tint: Color = .blue
    var height: CGFloat = 90

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.gray.opacity(0.18))
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.6), tint], startPoint: .bottom, endPoint: .top))
                    .frame(height: height * min(1, max(0.04, (percent ?? 0) / 100)))
                    .animation(.spring(response: 0.5, dampingFraction: 0.7), value: percent)
            }
            .frame(width: 18, height: height)
            RollingNumber(value: percent, font: .caption.bold())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Fan that spins faster with more air flowing into the engine.
struct AirflowFan: View {
    let maf: Double?          // g/s
    var size: CGFloat = 38

    var body: some View {
        Animated { t in
            let speed = min(1, (maf ?? 0) / 60)        // 60 g/s ≈ hard acceleration for a V6
            Image(systemName: "fan.fill")
                .font(.system(size: size))
                .foregroundStyle(Color.teal)
                .rotationEffect(.degrees((t * (40 + 900 * speed)).truncatingRemainder(dividingBy: 360)))
        }
        .frame(width: size * 1.4, height: size * 1.4)
    }
}

// MARK: - Fuel trims

/// Bar centred on zero: left = engine adding less fuel, right = adding more.
struct TrimBar: View {
    let title: String
    let value: Double?
    var limit: Double = 15

    var body: some View {
        let v = value ?? 0
        let tint: Color = abs(v) >= limit ? .red : (abs(v) >= limit * 0.6 ? .orange : .green)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(value.map { String(format: "%+.0f%%", $0) } ?? "–").font(.caption.bold()).monospacedDigit()
            }
            GeometryReader { geo in
                let half = geo.size.width / 2
                let w = half * CGFloat(min(1, abs(v) / 25))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.18))
                    Rectangle().fill(Color.gray.opacity(0.5)).frame(width: 1).offset(x: half)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(2, w))
                        .offset(x: v >= 0 ? half : half - w)
                        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: v)
                }
            }
            .frame(height: 8)
        }
    }
}

// MARK: - Connection

/// Expanding rings while the app looks for the reader.
struct Radar: View {
    var tint: Color = .blue

    var body: some View {
        Animated { t in
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let p = (t / 2 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(tint.opacity(1 - p), lineWidth: 2)
                        .scaleEffect(0.2 + p)
                }
                Image(systemName: "antenna.radiowaves.left.and.right").font(.caption).foregroundStyle(tint)
            }
        }
        .frame(width: 34, height: 34)
    }
}
