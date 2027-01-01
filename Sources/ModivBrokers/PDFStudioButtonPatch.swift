import Foundation

// MARK: - Checkbox / Radio state writer

/// PDFKit rebuilds the appearance of any button widget whose state is set through its API and drops the
/// named "on" state, so the selection is lost on reopen. Buttons are therefore left untouched in PDFKit and
/// their `/AS` and `/V` names are appended to the written file as a standard PDF incremental update.
/// Only the classic cross-reference layout that PDFKit itself writes is supported; anything else returns false.
enum PDFButtonStatePatch {
    struct Change: Equatable {
        let pageIndex: Int
        let annotationIndex: Int
        /// "On" state name of the widget, or nil to clear it.
        let onState: String?
    }

    static func apply(_ changes: [Change], to url: URL) -> Bool {
        guard !changes.isEmpty else { return true }
        guard let data = try? Data(contentsOf: url), var file = File(bytes: [UInt8](data)) else { return false }

        var edited: [Int: Entries] = [:]
        var groupStates: [Int: String] = [:]
        for change in changes {
            guard let number = file.widgetObject(pageIndex: change.pageIndex, annotationIndex: change.annotationIndex),
                  var widget = edited[number] ?? file.dictionary(number) else { return false }
            let state = change.onState.map(encodeName) ?? "/Off"
            widget.set("/AS", state)
            if let parent = widget["/Parent"].flatMap(File.reference) {
                if widget["/V"] != nil { widget.set("/V", state) }
                if change.onState != nil || groupStates[parent] == nil { groupStates[parent] = state }
            } else {
                widget.set("/V", state)
            }
            edited[number] = widget
        }
        for (number, state) in groupStates {
            guard var parent = file.dictionary(number) else { return false }
            parent.set("/V", state)
            edited[number] = parent
        }

        do {
            try file.appendingUpdate(edited).write(to: url)
            return true
        } catch {
            return false
        }
    }

    private static func encodeName(_ name: String) -> String {
        var out = "/"
        for byte in name.utf8 {
            if byte > 0x20, byte < 0x7F, !"()<>[]{}/%#".utf8.contains(byte) {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out += String(format: "#%02X", byte)
            }
        }
        return out
    }

    /// Top-level dictionary entries with their values kept as raw bytes, so encrypted strings stay intact.
    private struct Entries {
        var pairs: [(key: String, value: [UInt8])]

        subscript(key: String) -> [UInt8]? { pairs.first { $0.key == key }?.value }

        mutating func set(_ key: String, _ value: String) {
            if let index = pairs.firstIndex(where: { $0.key == key }) {
                pairs[index].value = Array(value.utf8)
            } else {
                pairs.append((key, Array(value.utf8)))
            }
        }

        var serialized: [UInt8] {
            var out = Array("<<".utf8)
            for pair in pairs {
                out += Array(" \(pair.key) ".utf8)
                out += pair.value
            }
            out += Array(" >>".utf8)
            return out
        }
    }

    private struct Scanner {
        let bytes: [UInt8]
        var index: Int

        static let whitespace: Set<UInt8> = [0, 9, 10, 12, 13, 32]
        private static let delimiters: Set<UInt8> = Set("()<>[]{}/%".utf8)

        private func peek(_ offset: Int = 0) -> UInt8? {
            index + offset < bytes.count ? bytes[index + offset] : nil
        }

        mutating func skipSpace() {
            while let byte = peek() {
                if Self.whitespace.contains(byte) {
                    index += 1
                } else if byte == UInt8(ascii: "%") {
                    while let next = peek(), next != 10, next != 13 { index += 1 }
                } else {
                    return
                }
            }
        }

        mutating func word() -> String {
            skipSpace()
            let start = index
            while let byte = peek(), !Self.whitespace.contains(byte), !Self.delimiters.contains(byte) { index += 1 }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        /// Reads a dictionary starting at the current position.
        mutating func dictionary(depth: Int = 0) -> Entries? {
            skipSpace()
            guard depth < 64, peek() == UInt8(ascii: "<"), peek(1) == UInt8(ascii: "<") else { return nil }
            index += 2
            var pairs: [(key: String, value: [UInt8])] = []
            while true {
                skipSpace()
                if peek() == UInt8(ascii: ">"), peek(1) == UInt8(ascii: ">") {
                    index += 2
                    return Entries(pairs: pairs)
                }
                guard peek() == UInt8(ascii: "/") else { return nil }
                index += 1
                let key = "/" + word()
                skipSpace()
                let start = index
                guard skipValue(depth: depth + 1) else { return nil }
                pairs.append((key, Array(bytes[start..<index])))
            }
        }

        private mutating func skipValue(depth: Int) -> Bool {
            skipSpace()
            guard depth < 64, let first = peek() else { return false }
            switch first {
            case UInt8(ascii: "<"):
                if peek(1) == UInt8(ascii: "<") { return dictionary(depth: depth) != nil }
                while let byte = peek(), byte != UInt8(ascii: ">") { index += 1 }
                index += 1
                return index <= bytes.count
            case UInt8(ascii: "("):
                var open = 0
                while let byte = peek() {
                    index += 1
                    if byte == UInt8(ascii: "\\") {
                        index += 1
                    } else if byte == UInt8(ascii: "(") {
                        open += 1
                    } else if byte == UInt8(ascii: ")") {
                        open -= 1
                        if open == 0 { return true }
                    }
                }
                return false
            case UInt8(ascii: "["):
                index += 1
                while true {
                    skipSpace()
                    if peek() == UInt8(ascii: "]") {
                        index += 1
                        return true
                    }
                    guard skipValue(depth: depth + 1) else { return false }
                }
            case UInt8(ascii: "/"):
                index += 1
                _ = word()
                return true
            default:
                let token = word()
                guard !token.isEmpty else { return false }
                if Int(token) != nil {
                    let end = index
                    if Int(word()) == nil || word() != "R" { index = end }
                }
                return true
            }
        }
    }

