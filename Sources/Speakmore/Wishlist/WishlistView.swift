import SwiftUI

/// Lightweight backlog view for future product and engineering ideas.
/// Wishlist tab — future feature ideas.
/// Stored as a simple JSON file at `data/wishlist.json`.
struct WishlistView: View {
    @State private var items: [WishlistItem] = []
    @State private var newItemText: String = ""

    private var filePath: String {
        FileManager.default.currentDirectoryPath + "/data/wishlist.json"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Wishlist")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Spacer()
                Text("\(items.filter { !$0.done }.count) remaining")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            // Add new item
            HStack(spacing: 8) {
                TextField("Add a feature idea...", text: $newItemText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .onSubmit { addItem() }

                Button { addItem() } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 18))
                }
                .buttonStyle(.borderless)
                .disabled(newItemText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            // Items list
            if items.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "star.circle")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary.opacity(0.4))
                    Text("No wishlist items yet")
                        .font(.system(size: 15, design: .rounded))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("Add your feature ideas above")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundColor(.secondary.opacity(0.4))
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Built-in suggestions
                        Text("Built-in Ideas")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                            .padding(.bottom, 4)

                        ForEach(items.filter { $0.builtIn }) { item in
                            WishlistRow(item: item, onToggle: { toggleItem(item.id) }, onDelete: { deleteItem(item.id) })
                        }

                        if items.contains(where: { !$0.builtIn }) {
                            Text("Your Ideas")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 20)
                                .padding(.top, 16)
                                .padding(.bottom, 4)

                            ForEach(items.filter { !$0.builtIn }) { item in
                                WishlistRow(item: item, onToggle: { toggleItem(item.id) }, onDelete: { deleteItem(item.id) })
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { load() }
    }

    // MARK: - Actions

    /// Appends a new user-authored wishlist item and persists immediately.
    private func addItem() {
        let text = newItemText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        items.append(WishlistItem(id: UUID().uuidString, text: text, done: false, builtIn: false))
        newItemText = ""
        save()
    }

    /// Toggles completion state for a single wishlist item.
    private func toggleItem(_ id: String) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].done.toggle()
            save()
        }
    }

    /// Deletes a user-authored wishlist item.
    private func deleteItem(_ id: String) {
        items.removeAll { $0.id == id }
        save()
    }

    /// Loads the persisted wishlist or seeds built-in defaults on first launch.
    private func load() {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
           let decoded = try? JSONDecoder().decode([WishlistItem].self, from: data) {
            items = decoded
        } else {
            // Seed with built-in ideas
            items = WishlistItem.defaultItems
            save()
        }
    }

    /// Persists the current wishlist to disk.
    private func save() {
        let dir = (filePath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: URL(fileURLWithPath: filePath))
        }
    }
}

// MARK: - WishlistRow

/// One row in the wishlist list.
struct WishlistRow: View {
    let item: WishlistItem
    var onToggle: () -> Void
    var onDelete: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Button { onToggle() } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(item.done ? .green : .secondary.opacity(0.5))
                    .font(.system(size: 16))
            }
            .buttonStyle(.borderless)

            Text(item.text)
                .font(.system(size: 13, design: .rounded))
                .foregroundColor(item.done ? .secondary : .primary)
                .strikethrough(item.done)

            Spacer()

            if isHovered && !item.builtIn {
                Button { onDelete() } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 12))
                        .foregroundColor(.red.opacity(0.6))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(isHovered ? Color(NSColor.controlBackgroundColor) : .clear)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Model

/// Persisted wishlist item model.
struct WishlistItem: Identifiable, Codable {
    var id: String
    var text: String
    var done: Bool
    var builtIn: Bool

    static let defaultItems: [WishlistItem] = [
        WishlistItem(id: "alt-stt", text: "[Audio] Add alternative STT providers such as DeepInfra Whisper and OpenAI Whisper upload mode.", done: false, builtIn: true),
        WishlistItem(id: "openai-compat", text: "[Polish] Support a first-class OpenAI-compatible endpoint configuration for transcript polishing.", done: false, builtIn: true),
        WishlistItem(id: "custom-script", text: "[Pipeline] Allow transcript post-processing via a user-provided script with explicit input and output contracts.", done: false, builtIn: true),
        WishlistItem(id: "multi-model", text: "[Models] Add model/provider selection across GPT, Claude, Ollama, and other local or remote backends.", done: false, builtIn: true),
        WishlistItem(id: "speaker-id", text: "[Transcription] Add speaker diarization so saved sessions can separate who said what.", done: false, builtIn: true),
        WishlistItem(id: "batch-export", text: "[History] Add batch export for recordings, raw transcripts, and polished transcripts.", done: false, builtIn: true),
        WishlistItem(id: "hotkey-custom", text: "[Input] Customizable hotkey support beyond the current fixed trigger.", done: true, builtIn: true),
        WishlistItem(id: "menu-bar", text: "[Shell] Add a stronger menu bar surface for recent sessions and quick actions.", done: false, builtIn: true),
        WishlistItem(id: "dynamic-island", text: "[UI] Explore a tighter floating or menu-bar-first dictation surface instead of the current panel shape.", done: false, builtIn: true),
        WishlistItem(id: "modifier-only-shortcuts", text: "[Input] Support configurable modifier-only triggers, including left/right command, option, and control variants.", done: false, builtIn: true),
        WishlistItem(id: "secretary-planning-delta", text: "[Secretary] Revisit snapshot-to-delta planning only after the new companion state model is stable.", done: false, builtIn: true),
    ]
}
