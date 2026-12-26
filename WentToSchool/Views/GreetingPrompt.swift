import SwiftUI

/// 祝福弹窗配色：生日卡与节日卡共用同一套结构，只换颜色
struct GreetingPalette: Equatable {
    let titleColor: Color
    let bodyColor: Color
    let signatureColor: Color
    let borderColor: Color
    let buttonGradient: [Color]
    let buttonShadow: Color

    static let birthday = GreetingPalette(
        titleColor: Color(red: 0.34, green: 0.20, blue: 0.08),
        bodyColor: Color(red: 0.45, green: 0.29, blue: 0.14),
        signatureColor: Color(red: 0.56, green: 0.39, blue: 0.22).opacity(0.85),
        borderColor: Color(red: 1.0, green: 0.93, blue: 0.78).opacity(0.85),
        buttonGradient: [Color(red: 0.90, green: 0.62, blue: 0.25), Color(red: 0.82, green: 0.49, blue: 0.18)],
        buttonShadow: Color(red: 0.78, green: 0.46, blue: 0.15).opacity(0.35)
    )

    static func festival(lightText: Bool) -> GreetingPalette {
        GreetingPalette(
            titleColor: lightText ? Color.white : Color(red: 0.34, green: 0.20, blue: 0.08),
            bodyColor: lightText ? Color.white : Color(red: 0.45, green: 0.29, blue: 0.14),
            signatureColor: lightText ? Color.white.opacity(0.85) : Color(red: 0.56, green: 0.39, blue: 0.22).opacity(0.85),
            borderColor: lightText ? Color.white.opacity(0.35) : Color(red: 1.0, green: 0.93, blue: 0.78).opacity(0.85),
            buttonGradient: [Color(red: 0.90, green: 0.62, blue: 0.25), Color(red: 0.82, green: 0.49, blue: 0.18)],
            buttonShadow: Color(red: 0.78, green: 0.46, blue: 0.15).opacity(0.35)
        )
    }
}

/// 一次弹窗展示的全部内容：生日祝福与节日提醒共用
struct GreetingPrompt: Identifiable, Equatable {
    let id: String
    let imageName: String
    let title: String?
    let lines: [String]
    let topSpacing: CGFloat
    let cardSize: CGSize
    let palette: GreetingPalette
    let isPreview: Bool
}

/// 祝福弹窗状态机：生日祝福与 8 个节日提醒共用一个入口。
///
/// - 生日：逻辑保持不变 —— 需要学籍里的生日与学号，按「学号 + 自然年」记录已读，关闭时写入。
/// - 节日：无需登录，按「节日 + 自然年」记录已读，弹出即写入（当天弹一次，明年再弹）。
/// - 同一天同时命中时生日优先，关闭后由调用方再触发一次检查。
@MainActor
final class GreetingPromptCenter: ObservableObject {
    static let shared = GreetingPromptCenter()

    @Published private(set) var prompt: GreetingPrompt?
    /// 关闭当前弹窗时才写入的已读键（生日）；节日在弹出时已写入
    private var pendingSeenKey: String?

    private init() {}

    func check(timetable: Timetable?, now: Date = Date()) {
        guard prompt == nil else { return }

        if let tt = timetable,
           !tt.studentNo.isEmpty,
           Self.isBirthdayToday(tt.birthday, now: now),
           !Self.hasSeenBirthday(studentNo: tt.studentNo, now: now) {
            let key = Self.birthdaySeenKey(studentNo: tt.studentNo, now: now)
            present(
                GreetingPrompt(
                    id: key,
                    imageName: "BirthdayCardBg",
                    title: "生日快乐，\(StudentGreeting.extractSalutation(from: tt.studentName))",
                    lines: ["一岁一礼，一寸欢喜", "岁岁常欢愉，年年皆胜意"],
                    topSpacing: 74,
                    cardSize: CGSize(width: 312, height: 408),
                    palette: .birthday,
                    isPreview: false
                ),
                seenKey: key,
                markSeenNow: false
            )
            return
        }

        guard let festival = FestivalCalendar.festival(on: now) else { return }
        let key = Self.festivalSeenKey(festival: festival, now: now)
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        present(festivalPrompt(festival, isPreview: false, key: key), seenKey: key, markSeenNow: true)
    }

    func showBirthdayPreview(studentName: String?) {
        present(
            GreetingPrompt(
                id: "preview_birthday",
                imageName: "BirthdayCardBg",
                title: "生日快乐，\(StudentGreeting.extractSalutation(from: studentName))",
                lines: ["一岁一礼，一寸欢喜", "岁岁常欢愉，年年皆胜意"],
                topSpacing: 74,
                cardSize: CGSize(width: 312, height: 408),
                palette: .birthday,
                isPreview: true
            ),
            seenKey: nil,
            markSeenNow: false
        )
    }

