#!/usr/bin/env bash
# Apply our customization to a fresh checkout of ruattd/swihomo.
# Usage: bash customize.sh <path-to-swihomo-checkout>
set -euo pipefail

ROOT="${1:?usage: customize.sh <swihomo-checkout>}"
cd "$ROOT"

# Bundle IDs: com.swihomo.client -> com.yaku.clash (extension keeps .PacketTunnel suffix)
perl -pi -e 's/com\.swihomo\.client\.PacketTunnel/com.yaku.clash.PacketTunnel/g; s/com\.swihomo\.client/com.yaku.clash/g' \
  Swihomo.xcodeproj/project.pbxproj \
  Swihomo/Services/TunnelController.swift

# Display name: Swihomo -> Clash
perl -pi -e 's/INFOPLIST_KEY_CFBundleDisplayName = Swihomo;/INFOPLIST_KEY_CFBundleDisplayName = Clash;/g' \
  Swihomo.xcodeproj/project.pbxproj

# iOS entitlements: packet-tunnel only (drop iCloud so bought VPN certs can sign)
cat > Swihomo/Swihomo-iOS.entitlements <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.networking.networkextension</key>
	<array>
		<string>packet-tunnel-provider</string>
	</array>
</dict>
</plist>
EOF

# Fix launch crash without iCloud entitlement: CKContainer(identifier:) throws
# an ObjC exception at ProfileSyncEngine init when the app has no iCloud
# container entitlement. Make it computed so it is only created if iCloud
# sync actually runs (off by default).
perl -pi -e 's/private let container = CKContainer\(identifier: "iCloud\.com\.swihomo\.client"\)/private var container: CKContainer { CKContainer(identifier: "iCloud.com.swihomo.client") }/' \
  Swihomo/Services/ProfileSyncEngine.swift
grep -q 'private var container: CKContainer' Swihomo/Services/ProfileSyncEngine.swift || { echo "ERROR: CloudKit patch did not apply"; exit 1; }

# Derive tunnel extension ID from the app's own bundle ID so re-signing tools
# that change the bundle ID do not break the tunnel lookup.
perl -pi -e 's/static let providerBundleIdentifier = "com\.yaku\.clash\.PacketTunnel"/static var providerBundleIdentifier: String { (Bundle.main.bundleIdentifier ?? "com.yaku.clash") + ".PacketTunnel" }/' \
  Swihomo/Services/TunnelController.swift
grep -q 'static var providerBundleIdentifier' Swihomo/Services/TunnelController.swift || { echo "ERROR: provider ID patch did not apply"; exit 1; }

# UI / import / editor enhancements (see patch script below)
python3 <<'PYEOF'
#!/usr/bin/env python3
# UI / import / editor enhancements, applied by customize.sh to upstream Swihomo.
import pathlib, sys

def patch(path, pairs):
    p = pathlib.Path(path)
    s = p.read_text()
    for old, new in pairs:
        if old not in s:
            print(f"ERROR: anchor not found in {path}:\n{old[:200]}")
            sys.exit(1)
        s = s.replace(old, new, 1)
    p.write_text(s)
    print(f"patched {path}")

def append(path, text):
    p = pathlib.Path(path)
    s = p.read_text()
    if "ClashCustom" in s:
        print(f"ERROR: {path} already patched")
        sys.exit(1)
    p.write_text(s + text)
    print(f"appended {path}")

# ---------------------------------------------------------------- ProfilesView
patch("Swihomo/App/Views/ProfilesView.swift", [
    # imports for pasteboard
    ("""import Foundation
import SwiftUI
import UniformTypeIdentifiers
""",
     """import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
"""),
    # macOS remote prefill state
    ("""#if os(macOS)
    @State private var showingRemoteSheet = false
#endif
""",
     """#if os(macOS)
    @State private var showingRemoteSheet = false
    @State private var remotePrefillURL: URL?
#endif
"""),
    # clipboard import action
    ("""    var body: some View {
        EditorPageHost(path: $editorPath, content: {
""",
     """    private func importFromClipboard() {
        switch ClipboardProfileImport.parse(ClipboardText.read()) {
        case .remote(let url):
#if os(iOS)
            openEditor(.remoteProfileAdd(prefilledURL: url))
#else
            remotePrefillURL = url
            showingRemoteSheet = true
#endif
        case .local(let contents):
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH:mm"
            let name = String(localized: "profiles.import.clipboard.namePrefix")
                + " " + formatter.string(from: Date())
            Task { await model.addLocalProfile(name: name, contents: contents) }
        case .failure(let message):
            model.errorMessage = message
        }
    }

    var body: some View {
        EditorPageHost(path: $editorPath, content: {
"""),
    # empty state quick actions
    ("""                if model.snapshot.profiles.isEmpty {
                    ContentUnavailableView(
                        LocalizedStringKey("profiles.empty"),
                        systemImage: "doc.badge.plus",
                        description: Text(LocalizedStringKey("profiles.empty.description"))
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
""",
     """                if model.snapshot.profiles.isEmpty {
                    VStack(spacing: 18) {
                        ContentUnavailableView(
                            LocalizedStringKey("profiles.empty"),
                            systemImage: "doc.badge.plus",
                            description: Text(LocalizedStringKey("profiles.empty.description"))
                        )
                        HStack(spacing: 12) {
                            Button {
#if os(iOS)
                                openEditor(.remoteProfileAdd(prefilledURL: nil))
#else
                                remotePrefillURL = nil
                                showingRemoteSheet = true
#endif
                            } label: {
                                Label("profiles.empty.importSubscription", systemImage: "link.badge.plus")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.indigo)
                            Button {
                                importFromClipboard()
                            } label: {
                                Label("profiles.import.clipboard", systemImage: "doc.on.clipboard")
                            }
                            .buttonStyle(.bordered)
                            .tint(.indigo)
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
"""),
    # toolbar call sites pass clipboard action
    ("""                    AnyView(ProfilesToolbarContent(
                        showingRemoteSheet: $showingRemoteSheet,
                        showingImporter: $showingImporter
                    ))
""",
     """                    AnyView(ProfilesToolbarContent(
                        showingRemoteSheet: $showingRemoteSheet,
                        showingImporter: $showingImporter,
                        onClipboardImport: importFromClipboard
                    ))
"""),
    ("""                    ProfilesToolbarContent(
                        openEditor: openEditor,
                        showingImporter: $showingImporter
                    )
""",
     """                    ProfilesToolbarContent(
                        openEditor: openEditor,
                        showingImporter: $showingImporter,
                        onClipboardImport: importFromClipboard
                    )
"""),
    # multi-file import
    ("""        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.text, .data],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result,
                  let url = urls.first else { return }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasAccess { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let contents = try String(contentsOf: url, encoding: .utf8)
                Task { await model.addLocalProfile(name: url.deletingPathExtension().lastPathComponent, contents: contents) }
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
""",
     """        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.text, .data],
            allowsMultipleSelection: true
        ) { result in
            guard case let .success(urls) = result, !urls.isEmpty else { return }
            var imported: [(name: String, contents: String)] = []
            var failures: [String] = []
            for url in urls {
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if hasAccess { url.stopAccessingSecurityScopedResource() }
                }
                do {
                    let contents = try String(contentsOf: url, encoding: .utf8)
                    imported.append((url.deletingPathExtension().lastPathComponent, contents))
                } catch {
                    failures.append(url.lastPathComponent)
                }
            }
            Task {
                for item in imported {
                    await model.addLocalProfile(name: item.name, contents: item.contents)
                }
                if !failures.isEmpty {
                    model.errorMessage = String(localized: "profiles.import.files.failed")
                        + " " + failures.joined(separator: ", ")
                }
            }
        }
"""),
    # macOS sheet uses prefill
    ("""            RemoteProfileSheet(prefilledURL: nil) { name, url, customUserAgent in
""",
     """            RemoteProfileSheet(prefilledURL: remotePrefillURL) { name, url, customUserAgent in
"""),
    # toolbar struct: clipboard menu item
    ("""    @Binding var showingImporter: Bool

    var body: some View {
""",
     """    @Binding var showingImporter: Bool
    let onClipboardImport: () -> Void

    var body: some View {
"""),
    ("""        Menu {
            Button { showingImporter = true } label: {
                Label("profiles.import", systemImage: "doc.badge.plus")
            }
""",
     """        Menu {
            Button { onClipboardImport() } label: {
                Label("profiles.import.clipboard", systemImage: "doc.on.clipboard")
            }
            Button { showingImporter = true } label: {
                Label("profiles.import", systemImage: "doc.badge.plus")
            }
"""),
    # subscription usage progress bar
    ("""                    HStack(spacing: 7) {
                        Label("common.subscription", systemImage: "chart.pie.fill")
                        Spacer()
                        subscriptionSummary(subscriptionInfo, display: subscriptionDisplay)
                            .lineLimit(1)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
""",
     """                    HStack(spacing: 7) {
                        Label("common.subscription", systemImage: "chart.pie.fill")
                        Spacer()
                        subscriptionSummary(subscriptionInfo, display: subscriptionDisplay)
                            .lineLimit(1)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                    if let fraction = subscriptionInfo.usageFraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(
                                fraction > 0.9 ? Color.red
                                    : fraction > 0.7 ? Color.orange
                                    : Color.indigo
                            )
                    }
"""),
])

