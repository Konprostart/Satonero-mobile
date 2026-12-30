import 'package:flutter/material.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_report.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Localized label for a report reason category.
String listingReportReasonLabel(BuildContext context, ListingReportReason reason) {
  final s = S.of(context)!;
  switch (reason) {
    case ListingReportReason.scamFraud:
      return s.marketReportReasonScam;
    case ListingReportReason.fakeOrMisleading:
      return s.marketReportReasonFake;
    case ListingReportReason.prohibitedItem:
      return s.marketReportReasonProhibited;
    case ListingReportReason.harassmentAbusive:
      return s.marketReportReasonHarassment;
    case ListingReportReason.spam:
      return s.marketReportReasonSpam;
    case ListingReportReason.other:
      return s.marketReportReasonOther;
  }
}

/// The buyer's report draft: they picked a reason and may have written a note.
class ListingReportDraft {
  final ListingReportReason reason;
  final String explanation;

  const ListingReportDraft({required this.reason, this.explanation = ''});
}

/// Opens the "Report listing" dialog: pick a reason, add an optional
/// explanation, then review the report before it is sent.
///
/// Returns the draft to send, or null when the user cancelled. Nothing is
/// submitted from here — the caller validates and sends it, then shows the
/// success/failure notice.
Future<ListingReportDraft?> showReportListingDialog(
  BuildContext context, {
  required String listingTitle,
  required String listingId,
}) {
  return showDialog<ListingReportDraft>(
    context: context,
    builder: (ctx) => _ReportListingDialog(
      listingTitle: listingTitle,
      listingId: listingId,
    ),
  );
}

class _ReportListingDialog extends StatefulWidget {
  final String listingTitle;
  final String listingId;

  const _ReportListingDialog({
    required this.listingTitle,
    required this.listingId,
  });

  @override
  State<_ReportListingDialog> createState() => _ReportListingDialogState();
}

class _ReportListingDialogState extends State<_ReportListingDialog> {
  static const _maxChars = kListingReportMaxExplanationChars;

  ListingReportReason? _reason;
  final _explanation = TextEditingController();
  bool _reviewing = false;

  @override
  void dispose() {
    _explanation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colors(context);
    final s = S.of(context)!;

    return AlertDialog(
      backgroundColor: colors.cardBackground,
      title: Text(
        _reviewing ? s.marketReportReviewTitle : s.marketReportListingTitle,
        style: TextStyle(color: colors.textPrimary),
      ),
      content: SingleChildScrollView(
        child: _reviewing
            ? _buildReview(context, colors, s)
            : _buildForm(context, colors, s),
      ),
      actions: _reviewing
          ? [
              TextButton(
                onPressed: () => setState(() => _reviewing = false),
                child: Text(s.marketReportEdit),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(ListingReportDraft(
                  reason: _reason!,
                  explanation: _explanation.text.trim(),
                )),
                child: Text(s.marketReportSend),
              ),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(s.marketReportCancel),
              ),
              FilledButton(
                onPressed: _reason == null
                    ? null
                    : () => setState(() => _reviewing = true),
                child: Text(s.marketReportReview),
              ),
            ],
    );
  }

  Widget _buildForm(BuildContext context, AppColors colors, S s) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.marketReportListingBody(widget.listingId),
          style: TextStyle(color: colors.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: 12),
        Text(
          s.marketReportReasonLabel,
          style: TextStyle(
            color: colors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 4),
        for (final reason in ListingReportReason.values)
          RadioListTile<ListingReportReason>(
            key: Key('reportReason_${reason.wireValue}'),
            value: reason,
            groupValue: _reason,
            onChanged: (v) => setState(() => _reason = v),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              listingReportReasonLabel(context, reason),
              style: TextStyle(color: colors.textPrimary, fontSize: 13),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          s.marketReportExplanationLabel,
          style: TextStyle(
            color: colors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('reportExplanationField'),
          controller: _explanation,
          maxLines: 3,
          maxLength: _maxChars,
          onChanged: (_) => setState(() {}),
          style: TextStyle(color: colors.textPrimary, fontSize: 13),
          decoration: InputDecoration(
            hintText: s.marketReportExplanationHint,
            hintStyle: TextStyle(color: colors.textSubtle, fontSize: 12),
            counterText: '${_explanation.text.length}/$_maxChars',
          ),
        ),
      ],
    );
  }

  Widget _buildReview(BuildContext context, AppColors colors, S s) {
    final reason = _reason!;
    final explanation = _explanation.text.trim();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(context, s.marketReportReviewListing, widget.listingTitle),
        _row(context, s.marketReportReasonLabel,
            listingReportReasonLabel(context, reason)),
        if (explanation.isNotEmpty)
          _row(context, s.marketReportExplanationLabel, explanation),
        const SizedBox(height: 10),
        Text(
          s.marketReportReviewNote,
          style: TextStyle(color: colors.textSubtle, fontSize: 12),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    final colors = AppTheme.colors(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label,
                style: TextStyle(color: colors.textSecondary, fontSize: 12)),
          ),
          Expanded(
            child: Text(value,
                style: TextStyle(color: colors.textPrimary, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}
