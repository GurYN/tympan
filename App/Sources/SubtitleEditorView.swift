import AVFoundation
import AppKit
import SwiftUI
import TympanCore
import TympanSubtitles

/// The subtitle editor: the subtitles on the left, the video in the middle, their look on the
/// right, and the timeline under them.
struct SubtitleEditorView: View {
  @State private var isChoosingExport = false
  let model: AppModel
  let entry: Int64
  @State private var editor: SubtitleEditor?

  var body: some View {
    Group {
      if let editor {
        content(editor)
      } else {
        Color.clear
      }
    }
    .frame(minWidth: 980, minHeight: 700)
    .ignoresSafeArea()
    .foregroundStyle(Theme.text)
    .tint(Theme.accent)
    .background(Theme.background.ignoresSafeArea())
    .background(ThemedWindow())
    .preferredColorScheme(.dark)
    .task {
      guard editor == nil else { return }
      let opened = SubtitleEditor(entry: entry, history: model.history)
      editor = opened
      await opened.open(in: model.subtitleLanguages.removeValue(forKey: entry))
    }
    // Asked for again from the main window while it is open, in another language.
    .onChange(of: model.subtitleLanguages[entry]) {
      guard let language = model.subtitleLanguages.removeValue(forKey: entry) else { return }
      editor?.show(language)
    }
    // The speakers were named or colored in the main window.
    .onChange(of: model.history.revision) { editor?.readSpeakers() }
    .onDisappear { editor?.close() }
    // Quitting does not close the windows first: what was just changed is kept all the same.
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) {
      _ in
      editor?.leaveText()
      editor?.keepNow()
    }
  }

  private func content(_ editor: SubtitleEditor) -> some View {
    VStack(spacing: 0) {
      bar(editor)
      Rectangle().fill(Theme.stroke).frame(height: 1)
      switch editor.stage {
      case .opening:
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
      case .needsVideo(let reason):
        VStack(spacing: 4) {
          EmptyState(symbol: "film", title: "No video to show", message: reason)
            .frame(maxHeight: 190)
          Button("Choose the Video…") { Task { await editor.chooseVideo() } }
            .buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      case .ready:
        VStack(spacing: 0) {
          panes(editor)
          Rectangle().fill(Theme.stroke).frame(height: 1)
          SubtitleTimeline(editor: editor)
            .frame(height: 232)
        }
        .background(
          EventCatcher(mask: .keyDown) { event, view in press(event, in: view, editor) })
      }
    }
  }

  private func panes(_ editor: SubtitleEditor) -> some View {
    HStack(spacing: 0) {
      SubtitleCueList(editor: editor)
        .frame(width: 300)
        .background(Theme.sidebar)
      Rectangle().fill(Theme.stroke).frame(width: 1)
      VStack(spacing: 0) {
        SubtitleStage(editor: editor)
        Rectangle().fill(Theme.stroke).frame(height: 1)
        SubtitleTransport(editor: editor)
      }
      Rectangle().fill(Theme.stroke).frame(width: 1)
      stylePanel(editor)
        .frame(width: 270)
        .background(Theme.sidebar)
    }
  }

  private func stylePanel(_ editor: SubtitleEditor) -> SubtitleStylePanel {
    let reset: (() -> Void)? = editor.hasStartingLook ? nil : { editor.resetStyle() }
    return SubtitleStylePanel(
      style: Bindable(editor).document.style, picture: Bindable(editor).document.picture,
      endsWithCredit: Bindable(editor).endsWithCredit, isUpright: editor.isUpright,
      speakers: editor.speakers,
      name: { editor.name(of: $0) },
      color: { Color(editor.document.color(of: $0)) },
      setColor: { editor.setColor($1, of: $0) },
      rename: { editor.rename($0, to: $1) },
      reset: reset)
  }

  /// The keys of the editor, when no text is being typed: the space bar plays and pauses,
  /// the arrows go a picture back or forward (a second with Shift), Delete removes the
  /// subtitle taken.
  private func press(_ event: NSEvent, in view: NSView, _ editor: SubtitleEditor) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .option, .control])
    guard modifiers.isEmpty, !(view.window?.firstResponder is NSText),
      view.window?.attachedSheet == nil
    else { return false }
    let step = event.modifierFlags.contains(.shift) ? 1 : 1.0 / 30
    switch event.keyCode {
    case 49: editor.toggle()
    case 123: editor.step(by: -step)
    case 124: editor.step(by: step)
    case 51, 117:
      guard editor.selection != nil else { return false }
      editor.remove()
    default: return false
    }
    return true
  }

  /// The title, and the export: its button, how far it is, how it ended.
  private func bar(_ editor: SubtitleEditor) -> some View {
    HStack(spacing: 10) {
      Text(editor.title)
        .font(.system(size: 13, weight: .semibold))
        .lineLimit(1)
        .truncationMode(.middle)
      Chip(text: "Subtitles", symbol: "captions.bubble", tint: Theme.accent)
      if !editor.languages.isEmpty || editor.document.language != nil {
        languageMenu(editor)
      }
      Spacer()
      switch editor.export {
      case .running(let done):
        GradientProgress(fraction: done).frame(width: 160)
        Text("\(Int((done * 100).rounded())) %")
          .font(.system(size: 12).monospacedDigit())
          .foregroundStyle(Theme.textSecondary)
          .frame(width: 40, alignment: .trailing)
        Button("Cancel") { editor.cancelExport() }
          .buttonStyle(TileButtonStyle())
      case .done(let url):
        Label("Exported", systemImage: "checkmark.circle.fill")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(Theme.accent)
        Button("Show in Finder") {
          NSWorkspace.shared.activateFileViewerSelecting([url])
          editor.dismissExport()
        }
        .buttonStyle(TileButtonStyle())
        exportButton(editor)
      case .failed(let reason):
        Label(reason, systemImage: "exclamationmark.triangle.fill")
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(Theme.danger)
          .lineLimit(2)
          .help(reason)
        exportButton(editor)
      case nil:
        exportButton(editor)
      }
    }
    // The buttons of the window are at the left of the title.
    .padding(.leading, 84)
    .padding(.trailing, 16)
    .frame(height: 52)
  }

  /// The language of the subtitles: as it was said, or one of the translations.
  private func languageMenu(_ editor: SubtitleEditor) -> some View {
    let shown = editor.document.language
    return Menu {
      Toggle("Original", isOn: Binding(get: { shown == nil }, set: { _ in editor.show(nil) }))
      Divider()
      ForEach(editor.languages, id: \.self) { language in
        Toggle(
          Translator.name(of: language),
          isOn: Binding(get: { shown == language }, set: { _ in editor.show(language) }))
      }
    } label: {
      Label(shown.map(Translator.name) ?? "Original", systemImage: "translate")
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(Theme.text)
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .tint(Theme.text)
    .padding(.horizontal, 9)
    .frame(height: 28)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
    .help("The language of the subtitles")
  }

  private func exportButton(_ editor: SubtitleEditor) -> some View {
    Button {
      isChoosingExport = true
    } label: {
      Label("Export Video…", systemImage: "square.and.arrow.up")
    }
    .buttonStyle(PrimaryButtonStyle())
    .disabled(editor.stage != .ready || editor.document.cues.isEmpty)
    .help("Write the video with its subtitles in the picture")
    .popover(isPresented: $isChoosingExport, arrowEdge: .bottom) { exportChoices(editor) }
  }

  /// How large and how heavy the video is written, before asking where.
  private func exportChoices(_ editor: SubtitleEditor) -> some View {
    @Bindable var editor = editor
    return VStack(alignment: .leading, spacing: 12) {
      Text("Export Video")
        .font(.system(size: 13, weight: .semibold))
      Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
        GridRow {
          Text("Size").foregroundStyle(Theme.textSecondary)
          Picker("Size", selection: $editor.exportHeight) {
            Text("Original · \(Self.points(editor.exportSize(at: nil)))").tag(Int?.none)
            ForEach(editor.exportHeights, id: \.self) { height in
              // The size as it is written, wide or upright: "720p" alone says a wide one.
              Text("\(Self.points(editor.exportSize(at: height))) · \(height)p")
                .tag(Int?.some(height))
            }
          }
          .labelsHidden()
          .help("The size of the picture: smaller makes a lighter file")
        }
        GridRow {
          Text("Quality").foregroundStyle(Theme.textSecondary)
          Picker("Quality", selection: $editor.exportOptions.quality) {
            Text("High").tag(SubtitleExportOptions.Quality.high)
            Text("Medium").tag(SubtitleExportOptions.Quality.medium)
            Text("Low").tag(SubtitleExportOptions.Quality.low)
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .help("How finely the picture is kept: lower makes a lighter file")
        }
      }
      .font(.system(size: 12.5))
      Text(
        "About \(editor.exportBytes.formatted(.byteCount(style: .file))) · MP4, H.264"
      )
      .font(.system(size: 12).monospacedDigit())
      .foregroundStyle(Theme.textSecondary)
      HStack {
        Spacer()
        Button("Export…") {
          isChoosingExport = false
          editor.exportVideo()
        }
        .buttonStyle(PrimaryButtonStyle())
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(16)
    .frame(width: 300)
    .foregroundStyle(Theme.text)
    .tint(Theme.accent)
    .preferredColorScheme(.dark)
  }

  private static func points(_ size: CGSize) -> String {
    "\(Int(size.width)) × \(Int(size.height))"
  }
}

// MARK: The video

/// The video with its subtitles; the subtitle on screen is moved with the pointer.
private struct SubtitleStage: View {
  let editor: SubtitleEditor
  /// Where the subtitles were when the pointer took them, and how large they are.
  @State private var taken: (x: Double, y: Double, size: CGSize)?

  var body: some View {
    GeometryReader { geometry in
      let picture = AVMakeRect(
        aspectRatio: editor.pictureSize, insideRect: CGRect(origin: .zero, size: geometry.size))
      ZStack {
        Color.black
        PlayerPicture(player: editor.player)
      }
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 2)
          .onChanged { drag in move(drag, in: picture) }
          .onEnded { _ in taken = nil }
      )
      .onTapGesture {
        editor.leaveText()
        editor.toggle()
      }
    }
    .help("Drag the subtitle to move it. Click to play or pause.")
  }

  private func move(_ drag: DragGesture.Value, in picture: CGRect) {
    if taken == nil, let size = editor.movable {
      taken = (editor.document.style.x, editor.document.style.y, size)
    }
    guard let taken, picture.width > 0 else { return }
    // The pointer moves in the window, the subtitle in the picture, which is larger or
    // smaller; and a position goes from 0 to 1 over the room the subtitle has left.
    let scale = editor.pictureSize.width / picture.width
    let room = CGSize(
      width: editor.pictureSize.width - taken.size.width,
      height: editor.pictureSize.height - taken.size.height)
    var style = editor.document.style
    if room.width > 1 {
      style.x = min(max(taken.x + drag.translation.width * scale / room.width, 0), 1)
    }
    if room.height > 1 {
      style.y = min(max(taken.y + drag.translation.height * scale / room.height, 0), 1)
    }
    editor.document.style = style
  }
}

