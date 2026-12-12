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

/// The standard Mac share menu. Every service gets the plain text with full URLs, except
/// Mail, which gets the rich version with the links behind words and a subject line.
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
        guard let mail = NSSharingService(named: .composeEmail), let rich = content.attributedText else {
            return proposedServices
        }
        let subject = content.subject
        return proposedServices.map { service in
            guard service.title == mail.title else { return service }
            return NSSharingService(title: service.title, image: service.image, alternateImage: service.alternateImage) {
                mail.subject = subject
                mail.perform(withItems: [rich])
            }
        }
    }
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
