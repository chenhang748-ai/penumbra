//
//  PenumbraToolbox.swift
//  Penumbra
//
//  Tool list. Each row opens the existing UIKit screen through
//  PenumbraToolboxBridge.
//

import SwiftUI
import UIKit

enum PenumbraTool: String, CaseIterable, Identifiable {
    case files
    case processes
    case cleaner
    case sysinfo
    case daemons

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files:     return PenumbraL10n.t("File Browser", "文件浏览器")
        case .processes: return PenumbraL10n.t("Process Viewer", "进程查看器")
        case .cleaner:   return PenumbraL10n.t("System Cleanup", "系统清理")
        case .sysinfo:   return PenumbraL10n.t("System Info", "系统信息")
        case .daemons:   return PenumbraL10n.t("Daemon Manager", "守护进程管理")
        }
    }

    var subtitle: String {
        switch self {
        case .files:     return PenumbraL10n.t("Browse files and edit plists", "浏览文件并编辑 plist")
        case .processes: return PenumbraL10n.t("Inspect running processes", "查看当前运行的进程")
        case .cleaner:   return PenumbraL10n.t("Delete crash logs", "删除崩溃日志")
        case .sysinfo:   return PenumbraL10n.t("Battery, storage and kernel status", "电池、存储与内核状态")
        case .daemons:   return PenumbraL10n.t("Turn launchd services off and on", "启用或停用 launchd 服务")
        }
    }

    var symbol: String {
        switch self {
        case .files:     return "folder"
        case .processes: return "list.bullet.rectangle"
        case .cleaner:   return "trash"
        case .sysinfo:   return "info.circle"
        case .daemons:   return "gearshape.2"
        }
    }
}

struct PenumbraLegacyPresentation: Identifiable {
    let id = UUID()
    let controller: UIViewController
}

struct PenumbraToolboxView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var presentedTool: PenumbraTool?
    @State private var legacyPresentation: PenumbraLegacyPresentation?
    @State private var legacyAvailable = false

    var body: some View {
        NavigationStack {
            ZStack {
                PenumbraBackdrop()
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(PenumbraTool.allCases) { tool in
                            toolRow(tool)
                        }
                        if legacyAvailable {
                            legacyRow
                        }
                        Text(PenumbraL10n.t(
                            "Some tools need an active kernel session. Process Viewer works without one.",
                            "部分工具需要先激活内核会话；进程查看器无需激活即可使用。"))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .padding(.top, 6)
                            .padding(.horizontal, 8)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(PenumbraL10n.t("Tools", "工具"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(PenumbraL10n.t("Done", "完成")) {
                        dismiss()
                    }
                }
            }
            .onAppear {
                legacyAvailable = PenumbraToolboxBridge.legacyRootViewController() != nil
            }
            .fullScreenCover(item: $presentedTool) { tool in
                PenumbraToolCover(tool: tool)
            }
            .fullScreenCover(item: $legacyPresentation) { item in
                PenumbraToolHost(legacyController: item.controller)
            }
        }
        .preferredColorScheme(.dark)
        .tint(penumbraTint)
    }

    private func toolRow(_ tool: PenumbraTool) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            presentedTool = tool
        } label: {
            rowLabel(tool.title, subtitle: tool.subtitle, symbol: tool.symbol)
        }
        .buttonStyle(PenumbraGlassButtonStyle())
        .penumbraGlass(cornerRadius: 22, interactive: true)
    }

    private var legacyRow: some View {
        Button {
            guard let legacy = PenumbraToolboxBridge.legacyRootViewController() else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            legacyPresentation = PenumbraLegacyPresentation(controller: legacy)
        } label: {
            rowLabel(PenumbraL10n.t("Packages, Sources & Settings", "软件包、源与设置"),
                     subtitle: PenumbraL10n.t("Cyanide screens not rebuilt here yet",
                                              "尚未重构的 Cyanide 界面"),
                     symbol: "slider.horizontal.3")
        }
        .buttonStyle(PenumbraGlassButtonStyle())
        .penumbraGlass(cornerRadius: 22, interactive: true)
    }

    private func rowLabel(_ title: String, subtitle: String, symbol: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 26)
                .foregroundStyle(penumbraTint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.35))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Hosts a tool screen with a Done bar drawn by SwiftUI below it.
///
/// The bar lives outside the UIKit hierarchy, so a tool screen that rewrites
/// its navigation items cannot remove the way out.
struct PenumbraToolCover: View {
    let tool: PenumbraTool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            PenumbraBackdrop()
            VStack(spacing: 0) {
                PenumbraToolHost(tool: tool)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    dismiss()
                } label: {
                    Text(PenumbraL10n.t("Done", "完成"))
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
                }
                .buttonStyle(PenumbraGlassButtonStyle())
                .penumbraGlass(cornerRadius: 25, tint: penumbraTint.opacity(0.45), interactive: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .preferredColorScheme(.dark)
        .tint(penumbraTint)
    }
}

/// Presents a tool screen (or the legacy tab UI) inside a navigation
/// controller. The tool's own pushes keep working because it is the root of
/// this navigation stack.
struct PenumbraToolHost: UIViewControllerRepresentable {
    let tool: PenumbraTool?
    let legacyController: UIViewController?

    init(tool: PenumbraTool) {
        self.tool = tool
        self.legacyController = nil
    }

    init(legacyController: UIViewController) {
        self.tool = nil
        self.legacyController = legacyController
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let root: UIViewController?
        if let tool = tool {
            root = PenumbraToolboxBridge.makeToolViewController(forIdentifier: tool.rawValue)
        } else {
            root = legacyController
        }
        guard let root = root else { return UIViewController() }

        if legacyController != nil {
            root.title = PenumbraL10n.t("Packages & Settings", "软件包与设置")
        }

        let nav = UINavigationController(rootViewController: root)
        if legacyController != nil {
            // The legacy tab UI brings its own tab bar and per-tab navigation
            // bars, so hide this outer bar instead of stacking two of them.
            nav.setNavigationBarHidden(true, animated: false)
        }

        root.loadViewIfNeeded()
        if legacyController != nil {
            // MainTabBarController installs a Done button on each tab's
            // navigation bar instead of relying on the outer one.
            PenumbraToolboxBridge.setCloseToolboxHandler({ [weak nav] in
                nav?.dismiss(animated: true)
            }, onLegacyRootViewController: root)
        }
        return nav
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
