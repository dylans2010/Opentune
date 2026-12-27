import CoreMotion
import MetalKit
import QuartzCore
import OpenTuneCore
import SwiftUI
import UIKit

// MARK: - Diagnostics

@MainActor
final class MIERendererDiagnostics: ObservableObject {
    static let shared = MIERendererDiagnostics()

    @Published var animationState: String = "Idle"
    @Published var tileCount: Int = 0
    @Published var fps: Double = 0
    @Published var frameMs: Double = 0
    @Published var quality: String = "High"
    @Published var rainbowPhase: Double = 0
    @Published var generationLifecycle: String = "idle"
    @Published var gpuTexturesUsed: Int = 0
    @Published var bloomEnabled: Bool = true
    @Published var motionEnabled: Bool = true
    @Published var density: String = "5×7"
    @Published var cache: MIEArtworkCacheStats = MIEArtworkCacheStats()

    private init() {}
}

// MARK: - Motion depth

final class MIEMotionDepthController: @unchecked Sendable {
    static let shared = MIEMotionDepthController()

    private let manager = CMMotionManager()
    private let lock = NSLock()
    private var storedTilt = CGPoint.zero
    private var running = false

    var tilt: CGPoint {
        lock.withLock { storedTilt }
    }

    private init() {}

    func start() {
        let shouldStart = lock.withLock { () -> Bool in
            if running || !manager.isDeviceMotionAvailable { return false }
            running = true
            return true
        }
        guard shouldStart else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, _ in
            guard let motion, let self else { return }
            let gx = motion.gravity.x
            let gy = motion.gravity.y
            let x = CGFloat(max(-1, min(1, -gx / 0.8))) * 0.55
            let y = CGFloat(max(-1, min(1, (gy + 0.45) / 0.8))) * 0.45
            self.lock.withLock {
                self.storedTilt = CGPoint(x: x, y: y)
            }
        }
    }

    func stop() {
        let shouldStop = lock.withLock { () -> Bool in
            guard running else { return false }
            running = false
            storedTilt = .zero
            return true
        }
        guard shouldStop else { return }
        manager.stopDeviceMotionUpdates()
    }
}

// MARK: - SwiftUI wrapper

struct MIEArtworkMosaicView: UIViewRepresentable {
    var candidates: [MIEArtworkCandidate]
    var resultKeys: [String]
    var isRevealing: Bool
    var restartToken: Int
    var reduceMotion: Bool
    var disableBloom: Bool
    var emptyCacheMode: Bool
    var columns: Int
    var rows: Int
    var performanceConstrained: Bool = false

    func makeCoordinator() -> MIEMosaicCoordinator {
        MIEMosaicCoordinator()
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.engine.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.isOpaque = true
        view.backgroundColor = .black
        view.clearColor = MTLClearColor(red: 0.004, green: 0.006, blue: 0.012, alpha: 1)
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 60
        view.autoResizeDrawable = true
        view.contentMode = .scaleAspectFill
        view.isUserInteractionEnabled = false
        context.coordinator.engine.attach(to: view)
        view.delegate = context.coordinator.engine
        engineUpdate(context.coordinator.engine)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        engineUpdate(context.coordinator.engine)
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: MIEMosaicCoordinator) {
        coordinator.engine.stop()
        uiView.delegate = nil
    }

    private func engineUpdate(_ engine: MIEArtworkMosaicEngine) {
        engine.update(
            candidates: candidates,
            resultKeys: resultKeys,
            isRevealing: isRevealing,
            restartToken: restartToken,
            reduceMotion: reduceMotion,
            disableBloom: disableBloom,
            emptyCache: emptyCacheMode,
            columns: columns,
            rows: rows,
            performanceConstrained: performanceConstrained
        )
    }
}

final class MIEMosaicCoordinator {
    let engine = MIEArtworkMosaicEngine()
}

// MARK: - GPU instance layouts (all float4 to keep Swift/MSL layout identical)

struct MIESceneUniforms {
    var resolution: SIMD4<Float>   // width, height, 0, 0
    var time: SIMD4<Float>         // elapsed, reveal, bloomEnabled, 0
    var colorA: SIMD4<Float>
    var colorB: SIMD4<Float>
    var colorC: SIMD4<Float>
    var mosaic: SIMD4<Float>       // centerX px, centerY px, mosaicWidth px, mosaicHeight px
    var tilt: SIMD4<Float>         // x, y, 0, 0
}

struct MIETileInstance {
    var rect: SIMD4<Float>         // centerX px, centerY px, halfW px, halfH px
    var params: SIMD4<Float>       // rotation, corner, alpha, brightness
    var fx: SIMD4<Float>           // blur, mix, slotA, slotB
    var color: SIMD4<Float>        // fallback rgb, seed
}

struct MIELightInstance {
    var rect: SIMD4<Float>         // centerX px, centerY px, halfW px, halfH px
    var color: SIMD4<Float>        // rgb, intensity
    var params: SIMD4<Float>       // slot, blur, pulse, rotation
}

// MARK: - Mosaic engine + renderer

final class MIEArtworkMosaicEngine: NSObject, MTKViewDelegate, @unchecked Sendable {
    // Metal
    let metalDevice: MTLDevice
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let scenePipeline: MTLRenderPipelineState?
    private let tilePipeline: MTLRenderPipelineState?
    private let lightPipeline: MTLRenderPipelineState?
    private let bloomThresholdPipeline: MTLRenderPipelineState?
    private let bloomBlurPipeline: MTLRenderPipelineState?
    private let compositePipeline: MTLRenderPipelineState?
    private let sampler: MTLSamplerState?
    private let atlas: MTLTexture?
    private let tileBuffer: MTLBuffer?
    private let lightBuffer: MTLBuffer?

    private var sceneTexture: MTLTexture?
    private var bloomA: MTLTexture?
    private var bloomB: MTLTexture?
    private var targetPixelSize: CGSize = .zero
    private var bloomPixelSize: CGSize = .zero

    private let atlasSide = 1024
    private let cellsPerRow = 8
    private let cellSize = 128
    private let slotCapacity = 64
    private let tileCapacity = 128
    private let lightCapacity = 12

    // State
    private weak var view: MTKView?
    private var configured = false
    private var renderFailure = false

    private var candidates: [MIEArtworkCandidate] = []
    private var candidateByKey: [String: MIEArtworkCandidate] = [:]
    private var candidateKeys: [String] = []
    private var resultKeys: [String] = []
    private var resultKeySet: Set<String> = []
    private var isRevealing = false
    private var revealProgress: Float = 0
    private var reduceMotion = false
    private var disableBloom = false
    private var emptyCacheMode = false
    private var columns = 5
    private var rows = 7
    private var restartToken = -1
    private var performanceConstrained = false
    private var prompt: String = "-"

