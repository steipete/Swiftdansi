import Foundation
import Markdown

private let hrWidth = 40
private let maxTableColWidth = 40
private let hardBreakMarker: Character = "\u{000B}"

public func render(_ markdown: String, options: RenderOptions = RenderOptions()) -> String {
    let resolved = resolve(options)
    return renderResolved(markdown: markdown, options: resolved)
}

public func createRenderer(options: RenderOptions = RenderOptions()) -> (String) -> String {
    let resolved = resolve(options)
    return { md in renderResolved(markdown: md, options: resolved) }
}

public func strip(_ markdown: String, options: RenderOptions = RenderOptions()) -> String {
    var opts = options
    opts.color = false
    opts.hyperlinks = false
    if opts.wrap == nil { opts.wrap = true }
    let resolved = resolve(opts)
    return renderResolved(markdown: markdown, options: resolved)
}

private func renderResolved(markdown: String, options: ResolvedOptions) -> String {
    let styler = Styler(enableColor: options.color)
    let protection = protectingANSISequences(markdown)
    let doc = parseDocument(dedent(protection.text))
    let normalized = normalizeBlocks(Array(doc.blockChildren))
    let body = renderBlocks(
        normalized,
        ctx: RenderContext(options: options, styler: styler, ansiProtection: protection),
        indentLevel: 0,
        isTightList: false).joined()
    let restoredBody = protection.restoringSequences(in: body)
    return options.color ? preservingCompleteANSISequences(restoredBody) : stripANSI(restoredBody)
}

private struct RenderContext {
    let options: ResolvedOptions
    let styler: Styler
    let ansiProtection: ANSISequenceProtection
}

// MARK: - Block Rendering

private func renderBlocks(
    _ blocks: [BlockMarkup],
    ctx: RenderContext,
    indentLevel: Int,
    isTightList: Bool) -> [String]
{
    var out: [String] = []
    for block in blocks {
        if let para = block as? Paragraph {
            out.append(contentsOf: renderParagraph(para, ctx: ctx, indentLevel: indentLevel))
        } else if let heading = block as? Heading {
            out.append(contentsOf: renderHeading(heading, ctx: ctx))
        } else if block is ThematicBreak {
            out.append(contentsOf: renderHr(ctx: ctx))
        } else if let quote = block as? BlockQuote {
            out.append(contentsOf: renderBlockQuote(quote, ctx: ctx, indentLevel: indentLevel))
        } else if let list = block as? UnorderedList {
            out.append(contentsOf: renderList(list, ordered: false, ctx: ctx, indentLevel: indentLevel))
        } else if let list = block as? OrderedList {
            out.append(contentsOf: renderList(list, ordered: true, ctx: ctx, indentLevel: indentLevel))
        } else if let code = block as? CodeBlock {
            out.append(contentsOf: renderCodeDispatch(code, ctx: ctx))
        } else if let table = block as? Table {
            out.append(contentsOf: renderTable(table, ctx: ctx))
        }
    }
    return out
}

private func normalizeBlocks(_ blocks: [BlockMarkup]) -> [BlockMarkup] {
    let mergedRefs = mergeReferenceContinuations(blocks)
    let labelled = applyLabelParagraphs(mergedRefs)
    return mergeAdjacentCodeBlocks(labelled)
}

private func renderParagraph(_ para: Paragraph, ctx: RenderContext, indentLevel: Int) -> [String] {
    let text = normalizeParagraphInlineText(renderInline(children: Array(para.inlineChildren), ctx: ctx))
    let prefix = String(repeating: " ", count: ctx.options.listIndent * indentLevel)
    let rawLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let defRegex = /^\[[^\]]+]:\s+\S/
    var normalized: [String] = []
    var inDefinitions = false
    for line in rawLines {
        var s = line
        if s.firstMatch(of: defRegex) != nil {
            s = s.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
            if let last = normalized.last, !last.isEmpty {
                normalized.append("") // blank line before footer-style definitions
            }
            normalized.append(s)
            inDefinitions = true
            continue
        }
        if inDefinitions, s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            continue // drop stray blank lines inside definitions footer block
        }
        inDefinitions = false
        normalized.append(s)
    }

    var wrapped = normalized.flatMap { line -> [String] in
        wrapWithPrefix(line, width: ctx.options.width ?? 80, wrap: ctx.options.wrap, prefix: prefix)
    }
    if let first = normalized.first(where: { !$0.isEmpty }), first.firstMatch(of: defRegex) != nil {
        wrapped.insert(prefix + "", at: 0) // ensure a blank line before footer definitions
    }
    return wrapped.map { $0 + "\n" }
}

private func normalizeParagraphInlineText(_ text: String) -> String {
    guard text.contains("\n") || text.contains(String(hardBreakMarker)) else { return text }
    enum BreakKind { case soft, hard }
    struct Segment { var text: String; var breakAfter: BreakKind? }
    var segments: [Segment] = []
    var current = ""
    for ch in text {
        if ch == "\n" || ch == hardBreakMarker {
            segments.append(Segment(text: current, breakAfter: ch == hardBreakMarker ? .hard : .soft))
            current = ""
            continue
        }
        current.append(ch)
    }
    segments.append(Segment(text: current, breakAfter: nil))
    let defRegex = /^\[[^\]]+]:\s+\S/
    var out = segments.first?.text ?? ""
    guard segments.count > 1 else { return out }
    for i in 0..<(segments.count - 1) {
        let kind = segments[i].breakAfter ?? .soft
        let left = segments[i].text
        let right = segments[i + 1].text
        if kind == .hard {
            out.append("\n")
            out.append(right)
            continue
        }
        let leftTrim = trimLeadingWhitespace(left)
        let rightTrim = trimLeadingWhitespace(right)
        let keepNewline = left.isEmpty
            || right.isEmpty
            || leftTrim.firstMatch(of: defRegex) != nil
            || rightTrim.firstMatch(of: defRegex) != nil
        out.append(keepNewline ? "\n" : " ")
        out.append(rightTrim)
    }
    return out
}

