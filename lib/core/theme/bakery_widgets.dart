import 'package:flutter/material.dart';

import 'bakery_theme.dart';

class BakerySectionHeader extends StatelessWidget {
  const BakerySectionHeader(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 6),
    child: Text(
      title,
      style: const TextStyle(
        color: BakeryColors.primary,
        fontSize: 16,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

enum BakeryNoticeKind { info, warning, error }

class BakeryNotice extends StatelessWidget {
  const BakeryNotice(
    this.message, {
    this.kind = BakeryNoticeKind.info,
    super.key,
  });
  final String message;
  final BakeryNoticeKind kind;

  @override
  Widget build(BuildContext context) {
    final (background, border, foreground, icon) = switch (kind) {
      BakeryNoticeKind.info => (
        const Color(0xFFE3F2FD),
        const Color(0xFF90CAF9),
        const Color(0xFF1565C0),
        Icons.info_outline,
      ),
      BakeryNoticeKind.warning => (
        const Color(0xFFFFF3E0),
        const Color(0xFFFFCC80),
        BakeryColors.warning,
        Icons.warning_amber,
      ),
      BakeryNoticeKind.error => (
        const Color(0xFFFFEBEE),
        const Color(0xFFEF9A9A),
        BakeryColors.error,
        Icons.error_outline,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: background,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 17, color: foreground),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: foreground, fontSize: 14, height: 1.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BakeryActionCard extends StatelessWidget {
  const BakeryActionCard({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    super.key,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ListTile(
          leading: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFFEFEBE9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: BakeryColors.primary, size: 22),
          ),
          title: Text(
            title,
            style: subtitle == null
                ? const TextStyle(fontWeight: FontWeight.w600)
                : null,
          ),
          subtitle: subtitle == null
              ? null
              : Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: const Icon(
            Icons.chevron_right,
            color: BakeryColors.primaryLight,
          ),
        ),
      ),
    ),
  );
}

class BakeryQuickAction extends StatelessWidget {
  const BakeryQuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: BakeryColors.primary, size: 23),
            const SizedBox(height: 8),
            Text(label, style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
      ),
    ),
  );
}

class BakeryStatusChip extends StatelessWidget {
  const BakeryStatusChip(
    this.label, {
    this.icon,
    this.warning = false,
    super.key,
  });
  final String label;
  final IconData? icon;
  final bool warning;

  @override
  Widget build(BuildContext context) => Chip(
    avatar: icon == null
        ? null
        : Icon(
            icon,
            size: 16,
            color: warning ? BakeryColors.error : BakeryColors.primary,
          ),
    label: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width - 100,
      ),
      child: Text(label, softWrap: true),
    ),
    visualDensity: VisualDensity.compact,
    backgroundColor: warning
        ? const Color(0xFFFFECE4)
        : const Color(0xFFF2EAE1),
    side: BorderSide.none,
  );
}

class BakeryMetric extends StatelessWidget {
  const BakeryMetric(this.label, this.value, {this.icon, super.key});
  final String label;
  final String value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 112, maxWidth: 180),
    child: Padding(
      padding: const EdgeInsets.only(right: 12, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) Icon(icon, size: 18, color: BakeryColors.primary),
          Text(value, style: Theme.of(context).textTheme.titleLarge),
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    ),
  );
}
