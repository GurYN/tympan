import AppKit
import SwiftUI
import TympanCore

/// The timeline of the subtitle editor: the sound of the video along its length, and each
/// subtitle as a block that is moved, and whose ends are pulled, with the pointer.
struct SubtitleTimeline: View {
  let editor: SubtitleEditor

  /// Points a second.
  @State private var scale = 60.0
  /// The time at the left edge.
  @State private var origin = 0.0
  @State private var width: CGFloat = 0
  @State private var hasFitted = false
  /// The subtitle the pointer holds, as it was when it was taken.
  @State private var held: SubtitleCue?

  private static let rulerHeight: CGFloat = 26
  private static let scales = 4.0...400.0

  var body: some View {
    VStack(spacing: 0) {
      tools
      Rectangle().fill(Theme.stroke).frame(height: 1)
      GeometryReader { geometry in
        track(height: geometry.size.height)
          .onAppear { resize(to: geometry.size.width) }
          .onChange(of: geometry.size.width) { resize(to: geometry.size.width) }
      }
      .background(
        EventCatcher(mask: [.scrollWheel, .magnify]) { event, view in
          let point = view.convert(event.locationInWindow, from: nil)
          guard view.bounds.contains(point) else { return false }
          scroll(event, at: point.x)
          return true
        })
    }
    .background(Theme.sidebar)
    .onChange(of: editor.time) { follow() }
    .onChange(of: editor.duration) { fit() }
  }

  // MARK: Buttons

  private var tools: some View {
    HStack(spacing: 8) {
      tool("Split", "scissors", editor.canSplit, "Cut the subtitle on screen where the video is") {
        editor.split()
      }
      .keyboardShortcut("b")
      tool(
        "Merge", "arrow.right.to.line", editor.canMerge,
        "Make one subtitle of this one and the next"
      ) {
        editor.merge()
      }
      .keyboardShortcut("j")
      tool("Add", "plus", editor.canAdd, "Add a subtitle where the video is") { editor.add() }
      tool("Delete", "trash", editor.target != nil, "Delete this subtitle") { editor.remove() }
      Rectangle().fill(Theme.stroke).frame(width: 1, height: 20).padding(.horizontal, 8)
      tool("Undo", "arrow.uturn.backward", editor.canUndo, "Take the last change back") {
        editor.undo()
      }
      .keyboardShortcut("z")
      tool("Redo", "arrow.uturn.forward", editor.canRedo, "Make the change again") {
        editor.redo()
      }
      .keyboardShortcut("z", modifiers: [.command, .shift])
      Spacer()
      // The sound of a long video takes a while to read: it is drawn as it comes.
      if editor.isReadingSound {
        HStack(spacing: 7) {
          ProgressView().controlSize(.mini)
          Text("Reading the sound…").foregroundStyle(Theme.textSecondary)
        }
        .padding(.trailing, 10)
        .transition(.opacity)
      }
      Button("Fit") { fit() }
        .buttonStyle(TileButtonStyle())
        .help("Show the whole video")
      Image(systemName: "minus.magnifyingglass").foregroundStyle(Theme.textTertiary)
      // Each step of the slider zooms by as much, from the whole video to a word.
      Slider(
        value: Binding(
          get: { log(scale) }, set: { zoom(to: exp($0), around: width / 2) }),
        in: log(lowestScale)...log(Self.scales.upperBound)
      ) {
        Text("Zoom")
      }
      .labelsHidden()
      .controlSize(.small)
      .tint(Theme.accent)
      .frame(width: 130)
      Image(systemName: "plus.magnifyingglass").foregroundStyle(Theme.textTertiary)
    }
    .font(.system(size: 12))
    .padding(.horizontal, 16)
    .frame(height: 54)
    .background(Theme.background)
  }

