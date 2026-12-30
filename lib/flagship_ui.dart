import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'run_log.dart';

const obsidian = Color(0xFF09090B);
const surfaceOne = Color(0xFF131316);
const surfaceTwo = Color(0xFF1C1C21);
const selectedSurface = Color(0xFF26262E);
const cleanWhite = Color(0xFFFAFAFA);
const ink = Color(0xFFF4F4F6);
const secondaryInk = Color(0xFFA1A1AA);
const mutedInk = Color(0xFF63636E);
const ice = Color(0xFF60A5FA);
const fineLine = Color(0x12FFFFFF);
const graphiteGlass = Color(0xC7141418);
const flagshipCurve = Cubic(.22, 1, .36, 1);
const flagshipMotion = Duration(milliseconds: 260);
const mono = TextStyle(
  fontFamily: 'JetBrains Mono',
  fontFeatures: [ui.FontFeature.tabularFigures()],
  fontFamilyFallback: ['Noto Sans SC', 'sans-serif'],
);

Duration uiMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : flagshipMotion;

class LineIcon extends StatelessWidget {
  const LineIcon(this.name, {super.key, this.size = 19, this.color});
  final String name;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/lucide/$name.svg',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(
      color ?? IconTheme.of(context).color ?? secondaryInk,
      BlendMode.srcIn,
    ),
    excludeFromSemantics: true,
  );
}

class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 24,
    this.shadow = false,
    this.color = graphiteGlass,
    this.blur = 24,
    this.outline = true,
  });
  final Widget child;
  final double radius;
  final double blur;
  final Color color;
  final bool shadow;
  final bool outline;
  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: shadow
            ? const [
                BoxShadow(
                  color: Color(0x8C000000),
                  blurRadius: 32,
                  offset: Offset(0, 12),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: corners,
        child: BackdropFilter(
          filter: ui.ImageFilter.compose(
            inner: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            outer: const ui.ColorFilter.matrix([
              1.47244,
              -.42912,
              -.04332,
              0,
              0,
              -.12756,
              1.17088,
              -.04332,
              0,
              0,
              -.12756,
              -.42912,
              1.55668,
              0,
              0,
              0,
              0,
              0,
              1,
              0,
            ]),
          ),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: outline
                ? BoxDecoration(
                    borderRadius: corners,
                    border: Border.all(color: fineLine),
                  )
                : const BoxDecoration(),
            child: ColoredBox(
              color: color,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: outline
                      ? const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [0, .055, 1],
                          colors: [
                            Color(0x14FFFFFF),
                            Color(0x04FFFFFF),
                            Colors.transparent,
                          ],
                        )
                      : null,
                ),
                child: Material(type: MaterialType.transparency, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.enabled = true});
  final Widget child;
  final bool enabled;
  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool pressed = false;
  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: widget.enabled
        ? (_) => setState(() => pressed = true)
        : null,
    onPointerUp: (_) => setState(() => pressed = false),
    onPointerCancel: (_) => setState(() => pressed = false),
    child: AnimatedScale(
      scale: pressed && widget.enabled ? .96 : 1,
      duration: uiMotion(context),
      curve: flagshipCurve,
      child: widget.child,
    ),
  );
}

class ChromeButton extends StatelessWidget {
  const ChromeButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.size = 19,
    this.color = secondaryInk,
    this.face,
    this.faceSize = 32,
    this.faceRadius = 999,
  });
  final String tooltip;
  final String icon;
  final VoidCallback? onPressed;
  final double size;
  final Color color;
  final Color? face;
  final double faceSize;
  final double faceRadius;
  @override
  Widget build(BuildContext context) => PressScale(
    enabled: onPressed != null,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        foregroundColor: color,
        disabledForegroundColor: mutedInk,
        overlayColor: cleanWhite,
        minimumSize: const Size(44, 44),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: AnimatedContainer(
        width: face == null ? size : faceSize,
        height: face == null ? size : faceSize,
        duration: uiMotion(context),
        curve: flagshipCurve,
        decoration: BoxDecoration(
          color: face,
          borderRadius: BorderRadius.circular(faceRadius),
        ),
        alignment: Alignment.center,
        child: AnimatedSwitcher(
          duration: uiMotion(context),
          switchInCurve: flagshipCurve,
          child: LineIcon(icon, key: ValueKey(icon), size: size),
        ),
      ),
    ),
  );
}

class StatusDot extends StatefulWidget {
  const StatusDot(this.color, {super.key, this.pulsing = false});
  final Color color;
  final bool pulsing;
  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot>
    with SingleTickerProviderStateMixin {
  late final animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1250),
  );
  void update() {
    if (widget.pulsing && !MediaQuery.disableAnimationsOf(context)) {
      if (!animation.isAnimating) animation.repeat(reverse: true);
    } else {
      animation.stop();
      animation.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    update();
  }

  @override
  void didUpdateWidget(StatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pulsing != widget.pulsing) update();
  }

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    builder: (context, _) => Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        color: widget.color,
        shape: BoxShape.circle,
        boxShadow: widget.pulsing
            ? [
                BoxShadow(
                  color: widget.color.withValues(
                    alpha: .2 + animation.value * .28,
                  ),
                  blurRadius: 4 + animation.value * 5,
                ),
              ]
            : null,
      ),
    ),
  );
}

class ExecutionTrace extends StatefulWidget {
  const ExecutionTrace({super.key, required this.run});
  final RunLog run;
  @override
  State<ExecutionTrace> createState() => _ExecutionTraceState();
}

class _ExecutionTraceState extends State<ExecutionTrace> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final running = run.status == 'running';
    final label = switch (run.status) {
      'completed' => '已完成',
      'failed' => '未完成',
      'stopped' => '已停止',
      _ => '进行中',
    };
    final summary =
        '${running ? '' : '${(run.elapsedMs / 1000).toStringAsFixed(1)}s · '}${run.toolCount} 次网页检索';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PressScale(
            child: Semantics(
              expanded: expanded,
              button: true,
              child: Material(
                color: const Color(0x08FFFFFF),
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => expanded = !expanded),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 32),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StatusDot(
                            running ? ice : secondaryInk,
                            pulsing: running,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: DefaultTextStyle(
                              style: mono.copyWith(
                                color: secondaryInk,
                                fontSize: 11,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('执行过程 · $label'),
                                  Flexible(child: Text(' · $summary')),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          AnimatedRotation(
                            turns: expanded ? .5 : 0,
                            duration: uiMotion(context),
                            curve: flagshipCurve,
                            child: const LineIcon(
                              'chevron-down',
                              size: 13,
                              color: secondaryInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: uiMotion(context),
            curve: flagshipCurve,
            alignment: Alignment.topLeft,
            child: !expanded
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(left: 12, top: 8, bottom: 3),
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        border: Border(
                          left: BorderSide(
                            color: Color(0x1FFFFFFF),
                            width: 1.5,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final step in run.steps)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Text(
                                  step,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: secondaryInk,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
