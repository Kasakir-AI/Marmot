import SwiftUI

/// In-app release highlights, shown once after each update lands via
/// Sparkle. Maintainers: refresh `WhatsNew.highlights` during the release
/// ritual — the version comparison handles the rest.
enum WhatsNew {

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// Highlights below belong to this version. The sheet appears after an
    /// update only when the running version matches.
    static let highlightsVersion = "1.1.0"

    static let highlights: [(icon: String, text: String)] = [
        ("trash.square",
         "Uninstall works for apps in your user Applications folder, and for app data that macOS briefly locks."),
        ("stop.circle",
         "You can cancel long scans and cleanups. Partial results stay on screen."),
        ("clock.arrow.circlepath",
         "History can restore a whole clean in one step."),
        ("power",
         "Startup items can be disabled without deleting them."),
        ("lock.shield",
         "Settings has a Permissions checklist, and Open at Login is optional."),
        ("checkmark.shield",
         "Cleanups are safer: Trash is no longer pre-selected, leftover matching is tighter, and diagnostic reports go to the Trash.")
    ]

    /// True once per updated version, never on a fresh install (onboarding
    /// covers that) and never twice for the same version. Also requires
    /// the running version to match the highlights.
    static func shouldShow() -> Bool {
        guard !version.isEmpty else { return false }
        let seen = UserDefaults.standard.string(forKey: Prefs.lastSeenVersion)
        if seen == version { return false }
        if seen == nil {
            UserDefaults.standard.set(version, forKey: Prefs.lastSeenVersion)
            return false
        }
        return version == highlightsVersion
    }

    static func markSeen() {
        UserDefaults.standard.set(version, forKey: Prefs.lastSeenVersion)
    }
}

struct WhatsNewView: View {
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text("🐿️").font(.system(size: 40))
                Text("What's new in Marmot \(WhatsNew.version)")
                    .font(.title3.weight(.semibold))
            }
            .padding(.top, 24)
            .padding(.bottom, 16)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(WhatsNew.highlights, id: \.text) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.icon)
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                            .frame(width: 28)
                        Text(item.text)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 28)

            Spacer()
            Divider()
            HStack {
                Spacer()
                Button("Nice — let's go") { onClose() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .frame(width: 460, height: 440)
    }
}
