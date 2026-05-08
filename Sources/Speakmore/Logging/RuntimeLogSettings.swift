import Foundation

enum RuntimeLogSettings {
    static var verboseSTTLogs: Bool {
        UserDefaults.standard.bool(forKey: "verboseSTTLogs")
    }
}

func sttVerboseLog(_ message: @autoclosure () -> String) {
    guard RuntimeLogSettings.verboseSTTLogs else { return }
    print(message())
}
