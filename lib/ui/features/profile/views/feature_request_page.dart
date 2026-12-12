import 'package:dio/dio.dart';
import 'package:fitness/data/services/analytics/analytics.dart';
import 'package:fitness/data/services/analytics/analytics_events.dart';
import 'package:fitness/data/services/diagnostics/error_log_service.dart';
import 'package:fitness/data/services/profile/feature_request_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

// ── Design tokens (matches profile_page.dart / BeFit dark theme) ───────────────
const _kBg     = Color(0xFF0A0C12);
const _kCard   = Color(0xFF111318);
const _kBorder = Color(0xFF1E2330);
const _kLime   = Color(0xFFCCFF00);
const _kDim    = Color(0x80FFFFFF);

IconData _iconFor(RequestCategory c) => switch (c) {
      RequestCategory.feature => Icons.lightbulb_outline_rounded,
      RequestCategory.bug => Icons.bug_report_outlined,
      RequestCategory.improvement => Icons.trending_up_rounded,
      RequestCategory.other => Icons.more_horiz_rounded,
    };

/// Lets the user describe a feature request or bug and saves it to the BeFit
/// database.
class FeatureRequestPage extends StatefulWidget {
  /// Replaces the server in tests.
  final FeatureRequestService? service;

  const FeatureRequestPage({super.key, this.service});

  @override
  State<FeatureRequestPage> createState() => _FeatureRequestPageState();
}

class _FeatureRequestPageState extends State<FeatureRequestPage> {
  late final FeatureRequestService _service = widget.service ?? FeatureRequestService();
  RequestCategory _category = RequestCategory.feature;
  bool _sending = false;
  final _titleCtl = TextEditingController();
  final _detailsCtl = TextEditingController();

  @override
  void dispose() {
    _titleCtl.dispose();
    _detailsCtl.dispose();
    super.dispose();
  }

  bool get _isValid => _titleCtl.text.trim().isNotEmpty && _detailsCtl.text.trim().isNotEmpty;

  void _say(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));

  Future<void> _submit() async {
    if (_sending) return;
    if (!_isValid) {
      _say('Please add a title and a short description.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    var sent = true;
    var tooMany = false;
    try {
      await _service.send(category: _category, title: _titleCtl.text, details: _detailsCtl.text);
    } catch (e, st) {
      sent = false;
      tooMany = e is DioException && e.response?.statusCode == 429;
      ErrorLogService.report(
          area: 'profile.feature_request', action: 'send', error: e, stackTrace: st);
    }
    // The words they typed stay out of analytics.
    Analytics.track(AnalyticsEvents.featureRequestSent,
        {'category': _category.api, 'success': sent});
    if (!mounted) return;
    setState(() => _sending = false);
    if (sent) {
      _say('Thanks! Your request has been sent.');
      Navigator.of(context).maybePop();
    } else {
      // What they typed is left in place to send again.
      _say(tooMany
          ? 'That is a lot at once. Try again in a minute.'
          : 'Your request could not be sent. Check your connection and try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kBg,
      appBar: AppBar(
        backgroundColor: _kBg,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 18),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text('Feature Request',
            style: GoogleFonts.poppins(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white)),
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              physics: const BouncingScrollPhysics(),
              children: [
                Center(
                  child: Container(
                    width: 64, height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _kLime.withValues(alpha: 0.1),
                      border: Border.all(color: _kLime.withValues(alpha: 0.3), width: 1.5),
                    ),
                    child: const Icon(Icons.lightbulb_outline_rounded, color: _kLime, size: 28),
                  ),
                ).animate().fadeIn(duration: 300.ms).scale(begin: const Offset(0.85, 0.85)),

                const SizedBox(height: 16),
                Text(
                  'Got an idea to make BeFit AI better? Tell us about it below.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(fontSize: 13, height: 1.5, color: _kDim),
                ).animate(delay: 60.ms).fadeIn(duration: 300.ms),

                const SizedBox(height: 24),
                _SectionLabel(label: 'Category', icon: Icons.category_outlined),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: RequestCategory.values.map((cat) {
                    final icon = _iconFor(cat);
                    final isSelected = _category == cat;
                    return GestureDetector(
                      onTap: () => setState(() => _category = cat),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: isSelected ? _kLime.withValues(alpha: 0.1) : _kCard,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: isSelected ? _kLime.withValues(alpha: 0.5) : _kBorder),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(icon, size: 14, color: isSelected ? _kLime : _kDim),
                          const SizedBox(width: 6),
                          Text(cat.label, style: GoogleFonts.inter(
                              fontSize: 12, fontWeight: FontWeight.w600,
                              color: isSelected ? _kLime : Colors.white)),
                        ]),
                      ),
                    );
                  }).toList(),
                ).animate(delay: 100.ms).fadeIn(duration: 300.ms),

                const SizedBox(height: 24),
                _SectionLabel(label: 'Title', icon: Icons.short_text_rounded),
                const SizedBox(height: 10),
                _TextField(
                  controller: _titleCtl,
                  hint: 'e.g. Dark mode for the workout timer',
                  maxLines: 1,
                  maxLength: FeatureRequestService.maxTitle,
                ),

                const SizedBox(height: 24),
                _SectionLabel(label: 'Details', icon: Icons.notes_rounded),
                const SizedBox(height: 10),
                _TextField(
                  controller: _detailsCtl,
                  hint: 'What would you like to see, and why would it help your workouts?',
                  maxLines: 6,
                  maxLength: FeatureRequestService.maxDetails,
                ),
                const SizedBox(height: 12),
                Text(
                  'Sent with your account so we can follow up on it.',
                  style: GoogleFonts.inter(fontSize: 11, color: _kDim),
                ),
              ],
            ),
          ),
          // ── Bottom CTA ────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: GestureDetector(
              onTap: _sending ? null : _submit,
              child: Container(
                width: double.infinity,
                height: 54,
                decoration: BoxDecoration(
                  color: _kLime,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [BoxShadow(color: _kLime.withValues(alpha: 0.3), blurRadius: 18, offset: const Offset(0, 6))],
                ),
                child: _sending
                    ? const Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.black),
                        ),
                      )
                    : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        const Icon(Icons.send_rounded, color: Colors.black, size: 18),
                        const SizedBox(width: 8),
                        Text('Submit Request', style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black)),
                      ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;
  final IconData icon;
  const _SectionLabel({required this.label, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Icon(icon, size: 15, color: _kDim),
      const SizedBox(width: 6),
      Text(label.toUpperCase(),
          style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: _kDim, letterSpacing: 0.8)),
    ]);
  }
}

class _TextField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final int maxLines;
  final int maxLength;
  const _TextField({
    required this.controller,
    required this.hint,
    required this.maxLines,
    required this.maxLength,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kBorder),
      ),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        maxLength: maxLength,
        textCapitalization: TextCapitalization.sentences,
        style: GoogleFonts.inter(fontSize: 14, color: Colors.white),
        cursorColor: _kLime,
        decoration: InputDecoration(
          // The app theme fills fields white; the box around this is the fill.
          filled: false,
          counterText: '',
          hintText: hint,
          hintStyle: GoogleFonts.inter(fontSize: 13, color: _kDim),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        ),
      ),
    );
  }
}
