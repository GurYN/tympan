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
  /// Asks for audio or video files to transcribe (F2.2).
  static func chooseAudioFiles() -> [URL] {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.allowedContentTypes = AudioFileReader.supportedExtensions.sorted().compactMap {
      UTType(filenameExtension: $0)
    }
    panel.message = "Choose audio or video files to transcribe"
    panel.prompt = "Transcribe"
    NSApp.activate(ignoringOtherApps: true)
    return panel.runModal() == .OK ? panel.urls : []
  }

  /// Asks where to save the transcript in this format, and writes it (F2.5).
  static func export(_ transcript: Transcript, as format: ExportFormat, suggestedName: String) {
    let panel = NSSavePanel()
    let base = (suggestedName as NSString).deletingPathExtension
    panel.nameFieldStringValue = "\(base.isEmpty ? "transcript" : base).\(format.rawValue)"
    panel.canCreateDirectories = true
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try TranscriptExporter.render(transcript, as: format)
        .write(to: url, atomically: true, encoding: .utf8)
    } catch {
      NSAlert(error: error).runModal()
    }
  }
}

/// The Export menu of a transcript: one entry per format (F2.5).
struct ExportMenu: View {
  let transcript: Transcript?
  let suggestedName: String

  var body: some View {
    Menu {
      ForEach(ExportFormat.allCases, id: \.self) { format in
        Button(Self.title(format)) {
          if let transcript {
            FilePanels.export(transcript, as: format, suggestedName: suggestedName)
          }
        }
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
struct SegmentList: View {
  let transcript: Transcript
  @State private var segments: [Segment] = []
  @State private var copied: Int?

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 2) {
        ForEach(segments.indices, id: \.self) { index in
          SegmentRow(segment: segments[index], isCopied: copied == index) {
            Clipboard.copy(segments[index].text)
            copied = index
            Task {
              try? await Task.sleep(for: .seconds(1.2))
              if copied == index { copied = nil }
            }
          }
        }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 14)
    }
    .task(id: transcript) {
      segments = Self.segments(of: transcript)
      copied = nil
    }
  }

  static func segments(of transcript: Transcript) -> [Segment] {
    let segments = SubtitleSegmenter.segments(from: transcript.words)
    if segments.isEmpty, !transcript.text.isEmpty {
      return [Segment(text: transcript.text, start: 0, end: 0)]
    }
    return segments
  }
}

/// One timestamped segment; a click copies it.
private struct SegmentRow: View {
  let segment: Segment
  let isCopied: Bool
  let copy: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: copy) {
      HStack(alignment: .firstTextBaseline, spacing: 14) {
        Text(isCopied ? "Copied" : Formatting.clock(segment.start))
          .font(.system(size: 11.5, weight: .medium).monospacedDigit())
          .foregroundStyle(isCopied ? Theme.accent : Theme.textTertiary)
          .frame(width: 50, alignment: .trailing)
        Text(segment.text)
          .font(.system(size: 14.5))
          .lineSpacing(4)
          .foregroundStyle(Theme.text)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(
        isHovered ? Color.white.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 8)
      )
      .contentShape(RoundedRectangle(cornerRadius: 8))
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .help("Click to copy this segment")
  }
}
