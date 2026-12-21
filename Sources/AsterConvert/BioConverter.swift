import Foundation

/// Turns FASTA, FASTQ and PDB files into readable plain text. Uses only
/// Foundation and never runs anything in place.
enum BioConverter {
    static func convert(
        source: URL,
        targetFormatID: String,
        output: URL,
        progress: ConversionEngine.Progress,
        isCancelled: () -> Bool
    ) throws {
        guard targetFormatID == "text" else {
            throw EngineError(code: "unsupported", message: "\(targetFormatID) is not a biology text target.")
        }
        if isCancelled() { throw EngineError.cancelled }
        guard let data = try? Data(contentsOf: source) else {
            throw EngineError(code: "read", message: "“\(source.lastPathComponent)” cannot be read.")
        }
        progress(0.3, "Reading sequence…")
        let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
        let ext = source.pathExtension.lowercased()
        let result: String
        switch ext {
        case "fa", "fasta", "fna", "faa", "ffn", "frn":
            result = fastaText(raw)
        case "fq", "fastq":
            result = fastqText(raw)
        case "pdb", "ent":
            result = pdbText(raw)
        default:
            throw EngineError(code: "unsupported", message: "“\(source.lastPathComponent)” is not a supported sequence file.")
        }
        if isCancelled() { throw EngineError.cancelled }
        progress(0.8, "Writing text…")
        do {
            try result.write(to: output, atomically: true, encoding: .utf8)
        } catch {
            throw EngineError(code: "write", message: "The sequence text could not be written.")
        }
    }

    private static func fastaText(_ raw: String) -> String {
        var records: [(header: String, sequence: String)] = []
        var header: String?
        var sequence = ""
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix(">") {
                if let header { records.append((header, sequence)) }
                header = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                sequence = ""
            } else if header != nil {
                sequence += trimmed
            }
        }
        if let header { records.append((header, sequence)) }
        guard !records.isEmpty else { return raw }
        var lines: [String] = []
        for record in records {
            lines.append(">\(record.header)")
            lines.append(record.sequence)
            lines.append("Length: \(record.sequence.count)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func fastqText(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var result: [String] = []
        var index = 0
        var record = 1
        while index + 3 < lines.count {
            let header = lines[index].trimmingCharacters(in: .whitespaces)
            let sequence = lines[index + 1].trimmingCharacters(in: .whitespaces)
            let quality = lines[index + 3].trimmingCharacters(in: .whitespaces)
            result.append("Record \(record)")
            result.append(header.hasPrefix("@") ? String(header.dropFirst()) : header)
            result.append("Sequence: \(sequence)")
            result.append("Quality: \(quality)")
            result.append("Length: \(sequence.count)")
            result.append("")
            index += 4
            record += 1
        }
        return result.isEmpty ? raw : result.joined(separator: "\n")
    }

    private static func pdbText(_ raw: String) -> String {
        var title: [String] = []
        var header: [String] = []
        var atoms: [String] = []
        for line in raw.components(separatedBy: .newlines) {
            if line.hasPrefix("TITLE") {
                title.append(String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("HEADER") {
                header.append(String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("ATOM") || line.hasPrefix("HETATM") {
                let atomName = line.count > 16 ? String(line[line.index(line.startIndex, offsetBy: 12)..<line.index(line.startIndex, offsetBy: min(16, line.count))]).trimmingCharacters(in: .whitespaces) : ""
                let residue = line.count > 20 ? line[line.index(line.startIndex, offsetBy: 17)..<line.index(line.startIndex, offsetBy: min(20, line.count))] : ""
                atoms.append("\(atomName) \(residue)")
            }
        }
        var lines: [String] = []
        if !header.isEmpty { lines.append(header.joined(separator: " ")) }
        if !title.isEmpty { lines.append(title.joined(separator: " ")) }
        lines.append("Atoms: \(atoms.count)")
        if !atoms.isEmpty {
            lines.append("")
            lines.append(contentsOf: atoms.prefix(200))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
