import Foundation

/// Safari content blocker. Serves the signed-and-verified rule list the app placed in the
/// App Group (max 150,000 rules per blocker); falls back to the bundled minimal list.
final class ContentBlockerRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = NSExtensionItem()
        let shared = IGShared.url(.safariRules).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let url = shared ?? Bundle.main.url(forResource: "blockerList", withExtension: "json")
        if let url, let attachment = NSItemProvider(contentsOf: url) {
            item.attachments = [attachment]
        }
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }
}
