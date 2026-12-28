import SwiftUI
import TympanAudio
import TympanCore
import TympanHistory

/// The main window: files in progress and the history in one list, the chosen one on the right
/// (F2, F5).
///
/// A file sits in the queue while it waits or runs. Once transcribed it is a history entry like
/// any dictation, in the same list.
struct LibraryView: View {
  let model: AppModel

  @Environment(\.openWindow) private var openWindow
  @State private var query = ""
  @State private var summaries: [HistorySummary] = []
  @State private var entry: HistoryEntry?
  @State private var isDropTargeted = false
  @State private var isConfirmingDeleteAll = false
  @State private var notice: String?
  @State private var didCopy = false
  @State private var showsSpeakers = true
  private var player: TranscriptPlayer { model.transcriptPlayer }
  @Environment(\.dismissWindow) private var dismissWindow
  /// The segments of the entry shown, as the transcript lists them.
  @State private var entrySegments: [Segment] = []
  /// The language shown under the transcript, when the entry is kept in one.
  @State private var shownLanguage: String?
  @State private var isOnScreen = false
  /// True when the entry shown is a transcribed video: its subtitles can be put on it.
  @State private var hasVideo = false
  /// The title being typed, if any. It lives here, not in the title's own view, so that
  /// choosing another entry keeps what was typed, under the entry it was typed for.
  @State private var renaming: Renaming?

  private struct Renaming {
    var id: Int64
    var original: String
    var draft: String
  }

  private func startRenaming(_ id: Int64, title: String) {
    keepRenaming()
    renaming = Renaming(id: id, original: title, draft: title)
  }

  private func keepRenaming() {
    guard let typed = renaming else { return }
    renaming = nil
    let name = typed.draft.trimmingCharacters(in: .whitespacesAndNewlines)
    if name != typed.original { history.rename(id: typed.id, to: name) }
  }

  private var files: FileTranscriptionCenter { model.files }
  private var history: HistoryCenter { model.history }
  private var translator: Translator { model.translator }

  private struct ReloadKey: Equatable {
    var query: String
    var revision: Int
  }

  private struct EntryKey: Equatable {
    var selection: LibraryItem?
    var revision: Int
  }

