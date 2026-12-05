import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'package:fitness/data/services/fitness/body_composition_service.dart';
import 'package:fitness/ui/features/analytic/views/body/body_ui.dart';
import 'package:fitness/ui/features/fitness/views/body_composition_result_page.dart';
import 'package:flutter/material.dart';

/// Marks a progress photo that has a scan report, with its overall score.
class ReportBadge extends StatelessWidget {
  final int score;
  const ReportBadge({super.key, required this.score});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Scan report, score $score out of 100',
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: kBodyLime.withValues(alpha: 0.6)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.assignment_rounded, size: 11, color: kBodyLime),
              const SizedBox(width: 3),
              Text('$score', style: bodyText(10, weight: FontWeight.w800)),
            ],
          ),
        ),
      );
}

/// Opens the report saved with a photo.
class ViewReportButton extends StatelessWidget {
  final BodyCompositionResult report;
  final String imagePath;
  const ViewReportButton({super.key, required this.report, required this.imagePath});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: BodyButton(
          label: 'View report · ${report.physiqueScores.overall}/100',
          icon: Icons.assignment_rounded,
          onPressed: () {
            Analytics.track(AnalyticsEvents.bodyReportOpened);
            Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) =>
                  BodyCompositionResultPage(result: report, imagePath: imagePath, canSave: false),
            ));
          },
        ),
      );
}
