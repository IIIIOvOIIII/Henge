// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Inspect the installed extension, since re-signing can change its name and identifier.
enum JITInstallation {
    static func helperIdentifier(in plugins: URL?) -> String? {
        guard let plugins,
              let files = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)
        else { return nil }
        // The request contains pairing data. Never send it to an arbitrary extension.
        let matches = files.filter { $0.pathExtension == "appex" }.compactMap { url -> String? in
            guard let bundle = Bundle(url: url),
                  let ext = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  ext["NSExtensionPrincipalClass"] as? String == "HengeJITHelperHandler",
                  ext["NSExtensionPointIdentifier"] as? String == "com.apple.ar.viewer",
                  let executable = bundle.executableURL,
                  FileManager.default.fileExists(atPath: executable.path),
                  let id = bundle.bundleIdentifier, !id.isEmpty else { return nil }
            return id
        }
        return matches.count == 1 ? matches.first : nil
    }

    static func problem(debugAllowed: Bool?, helperIdentifier: String?) -> String? {
        if debugAllowed == false {
            return "This copy of Henge lacks get-task-allow. Re-sign with an Apple Development certificate and a development profile that allows debugging. Keep get-task-allow and the JIT helper extension enabled."
        }
        if helperIdentifier == nil {
            return "Henge's JIT helper is missing or incomplete. When re-signing, keep PlugIns/HengeJITHelper.appex and sign it along with Henge."
        }
        return nil
    }
}