private func trimLeadingWhitespace(_ text: String) -> String {
    String(text.drop(while: { $0.isWhitespace }))
}

private func renderHeading(_ heading: Heading, ctx: RenderContext) -> [String] {
    let text = renderInline(children: Array(heading.inlineChildren), ctx: ctx)
    let styled = ctx.styler.apply(text, style: ctx.options.theme.heading ?? .init(bold: true))
    let lines = wrapText(styled, width: ctx.options.width ?? 80, wrap: ctx.options.wrap)
    return ["\n"] + balanceWrappedLines(lines, ansiProtection: ctx.ansiProtection).map { $0 + "\n" }
}

private func renderHr(ctx: RenderContext) -> [String] {
    let width = ctx.options.wrap ? min(ctx.options.width ?? hrWidth, hrWidth) : hrWidth
    let line = String(repeating: "—", count: width)
    return [ctx.styler.apply(line, style: ctx.options.theme.hr) + "\n"]
}

private func renderBlockQuote(_ quote: BlockQuote, ctx: RenderContext, indentLevel: Int) -> [String] {
    let prefix = ctx.styler.apply(ctx.options.quotePrefix, style: ctx.options.theme.quote)
    let childContext = listContentContext(ctx, reserving: visibleWidth(prefix))
    let inner = renderBlocks(
        Array(quote.blockChildren), ctx: childContext, indentLevel: indentLevel, isTightList: false)
        .joined().trimmingCharacters(in: .newlines)
    let lines = inner.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    return balanceWrappedLines(lines, ansiProtection: ctx.ansiProtection).map { prefix + $0 + "\n" }
}

private func physicalLines(_ chunks: [String]) -> [String] {
    var lines = chunks.joined().split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if lines.last?.isEmpty == true { lines.removeLast() }
    return lines
}

private func renderCodeDispatch(_ code: CodeBlock, ctx: RenderContext) -> [String] {
    if isReferenceLikeCode(code) { return renderReferenceLikeCode(code, ctx: ctx) }
    return renderCodeBlock(code, ctx: ctx)
}

private func listContentContext(_ ctx: RenderContext, reserving width: Int) -> RenderContext {
    var options = ctx.options
    if let available = options.width { options.width = max(1, available - width) }
    return RenderContext(options: options, styler: ctx.styler, ansiProtection: ctx.ansiProtection)
}

private func renderList(_ list: ListItemContainer, ordered: Bool, ctx: RenderContext, indentLevel: Int) -> [String] {
    if let flattened = flattenCodeList(list) { return renderCodeBlock(flattened, ctx: ctx) }
    let tight = listHasTightSpacing(list) ?? true
    let start = Int((list as? OrderedList)?.startIndex ?? 1)
    return list.listItems.enumerated().flatMap { index, item in
        renderListItem(
            item,
            ctx: ctx,
            indentLevel: indentLevel,
            tight: tight,
            marker: ordered ? "\(start + index)." : ctx.options.listMarker)
    }
}

private func listChildLines(
    _ child: BlockMarkup,
    ctx: RenderContext,
    tight: Bool,
    nestedIndent: Int) -> [String]
{
    let nestedContext = listContentContext(ctx, reserving: nestedIndent)
    let chunks: [String]
    if let list = child as? UnorderedList {
        chunks = renderList(list, ordered: false, ctx: nestedContext, indentLevel: 0)
    } else if let list = child as? OrderedList {
        chunks = renderList(list, ordered: true, ctx: nestedContext, indentLevel: 0)
    } else {
        return physicalLines(renderBlocks([child], ctx: ctx, indentLevel: 0, isTightList: tight))
    }
    let prefix = String(repeating: " ", count: nestedIndent)
    return physicalLines(chunks).map { $0.isEmpty ? "" : prefix + $0 }
}

private func renderListItem(
    _ item: ListItem,
    ctx: RenderContext,
    indentLevel: Int,
    tight: Bool,
    marker: String) -> [String]
{
    let markerText: String = switch item.checkbox {
    case .checked: "[x]"
    case .unchecked: "[ ]"
    case nil: marker
    }
    let markerWidth = visibleWidth(markerText) + 1
    let indent = String(repeating: " ", count: ctx.options.listIndent * indentLevel)
    let firstPrefix = indent + ctx.styler.apply(markerText, style: ctx.options.theme.listMarker) + " "
    let continuation = indent + String(repeating: " ", count: markerWidth)
    let childContext = listContentContext(ctx, reserving: visibleWidth(continuation))
    let nestedIndent = max(0, ctx.options.listIndent - markerWidth)
    var lines: [String] = []
    for child in item.blockChildren {
        lines.append(contentsOf: listChildLines(child, ctx: childContext, tight: tight, nestedIndent: nestedIndent))
    }
    while lines.first?.isEmpty == true {
        lines.removeFirst()
    }
    while lines.last?.isEmpty == true {
        lines.removeLast()
    }
    // Children own their internal whitespace and wrapping; add only the list prefix here.
    var rendered = lines.enumerated().map { index, line in
        line.isEmpty ? "" : (index == 0 ? firstPrefix : continuation) + line
    }
    if !tight { rendered.append("") }
    return rendered.map { $0 + "\n" }
}

