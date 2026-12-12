import XCTest
import MeetingCore
@testable import ChineseConversion
import MeetingKitTestSupport

final class OpenCCPostProcessorTests: XCTestCase {
    static let converter = try! OpenCCConverter()
    var c: OpenCCConverter { Self.converter }

    func test_O01_software() { XCTAssertEqual(c.convert("软件"), "軟體") }
    func test_O02_information() { XCTAssertEqual(c.convert("信息"), "資訊") }
    func test_O03_default() { XCTAssertEqual(c.convert("默认"), "預設") }
    func test_O04_network() { XCTAssertEqual(c.convert("网络"), "網路") }
    func test_O05_chip() { XCTAssertEqual(c.convert("芯片"), "晶片") }
    func test_O06_backend() { XCTAssertEqual(c.convert("后端"), "後端") }
    func test_O07_realOutputSentence() { XCTAssertEqual(c.convert("盖瑞太太知道什么是爬虫吗"), "蓋瑞太太知道什麼是爬蟲嗎") }
    func test_O08_programCode() { XCTAssertEqual(c.convert("程式码"), "程式碼") }

    func test_O09_batchTaiwanTerms() {
        let pairs = ["服务器": "伺服器", "内存": "記憶體", "鼠标": "滑鼠", "视频": "影片", "项目": "專案", "数据库": "資料庫",
                     "操作系统": "作業系統", "文件夹": "資料夾", "用户": "使用者", "设置": "設定", "登录": "登入", "支持": "支援",
                     "缓存": "快取", "优化": "最佳化", "兼容": "相容", "打印机": "印表機", "代码": "程式碼", "视频会议": "視訊會議",
                     "会议纪要": "會議紀要", "里面": "裡面", "头发": "頭髮", "干净": "乾淨", "发现": "發現"]
        XCTAssertEqual(pairs.count, 23)
        for (s, t) in pairs { XCTAssertEqual(c.convert(s), t, s) }
    }

    func test_O10_englishAndPunctuationUnchanged() {
        for s in ["Google Drive 和 RAG 的 pipeline。", "你好，world!"] { XCTAssertEqual(c.convert(s), s) }
    }

    func test_O11_realSentence() { XCTAssertEqual(c.convert("什么爬虫啊， RAG啊。"), "什麼爬蟲啊， RAG啊。") }

    func test_O12_realLongSentence() {
        XCTAssertEqual(c.convert("就是啊不是就把它放在网路上，放个google drive或什么就可以了，为什么还要再花钱？"),
                       "就是啊不是就把它放在網路上，放個google drive或什麼就可以了，為什麼還要再花錢？")
    }

    func test_O13_idempotentOnTraditional() {
        for s in ["軟體", "資訊", "預設", "網路", "晶片"] { XCTAssertEqual(c.convert(s), s) }
    }

    func test_O14_passthroughWhenDisabled() {
        let p = ChineseConverterFactory.make(enabled: false)
        XCTAssertEqual(p.identifier, "passthrough")
        XCTAssertEqual(p.convert("软件信息"), "软件信息")
    }

    func test_O15_segmentLevelConversion() {
        let words = [WordTiming(text: "软", startSeconds: 0, endSeconds: 0.2, globalSpeakerID: "G0"),
                     WordTiming(text: "件", startSeconds: 0.2, endSeconds: 0.4, globalSpeakerID: "G0")]
        let segs = TranscriptAssembler().assembleSegments(words: words, speakers: [SpeakerProfile(id: "G0")], converter: c)
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs[0].rawText, "软件")
        XCTAssertEqual(segs[0].text, "軟體")
        XCTAssertEqual(words.map { c.convert($0.text) }.joined(), "軟件") // 反例：逐 token 轉換會失去詞彙轉換
    }

    func test_O16_rawTextPreserved() {
        let words = [WordTiming(text: "网", startSeconds: 0, endSeconds: 0.2, globalSpeakerID: "G0"),
                     WordTiming(text: "络", startSeconds: 0.2, endSeconds: 0.4, globalSpeakerID: "G0")]
        let a = TranscriptAssembler()
        let first = a.assembleSegments(words: words, speakers: [], converter: c)
        let again = a.assembleSegments(words: words, speakers: [], converter: c)
        XCTAssertEqual(first[0].rawText, "网络"); XCTAssertEqual(first[0].text, "網路")
        XCTAssertEqual(again[0].rawText, "网络")
    }

    func test_O17_degradedFallbackIsDetectable() {
        let conv = ChineseConverterFactory.make(enabled: true, openCC: { nil })
        XCTAssertEqual(conv.identifier, "degraded-char-map")
        XCTAssertNil(try? OpenCCConverter(loader: { _ in throw OpenCCLoadError.missingResource("x") }))
        let stitch = StitchResult(words: [WordTiming(text: "软", startSeconds: 0, endSeconds: 1, globalSpeakerID: "G0")], speakers: [SpeakerProfile(id: "G0")], chunkReports: [], warnings: [])
        let doc = TranscriptAssembler().makeDocument(stitch: stitch, durationSeconds: 1, converter: conv, sttModelID: "m")
        XCTAssertEqual(doc.conversion, "degraded-char-map")
        XCTAssertTrue(doc.isConversionDegraded)
        XCTAssertEqual(conv.convert("软件"), "軟件")
    }

    func test_O18_edgeInputs() {
        XCTAssertEqual(c.convert(""), "")
        XCTAssertEqual(c.convert("   \n "), "   \n ")
        let long = String(repeating: "我们的软件在服务器上运行，", count: 8_334)
        let start = Date()
        let out = c.convert(long)
        XCTAssertFalse(out.isEmpty)
        XCTAssertGreaterThanOrEqual(long.count, 100_000)
        if Date().timeIntervalSince(start) > 2 { print("warning: O-18 long conversion took > 2 s") }
    }

    func test_O19_summaryFieldsConverted() {
        let s = MeetingSummary(title: "软件会议", overview: "讨论信息", keyPoints: ["网络"], decisions: ["默认"], actionItems: [ActionItem(task: "优化代码", owner: "张三", due: "下周")],
                               openQuestions: ["芯片"], modelID: "gemini-3.5-flash-lite", templateID: "default", generatedAt: Date(timeIntervalSince1970: 0))
        let t = s.converted(using: c)
        XCTAssertEqual(t.title, "軟體會議"); XCTAssertEqual(t.overview, "討論資訊"); XCTAssertEqual(t.keyPoints, ["網路"])
        XCTAssertEqual(t.decisions, ["預設"]); XCTAssertEqual(t.openQuestions, ["晶片"])
        XCTAssertEqual(t.actionItems[0], ActionItem(task: "最佳化程式碼", owner: "張三", due: "下週"))
        XCTAssertEqual(t.modelID, "gemini-3.5-flash-lite"); XCTAssertEqual(t.templateID, "default")
    }
}
