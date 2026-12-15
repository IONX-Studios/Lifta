import StoreKit
import SwiftUI
import UIKit

/// Lifta Pro: $4.99/month, removes ads. Every feature stays free.
/// The product only loads from an App Store / TestFlight build; a sideloaded build shows the paywall as "coming soon".
@MainActor @Observable final class ProStore {
    static let shared = ProStore()
    /// Create this auto-renewable subscription in App Store Connect with the same id.
    static let productID = "app.spotter.pro.monthly"
    private static let cacheKey = "isPro"

    /// Cached so ads don't flash on launch for subscribers before StoreKit answers.
    private(set) var isPro = UserDefaults.standard.bool(forKey: ProStore.cacheKey)
    private(set) var product: Product?
    private(set) var loaded = false
    private var updates: Task<Void, Never>?

    func start() async {
        if updates == nil {
            updates = Task { [weak self] in
                for await result in StoreKit.Transaction.updates {
                    if case .verified(let t) = result { await t.finish() }
                    await self?.refresh()
                }
            }
        }
        do { product = try await Product.products(for: [Self.productID]).first }
        catch { print("ProStore: couldn't load products: \(error)") }
        loaded = true
        await refresh()
    }

    func refresh() async {
        var active = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == Self.productID, t.revocationDate == nil { active = true }
        }
        isPro = active
        UserDefaults.standard.set(active, forKey: Self.cacheKey)
    }

    /// Returns a message for the person when the purchase didn't go through, nil on success or cancel.
    func buy() async -> String? {
        guard let product else { return "Lifta Pro opens with the App Store release." }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let t) = result else { return "The App Store couldn't verify that purchase." }
                await t.finish()
                await refresh()
                return nil
            case .pending: return "Your purchase is waiting for approval."
            case .userCancelled: return nil
            @unknown default: return nil
            }
        } catch StoreKitError.userCancelled {
            return nil
        } catch {
            print("ProStore: purchase failed: \(error)")
            return "Purchase failed: \(error.localizedDescription)"
        }
    }

    func restore() async -> String {
        do { try await AppStore.sync() } catch { return "Couldn't reach the App Store: \(error.localizedDescription)" }
        await refresh()
        return isPro ? "Lifta Pro restored." : "No active subscription on this Apple ID."
    }
}

/// Where ads come from. Today: Lifta's own placeholder ads. Swap in Google AdMob here once the app is on the App Store
/// (add the SDK package, GADApplicationIdentifier and SKAdNetworkItems to Info.plist, and real ad unit ids).
@MainActor @Observable final class Ads {
    static let shared = Ads()
    /// Set when an ad is due; the Workout tab shows it once no workout is running.
    var interstitialPending = false
    private static let countKey = "workoutsSinceAd"

    /// One full-screen ad after every other workout: none, ad, none, ad…
    nonisolated static func next(since: Int) -> (show: Bool, since: Int) { since >= 1 ? (true, 0) : (false, since + 1) }

    func workoutFinished() {
        guard !ProStore.shared.isPro else { return }
        let r = Self.next(since: UserDefaults.standard.integer(forKey: Self.countKey))
        UserDefaults.standard.set(r.since, forKey: Self.countKey)
        if r.show { interstitialPending = true }
    }
}

/// Small banner for free users. Never placed inside an active workout.
struct AdBanner: View {
    @Environment(ProStore.self) private var pro
    @State private var showPro = false

    var body: some View {
        if !pro.isPro {
            HStack(spacing: 10) {
                Text("AD").font(.system(size: 10, weight: .heavy)).foregroundStyle(Color.onAccent)
                    .padding(.horizontal, 4).padding(.vertical, 1).background(Color.secondary, in: RoundedRectangle(cornerRadius: 4))
                Text("Your ad here").font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Remove · $5/mo") { showPro = true }.font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 12).frame(height: 50)
            .background(Color.chip, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .sheet(isPresented: $showPro) { ProView() }
        }
    }
}

/// The full-screen ad after every other saved workout. Closable after 3 seconds.
struct InterstitialAd: View {
    @Environment(\.dismiss) private var dismiss
    @State private var left = 3
    @State private var showPro = false

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Text("AD").font(.caption.weight(.heavy)).foregroundStyle(.secondary)
                Spacer()
                Button { dismiss() } label: {
                    Text(left > 0 ? "\(left)" : "Close").font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
                }
                .disabled(left > 0)
                .accessibilityLabel(left > 0 ? "Close in \(left) seconds" : "Close ad")
            }
            Spacer()
            Image(systemName: "megaphone").font(.system(size: 56)).foregroundStyle(Color.accent)
            Text("Full-screen ad").font(.title.bold())
            Text("Free Lifta shows one of these after every other workout. Pro removes every ad.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Spacer()
            Button("Go ad-free · $4.99/month") { showPro = true }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(24)
        .background(Color.themeBackground.ignoresSafeArea())
        .task {
            while left > 0 {
                try? await Task.sleep(for: .seconds(1))
                left -= 1
            }
        }
        .sheet(isPresented: $showPro) { ProView() }
    }
}

/// Paywall: Pro only removes ads.
struct ProView: View {
    @Environment(ProStore.self) private var pro
    @Environment(\.dismiss) private var dismiss
    @State private var note: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Lifta Pro").font(.system(.title, design: .rounded).bold())
                        Spacer()
                        Text("NO ADS").font(.caption.weight(.heavy)).foregroundStyle(Color.onAccent)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Color.accent, in: RoundedRectangle(cornerRadius: 8))
                    }
                    Text("Every feature stays free, ranks and Crew included. Pro removes ads. That's it.")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        tier("Free", "$0", "Banners on Home, Workout and Progress, and a full-screen ad after every other workout. Never mid-set.", false)
                        tier("Pro", pro.product?.displayPrice.appending("/mo") ?? "$4.99/mo", "No ads anywhere. Cancel anytime in Settings.", true)
                    }
                    if pro.isPro {
                        Label("You're on Pro. Thanks for supporting Lifta.", systemImage: "checkmark.seal.fill").foregroundStyle(Color.accent)
                    } else {
                        Button {
                            busy = true
                            Task { note = await pro.buy(); busy = false }
                        } label: {
                            Text(busy ? "Working…" : "Go ad-free · \(pro.product?.displayPrice ?? "$4.99")/month").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle()).disabled(busy)
                    }
                    if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    if pro.loaded && pro.product == nil && !pro.isPro {
                        Text("Subscriptions open when Lifta is on the App Store. This build can't take payments yet.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 18) {
                        Button("Restore purchase") { Task { note = await pro.restore() } }
                        Link("Terms", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    }
                    .font(.footnote).frame(maxWidth: .infinity)
                }
                .padding(20)
            }
            .themedScreen()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    private func tier(_ name: String, _ price: String, _ detail: String, _ highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption).foregroundStyle(highlight ? Color.accent : .secondary)
            Text(price).font(.headline)
            Text(detail).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.chip, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(highlight ? Color.accent : .clear, lineWidth: 1))
    }
}

/// Opaque tab and navigation bars in the theme's colors (no translucency).
enum TabBarLook {
    @MainActor static func apply(_ theme: AppTheme) {
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(theme.background)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(theme.background)
        nav.shadowColor = .clear
        let text = UIColor(theme.text)
        nav.titleTextAttributes = [.foregroundColor: text]
        nav.largeTitleTextAttributes = [.foregroundColor: text]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
    }
}
