import Foundation

public struct NavUserInfo: Decodable, Sendable, Equatable {
    public struct LevelInfo: Decodable, Sendable, Equatable {
        public let current_level: Int?
        public let current_exp: Int?
        public let next_exp: FlexInt?
    }

    public struct VIPInfo: Decodable, Sendable, Equatable {
        public struct Label: Decodable, Sendable, Equatable {
            public let text: String?
        }
        public let status: Int?
        public let type: Int?
        public let label: Label?
    }

    public struct WBIImg: Decodable, Sendable, Equatable {
        public let img_url: String
        public let sub_url: String
    }

    public let isLogin: Bool
    public let mid: Int64?
    public let uname: String?
    public let face: String?
    public let money: Double?
    public let level_info: LevelInfo?
    public let is_senior_member: FlexInt?
    public let vip: VIPInfo?
    public let wbi_img: WBIImg?

    public var avatarURL: URL? { BiliURLNormalizer.normalize(face) }
    public var level: Int { level_info?.current_level ?? 0 }
    public var isVIP: Bool { (vip?.status ?? 0) == 1 }
    public var vipBadgeText: String? {
        guard isVIP, let text = vip?.label?.text, !text.isEmpty else { return nil }
        return text
    }
}

public struct NavStat: Decodable, Sendable, Equatable {
    public let following: Int
    public let follower: Int
    public let dynamic_count: Int
}

public struct QRCodeGenerateResult: Decodable, Sendable, Equatable {
    public let url: String
    public let qrcode_key: String
}

public enum QRCodePollStatus: Sendable, Equatable {
    case waitingScan
    case scannedWaitingConfirm
    case expired
    case success
    case unknown(Int, String)
}

public struct QRCodePollResult: Decodable, Sendable, Equatable {
    public let url: String?
    public let refresh_token: String?
    public let timestamp: Int64?
    public let code: Int
    public let message: String

    public var status: QRCodePollStatus {
        switch code {
        case 0: return .success
        case 86101: return .waitingScan
        case 86090: return .scannedWaitingConfirm
        case 86038: return .expired
        default: return .unknown(code, message)
        }
    }
}

/// Decodes Bilibili JSON fields that inconsistently arrive as Int or String (e.g. `next_exp: "--"` or `duration: "12:34"`).
public struct FlexInt: Decodable, Sendable, Equatable, Hashable {
    public let value: Int

    public init(_ value: Int) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int.self) {
            self.value = intVal
        } else if let strVal = try? container.decode(String.self) {
            if let parsed = Int(strVal) {
                self.value = parsed
            } else if strVal.contains(":") {
                let parts = strVal.split(separator: ":").compactMap { Int($0) }
                if parts.count == 2 {
                    self.value = parts[0] * 60 + parts[1]
                } else if parts.count == 3 {
                    self.value = parts[0] * 3600 + parts[1] * 60 + parts[2]
                } else {
                    self.value = 0
                }
            } else {
                self.value = 0
            }
        } else {
            self.value = 0
        }
    }
}
