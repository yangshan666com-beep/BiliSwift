import BiliCore
import Foundation

/// Typed navigation destinations shared across all `NavigationStack` tabs.
public enum BiliRoute: Hashable, Sendable {
    case video(bvid: String, cid: Int64? = nil, title: String? = nil)
    case space(mid: Int64, name: String? = nil)
    case bangumi(seasonID: Int64, title: String? = nil)
    case live(room: BiliLiveRoom)
    case liveRoomID(roomID: Int64, title: String? = nil)
    case favoriteFolder(FavFolder)
    case history
    case watchLater
    case favorites
    case messages
    case inbox
    case conversation(talker: Int64, name: String, owner: Int64)
    case following
}