/// The picture of a player, without the controls of the system.
struct PlayerPicture: NSViewRepresentable {
  let player: AVPlayer

  final class Picture: NSView {
    let pictureLayer = AVPlayerLayer()

    override init(frame: NSRect) {
      super.init(frame: frame)
      wantsLayer = true
      pictureLayer.videoGravity = .resizeAspect
      layer?.addSublayer(pictureLayer)
    }

    required init?(coder: NSCoder) { nil }

    /// A window that is moved by its background is moved by its picture.
    override var mouseDownCanMoveWindow: Bool { true }

    override func layout() {
      super.layout()
      // Without the animation a layer gives its changes of size.
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      pictureLayer.frame = bounds
      CATransaction.commit()
    }
  }

  func makeNSView(context: Context) -> Picture {
    let view = Picture()
    view.pictureLayer.player = player
    return view
  }

  func updateNSView(_ view: Picture, context: Context) {
    if view.pictureLayer.player !== player { view.pictureLayer.player = player }
  }
}

/// Play, and where the video is.
private struct SubtitleTransport: View {
  let editor: SubtitleEditor

  var body: some View {
    HStack(spacing: 12) {
      Button {
        editor.toggle()
      } label: {
        Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill")
          .font(.system(size: 13, weight: .bold))
          .foregroundStyle(.white)
          .frame(width: 32, height: 32)
          .background(Theme.gradient, in: Circle())
      }
      .buttonStyle(.plain)
      .help(editor.isPlaying ? "Pause" : "Play the video")

      Text(Formatting.clock(editor.time))
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .foregroundStyle(Theme.textSecondary)
        .frame(width: 44, alignment: .trailing)
      Slider(
        value: Binding(get: { editor.time }, set: { editor.seek(to: $0) }),
        in: 0...max(editor.duration, 0.1)
      )
      .controlSize(.small)
      .tint(Theme.accent)
      Text(Formatting.clock(editor.duration))
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .foregroundStyle(Theme.textTertiary)
        .frame(width: 44, alignment: .leading)
    }
    .padding(.horizontal, 16)
    .frame(height: 52)
  }
}

