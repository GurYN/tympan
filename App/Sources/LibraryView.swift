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

  @State private var query = ""
  @State private var summaries: [HistorySummary] = []
  @State private var entry: HistoryEntry?
  @State private var isDropTargeted = false
  @State private var isConfirmingDeleteAll = false
  @State private var notice: String?

  private var files: FileTranscriptionCenter { model.files }
  private var history: HistoryCenter { model.history }

  private struct ReloadKey: Equatable {
    var query: String
    var revision: Int
  }

  private struct EntryKey: Equatable {
    var selection: LibraryItem?
    var revision: Int
  }

  var body: some View {
    @Bindable var files = model.files
    NavigationSplitView {
      List(selection: $files.selection) {
        if !files.jobs.isEmpty {
          Section("Queue") {
            ForEach(files.jobs) { job in
              JobRow(job: job)
                .tag(LibraryItem.job(job.id))
                .contextMenu {
                  Button(job.isFinished ? "Remove" : "Cancel") {
                    if job.isFinished { files.remove(job.id) } else { files.cancel(job.id) }
                  }
                }
            }
          }
        }
        Section(files.jobs.isEmpty ? "" : "History") {
          ForEach(summaries) { summary in
            SummaryRow(summary: summary)
              .tag(LibraryItem.entry(summary.id))
              .contextMenu {
                Button("Delete", role: .destructive) { history.delete(id: summary.id) }
              }
          }
        }
      }
      .searchable(text: $query, placement: .sidebar, prompt: "Search the history")
      .navigationSplitViewColumnWidth(min: 250, ideal: 310, max: 440)
      .overlay {
        if summaries.isEmpty && files.jobs.isEmpty { emptyList }
      }
      .safeAreaInset(edge: .bottom) {
        if let notice {
          Text(notice)
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
        }
      }
    } detail: {
      detail
    }
    .frame(minWidth: 800, minHeight: 480)
    .overlay {
      if isDropTargeted {
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(.tint, lineWidth: 3)
          .padding(4)
          .allowsHitTesting(false)
      }
    }
    .dropDestination(for: URL.self) { urls, _ in
      add(urls)
      return true
    } isTargeted: {
      isDropTargeted = $0
    }
    .toolbar { toolbar }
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
        return
      }
      entry = history.entry(id: id)
      // Deleted, or purged by the retention.
      if entry == nil { files.selection = nil }
    }
  }

  // MARK: Actions

  private func add(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    let refused = files.add(urls)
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

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    ToolbarItemGroup {
      Button {
        add(FilePanels.chooseAudioFiles())
      } label: {
        Label("Transcribe Files", systemImage: "plus")
      }
      .help("Choose audio or video files to transcribe")

      Button {
        if let shown = shownTranscript { Clipboard.copy(shown.transcript.text) }
      } label: {
        Label("Copy", systemImage: "doc.on.doc")
      }
      .disabled(shownTranscript == nil)
      .help("Copy the whole transcript")

      ExportMenu(
        transcript: shownTranscript?.transcript, suggestedName: shownTranscript?.name ?? "")

      Button(role: .destructive) {
        deleteSelection()
      } label: {
        Label("Delete", systemImage: "trash")
      }
      .disabled(files.selection == nil)
      .help("Delete this transcription, or take this file out of the queue")

      Menu {
        Button("Delete All History…", role: .destructive) { isConfirmingDeleteAll = true }
          .disabled(summaries.isEmpty && query.isEmpty)
      } label: {
        Label("More", systemImage: "ellipsis.circle")
      }
    }
  }

  // MARK: Left column

  @ViewBuilder private var emptyList: some View {
    if !query.isEmpty {
      ContentUnavailableView.search(text: query)
    } else if let error = history.lastError {
      ContentUnavailableView(
        "History unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
    } else if model.settings.historyRetention == .none {
      ContentUnavailableView(
        "History is off", systemImage: "clock.badge.xmark",
        description: Text("Nothing is kept. Change this in Settings › History."))
    } else {
      ContentUnavailableView(
        "No transcriptions yet", systemImage: "clock",
        description: Text("Dictations and transcribed files appear here."))
    }
  }

  // MARK: Right column

  @ViewBuilder private var detail: some View {
    if let entry {
      transcript(
        entry.transcript, title: Self.title(source: entry.source, name: entry.sourceName),
        subtitle: "\(entry.date.formatted(date: .abbreviated, time: .shortened)) · "
          + "\(Formatting.clock(entry.duration)) of audio")
    } else if let job = files.selectedJob {
      jobDetail(job)
    } else {
      ContentUnavailableView {
        Label("Drop audio or video files here", systemImage: "waveform.badge.plus")
      } description: {
        Text(
          "Tympan reads \(Self.formats). Several files are transcribed one after the other, "
            + "then join the history on the left.")
      } actions: {
        Button("Choose Files…") { add(FilePanels.chooseAudioFiles()) }
      }
    }
  }

  private func transcript(_ transcript: Transcript, title: String, subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(subtitle)
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      .padding(12)
      Divider()
      SegmentList(transcript: transcript)
    }
  }

  @ViewBuilder private func jobDetail(_ job: FileJob) -> some View {
    switch job.state {
    case .waiting:
      ContentUnavailableView(
        "Waiting", systemImage: "clock",
        description: Text("\(job.name) starts when the files before it are done."))
    case .running(let progress):
      VStack(spacing: 14) {
        Text(job.name).font(.headline)
        ProgressView(value: progress.fraction)
          .frame(maxWidth: 360)
        Text(Self.progressLine(progress))
          .font(.callout.monospacedDigit())
          .foregroundStyle(.secondary)
        Button("Cancel") { files.cancel(job.id) }
      }
      .padding()
    case .done(let result):
      if result.text.isEmpty {
        ContentUnavailableView(
          "No speech found", systemImage: "waveform.slash",
          description: Text("\(job.name) contains nothing Tympan could transcribe."))
      } else {
        transcript(
          result, title: job.name,
          subtitle: "\(Formatting.clock(job.duration)) of audio · not kept in the history")
      }
    case .failed(let message):
      ContentUnavailableView(
        "Cannot transcribe this file", systemImage: "exclamationmark.triangle",
        description: Text(message))
    case .cancelled:
      ContentUnavailableView(
        "Cancelled", systemImage: "xmark.circle",
        description: Text("\(job.name) was not transcribed."))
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
    }
  }
}