  private func tool(
    _ title: String, _ symbol: String, _ isEnabled: Bool, _ help: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Label(title, systemImage: symbol).fixedSize()
    }
    .buttonStyle(TileButtonStyle())
    .disabled(!isEnabled)
    .help(help)
  }

  // MARK: Track

  private func x(of time: Double) -> CGFloat { (time - origin) * scale }
  private func time(at x: CGFloat) -> Double { origin + x / scale }

  private func track(height: CGFloat) -> some View {
    // The subtitles on one line, the sound of the video under them, with room around each.
    let free = max(40, height - Self.rulerHeight - 40)
    let blocks = CGRect(x: 0, y: Self.rulerHeight + 14, width: width, height: free * 0.56)
    let sound = CGRect(x: 0, y: blocks.maxY + 12, width: width, height: free * 0.44)
    // The subtitle being dragged stays even out of sight: gone, its drag would never end.
    let visible = editor.document.cues.filter {
      ($0.end > origin && $0.start < origin + width / scale) || $0.id == held?.id
    }
    let shown = editor.shown?.id
    return ZStack(alignment: .topLeading) {
      Canvas { context, size in
        // Each line on its own band.
        for band in [blocks, sound] {
          context.fill(
            Path(band.insetBy(dx: 0, dy: -5)), with: .color(.white.opacity(0.03)))
        }
        drawRuler(in: &context, size: size)
        drawSound(in: &context, rect: sound)
      }
      // A click or a drag where there is no subtitle moves the video there.
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { drag in
            if abs(drag.translation.width) < 1 {
              editor.selection = nil
              editor.leaveText()
            }
            editor.seek(to: time(at: drag.location.x))
          })
      ForEach(visible) { cue in
        let left = max(x(of: cue.start), -6)
        let right = min(x(of: cue.end), width + 6)
        TimelineBlock(
          cue: cue, isSelected: cue.id == editor.selection, isShown: cue.id == shown,
          stripe: cue.speaker.map { Color(editor.document.color(of: $0)) },
          take: { take(cue) },
          move: { move(by: $0) }, trimStart: { trimStart(by: $0) }, trimEnd: { trimEnd(by: $0) },
          release: release
        )
        .frame(width: max(right - left, 3), height: blocks.height)
        .offset(x: left, y: blocks.minY)
      }
      // The playhead.
      let playhead = x(of: editor.time)
      if playhead >= 0, playhead <= width {
        Rectangle().fill(Theme.danger).frame(width: 1.5, height: height)
          .overlay(alignment: .top) {
            Image(systemName: "arrowtriangle.down.fill")
              .font(.system(size: 9))
              .foregroundStyle(Theme.danger)
              .offset(y: -1)
          }
          .offset(x: playhead - 0.75)
          .allowsHitTesting(false)
      }
    }
    .frame(width: width, height: height, alignment: .topLeading)
    .clipped()
  }

  private func drawRuler(in context: inout GraphicsContext, size: CGSize) {
    // The smallest step whose marks are far enough apart to be read.
    let steps: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 30, 60, 120, 300, 600, 1800, 3600]
    let step = steps.first { $0 * scale >= 64 } ?? 3600
    var mark = (origin / step).rounded(.down) * step
    while mark <= origin + size.width / scale {
      let at = x(of: mark)
      // A mark on the ruler, and a faint line down the bands under it.
      context.fill(
        Path(CGRect(x: at, y: Self.rulerHeight - 9, width: 1, height: 9)),
        with: .color(.white.opacity(0.22)))
      context.fill(
        Path(CGRect(x: at, y: Self.rulerHeight, width: 1, height: size.height)),
        with: .color(.white.opacity(0.035)))
      context.draw(
        Text(Self.label(mark, step: step))
          .font(.system(size: 10, weight: .medium).monospacedDigit())
          .foregroundStyle(Theme.textTertiary),
        at: CGPoint(x: at + 6, y: Self.rulerHeight / 2 - 1), anchor: .leading)
      mark += step
    }
    context.fill(
      Path(CGRect(x: 0, y: Self.rulerHeight, width: size.width, height: 1)),
      with: .color(Theme.stroke))
  }

  /// `1:02`, or `1:02.5` when the marks are less than a second apart.
  private static func label(_ time: Double, step: Double) -> String {
    guard step < 1 else { return Formatting.clock(time) }
    let tenths = Int((time * 10).rounded())
    return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
  }

  /// The sound: for each point of the width, the loudest moment it covers.
  private func drawSound(in context: inout GraphicsContext, rect: CGRect) {
    let peaks = editor.peaks
    let loudest = editor.loudest
    guard !peaks.isEmpty, loudest > 0 else { return }
    let perPoint = SubtitleEditor.peakRate / scale
    var path = Path()
    var column: CGFloat = 0
    while column < rect.width {
      let first = Int((origin * SubtitleEditor.peakRate + column * perPoint).rounded(.down))
      let last = min(peaks.count, max(first + 1, Int(Double(first) + perPoint.rounded(.up))))
      if first >= peaks.count { break }
      if first >= 0, let peak = peaks[first..<last].max() {
        let tall = max(1, CGFloat(peak / loudest) * rect.height)
        path.addRect(CGRect(x: column, y: rect.midY - tall / 2, width: 1, height: tall))
      }
      column += 1
    }
    context.fill(path, with: .color(Theme.accent.opacity(0.55)))
  }

  // MARK: Pointer

  /// How near a word, in points, an end of a subtitle goes to it.
  private static let pull: CGFloat = 7

  private func snapped(_ time: Double) -> Double {
    SubtitleDocument.snapped(time, to: editor.wordTimes, within: Self.pull / scale)
  }

  private func take(_ cue: SubtitleCue) {
    guard held == nil else { return }
    held = cue
    editor.selection = cue.id
    editor.beginDrag()
  }

  private func move(by points: CGFloat) {
    guard let held else { return }
    let length = held.end - held.start
    var start = held.start + points / scale
    // Its start goes to a word, or else its end does.
    let byStart = snapped(start)
    start = byStart != start ? byStart : snapped(start + length) - length
    editor.move(held.id, to: start)
  }

  private func trimStart(by points: CGFloat) {
    guard let held else { return }
    editor.trim(held.id, start: snapped(held.start + points / scale))
  }

  private func trimEnd(by points: CGFloat) {
    guard let held else { return }
    editor.trim(held.id, end: snapped(held.end + points / scale))
  }

  private func release() {
    guard held != nil else { return }
    held = nil
    editor.endDrag()
  }

  // MARK: Scrolling and zoom

  /// The scale that shows the whole video, when it is lower than the lowest offered.
  private var lowestScale: Double {
    guard editor.duration > 0, width > 0 else { return Self.scales.lowerBound }
    return min(Self.scales.lowerBound, width / editor.duration)
  }

  private func resize(to new: CGFloat) {
    width = new
    if !hasFitted { fit() }
    clampOrigin()
  }

  /// Shows the whole of a short video; a long one starts wide enough to read its subtitles.
  private func fit() {
    guard width > 0, editor.duration > 0 else { return }
    let whole = width / editor.duration
    scale = hasFitted ? max(whole, lowestScale) : min(max(whole, 24), Self.scales.upperBound)
    hasFitted = true
    origin = 0
    follow()
  }

  private func clampOrigin() {
    guard scale > 0 else { return }
    origin = min(max(0, origin), max(0, editor.duration - width / scale))
  }

  /// Zooms without moving the time that is under `x`.
  private func zoom(to new: Double, around x: CGFloat) {
    let anchor = time(at: x)
    scale = min(max(new, lowestScale), Self.scales.upperBound)
    origin = anchor - x / scale
    clampOrigin()
  }

  private func scroll(_ event: NSEvent, at x: CGFloat) {
    if event.type == .magnify {
      zoom(to: scale * (1 + event.magnification), around: x)
    } else if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) {
      zoom(to: scale * (1 + event.scrollingDeltaY * 0.01), around: x)
    } else {
      // A wheel only goes up and down: it scrolls along the time all the same.
      let moved =
        abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        ? event.scrollingDeltaX : event.scrollingDeltaY
      origin -= moved / scale
      clampOrigin()
    }
  }

  /// Keeps the playhead in view: when it leaves, the timeline turns the page.
  private func follow() {
    guard width > 0, held == nil else { return }
    let at = x(of: editor.time)
    guard at < 0 || at > width else { return }
    origin = editor.time - width * 0.1 / scale
    clampOrigin()
  }
}

