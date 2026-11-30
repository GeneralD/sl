import AppKit
import OverlayKit
import SLCore
import TrainScene

// sl — a 3D steam locomotive that runs across your desktop.
// main.swift: hardening gates, argv→spec dispatch, overlay windows and
// the frame driver; RunLoop owns the process contract from there.

// SL_PROFILE=1 prints phase marks on stderr (issue #106) — startup is
// profiled so the slow phase is measured, not guessed. Unset means the
// clock never exists. `nonisolated(unsafe)`: top-level vars are main-
// actor-isolated and `note` is called from run-loop callbacks that do
// not carry the isolation; marks only ever fire on the main thread.
nonisolated(unsafe) var prof: StartupClock? = ProcessInfo.processInfo
    .environment[StartupClock.environmentFlag] != nil
    ? StartupClock(
        start: OverlayGeometry.processStartTime()
            ?? Date().timeIntervalSince1970,
        now: { Date().timeIntervalSince1970 })
    : nil

/// Emit a profiling mark when `SL_PROFILE` is set; a no-op otherwise.
func note(_ label: String) {
    guard let line = prof?.mark(label) else { return }
    FileHandle.standardError.write(Data("\(line)\n".utf8))
}

note("entry")

/// Run-scoped UI state shared between the setup block and the frame
/// driver. `@MainActor` makes it `Sendable`, so the driver's `onFrame`
/// closure can capture it safely.
@MainActor
private final class RunUI {
    var windows: [OverlayWindow] = []
    var fade: Hardening.FadeOut?
}

/// The traversal-agnostic driver: wraps a `FrameDriver` base (the
/// single-display renderer or the --all stage) and owns the finish
/// sequence — audio tail, then fade-out — reporting "keep running"
/// through `onFrame` until the fade completes.
@MainActor
private final class OverlayDriver: FrameDriver {
    private let base: any FrameDriver
    private let audio: AudioEngine?
    private let ui: RunUI
    private var fading = false
    private var fadeIn: TimeInterval = 0
    private var lastFrameT: TimeInterval?

    /// `duration` covers the fade too: the fade needs its 0.2s on
    /// top of the crossing before the run may close.
    var duration: TimeInterval {
        base.duration + Hardening.fadeOutDuration
    }

    init(base: any FrameDriver, audio: AudioEngine?, ui: RunUI) {
        self.base = base
        self.audio = audio
        self.ui = ui
    }

    var onFrame: (TimeInterval) -> Bool {
        { t in
            // Real frame delta: the display link fires at the panel's
            // own rate (60 or 120 Hz), so a fixed step would stretch or
            // compress the fade.
            let dt = self.lastFrameT.map { max(t - $0, 0) }
                ?? FramePacing.fallbackInterval
            self.lastFrameT = t
            if self.fading {
                guard var f = self.ui.fade else { return false }
                let alpha = f.advance(by: dt)
                for window in self.ui.windows { window.alphaValue = alpha }
                self.ui.fade = f
                return !f.isFinished
            }
            // Launch fade-in: the windows ordered in at alpha 0 so the
            // renderer's first unpainted frame can't flash on screen.
            if self.fadeIn < Hardening.fadeInDuration {
                self.fadeIn = min(
                    self.fadeIn + dt, Hardening.fadeInDuration)
                let alpha = CGFloat(
                    self.fadeIn / Hardening.fadeInDuration)
                for window in self.ui.windows { window.alphaValue = alpha }
            }
            let running = self.base.onFrame(t)
            self.audio?.update(t: t, finished: !running)
            // The fade (finish) waits for the whistle tail too.
            let tail = self.audio?.tailRemaining(t: t) ?? 0
            guard running || tail > 0 else {
                self.ui.fade = Hardening.FadeOut()
                self.fading = true
                return true
            }
            return true
        }
    }

    /// `--freeze` renders one frame and holds: reveal immediately —
    /// the fade-in ramp only runs on live frames.
    func render(at t: TimeInterval) {
        base.render(at: t)
        for window in ui.windows { window.alphaValue = 1 }
    }
}

