import Compression
import Foundation

/// Fetches, decodes (both Protobuf `seg.so` and legacy raw-deflate XML), and sends Bilibili Web Danmaku.
public struct BiliDanmakuService: Sendable {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient = .shared) {
        self.client = client
    }

    /// Fetches danmaku for a video `cid`. Tries Web Protobuf `seg.so` first and falls back to `comment.bilibili.com/{cid}.xml`.
    public func fetchDanmaku(cid: Int64, segmentIndex: Int = 1) async throws -> [DanmakuItem] {
        do {
            let protoData = try await client.requestRawBytes(
                urlString: "https://api.bilibili.com/x/v2/dm/web/seg.so",
                params: [
                    "type": "1",
                    "oid": String(cid),
                    "segment_index": String(segmentIndex)
                ]
            )
            let parsed = DanmakuProtobufDecoder.decodeSegReply(protoData)
            if !parsed.isEmpty {
                return parsed.sorted { $0.timeSeconds < $1.timeSeconds }
            }
        } catch {
            // Fall back to XML endpoint below
        }

        let xmlBytes = try await client.requestRawBytes(
            urlString: "https://comment.bilibili.com/\(cid).xml"
        )
        let decompressed = Self.decompressIfNeeded(xmlBytes)
        return DanmakuXMLParser.parse(data: decompressed).sorted { $0.timeSeconds < $1.timeSeconds }
    }

    /// Posts a new Danmaku bullet to the video (`POST /x/v2/dm/post`).
    public func sendDanmaku(
        aid: Int64,
        cid: Int64,
        message: String,
        progressMilliseconds: Int,
        colorRGB: UInt32 = 0xFFFFFF,
        fontSize: Int = 25,
        mode: DanmakuMode = .scrolling
    ) async throws {
        let _: BiliEmptyData = try await client.postForm(
            urlString: "https://api.bilibili.com/x/v2/dm/post",
            form: [
                "type": "1",
                "oid": String(cid),
                "msg": message,
                "aid": String(aid),
                "progress": String(max(0, progressMilliseconds)),
                "color": String(colorRGB),
                "fontsize": String(fontSize),
                "pool": "0",
                "mode": String(mode.rawValue),
                "rnd": String(Int64(Date().timeIntervalSince1970 * 1_000_000)),
                "plat": "1"
            ]
        )
    }

    /// Decompresses raw DEFLATE payloads returned by `comment.bilibili.com/{cid}.xml`.
    public static func decompressIfNeeded(_ data: Data) -> Data {
        if let prefix = String(data: data.prefix(16), encoding: .utf8),
           prefix.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
            return data
        }
        return inflateRawDeflate(data) ?? data
    }

    private static func inflateRawDeflate(_ compressed: Data) -> Data? {
        guard !compressed.isEmpty else { return nil }
        var output = Data()
        let bufferSize = 64 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { dstBuffer.deallocate() }

        return compressed.withUnsafeBytes { rawBuffer -> Data? in
            guard let baseAddress = rawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                return nil
            }
            var stream = compression_stream(
                dst_ptr: dstBuffer,
                dst_size: bufferSize,
                src_ptr: baseAddress,
                src_size: compressed.count,
                state: nil
            )
            var status = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            guard status != COMPRESSION_STATUS_ERROR else { return nil }
            defer { compression_stream_destroy(&stream) }

            repeat {
                stream.dst_ptr = dstBuffer
                stream.dst_size = bufferSize
                status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = bufferSize - stream.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }
            } while status == COMPRESSION_STATUS_OK

            return status == COMPRESSION_STATUS_END ? output : nil
        }
    }
}

// MARK: - Zero-Dependency Protobuf Wire Decoder for `DmSegMobileReply`

public enum DanmakuProtobufDecoder {
    /// Decodes Bilibili `DmSegMobileReply` (`repeated DanmakuElem elems = 1`).
    public static func decodeSegReply(_ data: Data) -> [DanmakuItem] {
        var reader = ProtoReader(data: data)
        var items: [DanmakuItem] = []

        while reader.hasRemaining {
            guard let tag = reader.readVarint() else { break }
            let fieldNumber = Int(tag >> 3)
            let wireType = Int(tag & 0x07)

            if fieldNumber == 1 && wireType == 2 {
                guard let elemData = reader.readLengthDelimited() else { break }
                if let item = decodeElem(elemData) {
                    items.append(item)
                }
            } else {
                if !reader.skip(wireType: wireType) { break }
            }
        }
        return items
    }

