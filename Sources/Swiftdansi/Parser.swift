import Foundation

func dedent(_ markdown: String) -> String {
    let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
    let indents = lines
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .map { line in
            line.prefix { $0 == " " || $0 == "\t" }.count
        }
    guard let minIndent = indents.min(), minIndent > 0 else { return markdown }
    return lines.map { $0.dropFirst(minIndent) }.joined(separator: "\n")
}
