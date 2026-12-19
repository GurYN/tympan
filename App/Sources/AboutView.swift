import SwiftUI

/// Version, licence and the attribution the model's licence requires (PRD, section 7).
struct AboutView: View {
  private var version: String {
    let info = Bundle.main.infoDictionary
    let short = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return "Version \(short) (\(build))"
  }

  @State private var showsAcknowledgements = false

  /// The licences of what Tympan includes, shipped in the bundle.
  private static let acknowledgements: String =
    Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt")
    .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

  var body: some View {
    VStack(spacing: 10) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .frame(width: 104, height: 104)
        .shadow(color: Theme.accentDeep.opacity(0.6), radius: 28, y: 10)
        .accessibilityHidden(true)
      Text("Tympan").font(.system(size: 28, weight: .bold))
      Chip(text: version)
      Text("Local speech-to-text for macOS.\nNothing you say leaves this Mac.")
        .font(.system(size: 13.5))
        .foregroundStyle(Theme.textSecondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)

      VStack(alignment: .leading, spacing: 8) {
        Text("Tympan is open source, released under the MIT License.")
        Text(
          "Speech model: Phonon-2.5 by Fermion Research, derived from NVIDIA's Parakeet TDT 0.6B "
            + "v3, used under the CC-BY-4.0 licence."
        )
        .fixedSize(horizontal: false, vertical: true)
      }
      .font(.system(size: 12.5))
      .foregroundStyle(Theme.textSecondary)
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
      .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.stroke))
      .padding(.top, 10)

      HStack(spacing: 10) {
        Button {
          Support.open()
        } label: {
          Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
        }
        .buttonStyle(PrimaryButtonStyle())
        .help("Tympan is free. If it is useful to you, you can support its development.")
        Button("Acknowledgements…") { showsAcknowledgements = true }
          .buttonStyle(TileButtonStyle())
      }
      .padding(.top, 8)
    }
    .padding(.horizontal, 28)
    .padding(.bottom, 28)
    .padding(.top, 34)
    .frame(width: 440)
    .themedWindow()
    .sheet(isPresented: $showsAcknowledgements) {
      VStack(spacing: 0) {
        ScrollView {
          Text(Self.acknowledgements)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(Theme.textSecondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        Divider()
        HStack {
          Spacer()
          Button("Done") { showsAcknowledgements = false }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
        .padding(12)
      }
      .frame(width: 620, height: 480)
      .background(Theme.background)
    }
  }
}

/// Where to support the development of Tympan.
enum Support {
  static let url = URL(string: "https://buymeacoffee.com/vincidev")

  /// Opens the donation page in the browser.
  @MainActor static func open() {
    if let url { NSWorkspace.shared.open(url) }
  }
}
