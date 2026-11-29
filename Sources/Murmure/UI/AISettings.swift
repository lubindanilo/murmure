import SwiftUI

// MARK: - Licence

/// Le seul réglage de confidentialité : couper l'envoi des compteurs d'usage quotidiens.
struct UsageSharingRow: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Toggle(isOn: $settings.shareUsage) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Partager les statistiques d'usage", "Share usage statistics")).font(.system(size: 13))
                Text(tr("Chaque jour, le nombre de dictées, leur durée et le nombre de mots. Jamais l'audio ni le texte.",
                        "Each day, the number of dictations, their length and the word count. Never the audio or the text."))
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(Theme.voice)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Une phrase, un bouton. La restauration d'un achat reste à un lien discret.
struct LicenseView: View {
    @ObservedObject private var license = LicenseManager.shared
    @State private var transactionID = ""
    @State private var email = ""
    @State private var showRestore = false

    private var isLicensed: Bool {
        if case .licensed = license.state { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelSubpageBar(title: tr("Licence", "License"), back: { PanelController.shared.router.path.removeAll() }) { EmptyView() }
            VStack(spacing: 14) {
                RibbonLogo(height: 26)
                    .frame(width: 52, height: 48)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.voice.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    .padding(.top, 8)
                VStack(spacing: 4) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.center)
                    }
                }
                if isLicensed {
                    Button(tr("Gérer mon abonnement", "Manage subscription")) { license.openCustomerPortal() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.voice)
                } else {
                    Button(tr("Acheter Ramage", "Buy Ramage")) { license.buy() }
                        .buttonStyle(AccentButtonStyle())
                    restore
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            Divider().overlay(Palette.hairline).padding(.horizontal, 16)
            UsageSharingRow()
        }
        .animation(Theme.quick, value: showRestore)
        .onAppear { license.refresh() }
    }

    @ViewBuilder
    private var restore: some View {
        if showRestore {
            VStack(spacing: 8) {
                TextField(tr("Numéro de transaction (txn_…)", "Transaction ID (txn_…)"), text: $transactionID)
                    .textFieldStyle(.roundedBorder)
                TextField(tr("E-mail d'achat", "Purchase email"), text: $email)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    if let error = license.lastError {
                        Text(error).font(.system(size: 11)).foregroundStyle(Theme.voice).lineLimit(2)
                    }
                    Spacer()
                    if license.isWorking { ProgressView().controlSize(.small) }
                    Button(tr("Activer", "Activate")) {
                        Task { await license.restore(transactionID: transactionID, email: email) }
                    }
                    .disabled(transactionID.isEmpty || email.isEmpty || license.isWorking)
                }
            }
            .transition(.opacity)
        } else {
            Button(tr("Déjà acheté ?", "Already purchased?")) { showRestore = true }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.voice)
        }
    }

    private var title: String {
        switch license.state {
        case .licensed: return tr("Ramage est activé", "Ramage is activated")
        case .trial(let days, _): return days > 1 ? tr("\(days) jours d'essai restants", "\(days) days left in your trial") : tr("Dernier jour d'essai", "Last day of your trial")
        case .expired: return tr("L'essai est terminé", "Your trial has ended")
        }
    }

    private var detail: String {
        switch license.state {
        case .licensed(let expires):
            if let expires { return tr("Renouvelé le \(expires.formatted(.dateTime.day().month(.wide))).", "Renews on \(expires.formatted(.dateTime.day().month(.wide))).") }
            return tr("Merci.", "Thank you.")
        case .trial:
            return ""
        case .expired:
            return tr("Vos corrections et votre historique sont conservés.", "Your corrections and history are kept.")
        }
    }
}
