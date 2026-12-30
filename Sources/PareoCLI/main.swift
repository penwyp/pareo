import Foundation
import PareoCore
#if os(macOS)
import Darwin
import ImageIO
import MermaidLayout
import MermaidRender
#else
import Glibc
#endif

func width() -> Int {
    var size = winsize()
    if ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &size) == 0, size.ws_col >= 20 { return Int(size.ws_col) }
    if let value = ProcessInfo.processInfo.environment["COLUMNS"],
       let columns = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)),
       (20...1000).contains(columns) { return columns }
    return 100
}

func hasWideLine(_ output: String, columns: Int) -> Bool {
    var wide = false
    output.enumerateLines { line, stop in
        guard line.utf8.count > columns || line.utf8.contains(9) else { return }
        let text = line.utf8.contains(27)
            ? line.replacingOccurrences(of: "\u{1B}\\[[0-9;]+m", with: "", options: .regularExpression) : line
        if TerminalRenderer.columns(text) > columns { wide = true; stop = true }
    }
    return wide
}

/// Spawn less in the calling terminal's process group. Foundation.Process can
/// put its input-pipe child in a separate group where opening /dev/tty suspends
/// it (e.g. a reader launched from a PTY). The unlinked private spool avoids
/// leaving a copy of the document on disk after either normal exit or a signal.
func page(_ output: String, columns: Int, wide: Bool) throws {
    var template=Array(URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("pareo.XXXXXX").path.utf8CString)
    let fd=template.withUnsafeMutableBufferPointer {mkstemp($0.baseAddress!)}
    guard fd>=0 else {throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)}
    _=template.withUnsafeBufferPointer {unlink($0.baseAddress!)}
    let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    defer{try? file.close()}
    try file.write(contentsOf:Data(output.utf8))
    try file.seek(toOffset:0)
    #if os(macOS)
    var actions:posix_spawn_file_actions_t?=nil
    #else
    var actions=posix_spawn_file_actions_t()
    #endif
    var code=posix_spawn_file_actions_init(&actions)
    guard code==0 else{throw POSIXError(POSIXErrorCode(rawValue:code) ?? .EIO)}
    defer{posix_spawn_file_actions_destroy(&actions)}
    code=posix_spawn_file_actions_adddup2(&actions,fd,STDIN_FILENO)
    guard code==0 else{throw POSIXError(POSIXErrorCode(rawValue:code) ?? .EIO)}
    if fd != STDIN_FILENO {posix_spawn_file_actions_addclose(&actions,fd)}
    let prompt = "\(columns) 列  " + (wide ? "← → 横移  " : "") + "q 退出"
    let escaped = prompt.reduce(into: "") { result, char in
        if "%.:\\?".contains(char) { result.append("\\") }
        result.append(char)
    }
    let argumentStrings = ["/usr/bin/less", "-R", "-S", "-F", "-X", "-P" + escaped]
    var args:[UnsafeMutablePointer<CChar>?]=argumentStrings.map{str in str.withCString{strdup($0)}}+[nil]
    var env:[UnsafeMutablePointer<CChar>?]=ProcessInfo.processInfo.environment.map{pair in "\(pair.key)=\(pair.value)".withCString{strdup($0)}}+[nil]
    defer{args.forEach{free($0)};env.forEach{free($0)}}
    var pid:pid_t=0
    code=posix_spawn(&pid,"/usr/bin/less",&actions,nil,&args,&env)
    guard code==0 else{throw POSIXError(POSIXErrorCode(rawValue:code) ?? .EIO)}
    var status:Int32=0
    var result:pid_t
    repeat{result=waitpid(pid,&status,0)}while result<0 && errno==EINTR
    if result<0 {throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)}
    let signal = status & 0x7f
    let exitCode = signal == 0 ? (status >> 8) & 0xff : 128 + signal
    if exitCode != 0 { throw TerminalOptions.ArgumentError.invalid("pager closed with status \(exitCode)") }
}
func run() throws {
    let options = try TerminalOptions.parse(Array(CommandLine.arguments.dropFirst()))
    if options.help { print(TerminalOptions.usage); return }
    if options.version { print("Pareo 0.3.0"); return }
    let input = options.path ?? "-"
    if options.app {
        #if os(macOS)
        guard input != "-" else { throw TerminalOptions.ArgumentError.invalid("--app requires a file") }
        let url = URL(fileURLWithPath: input)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        let sibling = URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent().appendingPathComponent("Pareo.app")
        process.arguments = ["-a", FileManager.default.fileExists(atPath:sibling.path) ? sibling.path : "Pareo", url.path]
        try process.run(); process.waitUntilExit()
        if process.terminationStatus != 0 { exit(process.terminationStatus) }
        return
        #else
        throw TerminalOptions.ArgumentError.invalid("--app is available on macOS")
        #endif
    }
    if options.path == nil && isatty(STDIN_FILENO) == 1 { print(TerminalOptions.usage); return }
    let started = ProcessInfo.processInfo.systemUptime
    let document: ReadingDocument
    if input == "-" {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        document = Reader.parse(try Reader.decode(data), kind: options.force ?? .markdown, byteCount: data.count)
    } else { document = try Reader.read(URL(fileURLWithPath: input), force: options.force) }
    let parsed = ProcessInfo.processInfo.systemUptime
    let tty = isatty(STDOUT_FILENO) == 1
    let noColorEnv = !(ProcessInfo.processInfo.environment["NO_COLOR"]?.isEmpty ?? true)
    let color = tty && !options.noColor && !noColorEnv
    let columns=options.width ?? width()
    var nativeGraphics:((String)->String?)? = nil
    #if os(macOS)
    if options.graphics && color && TerminalCapabilities.supportsKittyGraphics(.current()) {
        let limit = min(columns, width())
        var terminal = winsize()
        _ = ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &terminal)
        let cellWidth = terminal.ws_xpixel > 0 && terminal.ws_col > 0
            ? Double(terminal.ws_xpixel) / Double(terminal.ws_col) : 8
        nativeGraphics = { source in
            let review=Diagrams.review(source)
            guard !review.structuralLoss else{return nil}
            let plan=Diagrams.layout(source,width:Double(limit*8),measure:MermaidRenderer.textMeasurer)
            guard let png=MermaidRenderer.pngData(source:plan.source,theme:DiagramTheme(prefersDark:options.theme != .light)),
                  png.count<=16*1024*1024 else{return nil}
            var output = KittyGraphics.encode(pngData: png)
            // A layout hint cannot constrain a wide authored image. Set Kitty's
            // display columns on the first chunk only, preserving aspect ratio.
            if let image = CGImageSourceCreateWithData(png as CFData, nil),
               let info = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
               let pixels = info[kCGImagePropertyPixelWidth] as? Int,
               Double(pixels) > Double(limit) * cellWidth, let end = output.firstIndex(of: ";") {
                output.insert(contentsOf: ",c=\(limit)", at: end)
            }
            return output
        }
    }
    #endif
    if options.graphics && nativeGraphics == nil {
        FileHandle.standardError.write(Data("pareo: native graphics unavailable; using text/source.\n".utf8))
    }
    let output = TerminalRenderer.render(document, width: columns, color: color, theme: options.theme, diagramRenderer:nativeGraphics)
    if options.metrics {
        let finished = ProcessInfo.processInfo.systemUptime
        let record: [String:Any] = ["bytes":document.byteCount,"blocks":document.blocks.count,
            "diagrams":document.diagramCount,"readParseMs":(parsed-started)*1000,"renderMs":(finished-parsed)*1000]
        if let data = try? JSONSerialization.data(withJSONObject:record,options:[.sortedKeys]) {
            FileHandle.standardError.write(data + Data([10]))
        }
    }
    if tty && !options.printOnly && nativeGraphics == nil && FileManager.default.isExecutableFile(atPath: "/usr/bin/less") {
        let viewport = options.width == nil ? columns : width()
        try page(output, columns: columns, wide: hasWideLine(output, columns: viewport))
    } else { print(output) }
}
do { try run() } catch {
    FileHandle.standardError.write(Data(("pareo: " + TerminalRenderer.safe(error.localizedDescription) + "\n").utf8))
    exit(2)
}
