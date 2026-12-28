import AppKit
import SwiftUI
import TympanAudio
import TympanCore
import UniformTypeIdentifiers

enum Formatting {
  /// `1:02:03` or `2:03`.
  static func clock(_ seconds: Double) -> String {
    let total = Int(max(seconds, 0).rounded(.down))
    let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
    return hours > 0
      ? String(format: "%d:%02d:%02d", hours, minutes, rest)
      : String(format: "%d:%02d", minutes, rest)
  }

  /// "about 12 s left", "about 3 min left".
  static func remaining(_ seconds: Double) -> String {
    seconds < 60
      ? "about \(max(1, Int(seconds.rounded(.up)))) s left"
      : "about \(Int((seconds / 60).rounded(.up))) min left"
  }
}

enum Clipboard {
  static func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

@MainActor
enum FilePanels {
  /// Asks for audio or video files to transcribe (F2.2), and whether to tell their speakers
  /// apart: a checkbox in the panel, ticked as it was left last time.
  @MainActor
  static func chooseAudioFiles(settings: AppSettings) -> [URL] {
    let panel = NSOpenPanel()
    let speakers = NSButton(
      checkboxWithTitle: "Tell speakers apart, and keep the sound to listen again",
      target: nil, action: nil)
    speakers.state = settings.tellsSpeakersApart ? .on : .off
    let accessory = NSStackView(views: [speakers])
    accessory.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
    panel.accessoryView = accessory
    panel.isAccessoryViewDisclosed = true
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.allowedContentTypes = AudioFileReader.supportedExtensions.sorted().compactMap {
      UTType(filenameExtension: $0)
    }
    panel.message = "Choose audio or video files to transcribe"
    panel.prompt = "Transcribe"
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK else { return [] }
    settings.tellsSpeakersApart = speakers.state == .on
    return panel.urls
  }

  /// Asks where to save the transcript in this format, and writes it (F2.5).
  static func export(_ transcript: Transcript, as format: ExportFormat, suggestedName: String) {
    export(as: format, suggestedName: suggestedName) {
      try TranscriptExporter.render(transcript, as: format)
    }
  }

  /// The same for a translation: the language is added to the name.
  static func export(
    _ translation: ExportedTranslation, as format: ExportFormat, suggestedName: String
  ) {
    export(as: format, suggestedName: suggestedName, suffix: " (\(translation.name))") {
      try TranscriptExporter.render(
        translated: translation.segments, language: translation.language,
        speakerNames: translation.speakerNames, as: format)
    }
  }

  private static func export(
    as format: ExportFormat, suggestedName: String, suffix: String = "",
    render: () throws -> String
  ) {
    let panel = NSSavePanel()
    // Only the extension of a sound file is left out: a title such as "Standup 12.03",
    // given by the user, is kept whole.
    let name = suggestedName as NSString
    let base =
      AudioFileReader.supportedExtensions.contains(name.pathExtension.lowercased())
      ? name.deletingPathExtension : suggestedName
    panel.nameFieldStringValue =
      "\(base.isEmpty ? "transcript" : base)\(suffix).\(format.rawValue)"
    panel.canCreateDirectories = true
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try render().write(to: url, atomically: true, encoding: .utf8)
    } catch {
      NSAlert(error: error).runModal()
    }
  }
}

/// The Export menu of a transcript: one entry per format (F2.5).
struct ExportMenu: View {
  let transcript: Transcript?
  let suggestedName: String
  /// The translation shown: the export is then offered in either language.
  var translation: ExportedTranslation?
  /// Opens the subtitle editor, for a transcribed file: a video with its subtitles in the
  /// picture is made there.
  var subtitleVideo: (() -> Void)?

