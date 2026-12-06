import Foundation

/// Serializes name allocation and atomic writes from all editor windows.
actor ImageEditorProjectWriter {
    static let shared = ImageEditorProjectWriter()

    func write(data: Data?, fileName: String, folder: URL, accessURL: URL?, overwrite: Bool) throws -> String {
        let access = accessURL?.startAccessingSecurityScopedResource() ?? false
        defer { if access { accessURL?.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var candidate = fileName
        if !overwrite {
            let base = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            var counter = 1
            while fm.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
                candidate = ext.isEmpty ? "\(base) [\(counter)]" : "\(base) [\(counter)].\(ext)"
                counter += 1
            }
        }
        let destination = folder.appendingPathComponent(candidate)
        if let data {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
        }
        return candidate
    }
}
