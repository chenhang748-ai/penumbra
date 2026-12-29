//
//  PenumbraHome.swift
//  Penumbra
//
//  Liquid Glass home screen: kernel session controls, tweak toggles, tools
//  and the activity log.
//

import SwiftUI
import UIKit
import Combine

@objc(PenumbraHomeHost)
final class PenumbraHomeHost: NSObject {
    @objc static func makeViewController() -> UIViewController {
        let host = UIHostingController(rootView: PenumbraHomeView())
        host.view.backgroundColor = .black
        host.modalPresentationStyle = .fullScreen
        return host
    }
}

enum PenumbraL10n {
    static let isChinese: Bool = {
        let lang = (Locale.preferredLanguages.first ?? "en").lowercased()
        return lang.hasPrefix("zh")
    }()

    static func t(_ en: String, _ zh: String) -> String {
        isChinese ? zh : en
    }
}

// MARK: - Style

let penumbraTint = Color(red: 0.38, green: 0.62, blue: 1.0)

/// Dark backdrop with soft colour fields behind the glass.
struct PenumbraBackdrop: View {
    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.04, blue: 0.07)
            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(Color(red: 0.16, green: 0.36, blue: 0.95).opacity(0.55))
                        .frame(width: geo.size.width * 0.95, height: geo.size.width * 0.95)
                        .blur(radius: 90)
                        .offset(x: -geo.size.width * 0.30, y: -geo.size.height * 0.30)
                    Circle()
                        .fill(Color(red: 0.10, green: 0.62, blue: 0.72).opacity(0.36))
                        .frame(width: geo.size.width * 0.85, height: geo.size.width * 0.85)
                        .blur(radius: 100)
                        .offset(x: geo.size.width * 0.35, y: geo.size.height * 0.28)
                    Circle()
                        .fill(Color(red: 0.42, green: 0.24, blue: 0.86).opacity(0.30))
                        .frame(width: geo.size.width * 0.70, height: geo.size.width * 0.70)
                        .blur(radius: 110)
                        .offset(x: geo.size.width * 0.02, y: geo.size.height * 0.04)
                }
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// System Liquid Glass on iOS 26+, frosted material below.
struct PenumbraGlass: ViewModifier {
    var cornerRadius: CGFloat = 22
    var tint: Color?
    var interactive = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            let glass: Glass = {
                let base = tint.map { Glass.regular.tint($0) } ?? Glass.regular
                return interactive ? base.interactive() : base
            }()
            content.glassEffect(glass, in: shape)
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if let tint { shape.fill(tint.opacity(0.35)) }
                    }
                }
                .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.8))
        }
    }
}

extension View {
    func penumbraGlass(cornerRadius: CGFloat = 22, tint: Color? = nil,
                       interactive: Bool = false) -> some View {
        modifier(PenumbraGlass(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }
}

struct PenumbraGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

// MARK: - Model

final class PenumbraModel: ObservableObject {
    @Published var active = false
    @Published var busy = false
    @Published var supported = true
    @Published var machine = "—"
    @Published var build = "—"
    @Published var hasProfile = false
    @Published var kernelBase = "—"
    @Published var kernelSlide = "—"
    @Published var autoActivate = false
    @Published var lines: [String] = []

    init() {
        refresh()
    }

    func refresh() {
        machine = PenumbraManager.machineIdentifier()
        build = PenumbraManager.osBuild()
        supported = PenumbraManager.isVulnerableIOS()
        hasProfile = PenumbraManager.matchedProfile() != nil
        active = PenumbraManager.isActivated()
        kernelBase = PenumbraManager.kernelBaseText()
        kernelSlide = PenumbraManager.kernelSlideText()
        autoActivate = PenumbraManager.autoActivate()
    }

    func append(_ text: String) {
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(part)
            if !line.isEmpty { lines.append(line) }
        }
        if lines.count > 200 {
            lines.removeFirst(lines.count - 200)
        }
    }

    func clearLog() {
        lines.removeAll()
    }

    func activate() {
        guard !busy else { return }
        busy = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        append(PenumbraL10n.t("Activating kernel access…", "正在激活内核访问…"))
        PenumbraManager.activate(progress: { [weak self] line in
            DispatchQueue.main.async { self?.append(line) }
        }, completion: { [weak self] ok, message in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                if !message.isEmpty { self.append(message) }
                self.refresh()
                UINotificationFeedbackGenerator()
                    .notificationOccurred(ok ? .success : .error)
            }
        })
    }