  var body: some View {
    Menu {
      if let translation {
        Section("Original") { original }
        Section(translation.name) {
          ForEach(ExportFormat.allCases, id: \.self) { format in
            // A translation has no word timings.
            Button(format == .json ? "JSON (.json)" : Self.title(format)) {
              FilePanels.export(translation, as: format, suggestedName: suggestedName)
            }
          }
        }
      } else {
        original
      }
      if let subtitleVideo {
        Divider()
        Button("Video with Subtitles…", action: subtitleVideo)
      }
    } label: {
      Label("Export", systemImage: "square.and.arrow.up")
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(Theme.text)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .tint(Theme.text)
    .padding(.horizontal, 11)
    .frame(height: 30)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
    .opacity(transcript == nil ? 0.35 : 1)
    .disabled(transcript == nil)
    .help("Export the transcript")
  }

  private var original: some View {
    ForEach(ExportFormat.allCases, id: \.self) { format in
      Button(Self.title(format)) {
        if let transcript {
          FilePanels.export(transcript, as: format, suggestedName: suggestedName)
        }
      }
    }
  }

  private static func title(_ format: ExportFormat) -> String {
    switch format {
    case .txt: "Text (.txt)"
    case .srt: "SubRip subtitles (.srt)"
    case .vtt: "WebVTT subtitles (.vtt)"
    case .json: "JSON with word timings (.json)"
    }
  }
}

/// A transcript as timestamped segments; a click copies the segment (F2.4).
///
/// With `onEdit`, a click on a speaker's name, or a right click on any segment, says who
/// talks from there until the speaker next changes.
struct SegmentList: View {
  let transcript: Transcript
  /// Called with the corrected transcript; nil for a transcript that is not kept.
  var onEdit: ((Transcript) -> Void)?
  /// Set when the recording can be listened to: the segment being heard is lit and kept in
  /// view, and a click on a time plays from there.
  var player: TranscriptPlayer?
  /// Called with a term, what was heard instead, and whether to correct this transcript too;
  /// nil where the glossary cannot be reached.
  var onAddTerm: ((_ term: String, _ heard: String, _ corrects: Bool) -> Void)?
  /// The translation of the sentences that have one, by their text: shown under them.
  var translated: [String: String] = [:]
  /// The sentences being translated: they are lit, and the first is kept in view.
  var beingTranslated: Set<String> = []
  /// What the history is searched for: lit where the transcript or its translation says it,
  /// and the first place is brought into view.
  var searched = ""
  /// The colors chosen for speakers; the others have the color of their turn.
  var speakerColors: [Int: SubtitleColor] = [:]
  @State private var picking: TermPick?
  @State private var segments: [Segment] = []
  @State private var sentences: [Sentence] = []
  /// The index, in the transcript's words, of the first word of each segment.
  @State private var firstWords: [Int] = []
  @State private var copied: Int?

  /// The segment being heard: the last one that started.
  private var heard: Int? {
    guard let player, player.isAvailable, player.isPlaying || player.time > 0 else { return nil }
    return segments.lastIndex { $0.start <= player.time + 0.05 }
  }

  /// Brings the first line that says what is searched into view.
  private func showFound(_ proxy: ScrollViewProxy) {
    guard !searched.isEmpty else { return }
    let says = { (text: String) in !SearchHighlight.ranges(of: searched, in: text).isEmpty }
    let inTranslation = sentences.first { translated[$0.text].map(says) == true }?.segments.last
    let inText = segments.firstIndex { says($0.text) }
    guard let found = [inText, inTranslation].compactMap({ $0 }).min() else { return }
    proxy.scrollTo(found, anchor: .center)
  }

  /// The segments of the sentences being translated.
  private var atWork: Set<Int> {
    guard !beingTranslated.isEmpty else { return [] }
    return sentences.reduce(into: []) { found, sentence in
      if beingTranslated.contains(sentence.text) { found.formUnion(sentence.segments) }
    }
  }

