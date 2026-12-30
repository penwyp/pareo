import Foundation
#if os(macOS)
import CoreFoundation
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum SourceEncoding: String, Sendable, CaseIterable {
    case utf8 = "UTF-8", utf16LE = "UTF-16LE", utf16BE = "UTF-16BE"
    case utf32LE = "UTF-32LE", utf32BE = "UTF-32BE", gb18030 = "GB18030"

    fileprivate var foundation: String.Encoding? {
        switch self {
        case .utf8: .utf8
        case .utf16LE: .utf16LittleEndian
        case .utf16BE: .utf16BigEndian
        case .utf32LE: .utf32LittleEndian
        case .utf32BE: .utf32BigEndian
        case .gb18030:
            #if os(macOS)
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            #else
            nil
            #endif
        }
    }

    fileprivate var bom: [UInt8] {
        switch self {
        case .utf8: [0xef, 0xbb, 0xbf]
        case .utf16LE: [0xff, 0xfe]
        case .utf16BE: [0xfe, 0xff]
        case .utf32LE: [0xff, 0xfe, 0, 0]
        case .utf32BE: [0, 0, 0xfe, 0xff]
        case .gb18030: []
        }
    }

    fileprivate func encode(_ text: String) -> Data? {
        guard let foundation else { return nil }
        return text.data(using: foundation, allowLossyConversion: false)
    }

    // Without a BOM, only accept wide text when there is consistent byte-order
    // evidence. Never reinterpret an arbitrary NUL-containing file as Unicode.
    private static func unsignedWideEncoding(_ data: Data) -> Self? {
        for width in [4, 2] where data.count >= width * 2 && data.count.isMultiple(of: width) {
            let count = min(data.count / width, 1024)
            var little = 0, big = 0
            for i in 0..<count {
                let start = data.startIndex + i * width
                let chunk = data[start..<(start + width)]
                if chunk[start] != 0 && chunk.dropFirst().allSatisfy({ $0 == 0 }) { little += 1 }
                if chunk.last != 0 && chunk.dropLast().allSatisfy({ $0 == 0 }) { big += 1 }
            }
            if little >= 2 && big == 0 { return width == 4 ? .utf32LE : .utf16LE }
            if big >= 2 && little == 0 { return width == 4 ? .utf32BE : .utf16BE }
        }
        return nil
    }

    static func decode(_ data: Data) throws -> (text: String, encoding: Self, hasBOM: Bool, isLossy: Bool) {
        // UTF-32LE shares its first two bytes with UTF-16LE.
        let signature = [Self.utf32LE, .utf32BE, .utf16LE, .utf16BE, .utf8].first { data.starts(with: $0.bom) }
        let payload = data.dropFirst(signature?.bom.count ?? 0)
        if let encoding = signature ?? (payload.contains(0) ? unsignedWideEncoding(payload) : nil), encoding != .utf8 {
            guard let format = encoding.foundation else { throw DocumentError.binary }
            if let text = String(data: payload, encoding: format), encoding.encode(text) == payload {
                if signature == nil && text.unicodeScalars.contains(where: { $0.value < 32 && ![9, 10, 13].contains($0.value) }) {
                    throw DocumentError.binary
                }
                return (text, encoding, signature != nil, false)
            }
            guard signature != nil else { throw DocumentError.binary }
            // Foundation can silently truncate incomplete code units. Preserve
            // the readable prefix, but never allow saving over these bytes.
            let width = encoding == .utf32LE || encoding == .utf32BE ? 4 : 2
            let complete = payload.dropLast(payload.count % width)
            return ((String(data: complete, encoding: format) ?? "") + "\u{fffd}", encoding, true, true)
        }
        guard !payload.contains(0) else { throw DocumentError.binary }
        if let text = String(data: payload, encoding: .utf8) {
            // Foundation strips a leading U+FEFF. A second one belongs to the payload.
            if payload.starts(with: Self.utf8.bom) { return (String(decoding: payload, as: UTF8.self), .utf8, true, false) }
            return (text, .utf8, signature != nil, false)
        }
        if signature == nil, let gb = Self.gb18030.foundation,
           let text = String(data: payload, encoding: gb), Self.gb18030.encode(text) == payload {
            return (text, .gb18030, false, false)
        }
        return (String(decoding: payload, as: UTF8.self), .utf8, signature != nil, true)
    }
}

public enum LineEnding: String, Sendable {
    case lf = "LF", crlf = "CRLF", cr = "CR", mixed = "混合换行"