    func applyTweaks() {
        guard active else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        PenumbraManager.applyInjection { [weak self] message in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !message.isEmpty { self.append(message) }
                self.refresh()
            }
        }
    }

    func deactivate() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        PenumbraManager.deactivate()
        append(PenumbraL10n.t("Closing the session…", "正在关闭会话…"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self else { return }
            self.refresh()
            self.append(PenumbraL10n.t("Session closed.", "会话已关闭。"))
        }
    }

    func setAuto(_ on: Bool) {
        autoActivate = on
        PenumbraManager.setAutoActivate(on)
    }

    // Hidden borrowed-root probe (long press the "Penumbra" title).
    func probeBorrowedRoot(name: String) {
        guard active else {
            append(PenumbraL10n.t("Activate kernel access before the borrowed-root probe.",
                                  "请先激活内核访问，再用借根探针。"))
            return
        }
        guard !busy else { return }
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        busy = true
        append("BR probe → \(target)")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let message = BRProbeDaemonUID(target)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                self.append(message)
                self.refresh()
            }
        }
    }

    func probeBorrowedRootSpawn(name: String) {
        guard active else {
            append(PenumbraL10n.t("Activate kernel access before the borrowed-root probe.",
                                  "请先激活内核访问，再用借根探针。"))
            return
        }
        guard !busy else { return }
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        busy = true
        append("BR spawn → \(target)")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let message = BRProbeDaemonSpawn(target, "/bin/sh",
                                             ["-c", "id > /private/var/tmp/br_uid_test.txt 2>&1"])
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                self.append(message)
                self.refresh()
            }
        }
    }
}

// MARK: - Home

struct PenumbraHomeView: View {
    @StateObject private var model = PenumbraModel()
    @State private var showToolbox = false
    @State private var legacyPresentation: PenumbraLegacyPresentation?
    @State private var showBorrowedRootProbe = false
    @State private var borrowedRootTarget = "dtdeviceinfod"

