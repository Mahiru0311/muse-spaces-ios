import SwiftUI
import LocalAuthentication

/// Muse Spaces — iOS 26+, Liquid Glass.
/// One Space = one person = one isolated AI browser.
@main
struct MuseSpacesApp: App {
    @StateObject private var store = SpaceStore()
    @StateObject private var subscriptionStore = SubscriptionStore()
    @StateObject private var speedTestStore = SpeedTestStore()

    @AppStorage("faceIDLock") private var faceIDLock = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var isUnlocked = true

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                    .environmentObject(store)
                    .environmentObject(subscriptionStore)
                    .environmentObject(speedTestStore)
                    .task { await subscriptionStore.refreshAllIfNeeded() }

                if faceIDLock && !isUnlocked {
                    LockOverlayView(onUnlock: authenticate)
                        .transition(.opacity)
                }
            }
            .onAppear {
                if faceIDLock {
                    isUnlocked = false
                    authenticate()
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard faceIDLock else { return }
                if newPhase == .background {
                    isUnlocked = false
                } else if newPhase == .active && !isUnlocked {
                    authenticate()
                }
            }
        }
    }

    private func authenticate() {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            isUnlocked = true
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁 Muse Spaces") { success, _ in
            Task { @MainActor in
                if success {
                    isUnlocked = true
                }
            }
        }
    }
}

private struct LockOverlayView: View {
    let onUnlock: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "faceid")
                    .font(.system(size: 44, weight: .medium))
                Text("Muse Spaces 已锁定")
                    .font(.headline)
                Button("验证解锁", action: onUnlock)
                    .buttonStyle(.glassProminent)
            }
            .padding(28)
            .liquidGlassBar()
        }
    }
}
