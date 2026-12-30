import SwiftUI

enum DetailRange: String, CaseIterable, Identifiable {
    case day = "24小时"
    case week = "7天"
    case month = "30天"

    var id: String { rawValue }
    var timeInterval: TimeInterval {
        switch self {
        case .day: return 24 * 3600
        case .week: return 7 * 24 * 3600
        case .month: return 30 * 24 * 3600
        }
    }
}

extension Color {
    init(hex: UInt, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0, opacity: alpha)
    }

    static var senseCanvas: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.07, green: 0.075, blue: 0.085, alpha: 1) : UIColor(red: 0.961, green: 0.965, blue: 0.973, alpha: 1)
        })
    }

    static var senseCard: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.12, green: 0.125, blue: 0.135, alpha: 1) : .white
        })
    }
}

extension View {
    func senseCardStyle(cornerRadius: CGFloat = 16) -> some View {
        self.padding(14)
            .background(Color.senseCard)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: Color.black.opacity(0.045), radius: 10, x: 0, y: 4)
    }
}

struct ComfortStatus {
    let word: String
    let color: Color
    let face: String
    let advice: String

    static func evaluate(temp: Double?, humidity: Double?) -> ComfortStatus {
        guard let temp, let humidity, temp.isFinite, humidity.isFinite else {
            return ComfortStatus(word: "--", color: .secondary, face: "⏳", advice: "等待温湿度数据")
        }
        if humidity < 35 { return ComfortStatus(word: "偏干", color: .orange, face: "😷", advice: "空气偏干，建议适当加湿") }
        if humidity > 70 { return ComfortStatus(word: "偏湿", color: .blue, face: "💧", advice: "湿度偏高，建议通风除湿") }
        if temp < 18 { return ComfortStatus(word: "偏冷", color: .cyan, face: "🥶", advice: "室内偏冷，注意添衣保暖") }
        if temp > 28 { return ComfortStatus(word: "偏热", color: .red, face: "🥵", advice: "室内偏热，建议降温通风") }
        return ComfortStatus(word: "舒适", color: .green, face: "😊", advice: "温湿度宜人，当前体感舒适")
    }
}

struct SignalBarsView: View {
    let rssi: Int

    private var bars: Int {
        switch rssi {
        case (-55)...: return 4
        case (-65)...(-55): return 3
        case (-78)...(-65): return 2
        default: return 1
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(index < bars ? Color.green : Color.secondary.opacity(0.25))
                    .frame(width: 3, height: CGFloat(4 + index * 3))
            }
        }
        .accessibilityLabel("信号强度 \(rssi) dBm")
    }
}

func batterySymbolName(_ percent: Int?) -> String {
    guard let percent else { return "battery.0" }
    switch percent {
    case 75...: return "battery.100"
    case 50..<75: return "battery.75"
    case 20..<50: return "battery.50"
    default: return "battery.25"
    }
}

func formatDecimal(_ value: Double?, digits: Int = 1) -> String {
    guard let value, value.isFinite else { return "--" }
    return String(format: "%.\(digits)f", value)
}

func formatInt(_ value: Int?) -> String {
    guard let value else { return "--" }
    return String(value)
}
