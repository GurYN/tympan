import AppKit
import SwiftUI

/// The look of Tympan's windows: a dark surface tinted with the violet of the icon.
enum Theme {
  static let background = Color(red: 0.075, green: 0.063, blue: 0.118)
  static let sidebar = Color(red: 0.098, green: 0.082, blue: 0.153)
  static let surface = Color(red: 0.137, green: 0.118, blue: 0.204)
  static let surfaceRaised = Color(red: 0.176, green: 0.153, blue: 0.259)
  static let stroke = Color.white.opacity(0.08)

  static let accent = Color(red: 0.608, green: 0.482, blue: 1)
  static let accentDeep = Color(red: 0.427, green: 0.29, blue: 0.91)
  static let danger = Color(red: 1, green: 0.42, blue: 0.478)

  /// One colour per speaker, the same in the transcript and in the speakers panel.
  static func speaker(_ number: Int) -> Color {
    let palette = [
      accent, Color(red: 0.36, green: 0.82, blue: 0.76), Color(red: 1, green: 0.69, blue: 0.36),
      Color(red: 0.98, green: 0.52, blue: 0.72), Color(red: 0.55, green: 0.8, blue: 0.4),
      Color(red: 0.45, green: 0.7, blue: 1),
    ]
    return palette[(max(number, 1) - 1) % palette.count]
  }

  static let text = Color.white.opacity(0.93)
  static let textSecondary = Color.white.opacity(0.6)
  static let textTertiary = Color.white.opacity(0.38)

  static let gradient = LinearGradient(
    colors: [accent, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)

  static let radius: CGFloat = 10
}

/// The main action of a screen: filled with the violet gradient.
struct PrimaryButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 14)
      .frame(height: 34)
      .background(Theme.gradient, in: RoundedRectangle(cornerRadius: Theme.radius))
      .overlay(
        RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(.white.opacity(0.16))
      )
      .shadow(color: Theme.accentDeep.opacity(0.45), radius: 10, y: 4)
      .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
      .scaleEffect(configuration.isPressed ? 0.98 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

/// A quiet action: a rounded tile that lights up under the pointer.
struct TileButtonStyle: ButtonStyle {
  var tint: Color = Theme.text
  @Environment(\.isEnabled) private var isEnabled
  @State private var isHovered = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12.5, weight: .medium))
      .foregroundStyle(tint)
      .padding(.horizontal, 11)
      .frame(height: 30)
      .background(
        isHovered || configuration.isPressed ? Theme.surfaceRaised : Theme.surface,
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
      .opacity(isEnabled ? 1 : 0.35)
      .onHover { isHovered = $0 }
      .animation(.easeOut(duration: 0.12), value: isHovered)
  }
}

/// A small label in a capsule: a date, a duration, a kind.
struct Chip: View {
  var text: String
  var symbol: String?
  var tint: Color = Theme.textSecondary

  var body: some View {
    HStack(spacing: 5) {
      if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
      Text(text)
    }
    .font(.system(size: 11.5, weight: .medium))
    .foregroundStyle(tint)
    .padding(.horizontal, 9)
    .frame(height: 22)
    .background(tint.opacity(0.12), in: Capsule())
  }
}

/// A symbol on a tinted rounded square.
struct SymbolBadge: View {
  var symbol: String
  var tint: Color
  var size: CGFloat = 28

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: size * 0.46, weight: .semibold))
      .foregroundStyle(tint)
      .frame(width: size, height: size)
      .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.3))
  }
}

/// A progress bar filled with the violet gradient.
struct GradientProgress: View {
  var fraction: Double

  var body: some View {
    GeometryReader { geometry in
      ZStack(alignment: .leading) {
        Capsule().fill(Color.white.opacity(0.08))
        Capsule()
          .fill(Theme.gradient)
          .frame(width: max(geometry.size.height, geometry.size.width * min(max(fraction, 0), 1)))
      }
    }
    .frame(height: 6)
    .animation(.easeOut(duration: 0.3), value: fraction)
  }
}

/// Gives the window the dark look of the theme, whatever the system appearance, so that its
/// menus and panels match.
struct ThemedWindow: NSViewRepresentable {
  func makeNSView(context: Context) -> NSView { Probe() }
  func updateNSView(_ view: NSView, context: Context) {}

  private final class Probe: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window else { return }
      apply(to: window)
      // SwiftUI finishes setting up the window after this view joins it.
      DispatchQueue.main.async { [weak self] in
        if let window = self?.window { self?.apply(to: window) }
      }
    }

    private func apply(to window: NSWindow) {
      window.appearance = NSAppearance(named: .darkAqua)
      window.backgroundColor = NSColor(Theme.background)
      // The content, and so the dark surface, runs under the title bar.
      window.styleMask.insert(.fullSizeContentView)
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.toolbar = nil
    }
  }
}

extension View {
  /// For the root view of a window: the dark surface, text colour and accent of the theme.
  func themedWindow() -> some View {
    foregroundStyle(Theme.text)
      .tint(Theme.accent)
      .background(Theme.background.ignoresSafeArea())
      .background(ThemedWindow())
      .preferredColorScheme(.dark)
  }
}

/// A row of a list: lit when selected, lighter under the pointer.
struct SelectableRow<Content: View>: View {
  var isSelected: Bool
  @ViewBuilder var content: Content
  @State private var isHovered = false

  var body: some View {
    content
      .padding(.horizontal, 10)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        isSelected
          ? Theme.accent.opacity(0.18) : isHovered ? Color.white.opacity(0.05) : .clear,
        in: RoundedRectangle(cornerRadius: Theme.radius)
      )
      .overlay(
        RoundedRectangle(cornerRadius: Theme.radius)
          .strokeBorder(isSelected ? Theme.accent.opacity(0.45) : .clear)
      )
      .contentShape(RoundedRectangle(cornerRadius: Theme.radius))
      .onHover { isHovered = $0 }
      .animation(.easeOut(duration: 0.12), value: isHovered)
      // For VoiceOver the row is one button, selected or not.
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
  }
}

/// A centred symbol, title and message, for a state with nothing to show.
struct EmptyState: View {
  var symbol: String
  var title: String
  var message: String
  var tint: Color = Theme.textSecondary

  var body: some View {
    VStack(spacing: 10) {
      SymbolBadge(symbol: symbol, tint: tint, size: 44)
      Text(title).font(.system(size: 15, weight: .semibold))
      Text(message)
        .font(.system(size: 12.5))
        .foregroundStyle(Theme.textSecondary)
        .multilineTextAlignment(.center)
    }
    .padding(24)
    .frame(maxWidth: 340)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// A sentence with its symbol on a tinted square.
struct FeatureRow: View {
  var symbol: String
  var text: String
  var tint: Color = Theme.accent

  var body: some View {
    HStack(spacing: 12) {
      SymbolBadge(symbol: symbol, tint: tint, size: 32)
      Text(text)
        .font(.system(size: 13.5))
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