    private static func decodeElem(_ data: Data) -> DanmakuItem? {
        var reader = ProtoReader(data: data)
        var id: Int64 = 0
        var progressMs: Int32 = 0
        var mode: Int32 = 1
        var fontsize: Int32 = 25
        var color: UInt32 = 0xFFFFFF
        var content = ""
        var ctime: Int64 = 0

        while reader.hasRemaining {
            guard let tag = reader.readVarint() else { break }
            let field = Int(tag >> 3)
            let wire = Int(tag & 0x07)

            switch (field, wire) {
            case (1, 0):
                id = Int64(bitPattern: reader.readVarint() ?? 0)
            case (2, 0):
                progressMs = Int32(truncatingIfNeeded: reader.readVarint() ?? 0)
            case (3, 0):
                mode = Int32(truncatingIfNeeded: reader.readVarint() ?? 1)
            case (4, 0):
                fontsize = Int32(truncatingIfNeeded: reader.readVarint() ?? 25)
            case (5, 0):
                color = UInt32(truncatingIfNeeded: reader.readVarint() ?? 0xFFFFFF)
            case (7, 2):
                if let strData = reader.readLengthDelimited() {
                    content = String(data: strData, encoding: .utf8) ?? ""
                }
            case (8, 0):
                ctime = Int64(bitPattern: reader.readVarint() ?? 0)
            default:
                if !reader.skip(wireType: wire) { return nil }
            }
        }

        guard !content.isEmpty else { return nil }
        return DanmakuItem(
            id: id == 0 ? "\(progressMs)-\(content.hashValue)" : String(id),
            timeSeconds: Double(max(0, progressMs)) / 1000.0,
            mode: DanmakuMode(rawMode: Int(mode)),
            fontSize: Double(fontsize > 0 ? fontsize : 25),
            colorRGB: color,
            sentTimestamp: ctime,
            content: content
        )
    }

    private struct ProtoReader {
        let bytes: [UInt8]
        var offset: Int = 0

        init(data: Data) {
            self.bytes = Array(data)
        }

        var hasRemaining: Bool { offset < bytes.count }

        mutating func readVarint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while offset < bytes.count {
                let byte = bytes[offset]
                offset += 1
                result |= UInt64(byte & 0x7F) << shift
                if (byte & 0x80) == 0 {
                    return result
                }
                shift += 7
                if shift >= 64 { return nil }
            }
            return nil
        }

        mutating func readLengthDelimited() -> Data? {
            guard let length = readVarint() else { return nil }
            let count = Int(length)
            guard count >= 0, offset + count <= bytes.count else { return nil }
            let slice = bytes[offset..<(offset + count)]
            offset += count
            return Data(slice)
        }

        mutating func skip(wireType: Int) -> Bool {
            switch wireType {
            case 0:
                return readVarint() != nil
            case 1:
                guard offset + 8 <= bytes.count else { return false }
                offset += 8
                return true
            case 2:
                return readLengthDelimited() != nil
            case 5:
                guard offset + 4 <= bytes.count else { return false }
                offset += 4
                return true
            default:
                return false
            }
        }
    }
}

// MARK: - XML Danmaku Parser (`comment.bilibili.com/{cid}.xml`)

public final class DanmakuXMLParser: NSObject, XMLParserDelegate {
    private var items: [DanmakuItem] = []
    private var currentP: String?
    private var currentText: String = ""

    public static func parse(data: Data) -> [DanmakuItem] {
        let delegate = DanmakuXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    public func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "d" {
            currentP = attributeDict["p"]
            currentText = ""
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentP != nil {
            currentText.append(string)
        }
    }

    public func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard elementName == "d", let pAttr = currentP else { return }
        defer {
            currentP = nil
            currentText = ""
        }

        let parts = pAttr.split(separator: ",")
        guard parts.count >= 5, !currentText.isEmpty else { return }

        let time = Double(parts[0]) ?? 0
        let rawMode = Int(parts[1]) ?? 1
        let fontSize = Double(parts[2]) ?? 25
        let color = UInt32(parts[3]) ?? 0xFFFFFF
        let timestamp = Int64(parts[4]) ?? 0
        let dmid = parts.count > 7 ? String(parts[7]) : "\(time)-\(items.count)"

        items.append(
            DanmakuItem(
                id: dmid,
                timeSeconds: time,
                mode: DanmakuMode(rawMode: rawMode),
                fontSize: fontSize,
                colorRGB: color,
                sentTimestamp: timestamp,
                content: currentText
            )
        )
    }
}
