import SwiftUI

/// H5 · la cinta de Inicio mientras baja la limpieza: «Descargando la limpieza N %». Se puede dictar mientras tanto.
struct CleanupDownloadRibbon: View {
    let fraction: Double
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 10) {
            ProgressView(value: min(max(fraction, 0), 1)).progressViewStyle(.linear).tint(Theme.control(dark)).frame(width: 120)
            Text(WelcomeStrings.ribbon(percent: Int((min(max(fraction, 0), 1) * 100).rounded())))
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.label(dark))
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Capsule().fill(Theme.group(dark))).overlay(Capsule().strokeBorder(Theme.lineSoft(dark), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