    // Artwork bitmaps and atlas slots
    private var bitmaps: [String: MIEArtworkBitmap] = [:]
    private var loadingKeys: Set<String> = []
    private var failedKeys: Set<String> = []
    private var slotForKey: [String: Int] = [:]
    private var keyForSlot: [Int: String] = [:]
    private var slotReady: Set<Int> = []
    private var nextSlot = 0
    private var pendingUploads: [(slot: Int, key: String, bitmap: MIEArtworkBitmap)] = []
    private var lastActiveSlots: Set<Int> = []

    // Simulation
    private struct Tile {
        var col: Int
        var row: Int
        var key: String?
        var previousKey: String?
        var mix: Float = 1
        var mixDuration: Float = 0.55
        var nextSwap: Double = 2
        var nextFloat: Double = 4
        var floatStart: Double?
        var floatDuration: Double = 2
        var floatPeak: Float = 1.5
        var floatDir: SIMD2<Float> = SIMD2(1, 0)
        var floatRot: Float = 0
        var floatSwapped = false
        var materialDelay: Double = 0
        var driftPhase: Float = 0
        var driftAmp: Float = 0.035
        var driftFreq: Float = 0.35
        var scatterDir: SIMD2<Float> = SIMD2(0, 0)
        var scatterRot: Float = 0
        var seed: Float = 0
        var pickIndex: Int = 0
    }

    private var tiles: [Tile] = []
    private var tilesBuilt = false
    private var animationStart: CFTimeInterval = 0
    private var lastFrameTime: CFTimeInterval = 0
    private var frameCounter = 0
    private var frameTimeAccumulator: CFTimeInterval = 0
    private var statsTimer: CFTimeInterval = 0
    private var pickCursor = 0
    private var lastTilt = CGPoint.zero

    override init() {
        let dev = MTLCreateSystemDefaultDevice()!
        self.metalDevice = dev
        self.device = dev
        self.commandQueue = dev.makeCommandQueue()!
        let library = try? dev.makeLibrary(source: MIEShaderSource.source, options: nil)
        func makePipeline(_ vertex: String, _ fragment: String, format: MTLPixelFormat, blending: Bool) -> MTLRenderPipelineState? {
            guard let library, let vfn = library.makeFunction(name: vertex), let ffn = library.makeFunction(name: fragment) else { return nil }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vfn
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = format
            if blending {
                desc.colorAttachments[0].isBlendingEnabled = true
                desc.colorAttachments[0].rgbBlendOperation = .add
                desc.colorAttachments[0].alphaBlendOperation = .add
                desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                desc.colorAttachments[0].sourceAlphaBlendFactor = .one
                desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? dev.makeRenderPipelineState(descriptor: desc)
        }
        func makeAdditivePipeline(_ vertex: String, _ fragment: String, format: MTLPixelFormat) -> MTLRenderPipelineState? {
            guard let library, let vfn = library.makeFunction(name: vertex), let ffn = library.makeFunction(name: fragment) else { return nil }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vfn
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = format
            desc.colorAttachments[0].isBlendingEnabled = true
            desc.colorAttachments[0].rgbBlendOperation = .add
            desc.colorAttachments[0].alphaBlendOperation = .add
            desc.colorAttachments[0].sourceRGBBlendFactor = .one
            desc.colorAttachments[0].destinationRGBBlendFactor = .one
            desc.colorAttachments[0].sourceAlphaBlendFactor = .one
            desc.colorAttachments[0].destinationAlphaBlendFactor = .one
            return try? dev.makeRenderPipelineState(descriptor: desc)
        }
        self.scenePipeline = makePipeline("fullscreenVertex", "backgroundFragment", format: .rgba16Float, blending: false)
        self.tilePipeline = makePipeline("tileVertex", "tileFragment", format: .rgba16Float, blending: true)
        self.lightPipeline = makeAdditivePipeline("lightVertex", "lightFragment", format: .rgba16Float)
        self.bloomThresholdPipeline = makePipeline("fullscreenVertex", "bloomThresholdFragment", format: .rgba16Float, blending: false)
        self.bloomBlurPipeline = makePipeline("fullscreenVertex", "bloomBlurFragment", format: .rgba16Float, blending: false)
        self.compositePipeline = makePipeline("fullscreenVertex", "compositeFragment", format: .bgra8Unorm, blending: false)

        let samplerDesc = MTLSamplerDescriptor()
        samplerDesc.minFilter = .linear
        samplerDesc.magFilter = .linear
        samplerDesc.mipFilter = .notMipmapped
        samplerDesc.sAddressMode = .clampToEdge
        samplerDesc.tAddressMode = .clampToEdge
        self.sampler = dev.makeSamplerState(descriptor: samplerDesc)

        let atlasDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1024, height: 1024, mipmapped: false)
        atlasDesc.usage = .shaderRead
        atlasDesc.storageMode = .shared
        self.atlas = dev.makeTexture(descriptor: atlasDesc)

        self.tileBuffer = dev.makeBuffer(length: tileCapacity * MemoryLayout<MIETileInstance>.stride, options: .storageModeShared)
        self.lightBuffer = dev.makeBuffer(length: lightCapacity * MemoryLayout<MIELightInstance>.stride, options: .storageModeShared)

        super.init()
        configured = scenePipeline != nil && tilePipeline != nil && lightPipeline != nil && bloomThresholdPipeline != nil && bloomBlurPipeline != nil && compositePipeline != nil && sampler != nil && atlas != nil && tileBuffer != nil && lightBuffer != nil
        if !configured {
            renderFailure = true
            #if DEBUG
            print("[MIE] Metal pipeline setup failed; mosaic disabled")
            #endif
        }
    }

    func attach(to view: MTKView) {
        self.view = view
        applyPerformanceMode()
    }

    func stop() {
        let target = view
        Task { @MainActor in
            target?.isPaused = true
        }
    }

    // MARK: - Public updates (main thread)

    func update(
        candidates newCandidates: [MIEArtworkCandidate],
        resultKeys newResultKeys: [String],
        isRevealing newRevealing: Bool,
        restartToken newToken: Int,
        reduceMotion newReduceMotion: Bool,
        disableBloom newDisableBloom: Bool,
        emptyCache newEmptyCache: Bool,
        columns newColumns: Int,
        rows newRows: Int,
        performanceConstrained newConstrained: Bool
    ) {
        let densityChanged = newColumns != columns || newRows != rows
        columns = max(2, min(8, newColumns))
        rows = max(2, min(10, newRows))
        let restarted = newToken != restartToken || densityChanged || !tilesBuilt
        reduceMotion = newReduceMotion
        disableBloom = newDisableBloom
        performanceConstrained = newConstrained
        if newEmptyCache && !emptyCacheMode {
            pendingUploads.removeAll()
        }
        emptyCacheMode = newEmptyCache
        restartToken = newToken

        if restarted {
            resetAnimation()
        }
        let candidateChanged = newCandidates != candidates
        if candidateChanged {
            candidates = newCandidates
            var map: [String: MIEArtworkCandidate] = [:]
            var keys: [String] = []
            for candidate in newCandidates {
                if map[candidate.key] == nil { keys.append(candidate.key) }
                if map[candidate.key] == nil { map[candidate.key] = candidate }
            }
            candidateByKey = map
            candidateKeys = keys
            if !newEmptyCache { requestLoads(keys: Array(keys.prefix(60))) }
            assignMissingTileKeys()
        }
        if newResultKeys != resultKeys || (newRevealing && !isRevealing) {
            resultKeys = newResultKeys
            resultKeySet = Set(newResultKeys)
            if newRevealing && !resultKeySet.isEmpty {
                resolveToward(newResultKeys)
            }
        }
        isRevealing = newRevealing
        if newRevealing && resultKeySet.isEmpty { revealProgress = min(1, revealProgress + 0.02) }
        if !newRevealing { revealProgress = 0 }
        applyPerformanceMode()
    }

