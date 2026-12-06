import Foundation

/// 学业成绩全量数据（一次请求「入学以来」拿到所有学期）。
struct AcademicGrades: Codable, Equatable {
    let terms: [GradeTerm]
    /// 整张页面最后出现的全局统计「合计」行（若每学期独立带统计表，则也会落在对应 term.summary 中）
    let overallSummary: GradeSummary?
    let updatedAt: Date

    var allCourses: [GradeCourse] {
        terms.flatMap(\.courses)
    }

    /// 优先用教务系统给出的「合计」行；没有时才退回到最后一个带 summary 的学期
    var primarySummary: GradeSummary? {
        overallSummary ?? terms.reversed().compactMap(\.summary).first
    }
}

struct GradeTerm: Codable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let courses: [GradeCourse]
    let summary: GradeSummary?
}

/// 单门课程成绩（对应教务系统 13 列明细表）
struct GradeCourse: Codable, Identifiable, Equatable, Hashable {
    var id: String { "\(termName)|\(index)|\(code)|\(name)|\(score)|\(nature)" }

    let index: Int
    let termName: String
    /// 方括号内的课程代码，如 "030207"
    let code: String
    /// 课程名称，如 "检测与转换技术"
    let name: String
    let credit: Double
    let hours: Double
    /// 两级维度，如 "专业课/必修课"
    let category: String
    /// 修读性质：初修 / 重修 / 补修
    let nature: String
    /// 考核方式：考试 / 考查
    let examType: String
    /// 取得方式：初修取得 等
    let acquireType: String
    /// 原始成绩字符串（数字如 "78.0" 或等级如 "良好"）
    let score: String
    /// 数值化成绩（用于排序与筛选；等级按标准映射）
    let scoreValue: Double?
    let earnedCredit: Double
    let gpa: Double
    let creditGpa: Double
    let note: String

    /// 一级类别（如 "专业课" / "公共课"）
    var majorCategory: String {
        category.split(separator: "/").first.map(String.init) ?? category
    }

    /// 是否及格：优先按文字/数值双重判断
    var isPassing: Bool {
        let trimmed = score.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("不及格") || trimmed.contains("不合格") || trimmed == "缺考" || trimmed == "缓考" {
            return false
        }
        if let v = scoreValue {
            return v >= 60.0
        }
        return earnedCredit > 0
    }

    /// 展示用成绩（去掉无意义的 .0，保留一位小数或原始等级）
    var displayScore: String {
        let trimmed = score.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Double(trimmed) else { return trimmed }
        if abs(v.rounded() - v) < 0.001 {
            return String(Int(v.rounded()))
        }
        return String(format: "%.1f", v)
    }
}

/// 统计表「合计」行（9 列，直接采用学校官方口径，不自行重算）
struct GradeSummary: Codable, Equatable {
    let totalCourses: Int
    let credits: Double
    let earnedCredits: Double
    let earnedGpa: Double
    let creditGpa: Double
    /// 获得平均学分绩点
    let gpa: Double
    /// 平均成绩
    let average: Double
    /// 加权平均成绩
    let weighted: Double
}