/// A file in the queue.
private struct JobRow: View {
  let job: FileJob

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 6) {
        Image(systemName: "doc")
          .foregroundStyle(.secondary)
        Text(job.name)
          .fontWeight(.medium)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      Group {
        switch job.state {
        case .waiting:
          Text("Waiting")
        case .running(let progress):
          ProgressView(value: progress.fraction)
          Text(LibraryView.progressLine(progress)).monospacedDigit()
        case .done:
          Text("Done · \(Formatting.clock(job.duration)) · not kept")
        case .failed:
          Text("Failed").foregroundStyle(.red)
        case .cancelled:
          Text("Cancelled")
        }
      }
      .font(.callout)
      .foregroundStyle(.secondary)
    }
    .padding(.vertical, 2)
  }
}

/// A history entry.
private struct SummaryRow: View {
  let summary: HistorySummary

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 6) {
        Image(systemName: symbol)
          .foregroundStyle(.secondary)
        Text(LibraryView.title(source: summary.source, name: summary.sourceName))
          .fontWeight(.medium)
          .lineLimit(1)
          .truncationMode(.middle)
        Spacer(minLength: 4)
        Text(summary.date.formatted(.relative(presentation: .named)))
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Text(summary.preview)
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(2)
    }
    .padding(.vertical, 2)
  }

  private var symbol: String {
    switch summary.source {
    case .dictation: "mic"
    case .file: "doc"
    case .application: "macwindow"
    }
  }
}
