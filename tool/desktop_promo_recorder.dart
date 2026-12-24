import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:sticker_flutter/config/social_links.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/app_update_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/screens/home_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

const double _kLogicalWidth = 390.0;
const double _kLogicalHeight = 844.0;
const double _kPixelRatio = 2.0; // 780x1688 crisp Retina phone output
const int _kOutWidth = 780;
const int _kOutHeight = 1688;

final GlobalKey _kBoundaryKey = GlobalKey();
final GlobalKey<NavigatorState> _kNavKey = GlobalKey<NavigatorState>();
final ValueNotifier<Offset?> _kCursorPos = ValueNotifier<Offset?>(null);
final ValueNotifier<bool> _kCursorPressed = ValueNotifier<bool>(false);
int _nextPointerId = 100;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Prevent any remote update modal from interrupting the promo capture
  // ignore: invalid_use_of_visible_for_testing_member
  AppUpdateService.mockUpdateChecker = () async => null;

  final captureTempDir = Directory('/tmp/sticko_phone_capture_data');
  if (captureTempDir.existsSync()) {
    captureTempDir.deleteSync(recursive: true);
  }
  captureTempDir.createSync(recursive: true);

  await SocialLinks.load();
  await AppPreferencesService().load(customDir: captureTempDir.path);
  await AppPreferencesService().setThemeMode(ThemeMode.light);
  // Start with Classic logo so Clip 4 demonstrates live switch Classic -> Sticko 2.0
  await AppPreferencesService().setAppLogoVariant(AppLogoVariant.classic);

  await CreatorProfileService().loadProfile(customDir: captureTempDir.path);
  await CreatorProfileService().updateProfile(
    name: 'Sticko Studio',
    username: '@sticko',
    bio: 'Koleksi stiker WhatsApp pilihan.',
  );

  final manager = StickerPackManager();
  await manager.initialize(
    customStickersDir: '${captureTempDir.path}/stickers',
    force: true,
  );

  // Unlock 3 curated developer packs so Beranda, PackDetail, Categories,
  // Koleksi, and Profil stats are richly populated while GIF packs remain locked-preview.
  for (final packId in const [
    'dev_stiker_kucing_1',
    'dev_stiker_anime_1',
    'dev_stiker_kartun_1',
  ]) {
    try {
      await manager.downloadDeveloperPack(packId);
    } catch (e) {
      debugPrint('[PhoneRecorder] downloadDeveloperPack($packId) warning: $e');
    }
  }

  runApp(const _PhoneRecorderShell());

  // Drive automated live capture once Flutter finishes first layout & font decode
  unawaited(_runCaptureSequence(captureTempDir));
}