  var body: some View {
    HStack(spacing: 0) {
      sidebar
        .frame(width: 310)
        .background(Theme.sidebar)
      Rectangle().fill(Theme.stroke).frame(width: 1)
      VStack(spacing: 0) {
        detailBar
        detail
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .background(Theme.background)
    }
    .ignoresSafeArea()
    .foregroundStyle(Theme.text)
    .tint(Theme.accent)
    .background(ThemedWindow())
    .windowVisibility($isOnScreen)
    .preferredColorScheme(.dark)
    // Wide enough for every button above a transcript, Subtitle Video and Speakers included.
    .frame(minWidth: 960, minHeight: 500)
    .overlay {
      if isDropTargeted {
        RoundedRectangle(cornerRadius: 12)
          .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
          .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
          .padding(6)
          .ignoresSafeArea()
          .allowsHitTesting(false)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      add(urls)
      return true
    } isTargeted: {
      isDropTargeted = $0
    }
    .confirmationDialog("Delete the whole history?", isPresented: $isConfirmingDeleteAll) {
      Button("Delete All", role: .destructive) { history.deleteAll() }
    } message: {
      Text("Every stored transcription is removed from this Mac. This cannot be undone.")
    }
    .task(id: ReloadKey(query: query, revision: history.revision)) {
      summaries = history.summaries(matching: query)
    }
    .task(id: EntryKey(selection: files.selection, revision: history.revision)) {
      guard case .entry(let id) = files.selection else {
        entry = nil
        entrySegments = []
        hasVideo = false
        return
      }
      entry = history.entry(id: id)
      hasVideo = entry.map(history.isVideo) ?? false
      entrySegments = entry.map { SegmentList.segments(of: $0.transcript).0 } ?? []
      // Deleted, or purged by the retention.
      if entry == nil { files.selection = nil }
    }
    .task(id: entry?.id) {
      // The video itself when it is still there, or else the sound kept with the transcript.
      let video = entry.flatMap { history.isVideo($0) ? history.sourceFile(of: $0) : nil }
      player.load(video ?? entry.flatMap { history.audioURL(for: $0.id) })
      // A kept translation comes back with its transcript. One that is being made for
      // another entry goes on, and is kept when it is done.
      // Found by what a translation says: that translation is the one shown.
      let found = entry.flatMap { history.translations(of: $0.id, matching: query).first }
      shownLanguage =
        translator.language(of: entry?.id) ?? found
        ?? entry?.translations.keys.min { Translator.name(of: $0) < Translator.name(of: $1) }
    }
    .onDisappear {
      player.pause()
      dismissWindow(id: WindowID.video)
    }
    // The translator asks a window for a session when macOS has a language to download.
    .onAppear { translator.windows += 1 }
    .onDisappear { translator.windows -= 1 }
    .onChange(of: entry?.id) { old, _ in translator.forgetFailure(of: old) }
    .translationTask(translator.configuration) { session in
      await translator.run(session)
    }
  }

  // MARK: Left column

  /// Everything the list shows, in order: the queue, then the history.
  private var items: [LibraryItem] {
    files.jobs.map { .job($0.id) } + summaries.map { .entry($0.id) }
  }

  private func moveSelection(by step: Int) {
    let items = items
    guard !items.isEmpty else { return }
    let current = files.selection.flatMap { items.firstIndex(of: $0) }
    let next =
      current.map { min(max($0 + step, 0), items.count - 1) } ?? (step > 0 ? 0 : items.count - 1)
    files.selection = items[next]
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      // The window buttons sit above the name.
      HStack(spacing: 8) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable()
          .frame(width: 22, height: 22)
        Text("Tympan")
          .font(.system(size: 15, weight: .bold))
        Spacer()
      }
      .padding(.top, 44)
      .padding(.horizontal, 16)

      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(Theme.textTertiary)
        TextField(
          "Search the history", text: $query,
          prompt: Text("Search the history").foregroundStyle(Theme.textTertiary)
        )
        .textFieldStyle(.plain)
        .font(.system(size: 13))
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textTertiary)
          }
          .buttonStyle(.plain)
          .help("Clear the search")
        }
      }
      .padding(.horizontal, 10)
      .frame(height: 32)
      .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
      .padding(.horizontal, 14)
      .padding(.top, 14)

      Button {
        add(FilePanels.chooseAudioFiles(settings: model.settings))
      } label: {
        Label("Transcribe Files", systemImage: "plus")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(PrimaryButtonStyle())
      .help("Choose audio or video files to transcribe")
      .padding(.horizontal, 14)
      .padding(.top, 10)

      recordButton
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 6)

      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 4) {
            if !files.jobs.isEmpty {
              sectionTitle("Queue")
              ForEach(files.jobs) { job in
                row(.job(job.id)) { JobRow(job: job) }
                  .contextMenu {
                    Button(job.isFinished ? "Remove" : "Cancel") {
                      if job.isFinished { files.remove(job.id) } else { files.cancel(job.id) }
                    }
                  }
              }
            }
            if !summaries.isEmpty {
              sectionTitle("History")
              ForEach(summaries) { summary in
                row(.entry(summary.id)) {
                  SummaryRow(summary: summary, isOnScreen: isOnScreen, translator: translator)
                }
                .contextMenu {
                  Button("Rename") {
                    startRenaming(
                      summary.id,
                      title: Self.title(source: summary.source, name: summary.sourceName))
                    files.selection = .entry(summary.id)
                  }
                  Button("Delete", role: .destructive) { history.delete(id: summary.id) }
                }
              }
            }
          }
          .padding(.horizontal, 10)
          .padding(.bottom, 12)
        }
        .onChange(of: files.selection) { _, selection in
          // A title typed for another entry is kept before this one shows.
          if let typed = renaming, selection != .entry(typed.id) { keepRenaming() }
          if let selection { withAnimation { proxy.scrollTo(selection) } }
        }
      }
      .overlay {
        if summaries.isEmpty && files.jobs.isEmpty { emptyList }
      }
      .focusable()
      .focusEffectDisabled()
      .onKeyPress(.downArrow) {
        moveSelection(by: 1)
        return .handled
      }
      .onKeyPress(.upArrow) {
        moveSelection(by: -1)
        return .handled
      }
      .onKeyPress(.delete) {
        deleteSelection()
        return .handled
      }

      if let notice {
        Text(notice)
          .font(.system(size: 12))
          .foregroundStyle(Theme.textSecondary)
          .padding(10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Theme.surface)
      }
    }
  }

  /// Starts the recording of an application, or stops the one that is running (F3).
  @ViewBuilder private var recordButton: some View {
    let capture = model.capture
    if capture.isActive {
      Button {
        Task { await capture.stop() }
      } label: {
        Label("Stop Recording \(capture.target?.name ?? "")", systemImage: "stop.fill")
          .lineLimit(1)
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(TileButtonStyle(tint: Theme.danger))
      .disabled(capture.state != .recording)
      .help("Stop recording and transcribe")
    } else {
      Button {
        model.openWindow(WindowID.capture)
        WindowPresenter.bringForward()
      } label: {
        Label("Record an Application", systemImage: "record.circle")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(TileButtonStyle())
      .help("Record and transcribe the sound of another application")
    }
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title.uppercased())
      .font(.system(size: 10.5, weight: .semibold))
      .kerning(0.8)
      .foregroundStyle(Theme.textTertiary)
      .padding(.horizontal, 8)
      .padding(.top, 12)
      .padding(.bottom, 2)
  }

  private func row(_ item: LibraryItem, @ViewBuilder content: () -> some View) -> some View {
    SelectableRow(isSelected: files.selection == item, content: content)
      .onTapGesture { files.selection = item }
      // A tap gesture alone gives VoiceOver nothing to press.
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { files.selection = item }
      .id(item)
  }

  // MARK: Actions

  private func add(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    let refused = files.add(urls, tellsSpeakersApart: model.settings.tellsSpeakersApart)
    notice =
      refused == 0
      ? nil
      : "\(refused) file\(refused == 1 ? "" : "s") skipped: Tympan reads \(Self.formats)."
  }

  private static let formats = "wav, mp3, m4a, aac, flac, aiff, mp4 and mov"

  /// The transcript on the right, whether it comes from the queue or from the history.
  private var shownTranscript: (transcript: Transcript, name: String)? {
    if let entry {
      return (entry.transcript, Self.title(source: entry.source, name: entry.sourceName))
    }
    if let job = files.selectedJob, let transcript = job.transcript {
      return (transcript, job.name)
    }
    return nil
  }

  private func deleteSelection() {
    switch files.selection {
    case .entry(let id): history.delete(id: id)
    case .job(let id): files.remove(id)
    case nil: break
    }
  }

  /// The actions on the transcript shown, at the top of the right column.
  private var detailBar: some View {
    HStack(spacing: 8) {
      Spacer()
      Button {
        if let shown = shownTranscript {
          Clipboard.copy(shown.transcript.text)
          flashCopied()
        }
      } label: {
        Label(didCopy ? "Copied" : "Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
          .fixedSize()
      }
      .buttonStyle(TileButtonStyle(tint: didCopy ? Theme.accent : Theme.text))
      .disabled(shownTranscript == nil)
      .help("Copy the whole transcript")

      ExportMenu(
        transcript: shownTranscript?.transcript, suggestedName: shownTranscript?.name ?? "",
        translation: exportedTranslation,
        // Any transcribed file: one that is only sound is asked for its video.
        subtitleVideo: entry.flatMap { entry in
          entry.source == .file && !entry.transcript.words.isEmpty
            ? { openSubtitles(of: entry) } : nil
        })

      TranslateMenu(
        translator: translator,
        kept: entry.map { Array($0.translations.keys) },
        shown: shownLines.isEmpty ? nil : shownLanguage,
        choose: translate,
        copy: {
          guard let exportedTranslation else { return }
          Clipboard.copy(exportedTranslation.segments.map(\.text).joined(separator: "\n"))
          flashCopied()
        },
        showOriginal: { shownLanguage = nil },
        delete: {
          guard let entry, let shownLanguage else { return }
          translator.stop(entry.id, keeping: false)
          history.deleteTranslation(id: entry.id, language: shownLanguage)
          self.shownLanguage = nil
        })

      if let entry, hasVideo, !entry.transcript.words.isEmpty {
        Button {
          openSubtitles(of: entry)
        } label: {
          Label("Subtitle Video", systemImage: "film")
            .fixedSize()
        }
        // The color of files, not the violet of a button that is switched on.
        .buttonStyle(TileButtonStyle(tint: SourceStyle.tint(.file)))
        .help("Open the video in the subtitle editor, and export it with its subtitles")
      }

      if let entry, !entry.transcript.speakers.isEmpty {
        Button {
          showsSpeakers.toggle()
        } label: {
          Label("Speakers", systemImage: "person.2")
            .fixedSize()
        }
        .buttonStyle(TileButtonStyle(tint: showsSpeakers ? Theme.accent : Theme.text))
        .help(showsSpeakers ? "Hide the speakers panel" : "Name and merge the speakers")
      }

      Button(role: .destructive) {
        deleteSelection()
      } label: {
        Image(systemName: "trash")
      }
      .buttonStyle(TileButtonStyle(tint: Theme.danger))
      .disabled(files.selection == nil)
      .help("Delete this transcription, or take this file out of the queue")

      Menu {
        Button("Delete All History…", role: .destructive) { isConfirmingDeleteAll = true }
          .disabled(summaries.isEmpty && query.isEmpty)
      } label: {
        Image(systemName: "ellipsis")
          .frame(width: 30, height: 30)
          .contentShape(Rectangle())
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .tint(Theme.textSecondary)
      .help("More")
    }
    .padding(.horizontal, 16)
    .frame(height: 52)
  }

  /// Opens the subtitle editor of an entry, in the language the transcript is shown in.
  private func openSubtitles(of entry: HistoryEntry) {
    if let shownLanguage, !shownLines.isEmpty {
      model.subtitleLanguages[entry.id] = shownLanguage
    }
    // The editor plays the video itself: the one playing here would be heard under it.
    player.pause()
    openWindow(id: WindowID.subtitles, value: entry.id)
    WindowPresenter.bringForward()
  }

  /// The sentences of the entry in the language shown: the ones kept, and the ones that are
  /// being translated.
  private var shownLines: [String: String] {
    guard let entry, let shownLanguage else { return [:] }
    var lines = entry.translations[shownLanguage] ?? [:]
    if translator.workingLanguage(of: entry.id) == shownLanguage {
      lines.merge(translator.lines) { _, new in new }
    }
    return lines
  }

  private var exportedTranslation: ExportedTranslation? {
    guard let entry, let shownLanguage, !shownLines.isEmpty else { return nil }
    return ExportedTranslation(
      language: shownLanguage, name: Translator.name(of: shownLanguage),
      segments: Sentences.translated(entrySegments, lines: shownLines),
      speakerNames: entry.transcript.speakerNames)
  }

  /// Shows the entry in a language, translating the sentences it does not have yet.
  private func translate(into language: Locale.Language) {
    guard let entry else { return }
    let identifier = language.minimalIdentifier
    shownLanguage = identifier
    translator.translate(
      entry: entry.id, segments: entrySegments, into: language,
      leaving: model.settings.glossary.map(\.term),
      kept: { [history] in history.translation(id: entry.id, language: identifier) },
      keep: { [history] lines in
        history.saveTranslation(id: entry.id, language: identifier, lines: lines)
        // Shown at once: the entry is read again a moment later.
        if self.entry?.id == entry.id { self.entry?.translations[identifier] = lines }
      })
  }

  private func flashCopied() {
    didCopy = true
    Task {
      try? await Task.sleep(for: .seconds(1.2))
      didCopy = false
    }
  }

  @ViewBuilder private var emptyList: some View {
    if !query.isEmpty {
      EmptyState(
        symbol: "magnifyingglass", title: "No results", message: "Nothing matches \"\(query)\".")
    } else if let error = history.lastError {
      EmptyState(
        symbol: "exclamationmark.triangle", title: "History unavailable", message: error)
    } else if model.settings.historyRetention == .none {
      EmptyState(
        symbol: "clock.badge.xmark", title: "History is off",
        message: "Nothing is kept. Change this in Settings › History.")
    } else {
      EmptyState(
        symbol: "clock", title: "No transcriptions yet",
        message: "Dictations and transcribed files appear here.")
    }
  }

  // MARK: Right column

  @ViewBuilder private var detail: some View {
    if let entry {
      transcript(
        entry.transcript, title: Self.title(source: entry.source, name: entry.sourceName),
        source: entry.source,
        chips: [
          (entry.date.formatted(date: .abbreviated, time: .shortened), "calendar"),
          (Formatting.clock(entry.duration), "waveform"),
        ],
        // A dictation is one voice: its text stays as it was said.
        onEdit: entry.source == .dictation && entry.transcript.speakers.isEmpty
          ? nil : { history.update(id: entry.id, transcript: $0) },
        rename: TitleEditing(
          draft: renaming?.id == entry.id
            ? Binding(get: { renaming?.draft ?? "" }, set: { renaming?.draft = $0 }) : nil,
          start: {
            startRenaming(
              entry.id, title: Self.title(source: entry.source, name: entry.sourceName))
          },
          keep: keepRenaming,
          cancel: { renaming = nil }),
        onAddTerm: { term, heard, corrects in
          model.settings.glossary.add(term: term, heardAs: heard)
          guard corrects else { return }
          let written = Glossary(model.settings.glossary).apply(to: entry.transcript)
          if written != entry.transcript { history.update(id: entry.id, transcript: written) }
        })
    } else if let job = files.selectedJob {
      jobDetail(job)
    } else {
      dropZone
    }
  }

  /// Shown when nothing is selected: where files are dropped.
  private var dropZone: some View {
    VStack(spacing: 14) {
      Image(systemName: "waveform.badge.plus")
        .font(.system(size: 30, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: 72, height: 72)
        .background(Theme.gradient, in: Circle())
        .shadow(color: Theme.accentDeep.opacity(0.5), radius: 18, y: 8)
      Text("Drop audio or video files here")
        .font(.system(size: 20, weight: .bold))
      Text(
        "Tympan reads \(Self.formats). Several files are transcribed one after the other, "
          + "then join the history on the left."
      )
      .font(.system(size: 13))
      .foregroundStyle(Theme.textSecondary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: 380)
      Button("Choose Files…") { add(FilePanels.chooseAudioFiles(settings: model.settings)) }
        .buttonStyle(PrimaryButtonStyle())
        .padding(.top, 4)
      Toggle(isOn: Bindable(model.settings).tellsSpeakersApart) {
        Text("Tell speakers apart")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(Theme.textSecondary)
      }
      .toggleStyle(.switch)
      .controlSize(.small)
      .tint(Theme.accent)
      .padding(.top, 6)
      .help("Says who talks in the files you add, and keeps their sound to listen again")
    }
    .padding(36)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(
      RoundedRectangle(cornerRadius: 18)
        .strokeBorder(Color.white.opacity(0.1), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
    )
    .padding(.horizontal, 28)
    .padding(.bottom, 28)
  }

  private func transcript(
    _ transcript: Transcript, title: String, source: HistorySource?,
    chips: [(text: String, symbol: String)], onEdit: ((Transcript) -> Void)? = nil,
    rename: TitleEditing? = nil,
    onAddTerm: ((String, String, Bool) -> Void)? = nil
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        if let rename {
          EditableTitle(title: title, editing: rename)
        } else {
          Text(title)
            .font(.system(size: 22, weight: .bold))
            .lineLimit(2)
        }
        HStack(spacing: 6) {
          if let source {
            Chip(
              text: SourceStyle.label(source), symbol: SourceStyle.symbol(source),
              tint: SourceStyle.tint(source))
          }
          ForEach(chips, id: \.text) { chip in
            Chip(text: chip.text, symbol: chip.symbol)
          }
        }
      }
      .padding(.horizontal, 28)
      .padding(.bottom, 16)
      Rectangle().fill(Theme.stroke).frame(height: 1)
      TranslationLine(
        translator: translator, entry: entry?.id,
        shown: shownLines.isEmpty ? nil : shownLanguage,
        missing: shownLines.isEmpty
          ? 0
          : Sentences.missing(in: entrySegments, lines: shownLines))
      // Only a kept transcript has a recording to listen to.
      let listens = onEdit != nil && player.isAvailable
      HStack(spacing: 0) {
        SegmentList(
          transcript: transcript, onEdit: onEdit, player: listens ? player : nil,
          onAddTerm: onAddTerm, translated: shownLines,
          beingTranslated: entry != nil
            && translator.workingLanguage(of: entry?.id) == shownLanguage
            ? translator.atWork : [],
          searched: entry == nil ? "" : query,
          speakerColors: entry?.speakerColors ?? [:])
        if showsSpeakers, let onEdit, !transcript.speakers.isEmpty {
          Rectangle().fill(Theme.stroke).frame(width: 1)
          // A name being typed belongs to this transcript, not to the next one shown.
          SpeakersPanel(
            transcript: transcript, colors: entry?.speakerColors ?? [:], onEdit: onEdit,
            setColor: entry.map { entry in
              { history.setSpeakerColor($1, of: $0, in: entry.id) }
            }
          )
          .id(files.selection)
        }
      }
      if listens {
        Rectangle().fill(Theme.stroke).frame(height: 1)
        PlayerBar(player: player)
      }
    }
  }

  @ViewBuilder private func jobDetail(_ job: FileJob) -> some View {
    switch job.state {
    case .waiting:
      EmptyState(
        symbol: "clock", title: "Waiting",
        message: "\(job.name) starts when the files before it are done.")
    case .running(let progress):
      VStack(spacing: 16) {
        SymbolBadge(symbol: "waveform", tint: Theme.accent, size: 52)
        Text(job.name)
          .font(.system(size: 18, weight: .bold))
          .lineLimit(1)
          .truncationMode(.middle)
        GradientProgress(fraction: progress.fraction)
          .frame(maxWidth: 380)
        Text(job.isTellingSpeakersApart ? "Telling speakers apart…" : Self.progressLine(progress))
          .font(.system(size: 13).monospacedDigit())
          .foregroundStyle(Theme.textSecondary)
        Button("Cancel") { files.cancel(job.id) }
          .buttonStyle(TileButtonStyle())
      }
      .padding(36)
    case .done(let result):
      if result.text.isEmpty {
        EmptyState(
          symbol: "waveform.slash", title: "No speech found",
          message: "\(job.name) contains nothing Tympan could transcribe.")
      } else {
        transcript(
          result, title: job.name, source: nil,
          chips: [
            (Formatting.clock(job.duration), "waveform"),
            ("Not kept in the history", "clock.badge.xmark"),
          ])
      }
    case .failed(let message):
      EmptyState(
        symbol: "exclamationmark.triangle", title: "Cannot transcribe this file",
        message: message, tint: Theme.danger)
    case .cancelled:
      EmptyState(
        symbol: "xmark.circle", title: "Cancelled", message: "\(job.name) was not transcribed.")
    }
  }

  static func progressLine(_ progress: ProgressEstimate) -> String {
    let percent = "\(Int((progress.fraction * 100).rounded())) %"
    guard let remaining = progress.remainingSeconds else { return percent }
    return "\(percent) · \(Formatting.remaining(remaining))"
  }

  static func title(source: HistorySource, name: String) -> String {
    if !name.isEmpty { return name }
    switch source {
    case .dictation: return "Dictation"
    case .file: return "File"
    case .application: return "Application audio"
    case .live: return "Live translation"
    }
  }
}

/// How each kind of transcription is shown.
enum SourceStyle {
  static func symbol(_ source: HistorySource) -> String {
    switch source {
    case .dictation: "mic.fill"
    case .file: "doc.fill"
    case .application: "macwindow"
    case .live: "translate"
    }
  }

  static func tint(_ source: HistorySource) -> Color {
    switch source {
    case .dictation: Theme.accent
    case .file: Color(red: 0.36, green: 0.66, blue: 1)
    case .application: Color(red: 0.24, green: 0.84, blue: 0.69)
    case .live: Color(red: 0.98, green: 0.72, blue: 0.3)
    }
  }

  static func label(_ source: HistorySource) -> String {
    switch source {
    case .dictation: "Dictation"
    case .file: "File"
    case .application: "Application"
    case .live: "Live"
    }
  }
}

/// A file in the queue.
private struct JobRow: View {
  let job: FileJob

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      SymbolBadge(symbol: "doc.fill", tint: SourceStyle.tint(.file))
      VStack(alignment: .leading, spacing: 5) {
        Text(job.name)
          .font(.system(size: 13, weight: .semibold))
          .lineLimit(1)
          .truncationMode(.middle)
        Group {
          switch job.state {
          case .waiting:
            Text("Waiting")
          case .running(let progress):
            GradientProgress(fraction: progress.fraction)
            Text(LibraryView.progressLine(progress)).monospacedDigit()
          case .done:
            Text("Done · \(Formatting.clock(job.duration)) · not kept")
          case .failed:
            Text("Failed").foregroundStyle(Theme.danger)
          case .cancelled:
            Text("Cancelled")
          }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.textSecondary)
      }
    }
  }
}