// MARK: The subtitles

/// Every subtitle with its time; the one on screen is lit and kept in view.
private struct SubtitleCueList: View {
  let editor: SubtitleEditor

  var body: some View {
    let shown = editor.shown?.id
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          let cues = editor.document.cues
          ForEach(Array(cues.enumerated()), id: \.element.id) { index, cue in
            SubtitleCueRow(
              cue: cue,
              text: Binding(get: { cue.text }, set: { editor.setText($0, of: cue.id) }),
              isShown: cue.id == shown, isSelected: cue.id == editor.selection,
              speakers: editor.speakers,
              color: { Color(editor.document.color(of: $0)) },
              // Named where the speaker changes, as in the transcript.
              namesSpeaker: index == 0 || cues[index - 1].speaker != cue.speaker,
              name: editor.name,
              setSpeaker: { editor.setSpeaker($0, of: cue.id) }
            ) {
              editor.selection = cue.id
              editor.seek(to: cue.start)
            }
            .id(cue.id)
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
      }
      .onChange(of: shown) {
        guard let shown, editor.isPlaying else { return }
        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(shown, anchor: .center) }
      }
      // Taken in the timeline: shown in the list.
      .onChange(of: editor.selection) {
        guard let taken = editor.selection else { return }
        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(taken) }
      }
    }
  }
}