/// Single-display adapter: the `Renderer` seam as a `FrameDriver`.
@MainActor
private struct RendererDriver: FrameDriver {
    let renderer: any Renderer

    var duration: TimeInterval { renderer.duration }

    var onFrame: (TimeInterval) -> Bool {
        { t in renderer.step(to: t) }
    }

    func render(at t: TimeInterval) {
        renderer.render(at: t)
    }
}

/// `--all` adapter: the multi-screen stage as a `FrameDriver`.
@MainActor
private struct StageDriver: FrameDriver {
    let stage: MultiScreenTrain

    var duration: TimeInterval { stage.duration }

    var onFrame: (TimeInterval) -> Bool {
        { t in
            stage.update(t: t)
            return !stage.finished
        }
    }

    func render(at t: TimeInterval) {
        stage.update(t: t)
    }
}

let spec: RunSpec
switch RunSpec.parse(ProcessInfo.processInfo.arguments) {
case .success(let parsed):
    spec = parsed
case .failure(let error):
    FileHandle.standardError.write(Data("sl: \(error.message)\n".utf8))
    FileHandle.standardError.write(Data(RunSpec.usage().utf8))
    exit(2)
}
note("argv")

if spec.versionRequested {
    print(SLVersion.current)
    exit(0)
}

if spec.helpRequested {
    print(RunSpec.usage())
    exit(0)
}

// --- Hardening gates ----------------------------------------------------
// Headless first (no slot consumed), then the concurrency slot. The
// slot is held for the whole run and released on every exit path —
// normal exit via atexit, SIGTERM/SIGINT via the signal handler. The
// SIGINT handler doubles as the `-e` contract: RunLoop ignores SIGINT
// unless `-e` was passed, in which case this handler releases the slot
// and exits ~130.
if let reason = Hardening.liveHeadlessRefusal() {
    FileHandle.standardError.write(Data("sl: \(reason)\n".utf8))
    exit(1)
}

var activeSlot: Hardening.TrainSlot?
var activeSlotPath: String?
atexit {
    activeSlot?.release()
}
let slotHandler: @convention(c) (Int32) -> Void = { sig in
    if let path = activeSlotPath {
        Hardening.releaseSlot(at: URL(fileURLWithPath: path))
    }
    _exit(128 + sig)
}
signal(SIGTERM, slotHandler)
signal(SIGINT, slotHandler)

switch Hardening.acquireSlot() {
case .success(let slot):
    activeSlot = slot
    activeSlotPath = slot.directory.path
case .failure(let refusal):
    FileHandle.standardError.write(Data("sl: \(refusal.message)\n".utf8))
    exit(1)
}
note("gates")

