import 'package:flutter/material.dart';

/// Removable chip for an avoided talkgroup.
///
/// A newly added chip briefly highlights its background and fades back to the
/// resting color so the addition is visible.
class AvoidedTalkgroupChip extends StatefulWidget {
  const AvoidedTalkgroupChip({
    super.key,
    required this.label,
    required this.onDeleted,
  });

  final String label;
  final VoidCallback onDeleted;

  @override
  State<AvoidedTalkgroupChip> createState() => _AvoidedTalkgroupChipState();
}

class _AvoidedTalkgroupChipState extends State<AvoidedTalkgroupChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _highlight;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _highlight = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 0,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
      TweenSequenceItem<double>(tween: ConstantTween<double>(1), weight: 15),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 1,
          end: 0,
        ).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 65,
      ),
    ]).animate(_controller);
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseColor = theme.colorScheme.surfaceContainerLow;
    final highlightColor = theme.colorScheme.tertiaryContainer;
    return AnimatedBuilder(
      animation: _highlight,
      builder: (context, _) {
        final background = Color.lerp(
          baseColor,
          highlightColor,
          _highlight.value,
        );
        return InputChip(
          label: Text(widget.label),
          onDeleted: widget.onDeleted,
          deleteButtonTooltipMessage: 'Allow talkgroup',
          backgroundColor: background,
        );
      },
    );
  }
}
