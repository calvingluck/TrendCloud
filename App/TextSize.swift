import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The app's own text size on the Mac (CN, 2026-12-25): macOS has no text size setting that other apps can use,
/// and SwiftUI's text styles don't grow there. On iPhone and iPad the system's text size does this.
@Observable final class TextSize {
    static let shared = TextSize()
    static let steps: [CGFloat] = [0.85, 1, 1.15, 1.3, 1.5, 1.75, 2, 2.5]
    private static let key = "textScale"

    private(set) var scale: CGFloat {
        didSet { UserDefaults.standard.set(Double(scale), forKey: Self.key) }
    }

    private init() {
        let saved = CGFloat(UserDefaults.standard.double(forKey: Self.key))
        scale = saved > 0 ? min(max(saved, Self.steps[0]), Self.steps[Self.steps.count - 1]) : 1
    }

    private var larger: CGFloat? { Self.steps.first { $0 > scale + 0.01 } }
    private var smaller: CGFloat? { Self.steps.last { $0 < scale - 0.01 } }
    var canGrow: Bool { larger != nil }
    var canShrink: Bool { smaller != nil }
    func grow() { if let larger { set(larger) } }
    func shrink() { if let smaller { set(smaller) } }
    func reset() { set(1) }

    private func set(_ new: CGFloat) {
        scale = new
        AccessibilityNotification.Announcement("Text size \(Int((new * 100).rounded())) percent").post()
    }
}

extension Font {
    /// A text style at the app's text size. Read in a view's body, so the view follows when it changes.
    static func app(_ style: Font.TextStyle) -> Font {
        #if os(macOS)
        let scale = TextSize.shared.scale
        guard scale != 1 else { return .system(style) }
        let (named, weight): (NSFont.TextStyle, Font.Weight) = switch style {
        case .largeTitle: (.largeTitle, .regular)
        case .title: (.title1, .regular)
        case .title2: (.title2, .regular)
        case .title3: (.title3, .regular)
        case .headline: (.headline, .bold)
        case .subheadline: (.subheadline, .regular)
        case .callout: (.callout, .regular)
        case .footnote: (.footnote, .regular)
        case .caption: (.caption1, .regular)
        case .caption2: (.caption2, .medium)
        default: (.body, .regular)
        }
        return .system(size: NSFont.preferredFont(forTextStyle: named).pointSize * scale, weight: weight)
        #else
        return .system(style)
        #endif
    }
}

extension View {
    /// For each window's content: text without a style of its own follows the text size too.
    func followsTextSize() -> some View {
        #if os(macOS)
        modifier(FollowsTextSize())
        #else
        self
        #endif
    }

    /// For a row's label with a symbol.
    func rowLabel() -> some View {
        #if os(macOS)
        modifier(RowLabel())
        #else
        self
        #endif
    }

    /// "Size + −" at the top right of a page (Mac), left of its other buttons.
    func textSizeButtons() -> some View {
        #if os(macOS)
        toolbar {
            ToolbarItem(placement: .primaryAction) { TextSizeButtons() }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
/// The app's text size as the font of text without a style; at the normal size the system's choice stays.
private struct RowText: ViewModifier {
    /// In a list: a hair larger, as lists put their own font back when theirs is the same as the one outside.
    var inList = false
    private let size = TextSize.shared
    func body(content: Content) -> some View {
        let font: Font? = size.scale == 1 ? nil
            : .system(size: NSFont.preferredFont(forTextStyle: .body).pointSize * size.scale + (inList ? 0.01 : 0))
        content.transformEnvironment(\.font) { if let font { $0 = font } }
    }
}

/// The Mac's lists and forms give their rows a font of their own, so these set the app's inside them. They take
/// the place of SwiftUI's in the whole app.
struct List<Rows: View>: View {
    @ViewBuilder var rows: () -> Rows
    var body: some View { SwiftUI.List { rows().modifier(RowText(inList: true)) } }
}
struct Form<Rows: View>: View {
    @ViewBuilder var rows: () -> Rows
    var body: some View { SwiftUI.Form { rows().modifier(RowText(inList: true)) } }
}

/// Lists keep a narrow column for symbols, where larger ones would run into the text.
private struct RowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.foregroundStyle(.tint)
            configuration.title
        }
    }
}
private struct RowLabel: ViewModifier {
    private let size = TextSize.shared
    func body(content: Content) -> some View {
        if size.scale > 1 { content.labelStyle(RowLabelStyle()) } else { content }
    }
}

private struct FollowsTextSize: ViewModifier {
    private let size = TextSize.shared
    func body(content: Content) -> some View {
        content
            .modifier(RowText())
            .controlSize(size.scale >= 1.75 ? .extraLarge : size.scale >= 1.3 ? .large : .regular)   // buttons and pickers
            // ⌘+ without Shift is ⌘= on many keyboards.
            .background { Button("") { size.grow() }.keyboardShortcut("=").opacity(0).accessibilityHidden(true) }
    }
}

private struct TextSizeButtons: View {
    private let size = TextSize.shared
    var body: some View {
        HStack(spacing: 4) {
            Text("Size").font(.system(.body)).foregroundStyle(.secondary).padding(.leading, 8).accessibilityHidden(true)
            Button("Larger Text", systemImage: "plus") { size.grow() }.disabled(!size.canGrow).help("Larger text (⌘+)")
            Button("Smaller Text", systemImage: "minus") { size.shrink() }.disabled(!size.canShrink).help("Smaller text (⌘−)")
        }
        .labelStyle(.iconOnly)
    }
}

/// View › Larger Text, Smaller Text, Actual Size.
struct TextSizeCommands: Commands {
    private let size = TextSize.shared
    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button("Larger Text") { size.grow() }.keyboardShortcut("+").disabled(!size.canGrow)
            Button("Smaller Text") { size.shrink() }.keyboardShortcut("-").disabled(!size.canShrink)
            Button("Actual Size") { size.reset() }.keyboardShortcut("0").disabled(size.scale == 1)
            Divider()
        }
    }
}
#endif
