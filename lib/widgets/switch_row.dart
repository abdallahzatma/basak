import 'package:flutter/material.dart';

import '../theme.dart';

/// مفتاح مع عنوان وشرح.
class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.title, required this.subtitle, required this.value, required this.onChanged, this.icon});

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              if (icon != null) ...[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: C.greenSoft, borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, color: C.green, size: 22),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: ts(16, weight: FontWeight.w800, color: C.ink)),
                  Text(subtitle, style: ts(13, color: C.muted)),
                ]),
              ),
              const SizedBox(width: 8),
              Switch(value: value, onChanged: onChanged, activeTrackColor: C.green, activeThumbColor: C.white),
            ]),
          ),
        ),
      );
}
