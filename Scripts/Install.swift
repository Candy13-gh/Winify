// Run from the project root after packaging. Only manage this checkout's
// build and the copy at the fixed installation path.
import AppKit
import Darwin
import Security

let files = FileManager.default
let identifier = "io.github.candy13-gh.Winify"
let source = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("dist/Winify.app")
let destination = URL(fileURLWithPath: "/Applications/Winify.app")

struct InstallError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func validate(_ url: URL) throws {
    let metadata = try files.attributesOfItem(atPath: url.path)
    guard metadata[.type] as? FileAttributeType == .typeDirectory,
          let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
          info["CFBundleIdentifier"] as? String == identifier,
          info["CFBundleExecutable"] as? String == "Winify",
          files.isExecutableFile(atPath: url.appendingPathComponent("Contents/MacOS/Winify").path)
    else { throw InstallError("Refusing unexpected item at \(url.path)") }
}

// Permit the one-time migration from a build-specific ad-hoc signature.
// Once signed with a certificate, require updates to satisfy the installed
// version's designated requirement, even in a fresh checkout without config.
func checkIdentity(from old: URL, to new: URL) throws {
    var installed: SecStaticCode?
    var candidate: SecStaticCode?
    var info: CFDictionary?
    var requirement: SecRequirement?
    guard SecStaticCodeCreateWithPath(old as CFURL, [], &installed) == errSecSuccess, let installed,
          SecCodeCopySigningInformation(installed, [], &info) == errSecSuccess, let info,
          let flags = (info as NSDictionary)[kSecCodeInfoFlags] as? NSNumber else {
        throw InstallError("Cannot read the installed signature of \(old.lastPathComponent).")
    }
    if SecCodeSignatureFlags(rawValue: flags.uint32Value).contains(.adhoc) { return }
    guard SecCodeCopyDesignatedRequirement(installed, [], &requirement) == errSecSuccess, let requirement,
          SecStaticCodeCreateWithPath(new as CFURL, [], &candidate) == errSecSuccess, let candidate else {
        throw InstallError("Unable to inspect the signing requirements of \(old.lastPathComponent).")
    }
    let status = SecStaticCodeCheckValidity(candidate, [], requirement)
    if status == errSecCSReqFailed {
        throw InstallError("Signing identity changed for \(old.lastPathComponent). Restore the original signing identity before updating.")
    }
    guard status == errSecSuccess else {
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        throw InstallError("Could not verify \(new.lastPathComponent). \(detail)")
    }
}

func checkUpdate(from old: URL, to new: URL) throws {
    try checkIdentity(from: old, to: new)
    let plugin = "Contents/PlugIns/WinifyFinder.appex"
    try checkIdentity(from: old.appendingPathComponent(plugin), to: new.appendingPathComponent(plugin))
}

func run(_ command: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: command)
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw InstallError("\(command) failed") }
}

let finderExtension = destination.appendingPathComponent("Contents/PlugIns/WinifyFinder.appex")

func finderRegistered() throws -> Bool {
    let query = Process()
    query.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
    query.arguments = ["-m", "-A", "-D", "-v", "-i", identifier + ".Finder"]
    let pipe = Pipe()
    query.standardOutput = pipe
    try query.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    query.waitUntilExit()
    guard query.terminationStatus == 0 else { throw InstallError("Cannot check Winify Finder registration.") }
    return String(decoding: data, as: UTF8.self).split(separator: "\n").contains {
        $0.split(separator: "\t").last == Substring(finderExtension.path)
    }
}

func registerFinderIfNeeded() throws {
    // Launch Services may already have discovered the replacement. Registering
    // it again during discovery can leave Finder with two menu providers.
    for _ in 0..<6 {
        Thread.sleep(forTimeInterval: 0.2)
        if try finderRegistered() { return }
    }
    try run("/usr/bin/pluginkit", ["-a", finderExtension.path])
}

func running(_ url: URL) -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
        $0.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path && !$0.isTerminated
    }
}

func waitUntil(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(8)
    while !condition() {
        if Date() >= deadline { return false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    return true
}

func launch(_ url: URL) throws {
    try run("/usr/bin/open", ["-g", url.path])
    guard waitUntil({ running(url).contains { $0.isFinishedLaunching } }) else {
        throw InstallError("Could not confirm launch of \(url.path)")
    }
}

func install() throws {
    try validate(source)
    let replacing = files.fileExists(atPath: destination.path)
    if replacing { try validate(destination) }
    let stage = destination.deletingLastPathComponent()
        .appendingPathComponent(".Winify-\(UUID().uuidString)", isDirectory: true)
    try files.createDirectory(at: stage, withIntermediateDirectories: false,
                              attributes: [.posixPermissions: 0o700])
    var keepBackup = false
    defer {
        if !keepBackup { try? files.removeItem(at: stage) }
    }
    let candidate = stage.appendingPathComponent("Winify.app")
    try files.copyItem(at: source, to: candidate)
    try validate(candidate)
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
    if replacing { try checkUpdate(from: destination, to: candidate) }

    let detach = try replacing && finderRegistered()
    let installed = running(destination)
    let local = running(source)
    let previous = installed + local
    for app in previous where !app.terminate() {
        throw InstallError("Winify declined to quit. Installation cancelled.")
    }
    guard waitUntil({ previous.allSatisfy { $0.isTerminated } }) else {
        throw InstallError("Winify is still running. Installation cancelled.")
    }
    // Detach only this installation before the swap. Keep the user's election.
    if detach {
        do { try run("/usr/bin/pluginkit", ["-r", finderExtension.path]) }
        catch {
            if !previous.isEmpty { try? launch(installed.isEmpty ? source : destination) }
            throw error
        }
    }
    // Swap on the same volume, keeping the original until the new copy launches.
    let flags = UInt32(replacing ? RENAME_SWAP : RENAME_EXCL)
    if renamex_np(candidate.path, destination.path, flags) != 0 {
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        if detach { try? registerFinderIfNeeded() }
        if !previous.isEmpty { try? launch(installed.isEmpty ? source : destination) }
        throw error
    }
    do {
        try registerFinderIfNeeded()
        if !previous.isEmpty { try launch(destination) }
    } catch {
        if replacing && running(destination).isEmpty {
            if renamex_np(candidate.path, destination.path, UInt32(RENAME_SWAP)) == 0 {
                try? registerFinderIfNeeded()
                try? launch(destination)
            } else {
                keepBackup = true
            }
        } else if replacing {
            keepBackup = true
        } else if running(destination).isEmpty {
            try? launch(source)
        }
        if keepBackup { fputs("Previous Winify preserved at \(candidate.path)\n", stderr) }
        throw error
    }
    print("\(replacing ? "Updated" : "Installed") \(destination.path)")
    if !previous.isEmpty { print("Running \(destination.path)") }
}

do {
    let args = CommandLine.arguments
    if args.count == 4, args[1] == "--check-update" {
        try checkUpdate(from: URL(fileURLWithPath: args[2]), to: URL(fileURLWithPath: args[3]))
        print("Compatible signing identities.")
    } else if args.count == 1 {
        try install()
    } else {
        throw InstallError("Usage: Install.swift [--check-update old.app new.app]")
    }
} catch {
    fputs("Winify installation failed: \(error.localizedDescription)\n", stderr)
    exit(1)
}
