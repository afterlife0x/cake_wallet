import "dart:async";
import "dart:math" as math;

import "package:cake_nearby/src/session.dart";
import "package:cake_nearby/src/transport.dart";
import "package:cake_nearby/src/ui/nearby_art.dart";
import "package:cake_nearby/src/ui/nearby_brand.dart";
import "package:cake_nearby/src/ui/nearby_painter.dart";
import "package:cake_nearby/src/ui/symbols.dart";
import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:flutter/scheduler.dart";
import "package:flutter/services.dart";
import "package:nearby_protocol/nearby_protocol.dart";

/// Texts supplied by the feature that uses the nearby experience.
@immutable
class NearbyLabels {
  const NearbyLabels({
    required this.searching,
    required this.searchingHint,
    required this.found,
    required this.foundHint,
    required this.connectManually,
    required this.linking,
    required this.verifyTitle,
    required this.verifyHint,
    required this.codesMatch,
    required this.codesDiffer,
    required this.waitingForOther,
    required this.working,
    required this.done,
    required this.doneHint,
    required this.close,
    required this.cancel,
    required this.failure,
  });

  final String searching;
  final String searchingHint;
  final String found;
  final String foundHint;
  final String connectManually;
  final String linking;
  final String verifyTitle;
  final String verifyHint;
  final String codesMatch;
  final String codesDiffer;
  final String waitingForOther;
  final String working;
  final String done;
  final String doneHint;
  final String close;
  final String cancel;

  /// The message for a failed session; `detail` is the feature's own reason
  /// when it gave one (see [NearbyException.detail]).
  final String Function(NearbyFailure failure, String? detail) failure;
}

/// The plugin's channel, for the display metrics Android reports.
const _display = MethodChannel("cake.nearby");

/// Full-screen nearby interaction: a cloud of particles that forms the app's
/// mark, a light along the top edge when the other phone is near, a light
/// wave on touch, the verification code, and the exchange, where the mark
/// dissolves into particles through the top edge and the other app's mark
/// falls in and forms. Each step has a Core Haptics pattern.
///
/// Runs [session] with [protocol]. With no [protocol], the session is run
/// by the caller (for example a coordinator linking several phones one after
/// another) and the experience only shows it. [onFinished] is called with
/// whether it completed when the user leaves. Respects the system "Reduce Motion"
/// setting.
class NearbyExperience extends StatefulWidget {
  const NearbyExperience({
    required this.session,
    required this.labels,
    required this.protocol,
    required this.onFinished,
    this.brand,
    this.peerBrand,
    super.key,
  });

  final NearbySession session;
  final NearbyLabels labels;
  final Future<void> Function(NearbyVerifiedChannel channel)? protocol;
  final ValueChanged<bool> onFinished;

  /// The app's mark and palette; a neutral look from the theme when null.
  final NearbyBrand? brand;

  /// The other app's mark, which this phone shows once the exchange is done.
  final NearbyBrand? peerBrand;

  @override
  State<NearbyExperience> createState() => _NearbyExperienceState();
}