    var body: some View {
        NavigationStack {
            ZStack {
                PenumbraBackdrop()
                ScrollView {
                    VStack(spacing: 14) {
                        header
                        activationArea
                        statusCard
                        if model.active {
                            kernelCard
                        }
                        manageArea
                        autoActivateRow
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        PenumbraLogView(model: model)
                    } label: {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .accessibilityLabel(PenumbraL10n.t("Log", "日志"))
                }
            }
            .fullScreenCover(isPresented: $showToolbox) {
                PenumbraToolboxView()
            }
            .fullScreenCover(item: $legacyPresentation) { item in
                PenumbraToolHost(legacyController: item.controller)
            }
            .onAppear { model.refresh() }
            .onReceive(NotificationCenter.default.publisher(
                for: NSNotification.Name.PenumbraManagerAutoActivateDidFinish)) { note in
                if let message = note.userInfo?["message"] as? String, !message.isEmpty {
                    model.append(message)
                }
                model.refresh()
            }
            .alert("借根测试（隐藏）", isPresented: $showBorrowedRootProbe) {
                TextField("目标进程名", text: $borrowedRootTarget)
                Button("getuid") {
                    model.probeBorrowedRoot(name: borrowedRootTarget)
                }
                Button("spawn id → /private/var/tmp/br_uid_test.txt") {
                    model.probeBorrowedRootSpawn(name: borrowedRootTarget)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("Duo RemoteCall 调目标进程 getuid()，期望 uid=0（目标需 uid=0 且无沙盒）。")
            }
        }
        .preferredColorScheme(.dark)
        .tint(penumbraTint)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Penumbra")
                    .font(.system(.largeTitle).weight(.bold))
                    .onLongPressGesture(minimumDuration: 1.5) {
                        showBorrowedRootProbe = true
                    }
                Text(PenumbraL10n.t("Semi-jailbreak · iOS 27", "半越狱 · iOS 27"))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Circle()
                    .fill(model.active ? Color.green : Color.white.opacity(0.4))
                    .frame(width: 8, height: 8)
                Text(model.active
                     ? PenumbraL10n.t("Active", "已激活")
                     : PenumbraL10n.t("Inactive", "未激活"))
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .penumbraGlass(cornerRadius: 16)
        }
        .padding(.top, 2)
    }

    // MARK: Activation

    private var activationArea: some View {
        VStack(spacing: 10) {
            Button {
                model.activate()
            } label: {
                HStack(spacing: 9) {
                    if model.busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: model.active ? "bolt.shield.fill" : "bolt.shield")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    Text(activateTitle).font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
            }
            .buttonStyle(PenumbraGlassButtonStyle())
            .penumbraGlass(cornerRadius: 27, tint: penumbraTint.opacity(0.45), interactive: true)
            .disabled(model.busy || !model.supported || !model.hasProfile)
            .opacity(model.supported && model.hasProfile ? 1 : 0.45)

            HStack(spacing: 10) {
                Button {
                    model.applyTweaks()
                } label: {
                    Label(PenumbraL10n.t("Apply Tweaks", "应用插件"),
                          systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                }
                .buttonStyle(PenumbraGlassButtonStyle())
                .penumbraGlass(cornerRadius: 23, interactive: true)
                .disabled(model.busy || !model.active)
                .opacity(model.active ? 1 : 0.45)

                Button(role: .destructive) {
                    model.deactivate()
                } label: {
                    Label(PenumbraL10n.t("Close", "关闭"),
                          systemImage: "xmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                }
                .buttonStyle(PenumbraGlassButtonStyle())
                .penumbraGlass(cornerRadius: 23, interactive: true)
                .disabled(model.busy)
                .opacity(model.busy ? 0.45 : 1)
            }
        }
    }

    private var activateTitle: String {
        if model.busy { return PenumbraL10n.t("Activating…", "正在激活…") }
        return model.active
            ? PenumbraL10n.t("Activate Again", "重新激活")
            : PenumbraL10n.t("Activate", "激活")
    }

    // MARK: Cards

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            infoRow(PenumbraL10n.t("Device", "设备"), model.machine)
            divider
            infoRow(PenumbraL10n.t("iOS build", "系统版本"), model.build)
            divider
            infoRow(PenumbraL10n.t("Kernel access", "内核访问"),
                    model.active
                    ? PenumbraL10n.t("Active", "已激活")
                    : PenumbraL10n.t("Inactive", "未激活"),
                    valueColor: model.active ? .green : .white.opacity(0.55))
            if let note = compatibilityNote {
                divider
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(PenumbraL10n.t(
                "Kernel access lasts until you close the session or restart the device.",
                "内核访问持续到关闭会话或重启设备为止。"))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .penumbraGlass(cornerRadius: 26)
    }

    private var kernelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            infoRow(PenumbraL10n.t("Base", "内核基址"), model.kernelBase, mono: true)
            divider
            infoRow(PenumbraL10n.t("Slide", "KASLR 偏移"), model.kernelSlide, mono: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .penumbraGlass(cornerRadius: 26)
    }

    private var manageArea: some View {
        VStack(spacing: 10) {
            NavigationLink {
                PenumbraTweaksView(model: model)
            } label: {
                rowLabel(PenumbraL10n.t("Tweaks", "插件"), systemImage: "wand.and.stars")
            }
            .buttonStyle(PenumbraGlassButtonStyle())
            .penumbraGlass(cornerRadius: 22, interactive: true)

            Button {
                showToolbox = true
            } label: {
                rowLabel(PenumbraL10n.t("Tools", "工具"), systemImage: "wrench.and.screwdriver")
            }
            .buttonStyle(PenumbraGlassButtonStyle())
            .penumbraGlass(cornerRadius: 22, interactive: true)

            Button {
                openLegacy()
            } label: {
                rowLabel(PenumbraL10n.t("Packages & Settings", "软件包与设置"),
                         systemImage: "shippingbox")
            }
            .buttonStyle(PenumbraGlassButtonStyle())
            .penumbraGlass(cornerRadius: 22, interactive: true)
        }
    }

    private var autoActivateRow: some View {
        HStack {
            Text(PenumbraL10n.t("Activate on Launch", "启动时自动激活"))
                .font(.body.weight(.medium))
            Spacer()
            Toggle("", isOn: Binding(get: { model.autoActivate },
                                     set: { model.setAuto($0) }))
                .labelsHidden()
                .tint(penumbraTint)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 52)
        .penumbraGlass(cornerRadius: 22)
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.10))
            .frame(height: 1)
    }

    private func infoRow(_ title: String, _ value: String,
                         valueColor: Color = .white, mono: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.62))
            Spacer()
            Text(value)
                .font(mono ? .system(.subheadline, design: .monospaced) : .subheadline)
                .foregroundStyle(valueColor)
        }
    }

    private func rowLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 24)
            Text(title)
                .font(.body.weight(.medium))
            Spacer()
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 52)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var compatibilityNote: String? {
        if !model.supported {
            return PenumbraL10n.t(
                "This iOS version is not supported. Penumbra needs iOS 27.0–27.2.1.",
                "此系统版本不受支持，需要 iOS 27.0–27.2.1。")
        }
        if !model.hasProfile {
            return PenumbraL10n.t(
                "No kernel profile for \(model.machine) on build \(model.build).",
                "缺少 \(model.machine) / \(model.build) 的内核 profile。")
        }
        return nil
    }

    private func openLegacy() {
        guard let legacy = PenumbraToolboxBridge.legacyRootViewController() else {
            model.append(PenumbraL10n.t("The settings panel is not available right now.",
                                        "当前无法打开设置界面。"))
            return
        }
        legacyPresentation = PenumbraLegacyPresentation(controller: legacy)
    }
}

