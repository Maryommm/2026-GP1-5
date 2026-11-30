// Crop Recommendation screen ("What to plant").
//
// This file has four parts:
//   1. CropRecommendationScreen - loads the data and picks which view to show.
//   2. _SetupView / _LoadingView / _ErrorView - the three questions about
//      the user's setup, the loading view, and the error view.
//   3. _ResultsView and its parts - the category buttons and the crop cards.
//   4. Drawing helpers - the card outline and the dashed line.

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/crop_recommendation.dart';
import '../services/auth_service.dart';
import '../services/crop_recommendation_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/backgrounds.dart';
import '../widgets/category_chip.dart';
import '../widgets/character.dart';
import '../widgets/entrance.dart';
import '../widgets/ethmar_buttons.dart';
import '../widgets/page_routes.dart';
import 'login_screen.dart';

/// Loads the crops after the first [loaded] ones, for the same request.
typedef LoadMoreCrops = Future<List<CropRecommendation>> Function(
    CropRecommendationResult first, int loaded);

/// Asks about the user's setup (pot or ground, sunlight, watering), then
/// shows one of three states: loading, error or results.
class CropRecommendationScreen extends StatefulWidget {
  const CropRecommendationScreen({super.key, this.load, this.loadMore});

  /// Loads the first page of recommendations for the user's answers.
  final Future<CropRecommendationResult> Function(GrowingSetup setup)? load;

  /// Loads the next page when the user scrolls to the end of a list.
  final LoadMoreCrops? loadMore;

  @override
  State<CropRecommendationScreen> createState() =>
      _CropRecommendationScreenState();
}

class _CropRecommendationScreenState extends State<CropRecommendationScreen> {
  // Gets the recommendations from the API.
  late final _service = CropRecommendationService();
  late final _load = widget.load ?? _service.recommend;
  late final LoadMoreCrops _loadMore = widget.loadMore ?? _service.nextPage;
  // Nothing is loaded until the user answers the questions, so the server
  // uses their real setup instead of guessing.
  GrowingSetup? _setup;
  Future<CropRecommendationResult>? _future;

  void _start(GrowingSetup setup) => setState(() {
        _setup = setup;
        _future = _load(setup);
      });

  // The braces are needed: `() => _future = ...` would return the Future,
  // and setState doesn't allow that.
  void _retry() => setState(() {
        _future = _load(_setup!);
      });

  // Go back to the first question, e.g. to pick a sunnier spot.
  void _changeAnswers() => setState(() {
        _setup = null;
        _future = null;
      });

  // True after we send the user to the phone's settings to allow location,
  // so we try again automatically when they come back to the app.
  bool _sentToSettings = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _onResume() {
    if (!_sentToSettings || _setup == null) return;
    _sentToSettings = false;
    _retry();
  }

  void _openSettings(String status) {
    _sentToSettings = true;
    CropRecommendationService.openLocationSettings(status);
  }

  // The server doesn't accept the sign-in anymore: sign out and open Login
  // with the email filled in.
  Future<void> _signInAgain() async {
    final auth = AuthService();
    final email = auth.currentSession?.email ?? '';
    try {
      await auth.signOut();
    } catch (_) {
      // Login signs the user in again either way.
    }
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      riseRoute(LoginScreen(email: email)),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final future = _future;
    // The questions can't be skipped; the only way out is the back button.
    if (future == null) {
      return Scaffold(
        body: LeafPrintBackground(child: _SetupView(onDone: _start)),
      );
    }
    return Scaffold(
      body: FutureBuilder<CropRecommendationResult>(
          future: future,
          builder: (context, snap) {
            final loading = snap.connectionState != ConnectionState.done;
            // Only the results use the recommender's own background.
            var showingResults = false;
            final Widget child;
            // Still loading: show the loading animation.
            if (loading) {
              child = const _LoadingView();
              // The request failed: show the error message.
            } else if (snap.hasError || snap.data == null) {
              child = _ErrorView(
                error: snap.error,
                onRetry: _retry,
                onOpenSettings: _openSettings,
                onSignIn: _signInAgain,
              );
              // It worked but returned no crops: show the "no crops" message.
            } else if (snap.data!.crops.isEmpty) {
              child = _ErrorView(
                onRetry: _retry,
                empty: true,
                // Without full sun, the sunlight is the likely reason, not the area's
                // climate.
                lowSun: _setup?.sunlight != Sunlight.full,
                onChangeAnswers: _changeAnswers,
              );
              // Success: show the crop cards.
            } else {
              child = _ResultsView(
                result: snap.data!,
                loadMore: _loadMore,
                onChangeAnswers: _changeAnswers,
                onRetry: _retry,
              );
              showingResults = true;
            }
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 350),
              child: KeyedSubtree(
                key: ValueKey(snap.connectionState),
                // The results use the recommender's background, with hills and clouds
                // behind Thamoor. Loading, "no crops" and error views use the normal
                // background.
                child: LeafPrintBackground(
                  image: showingResults
                      ? 'assets/images/ethmar_recommender_background.png'
                      : LeafPrintBackground.asset,
                  // Move the clouds and hills a little lower, to leave space behind the
                  // title.
                  shiftDown: showingResults ? 0.04 : 0,
                  child: child,
                ),
              ),
            );
          },
        ),
    );
  }
}

