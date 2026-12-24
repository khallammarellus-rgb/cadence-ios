import Foundation

/// Minimal .xlsx (Office Open XML) writer, styled like the Cadence evidence log: Yale Blue header
/// bar with a Satin Scarlet rule, Arial, Space White / Steel Mist banded rows with Fog rules,
/// no gridlines, Yale Blue tabs, frozen header and filters. Entries are stored (uncompressed).
enum XLSXWorkbook {

    // MARK: Cell model

    /// Number formats. Each has a light and a banded body style (see `stylesXML`).
    enum CellStyle: Int, CaseIterable {
        case plain = 0
        case dateTime
        case duration   // [h]:mm:ss
        case pace       // [m]:ss
        case twoDecimals
        case integer
        case date
    }

    enum Cell {
        case text(String)
        case number(Double, CellStyle)
        case empty
    }

    struct Sheet {
        var name: String
        var headers: [String]
        var columnWidths: [Double]
        var rows: [[Cell]]
    }

    // MARK: Brand (Cadence evidence log palette)

    private enum Brand {
        static let yaleBlue = "FF04356A"      // header bar, tabs
        static let satinScarlet = "FFB32134"  // header rule
        static let spaceWhite = "FFF8FBF2"    // rows
        static let steelMist = "FFE9F0F5"     // alternate rows
        static let fog = "FFCDD3C9"           // row rules
        static let ink = "FF1A1B1C"           // body text
        static let font = "Arial"
    }

    private static let headerStyleIndex = 1
    private static func bodyStyleIndex(_ style: CellStyle, banded: Bool) -> Int {
        2 + style.rawValue * 2 + (banded ? 1 : 0)
    }

    // MARK: Dates (Excel serial days, local time)

    private static let excelEpoch: Date = {
        var c = DateComponents()
        c.year = 1899; c.month = 12; c.day = 30
        return Calendar.current.date(from: c) ?? Date(timeIntervalSince1970: -2_209_161_600)
    }()

    static func serial(from date: Date) -> Double {
        let offset = Double(TimeZone.current.secondsFromGMT(for: date))
        let epochOffset = Double(TimeZone.current.secondsFromGMT(for: excelEpoch))
        return (date.timeIntervalSince(excelEpoch) + offset - epochOffset) / 86_400
    }

    // MARK: Write

    static func data(sheets: [Sheet]) -> Data {
        var files: [(String, Data)] = []
        files.append(("[Content_Types].xml", Data(contentTypes(sheetCount: sheets.count).utf8)))
        files.append(("_rels/.rels", Data(rootRels.utf8)))
        files.append(("xl/workbook.xml", Data(workbookXML(sheets: sheets).utf8)))
        files.append(("xl/_rels/workbook.xml.rels", Data(workbookRels(sheetCount: sheets.count).utf8)))
        files.append(("xl/styles.xml", Data(stylesXML.utf8)))
        for (i, sheet) in sheets.enumerated() {
            files.append(("xl/worksheets/sheet\(i + 1).xml", Data(sheetXML(sheet).utf8)))
        }
        return ZipArchive.store(files)
    }