// MARK: - Native tweaks screen

struct PenumbraTweakItem: Identifiable {
    let key: String
    let title: String
    let subtitle: String
    let symbol: String
    var id: String { key }
}

extension PenumbraTweakItem {
    static let all: [PenumbraTweakItem] = [
        PenumbraTweakItem(
            key: "AppSwitcherGridEnabled",
            title: PenumbraL10n.t("App Switcher Grid", "应用切换器网格"),
            subtitle: PenumbraL10n.t("Show apps in a grid instead of a card stack.",
                                     "以网格而不是卡片堆叠显示应用。"),
            symbol: "square.grid.2x2"),
        PenumbraTweakItem(
            key: "DSDisableAppLibrary",
            title: PenumbraL10n.t("Disable App Library", "停用 App 资源库"),
            subtitle: PenumbraL10n.t("Remove the App Library pages.",
                                     "移除 App 资源库页面。"),
            symbol: "square.grid.3x3"),
        PenumbraTweakItem(
            key: "DSDisableIconFlyIn",
            title: PenumbraL10n.t("Disable Icon Fly-In", "停用图标飞入"),
            subtitle: PenumbraL10n.t("Stop icons flying in when the Home Screen appears.",
                                     "主屏幕出现时图标不再飞入。"),
            symbol: "arrow.up.left.and.arrow.down.right"),
        PenumbraTweakItem(
            key: "DSHideNewAppDots",
            title: PenumbraL10n.t("Hide New App Dots", "隐藏新应用圆点"),
            subtitle: PenumbraL10n.t("Hide the blue dot next to newly installed apps.",
                                     "隐藏新安装应用旁的蓝色圆点。"),
            symbol: "app.badge"),
        PenumbraTweakItem(
            key: "DSZeroWakeAnimation",
            title: PenumbraL10n.t("Zero Wake Animation", "关闭唤醒动画"),
            subtitle: PenumbraL10n.t("Skip the wake animation.", "跳过唤醒动画。"),
            symbol: "moon.zzz"),
        PenumbraTweakItem(
            key: "DSZeroBacklightFade",
            title: PenumbraL10n.t("Zero Backlight Fade", "关闭背光渐变"),
            subtitle: PenumbraL10n.t("Skip the backlight fade.", "跳过背光渐变。"),
            symbol: "sun.max"),
        PenumbraTweakItem(
            key: "DSDoubleTapToLock",
            title: PenumbraL10n.t("Double-Tap to Lock", "双击锁定"),
            subtitle: PenumbraL10n.t("Double-tap the Home Screen to lock the device.",
                                     "双击主屏幕锁定设备。"),
            symbol: "lock"),
        PenumbraTweakItem(
            key: "SBCHideLabels",
            title: PenumbraL10n.t("Hide Icon Labels", "隐藏图标名称"),
            subtitle: PenumbraL10n.t("Hide app names on the Home Screen and Dock.",
                                     "隐藏主屏幕与 Dock 中的应用名称。"),
            symbol: "textformat"),
        PenumbraTweakItem(
            key: "DSDragCoefficientEnabled",
            title: PenumbraL10n.t("Drag Coefficient", "拖拽系数"),
            subtitle: PenumbraL10n.t("Adjust how far icons move while dragging.",
                                     "调整拖拽图标时的移动幅度。"),
            symbol: "dial.medium"),
        PenumbraTweakItem(
            key: "LockedPreviewsEnabled",
            title: PenumbraL10n.t("Locked App Previews", "锁定应用预览"),
            subtitle: PenumbraL10n.t("Show notification previews for locked apps.",
                                     "为受保护的应用显示通知预览。"),
            symbol: "eye"),
        PenumbraTweakItem(
            key: "SwitcherAutoCloseEnabled",
            title: PenumbraL10n.t("Auto-Close Switcher Cards", "自动关闭切换器卡片"),
            subtitle: PenumbraL10n.t("Remove the App Switcher card of an app when it quits.",
                                     "应用退出时移除其切换器卡片。"),
            symbol: "rectangle.stack.badge.minus")
    ]
}

