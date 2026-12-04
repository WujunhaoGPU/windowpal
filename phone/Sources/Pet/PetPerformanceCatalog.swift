import Foundation

struct PetPerformanceEvent: Decodable {
    let id: String
    let atMs: Double
    let kind: String
    let axis: String?
    let amplitude: Double?
    let durationMs: Double?
    let peakMs: Double?
}
struct PetPerformanceStage: Decodable {
    let asset: String
    let phase: PetClipPhase
    let repeatCount: Int
    let atMs: Double
    let durationMs: Double
    let start: String
    let end: String
    let easing: String
    let floorBaseline: [Double]?
    enum CodingKeys: String, CodingKey {
        case asset, phase, atMs, durationMs, start, end, easing, floorBaseline
        case repeatCount = "repeat"
    }
}
struct PetApproach: Decodable {
    let anchor: String
    let endMs: Double
}

struct PetScreenBalance: Decodable {
    let startMs: Double
    let durationMs: Double
    let limitDeg: Double
}

struct PetPerformance: Decodable, Identifiable {
    let id: String
    let label: String
    let group: Int
    let axes: [String]
    let strategy: String
    let stages: [PetPerformanceStage]
    let events: [PetPerformanceEvent]
    let roll: [[Double]]
    let pitch: [[Double]]
    let durationMs: Double
    let hidden: Bool?
    let screenBalance: PetScreenBalance?
    let approach: PetApproach?

    func target(_ axis: String, seconds: Double) -> Double {
        let ms = seconds * 1000
        guard seconds.isFinite, ms >= 0 else { return 0 }
        if ms >= durationMs { return screenBalance != nil && axis == "roll" ? (roll.last?[1] ?? 0) : 0 }
        let points = axis == "roll" ? roll : pitch
        var result = points.last?[1] ?? 0
        if let first = points.first, ms < first[0] { result = first[1] }
        else if points.count > 1 {
            for i in 1..<points.count where ms < points[i][0] {
                let a = points[i-1], b = points[i]
                result = a[1] + (b[1]-a[1]) * (ms-a[0])/(b[0]-a[0]); break
            }
        }
        for event in events where event.axis == axis {
            guard let duration = event.durationMs, let peak = event.peakMs, let amplitude = event.amplitude,
                  ms >= event.atMs, ms < event.atMs + duration else { continue }
            let t = ms - event.atMs
            let u = t < peak ? t / peak : 1 - (t-peak)/(duration-peak)
            result += amplitude * u*u*(3-2*u)
        }
        return result
    }
}
struct PetPerformanceCatalog: Decodable {
    let schemaVersion: Int
    let revision: String
    let sourceCommit: String
    let anchors: [String: [Double]]
    let actions: [PetPerformance]
    let all: [String]

    func action(_ id: String) -> PetPerformance? { actions.first { $0.id == id } }
    static func load(root: URL) throws -> Self {
        let data = try Data(contentsOf: root.appendingPathComponent("performances.json"))
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.schemaVersion == 1, result.revision.count == 64,
              Set(result.actions.map(\.id)).count == result.actions.count else {
            throw PetAssetError.invalidManifest("演出定义版本无效")
        }
        for anchor in result.anchors.values {
            guard anchor.count == 4, anchor.allSatisfy(\.isFinite) else { throw PetAssetError.invalidManifest("接触锚点无效") }
        }
        for a in result.actions {
            guard !a.stages.isEmpty, a.durationMs > 0, a.durationMs < 70000 else { throw PetAssetError.invalidManifest(a.id) }
            for points in [a.roll, a.pitch] {
                guard !points.isEmpty, points.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isFinite) }),
                      zip(points, points.dropFirst()).allSatisfy({ $0[0] < $1[0] }) else { throw PetAssetError.invalidManifest("运动轨迹无效") }
            }
        }
        return result
    }
}
