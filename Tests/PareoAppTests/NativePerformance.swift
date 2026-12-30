#if os(macOS)
import Testing
import Foundation
import AppKit
import SwiftUI
import PDFKit
@testable import PareoApp
import PareoCore

/// Opt-in release benchmark. A real hosting view is sampled offscreen, not a
/// display-link or compositor measurement. No user documents/caches are used.
@MainActor @Suite(.serialized)
struct NativePerformance {
    struct Sample: Codable {
        var metric: String
        var inputBytes: Int
        var milliseconds: [Double]
        var p50: Double { percentile(0.5) }
        var p95: Double { percentile(0.95) }
        var maximum: Double { milliseconds.max() ?? 0 }
        private func percentile(_ q: Double) -> Double {
            let ordered=milliseconds.sorted()
            guard !ordered.isEmpty else { return 0 }
            return ordered[max(0,Int(ceil(Double(ordered.count)*q))-1)]
        }
    }
    struct Summary: Codable {
        let metric: String
        let inputBytes: Int
        let samples: [Double]
        let p50: Double
        let p95: Double
        let maximum: Double
        init(_ row: Sample) {
            metric=row.metric;inputBytes=row.inputBytes;samples=row.milliseconds
            p50=row.p50;p95=row.p95;maximum=row.maximum
        }
    }
    struct Report: Codable {
        let os: String
        let processors: Int
        let physicalMemory: UInt64
        let rendering: String
        let samples: [Summary]
    }
    private func ms(_ start: ContinuousClock.Instant) -> Double {
        let parts=start.duration(to:.now).components
        return Double(parts.seconds)*1000 + Double(parts.attoseconds)/1e15
    }
    private func open(_ model: ReaderModel,_ file: URL) async throws {
        model.open(file,remember:false)
        let deadline=ContinuousClock.now.advanced(by:.seconds(30))
        while model.busy && ContinuousClock.now < deadline {
            try await Task.sleep(for:.milliseconds(1))
        }
        try #require(!model.busy)
        try #require(model.error==nil)
        try #require(model.openURL==file)
        try #require(model.document?.blocks.isEmpty==false)
    }
    private func host(_ model: ReaderModel)->NSHostingView<some View> {
        let view=NSHostingView(rootView:ReaderWindow(model:model).frame(width:1120,height:820))
        view.frame=CGRect(x:0,y:0,width:1120,height:820)
        return view
    }
    private func sample<V: View>(_ view: NSHostingView<V>) throws {
        view.layoutSubtreeIfNeeded()
        let bitmap=try #require(view.bitmapImageRepForCachingDisplay(in:view.bounds))
        view.cacheDisplay(in:view.bounds,to:bitmap)
        try #require(bitmap.pixelsWide>=1120 && bitmap.pixelsHigh>=820)
    }
    @Test(.enabled(if:ProcessInfo.processInfo.environment["PAREO_PERF_DIR"] != nil))
    func releaseMeasurements() async throws {
        let output=URL(fileURLWithPath:try #require(ProcessInfo.processInfo.environment["PAREO_PERF_DIR"]),isDirectory:true)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("pareo-perf-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        _=NSApplication.shared
        var rows:[Sample]=[]
        let clock=ContinuousClock()
        let short="# Pareo 中文\n\nA **short** document with a [link](https://example.com).\n\n- first\n- second\n"
        let paragraph="中文与 ASCII 文本，阅读体验。 This is a paragraph of ordinary text with **bold** and `code`.\n\n"
        let limit=10*1024*1024
        let header="# Long document\n\n"
        let largeMD=header+String(repeating:paragraph,count:(limit-header.utf8.count)/paragraph.utf8.count)
        let plain=String(repeating:"x",count:limit)
        let fixtures=[("short.md", short,7),("large.md",largeMD,3),("large.txt",plain,3)]
        for (name,content,runs) in fixtures {
            let file=root.appendingPathComponent(name)
            try content.write(to:file,atomically:true,encoding:.utf8)
            let n=content.utf8.count
            var loaded:[Double]=[],layout:[Double]=[],together:[Double]=[]
            for _ in 0..<runs {
                let model=ReaderModel()
                let start=clock.now
                try await open(model,file)
                loaded.append(ms(start))
                let beginLayout=clock.now
                let view=host(model)
                try sample(view)
                layout.append(ms(beginLayout))
                together.append(ms(start))
            }
            rows.append(.init(metric:name+".model.open",inputBytes:n,milliseconds:loaded))
            rows.append(.init(metric:name+".offscreen.mount.layout.bitmap",inputBytes:n,milliseconds:layout))
            rows.append(.init(metric:name+".open.and.offscreen.sample",inputBytes:n,milliseconds:together))
        }

        let a=root.appendingPathComponent("short.md"), b=root.appendingPathComponent("other.md")
        let other="# Other\n\n另一个短文档\n\n"+paragraph
        try other.write(to:b,atomically:true,encoding:.utf8)
        let model=ReaderModel()
        try await open(model,a)
        let mounted=host(model)
        try sample(mounted)
        var switching:[Double]=[],switchSamples:[Double]=[]
        for i in 0..<7 {
            let start=clock.now
            try await open(model,i.isMultiple(of:2) ? b:a)
            switching.append(ms(start))
            // Allow mounted SwiftUI to observe model changes before measuring
            // a bitmap sample. This is explicitly not a display presentation.
            await Task.yield()
            try sample(mounted)
            switchSamples.append(ms(start))
        }
        rows.append(.init(metric:"short.warm.switch.model",inputBytes:max(short.utf8.count,other.utf8.count),milliseconds:switching))
        rows.append(.init(metric:"short.warm.switch.offscreen.sample",inputBytes:max(short.utf8.count,other.utf8.count),milliseconds:switchSamples))

        let source="flowchart TD\nA[Start 中文] --> B[Work]\nB --> C[End]"
        var cold:[Double]=[],memory:[Double]=[],disk:[Double]=[],all:[Double]=[]
        for i in 0..<7 {
            let dir=root.appendingPathComponent("cache-\(i)",isDirectory:true)
            let cache=DiagramCache(directory:dir)
            let coldStart=clock.now
            let value=await cache.render(source,dark:false)
            let bytes=try #require(value.data)
            try #require(PDFDocument(data:bytes)?.pageCount==1)
            cold.append(ms(coldStart))
            let memStart=clock.now
            let cached=await cache.render(source,dark:false)
            try #require(cached.data==bytes)
            memory.append(ms(memStart))
            let diskStart=clock.now
            let reopened=await DiagramCache(directory:dir).render(source,dark:false)
            try #require(reopened.data==bytes)
            disk.append(ms(diskStart))
            await cache.clear()
        }
        for _ in 0..<7 {
            let cache=DiagramCache()
            let start=clock.now
            for i in 0..<24 {
                let result=await cache.render("flowchart TD\nA[Start \(i)] --> B[Work]\nB --> C[End]",dark:false)
                let pdf=try #require(result.data)
                try #require(PDFDocument(data:pdf)?.pageCount==1)
            }
            all.append(ms(start))
        }
        rows.append(.init(metric:"diagram.cold.pdf",inputBytes:source.utf8.count,milliseconds:cold))
        rows.append(.init(metric:"diagram.hot.memory",inputBytes:source.utf8.count,milliseconds:memory))
        rows.append(.init(metric:"diagram.hot.disk",inputBytes:source.utf8.count,milliseconds:disk))
        rows.append(.init(metric:"diagrams.24.complete.pdf",inputBytes:0,milliseconds:all))
        let env=ProcessInfo.processInfo
        let report=Report(os:env.operatingSystemVersionString,processors:env.activeProcessorCount,physicalMemory:env.physicalMemory,
                          rendering:"release NSHostingView offscreen bitmap; not OS-process cold launch, actual screen presentation or frame timing",
                          samples:rows.map(Summary.init))
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        try encoder.encode(report).write(to:output.appendingPathComponent("report.json"),options:.atomic)
        for row in rows {
            print("PAREO_PERF \(row.metric) n=\(row.milliseconds.count) bytes=\(row.inputBytes) P50=\(row.p50) P95=\(row.p95) max=\(row.maximum)")
        }
    }
}
#endif