# ------------------------------------------------------- ProfileContentEditor
patch("Swihomo/App/Views/ProfilesView.swift", [
    ("""    @State private var contents = ""
    @State private var originalContents = ""
    @State private var isLoading = true
""",
     """    @State private var contents = ""
    @State private var originalContents = ""
    @State private var isLoading = true
    @State private var validationMessage: String?
    @State private var showingValidation = false
    @State private var validationAllowsSave = false

    private var stats: ProfileYAMLTools.Stats {
        ProfileYAMLTools.stats(contents)
    }

    private func save() {
        Task {
            if await model.saveProfileContents(contents, for: profile) {
                dismiss()
            }
        }
    }

    private func attemptSave() {
        let issues = ProfileYAMLTools.issues(contents)
        if issues.isEmpty {
            save()
        } else {
            validationMessage = issues.joined(separator: "\\n")
            validationAllowsSave = true
            showingValidation = true
        }
    }

    private func runValidation() {
        let issues = ProfileYAMLTools.issues(contents)
        validationMessage = issues.isEmpty
            ? String(localized: "editor.validate.ok")
            : issues.joined(separator: "\\n")
        validationAllowsSave = false
        showingValidation = true
    }

    private func insertSnippet(_ snippet: String) {
        if !contents.isEmpty, !contents.hasSuffix("\\n") {
            contents += "\\n"
        }
        contents += snippet
    }
"""),
    ("""        Group {
            if isLoading {
                ProgressView {
                    Text("common.loading") + Text(verbatim: " \\(profile.name)")
                }
            } else {
                MultilineCodeEditor(
                    text: $contents,
                    language: .yaml,
                    minHeight: 360,
                    releasesResourcesOnDisappear: true
                )
            }
        }
""",
     """        Group {
            if isLoading {
                ProgressView {
                    Text("common.loading") + Text(verbatim: " \\(profile.name)")
                }
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 14) {
                        Label("\\(stats.lines)", systemImage: "text.alignleft")
                        Label("\\(stats.proxies)", systemImage: "server.rack")
                        Label("\\(stats.groups)", systemImage: "square.grid.2x2")
                        Label("\\(stats.rules)", systemImage: "list.bullet.rectangle")
                        Spacer()
                        Text("editor.stats.hint")
                            .foregroundStyle(.tertiary)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.indigo.opacity(0.07))
                    Divider()
                    MultilineCodeEditor(
                        text: $contents,
                        language: .yaml,
                        minHeight: 360,
                        releasesResourcesOnDisappear: true
                    )
                }
            }
        }
        .alert(
            LocalizedStringKey("editor.validate.title"),
            isPresented: $showingValidation
        ) {
            if validationAllowsSave {
                Button("editor.validate.saveAnyway", role: .destructive) { save() }
                Button("editor.validate.back", role: .cancel) {}
            } else {
                Button("common.done", role: .cancel) {}
            }
        } message: {
            Text(verbatim: validationMessage ?? "")
        }
"""),
    ("""            ToolbarItem(placement: .confirmationAction) {
                Button("common.save") {
                    Task {
                        if await model.saveProfileContents(contents, for: profile) {
                            dismiss()
                        }
                    }
                }
                .disabled(isLoading || contents == originalContents)
            }
        }
        .task {
            guard let text = await model.profileContents(profile) else {
""",
     """            ToolbarItemGroup(placement: .automatic) {
                Menu {
                    Button {
                        insertSnippet(ProfileYAMLTools.proxySnippet)
                    } label: {
                        Label("editor.snippet.proxy", systemImage: "server.rack")
                    }
                    Button {
                        insertSnippet(ProfileYAMLTools.groupSnippet)
                    } label: {
                        Label("editor.snippet.group", systemImage: "square.grid.2x2")
                    }
                    Button {
                        insertSnippet(ProfileYAMLTools.ruleSnippet)
                    } label: {
                        Label("editor.snippet.rule", systemImage: "list.bullet.rectangle")
                    }
                } label: {
                    Label("editor.snippet", systemImage: "text.badge.plus")
                }
                .disabled(isLoading)
                Button {
                    runValidation()
                } label: {
                    Label("editor.validate", systemImage: "checkmark.shield")
                }
                .disabled(isLoading)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("common.save") {
                    attemptSave()
                }
                .disabled(isLoading || contents == originalContents)
            }
        }
        .task {
            guard let text = await model.profileContents(profile) else {
"""),
])

# ---------------------------------------------------------- RemoteProfileSheet
patch("Swihomo/App/Views/ProfilesView.swift", [
    ("""                    TextField(text: $address, prompt: Text(verbatim: SharedText.subscriptionURLPlaceholder)) {
                        Text(verbatim: SharedText.subscriptionURLPlaceholder)
                    }
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .address)
                #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                #endif
""",
     """                    HStack(spacing: 8) {
                        TextField(text: $address, prompt: Text(verbatim: SharedText.subscriptionURLPlaceholder)) {
                            Text(verbatim: SharedText.subscriptionURLPlaceholder)
                        }
                            .textFieldStyle(.roundedBorder)
                            .focused($focusedField, equals: .address)
                    #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                    #endif
                        Button {
                            if let pasted = ClipboardText.read()?
                                .trimmingCharacters(in: .whitespacesAndNewlines),
                               !pasted.isEmpty {
                                address = pasted
                                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                   let host = URL(string: pasted)?.host {
                                    name = host
                                }
                            }
                        } label: {
                            Label("profiles.paste", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(.bordered)
                        .tint(.indigo)
                        if !address.isEmpty {
                            Button {
                                address = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("profiles.clear"))
                        }
                    }
"""),
])

# ------------------------------------------------------------------ HomeView
patch("Swihomo/App/Views/HomeView.swift", [
    ('                    Text("Swihomo")', '                    Text("Clash")'),
    ('        .navigationTitle("Swihomo")', '        .navigationTitle("Clash")'),
    ('"Configure Swihomo for this device"', '"Configure Clash for this device"'),
    # connected glow on the connection card
    ("""                Image(systemName: model.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(model.isConnected ? .green : .secondary)
                    .frame(width: 44, height: 44)
                    .background(
                        (model.isConnected ? Color.green : Color.gray).opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
""",
     """                Image(systemName: model.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(
                        model.isConnected
                            ? AnyShapeStyle(LinearGradient(
                                colors: [.indigo, .cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                            : AnyShapeStyle(Color.secondary)
                    )
                    .frame(width: 44, height: 44)
                    .background(
                        (model.isConnected ? Color.indigo : Color.gray).opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
"""),
    ("""            .padding(16)
            // Reserve the trailing lane for the overlaid switch.
            .padding(.trailing, 52)
            .contentShape(Rectangle())
            .liquidGlassCard(interactive: true)
""",
     """            .padding(16)
            // Reserve the trailing lane for the overlaid switch.
            .padding(.trailing, 52)
            .contentShape(Rectangle())
            .background {
                if model.isConnected {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.indigo.opacity(0.20), Color.cyan.opacity(0.16)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
            .liquidGlassCard(interactive: true)
            .shadow(
                color: model.isConnected ? Color.indigo.opacity(0.35) : .clear,
                radius: model.isConnected ? 14 : 0,
                y: model.isConnected ? 5 : 0
            )
            .animation(.snappy, value: model.isConnected)
"""),
])

# --------------------------------------------------------------- ContentView
patch("Swihomo/App/ContentView.swift", [
    ('            case .home: "Swihomo"', '            case .home: "Clash"'),
    ("""            .navigationTitle(compactTab.titleKey)
""",
     """            .tint(.indigo)
            .navigationTitle(compactTab.titleKey)
"""),
])

# ----------------------------------------------------------------- AppTheme
append("Swihomo/App/Views/Shared/AppTheme.swift", """

// ClashCustom: brand gradient (indigo -> cyan) shared by home/profile UI.
extension Color {
    static var clashBrandGradient: LinearGradient {
        LinearGradient(
            colors: [.indigo, .cyan],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
""")