/// One question about the user's setup, and its answers.
class _Question {
  const _Question(this.text, this.options);
  final String text;
  final List<_Answer> options;
}

class _Answer {
  const _Answer(this.icon, this.title, this.hint);
  final IconData icon;
  final String title;
  final String hint;
}

/// Asks three questions, one per page, before anything is loaded:
///   1. Pot or ground. A pot uses potting soil, so the server uses a
///      neutral pH. The ground uses the soil of the user's area.
///   2. Hours of direct sun.
///   3. How often the user will water.
/// The back button goes to the previous question, or leaves the screen
/// from the first one.
class _SetupView extends StatefulWidget {
  const _SetupView({required this.onDone});
  final ValueChanged<GrowingSetup> onDone;

  @override
  State<_SetupView> createState() => _SetupViewState();
}

class _SetupViewState extends State<_SetupView> {
  // The index of the chosen answer for each question, in order.
  final _answers = <int>[];

  void _answer(int index) {
    final answers = [..._answers, index];
    if (answers.length < 3) {
      setState(() => _answers.add(index));
      return;
    }
    widget.onDone(GrowingSetup(
      planting: Planting.values[answers[0]],
      sunlight: Sunlight.values[answers[1]],
      water: Watering.values[answers[2]],
    ));
  }

  void _back() => setState(() => _answers.removeLast());