    private func applyPerformanceMode() {
        let constrained = performanceConstrained
        let quality = constrained ? "Reduced" : "High"
        let bloom = !disableBloom && !constrained
        let densityLabel = "\(columns)×\(rows)"
        let target = view
        Task { @MainActor in
            let maxFrames = target?.window?.windowScene?.screen.maximumFramesPerSecond ?? 60
            target?.preferredFramesPerSecond = constrained ? 30 : max(60, maxFrames)
            let diag = MIERendererDiagnostics.shared
            diag.quality = quality
            diag.bloomEnabled = bloom
            diag.motionEnabled = !reduceMotion
            diag.density = densityLabel
        }
    }

    // MARK: - Lifecycle

    private func resetAnimation() {
        let now = CACurrentMediaTime()
        animationStart = now
        lastFrameTime = now
        revealProgress = 0
        pickCursor = 0
        failedKeys.removeAll()
        tilesBuilt = true
        buildingTiles()
    }

    private func buildingTiles() {
        tiles.removeAll()
        slotForKey.removeAll()
        keyForSlot.removeAll()
        slotReady.removeAll()
        pendingUploads.removeAll()
        lastActiveSlots.removeAll()
        nextSlot = 0
        let total = columns * rows
        for index in 0..<total {
            let row = index / columns
            let col = index % columns
            let angle = Double.random(in: 0..<(2 * Double.pi))
            var tile = Tile(col: col, row: row)
            tile.key = candidateKeys.isEmpty ? nil : candidateKeys[index % candidateKeys.count]
            tile.materialDelay = 0.18 + Double.random(in: 0.0...1.1) + Double(index) * 0.012
            tile.nextSwap = 1.8 + Double.random(in: 0.0...3.4) + Double(col) * 0.12
            tile.nextFloat = 2.6 + Double.random(in: 0.4...6.0)
            tile.floatDuration = Double.random(in: 1.4...2.5)
            tile.floatPeak = Float.random(in: 1.05...1.9)
            tile.floatDir = SIMD2<Float>(Float(cos(angle)), Float(sin(angle)) * 0.7)
            tile.floatRot = Float.random(in: -0.2...0.2)
            tile.driftPhase = Float.random(in: 0...6.28)
            tile.driftAmp = Float.random(in: 0.022...0.05)
            tile.driftFreq = Float.random(in: 0.25...0.5)
            tile.scatterDir = SIMD2<Float>(Float(cos(angle + 0.7)), Float(sin(angle + 0.7)))
            tile.scatterRot = Float.random(in: -0.35...0.35)
            tile.seed = Float.random(in: 0...1)
            tiles.append(tile)
        }
        tilesBuilt = true
    }

    private func assignMissingTileKeys() {
        guard !candidateKeys.isEmpty else { return }
        for index in tiles.indices where tiles[index].key == nil {
            tiles[index].key = candidateKeys[index % candidateKeys.count]
        }
    }