# ------------------------------------------------- appended import/edit logic
append("Swihomo/App/Views/ProfilesView.swift", r'''

// MARK: - ClashCustom: clipboard import + YAML tools

enum ClipboardText {
    static func read() -> String? {
#if os(iOS)
        UIPasteboard.general.string
#elseif os(macOS)
        NSPasteboard.general.string(forType: .string)
#else
        nil
#endif
    }
}

enum ClipboardProfileImport {
    enum Result {
        case remote(URL)
        case local(String)
        case failure(String)
    }

    private static let nodeSchemes = ["ss://", "trojan://", "vless://", "hysteria2://", "hy2://"]

    static func parse(_ raw: String?) -> Result {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return .failure(String(localized: "profiles.import.clipboard.empty"))
        }
        if !text.contains("\n"),
           let url = URL(string: text),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           url.host != nil {
            return .remote(url)
        }
        if let yaml = clashYAML(from: text) {
            return .local(yaml)
        }
        // base64-encoded subscription body (YAML or node links)
        if let decoded = decodeBase64(text) {
            if let yaml = clashYAML(from: decoded) {
                return .local(yaml)
            }
            if let yaml = yamlFromNodeLinks(decoded) {
                return .local(yaml)
            }
        }
        if let yaml = yamlFromNodeLinks(text) {
            return .local(yaml)
        }
        return .failure(String(localized: "profiles.import.clipboard.unrecognized"))
    }

    private static func clashYAML(from text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let hasSection = lines.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("proxies:") || trimmed.hasPrefix("proxy-groups:")
                || trimmed.hasPrefix("proxy-providers:")
        }
        return hasSection ? text : nil
    }

    private static func decodeBase64(_ text: String) -> String? {
        var candidate = text
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard candidate.count >= 16 else { return nil }
        let remainder = candidate.count % 4
        if remainder != 0 {
            candidate += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: candidate),
              let decoded = String(data: data, encoding: .utf8),
              decoded.contains("://") || decoded.contains("proxies:") else {
            return nil
        }
        return decoded
    }

    private static func yamlFromNodeLinks(_ text: String) -> String? {
        let links = text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in nodeSchemes.contains { line.lowercased().hasPrefix($0) } }
        guard !links.isEmpty else { return nil }

        var proxies: [String] = []
        var names: [String] = []
        for link in links {
            guard let proxy = proxyYAML(from: link) else { continue }
            var name = proxy.name
            var suffix = 2
            while names.contains(name) {
                name = "\(proxy.name) \(suffix)"
                suffix += 1
            }
            names.append(name)
            proxies.append(proxy.yaml.replacingOccurrences(
                of: "name: \(yamlQuoted(proxy.name))",
                with: "name: \(yamlQuoted(name))",
                options: [],
                range: proxy.yaml.range(of: "name: \(yamlQuoted(proxy.name))")
            ))
        }
        guard !proxies.isEmpty else { return nil }

        let nameList = names.map { "      - \(yamlQuoted($0))" }.joined(separator: "\n")
        return """
        mode: rule
        log-level: info
        ipv6: true
        proxies:
        \(proxies.joined(separator: "\n"))
        proxy-groups:
          - name: '自动选择'
            type: url-test
            url: 'https://www.gstatic.com/generate_204'
            interval: 300
            tolerance: 50
            proxies:
        \(nameList)
          - name: '手动选择'
            type: select
            proxies:
              - '自动选择'
              - 'DIRECT'
        \(nameList)
        rules:
          - 'GEOIP,LAN,DIRECT,no-resolve'
          - 'MATCH,手动选择'
        """
    }

    private static func yamlQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    private struct ParsedProxy {
        let name: String
        let yaml: String
    }

    private static func proxyYAML(from link: String) -> ParsedProxy? {
        let lower = link.lowercased()
        if lower.hasPrefix("ss://") { return shadowsocks(link) }
        if lower.hasPrefix("trojan://") { return trojan(link) }
        if lower.hasPrefix("vless://") { return vless(link) }
        if lower.hasPrefix("hysteria2://") || lower.hasPrefix("hy2://") { return hysteria2(link) }
        return nil
    }

    private static func fragmentName(_ components: URLComponents?, fallback: String) -> String {
        if let fragment = components?.fragment?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !fragment.isEmpty {
            return fragment
        }
        return fallback
    }

    private static func queryItems(_ components: URLComponents?) -> [String: String] {
        var result: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            result[item.name.lowercased()] = item.value ?? ""
        }
        return result
    }

    private static func shadowsocks(_ link: String) -> ParsedProxy? {
        var rest = String(link.dropFirst("ss://".count))
        var name = "Shadowsocks"
        if let hashIndex = rest.firstIndex(of: "#") {
            let fragment = String(rest[rest.index(after: hashIndex)...])
            if let decoded = fragment.removingPercentEncoding,
               !decoded.trimmingCharacters(in: .whitespaces).isEmpty {
                name = decoded
            }
            rest = String(rest[..<hashIndex])
        }
        if let queryIndex = rest.firstIndex(of: "?") {
            rest = String(rest[..<queryIndex])
        }
        // Legacy form: whole payload is base64(method:password@host:port)
        if !rest.contains("@"), let decoded = decodeBase64Loose(rest) {
            rest = decoded
        }
        guard let atIndex = rest.lastIndex(of: "@") else { return nil }
        var userinfo = String(rest[..<atIndex])
        let hostPort = String(rest[rest.index(after: atIndex)...])
        if !userinfo.contains(":"), let decoded = decodeBase64Loose(userinfo) {
            userinfo = decoded
        }
        guard let colonIndex = userinfo.firstIndex(of: ":") else { return nil }
        let method = String(userinfo[..<colonIndex])
        let password = String(userinfo[userinfo.index(after: colonIndex)...])
            .removingPercentEncoding ?? String(userinfo[userinfo.index(after: colonIndex)...])
        guard let (host, port) = splitHostPort(hostPort), !method.isEmpty else { return nil }
        let yaml = """
          - name: \(yamlQuoted(name))
            type: ss
            server: \(yamlQuoted(host))
            port: \(port)
            cipher: \(yamlQuoted(method))
            password: \(yamlQuoted(password))
            udp: true
        """
        return ParsedProxy(name: name, yaml: yaml)
    }

    private static func trojan(_ link: String) -> ParsedProxy? {
        guard let components = URLComponents(string: link),
              let host = components.host, let port = components.port else { return nil }
        let password = components.password ?? components.user ?? ""
        let query = queryItems(components)
        let name = fragmentName(components, fallback: "Trojan")
        var lines = [
            "  - name: \(yamlQuoted(name))",
            "    type: trojan",
            "    server: \(yamlQuoted(host))",
            "    port: \(port)",
            "    password: \(yamlQuoted(password))",
            "    udp: true",
        ]
        if let sni = query["sni"] ?? query["peer"], !sni.isEmpty {
            lines.append("    sni: \(yamlQuoted(sni))")
        }
        if query["allowinsecure"] == "1" || query["allowinsecure"] == "true" {
            lines.append("    skip-cert-verify: true")
        }
        return ParsedProxy(name: name, yaml: lines.joined(separator: "\n"))
    }

    private static func hysteria2(_ link: String) -> ParsedProxy? {
        guard let components = URLComponents(string: link),
              let host = components.host, let port = components.port else { return nil }
        let password = components.password ?? components.user ?? ""
        let query = queryItems(components)
        let name = fragmentName(components, fallback: "Hysteria2")
        var lines = [
            "  - name: \(yamlQuoted(name))",
            "    type: hysteria2",
            "    server: \(yamlQuoted(host))",
            "    port: \(port)",
            "    password: \(yamlQuoted(password))",
        ]
        if let sni = query["sni"], !sni.isEmpty {
            lines.append("    sni: \(yamlQuoted(sni))")
        }
        if query["insecure"] == "1" || query["insecure"] == "true" {
            lines.append("    skip-cert-verify: true")
        }
        return ParsedProxy(name: name, yaml: lines.joined(separator: "\n"))
    }

    private static func vless(_ link: String) -> ParsedProxy? {
        guard let components = URLComponents(string: link),
              let host = components.host, let port = components.port,
              let uuid = components.user, !uuid.isEmpty else { return nil }
        let query = queryItems(components)
        let name = fragmentName(components, fallback: "VLESS")
        let security = (query["security"] ?? "").lowercased()
        let network = (query["type"] ?? "tcp").lowercased()
        var lines = [
            "  - name: \(yamlQuoted(name))",
            "    type: vless",
            "    server: \(yamlQuoted(host))",
            "    port: \(port)",
            "    uuid: \(yamlQuoted(uuid))",
            "    udp: true",
        ]
        if security == "tls" || security == "reality" {
            lines.append("    tls: true")
        }
        if let sni = query["sni"], !sni.isEmpty {
            lines.append("    servername: \(yamlQuoted(sni))")
        }
        if let flow = query["flow"], !flow.isEmpty {
            lines.append("    flow: \(yamlQuoted(flow))")
        }
        if let fingerprint = query["fp"], !fingerprint.isEmpty {
            lines.append("    client-fingerprint: \(yamlQuoted(fingerprint))")
        }
        if security == "reality" {
            lines.append("    reality-opts:")
            if let publicKey = query["pbk"], !publicKey.isEmpty {
                lines.append("      public-key: \(yamlQuoted(publicKey))")
            }
            if let shortID = query["sid"], !shortID.isEmpty {
                lines.append("      short-id: \(yamlQuoted(shortID))")
            }
        }
        switch network {
        case "ws":
            lines.append("    network: ws")
            lines.append("    ws-opts:")
            lines.append("      path: \(yamlQuoted(query["path"] ?? "/"))")
            if let hostHeader = query["host"], !hostHeader.isEmpty {
                lines.append("      headers:")
                lines.append("        Host: \(yamlQuoted(hostHeader))")
            }
        case "grpc":
            lines.append("    network: grpc")
            lines.append("    grpc-opts:")
            lines.append("      grpc-service-name: \(yamlQuoted(query["servicename"] ?? ""))")
        case "tcp", "":
            break
        default:
            lines.append("    network: \(yamlQuoted(network))")
        }
        return ParsedProxy(name: name, yaml: lines.joined(separator: "\n"))
    }

    private static func splitHostPort(_ value: String) -> (String, Int)? {
        if value.hasPrefix("["), let close = value.firstIndex(of: "]") {
            let host = String(value[value.index(after: value.startIndex)..<close])
            let rest = value[value.index(after: close)...]
            guard rest.hasPrefix(":"), let port = Int(rest.dropFirst()) else { return nil }
            return (host, port)
        }
        guard let colon = value.lastIndex(of: ":"),
              let port = Int(value[value.index(after: colon)...]) else { return nil }
        return (String(value[..<colon]), port)
    }

    private static func decodeBase64Loose(_ text: String) -> String? {
        var candidate = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = candidate.count % 4
        if remainder != 0 {
            candidate += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: candidate) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

enum ProfileYAMLTools {
    struct Stats {
        var lines = 0
        var proxies = 0
        var groups = 0
        var rules = 0
    }

    static let proxySnippet = """
    proxies:
      - name: '新节点'
        type: ss
        server: example.com
        port: 8388
        cipher: aes-128-gcm
        password: 'password'
        udp: true

    """

    static let groupSnippet = """
    proxy-groups:
      - name: '手动选择'
        type: select
        proxies:
          - 'DIRECT'

    """

    static let ruleSnippet = """
    rules:
      - 'DOMAIN-SUFFIX,example.com,手动选择'
      - 'MATCH,手动选择'

    """

    private static func section(of line: String) -> String? {
        guard let first = line.first, !first.isWhitespace, first != "#", first != "-",
              let colon = line.firstIndex(of: ":") else { return nil }
        let key = line[..<colon].trimmingCharacters(in: .whitespaces)
        return key.isEmpty ? nil : key
    }

    private static func entryName(in trimmedLine: String) -> String? {
        guard trimmedLine.hasPrefix("- ") || trimmedLine == "-" else { return nil }
        guard let nameRange = trimmedLine.range(of: "name:") else { return nil }
        var value = String(trimmedLine[nameRange.upperBound...])
            .trimmingCharacters(in: .whitespaces)
        if let comma = value.firstIndex(of: ","), value.hasPrefix("'") == false,
           value.hasPrefix("\"") == false {
            value = String(value[..<comma])
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "'\"} "))
        return value.isEmpty ? nil : value
    }

    static func stats(_ contents: String) -> Stats {
        var result = Stats()
        guard !contents.isEmpty else { return result }
        let lines = contents.split(separator: "\n", omittingEmptySubsequences: false)
        result.lines = lines.count
        var currentSection = ""
        for line in lines {
            let raw = String(line)
            if let key = section(of: raw) {
                currentSection = key
                continue
            }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("- ") || trimmed == "-" else { continue }
            switch currentSection {
            case "proxies":
                if entryName(in: trimmed) != nil { result.proxies += 1 }
            case "proxy-groups":
                if entryName(in: trimmed) != nil { result.groups += 1 }
            case "rules":
                result.rules += 1
            default:
                break
            }
        }
        return result
    }

    static func issues(_ contents: String) -> [String] {
        var result: [String] = []
        let lines = contents.split(separator: "\n", omittingEmptySubsequences: false)
        var sections: Set<String> = []
        var currentSection = ""
        var proxyNames: [String] = []
        for (index, line) in lines.enumerated() {
            let raw = String(line)
            let leading = raw.prefix { $0 == " " || $0 == "\t" }
            if leading.contains("\t") {
                result.append(String(
                    format: String(localized: "editor.issue.tab"),
                    index + 1
                ))
            }
            if let key = section(of: raw) {
                currentSection = key
                sections.insert(key)
                continue
            }
            if currentSection == "proxies" {
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                if let name = entryName(in: trimmed) {
                    proxyNames.append(name)
                }
            }
        }
        if !sections.contains("proxies"), !sections.contains("proxy-providers") {
            result.append(String(localized: "editor.issue.noProxies"))
        }
        if !sections.contains("proxy-groups") {
            result.append(String(localized: "editor.issue.noGroups"))
        }
        var seen: Set<String> = []
        var duplicates: [String] = []
        for name in proxyNames {
            if seen.contains(name), !duplicates.contains(name) {
                duplicates.append(name)
            }
            seen.insert(name)
        }
        for name in duplicates {
            result.append(String(
                format: String(localized: "editor.issue.duplicate"),
                name
            ))
        }
        return result
    }
}
''')

