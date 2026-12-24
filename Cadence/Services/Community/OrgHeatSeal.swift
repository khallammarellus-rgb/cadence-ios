import CryptoKit
import Foundation

// MARK: - Sealed heat alerts (organizers only)
//
// A member who opts in shares each run's heat level with their organizers. Everyone in an org can
// read the org's CloudKit records, so the alert is sealed (HPKE, RFC 9180: X25519, HKDF-SHA256,
// ChaCha20-Poly1305) to the organizer keys the org owner published. Other members' phones only
// ever hold ciphertext. The seal is bound to the org and run, so it can't be replayed into
// another record.
//
// Shared: the final heat level, the time and the member's display name. Never what went into
// the level: no factors, check-in answers, ratings, heart rate or other Health data.

struct OrgHeatAlertPayload: Codable, Equatable {
    var version = 1
    var orgId: UUID
    var runId: UUID
    var actorName: String
    var occurredAt: Date
    var level: Int

    init(orgId: UUID, runId: UUID, actorName: String, occurredAt: Date, level: HeatHorizonLevel) {
        self.orgId = orgId
        self.runId = runId
        self.actorName = String(actorName.prefix(60))
        self.occurredAt = occurredAt
        self.level = level.rawValue
    }

    var heatLevel: HeatHorizonLevel? { HeatHorizonLevel(rawValue: level) }
}

/// One organizer public key, as published by the org owner.
struct OrgHeatRecipientKey: Codable, Equatable {
    var keyID: String
    var publicKey: Data
    var addedAt: Date

    init(publicKey: Data, addedAt: Date) {
        self.keyID = OrgHeatSeal.keyID(publicKey)
        self.publicKey = publicKey
        self.addedAt = addedAt
    }
}

enum OrgHeatSeal {
    enum SealError: Error { case noRecipients, malformed, notForThisKey, mismatch }

    static let ciphersuite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()
    /// The org owner keeps at most this many keys (one per organizer device without iCloud Keychain).
    static let maxRecipientKeys = 3

    private struct Envelope: Codable {
        struct Item: Codable {
            var k: String   // key ID
            var e: Data     // HPKE encapsulated key
            var c: Data     // ciphertext
        }
        var v: Int
        var r: [Item]
    }

    static func keyID(_ publicKey: Data) -> String {
        SHA256.hash(data: publicKey).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func info(orgId: UUID, runId: UUID) -> Data {
        Data("cadence.orgheat.v1|\(orgId.uuidString)|\(runId.uuidString)".utf8)
    }

    /// Seals the payload once per recipient key. Invalid keys are skipped; at least one must work.
    static func seal(_ payload: OrgHeatAlertPayload, to recipients: [OrgHeatRecipientKey]) throws -> String {
        let plaintext = try encoder.encode(payload)
        let info = info(orgId: payload.orgId, runId: payload.runId)
        var items: [Envelope.Item] = []
        for recipient in recipients.prefix(maxRecipientKeys) {
            guard let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: recipient.publicKey),
                  var sender = try? HPKE.Sender(recipientKey: key, ciphersuite: ciphersuite, info: info),
                  let ciphertext = try? sender.seal(plaintext) else { continue }
            items.append(Envelope.Item(k: recipient.keyID, e: sender.encapsulatedKey, c: ciphertext))
        }
        guard !items.isEmpty else { throw SealError.noRecipients }
        let data = try encoder.encode(Envelope(v: 1, r: items))
        return String(decoding: data, as: UTF8.self)
    }

    /// Opens the copy sealed to this key and checks it belongs to the record it came in.
    static func open(
        _ sealed: String,
        with privateKey: Curve25519.KeyAgreement.PrivateKey,
        orgId: UUID,
        runId: UUID
    ) throws -> OrgHeatAlertPayload {
        guard sealed.utf8.count < 16_384,
              let envelope = try? decoder.decode(Envelope.self, from: Data(sealed.utf8)),
              envelope.v == 1 else { throw SealError.malformed }
        let myID = keyID(privateKey.publicKey.rawRepresentation)
        guard let item = envelope.r.first(where: { $0.k == myID }) else { throw SealError.notForThisKey }
        var recipient = try HPKE.Recipient(
            privateKey: privateKey,
            ciphersuite: ciphersuite,
            info: info(orgId: orgId, runId: runId),
            encapsulatedKey: item.e
        )
        let plaintext = try recipient.open(item.c)
        let payload = try decoder.decode(OrgHeatAlertPayload.self, from: plaintext)
        guard payload.version == 1, payload.orgId == orgId, payload.runId == runId,
              payload.heatLevel != nil else { throw SealError.mismatch }
        return payload
    }

    /// The owner's key list, newest first, deduplicated and capped; bad entries dropped.
    static func normalizedKeys(_ keys: [OrgHeatRecipientKey]) -> [OrgHeatRecipientKey] {
        var seen = Set<String>()
        return keys
            .filter { (try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: $0.publicKey)) != nil }
            .filter { $0.keyID == keyID($0.publicKey) }
            .sorted { $0.addedAt > $1.addedAt }
            .filter { seen.insert($0.keyID).inserted }
            .prefix(maxRecipientKeys)
            .map { $0 }
    }

    static func encodeKeys(_ keys: [OrgHeatRecipientKey]) -> String {
        let data = (try? encoder.encode(normalizedKeys(keys))) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    static func decodeKeys(_ text: String?) -> [OrgHeatRecipientKey] {
        guard let text, text.utf8.count < 4096,
              let keys = try? decoder.decode([OrgHeatRecipientKey].self, from: Data(text.utf8)) else { return [] }
        return normalizedKeys(keys)
    }
}