  var body: some View {
    ScrollViewReader { proxy in
      list.onChange(of: heard) {
        guard let heard, player?.isPlaying == true else { return }
        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(heard, anchor: .center) }
      }
      .onChange(of: segments) { showFound(proxy) }
      .onChange(of: searched) { showFound(proxy) }
      .onChange(of: atWork.min()) {
        guard let first = atWork.min() else { return }
        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(first, anchor: .center) }
      }
    }
  }

  private var list: some View {
    // A sentence cut into several segments has its translation under the last one.
    var under: [Int: String] = [:]
    var dimmed: Set<Int> = []
    let working = atWork
    if !translated.isEmpty {
      for sentence in sentences {
        // A sentence said in the language asked for is its own translation: shown once.
        guard let text = translated[sentence.text], text != sentence.text else { continue }
        under[sentence.segments.upperBound - 1] = text
        dimmed.formUnion(sentence.segments)
      }
    }
    return ScrollView {
      LazyVStack(alignment: .leading, spacing: 2) {
        ForEach(segments.indices, id: \.self) { index in
          let speaker = segments[index].speaker
          let isEditable = onEdit != nil && firstWords.indices.contains(index)
          SegmentRow(
            segment: segments[index],
            translation: under[index], isTranslated: dimmed.contains(index),
            searched: searched,
            isHeard: heard == index, isBeingTranslated: working.contains(index),
            play: player?.isAvailable == true
              ? { player?.play(from: segments[index].start) } : nil,
            // Named where the speaker changes.
            speaker: index > 0 && segments[index - 1].speaker == speaker ? nil : speaker,
            speakerName: speaker.map(transcript.name) ?? "",
            speakerColor: speaker.map { Theme.speaker($0, chosen: speakerColors) } ?? Theme.text,
            isCopied: copied == index,
            copy: {
              Clipboard.copy(segments[index].text)
              copied = index
              Task {
                try? await Task.sleep(for: .seconds(1.2))
                if copied == index { copied = nil }
              }
            },
            addTerm: onAddTerm == nil
              ? nil : { picking = TermPick(id: index, words: words(of: index)) },
            speakerChoices: {
              if isEditable { speakerChoices(fromWord: firstWords[index], current: speaker) }
            }
          )
          .id(index)
          .contextMenu {
            if onAddTerm != nil {
              Button("Add to Glossary…") {
                picking = TermPick(id: index, words: words(of: index))
              }
            }
            if isEditable {
              Menu("Speaker From Here") {
                speakerChoices(fromWord: firstWords[index], current: speaker)
              }
            }
          }
        }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 14)
    }
    .task(id: transcript) {
      (segments, firstWords) = Self.segments(of: transcript)
      sentences = Sentences.sentences(of: segments)
      copied = nil
    }
    .sheet(item: $picking) { pick in
      GlossarySheet(words: pick.words, canCorrect: true) { term, heard, corrects in
        onAddTerm?(term, heard, corrects)
      }
    }
  }

  /// The words of a segment, as the transcript has them.
  private func words(of index: Int) -> [String] {
    guard firstWords.indices.contains(index) else {
      return segments[index].text.split(whereSeparator: \.isWhitespace).map(String.init)
    }
    let end =
      firstWords.indices.contains(index + 1) ? firstWords[index + 1] : transcript.words.count
    return transcript.words[firstWords[index]..<end].map(\.text)
  }

  /// The other speakers, then someone new.
  @ViewBuilder private func speakerChoices(fromWord word: Int, current: Int?) -> some View {
    let others = transcript.speakers.filter { $0 != current }
    ForEach(others, id: \.self) { speaker in
      Button(transcript.name(of: speaker)) { edit { $0.setSpeaker(speaker, fromWord: word) } }
    }
    if !others.isEmpty { Divider() }
    Button("New Speaker") { edit { $0.setSpeaker(nil, fromWord: word) } }
  }

  private func edit(_ change: (inout Transcript) -> Void) {
    var changed = transcript
    change(&changed)
    if changed != transcript { onEdit?(changed) }
  }

  static func segments(of transcript: Transcript) -> ([Segment], [Int]) {
    let segments = SubtitleSegmenter.segments(from: transcript.words, limits: .reading)
    if segments.isEmpty, !transcript.text.isEmpty {
      // No words, so no times: the text alone, a sentence a line.
      var lines: [Segment] = []
      var line = ""
      for word in transcript.text.split(whereSeparator: \.isWhitespace) {
        line += line.isEmpty ? String(word) : " " + word
        if let last = word.last, ".?!…".contains(last) {
          lines.append(Segment(text: line, start: 0, end: 0))
          line = ""
        }
      }
      if !line.isEmpty { lines.append(Segment(text: line, start: 0, end: 0)) }
      return (lines, [])
    }
    return (
      segments,
      SubtitleSegmenter.ranges(of: transcript.words, limits: .reading).map(\.lowerBound)
    )
  }
}

