import AppKit
import CeptraCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - NSItemProvider Batch File URL Extractor

enum APIStudioDropProviderExtractor {
    static func extractFileURLs(
        from providers: [NSItemProvider],
        completion: @escaping @MainActor ([URL]) -> Void
    ) {
        let matching = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || $0.canLoadObject(ofClass: URL.self)
        }
        guard !matching.isEmpty else {
            Task { @MainActor in completion([]) }
            return
        }

        let group = DispatchGroup()
        let lock = NSLock()
        var indexed: [(Int, URL)] = []

        func record(_ url: URL?, at index: Int) {
            guard let raw = url,
                  let normalized = APIImportFileResolver.normalizeFileURL(raw) else {
                return
            }
            lock.lock()
            indexed.append((index, normalized))
            lock.unlock()
        }

        for (index, provider) in matching.enumerated() {
            group.enter()
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let parsed = parseURL(from: item) {
                        record(parsed, at: index)
                        group.leave()
                    } else if provider.canLoadObject(ofClass: URL.self) {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            record(url, at: index)
                            group.leave()
                        }
                    } else {
                        group.leave()
                    }
                }
            } else {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    record(url, at: index)
                    group.leave()
                }
            }
        }

        group.notify(queue: .main) {
            lock.lock()
            let sortedURLs = indexed.sorted { $0.0 < $1.0 }.map(\.1)
            lock.unlock()
            Task { @MainActor in
                completion(sortedURLs)
            }
        }
    }

    static func parseURL(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL {
            return url
        }
        if let nsurl = item as? NSURL {
            return nsurl as URL
        }
        if let data = item as? Data {
            if let url = URL(dataRepresentation: data, relativeTo: nil) {
                return url
            }
            if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !str.isEmpty {
                if let url = URL(string: str), url.isFileURL {
                    return url
                }
                return URL(fileURLWithPath: str)
            }
        }
        if let str = item as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let url = URL(string: trimmed), url.isFileURL {
                return url
            }
            return URL(fileURLWithPath: trimmed)
        }
        return nil
    }
}

// MARK: - SwiftUI Drop Delegate

struct APIStudioFileDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    @Binding var draggedItemCount: Int
    let onDropURLs: @MainActor ([URL]) -> Void
    let onDropUnreadable: (@MainActor () -> Void)?

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        draggedItemCount = info.itemProviders(for: [.fileURL]).count
        isTargeted = true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if !isTargeted {
            draggedItemCount = info.itemProviders(for: [.fileURL]).count
            isTargeted = true
        }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
        draggedItemCount = 0
    }

    func performDrop(info: DropInfo) -> Bool {
        let providers = info.itemProviders(for: [.fileURL])
        isTargeted = false
        draggedItemCount = 0
        guard !providers.isEmpty else { return false }

        let onDropURLs = self.onDropURLs
        let onDropUnreadable = self.onDropUnreadable
        APIStudioDropProviderExtractor.extractFileURLs(from: providers) { urls in
            if urls.isEmpty {
                onDropUnreadable?()
            } else {
                onDropURLs(urls)
            }
        }
        return true
    }
}

// MARK: - Visual Drop Zone Overlay

struct APIStudioDropOverlay: View {
    let draggedItemCount: Int
    let title: String
    let multiItemTitleFormat: ((Int) -> String)?
    let subtitle: String
    let formatBadges: [String]
    var compact: Bool = false

    private var resolvedTitle: String {
        if draggedItemCount > 1, let formatter = multiItemTitleFormat {
            return formatter(draggedItemCount)
        }
        return title
    }

    var body: some View {
        ZStack {
            CeptraTheme.canvasBG.opacity(0.78)

            RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
                .strokeBorder(
                    CeptraTheme.accent.opacity(0.85),
                    style: StrokeStyle(lineWidth: 2, dash: [8, 5])
                )
                .background(
                    RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
                        .fill(CeptraTheme.accent.opacity(0.06))
                )
                .padding(compact ? 10 : 14)

            VStack(spacing: compact ? 8 : 11) {
                Image(systemName: draggedItemCount > 1 ? "square.and.arrow.down.on.square.fill" : "tray.and.arrow.down.fill")
                    .font(.system(size: compact ? 24 : 30, weight: .medium))
                    .foregroundStyle(CeptraTheme.accent)
                    .frame(width: compact ? 48 : 58, height: compact ? 48 : 58)
                    .background(
                        CeptraTheme.accent.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(CeptraTheme.accent.opacity(0.35), lineWidth: 1)
                    )

                Text(resolvedTitle)
                    .font(.system(size: compact ? 14 : 16, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(.system(size: compact ? 11.5 : 12.5))
                    .foregroundStyle(CeptraTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: compact ? 380 : 460)

                if !formatBadges.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(formatBadges, id: \.self) { badge in
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(CeptraTheme.panelBG, in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(CeptraTheme.border, lineWidth: 0.8)
                                )
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, compact ? 20 : 28)
            .padding(.vertical, compact ? 18 : 24)
            .background(
                CeptraTheme.elevatedBG.opacity(0.96),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(CeptraTheme.accent.opacity(0.45), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 20, y: 8)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - View Modifier

private struct APIStudioFileDropModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTargeted: Bool = false
    @State private var draggedItemCount: Int = 0

    let title: String
    let multiItemTitleFormat: ((Int) -> String)?
    let subtitle: String
    let formatBadges: [String]
    let compact: Bool
    let onDropURLs: @MainActor ([URL]) -> Void
    let onDropUnreadable: (@MainActor () -> Void)?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .overlay {
                if isTargeted {
                    APIStudioDropOverlay(
                        draggedItemCount: draggedItemCount,
                        title: title,
                        multiItemTitleFormat: multiItemTitleFormat,
                        subtitle: subtitle,
                        formatBadges: formatBadges,
                        compact: compact
                    )
                    .transition(.opacity)
                }
            }
            .animation(CeptraMotion.resolve(CeptraMotion.micro, reduceMotion: reduceMotion), value: isTargeted)
            .onDrop(
                of: [.fileURL],
                delegate: APIStudioFileDropDelegate(
                    isTargeted: $isTargeted,
                    draggedItemCount: $draggedItemCount,
                    onDropURLs: onDropURLs,
                    onDropUnreadable: onDropUnreadable
                )
            )
            .onDisappear {
                isTargeted = false
                draggedItemCount = 0
            }
    }
}

extension View {
    func apiStudioFileDropTarget(
        title: String = "Drop Files or Folders to Import",
        multiItemTitleFormat: ((Int) -> String)? = { "Drop \($0) Items to Import into API Studio" },
        subtitle: String = "Collections and environments are auto-detected with duplicate conflict protection.",
        formatBadges: [String] = ["Postman", "Insomnia", "OpenAPI", "HAR", ".http", ".env", "cURL"],
        compact: Bool = false,
        onDropURLs: @escaping @MainActor ([URL]) -> Void,
        onDropUnreadable: (@MainActor () -> Void)? = nil
    ) -> some View {
        modifier(
            APIStudioFileDropModifier(
                title: title,
                multiItemTitleFormat: multiItemTitleFormat,
                subtitle: subtitle,
                formatBadges: formatBadges,
                compact: compact,
                onDropURLs: onDropURLs,
                onDropUnreadable: onDropUnreadable
            )
        )
    }
}
