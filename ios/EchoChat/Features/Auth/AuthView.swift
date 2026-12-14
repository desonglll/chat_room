import SwiftUI

struct AuthView: View {
    @Environment(AppState.self) private var appState

    enum Mode: Int, CaseIterable {
        case login
        case register

        var title: String {
            switch self {
            case .login: "登录"
            case .register: "注册"
            }
        }
    }

    @State private var mode: Mode = .login
    @State private var username = ""
    @State private var displayName = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var errorShakeCount: CGFloat = 0
    @State private var showServerConfig = false
    @State private var serverOrigin = EchoConfig.serverOrigin

    @FocusState private var focusedField: Field?

    private enum Field {
        case username, displayName, password
    }

    private var canSubmit: Bool {
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return !u.isEmpty && password.count >= 6 && !isSubmitting
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 26) {
                    headerView
                        .padding(.top, 28)

                    Picker("模式", selection: $mode.animation(.spring(response: 0.28, dampingFraction: 0.88))) {
                        ForEach(Mode.allCases, id: \.self) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 24)
                    .onChange(of: mode) { _, _ in
                        Haptics.selection()
                        errorMessage = nil
                    }

                    VStack(spacing: 14) {
                        inputRow(icon: "at") {
                            TextField("用户名 (如 alice)", text: $username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.username)
                                .submitLabel(.next)
                                .focused($focusedField, equals: .username)
                                .onSubmit {
                                    focusedField = mode == .register ? .displayName : .password
                                }
                        }

                        if mode == .register {
                            inputRow(icon: "person") {
                                TextField("显示名称（选填）", text: $displayName)
                                    .textContentType(.name)
                                    .submitLabel(.next)
                                    .focused($focusedField, equals: .displayName)
                                    .onSubmit { focusedField = .password }
                            }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        inputRow(icon: "lock") {
                            Group {
                                if showPassword {
                                    TextField("密码（至少 6 位）", text: $password)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                } else {
                                    SecureField("密码（至少 6 位）", text: $password)
                                }
                            }
                            .textContentType(mode == .login ? .password : .newPassword)
                            .submitLabel(.go)
                            .focused($focusedField, equals: .password)
                            .onSubmit {
                                if canSubmit { Task { await submit() } }
                            }

                            Button {
                                Haptics.selection()
                                showPassword.toggle()
                            } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(showPassword ? "隐藏密码" : "显示密码")
                        }

                        if !password.isEmpty && password.count < 6 {
                            HStack(spacing: 4) {
                                Image(systemName: "info.circle")
                                Text("密码至少需要 6 位字符（还差 \(6 - password.count) 位）")
                                Spacer()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                        }
                    }
                    .padding(.horizontal, 24)
                    .modifier(ShakeEffect(animatableData: errorShakeCount))

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                            .transition(.opacity)
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView()
                                    .tint(.white)
                            }
                            Text(mode == .login ? "登录 Echo" : "创建账号")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .foregroundStyle(.white)
                        .background(
                            canSubmit ? appState.accent.color : Color(UIColor.systemGray3),
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                        )
                    }
                    .buttonStyle(TactilePressButtonStyle(scale: 0.97))
                    .disabled(!canSubmit)
                    .padding(.horizontal, 24)

                    DisclosureGroup("服务器配置", isExpanded: $showServerConfig) {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("https://chat.sd-machine.online", text: $serverOrigin)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .padding(12)
                                .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            HStack {
                                Button("恢复默认") {
                                    serverOrigin = EchoConfig.defaultServerOrigin
                                    EchoConfig.serverOrigin = EchoConfig.defaultServerOrigin
                                    Haptics.selection()
                                }
                                .font(.footnote)

                                Spacer()

                                Button("保存地址") {
                                    EchoConfig.serverOrigin = serverOrigin
                                    serverOrigin = EchoConfig.serverOrigin
                                    Haptics.success()
                                    appState.showToast("已切换服务器地址", icon: "server.rack")
                                }
                                .font(.footnote.weight(.semibold))
                            }
                        }
                        .padding(.top, 8)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 28)
                    .padding(.top, 6)
                }
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
        }
    }

    private var headerView: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [appState.accent.color, appState.accent.color.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 82, height: 82)
                    .shadow(color: appState.accent.color.opacity(0.32), radius: 16, y: 8)

                Image(systemName: "paperplane.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(x: -2, y: 2)
            }

            Text("Echo Chat")
                .font(.largeTitle.weight(.bold))

            Text(mode == .login ? "登录你的账号以同步消息与群组" : "创建全新账号，即刻开始安全私密聊天")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }

    private func inputRow<Content: View>(icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            content()
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Color(UIColor.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func submit() async {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDisplay = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty else { return }

        focusedField = nil
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            let session: AuthSession
            if mode == .login {
                session = try await appState.api.login(username: trimmedUser, password: password)
            } else {
                session = try await appState.api.register(
                    username: trimmedUser,
                    displayName: trimmedDisplay.isEmpty ? trimmedUser : trimmedDisplay,
                    password: password
                )
            }
            await appState.signIn(session: session)
        } catch {
            Haptics.error()
            withAnimation(.easeOut(duration: 0.25)) {
                errorMessage = error.localizedDescription
                errorShakeCount += 1
            }
        }
    }
}
