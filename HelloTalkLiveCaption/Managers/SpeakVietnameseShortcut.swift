import Foundation

#if canImport(AppIntents)
import AppIntents
#endif

extension Notification.Name {
    static let htTriggerVietnamesePttFromIntent = Notification.Name("com.hellotalk.livecaption.triggerVietnamesePtt")
}

#if canImport(AppIntents)
@available(iOS 16.0, *)
struct StartVietnameseSpeakIntent: AppIntent {
    static var title: LocalizedStringResource = "Nói Việt → Dịch"
    static var description = IntentDescription("Bật nghe tiếng Việt (tự dịch sau 1.8 giây im lặng) ngay khi đang mở bất kỳ ứng dụng nào.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .htTriggerVietnamesePttFromIntent, object: nil)
        return .result()
    }
}

@available(iOS 16.0, *)
struct HelloTalkLiveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartVietnameseSpeakIntent(),
            phrases: [
                "Nói Việt trong \(.applicationName)",
                "Dịch nói trong \(.applicationName)"
            ],
            shortTitle: "Nói Việt Live",
            systemImageName: "mic.fill"
        )
    }
}
#endif