private struct SubtitleCueRow: View {
  let cue: SubtitleCue
  @Binding var text: String
  let isShown: Bool
  let isSelected: Bool
  /// The speakers of the transcript, to say who talks in this subtitle; empty when they
  /// were not told apart.
  let speakers: [Int]
  let color: (Int) -> Color
  let namesSpeaker: Bool
  let name: (Int) -> String
  let setSpeaker: (Int?) -> Void
  let show: () -> Void
  @State private var isHovered = false

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      if !speakers.isEmpty, namesSpeaker { speakerMenu }
      line
    }
    .contextMenu {
      if !speakers.isEmpty { Menu("Speaker") { speakerChoices } }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 7)
    .background(
      isShown ? Theme.accent.opacity(0.16) : isHovered ? Color.white.opacity(0.05) : .clear,
      in: RoundedRectangle(cornerRadius: 8)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? Theme.accent : .clear)
    )
    .onHover { isHovered = $0 }
  }

  /// Who talks, in their color: a menu that gives the subtitle to someone else.
  private var speakerMenu: some View {
    let tint = cue.speaker.map(color) ?? Theme.textTertiary
    return Menu {
      speakerChoices
    } label: {
      HStack(spacing: 5) {
        Circle().fill(tint).frame(width: 6, height: 6)
        Text(cue.speaker.map(name) ?? "Nobody").font(.system(size: 10.5, weight: .semibold))
      }
      .foregroundStyle(tint)
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .padding(.leading, 50)
    .help("Who talks in this subtitle")
  }

  @ViewBuilder private var speakerChoices: some View {
    ForEach(speakers, id: \.self) { speaker in
      Toggle(
        name(speaker),
        isOn: Binding(get: { cue.speaker == speaker }, set: { _ in setSpeaker(speaker) }))
    }
    Divider()
    Toggle("Nobody", isOn: Binding(get: { cue.speaker == nil }, set: { _ in setSpeaker(nil) }))
  }

  private var line: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Button(action: show) {
        Text(Formatting.clock(cue.start))
          .font(.system(size: 11.5, weight: .medium).monospacedDigit())
          .foregroundStyle(isShown ? Theme.accent : Theme.textTertiary)
          .frame(width: 40, alignment: .trailing)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Show the video at this subtitle")
      TextField("Nothing shown", text: $text, axis: .vertical)
        .textFieldStyle(.plain)
        .font(.system(size: 13))
        .lineSpacing(3)
    }
  }
}

