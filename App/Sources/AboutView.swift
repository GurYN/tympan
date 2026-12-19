import SwiftUI

/// Version, licence and the attribution the model's licence requires (PRD, section 7).
struct AboutView: View {
  private var version: String {
    let info = Bundle.main.infoDictionary
    let short = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return "Version \(short) (\(build))"
  }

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
    }
    .padding(28)
    .frame(width: 420)
  }
}
