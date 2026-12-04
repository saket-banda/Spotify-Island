import SwiftUI

/// The row under the clock (reference/03 shows weather, battery and headphones). v1 shows the
/// Mac's battery only (agreed in the first plan). On a Mac without a battery the row is empty.
struct StatusRow: View {
    let palette: ArtPalette
    let fontSize: CGFloat

    var body: some View {
        if let battery = BatteryMonitor.shared.status {
            HStack(spacing: fontSize * 0.35) {
                Image(systemName: battery.symbolName)
                    .symbolRenderingMode(.hierarchical)
                Text("\(battery.percent)%")
                    .monospacedDigit()
            }
            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
            .foregroundStyle(battery.isLow ? Color.orange : palette.text.opacity(0.9))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 1)
            .contentTransition(.numericText())
            .animation(.easeInOut(duration: 0.3), value: battery)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(battery.accessibilityText)
        }
    }
}
