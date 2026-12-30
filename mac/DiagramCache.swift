import CoreGraphics
import CryptoKit
import Foundation

struct GraphRequest: Codable, Hashable {
  let src: String, theme: String, layout: String, width: Int
}
struct Graph: Decodable {
  struct Node: Decodable {
    let id: String, label: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
  }
  let data: Data
  let w: CGFloat, h: CGFloat, scale: CGFloat, offset: Double
  let kind: String, tag: String, overflow: Int, nodes: [Node], edges: [[String]]
}
final class Figure {
  let meta: Graph, pdf: CGPDFDocument
  init(_ data: Data) throws {
    meta = try JSONDecoder().decode(Graph.self, from: data)
    guard let provider = CGDataProvider(data: meta.data as CFData),
      let doc = CGPDFDocument(provider), doc.numberOfPages > 0
    else { throw Failure("无法读取图形") }
    pdf = doc
  }
}
struct Failure: LocalizedError {
  let message: String
  init(_ s: String) { message = s }
  var errorDescription: String? { message }
}

// 串行管道隔离 Mermaid 的全局状态，超过预算则回收独立进程。
private final class Renderer {
  let process = Process(), input = Pipe(), output = Pipe()
  init() throws {
    process.executableURL = Bundle.main.bundleURL.appendingPathComponent(
      "Contents/Helpers/PenReadRender")
    process.standardInput = input
    process.standardOutput = output
    try process.run()
  }
  deinit {
    try? input.fileHandleForWriting.close()
    if process.isRunning { process.terminate() }
  }
  func render(_ payload: Data) throws -> Data {
    let timeout = DispatchWorkItem { [weak process] in
      if let process, process.isRunning { process.terminate() }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
    defer { timeout.cancel() }
    try input.fileHandleForWriting.write(contentsOf: payload + Data([10]))
    var data = Data()
    while data.count < 64 * 1024 * 1024 {
      let chunk = output.fileHandleForReading.availableData
      guard !chunk.isEmpty else { throw Failure("渲染进程结束或超时") }
      data.append(chunk)
      if chunk.last == 10 { return data }
    }
    throw Failure("图形超过大小限制")
  }
}
actor DiagramCache {
  private let memory = NSCache<NSString, Figure>()
  private let folder: URL?
  private let version: String
  private var worker: Renderer?
  private var retire: Task<Void, Never>?
  private func releaseWorker() {
    worker = nil
    retire = nil
  }
  private func scheduleRetirement() {
    retire?.cancel()
    retire = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(45)) } catch { return }
      if !Task.isCancelled { await self?.releaseWorker() }
    }
  }
  private var written = 0
  private(set) var starts = 0
  init() {
    memory.totalCostLimit = 32 * 1024 * 1024
    let env = ProcessInfo.processInfo.environment
    let fm = FileManager.default
    let rev = Bundle.main.url(forResource: "engine", withExtension: "txt").flatMap {
      try? String(contentsOf: $0, encoding: .utf8)
    }
    version = (rev ?? UUID().uuidString) + ProcessInfo.processInfo.operatingSystemVersionString
    if env["PENREAD_CHECK_FILES"] != nil {
      folder = env["PENREAD_CHECK_CACHE"].map {
        URL(fileURLWithPath: $0).appendingPathComponent("diagrams")
      }
    } else {
      folder = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(
        "PenRead/diagrams")
    }
  }
  func clear() -> Bool {
    memory.removeAllObjects()
    guard let folder else { return true }
    do {
      let fm = FileManager.default
      for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      where ["prpdf", "prsvg"].contains(file.pathExtension) { try fm.removeItem(at: file) }
      return true
    } catch { return false }
  }
  private func trim(_ folder: URL) {
    let fm = FileManager.default
    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
    guard
      let paths = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
    else { return }
    let files = paths.compactMap { path -> (URL, Date, Int)? in
      guard ["prpdf", "prsvg"].contains(path.pathExtension),
        let info = try? path.resourceValues(forKeys: keys), info.isRegularFile == true
      else { return nil }
      return (path, info.contentModificationDate ?? .distantPast, info.fileSize ?? 0)
    }.sorted { $0.1 > $1.1 }
    var bytes = 0
    for (path, date, size) in files {
      bytes += size
      if bytes > 64 * 1024 * 1024 || date.timeIntervalSinceNow < -7 * 86400 {
        try? fm.removeItem(at: path)
      }
    }
  }
  private var initialized = false
  func figure(_ request: GraphRequest) throws -> Figure {
    try Task.checkCancellation()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let payload = try encoder.encode(request)
    let key = SHA256.hash(data: Data(version.utf8) + payload).map { String(format: "%02x", $0) }
      .joined()
    if let hit = memory.object(forKey: key as NSString) { return hit }
    let file = folder?.appendingPathComponent(key + ".prpdf")
    if let folder, !initialized {
      initialized = true
      try? FileManager.default.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      trim(folder)
    }
    if let file, let data = try? Data(contentsOf: file), let hit = try? Figure(data) {
      memory.setObject(hit, forKey: key as NSString, cost: data.count)
      return hit
    }
    if worker?.process.isRunning != true {
      worker = try Renderer()
      starts += 1
    }
    defer { scheduleRetirement() }
    let data: Data
    do { data = try worker!.render(payload) } catch {
      worker = nil
      throw error
    }
    if data.count < 2048,
      let reason = try? JSONDecoder().decode([String: String].self, from: data)["error"]
    {
      throw Failure(reason)
    }
    let result = try Figure(data)
    memory.setObject(result, forKey: key as NSString, cost: data.count)
    if let file, let folder, data.count <= 4_194_304 {
      try? data.write(to: file, options: .atomic)
      written += data.count
      if written >= 4_194_304 {
        trim(folder)
        written = 0
      }
    }
    return result
  }
}
