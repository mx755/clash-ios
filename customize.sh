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

echo "Customization applied:"
grep -h "PRODUCT_BUNDLE_IDENTIFIER" Swihomo.xcodeproj/project.pbxproj | sort -u
grep -h "providerBundleIdentifier" Swihomo/Services/TunnelController.swift