/// One timestamped segment; a click copies it. Where the speaker changes, their name sits
/// above the text: a menu that gives the passage to someone else.
private struct SegmentRow<Choices: View>: View {
  let segment: Segment
  /// The segment in another language, shown under it.
  let translation: String?
  /// True when the segment is part of a translated sentence: the original steps back.
  let isTranslated: Bool
  /// What the history is searched for, lit in the text.
  var searched = ""

  /// A text with what is searched lit in it.
  private func lit(_ text: String) -> AttributedString {
    var lit = AttributedString(text)
    guard !searched.isEmpty else { return lit }
    for found in SearchHighlight.ranges(of: searched, in: text) {
      guard let range = Range(found, in: lit) else { continue }
      lit[range].backgroundColor = Theme.accent.opacity(0.45)
      lit[range].foregroundColor = .white
    }
    return lit
  }
  /// True while this segment is being listened to.
  let isHeard: Bool
  /// True while this segment is being translated: marked on its side, unlike the one heard.
  let isBeingTranslated: Bool
  /// Plays the recording from this segment; nil when its sound was not kept.
  let play: (() -> Void)?
  /// Set where the speaker's name is shown.
  let speaker: Int?
  let speakerName: String
  let speakerColor: Color
  let isCopied: Bool
  let copy: () -> Void
  /// Opens the glossary on the words of this segment; nil where there is no glossary.
  let addTerm: (() -> Void)?
  @ViewBuilder let speakerChoices: () -> Choices
  @State private var isHovered = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if speaker != nil {
        Menu {
          speakerChoices()
        } label: {
          HStack(spacing: 6) {
            Circle().fill(speakerColor).frame(width: 7, height: 7)
            Text(speakerName).font(.system(size: 11.5, weight: .semibold))
          }
          .foregroundStyle(speakerColor)
        }
        // A plain button keeps the label's own colour, which a borderless menu tints.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.leading, 74)
        .padding(.top, 10)
        .help("Who talks from here")
      }
      HStack(alignment: .firstTextBaseline, spacing: 14) {
        time
        Button(action: copy) {
          VStack(alignment: .leading, spacing: 5) {
            Text(lit(segment.text))
              .font(.system(size: 14.5))
              .lineSpacing(4)
              .foregroundStyle(isTranslated ? Theme.textSecondary : Theme.text)
            if let translation {
              Text(lit(translation))
                .font(.system(size: 14.5))
                .lineSpacing(4)
                .foregroundStyle(Theme.text)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click to copy this segment")
        if let addTerm {
          Button(action: addTerm) {
            Image(systemName: "character.book.closed")
              .font(.system(size: 12))
              .foregroundStyle(Theme.textSecondary)
          }
          .buttonStyle(.plain)
          .opacity(isHovered ? 1 : 0)
          .help("Add a word of this segment to the glossary")
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(
        isHeard
          ? Theme.accent.opacity(0.16)
          : isBeingTranslated || isHovered ? Color.white.opacity(0.05) : .clear,
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay(alignment: .leading) {
        if isBeingTranslated {
          Capsule().fill(Theme.accent).frame(width: 3).padding(.vertical, 6)
        }
      }
      .onHover { isHovered = $0 }
    }
  }

  /// The time of the segment; with a recording, a button that plays from there.
  @ViewBuilder private var time: some View {
    let label = Group {
      if isCopied {
        Text("Copied")
      } else if play != nil, isHovered || isHeard {
        Label(Formatting.clock(segment.start), systemImage: "play.fill")
          .labelStyle(.titleAndIcon)
      } else {
        Text(Formatting.clock(segment.start))
      }
    }
    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
    .foregroundStyle(isCopied || isHeard ? Theme.accent : Theme.textTertiary)
    .frame(width: 50, alignment: .trailing)
    if let play {
      Button(action: play) { label.contentShape(Rectangle()) }
        .buttonStyle(.plain)
        .help("Listen from here")
    } else {
      label
    }
  }
}
