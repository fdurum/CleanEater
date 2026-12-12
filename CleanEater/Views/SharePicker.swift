import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SharedRestaurants {
    /// The HTML as rich text, for Mail and for RTF on the clipboard.
    var attributedText: NSAttributedString? {
        try? NSAttributedString(
            data: Data(html.utf8),
            options: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue,
            ],
            documentAttributes: nil
        )
    }

    private var rtf: Data? {
        attributedText.flatMap { $0.rtf(from: NSRange(location: 0, length: $0.length), documentAttributes: [:]) }
    }

    /// Puts rich and plain versions on the clipboard; each app pastes the one it supports.
    func copyToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(html, forType: .html)
        if let rtf {
            pasteboard.setData(rtf, forType: .rtf)
        }
        pasteboard.setString(plainText, forType: .string)
    }

    /// The same versions for ⌘C (`onCopyCommand`), richest first.
    var itemProviders: [NSItemProvider] {
        let provider = NSItemProvider()
        let representations: [(UTType, Data?)] = [
            (.html, Data(html.utf8)),
            (.rtf, rtf),
            (.utf8PlainText, Data(plainText.utf8)),
        ]
        for (type, data) in representations {
            guard let data else { continue }
            provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
        }
        return [provider]
    }
}

/// The standard Mac share menu. Mail and Notes get the rich version, with the links behind
/// words (and Mail a subject line); every other service gets the plain text with full URLs.
@MainActor
final class SharePicker: NSObject, NSSharingServicePickerDelegate {
    /// Keeps the picker's delegate alive while the menu is open and a service runs.
    private static var current: SharePicker?

    private let content: SharedRestaurants

    private init(content: SharedRestaurants) {
        self.content = content
    }

    static func show(_ content: SharedRestaurants, relativeTo rect: NSRect, of view: NSView) {
        let delegate = SharePicker(content: content)
        current = delegate
        let picker = NSSharingServicePicker(items: [content.plainText])
        picker.delegate = delegate
        picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    /// For context menus, which have no button to anchor to: opens at the mouse.
    static func showAtMouse(_ content: SharedRestaurants) {
        guard let window = NSApp.keyWindow, let view = window.contentView else { return }
        let point = view.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        show(content, relativeTo: NSRect(x: point.x, y: point.y, width: 1, height: 1), of: view)
    }

    func sharingServicePicker(
        _ sharingServicePicker: NSSharingServicePicker,
        sharingServicesForItems items: [Any],
        proposedSharingServices proposedServices: [NSSharingService]
    ) -> [NSSharingService] {
        guard let rich = content.attributedText else { return proposedServices }
        let mail = NSSharingService(named: .composeEmail)
        let subject = content.subject
        return proposedServices.map { service in
            if let mail, service.title == mail.title {
                return wrapping(service) {
                    mail.subject = subject
                    mail.perform(withItems: [rich])
                }
            }
            if Self.notesTitles.contains(service.title), service.canPerform(withItems: [rich]) {
                return wrapping(service) {
                    service.perform(withItems: [rich])
                }
            }
            return service
        }
    }

    /// The same menu item as `service`, doing `perform` instead.
    private func wrapping(_ service: NSSharingService, perform: @escaping () -> Void) -> NSSharingService {
        NSSharingService(title: service.title, image: service.image, alternateImage: service.alternateImage, handler: perform)
    }

    /// AppKit has no name for the Notes share option, so it's recognised by its title:
    /// the Notes app's name in the user's language, or "Notes".
    private static let notesTitles: Set<String> = {
        var titles: Set<String> = ["Notes"]
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Notes") {
            titles.insert(FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
        }
        return titles
    }()
}

/// A button that opens the share menu beneath itself.
struct ShareButton<Label: View>: View {
    private let content: () -> SharedRestaurants
    private let label: () -> Label

    @State private var anchor = Anchor()

    init(content: @escaping () -> SharedRestaurants, @ViewBuilder label: @escaping () -> Label) {
        self.content = content
        self.label = label
    }

    var body: some View {
        Button {
            if let view = anchor.view, view.window != nil {
                SharePicker.show(content(), relativeTo: view.bounds, of: view)
            } else {
                SharePicker.showAtMouse(content())
            }
        } label: {
            label()
        }
        .background(AnchorView(anchor: anchor))
    }

    /// The AppKit view behind the button, for positioning the menu.
    final class Anchor {
        weak var view: NSView?
    }

    private struct AnchorView: NSViewRepresentable {
        let anchor: Anchor

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            anchor.view = view
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {
            anchor.view = view
        }
    }
}
