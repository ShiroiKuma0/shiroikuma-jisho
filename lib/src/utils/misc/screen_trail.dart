import 'package:flutter/material.dart';

/// The screens of a look-up chain — the kanji finder, a kanji's page, a
/// stacked search — and the way back and forward through them.
///
/// Back is the navigator's own pop. A screen left that way is remembered
/// here, so that "forward" can open it again; opening anything new
/// forgets the remembered screens, as a browser does.
class ScreenTrail {
  ScreenTrail._();

  static final List<Route<dynamic> Function()> _forward = [];

  /// How many screens "forward" can still reopen.
  static final ValueNotifier<int> forwardCount = ValueNotifier<int>(0);

  static bool _silent = false;

  /// Open a new screen of the chain. [create] builds its route, and is
  /// kept to build it again when the screen is reopened by [forward].
  static Future<T?> push<T>(
    NavigatorState navigator,
    Route<T> Function() create,
  ) {
    _clear();
    return navigator.push<T>(create());
  }

  /// Reopen the screen that was last left with back.
  static void forward(BuildContext context) {
    if (_forward.isEmpty) return;
    final create = _forward.removeLast();
    forwardCount.value = _forward.length;
    Navigator.of(context).push(create());
  }

  /// Close every screen of the chain, down to whatever opened the first.
  static void closeAll(BuildContext context) {
    final navigator = Navigator.of(context);
    silently(() => navigator.popUntil((route) => route is! TrailRoute));
  }

  /// Run [pops] without remembering the screens it closes, and forget
  /// the remembered ones: the chain is being left, not stepped through.
  static void silently(VoidCallback pops) {
    _silent = true;
    try {
      pops();
    } finally {
      _silent = false;
      _clear();
    }
  }

  static void _clear() {
    _forward.clear();
    forwardCount.value = 0;
  }

  static void _left(Route<dynamic> Function()? reopen) {
    if (_silent || reopen == null) return;
    _forward.add(reopen);
    forwardCount.value = _forward.length;
  }
}

/// A route of the look-up chain; see [ScreenTrail].
mixin TrailRoute<T> on Route<T> {
  /// Builds this screen's route again, or null when it cannot be
  /// reopened.
  Route<dynamic> Function()? get reopen;

  @override
  bool didPop(T? result) {
    final bool popped = super.didPop(result);
    if (popped) ScreenTrail._left(reopen);
    return popped;
  }
}

/// A chain screen that slides in as any other page.
class TrailMaterialRoute<T> extends MaterialPageRoute<T> with TrailRoute<T> {
  /// Create the route.
  TrailMaterialRoute({required super.builder, this.reopen, super.settings});

  @override
  final Route<dynamic> Function()? reopen;
}

/// A chain screen that appears at once, without a transition.
class TrailInstantRoute<T> extends PageRouteBuilder<T> with TrailRoute<T> {
  /// Create the route.
  TrailInstantRoute({
    required WidgetBuilder builder,
    this.reopen,
    super.settings,
  }) : super(
         pageBuilder: (context, _, _) => builder(context),
         transitionDuration: Duration.zero,
         reverseTransitionDuration: Duration.zero,
       );

  @override
  final Route<dynamic> Function()? reopen;
}

/// The "forward" arrow of a chain screen's top bar: dimmed while there is
/// no screen to reopen.
class TrailForwardButton extends StatelessWidget {
  /// Create the button.
  const TrailForwardButton({required this.tooltip, super.key});

  /// The tooltip.
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ScreenTrail.forwardCount,
      builder: (context, count, _) => IconButton(
        tooltip: tooltip,
        icon: const Icon(Icons.arrow_forward),
        onPressed: count == 0 ? null : () => ScreenTrail.forward(context),
      ),
    );
  }
}
