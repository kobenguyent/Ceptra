import AppKit
import CeptraCore
import Combine
import SwiftUI

/// Rich, Keycloak/OIDC-friendly OAuth 2.0 configuration & live token manager view
/// embedded inside `APIAuthConfigEditorView` (Collection, Folder, and Request levels).
struct APIOAuth2ConfigEditorView: View {
    @EnvironmentObject var appState: AppState

    let config: APIOAuth2Config
    var collectionID: UUID? = nil
    let onChange: (APIOAuth2Config) -> Void

    @State private var isDiscovering: Bool = false
    @State private var discoveryBanner: (text: String, isError: Bool)? = nil
    @State private var showClientSecret: Bool = false
    @State private var showPassword: Bool = false
    @State private var showJWTInspector: Bool = false
    @State private var showAdvancedOptions: Bool = false
    @State private var copiedTokenFeedback: Bool = false
    @State private var nowTick: Date = Date()

    private let expiryTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var tokenBundle: APIOAuth2TokenBundle? {
        appState.oauth2TokenBundle(for: config, collectionID: collectionID)
    }

    private var isFlowRunningForThisConfig: Bool {
        appState.apiOAuth2InProgressConfigID == config.configID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            tokenStatusCard
            oidcDiscoveryCard
            coreConfigurationCard
            advancedDisclosureCard
        }
        .onReceive(expiryTimer) { date in
            if tokenBundle?.expiresAt != nil {
                nowTick = date
            }
        }
    }

    // MARK: - 1. Active Token Status, Quick Actions & JWT Inspector

    private var tokenStatusCard: some View {
        let bundle = tokenBundle
        let remaining = bundle?.remainingSeconds(now: nowTick)
        let isExpired = bundle?.isExpired(skewSeconds: 0, now: nowTick) ?? false
        let inspection = bundle?.inspectJWT(for: config.tokenField)

        let statusColor: Color = {
            if isFlowRunningForThisConfig { return CeptraTheme.cyan }
            guard bundle != nil else { return CeptraTheme.textMuted }
            if isExpired { return CeptraTheme.failure }
            if let r = remaining, r <= 60 { return CeptraTheme.warning }
            return CeptraTheme.success
        }()

        let statusLabel: String = {
            if isFlowRunningForThisConfig { return "AUTHENTICATING" }
            guard bundle != nil else { return "NO TOKEN" }
            if isExpired { return "EXPIRED" }
            if let r = remaining {
                return "ACTIVE · \(formatRemaining(r))"
            }
            return "ACTIVE"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(statusLabel)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(statusColor)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(statusColor.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(statusColor.opacity(0.35), lineWidth: 1))

                if let principal = inspection?.displayPrincipal {
                    HStack(spacing: 4) {
                        Image(systemName: "person.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(CeptraTheme.cyan)
                        Text(principal)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textPrimary)
                            .lineLimit(1)
                    }
                } else if bundle != nil {
                    Text(config.tokenField.displayName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CeptraTheme.textSecondary)
                }

                if config.autoRefresh, bundle?.hasRefreshToken == true {
                    Text("Auto-Refresh")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(CeptraTheme.violet)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CeptraTheme.violet.opacity(0.12), in: Capsule())
                }

                Spacer()

                // Primary Action Buttons
                if isFlowRunningForThisConfig {
                    Button {
                        appState.cancelOAuth2Flow()
                    } label: {
                        Label("Cancel", systemImage: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CeptraTheme.failure)
                    .controlSize(.small)
                } else {
                    Button {
                        appState.startOAuth2TokenFlow(config: config, collectionID: collectionID, forcePromptLogin: false)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: config.grantType.usesBrowser ? "safari.fill" : "key.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(config.grantType.usesBrowser ? (bundle == nil ? "Sign In with Browser" : "Get New Token") : "Fetch Token")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            LinearGradient(
                                colors: [CeptraTheme.cyan, CeptraTheme.accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Live status banner during browser login
            if isFlowRunningForThisConfig, let msg = appState.apiOAuth2StatusMessage {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.cyan)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(CeptraTheme.cyan.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            // Last Error Callout
            if let err = appState.apiOAuth2LastError, !err.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.failure)
                        .padding(.top, 1)
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.failure)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        appState.apiOAuth2LastError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5))
                            .foregroundStyle(CeptraTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(CeptraTheme.failure.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.failure.opacity(0.30), lineWidth: 1))
            }

            // Active Token Secondary Actions & Role Chips
            if let bundle {
                HStack(spacing: 6) {
                    if bundle.hasRefreshToken {
                        Button {
                            appState.refreshOAuth2Token(config: config, collectionID: collectionID)
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isFlowRunningForThisConfig)
                    }

                    if config.grantType.usesBrowser {
                        Button {
                            appState.startOAuth2TokenFlow(config: config, collectionID: collectionID, forcePromptLogin: true)
                        } label: {
                            Label("Switch User", systemImage: "person.2.fill")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isFlowRunningForThisConfig)
                        .help("Prompt identity provider login screen (prompt=login) to sign in as a different user")
                    }

                    Button {
                        let tok = bundle.effectiveToken(for: config.tokenField)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(tok, forType: .string)
                        copiedTokenFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedTokenFeedback = false }
                    } label: {
                        Label(copiedTokenFeedback ? "Copied" : "Copy Token", systemImage: copiedTokenFeedback ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if inspection != nil {
                        Button {
                            withAnimation(.snappy(duration: 0.22)) {
                                showJWTInspector.toggle()
                            }
                        } label: {
                            Label(showJWTInspector ? "Hide JWT" : "Inspect JWT", systemImage: "doc.text.magnifyingglass")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer()

                    if !config.logoutURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            appState.logoutOAuth2Session(config: config, collectionID: collectionID)
                        } label: {
                            Label("IdP Logout", systemImage: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Open IdP end_session_endpoint in browser and clear cached token")
                    }

                    Button {
                        appState.clearOAuth2Token(config: config, collectionID: collectionID)
                    } label: {
                        Text("Clear")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(CeptraTheme.failure)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // Keycloak / OIDC Role Chips Preview
                if let roles = inspection?.roles, !roles.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            Text("ROLES")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(CeptraTheme.textMuted)
                            ForEach(roles.prefix(8), id: \.self) { role in
                                Text(role)
                                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.cyan)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(CeptraTheme.cyan.opacity(0.11), in: Capsule())
                            }
                            if roles.count > 8 {
                                Text("+\(roles.count - 8)")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                        }
                    }
                }

                // Expandable Decoded JWT Claims Drawer
                if showJWTInspector, let jwt = inspection {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            if let alg = jwt.algorithm {
                                jwtMetaTag("alg", alg)
                            }
                            if let iss = jwt.issuer {
                                jwtMetaTag("iss", iss)
                            }
                            if let azp = jwt.authorizedParty {
                                jwtMetaTag("azp", azp)
                            }
                            Spacer()
                        }

                        APISyntaxCodeEditor(
                            text: .constant(jwt.payloadPrettyJSON),
                            language: .json,
                            isEditable: false,
                            fontSize: 11,
                            highlightTemplates: false
                        )
                        .frame(height: 165)
                    }
                    .padding(.top, 4)
                }
            } else if !isFlowRunningForThisConfig {
                Text("Tokens are cached privately outside your Git workspace (Application Support, 0600) and automatically injected into requests.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
            }
        }
        .padding(11)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(CeptraTheme.specularRimGradient, lineWidth: 1)
        )
    }

    // MARK: - 2. OIDC / Keycloak One-Click Discovery

    private var oidcDiscoveryCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(CeptraTheme.cyan)
                Text("OIDC / KEYCLOAK AUTO-DISCOVERY")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(CeptraTheme.textMuted)
                Spacer()
                if let banner = discoveryBanner {
                    Text(banner.text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(banner.isError ? CeptraTheme.failure : CeptraTheme.success)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 8) {
                TextField(
                    "https://keycloak.example.com/realms/my-realm (or {{issuer_url}})",
                    text: Binding(
                        get: { config.issuerURL },
                        set: { var c = config; c.issuerURL = $0; onChange(c) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
                .onSubmit { runOIDCDiscovery() }

                Button {
                    runOIDCDiscovery()
                } label: {
                    HStack(spacing: 5) {
                        if isDiscovering {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 10.5))
                        }
                        Text("Discover")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(CeptraTheme.accent)
                .controlSize(.small)
                .disabled(isDiscovering || config.issuerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Text("Fetches /.well-known/openid-configuration to fill Authorization, Token, and Logout URLs automatically.")
                .font(.system(size: 10))
                .foregroundStyle(CeptraTheme.textMuted)
        }
        .padding(10)
        .background(CeptraTheme.panelBG.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
    }

    // MARK: - 3. Core OAuth 2.0 Fields

    private var coreConfigurationCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Grant Type
            HStack(spacing: 10) {
                fieldLabel("Grant Type")
                Picker("", selection: Binding(
                    get: { config.grantType },
                    set: { var c = config; c.grantType = $0; onChange(c) }
                )) {
                    ForEach(APIOAuth2GrantType.allCases) { grant in
                        Text(grant.displayName).tag(grant)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 260)
                Spacer()
            }

            // Browser Mode (only for browser-based flows)
            if config.grantType.usesBrowser {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        fieldLabel("Browser Mode")
                        Picker("", selection: Binding(
                            get: { config.browserMode },
                            set: { var c = config; c.browserMode = $0; onChange(c) }
                        )) {
                            ForEach(APIOAuth2BrowserMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 420)
                        Spacer()
                    }
                    Text(config.browserMode.hint)
                        .font(.system(size: 10))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .padding(.leading, 128)
                }
            }

            // Client ID
            textRow("Client ID", placeholder: "my-spa-client (or {{client_id}})", text: Binding(
                get: { config.clientID },
                set: { var c = config; c.clientID = $0; onChange(c) }
            ))

            // Optional Client Secret
            HStack(spacing: 10) {
                fieldLabel("Client Secret")
                Group {
                    if showClientSecret {
                        TextField("Optional for public PKCE clients (or {{client_secret}})", text: Binding(
                            get: { config.clientSecret },
                            set: { var c = config; c.clientSecret = $0; onChange(c) }
                        ))
                    } else {
                        SecureField("Optional for public PKCE clients (or {{client_secret}})", text: Binding(
                            get: { config.clientSecret },
                            set: { var c = config; c.clientSecret = $0; onChange(c) }
                        ))
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))

                Button {
                    showClientSecret.toggle()
                } label: {
                    Image(systemName: showClientSecret ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help(showClientSecret ? "Hide Client Secret" : "Reveal Client Secret")
            }

            // Redirect URI + quick presets (browser grants only)
            if config.grantType.usesBrowser {
                VStack(alignment: .leading, spacing: 5) {
                    textRow("Redirect URI", placeholder: APIOAuth2Config.defaultRedirectURI, text: Binding(
                        get: { config.redirectURI },
                        set: { var c = config; c.redirectURI = $0; onChange(c) }
                    ))
                    HStack(spacing: 6) {
                        Text("Presets:")
                            .font(.system(size: 9.5))
                            .foregroundStyle(CeptraTheme.textMuted)
                        redirectPresetChip("127.0.0.1:49200", uri: "http://127.0.0.1:49200/callback")
                        redirectPresetChip("Random Port (:0)", uri: "http://127.0.0.1:0/callback")
                        redirectPresetChip("localhost:3000", uri: "http://localhost:3000/callback")
                        Spacer()
                    }
                    .padding(.leading, 128)
                }
            }

            // Authorization URL
            if config.grantType.usesBrowser {
                textRow("Auth URL", placeholder: "https://keycloak.example.com/realms/.../protocol/openid-connect/auth", text: Binding(
                    get: { config.authorizationURL },
                    set: { var c = config; c.authorizationURL = $0; onChange(c) }
                ))
            }

            // Token URL
            if config.grantType != .implicit {
                textRow("Token URL", placeholder: "https://keycloak.example.com/realms/.../protocol/openid-connect/token", text: Binding(
                    get: { config.tokenURL },
                    set: { var c = config; c.tokenURL = $0; onChange(c) }
                ))
            }

            // Username & Password (only for ROPC Password grant)
            if config.grantType == .password {
                textRow("Username", placeholder: "{{username}}", text: Binding(
                    get: { config.username },
                    set: { var c = config; c.username = $0; onChange(c) }
                ))
                HStack(spacing: 10) {
                    fieldLabel("Password")
                    Group {
                        if showPassword {
                            TextField("{{password}}", text: Binding(
                                get: { config.password },
                                set: { var c = config; c.password = $0; onChange(c) }
                            ))
                        } else {
                            SecureField("{{password}}", text: Binding(
                                get: { config.password },
                                set: { var c = config; c.password = $0; onChange(c) }
                            ))
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                            .font(.system(size: 11))
                            .foregroundStyle(CeptraTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Scopes
            textRow("Scope", placeholder: "openid profile email", text: Binding(
                get: { config.scope },
                set: { var c = config; c.scope = $0; onChange(c) }
            ))
        }
    }

    // MARK: - 4. Advanced Options (Token Injection, Auto-Refresh, Variable Sync, Extra Params)

    private var advancedDisclosureCard: some View {
        DisclosureGroup(isExpanded: $showAdvancedOptions) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    fieldLabel("Use Token")
                    Picker("", selection: Binding(
                        get: { config.tokenField },
                        set: { var c = config; c.tokenField = $0; onChange(c) }
                    )) {
                        ForEach(APIOAuth2TokenField.allCases) { f in
                            Text(f.displayName).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                    Spacer()
                }

                HStack(spacing: 10) {
                    fieldLabel("Add Token To")
                    Picker("", selection: Binding(
                        get: { config.addTokenTo },
                        set: { var c = config; c.addTokenTo = $0; onChange(c) }
                    )) {
                        ForEach(APIKeyLocation.allCases) { loc in
                            Text(loc.displayName).tag(loc)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)

                    if config.addTokenTo == .header {
                        Text("Prefix:")
                            .font(.system(size: 11))
                            .foregroundStyle(CeptraTheme.textMuted)
                        TextField("Bearer", text: Binding(
                            get: { config.headerPrefix },
                            set: { var c = config; c.headerPrefix = $0; onChange(c) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 90)
                    } else {
                        Text("Param:")
                            .font(.system(size: 11))
                            .foregroundStyle(CeptraTheme.textMuted)
                        TextField("access_token", text: Binding(
                            get: { config.queryParamName },
                            set: { var c = config; c.queryParamName = $0; onChange(c) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 120)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    fieldLabel("Client Auth")
                    Picker("", selection: Binding(
                        get: { config.clientAuthMethod },
                        set: { var c = config; c.clientAuthMethod = $0; onChange(c) }
                    )) {
                        ForEach(APIOAuth2ClientAuthMethod.allCases) { m in
                            Text(m.displayName).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 260)
                    Spacer()
                }

                HStack(spacing: 10) {
                    fieldLabel("Auto-Refresh")
                    Toggle("Silently refresh expired tokens using refresh_token before sending requests", isOn: Binding(
                        get: { config.autoRefresh },
                        set: { var c = config; c.autoRefresh = $0; onChange(c) }
                    ))
                    .font(.system(size: 11))
                }

                textRow("Sync Variable", placeholder: "Optional env/collection variable name (e.g. access_token)", text: Binding(
                    get: { config.syncVariableName },
                    set: { var c = config; c.syncVariableName = $0; onChange(c) }
                ))

                textRow("Audience", placeholder: "Optional audience / resource indicator", text: Binding(
                    get: { config.audience },
                    set: { var c = config; c.audience = $0; onChange(c) }
                ))

                textRow("Logout URL", placeholder: "Optional OIDC end_session_endpoint", text: Binding(
                    get: { config.logoutURL },
                    set: { var c = config; c.logoutURL = $0; onChange(c) }
                ))

                textRow("Custom State", placeholder: "Leave blank for automatic CSPRNG state", text: Binding(
                    get: { config.state },
                    set: { var c = config; c.state = $0; onChange(c) }
                ))

                // Extra Auth Query Params (e.g. kc_idp_hint, acr_values, login_hint)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Extra Authorization Query Params (e.g. kc_idp_hint, acr_values)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                        Spacer()
                        Button {
                            var c = config
                            c.extraAuthParams.append(APIKeyValueItem(key: "", value: ""))
                            onChange(c)
                        } label: {
                            Label("Add Param", systemImage: "plus")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    ForEach(config.extraAuthParams) { param in
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(
                                get: { param.isEnabled },
                                set: { enabled in
                                    var c = config
                                    if let idx = c.extraAuthParams.firstIndex(where: { $0.id == param.id }) {
                                        c.extraAuthParams[idx].isEnabled = enabled
                                        onChange(c)
                                    }
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .labelsHidden()

                            TextField("kc_idp_hint", text: Binding(
                                get: { param.key },
                                set: { k in
                                    var c = config
                                    if let idx = c.extraAuthParams.firstIndex(where: { $0.id == param.id }) {
                                        c.extraAuthParams[idx].key = k
                                        onChange(c)
                                    }
                                }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 150)

                            TextField("value", text: Binding(
                                get: { param.value },
                                set: { v in
                                    var c = config
                                    if let idx = c.extraAuthParams.firstIndex(where: { $0.id == param.id }) {
                                        c.extraAuthParams[idx].value = v
                                        onChange(c)
                                    }
                                }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))

                            Button {
                                var c = config
                                c.extraAuthParams.removeAll { $0.id == param.id }
                                onChange(c)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                Text("Advanced Options (Auto-Refresh, Variable Sync, Prefix, Extra Params)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textSecondary)
            }
        }
        .padding(10)
        .background(CeptraTheme.panelBG.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
    }

    // MARK: - Helpers & Discovery Action

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(CeptraTheme.textSecondary)
            .frame(width: 118, alignment: .leading)
    }

    private func textRow(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 10) {
            fieldLabel(label)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
        }
    }

    private func redirectPresetChip(_ title: String, uri: String) -> some View {
        let active = config.redirectURI.trimmingCharacters(in: .whitespacesAndNewlines) == uri
        return Button(title) {
            var c = config
            c.redirectURI = uri
            onChange(c)
        }
        .font(.system(size: 9.5, weight: active ? .semibold : .medium, design: .monospaced))
        .foregroundStyle(active ? CeptraTheme.cyan : CeptraTheme.textSecondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(active ? CeptraTheme.cyan.opacity(0.14) : CeptraTheme.hoverBG, in: Capsule())
        .buttonStyle(.plain)
    }

    private func jwtMetaTag(_ key: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(CeptraTheme.textMuted)
            Text(value)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(CeptraTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(CeptraTheme.hoverBG, in: Capsule())
    }

    private func formatRemaining(_ seconds: Int) -> String {
        if seconds <= 0 { return "expired" }
        let hrs = seconds / 3600
        let mins = (seconds % 3600) / 60
        let secs = seconds % 60
        if hrs > 0 { return "\(hrs)h \(mins)m" }
        if mins > 0 { return "\(mins)m \(secs)s" }
        return "\(secs)s"
    }

    private func runOIDCDiscovery() {
        let issuer = config.issuerURL
        let ctx = appState.oauth2ResolvedContext(forCollectionID: collectionID)
        isDiscovering = true
        discoveryBanner = nil
        Task {
            do {
                let meta = try await APIOAuth2Manager.discoverOIDC(issuerURL: issuer, variables: ctx.variables)
                await MainActor.run {
                    var updated = config
                    updated.authorizationURL = meta.authorizationEndpoint
                    updated.tokenURL = meta.tokenEndpoint
                    if let logout = meta.endSessionEndpoint, !logout.isEmpty {
                        updated.logoutURL = logout
                    }
                    if updated.scope.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !meta.scopesSupported.isEmpty {
                        let preferred = ["openid", "profile", "email"].filter { meta.scopesSupported.contains($0) }
                        if !preferred.isEmpty {
                            updated.scope = preferred.joined(separator: " ")
                        }
                    }
                    onChange(updated)
                    isDiscovering = false
                    discoveryBanner = ("Discovered Auth & Token endpoints", false)
                }
            } catch {
                await MainActor.run {
                    isDiscovering = false
                    discoveryBanner = (error.localizedDescription, true)
                }
            }
        }
    }
}