# ------------------------------------------------------------- localization
zh = '''
/* ClashCustom */
"profiles.import.clipboard" = "从剪贴板导入";
"profiles.import.clipboard.empty" = "剪贴板是空的，先复制订阅链接、YAML 配置或节点链接";
"profiles.import.clipboard.unrecognized" = "无法识别剪贴板内容：请复制订阅链接、Clash YAML 配置或节点链接（ss/trojan/vless/hysteria2）";
"profiles.import.clipboard.namePrefix" = "剪贴板配置";
"profiles.import.files.failed" = "部分文件导入失败：";
"profiles.empty.importSubscription" = "导入订阅";
"profiles.paste" = "粘贴";
"profiles.clear" = "清除";
"editor.stats.hint" = "行 / 节点 / 策略组 / 规则";
"editor.validate" = "校验";
"editor.validate.title" = "配置校验";
"editor.validate.ok" = "校验通过，未发现问题";
"editor.validate.saveAnyway" = "仍要保存";
"editor.validate.back" = "返回修改";
"editor.snippet" = "插入片段";
"editor.snippet.proxy" = "节点模板";
"editor.snippet.group" = "策略组模板";
"editor.snippet.rule" = "规则模板";
"editor.issue.tab" = "第 %d 行使用了 Tab 缩进，YAML 不允许，请改为空格";
"editor.issue.noProxies" = "缺少 proxies（节点）段";
"editor.issue.noGroups" = "缺少 proxy-groups（策略组）段";
"editor.issue.duplicate" = "节点名重复：%@";
'''
en = '''
/* ClashCustom */
"profiles.import.clipboard" = "Import from Clipboard";
"profiles.import.clipboard.empty" = "Clipboard is empty. Copy a subscription link, YAML profile, or node link first.";
"profiles.import.clipboard.unrecognized" = "Unrecognized clipboard content: copy a subscription link, Clash YAML profile, or node link (ss/trojan/vless/hysteria2).";
"profiles.import.clipboard.namePrefix" = "Clipboard Profile";
"profiles.import.files.failed" = "Some files failed to import:";
"profiles.empty.importSubscription" = "Import Subscription";
"profiles.paste" = "Paste";
"profiles.clear" = "Clear";
"editor.stats.hint" = "lines / proxies / groups / rules";
"editor.validate" = "Validate";
"editor.validate.title" = "Profile Validation";
"editor.validate.ok" = "No issues found.";
"editor.validate.saveAnyway" = "Save Anyway";
"editor.validate.back" = "Keep Editing";
"editor.snippet" = "Insert Snippet";
"editor.snippet.proxy" = "Proxy Template";
"editor.snippet.group" = "Group Template";
"editor.snippet.rule" = "Rule Template";
"editor.issue.tab" = "Line %d uses Tab indentation, which YAML forbids. Use spaces.";
"editor.issue.noProxies" = "Missing proxies section.";
"editor.issue.noGroups" = "Missing proxy-groups section.";
"editor.issue.duplicate" = "Duplicate proxy name: %@";
'''
for path, text in [
    ("Swihomo/zh-Hans.lproj/Localizable.strings", zh),
    ("Swihomo/en.lproj/Localizable.strings", en),
]:
    p = pathlib.Path(path)
    s = p.read_text()
    if "profiles.import.clipboard" in s:
        print(f"ERROR: {path} already has custom strings")
        sys.exit(1)
    p.write_text(s.rstrip("\n") + "\n" + text)
    print(f"strings appended {path}")

print("All UI patches applied.")

PYEOF

# Performance / battery / memory optimization patches.
python3 <<'PYEOF'
import pathlib, sys

