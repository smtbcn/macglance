import Foundation

/// Türkçe sayı ve birim biçimleri (ondalık virgül, %23 yazımı).
enum Format {
    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "tr_TR")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        return formatter
    }()

    private static func number(_ value: Double, fractionDigits: Int) -> String {
        numberFormatter.minimumFractionDigits = fractionDigits
        numberFormatter.maximumFractionDigits = fractionDigits
        return numberFormatter.string(from: NSNumber(value: value)) ?? String(format: "%.\(fractionDigits)f", value)
    }

    /// "%23"
    static func percent(_ value: Double) -> String {
        "%\(Int(value.rounded()))"
    }

    /// Ondalıklı yüzde: "%23,4"
    static func percentDecimal(_ value: Double) -> String {
        "%" + number(value, fractionDigits: 1)
    }

    /// Dosya boyutu (1000 tabanlı, Finder gibi) ya da bellek (1024 tabanlı, Etkinlik Monitörü gibi).
    static func bytes(_ value: UInt64, binary: Bool = false) -> String {
        bytes(Double(value), binary: binary)
    }

    static func bytes(_ value: Double, binary: Bool = false) -> String {
        let base: Double = binary ? 1024 : 1000
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var scaled = max(0, value)
        var index = 0
        while scaled >= base && index < units.count - 1 {
            scaled /= base
            index += 1
        }
        // Bayt ve KB tam sayı; 10'dan küçük değerler 1 ondalık.
        let digits = index <= 1 ? 0 : (scaled < 10 ? 1 : (scaled < 100 && index >= 3 ? 1 : 0))
        return number(scaled, fractionDigits: digits) + " " + units[index]
    }

    /// İki değerin ortak birimle gösterimi: "12,4 / 16 GB"
    static func bytesPair(_ used: UInt64, _ total: UInt64, binary: Bool = false) -> String {
        let base: Double = binary ? 1024 : 1000
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var divisor = 1.0
        var index = 0
        while Double(total) / divisor >= base && index < units.count - 1 {
            divisor *= base
            index += 1
        }
        let digits = index <= 1 ? 0 : 1
        let usedText = number(Double(used) / divisor, fractionDigits: digits)
        var totalText = number(Double(total) / divisor, fractionDigits: digits)
        if totalText.hasSuffix(",0") { totalText.removeLast(2) }
        return "\(usedText) / \(totalText) \(units[index])"
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        bytes(bytesPerSecond) + "/sn"
    }

    /// Menü çubuğu için: rakam genişliği sabit kalsın diye sol tarafı sabit boşlukla doldurur.
    static func menuBarPercent(_ value: Double) -> String {
        let digits = String(Int(value.rounded()))
        let padded = String(repeating: "\u{2007}", count: max(0, 2 - digits.count)) + digits
        return "%" + padded
    }
}
