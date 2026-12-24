import AppKit

@main
struct MacGlanceMain {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments

        if arguments.contains("--dump") {
            DumpMode.run()
            exit(0)
        }
        if let index = arguments.firstIndex(of: "--snapshot") {
            guard index + 1 < arguments.count else {
                FileHandle.standardError.write(Data("Kullanım: MacGlance --snapshot <dizin>\n".utf8))
                exit(2)
            }
            SnapshotMode.run(directory: arguments[index + 1])
            exit(0)
        }

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }
}

/// `MacGlance --dump`: iki örnek arası 1 sn; tüm ölçümleri JSON olarak yazar.
enum DumpMode {
    static func run() {
        let report = MetricsEngine.measureOnce(interval: 1)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
            print(text)
        }
    }
}