class _NearbyExperienceState extends State<NearbyExperience> with TickerProviderStateMixin {
  late final _failure =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 450));
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  late final _codeIn =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  late final _lift = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  late final _edge = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));
  final _time = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker(_onTick);
  late final Listenable _repaint = Listenable.merge([_time, _lift, _failure, _edge]);

  // Seconds since opening at which each step of the choreography started.
  double? _formAt, _touchAt, _outAt, _inAt;
  double _lastBeat = -10;
  NearbyCloud? _own;
  NearbyCloud? _peer;
  bool _artRequested = false;

  NearbyState _state = const NearbyState(NearbyPhase.searching);
  bool _answered = false;
  bool _showManual = false;
  bool _reduceMotion = false;
  Timer? _manualHint;
  final List<Timer> _ticks = [];

  // Android only: the brightness of the app around the experience, for the
  // system bar icons on leaving, and the display's corner radius in logical
  // pixels once known.
  Brightness _hostBrightness = Brightness.dark;
  double? _displayCorner;

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    widget.session.state.addListener(_onState);
    unawaited(_ticker.start());
    unawaited(_run());
    if (_android) {
      unawaited(_loadDisplayCorner());
    }
  }

  /// The radius Android reports for the display's top corners (API 31+), so
  /// the edge light follows the real outline as it does on iPhone.
  Future<void> _loadDisplayCorner() async {
    num? pixels;
    try {
      pixels = await _display.invokeMethod<num>("cornerRadius");
    } on Exception {
      pixels = null;
    }
    if (!mounted || pixels == null) {
      return;
    }
    final radius = pixels.toDouble() / MediaQuery.devicePixelRatioOf(context);
    setState(() => _displayCorner = radius);
  }

  void _onTick(Duration elapsed) {
    final now = elapsed.inMicroseconds / 1e6;
    _time.value = now;
    // While waiting for the touch, a soft haptic pulse each time the mark
    // takes off on its hop towards the top edge.
    final formAt = _formAt;
    if (_state.phase == NearbyPhase.found && formAt != null && !_reduceMotion) {
      final since = now - formAt - NearbyMotion.formed;
      if (since > 0) {
        final hop = (since / NearbyMotion.hopPeriod).floor();
        final takeOff = formAt +
            NearbyMotion.formed +
            hop * NearbyMotion.hopPeriod +
            NearbyMotion.hopTakeOff * NearbyMotion.hopPeriod;
        if (now >= takeOff && _lastBeat < takeOff) {
          _lastBeat = now;
          unawaited(NearbyHaptics.play(NearbyHaptics.pulse));
        }
      }
    }
  }

  Future<void> _loadArt() async {
    final own = widget.brand;
    final peer = widget.peerBrand;
    final arts = await Future.wait([
      own == null ? Future<NearbyArt?>.value() : NearbyArt.load(own),
      peer == null ? Future<NearbyArt?>.value() : NearbyArt.load(peer),
    ]);
    if (!mounted) {
      for (final art in arts) {
        art?.image.dispose();
      }
      return;
    }
    setState(() {
      if (arts[0] != null) _own = NearbyCloud(arts[0], own!, 101);
      if (arts[1] != null) _peer = NearbyCloud(arts[1], peer!, 202);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.of(context).disableAnimations;
    _hostBrightness = Theme.of(context).brightness;
    if (!_artRequested) {
      _artRequested = true;
      unawaited(_loadArt());
    }
  }

  /// The session reports its outcome through [NearbySession.state]; the user
  /// leaves the completion or failure screen with the close action.
  Future<void> _run() async {
    final protocol = widget.protocol;
    if (protocol == null) return;
    try {
      await widget.session.run(protocol);
    } on NearbyException {
      // Shown by the failed phase.
    }
  }

  void _onState() {
    final next = widget.session.state.value;
    final previous = _state.phase;
    setState(() => _state = next);
    if (next.phase == previous) return;
    switch (next.phase) {
      case NearbyPhase.searching:
        break;
      case NearbyPhase.found:
        _formAt ??= _time.value;
        _edge.animateTo(1,
            curve: Curves.easeOutCubic, duration: const Duration(milliseconds: 1600));
        _manualHint?.cancel();
        _manualHint = Timer(const Duration(seconds: 6), () {
          if (mounted && _state.phase == NearbyPhase.found) setState(() => _showManual = true);
        });
      case NearbyPhase.linking:
        _manualHint?.cancel();
        _showManual = false;
        _formAt ??= _time.value - NearbyMotion.formed;
        _touchAt = _time.value;
        _edge.animateTo(1, curve: Curves.easeOutCubic);
      case NearbyPhase.verify:
        _answered = false;
        _lift.animateTo(1, curve: Curves.easeOutCubic);
        _edge.animateTo(0, curve: Curves.easeInCubic);
        _codeIn.forward(from: 0);
        _scheduleTicks();
      case NearbyPhase.working:
        // The mark leaves through the top edge while the Guardian is sealed
        // and sent.
        _lift.animateTo(0, curve: Curves.easeInOutCubic);
        _edge.animateTo(.8, curve: Curves.easeOutCubic);
        _outAt = _time.value;
        unawaited(NearbyHaptics.play(NearbyHaptics.tick));
      case NearbyPhase.done:
        // The other app's mark falls in once this one has fully left.
        final now = _time.value, out = _outAt;
        final start = out == null ? now : math.max(now, out + NearbyMotion.outTotal);
        _outAt ??= now;
        _inAt = start;
        final landed = start - now + NearbyMotion.fall + NearbyMotion.fallSpread;
        _ticks.add(
          Timer(Duration(milliseconds: (landed * 1000).round()), () {
            if (mounted) _edge.animateTo(0, curve: Curves.easeIn);
          }),
        );
      case NearbyPhase.failed:
        _lift.animateTo(0, curve: Curves.easeInOutCubic);
        _edge.animateTo(0, curve: Curves.easeIn);
        _failure.animateTo(1, curve: Curves.easeOut);
        if (next.failure != NearbyFailure.cancelled) _shake.forward(from: 0);
    }
  }

  /// One tick per symbol, timed with its spring-in animation.
  void _scheduleTicks() {
    for (final timer in _ticks) {
      timer.cancel();
    }
    _ticks.clear();
    for (var i = 0; i < nearbyCodeLength; i++) {
      _ticks.add(
        Timer(
          Duration(milliseconds: 120 + i * 110),
          () => NearbyHaptics.play(NearbyHaptics.tick),
        ),
      );
    }
  }

  @override
  void dispose() {
    _own?.art?.image.dispose();
    _peer?.art?.image.dispose();
    widget.session.state.removeListener(_onState);
    _manualHint?.cancel();
    for (final timer in _ticks) {
      timer.cancel();
    }
    // A session the caller runs (no protocol) belongs to the caller, which
    // may show it again or move on to its next phone: only the close button
    // cancels it.
    if (widget.protocol != null && _state.phase.index < NearbyPhase.done.index) {
      unawaited(widget.session.cancel());
    }
    // App bars restyle only the status bar: the navigation bar goes back to
    // the platform's contrast scrim and to icons for the app's brightness.
    if (_android) {
      SystemChrome.setSystemUIOverlayStyle(_hostBars(_hostBrightness));
    }
    _ticker.dispose();
    _time.dispose();
    for (final controller in [_failure, _shake, _codeIn, _lift, _edge]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _close(bool completed) {
    if (!completed && _state.phase.index < NearbyPhase.done.index) {
      unawaited(widget.session.cancel());
    }
    widget.onFinished(completed);
  }

  NearbyVisuals _visuals() {
    final t = _time.value;
    return NearbyVisuals(
      time: t,
      formAt: _formAt,
      touchAt: _touchAt,
      outAt: _outAt,
      inAt: _inAt,
      lift: _lift.value,
      failure: _failure.value,
      edge: _edge.value,
      beat: _state.phase == NearbyPhase.found ? math.exp(-(t - _lastBeat) / .18) : 0,
      reduceMotion: _reduceMotion,
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = _page(context);
    if (!_android) {
      return page;
    }
    // Android draws a light scrim behind three-button navigation and uses the
    // app's icon colors; the experience is dark from edge to edge as on
    // iPhone. The back button closes like the close button, so the caller
    // learns whether the exchange completed.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _close(_state.phase == NearbyPhase.done);
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarIconBrightness: Brightness.light,
          systemNavigationBarContrastEnforced: false,
        ),
        child: page,
      ),
    );
  }

  static SystemUiOverlayStyle _hostBars(Brightness brightness) {
    final icons = brightness == Brightness.dark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarIconBrightness: icons,
      systemNavigationBarIconBrightness: icons,
      systemNavigationBarContrastEnforced: true,
    );
  }

  /// Material 3 uses the sparkle splash only on Android; iPhone shows the
  /// plain ripple. The same ripple on both, unless the app chose another.
  InteractiveInkFeatureFactory? _splash(BuildContext context) =>
      _android && identical(Theme.of(context).splashFactory, InkSparkle.splashFactory)
          ? InkRipple.splashFactory
          : null;

  Widget _page(BuildContext context) {
    final brand = _brand;
    final accent = brand.palette[brand.palette.length > 1 ? 1 : 0];
    final labels = widget.labels;
    return Scaffold(
      backgroundColor: brand.background,
      body: AnimatedBuilder(
        animation: _shake,
        builder: (context, child) {
          final t = _shake.value;
          final dx = t == 0 || t == 1 ? 0.0 : math.sin(t * math.pi * 6) * 14 * (1 - t);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: NearbyPainter(
                    visuals: _visuals,
                    brand: brand,
                    own: _own,
                    peer: _peer,
                    repaint: _repaint,
                  ),
                ),
              ),
            ),
            _edgeLight(context, brand),
            SafeArea(
              child: Column(
                children: [
                  Align(
                    alignment: AlignmentDirectional.topEnd,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: IconButton(
                        style: _android
                            ? IconButton.styleFrom(splashFactory: _splash(context))
                            : null,
                        tooltip: _state.phase.index >= NearbyPhase.done.index
                            ? labels.close
                            : labels.cancel,
                        color: Colors.white70,
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => _close(_state.phase == NearbyPhase.done),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(28, 0, 28, 24),
                        child: AnimatedSwitcher(
                          duration: Duration(milliseconds: _reduceMotion ? 0 : 380),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) => FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: Tween(begin: const Offset(0, 0.06), end: Offset.zero)
                                  .animate(animation),
                              child: child,
                            ),
                          ),
                          child: KeyedSubtree(
                            key: ValueKey((_state.phase, _answered, _showManual)),
                            child: _panel(context, accent),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Display corner radius: 55 pt with the Dynamic Island, 47 pt with a
  /// notch, and a gentle curve on square displays such as the iPhone SE.
  /// Android reports its own (API 31+); the status bar height there says
  /// nothing about the corners, so a square or unknown display gets the
  /// same gentle curve.
  double _cornerRadius(BuildContext context) {
    if (_android) {
      return math.max(18, _displayCorner ?? 0);
    }
    final top = MediaQuery.viewPaddingOf(context).top;
    return top >= 54 ? 55 : (top >= 44 ? 47 : 18);
  }

  Widget _edgeLight(BuildContext context, NearbyBrand brand) {
    final radius = _cornerRadius(context);
    // The band ends on a whole device pixel. A partly covered last row is
    // not faded by the mask and shows as a thin line across the screen, as
    // at 2.75x on Android; at 2x and 3x the height is already whole.
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final height = ((radius + 320) * pixelRatio).floorToDouble() / pixelRatio;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: height,
      child: IgnorePointer(
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            // An eased fall-off over a long distance, so the light dies away
            // down the sides instead of stopping.
            colors: const [
              Color(0xFFFFFFFF),
              Color(0xFFFFFFFF),
              Color(0xC0FFFFFF),
              Color(0x80FFFFFF),
              Color(0x45FFFFFF),
              Color(0x1CFFFFFF),
              Color(0x06FFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: [
              0,
              (radius + 8) / height,
              (radius + 50) / height,
              (radius + 100) / height,
              (radius + 155) / height,
              (radius + 210) / height,
              (radius + 260) / height,
              1,
            ],
          ).createShader(rect),
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size.infinite,
              painter: NearbyEdgePainter(
                visuals: _visuals,
                brand: brand,
                cornerRadius: radius,
                screenSize: MediaQuery.sizeOf(context),
                repaint: _repaint,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _text(BuildContext context, String title, [String? hint]) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall
                ?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
          ),
          if (hint != null) ...[
            const SizedBox(height: 10),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white70, height: 1.35),
            ),
          ],
        ],
      ),
    );
  }

  Widget _primary(String label, VoidCallback onPressed, Color accent) => SizedBox(
        width: double.infinity,
        height: 52,
        child: FilledButton(
          style: FilledButton.styleFrom(
            splashFactory: _splash(context),
            backgroundColor: accent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          onPressed: onPressed,
          child: Text(label),
        ),
      );

  Widget _secondary(String label, VoidCallback onPressed) => TextButton(
        style: TextButton.styleFrom(
          foregroundColor: Colors.white70,
          minimumSize: const Size(0, 48),
          splashFactory: _splash(context),
        ),
        onPressed: onPressed,
        child: Text(label),
      );

  NearbyBrand get _brand =>
      widget.brand ?? NearbyBrand.neutral(Theme.of(context).colorScheme.primary);

  Widget _panel(BuildContext context, Color accent) {
    final brand = _brand;
    final labels = widget.labels;
    final session = widget.session;
    switch (_state.phase) {
      case NearbyPhase.searching:
        return _text(context, labels.searching, labels.searchingHint);
      case NearbyPhase.found:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _text(context, labels.found, labels.foundHint),
            if (_showManual) ...[
              const SizedBox(height: 16),
              _secondary(labels.connectManually, session.touchManually),
            ],
          ],
        );
      case NearbyPhase.linking:
        return _text(context, labels.linking);
      case NearbyPhase.verify:
        if (_answered) return _text(context, labels.waitingForOther);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _text(context, labels.verifyTitle),
            const SizedBox(height: 20),
            _code(context, brand.palette),
            const SizedBox(height: 16),
            Text(
              labels.verifyHint,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white60),
            ),
            const SizedBox(height: 18),
            _primary(
              labels.codesMatch,
              () {
                setState(() => _answered = true);
                session.answerCode(true);
              },
              accent,
            ),
            _secondary(labels.codesDiffer, () => session.answerCode(false)),
          ],
        );
      case NearbyPhase.working:
        return _text(context, labels.working);
      case NearbyPhase.done:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _text(context, labels.done, labels.doneHint),
            const SizedBox(height: 22),
            _primary(labels.close, () => _close(true), brand.success),
          ],
        );
      case NearbyPhase.failed:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _text(
                context, labels.failure(_state.failure ?? NearbyFailure.operation, _state.detail)),
            const SizedBox(height: 22),
            _secondary(labels.close, () => _close(false)),
          ],
        );
    }
  }

  Widget _code(BuildContext context, List<Color> palette) {
    final code = _state.code ?? const [];
    return Semantics(
      container: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 14.0;
          final size = math.min(
            46.0,
            (constraints.maxWidth - gap * (nearbyCodeLength - 1)) / nearbyCodeLength,
          );
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < code.length; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                _SymbolIn(
                  index: code[i],
                  size: size,
                  animation: CurvedAnimation(
                    parent: _codeIn,
                    curve: Interval(i * 0.1, 0.55 + i * 0.1, curve: Curves.easeOutBack),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// One code symbol, without a frame, springing into place.
class _SymbolIn extends StatelessWidget {
  const _SymbolIn({required this.index, required this.size, required this.animation});
  final int index;
  final double size;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: animation,
        builder: (context, child) {
          final t = animation.value;
          return Opacity(
            opacity: t.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, 14 * (1 - t)),
              child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
            ),
          );
        },
        child: NearbySymbol(index: index, size: size),
      );
}