private func renderCodeBlock(_ code: CodeBlock, ctx: RenderContext) -> [String] {
    var lang = code.language
    var lines = code.code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    while lines.last?.isEmpty == true {
        lines.removeLast()
    }
    if lines.isEmpty { lines = [""] }
    if lang == nil, looksLikeDiff(code.code) {
        lang = "diff"
    }
    let isDiff = lang?.lowercased() == "diff"
    let gutterWidth = ctx.options.codeGutter ? String(lines.count).count + 2 : 0
    let shouldWrap = !isDiff && ctx.options.codeWrap
    let useBox = ctx.options.codeBox && lines.count > 1
    let paddingForBox = useBox ? 4 : 0
    let wrapLimit: Int? = {
        guard shouldWrap, ctx.options.wrap, let width = ctx.options.width else { return nil }
        return max(1, width - paddingForBox - gutterWidth)
    }()
    let bodyLines: [String] = lines.enumerated().flatMap { idx, line in
        let wrapped = wrapCodeLine(line, width: wrapLimit)
        return wrapped.enumerated().map { segIdx, segment in
            let highlighted: String
            if let highlighter = ctx.options.highlighter {
                let restored = ctx.ansiProtection.restoringHighlighterInput(in: segment)
                highlighted = preservingCompleteANSISequences(highlighter(restored.text, lang)) +
                    (restored.truncationToken ?? "")
            } else {
                highlighted = ctx.styler.apply(
                    segment,
                    style: ctx.options.theme.blockCode ?? ctx.options.theme.code ?? ctx.options.theme.inlineCode)
            }
            guard ctx.options.codeGutter else { return highlighted }
            let num = segIdx == 0 ? String(idx + 1).padding(
                toLength: max(1, gutterWidth - 2),
                withPad: " ",
                startingAt: 0) : String(repeating: " ", count: max(1, gutterWidth - 2))
            let numStyled = ctx.styler.apply(num, style: StyleIntent(dim: true))
            return "\(numStyled) \(highlighted)"
        }
    }

    guard useBox else { return [bodyLines.joined(separator: "\n") + "\n\n"] }

    let innerWidth = max(bodyLines.map { visibleWidth($0) }.max() ?? 0, lang.map { $0.count + 2 } ?? 0)
    let labelRaw = lang.map { "[\($0)]" } ?? ""
    let labelStyled = labelRaw.isEmpty ? "" : ctx.styler.apply(labelRaw, style: StyleIntent(dim: true))
    let headerPad = max(0, innerWidth - labelRaw.count + 1)
    let top: String = if labelRaw.isEmpty {
        ctx.styler.apply("┌ " + String(repeating: "─", count: innerWidth) + " ┐", style: StyleIntent(dim: true))
    } else {
        ctx.styler.apply(
            "┌ \(labelStyled)" + String(repeating: "─", count: headerPad) + "┐",
            style: StyleIntent(dim: true))
    }
    let bottom = ctx.styler.apply(
        "└" + String(repeating: "─", count: innerWidth + 2) + "┘",
        style: StyleIntent(dim: true))
    let middle = bodyLines.map { line in
        let pad = max(0, innerWidth - visibleWidth(line))
        let left = ctx.styler.apply("│ ", style: StyleIntent(dim: true))
        let right = ctx.styler.apply(" │", style: StyleIntent(dim: true))
        return left + line + String(repeating: " ", count: pad) + right
    }.joined(separator: "\n")
    return ["\(top)\n\(middle)\n\(bottom)\n\n"]
}

private func renderTable(_ table: Table, ctx: RenderContext) -> [String] {
    guard !table.isEmpty else { return [] }
    let headCells = Array(table.head.cells)
    let rowBlocks = Array(table.body.rows)
    let alignments = table.columnAlignments
    let cells: [[String]] = ([headCells] + rowBlocks.map { Array($0.cells) }).map { row in
        row.map { cell in renderInline(children: Array(cell.inlineChildren), ctx: ctx) }
    }
    let colCount = cells.map(\.count).max() ?? 0
    var widths = Array(repeating: 1, count: colCount)
    let pad = ctx.options.tablePadding
    let minContent = max(1, visibleWidth(ctx.options.tableEllipsis) + 1)
    let minColWidth = max(1, pad * 2 + minContent)

    for row in cells {
        for (idx, cell) in row.enumerated() {
            let paddedWidth = visibleWidth(cell) + pad * 2
            widths[idx] = max(widths[idx], min(maxTableColWidth, paddedWidth))
        }
    }
    for i in widths.indices where widths[i] < minColWidth {
        widths[i] = minColWidth
    }

    let separatorWidth = switch ctx.options.tableBorder {
    case .none: max(0, (colCount - 1) * 3)
    case .ascii, .unicode: colCount + 1
    }
    let totalWidth = widths.reduce(0, +) + separatorWidth
    if ctx.options.wrap, let target = ctx.options.width, totalWidth > target {
        var over = totalWidth - target
        while over > 0 {
            guard let i = widths.indices
                .filter({ widths[$0] > minColWidth })
                .max(by: { widths[$0] < widths[$1] })
            else { break }
            widths[i] -= 1
            over -= 1
        }
    }

    func renderRow(_ row: [String], header: Bool) -> [[String]] {
        let colLines: [[String]] = row.enumerated().map { idx, cell in
            let target = max(minContent, widths[idx] - pad * 2)
            let truncated: String = if ctx.options.tableTruncate, visibleWidth(cell) > target {
                truncateCell(
                    cell,
                    width: target,
                    ellipsis: ctx.options.tableEllipsis,
                    ansiProtection: ctx.ansiProtection)
            } else {
                cell
            }
            let wrapped = wrapText(truncated, width: ctx.options.wrap ? target : Int.max / 2, wrap: ctx.options.wrap)
            let balanced = balanceWrappedLines(wrapped, ansiProtection: ctx.ansiProtection)
            return balanced.map { line in
                padCell(line, width: widths[idx], align: alignments[safe: idx] ?? .left, padding: pad)
            }
        }
        let height = colLines.map(\.count).max() ?? 1
        var lines: [[String]] = []
        for i in 0..<height {
            let parts = colLines.enumerated().map { idx, column -> String in
                let content = column[safe: i] ?? padCell(
                    "",
                    width: widths[idx],
                    align: alignments[safe: idx] ?? .left,
                    padding: pad)
                return header ? ctx.styler.apply(content, style: ctx.options.theme.tableHeader) : ctx.styler.apply(
                    content,
                    style: ctx.options.theme.tableCell)
            }
            lines.append(parts)
        }
        return lines
    }

    let headLines = renderRow(cells.first ?? [], header: true)
    let bodyLines = cells.dropFirst().flatMap { renderRow($0, header: false) }

    if ctx.options.tableBorder == .none {
        let lines = (headLines + bodyLines).map { $0.joined(separator: " | ") }.joined(separator: "\n")
        return [lines + "\n\n"]
    }

    let box = ctx.options.tableBorder == .ascii ? asciiBox : unicodeBox
    func hLine(_ sepMid: String, _ sepLeft: String, _ sepRight: String) -> String {
        sepLeft + widths.map { String(repeating: box.hSep, count: $0) }.joined(separator: sepMid) + sepRight + "\n"
    }
    let top = hLine(box.tSep, box.topLeft, box.topRight)
    let mid = hLine(box.mSep, box.mLeft, box.mRight)
    let bottom = hLine(box.bSep, box.bottomLeft, box.bottomRight)

    func renderFlat(_ rows: [[String]]) -> String {
        rows.map { row in box.vSep + row.joined(separator: box.vSep) + box.vSep + "\n" }.joined()
    }

    let dense = ctx.options.tableDense
    let out = top + renderFlat(headLines) + (dense ? "" : mid) + renderFlat(bodyLines) + bottom + "\n"
    return [out]
}

