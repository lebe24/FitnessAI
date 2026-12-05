import 'dart:io';

import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'package:fitness/data/services/fitness/body_composition_service.dart';
import 'package:fitness/data/services/fitness/progress_photo_service.dart';
import 'package:fitness/ui/features/analytic/views/body/body_ui.dart';
import 'package:flutter/material.dart';

/// Pinned under a new scan report: keeps it, and its photo, in Progress Photos.
class SaveReportBar extends StatefulWidget {
  final BodyCompositionResult result;
  final String imagePath;
  final ProgressPhotoService? photos;

  const SaveReportBar({super.key, required this.result, required this.imagePath, this.photos});

  @override
  State<SaveReportBar> createState() => _SaveReportBarState();
}

class _SaveReportBarState extends State<SaveReportBar> {
  late final ProgressPhotoService _photos = widget.photos ?? ProgressPhotoService();
  // When this report was first shown: one report, however often it is saved.
  final _scannedAt = DateTime.now();
  bool _saving = false;
  bool _saved = false;

  Future<void> _save() async {
    if (_saving || _saved) return;
    setState(() => _saving = true);
    var ok = true;
    try {
      await _photos.saveReport(
        image: File(widget.imagePath),
        report: widget.result.rawJson,
        scannedAt: _scannedAt,
      );
    } catch (e) {
      debugPrint('Saving the scan report failed: $e');
      ok = false;
    }
    // Neither the scores nor the photo go to analytics.
    Analytics.track(AnalyticsEvents.bodyReportSaved, {'success': ok});
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = ok;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Saved. Find it in Stats under Progress Photos.'
          : 'The report could not be saved. Try again.'),
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) => Material(
        color: kBodyBg,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: BodyButton(
                    label: _saved ? 'Saved to Progress Photos' : 'Save report',
                    icon: _saved ? Icons.check_rounded : Icons.bookmark_add_outlined,
                    busy: _saving,
                    onPressed: _saved || _saving ? null : _save,
                  ),
                ),
                const SizedBox(height: 6),
                Text('The photo and report are kept on this phone.',
                    style: bodyText(10.5, color: kBodyMuted)),
              ],
            ),
          ),
        ),
      );
}
