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

echo "Customization applied:"
grep -h "PRODUCT_BUNDLE_IDENTIFIER" Swihomo.xcodeproj/project.pbxproj | sort -u
grep -h "providerBundleIdentifier" Swihomo/Services/TunnelController.swift
