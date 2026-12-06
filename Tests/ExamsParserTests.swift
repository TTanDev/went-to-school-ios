import Foundation

// 独立单测：覆盖考试安排解析的全部陷阱（GBK 解码、0 字节报错、无记录区分、
// 地点三段去重、时间正则解析与失败保底、座位号 ** 置 nil、按日期升序排序）
@main
struct ExamsParserTestRunner {
    static func main() {
        do {
            try testFullHTMLWithGBKEncoding()
            try testZeroBytesThrowsEmptyResponse()
            try testNoRecordsReturnsEmptyEntries()
            try testInvalidSession()
            print("✅ All JwxtExamsParser tests passed!")
        } catch {
            fputs("❌ Test failed: \(error)\n", stderr)
            exit(1)
        }
    }

    static func testFullHTMLWithGBKEncoding() throws {
        let html = """
        <html><body>
        <div>学年学期：2025-2026学年第一学期 考试轮次：期末考试 考试人：测试同学</div>
        <table>
          <tr>
            <th>课程</th><th>学分</th><th>考试时间</th><th>考试地点</th><th>座位号</th>
          </tr>
          <tr>
            <td>[060250]思想道德与法治</td>
            <td>3.0</td>
            <td>2026-01-15(19周 星期四)14:30-16:00</td>
            <td>主校区 马克思主义学院楼 马克思主义学院楼104</td>
            <td>**</td>
          </tr>
          <tr>
            <td>[030207]检测与转换技术</td>
            <td>3.5</td>
            <td>2026-01-13(19周 星期二)10:30-12:00</td>
            <td>主校区 实训楼 实训楼208</td>
            <td>12</td>
          </tr>
          <tr>
            <td>[010001]体育</td>
            <td>1.0</td>
            <td>第18周随堂考查</td>
            <td>主校区 操场</td>
            <td>**</td>
          </tr>
        </table>
        </body></html>
        """

        let gbk = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        guard let gbkData = html.data(using: gbk) else {
            throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "GBK encode failed"])
        }

        let round = try JwxtExamsParser.parse(
            data: gbkData,
            xnxq: "20250",
            kslc: "2",
            roundName: "2025-2026学年第一学期期末考试"
        )
        precondition(round.entries.count == 3, "Expected 3 entries, got \(round.entries.count)")
        precondition(!round.rawHTML.isEmpty)

        let term = ExamTerm(xnxq: "20250", termName: "2025-2026学年第一学期", rounds: [round])
        let sorted = term.allEntriesSorted
        // 2026-01-13 排第一，2026-01-15 排第二，时间异常的体育排末尾且不丢行
        precondition(sorted[0].courseCode == "030207" && sorted[0].courseName == "检测与转换技术")
        precondition(sorted[0].week == 19 && sorted[0].weekday == 2)
        precondition(sorted[0].startTime == "10:30" && sorted[0].endTime == "12:00")
        precondition(sorted[0].formattedLocation == "主校区·实训楼·208")
        precondition(sorted[0].seat == "12")

        precondition(sorted[1].courseCode == "060250" && sorted[1].courseName == "思想道德与法治")
        precondition(sorted[1].formattedLocation == "主校区·马克思主义学院楼·104")
        precondition(sorted[1].seat == nil)

        precondition(sorted[2].courseCode == "010001" && sorted[2].timeParseFailed)
        precondition(sorted[2].rawTime == "第18周随堂考查")
    }

    static func testZeroBytesThrowsEmptyResponse() throws {
        do {
            _ = try JwxtExamsParser.parse(data: Data(), xnxq: "20250", kslc: "", roundName: "")
            preconditionFailure("Should throw emptyResponse")
        } catch JwxtExamsParser.ParseError.emptyResponse {
            // expected
        }
    }

    static func testNoRecordsReturnsEmptyEntries() throws {
        let html = "<html><body>没有检索到记录!</body></html>"
        let round = try JwxtExamsParser.parse(html: html, xnxq: "20250", kslc: "2", roundName: "期末")
        precondition(round.entries.isEmpty)
    }

    static func testInvalidSession() throws {
        do {
            _ = try JwxtExamsParser.parse(html: "错误:无效访问请求", xnxq: "20250", kslc: "2", roundName: "期末")
            preconditionFailure("Should throw invalidSession")
        } catch JwxtExamsParser.ParseError.invalidSession {
            // expected
        }
    }
}
