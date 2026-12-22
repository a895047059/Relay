import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/session.dart';
import '../../core/services/theme_registry.dart';

/// Relay's signature 3-bar animated running indicator matching macOS `RunningBars.swift`.
class RunningBars extends StatefulWidget {
  const RunningBars({
    super.key,
    required this.color,
    this.size = 14,
    this.animate = true,
  });

  final Color color;
  final double size;
  final bool animate;

  @override
  State<RunningBars> createState() => _RunningBarsState();
}

class _RunningBarsState extends State<RunningBars> {
  static const List<List<double>> _heights = [
    [5, 12, 7],
    [10, 6, 12],
    [7, 10, 4],
    [12, 5, 9],
  ];

  int _phase = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant RunningBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _syncTimer();
    }
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    if (widget.animate) {
      _timer = Timer.periodic(const Duration(milliseconds: 320), (_) {
        if (!mounted) return;
        setState(() => _phase = (_phase + 1) % _heights.length);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = widget.size / 14.0;
    final barHeights = _heights[_phase];
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: List.generate(3, (i) {
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: 1.0 * scale),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeInOut,
              width: 2.5 * scale,
              height: barHeights[i] * scale,
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: BorderRadius.circular(2 * scale),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class SessionActivityBadge extends StatelessWidget {
  const SessionActivityBadge({
    super.key,
    required this.activity,
    required this.chrome,
    this.question = false,
    this.ended = false,
  });

  final SessionActivity activity;
  final RelayChromeColors chrome;
  final bool question;
  final bool ended;

  @override
  Widget build(BuildContext context) {
    if (question && !ended) {
      return Icon(
        Icons.help_rounded,
        size: 13,
        color: chrome.accent,
      );
    }
    switch (activity) {
      case SessionActivity.running:
        return RunningBars(color: chrome.jade, size: 13);
      case SessionActivity.unread:
        return Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
            color: Color(0xFFF5B700),
            shape: BoxShape.circle,
          ),
        );
      case SessionActivity.idle:
        return const SizedBox.shrink();
    }
  }
}
