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
    VStack(spacing: 12) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .frame(width: 96, height: 96)
        .accessibilityHidden(true)
      Text("Tympan").font(.title).bold()
      Text(version).foregroundStyle(.secondary)
      Text("Local speech-to-text for macOS. Nothing you say leaves this Mac.")
        .multilineTextAlignment(.center)

      Divider()

      VStack(alignment: .leading, spacing: 6) {
        Text("Tympan is open source, released under the MIT License.")
        Text(
          "Speech model: Phonon-2.5 by Fermion Research, derived from NVIDIA's Parakeet TDT 0.6B "
            + "v3, used under the CC-BY-4.0 licence.")
      }
      .font(.callout)
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 12) {
        Button {
          Support.open()
        } label: {
          Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
        }
        .help("Tympan is free. If it is useful to you, you can support its development.")
        Button("Acknowledgements…") { showsAcknowledgements = true }
      }
    }
    .padding(28)
    .frame(width: 420)
    .sheet(isPresented: $showsAcknowledgements) {
      VStack(spacing: 0) {
        ScrollView {
          Text(Self.acknowledgements)
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        Divider()
        HStack {
          Spacer()
          Button("Done") { showsAcknowledgements = false }
            .keyboardShortcut(.defaultAction)
        }
        .padding(12)
      }
      .frame(width: 620, height: 480)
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
