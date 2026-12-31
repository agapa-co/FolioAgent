import 'dart:async';

import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/components/highlighted_text.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/platform/i_speech_to_text_engine.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';
import 'package:folio_agent/services/search/keyword/excerpt_builder.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Audio & Voice Memo Transcript Viewer.
///
/// Displays a synced waveform scrubber bar alongside clickable timestamped
/// `[mm:ss]` transcript segments. Search hits and AI `[1]` citations jump
/// directly to the matching timestamp.
class AudioTranscriptViewerScreen extends StatefulWidget {
  const AudioTranscriptViewerScreen({
    super.key,
    required this.document,
    required this.folderName,
    required this.durationMs,
    required this.waveformPeaks,
    required this.segments,
    this.initialTarget,
    this.onOpenExternally,
  });

  final IndexedDocument document;
  final String folderName;
  final int durationMs;
  final List<double> waveformPeaks;
  final List<AudioTranscriptSegment> segments;
  final DocumentNavigationTarget? initialTarget;
  final VoidCallback? onOpenExternally;

  @override
  State<AudioTranscriptViewerScreen> createState() => _AudioTranscriptViewerScreenState();
}

class _AudioTranscriptViewerScreenState extends State<AudioTranscriptViewerScreen> {
  int _positionMs = 0;
  bool _isPlaying = false;
  Timer? _playbackTimer;

  int get _effectiveDurationMs {
    if (widget.durationMs > 0) return widget.durationMs;
    if (widget.segments.isNotEmpty) return widget.segments.last.endMs.clamp(1000, 36000000);
    return 1000;
  }

  @override
  void initState() {
    super.initState();
    final jumpMs = widget.initialTarget?.audioStartMs;
    if (jumpMs != null && jumpMs >= 0) {
      _positionMs = jumpMs.clamp(0, _effectiveDurationMs);
    }
  }

  @override
  void dispose() {
    _playbackTimer?.cancel();
    super.dispose();
  }

  void _togglePlayback() {
    if (_isPlaying) {
      _playbackTimer?.cancel();
      setState(() => _isPlaying = false);
      return;
    }
    setState(() => _isPlaying = true);
    _playbackTimer?.cancel();
    _playbackTimer = Timer.periodic(AppMotion.fast, (_) {
      if (!mounted) return;
      setState(() {
        _positionMs += 150;
        if (_positionMs >= _effectiveDurationMs) {
          _positionMs = _effectiveDurationMs;
          _isPlaying = false;
          _playbackTimer?.cancel();
        }
      });
    });
  }

  void _seekTo(int ms) {
    setState(() => _positionMs = ms.clamp(0, _effectiveDurationMs));
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final progress = (_positionMs / _effectiveDurationMs).clamp(0.0, 1.0);
    final needles = widget.initialTarget?.matchedTerms ?? const <String>[];

    return Scaffold(
      key: const Key('audio_transcript_viewer_screen'),
      backgroundColor: colors.ground,
      appBar: AppBar(
        backgroundColor: colors.ground,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.document.fileName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              '${widget.folderName} · Audio Transcript',
              style: textTheme.labelSmall!.copyWith(color: colors.mutedForeground),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          if (widget.onOpenExternally != null)
            IconButton(
              tooltip: 'Open in system audio player',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: widget.onOpenExternally,
            ),
        ],
      ),
      body: CenteredPageBody(
        child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 48),
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
              child: Padding(
                padding: const EdgeInsetsDirectional.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        ShadButton(
                          key: const Key('audio_play_pause_button'),
                          size: ShadButtonSize.sm,
                          leading: Icon(_isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, size: AppIconSize.control),
                          onPressed: _togglePlayback,
                          child: Text(_isPlaying ? 'Pause' : 'Play'),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          '${formatAudioTimestamp(_positionMs)} / ${formatAudioTimestamp(_effectiveDurationMs)}',
                          style: textTheme.labelLarge!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                        const Spacer(),
                        StatusPill(label: '${widget.segments.length} segments', tone: StatusPillTone.neutral),
                      ],
                    ),
                    const SizedBox(height: 16),
                    // Interactive waveform scrubber
                    SizedBox(
                      height: 48,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final peaks = widget.waveformPeaks.isEmpty ? List<double>.filled(48, 0.25) : widget.waveformPeaks;
                          return GestureDetector(
                            onTapDown: (details) {
                              final frac = (details.localPosition.dx / constraints.maxWidth).clamp(0.0, 1.0);
                              _seekTo((frac * _effectiveDurationMs).round());
                            },
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                for (var i = 0; i < peaks.length; i++)
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 1),
                                      child: Align(
                                        alignment: Alignment.center,
                                        child: Container(
                                          height: (peaks[i].clamp(0.1, 1.0) * 44).clamp(4.0, 44.0),
                                          decoration: BoxDecoration(
                                            color: (i / peaks.length) <= progress ? colors.primary : colors.border,
                                            borderRadius: BorderRadius.circular(AppRadii.xs),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (widget.segments.isEmpty)
              DecoratedBox(
                decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
                child: EmptyState(
                  icon: Icons.graphic_eq_rounded,
                  title: 'No offline transcript yet',
                  subtitle:
                      'Install an optional quantized ONNX Whisper or Moonshine Speech-to-Text pack in Settings → Models, then re-index this audio file for searchable timestamped transcripts.',
                  action: ShadButton.secondary(onPressed: () => context.push('/settings/models'), child: const Text('Open Model Manager')),
                ),
              )
            else
              for (var i = 0; i < widget.segments.length; i++) ...[
                _buildSegmentCard(widget.segments[i], i, needles, colors, textTheme),
                const SizedBox(height: 8),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentCard(AudioTranscriptSegment seg, int index, List<String> needles, ShadColorScheme colors, TextTheme textTheme) {
    final active = _positionMs >= seg.startMs && _positionMs <= seg.endMs;
    return DecoratedBox(
      key: Key('audio_segment_$index'),
      decoration: BoxDecoration(
        color: active ? colors.secondary : colors.card,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: active ? colors.primary : colors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: () => _seekTo(seg.startMs),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StatusPill(label: seg.formattedStart, tone: active ? StatusPillTone.primary : StatusPillTone.neutral, filled: active),
              const SizedBox(width: 12),
              Expanded(
                child: needles.isNotEmpty
                    ? HighlightedText(
                        text: seg.text,
                        spans: const ExcerptBuilder().findMatchSpans(seg.text, needles),
                        style: textTheme.bodyMedium!,
                      )
                    : Text(seg.text, style: textTheme.bodyMedium),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