  List<_Question> _questions(S s) => [
        _Question(s.cropPlantingQuestion, [
          _Answer(Icons.local_florist_rounded, s.cropPlantingPot,
              s.cropPlantingPotHint),
          _Answer(Icons.grass_rounded, s.cropPlantingGround,
              s.cropPlantingGroundHint),
        ]),
        _Question(s.cropSunQuestion, [
          _Answer(Icons.wb_sunny_rounded, s.cropSunFull, s.cropSunFullHint),
          _Answer(Icons.wb_cloudy_rounded, s.cropSunPartial,
              s.cropSunPartialHint),
          _Answer(Icons.nights_stay_rounded, s.cropSunShade,
              s.cropSunShadeHint),
        ]),
        _Question(s.cropWaterQuestion, [
          _Answer(Icons.water_drop_outlined, s.cropWaterLow,
              s.cropWaterLowHint),
          _Answer(Icons.water_drop_rounded, s.cropWaterMedium,
              s.cropWaterMediumHint),
          _Answer(Icons.waves_rounded, s.cropWaterHigh, s.cropWaterHighHint),
        ]),
      ];

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final step = _answers.length;
    final question = _questions(s)[step];
    return PopScope(
      // The phone's back gesture also goes to the previous question.
      canPop: step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 12, top: 8),
              child: EthmarBackButton(
                tooltip: s.back,
                onPressed: step == 0 ? null : _back,
              ),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Entrance(
                    key: ValueKey(step),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const EthmarCharacter(
                          name: 'ethmar_buddy_thinking',
                          height: 130,
                        ),
                        const SizedBox(height: 20),
                        Text(
                          s.cropSetupStep(step + 1),
                          textAlign: TextAlign.center,
                          style: AppText.small(context),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          question.text,
                          textAlign: TextAlign.center,
                          style: AppText.title(context).copyWith(fontSize: 24),
                        ),
                        if (step == 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            s.cropSetupWhy,
                            textAlign: TextAlign.center,
                            style: AppText.body(context),
                          ),
                        ],
                        const SizedBox(height: 24),
                        for (var i = 0; i < question.options.length; i++) ...[
                          if (i > 0) const SizedBox(height: 12),
                          _SetupOption(
                            answer: question.options[i],
                            onTap: () => _answer(i),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One answer, shown as a large card you can tap.
class _SetupOption extends StatelessWidget {
  const _SetupOption({required this.answer, required this.onTap});
  final _Answer answer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.featureCard,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          child: Row(
            children: [
              Icon(answer.icon, size: 34, color: AppColors.forest),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      answer.title,
                      style: AppText.title(context).copyWith(fontSize: 18),
                    ),
                    const SizedBox(height: 2),
                    Text(answer.hint, style: AppText.small(context)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: AppColors.forest),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown while the recommendations are loading.
class _LoadingView extends StatefulWidget {
  const _LoadingView();

  @override
  State<_LoadingView> createState() => _LoadingViewState();
}

class _LoadingViewState extends State<_LoadingView> {
  int _step = 0;
  late final Timer _timer;

  @override
  // Show the next loading message every 1.1 seconds.
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 1100), (t) {
      if (_step >= 2) return t.cancel();
      setState(() => _step++);
    });
  }

  @override
  void dispose() {
    // Stop the timer when the screen closes.
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    // The loading messages, in the app's current language.
    final steps = s.cropLoadingSteps;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Back button in the top corner.
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, top: 8),
            child: EthmarBackButton(tooltip: s.back),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 40),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          width: 200,
                          height: 200,
                          decoration: const BoxDecoration(
                            color: AppColors.featureCard,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const EthmarCharacter(
                          name: 'ethmar_buddy_thinking',
                          height: 190,
                        ),
                      ],
                    ),
                    const SizedBox(height: 32),
                    SizedBox(
                      height: 56,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        child: Text(
                          steps[_step],
                          key: ValueKey(_step),
                          textAlign: TextAlign.center,
                          style: AppText.title(context).copyWith(fontSize: 22),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: const LinearProgressIndicator(
                        minHeight: 6,
                        color: AppColors.forest,
                        backgroundColor: AppColors.featureCard,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown when loading fails, or when no crop suits the area.
class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.onRetry,
    this.onOpenSettings,
    this.onSignIn,
    this.error,
    this.empty = false,
    this.lowSun = false,
    this.onChangeAnswers,
  });
  final VoidCallback onRetry;

  /// True when there are no crops because the spot gets less than full sun.
  final bool lowSun;

  /// Goes back to the setup questions.
  final VoidCallback? onChangeAnswers;

  /// Opens the phone's settings for a LOCATION_OFF or LOCATION_BLOCKED error.
  final ValueChanged<String>? onOpenSettings;

  /// Sends the user to Login for an UNAUTHENTICATED error.
  final VoidCallback? onSignIn;
  final Object? error;

  /// True when the request worked but no crop suits the area this month.
  final bool empty;

  /// The error's status, e.g. 'LOCATION_DENIED' (null for other errors).
  String? get _status {
    final e = error;
    return e is CropRecommendationException ? e.status : null;
  }

  String _message(S s) {
    if (empty) return lowSun ? s.cropNoCropsLowSun : s.cropNoCrops;
    return switch (_status) {
      'UNAUTHENTICATED' => s.cropErrorSignIn,
      'UNAVAILABLE' => s.cropErrorClimate,
      'NETWORK' => s.cropErrorOffline,
      // Denied once or permanently: the same message, so the user sees one
      // way to allow location (see _actions).
      'LOCATION_DENIED' || 'LOCATION_BLOCKED' => s.cropLocationDenied,
      'LOCATION_OFF' => s.cropLocationOff,
      'LOCATION_UNAVAILABLE' => s.cropLocationUnavailable,
      _ => s.cropError,
    };
  }

  /// The main button, plus a smaller "Try again" link when the main button
  /// opens the phone's settings.
  List<Widget> _actions(S s) {
    final change = onChangeAnswers;
    if (empty && lowSun && change != null) {
      return [EthmarButton(label: s.cropChangeAnswers, onPressed: change)];
    }
    final status = _status;
    // Trying again won't help until the user signs in again.
    final signIn = onSignIn;
    if (signIn != null && status == 'UNAUTHENTICATED') {
      return [EthmarButton(label: s.loginButton, onPressed: signIn)];
    }
    // Denied once: trying again shows the location prompt again. Denied
    // permanently: Android won't show the prompt again, so the same button
    // opens the phone's settings instead. The screen tries again
    // automatically when the user comes back.
    final open = onOpenSettings;
    if (status == 'LOCATION_DENIED' ||
        (status == 'LOCATION_BLOCKED' && open != null)) {
      return [
        EthmarButton(
          label: s.mapAllowLocation,
          onPressed: status == 'LOCATION_BLOCKED'
              ? () => open!(status!)
              : onRetry,
        ),
      ];
    }
    // Off: only the phone's settings can turn location on.
    if (open != null && status == 'LOCATION_OFF') {
      return [
        EthmarButton(label: s.cropOpenSettings, onPressed: () => open(status!)),
        const SizedBox(height: 4),
        EthmarLink(label: s.tryAgain, onTap: onRetry),
      ];
    }
    return [EthmarButton(label: s.tryAgain, onPressed: onRetry)];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    // Print the real error in the debug console for developers.
    if (error != null) debugPrint('crop recommendations failed: $error');
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, top: 8),
            child: EthmarBackButton(tooltip: s.back),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const EthmarCharacter(
                    name: 'ethmar_buddy_worried',
                    height: 160,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    _message(s),
                    textAlign: TextAlign.center,
                    style: AppText.body(context),
                  ),
                  const SizedBox(height: 24),
                  ..._actions(s),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Results view: one crop card per crop.
String _weatherCharacter(GrowingConditions c) {
  if (c.rainMm > 50) return 'ethmar_rainy_day_character';
  if (c.tempLow <= 8) return 'ethmar_cold_day_character';
  if (c.tempHigh >= 30) return 'ethmar_sunny_day_character';
  return 'ethmar_cloudy_day_character';
}

/// The crops of one category, in the order the recommendation gave them.
class _CategoryGroup {
  _CategoryGroup(this.category);
  final CropCategory category;
  // Filled in by _groupByCategory below.
  final crops = <CropRecommendation>[];
}

/// Groups crops by category. Categories are ordered by their best crop, so
/// the category of the top suggestion comes first.
List<_CategoryGroup> _groupByCategory(List<CropRecommendation> crops) {
  final groups = <CropCategory, _CategoryGroup>{};
  for (final crop in crops) {
    groups
        .putIfAbsent(crop.category, () => _CategoryGroup(crop.category))
        .crops
        .add(crop);
  }
  return groups.values.toList();
}

/// The illustration on the crop card. The pictures have a near-white
/// background, so the card face is white to blend with them.
String _categoryPhoto(CropCategory cat) => switch (cat) {
      CropCategory.herb => 'assets/images/ethmar_herbs_photo.png',
      CropCategory.legume => 'assets/images/ethmar_legumes_photo.png',
      CropCategory.root => 'assets/images/ethmar_root_veg_photo.png',
      CropCategory.vegetable => 'assets/images/ethmar_veg_photo.png',
      CropCategory.fruit => 'assets/images/ethmar_fruits_photo.png',
      _ => cat.image,
    };

/// Swipe left or right between categories. Each category's cards scroll up
/// and down.
class _ResultsView extends StatefulWidget {
  const _ResultsView({
    required this.result,
    required this.loadMore,
    required this.onChangeAnswers,
    required this.onRetry,
  });
  final CropRecommendationResult result;
  final LoadMoreCrops loadMore;
  final VoidCallback onChangeAnswers;

  /// Asks the server again. Offered when the soil pH was only an average.
  final VoidCallback onRetry;

  @override
  State<_ResultsView> createState() => _ResultsViewState();
}

class _ResultsViewState extends State<_ResultsView> {
  // All crops loaded so far, best first. One more page is added each time
  // the user scrolls to the end of a list.
  late final _crops = [...widget.result.crops];
  late var _groups = _groupByCategory(_crops);
  final _categoryPages = PageController(viewportFraction: 0.88);
  late var _chipKeys = [for (final _ in _groups) GlobalKey()];
  int _category = 0;
  bool _swipedSideways = false;

  // Paging. If a page fails, we wait for "Try again" instead of retrying on
  // every scroll.
  late int _total = widget.result.total;
  bool _loadingMore = false;
  bool _moreFailed = false;

  bool get _hasMore => _crops.length < _total;

  Future<void> _loadMore() async {
    if (_loadingMore || _moreFailed || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.loadMore(widget.result, _crops.length);
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        // An empty page means the list ended early, so stop asking.
        if (page.isEmpty) _total = _crops.length;
        _crops.addAll(page);
        // Existing categories keep their place; new ones are added at the end.
        _groups = _groupByCategory(_crops);
        _chipKeys = [
          ..._chipKeys,
          for (var i = _chipKeys.length; i < _groups.length; i++) GlobalKey(),
        ];
      });
    } catch (e) {
      debugPrint('more crop recommendations failed: $e');
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _moreFailed = true;
      });
    }
  }

  void _retryMore() {
    setState(() => _moreFailed = false);
    _loadMore();
  }

  /// Shown under the last card of every list while a page loads, or after
  /// one failed.
  Widget? _listFooter(S s) {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(
              strokeWidth: 2.6,
              color: AppColors.forest,
            ),
          ),
        ),
      );
    }
    if (_moreFailed) {
      return Column(
        children: [
          Text(
            s.cropMoreFailed,
            textAlign: TextAlign.center,
            style: AppText.small(context),
          ),
          EthmarLink(label: s.tryAgain, onTap: _retryMore),
        ],
      );
    }
    return null;
  }

  @override
  void dispose() {
    _categoryPages.dispose();
    super.dispose();
  }

  void _animate(PageController controller, int page) {
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpToPage(page);
    } else {
      controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  // Runs when the user swipes to a different category page.
  void _onCategoryChanged(int i) {
    setState(() {
      _category = i;
      _swipedSideways = true;
    });
    final chip = _chipKeys[i].currentContext;
    if (chip != null) {
      Scrollable.ensureVisible(
        chip,
        alignment: 0.5,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 250),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final conditions = widget.result.conditions;
    final showSwipeHint = !_swipedSideways && _groups.length > 1;
    final footer = _listFooter(S.of(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CompactHeader(conditions: conditions),
        // In shade only a few crops can grow. We say that the light is the reason,
        // so the user doesn't think it's their area's climate.
        if (widget.result.setup.sunlight == Sunlight.shade)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: _LowSunNote(onChangeAnswers: widget.onChangeAnswers),
          ),
        // The area's soil data couldn't be loaded, so an average pH was used. We
        // tell the user and let them try again for a more exact result.
        if (widget.result.soilPhEstimated)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: _SoilEstimatedNote(onRetry: widget.onRetry),
          ),
        const SizedBox(height: 10),
        Entrance(
          delay: const Duration(milliseconds: 150),
          child: _CategoryBar(
            groups: _groups,
            selected: _category,
            chipKeys: _chipKeys,
            onSelect: (i) => _animate(_categoryPages, i),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Entrance(
            delay: const Duration(milliseconds: 220),
            offset: 24,
            child: PageView.builder(
              controller: _categoryPages,
              itemCount: _groups.length,
              onPageChanged: _onCategoryChanged,
              itemBuilder: (context, i) => _PacketSlot(
                controller: _categoryPages,
                index: i,
                child: _CropList(
                  crops: _groups[i].crops,
                  footer: footer,
                  onEndReached: _loadMore,
                ),
              ),
            ),
          ),
        ),
        // A one-time hint about swiping between categories. It takes no space once
        // it's no longer needed.
        if (showSwipeHint)
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              6,
              16,
              MediaQuery.paddingOf(context).bottom + 8,
            ),
            child: const _SwipeHint(),
          ),
      ],
    );
  }
}

