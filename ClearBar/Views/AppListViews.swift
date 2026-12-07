import AppKit
import SwiftUI

struct AppListSectionView: View {
    @Bindable var store: ClearBarStore
    @State private var hoveredBundleID: String?

    var body: some View {
        if store.filterMode == .hidden {
            let runningHidden = store.peekableHiddenItems
            if runningHidden.isEmpty {
                emptyStateView(message: "No hidden running apps")
            } else {
                peekListView(running: runningHidden)
            }
        } else {
            let running = store.allRunningItems
            let notRunning = store.allNotRunningItems
            if running.isEmpty && notRunning.isEmpty {
                emptyStateView(message: "No menu bar apps found")
            } else {
                manageListView(running: running, notRunning: notRunning)
            }
        }
    }

    // MARK: - Quick Peek List

    private func peekListView(running: [TrackedAppItem]) -> some View {
        let activePeek = running.filter { store.temporarilyShownBundleIDs.contains($0.bundleID) }
        let restingHidden = running.filter { !store.temporarilyShownBundleIDs.contains($0.bundleID) }

        return TimelineView(.periodic(from: .now, by: 1.0)) { context in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 2) {
                    if !activePeek.isEmpty {
                        HStack {
                            Text("Shown Temporarily (\(activePeek.count))")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .monospacedDigit()
                            Spacer()
                            Button("Hide All") {
                                store.hideAllTemporarilyShown()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                        .padding(.bottom, 4)

                        ForEach(activePeek) { item in
                            peekRow(item, isTempShown: true, now: context.date)
                        }
                    }

                    if !restingHidden.isEmpty {
                        HStack {
                            Text("Hidden (\(restingHidden.count))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, activePeek.isEmpty ? 4 : 12)
                        .padding(.bottom, 4)

                        ForEach(restingHidden) { item in
                            peekRow(item, isTempShown: false, now: context.date)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .frame(height: peekListHeight(
                activeCount: activePeek.count,
                hiddenCount: restingHidden.count
            ))
        }
    }

    private func peekRow(_ item: TrackedAppItem, isTempShown: Bool, now: Date) -> some View {
        let isBusy = store.busyBundleID == item.bundleID
        let isHovered = hoveredBundleID == item.bundleID

        return HStack(spacing: 8) {
            Button {
                guard !isBusy else { return }
                store.toggleVisibility(for: item)
            } label: {
                HStack(spacing: 8) {
                    Image(nsImage: item.loadIcon())
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 26, height: 26)
                        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let issue = item.issue {
                            issueSubtitle(issue)
                        } else if isTempShown {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 5, height: 5)
                                Text(peekCountdownText(for: item.bundleID, at: now))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.accentColor)
                                    .monospacedDigit()
                            }
                        }
                    }

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 44)
            } else if isTempShown {
                Button("Hide") {
                    store.setVisibility(false, for: item)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            } else {
                HStack(spacing: 6) {
                    if let issue = item.issue {
                        Button("Fix") {
                            store.confirmAndFix(item)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .controlSize(.mini)
                        .help(issue.helpText)
                    }

                    Button {
                        store.setVisibility(true, for: item, temporary: true)
                    } label: {
                        if isHovered {
                            Text("Show")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.primary.opacity(0.09))
                                )
                        } else {
                            Image(systemName: "eye")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .frame(width: 28, height: 22)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(L10n.string("Temporarily show \(item.name) in the menu bar"))
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBackground(isTempShown: isTempShown, hasIssue: item.issue != nil, isHovered: isHovered))
        )
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .onHover { hovering in
            hoveredBundleID = hovering ? item.bundleID : (hoveredBundleID == item.bundleID ? nil : hoveredBundleID)
        }
        .contextMenu { rowContextMenu(for: item) }
    }

    // MARK: - All Apps List

    private func manageListView(running: [TrackedAppItem], notRunning: [TrackedAppItem]) -> some View {
        let sortedRunning = running.sorted { lhs, rhs in
            let lHasIssue = lhs.issue != nil
            let rHasIssue = rhs.issue != nil
            if lHasIssue != rHasIssue { return lHasIssue && !rHasIssue }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(spacing: 2) {
                if !sortedRunning.isEmpty {
                    HStack {
                        Text("Running (\(sortedRunning.count))")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 4)
                    .padding(.bottom, 4)

                    ForEach(sortedRunning) { item in
                        manageRow(item)
                    }
                }

                if !notRunning.isEmpty {
                    notRunningSectionHeader(count: notRunning.count)
                    ForEach(notRunning) { item in
                        manageRow(item)
                            .opacity(0.65)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .frame(height: manageListHeight(runningCount: sortedRunning.count, notRunningCount: notRunning.count))
    }

    private func manageRow(_ item: TrackedAppItem) -> some View {
        let isShown = item.isAllowed || store.temporarilyShownBundleIDs.contains(item.bundleID)
        let isPinned = store.isPinned(item.bundleID)
        let isBusy = store.busyBundleID == item.bundleID
        let isHovered = hoveredBundleID == item.bundleID

        return HStack(spacing: 8) {
            Button {
                guard !isBusy else { return }
                store.setVisibility(!isShown, for: item, temporary: false)
            } label: {
                HStack(spacing: 8) {
                    Image(nsImage: item.loadIcon())
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 26, height: 26)
                        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let issue = item.issue {
                            issueSubtitle(issue)
                        }
                    }

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 34)
            } else {
                HStack(spacing: 6) {
                    if let issue = item.issue {
                        Button("Fix") {
                            store.confirmAndFix(item)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .controlSize(.mini)
                        .help(issue.helpText)
                    }

                    if isPinned || isHovered {
                        Button {
                            store.togglePinned(for: item)
                        } label: {
                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isPinned ? Color.accentColor : .secondary)
                                .frame(width: 24, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isPinned ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07))
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(isPinned
                              ? L10n.string("Unpin from Clean Mode")
                              : L10n.string("Keep visible in Clean Mode"))
                    }

                    Toggle("", isOn: Binding(
                        get: { isShown },
                        set: { newValue in
                            store.setVisibility(newValue, for: item, temporary: false)
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBackground(isTempShown: false, hasIssue: item.issue != nil, isHovered: isHovered))
        )
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .onHover { hovering in
            hoveredBundleID = hovering ? item.bundleID : (hoveredBundleID == item.bundleID ? nil : hoveredBundleID)
        }
        .contextMenu { rowContextMenu(for: item) }
    }

    // MARK: - Shared Helpers

    private func emptyStateView(message: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "menubar.rectangle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Open Menu Bar Settings") {
                store.openMenuBarSettings()
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private func notRunningSectionHeader(count: Int) -> some View {
        HStack {
            Text("Not Running (\(count))")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func issueSubtitle(_ issue: TrackedAppIssue) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Text(issue.shortLabel)
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .lineLimit(1)
        }
        .help(issue.helpText)
    }

    @ViewBuilder
    private func rowContextMenu(for item: TrackedAppItem) -> some View {
        Button {
            store.togglePinned(for: item)
        } label: {
            Label(
                store.isPinned(item.bundleID)
                    ? L10n.string("Unpin from Clean Mode")
                    : L10n.string("Keep visible in Clean Mode"),
                systemImage: store.isPinned(item.bundleID) ? "pin.slash" : "pin"
            )
        }

        // 修复只针对系统记录异常的条目；正常应用的右键菜单只保留「钉住」
        if item.isRunning, item.issue != nil {
            Button {
                store.confirmAndFix(item)
            } label: {
                Label("Fix & Relaunch App", systemImage: "wrench.and.screwdriver")
            }
        }
    }

    private func peekCountdownText(for bundleID: String, at now: Date) -> String {
        if let seconds = store.remainingSeconds(for: bundleID, at: now) {
            return L10n.string("Hiding in \(seconds)s")
        }
        return L10n.string("Temporarily shown")
    }

    private func peekListHeight(activeCount: Int, hiddenCount: Int) -> CGFloat {
        let activeHeight = CGFloat(activeCount) * 46 + (activeCount > 0 ? 28 : 0)
        let hiddenHeight = CGFloat(hiddenCount) * 42 + (hiddenCount > 0 ? 28 : 0)
        let total = activeHeight + hiddenHeight + 12
        return min(max(total, 132), 340)
    }

    private func manageListHeight(runningCount: Int, notRunningCount: Int) -> CGFloat {
        let runningHeader: CGFloat = runningCount > 0 ? 24 : 0
        let notRunningHeader: CGFloat = notRunningCount > 0 ? 32 : 0
        let total = CGFloat(runningCount) * 42 + runningHeader + CGFloat(notRunningCount) * 42 + notRunningHeader + 12
        return min(max(total, 140), 340)
    }

    private func rowBackground(isTempShown: Bool, hasIssue: Bool, isHovered: Bool) -> Color {
        if isTempShown {
            return Color.accentColor.opacity(isHovered ? 0.16 : 0.11)
        }
        if hasIssue {
            return Color.orange.opacity(isHovered ? 0.13 : 0.07)
        }
        return isHovered ? Color.primary.opacity(0.065) : .clear
    }
}
