import SwiftUI
import TympanCore

/// The words of a segment offered to the glossary.
struct TermPick: Identifiable {
  let id: Int
  let words: [String]
}

/// Adds a term to the glossary from a transcript: the words that came out wrong are picked
/// with a click, and the term is typed as it must be written.
struct GlossarySheet: View {
  let words: [String]
  /// Whether the transcript the words come from can be corrected as well.
  let canCorrect: Bool
  let add: (_ term: String, _ heard: String, _ corrects: Bool) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var picked: ClosedRange<Int>?
  @State private var term = ""
  /// What the picked words last put in the term: the term follows them until it is typed.
  @State private var suggested = ""
  @State private var corrects = true
  @FocusState private var isTermFocused: Bool

  /// What the picked words are listed as; nil when nothing is picked, or when punctuation
  /// separates the words, which the glossary never takes for one term.
  private var heard: String? {
    picked.flatMap { Glossary.form(of: Array(words[$0])) }
  }

  private var canAdd: Bool {
    heard != nil && !term.trimmingCharacters(in: .whitespaces).isEmpty
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Add to Glossary").font(.system(size: 16, weight: .bold))
        Text("Click the word that came out wrong, and the last one if there are several.")
          .font(.system(size: 12.5))
          .foregroundStyle(Theme.textSecondary)
      }

      FlowLayout(spacing: 5) {
        ForEach(words.indices, id: \.self) { index in
          let isPicked = picked?.contains(index) == true
          Button {
            pick(index)
          } label: {
            Text(words[index])
              .font(.system(size: 13.5))
              .padding(.horizontal, 7)
              .padding(.vertical, 4)
              .foregroundStyle(isPicked ? Color.white : Theme.text)
              .background(
                isPicked ? Theme.accentDeep : Theme.surface,
                in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain)
        }
      }

      if picked != nil, heard == nil {
        Text("Punctuation separates these words: pick the ones on one side of it.")
          .font(.system(size: 12.5))
          .foregroundStyle(Theme.danger)
      }

      VStack(alignment: .leading, spacing: 6) {
        Text("Write it as").font(.system(size: 12.5, weight: .medium))
        TextField("", text: $term, prompt: Text("The term, as it must be written"))
          .textFieldStyle(.roundedBorder)
          .focused($isTermFocused)
          .onSubmit { if canAdd { confirm() } }
        if canCorrect {
          Toggle("Correct this transcript too", isOn: $corrects)
            .font(.system(size: 12.5))
            .padding(.top, 4)
        }
      }

      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Add", action: confirm)
          .keyboardShortcut(.defaultAction)
          .disabled(!canAdd)
      }
    }
    .padding(20)
    .frame(width: 440)
    .foregroundStyle(Theme.text)
    .tint(Theme.accent)
    .background(Theme.sidebar)
    .preferredColorScheme(.dark)
  }

  /// A first click picks a word; a click on another one stretches the pick up to it; a click
  /// inside the pick starts again from that word.
  private func pick(_ index: Int) {
    if let current = picked, !current.contains(index) {
      picked = min(current.lowerBound, index)...max(current.upperBound, index)
    } else {
      picked = index...index
    }
    if term == suggested {
      term = heard ?? ""
      suggested = term
    }
  }

  private func confirm() {
    guard let heard else { return }
    add(term, heard, canCorrect && corrects)
    dismiss()
  }
}

/// Lays views out like words: left to right, on as many lines as needed.
struct FlowLayout: Layout {
  var spacing: CGFloat = 6

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? .infinity
    let frames = frames(of: subviews, width: width)
    return CGSize(
      width: width.isFinite ? width : frames.map(\.maxX).max() ?? 0,
      height: frames.map(\.maxY).max() ?? 0)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    for (subview, frame) in zip(subviews, frames(of: subviews, width: bounds.width)) {
      subview.place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
        proposal: ProposedViewSize(frame.size))
    }
  }

  private func frames(of subviews: Subviews, width: CGFloat) -> [CGRect] {
    var frames: [CGRect] = []
    var origin = CGPoint.zero
    var lineHeight: CGFloat = 0
    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if origin.x > 0, origin.x + size.width > width {
        origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
        lineHeight = 0
      }
      frames.append(CGRect(origin: origin, size: size))
      origin.x += size.width + spacing
      lineHeight = max(lineHeight, size.height)
    }
    return frames
  }
}