/// What the title of an entry needs to be renamed: the text being typed, nil when it is not,
/// and what starts, keeps or gives up the typing.
struct TitleEditing {
  var draft: Binding<String>?
  var start: () -> Void
  var keep: () -> Void
  var cancel: () -> Void
}

/// The title of a history entry: a click turns it into a field. Return, leaving the field or
/// choosing another entry keeps what was typed; Escape leaves the title as it was. An empty
/// title brings back the name of its kind, such as "Dictation".
private struct EditableTitle: View {
  let title: String
  let editing: TitleEditing
  @State private var isHovered = false
  @FocusState private var isFocused: Bool

  var body: some View {
    if let draft = editing.draft {
      TextField("Title", text: draft)
        .labelsHidden()
        .textFieldStyle(.plain)
        .font(.system(size: 22, weight: .bold))
        .focused($isFocused)
        .onSubmit(editing.keep)
        .onExitCommand(perform: editing.cancel)
        .onChange(of: isFocused) { if !isFocused { editing.keep() } }
        .onAppear { isFocused = true }
    } else {
      Button(action: editing.start) {
        HStack(alignment: .center, spacing: 10) {
          Text(title)
            .font(.system(size: 22, weight: .bold))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
          // The same small square as the buttons of the bar above.
          Image(systemName: "pencil")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Theme.text)
            .frame(width: 26, height: 26)
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.stroke))
            .opacity(isHovered ? 1 : 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { isHovered = $0 }
      .help("Rename")
    }
  }
}