    fileprivate static func detect(_ text: String) -> Self {
        guard text.utf8.contains(13) else { return .lf }
        var found: Self?
        var bytes = text.utf8.makeIterator()
        var current = bytes.next()
        while let byte = current {
            current = bytes.next()
            guard byte == 13 || byte == 10 else { continue }
            let separator: Self = byte == 10 ? .lf : current == 10 ? .crlf : .cr
            if let found, found != separator { return .mixed }
            found = separator
            if separator == .crlf { current = bytes.next() }
        }
        return found ?? .lf
    }

    fileprivate static func normalize(_ text: String) -> String {
        guard text.utf8.contains(13) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
            .replacingOccurrences(of: "\r", with: "\n", options: .literal)
    }

    private static func separators(_ text: String) -> [Character] {
        Array(text.lazy.filter { $0 == "\r" || $0 == "\r\n" || $0 == "\n" })
    }

    fileprivate func restore(_ text: String, original: String) -> String? {
        let normalized = Self.normalize(text)
        switch self {
        case .lf: return normalized
        case .crlf: return normalized.replacingOccurrences(of: "\n", with: "\r\n")
        case .cr: return normalized.replacingOccurrences(of: "\n", with: "\r")
        case .mixed:
            // Preserve each original terminator by line. Adding or removing
            // breaks makes their mapping ambiguous and requires Save As.
            let separators = Self.separators(original)
            let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
            guard lines.count == separators.count + 1 else { return nil }
            var result = String(lines[0])
            for (separator, line) in zip(separators, lines.dropFirst()) {
                result.append(separator)
                result.append(contentsOf: line)
            }
            return result
        }
    }
}

public struct SourceDocument: Sendable, Equatable {
    /// Decoded text without BOM, with the exact on-disk line endings.
    public var text: String
    public var encoding: SourceEncoding
    public var hasBOM: Bool
    public var eol: LineEnding
    public var isLossy: Bool
    public var posixPermissions: Int?
    public var byteCount: Int
    public var normalizedText: String { LineEnding.normalize(text) }

    public func restoringLineEndings(_ edited: String) -> String? {
        eol.restore(edited, original: text)
    }

    public init(text: String, encoding: SourceEncoding = .utf8, hasBOM: Bool = false,
                eol: LineEnding = .lf, isLossy: Bool = false, posixPermissions: Int? = nil,
                byteCount: Int? = nil) {
        self.text = text
        self.encoding = encoding
        self.hasBOM = hasBOM
        self.eol = eol
        self.isLossy = isLossy
        self.posixPermissions = posixPermissions
        self.byteCount = byteCount ?? text.utf8.count
    }
}

public extension Reader {
    static func readSource(_ url: URL) throws -> SourceDocument {
        guard url.isFileURL else { throw DocumentError.notRegularFile }
        let target = url.resolvingSymlinksInPath()
        let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw DocumentError.notRegularFile }
        let data = try Data(contentsOf: target, options: .mappedIfSafe)
        let decoded = try SourceEncoding.decode(data)
        return SourceDocument(text: decoded.text, encoding: decoded.encoding, hasBOM: decoded.hasBOM,
                              eol: .detect(decoded.text), isLossy: decoded.isLossy,
                              posixPermissions: attributes[.posixPermissions] as? Int, byteCount: data.count)
    }

    static func encodeLossless(_ text: String, metadata: SourceDocument) -> Data? {
        guard !metadata.isLossy, !metadata.hasBOM || !metadata.encoding.bom.isEmpty,
              let source = metadata.restoringLineEndings(text),
              let payload = metadata.encoding.encode(source) else { return nil }
        if metadata.encoding == .gb18030 {
            // Some legacy code points have non-bijective mappings. Swift string
            // equality also considers canonical equivalents equal, so check bytes.
            guard let format = metadata.encoding.foundation,
                  let decoded = String(data: payload, encoding: format),
                  decoded.utf8.elementsEqual(source.utf8) else { return nil }
        }
        return metadata.hasBOM ? Data(metadata.encoding.bom) + payload : payload
    }

    /// Stage data and permissions in the destination directory. A failed write,
    /// permission change or final version check leaves the original untouched.
    static func writeAtomically(_ data: Data, to url: URL, posixPermissions: Int?,
                                beforeReplace: () throws -> Void = {}) throws {
        guard url.isFileURL else { throw DocumentError.notRegularFile }
        let target = url.resolvingSymlinksInPath()
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".pareo.\(UUID().uuidString)").path
        // Let the kernel apply umask for new files without changing the process-wide mask.
        let mode: mode_t = posixPermissions == nil ? 0o666 : 0o600
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { unlink(temporary) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        if let permissions = posixPermissions, fchmod(fd, mode_t(permissions & 0o7777)) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try handle.synchronize()
        try handle.close()
        try beforeReplace()
        if rename(temporary, target.path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
