import SwiftUI

/// "Room Lights" block in the settings panel: switches for the separate light-sync service plus a status line.
/// See RoomLights for how Liner and the service share state.
struct RoomLightsSection: View {
    let lights: RoomLights

    var body: some View {
        let running = lights.isRunning
        let syncOn = lights.isOn(.syncLights)
        VStack(alignment: .leading, spacing: 8) {
            Text("Room Lights").font(.system(size: 13, weight: .semibold))

            toggle("Sync Lights to Album", .syncLights, enabled: running)
            toggle("Brightness Follows Song", .brightness, enabled: running && syncOn)
            toggle("Moving Patterns", .patterns, enabled: running && syncOn)
            if lights.isOn(.patterns), let options = lights.status?.patternEffects, !options.isEmpty {
                HStack {
                    Text("Effect").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Picker("Effect", selection: Binding(get: { lights.effect ?? options[0] },
                                                         set: { lights.setEffect($0) })) {
                        ForEach(options, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                .padding(.leading, 12)
                .disabled(!(running && syncOn))
                .opacity(running && syncOn ? 1 : 0.45)
            }
            toggle("Speed Follows Song", .speed, enabled: running && syncOn && lights.isOn(.patterns))

            statusLine
            serviceButton
        }
        .onAppear { lights.startWatching() }
        .onDisappear { lights.stopWatching() }
    }

    private func toggle(_ title: String, _ feature: RoomLights.Feature, enabled: Bool) -> some View {
        Toggle(title, isOn: Binding(get: { lights.isOn(feature) }, set: { lights.set(feature, $0) }))
            .toggleStyle(.switch)
            .font(.system(size: 13))
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.45)
    }

    @ViewBuilder private var statusLine: some View {
        if !lights.isRunning {
            warning("Sync service isn't running, so these switches do nothing right now.")
        } else if let s = lights.status {
            if !lights.isOn(.syncLights) {
                note("Paused: the light is left as it is.")
            } else if s.lightError != nil {
                warning("Can't reach the light right now; retrying.")
            } else if lights.isOn(.brightness), let audio = s.audioError {
                warning("Audio: \(audio)")
            } else if let pattern = s.pattern, !pattern.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(pattern.prefix(5).enumerated()), id: \.offset) { _, hex in
                        Circle().fill(Color(hex: hex) ?? .gray).frame(width: 9, height: 9)
                    }
                    Text("Connected · \(s.patternEffect ?? "moving pattern")\(s.speed.map { ", \($0)" } ?? "")\(sentAgo(s.lastSent))")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                        .padding(.leading, 2)
                }
            } else if let hex = s.color, let color = Color(hex: hex) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 9, height: 9)
                    Text("Connected · last color \(hex.uppercased())\(sentAgo(s.lastSent))")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
            } else {
                note("Connected · waiting for music")
            }
        }
    }

    /// Stop the whole sync service (and its audio helper), or start it again.
    @ViewBuilder private var serviceButton: some View {
        if lights.service != nil {
            HStack(spacing: 8) {
                Button(lights.isRunning ? "Stop Sync Service" : "Start Sync Service") {
                    lights.setServiceRunning(!lights.isRunning)
                }
                .controlSize(.small)
                .disabled(lights.serviceBusy)
                if lights.serviceBusy { ProgressView().controlSize(.mini) }
            }
            if let error = lights.serviceError { warning(error) }
        }
    }

    private func sentAgo(_ t: Double?) -> String {
        guard let t else { return "" }
        let s = Int(Date().timeIntervalSince1970 - t)
        if s < 60 { return " · \(max(s, 0)) s ago" }
        if s < 3600 { return " · \(s / 60) min ago" }
        return ""
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11)).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension Color {
    /// "#rrggbb" → Color.
    init?(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255,
                  blue: Double(v & 0xff) / 255)
    }
}
