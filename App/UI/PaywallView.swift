import StoreKit
import SwiftUI

/// Legal links shown on the paywall.
enum Links {
    /// Apple's standard licence agreement, used as the Terms of Use.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// Set this once the privacy policy is published (App Store Review requires it).
    static let privacy: URL? = nil
}

/// Hard paywall: Handtone is used with an active subscription. Creators get free access
/// with an App Store offer code ("Have a code?").
struct PaywallView: View {
    @EnvironmentObject private var purchases: PurchaseStore
    @AppStorage("handtone.exitOfferShown.v1") private var exitOfferShown = false

    @State private var selected = ProductID.yearly
    @State private var showCodeSheet = false
    @State private var showExitOffer = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.white, Theme.cream, Theme.sand],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 22) {
                    header
                    features
                    plans
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom) { footer }
        }
        .offerCodeRedemption(isPresented: $showCodeSheet) { _ in
            Task { await purchases.refreshEntitlements() }
        }
        .sheet(isPresented: $showExitOffer) {
            if let offer = purchases.product(ProductID.yearlyOffer) {
                ExitOfferView(offer: offer, regular: purchases.product(ProductID.yearly))
                    .presentationDetents([.medium])
                    .interactiveDismissDisabled(purchases.isWorking)
            }
        }
        .alert("Handtone", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(purchases.errorMessage ?? "")
        }
        .task {
            if !purchases.didLoadProducts { await purchases.loadProducts() }
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(spacing: 12) {
            HStack {
                Spacer()
                Button("Restore") {
                    Task { await purchases.restore() }
                }
                .font(Theme.label(14, weight: .medium))
                .foregroundStyle(Theme.inkSoft)
                .disabled(purchases.isWorking)
            }
            Image(systemName: "hand.raised.fingers.spread")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(LinearGradient(colors: [Theme.rose, Theme.latte],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(.top, 4)
            Text("Unlock Handtone")
                .font(Theme.display(34))
                .foregroundStyle(Theme.ink)
            Text("Your hands are the instrument. Keep playing.")
                .font(.system(size: 16, design: .rounded))
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)
        }
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 12) {
            feature("music.note", "Play any chord in the air, in every key")
            feature("book", "Song lessons from your first chord to full songs")
            feature("waveform", "Every sound, plus Theremin mode")
            feature("record.circle", "Record videos and share your playing")
            feature("lock", "Video never leaves your iPhone")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.rose)
                .frame(width: 24)
            Text(text)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.ink)
        }
    }

    @ViewBuilder
    private var plans: some View {
        if let yearly = purchases.product(ProductID.yearly),
           let weekly = purchases.product(ProductID.weekly) {
            VStack(spacing: 12) {
                PlanCard(title: "Yearly",
                         price: "\(yearly.displayPrice) / year",
                         detail: "Just \(perWeek(yearly)) per week",
                         badge: "BEST VALUE",
                         isSelected: selected == ProductID.yearly)
                    .onTapGesture { selected = ProductID.yearly }
                PlanCard(title: "Weekly",
                         price: "\(weekly.displayPrice) / week",
                         detail: "Flexible, cancel anytime",
                         badge: nil,
                         isSelected: selected == ProductID.weekly)
                    .onTapGesture { selected = ProductID.weekly }
            }
        } else if !purchases.didLoadProducts {
            ProgressView()
                .padding(.vertical, 30)
        } else {
            VStack(spacing: 8) {
                Text("The App Store is not available right now.")
                    .font(Theme.label(15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text("Check your connection and try again.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
                Button("Try again") {
                    Task { await purchases.loadProducts() }
                }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, 4)
                if PurchaseStore.testerUnlockAvailable {
                    Button("Unlock for testing") {
                        purchases.testerUnlocked = true
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
            .multilineTextAlignment(.center)
            .padding(.vertical, 12)
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button {
                Task { await buySelected() }
            } label: {
                if purchases.isWorking {
                    ProgressView().tint(.white)
                } else {
                    Text("Continue")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(purchases.isWorking || purchases.product(selected) == nil)

            Text(renewalNote)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)

            HStack(spacing: 16) {
                Button("Have a code?") { showCodeSheet = true }
                Link("Terms", destination: Links.terms)
                if let privacy = Links.privacy {
                    Link("Privacy", destination: privacy)
                }
            }
            .font(Theme.label(12, weight: .medium))
            .foregroundStyle(Theme.inkSoft)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Theme.sand.opacity(0.92).ignoresSafeArea())
    }

    // MARK: Actions

    private func buySelected() async {
        guard let product = purchases.product(selected) else { return }
        let outcome = await purchases.purchase(product)
        if outcome == .cancelled, !exitOfferShown,
           purchases.product(ProductID.yearlyOffer) != nil {
            exitOfferShown = true
            showExitOffer = true
        }
    }

    // MARK: Helpers

    private var renewalNote: String {
        guard let product = purchases.product(selected) else {
            return "Subscriptions renew automatically. Cancel anytime in Settings."
        }
        let period = selected == ProductID.weekly ? "week" : "year"
        return "\(product.displayPrice) per \(period). Renews automatically until cancelled. Cancel anytime in Settings › Apple ID › Subscriptions."
    }

    private func perWeek(_ product: Product) -> String {
        (product.price / 52).formatted(product.priceFormatStyle)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { purchases.errorMessage != nil },
                set: { showing in if !showing { purchases.errorMessage = nil } })
    }
}

private struct PlanCard: View {
    let title: String
    let price: String
    let detail: String
    let badge: String?
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundStyle(isSelected ? Theme.rose : Theme.inkSoft.opacity(0.5))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.label(17, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Text(detail)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
            }
            Spacer()
            Text(price)
                .font(Theme.label(15, weight: .semibold))
                .foregroundStyle(Theme.ink)
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isSelected ? Theme.rose : Color.black.opacity(0.06), lineWidth: isSelected ? 2 : 1)
        }
        .overlay(alignment: .topTrailing) {
            if let badge = badge {
                Text(badge)
                    .font(Theme.label(10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.rose, in: Capsule())
                    .offset(x: -12, y: -10)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Shown once, after someone cancels the purchase sheet.
private struct ExitOfferView: View {
    @EnvironmentObject private var purchases: PurchaseStore
    @Environment(\.dismiss) private var dismiss
    let offer: Product
    let regular: Product?

    var body: some View {
        VStack(spacing: 16) {
            Text("A one-time offer")
                .font(Theme.label(13, weight: .bold))
                .foregroundStyle(Theme.rose)
                .padding(.top, 24)
            Text("\(offer.displayPrice) for your first year")
                .font(Theme.display(28))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            if let regular = regular {
                Text("Instead of \(regular.displayPrice). This offer won\u{2019}t be shown again.")
                    .font(.system(size: 15, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
                    .multilineTextAlignment(.center)
            } else {
                Text("This offer won\u{2019}t be shown again.")
                    .font(.system(size: 15, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
            }
            Spacer()
            Button {
                Task {
                    let outcome = await purchases.purchase(offer)
                    if outcome == .purchased { dismiss() }
                }
            } label: {
                if purchases.isWorking {
                    ProgressView().tint(.white)
                } else {
                    Text("Claim offer")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(purchases.isWorking)
            Button("No thanks") { dismiss() }
                .font(Theme.label(14, weight: .medium))
                .foregroundStyle(Theme.inkSoft)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 28)
        .background(Theme.cream.ignoresSafeArea())
    }
}