extension Color {
  /// A color of the subtitles, for the editor to show it.
  init(_ color: SubtitleColor) {
    self.init(.sRGB, red: color.red, green: color.green, blue: color.blue)
  }
}

// MARK: The look

/// The settings of the subtitles' look.
private struct SubtitleStylePanel: View {
  @Binding var style: SubtitleStyle
  /// The brightness, contrast and colors of the video itself.
  @Binding var picture: PictureAdjustment
  /// True when an exported video ends with the logo of Tympan.
  @Binding var endsWithCredit: Bool
  /// True when the video is higher than it is wide: it can be made a wide one.
  let isUpright: Bool
  /// The speakers of the transcript; empty when they were not told apart.
  let speakers: [Int]
  let name: (Int) -> String
  let color: (Int) -> Color
  let setColor: (Int, SubtitleColor) -> Void
  let rename: (Int, String) -> Void
  /// Brings the starting look back; nil when the subtitles have it.
  let reset: (() -> Void)?

  private static let families = NSFontManager.shared.availableFontFamilies

  private enum Tab: CaseIterable {
    case text, background, speakers, picture

    var title: String {
      switch self {
      case .text: "Text"
      case .background: "Background"
      case .speakers: "Speakers"
      case .picture: "Picture"
      }
    }

    var symbol: String {
      switch self {
      case .text: "textformat"
      case .background: "rectangle.bottomthird.inset.filled"
      case .speakers: "person.2"
      case .picture: "photo"
      }
    }

    var help: String {
      switch self {
      case .text: "The text of the subtitles and where they are in the picture"
      case .background: "What is behind the text of the subtitles"
      case .speakers: "Who talks: their names and their colors"
      case .picture: "The video itself: its shape and its colors"
      }
    }
  }

  @State private var tab = Tab.text
  /// True while the line about the ending is open.
  @State private var showsEnding = false

  /// The tab shown: a video without speakers has no tab for them.
  private var shown: Tab { tab == .speakers && speakers.isEmpty ? .text : tab }

