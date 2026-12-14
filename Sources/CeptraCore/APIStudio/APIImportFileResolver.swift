import Foundation

/// Outcome of resolving user-selected or drag-and-dropped file/folder URLs for API Studio import.
public struct APIImportFileResolution: Equatable, Sendable {
    public let files: [URL]
    public let errors: [String]

    public init(files: [URL], errors: [String]) {
        self.files = files
        self.errors = errors
    }
}

/// Resolves raw dropped or selected URLs (single files, multi-file batches, or folders) into a
/// deduplicated, size-bounded list of concrete local file URLs ready for `APIFormatCodec.importData`.
public enum APIImportFileResolver {
    /// Safety cap per file (50 MB) so accidentally dropping huge media/archive files cannot exhaust memory.
    public static let maxFileBytes: Int64 = 50 * 1024 * 1024

    /// Maximum number of files expanded across dropped folders in a single drop operation.
    public static let maxExpandedFilesPerDrop: Int = 100

    /// Maximum directory recursion depth when dropping folders.
    public static let maxDirectoryDepth: Int = 5

    /// Extensions that always identify candidate API Studio import files when expanding a folder
    /// or presenting context menu actions.
    public static let knownAPIFileExtensions: Set<String> = [
        "json", "har", "http", "rest", "env", "curl"
    ]

    /// Text/script extensions that may contain cURL/HTTP/JSON payloads when found inside a dropped folder.
    private static let sniffableFolderExtensions: Set<String> = [
        "sh", "txt"
    ]