class _PhoneRecorderShell extends StatelessWidget {
  const _PhoneRecorderShell();

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferencesService();
    return ColoredBox(
      color: const Color(0xFFECECE8),
      child: Center(
        // FittedBox guarantees the inner 390x844 RepaintBoundary always lays out at
        // true portrait phone proportions even inside a 1280x720 Linux desktop window.
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: _kLogicalWidth,
            height: _kLogicalHeight,
            child: RepaintBoundary(
              key: _kBoundaryKey,
              child: MediaQuery(
                data: const MediaQueryData(
                  size: Size(_kLogicalWidth, _kLogicalHeight),
                  devicePixelRatio: _kPixelRatio,
                  padding: EdgeInsets.only(top: 44, bottom: 20),
                  viewPadding: EdgeInsets.only(top: 44, bottom: 20),
                ),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ListenableBuilder(
                        listenable: prefs,
                        builder: (context, _) {
                          return MaterialApp(
                            navigatorKey: _kNavKey,
                            title: 'Sticko Phone Capture',
                            debugShowCheckedModeBanner: false,
                            themeMode: prefs.themeMode,
                            theme: StickoTheme.light(),
                            darkTheme: StickoTheme.dark(),
                            home: const HomeScreen(
                              enableTermuxBotMonitor: false,
                            ),
                          );
                        },
                      ),
                      // Subtle tactile touch indicator for live clicks inside the phone
                      ValueListenableBuilder<Offset?>(
                        valueListenable: _kCursorPos,
                        builder: (context, pos, _) {
                          if (pos == null) return const SizedBox.shrink();
                          return ValueListenableBuilder<bool>(
                            valueListenable: _kCursorPressed,
                            builder: (context, pressed, _) {
                              final r = pressed ? 12.0 : 16.0;
                              return Positioned(
                                left: pos.dx - r,
                                top: pos.dy - r,
                                child: IgnorePointer(
                                  child: Container(
                                    width: r * 2,
                                    height: r * 2,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: pressed
                                          ? const Color(0x520B0B0D)
                                          : const Color(0x1E0B0B0D),
                                      border: Border.all(
                                        color: const Color(0xE6FFFFFF),
                                        width: 2.0,
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Color(0x2E000000),
                                          blurRadius: 6,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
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

class _ClipRecorder {
  final String outputPath;
  Process? _ffmpeg;
  bool _recording = false;
  Future<void>? _loopFuture;
  int _framesWritten = 0;

  _ClipRecorder(this.outputPath);

  Future<void> start() async {
    final file = File(outputPath);
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    _ffmpeg = await Process.start('ffmpeg', [
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-use_wallclock_as_timestamps',
      '1',
      '-f',
      'rawvideo',
      '-pix_fmt',
      'rgba',
      '-s',
      '${_kOutWidth}x$_kOutHeight',
      '-i',
      'pipe:0',
      '-vf',
      'fps=30,format=yuv420p',
      '-c:v',
      'libx264',
      '-crf',
      '16',
      '-preset',
      'fast',
      '-movflags',
      '+faststart',
      outputPath,
    ]);
    unawaited(_ffmpeg!.stdout.drain<void>());
    unawaited(_ffmpeg!.stderr.drain<void>());

    _recording = true;
    _framesWritten = 0;
    _loopFuture = _captureLoop();
  }

  Future<void> _captureLoop() async {
    while (_recording) {
      final tickStart = DateTime.now();
      try {
        WidgetsBinding.instance.scheduleFrame();
        await WidgetsBinding.instance.endOfFrame
            .timeout(const Duration(milliseconds: 250));
        if (!_recording) break;
        final boundary = _kBoundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
        if (boundary != null && boundary.hasSize) {
          final img = await boundary.toImage(pixelRatio: _kPixelRatio);
          final byteData =
              await img.toByteData(format: ui.ImageByteFormat.rawRgba);
          img.dispose();
          if (byteData != null && _recording) {
            final bytes = byteData.buffer.asUint8List();
            if (bytes.length == _kOutWidth * _kOutHeight * 4) {
              _ffmpeg?.stdin.add(bytes);
              _framesWritten++;
            }
          }
        }
      } catch (e) {
        debugPrint('[PhoneRecorder] frame capture error: $e');
      }
      final elapsedMs = DateTime.now().difference(tickStart).inMilliseconds;
      final sleepMs = (33 - elapsedMs).clamp(4, 33);
      await Future<void>.delayed(Duration(milliseconds: sleepMs));
    }
  }

  Future<void> stop() async {
    _recording = false;
    WidgetsBinding.instance.scheduleFrame();
    await _loopFuture;
    try {
      await _ffmpeg?.stdin.flush().timeout(const Duration(seconds: 5));
      await _ffmpeg?.stdin.close().timeout(const Duration(seconds: 5));
    } catch (_) {}
    final code = await _ffmpeg?.exitCode ?? -1;
    debugPrint(
      '[PhoneRecorder] Saved $outputPath (frames=$_framesWritten, exit=$code)',
    );
  }
}

RenderBox? _boundaryBox() {
  final ro = _kBoundaryKey.currentContext?.findRenderObject();
  return ro is RenderBox && ro.hasSize ? ro : null;
}

Element? _findElementByKey(Key targetKey) {
  Element? match;
  void visit(Element el) {
    if (match != null) return;
    if (el.widget.key == targetKey) {
      match = el;
      return;
    }
    el.visitChildren(visit);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) visit(root);
  return match;
}

Offset? _findLocalCenterByKey(Key targetKey) {
  final boundary = _boundaryBox();
  final el = _findElementByKey(targetKey);
  if (boundary == null || el == null) return null;
  final ro = el.renderObject;
  if (ro is! RenderBox || !ro.hasSize) return null;
  return ro.localToGlobal(ro.size.center(Offset.zero), ancestor: boundary);
}

Future<void> _moveCursorTo(Offset target, {int steps = 12}) async {
  final start =
      _kCursorPos.value ?? Offset(_kLogicalWidth * 0.5, _kLogicalHeight * 0.55);
  for (int i = 1; i <= steps; i++) {
    final t = Curves.easeInOutCubic.transform(i / steps);
    _kCursorPos.value = Offset.lerp(start, target, t);
    await Future<void>.delayed(const Duration(milliseconds: 16));
  }
}

Future<void> _tapLocal(Offset localPos) async {
  final boundary = _boundaryBox();
  if (boundary == null) return;
  await _moveCursorTo(localPos, steps: 12);
  // localToGlobal automatically applies FittedBox's scale & offset to window space
  final globalPos = boundary.localToGlobal(localPos);
  final ptr = _nextPointerId++;
  _kCursorPressed.value = true;
  GestureBinding.instance.handlePointerEvent(
    PointerDownEvent(pointer: ptr, position: globalPos),
  );
  await Future<void>.delayed(const Duration(milliseconds: 95));
  GestureBinding.instance.handlePointerEvent(
    PointerUpEvent(pointer: ptr, position: globalPos),
  );
  _kCursorPressed.value = false;
  await Future<void>.delayed(const Duration(milliseconds: 160));
}

Future<bool> _tapKey(Key key) async {
  final pos = _findLocalCenterByKey(key);
  if (pos == null) {
    debugPrint('[PhoneRecorder] WARN: Key not found: $key');
    return false;
  }
  await _tapLocal(pos);
  return true;
}

Future<void> _waitMs(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _animatePrimaryScroll({
  required double targetFractionOrOffset,
  bool isFraction = false,
  int durationMs = 750,
}) async {
  final boundary = _boundaryBox();
  if (boundary == null) return;
  ScrollableState? best;
  void visit(Element el) {
    if (el is StatefulElement && el.state is ScrollableState) {
      final st = el.state as ScrollableState;
      final ro = el.renderObject;
      if (st.position.hasPixels &&
          st.position.maxScrollExtent > 20 &&
          st.widget.axis == Axis.vertical &&
          ro is RenderBox &&
          ro.hasSize &&
          ro.size.height > 200) {
        final localCenter =
            ro.localToGlobal(ro.size.center(Offset.zero), ancestor: boundary);
        if (localCenter.dx >= 0 &&
            localCenter.dx <= _kLogicalWidth &&
            localCenter.dy >= 0 &&
            localCenter.dy <= _kLogicalHeight) {
          best = st;
        }
      }
    }
    el.visitChildren(visit);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) visit(root);
  final scrollable = best;
  if (scrollable == null) {
    debugPrint('[PhoneRecorder] WARN: No active vertical Scrollable found');
    return;
  }
  final maxExt = scrollable.position.maxScrollExtent;
  final target = isFraction
      ? (maxExt * targetFractionOrOffset).clamp(0.0, maxExt)
      : targetFractionOrOffset.clamp(0.0, maxExt);
  try {
    await scrollable.position
        .animateTo(
          target,
          duration: Duration(milliseconds: durationMs),
          curve: Curves.easeInOutCubic,
        )
        .timeout(Duration(milliseconds: durationMs + 1500));
  } catch (e) {
    debugPrint('[PhoneRecorder] scroll timeout/warn: $e');
  }
}

Future<void> _runCaptureSequence(Directory tempDir) async {
  final outDir = '${Directory.current.parent.path}/sticko-motion-graphics/public/captures';
  debugPrint('[PhoneRecorder] Starting live phone-sized captures -> $outDir');

  try {
    // Allow Plus Jakarta Sans Google Fonts & initial images to decode fully
    await _waitMs(2200);

    // =========================================================================
    // CLIP 1: Phone Beranda -> Scroll to Paket Pilihan Developer -> Open PackDetail
    // =========================================================================
    final clip1 = _ClipRecorder('$outDir/phone_01_beranda_pack.mp4');
    await clip1.start();
    await _waitMs(800);
    // Smooth scroll down to center Stiker-Kucing-1 developer pack card
    await _animatePrimaryScroll(
      targetFractionOrOffset: 440,
      durationMs: 850,
    );
    await _waitMs(420);
    // Tap real Stiker-Kucing-1 card to push PackDetailScreen live
    final tappedPack = await _tapKey(
      const ValueKey('beranda_pack_card_dev_stiker_kucing_1'),
    );
    if (!tappedPack) {
      await _tapLocal(const Offset(195, 420));
    }
    await _waitMs(620);
    // Smooth scroll inside PackDetailScreen to showcase 30 real stickers
    await _animatePrimaryScroll(
      targetFractionOrOffset: 240,
      durationMs: 800,
    );
    await _waitMs(1150);
    _kCursorPos.value = null;
    await clip1.stop();

    // Return to Beranda & reset scroll cleanly before Clip 2
    await _kNavKey.currentState?.maybePop();
    await _waitMs(450);
    await _animatePrimaryScroll(targetFractionOrOffset: 0, durationMs: 350);
    await _waitMs(350);

    // =========================================================================
    // CLIP 2: Tap "+ Buat" -> Live CreatePackDialog -> Step through 4 Pack Types
    // =========================================================================
    final clip2 = _ClipRecorder('$outDir/phone_02_create_pack.mp4');
    await clip2.start();
    await _waitMs(320);
    await _tapKey(const Key('add_pack_fab'));
    await _waitMs(550);
    FocusManager.instance.primaryFocus?.unfocus();
    // Gentle scroll inside dialog to center the 4-type selector grid cleanly
    await _animatePrimaryScroll(
      targetFractionOrOffset: 110,
      durationMs: 550,
    );
    await _waitMs(380);
    await _tapKey(const Key('pack_type_gif'));
    await _waitMs(680);
    await _tapKey(const Key('pack_type_video_audio'));
    await _waitMs(680);
    await _tapKey(const Key('pack_type_brat'));
    await _waitMs(1250);
    _kCursorPos.value = null;
    await clip2.stop();

    // Dismiss CreatePackDialog cleanly
    await _kNavKey.currentState?.maybePop();
    await _waitMs(450);

    // =========================================================================
    // CLIP 3: All 16 Categories -> Back -> Live Koleksi tab + Grid/List toggle
    // =========================================================================
    debugPrint('[PhoneRecorder] Starting Clip 3...');
    final clip3 = _ClipRecorder('$outDir/phone_03_categories_koleksi.mp4');
    await clip3.start();
    await _waitMs(280);
    await _tapKey(const Key('beranda_see_all_categories'));
    await _waitMs(550);
    // Smooth scroll through all 16 categories & "+ Custom"
    await _animatePrimaryScroll(
      targetFractionOrOffset: 0.65,
      isFraction: true,
      durationMs: 850,
    );
    await _waitMs(420);
    debugPrint('[PhoneRecorder] Clip 3 popping categories...');
    await _kNavKey.currentState?.maybePop();
    await _waitMs(420);
    // Tap Koleksi tab on live FloatingPillNavBar
    debugPrint('[PhoneRecorder] Clip 3 tapping Koleksi...');
    await _tapKey(const Key('nav_tab_koleksi'));
    await _waitMs(620);
    // Switch Koleksi view toggle (Grid <-> List) live
    debugPrint('[PhoneRecorder] Clip 3 tapping view toggle...');
    await _tapKey(const Key('koleksi_view_toggle'));
    await _waitMs(1150);
    _kCursorPos.value = null;
    await clip3.stop();

    // =========================================================================
    // CLIP 4: Profil (Layanan WA + v2.0.2+12) -> Logo Switcher -> Live Swap!
    // =========================================================================
    debugPrint('[PhoneRecorder] Starting Clip 4...');
    final clip4 = _ClipRecorder('$outDir/phone_04_profil_logo.mp4');
    await clip4.start();
    await _waitMs(280);
    await _tapKey(const Key('nav_tab_profil'));
    await _waitMs(550);
    // Smooth scroll to highlight Layanan WhatsApp (Chatbot + Channel WA)
    await _animatePrimaryScroll(
      targetFractionOrOffset: 230,
      durationMs: 650,
    );
    await _waitMs(800);
    // Scroll to bottom: Sticko v2.0.2+12 + Tampilan Logo APK
    await _animatePrimaryScroll(
      targetFractionOrOffset: 1.0,
      isFraction: true,
      durationMs: 1050,
    );
    await _waitMs(500);
    // Live tap "Logo Baru" -> Sticko's real 0% -> 100% autofocus transition!
    await _tapKey(const Key('app_logo_modern_option'));
    await _waitMs(2700);
    _kCursorPos.value = null;
    await clip4.stop();

    debugPrint('[PhoneRecorder] ALL 4 LIVE PHONE CLIPS RECORDED SUCCESSFULLY!');
  } catch (e, st) {
    debugPrint('[PhoneRecorder] ERROR: $e\n$st');
    exitCode = 1;
  } finally {
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
    exit(exitCode);
  }
}
