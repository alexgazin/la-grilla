import UIKit
import MusicDomain

/// 57 · The band sheet as a PDF, drawn from the layout alone: A4, or Letter in the US.
enum BandSheetPDF {
    enum Page: String, CaseIterable, Sendable {
        case a4, letter
        var size: CGSize { self == .a4 ? CGSize(width: 595, height: 842) : CGSize(width: 612, height: 792) }
        var title: String { self == .a4 ? "A4" : "Letter" }
        static var local: Page { Locale.current.region?.identifier == "US" ? .letter : .a4 }
    }

    private static let margin: CGFloat = 40
    private static let cellHeight: CGFloat = 38

    @MainActor static func render(_ layout: BandSheetLayout, page: Page) -> Data {
        let bounds = CGRect(origin: .zero, size: page.size)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: layout.header.title, kCGPDFContextCreator as String: "La Grilla"]
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)
        return renderer.pdfData { context in
            var drawer = Drawer(context: context, bounds: bounds)
            drawer.begin()
            drawer.header(layout.header)
            for part in layout.parts { drawer.part(part) }
            drawer.footer()
        }
    }

    /// Lays text and bar boxes down the page, starting a new page when one is full.
    @MainActor private struct Drawer {
        let context: UIGraphicsPDFRendererContext
        let bounds: CGRect
        var y: CGFloat = 0
        var pageNumber = 0
        var width: CGFloat { bounds.width - margin * 2 }

        nonisolated static var ink: UIColor { .black }
        nonisolated static var soft: UIColor { UIColor(white: 0.38, alpha: 1) }
        nonisolated static var rule: UIColor { UIColor(white: 0.72, alpha: 1) }

        mutating func begin() {
            context.beginPage()
            pageNumber += 1
            y = margin
        }

        mutating func ensure(_ height: CGFloat) {
            if y + height > bounds.height - margin - 18 { footer(); begin() }
        }

        func footer() {
            let text = String(format: NSLocalizedString("Page %d · La Grilla", comment: "Band sheet"), pageNumber)
            draw(text, font: .systemFont(ofSize: 8), color: Self.soft, in: CGRect(x: margin, y: bounds.height - margin + 4, width: width, height: 12), alignment: .right)
        }

        @discardableResult
        func draw(_ text: String, font: UIFont, color: UIColor = Drawer.ink, in rect: CGRect, alignment: NSTextAlignment = .left) -> CGFloat {
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            style.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
            let string = NSAttributedString(string: text, attributes: attributes)
            let measured = string.boundingRect(with: CGSize(width: rect.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            string.draw(with: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(rect.height, ceil(measured.height))), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            return ceil(measured.height)
        }

        func height(_ text: String, font: UIFont) -> CGFloat {
            ceil(NSAttributedString(string: text, attributes: [.font: font]).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
        }

        mutating func header(_ header: BandSheetLayout.Header) {
            y += draw(header.title, font: .boldSystemFont(ofSize: 22), in: CGRect(x: margin, y: y, width: width, height: 28)) + 4
            let line = String(format: NSLocalizedString("%@ · ♩ = %d", comment: "Band sheet"), header.key, header.tempo)
            y += draw(line, font: .systemFont(ofSize: 12), in: CGRect(x: margin, y: y, width: width, height: 16)) + 2
            y += draw(header.form, font: .systemFont(ofSize: 10), color: Self.soft, in: CGRect(x: margin, y: y, width: width, height: 14)) + 14
        }

        mutating func part(_ part: BandSheetLayout.Part) {
            let notes = part.notes.map { String(format: NSLocalizedString("%@: %@", comment: "Band sheet role note"), NSLocalizedString($0.role.title, comment: "Band role"), $0.text) }.joined(separator: "   ")
            let headerHeight: CGFloat = 20
            ensure(headerHeight + cellHeight + 4)
            let title = String(format: NSLocalizedString("%@ · %d bars", comment: "Band sheet"), part.name, part.bars)
            draw(title, font: .boldSystemFont(ofSize: 13), in: CGRect(x: margin, y: y, width: width * 0.6, height: headerHeight))
            if let transition = part.transition {
                draw(transition, font: .italicSystemFont(ofSize: 10), color: Self.soft, in: CGRect(x: margin + width * 0.4, y: y + 2, width: width * 0.6, height: headerHeight), alignment: .right)
            }
            y += headerHeight
            for row in part.rows {
                ensure(cellHeight + 2)
                self.row(row)
            }
            if !notes.isEmpty {
                let font = UIFont.systemFont(ofSize: 9.5)
                ensure(height(notes, font: font) + 4)
                y += draw(notes, font: font, color: Self.soft, in: CGRect(x: margin, y: y + 3, width: width, height: 12)) + 4
            }
            for line in part.lyrics {
                let font = UIFont.italicSystemFont(ofSize: 10)
                ensure(height(line, font: font) + 2)
                y += draw(line, font: font, in: CGRect(x: margin, y: y + 1, width: width, height: 12)) + 2
            }
            y += 14
        }

        mutating func row(_ row: BandSheetLayout.Row) {
            let cell = width / CGFloat(BandSheet.barsPerRow)
            guard let context = UIGraphicsGetCurrentContext() else { return }
            context.setStrokeColor(Self.rule.cgColor)
            context.setLineWidth(0.75)
            for (index, bar) in row.bars.enumerated() {
                let rect = CGRect(x: margin + CGFloat(index) * cell, y: y, width: cell, height: cellHeight)
                context.stroke(rect)
                draw("\(bar.number)", font: .systemFont(ofSize: 7), color: Self.soft, in: CGRect(x: rect.minX + 3, y: rect.minY + 2, width: 24, height: 9))
                let symbols = bar.chords.isEmpty ? "–" : bar.chords.joined(separator: "  ")
                let size: CGFloat = bar.chords.count > 2 ? 11 : 14
                draw(symbols, font: .boldSystemFont(ofSize: size), in: CGRect(x: rect.minX + 4, y: rect.midY - size * 0.62, width: cell - 8, height: size + 4), alignment: .center)
            }
            y += cellHeight
        }
    }
}
