import Foundation

/// 节日提醒（8 个节日）。
///
/// 日期表 2024–2060 一次性生成、双端共用，保证两端弹出的日期完全一致：
/// - 农历节日（春节 / 元宵 / 端午 / 中秋）取自系统中国历，闰月不计入；
/// - 清明 / 冬至按太阳视黄经 15° / 270° 的交节时刻落在北京时间哪一天；
/// - 已用高精度星历逐条复核，与低精度算法结果完全一致。
///
/// 超出表内年份时不再弹出，重新生成表格即可。
enum Festival: String, CaseIterable {
    case newyear
    case spring
    case lantern
    case qingming
    case dragonboat
    case midautumn
    case national
    case dongzhi

    var displayName: String {
        switch self {
        case .newyear: return "元旦"
        case .spring: return "春节"
        case .lantern: return "元宵节"
        case .qingming: return "清明"
        case .dragonboat: return "端午节"
        case .midautumn: return "中秋节"
        case .national: return "国庆节"
        case .dongzhi: return "冬至"
        }
    }

    /// 弹窗正文，一句一行
    var lines: [String] {
        switch self {
        case .newyear: return ["新岁启封", "愿你所求皆如愿", "所行皆坦途"]
        case .spring: return ["新程启瑞", "福伴朝夕", "万事向荣"]
        case .lantern: return ["灯火良宵", "月圆人安", "万事顺遂"]
        case .qingming: return ["春风寄思念", "慎终而追远"]
        case .dragonboat: return ["风清粽香", "岁岁安康", "平安常伴"]
        case .midautumn: return ["月华流转", "愿你他乡亦有温柔相伴"]
        case .national: return ["山河锦绣", "国泰民安", "共赴新程"]
        case .dongzhi: return ["寒至冬至", "暖意随心", "岁岁长安"]
        }
    }

    var imageName: String { "FestivalCardBg_\(rawValue)" }

    /// 底图文字区偏暗（夜景）时用浅色文字
    var usesLightText: Bool {
        switch self {
        case .spring, .lantern, .midautumn, .dongzhi: return true
        default: return false
        }
    }

    /// 文案块距卡片顶部的距离：冬至的深色天空区偏上，文字要整体上移才不会压到亮色雪顶
    var textTopSpacing: CGFloat {
        self == .dongzhi ? 110 : 150
    }
}

enum FestivalCalendar {
    /// 每年 8 个节日的 MMDD，顺序与 `Festival.allCases` 一致
    private static let table: [Int: [Int]] = [
        2024: [101, 210, 224, 404, 610, 917, 1001, 1221],
        2025: [101, 129, 212, 404, 531, 1006, 1001, 1221],
        2026: [101, 217, 303, 405, 619, 925, 1001, 1222],
        2027: [101, 206, 220, 405, 609, 915, 1001, 1222],
        2028: [101, 126, 209, 404, 528, 1003, 1001, 1221],
        2029: [101, 213, 227, 404, 616, 922, 1001, 1221],
        2030: [101, 203, 217, 405, 605, 912, 1001, 1222],
        2031: [101, 123, 206, 405, 624, 1001, 1001, 1222],
        2032: [101, 211, 225, 404, 612, 919, 1001, 1221],
        2033: [101, 131, 214, 404, 601, 908, 1001, 1221],
        2034: [101, 219, 305, 405, 620, 927, 1001, 1222],
        2035: [101, 208, 222, 405, 610, 916, 1001, 1222],
        2036: [101, 128, 211, 404, 530, 1004, 1001, 1221],
        2037: [101, 215, 301, 404, 618, 924, 1001, 1221],
        2038: [101, 204, 218, 405, 607, 913, 1001, 1222],
        2039: [101, 124, 207, 405, 527, 1002, 1001, 1222],
        2040: [101, 212, 226, 404, 614, 920, 1001, 1221],
        2041: [101, 201, 215, 404, 603, 910, 1001, 1221],
        2042: [101, 122, 205, 404, 622, 928, 1001, 1222],
        2043: [101, 210, 224, 405, 611, 917, 1001, 1222],
        2044: [101, 130, 213, 404, 531, 1005, 1001, 1221],
        2045: [101, 217, 303, 404, 619, 925, 1001, 1221],
        2046: [101, 206, 220, 404, 608, 915, 1001, 1222],
        2047: [101, 126, 209, 405, 529, 1004, 1001, 1222],
        2048: [101, 214, 228, 404, 615, 922, 1001, 1221],
        2049: [101, 202, 216, 404, 604, 911, 1001, 1221],
        2050: [101, 123, 206, 404, 623, 930, 1001, 1222],
        2051: [101, 211, 225, 405, 613, 919, 1001, 1222],
        2052: [101, 201, 215, 404, 601, 907, 1001, 1221],
        2053: [101, 219, 305, 404, 620, 926, 1001, 1221],
        2054: [101, 208, 222, 404, 610, 916, 1001, 1222],
        2055: [101, 128, 211, 405, 530, 1005, 1001, 1222],
        2056: [101, 215, 229, 404, 617, 924, 1001, 1221],
        2057: [101, 204, 218, 404, 606, 913, 1001, 1221],
        2058: [101, 124, 207, 404, 625, 1002, 1001, 1221],
        2059: [101, 212, 226, 405, 614, 921, 1001, 1222],
        2060: [101, 202, 216, 404, 603, 909, 1001, 1221],
    ]

    /// 当天命中哪个节日；同一天命中多个（如 2031 年中秋与国庆）时取表中靠前的
    static func festival(on date: Date, calendar: Calendar = .current) -> Festival? {
        let year = calendar.component(.year, from: date)
        guard let row = table[year] else { return nil }
        let mmdd = calendar.component(.month, from: date) * 100 + calendar.component(.day, from: date)
        guard let index = row.firstIndex(of: mmdd), index < Festival.allCases.count else { return nil }
        return Festival.allCases[index]
    }
}
