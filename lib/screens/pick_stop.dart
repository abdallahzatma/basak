import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import '../widgets/road.dart';

/// «وين بتستنى؟»: محطات الخط، وقديش المشي للمحطة.
class PickStopView extends StatelessWidget {
  const PickStopView({
    super.key,
    required this.stations,
    required this.selected,
    required this.walkPicker,
    required this.onPick,
    required this.onDone,
    required this.onSkip,
    this.skipLabel = 'تخطّي',
    this.onBack,
    this.onChangeCode,
  });

  final List<Station> stations;
  final String? selected;
  final Widget walkPicker;
  final ValueChanged<String> onPick;
  final VoidCallback onDone;
  final VoidCallback onSkip;
  final String skipLabel;
  final VoidCallback? onBack;
  final VoidCallback? onChangeCode;

  @override
  Widget build(BuildContext context) => AppPage(
        background: C.bg,
        header: AppHeader('وين بتستنى؟', subtitle: 'عشان أحسبلك متى بيوصلك', onBack: onBack),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        bottom: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (selected != null) Btn('تمام', onTap: onDone),
          Wrap(alignment: WrapAlignment.center, spacing: 16, children: [
            LinkText(skipLabel, onTap: onSkip, color: C.muted),
            if (onChangeCode != null) LinkText('غيّر كود السواق', onTap: onChangeCode!, color: C.muted),
          ]),
        ]),
        children: [
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Material(
              type: MaterialType.transparency,
              child: RoadList(row: 54, stops: [
                for (final s in stations)
                  RoadStop(s.name, mine: s.id == selected, note: s.id == selected ? 'محطتي' : null, onTap: () => onPick(s.id)),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          if (selected == null)
            Text('اكبس على محطتك', textAlign: TextAlign.center, style: ts(13, color: C.muted))
          else ...[
            Panel(child: walkPicker),
            const SizedBox(height: 8),
            Text('مرة وحدة، وبعدها بنقلك متى تطلع', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
          ],
        ],
      );
}