struct PenumbraTweaksView: View {
    @ObservedObject var model: PenumbraModel
    @State private var enabled: [String: Bool] = [:]
    @State private var applied: [String: Bool] = [:]

    var body: some View {
        ZStack {
            PenumbraBackdrop()
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(PenumbraTweakItem.all) { item in
                        toggleRow(item)
                    }
                    Text(PenumbraL10n.t(
                        "Toggle tweaks, then tap Apply Tweaks. Changes last until the device restarts.",
                        "打开或关闭插件后点击“应用插件”。更改持续到重启设备为止。"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .padding(.top, 6)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 100)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(PenumbraL10n.t("Tweaks", "插件"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            applyBar
        }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name("SettingsActionsDidCompleteNotification"))) { _ in
            reload()
        }
    }

    private func toggleRow(_ item: PenumbraTweakItem) -> some View {
        Toggle(isOn: Binding(get: { enabled[item.key] ?? false },
                             set: { setEnabled($0, for: item) })) {
            HStack(spacing: 12) {
                Image(systemName: item.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 26)
                    .foregroundStyle(penumbraTint)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.body.weight(.medium))
                        if applied[item.key] == true {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                                .accessibilityLabel(PenumbraL10n.t("Applied", "已应用"))
                        }
                    }
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(penumbraTint)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .penumbraGlass(cornerRadius: 22)
    }

    private var applyBar: some View {
        Button {
            model.applyTweaks()
        } label: {
            HStack(spacing: 8) {
                if model.busy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "wand.and.stars")
                }
                Text(model.active
                     ? PenumbraL10n.t("Apply Tweaks", "应用插件")
                     : PenumbraL10n.t("Activate on Home to Apply", "请先在主页激活"))
                    .font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        }
        .buttonStyle(PenumbraGlassButtonStyle())
        .penumbraGlass(cornerRadius: 25, tint: penumbraTint.opacity(model.active ? 0.45 : 0),
                       interactive: model.active)
        .disabled(!model.active || model.busy)
        .opacity(model.active ? 1 : 0.55)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func reload() {
        var values: [String: Bool] = [:]
        var marks: [String: Bool] = [:]
        for item in PenumbraTweakItem.all {
            values[item.key] = PenumbraToolboxBridge.settingEnabled(forKey: item.key)
            marks[item.key] = PenumbraToolboxBridge.settingApplied(forKey: item.key)
        }
        enabled = values
        applied = marks
    }

    private func setEnabled(_ on: Bool, for item: PenumbraTweakItem) {
        enabled[item.key] = on
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        PenumbraToolboxBridge.setSettingEnabled(on, forKey: item.key)
        model.append(PenumbraL10n.t(
            "[Tweak] \(item.title): \(on ? "on" : "off") — tap Apply Tweaks to run.",
            "[插件] \(item.title)：\(on ? "已开启" : "已关闭")，点击“应用插件”生效。"))
    }
}

// MARK: - Log

struct PenumbraLogView: View {
    @ObservedObject var model: PenumbraModel

    var body: some View {
        ZStack {
            PenumbraBackdrop()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if model.lines.isEmpty {
                            Text(PenumbraL10n.t("No output yet.", "暂无输出。"))
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        ForEach(Array(model.lines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(lineColor(line))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .penumbraGlass(cornerRadius: 22)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .onChange(of: model.lines) { lines in
                    guard let last = lines.indices.last else { return }
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
        .navigationTitle(PenumbraL10n.t("Log", "日志"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(PenumbraL10n.t("Clear", "清空")) {
                    model.clearLog()
                }
                .disabled(model.lines.isEmpty)
            }
        }
    }

    private func lineColor(_ line: String) -> Color {
        let upper = line.uppercased()
        if line.hasPrefix("[-]") || upper.contains("FAIL") || upper.contains("ERROR") {
            return .red
        }
        if line.hasPrefix("[+]") || upper.contains("PASS") || upper.contains("READY") {
            return .green
        }
        return .white.opacity(0.86)
    }
}