    private static func contentTypes(sheetCount: Int) -> String {
        var s = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        """
        for i in 1...max(sheetCount, 1) {
            s += "<Override PartName=\"/xl/worksheets/sheet\(i).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }
        return s + "</Types>"
    }

    private static let rootRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
    </Relationships>
    """

    private static func workbookXML(sheets: [Sheet]) -> String {
        var s = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>
        """
        for (i, sheet) in sheets.enumerated() {
            s += "<sheet name=\"\(escape(sheet.name))\" sheetId=\"\(i + 1)\" r:id=\"rId\(i + 1)\"/>"
        }
        s += "</sheets><definedNames>"
        for (i, sheet) in sheets.enumerated() where !sheet.headers.isEmpty {
            let ref = "$A$1:$\(columnName(sheet.headers.count - 1))$\(sheet.rows.count + 1)"
            s += "<definedName name=\"_xlnm._FilterDatabase\" localSheetId=\"\(i)\" hidden=\"1\">'\(escape(sheet.name))'!\(ref)</definedName>"
        }
        return s + "</definedNames></workbook>"
    }

    private static func workbookRels(sheetCount: Int) -> String {
        var s = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        """
        for i in 1...max(sheetCount, 1) {
            s += "<Relationship Id=\"rId\(i)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(i).xml\"/>"
        }
        s += "<Relationship Id=\"rId\(sheetCount + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
        return s + "</Relationships>"
    }

    /// cellXfs: 0 default, 1 header, then (light, banded) per `CellStyle` in order.
    private static let stylesXML: String = {
        let numFmtIDs: [CellStyle: Int] = [
            .plain: 0, .dateTime: 164, .duration: 165, .pace: 166, .twoDecimals: 2, .integer: 1, .date: 167
        ]
        var xfs = """
        <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>\
        <xf numFmtId="0" fontId="1" fillId="2" borderId="2" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf>
        """
        for style in CellStyle.allCases {
            let fmt = numFmtIDs[style] ?? 0
            for fill in [3, 4] {
                xfs += "<xf numFmtId=\"\(fmt)\" fontId=\"0\" fillId=\"\(fill)\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"left\" vertical=\"top\"/></xf>"
            }
        }
        let fog = "<color rgb=\"\(Brand.fog)\"/>"
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <numFmts count="4">\
        <numFmt numFmtId="164" formatCode="yyyy-mm-dd h:mm AM/PM"/>\
        <numFmt numFmtId="165" formatCode="[h]:mm:ss"/>\
        <numFmt numFmtId="166" formatCode="[m]:ss"/>\
        <numFmt numFmtId="167" formatCode="yyyy-mm-dd"/>\
        </numFmts>\
        <fonts count="2">\
        <font><sz val="12"/><color rgb="\(Brand.ink)"/><name val="\(Brand.font)"/><family val="2"/></font>\
        <font><b/><sz val="12"/><color rgb="FFFFFFFF"/><name val="\(Brand.font)"/><family val="2"/></font>\
        </fonts>\
        <fills count="5">\
        <fill><patternFill patternType="none"/></fill>\
        <fill><patternFill patternType="gray125"/></fill>\
        <fill><patternFill patternType="solid"><fgColor rgb="\(Brand.yaleBlue)"/><bgColor indexed="64"/></patternFill></fill>\
        <fill><patternFill patternType="solid"><fgColor rgb="\(Brand.spaceWhite)"/><bgColor indexed="64"/></patternFill></fill>\
        <fill><patternFill patternType="solid"><fgColor rgb="\(Brand.steelMist)"/><bgColor indexed="64"/></patternFill></fill>\
        </fills>\
        <borders count="3">\
        <border><left/><right/><top/><bottom/><diagonal/></border>\
        <border><left style="thin">\(fog)</left><right style="thin">\(fog)</right><top style="thin">\(fog)</top><bottom style="thin">\(fog)</bottom><diagonal/></border>\
        <border><left style="thin">\(fog)</left><right style="thin">\(fog)</right><top style="thin">\(fog)</top><bottom style="medium"><color rgb="\(Brand.satinScarlet)"/></bottom><diagonal/></border>\
        </borders>\
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
        <cellXfs count="\(2 + CellStyle.allCases.count * 2)">\(xfs)</cellXfs>\
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>\
        </styleSheet>
        """
    }()

    private static func sheetXML(_ sheet: Sheet) -> String {
        let lastColumn = columnName(max(sheet.headers.count, 1) - 1)
        let lastRow = sheet.rows.count + 1
        var s = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <sheetPr><tabColor rgb="\(Brand.yaleBlue)"/></sheetPr>\
        <dimension ref="A1:\(lastColumn)\(lastRow)"/>\
        <sheetViews><sheetView showGridLines="0" workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>\
        <sheetFormatPr defaultRowHeight="16"/>
        """
        if !sheet.columnWidths.isEmpty {
            s += "<cols>"
            for (i, w) in sheet.columnWidths.enumerated() {
                s += "<col min=\"\(i + 1)\" max=\"\(i + 1)\" width=\"\(w)\" customWidth=\"1\"/>"
            }
            s += "</cols>"
        }
        s += "<sheetData>"

        // Header bar
        s += "<row r=\"1\" ht=\"24\" customHeight=\"1\">"
        for (c, title) in sheet.headers.enumerated() {
            s += "<c r=\"\(columnName(c))1\" s=\"\(headerStyleIndex)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(title))</t></is></c>"
        }
        s += "</row>"

        // Body: every column gets a styled cell so the banding and rules run edge to edge.
        for (i, row) in sheet.rows.enumerated() {
            s += bodyRowXML(row, rowNumber: i + 2, columnCount: max(sheet.headers.count, row.count), banded: i % 2 == 1)
        }
        s += "</sheetData>"
        if !sheet.headers.isEmpty {
            s += "<autoFilter ref=\"A1:\(lastColumn)\(lastRow)\"/>"
        }
        return s + "</worksheet>"
    }

    private static func bodyRowXML(_ row: [Cell], rowNumber r: Int, columnCount: Int, banded: Bool) -> String {
        var s = "<row r=\"\(r)\">"
        for c in 0..<columnCount {
            let ref = columnName(c) + String(r)
            let cell = c < row.count ? row[c] : .empty
            switch cell {
            case .empty:
                s += "<c r=\"\(ref)\" s=\"\(bodyStyleIndex(.plain, banded: banded))\"/>"
            case .text(let text):
                s += "<c r=\"\(ref)\" s=\"\(bodyStyleIndex(.plain, banded: banded))\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(text))</t></is></c>"
            case .number(let value, let style):
                let index = bodyStyleIndex(style, banded: banded)
                if value.isFinite {
                    s += "<c r=\"\(ref)\" s=\"\(index)\"><v>\(value)</v></c>"
                } else {
                    s += "<c r=\"\(ref)\" s=\"\(index)\"/>"
                }
            }
        }
        return s + "</row>"
    }

    static func columnName(_ index: Int) -> String {
        var n = index + 1
        var name = ""
        while n > 0 {
            let rem = (n - 1) % 26
            name = String(UnicodeScalar(UInt8(65 + rem))) + name
            n = (n - 1) / 26
        }
        return name
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                // XML 1.0 disallows most control characters.
                if ch.value < 0x20 && ch != "\n" && ch != "\t" && ch != "\r" { continue }
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}

// MARK: - Zip (stored entries)

enum ZipArchive {
    /// Builds a zip with every entry stored (no compression).
    static func store(_ files: [(String, Data)]) -> Data {
        var out = Data()
        var central = Data()
        for (path, data) in files {
            let name = Data(path.utf8)
            let crc = CRC32.checksum(data)
            let offset = UInt32(out.count)
            // Local file header
            out.appendLE(UInt32(0x04034b50))
            out.appendLE(UInt16(20))          // version needed
            out.appendLE(UInt16(0x0800))      // UTF-8 names
            out.appendLE(UInt16(0))           // stored
            out.appendLE(UInt16(0))           // time
            out.appendLE(UInt16(0x21))        // date 1980-01-01
            out.appendLE(crc)
            out.appendLE(UInt32(data.count))
            out.appendLE(UInt32(data.count))
            out.appendLE(UInt16(name.count))
            out.appendLE(UInt16(0))
            out.append(name)
            out.append(data)
            // Central directory entry
            central.appendLE(UInt32(0x02014b50))
            central.appendLE(UInt16(20))
            central.appendLE(UInt16(20))
            central.appendLE(UInt16(0x0800))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0x21))
            central.appendLE(crc)
            central.appendLE(UInt32(data.count))
            central.appendLE(UInt32(data.count))
            central.appendLE(UInt16(name.count))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt32(0))
            central.appendLE(offset)
            central.append(name)
        }
        let centralOffset = UInt32(out.count)
        out.append(central)
        out.appendLE(UInt32(0x06054b50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(files.count))
        out.appendLE(UInt16(files.count))
        out.appendLE(UInt32(central.count))
        out.appendLE(centralOffset)
        out.appendLE(UInt16(0))
        return out
    }
}

private enum CRC32 {
    static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func appendLE(_ v: UInt16) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func appendLE(_ v: UInt32) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
}
