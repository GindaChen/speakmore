import SwiftUI
import AppKit

/// Home/Stats dashboard — shows dictation statistics computed from history.
struct StatsView: View {
    var historyManager: HistoryManager

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Hero
                VStack(spacing: 6) {
                    Text("Speak naturally, write perfectly")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("Press Right Cmd to start and stop dictation")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 30)
                .padding(.bottom, 24)

                // Stats grid
                LazyVGrid(columns: [
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                ], spacing: 12) {
                    statCard(
                        icon: "number",
                        value: "\(stats.totalSessions)",
                        label: "Sessions",
                        color: .blue
                    )
                    statCard(
                        icon: "clock",
                        value: formatDuration(stats.totalDurationSecs),
                        label: "Total dictation time",
                        color: .purple
                    )
                    statCard(
                        icon: "text.word.spacing",
                        value: formatNumber(stats.totalWords),
                        label: "Words dictated",
                        color: .orange
                    )
                    statCard(
                        icon: "hourglass",
                        value: formatDuration(stats.estimatedTimeSaved),
                        label: "Time saved",
                        color: .green
                    )
                    statCard(
                        icon: "bolt",
                        value: "\(stats.avgWPM)",
                        label: "Avg WPM",
                        color: .pink
                    )
                    statCard(
                        icon: "sparkles",
                        value: "\(stats.polishedCount)",
                        label: "Polished",
                        color: .purple
                    )
                }
                .padding(.horizontal, 20)

                // Divider().padding(.vertical, 20).padding(.horizontal, 20)

                // // Recent activity
                // VStack(alignment: .leading, spacing: 10) {
                //     Text("Recent Activity")
                //         .font(.system(size: 14, weight: .semibold, design: .rounded))
                //         .foregroundStyle(.secondary)

                //     if historyManager.sessions.isEmpty {
                //         HStack {
                //             Image(systemName: "clock.arrow.circlepath")
                //                 .foregroundStyle(.secondary.opacity(0.4))
                //             Text("No dictations yet — press fn to start")
                //                 .font(.system(size: 13, design: .rounded))
                //                 .foregroundStyle(.secondary.opacity(0.6))
                //         }
                //         .padding(.vertical, 8)
                //     } else {
                //         ForEach(historyManager.sessions.prefix(5)) { session in
                //             HStack(spacing: 10) {
                //                 Image(systemName: session.polishedText != nil ? "sparkles" : "mic.fill")
                //                     .font(.system(size: 11))
                //                     .foregroundStyle(session.polishedText != nil ? .purple : .blue)
                //                     .frame(width: 20)

                //                 VStack(alignment: .leading, spacing: 2) {
                //                     Text(session.preview)
                //                         .font(.system(size: 12, design: .rounded))
                //                         .lineLimit(1)
                //                     Text(relativeTime(session.date))
                //                         .font(.system(size: 10, design: .rounded))
                //                         .foregroundStyle(.secondary)
                //                 }

                //                 Spacer()

                //                 Text("\(session.wordCount)w")
                //                     .font(.system(size: 10, design: .monospaced))
                //                     .foregroundStyle(.secondary)
                //             }
                //             .padding(.vertical, 4)
                //         }
                //     }
                // }
                // .padding(.horizontal, 20)

                Spacer().frame(height: 30)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { historyManager.refresh() }
    }

    // MARK: - Stat Card

    private func statCard(icon: String, value: String, label: String, color: Color) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(color)
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
            }
            Text(label)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(color.opacity(0.06))
                .strokeBorder(color.opacity(0.12), lineWidth: 1)
        )
    }

    // MARK: - Stats Computation

    private struct DictationStats {
        var totalSessions: Int = 0
        var totalWords: Int = 0
        var totalDurationSecs: Int = 0
        var polishedCount: Int = 0
        var avgWPM: Int = 0
        var estimatedTimeSaved: Int = 0
    }

    private var stats: DictationStats {
        let sessions = historyManager.sessions
        var s = DictationStats()
        s.totalSessions = sessions.count

        var totalDuration = 0
        for session in sessions {
            s.totalWords += session.wordCount
            if session.polishedText != nil { s.polishedCount += 1 }

            // Estimate duration from WAV file size: 16kHz mono 16-bit = 32000 bytes/sec
            if let wav = session.wavPath,
               let attrs = try? FileManager.default.attributesOfItem(atPath: wav),
               let size = attrs[.size] as? Int {
                let secs = max(0, (size - 44)) / 32000
                totalDuration += secs
            }
        }

        s.totalDurationSecs = totalDuration

        // Average WPM (words per minute)
        if totalDuration > 0 {
            s.avgWPM = Int(Double(s.totalWords) / (Double(totalDuration) / 60.0))
        }

        // Time saved: assume typing is ~40 WPM, speaking is ~150 WPM
        // Time saved = words / 40 - words / 150 (in minutes → seconds)
        let typingTime = Double(s.totalWords) / 40.0 * 60.0
        let speakingTime = Double(s.totalWords) / 150.0 * 60.0
        s.estimatedTimeSaved = max(0, Int(typingTime - speakingTime))

        return s
    }

    // MARK: - Formatting

    private func formatDuration(_ totalSecs: Int) -> String {
        if totalSecs < 60 { return "\(totalSecs)s" }
        let hrs = totalSecs / 3600
        let mins = (totalSecs % 3600) / 60
        if hrs > 0 { return "\(hrs)h \(mins)m" }
        return "\(mins)m"
    }

    private func formatNumber(_ n: Int) -> String {
        if n >= 1000 {
            return String(format: "%.1fK", Double(n) / 1000.0)
        }
        return "\(n)"
    }

    private func relativeTime(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f.localizedString(for: date, relativeTo: Date())
    }
}