/// A history entry.
private struct SummaryRow: View {
  let summary: HistorySummary
  /// Whether the window can be seen: the date only follows the clock while it can.
  let isOnScreen: Bool
  let translator: Translator

  /// Shown in place of the date while the entry is translated, or waits to be.
  @ViewBuilder private var translation: some View {
    switch translator.state(of: summary.id) {
    case .working(let language):
      Label("\(Int((translator.share * 100).rounded())) %", systemImage: "translate")
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(Theme.accent)
        .help("Being translated into \(language)")
        .accessibilityLabel("Being translated into \(language)")
    case .stopping:
      Label("Stopping", systemImage: "translate")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Theme.textSecondary)
    case .waiting(let language):
      Label("Waiting", systemImage: "clock")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Theme.textSecondary)
        .help("Waiting to be translated into \(language)")
        .accessibilityLabel("Waiting to be translated into \(language)")
    case .idle, .failed:
      EmptyView()
    }
  }

  private var isTranslated: Bool {
    switch translator.state(of: summary.id) {
    case .working, .stopping, .waiting: true
    case .idle, .failed: false
    }
  }

  private var date: some View {
    Text(summary.date.formatted(.relative(presentation: .named)))
      .font(.system(size: 11))
      .foregroundStyle(Theme.textTertiary)
      .lineLimit(1)
  }

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      SymbolBadge(
        symbol: SourceStyle.symbol(summary.source), tint: SourceStyle.tint(summary.source))
      VStack(alignment: .leading, spacing: 3) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(LibraryView.title(source: summary.source, name: summary.sourceName))
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 4)
          // "5 minutes ago" is only true for a minute: while the window can be seen the text is
          // written again every minute, and once more each time the window comes back.
          if isTranslated {
            translation.labelStyle(.titleAndIcon).lineLimit(1).fixedSize()
          } else if isOnScreen {
            TimelineView(.everyMinute) { _ in
              date
            }
          } else {
            date
          }
        }
        Text(summary.preview)
          .font(.system(size: 12))
          .foregroundStyle(Theme.textSecondary)
          .lineLimit(2)
      }
    }
  }
}