/// One subtitle in the timeline. Its middle moves it, its two ends are pulled.
private struct TimelineBlock: View {
  let cue: SubtitleCue
  let isSelected: Bool
  let isShown: Bool
  /// The color of who talks, when the speakers were told apart.
  let stripe: Color?
  let take: () -> Void
  let move: (CGFloat) -> Void
  let trimStart: (CGFloat) -> Void
  let trimEnd: (CGFloat) -> Void
  let release: () -> Void
  @State private var isHovered = false

  private static let handle: CGFloat = 7

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6)
    Text(cue.text.isEmpty ? " " : cue.text)
      .font(.system(size: 11, weight: .medium))
      .lineLimit(2)
      .foregroundStyle(Theme.text)
      .padding(.horizontal, 8)
      .padding(.vertical, 5)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(
        isSelected ? Theme.accentDeep.opacity(0.75) : Theme.surfaceRaised.opacity(0.92),
        in: shape
      )
      // Who talks, in their color.
      .overlay(alignment: .top) {
        if let stripe { Rectangle().fill(stripe).frame(height: 2.5) }
      }
      .overlay(
        shape.strokeBorder(
          isSelected
            ? Theme.accent : isShown ? Theme.accent.opacity(0.55) : Color.white.opacity(0.14),
          lineWidth: isSelected ? 1.5 : 1)
      )
      .clipShape(shape)
      .contentShape(shape)
      .gesture(drag(move))
      // A click takes the subtitle without moving it.
      .simultaneousGesture(
        TapGesture().onEnded {
          take()
          release()
        }
      )
      .overlay(alignment: .leading) { end(trimStart) }
      .overlay(alignment: .trailing) { end(trimEnd) }
      .onHover { isHovered = $0 }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(cue.text.isEmpty ? "Empty subtitle" : cue.text)
      .accessibilityValue(
        "\(Formatting.clock(cue.start)) to \(Formatting.clock(cue.end))")
  }

  private func drag(_ change: @escaping (CGFloat) -> Void) -> some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .global)
      .onChanged { drag in
        take()
        change(drag.translation.width)
      }
      .onEnded { _ in release() }
  }

  /// An end of the block: a grip, lit under the pointer, with the cursor that pulls.
  private func end(_ change: @escaping (CGFloat) -> Void) -> some View {
    Capsule()
      .fill(Color.white.opacity(isHovered || isSelected ? 0.5 : 0))
      .frame(width: 2.5)
      .padding(.vertical, 7)
      .frame(width: Self.handle)
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(drag(change))
      .onHover { inside in
        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
      }
  }
}

/// Hands the events of its window to `handle` before the window deals with them: scrolling
/// and pinching over the timeline, keys in the editor. `handle` says whether it took the
/// event, which then goes no further.
struct EventCatcher: NSViewRepresentable {
  let mask: NSEvent.EventTypeMask
  let handle: (NSEvent, NSView) -> Bool

  final class Catcher: NSView {
    var mask: NSEvent.EventTypeMask = []
    var handle: (NSEvent, NSView) -> Bool = { _, _ in false }
    private var monitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
        guard let self, event.window === self.window, self.handle(event, self) else {
          return event
        }
        return nil
      }
    }

    // Shows nothing and takes no click: it only listens.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  func makeNSView(context: Context) -> Catcher {
    let view = Catcher()
    view.mask = mask
    view.handle = handle
    return view
  }

  func updateNSView(_ view: Catcher, context: Context) {
    view.handle = handle
  }
}