// MARK: - Inline

private func renderInline(children: [Markup], ctx: RenderContext) -> String {
    var out = ""
    for child in children {
        if let text = child as? Text {
            out += text.string
        } else if let emphasis = child as? Emphasis {
            out += ctx.styler.apply(
                renderInline(children: Array(emphasis.inlineChildren), ctx: ctx),
                style: ctx.options.theme.emph)
        } else if let strong = child as? Strong {
            out += ctx.styler.apply(
                renderInline(children: Array(strong.inlineChildren), ctx: ctx),
                style: ctx.options.theme.strong)
        } else if let del = child as? Strikethrough {
            out += ctx.styler.apply(
                renderInline(children: Array(del.inlineChildren), ctx: ctx),
                style: StyleIntent(strike: true))
        } else if let code = child as? InlineCode {
            let theme = ctx.options.theme.inlineCode ?? ctx.options.theme.blockCode ?? ctx.options.theme.code
            out += ctx.styler.apply(code.code, style: theme)
        } else if let link = child as? Link {
            out += renderLink(link, ctx: ctx)
        } else if child is SoftBreak {
            out += "\n"
        } else if child is LineBreak {
            out += String(hardBreakMarker)
        } else if child is InlineHTML {
            // ignore inline html
        } else {
            out += String(describing: child)
        }
    }
    return out
}

private func renderLink(_ link: Link, ctx: RenderContext) -> String {
    let label = renderInline(children: Array(link.inlineChildren), ctx: ctx)
    let url = link.destination ?? ""
    if url.starts(with: "mailto:") { return label }
    if ctx.options.hyperlinks, !url.isEmpty {
        return osc8(url: url, text: label)
    }
    if !url.isEmpty, label != url {
        let suffix = ctx.styler.apply(" (\(url))", style: StyleIntent(dim: true))
        return ctx.styler.apply(label, style: ctx.options.theme.link) + suffix
    }
    return ctx.styler.apply(label, style: ctx.options.theme.link)
}

// MARK: - Helpers

private func wrapCodeLine(_ text: String, width: Int?) -> [String] {
    guard let width, width > 0 else { return [text] }
    var current = ""
    var currentWidth = 0
    var out: [String] = []
    for ch in text {
        let chWidth = visibleWidth(String(ch))
        if currentWidth + chWidth > width {
            out.append(current)
            current = String(ch)
            currentWidth = chWidth
        } else {
            current.append(ch)
            currentWidth += chWidth
        }
    }
    if !current.isEmpty { out.append(current) }
    return out.isEmpty ? [""] : out
}

private func truncateCell(
    _ text: String,
    width: Int,
    ellipsis: String,
    ansiProtection: ANSISequenceProtection) -> String
{
    if visibleWidth(text) <= width { return text }
    let ellipsisWidth = visibleWidth(ellipsis)
    let boundaryReserve = ellipsisCanReclusterWithPrevious(ellipsis) ? 2 : 0
    let reservedWidth = ellipsisWidth + boundaryReserve
    if width <= reservedWidth {
        if boundaryReserve > 0 { return "" }
        return sliceCellContent(ellipsis, width: width, ansiProtection: ansiProtection)
    }
    let prefix = sliceCellContent(
        text,
        width: width - reservedWidth,
        ansiProtection: ansiProtection)
    if boundaryReserve > 0, visibleWidth(prefix) == 0 { return "" }
    return prefix + ellipsis
}

private func ellipsisCanReclusterWithPrevious(_ ellipsis: String) -> Bool {
    let visibleEllipsis = stripANSI(ellipsis)
    guard let scalar = visibleEllipsis.unicodeScalars.first else { return false }
    return scalar.properties.isGraphemeExtend ||
        scalar.properties.isJoinControl ||
        scalar.properties.isEmojiModifier
}

