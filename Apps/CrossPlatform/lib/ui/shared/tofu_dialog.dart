import 'package:flutter/material.dart';

import '../../core/services/ssh_engine.dart';
import '../../core/state/workspace_controller.dart';

Future<bool> showTofuVerificationDialog({
  required BuildContext context,
  required WorkspaceController controller,
  required HostKeyVerificationRequest request,
}) async {
  final chrome = controller.theme.chrome;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      backgroundColor: chrome.card,
      title: Row(
        children: [
          Icon(Icons.verified_user_outlined, color: chrome.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Verify Host Fingerprint',
              style: TextStyle(color: chrome.ink, fontSize: 16),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'First connection to ${request.host}:${request.port} (${request.keyType}). Confirm the server fingerprint before continuing:',
            style: TextStyle(color: chrome.quiet, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: controller.theme.background,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: chrome.line),
            ),
            child: SelectableText(
              request.fingerprintSha256,
              style: TextStyle(
                color: controller.theme.foreground,
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(controller.tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Trust & Connect'),
        ),
      ],
    ),
  );
  return result == true;
}

Future<void> showHostKeyChangedDialog({
  required BuildContext context,
  required WorkspaceController controller,
  required HostKeyVerificationRequest request,
}) async {
  final chrome = controller.theme.chrome;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: chrome.card,
      title: Row(
        children: [
          Icon(Icons.gpp_bad_rounded, color: controller.theme.palette[1]),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Host Key Changed — Connection Blocked',
              style: TextStyle(
                color: controller.theme.palette[1],
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'The SSH host key for ${request.host}:${request.port} does not match the previously trusted fingerprint. Relay blocked the connection to protect against MITM attacks.',
            style: TextStyle(color: chrome.ink, fontSize: 13),
          ),
          const SizedBox(height: 10),
          Text('Expected:', style: TextStyle(color: chrome.quiet, fontSize: 11)),
          SelectableText(
            request.previousFingerprint ?? '',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
          ),
          const SizedBox(height: 6),
          Text('Received:', style: TextStyle(color: chrome.quiet, fontSize: 11)),
          SelectableText(
            request.fingerprintSha256,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(controller.tr('OK')),
        ),
      ],
    ),
  );
}