    /// Directory names skipped during recursive folder expansion.
    private static let ignoredDirectoryNames: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", "__MACOSX",
        ".build", "DerivedData", ".Trash", ".Spotlight-V100"
    ]

    /// Files always skipped during folder expansion.
    private static let ignoredFileNames: Set<String> = [
        ".ds_store", "thumbs.db", "desktop.ini"
    ]

    /// Returns `true` if `url` has a recognized API collection/environment file extension or `.env*` name.
    public static func hasKnownAPIImportExtension(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        guard !name.isEmpty, !ignoredFileNames.contains(name) else { return false }
        if name == ".env" || name.hasPrefix(".env.") || name.hasSuffix(".env") || name.contains(".env.") {
            return true
        }
        return knownAPIFileExtensions.contains(url.pathExtension.lowercased())
    }

    /// Normalizes a local file URL, converting macOS Finder file-reference URLs (`file:///.file/id=...`)
    /// into canonical path-based `file://` URLs so `lastPathComponent` and extensions stay intact.
    public static func normalizeFileURL(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let pathURL = (url as NSURL).filePathURL ?? url
        return pathURL.standardizedFileURL
    }

    /// Resolves dropped or chosen URLs into deduplicated concrete files plus user-facing error messages.
    ///
    /// - Directly dropped individual files are always kept (subject to existence and `maxFileBytes`)
    ///   regardless of extension so extensionless cURL/JSON/HTTP files can still be imported.
    /// - Dropped folders are recursively scanned for known API import formats (plus `.sh`/`.txt` files
    ///   whose header looks like JSON, cURL, or HTTP) while ignoring VCS/build directories and OS junk.
    private struct ResolutionState {
        var collected: [URL] = []
        var seenPaths: Set<String> = []
        var errors: [String] = []
        var hitFileCap: Bool = false
        let maxFileBytes: Int64
        let maxFiles: Int

        mutating func appendFileIfValid(_ fileURL: URL) {
            let key = fileURL.path
            guard !seenPaths.contains(key) else { return }

            if collected.count >= maxFiles {
                hitFileCap = true
                return
            }

            if let sizeError = APIImportFileResolver.validateFileSize(fileURL, maxFileBytes: maxFileBytes) {
                seenPaths.insert(key)
                errors.append(sizeError)
                return
            }

            seenPaths.insert(key)
            collected.append(fileURL)
        }
    }

    public static func resolve(
        urls: [URL],
        maxFileBytes: Int64 = maxFileBytes,
        maxFiles: Int = maxExpandedFilesPerDrop,
        maxDepth: Int = maxDirectoryDepth
    ) -> APIImportFileResolution {
        let fm = FileManager.default
        var state = ResolutionState(maxFileBytes: maxFileBytes, maxFiles: maxFiles)

        for rawURL in urls {
            guard let url = normalizeFileURL(rawURL) else {
                state.errors.append("\(rawURL.absoluteString): Only local files and folders can be imported.")
                continue
            }

            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            let resolvedTarget = url.resolvingSymlinksInPath().standardizedFileURL
            guard fm.fileExists(atPath: resolvedTarget.path) else {
                state.errors.append("\(url.lastPathComponent): File not found.")
                continue
            }

            let values = try? resolvedTarget.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDirectory = values?.isDirectory ?? false
            let isPackage = values?.isPackage ?? false

            if isPackage {
                state.errors.append("\(url.lastPathComponent): Package bundles cannot be imported.")
                continue
            }

            if !isDirectory {
                state.appendFileIfValid(url)
                continue
            }

            // Expand directory recursively with depth and file count guards
            let beforeCount = state.collected.count
            let beforeErrorCount = state.errors.count
            var visitedDirs: Set<String> = []
            collectImportableFiles(
                in: url,
                depth: 0,
                maxDepth: maxDepth,
                fileManager: fm,
                visitedDirs: &visitedDirs,
                state: &state
            )

            if state.collected.count == beforeCount && state.errors.count == beforeErrorCount && !state.hitFileCap {
                state.errors.append("\(url.lastPathComponent): No supported API files found in folder.")
            }
        }

        if state.hitFileCap {
            state.errors.append("Import limit reached: only the first \(maxFiles) files were processed.")
        }

        return APIImportFileResolution(files: state.collected, errors: state.errors)
    }

    // MARK: - Private Helpers

    private static func validateFileSize(_ url: URL, maxFileBytes: Int64) -> String? {
        let target = url.resolvingSymlinksInPath()
        guard let values = try? target.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else {
            return nil
        }
        if Int64(size) > maxFileBytes {
            let limitMB = max(1, Int(maxFileBytes / (1024 * 1024)))
            return "\(url.lastPathComponent): File exceeds \(limitMB) MB import limit."
        }
        return nil
    }

    private static func collectImportableFiles(
        in directory: URL,
        depth: Int,
        maxDepth: Int,
        fileManager: FileManager,
        visitedDirs: inout Set<String>,
        state: inout ResolutionState
    ) {
        guard depth <= maxDepth, !state.hitFileCap else { return }

        let canonicalDir = directory.resolvingSymlinksInPath().standardizedFileURL.path
        guard visitedDirs.insert(canonicalDir).inserted else { return }

        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isRegularFileKey],
            options: []
        ) else {
            return
        }

        let sortedEntries = entries.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        for entry in sortedEntries {
            if state.hitFileCap { return }
            let name = entry.lastPathComponent
            let lowerName = name.lowercased()
            if ignoredFileNames.contains(lowerName) { continue }

            let resolvedEntry = entry.resolvingSymlinksInPath().standardizedFileURL
            let values = try? resolvedEntry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDir = values?.isDirectory ?? false
            let isPackage = values?.isPackage ?? false

            if isPackage { continue }

            if isDir {
                if name.hasPrefix(".") || ignoredDirectoryNames.contains(name) {
                    continue
                }
                if depth < maxDepth {
                    collectImportableFiles(
                        in: entry,
                        depth: depth + 1,
                        maxDepth: maxDepth,
                        fileManager: fileManager,
                        visitedDirs: &visitedDirs,
                        state: &state
                    )
                }
            } else if shouldIncludeFolderFile(entry) {
                state.appendFileIfValid(entry.standardizedFileURL)
            }
        }
    }

    private static func shouldIncludeFolderFile(_ url: URL) -> Bool {
        if hasKnownAPIImportExtension(url) {
            return true
        }
        let ext = url.pathExtension.lowercased()
        guard sniffableFolderExtensions.contains(ext) else { return false }
        return looksLikeAPIImportTextHeader(url)
    }

    /// Reads at most the first 2 KB of a `.sh`/`.txt` file inside a dropped folder to check whether
    /// it looks like JSON, cURL, or an HTTP request file, avoiding noisy errors on README.txt etc.
    private static func looksLikeAPIImportTextHeader(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 2048), !data.isEmpty,
              let text = String(data: data, encoding: .utf8) else {
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return true
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("curl ") || lower.contains("\ncurl ") {
            return true
        }
        for line in trimmed.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("#") || l.hasPrefix("//") || l.hasPrefix("@") { continue }
            for verb in ["GET ", "POST ", "PUT ", "PATCH ", "DELETE ", "HEAD ", "OPTIONS "] {
                if l.uppercased().hasPrefix(verb) { return true }
            }
            break
        }
        return false
    }
}
