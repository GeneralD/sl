import SceneKit

/// The bundled-car consist for `-<n>`/`--cars`: the tevy.dev
/// USDZ tender and coaches under `share/sl/models/`, coupled behind
/// the locomotive — the default train and every `--model` run alike.
///
/// Heights keep real-world proportion to the loco: each car is
/// normalized so `carHeight / locoHeight` matches the assets'
/// bounding boxes, with the bundled `loco.usdz` as the meter
/// reference — so the tender rides lower than the loco and the coach
/// keeps its real height. Length is capped at `maxCarLengthFactor`
/// loco lengths, squashed along x only: the 27 m express coach is
/// genuinely twice the locomotive long, which would swamp the lane.
public enum ModelConsist {
    /// Breathing room between a car's rear and the next car's front —
    /// and between the loco's rear edge and the first car. Relocated
    /// from the retired procedural `Car` (issue #78).
    public static let couplingGap: CGFloat = 14

    /// One coupled car: the normalized model node plus its size in
    /// design units — the space `locoScale` then scales, same as
    /// `ModelAsset.Loaded.size`. `size.width` already reflects the
    /// length cap.
    public struct Car {
        public let node: SCNNode
        public let size: CGSize
    }

    /// No car runs longer than this many locomotive lengths — the
    /// express coach's real ~2:1 ratio is scaled down to stay sane
    /// on screen (issue #75).
    public static let maxCarLengthFactor: CGFloat = 1.5

    /// Bundled asset file names in coupling order for `n` requested
    /// cars: the tender always couples closest to the loco, coaches
    /// fill the rest. `--cars 0` yields an empty consist.
    public static func assetNames(carCount n: Int) -> [String] {
        guard n > 0 else { return [] }
        guard n > 1 else { return ["tender.usdz"] }
        return ["tender.usdz"]
            + Array(repeating: "coach.usdz", count: n - 1)
    }

    /// Loads the consist from the bundled `share/sl/models/`
    /// directory, or nil when the assets cannot be resolved or
    /// parsed — `sl` treats that as the same usage error as a bad
    /// `--model` (exit 2) rather than running a partial consist.
    ///
    /// `locoSize` lets a caller that already parsed the bundled loco
    /// pass its raw bounding box (e.g. `Loaded.sourceSize`) so the
    /// reference parse is skipped; nil resolves `loco.usdz` itself.
    @MainActor
    public static func load(carCount n: Int,
                            locoSize: CGSize? = nil) -> [Car]? {
        load(carCount: n, locoSize: locoSize) {
            modelAssetURL(named: $0)?.path
        }
    }

    /// `resolve` maps an asset file name to a filesystem path — the
    /// seam checks use to point the consist at fixture scenes.
    ///
    /// Each distinct asset path is parsed once and cloned per coupling
    /// (issue #106): a USDZ parse costs ~150–250 ms, so the previous
    /// sourceSize+loadTrain double-parse per car — plus a per-coach
    /// re-parse — dominated startup.
    @MainActor
    public static func load(carCount n: Int,
                            locoSize: CGSize? = nil,
                            resolve: (String) -> String?) -> [Car]? {
        guard let reference = locoSize ?? locoReferenceSize(resolve: resolve),
              reference.width > 0, reference.height > 0
        else { return nil }
        let designLocoHeight = ModelAsset.locomotiveDesignHeight
        let locoDesignWidth = designLocoHeight
            * reference.width / reference.height
        let maxCarLength = locoDesignWidth * maxCarLengthFactor
        var parsed: [String: ModelAsset.Loaded] = [:]
        var cars: [Car] = []
        var coach = 0
        for name in assetNames(carCount: n) {
            guard let path = resolve(name) else { return nil }
            if parsed[path] == nil {
                // Normalize to the design loco height; the real
                // proportion lands via the per-car factor below —
                // target = designLocoHeight·rawH/refH folds into a
                // uniform ×rawH/refH rescale of the wrapper.
                guard let loaded = try? ModelAsset.loadTrain(
                    at: path, targetHeight: designLocoHeight)
                else { return nil }
                parsed[path] = loaded
            }
            guard let base = parsed[path] else { return nil }
            let factor = base.sourceSize.height / reference.height
            // Always clone — the cached node must stay pristine for
            // later couplings of the same asset (repeated coaches).
            let node = base.node.clone()
            let scaled = CGFloat(node.scale.x) * factor
            node.scale = SCNVector3(scaled, scaled, scaled)
            if name == "tender.usdz" {
                node.name = "model-tender"
            } else {
                coach += 1
                node.name = "model-coach-\(coach)"
            }
            cars.append(lengthCapped(Car(
                node: node,
                size: CGSize(width: base.size.width * factor,
                             height: base.size.height * factor)),
                maxLength: maxCarLength))
        }
        return cars
    }

    /// Squashes a car's x axis when its design length exceeds
    /// `maxLength`, keeping height and proportions — the node pivot
    /// stays centered, so only `scale.x` and the reported width move.
    private static func lengthCapped(_ car: Car, maxLength: CGFloat
    ) -> Car {
        let factor = min(1, maxLength / car.size.width)
        guard factor < 1 else { return car }
        var scale = car.node.scale
        scale.x *= factor
        car.node.scale = scale
        return Car(
            node: car.node,
            size: CGSize(width: car.size.width * factor,
                         height: car.size.height))
    }

    /// Design-space length the chain adds behind the loco's rear
    /// edge — every car's width plus one `couplingGap`.
    public static func chainLength(cars: [Car]) -> CGFloat {
        cars.reduce(0) { $0 + $1.size.width }
            + CGFloat(cars.count) * couplingGap
    }

    /// The `car-chain` node: cars trailing +x in coupling order, each
    /// bottom on the rail line (the chain origin sits at the loco's
    /// rear edge at track contact), spaced by `couplingGap`.
    public static func chain(cars: [Car]) -> SCNNode {
        let chain = SCNNode()
        chain.name = "car-chain"
        var x = couplingGap
        for car in cars {
            car.node.position = SCNVector3(
                Float(x + car.size.width / 2),
                Float(car.size.height / 2), 0)
            chain.addChildNode(car.node)
            x += car.size.width + couplingGap
        }
        return chain
    }

    /// Raw size of the `loco.usdz` asset — the fixed meter reference
    /// every car's proportion is measured against, whatever `--model`
    /// file the user actually supplied.
    @MainActor
    private static func locoReferenceSize(
        resolve: (String) -> String?
    ) -> CGSize? {
        guard let path = resolve("loco.usdz"),
              let size = try? ModelAsset.sourceSize(at: path),
              size.width > 0, size.height > 0
        else { return nil }
        return size
    }
}
