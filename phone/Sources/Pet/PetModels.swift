import Foundation

enum PetActivity: String, CaseIterable, Identifiable {
    case ropeSkipping, idle, walkLeft, walkRight, touch, think, sleep, happy, listen, climb

    var id: String { rawValue }
    var label: String {
        switch self {
        case .ropeSkipping: return "跳绳"
        case .idle: return "待机"
        case .walkLeft, .walkRight: return "散步"
        case .touch: return "摸摸"
        case .think: return "思考"
        case .sleep: return "睡觉"
        case .happy: return "开心"
        case .listen: return "听你说"
        case .climb: return "攀边"
        }
    }

    var assetID: String {
        switch self {
        case .ropeSkipping: return "rope-skipping"
        case .walkLeft: return "walk-left"
        case .walkRight: return "walk-right"
        case .touch: return "pat"
        case .climb: return "climb-left"
        default: return rawValue
        }
    }

    static func parse(_ value: String) -> PetActivity? {
        if let activity = PetActivity(rawValue: value) { return activity }
        return ["walk-left": .walkLeft, "walk-right": .walkRight,
                "pat": .touch, "climb-left": .climb, "climb-right": .climb][value]
    }
}

struct PetSceneStatus: Equatable {
    enum State: String { case loading, ready, playing, paused, failed }
    var state: State = .loading
    var activity: PetActivity = .idle
    var message: String = "正在准备角色"
    var phase: String?
    var isActive = true
    var isReducedMotion = false
    var resourceError: String?
    var loadedClipCount = 0
    var activityLabel: String { activity.label }
}

/// Manifest vectors accept [x, y], {x, y}, or {width, height}.
struct PetVector: Decodable, Equatable {
    let x: Double
    let y: Double

    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    private enum CodingKeys: String, CodingKey { case x, y, width, height }
    init(from decoder: Decoder) throws {
        if var values = try? decoder.unkeyedContainer() {
            x = try values.decode(Double.self)
            y = try values.decode(Double.self)
            guard values.isAtEnd else {
                throw DecodingError.dataCorruptedError(in: values, debugDescription: "Expected two coordinates")
            }
        } else {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            x = try values.decodeIfPresent(Double.self, forKey: .x) ?? values.decode(Double.self, forKey: .width)
            y = try values.decodeIfPresent(Double.self, forKey: .y) ?? values.decode(Double.self, forKey: .height)
        }
    }
}

struct PetFrame: Decodable, Equatable {
    let texture: String
    let durationMs: Double
    let sourceSize: PetVector
    /// Offset from the original canvas's top-left, before transparent cropping.
    let trimOffset: PetVector

    var duration: TimeInterval { durationMs / 1_000 }
}

enum PetClipPhase: String, Decodable { case start, loop, end, single }

struct PetClip: Decodable, Equatable {
    let id: String
    let phase: PetClipPhase
    let loop: Bool
    let frames: [PetFrame]
    var duration: TimeInterval { frames.reduce(0) { $0 + $1.duration } }
}

struct PetManifest: Decodable {
    let clips: [PetClip]
    let coordinateSystem: PetCoordinateSystem?
    let hitRegions: [String: [Double]]?

    func validate() throws {
        guard !clips.isEmpty else { throw PetAssetError.invalidManifest("动作列表为空") }
        var keys = Set<String>()
        for clip in clips {
            guard !clip.id.isEmpty, !clip.frames.isEmpty,
                  keys.insert("\(clip.id):\(clip.phase.rawValue)").inserted else {
                throw PetAssetError.invalidManifest("动作为空或阶段重复：\(clip.id)")
            }
            for frame in clip.frames {
                guard frame.durationMs.isFinite, frame.durationMs > 0,
                      frame.sourceSize.x.isFinite, frame.sourceSize.y.isFinite,
                      frame.sourceSize.x > 0, frame.sourceSize.y > 0,
                      frame.trimOffset.x.isFinite, frame.trimOffset.y.isFinite,
                      frame.trimOffset.x >= 0, frame.trimOffset.y >= 0,
                      frame.trimOffset.x < frame.sourceSize.x,
                      frame.trimOffset.y < frame.sourceSize.y,
                      !frame.texture.isEmpty, !frame.texture.hasPrefix("/"),
                      !frame.texture.split(separator: "/").contains("..") else {
                    throw PetAssetError.invalidManifest("动作帧的时长、尺寸或路径无效：\(clip.id)")
                }
            }
        }
    }
}

struct PetCoordinateSystem: Decodable {
    let logicalSize: PetVector
}

struct PetAnimationSequence: Equatable {
    let id: String
    let clips: [PetClip]
    func clip(_ phase: PetClipPhase) -> PetClip? { clips.first { $0.phase == phase } }
    var firstClip: PetClip? { clip(.start) ?? clip(.loop) ?? clip(.single) ?? clip(.end) }
}

enum PetAssetError: LocalizedError {
    case missingManifest
    case invalidManifest(String)
    case missingTexture(String)
    case missingAction(String)

    var errorDescription: String? {
        switch self {
        case .missingManifest: return "找不到 VPet 动作清单"
        case .invalidManifest(let detail): return "VPet 动作清单无效：\(detail)"
        case .missingTexture(let path): return "找不到角色图片：\(path)"
        case .missingAction(let action): return "找不到角色动作：\(action)"
        }
    }
}
