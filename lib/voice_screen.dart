import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'brand.dart';
import 'localization.dart';

class VoiceConversationScreen extends StatelessWidget {
  const VoiceConversationScreen({
    super.key,
    required this.temporary,
    required this.active,
    required this.status,
    required this.error,
    required this.languageMenu,
    required this.onBack,
    required this.onStart,
    required this.onInterrupt,
    required this.onVoiceSetup,
  });

  final bool temporary;
  final bool active;
  final String status;
  final String? error;
  final Widget languageMenu;
  final VoidCallback onBack, onStart;
  final VoidCallback? onInterrupt, onVoiceSetup;

  @override
  Widget build(BuildContext context) {
    final theme = Brand.theme(Brightness.dark);
    return Theme(
      data: theme,
      child: DecoratedBox(
        decoration: const BoxDecoration(gradient: Brand.night),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            foregroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            leading: IconButton(
              onPressed: onBack,
              tooltip: context.l10n.backToChat,
              icon: const BackButtonIcon(),
            ),
            title: Text(
              context.tr(
                temporary
                    ? appSource.temporaryVoiceConversation
                    : appSource.voiceConversation,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [languageMenu, const SizedBox(width: 8)],
          ),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedSwitcher(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        child: active
                            ? const _VoiceWaveform()
                            : SizedBox.square(
                                dimension: 148,
                                child: IconButton.filled(
                                  tooltip: context.tr(
                                    status == appSource.retryReply
                                        ? status
                                        : appSource.startVoiceConversation,
                                  ),
                                  onPressed: onStart,
                                  style: IconButton.styleFrom(
                                    backgroundColor: Brand.mint,
                                    foregroundColor: Brand.navy,
                                  ),
                                  iconSize: 60,
                                  icon: const Icon(Icons.mic_rounded),
                                ),
                              ),
                      ),
                      const SizedBox(height: 24),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          context.tr(status),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (temporary) ...[
                        const SizedBox(height: 8),
                        Text(
                          context.l10n.discardedWhenYouReturnHomeOpenAnother,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                      ],
                      if (error case final message?) ...[
                        const SizedBox(height: 16),
                        Text(
                          context.tr(message),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ],
                      if (onVoiceSetup != null)
                        TextButton(
                          onPressed: onVoiceSetup,
                          child: Text(
                            context.l10n.voiceSetupAndLanguageDownloads,
                          ),
                        ),
                      if (onInterrupt != null) ...[
                        const SizedBox(height: 12),
                        TextButton.icon(
                          onPressed: onInterrupt,
                          icon: const Icon(Icons.record_voice_over_outlined),
                          label: Text(context.l10n.interruptAndSpeak),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VoiceWaveform extends StatefulWidget {
  const _VoiceWaveform();

  @override
  State<_VoiceWaveform> createState() => _VoiceWaveformState();
}

class _VoiceWaveformState extends State<_VoiceWaveform>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      animation.stop();
    } else if (!animation.isAnimating) {
      animation.repeat();
    }
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    width: 148,
    height: 148,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Brand.mint.withValues(alpha: .10),
      border: Border.all(color: Brand.mint.withValues(alpha: .38)),
    ),
    child: AnimatedBuilder(
      animation: animation,
      builder: (context, _) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 6,
        children: [
          for (var index = 0; index < 5; index++)
            Container(
              width: 7,
              height:
                  12 +
                  (36 - (index - 2).abs() * 7) *
                      (.55 +
                          .45 *
                              math.sin(animation.value * math.pi * 2 + index)),
              decoration: BoxDecoration(
                color: Brand.mint,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
        ],
      ),
    ),
  );
}