def patch(path, pairs):
    p = pathlib.Path(path)
    s = p.read_text()
    for old, new in pairs:
        if old not in s:
            print(f"ERROR: anchor not found in {path}:\n{old[:200]}")
            sys.exit(1)
        s = s.replace(old, new, 1)
    p.write_text(s)
    print(f"perf-patched {path}")

# --- Kernel defaults injected via standard overrides (apply to every profile)
patch("Swihomo/Shared/MihomoConfiguration.swift", [
    ("""        let controllerPort = overrides.externalControllerEnabled ? overrides.controllerPort : 0
        return \"\"\"
        mode: \\(overrides.mode.rawValue)
        log-level: \\(overrides.logLevel.rawValue)
        mixed-port: \\(overrides.mixedPort)
        allow-lan: \\(overrides.allowLAN)
        ipv6: \\(overrides.ipv6Enabled)
        external-controller: 127.0.0.1:\\(controllerPort)
        secret: \\(secret)
        dns:
          enable: \\(overrides.dnsEnabled)
        \"\"\"
""",
     """        let controllerPort = overrides.externalControllerEnabled ? overrides.controllerPort : 0
        // ClashCustom performance defaults. iOS network extensions cannot see
        // originating processes, so process matching is pure CPU waste there.
        #if os(iOS)
        let findProcessMode = "off"
        #else
        let findProcessMode = "strict"
        #endif
        return \"\"\"
        mode: \\(overrides.mode.rawValue)
        log-level: \\(overrides.logLevel.rawValue)
        mixed-port: \\(overrides.mixedPort)
        allow-lan: \\(overrides.allowLAN)
        ipv6: \\(overrides.ipv6Enabled)
        unified-delay: true
        tcp-concurrent: true
        keep-alive-interval: 30
        keep-alive-idle: 30
        find-process-mode: "\(findProcessMode)"
        geodata-loader: memconservative
        geo-auto-update: false
        external-controller: 127.0.0.1:\\(controllerPort)
        secret: \\(secret)
        profile:
          store-selected: true
          store-fake-ip: true
        dns:
          enable: \\(overrides.dnsEnabled)
        \"\"\"
"""),
])

# --- Quieter log defaults for fresh installs
patch("Swihomo/Shared/Models.swift", [
    ("        logLevel: MihomoLogLevel = .info,", "        logLevel: MihomoLogLevel = .warning,"),
    ("        logLevel = try container.decodeIfPresent(MihomoLogLevel.self, forKey: .logLevel) ?? .info",
     "        logLevel = try container.decodeIfPresent(MihomoLogLevel.self, forKey: .logLevel) ?? .warning"),
    ("            logLevel: .info,", "            logLevel: .warning,"),
])

patch("Swihomo/Shared/SettingsStore.swift", [
    ("    var automaticallyReclaimsMemory: Bool = false", "    var automaticallyReclaimsMemory: Bool = true"),
    ("        automaticallyReclaimsMemory = try container.decodeIfPresent(Bool.self, forKey: .automaticallyReclaimsMemory) ?? false",
     "        automaticallyReclaimsMemory = try container.decodeIfPresent(Bool.self, forKey: .automaticallyReclaimsMemory) ?? true"),
    ("    var autoCollapseProxyGroups: Bool = false", "    var autoCollapseProxyGroups: Bool = true"),
    ("        autoCollapseProxyGroups = try container.decodeIfPresent(Bool.self, forKey: .autoCollapseProxyGroups) ?? false",
     "        autoCollapseProxyGroups = try container.decodeIfPresent(Bool.self, forKey: .autoCollapseProxyGroups) ?? true"),
    ("    var appLogLevel: LogLevel = .info", "    var appLogLevel: LogLevel = .warning"),
    ("        appLogLevel = try container.decodeIfPresent(LogLevel.self, forKey: .appLogLevel) ?? .info",
     "        appLogLevel = try container.decodeIfPresent(LogLevel.self, forKey: .appLogLevel) ?? .warning"),
])

# --- AppModel: log polling only while Logs page visible, publish guards,
#     connection cap, and profile performance defaults in the composer.
patch("Swihomo/App/AppModel.swift", [
    ("""    private var isConnectionMonitoringEnabled = true
""",
     """    private var isConnectionMonitoringEnabled = true
    /// Core logs are only polled while the Logs page is on screen; polling in
    /// the background wakes the extension every few seconds for nothing.
    private var isLogMonitoringEnabled = false
"""),
    ("""    private func startCoreLogPolling() {
        guard !screenshotDemoMode else { return }
        coreLogPollingTask?.cancel()
        coreLogPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.reloadCoreLogs(showErrors: false)
            }
        }
    }
""",
     """    func setLogMonitoringEnabled(_ isEnabled: Bool) {
        isLogMonitoringEnabled = isEnabled
        if isEnabled, tunnelStatus == .connected {
            startCoreLogPolling()
            Task { await reloadCoreLogs(showErrors: false) }
        } else if !isEnabled {
            coreLogPollingTask?.cancel()
            coreLogPollingTask = nil
        }
    }

    private func startCoreLogPolling() {
        guard !screenshotDemoMode, isLogMonitoringEnabled else { return }
        coreLogPollingTask?.cancel()
        coreLogPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.reloadCoreLogs(showErrors: false)
            }
        }
    }
"""),
    ("""            recordOriginalProxyOrder(groups)
            proxyGroups = groups
""",
     """            recordOriginalProxyOrder(groups)
            // Skip the publish when nothing changed: the Proxies page polls
            // periodically and every publish re-renders the whole grid.
            if groups != proxyGroups {
                proxyGroups = groups
            }
"""),
    ("""        connectionTransferSamples = latestSamples
        // Skip the publish when nothing moved""",
     """        connectionTransferSamples = latestSamples
        // Cap the rendered list: hundreds of Form sections are the main
        // scroll-jank source on the connections page. Heaviest first.
        let cappedActivities = activities.count > 300
            ? Array(activities.sorted { $0.connection.upload + $0.connection.download > $1.connection.upload + $1.connection.download }.prefix(300))
            : activities
        // Skip the publish when nothing moved"""),
    ("""        guard activities != connectionActivities else { return }
        connectionActivities = activities
""",
     """        guard cappedActivities != connectionActivities else { return }
        connectionActivities = cappedActivities
"""),
    ("""        var warnings: [String] = []
        if replacingGeoDatabasesWithRulesets {
            warnings = GeoDatabaseRulesetReplacer.apply(to: &profile)
        }
        return (try dump(object: profile), warnings)
""",
     """        var warnings: [String] = []
        if replacingGeoDatabasesWithRulesets {
            warnings = GeoDatabaseRulesetReplacer.apply(to: &profile)
        }
        applyPerformanceDefaults(to: &profile)
        return (try dump(object: profile), warnings)
"""),
    ("""    private static func merge(contents: String, into base: inout [String: Any], description: String) throws {
""",
     """    /// ClashCustom: fill in performance defaults only where the profile (or
    /// the user's overrides) did not specify a value, and floor the periodic
    /// background work (health checks, provider refreshes) so a subscription
    /// cannot make the tunnel wake up every few seconds.
    private static func applyPerformanceDefaults(to profile: inout [String: Any]) {
        if profile["dns"] == nil {
            profile["dns"] = [
                "enable": true,
                "enhanced-mode": "fake-ip",
                "fake-ip-range": "198.18.0.1/16",
                "respect-rules": true,
                "default-nameserver": ["223.5.5.5", "119.29.29.29"],
                "nameserver": ["223.5.5.5", "119.29.29.29"],
                "proxy-server-nameserver": ["223.5.5.5", "119.29.29.29"]
            ]
        }

        if let groups = profile["proxy-groups"] as? [Any] {
            profile["proxy-groups"] = groups.map { item -> Any in
                guard var group = item as? [String: Any],
                      let type = group["type"] as? String,
                      ["url-test", "fallback", "load-balance"].contains(type) else {
                    return item
                }
                if group["lazy"] == nil {
                    group["lazy"] = true
                }
                if let interval = (group["interval"] as? NSNumber)?.intValue,
                   interval > 0, interval < 300 {
                    group["interval"] = 300
                }
                return group
            }
        }

        if let providers = profile["proxy-providers"] as? [String: Any] {
            profile["proxy-providers"] = providers.mapValues { item -> Any in
                guard var provider = item as? [String: Any] else { return item }
                if let interval = (provider["interval"] as? NSNumber)?.intValue,
                   interval > 0, interval < 3600 {
                    provider["interval"] = 3600
                }
                if var healthCheck = provider["health-check"] as? [String: Any] {
                    if healthCheck["lazy"] == nil {
                        healthCheck["lazy"] = true
                    }
                    if let interval = (healthCheck["interval"] as? NSNumber)?.intValue,
                       interval > 0, interval < 300 {
                        healthCheck["interval"] = 300
                    }
                    provider["health-check"] = healthCheck
                }
                return provider
            }
        }

        if let providers = profile["rule-providers"] as? [String: Any] {
            profile["rule-providers"] = providers.mapValues { item -> Any in
                guard var provider = item as? [String: Any] else { return item }
                if let interval = (provider["interval"] as? NSNumber)?.intValue,
                   interval > 0, interval < 3600 {
                    provider["interval"] = 3600
                }
                return provider
            }
        }
    }

    private static func merge(contents: String, into base: inout [String: Any], description: String) throws {
"""),
])