private func sliceCellContent(
    _ text: String,
    width: Int,
    ansiProtection: ANSISequenceProtection) -> String
{
    var result = ""
    var visibleWidthAccumulator = VisibleWidthAccumulator()
    var cursor = text.startIndex
    var hasActiveSGR = false
    var activeHyperlinkTerminator: ANSIOSCTerminator?
    var discardedIncompleteControl = false

    scan: while cursor < text.endIndex {
        switch scanANSISequence(in: text, from: cursor) {
        case let .complete(sequenceEnd):
            let sequence = text[cursor..<sequenceEnd]
            result.append(contentsOf: sequence)
            updateANSIState(
                ansiProtection.originalSequence(for: sequence)?[...] ?? sequence,
                hasActiveSGR: &hasActiveSGR,
                activeHyperlinkTerminator: &activeHyperlinkTerminator)
            cursor = sequenceEnd
            continue
        case let .completeWithSuffix(sequenceEnd, controlEnd, suffix):
            let sequence = String(text.unicodeScalars[cursor..<controlEnd])
            guard visibleWidthAccumulator.append(suffix, maximum: max(0, width)) else { break scan }
            result.append(contentsOf: sequence)
            result.append(contentsOf: suffix)
            updateANSIState(
                sequence[...],
                hasActiveSGR: &hasActiveSGR,
                activeHyperlinkTerminator: &activeHyperlinkTerminator)
            cursor = sequenceEnd
            continue
        case let .recovered(sequenceEnd, suffix):
            guard visibleWidthAccumulator.append(suffix, maximum: max(0, width)) else { break scan }
            result.append(contentsOf: suffix)
            cursor = sequenceEnd
            continue
        case let .malformed(recovery):
            cursor = recovery
            continue
        case .incomplete:
            discardedIncompleteControl = true
            cursor = text.endIndex
            break scan
        case .notControl:
            break
        }

        let next = text.index(after: cursor)
        let grapheme = String(text[cursor..<next])
        guard visibleWidthAccumulator.append(grapheme, maximum: max(0, width)) else { break }
        result.append(contentsOf: grapheme)
        cursor = next
    }

    guard cursor < text.endIndex ||
        discardedIncompleteControl ||
        hasActiveSGR ||
        activeHyperlinkTerminator != nil
    else { return result }
    if hasActiveSGR {
        result.append("\u{001B}[0m")
    }
    if let activeHyperlinkTerminator {
        result.append(activeHyperlinkTerminator.hyperlinkClose)
    }
    return result
}

private struct VisibleWidthAccumulator {
    private static let representativeScalarLimit = 64
    private static let representativePrefixCount = 16

    private var prefixWidth = 0
    private var trailingWidth = 0
    private var trailingRepresentative = ""
    private var usesConservativeBoundary = false

    mutating func append(_ fragment: String, maximum: Int) -> Bool {
        var candidate = self
        for character in fragment {
            guard candidate.appendCharacter(String(character), maximum: maximum) else { return false }
        }
        self = candidate
        return true
    }

    private mutating func appendCharacter(_ character: String, maximum: Int) -> Bool {
        guard !character.isEmpty else { return true }
        if self.trailingRepresentative.isEmpty {
            let representative = Self.boundedRepresentative(character)
            let width = representative.isTruncated ? 2 : visibleWidth(character)
            guard self.prefixWidth + width <= maximum else { return false }
            self.trailingWidth = width
            self.trailingRepresentative = representative.value
            self.usesConservativeBoundary = representative.isTruncated
            return true
        }

        if self.usesConservativeBoundary {
            return self.appendConservativelySeparated(character, maximum: maximum)
        }

        let combined = self.trailingRepresentative + character
        if combined.count == 1 {
            let representative = Self.boundedRepresentative(combined)
            let width = representative.isTruncated ? 2 : max(self.trailingWidth, visibleWidth(combined))
            guard self.prefixWidth + width <= maximum else { return false }
            self.trailingWidth = width
            self.trailingRepresentative = representative.value
            self.usesConservativeBoundary = representative.isTruncated
        } else {
            return self.appendConservativelySeparated(character, maximum: maximum)
        }
        return true
    }

    private mutating func appendConservativelySeparated(_ character: String, maximum: Int) -> Bool {
        let representative = Self.boundedRepresentative(character)
        let width = representative.isTruncated ? 2 : visibleWidth(character)
        let prefixWidth = self.prefixWidth + self.trailingWidth
        guard prefixWidth + width <= maximum else { return false }
        self.prefixWidth = prefixWidth
        self.trailingWidth = width
        self.trailingRepresentative = representative.value
        self.usesConservativeBoundary = representative.isTruncated
        return true
    }

    private static func boundedRepresentative(_ value: String) -> (value: String, isTruncated: Bool) {
        let suffixCount = Self.representativeScalarLimit - Self.representativePrefixCount
        var scalarCount = 0
        var prefix: [Unicode.Scalar] = []
        prefix.reserveCapacity(Self.representativePrefixCount)
        var suffix: [Unicode.Scalar] = []
        suffix.reserveCapacity(suffixCount)
        for scalar in value.unicodeScalars {
            if scalarCount < Self.representativePrefixCount {
                prefix.append(scalar)
            }
            if suffix.count == suffixCount {
                suffix.removeFirst()
            }
            suffix.append(scalar)
            scalarCount += 1
        }
        guard scalarCount > Self.representativeScalarLimit else { return (value, false) }

        var result = ""
        result.reserveCapacity(Self.representativeScalarLimit * 4)
        for scalar in prefix {
            result.unicodeScalars.append(scalar)
        }
        for scalar in suffix {
            result.unicodeScalars.append(scalar)
        }
        return (result, true)
    }
}

