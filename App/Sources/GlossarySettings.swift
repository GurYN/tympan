import SwiftUI
import TympanCore

/// The Glossary tab of Settings: the terms to write the user's way, and what is heard instead.
struct GlossarySettings: View {
  @Bindable var settings: AppSettings
  @State private var search = ""
  /// The terms the search found when it was typed. A term being edited stays in the list
  /// even once it no longer matches: it would otherwise vanish after one letter.
  @State private var found: Set<GlossaryEntry.ID>?
  @State private var sample = ""
  @FocusState private var focus: GlossaryEntry.ID?

  /// The height of the list: about five terms, the rest is reached by scrolling.
  private static let listHeight: CGFloat = 216

  private func matches(_ entry: GlossaryEntry) -> Bool {
    let wanted = search.trimmingCharacters(in: .whitespaces)
    guard !wanted.isEmpty else { return true }
    return ([entry.term] + entry.heard).contains {
      $0.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
  }

  var body: some View {
    let shown = settings.glossary.filter(isShown).count
    Form {
      Section {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary)
          TextField("Search", text: $search, prompt: Text("Search the terms"))
            .labelsHidden()
            .textFieldStyle(.plain)
          Button("Add a Term") {
            // On top, where it shows whatever the length of the list.
            let entry = GlossaryEntry(term: "")
            search = ""
            found = nil
            settings.glossary.insert(entry, at: 0)
            focus = entry.id
          }
        }
        ScrollView {
          LazyVStack(spacing: 8) {
            ForEach($settings.glossary) { $entry in
              if isShown(entry) {
                GlossaryRow(entry: $entry, focus: $focus) {
                  // The field being typed in lets go first: it must not write to a row
                  // that is gone.
                  let id = entry.id
                  focus = nil
                  DispatchQueue.main.async { settings.glossary.removeAll { $0.id == id } }
                }
              }
            }
            if shown == 0 {
              Text(settings.glossary.isEmpty ? "No term yet." : "No term matches.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: Self.listHeight - 16)
            }
          }
          .padding(.vertical, 2)
          .padding(.trailing, 10)
        }
        .frame(height: Self.listHeight)
      } header: {
        HStack {
          Text("Terms")
          Spacer()
          Text(
            shown == settings.glossary.count
              ? "\(shown)" : "\(shown) of \(settings.glossary.count)"
          )
          .font(.system(size: 11.5).monospacedDigit())
          .foregroundStyle(.secondary)
        }
      } footer: {
        Text(
          "Names, acronyms and words of your trade, written your way in every transcript. "
            + "A term is recognised whatever its case, and letter by letter for an acronym. "
            + "When Tympan hears something else, add what it writes instead, "
            + "separated by commas. A term of one or two letters, such as IT, is too close "
            + "to everyday words: it is only written from what you list."
        )
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      Section("Try It") {
        TextField("What Tympan wrote", text: $sample, prompt: Text("we deploy on cube and at ease"))
        LabeledContent("Becomes") {
          Text(sample.isEmpty ? "—" : Glossary(settings.glossary).apply(to: sample))
            .textSelection(.enabled)
            .multilineTextAlignment(.trailing)
        }
      }
    }
    .settingsPage()
    .onChange(of: search) {
      let isSearching = !search.trimmingCharacters(in: .whitespaces).isEmpty
      found = isSearching ? Set(settings.glossary.filter(matches).map(\.id)) : nil
    }
  }

  private func isShown(_ entry: GlossaryEntry) -> Bool {
    found?.contains(entry.id) ?? true
  }
}

/// One term: how it is written, what is heard instead, and a button to remove it.
private struct GlossaryRow: View {
  @Binding var entry: GlossaryEntry
  var focus: FocusState<GlossaryEntry.ID?>.Binding
  let remove: () -> Void
  /// The forms heard as typed, commas included, so that typing one is not undone.
  @State private var heard = ""

  private static func forms(in text: String) -> [String] {
    text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
  }

  var body: some View {
    HStack(spacing: 8) {
      TextField("Term", text: $entry.term, prompt: Text("Kubernetes"))
        .focused(focus, equals: entry.id)
        .frame(width: 150)
      TextField("Heard as", text: $heard, prompt: Text("Also heard as (optional)"))
        .onChange(of: heard) {
          let forms = Self.forms(in: heard)
          if forms != entry.heard { entry.heard = forms }
        }
      Button(action: remove) {
        Image(systemName: "minus.circle.fill").foregroundStyle(Theme.textSecondary)
      }
      .buttonStyle(.plain)
      .help("Remove this term")
    }
    .labelsHidden()
    .textFieldStyle(.roundedBorder)
    .onAppear { heard = entry.heard.joined(separator: ", ") }
    // A form added from the history while this tab is open.
    .onChange(of: entry.heard) {
      if entry.heard != Self.forms(in: heard) { heard = entry.heard.joined(separator: ", ") }
    }
  }
}