/// "Swipe to explore crop categories" with a left-right arrow, centred.
///
/// The text keeps its normal size if it fits on one line. On narrow
/// screens it gets a little smaller, down to [_minFontSize], and if it
/// still doesn't fit it wraps to a second line. It is never cut off.
/// The user's text size setting is still respected.
class _SwipeHint extends StatelessWidget {
  const _SwipeHint();

  static const _iconSize = 18.0;
  static const _gap = 6.0;
  static const _minFontSize = 11.0;

  @override
  Widget build(BuildContext context) {
    final text = S.of(context).cropSwipeHint;
    final base = AppText.small(context, color: AppColors.earthBrown);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final locale = Localizations.localeOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth - _iconSize - _gap;

        // Find the biggest size (starting from the normal one) that fits on one
        // line.
        var style = base;
        var fitsOneLine = false;
        for (var size = base.fontSize ?? 13;
            size >= _minFontSize;
            size -= 0.5) {
          style = base.copyWith(fontSize: size);
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: direction,
            textScaler: scaler,
            locale: locale,
            maxLines: 1,
          )..layout();
          fitsOneLine = painter.width <= available;
          painter.dispose();
          if (fitsOneLine) break;
        }

        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.swap_horiz_rounded,
              size: _iconSize,
              color: AppColors.earthBrown,
            ),
            const SizedBox(width: _gap),
            Flexible(
              child: Text(
                text,
                // One line if it fits; otherwise wrap, but never cut.
                maxLines: fitsOneLine ? 1 : null,
                softWrap: true,
                textAlign: TextAlign.center,
                style: style,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The crop cards of one category, one under the other.
/// Kept alive so each category remembers its scroll position.
class _CropList extends StatefulWidget {
  const _CropList({
    required this.crops,
    required this.onEndReached,
    this.footer,
  });
  final List<CropRecommendation> crops;

  /// Called when the user scrolls near the bottom, to load the next page.
  final VoidCallback onEndReached;

  /// The paging spinner or "Try again", under the last ticket.
  final Widget? footer;

  @override
  State<_CropList> createState() => _CropListState();
}

class _CropListState extends State<_CropList>
    with AutomaticKeepAliveClientMixin {
  static const _gap = 16.0;

  // Start loading the next page this many pixels before the real end, so it
  // is usually ready before the user reaches the bottom.
  static const _loadAhead = 600.0;

  @override
  bool get wantKeepAlive => true;

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis == Axis.vertical &&
        n.metrics.extentAfter < _loadAhead) {
      widget.onEndReached();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final crops = widget.crops;
    final footer = widget.footer;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ListView.separated(
        // Lets a short list be scrolled too, so the user can reach its end.
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          top: 4,
          bottom: MediaQuery.paddingOf(context).bottom + 16,
        ),
        itemCount: crops.length + (footer == null ? 0 : 1),
        separatorBuilder: (_, _) => const SizedBox(height: _gap),
        itemBuilder: (context, j) => j == crops.length
            ? footer!
            : Semantics(
                container: true,
                label: '${j + 1} / ${crops.length}',
                child: _SeedPacket(crop: crops[j]),
              ),
      ),
    );
  }
}