# --- Logs page drives log polling
patch("Swihomo/App/Views/LogsView.swift", [
    ("""            .onAppear {
                recomputeEntries()
""",
     """            .onAppear {
                model.setLogMonitoringEnabled(true)
                recomputeEntries()
"""),
    ("""            .onChange(of: model.logEntries) { _ in recomputeEntries() }
""",
     """            .onDisappear {
                model.setLogMonitoringEnabled(false)
            }
            .onChange(of: model.logEntries) { _ in recomputeEntries() }
"""),
])

# --- Proxies page poll cadence
patch("Swihomo/App/Views/ProxiesView.swift", [
    ("                    try? await Task.sleep(nanoseconds: 2_000_000_000)",
     "                    try? await Task.sleep(nanoseconds: 5_000_000_000)"),
])

# --- Delay test timeout: fail faster on dead nodes
patch("Swihomo/Services/MihomoControllerClient.swift", [
    ('            URLQueryItem(name: "timeout", value: "5000")',
     '            URLQueryItem(name: "timeout", value: "4000")'),
])

# --- Smaller log store: less memory, smaller IPC payloads
patch("Swihomo/Shared/PersistentLogStore.swift", [
    ("    private static let maximumEntries = 1_000",
     "    private static let maximumEntries = 500"),
])

# --- Extension: memory-pressure reclaim always armed, warning threshold too
patch("PacketTunnel/PacketTunnelProvider.swift", [
    ("""        self.core = core
        if automaticallyReclaimsMemory {
            startMemoryPressureMonitoring()
        }
""",
     """        self.core = core
        // ClashCustom: always armed. The iOS extension memory limit is ~50MB;
        // reclaiming the Go heap on pressure is purely protective, so it is no
        // longer gated behind the (default-off for existing installs) switch.
        _ = automaticallyReclaimsMemory
        startMemoryPressureMonitoring()
"""),
    ("        let source = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: memoryPressureQueue)",
     "        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: memoryPressureQueue)"),
    ('                message: "Critical memory pressure detected; mihomo heap memory:',
     '                message: "Memory pressure detected; mihomo heap memory:'),
])

# --- Geo data: stale files refresh in background, never block tunnel start
patch("PacketTunnel/MihomoCore.swift", [
    ("    private static let maximumAge: TimeInterval = 7 * 24 * 60 * 60",
     "    private static let maximumAge: TimeInterval = 30 * 24 * 60 * 60"),
    ("""    private static func prewarm(_ resource: Resource, in directory: URL) async {
        let fileURL = directory.appendingPathComponent(resource.fileName)
        guard shouldRefresh(fileURL) else { return }

        do {
""",
     """    private static func prewarm(_ resource: Resource, in directory: URL) async {
        let fileURL = directory.appendingPathComponent(resource.fileName)
        guard shouldRefresh(fileURL) else { return }
        // ClashCustom: an existing (even stale) database is good enough to
        // start with; refresh it in the background instead of blocking the
        // tunnel start on a multi-MB download. Only a missing/invalid file
        // is fetched synchronously.
        if isUsable(fileURL) {
            Task.detached(priority: .utility) {
                await refresh(resource, in: directory)
            }
            return
        }
        await refresh(resource, in: directory)
    }

    private static func isUsable(_ fileURL: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attributes[.size] as? NSNumber else {
            return false
        }
        return size.intValue >= minimumFileSize
    }

    private static func refresh(_ resource: Resource, in directory: URL) async {
        let fileURL = directory.appendingPathComponent(resource.fileName)
        do {
"""),
])

print("All performance patches applied.")
PYEOF

echo "Customization applied:"
grep -h "PRODUCT_BUNDLE_IDENTIFIER" Swihomo.xcodeproj/project.pbxproj | sort -u
grep -h "providerBundleIdentifier" Swihomo/Services/TunnelController.swift

# --- Fix: iOS caps providerConfiguration at 512 KB; large subscriptions
# (inline rules) exceed it and the tunnel refuses to start. Compress the
# profile YAML with zlib for transport; the extension decompresses it.
python3 - <<'PYEOF'
import pathlib, sys
def patch(path, old, new):
    p = pathlib.Path(path); s = p.read_text()
    if old not in s:
        print(f"ERROR: anchor not found in {path}"); sys.exit(1)
    p.write_text(s.replace(old, new, 1)); print(f"zip-patched {path}")

patch("Swihomo/Services/TunnelController.swift",
"""        tunnelProtocol.providerConfiguration = [
            "profileID": profileID.uuidString,
            "profileYAML": configuration.profileYAML,""",
"""        let compressedYAML = try? (configuration.profileYAML as NSData).compressed(using: .zlib) as Data
        let profileYAMLPayload = compressedYAML.flatMap { $0.count < configuration.profileYAML.count ? $0 : nil } ?? configuration.profileYAML
        tunnelProtocol.providerConfiguration = [
            "profileID": profileID.uuidString,
            "profileYAML": profileYAMLPayload,
            "profileYAMLCompressed": NSNumber(value: profileYAMLPayload.count != configuration.profileYAML.count),""")

patch("PacketTunnel/PacketTunnelProvider.swift",
"""        guard let profileYAML = configuration.providerConfiguration?["profileYAML"] as? Data else {
            throw ClientError.missingProfile
        }""",
"""        guard let rawProfileYAML = configuration.providerConfiguration?["profileYAML"] as? Data else {
            throw ClientError.missingProfile
        }
        let profileYAML: Data
        if (configuration.providerConfiguration?["profileYAMLCompressed"] as? NSNumber)?.boolValue == true {
            guard let decompressed = try? (rawProfileYAML as NSData).decompressed(using: .zlib) as Data else {
                throw ClientError.missingProfile
            }
            profileYAML = decompressed
        } else {
            profileYAML = rawProfileYAML
        }""")
print("Compression transport patch applied.")
PYEOF

# --- Branding: author 牙酷1994, version 0.1 beta ---
python3 - <<'PYEOF'
import pathlib, sys
def patch(path, old, new):
    p = pathlib.Path(path); s = p.read_text()
    if old not in s:
        print(f"ERROR: anchor not found in {path}"); sys.exit(1)
    p.write_text(s.replace(old, new, 1)); print(f"brand-patched {path}")

patch("Config/Version.xcconfig", "MARKETING_VERSION = 1.0.1", "MARKETING_VERSION = 0.1")
patch("Swihomo/App/Views/AboutView.swift",
'''                    Text("Swihomo")
                        .font(.title.bold())''',
'''                    Text("Clash")
                        .font(.title.bold())
                    Text(verbatim: "0.1 beta · 牙酷1994")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)''')
patch("Swihomo/App/Views/AboutView.swift",
'''                AboutDetailRow(title: "about.version", value: appVersion)''',
'''                AboutDetailRow(title: "about.version", value: "0.1 beta")
                AboutDetailRow(title: "about.author", value: "牙酷1994")''')
for path, line in [("Swihomo/zh-Hans.lproj/Localizable.strings", '"about.author" = "作者";'),
                   ("Swihomo/en.lproj/Localizable.strings", '"about.author" = "Author";')]:
    p = pathlib.Path(path); s = p.read_text()
    if "about.author" not in s:
        p.write_text(s.rstrip() + "\n" + line + "\n"); print(f"strings appended {path}")
print("Branding patch applied.")
PYEOF

# --- Bundle GeoSite/GeoIP data into the tunnel extension so first connect
# does not depend on downloading from GitHub (unreachable for many users).
curl -fsSL -o PacketTunnel/GeoSite.dat https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat
curl -fsSL -o PacketTunnel/geoip.metadb https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb
for f in PacketTunnel/GeoSite.dat PacketTunnel/geoip.metadb; do
  size=$(stat -f%z "$f" 2>/dev/null || stat -c%s "$f")
  [ "$size" -gt 1000000 ] || { echo "ERROR: $f too small ($size)"; exit 1; }
  echo "bundled $f ($size bytes)"
done
python3 - <<'PYEOF'
import pathlib, sys
p = pathlib.Path("Swihomo.xcodeproj/project.pbxproj"); s = p.read_text()
def rep(old, new):
    global s
    if old not in s:
        print("ERROR: pbxproj anchor missing:", old[:60]); sys.exit(1)
    s = s.replace(old, new, 1)