  var body: some View {
    VStack(spacing: 0) {
      tabs
      Rectangle().fill(Theme.stroke).frame(height: 1)
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          switch shown {
          case .text:
            section("Text") {
              row("Font") {
                Picker("Font", selection: $style.fontFamily) {
                  Text("System").tag("")
                  Divider()
                  ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)
              }
              slider("Size", $style.fontSize, in: 0.02...0.14)
              row("Color") {
                ColorPicker(
                  "Text color", selection: color($style.textColor), supportsOpacity: false
                )
                .labelsHidden()
                Spacer()
                Toggle("Bold", isOn: $style.isBold).toggleStyle(.checkbox).controlSize(.small)
              }
              slider("Outline", $style.outline, in: 0...0.008)
              row("Shadow") {
                Toggle("Shadow", isOn: $style.hasShadow)
                  .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                Spacer()
              }
              slider("Line width", $style.maxWidth, in: 0.3...1)
            }
            section("Position") {
              HStack(spacing: 6) {
                Button("Top") { (style.x, style.y) = (0.5, 0.08) }
                Button("Middle") { (style.x, style.y) = (0.5, 0.5) }
                Button("Bottom") { (style.x, style.y) = (0.5, 0.92) }
              }
              .buttonStyle(TileButtonStyle())
              slider("Across", $style.x, in: 0...1)
              slider("Down", $style.y, in: 0...1)
            }
          case .background:
            section("Background") {
              Picker("Background", selection: $style.background) {
                Text("None").tag(SubtitleStyle.Background.none)
                Text("Box").tag(SubtitleStyle.Background.box)
                Text("Band").tag(SubtitleStyle.Background.band)
              }
              .labelsHidden()
              .pickerStyle(.segmented)
              .controlSize(.small)
              Group {
                row("Color") {
                  ColorPicker(
                    "Background color", selection: color($style.backgroundColor),
                    supportsOpacity: false
                  )
                  .labelsHidden()
                  Spacer()
                }
                slider("Opacity", $style.backgroundOpacity, in: 0...1)
                slider("Blur", $style.backgroundBlur, in: 0...1)
                if style.background == .box {
                  slider("Corners", $style.cornerRadius, in: 0...1)
                }
                slider("Padding", $style.padding, in: 0...0.06)
              }
              .disabled(style.background == .none)
              .opacity(style.background == .none ? 0.4 : 1)
            }
          case .speakers:
            section("Speakers") {
              Picker("Speakers", selection: $style.speakers) {
                Text("Hidden").tag(SubtitleStyle.Speakers.none)
                Text("Name").tag(SubtitleStyle.Speakers.name)
                Text("Color").tag(SubtitleStyle.Speakers.color)
              }
              .labelsHidden()
              .pickerStyle(.segmented)
              .controlSize(.small)
              .help("Write who talks before what they say, or give each speaker a color")
              // Their colors and names, as in the transcript: changed here, changed there.
              ForEach(speakers, id: \.self) { speaker in
                SubtitleSpeakerRow(
                  speaker: speaker, name: name(speaker), color: color(speaker),
                  setColor: { setColor(speaker, $0) }, rename: { rename(speaker, $0) })
              }
            }
          case .picture:
            if isUpright {
              section("Shape") {
                Picker("Shape", selection: $picture.fillsLandscape) {
                  Text("Upright").tag(false)
                  Text("Wide").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .help(
                  "Wide makes a 16:9 video of an upright one: it stays whole in the middle, over "
                    + "itself blurred")
              }
            }
            section("Light") {
              slider("Brightness", $picture.brightness, in: -1...1)
              slider("Contrast", $picture.contrast, in: -1...1)
              slider("Highlights", $picture.highlights, in: -1...1)
              slider("Shadows", $picture.shadows, in: -1...1)
            }
            section("Color") {
              slider("Saturation", $picture.saturation, in: -1...1)
              slider("Warmth", $picture.warmth, in: -1...1)
            }
          }
          // What brings back the start of what the tab sets.
          Group {
            if shown == .picture {
              Button("Reset the Picture") { picture.resetColors() }
                .disabled(picture.keepsColors)
                .help("Show the video in its own light and colors")
            } else {
              Button("Reset the Look") { reset?() }
                .disabled(reset == nil)
                .help(
                  "Bring back the look subtitles start with; the picture is left as it is set")
            }
          }
          .buttonStyle(TileButtonStyle())
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      Rectangle().fill(Theme.stroke).frame(height: 1)
      ending
    }
  }

  /// Under every tab, one line that says how the exported video ends. It has to be opened
  /// to change that, which shows what the ending is for and how to help Tympan go on.
  private var ending: some View {
    VStack(alignment: .leading, spacing: 9) {
      Button {
        withAnimation(.easeOut(duration: 0.15)) { showsEnding.toggle() }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Theme.textTertiary)
            .rotationEffect(.degrees(showsEnding ? 90 : 0))
          Text("Ending")
            .font(.system(size: 12))
            .foregroundStyle(Theme.textSecondary)
          Spacer()
          Text(endsWithCredit ? "Made with Tympan" : "None")
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.textTertiary)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(showsEnding ? "Hide how the exported video ends" : "Choose how the exported video ends")
      if showsEnding {
        Text(
          "Tympan is free and open source. This ending helps others find it, and a coffee "
            + "helps me keep improving it."
        )
        .font(.system(size: 11.5))
        .foregroundStyle(Theme.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
        Button {
          Support.open()
        } label: {
          Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .help("Open the page where Tympan can be supported")
        Toggle(isOn: $endsWithCredit) {
          Text("End with “Made with Tympan”")
            .font(.system(size: 12))
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .help(
          "The exported video ends with the logo of Tympan and the address of its site, for a "
            + "few seconds")
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  private var tabs: some View {
    HStack(spacing: speakers.isEmpty ? 4 : 2) {
      ForEach(Tab.allCases.filter { $0 != .speakers || !speakers.isEmpty }, id: \.self) { item in
        let isShown = item == shown
        Button {
          tab = item
        } label: {
          VStack(spacing: 4) {
            Image(systemName: item.symbol).font(.system(size: 14, weight: .medium))
            Text(item.title)
              .font(.system(size: 10.5, weight: .medium))
              .lineLimit(1)
              .fixedSize()
          }
          // Three tabs share the width; four are each as wide as their title, which are
          // not of the same length.
          .frame(minWidth: 40, maxWidth: speakers.isEmpty ? .infinity : nil)
          .padding(.horizontal, speakers.isEmpty ? 0 : 7)
          .padding(.vertical, 7)
          .foregroundStyle(isShown ? Theme.accent : Theme.textSecondary)
          .background(
            isShown ? Theme.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.help)
        .accessibilityAddTraits(isShown ? .isSelected : [])
        if item != .picture, !speakers.isEmpty { Spacer(minLength: 0) }
      }
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 8)
  }

  private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      Text(title.uppercased())
        .font(.system(size: 10.5, weight: .semibold))
        .kerning(0.6)
        .foregroundStyle(Theme.textTertiary)
      content()
    }
  }

  private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
    HStack(spacing: 8) {
      Text(title)
        .font(.system(size: 12))
        .foregroundStyle(Theme.textSecondary)
        .frame(width: 68, alignment: .leading)
      content()
    }
  }

  private func slider(_ title: String, _ value: Binding<Double>, in range: ClosedRange<Double>)
    -> some View
  {
    row(title) {
      // The title is shown beside it; this one is for VoiceOver.
      Slider(value: value, in: range) { Text(title) }
        .labelsHidden()
        .controlSize(.small)
        .tint(Theme.accent)
    }
  }

  /// A color of the subtitles as the color picker wants it.
  private func color(_ value: Binding<SubtitleColor>) -> Binding<Color> {
    Binding(
      get: {
        Color(
          .sRGB, red: value.wrappedValue.red, green: value.wrappedValue.green,
          blue: value.wrappedValue.blue)
      },
      set: { chosen in
        guard let parts = NSColor(chosen).usingColorSpace(.sRGB) else { return }
        value.wrappedValue = SubtitleColor(
          red: parts.redComponent, green: parts.greenComponent, blue: parts.blueComponent)
      })
  }
}

/// One speaker in the look of the subtitles: a color to choose and a name to type.
private struct SubtitleSpeakerRow: View {
  let speaker: Int
  let name: String
  let color: Color
  let setColor: (SubtitleColor) -> Void
  let rename: (String) -> Void

  @State private var typed = ""
  @FocusState private var isFocused: Bool

  var body: some View {
    HStack(spacing: 8) {
      SpeakerColorWell(color: color, name: name, set: setColor)
      TextField(numbered, text: $typed)
        .textFieldStyle(.plain)
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(Theme.text)
        .focused($isFocused)
        .onSubmit { commit() }
        .help("Type a name to use it in the subtitles and in the transcript")
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 5)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 7))
    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.stroke))
    .onAppear { typed = name }
    .onChange(of: name) { typed = name }
    // Leaving the field keeps what was typed.
    .onChange(of: isFocused) { if !isFocused { commit() } }
  }

  private var numbered: String { "Speaker \(speaker)" }

  /// "Speaker 2" left as it is, or put back, is no name.
  private func commit() {
    let wanted = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    let chosen = wanted == numbered ? "" : wanted
    if chosen != (name == numbered ? "" : name) { rename(chosen) }
    if chosen.isEmpty { typed = numbered }
  }
}