/// The category chips under the header. They show which category is open,
/// and tapping one jumps to it.
class _CategoryBar extends StatelessWidget {
  const _CategoryBar({
    required this.groups,
    required this.selected,
    required this.chipKeys,
    required this.onSelect,
  });
  final List<_CategoryGroup> groups;
  final int selected;
  final List<GlobalKey> chipKeys;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          for (var i = 0; i < groups.length; i++)
            Padding(
              key: chipKeys[i],
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: CategoryChip(
                label: categoryLabel(groups[i].category, context),
                icon: categoryIcon(groups[i].category),
                count: groups[i].crops.length,
                selected: i == selected,
                onTap: () => onSelect(i),
              ),
            ),
        ],
      ),
    );
  }
}

/// The header of the results view: back button, title, Thamoor and the
/// conditions.
class _CompactHeader extends StatelessWidget {
  const _CompactHeader({required this.conditions});
  final GrowingConditions conditions;

  // The same as EthmarCenteredHeader without an action.
  static const _sideWidth = 64.0;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final titleStyle = AppText.title(context).copyWith(fontSize: 26);
    return Padding(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 4),
      child: Stack(
        children: [
          // A row of space for the back button and title (they are drawn on top,
          // below), then the subtitle next to Thamoor, then the conditions.
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 48),
              const SizedBox(height: 18),
              // The subtitle on one side and Thamoor on the other (in front of the hills
              // in the background).
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 24, end: 24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Entrance(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ExcludeSemantics(
                              child: Visibility(
                                visible: false,
                                maintainSize: true,
                                maintainAnimation: true,
                                maintainState: true,
                                child: Text(
                                  s.cropTitle,
                                  maxLines: 2,
                                  style: titleStyle,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              s.cropAccent,
                              style: AppText.accent(
                                context,
                                size: 17,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Entrance(
                      delay: const Duration(milliseconds: 120),
                      child: EthmarCharacter(
                        name: _weatherCharacter(conditions),
                        height: 96,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 24, end: 24),
                child: _ConditionsRow(conditions: conditions),
              ),
            ],
          ),
          // The back button and title on top, laid out like EthmarCenteredHeader:
          // equal space on both sides keeps the title centred. It takes no height of
          // its own, so it doesn't push the layout down.
          Positioned(
            top: 0,
            left: 16,
            right: 16,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _sideWidth,
                  height: 48,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: EthmarBackButton(tooltip: s.back),
                  ),
                ),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Center(
                      child: Entrance(
                        // Wraps to a second line on narrow phones instead of shrinking or being
                        // cut off.
                        child: Text(
                          s.cropTitle,
                          textAlign: TextAlign.center,
                          style: titleStyle,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: _sideWidth),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The area, the month, and this month's average temperatures.
class _ConditionsRow extends StatelessWidget {
  const _ConditionsRow({required this.conditions});
  final GrowingConditions conditions;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = conditions;
    final temps =
        '${String.fromCharCode(0x2066)}${c.tempLow}–${c.tempHigh}°C'
        '${String.fromCharCode(0x2069)}';
    return Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        _Condition(icon: Icons.place_rounded, text: c.city.of(context)),
        _Condition(
          icon: Icons.calendar_month_rounded,
          text: s.monthName(c.month),
        ),
        _Condition(icon: Icons.thermostat_rounded, text: temps),
      ],
    );
  }
}


class _Condition extends StatelessWidget {
  const _Condition({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: AppColors.forest),
        const SizedBox(width: 5),
        Text(
          text,
          style: AppText.small(
            context,
            color: AppColors.textPrimary,
          ).copyWith(fontSize: 13.5, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}


class _PacketSlot extends StatelessWidget {
  const _PacketSlot({
    required this.controller,
    required this.index,
    required this.child,
  });
  final PageController controller;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: AnimatedBuilder(
        animation: controller,
        child: child,
        builder: (context, child) {
          final ready =
              controller.hasClients && controller.position.haveDimensions;
          final page = ready ? controller.page! : 0.0;
          final d = (page - index).abs().clamp(0.0, 1.0);
          return Opacity(
            opacity: 1 - 0.35 * d,
            child: reduce
                ? child
                : Transform.scale(scale: 1 - 0.07 * d, child: child),
          );
        },
      ),
    );
  }
}

/// One crop drawn as a card: a zig-zag top, a white face, a dashed line,
/// then the care facts.
class _SeedPacket extends StatelessWidget {
  const _SeedPacket({required this.crop});
  final CropRecommendation crop;

  @override
  Widget build(BuildContext context) {
    return PhysicalShape(
      clipper: const _PacketClipper(),
      clipBehavior: Clip.antiAlias,
      // White, because the category pictures have a near-white background and
      // blend into the card.
      color: AppColors.surface,
      elevation: 3,
      shadowColor: AppColors.earthBrown.withValues(alpha: 0.25),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PacketFace(crop: crop),
          CustomPaint(
            size: const Size.fromHeight(2),
            painter: _PerforationPainter(
              AppColors.earthBrown.withValues(alpha: 0.45),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
            child: _CareFacts(crop: crop),
          ),
        ],
      ),
    );
  }
}

/// The top of the card: badges, crop name and reason on the start side,
/// and the category picture on the end side (mirrored in Arabic).
class _PacketFace extends StatelessWidget {
  const _PacketFace({required this.crop});
  final CropRecommendation crop;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Stack(
      children: [
        // A soft brown band along the zig-zag edge.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: _PacketClipper.crimp + 8,
          child: ColoredBox(
            color: AppColors.earthBrown.withValues(alpha: 0.18),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            20,
            _PacketClipper.crimp + 18,
            12,
            // A small gap under the face, so the dashed line sits a little higher.
            6,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The same as the extra gap above the name. The column is centred, so the
                    // badges stay in place and the name moves down by this gap.
                    const SizedBox(height: 6),
                    // How well the crop matches the area, and the model's score as a
                    // percentage. The planting months are in the care facts ("Best time").
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _Badge(
                          text: s.cropBand(crop.band),
                          color: AppColors.earthBrown,
                          background: AppColors.backgroundAlt,
                        ),
                        if (crop.scorePercent case final percent?)
                          _Badge(
                            // Keeps "87%" in this order in Arabic too.
                            text: '${String.fromCharCode(0x2066)}$percent%'
                                '${String.fromCharCode(0x2069)}',
                            color: AppColors.forest,
                            background: AppColors.featureCard,
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      crop.name.of(context),
                      style: AppText.display(context).copyWith(fontSize: 30),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ExcludeSemantics(
                child: Image.asset(
                  _categoryPhoto(crop.category),
                  width: 120,
                  height: 120,
                  cacheWidth: 400,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One care fact.
class _Fact {
  const _Fact(this.icon, this.label, this.value, {this.ltr = false});
  final IconData icon;
  final String label;
  final String value;
  final bool ltr;
}

class _CareFacts extends StatelessWidget {
  const _CareFacts({required this.crop});
  final CropRecommendation crop;

  /// "40–100 days", or one number when both ends are the same.
  static String _range(int min, int max) => min == max ? '$min' : '$min–$max';

  /// Height in metres: a whole number for 10 or more, otherwise one decimal
  /// place.
  static String _meters(double m) => m >= 10
      ? m.round().toString()
      : m.toStringAsFixed(1).replaceAll('.0', '');

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    // Read the crop's data. Some values can be missing (null or empty).
    final minTemp = crop.minTemp, maxTemp = crop.maxTemp;
    final water = s.cropWater(crop.waterNeed);
    final bestTime = s.monthRanges(crop.bestMonths);
    final harvest = crop.harvestDays;
    final height = crop.heightM;
    final tips = crop.tips;

    // Build the list of facts, skipping any the crop doesn't have.
    final facts = [
      if (minTemp != null && maxTemp != null)
        _Fact(
          Icons.thermostat_rounded,
          s.cropTempRange,
          '${_range(minTemp, maxTemp)}°C',
          ltr: true,
        ),
      if (water.isNotEmpty)
        _Fact(Icons.water_drop_rounded, s.cropWaterNeed, water),
      if (bestTime.isNotEmpty)
        _Fact(Icons.calendar_month_rounded, s.cropBestTime, bestTime),
      // For trees the growing time is the fruiting season, not the time until
      // the first harvest, so trees show their height instead.
      if (harvest != null && crop.category != CropCategory.fruit)
        _Fact(
          Icons.agriculture_rounded,
          s.cropHarvest,
          '${_range(harvest.min, harvest.max)} ${s.cropDays}',
        )
      else if (height != null && height > 0)
        _Fact(
          Icons.height_rounded,
          s.cropGrowsTo,
          '${_meters(height)} ${s.cropMeters}',
        ),
    ];


    // Puts two facts side by side. If there is only one, the other side stays
    // empty.
    Widget pair(_Fact a, _Fact? b) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _FactTile(fact: a)),
        const SizedBox(width: 14),
        Expanded(
          child: b == null ? const SizedBox.shrink() : _FactTile(fact: b),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < facts.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 16),
          pair(facts[i], i + 1 < facts.length ? facts[i + 1] : null),
        ],
        // The care tips, most serious first, in a soft green box.
        if (tips.isNotEmpty) ...[
          const SizedBox(height: 16),
          _TipsPill(tips: [for (final tip in tips) s.cropNote(tip)]),
        ],
      ],
    );
  }
}

/// A small pill on the card face, e.g. "Great match".
class _Badge extends StatelessWidget {
  const _Badge({
    required this.text,
    required this.color,
    required this.background,
  });
  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: AppText.small(
          context,
          color: color,
        ).copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// One line of advice under the care facts.
class _NoteLine extends StatelessWidget {
  const _NoteLine({
    required this.icon,
    required this.text,
    required this.color,
    required this.background,
  });
  final IconData icon;
  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: AppText.small(
                context,
                color: AppColors.textPrimary,
              ).copyWith(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

/// The crop's care tips. It shows the most serious one. When there are
/// more, a "+2" and an arrow can be tapped to show the rest.
class _TipsPill extends StatefulWidget {
  const _TipsPill({required this.tips});

  /// Already in the app's language, most serious first. Never empty.
  final List<String> tips;

  @override
  State<_TipsPill> createState() => _TipsPillState();
}

class _TipsPillState extends State<_TipsPill> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final tips = widget.tips;
    final more = tips.length - 1;
    final style = AppText.small(context, color: AppColors.textPrimary)
        .copyWith(fontWeight: FontWeight.w500);

    Widget line(String text) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.lightbulb_rounded, size: 16, color: AppColors.forest),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: style)),
          ],
        );

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: AlignmentDirectional.topStart,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: line(tips.first)),
                if (more > 0) ...[
                  const SizedBox(width: 6),
                  // "+2" while closed, then just the arrow.
                  if (!_open)
                    Text(
                      '${String.fromCharCode(0x2066)}+$more'
                      '${String.fromCharCode(0x2069)}',
                      style: AppText.small(context, color: AppColors.forest)
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                  Icon(
                    _open
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: AppColors.forest,
                  ),
                ],
              ],
            ),
            if (_open)
              for (final tip in tips.skip(1)) ...[
                const SizedBox(height: 8),
                line(tip),
              ],
          ],
        ),
      ),
    );

    const radius = BorderRadius.all(Radius.circular(14));
    return Material(
      color: AppColors.featureCard,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: more == 0
          ? content
          : Semantics(
              button: true,
              expanded: _open,
              hint: _open ? s.cropHideTips : s.cropShowTips(more),
              child: InkWell(
                onTap: () => setState(() => _open = !_open),
                child: content,
              ),
            ),
    );
  }
}

