import SwiftUI
import AppKit

struct LogsView: View {
    @AppStorage("developerModeEnabled") private var developerModeEnabled: Bool = false
    @State private var logText: String = ""
    private let timer = Timer.publish(every: 0.6, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Logs")
                    .font(.system(size: 22, weight: .bold, design: .rounded))

                Spacer()

                Button {
                    AppLog.clear()
                    reload()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .help("Clear logs")

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([AppLog.logFileURL])
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .help("Show log file in Finder")

                Button {
                    reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .help("Refresh")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            if developerModeEnabled {
                ScrollView {
                    Text(logText.isEmpty ? "No logs yet." : logText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "ladybug")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary.opacity(0.5))
                    Text("Developer mode is off")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text("Enable developer mode in Settings to capture and view app logs.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: reload)
        .onReceive(timer) { _ in
            reload()
        }
    }

    private func reload() {
        logText = AppLog.readTail(maxBytes: 128_000)
    }
}