private func updateANSIState(
    _ sequence: Substring,
    hasActiveSGR: inout Bool,
    activeHyperlinkTerminator: inout ANSIOSCTerminator?)
{
    let sgrPrefixLength = if sequence.hasPrefix("\u{001B}[") {
        2
    } else if sequence.hasPrefix("\u{009B}") {
        1
    } else {
        0
    }
    if sgrPrefixLength > 0, sequence.hasSuffix("m") {
        let parameters = sequence.dropFirst(sgrPrefixLength).dropLast()
        if parameters.isEmpty {
            hasActiveSGR = false
            return
        }
        let parts = parameters.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        var index = 0
        while index < parts.count {
            let parameter = parts[index]
            if parameter.isEmpty || parameter == "0" {
                hasActiveSGR = false
                index += 1
                continue
            }
            if parameter == "38" || parameter == "48" || parameter == "58" {
                hasActiveSGR = true
                index += 1
                guard index < parts.count else { break }
                let mode = parts[index]
                index += 1
                let skip = mode == "2" ? 3 : mode == "5" ? 1 : 0
                index += min(skip, parts.count - index)
                continue
            }
            hasActiveSGR = true
            index += 1
        }
        return
    }

    let hyperlinkPrefixLength = if sequence.hasPrefix("\u{001B}]8;") {
        4
    } else if sequence.hasPrefix("\u{009D}8;") {
        3
    } else {
        0
    }
    guard hyperlinkPrefixLength > 0 else { return }
    var payload = sequence.dropFirst(hyperlinkPrefixLength)
    if payload.hasSuffix("\u{0007}") {
        payload = payload.dropLast()
    } else if payload.hasSuffix("\u{001B}\\") {
        payload = payload.dropLast(2)
    } else if payload.hasSuffix("\u{009C}") {
        payload = payload.dropLast()
    }
    guard let separator = payload.firstIndex(of: ";") else { return }
    let isOpen = !payload[payload.index(after: separator)...].isEmpty
    activeHyperlinkTerminator = isOpen ? ansiOSCTerminator(in: sequence) : nil
}

private struct CarriedANSISpan {
    private var attributes: [Int: String] = [:]
    private var hyperlink: (open: String, terminator: ANSIOSCTerminator)?

    func reopenPrefix(hyperlinkBudget: inout Int) -> String {
        let sgr = self.attributes.keys.sorted().compactMap { self.attributes[$0] }
            .map { "\u{001B}[\($0)m" }.joined()
        guard let open = self.hyperlink?.open, open.utf8.count <= hyperlinkBudget else { return sgr }
        hyperlinkBudget -= open.utf8.count
        return sgr + open
    }

    var closeSuffix: String {
        (self.hyperlink?.terminator.hyperlinkClose ?? "") + (self.attributes.isEmpty ? "" : "\u{001B}[0m")
    }

    mutating func consume(_ text: String, ansiProtection: ANSISequenceProtection) {
        var cursor = text.startIndex
        while cursor < text.endIndex {
            switch scanANSISequence(in: text, from: cursor) {
            case let .complete(sequenceEnd):
                self.apply(text[cursor..<sequenceEnd], ansiProtection: ansiProtection)
                cursor = sequenceEnd
            case let .completeWithSuffix(sequenceEnd, controlEnd, _):
                self.apply(String(text.unicodeScalars[cursor..<controlEnd])[...], ansiProtection: ansiProtection)
                cursor = sequenceEnd
            case let .recovered(sequenceEnd, _): cursor = sequenceEnd
            case let .malformed(recovery): cursor = recovery
            case .incomplete: return
            case .notControl: cursor = text.index(after: cursor)
            }
        }
    }

    private mutating func apply(_ token: Substring, ansiProtection: ANSISequenceProtection) {
        let sequence = ansiProtection.originalSequence(for: token)?[...] ?? token
        let sgrPrefix = sequence.hasPrefix("\u{001B}[") ? 2 : sequence.hasPrefix("\u{009B}") ? 1 : 0
        if sgrPrefix > 0, sequence.hasSuffix("m") {
            self.applySGR(sequence.dropFirst(sgrPrefix).dropLast())
            return
        }
        let linkPrefix = sequence.hasPrefix("\u{001B}]8;") ? 4 : sequence.hasPrefix("\u{009D}8;") ? 3 : 0
        guard linkPrefix > 0, let terminator = ansiOSCTerminator(in: sequence) else { return }
        let terminatorLength = terminator == .stringTerminator ? 2 : 1
        let payload = sequence.dropFirst(linkPrefix).dropLast(terminatorLength)
        guard let separator = payload.firstIndex(of: ";") else { return }
        self.hyperlink = payload[payload.index(after: separator)...].isEmpty ? nil : (String(sequence), terminator)
    }

    private static func supportsSubparameters(_ values: [String], code: Int) -> Bool {
        guard values.count > 1 else { return true }
        if code == 4 {
            return values.count == 2 && Int(values[1]).map { (0...5).contains($0) } == true
        }
        guard [38, 48, 58].contains(code) else { return false }
        if values[1] == "5" {
            return values.count == 3 && Int(values[2]).map { (0...255).contains($0) } == true
        }
        guard values[1] == "2", values.count == 5 || values.count == 6 else { return false }
        if values.count == 6, !values[2].isEmpty, values[2] != "0" { return false }
        return values.suffix(3).allSatisfy { Int($0).map { (0...255).contains($0) } == true }
    }

