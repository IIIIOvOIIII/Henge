import AVFAudio
import Foundation
import UIKit

/// Optional background protection for an active Mac or restore.
///
/// iOS may suspend an app as soon as it leaves the foreground. That behavior is
/// useful for ordinary apps, so this is opt-in and disabled by default. When a
/// user enables it, a silent mixed audio stream keeps Henge eligible for
/// background execution while there is an active operation. Memory pressure is
/// handled independently of this setting through the Guest balloon.
@MainActor
enum KeepAlive {
    static let key = "henge.keepAlive"
    /// Background audio is deliberately opt-in because it has battery and
    /// system-audio policy implications.
    nonisolated static var enabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? false
    }

    private static var engine: AVAudioEngine?
    private static var player: AVAudioPlayerNode?
    private static var timer: Timer?
    private static var pressureSource: DispatchSourceMemoryPressure?
    private static var playing = false

    private static var needed: Bool {
        guard enabled else { return false }
        let state = henge_vm_state()
        return state == 1 || state == 3 || state == 4 || Installer.shared.busy
    }

    /// Starts the observers once. Calling this more than once is harmless.
    static func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            update()
            MemoryRelief.tick()
        }

        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let ended = type == AVAudioSession.InterruptionType.ended.rawValue
                HengeLog.log("keepalive", "audio interruption \((ended ? "ended" : "began"))")
                playing = false
                if ended { update() }
            }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                HengeLog.log("keepalive", "audio services were reset")
                teardown()
                update()
            }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                playing = false
                update()
            }
        }
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                HengeLog.log("memory", "iOS sent a memory warning; \(henge_available_memory() >> 20) MB left before Henge's limit")
                HengeLog.logFootprint("memory-warning")
                MemoryRelief.pressure(1)
            }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if enabled { InstantResume.rest() }
                update()
                HengeLog.log("keepalive", "background: \((playing ? "silent audio active" : needed ? "could not stay awake" : "nothing to keep"))")
            }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                HengeLog.log("keepalive", "back in the foreground")
                update()
            }
        }

        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler {
            let data = source.data
            let level = data.contains(.critical) ? 2 : data.contains(.warning) ? 1 : 0
            MainActor.assumeIsolated {
                HengeLog.log("memory", "system memory pressure: \(["normal", "warning", "critical"][level]); \(henge_available_memory() >> 20) MB left before the limit")
                HengeLog.logFootprint("pressure")
                MemoryRelief.pressure(level)
            }
        }
        source.resume()
        pressureSource = source
        update()
    }

    private static func update() {
        if needed {
            if !playing { play() }
        } else if playing {
            stop()
        }
    }

    private static func play() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            if engine == nil {
                let newEngine = AVAudioEngine()
                let newPlayer = AVAudioPlayerNode()
                newEngine.attach(newPlayer)
                let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
                newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: format)
                engine = newEngine
                player = newPlayer
            }
            guard let engine, let player else { return }
            if !engine.isRunning { try engine.start() }
            let format = player.outputFormat(forBus: 0)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
            buffer.frameLength = buffer.frameCapacity
            player.stop()
            player.scheduleBuffer(buffer, at: nil, options: [.loops])
            player.play()
            if !playing { HengeLog.log("keepalive", "on: silent audio keeps Henge eligible in the background") }
            playing = true
        } catch {
            playing = false
            HengeLog.log("keepalive", "audio keep-alive unavailable: \(error.localizedDescription)")
        }
    }

    private static func stop() {
        player?.stop()
        engine?.stop()
        playing = false
        HengeLog.log("keepalive", "off: nothing left to keep")
    }

    private static func teardown() {
        player?.stop()
        engine?.stop()
        engine = nil
        player = nil
        playing = false
    }
}

/// Requests reclaimable Guest pages under system pressure. The balloon is
/// always present but starts with a zero target from EngineTuning, so no memory
/// is returned until iOS signals pressure. Recovery is deliberately slower than
/// reclamation to avoid oscillating while the system is still constrained.
@MainActor
enum MemoryRelief {
    private static var targetMB = 0
    private static var lastPressure = Date.distantPast
    private static var lastRelease = Date.distantPast
    private static var level = 0

    private static var capMB: Int {
        // Keep at least half of physical memory available to iOS and cap the
        // request so a balloon cannot make the Guest unusable.
        min(Int(ProcessInfo.processInfo.physicalMemory >> 21), 2048)
    }

    static func pressure(_ newLevel: Int) {
        level = newLevel
        guard newLevel > 0, henge_vm_state() == 1 else { return }
        lastPressure = Date()
        let held = henge_vm_balloon(-1)
        guard held >= 0 else {
            HengeLog.log("memory", "pressure observed but this Mac has no active balloon")
            return
        }
        let step = newLevel == 2 ? 1024 : 512
        let wanted = min(max(targetMB, Int(held)) + step, capMB)
        guard wanted > targetMB else { return }
        targetMB = wanted
        let actual = henge_vm_balloon(wanted)
        HengeLog.log("memory", "pressure \(newLevel): asked the Mac for up to \(wanted) MB back, accepted \(actual) MB")
    }

    static func tick() {
        guard targetMB > 0 else { return }
        guard henge_vm_state() == 1 else {
            if henge_vm_state() == 2 || henge_vm_state() == 0 { targetMB = 0 }
            return
        }
        let now = Date()
        guard level == 0,
              now.timeIntervalSince(lastPressure) > 120,
              now.timeIntervalSince(lastRelease) > 60 else { return }
        lastRelease = now
        targetMB = max(targetMB - 256, 0)
        let actual = henge_vm_balloon(targetMB)
        HengeLog.log("memory", "pressure eased: target is \(targetMB) MB, balloon reports \(actual) MB")
    }
}
