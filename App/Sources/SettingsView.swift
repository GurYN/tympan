import KeyboardShortcuts
import SwiftUI
import TympanAudio

/// Settings, one tab per subject (PRD, section 7).
struct SettingsView: View {
  @Bindable var model: AppModel
  @State private var devices: [AudioInputDevice] = []

  var body: some View {
    TabView {
      Tab("General", systemImage: "gearshape") { generalTab }
      Tab("Dictation", systemImage: "mic") { dictationTab }
      Tab("Model", systemImage: "cpu") { modelTab }
    }
    .frame(width: 520)
    .task {
      while !Task.isCancelled {
        devices = AudioDevices.inputDevices()
        model.refreshPermissions()
        model.refreshEngineSummary()
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  private var generalTab: some View {
    Form {
      Section {
        Toggle("Open Tympan at login", isOn: $model.settings.launchAtLogin)
        if let error = model.settings.launchAtLoginError {
          Text(error).foregroundStyle(.red)
        }
      }
    }
    .settingsPage()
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

      Section("Microphone") {
        Picker("Input", selection: $model.settings.microphoneUID) {
          Text("System default").tag("")
          ForEach(devices) { Text($0.name).tag($0.uid) }
          if !model.settings.microphoneUID.isEmpty
            && !devices.contains(where: { $0.uid == model.settings.microphoneUID })
          {
            Text("Disconnected microphone").tag(model.settings.microphoneUID)
          }
        }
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

  private var modelTab: some View {
    Form {
      Section {
        LabeledContent("Status") { modelStatus }
        if let summary = model.engineSummary {
          LabeledContent("Model", value: summary.name)
        }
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
              + "waits for a window that is still being prepared."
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
      Text("Not installed")
    case .downloading(let fraction):
      Text("Downloading: \(Int(fraction * 100)) %")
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
  fileprivate func settingsPage() -> some View {
    formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
  }
}
