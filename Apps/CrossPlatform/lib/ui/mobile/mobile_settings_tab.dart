import 'package:flutter/material.dart';

import '../../core/services/localization.dart';
import '../../core/services/theme_registry.dart';
import '../../core/state/workspace_controller.dart';

class MobileSettingsTab extends StatelessWidget {
  const MobileSettingsTab({super.key, required this.controller});
  final WorkspaceController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final chrome = c.theme.chrome;
    final knownHosts = c.credentials.loadKnownHosts().values.toList();

    return Scaffold(
      backgroundColor: chrome.surface,
      appBar: AppBar(title: Text(c.tr('Settings'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
        children: [
          _groupCard(
            chrome,
            children: [
              ListTile(
                leading: Icon(Icons.language_rounded, color: chrome.accent),
                title: Text(c.tr('Language')),
                trailing: DropdownButton<String>(
                  value: c.languageCode,
                  underline: const SizedBox.shrink(),
                  dropdownColor: chrome.card,
                  items: RelayLocalization.instance.languages
                      .map(
                        (l) => DropdownMenuItem(
                          value: l.code,
                          child: Text(l.name),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) c.setLanguage(v);
                  },
                ),
              ),
              Divider(height: 1, color: chrome.line),
              SwitchListTile(
                secondary: Icon(Icons.science_outlined, color: chrome.accent),
                title: const Text('Demo Mode'),
                subtitle: const Text('Zero-config interactive ZMX/tmux preview'),
                value: c.demoMode,
                onChanged: c.toggleDemoMode,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            c.tr('Theme'),
            style: TextStyle(
              color: chrome.quiet,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: ThemeRegistry.instance.themes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, idx) {
                final t = ThemeRegistry.instance.themes[idx];
                final selected = t.id == c.theme.id;
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => c.setTheme(t),
                  child: Container(
                    width: 132,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: t.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected ? t.chrome.accent : t.chrome.line,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          c.tr(t.localizedKey),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: t.foreground,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Row(
                          children: [1, 2, 3, 4, 5]
                              .map(
                                (i) => Container(
                                  width: 14,
                                  height: 6,
                                  margin: const EdgeInsets.only(right: 4),
                                  decoration: BoxDecoration(
                                    color: t.palette[i],
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          _groupCard(
            chrome,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Text(c.tr('Font Size'), style: TextStyle(color: chrome.ink)),
                    const Spacer(),
                    Text(
                      '${c.fontSize.round()} pt',
                      style: TextStyle(
                        color: chrome.quiet,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              Slider(
                value: c.fontSize,
                min: 10,
                max: 24,
                divisions: 14,
                onChanged: c.setFontSize,
              ),
            ],
          ),
          if (knownHosts.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'Trusted SSH Host Keys (${knownHosts.length})',
              style: TextStyle(
                color: chrome.quiet,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            _groupCard(
              chrome,
              children: knownHosts
                  .map(
                    (rec) => ListTile(
                      title: Text(
                        rec.hostKey,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                        ),
                      ),
                      subtitle: Text(
                        '${rec.keyType} · ${rec.fingerprintSha256}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                      trailing: IconButton(
                        icon: Icon(Icons.delete_outline, color: chrome.quiet),
                        onPressed: () => c.removeKnownHost(rec.hostKey),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 20),
          Center(
            child: Text(
              'Relay 1.8.7 (30) · Protocol Parity with macOS',
              style: TextStyle(color: chrome.quiet, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _groupCard(dynamic chrome, {required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: chrome.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: chrome.line),
      ),
      child: Column(children: children),
    );
  }
}
