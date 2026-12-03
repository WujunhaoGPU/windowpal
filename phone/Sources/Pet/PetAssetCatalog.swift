import Foundation
import SpriteKit
import UIKit

@MainActor
final class PetAssetCatalog {
    let rootURL: URL
    let manifest: PetManifest
    private let sequences: [String: PetAnimationSequence]
    private let cache = NSCache<NSString, SKTexture>()
    private var imageSizes: [String: CGSize] = [:]

    init(bundle: Bundle = .main, rootURL: URL? = nil) throws {
        let root = rootURL ?? bundle.resourceURL?.appendingPathComponent("VPet", isDirectory: true)
        guard let root, FileManager.default.fileExists(atPath: root.appendingPathComponent("manifest.json").path) else {
            throw PetAssetError.missingManifest
        }
        self.rootURL = root.standardizedFileURL
        manifest = try JSONDecoder().decode(PetManifest.self, from: Data(contentsOf: root.appendingPathComponent("manifest.json")))
        try manifest.validate()
        sequences = Dictionary(grouping: manifest.clips, by: \.id).mapValues {
            PetAnimationSequence(id: $0[0].id, clips: $0)
        }
        // NSCache evicts old decoded images; only requested frames enter the cache.
        cache.totalCostLimit = 64 * 1_024 * 1_024
        cache.countLimit = 64
        guard sequences["idle"] != nil else { throw PetAssetError.missingAction("idle") }
    }

    var clipCount: Int { manifest.clips.count }

    func sequence(named id: String) -> PetAnimationSequence? { sequences[id] }

    func sequenceOrIdle(named id: String) throws -> PetAnimationSequence {
        guard let sequence = sequences[id] ?? sequences["idle"] else { throw PetAssetError.missingAction(id) }
        return sequence
    }

    func texture(for frame: PetFrame) throws -> SKTexture {
        let key = frame.texture as NSString
        if let texture = cache.object(forKey: key) { return texture }
        let path = rootURL.appendingPathComponent(frame.texture).standardizedFileURL
        guard path.path.hasPrefix(rootURL.path + "/"), let image = UIImage(contentsOfFile: path.path),
              let cgImage = image.cgImage else { throw PetAssetError.missingTexture(frame.texture) }
        let texture = SKTexture(cgImage: cgImage)
        texture.filteringMode = .linear
        imageSizes[frame.texture] = CGSize(width: cgImage.width, height: cgImage.height)
        cache.setObject(texture, forKey: key, cost: cgImage.width * cgImage.height * 4)
        return texture
    }

    func pixelSize(for frame: PetFrame) -> CGSize? { imageSizes[frame.texture] }
    func purgeTextures() { cache.removeAllObjects() }
}