/// "Only a few crops grow in shade", with a link back to the questions.
class _LowSunNote extends StatelessWidget {
  const _LowSunNote({required this.onChangeAnswers});
  final VoidCallback onChangeAnswers;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _NoteLine(
          icon: Icons.wb_sunny_rounded,
          text: s.cropFewInShade,
          color: AppColors.forest,
          background: AppColors.featureCard,
        ),
        EthmarLink(label: s.cropChangeAnswers, onTap: onChangeAnswers),
      ],
    );
  }
}

/// Shown when the server used an average soil pH because the area's soil
/// data couldn't be loaded.
class _SoilEstimatedNote extends StatelessWidget {
  const _SoilEstimatedNote({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _NoteLine(
          icon: Icons.info_outline_rounded,
          text: s.cropSoilEstimated,
          color: AppColors.warning,
          background: AppColors.warningTint,
        ),
        EthmarLink(label: s.tryAgain, onTap: onRetry),
      ],
    );
  }
}

/// One care fact: a round icon, a small label, and its value below.
class _FactTile extends StatelessWidget {
  const _FactTile({required this.fact});
  final _Fact fact;

  @override
  Widget build(BuildContext context) {
    final f = fact;
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(
              color: AppColors.featureCard,
              shape: BoxShape.circle,
            ),
            child: Icon(f.icon, size: 18, color: AppColors.forest),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  f.label,
                  style: AppText.small(context, color: AppColors.earthBrown)
                      .copyWith(fontSize: 12),
                ),
                const SizedBox(height: 1),
                Text(
                  f.value,
                  // Keeps number ranges in the right order in Arabic.
                  textDirection: f.ltr ? TextDirection.ltr : null,
                  style: AppText.label(context)
                      .copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


/// The card outline: a zig-zag top edge and rounded bottom corners.
class _PacketClipper extends CustomClipper<Path> {
  const _PacketClipper();
  static const crimp = 7.0;
  static const _radius = 24.0;

  @override
  Path getClip(Size size) {
    final w = size.width, h = size.height;
    final teeth = (w / 14).round().clamp(1, 1000);
    final tooth = w / teeth;
    final p = Path()..moveTo(0, crimp);
    for (var i = 0; i < teeth; i++) {
      p
        ..lineTo(i * tooth + tooth / 2, 0)
        ..lineTo((i + 1) * tooth, crimp);
    }
    p
      ..lineTo(w, h - _radius)
      ..arcToPoint(
        Offset(w - _radius, h),
        radius: const Radius.circular(_radius),
      )
      ..lineTo(_radius, h)
      ..arcToPoint(
        Offset(0, h - _radius),
        radius: const Radius.circular(_radius),
      )
      ..close();
    return p;
  }

  @override
  // The shape never changes.
  bool shouldReclip(covariant _PacketClipper oldClipper) => false;
}

/// The dashed line between the card face and its care facts.
class _PerforationPainter extends CustomPainter {
  const _PerforationPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const dash = 6.0, gap = 5.0, inset = 16.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    for (var x = inset; x < size.width - inset; x += dash + gap) {
      canvas.drawLine(
        Offset(x, y),
        Offset((x + dash).clamp(0, size.width - inset), y),
        paint,
      );
    }
  }

  @override
  // Only repaint when the colour changes.
  bool shouldRepaint(covariant _PerforationPainter old) => old.color != color;
}