    func showFestivalPreview(_ festival: Festival) {
        present(festivalPrompt(festival, isPreview: true, key: "preview_\(festival.rawValue)"), seenKey: nil, markSeenNow: false)
    }

    func dismiss() {
        if let key = pendingSeenKey {
            UserDefaults.standard.set(true, forKey: key)
        }
        pendingSeenKey = nil
        withAnimation(.easeOut(duration: 0.22)) {
            prompt = nil
        }
    }

    private func festivalPrompt(_ festival: Festival, isPreview: Bool, key: String) -> GreetingPrompt {
        GreetingPrompt(
            id: key,
            imageName: festival.imageName,
            title: nil,
            lines: festival.lines,
            topSpacing: festival.textTopSpacing,
            cardSize: CGSize(width: 312, height: 555),
            palette: .festival(lightText: festival.usesLightText),
            isPreview: isPreview
        )
    }

    private func present(_ prompt: GreetingPrompt, seenKey: String?, markSeenNow: Bool) {
        if markSeenNow, let key = seenKey {
            UserDefaults.standard.set(true, forKey: key)
            pendingSeenKey = nil
        } else {
            pendingSeenKey = seenKey
        }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            self.prompt = prompt
        }
    }

    // MARK: - 生日判定（保持原有逻辑）

    static func isBirthdayToday(_ rawBirthday: String?, now: Date = Date()) -> Bool {
        guard let raw = rawBirthday?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let parts = raw.split(separator: "-")
        guard parts.count >= 3,
              let bMonth = Int(parts[1]),
              let bDay = Int(parts[2]) else {
            return false
        }
        let cal = Calendar.current
        let todayMonth = cal.component(.month, from: now)
        let todayDay = cal.component(.day, from: now)
        if bMonth == todayMonth && bDay == todayDay {
            return true
        }
        if bMonth == 2 && bDay == 29 && todayMonth == 2 && todayDay == 28 {
            let year = cal.component(.year, from: now)
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return !isLeap
        }
        return false
    }

    private static func birthdaySeenKey(studentNo: String, now: Date) -> String {
        "wts_birthday_seen_\(studentNo)_\(Calendar.current.component(.year, from: now))"
    }

    static func hasSeenBirthday(studentNo: String, now: Date = Date()) -> Bool {
        UserDefaults.standard.bool(forKey: birthdaySeenKey(studentNo: studentNo, now: now))
    }

    private static func festivalSeenKey(festival: Festival, now: Date) -> String {
        "wts_festival_seen_\(festival.rawValue)_\(Calendar.current.component(.year, from: now))"
    }
}

/// 祝福弹窗：生日卡（312×408）与节日卡（312×555，9:16 底图）共用
struct GreetingCardModal: View {
    let prompt: GreetingPrompt
    let onDismiss: () -> Void
    @State private var appear = false

    var body: some View {
        ZStack {
            Color.black.opacity(appear ? 0.48 : 0.0)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            ZStack {
                Image(prompt.imageName)
                    .resizable()
                    .scaledToFill()
                    .frame(width: prompt.cardSize.width, height: prompt.cardSize.height)
                    .clipped()

                VStack(spacing: 16) {
                    Spacer(minLength: prompt.topSpacing)

                    if let title = prompt.title {
                        Text(title)
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(prompt.palette.titleColor)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 10) {
                        ForEach(prompt.lines, id: \.self) { line in
                            Text(line)
                        }
                    }
                    .font(.system(size: prompt.title == nil ? 18 : 16, weight: .medium))
                    .foregroundStyle(prompt.palette.bodyColor)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)

                    Text("— 上了个学 App")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(prompt.palette.signatureColor)
                        .padding(.top, 14)

                    Spacer()

                    Button(action: onDismiss) {
                        Text("收下这份祝福")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 32)
                            .padding(.vertical, 12)
                            .background(
                                LinearGradient(
                                    colors: prompt.palette.buttonGradient,
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                            .shadow(color: prompt.palette.buttonShadow, radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 30)
                }
                .padding(.horizontal, 26)
                .frame(width: prompt.cardSize.width, height: prompt.cardSize.height)
            }
            .frame(width: prompt.cardSize.width, height: prompt.cardSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(prompt.palette.borderColor, lineWidth: 1.5)
            )
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .scaleEffect(appear ? 1.0 : 0.86)
            .opacity(appear ? 1.0 : 0.0)
        }
        .onAppear {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.80)) {
                appear = true
            }
        }
    }
}
