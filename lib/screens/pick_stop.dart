import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/kit.dart';

/// «وين بتستنى؟»: محطات الخط كطريق عمودي.
class PickStopView extends StatelessWidget {
  const PickStopView({
    super.key,
    required this.stations,
    required this.selected,
    required this.onPick,
    required this.onSkip,
    this.skipLabel = 'تخطّي',
    this.onBack,
    this.onChangeCode,
  });

  final List<Station> stations;
  final String? selected;
  final ValueChanged<String> onPick;
  final VoidCallback onSkip;
  final String skipLabel;
  final VoidCallback? onBack;
  final VoidCallback? onChangeCode;

  @override
  Widget build(BuildContext context) => ArtPage(
        header: PageHeader('وين محطتك؟', onBack: onBack),
        children: [
          Text('عشان نحكيلك متى بيوصلك الباص', style: ts(14, color: C.muted)),
          const SizedBox(height: 12),
          for (final (i, s) in stations.indexed)
            StopRow(
              first: i == 0,
              last: i == stations.length - 1,
              mine: s.id == selected,
              child: Material(
                color: s.id == selected ? C.rose : C.bg,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onPick(s.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                    child: Text(s.name, style: ts(17, weight: FontWeight.w800, color: C.navy)),
                  ),
                ),
              ),
            ),
          const Spacer(),
          const SizedBox(height: 8),
          Center(child: TextLink(skipLabel, onTap: onSkip)),
          if (onChangeCode != null) Center(child: TextLink('غيّر كود السواق', onTap: onChangeCode!)),
        ],
      );
}

/// صف على طريق عمودي: النقطة على اليمين، والمحتوى جنبها.
class StopRow extends StatelessWidget {
  const StopRow({super.key, required this.child, required this.first, required this.last, this.mine = false});

  final Widget child;
  final bool first;
  final bool last;
  final bool mine;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 30,
            child: Stack(alignment: Alignment.center, children: [
              Column(children: [
                Expanded(child: Container(width: 9, color: first ? Colors.transparent : C.roadInk)),
                Expanded(child: Container(width: 9, color: last ? Colors.transparent : C.roadInk)),
              ]),
              Container(
                width: mine ? 24 : 15,
                height: mine ? 24 : 15,
                decoration: BoxDecoration(
                  color: mine ? C.coral : C.roadInk,
                  shape: BoxShape.circle,
                  border: Border.all(color: C.white, width: mine ? 6 : 3),
                ),
              ),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: child)),
        ]),
      );
}
