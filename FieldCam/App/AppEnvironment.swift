import SwiftUI

enum RootTab: Hashable {
    case camera
    case library
    case settings
}

enum ToastStyle {
    case success
    case info
    case warning
    case error

    var tint: Color {
        switch self {
        case .success: return Theme.success
        case .info: return Theme.teal
        case .warning: return Theme.accent
        case .error: return Theme.danger
        }
    }

    var defaultIcon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let icon: String
    let style: ToastStyle
}

@MainActor
final class AppEnvironment: ObservableObject {
    @Published var selectedTab: RootTab = .camera
    @Published var toast: ToastMessage?

    let settingsStore: SettingsStore
    let library: LibraryStore

    private var toastDismissTask: Task<Void, Never>?

    init() {
        self.settingsStore = SettingsStore()
        self.library = LibraryStore()
    }

    func showToast(_ text: String, style: ToastStyle = .success, icon: String? = nil) {
        let message = ToastMessage(text: text, icon: icon ?? style.defaultIcon, style: style)
        toastDismissTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            toast = message
        }
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            if self?.toast?.id == message.id {
                withAnimation(.easeInOut(duration: 0.25)) {
                    self?.toast = nil
                }
            }
        }
    }

    func openTab(_ tab: RootTab) {
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedTab = tab
        }
    }
}

struct ToastView: View {
    let message: ToastMessage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: message.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(message.style.tint)
            Text(message.text)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.backgroundElevated.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(message.style.tint.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 8)
        .padding(.horizontal, 16)
    }
}
