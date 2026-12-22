import UIKit
import Social
import UniformTypeIdentifiers

/// Native iOS Share Extension for Trimqa.
/// Saves shared URL / text / images / video / PDF to App Group `group.com.workspace180.social`
/// and launches the host app via `workspace180://share-intake`.
/// NOTE: Add this target in Xcode on macOS with App Groups capability enabled for release builds.
final class ShareViewController: UIViewController {
    private let appGroupId = "group.com.workspace180.social"
    private let hostScheme = "workspace180://share-intake"

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        handleShare()
    }

    private func handleShare() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finish()
            return
        }
        var texts: [String] = []
        var filePaths: [[String: String]] = []
        let group = DispatchGroup()
        let containerUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId)
        let dir = containerUrl?.appendingPathComponent("shared_intake", isDirectory: true)
        if let dir = dir {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { val, _ in
                        if let url = val as? URL { texts.append(url.absoluteString) }
                        group.leave()
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { val, _ in
                        if let s = val as? String { texts.append(s) }
                        group.leave()
                    }
                } else if let mediaType = [UTType.movie, UTType.image, UTType.pdf].first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) {
                    group.enter()
                    provider.loadFileRepresentation(forTypeIdentifier: mediaType.identifier) { tempUrl, _ in
                        if let tempUrl = tempUrl, let dir = dir {
                            let dest = dir.appendingPathComponent("ios_\(UUID().uuidString)_\(tempUrl.lastPathComponent)")
                            try? FileManager.default.copyItem(at: tempUrl, to: dest)
                            filePaths.append([
                                "path": dest.path,
                                "name": tempUrl.lastPathComponent,
                                "mimeType": mediaType.preferredMIMEType ?? "application/octet-stream",
                            ])
                        }
                        group.leave()
                    }
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if let defaults = UserDefaults(suiteName: self.appGroupId) {
                defaults.set([
                    "text": joined,
                    "files": filePaths,
                    "receivedAtMs": Int64(Date().timeIntervalSince1970 * 1000),
                ], forKey: "pending_share_payload")
                defaults.synchronize()
            }
            if let url = URL(string: self.hostScheme) {
                var responder: UIResponder? = self
                while responder != nil {
                    if let app = responder as? UIApplication {
                        app.open(url, options: [:], completionHandler: nil)
                        break
                    }
                    responder = responder?.next
                }
            }
            self.finish()
        }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
