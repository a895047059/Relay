import 'package:flutter/material.dart';

import '../../core/services/localization.dart';
import '../../core/services/theme_registry.dart';
import '../../core/state/workspace_controller.dart';

/// 3-tab Appearance Workbench matching macOS Relay 1.8.7 (`Theme` / `Text` / `Opacity`),
/// opened via `Ctrl+,` on Windows or from Settings on Android.
Future<void> showAppearanceWorkbench({
  required BuildContext context,
  required WorkspaceController controller,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: controller.theme.chrome.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 560),
        child: AppearanceWorkbenchBody(controller: controller),
      ),
    ),
  );
}

class AppearanceWorkbenchBody extends StatefulWidget {
  const AppearanceWorkbenchBody({super.key, required this.controller});
  final WorkspaceController controller;

  @override
  State<AppearanceWorkbenchBody> createState() =>
      _AppearanceWorkbenchBodyState();
}

class _AppearanceWorkbenchBodyState extends State<AppearanceWorkbenchBody>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final chrome = c.theme.chrome;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 6),
              child: Row(
                children: [
                  Text(
                    c.tr('Settings'),
                    style: TextStyle(
                      color: chrome.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  DropdownButton<String>(
                    value: c.languageCode,
                    underline: const SizedBox.shrink(),
                    dropdownColor: chrome.card,
                    style: TextStyle(color: chrome.ink, fontSize: 12),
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
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: chrome.quiet),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              labelColor: chrome.accent,
              unselectedLabelColor: chrome.quiet,
              indicatorColor: chrome.accent,
              tabs: [
                Tab(text: c.tr('Theme')),
                Tab(text: c.tr('Text')),
                Tab(text: c.tr('Opacity')),
                const Tab(text: 'Known Hosts'),
              ],
            ),
            // Live terminal preview strip
            Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              padding: const EdgeInsets.all(12),
              width: double.infinity,
              decoration: BoxDecoration(
                color: c.theme.background.withValues(alpha: c.windowOpacity),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: chrome.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: c.fontSize.clamp(11.0, 18.0),
                        height: c.lineHeight,
                        fontWeight: c.lettering.weight,
                        color: c.theme.foreground,
                      ),
                      children: [
                        TextSpan(
                          text: 'deploy@prod-eu ',
                          style: TextStyle(color: c.theme.palette[2]),
                        ),
                        TextSpan(
                          text: '~/relay ',
                          style: TextStyle(color: c.theme.palette[4]),
                        ),
                        const TextSpan(text: r'$ zmx attach api-release'),
                      ],
                    ),
                  ),
                  Text(
                    '✓ Connected · 1.8.7+30 · ${c.tr(c.theme.localizedKey)}',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: (c.fontSize - 1).clamp(10.0, 16.0),
                      color: c.theme.palette[6],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _buildThemeTab(c),
                  _buildTextTab(c),
                  _buildOpacityTab(c),
                  _buildKnownHostsTab(c),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildThemeTab(WorkspaceController c) {
    final light = ThemeRegistry.instance.lightThemes;
    final dark = ThemeRegistry.instance.darkThemes;
    final chrome = c.theme.chrome;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            c.tr('Light'),
            style: TextStyle(
              color: chrome.quiet,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          _themeGrid(c, light),
          const SizedBox(height: 16),
          Text(
            c.tr('Dark'),
            style: TextStyle(
              color: chrome.quiet,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          _themeGrid(c, dark),
        ],
      ),
    );
  }

  Widget _themeGrid(WorkspaceController c, List<RelayThemeSpec> items) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: items.map((t) {
        final selected = t.id == c.theme.id;
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => c.setTheme(t),
          child: Container(
            width: 196,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: t.background,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? t.chrome.accent : t.chrome.line,
                width: selected ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        c.tr(t.localizedKey),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: t.foreground,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(Icons.check_circle, size: 15, color: t.chrome.accent),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [1, 2, 3, 4, 5, 6]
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
      }).toList(),
    );
  }

  Widget _buildTextTab(WorkspaceController c) {
    final chrome = c.theme.chrome;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Row(
          children: [
            Text(c.tr('Font Size'), style: TextStyle(color: chrome.ink)),
            const Spacer(),
            Text(
              '${c.fontSize.round()} pt',
              style: TextStyle(color: chrome.quiet, fontFamily: 'monospace'),
            ),
          ],
        ),
        Slider(
          value: c.fontSize,
          min: 10,
          max: 24,
          divisions: 14,
          onChanged: c.setFontSize,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Text(c.tr('Line Spacing'), style: TextStyle(color: chrome.ink)),
            const Spacer(),
            Text(
              c.lineHeight.toStringAsFixed(2),
              style: TextStyle(color: chrome.quiet, fontFamily: 'monospace'),
            ),
          ],
        ),
        Slider(
          value: c.lineHeight,
          min: 1.0,
          max: 1.55,
          divisions: 11,
          onChanged: c.setLineHeight,
        ),
        const SizedBox(height: 14),
        Text(c.tr('Text Weight'), style: TextStyle(color: chrome.ink)),
        const SizedBox(height: 8),
        SegmentedButton<TerminalLettering>(
          segments: TerminalLettering.values
              .map(
                (l) => ButtonSegment(
                  value: l,
                  label: Text(c.tr(l.labelKey)),
                ),
              )
              .toList(),
          selected: {c.lettering},
          onSelectionChanged: (s) => c.setLettering(s.first),
        ),
      ],
    );
  }

  Widget _buildOpacityTab(WorkspaceController c) {
    final chrome = c.theme.chrome;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Row(
          children: [
            Text(c.tr('Opacity'), style: TextStyle(color: chrome.ink)),
            const Spacer(),
            Text(
              '${(c.windowOpacity * 100).round()}%',
              style: TextStyle(color: chrome.quiet, fontFamily: 'monospace'),
            ),
          ],
        ),
        Slider(
          value: c.windowOpacity,
          min: 0.70,
          max: 1.0,
          divisions: 30,
          onChanged: c.setWindowOpacity,
        ),
        const SizedBox(height: 8),
        Text(
          'Adjust terminal surface translucency. 100% keeps crisp solid contrast.',
          style: TextStyle(color: chrome.quiet, fontSize: 12),
        ),
      ],
    );
  }

  Widget _buildKnownHostsTab(WorkspaceController c) {
    final chrome = c.theme.chrome;
    final known = c.credentials.loadKnownHosts().values.toList();
    if (known.isEmpty) {
      return Center(
        child: Text(
          'No trusted SSH host keys stored yet.',
          style: TextStyle(color: chrome.quiet, fontSize: 13),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: known.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: chrome.line),
      itemBuilder: (_, idx) {
        final rec = known[idx];
        return ListTile(
          dense: true,
          leading: Icon(Icons.verified_user_outlined,
              size: 18, color: chrome.accent),
          title: Text(
            rec.hostKey,
            style: TextStyle(
              color: chrome.ink,
              fontFamily: 'monospace',
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            '${rec.keyType} · ${rec.fingerprintSha256}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: chrome.quiet,
              fontFamily: 'monospace',
              fontSize: 11,
            ),
          ),
          trailing: IconButton(
            tooltip: 'Revoke trusted key',
            icon: Icon(Icons.delete_outline_rounded,
                size: 18, color: c.theme.palette[1]),
            onPressed: () => c.removeKnownHost(rec.hostKey),
          ),
        );
      },
    );
  }
}
