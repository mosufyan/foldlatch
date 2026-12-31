import Foundation
import UniformTypeIdentifiers

enum ItemKind: String, Codable, Sendable { case photo, video, document }

struct VaultItem: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var kind: ItemKind
    var filename: String
    var type: String
    var byteCount: Int
    var width: Int?, height: Int?, duration: Double?
    var createdAt: Date
    var addedAt = Date.now
    var albumID: UUID?
    var blobID: UUID
    var thumbID: UUID?
    /// Set while space saver keeps only a smaller copy here; the original is in the backup folder.
    var originalBlobID: UUID?
    /// In a PIN album: the one-off key of the original in the backup folder, sealed to the album's public key. That copy may still be under the vault's key.
    var originalBox: Data?
    /// After it left a PIN album: that one-off key itself, kept until a backup has put the original back under the vault's key.
    var originalKey: Data?
    /// The moving half of a Live Photo. It is never shared, and an edited copy never gets it, because it could show what the edit hid.
    var motion: Motion?
    struct Motion: Codable, Hashable, Sendable { let id: UUID, digest: Data, size: Int }
    /// Every sealed file this item owns.
    var files: [UUID] { [blobID, thumbID, originalBlobID, motion?.id].compactMap { $0 } }
    var favorite = false
    var trashedAt: Date?
    var digest: Data
    var visualHash: UInt64?
    var labels: [String] = []
    var text: String?
    /// Where it was taken, as latitude and longitude. Only ever read on this phone, for the map.
    var place: [Double]?
    var note: String?
    var expiresAt: Date?
    var sharedBy: String?
    /// Set by the sender's end date. Separate from expiresAt, which the owner can also set on their own items.
    var restricted: Bool?
    /// A voice note's loudness over its length, in up to 72 steps, so it can be drawn without opening the recording.
    var wave: [UInt8]?
    /// The PIN album whose key this item's files are sealed under. Nothing else can read them.
    var sealed: UUID?
    /// Set when it was put into that album while the album was shut: a one-off key, sealed to the album's public key.
    var box: Data?

    var utType: UTType { UTType(type) ?? .data }
    /// Sound with no picture: a voice note, or an audio file brought in.
    var isVoice: Bool { kind == .document && utType.conforms(to: .audio) }
    /// Received items with an end date can be viewed but not exported or passed on.
    var isRestricted: Bool { restricted == true }

    /// The full-size original is gone for good, so the smaller copy becomes the item.
    mutating func becomeSmaller(_ digest: Data) { originalBlobID = nil; originalBox = nil; originalKey = nil; self.digest = digest; type = "public.heic"; filename = (filename as NSString).deletingPathExtension + ".heic" }

    /// Rebuilds an item from an untrusted sender. Only plain, range-checked values survive.
    static func received(_ s: VaultItem, blobID: UUID, digest: Data, size: Int, expiresAt: Date?, now: Date = .now) -> VaultItem {
        let name = (s.filename as NSString).lastPathComponent.plain(120)
        let seconds = s.duration.flatMap { $0.isFinite && $0 >= 0 && $0 < 1_000_000 ? $0 : nil }
        let made = min(max(s.createdAt.timeIntervalSince1970, 0), now.timeIntervalSince1970)
        var i = VaultItem(kind: s.kind, filename: name.isEmpty ? "Item" : name, type: String(s.type.prefix(120)), byteCount: size, duration: seconds,
                          createdAt: Date(timeIntervalSince1970: made), blobID: blobID, digest: digest)
        i.expiresAt = expiresAt.map { min($0, now.addingTimeInterval(100 * 365 * 86_400)) }; i.restricted = expiresAt != nil
        return i
    }

    /// Strips everything the recipient has no need to see. Where it was taken goes only if the sender says so.
    func forSharing(place: Bool = false) -> VaultItem {
        var i = self; if !place { i.place = nil }
        i.id = UUID(); i.albumID = nil; i.sealed = nil; i.box = nil; i.thumbID = nil; i.originalBlobID = nil; i.originalBox = nil; i.originalKey = nil; i.motion = nil; i.favorite = false; i.trashedAt = nil
        i.labels = []; i.text = nil; i.note = nil; i.expiresAt = nil; i.sharedBy = nil; i.restricted = nil; i.addedAt = .now
        return i
    }
}

/// An album's PIN. Since albums got keys of their own, `keys` holds the album's key sealed under the PIN and `check` is empty,
/// so the PIN can only be tried by opening that seal. A lock without `keys` was set before then and only shuts the album on screen.
struct AlbumLock: Codable, Hashable, Sendable {
    let salt: Data, check: Data, iterations: Int
    var keys: Data? = nil
    /// Lets something be locked into the album while it is shut.
    var publicKey: Data? = nil
    /// The same keys sealed to the recovery key's public half, and a mark of which recovery key that was.
    var rescue: Data? = nil
    var rescueMark: Data? = nil
}
/// The key of an album whose PIN was removed or which was deleted, kept under the vault's key until the next backup has finished,
/// so a backup copy made while the PIN was set can still be read.
struct RetiredKey: Codable, Hashable, Sendable { let album: UUID, sealed: Data }
/// A one-off key no file here is under any more. A copy in the backup folder still is until the next backup has finished, so the key
/// stays on record until then. `kept` is set by a restore, while files here may be under it too.
struct SpentBox: Codable, Hashable, Sendable { let album: UUID, box: Data; var kept: Bool? }

