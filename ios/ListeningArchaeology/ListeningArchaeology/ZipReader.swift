import Compression
import Foundation

/// ZIP のセントラルディレクトリを自前で解析する最小リーダー。
/// 対応: stored(0) / deflate(8)。ZIP64 は未対応（4GB超・65535件超は対象外）。
struct ZipEntry: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int

    var isDirectory: Bool { name.hasSuffix("/") }
    var fileName: String { (name as NSString).lastPathComponent }
    var pathExtension: String { (name as NSString).pathExtension.lowercased() }
}

enum ZipError: LocalizedError {
    case notZip
    case unsupportedMethod(UInt16)
    case corrupt(String)

    var errorDescription: String? {
        switch self {
        case .notZip:
            return "ZIP形式として読めませんでした（セントラルディレクトリが見つかりません）。"
        case .unsupportedMethod(let m):
            return "未対応の圧縮方式（method \(m)）です。"
        case .corrupt(let detail):
            return "ZIPの構造が壊れています: \(detail)"
        }
    }
}

struct ZipArchive: Sendable {
    let entries: [ZipEntry]

    init(data: Data) throws {
        // End of Central Directory (EOCD) を末尾から探す。
        // EOCD は最小22バイト、コメント最大65535バイト。
        let tailLength = min(data.count, 22 + 65535)
        guard tailLength >= 22 else { throw ZipError.notZip }
        let tailStart = data.count - tailLength
        var eocdOffset: Int? = nil
        var i = data.count - 22
        while i >= tailStart {
            if data.u32(at: i) == 0x06054b50 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset else { throw ZipError.notZip }
        let totalEntries = Int(data.u16(at: eocd + 10))
        var offset = Int(data.u32(at: eocd + 16))
        guard totalEntries != 0xFFFF, offset != 0xFFFFFFFF else {
            throw ZipError.corrupt("ZIP64には未対応です")
        }

        var result: [ZipEntry] = []
        result.reserveCapacity(totalEntries)
        for _ in 0..<totalEntries {
            guard offset + 46 <= data.count, data.u32(at: offset) == 0x02014b50 else {
                throw ZipError.corrupt("セントラルディレクトリの途中で途切れています")
            }
            let method = data.u16(at: offset + 10)
            let compressed = Int(data.u32(at: offset + 20))
            let uncompressed = Int(data.u32(at: offset + 24))
            let nameLength = Int(data.u16(at: offset + 28))
            let extraLength = Int(data.u16(at: offset + 30))
            let commentLength = Int(data.u16(at: offset + 32))
            let localOffset = Int(data.u32(at: offset + 42))
            let nameStart = offset + 46
            guard nameStart + nameLength <= data.count else {
                throw ZipError.corrupt("ファイル名が途切れています")
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
            // ZIPのファイル名はUTF-8フラグ前提。読めない場合はShift_JISを試す。
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .shiftJIS)
                ?? "(読めない名前)"
            result.append(ZipEntry(name: name, method: method,
                                   compressedSize: compressed,
                                   uncompressedSize: uncompressed,
                                   localHeaderOffset: localOffset))
            offset = nameStart + nameLength + extraLength + commentLength
        }
        entries = result
    }

    /// エントリの中身を取り出す。
    func extract(_ entry: ZipEntry, from data: Data) throws -> Data {
        let offset = entry.localHeaderOffset
        guard offset + 30 <= data.count, data.u32(at: offset) == 0x04034b50 else {
            throw ZipError.corrupt("ローカルヘッダが見つかりません: \(entry.name)")
        }
        let nameLength = Int(data.u16(at: offset + 26))
        let extraLength = Int(data.u16(at: offset + 28))
        let payloadStart = offset + 30 + nameLength + extraLength
        let payloadEnd = payloadStart + entry.compressedSize
        guard payloadStart <= data.count, payloadEnd <= data.count else {
            throw ZipError.corrupt("データが途切れています: \(entry.name)")
        }
        let payload = data.subdata(in: payloadStart..<payloadEnd)
        switch entry.method {
        case 0:
            return payload
        case 8:
            return try Self.inflate(payload, expectedSize: entry.uncompressedSize)
        default:
            throw ZipError.unsupportedMethod(entry.method)
        }
    }

    /// raw deflate を Compression framework で展開する。
    /// COMPRESSION_ZLIB は raw DEFLATE (RFC 1951) を扱う。
    static func inflate(_ payload: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        var output = Data(count: expectedSize)
        let written: Int = output.withUnsafeMutableBytes { outBuffer in
            payload.withUnsafeBytes { inBuffer in
                guard let outBase = outBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let inBase = inBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else { return 0 }
                return compression_decode_buffer(
                    outBase, expectedSize,
                    inBase, payload.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written == expectedSize else {
            throw ZipError.corrupt("deflate展開に失敗しました")
        }
        return output
    }
}

extension Data {
    /// リトルエンディアン読み取り。範囲外は0を返す（呼び出し側で長さを確認する前提）。
    func u16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        return UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func u32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        return UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }
}
