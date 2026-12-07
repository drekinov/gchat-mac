import AppKit
import SwiftUI

/// The AppKit font a run of message text uses, kept next to its SwiftUI `font` so `LinkText` can draw it.
struct MessageFont: Hashable, Sendable {
    enum Weight: Hashable, Sendable { case regular, semibold, bold }

    var weight: Weight = .regular
    var italic = false
    var monospaced = false
    /// nil for the body size.
    var size: CGFloat?

    var font: Font {
        var font: Font = size.map { .system(size: $0, design: monospaced ? .monospaced : .default) } ?? .body
        if size == nil, monospaced { font = font.monospaced() }
        switch weight {
        case .regular: break
        case .semibold: font = font.weight(.semibold)
        case .bold: font = font.bold()
        }
        return italic ? font.italic() : font
    }

    var nsFont: NSFont {
        let base = NSFont.preferredFont(forTextStyle: .body)
        let size = size ?? base.pointSize
        let weight: NSFont.Weight =
            switch weight {
            case .regular: .regular
            case .semibold: .semibold
            case .bold: .bold
            }
        var font: NSFont =
            if monospaced { .monospacedSystemFont(ofSize: size, weight: weight) } else {
                .systemFont(ofSize: size, weight: weight)
            }
        if italic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        return font
    }
}

enum MessageFontAttribute: AttributedStringKey {
    typealias Value = MessageFont
    static let name = "MessageFont"
}

extension AttributedString {
    mutating func setMessageFont(_ font: MessageFont, in range: Range<AttributedString.Index>) {
        self[range].font = font.font
        self[range][MessageFontAttribute.self] = font
    }

    var hasLink: Bool { runs.contains { $0.link != nil } }
}

/// A menu item that a bubble's own right-click menu adds after the text and link items.
struct BubbleMenuItem {
    var title: String
    var destructive = false
    var action: @MainActor () -> Void
}

extension EnvironmentValues {
    @Entry var bubbleMenu: @MainActor () -> [BubbleMenuItem] = { [] }
}

/// Selectable message text. Text with links is drawn by an `NSTextView`, so right-clicking a link offers the
/// system's Open Link and Copy Link; other text stays a SwiftUI `Text`.
struct MessageText: View {
    let text: AttributedString
    /// The colour of text without one of its own.
    var color: Color
    /// The colour links draw in.
    var tint: Color

    var body: some View {
        if text.hasLink {
            LinkText(text: text, color: color, tint: tint)
        } else {
            Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LinkText: NSViewRepresentable {
    let text: AttributedString
    let color: Color
    let tint: Color
    @Environment(\.bubbleMenu) private var bubbleMenu

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.menu = bubbleMenu
        let string = Self.appKit(text, color: NSColor(color))
        view.linkTextAttributes = [.foregroundColor: NSColor(tint), .cursor: NSCursor.pointingHand]
        if context.coordinator.shown != string {
            context.coordinator.shown = string
            view.textStorage?.setAttributedString(string)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
        let width = proposal.width.map { max($0, 1) } ?? .greatestFiniteMagnitude
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        return CGSize(width: ceil(min(used.width, width)), height: ceil(used.height))
    }

    static func appKit(_ text: AttributedString, color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let body = MessageFont().nsFont
        for run in text.runs {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: run[MessageFontAttribute.self]?.nsFont ?? body,
                .foregroundColor: run.foregroundColor.map { NSColor($0) } ?? color,
            ]
            if let link = run.link { attributes[.link] = link }
            if let background = run.backgroundColor { attributes[.backgroundColor] = NSColor(background) }
            if run.strikethroughStyle != nil { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if run.underlineStyle != nil { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: String(text[run.range].characters), attributes: attributes))
        }
        return result
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var shown: NSAttributedString?
        var menu: @MainActor () -> [BubbleMenuItem] = { [] }

        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at index: Int) -> NSMenu? {
            let items = self.menu()
            guard !items.isEmpty else { return menu }
            menu.addItem(.separator())
            for item in items {
                let entry = NSMenuItem(title: item.title, action: #selector(run(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = Action(item.action)
                menu.addItem(entry)
            }
            return menu
        }

        @objc private func run(_ sender: NSMenuItem) {
            (sender.representedObject as? Action)?.run()
        }

        private final class Action {
            let run: @MainActor () -> Void
            init(_ run: @escaping @MainActor () -> Void) { self.run = run }
        }
    }
}
