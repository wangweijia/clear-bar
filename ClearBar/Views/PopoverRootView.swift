import AppKit
import SwiftUI

struct PopoverRootView: View {
    @Bindable var store: ClearBarStore
    @Environment(\.dismiss) private var dismiss

    @State private var isShowingSettings = false
    @State private var isCleanModeHovered = false
    @State private var isSettingsHovered = false

    var body: some View {
        ZStack(alignment: .top) {
            if isShowingSettings {
                SettingsView(store: store) {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        isShowingSettings = false
                    }
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)
                ))
            } else {
                mainPage
                    .transition(.asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
            }
        }
        .frame(width: 344)
        .clipped()
        .environment(\.locale, store.languageMode.locale)
        .preferredColorScheme(preferredColorScheme)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: isShowingSettings)
        .onAppear {
            store.hasEverOpenedPopover = true
            store.isEphemeralIntentLaunch = false
            store.applyAppearance()
            store.refresh()
        }
        .onDisappear {
            isShowingSettings = false
        }
    }

    private var preferredColorScheme: ColorScheme? {
        switch store.themeMode {
        case .auto: nil
        case .light: .light
        case .dark: .dark
        }
    }

    // MARK: - Main Page

    private var mainPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerView
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)

            if !store.hasFullDiskAccess {
                HairlineDivider()
                fullDiskAccessBanner
                    .padding(12)
            } else {
                cleanModeCard
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)

                if store.pendingRestoreSnapshotCount > 0 && !store.isCleanMode {
                    unrestoredSnapshotBanner
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }

                if let error = store.errorMessage {
                    errorBanner(error)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }

                modeSwitchBar
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)

                AppListSectionView(store: store)

                HairlineDivider()

                quietFooterStrip
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Header

    private var headerView: some View {
        HStack(spacing: 8) {
            Image("BrandLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)

            Text("ClearBar")
                .font(.system(size: 14, weight: .semibold))

            Spacer()

            Button {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    isShowingSettings = true
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSettingsHovered ? .primary : .secondary)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(isSettingsHovered ? 0.08 : 0))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { isSettingsHovered = $0 }
            .animation(.easeOut(duration: 0.15), value: isSettingsHovered)
            .help("Settings")
        }
    }

    // MARK: - Clean Mode Card

    private var cleanModeCard: some View {
        let pinned = store.pinnedItems
        let pinnedNames = store.pinnedAppNames
        let visiblePinned = Array(pinned.prefix(4))
        let overflowCount = max(0, pinned.count - visiblePinned.count)

        let helpMessage: String = {
            if store.runningIssueCount > 0 {
                return L10n.string("\(store.runningIssueCount) running app(s) have a path mismatch and may not hide in Clean Mode. Switch to All Apps to fix them.")
            }
            if pinnedNames.isEmpty {
                return L10n.string("Hide all third-party icons and ClearBar. Press ⌃⌥H or reopen ClearBar to restore.")
            }
            let formatter = ListFormatter()
            formatter.locale = store.languageMode.locale
            let joined = formatter.string(from: pinnedNames) ?? pinnedNames.joined(separator: ", ")
            return L10n.string("Pinned in Clean Mode: \(joined). All other icons will hide. Press ⌃⌥H or reopen ClearBar to restore.")
        }()

        return Button {
            dismiss()
            store.enterCleanMode()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isCleanModeHovered ? .primary : .secondary)

                    Text("Clean Mode")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    if store.runningIssueCount > 0 {
                        Text("\(store.runningIssueCount) issues")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                    }

                    Spacer(minLength: 4)

                    ShortcutKeycap(text: "⌃⌥H")
                }

                HStack(spacing: 8) {
                    if pinned.isEmpty {
                        Text("Hide all icons. Pin apps below to keep them.")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    } else {
                        Text("Keep pinned apps and hide the rest")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        HStack(spacing: 4) {
                            HStack(spacing: -4) {
                                ForEach(Array(visiblePinned.enumerated()), id: \.element.id) { index, item in
                                    Image(nsImage: item.loadIcon())
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 20, height: 20)
                                        .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                                        .zIndex(Double(index))
                                }
                            }

                            if overflowCount > 0 {
                                Text("+\(overflowCount)")
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .frame(minHeight: 20)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(isCleanModeHovered ? 0.085 : 0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(isCleanModeHovered ? 0.12 : 0.07), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isCleanModeHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isCleanModeHovered)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: pinned.map(\.bundleID))
        .help(helpMessage)
    }

    // MARK: - Mode Switch & Footer

    private var modeSwitchBar: some View {
        Picker("", selection: $store.filterMode) {
            Text("Quick Peek (\(store.hiddenRunningCount))").tag(AppFilterMode.hidden)
            Text("All Apps (\(store.allTrackedCount))").tag(AppFilterMode.all)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .monospacedDigit()
        .frame(maxWidth: .infinity)
    }

    private var quietFooterStrip: some View {
        HStack(spacing: 8) {
            if store.filterMode == .hidden {
                Menu {
                    ForEach(AutoRehideOption.allCases) { option in
                        Button {
                            store.autoRehide = option
                        } label: {
                            if store.autoRehide == option {
                                Label(option.localizedKey, systemImage: "checkmark")
                            } else {
                                Text(option.localizedKey)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                            .font(.system(size: 11))
                        Text(store.autoRehide.localizedKey)
                            .font(.system(size: 11))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Change how long temporarily shown icons stay visible")

                Spacer(minLength: 4)

                Text("Running apps only")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            } else {
                Text("Changes sync with System Settings")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("\(store.allRunningCount) running")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
    }

    // MARK: - Banners

    private func errorBanner(_ error: String) -> some View {
        Text(error)
            .font(.system(size: 11))
            .foregroundStyle(.red)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var unrestoredSnapshotBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.accentColor)
            Text("\(store.pendingRestoreSnapshotCount) icons were hidden in Clean Mode")
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .monospacedDigit()
            Spacer()
            Button("Restore") {
                store.exitCleanMode()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var fullDiskAccessBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Full Disk Access Required", systemImage: "lock.shield")
                .font(.system(size: 13, weight: .semibold))

            Text("macOS stores Menu Bar app switches in a protected system file. Quit and reopen ClearBar after granting access.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error = store.errorMessage {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button("Open Privacy Settings") {
                    store.openFullDiskAccessSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Relaunch ClearBar") {
                    store.relaunchSelf()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.top, 4)
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct HairlineDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

/// 统一的快捷键按键帽样式（Clean Mode 卡片与设置页共用）
struct ShortcutKeycap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
    }
}
