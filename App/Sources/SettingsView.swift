import KeyboardShortcuts
import SwiftUI
import TympanAudio
import TympanEngine
import TympanHistory

/// Settings, one tab per subject (PRD, section 7).
struct SettingsView: View {
  @Bindable var model: AppModel
  @State private var devices: [AudioInputDevice] = []
  @State private var isConfirmingDeleteAll = false
  @State private var storage: (models: Int64?, history: Int64?) = (nil, nil)

  private enum Page: String, CaseIterable, Identifiable {
    case general = "General"
    case dictation = "Dictation"
    case glossary = "Glossary"
    case history = "History"
    case model = "Model"

    var id: String { rawValue }

    var symbol: String {
      switch self {
      case .general: "gearshape.fill"
      case .dictation: "mic.fill"
      case .glossary: "character.book.closed.fill"
      case .history: "clock.fill"
      case .model: "cpu.fill"
      }
    }
  }

  @State private var page = Page.general

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        ForEach(Page.allCases) { item in
          Button {
            page = item
          } label: {
            VStack(spacing: 5) {
              Image(systemName: item.symbol).font(.system(size: 16, weight: .medium))
              Text(item.rawValue).font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(page == item ? Theme.accent : Theme.textSecondary)
            .frame(width: 84, height: 52)
            .background(
              page == item ? Theme.accent.opacity(0.16) : .clear,
              in: RoundedRectangle(cornerRadius: Theme.radius)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radius))
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.top, 10)
      .padding(.bottom, 8)
      Rectangle().fill(Theme.stroke).frame(height: 1)

      switch page {
      case .general: generalTab
      case .dictation: dictationTab
      case .glossary: GlossarySettings(settings: model.settings)
      case .history: historyTab
      case .model: modelTab
      }
    }
    .frame(width: 540)
    .themedWindow()
    .task(id: model.history.revision) {
      storage = await Self.measureStorage()
    }
    .task {
      while !Task.isCancelled {
        devices = AudioDevices.inputDevices()
        model.refreshPermissions()
        model.models.refreshSummary()
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  private var generalTab: some View {
    Form {
      Section("Startup") {
        Toggle("Open Tympan at login", isOn: $model.settings.launchAtLogin)
        if let error = model.settings.launchAtLoginError {
          Text(error).foregroundStyle(.red)
        }
        Picker("Show in the Dock", selection: $model.settings.dockIcon) {
          ForEach(DockIcon.allCases) { Text($0.title).tag($0) }
        }
        .onChange(of: model.settings.dockIcon) { DockPresence.update() }
        LabeledContent("Welcome window") {
          Button("Show Again") {
            model.openWindow(WindowID.onboarding)
            WindowPresenter.bringForward()
          }
        }
      }

      Section {
        permissionRow(
          "Microphone", detail: "To dictate", isGranted: model.microphoneAuthorized
        ) {
          if MicrophoneCapture.authorization == .notDetermined {
            Task {
              _ = await MicrophoneCapture.requestAccess()
              model.refreshPermissions()
            }
          } else {
            Self.openPrivacySettings("Privacy_Microphone")
          }
        }
        permissionRow(
          "Accessibility", detail: "To paste the text at the cursor",
          isGranted: model.isAccessibilityGranted
        ) {
          TextInserter.requestAccessibility()
          TextInserter.openAccessibilitySettings()
        }
        permissionRow(
          "Screen & System Audio Recording", detail: "To record another application",
          isGranted: model.isScreenRecordingGranted
        ) {
          ApplicationAudioCapture.requestPermission()
          Self.openPrivacySettings("Privacy_ScreenCapture")
        }
      } header: {
        Text("Permissions")
      } footer: {
        Text(
          "macOS asks for each one the first time it is needed. Tympan works without the "
            + "ones you do not use."
        )
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      Section {
        Toggle("Check for updates", isOn: $model.settings.checksForUpdates)
          .onChange(of: model.settings.checksForUpdates) { model.updates.start() }
        LabeledContent(updateStatus) {
          if model.updates.availableVersion != nil {
            HStack {
              if model.updates.notes != nil {
                Button("What's New…") { model.updates.openNotes() }
              }
              Button("Download…") { model.updates.openDownloadPage() }
            }
          } else {
            Button("Check Now") { Task { await model.updates.check() } }
              .disabled(model.updates.state == .checking)
          }
        }
      } header: {
        Text("Updates")
      } footer: {
        Text(
          "Once a day, Tympan reads the current version number from tympan.vincidev.com. "
            + "Nothing is sent, and a new version is never installed by itself."
        )
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .settingsPage()
  }

  private var updateStatus: String {
    switch model.updates.state {
    case .unknown: "Tympan \(UpdateChecker.installedVersion)"
    case .checking: "Checking…"
    case .upToDate: "Tympan \(UpdateChecker.installedVersion) is up to date"
    case .available(let version): "Version \(version) is available"
    case .failed: "The website could not be reached"
    }
  }

  private func permissionRow(
    _ title: String, detail: String, isGranted: Bool, allow: @escaping () -> Void
  ) -> some View {
    LabeledContent {
      if isGranted {
        Label("Allowed", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green)
      } else {
        Button("Allow…", action: allow)
      }
    } label: {
      Text(title)
      Text(detail).foregroundStyle(Theme.textSecondary)
    }
  }

  private static func openPrivacySettings(_ pane: String) {
    let address = "x-apple.systempreferences:com.apple.preference.security?\(pane)"
    if let url = URL(string: address) { NSWorkspace.shared.open(url) }
  }

  private static func bytes(_ count: Int64?) -> String {
    count.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…"
  }

  /// The space the models and the history take on disk.
  private static func measureStorage() async -> (models: Int64?, history: Int64?) {
    await Task.detached(priority: .utility) {
      let manager = FileManager.default
      func size(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
      }
      var models: Int64 = 0
      if let files = manager.enumerator(
        at: ModelLocation.modelsDirectory, includingPropertiesForKeys: [.fileSizeKey])
      {
        while let file = files.nextObject() as? URL { models += size(of: file) }
      }
      let path = HistoryCenter.historyURL.path
      let history = ["", "-wal", "-shm"].reduce(Int64(0)) {
        $0 + size(of: URL(fileURLWithPath: path + $1))
      }
      return (models, history)
    }.value
  }

  private var dictationTab: some View {
    Form {
      Section("Dictation") {
        KeyboardShortcuts.Recorder("Shortcut", name: .dictation)
        Picker("Mode", selection: $model.settings.dictationMode) {
          ForEach(DictationMode.allCases) { Text($0.title).tag($0) }
        }
        Picker("Insertion", selection: $model.settings.insertionMode) {
          ForEach(InsertionMode.allCases) { Text($0.title).tag($0) }
        }
        if model.settings.insertionMode == .paste && !model.isAccessibilityGranted {
          LabeledContent("") {
            VStack(alignment: .leading, spacing: 6) {
              Text("Accessibility access is off: the text is copied, not pasted.")
                .foregroundStyle(.secondary)
              Button("Open Accessibility Settings…") {
                TextInserter.requestAccessibility()
                TextInserter.openAccessibilitySettings()
              }
            }
          }
        }
        Toggle("Play a sound when listening starts and stops", isOn: $model.settings.soundsEnabled)
        Toggle("Show an indicator on screen while dictating", isOn: $model.settings.overlayEnabled)
      }

      Section {
        Picker("Input", selection: $model.settings.microphoneUID) {
          Text("System default").tag("")
          ForEach(devices) { Text($0.name).tag($0.uid) }
          if !model.settings.microphoneUID.isEmpty
            && !devices.contains(where: { $0.uid == model.settings.microphoneUID })
          {
            Text("Disconnected microphone").tag(model.settings.microphoneUID)
          }
        }
        Toggle("Mute the speakers while dictating", isOn: $model.settings.muteSpeakers)
      } header: {
        Text("Microphone")
      } footer: {
        Text(
          "With a video or music playing aloud, the microphone hears the speakers and Tympan "
            + "writes what they say. Muting silences the Mac while you dictate and gives the "
            + "sound back afterwards."
        )
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      if let measurement = model.lastMeasurement {
        Section("Last dictation") {
          Text(summary(of: measurement))
            .foregroundStyle(.secondary)
        }
      }
    }
    .settingsPage()
  }

  private var historyTab: some View {
    Form {
      Section {
        Picker("Keep transcriptions", selection: $model.settings.historyRetention) {
          ForEach(HistoryRetention.allCases) { Text($0.title).tag($0) }
        }
        .onChange(of: model.settings.historyRetention) { model.history.applyRetention() }
        Toggle("Keep dictations", isOn: $model.settings.historyKeepsDictations)
          .disabled(model.settings.historyRetention == .none)
        Toggle("Keep what was said in live translations", isOn: $model.settings.historyKeepsLive)
          .disabled(model.settings.historyRetention == .none)
        LabeledContent("Stored on this Mac") {
          // Read again whenever the history changes.
          let count = model.history.revision >= 0 ? model.history.count : 0
          Text("\(count) transcription\(count == 1 ? "" : "s"), \(Self.bytes(storage.history))")
        }
        Button("Delete All History…", role: .destructive) { isConfirmingDeleteAll = true }
          .disabled(model.history.count == 0)
      } footer: {
        Text(
          model.settings.historyRetention == .none
            ? "Nothing new is kept. What is already stored stays until you delete it."
            : "Transcriptions are kept in a file on this Mac and nowhere else. Without "
              + "\"Keep dictations\", only transcribed files are stored."
        )
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .settingsPage()
    .confirmationDialog("Delete the whole history?", isPresented: $isConfirmingDeleteAll) {
      Button("Delete All", role: .destructive) { model.history.deleteAll() }
    } message: {
      Text("Every stored transcription is removed from this Mac. This cannot be undone.")
    }
  }

  private var modelTab: some View {
    Form {
      Section {
        Picker("Model", selection: modelChoice) {
          ForEach(ModelChoice.allCases) { Text($0.title).tag($0) }
        }
        .disabled(model.isWorking)
        LabeledContent("Status") { modelStatus }
        if model.setup == .missingModel {
          LabeledContent("") {
            Button("Download (\(Self.size(of: model.models.choice)))") {
              Task { await model.models.install() }
            }
          }
        }
        Picker("Unload when unused", selection: $model.settings.unloadAfterMinutes) {
          Text("Never").tag(0)
          ForEach([5, 15, 30, 60], id: \.self) { Text("After \($0) minutes").tag($0) }
        }
        LabeledContent("Models on this Mac") {
          Text(Self.bytes(storage.models))
          Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([ModelLocation.modelsDirectory])
          }
        }
      } footer: {
        Text(
          "One model is loaded at a time. An unloaded model frees its memory and loads again, "
            + "in a few seconds, the next time you dictate or transcribe."
        )
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      if let summary = model.engineSummary {
        Section {
          ForEach(summary.windows) { window in
            LabeledContent("\(window.seconds) seconds") { windowState(window.state) }
          }
          LabeledContent(
            "Longest piece sent to the model", value: "\(summary.maxChunkSeconds.formatted()) s")
        } header: {
          Text("Encoder windows")
        } footer: {
          Text(
            "The Neural Engine prepares each window of the model separately, about a minute and "
              + "a half each the first time. Tympan dictates as soon as the first one is ready and "
              + "cuts speech into pieces that fit the largest window ready, so a dictation never "
              + "waits for a window that is still being prepared. Quitting Tympan while a window "
              + "is being prepared makes that window start over at the next launch."
          )
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .settingsPage()
  }

  /// Where the model stands: downloading, being prepared with the time elapsed, or ready.
  @ViewBuilder private var modelStatus: some View {
    switch model.setup {
    case .ready:
      if let summary = model.engineSummary {
        let seconds = summary.loadSeconds.formatted(.number.precision(.fractionLength(1)))
        Label("Ready, loaded in \(seconds) s", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green)
      } else {
        Text("Ready")
      }
    case .missingModel:
      Text("Not downloaded")
    case .unloaded:
      Text("Unloaded, loads on the next use")
    case .downloading(let fraction):
      HStack(spacing: 8) {
        ProgressView(value: fraction).frame(width: 120)
        Text("\(Int(fraction * 100)) %").monospacedDigit()
      }
    case .preparing:
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        TimelineView(.periodic(from: .now, by: 1)) { context in
          let elapsed = Int(context.date.timeIntervalSince(model.setupStarted ?? context.date))
          Text("Preparing for the Neural Engine… \(max(elapsed, 0)) s")
        }
      }
    case .failed(let message):
      Label(message, systemImage: "exclamationmark.triangle")
        .foregroundStyle(.red)
    }
  }

  @ViewBuilder private func windowState(_ state: AppModel.WindowState) -> some View {
    switch state {
    case .ready:
      Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    case .preparing:
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        Text("Preparing…")
      }
    case .waiting:
      Text("Waiting").foregroundStyle(.secondary)
    }
  }

  private var modelChoice: Binding<ModelChoice> {
    Binding(
      get: { model.models.choice },
      set: { choice in Task { await model.models.select(choice) } })
  }

  private static func size(of choice: ModelChoice) -> String {
    ByteCountFormatter.string(fromByteCount: choice.descriptor.totalSize, countStyle: .file)
  }

  private func summary(of measurement: AppModel.Measurement) -> String {
    let speech = measurement.speechSeconds.formatted(.number.precision(.fractionLength(1)))
    let result =
      switch measurement.outcome {
      case .pasted: "pasted"
      case .copied: "copied"
      case nil: "no text"
      }
    return "\(speech) s of speech, \(result) \(measurement.delayMilliseconds) ms after the end."
  }
}

extension View {
  /// A settings tab: grouped form, as tall as its content.
  func settingsPage() -> some View {
    formStyle(.grouped)
      .scrollContentBackground(.hidden)
      .fixedSize(horizontal: false, vertical: true)
  }
}
