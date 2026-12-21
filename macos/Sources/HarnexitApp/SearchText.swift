import Foundation

extension String {
  var searchKey: String {
    folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current
    )
    .filter { !$0.isWhitespace && !"-_.".contains($0) }
  }

  func matchesSearch(_ input: String) -> Bool {
    let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if term.isEmpty || localizedCaseInsensitiveContains(term) { return true }
    let key = term.searchKey
    return !key.isEmpty && searchKey.contains(key)
  }

  var identifierWithHyphens: String {
    split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
  }
}
