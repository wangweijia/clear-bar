import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var store: ClearBarStore
    let onClose: () -> Void

    @State private var isCloseHovered = false
    @State private var hoveredRowID: String?

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Settings")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isCloseHovered ? .primary : .secondary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(isCloseHovered ? 0.08 : 0))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { isCloseHovered = $0 }
                .animation(.easeOut(duration: 0.15), value: isCloseHovered)
                .help("Back")
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)

            HairlineDivider()

            VStack(alignment: .leading, spacing: 12) {
                settingsSection(title: "General") {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Image(systemName: "circle.lefthalf.filled")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 20)

                            Text("Appearance")
                                .font(.system(size: 13, weight: .medium))

                            Spacer(minLength: 8)

                            Picker("", selection: $store.themeMode) {
                                ForEach(AppThemeMode.allCases) { mode in
                                    Text(mode.localizedKey).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.mini)
                            .frame(width: 124)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 38)

                        HairlineDivider().padding(.leading, 40)

                        HStack(spacing: 8) {
                            Image(systemName: "globe")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 20)

                            Text("Language")
                                .font(.system(size: 13, weight: .medium))

                            Spacer(minLength: 8)

                            Picker("", selection: $store.languageMode) {
                                ForEach(AppLanguageMode.allCases) { mode in
                                    Text(mode.localizedKey).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 96)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 38)
                    }
                }

                settingsSection(title: "System & Shortcuts") {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Image(systemName: "command")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 20)

                            Text("Clean Mode Shortcut")
                                .font(.system(size: 13, weight: .medium))

                            Spacer(minLength: 8)

                            ShortcutKeycap(text: "⌃⌥H")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 38)

                        HairlineDivider().padding(.leading, 40)

                        HStack(spacing: 8) {
                            Image(systemName: "arrow.trianglehead.2.clockwise")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 20)

                            Text("Reload Menu Bar")
                                .font(.system(size: 13, weight: .medium))

                            Spacer(minLength: 8)

                            Button("Reload") {
                                store.reloadMenuBar()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 38)

                        if let error = store.menuBarReloadError {
                            Text(verbatim: error)
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.bottom, 8)
                        }

                        HairlineDivider().padding(.leading, 40)

                        Button {
                            store.openMenuBarSettings()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "menubar.rectangle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)

                                Text("Menu Bar Settings")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)

                                Spacer(minLength: 8)

                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(hoveredRowID == "menubar-settings" ? .primary : .secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: 38)
                            .background(Color.primary.opacity(hoveredRowID == "menubar-settings" ? 0.055 : 0))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredRowID = hovering ? "menubar-settings" : (hoveredRowID == "menubar-settings" ? nil : hoveredRowID)
                        }
                        .animation(.easeOut(duration: 0.15), value: hoveredRowID == "menubar-settings")

                        HairlineDivider().padding(.leading, 40)

                        updateRow
                    }
                }

                settingsSection(title: "About") {
                    VStack(spacing: 0) {
                        linkRow(id: "github", icon: "chevron.left.forwardslash.chevron.right", title: "Project on GitHub", detail: ProjectInfo.repositoryName, url: ProjectInfo.repositoryURL)

                        HairlineDivider().padding(.leading, 40)

                        linkRow(id: "author", icon: "person", title: "Author", detail: ProjectInfo.authorName, url: ProjectInfo.authorURL)

                        HairlineDivider().padding(.leading, 40)

                        linkRow(id: "license", icon: "doc.text", title: "License", detail: "MIT", url: ProjectInfo.licenseURL)
                    }
                }
            }
            .padding(12)

            HairlineDivider()

            HStack {
                Text("ClearBar v\(appVersion)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
                Button("Quit ClearBar") {
                    store.restoreAllSynchronouslyOnQuit()
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func linkRow(id: String, icon: String, title: LocalizedStringKey, detail: String, url: URL) -> some View {
        let isHovered = hoveredRowID == id

        return Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)

                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Text(verbatim: detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isHovered ? .primary : .secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 38)
            .background(Color.primary.opacity(isHovered ? 0.055 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredRowID = hovering ? id : (hoveredRowID == id ? nil : hoveredRowID)
        }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .help(Text(verbatim: url.absoluteString))
    }

    private var updateRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text("Check for Updates")
                    .font(.system(size: 13, weight: .medium))
                if let status = updateStatusLabel {
                    status
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            if case .available(let release) = store.updateState {
                Button("View Release") {
                    store.openReleasePage(release)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Button("Check") {
                    store.checkForUpdates()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.updateState == .checking)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 38)
    }

    private var updateStatusLabel: Text? {
        switch store.updateState {
        case .idle: nil
        case .checking: Text("Checking…")
        case .upToDate: Text("You're up to date")
        case .available(let release): Text("Version \(release.version) is available")
        case .failed(let message): Text(verbatim: message)
        }
    }

    private func settingsSection<Content: View>(title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            content()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                )
        }
    }
}
