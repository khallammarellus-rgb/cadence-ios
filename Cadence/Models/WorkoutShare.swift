import Foundation

/// Workout links: `cadence://workout/<payload>`, where the payload is the format-v2 JSON, zlib-compressed and
/// base64url-encoded — packed like the history backup, minus the account seal, so anyone with Cadence can open it.
/// Only the workout travels: no runs, results or Health data.
enum WorkoutShare {
    static let host = "workout"
    /// Packed size limit. A typical HIIT workout packs to a few hundred bytes.
    static let maxPackedBytes = 8 * 1024
    /// Unpacked limit, so a crafted link can't balloon in memory.
    static let maxJSONBytes = 64 * 1024

    static func link(for spec: WorkoutSpec) -> URL? {
        payload(for: spec).flatMap { URL(string: "cadence://\(host)/\($0)") }
    }

    /// The packed workout a link carries; a unit's workout board stores the same string.
    static func payload(for spec: WorkoutSpec) -> String? {
        guard let json = spec.sanitized().encodedJSON(),
              let packed = try? (Data(json.utf8) as NSData).compressed(using: .zlib) as Data,
              packed.count <= maxPackedBytes else { return nil }
        return Base64URL.encode(packed)
    }

    /// The workout in a link's payload, with every number clamped; nil when it isn't a readable format-v2 workout.
    static func spec(fromPayload payload: String) -> WorkoutSpec? {
        guard payload.utf8.count <= maxPackedBytes * 2,
              let packed = Base64URL.decode(payload), packed.count <= maxPackedBytes,
              let json = try? (packed as NSData).decompressed(using: .zlib) as Data, json.count <= maxJSONBytes,
              let spec = WorkoutSpec.decode(from: String(data: json, encoding: .utf8)) else { return nil }
        let clean = spec.sanitized()
        return clean.blocks.isEmpty ? nil : clean
    }
}