// --- Overlay run -------------------------------------------------------
let code = MainActor.assumeIsolated { () -> Int32 in
    let screens = OverlayGeometry.runScreens(all: spec.allDisplays)
    // The lane strip is a fraction of screen height — tall enough that
    // the default train fills a large share of the display.
    let laneHeight = OverlayGeometry.laneHeight(
        onScreenHeight: screens.map(\.frame.height).max() ?? 0)
    guard let lane = OverlayGeometry.lane(
        on: screens, height: laneHeight) else {
        FileHandle.standardError.write(Data("sl: no display attached\n".utf8))
        return ExitReason.noDisplay.exitCode
    }
    note("screens")

    // Locomotive preflight: the bundled `loco.usdz` is the default
    // train and `--model` swaps in a custom asset ('loco' is the
    // bundled alias). A missing or unloadable asset — locomotive or
    // the bundled car consist — is a usage error: stderr + exit 2
    // before any window opens. The loaded, design-height-normalized
    // node is handed to the renderer once. `--all` renders the glyph
    // train instead, so its model loads are skipped entirely.
    var model: ModelAsset.Loaded?
    var consist: [ModelConsist.Car] = []
    if !spec.allDisplays {
        let modelPath = spec.model ?? "loco"
        let bundledLocoPath = modelAssetURL(named: "loco.usdz")?.path
        let resolvedModel = modelPath == "loco"
            ? bundledLocoPath ?? modelPath
            : modelPath
        do {
            model = try ModelAsset.loadTrain(
                at: resolvedModel,
                targetHeight: ModelAsset.locomotiveDesignHeight)
        } catch {
            FileHandle.standardError.write(Data(
                "sl: cannot load model '\(modelPath)': \(error)\n".utf8))
            exit(2)
        }
        note("loco")
        if spec.cars > 0 {
            // The loaded consist passes through to the renderer so
            // each bundled asset is parsed once (issue #106). The
            // bundled loco's raw size doubles as the consist's
            // proportion reference — reuse it whenever the selected
            // model resolves to the bundled file: the "loco" alias
            // AND an explicit --model naming that same path. A
            // genuinely different custom model still triggers the
            // bundled loco's own reference parse inside load.
            let locoSize = URL(fileURLWithPath: resolvedModel)
                .standardized.path == bundledLocoPath
                ? model?.sourceSize : nil
            guard let cars = ModelConsist.load(
                carCount: spec.cars, locoSize: locoSize)
            else {
                FileHandle.standardError.write(Data(
                    "sl: cannot load bundled cars\n".utf8))
                exit(2)
            }
            consist = cars
        }
        note("consist")
    }

    // Dock zones the train hops over, in lane-local x — one per
    // bottom-Docked screen, empty when no Dock is present.
    let dockZones = OverlayGeometry.dockZones(on: screens, lane: lane)

    let ui = RunUI()
    let base: any FrameDriver

    if spec.allDisplays {
        let stage = MultiScreenTrain(
            lane: lane, fly: spec.fly, dock: dockZones,
            scale: CGFloat(spec.scale))
        for screen in screens {
            let strip = OverlayGeometry.bottomStrip(
                on: screen, height: laneHeight)
            let window = OverlayWindow(frame: strip)
            let content = NSView(frame: NSRect(origin: .zero, size: strip.size))
            content.wantsLayer = true
            content.layer?.backgroundColor = NSColor.clear.cgColor
            let node = TrainGlyph.makeView()
            node.frame = NSRect(origin: .zero, size: TrainGlyph.size)
            content.addSubview(node)
            window.contentView = content
            window.alphaValue = 0
            window.orderFrontRegardless()
            window.setStealth(spec.stealth)
            ui.windows.append(window)
            stage.attach(screenFrame: screen.frame, node: node)
        }
        base = StageDriver(stage: stage)
    } else {
        let renderer = RendererFactory.make(
            spec: spec, stripWidth: lane.width, model: model,
            cars: consist, dock: dockZones, laneHeight: laneHeight)
        note("renderer")
        // `--angle` sends the consist diagonally up the screen: the
        // window grows upward by the path's drift so the train stays
        // inside the frame, capped at the screen's own height.
        let windowHeight = OverlayGeometry.viewHeight(
            laneHeight: laneHeight, stripWidth: lane.width,
            viewAngle: spec.viewAngle,
            screenHeight: screens.first?.frame.height ?? laneHeight)
        let window = OverlayWindow(frame: NSRect(
            x: lane.minX, y: lane.minY,
            width: lane.width, height: windowHeight))
        window.contentView = renderer.makeView(
            in: NSRect(origin: .zero, size: window.frame.size),
            spec: spec)
        note("view")
        window.alphaValue = 0
        window.orderFrontRegardless()
        window.setStealth(spec.stealth)
        ui.windows.append(window)
        note("window")
        base = RendererDriver(renderer: renderer)
    }

    // `-s` playback: chuff loop, whistles, `-a` screams. Freeze/shot
    // mode stays silent — it exists for screenshots, not ears.
    let audio = spec.freeze == nil
        ? AudioEngine(spec: spec, duration: base.duration)
        : nil
    let driver = OverlayDriver(base: base, audio: audio, ui: ui)

    return RunLoop.run(spec: spec, overlay: ui.windows[0], driver: driver)
}

exit(code)
