import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/theme/bakery_theme.dart';

class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    required this.name,
    this.photoUrl,
    this.preview,
    this.radius = 22,
    super.key,
  });

  final String name;
  final String? photoUrl;
  final Uint8List? preview;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(RegExp(r'\s+'));
    final initials = parts.first.isEmpty
        ? '?'
        : parts
              .take(2)
              .map((part) => part.characters.first.toUpperCase())
              .join();
    final fallback = Center(
      child: Text(
        initials,
        style: TextStyle(
          fontSize: radius * 0.86,
          fontWeight: FontWeight.w700,
          color: BakeryColors.primary,
        ),
      ),
    );
    return ClipOval(
      child: ColoredBox(
        color: BakeryColors.accent,
        child: SizedBox.square(
          dimension: radius * 2,
          child: preview != null
              ? Image.memory(
                  preview!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                )
              : photoUrl?.isNotEmpty == true
              ? Image.network(
                  photoUrl!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                )
              : fallback,
        ),
      ),
    );
  }
}