struct Album: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var tint = 0
    var coverID: UUID?
    var lock: AlbumLock?
    var createdAt = Date.now
}

struct VaultIndex: Codable, Sendable {
    var version = 1
    var items: [VaultItem] = []
    var albums: [Album] = []
    /// Where the private browser saves. Made the first time something is saved from the web.
    var webAlbum: UUID?
    var identity: Identity
    var displayName = ""
    var contacts: [ContactCard] = []
    var records: [PrivateRecord] = []
    var decoyVaultID: UUID?
    /// An erase PIN is set. Only the main vault's record means anything; the decoy keeps its own, so its screen looks the same.
    var eraseSet: Bool?
    /// The decoy's own pretend value for erasing after wrong PINs. The real one lives with the lock screen.
    var eraseAfter: Int?
    var backupBookmark: Data?
    var backupID = UUID()
    var lastBackup: Date?
    var autoBackup = false
    /// The recovery key was shown but never confirmed as saved.
    var recoveryUnconfirmed: Bool?
    /// An older index had to be used, so unknown files may be real items and must not be swept.
    var needsRescue: Bool?
    /// Contacts whose safety numbers the owner compared.
    var verified: [Data]?
    /// How switches appear in a decoy, where they don't reach the main vault's settings.
    var shown: [String: Bool]?
    /// In a decoy: a digest of the last recovery key it made, so that testing that key works there too.
    var keyMade: Data?
    /// In a decoy: when its break-in log was cleared. The main vault's own log is never touched from there.
    var logCleared: Date?
    /// In the main vault: the owner wants failed attempts recorded, whatever the decoy's switch does.
    var keepsLog: Bool?
    /// Links this vault has shared and can still stop.
    var links: [LinkRecord]?
    /// Vaults used together with other people.
    var shared: [SharedVault.Link]?
    /// Set while AutoFill is on: the key of its separate copy.
    var autofill: Data?
    /// Set if the owner lets iOS keep a list of sites and usernames, to suggest logins above the keyboard.
    var suggest: Bool?
    /// Set if the owner lets the AutoFill copy hold cards too, to insert one detail at a time.
    var fillCards: Bool?
    /// Set while big changes wait an hour.
    var slow: SlowDown?
    /// What appears when the phone is turned over.
    var cover: Cover?
    /// People paired in person, to check on a call.
    var people: [KnownPerson]?
    /// When the owner last proved their recovery key works.
    var recoveryChecked: Date?
    /// What happened in this vault, newest last.
    var activity: [VaultEvent]?
    /// When the reminder to back up was last put away. It stays away for 30 days.
    var backupHushed: Date?
    /// Travel mode's public key, from the recovery key. Its private half is never on the phone.
    var travelKey: Data?
    /// Set while albums or records are left behind.
    var travel: TravelState?
    /// The owner turned on reminders before saved dates.
    var remind: Bool?
    /// Daily look for sites breached since their password last changed, and what it last found.
    var breachWatch: Bool?
    var breachChecked: Date?
    var breached: [UUID: String]?
    /// The person I chose for emergency access.
    var trusted: TrustSet?
    /// Trusted contacts already stopped here whose sealed key the relay hasn't confirmed deleting. Kept until it does.
    var trustEnding: [TrustSet]?
    /// Older photos have been given the dates in their own files.
    var redated: Bool?
    /// Set once older photos have had their places read for the map.
    var placed: Bool?
    /// How each year, month or collection looks. Anything missing is painted in colour.
    var covers: [String: CoverStyle]?
    /// Files whose key changed since the last backup, so the backup's copies can be brought in line.
    var rekeyed: [UUID]?
    /// Every copy in the backup was compared once. Coming home from travel used not to be noted for the backup.
    var aligned: Bool?
    var retired: [RetiredKey]?
    var spent: [SpentBox]?
    /// Files that belong to the vault without an item of their own, which a sweep or a backup must keep.
    var heldFiles: [UUID] { travel?.all ?? [] }
}

/// A card's cover: painted colour (the default, and shows no photo), a photo picked automatically, or photos someone chose.
enum CoverStyle: Codable, Hashable, Sendable {
    case colour, automatic, photos([UUID])
}

struct BreakInRecord: Codable, Identifiable, Sendable {
    var id = UUID()
    let date: Date
    let photo: Data?
    /// Why there is no photo, in words for the owner.
    var missing: String? = nil
}

/// Details worth keeping that aren't files. Stored inside the encrypted index.
