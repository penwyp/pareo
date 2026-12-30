import AppKit

let files = FileManager.default
let bundleID = "local.penwyp.Pareo"
let source = URL(fileURLWithPath: "dist/Pareo.app").standardizedFileURL

struct InstallError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func install(to destination: URL) throws {
    guard Bundle(url: source)?.bundleIdentifier == bundleID,
          destination.resolvingSymlinksInPath() != source.resolvingSymlinksInPath() else {
        throw InstallError(message: "请检查 Pareo.app 打包产物和安装路径。")
    }
    let replacing = files.fileExists(atPath: destination.path)
    if replacing {
        let values = try destination.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard values.isSymbolicLink == false, Bundle(url: destination)?.bundleIdentifier == bundleID else {
            throw InstallError(message: "目标不是 Pareo 应用或为符号链接，已停止替换 \(destination.path)")
        }
    }

    // 在目标卷暂存，确保复制失败时旧版仍可用。
    let stage = destination.deletingLastPathComponent().appendingPathComponent(".pareo-\(UUID())")
    try files.createDirectory(at: stage, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: stage) }
    let app = stage.appendingPathComponent("Pareo.app")
    try files.copyItem(at: source, to: app)

    let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    for process in running { process.terminate() }
    let deadline = Date().addingTimeInterval(15)
    while running.contains(where: { !$0.isTerminated }) {
        guard Date() < deadline else {
            throw InstallError(message: "Pareo 尚未退出，请用 ⌘Q 退出后重试。")
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }

    let flags = UInt32(replacing ? RENAME_SWAP : RENAME_EXCL)
    guard renamex_np(app.path, destination.path, flags) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

do {
    guard CommandLine.arguments.count == 2 else {
        throw InstallError(message: "请用 make release 安装 Pareo。")
    }
    try install(to: URL(fileURLWithPath: CommandLine.arguments[1]))
} catch {
    FileHandle.standardError.write(Data("安装失败：\(error.localizedDescription)\n".utf8))
    exit(1)
}
