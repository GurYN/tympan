import SwiftUI
import TympanCore

/// The speakers of the transcript shown, beside it: name them, see how much each one talks,
/// and merge two that are the same person.
struct SpeakersPanel: View {
  let transcript: Transcript
  let onEdit: (Transcript) -> Void

  static let width: CGFloat = 250

  var body: some View {
    let time = transcript.speakingTime
    let total = max(time.values.reduce(0, +), 0.001)
    VStack(alignment: .leading, spacing: 0) {
      Text("SPEAKERS")
        .font(.system(size: 10.5, weight: .semibold))
        .kerning(0.8)
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
      ScrollView {
        VStack(spacing: 6) {
          ForEach(transcript.speakers, id: \.self) { speaker in
            SpeakerRow(
              speaker: speaker, name: transcript.speakerNames[speaker] ?? "",
              seconds: time[speaker] ?? 0, share: (time[speaker] ?? 0) / total,
              others: transcript.speakers.filter { $0 != speaker }.map {
                ($0, transcript.name(of: $0))
              },
              rename: { name in edit { $0.renameSpeaker(speaker, to: name) } },
              merge: { other in edit { $0.mergeSpeaker(speaker, into: other) } })
          }
        }
        .padding(.horizontal, 10)
      }
      Text(
        "Type a name to use it everywhere. In the transcript, click a speaker to give the "
          + "passage to someone else, or right-click any line."
      )
      .font(.system(size: 11.5))
      .foregroundStyle(Theme.textTertiary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(16)
    }
    .frame(width: Self.width)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Theme.sidebar.opacity(0.6))
  }

  private func edit(_ change: (inout Transcript) -> Void) {
    var changed = transcript
    change(&changed)
    if changed != transcript { onEdit(changed) }
  }
}

/// One speaker: a colour, a name to type, how much they talk, and a menu to merge them.
private struct SpeakerRow: View {
  let speaker: Int
  let name: String
  let seconds: Double
  let share: Double
  let others: [(number: Int, name: String)]
  let rename: (String) -> Void
  let merge: (Int) -> Void

  @State private var typed = ""
  @FocusState private var isFocused: Bool

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Circle()
        .fill(Theme.speaker(speaker))
        .frame(width: 9, height: 9)
        .padding(.top, 6)
      VStack(alignment: .leading, spacing: 3) {
        TextField(numbered, text: $typed)
          .textFieldStyle(.plain)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(Theme.text)
          .focused($isFocused)
          .onSubmit { commit() }
        Text("\(Formatting.clock(seconds)) · \(Int((share * 100).rounded())) %")
          .font(.system(size: 11.5).monospacedDigit())
          .foregroundStyle(Theme.textSecondary)
      }
      Spacer(minLength: 0)
      if !others.isEmpty {
        Menu {
          Section("Same person as") {
            ForEach(others, id: \.number) { other in
              Button(other.name) { merge(other.number) }
            }
          }
        } label: {
          Image(systemName: "arrow.triangle.merge")
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .tint(Theme.textSecondary)
        .help("Merge with another speaker")
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
    .onAppear { typed = shownName }
    .onChange(of: name) { typed = shownName }
    // Leaving the field keeps what was typed.
    .onChange(of: isFocused) { if !isFocused { commit() } }
  }

  private var numbered: String { "Speaker \(speaker)" }
  private var shownName: String { name.isEmpty ? numbered : name }

  /// "Speaker 2" left as it is, or put back, is no name.
  private func commit() {
    let wanted = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    let chosen = wanted == numbered ? "" : wanted
    if chosen != name { rename(chosen) }
    if chosen.isEmpty { typed = numbered }
  }
}
