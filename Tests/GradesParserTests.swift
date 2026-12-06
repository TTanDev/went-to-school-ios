import Foundation

// 独立单测：覆盖《学业成绩解析方法论》中的 4 个核心陷阱（GBK 解码、双形态成绩、统计表合计行、解析失败保底）
@main
struct GradesParserTestRunner {
    static func main() {
        do {
            try testFullHTMLWithGBKEncoding()
            try testEmptyRecord()
            try testInvalidSession()
            try testMalformedHTMLPreservesSnippet()
            print("✅ All JwxtGradesParser tests passed!")
        } catch {
            fputs("❌ Test failed: \(error)\n", stderr)
            exit(1)
        }
    }

    static func testFullHTMLWithGBKEncoding() throws {
        let html = """
        <html><body>
        <table>
          <tr><td colspan="13">学年学期：2025-2026学年第一学期</td></tr>
          <tr>
            <th>序号</th><th>课程/环节</th><th>学分</th><th>总学时</th><th>类别</th>
            <th>修读性质</th><th>考核方式</th><th>取得方式</th><th>成绩</th>
            <th>获得学分</th><th>绩点</th><th>学分绩点</th><th>备注</th>
          </tr>
          <tr>
            <td>1</td><td>[030207]检测与转换技术</td><td>3.0</td><td>48</td><td>专业课/必修课</td>
            <td>初修</td><td>考试</td><td>初修取得</td><td>78.0</td>
            <td>3.0</td><td>2.8</td><td>8.40</td><td>&nbsp;</td>
          </tr>
          <tr>
            <td>2</td><td>[010012]形势与政策</td><td>1.0</td><td>16</td><td>公共课/必修课</td>
            <td>初修</td><td>考查</td><td>初修取得</td><td>良好</td>
            <td>1.0</td><td>3.5</td><td>3.50</td><td></td>
          </tr>
          <tr>
            <td>3</td><td>[040099]高等数学</td><td>4.0</td><td>64</td><td>公共课/必修课</td>
            <td>初修</td><td>考试</td><td>初修取得</td><td>不及格</td>
            <td>0.0</td><td>0.0</td><td>0.00</td><td>需补考</td>
          </tr>
        </table>
        <table>
          <tr><td colspan="13">学年学期：2025-2026学年第二学期</td></tr>
          <tr>
            <td>1</td><td>[030511]嵌入式系统</td><td>3.5</td><td>56</td><td>专业课/限选课</td>
            <td>初修</td><td>考试</td><td>初修取得</td><td>92.5</td>
            <td>3.5</td><td>4.25</td><td>14.88</td><td></td>
          </tr>
        </table>
        <table>
          <tr>
            <th>修读课程环节数</th><th>学分</th><th>获得学分</th><th>获得绩点</th>
            <th>获得学分绩点</th><th>获得平均学分绩点</th><th>平均成绩</th><th>加权平均成绩</th>
          </tr>
          <tr><td>必修</td><td>20</td><td>40.0</td><td>40.0</td><td>60.0</td><td>120.0</td><td>3.00</td><td>83.00</td><td>81.00</td></tr>
          <tr><td>专业课必修课</td><td>12</td><td>25.0</td><td>25.0</td><td>38.0</td><td>75.0</td><td>3.00</td><td>84.00</td><td>82.00</td></tr>
          <tr><td>合计</td><td>29</td><td>59.55</td><td>59.55</td><td>91.0</td><td>174.93</td><td>2.94</td><td>82.72</td><td>80.50</td></tr>
        </table>
        </body></html>
        """

        // 用 GB18030 编码，验证解码回退策略
        let gbk = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        guard let gbkData = html.data(using: gbk) else {
            throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "GBK encode failed"])
        }
        let decoded = JwxtGradesParser.decodeHTML(gbkData)
        let grades = try JwxtGradesParser.parse(decoded)

        precondition(grades.terms.count == 2, "Expected 2 terms, got \(grades.terms.count)")
        precondition(grades.terms[0].name == "2025-2026学年第一学期")
        precondition(grades.terms[0].courses.count == 3)

        let c1 = grades.terms[0].courses[0]
        precondition(c1.code == "030207" && c1.name == "检测与转换技术")
        precondition(c1.score == "78.0" && c1.scoreValue == 78.0 && c1.isPassing)

        let c2 = grades.terms[0].courses[1]
        precondition(c2.score == "良好" && c2.scoreValue == 85.0 && c2.isPassing)

        let c3 = grades.terms[0].courses[2]
        precondition(c3.score == "不及格" && c3.scoreValue == 50.0 && !c3.isPassing)
        precondition(c3.note == "需补考")

        guard let summary = grades.primarySummary else {
            throw NSError(domain: "Test", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing summary"])
        }
        precondition(summary.totalCourses == 29)
        precondition(abs(summary.credits - 59.55) < 0.001)
        precondition(abs(summary.gpa - 2.94) < 0.001)
        precondition(abs(summary.weighted - 80.50) < 0.001)
    }

    static func testEmptyRecord() throws {
        do {
            _ = try JwxtGradesParser.parse("<html><body>没有检索到记录</body></html>")
            preconditionFailure("Should throw emptyRecord")
        } catch JwxtGradesParser.ParseError.emptyRecord {
            // expected
        }
    }

    static func testInvalidSession() throws {
        do {
            _ = try JwxtGradesParser.parse("<html><body>错误:无效访问请求</body></html>")
            preconditionFailure("Should throw invalidSession")
        } catch JwxtGradesParser.ParseError.invalidSession {
            // expected
        }
    }

    static func testMalformedHTMLPreservesSnippet() throws {
        do {
            _ = try JwxtGradesParser.parse("<html><body>unexpected structure</body></html>")
            preconditionFailure("Should throw parseFailed")
        } catch let JwxtGradesParser.ParseError.parseFailed(snippet) {
            precondition(snippet.contains("unexpected structure"))
        }
    }
}