# File references
rep('\t\t200000000000000000000019 /* PacketTunnel.appex */',
    '\t\t2000000000000000000000A1 /* GeoSite.dat */ = {isa = PBXFileReference; lastKnownFileType = file; path = GeoSite.dat; sourceTree = "<group>"; };\n'
    '\t\t2000000000000000000000A2 /* geoip.metadb */ = {isa = PBXFileReference; lastKnownFileType = file; path = geoip.metadb; sourceTree = "<group>"; };\n'
    '\t\t200000000000000000000019 /* PacketTunnel.appex */')
# Build files
rep('\t\t100000000000000000000016 /* PacketTunnelProvider.swift in Sources */',
    '\t\t1000000000000000000000A1 /* GeoSite.dat in Resources */ = {isa = PBXBuildFile; fileRef = 2000000000000000000000A1 /* GeoSite.dat */; };\n'
    '\t\t1000000000000000000000A2 /* geoip.metadb in Resources */ = {isa = PBXBuildFile; fileRef = 2000000000000000000000A2 /* geoip.metadb */; };\n'
    '\t\t100000000000000000000016 /* PacketTunnelProvider.swift in Sources */')
# Group children
rep('\t\t\t\t200000000000000000000012 /* PacketTunnelProvider.swift */,\n',
    '\t\t\t\t200000000000000000000012 /* PacketTunnelProvider.swift */,\n'
    '\t\t\t\t2000000000000000000000A1 /* GeoSite.dat */,\n'
    '\t\t\t\t2000000000000000000000A2 /* geoip.metadb */,\n')
# Resources phase for PacketTunnel target
rep('''			buildPhases = (
				300000000000000000000007 /* Build mihomo */,
				300000000000000000000005 /* Sources */,
				300000000000000000000003 /* Frameworks */,
			);''',
'''			buildPhases = (
				300000000000000000000007 /* Build mihomo */,
				300000000000000000000005 /* Sources */,
				300000000000000000000003 /* Frameworks */,
				3000000000000000000000A1 /* Resources */,
			);''')
rep('/* End PBXResourcesBuildPhase section */',
'''		3000000000000000000000A1 /* Resources */ = {
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				1000000000000000000000A1 /* GeoSite.dat in Resources */,
				1000000000000000000000A2 /* geoip.metadb in Resources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXResourcesBuildPhase section */''')
p.write_text(s); print("pbxproj geo resources added")

# Seed from bundle before downloading
p2 = pathlib.Path("PacketTunnel/MihomoCore.swift"); s2 = p2.read_text()
anchor = """    private static func prewarm(_ resource: Resource, in directory: URL) async {
        let fileURL = directory.appendingPathComponent(resource.fileName)"""
if anchor not in s2:
    print("ERROR: prewarm anchor missing"); sys.exit(1)
s2 = s2.replace(anchor, anchor + """
        // Seed from the bundled copy first: first connect must not depend on
        // reaching GitHub. A stale bundled file is still refreshed below.
        let bundledName = (resource.fileName as NSString).deletingPathExtension
        let bundledExt = (resource.fileName as NSString).pathExtension
        if !FileManager.default.fileExists(atPath: fileURL.path),
           let bundled = Bundle.main.url(forResource: bundledName, withExtension: bundledExt) {
            try? FileManager.default.copyItem(at: bundled, to: fileURL)
            CoreLogStore.append(level: .info, message: "Seeded \\(resource.fileName) from bundled copy.")
        }""", 1)
p2.write_text(s2); print("geo seed patch applied")
PYEOF

# --- Geo seed hardening (2026-12-19): a partial/empty GeoSite.dat left by a
# failed core download made fileExists true, so seeding was skipped and the
# core kept trying to download. Seed whenever the local copy is missing or
# implausibly small, replacing it.
python3 - <<'PYEOF'
import pathlib, sys
p = pathlib.Path("PacketTunnel/MihomoCore.swift"); s = p.read_text()
old = """        if !FileManager.default.fileExists(atPath: fileURL.path),
           let bundled = Bundle.main.url(forResource: bundledName, withExtension: bundledExt) {
            try? FileManager.default.copyItem(at: bundled, to: fileURL)"""
new = """        let localSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber
        if (localSize?.intValue ?? 0) < 1_000_000,
           let bundled = Bundle.main.url(forResource: bundledName, withExtension: bundledExt) {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.copyItem(at: bundled, to: fileURL)
            try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: fileURL.path)"""
if old not in s:
    print("ERROR: seed hardening anchor missing"); sys.exit(1)
s = s.replace(old, new, 1)
p.write_text(s); print("geo seed hardening applied")
PYEOF

# --- Geo seed hardening v2 (2026-12-19): a partial download can exceed 1 MB
# yet still be incomplete (full GeoSite.dat is 4.36 MB). Seed whenever the
# local copy is smaller than the bundled complete copy.
python3 - <<'PYEOF'
import pathlib, sys
p = pathlib.Path("PacketTunnel/MihomoCore.swift"); s = p.read_text()
old = """        let localSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber
        if (localSize?.intValue ?? 0) < 1_000_000,
           let bundled = Bundle.main.url(forResource: bundledName, withExtension: bundledExt) {"""
new = """        let localSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber
        let bundledURL = Bundle.main.url(forResource: bundledName, withExtension: bundledExt)
        let bundledSize = bundledURL.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.size] as? NSNumber }
        if (localSize?.intValue ?? 0) < (bundledSize?.intValue ?? 1_000_000),
           let bundled = bundledURL {"""
if old not in s:
    print("ERROR: seed v2 anchor missing"); sys.exit(1)
s = s.replace(old, new, 1)
p.write_text(s); print("geo seed v2 applied")
PYEOF

# --- Geo seed v3 (2026-12-19): requirements detection only sees "- GEOSITE,"
# rules; configs referencing geosite via dns fake-ip-filter/nameserver-policy
# (geosite:cn) still make the core download GeoSite.dat, but prewarm was
# skipped. Always seed both databases; seeding is a local copy, no network.
python3 - <<'PYEOF'
import pathlib, sys
p = pathlib.Path("PacketTunnel/MihomoCore.swift"); s = p.read_text()
old = """        var resources = [Resource]()
        if requirements.requiresGeoIP {
            resources.append(requirements.usesGeoIPDat ? .geoIP : .geoIPMMDB)
        }
        if requirements.requiresGeoSite {
            resources.append(.geoSite)
        }"""
new = """        // ClashCustom: always seed both databases from the bundle. The
        // requirements scan misses geosite:/geoip: references in dns
        // fake-ip-filter and nameserver-policy, which still make the core
        // download at startup.
        var resources: [Resource] = [.geoSite, .geoIPMMDB]
        if requirements.usesGeoIPDat {
            resources.append(.geoIP)
        }"""
if old not in s:
    print("ERROR: seed v3 anchor missing"); sys.exit(1)
s = s.replace(old, new, 1)
p.write_text(s); print("geo seed v3 applied")
PYEOF

# --- Fix connection-state logic (2026-12-19): isConnected included
# .connecting, so the profiles page showed 已连接 while home showed 连接中.
# isConnected now means truly connected; the home switch uses isTunnelOn.
python3 - <<'PYEOF'
import pathlib, sys
def patch(path, old, new):
    p = pathlib.Path(path); s = p.read_text()
    if old not in s:
        print(f"ERROR: anchor not found in {path}"); sys.exit(1)
    p.write_text(s.replace(old, new, 1)); print(f"state-patched {path}")

patch("Swihomo/App/AppModel.swift",
"    var isConnected: Bool { tunnelStatus == .connected || tunnelStatus == .connecting }",
"""    /// Truly connected. Connecting/reasserting are NOT connected; every
    /// page must agree with the home status title.
    var isConnected: Bool { tunnelStatus == .connected }

    /// Switch position: on while connected or on its way there.
    var isTunnelOn: Bool {
        tunnelStatus == .connected || tunnelStatus == .connecting || tunnelStatus == .reasserting
    }""")

patch("Swihomo/App/Views/HomeView.swift",
"            get: { model.isConnected },",
"            get: { model.isTunnelOn },")

patch("Swihomo/App/Views/ProfilesView.swift",
"""                Button(LocalizedStringKey(isActive && model.isConnected ? "status.connected" : "common.connect")) {
                    Task { await model.connect(profile: profile) }
                }
                .liquidGlassButton(prominent: !isActive || !model.isConnected)
                .disabled(isActive && model.isConnected)""",
"""                Button(LocalizedStringKey(
                    isActive && model.isConnected ? "status.connected"
                        : isActive && model.isTunnelOn ? "status.connecting"
                        : "common.connect"
                )) {
                    Task { await model.connect(profile: profile) }
                }
                .liquidGlassButton(prominent: !isActive || !model.isTunnelOn)
                .disabled(isActive && model.isTunnelOn)""")
print("connection state logic fixed")
PYEOF

