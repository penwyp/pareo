import Foundation
import PareoCore
#if os(macOS)
import Darwin
import MermaidLayout
import MermaidRender
#else
import Glibc
#endif

func width() -> Int {
    var size = winsize()
    if ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &size) == 0, size.ws_col >= 20 { return Int(size.ws_col) }
    return 100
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
    let columns=options.width ?? width()
    var nativeGraphics:((String)->String?)? = nil
    #if os(macOS)
    if options.graphics && tty && !options.noColor && ProcessInfo.processInfo.environment["NO_COLOR"] == nil &&
       TerminalCapabilities.supportsKittyGraphics(.current()) {
        nativeGraphics = { source in
            let review=Diagrams.review(source)
            guard !review.structuralLoss else{return nil}
            let plan=Diagrams.layout(source,width:Double(columns*8),measure:MermaidRenderer.textMeasurer)
            guard let png=MermaidRenderer.pngData(source:plan.source,theme:DiagramTheme(prefersDark:options.theme != .light)),
                  png.count<=16*1024*1024 else{return nil}
            return KittyGraphics.encode(pngData:png) + "\n" + TerminalRenderer.safe(review.messages.joined(separator:"\n"))
        }
    }
    #endif
    if options.graphics && nativeGraphics == nil {
        FileHandle.standardError.write(Data("pareo: native graphics unavailable; using text/source.\n".utf8))
    }
    let output = TerminalRenderer.render(document, width: columns, color: tty && !options.noColor && ProcessInfo.processInfo.environment["NO_COLOR"] == nil, theme: options.theme, diagramRenderer:nativeGraphics)
    if options.metrics {
        let finished = ProcessInfo.processInfo.systemUptime
        let record: [String:Any] = ["bytes":document.byteCount,"blocks":document.blocks.count,
            "diagrams":document.diagramCount,"readParseMs":(parsed-started)*1000,"renderMs":(finished-parsed)*1000]
        if let data = try? JSONSerialization.data(withJSONObject:record,options:[.sortedKeys]) {
            FileHandle.standardError.write(data + Data([10]))
        }
    }
    if tty && !options.printOnly && nativeGraphics == nil && FileManager.default.isExecutableFile(atPath: "/usr/bin/less") {
        let pipe = Pipe()
        let pager = Process()
        pager.executableURL = URL(fileURLWithPath: "/usr/bin/less")
        pager.arguments = ["-R", "-S", "-F", "-X"]
        pager.standardInput = pipe
        try pager.run()
        // Ignore SIGPIPE if the user exits before reading the whole stream.
        signal(SIGPIPE, SIG_IGN)
        try? pipe.fileHandleForWriting.write(contentsOf: Data(output.utf8))
        try? pipe.fileHandleForWriting.close()
        pager.waitUntilExit()
    } else { print(output) }
}
do { try run() } catch {
    FileHandle.standardError.write(Data(("pareo: " + error.localizedDescription + "\n").utf8))
    exit(2)
}
