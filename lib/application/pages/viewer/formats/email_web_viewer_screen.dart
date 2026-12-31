import 'package:folio_agent/application/core/utils/bidi_text.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';
import 'package:folio_agent/services/parsers/text/web_email_parsers.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Offline reader-mode viewer for sanitized HTML/XHTML/MHTML web pages and
/// RFC-5322 `.eml` / `.mbox` email archives.
///
/// Renders strictly local sanitized text blocks with zero remote network fetches,
/// full RTL/bidi support, email header metadata cards, attachment lists, and
/// in-document search highlighting.
class EmailWebViewerScreen extends StatefulWidget {
  const EmailWebViewerScreen({
    super.key,
    required this.document,
    required this.folderName,
    required this.model,
    this.initialTarget,
    this.initialReadingState,
    this.onReadingStateChanged,
    this.onOpenExternally,
  });

  final IndexedDocument document;
  final String folderName;
  final WebEmailDocumentModel model;
  final DocumentNavigationTarget? initialTarget;
  final DocumentReadingState? initialReadingState;
  final ValueChanged<DocumentReadingState>? onReadingStateChanged;
  final VoidCallback? onOpenExternally;

  @override
  State<EmailWebViewerScreen> createState() => _EmailWebViewerScreenState();
}

class _EmailWebViewerScreenState extends State<EmailWebViewerScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _findController = TextEditingController();
  String _findQuery = '';
  bool _showFindBar = false;

  @override
  void initState() {
    super.initState();
    final initialQ = widget.initialTarget?.highlightQuery?.trim() ?? '';
    if (initialQ.isNotEmpty) {
      _findQuery = initialQ;
      _findController.text = initialQ;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final savedOffset = widget.initialReadingState?.scrollOffset;
      if (savedOffset != null && savedOffset > 0 && _scrollController.hasClients) {
        _scrollController.jumpTo(savedOffset.clamp(0.0, _scrollController.position.maxScrollExtent));
      }
    });
  }

  @override
  void dispose() {
    if (_scrollController.hasClients) {
      widget.onReadingStateChanged?.call(
        DocumentReadingState(documentId: widget.document.id, scrollOffset: _scrollController.offset, updatedAt: DateTime.now().toUtc()),
      );
    }
    _scrollController.dispose();
    _findController.dispose();
    super.dispose();
  }

  List<String> get _highlightNeedles {
    final q = _findQuery.trim();
    if (q.isNotEmpty) return [q];
    return widget.initialTarget?.matchedTerms ?? const [];
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final needles = _highlightNeedles;

    return Scaffold(
      key: const Key('email_web_viewer_screen'),
      backgroundColor: colors.ground,
      appBar: AppBar(
        backgroundColor: colors.ground,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.model.title, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              '${widget.folderName} · ${widget.model.isEmail ? 'Email Archive' : 'Offline Sanitized Web Reader'}',
              style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Find in document',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => setState(() => _showFindBar = !_showFindBar),
          ),
          if (widget.onOpenExternally != null)
            IconButton(tooltip: 'Open externally', icon: const Icon(Icons.open_in_new_rounded), onPressed: widget.onOpenExternally),
        ],
      ),
      body: Column(
        children: [
          if (_showFindBar)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
              child: ShadInput(
                controller: _findController,
                placeholder: const Text('Find in page or email...'),
                trailing: IconButton(
                  icon: const Icon(Icons.close_rounded, size: AppIconSize.control),
                  onPressed: () => setState(() {
                    _showFindBar = false;
                    _findQuery = '';
                    _findController.clear();
                  }),
                ),
                onChanged: (v) => setState(() => _findQuery = v),
              ),
            ),
          Expanded(
            child: CenteredPageBody(
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 48),
                children: [
                  Row(
                    children: [
                      StatusPill(
                        label: widget.model.isEmail
                            ? '${widget.model.emailMessages.length} ${widget.model.emailMessages.length == 1 ? 'message' : 'messages'}'
                            : 'Offline sanitized · scripts & remote fetches blocked',
                        tone: StatusPillTone.success,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (widget.model.isEmail)
                    for (final msg in widget.model.emailMessages) ...[
                      _buildEmailCard(msg, needles, colors, textTheme),
                      const SizedBox(height: 16),
                    ]
                  else
                    DecoratedBox(
                      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final block in widget.model.webBlocks) ...[
                              _buildReaderBlock(block, needles, colors, textTheme),
                              const SizedBox(height: 12),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmailCard(EmailMessageModel msg, List<String> needles, ShadColorScheme colors, TextTheme textTheme) {
    return DecoratedBox(
      decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
      child: Padding(
        padding: const EdgeInsetsDirectional.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(msg.subject, textDirection: BidiText.detectDirection(msg.subject), style: textTheme.titleLarge),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsetsDirectional.all(12),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (msg.from.isNotEmpty) _metaRow('From', msg.from, colors, textTheme),
                  if (msg.to.isNotEmpty) _metaRow('To', msg.to, colors, textTheme),
                  if (msg.cc.isNotEmpty) _metaRow('Cc', msg.cc, colors, textTheme),
                  if (msg.date.isNotEmpty) _metaRow('Date', msg.date, colors, textTheme),
                  if (msg.messageId != null && msg.messageId!.isNotEmpty) _metaRow('Thread ID', msg.messageId!, colors, textTheme),
                ],
              ),
            ),
            if (msg.attachments.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final att in msg.attachments) StatusPill(label: 'Attachment: $att', tone: StatusPillTone.neutral)],
              ),
            ],
            const SizedBox(height: 16),
            for (final block in msg.bodyBlocks) ...[_buildReaderBlock(block, needles, colors, textTheme), const SizedBox(height: 12)],
          ],
        ),
      ),
    );
  }

  Widget _metaRow(String label, String value, ShadColorScheme colors, TextTheme textTheme) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(label, style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground)),
          ),
          Expanded(
            child: SelectableText(value, style: textTheme.bodySmall!.copyWith(color: colors.foreground)),
          ),
        ],
      ),
    );
  }

  Widget _buildReaderBlock(WebEmailTextBlock block, List<String> needles, ShadColorScheme colors, TextTheme textTheme) {
    final style = block.isHeading
        ? (block.headingLevel == 1 ? textTheme.headlineSmall! : textTheme.titleMedium!)
        : (block.isQuote
              ? textTheme.bodyMedium!.copyWith(color: colors.mutedForeground, fontStyle: FontStyle.italic)
              : textTheme.bodyMedium!);

    final textWidget = needles.isNotEmpty
        ? HighlightedText(
            text: block.text,
            spans: const ExcerptBuilder().findMatchSpans(block.text, needles),
            style: style,
            textDirection: BidiText.detectDirection(block.text),
          )
        : SelectableText(block.text, textDirection: BidiText.detectDirection(block.text), style: style);

    if (block.isQuote) {
      return Container(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: colors.border, width: 3)),
        ),
        child: textWidget,
      );
    }
    if (block.isListItem) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Text('•', style: style),
          ),
          Expanded(child: textWidget),
        ],
      );
    }
    return textWidget;
  }
}