# --- Rewrite GitHub raw URLs to jsDelivr mirror (2026-12-19): after geo
# seeding, startup still timed out (~13s per attempt, NEVPN code 12) most
# likely downloading rule/proxy providers from raw.githubusercontent.com,
# unreachable directly. jsDelivr serves the same files.
python3 - <<'PYEOF'
import pathlib, sys
p = pathlib.Path("PacketTunnel/PacketTunnelProvider.swift"); s = p.read_text()
anchor = "        let dnsEnabled = (configuration.providerConfiguration?[\"dnsEnabled\"] as? NSNumber)?.boolValue ?? true"
if anchor not in s:
    print("ERROR: rewrite anchor missing"); sys.exit(1)
inject = '''        // ClashCustom: rewrite GitHub raw provider URLs to the jsDelivr
        // mirror so rule/proxy provider downloads work without a tunnel.
        var profileYAML = profileYAML
        if var text = String(data: profileYAML, encoding: .utf8),
           text.contains("raw.githubusercontent.com") {
            let pattern = #"https://raw\\.githubusercontent\\.com/([^/\\s\\"']+)/([^/\\s\\"']+)/([^/\\s\\"']+)/"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                text = regex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(text.startIndex..., in: text),
                    withTemplate: "https://fastly.jsdelivr.net/gh/$1/$2@$3/"
                )
                profileYAML = Data(text.utf8)
                CoreLogStore.append(level: .info, message: "Rewrote GitHub raw URLs to jsDelivr mirror.")
            }
        }
'''
s = s.replace(anchor, inject + anchor, 1)
p.write_text(s); print("github raw rewrite applied")
PYEOF

# --- App Group architecture (2026-12-19, cert supports App Groups):
# shared container group.com.yaku.clash; extension home + logs live there so
# main app can pre-download providers and read extension logs when offline.
cat > Swihomo/Swihomo-iOS.entitlements <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.networking.networkextension</key>
	<array>
		<string>packet-tunnel-provider</string>
	</array>
	<key>com.apple.security.application-groups</key>
	<array>
		<string>group.com.yaku.clash</string>
	</array>
</dict>
</plist>
EOF
cat > PacketTunnel/PacketTunnel-iOS.entitlements <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.networking.networkextension</key>
	<array>
		<string>packet-tunnel-provider</string>
	</array>
	<key>com.apple.security.application-groups</key>
	<array>
		<string>group.com.yaku.clash</string>
	</array>
</dict>
</plist>
EOF

python3 - <<'PYEOF'
import pathlib, sys
def patch(path, old, new):
    p = pathlib.Path(path); s = p.read_text()
    if old not in s:
        print(f"ERROR: anchor not found in {path}"); sys.exit(1)
    p.write_text(s.replace(old, new, 1)); print(f"appgroup-patched {path}")

# Extension home directory -> App Group shared container
patch("PacketTunnel/MihomoCore.swift",
"""    static func homeDirectory() throws -> URL {
        guard let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw ClientError.storageUnavailable
        }
        let directory = applicationSupport.appendingPathComponent("MihomoCore", isDirectory: true)""",
"""    static func homeDirectory() throws -> URL {
        // ClashCustom: shared App Group container so the main app can
        // pre-download providers into the core home before connecting.
        let base = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.yaku.clash"
        ) ?? FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first
        guard let base else {
            throw ClientError.storageUnavailable
        }
        let directory = base.appendingPathComponent("MihomoCore", isDirectory: true)""")

# Log store -> App Group so extension logs are readable while disconnected
patch("Swihomo/Shared/PersistentLogStore.swift",
"""        guard let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {""",
"""        guard let applicationSupport = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.yaku.clash"
        ) ?? FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {""")

# Main app: pre-download providers into shared core home before connecting
patch("Swihomo/App/AppModel.swift",
"""            let configuration = try MihomoConfigurationBuilder.makeRuntimeConfiguration(
                profileContents: profileContents
            )""",
"""            // ClashCustom: materialize providers in the main app (mirror
            // URLs, shared container) so tunnel start downloads nothing.
            await ProviderPrefetcher.prefetch(profileContents: profileContents) { [self] message in
                record(.info, module: "Providers", message)
            }
            let configuration = try MihomoConfigurationBuilder.makeRuntimeConfiguration(
                profileContents: profileContents
            )""")

# Append prefetcher implementation
p = pathlib.Path("Swihomo/App/AppModel.swift"); s = p.read_text()
s += '''

/// ClashCustom: downloads rule/proxy providers into the shared App Group
/// core home at the exact relative `path:` the core expects, so mihomo
/// finds a fresh cache file at startup and downloads nothing itself.
enum ProviderPrefetcher {
    struct Provider { let name: String; let url: String; let path: String }

    static func parse(_ contents: String) -> [Provider] {
        var providers: [Provider] = []
        var section: String?
        var name: String?
        var url: String?
        var path: String?
        func flush() {
            if let name, let url, let path {
                providers.append(Provider(name: name, url: url, path: path))
            }
            url = nil; path = nil
        }
        for rawLine in contents.components(separatedBy: "\\n") {
            let line = rawLine.replacingOccurrences(of: "\\t", with: "  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = line.prefix(while: { $0 == " " }).count
            if indent == 0 {
                flush(); name = nil
                section = (trimmed == "rule-providers:" || trimmed == "proxy-providers:") ? trimmed : nil
                continue
            }
            guard section != nil else { continue }
            if indent == 2, trimmed.hasSuffix(":") {
                flush()
                name = String(trimmed.dropLast()).trimmingCharacters(in: CharacterSet(charactersIn: "\\"' "))
                continue
            }
            if indent >= 4 {
                if trimmed.hasPrefix("url:") {
                    url = value(of: trimmed)
                } else if trimmed.hasPrefix("path:") {
                    path = value(of: trimmed)
                }
            }
        }
        flush()
        return providers
    }

    private static func value(of line: String) -> String {
        var v = String(line.drop(while: { $0 != ":" }).dropFirst())
            .trimmingCharacters(in: .whitespaces)
        if let hash = v.range(of: " #") { v = String(v[..<hash.lowerBound]) }
        return v.trimmingCharacters(in: CharacterSet(charactersIn: "\\"' "))
    }

    static func mirrored(_ url: String) -> String {
        let pattern = #"https://raw\\.githubusercontent\\.com/([^/\\s\\"']+)/([^/\\s\\"']+)/([^/\\s\\"']+)/"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return url }
        return regex.stringByReplacingMatches(
            in: url, range: NSRange(url.startIndex..., in: url),
            withTemplate: "https://fastly.jsdelivr.net/gh/$1/$2@$3/")
    }

    static func prefetch(profileContents: String, log: @escaping (String) -> Void) async {
        let providers = parse(profileContents)
        guard !providers.isEmpty,
              let group = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: "group.com.yaku.clash") else {
            if !providers.isEmpty { log("App Group container unavailable; providers not prefetched.") }
            return
        }
        let home = group.appendingPathComponent("MihomoCore", isDirectory: true)
        log("Prefetching \\(providers.count) provider(s) before connecting.")
        await withTaskGroup(of: Void.self) { tasks in
            for provider in providers {
                tasks.addTask {
                    let relative = provider.path
                        .replacingOccurrences(of: "../", with: "")
                        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let destination = home.appendingPathComponent(relative)
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
                       let size = attrs[.size] as? NSNumber, size.intValue > 0,
                       let modified = attrs[.modificationDate] as? Date,
                       Date.now.timeIntervalSince(modified) < 3600 {
                        return // fresh cache, core will not download
                    }
                    guard let url = URL(string: mirrored(provider.url)) else { return }
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 20
                    request.setValue("Clash/0.1", forHTTPHeaderField: "User-Agent")
                    guard let (data, response) = try? await URLSession.shared.data(for: request),
                          let http = response as? HTTPURLResponse,
                          (200..<300).contains(http.statusCode), !data.isEmpty else {
                        log("Provider \\(provider.name) prefetch failed; core will retry.")
                        return
                    }
                    try? FileManager.default.createDirectory(
                        at: destination.deletingLastPathComponent(),
                        withIntermediateDirectories: true)
                    try? data.write(to: destination, options: .atomic)
                    log("Provider \\(provider.name) ready (\\(data.count) bytes).")
                }
            }
        }
    }
}
'''
p.write_text(s); print("provider prefetcher appended")
PYEOF

# --- Fix mirror-build compile error: var shadowing of profileYAML.
python3 - <<'PYEOF'
import pathlib, sys
p = pathlib.Path("PacketTunnel/PacketTunnelProvider.swift"); s = p.read_text()
for old, new in [
    ("        let profileYAML: Data\n", "        var profileYAML: Data\n"),
    ("        var profileYAML = profileYAML\n", ""),
]:
    if old not in s:
        print(f"ERROR: shadow fix anchor missing: {old!r}"); sys.exit(1)
    s = s.replace(old, new, 1)
p.write_text(s); print("shadow fix applied")
PYEOF
