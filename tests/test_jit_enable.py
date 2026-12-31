#!/usr/bin/env python3
"""Exercise Henge's real Swift enable path and queues with deterministic iOS stand-ins."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
JIT = ROOT / 'ios/Henge/JIT'
setup = (JIT / 'JITSetup.swift').read_text()
helper = (JIT / 'JITBuiltIn.swift').read_text()

swift = r'''
import Foundation

enum HengeLog { static func log(_ category: String, _ message: String) {} }
enum JITBootstrap {
    static var scriptBase64: String? = "fixture"
    static var helperMayBeAttached = false, debuggerUsable = false, ready = false
    static var lastFailure: String?
    static func prewarm() { ready = lastFailure == nil }
}
enum HengeBuiltInJIT {
    static var calls = 0
    static var start: (() -> Void)?
    static var reply: ((Result<HengeJITRequest.Response, Error>) -> Void)?
    static func send(_ request: HengeJITRequest, started: @escaping () -> Void,
                     completion: @escaping (Result<HengeJITRequest.Response, Error>) -> Void) {
        calls += 1
        start = started
        reply = completion
    }
    @MainActor fileprivate static func finished(_ request: HelperRequest) {}
}
@MainActor final class Coordinator {
    var busy = false, showSetup = false, attachGeneration = 0
    var status: String?, error: String?, txmPresent: Bool?, connectionProblem: String?, advice: String?
    func builtInPairing() -> Data? { Data([1]) }
    func log(_ message: String) {}
    func helperFailure(_ message: String) -> String { message }
    func retryIfAdvised(helperMessage: String, attempt: Int, retry: (Int) -> Void) -> Bool { false }
'''
swift += setup[setup.index('    func enableBuiltIn('):setup.index('    func resetDDI()')]
swift += setup[setup.index('    private static func waitForDebugger('):setup.index('/// LocalDevVPN, which')]
swift += helper[helper.index('@objc private protocol NSExtensionShim'):helper.index('/// LiveContainer,')]
swift += helper[helper.index('/// One request to the helper'):].replace('withTimeInterval: 20,', 'withTimeInterval: 0.04,')
swift += r'''
private final class SilentExtension: NSObject, NSExtensionShim {
    var started: ((NSUUID?) -> Void)?
    func beginExtensionRequest(withInputItems items: [Any], completion: @escaping (NSUUID?) -> Void) { started = completion }
    func pid(forRequestIdentifier identifier: NSUUID) -> Int32 { 123 }
    func setRequestCompletionBlock(_ block: @escaping (NSUUID?, [Any]?) -> Void) {}
    func setRequestCancellationBlock(_ block: @escaping (NSUUID?, NSError?) -> Void) {}
    func setRequestInterruptionBlock(_ block: @escaping (NSUUID?) -> Void) {}
}

// Deliver both events on the queues selected by the production code.
class NWParameters { static let tcp = NWParameters(); var includePeerToPeer = false }
enum Endpoint { case service; case hostPort(String, Port) }
struct Port { let rawValue: UInt16 }
enum State { case ready, failed, cancelled, waiting }
struct NWBrowserResult {
    struct Interface { let name = "lo0" }
    let interfaces = [Interface()]
    let endpoint = Endpoint.service
}
class NWBrowser {
    enum Descriptor { case bonjour(type: String, domain: String?) }
    init(for descriptor: Descriptor, using parameters: NWParameters) {}
    var browseResultsChangedHandler: (([NWBrowserResult], Int) -> Void)?
    var stateUpdateHandler: ((State) -> Void)?
    func start(queue: DispatchQueue) { queue.async { self.browseResultsChangedHandler?([NWBrowserResult()], 0) } }
    func cancel() {}
}
class NWConnection {
    struct Path { let remoteEndpoint = Endpoint.hostPort("localhost", Port(rawValue: 54321)) }
    let currentPath: Path? = Path()
    var stateUpdateHandler: ((State) -> Void)?
    init(to endpoint: Endpoint, using parameters: NWParameters) {}
    func start(queue: DispatchQueue) { queue.async { self.stateUpdateHandler?(.ready) } }
    func cancel() {}
}
'''
swift += setup[setup.index('enum RemotePairingPortDiscovery {'):]
swift += r'''
@main struct Tests {
    @MainActor static func main() throws {
        func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        var port: UInt16?
        RemotePairingPortDiscovery.resolve(timeout: 0.2) { port = $0 }
        spin(0.35)
        precondition(port == 54321, "discovery blocked its own callbacks")
        print("PASS discovery delivers the advertised port")

        let ext = SilentExtension()
        var failures = [Int]()
        let request = HelperRequest(extension: ext, operation: "enable") { result in
            if case .failure(let error) = result { failures.append((error as NSError).code) }
        }
        request.begin(data: Data(), identifier: "fixture") { fatalError("late start") }
        spin(0.1)
        ext.started?(NSUUID())
        spin(0.05)
        precondition(failures == [9])
        print("PASS missing extension callback times out once and late start is ignored")

        let jit = Coordinator()
        jit.enableBuiltIn()
        jit.enableBuiltIn()
        spin(0.05)
        precondition(jit.busy && HengeBuiltInJIT.calls == 1)
        let success = HengeJITRequest.Response(success: true, message: "done", txmPresent: true)
        HengeBuiltInJIT.reply?(.success(success))
        precondition(!jit.busy && jit.error != nil && jit.attachGeneration == 0)
        HengeBuiltInJIT.start?()
        precondition(jit.status == nil)
        print("PASS duplicate tap and completion without usable JIT")

        JITBootstrap.debuggerUsable = true
        JITBootstrap.lastFailure = "unable to reserve memory"
        jit.enableBuiltIn()
        spin(0.65)
        precondition(!jit.busy && jit.error == JITBootstrap.lastFailure && jit.attachGeneration == 0)
        print("PASS failed prewarm keeps installation blocked and reports the error")

        JITBootstrap.lastFailure = nil
        jit.enableBuiltIn()
        spin(0.65)
        HengeBuiltInJIT.start?()
        HengeBuiltInJIT.reply?(.success(success))
        precondition(!jit.busy && jit.error == nil && jit.attachGeneration == 1 && JITBootstrap.ready)
        print("PASS actual readiness observed without waiting for start notification")

        precondition(JITInstallation.problem(debugAllowed: false, helperIdentifier: "id")?.contains("get-task-allow") == true)
        precondition(JITInstallation.problem(debugAllowed: nil, helperIdentifier: "id") == nil)
        precondition(JITInstallation.problem(debugAllowed: true, helperIdentifier: nil) != nil)
        let plugins = URL(fileURLWithPath: CommandLine.arguments[1])
        let extURL = plugins.appendingPathComponent("Renamed.appex")
        try FileManager.default.createDirectory(at: extURL, withIntermediateDirectories: true)
        var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: URL(fileURLWithPath: "ios/HengeJITHelper/Info.plist")), format: nil) as! [String: Any]
        info["CFBundleIdentifier"] = "test.resigned.helper"
        info["CFBundleExecutable"] = "HengeJITHelper"
        try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: extURL.appendingPathComponent("Info.plist"))
        try Data([1]).write(to: extURL.appendingPathComponent("HengeJITHelper"))
        precondition(JITInstallation.helperIdentifier(in: plugins) == "test.resigned.helper")
        try FileManager.default.removeItem(at: extURL)
        precondition(JITInstallation.helperIdentifier(in: plugins) == nil)
        print("PASS missing and unknown entitlements, renamed and removed helper")
    }
}
'''
with tempfile.TemporaryDirectory() as directory:
    path = Path(directory)
    source = path / 'Enable.swift'
    source.write_text(swift)
    binary = path / 'test'
    subprocess.run(['xcrun', '--sdk', 'macosx', 'swiftc', '-swift-version', '5', source,
                    JIT / 'JITInstallation.swift', ROOT / 'ios/HengeJITHelper/HengeJITMessages.swift',
                    '-o', binary], cwd=ROOT, check=True)
    subprocess.run([binary, path / 'PlugIns'], cwd=ROOT, check=True, timeout=15)
