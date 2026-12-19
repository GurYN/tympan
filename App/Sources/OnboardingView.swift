import KeyboardShortcuts
import SwiftUI

/// First launch: what Tympan does, the model, the shortcut, then Accessibility (PRD, section 7).
struct OnboardingView: View {
  private enum Step: Int, CaseIterable {
    case welcome
    case model
    case shortcut
    case accessibility
  }

  @Bindable var model: AppModel
  @Environment(\.dismiss) private var dismiss
  @State private var step = Step.welcome

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Group {
        switch step {
        case .welcome: welcome
        case .model: modelStep
        case .shortcut: shortcutStep
        case .accessibility: accessibilityStep
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

      HStack {
        Text("Step \(step.rawValue + 1) of \(Step.allCases.count)")
          .foregroundStyle(.secondary)
        Spacer()
        if step != .welcome {
          Button("Back") { move(-1) }
        }
        Button(step == .accessibility ? "Done" : "Continue") { advance() }
          .keyboardShortcut(.defaultAction)
          .disabled(step == .model && model.setup != .ready)
      }
    }
    .padding(28)
    .frame(width: 540, height: 440)
    .onChange(of: step) { _, newStep in
      model.isOnboardingTestActive = newStep == .shortcut
    }
    .onDisappear { model.isOnboardingTestActive = false }
  }

  private func move(_ offset: Int) {
    if let next = Step(rawValue: step.rawValue + offset) { step = next }
  }

  private func advance() {
    if step == .accessibility {
      model.settings.onboardingCompleted = true
      dismiss()
    } else {
      move(1)
    }
  }

  private func title(_ text: String) -> some View {
    Text(text).font(.title2).bold()
  }

  // MARK: Steps

  private var welcome: some View {
    VStack(alignment: .leading, spacing: 14) {
      title("Welcome to Tympan")
      Text("Tympan turns your voice into text, in any application, from the menu bar.")
      Label("Hold a shortcut, speak, and the text appears at the cursor.", systemImage: "keyboard")
      Label(
        "Everything runs on this Mac. No audio or text ever leaves it.",
        systemImage: "lock.shield")
      Label(
        "The network is used once, to download the speech model.",
        systemImage: "arrow.down.circle")
    }
  }

  private var modelStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      title("Speech model")
      Text(
        "Tympan uses Phonon-2.5, which understands 25 European languages and recognises the "
          + "language as you speak.")

      switch model.setup {
      case .missingModel:
        Text("The model is a 346 MB download, checked against its checksums.")
        Button("Download the Model") {
          Task { await model.models.install() }
        }
      case .downloading(let fraction):
        ProgressView(value: fraction) {
          Text("Downloading: \(Int(fraction * 100)) %")
        }
      case .preparing(let message):
        ProgressView()
          .controlSize(.small)
        Text(message)
        Text(
          "The Neural Engine prepares the model once for this Mac. It takes a minute or two."
        )
        .foregroundStyle(.secondary)
      case .ready, .unloaded:
        Label("The model is ready.", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green)
      case .failed(let message):
        Label(message, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.red)
        Button("Try Again") {
          Task { await model.models.install() }
        }
      }
    }
  }

  private var shortcutStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      title("Dictation shortcut")
      KeyboardShortcuts.Recorder("Shortcut:", name: .dictation)
      Picker("Mode:", selection: $model.settings.dictationMode) {
        ForEach(DictationMode.allCases) { Text($0.title).tag($0) }
      }
      .pickerStyle(.radioGroup)

      Text("Try it: use the shortcut and say a sentence. Escape cancels.")
      TextEditor(text: $model.onboardingText)
        .font(.body)
        .frame(height: 90)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
      Text(testHint)
        .foregroundStyle(.secondary)
    }
  }

  private var testHint: String {
    switch model.status {
    case .listening: "Listening…"
    case .transcribing: "Transcribing…"
    case .error(let message): message
    case .idle:
      model.microphoneAuthorized
        ? "The text you dictate appears above."
        : "macOS will ask for access to the microphone the first time."
    }
  }

  private var accessibilityStep: some View {
    VStack(alignment: .leading, spacing: 14) {
      title("Paste at the cursor")
      Text(
        "To type the text where your cursor is, Tympan simulates Command-V. macOS requires the "
          + "Accessibility permission for that.")

      if model.isAccessibilityGranted {
        Label("Accessibility access is granted.", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green)
      } else {
        Button("Allow Accessibility Access…") {
          TextInserter.requestAccessibility()
        }
        Text("Without it, Tympan copies the text and you paste it yourself.")
          .foregroundStyle(.secondary)
      }

      Picker("Insertion:", selection: $model.settings.insertionMode) {
        ForEach(InsertionMode.allCases) { Text($0.title).tag($0) }
      }
      .pickerStyle(.radioGroup)
    }
    .task {
      while !Task.isCancelled {
        model.refreshPermissions()
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }
}
