import BiliCore
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Web QR Code Login modal (`passport.bilibili.com`) with live status polling and manual Cookie import tab.
public struct QRLoginSheet: View {
    @Environment(AppStore.self) private var appStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab = 0
    @State private var qrURL: String?
    @State private var qrKey: String?
    @State private var statusText = "正在获取登录二维码..."
    @State private var isScanned = false
    @State private var isExpired = false
    @State private var errorMessage: String?

    @State private var rawCookieInput = ""
    @State private var isImportingCookie = false

    public init() {}

    public var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Picker("登录方式", selection: $selectedTab) {
                    Text("Bilibili App 扫码").tag(0)
                    Text("导入网页 Cookie").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if selectedTab == 0 {
                    qrLoginBody
                } else {
                    cookieImportBody
                }

                Spacer(minLength: 8)
            }
            .padding(.top, 16)
            .navigationTitle("登录 Bilibili")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .frame(width: 420, height: 470)
        .task(id: selectedTab) {
            if selectedTab == 0 {
                await startQRFlow()
            }
        }
    }

    private var qrLoginBody: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.white)
                    .frame(width: 220, height: 220)
                    .shadow(color: .black.opacity(0.08), radius: 12, y: 4)

                if let qrURL, let qrImage = generateQRCodeImage(from: qrURL) {
                    qrImage
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 192, height: 192)
                        .opacity(isExpired ? 0.25 : 1.0)
                } else {
                    ProgressView()
                }

                if isExpired {
                    Button {
                        Task { await startQRFlow() }
                    } label: {
                        Label("二维码已过期，点击刷新", systemImage: "arrow.clockwise")
                            .biliFont(.callout.weight(.semibold))
                    }
                    .buttonStyle(.glassProminent)
                    .tint(BiliTheme.pink)
                }
            }

            HStack(spacing: 6) {
                if isScanned {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                Text(statusText)
                    .biliFont(.subheadline.weight(.medium))
                    .foregroundStyle(isScanned ? .green : .secondary)
                    .multilineTextAlignment(.center)
            }

            if let errorMessage {
                Text(errorMessage)
                    .biliFont(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }

            Text("打开手机 Bilibili 客户端扫一扫，同步网页端大会员画质、动态、收藏夹与历史记录。")
                .biliFont(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
    }

    private var cookieImportBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("粘贴从浏览器开发者工具复制的 Cookie 请求头（需包含 SESSDATA 与 bili_jct）：")
                .biliFont(.caption)
                .foregroundStyle(.secondary)

            TextEditor(text: $rawCookieInput)
                .font(.system(.caption, design: .monospaced))
                .frame(height: 150)
                .padding(8)
                .background(BiliTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))

            if let errorMessage {
                Text(errorMessage)
                    .biliFont(.caption)
                    .foregroundStyle(.red)
            }

            Button {
                Task { await importCookie() }
            } label: {
                if isImportingCookie {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text("验证并保存 Cookie")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.glassProminent)
            .tint(BiliTheme.pink)
            .disabled(rawCookieInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImportingCookie)
        }
        .padding(.horizontal)
    }

    private func startQRFlow() async {
        errorMessage = nil
        isExpired = false
        isScanned = false
        statusText = "正在生成网页登录二维码..."

        do {
            let gen = try await appStore.authService.generateQRCode()
            qrURL = gen.url
            qrKey = gen.qrcode_key
            statusText = "请使用手机 Bilibili App 扫描二维码"

            while !Task.isCancelled && selectedTab == 0 {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let key = qrKey else { return }
                let poll = try await appStore.authService.pollQRCode(qrcodeKey: key)
                switch poll.status {
                case .waitingScan:
                    statusText = "请使用手机 Bilibili App 扫描二维码"
                case .scannedWaitingConfirm:
                    isScanned = true
                    statusText = "已扫描！请在手机端点击「确认登录」"
                case .expired:
                    isExpired = true
                    statusText = "二维码已过期"
                    return
                case .success:
                    statusText = "登录成功，正在同步账号信息..."
                    await appStore.refreshAccountState()
                    appStore.showToast("欢迎回来，\(appStore.currentUser?.uname ?? "小伙伴")")
                    dismiss()
                    return
                case .unknown(_, let msg):
                    statusText = msg.isEmpty ? "等待扫码..." : msg
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importCookie() async {
        isImportingCookie = true
        errorMessage = nil
        defer { isImportingCookie = false }
        do {
            let nav = try await appStore.authService.importCookies(rawCookieInput)
            if nav.isLogin {
                await appStore.refreshAccountState()
                appStore.showToast("登录成功：\(nav.uname ?? "")")
                dismiss()
            } else {
                errorMessage = "Cookie 无效或已过期，请确认包含最新的 SESSDATA。"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func generateQRCodeImage(from string: String) -> Image? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }

        return Image(nsImage: NSImage(cgImage: cgImage, size: NSSize(width: 200, height: 200)))
    }
}