    private struct File {
        let bytes: [UInt8]
        private var offsets: [Int: (offset: Int, generation: Int)] = [:]
        private var trailer = Entries(pairs: [])
        private var xrefOffset = 0

        init?(bytes: [UInt8]) {
            self.bytes = bytes
            let marker = Array("startxref".utf8)
            guard bytes.count > marker.count,
                  let start = stride(from: bytes.count - marker.count, through: 0, by: -1)
                      .first(where: { bytes[$0..<($0 + marker.count)].elementsEqual(marker) }) else { return nil }
            var tail = Scanner(bytes: bytes, index: start + marker.count)
            guard let offset = Int(tail.word()), offset > 0, offset < bytes.count else { return nil }
            xrefOffset = offset

            var table = Scanner(bytes: bytes, index: offset)
            guard table.word() == "xref" else { return nil }
            while true {
                let head = table.word()
                if head == "trailer" { break }
                guard let first = Int(head), let count = Int(table.word()), count >= 0, count < 1_000_000 else { return nil }
                for number in first..<(first + count) {
                    guard let position = Int(table.word()), let generation = Int(table.word()) else { return nil }
                    if table.word() == "n" { offsets[number] = (position, generation) }
                }
            }
            guard let dict = table.dictionary() else { return nil }
            trailer = dict
        }

        static func reference(_ raw: [UInt8]) -> Int? {
            var scanner = Scanner(bytes: raw, index: 0)
            guard let number = Int(scanner.word()), Int(scanner.word()) != nil, scanner.word() == "R" else { return nil }
            return number
        }

        private static func references(_ raw: [UInt8]) -> [Int] {
            let words = raw
                .split { Scanner.whitespace.contains($0) || $0 == UInt8(ascii: "[") || $0 == UInt8(ascii: "]") }
                .map { String(decoding: $0, as: UTF8.self) }
            guard words.count % 3 == 0 else { return [] }
            return stride(from: 0, to: words.count, by: 3).compactMap { Int(words[$0]) }
        }

        private func body(_ number: Int) -> Scanner? {
            guard let entry = offsets[number], entry.offset < bytes.count else { return nil }
            var scanner = Scanner(bytes: bytes, index: entry.offset)
            guard Int(scanner.word()) == number, Int(scanner.word()) != nil, scanner.word() == "obj" else { return nil }
            return scanner
        }

        func dictionary(_ number: Int) -> Entries? {
            var scanner = body(number)
            return scanner?.dictionary()
        }

        /// Resolves a value that is either an inline array or a reference to one.
        private func array(_ raw: [UInt8]) -> [Int] {
            guard let target = Self.reference(raw) else { return Self.references(raw) }
            guard var scanner = body(target) else { return [] }
            scanner.skipSpace()
            guard let end = bytes[scanner.index...].firstIndex(of: UInt8(ascii: "]")) else { return [] }
            return Self.references(Array(bytes[scanner.index...end]))
        }

        private func pages() -> [Int] {
            guard let root = trailer["/Root"].flatMap(Self.reference),
                  let top = dictionary(root)?["/Pages"].flatMap(Self.reference) else { return [] }
            var result: [Int] = []
            var visited: Set<Int> = []
            func walk(_ number: Int) {
                guard visited.insert(number).inserted, let node = dictionary(number) else { return }
                if let kids = node["/Kids"] {
                    array(kids).forEach(walk)
                } else {
                    result.append(number)
                }
            }
            walk(top)
            return result
        }

        func widgetObject(pageIndex: Int, annotationIndex: Int) -> Int? {
            let all = pages()
            guard all.indices.contains(pageIndex), let raw = dictionary(all[pageIndex])?["/Annots"] else { return nil }
            let annotations = array(raw)
            guard annotations.indices.contains(annotationIndex),
                  dictionary(annotations[annotationIndex])?["/Subtype"] == Array("/Widget".utf8) else { return nil }
            return annotations[annotationIndex]
        }

        mutating func appendingUpdate(_ objects: [Int: Entries]) -> Data {
            var out = bytes
            out.append(10)
            var table = "xref\n"
            for number in objects.keys.sorted() {
                let generation = offsets[number]?.generation ?? 0
                table += "\(number) 1\n" + String(format: "%010d %05d n \n", out.count, generation)
                out += Array("\(number) \(generation) obj\n".utf8)
                out += objects[number]?.serialized ?? []
                out += Array("\nendobj\n".utf8)
            }
            let start = out.count
            var newTrailer = trailer
            newTrailer.set("/Prev", String(xrefOffset))
            out += Array((table + "trailer\n").utf8)
            out += newTrailer.serialized
            out += Array("\nstartxref\n\(start)\n%%EOF\n".utf8)
            return Data(out)
        }
    }
}