    private mutating func applySGR(_ parameters: Substring) {
        let parts = parameters.split(separator: ";", omittingEmptySubsequences: false)
        var index = 0
        while index < parts.count {
            guard parts[index].utf8.count <= 64 else { index += 1; continue }
            let subparts = parts[index].split(separator: ":", omittingEmptySubsequences: false)
            guard subparts.count <= 6,
                  let code = Int(subparts[0].isEmpty ? "0" : subparts[0]) else { index += 1; continue }
            let normalized = subparts.map { value -> String? in
                value.isEmpty ? "" : Int(value).map(String.init)
            }
            guard normalized.allSatisfy({ $0 != nil }) else { index += 1; continue }
            let values = normalized.compactMap(\.self)
            guard Self.supportsSubparameters(values, code: code) else { index += 1; continue }
            let value = values.joined(separator: ":")
            if code == 4, values.count == 2, values[1] == "0" {
                self.attributes.removeValue(forKey: 4)
                index += 1
                continue
            }
            switch code {
            case 0: self.attributes.removeAll()
            case 1...9: self.attributes[code] = value
            case 10: self.attributes.removeValue(forKey: 10)
            case 11...19: self.attributes[10] = value
            case 20: self.attributes[3] = value
            case 21: self.attributes[4] = value
            case 22:
                self.attributes.removeValue(forKey: 1)
                self.attributes.removeValue(forKey: 2)
            case 23: self.attributes.removeValue(forKey: 3)
            case 24: self.attributes.removeValue(forKey: 4)
            case 25:
                self.attributes.removeValue(forKey: 5)
                self.attributes.removeValue(forKey: 6)
            case 26: self.attributes[26] = value
            case 27: self.attributes.removeValue(forKey: 7)
            case 28: self.attributes.removeValue(forKey: 8)
            case 29: self.attributes.removeValue(forKey: 9)
            case 30...37, 90...97: self.attributes[30] = value
            case 39: self.attributes.removeValue(forKey: 30)
            case 40...47, 100...107: self.attributes[40] = value
            case 49: self.attributes.removeValue(forKey: 40)
            case 50: self.attributes.removeValue(forKey: 26)
            case 51, 52: self.attributes[51] = value
            case 53: self.attributes[53] = value
            case 54: self.attributes.removeValue(forKey: 51)
            case 55: self.attributes.removeValue(forKey: 53)
            case 59: self.attributes.removeValue(forKey: 58)
            case 60...64: self.attributes[60] = value
            case 65: self.attributes.removeValue(forKey: 60)
            case 73, 74: self.attributes[73] = value
            case 75: self.attributes.removeValue(forKey: 73)
            case 38, 48, 58:
                let key = code == 38 ? 30 : code == 48 ? 40 : 58
                if subparts.count > 1 {
                    self.attributes[key] = value
                } else if index + 1 < parts.count, let mode = Int(parts[index + 1]) {
                    let length = mode == 2 ? 5 : mode == 5 ? 3 : 0
                    if length > 0, index + length <= parts.count {
                        let color = parts[index..<(index + length)].compactMap { Int($0) }
                        if color.count == length, color.dropFirst(2).allSatisfy({ (0...255).contains($0) }) {
                            self.attributes[key] = color.map(String.init).joined(separator: ";")
                        }
                        index += length
                        continue
                    }
                }
            default: break
            }
            index += 1
        }
    }
}

private func balanceWrappedLines(
    _ lines: [String],
    ansiProtection: ANSISequenceProtection) -> [String]
{
    var carried = CarriedANSISpan()
    var hyperlinkBudget = 64 * 1024
    var balanced: [String] = []
    balanced.reserveCapacity(lines.count)
    for line in lines {
        let reopened = carried.reopenPrefix(hyperlinkBudget: &hyperlinkBudget) + line
        var next = CarriedANSISpan()
        next.consume(reopened, ansiProtection: ansiProtection)
        balanced.append(reopened + next.closeSuffix)
        carried = next
    }
    return balanced
}

private func padCell(_ text: String, width: Int, align: Table.ColumnAlignment?, padding: Int) -> String {
    let padded = String(repeating: " ", count: padding) + text + String(repeating: " ", count: padding)
    let padNeeded = max(0, width - visibleWidth(padded))
    switch align ?? .left {
    case .left:
        return padded + String(repeating: " ", count: padNeeded)
    case .right:
        return String(repeating: " ", count: padNeeded) + padded
    case .center:
        let left = padNeeded / 2
        let right = padNeeded - left
        return String(repeating: " ", count: left) + padded + String(repeating: " ", count: right)
    }
}

private func looksLikeDiff(_ text: String) -> Bool {
    let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    if lines
        .contains(where: {
            $0.hasPrefix("diff --git") || $0.hasPrefix("--- a/") || $0.hasPrefix("+++ b/") || $0.hasPrefix("@@ ")
        })
    {
        return true
    }
    let nonEmpty = lines.filter { !$0.isEmpty }
    guard nonEmpty.count >= 3 else { return false }
    let markers = nonEmpty.count(where: { ["+", "-", "@"].contains($0.prefix(1)) })
    return markers >= max(3, Int(Double(nonEmpty.count) * 0.6))
}

private func isReferenceLikeCode(_ code: CodeBlock) -> Bool {
    guard code.language == nil else { return false }
    let stripped = code.code.replacingOccurrences(
        of: #"^[ \t>]+"#,
        with: "",
        options: .regularExpression)
    return stripped.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") && stripped.contains("]:")
}

private func renderReferenceLikeCode(_ code: CodeBlock, ctx: RenderContext) -> [String] {
    let text = code.code
        .replacingOccurrences(
            of: #"^[ \t>]+"#,
            with: "",
            options: .regularExpression)
        .replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let line = text
    var out: [String] = []
    out.append(line + "\n")
    return out
}