    private func requestLoads(keys: [String]) {
        guard !emptyCacheMode else { return }
        for key in keys {
            guard bitmaps[key] == nil, !loadingKeys.contains(key), !failedKeys.contains(key) else { continue }
            guard let candidate = candidateByKey[key], let thumbnail = candidate.thumbnailUrl, !thumbnail.isEmpty else {
                failedKeys.insert(key)
                continue
            }
            loadingKeys.insert(key)
            Task(priority: .userInitiated) { [weak self] in
                let image = await MIEArtworkCacheManager.shared.image(for: candidate, variant: .tile)
                let bitmap = image.flatMap { MIEArtworkBitmap.make(from: $0) }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.loadingKeys.remove(key)
                    if let bitmap {
                        self.bitmaps[key] = bitmap
                    } else {
                        self.failedKeys.insert(key)
                    }
                }
            }
        }
    }

    private func resolveToward(_ keys: [String]) {
        guard !keys.isEmpty, !tiles.isEmpty else { return }
        for index in tiles.indices {
            let target = keys[index % keys.count]
            tiles[index].floatStart = nil
            tiles[index].nextSwap = .infinity
            if tiles[index].key != target {
                tiles[index].previousKey = tiles[index].key
                tiles[index].key = target
                tiles[index].mix = 0
                tiles[index].mixDuration = 0.55
            }
        }
        if !emptyCacheMode { requestLoads(keys: keys) }
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // Targets are rebuilt lazily in draw.
    }

    func draw(in view: MTKView) {
        guard configured, !renderFailure else { return }
        let now = CACurrentMediaTime()
        let size = view.drawableSize
        guard size.width > 1, size.height > 1,
              let drawable = view.currentDrawable else { return }
        if animationStart == 0 { animationStart = now; lastFrameTime = now }
        let dt = Float(min(max(now - lastFrameTime, 0), 0.08))
        lastFrameTime = now
        let elapsed = Float(now - animationStart)

        ensureTargets(size: size)
        uploadPending()

        updateSimulation(elapsed: elapsed, dt: dt, now: now)
        if isRevealing { revealProgress = min(1, revealProgress + dt / 0.55) }

        var uniforms = makeSceneUniforms(elapsed: elapsed, now: now, size: size)
        let (tileInstances, usedSlots) = buildTileInstances(elapsed: elapsed, size: size, now: now)
        lastActiveSlots = usedSlots
        let lightInstances = isRevealing ? [] : buildLightInstances(elapsed: elapsed, size: size, now: now)

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        encodeScene(commandBuffer: commandBuffer, uniforms: &uniforms, tiles: tileInstances, lights: lightInstances)
        let bloomActive = (uniforms.time.z > 0.5) && !disableBloom && !performanceConstrained
        if bloomActive {
            encodeBloom(commandBuffer: commandBuffer, uniforms: &uniforms)
        }
        encodeComposite(commandBuffer: commandBuffer, drawable: drawable, uniforms: &uniforms, bloomActive: bloomActive)
        commandBuffer.present(drawable)
        commandBuffer.commit()

        trackStats(dt: dt, elapsed: elapsed, tileCount: tiles.count, now: now)
    }

    // MARK: - Targets

    private func ensureTargets(size: CGSize) {
        guard targetPixelSize != size || sceneTexture == nil else { return }
        targetPixelSize = size
        let width = max(1, Int(size.width)), height = max(1, Int(size.height))
        let sceneDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        sceneDesc.usage = [.renderTarget, .shaderRead]
        sceneDesc.storageMode = .private
        sceneTexture = device.makeTexture(descriptor: sceneDesc)

        let bw = max(1, width / 4), bh = max(1, height / 4)
        bloomPixelSize = CGSize(width: bw, height: bh)
        func bloomTexture() -> MTLTexture? {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: bw, height: bh, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            return device.makeTexture(descriptor: desc)
        }
        bloomA = bloomTexture()
        bloomB = bloomTexture()
    }

    private func uploadPending() {
        guard let atlas else { return }
        var uploaded = 0
        while uploaded < 3, !pendingUploads.isEmpty {
            let item = pendingUploads.removeFirst()
            guard keyForSlot[item.slot] == item.key else { continue }
            let originX = (item.slot % cellsPerRow) * cellSize
            let originY = (item.slot / cellsPerRow) * cellSize
            let region = MTLRegionMake2D(originX, originY, cellSize, cellSize)
            item.bitmap.bytes.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    atlas.replace(
                        region: region,
                        mipmapLevel: 0,
                        withBytes: base,
                        bytesPerRow: cellSize * 4
                    )
                }
            }
            slotReady.insert(item.slot)
            uploaded += 1
        }
    }

    private func slotIfReady(for key: String?) -> Int? {
        guard !emptyCacheMode, let key, bitmaps[key] != nil || slotForKey[key] != nil else { return nil }
        if let existing = slotForKey[key] {
            if slotReady.contains(existing) { return existing }
            return nil
        }
        guard let bitmap = bitmaps[key] else { return nil }
        guard let slot = allocateSlot() else { return nil }
        slotForKey[key] = slot
        keyForSlot[slot] = key
        slotReady.remove(slot)
        pendingUploads.append((slot: slot, key: key, bitmap: bitmap))
        return nil
    }

    private func allocateSlot() -> Int? {
        if nextSlot < slotCapacity {
            let slot = nextSlot
            nextSlot += 1
            return slot
        }
        // Reuse a slot that is neither on screen nor protected as result artwork.
        for slot in 0..<slotCapacity where !lastActiveSlots.contains(slot) {
            if let old = keyForSlot[slot], resultKeySet.contains(old) { continue }
            if let old = keyForSlot[slot] { slotForKey[old] = nil }
            pendingUploads.removeAll { $0.slot == slot }
            slotReady.remove(slot)
            return slot
        }
        return nil
    }

    // MARK: - Simulation

    private func updateSimulation(elapsed: Float, dt: Float, now: CFTimeInterval) {
        let elapsedDouble = Double(elapsed)
        // Crossfade progress.
        for index in tiles.indices {
            if tiles[index].mix < 1 {
                tiles[index].mix = min(1, tiles[index].mix + dt / max(0.05, tiles[index].mixDuration))
                if tiles[index].mix >= 1 { tiles[index].previousKey = nil }
            }
        }
        if isRevealing { return }
        let lowPower = performanceConstrained
        let allowFloats = !reduceMotion && !lowPower
        var activeFloats = tiles.reduce(0) { $0 + ($1.floatStart == nil ? 0 : 1) }

        for index in tiles.indices {
            // Finish an active floating tile.
            if let start = tiles[index].floatStart {
                let progress = (elapsedDouble - start) / max(0.2, tiles[index].floatDuration)
                if progress >= 1 {
                    tiles[index].floatStart = nil
                    activeFloats -= 1
                    tiles[index].nextFloat = elapsedDouble + Double.random(in: (allowFloats ? 4.0 : 12.0)...(allowFloats ? 10.0 : 20.0))
                }
                continue
            }
            // Normal artwork replacement: staggered, unsynchronised.
            if elapsedDouble >= tiles[index].nextSwap {
                triggerReplacement(index: index, duration: Float.random(in: 0.35...0.85))
                tiles[index].nextSwap = elapsedDouble + Double.random(in: 0.9...(lowPower ? 5.5 : 3.8))
            }
            // Occasional foreground elevation.
            if allowFloats, activeFloats < 3, elapsedDouble >= tiles[index].nextFloat, elapsed > 2.2 {
                tiles[index].floatStart = elapsedDouble
                tiles[index].floatDuration = Double.random(in: 1.5...2.6)
                tiles[index].floatPeak = Float.random(in: 1.1...1.9)
                tiles[index].floatRot = Float.random(in: -0.2...0.2)
                tiles[index].floatSwapped = false
                let angle = Double.random(in: 0..<(2 * Double.pi))
                tiles[index].floatDir = SIMD2<Float>(Float(cos(angle)), Float(sin(angle)) * 0.75)
                activeFloats += 1
            }
        }
    }

    private func triggerReplacement(index: Int, duration: Float) {
        guard !candidateKeys.isEmpty else { return }
        let current = tiles[index].key
        let previous = tiles[index].previousKey
        var pick: String?
        var attempts = 0
        let maxAttempts = min(candidateKeys.count, 8)
        while attempts < maxAttempts {
            pickCursor = (pickCursor + 1) % candidateKeys.count
            let candidate = candidateKeys[pickCursor]
            attempts += 1
            if candidate != current && candidate != previous {
                pick = candidate
                break
            }
        }
        guard let newKey = pick, newKey != current else { return }
        tiles[index].previousKey = current
        tiles[index].key = newKey
        tiles[index].mix = 0
        tiles[index].mixDuration = duration
    }

    // MARK: - Per-frame state

    private struct MosaicLayout {
        let tileSize: Float
        let center: SIMD2<Float>
        let width: Float
        let height: Float
    }

    private func layout(size: CGSize) -> MosaicLayout {
        let w = Float(size.width), h = Float(size.height)
        let cols = Float(columns), rowCount = Float(rows)
        let tileSize = max(8, floor(min(w * 0.58 / cols, h * 0.52 / rowCount)))
        let mosaicW = tileSize * cols
        let mosaicH = tileSize * rowCount
        return MosaicLayout(
            tileSize: tileSize,
            center: SIMD2<Float>(w * 0.5, h * 0.44),
            width: mosaicW,
            height: mosaicH
        )
    }

    private func makeSceneUniforms(elapsed: Float, now: CFTimeInterval, size: CGSize) -> MIESceneUniforms {
        let phase = MIERainbowColorEngine.phase(at: now)
        let shape = layout(size: size)
        let lowPower = performanceConstrained
        let bloom = (!disableBloom && !lowPower) ? 1.0 : 0.0
        let tilt = reduceMotion ? CGPoint.zero : MIEMotionDepthController.shared.tilt
        return MIESceneUniforms(
            resolution: SIMD4<Float>(Float(size.width), Float(size.height), 1, 0),
            time: SIMD4<Float>(elapsed, revealProgress, Float(bloom), 0),
            colorA: MIERainbowColorEngine.simd(phase: phase, offset: 0.0, intensity: 0.6),
            colorB: MIERainbowColorEngine.simd(phase: phase, offset: 0.2, intensity: 0.45),
            colorC: MIERainbowColorEngine.simd(phase: phase, offset: 0.45, intensity: 0.35),
            mosaic: SIMD4<Float>(shape.center.x, shape.center.y, shape.width, shape.height),
            tilt: SIMD4<Float>(Float(tilt.x), Float(tilt.y), 0, 0)
        )
    }

    private func buildTileInstances(elapsed: Float, size: CGSize, now: CFTimeInterval) -> ([MIETileInstance], Set<Int>) {
        guard !tiles.isEmpty else { return ([], []) }
        let shape = layout(size: size)
        let phase = MIERainbowColorEngine.phase(at: now)
        let tilt = reduceMotion ? CGPoint.zero : MIEMotionDepthController.shared.tilt
        var normal: [MIETileInstance] = []
        var floating: [MIETileInstance] = []
        var usedSlots = Set<Int>()
        normal.reserveCapacity(tiles.count)

        for tile in tiles {
            // Materialization progress with per-tile delay.
            let rawMat = Float((Double(elapsed) - tile.materialDelay) / 0.85)
            let mat = max(0, min(1, rawMat))
            if mat <= 0 { continue }
            let eased = 1 - pow(1 - mat, 3)

            let cellX = shape.center.x + (Float(tile.col) - (Float(columns) - 1) * 0.5) * shape.tileSize
            let cellY = shape.center.y + (Float(tile.row) - (Float(rows) - 1) * 0.5) * shape.tileSize

            var offset = SIMD2<Float>(0, 0)
            var scale: Float = 0.62 + 0.38 * eased
            var alpha: Float = min(1, mat * 1.25)
            var blur: Float = 7.0 * pow(1 - eased, 1.3)
            var brightness: Float = 1.0 + 1.35 * (1 - eased)
            var rotation: Float = tile.scatterRot * (1 - eased)
            // Irregular pre-assembly displacement.
            offset += tile.scatterDir * shape.tileSize * 2.1 * pow(1 - eased, 1.35)

            // Continuous ambient drift (reduced when motion is disabled).
            let motionScale: Float = reduceMotion ? 0.15 : 1.0
            offset += SIMD2<Float>(
                sin(elapsed * tile.driftFreq + tile.driftPhase),
                cos(elapsed * tile.driftFreq * 0.83 + tile.driftPhase * 1.3)
            ) * shape.tileSize * tile.driftAmp * motionScale
            brightness *= 0.94 + 0.06 * sin(elapsed * 0.5 + tile.driftPhase)
            rotation += 0.012 * sin(elapsed * 0.4 + tile.driftPhase) * motionScale

            // Crossfade pulse.
            let mixValue = tile.previousKey == nil ? 1 : max(0, min(1, tile.mix))
            if tile.previousKey != nil {
                let pulse = sin(Float.pi * mixValue)
                scale += 0.04 * pulse
                brightness += 0.3 * pulse
                offset.y -= shape.tileSize * 0.025 * pulse
            }

            // Foreground float.
            var isFloating = false
            if let start = tile.floatStart {
                let p = (Double(elapsed) - start) / max(0.2, tile.floatDuration)
                if p < 1 {
                    let env = max(0, sin(Double.pi * p))
                    let e = Float(env)
                    offset += tile.floatDir * shape.tileSize * tile.floatPeak * e
                    scale *= 1 + 1.25 * e
                    blur += 3.4 * e
                    brightness += 0.9 * e
                    rotation += tile.floatRot * e
                    alpha = max(alpha, 0.92)
                    isFloating = e > 0.03
                }
            }

            // Subtle depth parallax from device tilt.
            let depth = 0.45 + 0.55 * abs(sin((Float(tile.row) + 0.5) / Float(rows) * Float.pi))
            offset += SIMD2<Float>(Float(tilt.x), Float(tilt.y)) * shape.tileSize * 0.18 * depth

            let center = SIMD2<Float>(cellX, cellY) + offset
            let half = shape.tileSize * 0.475 * scale

            // Texture slots.
            var slotA: Int?
            var slotB: Int?
            var mixOut = mixValue
            if tile.previousKey == nil {
                slotA = slotIfReady(for: tile.key)
                slotB = slotA
                mixOut = 0
            } else {
                slotA = slotIfReady(for: tile.previousKey)
                slotB = slotIfReady(for: tile.key)
                if slotA == nil && slotB != nil {
                    mixOut = 1
                } else if slotB == nil {
                    mixOut = 0
                }
            }
            if let slotA { usedSlots.insert(slotA) }
            if let slotB { usedSlots.insert(slotB) }

            let fallbackColor = MIERainbowColorEngine.simd(
                phase: phase,
                offset: Double(tile.seed) * 0.55 + Double(tile.col + tile.row) * 0.04,
                intensity: 0.5
            )
            // Gentle reveal shrink toward the result layout.
            let r = revealProgress
            let centerShift = r > 0 ? (shape.center - center) * 0.04 * r : SIMD2<Float>(0, 0)
            let drawScale = half * (1 - 0.06 * r)
            let instance = MIETileInstance(
                rect: SIMD4<Float>(center.x + centerShift.x, center.y + centerShift.y, drawScale, drawScale),
                params: SIMD4<Float>(rotation, 0.2, alpha * (1 - 0.1 * r), brightness * (1 - 0.1 * r)),
                fx: SIMD4<Float>(blur, mixOut, Float(slotA ?? -1), Float(slotB ?? (slotA == nil ? -1 : slotA!))),
                color: SIMD4<Float>(fallbackColor.x, fallbackColor.y, fallbackColor.z, tile.seed)
            )
            if isFloating {
                floating.append(instance)
            } else {
                normal.append(instance)
            }
        }
        normal.append(contentsOf: floating)
        return (normal, usedSlots)
    }

    private func buildLightInstances(elapsed: Float, size: CGSize, now: CFTimeInterval) -> [MIELightInstance] {
        let shape = layout(size: size)
        let phase = MIERainbowColorEngine.phase(at: now)
        let lowPower = performanceConstrained
        let tilt = reduceMotion ? CGPoint.zero : MIEMotionDepthController.shared.tilt
        let ready = slotReady.sorted()
        var lights: [MIELightInstance] = []
        let count = lowPower ? 4 : 8
        let motionScale: Float = reduceMotion ? 0.15 : 1.0
        for index in 0..<count {
            let fi = Float(index)
            let speed = (0.14 + 0.035 * fi.truncatingRemainder(dividingBy: 3)) * motionScale
            let p = elapsed * speed
            var x = shape.center.x + sin(p + fi * 1.7) * shape.width * 0.72 + cos(p * 0.7 + fi) * shape.width * 0.16
            var y = shape.center.y + cos(p * 0.83 + fi * 2.3) * shape.height * 0.6 + sin(p * 0.6 + fi) * shape.height * 0.12
            x += Float(tilt.x) * shape.tileSize * (2.2 + fi * 0.35)
            y += Float(tilt.y) * shape.tileSize * (1.8 + fi * 0.25)
            let radius = shape.tileSize * (2.0 + 1.5 * (0.5 + 0.5 * sin(p * 1.3 + fi * 0.9)))
            let color = MIERainbowColorEngine.simd(phase: phase, offset: Double(index) * 0.13 + 0.05, intensity: 1)
            let pulse = 0.22 + 0.14 * (0.5 + 0.5 * sin(p * 1.7 + fi))
            let slot = ready.isEmpty ? -1 : ready[(index * 5 + Int(elapsed * 0.12)) % ready.count]
            lights.append(MIELightInstance(
                rect: SIMD4<Float>(x, y, radius, radius),
                color: SIMD4<Float>(color.x, color.y, color.z, pulse),
                params: SIMD4<Float>(Float(slot), 1, 0, 0)
            ))
        }
        return lights
    }

    // MARK: - Encoding

    private func encodeScene(
        commandBuffer: MTLCommandBuffer,
        uniforms: inout MIESceneUniforms,
        tiles: [MIETileInstance],
        lights: [MIELightInstance]
    ) {
        guard let sceneTexture else { return }
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = sceneTexture
        desc.colorAttachments[0].loadAction = .clear
        desc.colorAttachments[0].clearColor = MTLClearColor(red: 0.004, green: 0.006, blue: 0.012, alpha: 1)
        desc.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: desc) else { return }
        let uniformSize = MemoryLayout<MIESceneUniforms>.stride

        // Ambient background.
        if let scenePipeline {
            encoder.setRenderPipelineState(scenePipeline)
            encoder.setFragmentBytes(&uniforms, length: uniformSize, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        // Artwork tiles.
        if let tilePipeline, let atlas, let sampler, let tileBuffer, !tiles.isEmpty {
            encoder.setRenderPipelineState(tilePipeline)
            encoder.setVertexBytes(&uniforms, length: uniformSize, index: 0)
            let count = min(tiles.count, tileCapacity)
            let dst = tileBuffer.contents().bindMemory(to: MIETileInstance.self, capacity: tileCapacity)
            for index in 0..<count { dst[index] = tiles[index] }
            encoder.setVertexBuffer(tileBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(atlas, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.setFragmentBytes(&uniforms, length: uniformSize, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: count)
        }

        // Additive artwork lighting.
        if let lightPipeline, let atlas, let sampler, let lightBuffer, !lights.isEmpty {
            encoder.setRenderPipelineState(lightPipeline)
            encoder.setVertexBytes(&uniforms, length: uniformSize, index: 0)
            let count = min(lights.count, lightCapacity)
            let dst = lightBuffer.contents().bindMemory(to: MIELightInstance.self, capacity: lightCapacity)
            for index in 0..<count { dst[index] = lights[index] }
            encoder.setVertexBuffer(lightBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(atlas, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.setFragmentBytes(&uniforms, length: uniformSize, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: count)
        }
        encoder.endEncoding()
    }

    private func encodeBloom(commandBuffer: MTLCommandBuffer, uniforms: inout MIESceneUniforms) {
        guard let sceneTexture, let bloomA, let bloomB, let sampler else { return }
        let sceneUniformSize = MemoryLayout<MIESceneUniforms>.stride
        var bloomTarget = SIMD4<Float>(Float(bloomPixelSize.width), Float(bloomPixelSize.height), 0, 0)

        // Pass 1: bright pass + downsample scene → bloomA.
        if let pipeline = bloomThresholdPipeline {
            let desc = MTLRenderPassDescriptor()
            desc.colorAttachments[0].texture = bloomA
            desc.colorAttachments[0].loadAction = .dontCare
            desc.colorAttachments[0].storeAction = .store
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: desc) {
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentTexture(sceneTexture, index: 0)
                encoder.setFragmentSamplerState(sampler, index: 0)
                encoder.setFragmentBytes(&uniforms, length: sceneUniformSize, index: 0)
                encoder.setFragmentBytes(&bloomTarget, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
            }
        }

        guard let blurPipeline = bloomBlurPipeline else { return }
        // Pass 2: horizontal blur bloomA → bloomB.
        var horizontal = SIMD4<Float>(1 / max(1, Float(bloomPixelSize.width)), 1 / max(1, Float(bloomPixelSize.height)), 1, 0)
        let descH = MTLRenderPassDescriptor()
        descH.colorAttachments[0].texture = bloomB
        descH.colorAttachments[0].loadAction = .dontCare
        descH.colorAttachments[0].storeAction = .store
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descH) {
            encoder.setRenderPipelineState(blurPipeline)
            encoder.setFragmentTexture(bloomA, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.setFragmentBytes(&horizontal, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setFragmentBytes(&bloomTarget, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }

        // Pass 3: vertical blur bloomB → bloomA.
        var vertical = SIMD4<Float>(1 / max(1, Float(bloomPixelSize.width)), 1 / max(1, Float(bloomPixelSize.height)), 0, 1)
        let descV = MTLRenderPassDescriptor()
        descV.colorAttachments[0].texture = bloomA
        descV.colorAttachments[0].loadAction = .dontCare
        descV.colorAttachments[0].storeAction = .store
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descV) {
            encoder.setRenderPipelineState(blurPipeline)
            encoder.setFragmentTexture(bloomB, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.setFragmentBytes(&vertical, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.setFragmentBytes(&bloomTarget, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
    }

    private func encodeComposite(
        commandBuffer: MTLCommandBuffer,
        drawable: CAMetalDrawable,
        uniforms: inout MIESceneUniforms,
        bloomActive: Bool
    ) {
        guard let pipeline = compositePipeline, let sceneTexture, let sampler else { return }
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = drawable.texture
        desc.colorAttachments[0].loadAction = .dontCare
        desc.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: desc) else { return }
        var target = SIMD4<Float>(Float(targetPixelSize.width), Float(targetPixelSize.height), 0, 0)
        uniforms.time.z = bloomActive ? 1 : 0
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(sceneTexture, index: 0)
        encoder.setFragmentTexture(bloomActive ? (bloomA ?? sceneTexture) : sceneTexture, index: 1)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MIESceneUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&target, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    // MARK: - Diagnostics

    private func trackStats(dt: Float, elapsed: Float, tileCount: Int, now: CFTimeInterval) {
        frameCounter += 1
        frameTimeAccumulator += Double(dt)
        guard frameCounter >= 1, now - statsTimer >= 0.5 else { return }
        let fps = frameCounter > 0 ? Double(frameCounter) / max(0.001, now - statsTimer) : 0
        let frameMs = frameTimeAccumulator / Double(max(1, frameCounter)) * 1000
        let phase = MIERainbowColorEngine.phase(at: now)
        let slotsUsed = slotReady.count
        let state: String
        if isRevealing {
            state = "Revealing result"
        } else if elapsed < 1.4 {
            state = "Preparing artwork"
        } else if elapsed < 3.6 {
            state = "Assembling mosaic"
        } else {
            state = "Refining artwork selection"
        }
        frameCounter = 0
        frameTimeAccumulator = 0
        statsTimer = now
        Task { @MainActor in
            let diag = MIERendererDiagnostics.shared
            diag.fps = fps
            diag.frameMs = frameMs
            diag.tileCount = tileCount
            diag.rainbowPhase = phase
            diag.gpuTexturesUsed = slotsUsed
            if diag.generationLifecycle != "completed" && diag.generationLifecycle != "failed" && diag.generationLifecycle != "cancelled" {
                diag.animationState = state
            }
        }
        Task { [weak self] in
            guard self != nil else { return }
            let stats = await MIEArtworkCacheManager.shared.stats()
            await MainActor.run {
                MIERendererDiagnostics.shared.cache = stats
            }
        }
    }
}

// MARK: - Metal shaders

enum MIEShaderSource {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct SceneUniforms {
        float4 resolution;
        float4 time;
        float4 colorA;
        float4 colorB;
        float4 colorC;
        float4 mosaic;
        float4 tilt;
    };

    struct TileInstance {
        float4 rect;
        float4 params;
        float4 fx;
        float4 color;
    };

    struct LightInstance {
        float4 rect;
        float4 color;
        float4 params;
    };

    struct TileVaryings {
        float4 position [[position]];
        float2 uv;
        float2 local;
        float4 params;
        float4 fx;
        float4 color;
    };

    struct LightVaryings {
        float4 position [[position]];
        float2 uv;
        float2 local;
        float4 color;
        float4 params;
    };

    vertex float4 fullscreenVertex(uint vid [[vertex_id]]) {
        float2 pos = float2(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0);
        return float4(pos, 0.0, 1.0);
    }

    fragment float4 backgroundFragment(float4 pos [[position]], constant SceneUniforms &u [[buffer(0)]]) {
        float2 uv = pos.xy / u.resolution.xy;
        float aspect = u.resolution.x / max(u.resolution.y, 1.0);
        float2 p = (uv - 0.5) * float2(aspect, 1.0);
        float2 mosaicCenterPx = u.mosaic.xy / u.resolution.xy;
        float2 mc = float2((mosaicCenterPx.x - 0.5) * aspect, mosaicCenterPx.y - 0.5);
        float2 rel = float2((uv.x - 0.5) * aspect, uv.y - 0.5);
        float t = u.time.x;
        float reveal = u.time.y;
        float2 tilt = u.tilt.xy;
        float2 center = mc + float2(sin(t * 0.11) * 0.06, cos(t * 0.09) * 0.04) * 0.45 + float2(tilt.x, tilt.y) * 0.035;
        float d = length(rel - center);
        float glow = exp(-d * d * 5.5) * 0.95 + exp(-d * 2.6) * 0.22;
        float haze = 0.03 + 0.018 * sin(p.x * 3.1 + t * 0.12) * cos(p.y * 4.2 - t * 0.09);
        float3 col = float3(0.005, 0.007, 0.014) + haze * 0.3;
        float3 a = u.colorA.rgb;
        float3 b = u.colorB.rgb;
        float3 c = u.colorC.rgb;
        float3 glowCol = mix(a, b, smoothstep(-0.35, 0.45, rel.y - center.y + 0.12 * sin(t * 0.15)));
        glowCol = mix(glowCol, c, smoothstep(0.25, 0.8, rel.x - center.x + 0.45 + 0.15 * sin(t * 0.1)));
        float dim = 1.0 - reveal * 0.55;
        col += glowCol * glow * 0.5 * dim;
        float halo = exp(-length(rel - center - float2(sin(t * 0.13) * 0.08, cos(t * 0.1) * 0.05)) * 2.3) * 0.11;
        col += mix(c, a, 0.5) * halo * dim;
        float vig = smoothstep(1.15, 0.25, length(p));
        col *= mix(0.55, 1.0, vig);
        return float4(max(col, 0.0), 1.0);
    }

    vertex TileVaryings tileVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant SceneUniforms &u [[buffer(0)]], const device TileInstance *instances [[buffer(1)]]) {
        float2 c;
        if (vid == 0) { c = float2(-1.0, -1.0); }
        else if (vid == 1) { c = float2(1.0, -1.0); }
        else if (vid == 2) { c = float2(-1.0, 1.0); }
        else if (vid == 3) { c = float2(-1.0, 1.0); }
        else if (vid == 4) { c = float2(1.0, -1.0); }
        else { c = float2(1.0, 1.0); }
        TileInstance inst = instances[iid];
        float rot = inst.params.x;
        float cs = cos(rot), sn = sin(rot);
        float2 rc = float2(c.x * cs - c.y * sn, c.x * sn + c.y * cs);
        float2 pixel = inst.rect.xy + rc * inst.rect.zw;
        float2 ndc = float2(pixel.x / u.resolution.x * 2.0 - 1.0, 1.0 - pixel.y / u.resolution.y * 2.0);
        TileVaryings out;
        out.position = float4(ndc, 0.0, 1.0);
        out.uv = float2(c.x * 0.5 + 0.5, c.y * 0.5 + 0.5);
        out.local = c;
        out.params = inst.params;
        out.fx = inst.fx;
        out.color = inst.color;
        return out;
    }

    inline float4 sampleTile(texture2d<float> tex, sampler s, int slot, float2 uv, float blur) {
        float2 cell = float2(slot % 8, slot / 8);
        float2 clamped = clamp(uv, 0.002, 0.998);
        if (blur <= 0.02) {
            return tex.sample(s, (cell + clamped) / 8.0);
        }
        float radius = (blur * 3.2) / 1024.0;
        float3 sum = float3(0.0);
        float wsum = 0.0;
        for (int y = -1; y <= 1; y++) {
            for (int x = -1; x <= 1; x++) {
                float w = (x == 0 ? 2.0 : 1.0) * (y == 0 ? 2.0 : 1.0);
                float2 suv = clamp(uv + float2(float(x), float(y)) * radius, 0.002, 0.998);
                sum += tex.sample(s, (cell + suv) / 8.0).rgb * w;
                wsum += w;
            }
        }
        return float4(sum / wsum, 1.0);
    }

    fragment float4 tileFragment(TileVaryings in [[stage_in]], texture2d<float> atlas [[texture(0)]], sampler samp [[sampler(0)]], constant SceneUniforms &u [[buffer(0)]]) {
        float corner = clamp(in.params.y, 0.05, 0.5);
        float2 p = abs(in.local);
        float2 q = p - (float2(1.0) - float2(corner));
        float dist = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;
        float shape = 1.0 - smoothstep(-0.035, 0.035, dist);
        if (shape <= 0.001) { discard_fragment(); }
        float blur = max(in.fx.x, 0.0);
        float mixv = clamp(in.fx.y, 0.0, 1.0);
        int slotA = int(in.fx.z + 0.5);
        int slotB = int(in.fx.w + 0.5);
        float3 fallback = in.color.rgb * (0.72 + 0.28 * (1.0 - in.uv.y));
        float3 ca = fallback;
        float3 cb = fallback;
        if (slotA >= 0) { ca = sampleTile(atlas, samp, slotA, in.uv, blur).rgb; }
        if (slotB >= 0) { cb = sampleTile(atlas, samp, slotB, in.uv, blur).rgb; }
        float3 col = mix(ca, cb, mixv);
        col *= in.params.w;
        float rim = smoothstep(0.22, 0.0, abs(dist + 0.04));
        col += col * rim * 0.25 + float3(0.05, 0.06, 0.08) * rim;
        float alpha = clamp(in.params.z, 0.0, 1.0) * shape;
        return float4(col, alpha);
    }

    vertex LightVaryings lightVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant SceneUniforms &u [[buffer(0)]], const device LightInstance *instances [[buffer(1)]]) {
        float2 c;
        if (vid == 0) { c = float2(-1.0, -1.0); }
        else if (vid == 1) { c = float2(1.0, -1.0); }
        else if (vid == 2) { c = float2(-1.0, 1.0); }
        else if (vid == 3) { c = float2(-1.0, 1.0); }
        else if (vid == 4) { c = float2(1.0, -1.0); }
        else { c = float2(1.0, 1.0); }
        LightInstance inst = instances[iid];
        float2 pixel = inst.rect.xy + c * inst.rect.zw;
        float2 ndc = float2(pixel.x / u.resolution.x * 2.0 - 1.0, 1.0 - pixel.y / u.resolution.y * 2.0);
        LightVaryings out;
        out.position = float4(ndc, 0.0, 1.0);
        out.uv = float2(c.x * 0.5 + 0.5, c.y * 0.5 + 0.5);
        out.local = c;
        out.color = inst.color;
        out.params = inst.params;
        return out;
    }

    fragment float4 lightFragment(LightVaryings in [[stage_in]], texture2d<float> atlas [[texture(0)]], sampler samp [[sampler(0)]], constant SceneUniforms &u [[buffer(0)]]) {
        float r = length(in.local);
        float falloff = smoothstep(1.0, 0.0, r);
        falloff = falloff * falloff;
        int slot = int(in.params.x + 0.5);
        float3 base = in.color.rgb;
        if (slot >= 0) {
            float2 cell = float2(slot % 8, slot / 8);
            float2 uv = clamp(in.uv, 0.002, 0.998);
            float3 s0 = atlas.sample(samp, (cell + clamp(uv + float2(0.0, 0.0), 0.002, 0.998)) / 8.0).rgb;
            float3 s1 = atlas.sample(samp, (cell + clamp(uv + float2(0.28, 0.08), 0.002, 0.998)) / 8.0).rgb;
            float3 s2 = atlas.sample(samp, (cell + clamp(uv + float2(-0.24, 0.2), 0.002, 0.998)) / 8.0).rgb;
            float3 s3 = atlas.sample(samp, (cell + clamp(uv + float2(0.08, -0.28), 0.002, 0.998)) / 8.0).rgb;
            float3 s4 = atlas.sample(samp, (cell + clamp(uv + float2(-0.18, -0.16), 0.002, 0.998)) / 8.0).rgb;
            base = mix(base, (s0 + s1 + s2 + s3 + s4) / 5.0, 0.45) * 1.2;
        }
        float3 col = base * in.color.a * falloff;
        return float4(col, 1.0);
    }

    fragment float4 bloomThresholdFragment(float4 pos [[position]], constant SceneUniforms &u [[buffer(0)]], constant float4 &target [[buffer(1)]], texture2d<float> scene [[texture(0)]], sampler s [[sampler(0)]]) {
        float2 uv = pos.xy / target.xy;
        float2 st = 1.0 / u.resolution.xy;
        float3 c = scene.sample(s, uv + float2(-st.x, -st.y)).rgb
                 + scene.sample(s, uv + float2(st.x, -st.y)).rgb
                 + scene.sample(s, uv + float2(-st.x, st.y)).rgb
                 + scene.sample(s, uv + float2(st.x, st.y)).rgb;
        c *= 0.25;
        float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
        float threshold = 0.55;
        float knee = 0.25;
        float soft = clamp((luma - threshold + knee) / (2.0 * knee), 0.0, 1.0);
        float contribution = max(soft * soft * (luma - threshold + knee), max(luma - threshold, 0.0)) / max(luma, 0.0001);
        float3 bright = c * contribution;
        return float4(max(bright, 0.0), 1.0);
    }

    fragment float4 bloomBlurFragment(float4 pos [[position]], constant float4 &params [[buffer(0)]], constant float4 &target [[buffer(1)]], texture2d<float> src [[texture(0)]], sampler s [[sampler(0)]]) {
        float2 uv = pos.xy / target.xy;
        float2 stepUV = float2(params.x * params.z, params.y * params.w);
        float3 sum = src.sample(s, uv).rgb * 0.227027;
        sum += (src.sample(s, uv + stepUV * 1.3846).rgb + src.sample(s, uv - stepUV * 1.3846).rgb) * 0.316216;
        sum += (src.sample(s, uv + stepUV * 3.2308).rgb + src.sample(s, uv - stepUV * 3.2308).rgb) * 0.070270;
        return float4(max(sum, 0.0), 1.0);
    }

    fragment float4 compositeFragment(float4 pos [[position]], constant SceneUniforms &u [[buffer(0)]], constant float4 &target [[buffer(1)]], texture2d<float> scene [[texture(0)]], texture2d<float> bloom [[texture(1)]], sampler s [[sampler(0)]]) {
        float2 uv = pos.xy / target.xy;
        float3 col = scene.sample(s, uv).rgb;
        float3 bl = bloom.sample(s, uv).rgb;
        col += bl * (1.35 * u.time.z);
        col = col / (1.0 + col * 0.22);
        float luma = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = mix(float3(luma), col, 1.08);
        float2 q = uv - 0.5;
        float vig = smoothstep(0.82, 0.25, length(q * float2(1.0, 0.85)));
        col *= mix(0.72, 1.0, vig);
        float n = fract(sin(dot(pos.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        col += n * (1.5 / 255.0);
        return float4(clamp(col, 0.0, 1.0), 1.0);
    }
    """
}
