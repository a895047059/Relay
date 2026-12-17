"""Isolate an unsigned development build from the official channel and its credentials."""
import plistlib
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
stage = Path(sys.argv[1]).resolve()
if stage != root / ".build/community":
    raise SystemExit("Unexpected community build directory")
source = stage / "Sources/Relay"
info = plistlib.loads((root / "Resources/Info.plist").read_bytes())
info = {k: v for k, v in info.items() if not k.startswith("SU")}
info["CFBundleIdentifier"] = "org.relayterminal.community"
info["CFBundleName"] = info["CFBundleDisplayName"] = "Relay Community"
(stage / "Info.plist").write_bytes(plistlib.dumps(info))


def replace(filename, before, after):
    path = source / filename
    data = path.read_text()
    if data.count(before) != 1:
        raise SystemExit(f"Review community build settings for {filename}")
    path.write_text(data.replace(before, after))


replace("CredentialRequest.swift", "dev.lyq.relay.ssh.login", "org.relayterminal.community.login")
replace("PreviewCache.swift", "dev.lyq.relay.ssh/Previews", "org.relayterminal.community/Previews")
# An ad-hoc binary accesses only its own keychain service, never the release helper.
(source / "CredentialClient.swift").write_text("""import Foundation
extension CredentialRequest {
    func send() -> Data? { perform() }
}
""")
replace("HostEditor.swift", "If prompted for RelayKeychain access, choose “Always Allow” to retain access after updates.",
        "macOS may ask for access again after you rebuild.")
replace("RelayUpdates.swift", 'guard Bundle.main.bundleURL.pathExtension=="app",observers.isEmpty else {return}',
        'guard Bundle.main.object(forInfoDictionaryKey:"SUFeedURL") != nil,observers.isEmpty else {return}')
path = source / "RelayUpdates.swift"
text = path.read_text()
marker = "struct UpdatePreferences:View {"
if text.count(marker) != 1 or not text.rstrip().endswith("}"):
    raise SystemExit("Review update preferences")
path.write_text(text.split(marker)[0] + marker + """
    var body:some View {
        Text(tr("Community builds do not update automatically. Rebuild from source for the latest version."))
            .font(.callout).foregroundStyle(.secondary)
    }
}
""")