private func listHasTightSpacing(_ list: ListItemContainer) -> Bool? {
    for item in list.listItems {
        let children = Array(item.blockChildren)
        if children.count > 1 { return false } // likely loose
        if let para = children.first as? Paragraph {
            let text = paragraphPlainText(para).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return false }
        }
    }
    return true
}

private func applyLabelParagraphs(_ blocks: [BlockMarkup]) -> [BlockMarkup] {
    var out: [BlockMarkup] = []
    var i = 0
    while i < blocks.count {
        let block = blocks[i]
        if let para = block as? Paragraph {
            let inline = Array(para.inlineChildren)
            if inline.count == 1, let text = inline.first as? Text {
                let trimmed = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
                let match = trimmed.wholeMatch(of: /^\[([^\]]+)\]$/)
                if let langSub = match?.output.1,
                   i + 1 < blocks.count,
                   var code = blocks[i + 1] as? CodeBlock,
                   code.language == nil
                {
                    code.language = String(langSub)
                    out.append(code)
                    i += 2
                    continue
                }
            }
        }
        out.append(block)
        i += 1
    }
    return out
}

private func mergeAdjacentCodeBlocks(_ blocks: [BlockMarkup]) -> [BlockMarkup] {
    var out: [BlockMarkup] = []
    var pending: CodeBlock?
    func flush() {
        if let p = pending { out.append(p); pending = nil }
    }
    for block in blocks {
        if let code = block as? CodeBlock {
            if var p = pending, (p.language ?? "") == (code.language ?? "") {
                let merged = trimTrailingNewlines(p.code) + "\n" + trimTrailingNewlines(code.code)
                p.code = merged
                pending = p
            } else {
                flush()
                pending = code
            }
            continue
        }
        if let list = block as? ListItemContainer, let flattened = flattenCodeList(list) {
            if var p = pending, (p.language ?? "") == (flattened.language ?? "") {
                let merged = trimTrailingNewlines(p.code) + "\n" + trimTrailingNewlines(flattened.code)
                p.code = merged
                pending = p
            } else {
                flush()
                pending = flattened
            }
            continue
        }
        flush()
        out.append(block)
    }
    flush()
    return out
}

private func mergeReferenceContinuations(_ blocks: [BlockMarkup]) -> [BlockMarkup] {
    var out: [BlockMarkup] = []
    var i = 0
    while i < blocks.count {
        let block = blocks[i]
        if let para = block as? Paragraph {
            let text = paragraphPlainText(para)
            let defPattern = /^\[(\d+|\w+)]:\s+\S.*"\s*$/
            if text.firstMatch(of: defPattern) != nil,
               i + 1 < blocks.count,
               let code = blocks[i + 1] as? CodeBlock,
               code.language == nil
            {
                let continuation = code.code
                    .replacingOccurrences(
                        of: #"^[ \t>]+"#,
                        with: " ",
                        options: .regularExpression)
                    .replacingOccurrences(
                        of: #"\s+"#,
                        with: " ",
                        options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                var head = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if head.hasSuffix("\"") { head.removeLast() }
                let merged = "\(head) \(continuation)".trimmingCharacters(in: .whitespaces)
                let mergedPara = Paragraph([Text(merged)])
                out.append(mergedPara)
                i += 2
                continue
            }
        }
        out.append(block)
        i += 1
    }
    return out
}

private func flattenCodeList(_ list: ListItemContainer) -> CodeBlock? {
    let items = Array(list.listItems)
    guard !items.isEmpty else { return nil }
    let codes: [CodeBlock] = items.compactMap { item in
        let children = Array(item.blockChildren)
        guard children.count == 1, let code = children.first as? CodeBlock else { return nil }
        return code
    }
    guard codes.count == items.count else { return nil }
    let sameLang = Set(codes.map { $0.language ?? "" }).count == 1
    let lang = sameLang ? codes.first?.language : nil
    let merged = codes.map(\.code).joined(separator: "\n")
    return CodeBlock(language: lang, merged)
}

private func trimTrailingNewlines(_ text: String) -> String {
    text.replacingOccurrences(of: "\n+$", with: "", options: .regularExpression)
}

private struct TableBox {
    let topLeft: String
    let topRight: String
    let bottomLeft: String
    let bottomRight: String
    let hSep: String
    let vSep: String
    let tSep: String
    let mSep: String
    let bSep: String
    let mLeft: String
    let mRight: String
}

private let unicodeBox = TableBox(
    topLeft: "┌",
    topRight: "┐",
    bottomLeft: "└",
    bottomRight: "┘",
    hSep: "─",
    vSep: "│",
    tSep: "┬",
    mSep: "┼",
    bSep: "┴",
    mLeft: "├",
    mRight: "┤")
private let asciiBox = TableBox(
    topLeft: "+",
    topRight: "+",
    bottomLeft: "+",
    bottomRight: "+",
    hSep: "-",
    vSep: "|",
    tSep: "+",
    mSep: "+",
    bSep: "+",
    mLeft: "+",
    mRight: "+")

extension Collection {
    fileprivate subscript(safe index: Index) -> Element? {
        guard indices.contains(index) else { return nil }
        return self[index]
    }
}

private func paragraphPlainText(_ para: Paragraph) -> String {
    var out = ""
    for inline in para.inlineChildren {
        switch inline {
        case let t as Text:
            out += t.string
        case let code as InlineCode:
            out += code.code
        case let strong as Strong:
            out += paragraphPlainText(Paragraph(strong.inlineChildren))
        case let emph as Emphasis:
            out += paragraphPlainText(Paragraph(emph.inlineChildren))
        case let del as Strikethrough:
            out += paragraphPlainText(Paragraph(del.inlineChildren))
        default:
            break
        }
    }
    return out
}
