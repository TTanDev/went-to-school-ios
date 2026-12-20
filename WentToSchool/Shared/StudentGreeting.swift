import Foundation

/// 「我的」页个性化问候：
/// - 自动识别常见复姓（如欧阳、诸葛、司马等）与少数民族/带间隔号特殊姓名，避免截断失礼
/// - 按精准时段生成问候语（00:00–06:00 特别提示「祝你有个好梦」）
enum StudentGreeting {
    /// 常见复姓（含少数多字姓，按长度降序匹配）
    private static let compoundSurnames: [String] = [
        "爱新觉罗", "叶赫那拉", "赫舍里", "钮祜禄", "那拉氏",
        "欧阳", "太史", "端木", "上官", "司马", "东方", "独孤", "南宫", "万俟", "闻人",
        "夏侯", "诸葛", "尉迟", "公羊", "赫连", "澹台", "皇甫", "宗政", "濮阳", "公冶",
        "太叔", "申屠", "公孙", "慕容", "仲孙", "钟离", "长孙", "宇文", "司徒", "鲜于",
        "司空", "闾丘", "子车", "亓官", "司寇", "巫马", "公西", "颛孙", "壤驷", "公良",
        "漆雕", "乐正", "宰父", "谷梁", "拓跋", "夹谷", "轩辕", "令狐", "段干", "百里",
        "呼延", "东郭", "南门", "羊舌", "微生", "公户", "公玉", "公仪", "梁丘", "公仲",
        "公上", "公门", "公山", "公坚", "左丘", "公伯", "西门", "公祖", "第五", "公乘",
        "贯丘", "公皙", "南荣", "东里", "东宫", "仲长", "子书", "子桑", "即墨", "达奚",
        "褚师", "完颜", "纳兰", "呼延", "宇文", "贺兰", "长孙", "皇甫"
    ]

    struct Result {
        let text: String
        let symbolName: String
    }

    static func make(studentName: String?, date: Date = Date()) -> Result {
        let salutation = extractSalutation(from: studentName)
        let (phrase, symbol) = timeGreeting(for: date)
        return Result(text: "\(salutation)，\(phrase)", symbolName: symbol)
    }

    /// 根据姓名提取恰当称呼（如「张同学」「欧阳同学」「迪丽热巴同学」，无法可靠识别时兜底「同学」）
    static func extractSalutation(from rawName: String?) -> String {
        guard var name = rawName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "同学"
        }
        // 去掉括号备注（如状态标注）
        if let idx = name.firstIndex(where: { $0 == "(" || $0 == "（" }) {
            name = String(name[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !name.isEmpty else { return "同学" }

        // 1. 含间隔号 / 空格（如少数民族姓名「买买提·艾力」或英文名「Li Ming」）
        let sepSet = CharacterSet(charactersIn: "·•‧・. -")
        if name.rangeOfCharacter(from: sepSet) != nil {
            let first = name.components(separatedBy: sepSet).first(where: { !$0.isEmpty }) ?? ""
            if isPureCJK(first), (1...4).contains(first.count) {
                return "\(first)同学"
            }
            if isPureLatin(first), (1...12).contains(first.count) {
                return "\(first)同学"
            }
            return "同学"
        }

        // 2. 纯中文姓名
        if isPureCJK(name) {
            // 超过 4 字且无间隔号（常见于未打间隔号的少数民族音译名），不强行截单字
            if name.count >= 5 { return "同学" }
            if name.count >= 3 {
                for surname in compoundSurnames where name.hasPrefix(surname) && name.count > surname.count {
                    return "\(surname)同学"
                }
            }
            if name.count >= 2, let first = name.first {
                return "\(first)同学"
            }
            return "同学"
        }

        // 3. 纯拉丁字母短名
        if isPureLatin(name), (1...12).contains(name.count) {
            return "\(name)同学"
        }
        return "同学"
    }

    /// 时段划分：
    /// - 06:00–11:30：早上好
    /// - 11:30–13:00：中午好
    /// - 13:00–20:00：下午好
    /// - 20:00–24:00：晚上好
    /// - 00:00–06:00：祝你有个好梦
    static func timeGreeting(for date: Date = Date()) -> (phrase: String, symbolName: String) {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: date)
        let minute = cal.component(.minute, from: date)
        let totalMinutes = hour * 60 + minute
        switch totalMinutes {
        case 360..<690:
            return ("早上好", "sunrise.fill")
        case 690..<780:
            return ("中午好", "sun.max.fill")
        case 780..<1200:
            return ("下午好", "sun.haze.fill")
        case 1200..<1440:
            return ("晚上好", "moon.stars.fill")
        default:
            return ("祝你有个好梦", "moon.zzz.fill")
        }
    }

    private static func isPureCJK(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        return s.unicodeScalars.allSatisfy { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }
    }

    private static func isPureLatin(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        return s.unicodeScalars.allSatisfy { scalar in
            (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
        }
    }
}
