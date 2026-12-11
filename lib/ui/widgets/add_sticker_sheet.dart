import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/app_permission_service.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/services/processing_eta_estimator.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/audio_bot_bridge_sheet.dart';
import 'package:sticker_flutter/ui/widgets/pack_hashtag_picker.dart';

enum _CropMode {
  fit,    // Kotak 1:1, seluruh gambar masuk kanvas
  fill,   // Kotak 1:1, gambar memenuhi seluruh kanvas
  circle, // Masking bulat/lingkaran
}

/// Studio-styled bottom sheet modal to pick, preview, edit, and tag stickers in a pack.
class AddStickerSheet extends StatefulWidget {
  final String packIdentifier;
  final Uint8List? initialImageBytes;
  final StickerItem? editingSticker;
  final String? editingStickerFilePath;

  const AddStickerSheet({
    super.key,
    required this.packIdentifier,
    this.initialImageBytes,
    this.editingSticker,
    this.editingStickerFilePath,
  });

  @override
  State<AddStickerSheet> createState() => _AddStickerSheetState();
}

class _AddStickerSheetState extends State<AddStickerSheet> {
  final _permissionService = AppPermissionService();

  // Single-selection mode & Edit state
  static const double _canvasSize = 240.0;
  static const double _sheetRadius = 16.0;
  static const double _outerRadius = 7.0;
  static const double _innerRadius = 5.0;
  static const List<ui.FontFeature> _tabularNums = [
    ui.FontFeature.tabularFigures(),
  ];
  final GlobalKey _previewKey = GlobalKey();
  final TextEditingController _topTextController = TextEditingController();
  final TextEditingController _bottomTextController = TextEditingController();
  final List<TextEditingController> _extraTextControllers = [];
  final TextEditingController _customTagController = TextEditingController();
  final List<String> _selectedTags = [];
  bool _showCustomTagInput = false;

  _CropMode _cropMode = _CropMode.fit;
  int _quarterTurns = 0;
  bool _isFlipped = false;
  double _currentScale = 1.0;
  Offset _imageOffset = Offset.zero;
  double _gestureStartScale = 1.0;
  Offset _gestureStartOffset = Offset.zero;
  Offset _gestureStartFocalPoint = Offset.zero;
  double _contentAutoFitScale = 1.0;
  double _contentAutoFillScale = 1.0;
  bool _hasExplicitCropSelection = false;
  bool _showTextEditor = false;
  bool _hasBlackStroke = true;
  bool _isInteractingWithCanvas = false;

  // Draggable text overlay centers in canvas coordinates (0.._canvasSize)
  static const Offset _defaultTopTextOffset = Offset(_canvasSize * 0.5, 28.0);
  static const Offset _defaultBottomTextOffset = Offset(_canvasSize * 0.5, _canvasSize - 28.0);
  Offset _topTextOffset = _defaultTopTextOffset;
  Offset _bottomTextOffset = _defaultBottomTextOffset;
  final List<Offset> _extraTextOffsets = [];

  Uint8List? _selectedImageBytes;
  bool _isAnimatedSticker = false;
  String? _pendingAudioFilePath;
  bool _hasNewPickedAudio = false;
  int? _pendingDurationMs;
  String? _processingMessage;
  String? _processingStage;
  Directory? _tempVideoWorkDir;

  // Real-time ETA estimation & periodic countdown ticker
  final ProcessingEtaEstimator _etaEstimator = ProcessingEtaEstimator();
  Timer? _etaTimer;
  ProcessingEtaSnapshot? _etaSnapshot;

  // Multi-selection (group) mode
  final List<Uint8List> _multiSelectedBytes = [];
  final List<String?> _multiSelectedAudioPaths = [];
  final List<int?> _multiSelectedDurationsMs = [];
  int _processingCurrent = 0;
  int _processingTotal = 0;

  final List<String> _selectedEmojis = ['😀'];
  bool _isProcessing = false;
  bool _cancelRequested = false;
  bool _isShowingCancelDialog = false;

  bool get _isEditingExisting => widget.editingSticker != null;

  Color _hairline(StickoColors c, bool isDark) {
    return c.outlineVariant.withAlpha(isDark ? 95 : 85);
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialImageBytes != null) {
      _selectedImageBytes = widget.initialImageBytes;
    } else if (widget.editingStickerFilePath != null) {
      final file = File(widget.editingStickerFilePath!);
      if (file.existsSync()) {
        try {
          _selectedImageBytes = file.readAsBytesSync();
        } catch (e) {
          debugPrint('Error reading existing sticker bytes: $e');
        }
      }
    }

    if (_selectedImageBytes != null) {
      _isAnimatedSticker =
          StickerImageProcessor.isAnimatedMedia(_selectedImageBytes!);
      _refreshContentScaleMetrics(_selectedImageBytes!);
    }

    if (widget.editingSticker != null) {
      if (widget.editingSticker!.emojis.isNotEmpty) {
        _selectedEmojis
          ..clear()
          ..addAll(widget.editingSticker!.emojis.take(3));
      }
      if (widget.editingSticker!.tags.isNotEmpty) {
        _selectedTags
          ..clear()
          ..addAll(widget.editingSticker!.tags);
      }
      if (widget.editingSticker!.hasAudio) {
        _pendingAudioFilePath = StickerPackManager().getAudioFilePath(
          widget.packIdentifier,
          widget.editingSticker!.audioFileName,
        );
        _pendingDurationMs = widget.editingSticker!.durationMs;
      }
    }
  }

  void _refreshContentScaleMetrics(Uint8List bytes) {
    final metrics = StickerImageProcessor.computeContentScaleMetrics(bytes);
    _contentAutoFitScale = metrics.fitScale;
    _contentAutoFillScale = metrics.fillScale;
  }

  @override
  void dispose() {
    _etaTimer?.cancel();
    _etaTimer = null;
    _etaEstimator.stop();
    WhatsAppStickersService.setKeepScreenOn(false);
    WhatsAppStickersService.stopStickerAudio();
    final tempDir = _tempVideoWorkDir;
    _tempVideoWorkDir = null;
    if (tempDir != null && tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
    _topTextController.dispose();
    _bottomTextController.dispose();
    for (final ctrl in _extraTextControllers) {
      ctrl.dispose();
    }
    _customTagController.dispose();
    super.dispose();
  }

  Offset _clampImageOffset(Offset offset, double scale) {
    final effective = (scale * _activeModeBaseScale).clamp(0.5, 6.0);
    final maxPan = (_canvasSize * 0.5 * effective).clamp(64.0, _canvasSize * 1.6);
    return Offset(
      offset.dx.clamp(-maxPan, maxPan),
      offset.dy.clamp(-maxPan, maxPan),
    );
  }

  void _onCanvasScaleStart(ScaleStartDetails details) {
    _gestureStartScale = _currentScale;
    _gestureStartOffset = _imageOffset;
    _gestureStartFocalPoint = details.localFocalPoint;
  }

  void _onCanvasScaleUpdate(ScaleUpdateDetails details) {
    final nextScale = (_gestureStartScale * details.scale).clamp(0.5, 3.5);
    final center = const Offset(_canvasSize * 0.5, _canvasSize * 0.5);
    final focalDelta = details.localFocalPoint - _gestureStartFocalPoint;
    final scaleRatio = nextScale / _gestureStartScale;
    final focalFromCenter = _gestureStartFocalPoint - center;
    final rawOffset =
        focalFromCenter * (1.0 - scaleRatio) + _gestureStartOffset * scaleRatio + focalDelta;
    final nextOffset = _clampImageOffset(rawOffset, nextScale);

    setState(() {
      _currentScale = nextScale;
      _imageOffset = nextOffset;
    });
  }

  void _onSliderZoomChanged(double newScale) {
    final clampedScale = newScale.clamp(0.5, 3.5);
    final oldScale = _currentScale.clamp(0.5, 3.5);
    final scaledOffset = _clampImageOffset(
      _imageOffset * (clampedScale / oldScale),
      clampedScale,
    );

    setState(() {
      _currentScale = clampedScale;
      _imageOffset = scaledOffset;
    });
  }

  void _selectCropMode(_CropMode mode) {
    setState(() {
      _cropMode = mode;
      _hasExplicitCropSelection = true;
      _currentScale = 1.0;
      _imageOffset = Offset.zero;
    });
  }

  void _cycleStaticCropMode() {
    final next = _cropMode == _CropMode.fit
        ? _CropMode.fill
        : (_cropMode == _CropMode.fill ? _CropMode.circle : _CropMode.fit);
    _selectCropMode(next);
  }

  double get _activeModeBaseScale {
    if (_cropMode == _CropMode.fit) {
      return _hasExplicitCropSelection ? _contentAutoFitScale : 1.0;
    }
    return _contentAutoFillScale;
  }

  void _resetTextPositions() {
    _topTextOffset = _defaultTopTextOffset;
    _bottomTextOffset = _defaultBottomTextOffset;
    for (int i = 0; i < _extraTextOffsets.length; i++) {
      _extraTextOffsets[i] = Offset(
        _canvasSize * 0.5,
        (_canvasSize * 0.5 + i * 26.0).clamp(24.0, _canvasSize - 24.0),
      );
    }
  }

  void _resetTransform() {
    setState(() {
      _currentScale = 1.0;
      _imageOffset = Offset.zero;
      _quarterTurns = 0;
      _isFlipped = false;
      _cropMode = _CropMode.fit;
      _hasExplicitCropSelection = false;
      _resetTextPositions();
    });
  }

  void _resetEditState() {
    _cropMode = _CropMode.fit;
    _quarterTurns = 0;
    _isFlipped = false;
    _currentScale = 1.0;
    _imageOffset = Offset.zero;
    _hasExplicitCropSelection = false;
    _topTextController.clear();
    _bottomTextController.clear();
    for (final ctrl in _extraTextControllers) {
      ctrl.dispose();
    }
    _extraTextControllers.clear();
    _extraTextOffsets.clear();
    _topTextOffset = _defaultTopTextOffset;
    _bottomTextOffset = _defaultBottomTextOffset;
    _showTextEditor = false;
    _hasBlackStroke = true;
  }

  int get _remainingSlots {
    final pack = StickerPackManager().getPack(widget.packIdentifier);
    return 30 - (pack?.stickers.length ?? 0);
  }

  bool get _isPackVideoAudio {
    final pack = StickerPackManager().getPack(widget.packIdentifier);
    return pack?.videoAudioStickerPack ?? false;
  }

  bool get _isPackAnimated {
    final pack = StickerPackManager().getPack(widget.packIdentifier);
    return (pack?.animatedStickerPack ?? false) && !(pack?.videoAudioStickerPack ?? false);
  }

  bool get _isPackAnyAnimated => _isPackAnimated || _isPackVideoAudio;

  Color get _processingAccentColor {
    if (_isPackVideoAudio || _isAudioStickerMode) {
      return const Color(0xFFF09A06);
    }
    if (_isPackAnimated || _isAnimatedSticker) {
      return const Color(0xFF00A884);
    }
    return const Color(0xFF25D366);
  }

  void _startProcessingEta({
    required StickerProcessingKind kind,
    int itemCount = 1,
    int totalBytes = 0,
    bool isAnimatedBatch = false,
    String? initialStage,
    String? message,
    bool showFullModalView = false,
  }) {
    final wasProcessing = _isProcessing;
    _cancelRequested = false;
    _etaTimer?.cancel();
    _etaEstimator.start(
      kind: kind,
      itemCount: itemCount,
      totalBytes: totalBytes,
      isAnimatedBatch: isAnimatedBatch,
      initialStage: initialStage,
    );
    final initialSnap = _etaEstimator.snapshot();
    setState(() {
      _isProcessing = true;
      _processingMessage = showFullModalView ? message : null;
      _processingStage = initialStage;
      _processingCurrent = itemCount > 1 ? 1 : 0;
      _processingTotal = itemCount;
      _etaSnapshot = initialSnap;
    });
    WhatsAppStickersService.setKeepScreenOn(true);
    if (!wasProcessing && mounted) {
      AppNotification.show(
        context,
        message: 'Layar otomatis dijaga tetap menyala selama stiker diproses.',
        isSuccess: true,
      );
    }
    _etaTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || !_isProcessing) return;
      setState(() {
        _etaSnapshot = _etaEstimator.snapshot();
      });
    });
  }

  void _updateProcessingEta(
    double progress, {
    String? stage,
    int? current,
    int? total,
    String? message,
  }) {
    _etaEstimator.reportProgress(progress, stageLabel: stage);
    if (!mounted || !_isProcessing) return;
    setState(() {
      _etaSnapshot = _etaEstimator.snapshot();
      if (stage != null) _processingStage = stage;
      if (current != null) _processingCurrent = current;
      if (total != null) _processingTotal = total;
      if (message != null && _processingMessage != null) {
        _processingMessage = message;
      }
    });
  }

  void _stopProcessingEta({bool completed = false}) {
    final wasActive = _isProcessing || _etaTimer != null || _etaSnapshot != null;
    _etaTimer?.cancel();
    _etaTimer = null;
    WhatsAppStickersService.setKeepScreenOn(false);
    if (completed) {
      _etaEstimator.complete();
    } else {
      _etaEstimator.stop();
    }
    if (!mounted || !wasActive) return;
    setState(() {
      _isProcessing = false;
      _processingMessage = null;
      _processingStage = null;
      _etaSnapshot = null;
      _processingCurrent = 0;
      _processingTotal = 0;
    });
  }

  Future<void> _showCancelProcessingDialog() async {
    if (_isShowingCancelDialog || !mounted || !_isProcessing) return;
    _isShowingCancelDialog = true;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = StickoColors.of(context);
    final line = _hairline(c, isDark);

    try {
      final shouldCancel = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => AlertDialog(
          key: const Key('cancel_processing_dialog'),
          backgroundColor: c.surfaceContainerLowest,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: line),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          title: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(_innerRadius),
                  border: Border.all(color: line),
                ),
                child: Icon(
                  Icons.hourglass_top_rounded,
                  size: 16,
                  color: c.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Batalkan Pemrosesan?',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: c.onSurface,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            'Stiker sedang diproses dan layar dijaga tetap menyala. Anda ingin membatalkan proses ini atau melanjutkan?',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: c.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          actions: [
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: OutlinedButton(
                      key: const Key('cancel_processing_confirm_btn'),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.error,
                        backgroundColor: c.surfaceContainerLowest,
                        side: BorderSide(color: line),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      child: Text(
                        'Batalkan',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: FilledButton(
                      key: const Key('continue_processing_btn'),
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: FilledButton.styleFrom(
                        backgroundColor: c.primary,
                        foregroundColor: c.onPrimary,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      child: Text(
                        'Lanjutkan',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );

      if (shouldCancel == true && mounted) {
        _cancelRequested = true;
        _stopProcessingEta();
        AppNotification.show(
          context,
          message: 'Pemrosesan stiker dibatalkan.',
          isSuccess: false,
        );
        Navigator.of(context).pop(false);
      }
    } finally {
      _isShowingCancelDialog = false;
    }
  }

  int _estimatePlatformFilesBytes(List<PlatformFile> files) {
    int total = 0;
    for (final f in files) {
      final path = f.path;
      if (path != null && path.isNotEmpty) {
        try {
          final file = File(path);
          if (file.existsSync()) {
            total += file.lengthSync();
          }
        } catch (_) {}
      }
    }
    return total;
  }

  Future<Directory> _ensureTempVideoWorkDir() async {
    if (_tempVideoWorkDir != null && _tempVideoWorkDir!.existsSync()) {
      return _tempVideoWorkDir!;
    }
    final dir = await Directory.systemTemp.createTemp('sticko_video_audio_');
    _tempVideoWorkDir = dir;
    return dir;
  }

  Future<({
    List<ProcessedVideoAudioStickerResult> results,
    int noAudioCount,
    int tooLongCount,
    int invalidCount,
    String? firstSpecificError,
  })> _processPickedVideoFiles(
    List<PlatformFile> files, {
    void Function(double progress, int current, int total, String? stage)? onProgress,
  }) async {
    final results = <ProcessedVideoAudioStickerResult>[];
    int noAudioCount = 0;
    int tooLongCount = 0;
    int invalidCount = 0;
    String? firstSpecificError;

    final workDir = await _ensureTempVideoWorkDir();
    final total = files.length;

    for (int i = 0; i < total; i++) {
      final file = files[i];
      String? resolvedPath = file.path;
      File? fallbackInputFile;
      onProgress?.call(
        i / total,
        i + 1,
        total,
        total == 1
            ? 'Mengekstrak frame & trek audio video...'
            : 'Memproses video ${i + 1} dari $total...',
      );

      try {
        if (resolvedPath == null || resolvedPath.isEmpty || !File(resolvedPath).existsSync()) {
          final rawBytes = await file.readAsBytes();
          if (rawBytes.isEmpty) {
            invalidCount++;
            continue;
          }
          final ext = file.name.contains('.') ? file.name.split('.').last : 'mp4';
          fallbackInputFile = File('${workDir.path}/input_${DateTime.now().microsecondsSinceEpoch}_$i.$ext');
          await fallbackInputFile.writeAsBytes(rawBytes, flush: true);
          resolvedPath = fallbackInputFile.path;
        }

        final processed = await StickerImageProcessor.processVideoToStickerWithAudio(
          videoPath: resolvedPath,
          tempOutputDirPath: workDir.path,
          maxDurationMs: StickerImageProcessor.maxAnimatedDurationMs,
          onProgress: onProgress == null
              ? null
              : (p, stage) => onProgress((i + p) / total, i + 1, total, stage),
        );
        results.add(processed);
        onProgress?.call((i + 1) / total, i + 1, total, null);
      } on VideoNoAudioException catch (e) {
        noAudioCount++;
        firstSpecificError ??= e.message;
      } on VideoDurationExceededException catch (e) {
        tooLongCount++;
        firstSpecificError ??= e.message;
      } catch (e) {
        invalidCount++;
        firstSpecificError ??= e.toString().replaceFirst('Exception: ', '');
      } finally {
        if (fallbackInputFile != null && fallbackInputFile.existsSync()) {
          try {
            fallbackInputFile.deleteSync();
          } catch (_) {}
        }
      }
    }

    return (
      results: results,
      noAudioCount: noAudioCount,
      tooLongCount: tooLongCount,
      invalidCount: invalidCount,
      firstSpecificError: firstSpecificError,
    );
  }

  String _buildInvalidVideoMessage({
    required int noAudioCount,
    required int tooLongCount,
    required int invalidCount,
    String? firstSpecificError,
  }) {
    if (noAudioCount > 0 && tooLongCount == 0 && invalidCount == 0) {
      return firstSpecificError ??
          'Video yang dipilih tidak memiliki suara (audio). Pilih video (.mp4 dsb.) yang memiliki suara.';
    }
    if (tooLongCount > 0 && noAudioCount == 0 && invalidCount == 0) {
      return firstSpecificError ??
          'Durasi video melebihi batas maksimal 10 detik. Pilih video berdurasi maksimal 10 detik.';
    }
    return firstSpecificError ??
        'Gagal memproses video. Pilih berkas video (.mp4, .mov, .webm, dsb.) maksimal 10 detik yang memiliki suara.';
  }

  /// Pick video files (`.mp4` and similar, `<= 10s`, with audio) and convert to animated WebP + audio.
  Future<void> _pickVideoAudioMedia() async {
    final availableSlots = _remainingSlots;
    if (availableSlots <= 0) {
      AppNotification.show(
        context,
        message: 'Paket stiker sudah mencapai batas maksimal 30 stiker.',
        isSuccess: false,
      );
      return;
    }

    try {
      await WhatsAppStickersService.stopStickerAudio();
      final files = await StickerImageProcessor.pickMultipleVideoFiles(
        limit: availableSlots,
      );
      if (files.isEmpty || !mounted) return;

      final totalBytes = _estimatePlatformFilesBytes(files);
      _startProcessingEta(
        kind: StickerProcessingKind.audioVideoSticker,
        itemCount: files.length,
        totalBytes: totalBytes,
        initialStage: 'Mengekstrak frame & trek audio video...',
        message: files.length == 1
            ? 'Memproses video & mengekstrak suara (maks 10 detik)...'
            : 'Memproses ${files.length} berkas video bersuara...',
        showFullModalView: true,
      );

      final batch = await _processPickedVideoFiles(
        files,
        onProgress: (progress, current, total, stage) {
          _updateProcessingEta(
            progress,
            stage: stage,
            current: current,
            total: total,
            message: total > 1
                ? 'Memproses video bersuara ($current dari $total)...'
                : null,
          );
        },
      );
      if (!mounted) return;

      if (batch.results.isEmpty) {
        AppNotification.show(
          context,
          message: _buildInvalidVideoMessage(
            noAudioCount: batch.noAudioCount,
            tooLongCount: batch.tooLongCount,
            invalidCount: batch.invalidCount,
            firstSpecificError: batch.firstSpecificError,
          ),
          isSuccess: false,
        );
        return;
      }

      final skipped = batch.noAudioCount + batch.tooLongCount + batch.invalidCount;
      setState(() {
        if (batch.results.length == 1 && files.length == 1) {
          final item = batch.results.first;
          _resetEditState();
          _selectedImageBytes = item.webpBytes;
          final metrics =
              StickerImageProcessor.computeContentScaleMetrics(item.webpBytes);
          _contentAutoFitScale = metrics.fitScale;
          _contentAutoFillScale = metrics.fillScale;
          _isAnimatedSticker = true;
          _pendingAudioFilePath = item.tempAudioFilePath;
          _hasNewPickedAudio = true;
          _pendingDurationMs = item.durationMs;
          _multiSelectedBytes.clear();
          _multiSelectedAudioPaths.clear();
          _multiSelectedDurationsMs.clear();
        } else {
          _multiSelectedBytes
            ..clear()
            ..addAll(batch.results.map((r) => r.webpBytes));
          _multiSelectedAudioPaths
            ..clear()
            ..addAll(batch.results.map((r) => r.tempAudioFilePath));
          _multiSelectedDurationsMs
            ..clear()
            ..addAll(batch.results.map((r) => r.durationMs));
          _selectedImageBytes = null;
          _pendingAudioFilePath = null;
          _hasNewPickedAudio = false;
          _pendingDurationMs = null;
          _isAnimatedSticker = true;
        }
      });

      if (skipped > 0) {
        AppNotification.show(
          context,
          message:
              '$skipped video dilewati karena durasi > 10 detik atau tidak memiliki suara.',
          isSuccess: false,
        );
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal memproses video bersuara: $e',
          isSuccess: false,
        );
      }
    } finally {
      _stopProcessingEta(completed: true);
    }
  }

  Future<void> _pickFromGallery() async {
    final hasPermission = await _permissionService.requestGalleryPermission(context);
    if (!hasPermission || !mounted) return;

    final availableSlots = _remainingSlots;
    if (availableSlots <= 0) {
      AppNotification.show(
        context,
        message: 'Paket stiker sudah mencapai batas maksimal 30 stiker.',
        isSuccess: false,
      );
      return;
    }

    if (_isPackVideoAudio) {
      await _pickVideoAudioMedia();
      return;
    }

    if (_isPackAnimated) {
      await _pickGifMedia();
      return;
    }

    try {
      final files = await StickerImageProcessor.pickMultiImage(limit: availableSlots);
      if (files.isEmpty || !mounted) return;

      if (files.length == 1) {
        final bytes = await files.first.readAsBytes();
        if (!mounted) return;
        setState(() {
          _resetEditState();
          _selectedImageBytes = bytes;
          _isAnimatedSticker = false;
          _refreshContentScaleMetrics(bytes);
          _multiSelectedBytes.clear();
        });
      } else {
        // Multi-image selection
        _startProcessingEta(
          kind: StickerProcessingKind.staticSticker,
          itemCount: files.length,
          initialStage: 'Membaca foto dari galeri...',
          message: 'Memproses ${files.length} foto...',
          showFullModalView: true,
        );
        final newBytesList = <Uint8List>[];
        for (int i = 0; i < files.length; i++) {
          final file = files[i];
          newBytesList.add(await file.readAsBytes());
          _updateProcessingEta(
            (i + 1) / files.length,
            current: i + 1,
            total: files.length,
            stage: 'Memuat foto ${i + 1} dari ${files.length}...',
          );
        }
        if (!mounted) return;
        setState(() {
          _multiSelectedBytes.clear();
          _multiSelectedBytes.addAll(newBytesList);
          _selectedImageBytes = null;
          _isAnimatedSticker = false;
        });
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal memilih foto dari galeri: $e',
          isSuccess: false,
        );
      }
    } finally {
      if (_isProcessing) {
        _stopProcessingEta(completed: true);
      }
    }
  }

  /// Read, strictly validate, and convert picked `.gif` files to animated WebP stickers.
  Future<({
    List<Uint8List> webpList,
    int nonGifCount,
    int disguisedWebpCount,
    int singleFrameCount,
  })> _processPickedGifFiles(
    List<PlatformFile> files, {
    void Function(double progress, int current, int total, String? stage)? onProgress,
  }) async {
    final webpList = <Uint8List>[];
    int nonGifCount = 0;
    int disguisedWebpCount = 0;
    int singleFrameCount = 0;
    final total = files.length;

    for (int i = 0; i < total; i++) {
      final file = files[i];
      onProgress?.call(
        i / total,
        i + 1,
        total,
        total == 1
            ? 'Membaca frame animasi .gif...'
            : 'Memproses animasi .gif ${i + 1} dari $total...',
      );
      final bytes = await file.readAsBytes();
      if (!StickerImageProcessor.isAnimatedGif(bytes)) {
        if (StickerImageProcessor.isWebpFormat(bytes)) {
          disguisedWebpCount++;
        }
        nonGifCount++;
        continue;
      }
      try {
        final processed = await StickerImageProcessor.processGifToStickerWebp(
          gifBytes: bytes,
          maxDurationMs: StickerImageProcessor.maxAnimatedDurationMs,
          onProgress: onProgress == null
              ? null
              : (p, stage) => onProgress((i + p) / total, i + 1, total, stage),
        );
        webpList.add(processed.webpBytes);
        onProgress?.call((i + 1) / total, i + 1, total, null);
      } on SingleFrameGifException {
        singleFrameCount++;
      }
    }

    return (
      webpList: webpList,
      nonGifCount: nonGifCount,
      disguisedWebpCount: disguisedWebpCount,
      singleFrameCount: singleFrameCount,
    );
  }

  String _buildInvalidGifMessage({
    required int nonGifCount,
    required int disguisedWebpCount,
    required int singleFrameCount,
  }) {
    if (singleFrameCount > 0 && nonGifCount == 0) {
      return 'Berkas .gif ini hanya memiliki 1 frame (gambar statis). Pilih animasi .gif bergerak.';
    }
    if (disguisedWebpCount > 0 && disguisedWebpCount == nonGifCount) {
      return 'Berkas yang dipilih berformat WebP, bukan .gif asli. Pastikan mengunduh versi .gif asli.';
    }
    return 'Hanya mendukung format .gif animasi. Silakan pilih berkas .gif yang valid.';
  }

  /// Pick `.gif` files cleanly using FilePicker without re-encoding animation frames.
  Future<void> _pickGifMedia() async {
    final availableSlots = _remainingSlots;
    if (availableSlots <= 0) {
      AppNotification.show(
        context,
        message: 'Paket stiker sudah mencapai batas maksimal 30 stiker.',
        isSuccess: false,
      );
      return;
    }

    try {
      final files = await StickerImageProcessor.pickMultipleGifFiles(
        limit: availableSlots,
      );
      if (files.isEmpty || !mounted) return;

      final totalBytes = _estimatePlatformFilesBytes(files);
      _startProcessingEta(
        kind: StickerProcessingKind.gifSticker,
        itemCount: files.length,
        totalBytes: totalBytes,
        initialStage: 'Membaca frame animasi .gif...',
        message: files.length == 1
            ? 'Memproses animasi .gif (maks 10 detik)...'
            : 'Memproses ${files.length} berkas animasi .gif...',
        showFullModalView: true,
      );

      final result = await _processPickedGifFiles(
        files,
        onProgress: (progress, current, total, stage) {
          _updateProcessingEta(
            progress,
            stage: stage,
            current: current,
            total: total,
            message: total > 1
                ? 'Memproses animasi .gif ($current dari $total)...'
                : null,
          );
        },
      );
      if (!mounted) return;

      if (result.webpList.isEmpty) {
        AppNotification.show(
          context,
          message: _buildInvalidGifMessage(
            nonGifCount: result.nonGifCount,
            disguisedWebpCount: result.disguisedWebpCount,
            singleFrameCount: result.singleFrameCount,
          ),
          isSuccess: false,
        );
        return;
      }

      final skipped = result.nonGifCount + result.singleFrameCount;
      setState(() {
        if (result.webpList.length == 1 && files.length == 1) {
          _resetEditState();
          _selectedImageBytes = result.webpList.first;
          _isAnimatedSticker = true;
          _refreshContentScaleMetrics(result.webpList.first);
          _multiSelectedBytes.clear();
        } else {
          _multiSelectedBytes
            ..clear()
            ..addAll(result.webpList);
          _selectedImageBytes = null;
          _isAnimatedSticker = true;
        }
      });

      if (skipped > 0) {
        AppNotification.show(
          context,
          message: '$skipped berkas dilewati karena bukan animasi .gif yang valid.',
          isSuccess: false,
        );
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal memproses animasi .gif: $e',
          isSuccess: false,
        );
      }
    } finally {
      _stopProcessingEta(completed: true);
    }
  }

  Future<void> _pickMoreFromGallery() async {
    final availableSlots = _remainingSlots - _multiSelectedBytes.length;
    if (availableSlots <= 0) {
      AppNotification.show(
        context,
        message: 'Paket stiker sudah mencapai batas maksimal 30 stiker.',
        isSuccess: false,
      );
      return;
    }

    if (_isPackVideoAudio) {
      try {
        final files = await StickerImageProcessor.pickMultipleVideoFiles(
          limit: availableSlots,
        );
        if (files.isEmpty || !mounted) return;

        final totalBytes = _estimatePlatformFilesBytes(files);
        _startProcessingEta(
          kind: StickerProcessingKind.audioVideoSticker,
          itemCount: files.length,
          totalBytes: totalBytes,
          initialStage: 'Mengekstrak frame & trek audio video...',
          message: 'Memproses video bersuara tambahan...',
          showFullModalView: true,
        );

        final batch = await _processPickedVideoFiles(
          files,
          onProgress: (progress, current, total, stage) {
            _updateProcessingEta(
              progress,
              stage: stage,
              current: current,
              total: total,
              message: total > 1
                  ? 'Memproses video tambahan ($current dari $total)...'
                  : null,
            );
          },
        );
        if (!mounted) return;

        if (batch.results.isEmpty) {
          AppNotification.show(
            context,
            message: _buildInvalidVideoMessage(
              noAudioCount: batch.noAudioCount,
              tooLongCount: batch.tooLongCount,
              invalidCount: batch.invalidCount,
              firstSpecificError: batch.firstSpecificError,
            ),
            isSuccess: false,
          );
          return;
        }

        setState(() {
          _multiSelectedBytes.addAll(batch.results.map((r) => r.webpBytes));
          _multiSelectedAudioPaths
              .addAll(batch.results.map((r) => r.tempAudioFilePath));
          _multiSelectedDurationsMs
              .addAll(batch.results.map((r) => r.durationMs));
        });

        final skipped =
            batch.noAudioCount + batch.tooLongCount + batch.invalidCount;
        if (skipped > 0) {
          AppNotification.show(
            context,
            message:
                '$skipped video dilewati karena durasi > 10 detik atau tidak memiliki suara.',
            isSuccess: false,
          );
        }
      } catch (e) {
        if (mounted) {
          AppNotification.show(
            context,
            message: 'Gagal menambah video bersuara: $e',
            isSuccess: false,
          );
        }
      } finally {
        _stopProcessingEta(completed: true);
      }
      return;
    }

    if (_isPackAnimated) {
      try {
        final files = await StickerImageProcessor.pickMultipleGifFiles(
          limit: availableSlots,
        );
        if (files.isEmpty || !mounted) return;

        final totalBytes = _estimatePlatformFilesBytes(files);
        _startProcessingEta(
          kind: StickerProcessingKind.gifSticker,
          itemCount: files.length,
          totalBytes: totalBytes,
          initialStage: 'Membaca frame animasi .gif...',
          message: 'Memproses berkas .gif tambahan...',
          showFullModalView: true,
        );

        final result = await _processPickedGifFiles(
          files,
          onProgress: (progress, current, total, stage) {
            _updateProcessingEta(
              progress,
              stage: stage,
              current: current,
              total: total,
              message: total > 1
                  ? 'Memproses .gif tambahan ($current dari $total)...'
                  : null,
            );
          },
        );
        if (!mounted) return;

        if (result.webpList.isEmpty) {
          AppNotification.show(
            context,
            message: _buildInvalidGifMessage(
              nonGifCount: result.nonGifCount,
              disguisedWebpCount: result.disguisedWebpCount,
              singleFrameCount: result.singleFrameCount,
            ),
            isSuccess: false,
          );
          return;
        }

        setState(() {
          _multiSelectedBytes.addAll(result.webpList);
        });

        final skipped = result.nonGifCount + result.singleFrameCount;
        if (skipped > 0) {
          AppNotification.show(
            context,
            message: '$skipped berkas dilewati karena bukan animasi .gif yang valid.',
            isSuccess: false,
          );
        }
      } catch (e) {
        if (mounted) {
          AppNotification.show(
            context,
            message: 'Gagal menambah berkas .gif: $e',
            isSuccess: false,
          );
        }
      } finally {
        _stopProcessingEta(completed: true);
      }
      return;
    }

    final hasPermission = await _permissionService.requestGalleryPermission(context);
    if (!hasPermission || !mounted) return;

    try {
      final files = await StickerImageProcessor.pickMultiImage(limit: availableSlots);
      if (files.isEmpty || !mounted) return;

      _startProcessingEta(
        kind: StickerProcessingKind.staticSticker,
        itemCount: files.length,
        initialStage: 'Membaca foto tambahan...',
        message: 'Memproses foto tambahan...',
        showFullModalView: true,
      );

      final newBytesList = <Uint8List>[];
      for (int i = 0; i < files.length; i++) {
        newBytesList.add(await files[i].readAsBytes());
        _updateProcessingEta(
          (i + 1) / files.length,
          current: i + 1,
          total: files.length,
          stage: 'Memuat foto tambahan ${i + 1} dari ${files.length}...',
        );
      }
      if (!mounted) return;

      setState(() {
        _multiSelectedBytes.addAll(newBytesList);
      });
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal menambah foto dari galeri: $e',
          isSuccess: false,
        );
      }
    } finally {
      _stopProcessingEta(completed: true);
    }
  }

  Future<void> _pickFromCamera() async {
    final hasPermission = await _permissionService.requestCameraPermission(context);
    if (!hasPermission || !mounted) return;

    try {
      final xFile = await StickerImageProcessor.pickImage(source: ImageSource.camera);
      if (xFile != null && mounted) {
        final bytes = await xFile.readAsBytes();
        setState(() {
          _resetEditState();
          _selectedImageBytes = bytes;
          _isAnimatedSticker = false;
          _refreshContentScaleMetrics(bytes);
          _multiSelectedBytes.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Tidak dapat mengambil foto kamera: $e',
          isSuccess: false,
        );
      }
    }
  }

  void _removeMultiImageAt(int index) {
    if (index >= 0 && index < _multiSelectedBytes.length) {
      setState(() {
        _multiSelectedBytes.removeAt(index);
        if (index < _multiSelectedAudioPaths.length) {
          _multiSelectedAudioPaths.removeAt(index);
        }
        if (index < _multiSelectedDurationsMs.length) {
          _multiSelectedDurationsMs.removeAt(index);
        }
      });
    }
  }

  bool get _hasUserEdits =>
      _cropMode != _CropMode.fit ||
      (_hasExplicitCropSelection && (_activeModeBaseScale - 1.0).abs() > 0.01) ||
      _quarterTurns != 0 ||
      _isFlipped ||
      (_currentScale - 1.0).abs() > 0.01 ||
      _imageOffset.distance > 0.5 ||
      _topTextController.text.trim().isNotEmpty ||
      _bottomTextController.text.trim().isNotEmpty ||
      _extraTextControllers.any((c) => c.text.trim().isNotEmpty);

  bool get _isAudioStickerMode =>
      _pendingAudioFilePath != null ||
      (widget.editingSticker?.hasAudio ?? false);

  Future<Uint8List?> _renderEditedStickerBytes({
    void Function(double progress, String? stage)? onProgress,
  }) async {
    if (_selectedImageBytes == null) return null;
    if (!_hasUserEdits) return _selectedImageBytes;

    if (_isAnimatedSticker) {
      final scale = _currentScale.clamp(0.5, 3.5);
      // Convert center-anchored (_currentScale, _imageOffset) to top-left (panX, panY)
      final tx = _canvasSize * 0.5 * (1.0 - scale) + _imageOffset.dx;
      final ty = _canvasSize * 0.5 * (1.0 - scale) + _imageOffset.dy;
      return StickerImageProcessor.transformAnimatedStickerWebp(
        webpBytes: _selectedImageBytes!,
        userScale: scale,
        panX: tx,
        panY: ty,
        canvasSize: _canvasSize,
        modeBaseScale: _activeModeBaseScale,
        circleMask: _cropMode == _CropMode.circle,
        onProgress: onProgress,
      );
    }

    try {
      onProgress?.call(0.25, 'Merender kanvas stiker 512x512...');
      final boundary = _previewKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return _selectedImageBytes;

      final pixelRatio = 512.0 / _canvasSize;
      final uiImage = await boundary.toImage(pixelRatio: pixelRatio);
      final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return _selectedImageBytes;
      onProgress?.call(0.65, 'Mengompres stiker ke format WebP...');

      return byteData.buffer.asUint8List();
    } catch (e) {
      debugPrint('Error rendering edited sticker: $e');
      return _selectedImageBytes;
    }
  }

  Future<void> _saveSingleSticker() async {
    if (_selectedImageBytes == null) return;

    final processingKind = (_isAnimatedSticker && _isAudioStickerMode && _hasUserEdits)
        ? StickerProcessingKind.animatedEditTransform
        : (_isAnimatedSticker && !StickerImageProcessor.isWebpFormat(_selectedImageBytes!))
            ? StickerProcessingKind.gifSticker
            : StickerProcessingKind.staticSticker;

    _startProcessingEta(
      kind: processingKind,
      itemCount: 1,
      totalBytes: _selectedImageBytes!.lengthInBytes,
      initialStage: _hasUserEdits
          ? 'Menerapkan penyesuaian stiker...'
          : 'Mengompres & menyiapkan stiker...',
    );

    try {
      await WhatsAppStickersService.stopStickerAudio();
      final imageBytesToSave = await _renderEditedStickerBytes(
            onProgress: (p, stage) => _updateProcessingEta(p * 0.80, stage: stage),
          ) ??
          _selectedImageBytes!;
      if (_cancelRequested || !mounted) return;
      _updateProcessingEta(0.84, stage: 'Menyimpan stiker ke paket...');
      if (_isEditingExisting) {
        await StickerPackManager().replaceStickerInPack(
          packIdentifier: widget.packIdentifier,
          oldFileName: widget.editingSticker!.imageFileName,
          newImageBytes: imageBytesToSave,
          newEmojis: List<String>.from(_selectedEmojis),
          newTags: List<String>.from(_selectedTags),
          newSourceAudioFilePath: _hasNewPickedAudio ? _pendingAudioFilePath : null,
          newDurationMs: _pendingDurationMs,
        );

        if (mounted) {
          _stopProcessingEta(completed: true);
          Navigator.of(context).pop(true);
          AppNotification.show(
            context,
            message: 'Perubahan stiker berhasil disimpan!',
            isSuccess: true,
          );
        }
      } else {
        await StickerPackManager().addStickerToPack(
          packIdentifier: widget.packIdentifier,
          imageBytes: imageBytesToSave,
          emojis: _selectedEmojis,
          tags: List<String>.from(_selectedTags),
          sourceAudioFilePath: _pendingAudioFilePath,
          durationMs: _pendingDurationMs,
        );

        if (mounted) {
          _stopProcessingEta(completed: true);
          Navigator.of(context).pop(true);
          AppNotification.show(
            context,
            message: 'Stiker berhasil dibuat dan ditambahkan ke paket!',
            isSuccess: true,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: _isEditingExisting
              ? 'Gagal menyimpan perubahan stiker: $e'
              : 'Gagal membuat stiker: $e',
          isSuccess: false,
        );
      }
    } finally {
      _stopProcessingEta();
    }
  }

  String _formatStickerDateTime(DateTime? dt) {
    if (dt == null) return '-';
    final local = dt.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des',
    ];
    final day = local.day.toString().padLeft(2, '0');
    final month = months[local.month - 1];
    final year = local.year;
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');
    return '$day $month $year, $hour:$minute:$second';
  }

  void _showStickerInfoDialog() {
    final sticker = widget.editingSticker;
    final filePath = widget.editingStickerFilePath;
    final file = filePath != null ? File(filePath) : null;
    final fileExists = file != null && file.existsSync();

    final byteSize = fileExists
        ? file.lengthSync()
        : (_selectedImageBytes?.lengthInBytes ?? 0);
    final sizeKb = (byteSize / 1024).toStringAsFixed(2);

    final hasAudioSticker =
        (sticker?.hasAudio ?? false) || _pendingAudioFilePath != null;
    final bytes = _selectedImageBytes;
    String formatLabel = hasAudioSticker
        ? 'WEBP + Audio (Video Bersuara • 512 × 512 px)'
        : 'WEBP (${_isAnimatedSticker ? "Animasi" : "Statis"} • 512 × 512 px)';
    if (!hasAudioSticker && bytes != null) {
      if (StickerImageProcessor.isWebpFormat(bytes)) {
        formatLabel =
            'WEBP (${StickerImageProcessor.isAnimatedWebp(bytes) ? "Animasi" : "Statis"} • 512 × 512 px)';
      } else if (StickerImageProcessor.isAnimatedGif(bytes)) {
        formatLabel = 'GIF (Animasi • 512 × 512 px)';
      }
    }

    final createdAt = sticker?.resolveCreatedAt(filePath);
    final updatedAt = sticker?.resolveUpdatedAt(filePath);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = StickoColors.of(context);
    final line = _hairline(c, isDark);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: line),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        title: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(_innerRadius),
                border: Border.all(color: line),
              ),
              child: Icon(Icons.info_outline_rounded, size: 17, color: c.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Informasi Stiker',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  color: c.onSurface,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildInfoDetailRow(
              label: 'Format',
              value: formatLabel,
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            _buildInfoDetailRow(
              label: 'Size',
              value: '$sizeKb KB ($byteSize Bytes)',
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            _buildInfoDetailRow(
              label: 'Waktu Simpan',
              value: _formatStickerDateTime(createdAt),
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            _buildInfoDetailRow(
              label: 'Waktu Perubahan',
              value: _formatStickerDateTime(updatedAt),
              isDark: isDark,
            ),
            if (sticker != null) ...[
              const SizedBox(height: 8),
              _buildInfoDetailRow(
                label: 'Nama File',
                value: sticker.imageFileName,
                isDark: isDark,
              ),
            ],
          ],
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            height: 42,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: c.primary,
                foregroundColor: c.onPrimary,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(_outerRadius),
                ),
              ),
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(
                'Tutup',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoDetailRow({
    required String label,
    required String value,
    required bool isDark,
  }) {
    final c = StickoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(_outerRadius),
        border: Border.all(color: _hairline(c, isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              color: c.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: c.onSurface,
              fontFeatures: _tabularNums,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _saveMultipleStickers() async {
    if (_multiSelectedBytes.isEmpty) return;

    final total = _multiSelectedBytes.length;
    final totalBytes =
        _multiSelectedBytes.fold<int>(0, (sum, b) => sum + b.lengthInBytes);
    _startProcessingEta(
      kind: _isPackAnyAnimated
          ? StickerProcessingKind.batchSave
          : StickerProcessingKind.staticSticker,
      itemCount: total,
      totalBytes: totalBytes,
      isAnimatedBatch: _isPackAnyAnimated,
      initialStage:
          'Mengompres & memproses stiker 1 dari $total (< ${_isPackAnyAnimated ? 500 : 100} KB)...',
    );

    try {
      await WhatsAppStickersService.stopStickerAudio();
      await StickerPackManager().addMultipleStickersToPack(
        packIdentifier: widget.packIdentifier,
        imagesBytesList: _multiSelectedBytes,
        defaultEmojis: _selectedEmojis,
        defaultTags: List<String>.from(_selectedTags),
        sourceAudioFilePaths:
            _multiSelectedAudioPaths.isNotEmpty ? _multiSelectedAudioPaths : null,
        durationsMs:
            _multiSelectedDurationsMs.isNotEmpty ? _multiSelectedDurationsMs : null,
        onProgress: (current, totalCount) {
          final completedFraction =
              totalCount > 0 ? ((current - 1) / totalCount).clamp(0.0, 0.95) : 0.0;
          _updateProcessingEta(
            completedFraction,
            current: current,
            total: totalCount,
            stage:
                'Mengompres & memproses stiker $current dari $totalCount (< ${_isPackAnyAnimated ? 500 : 100} KB)...',
          );
        },
      );

      if (mounted) {
        _stopProcessingEta(completed: true);
        Navigator.of(context).pop(true);
        AppNotification.show(
          context,
          message: '$total stiker berhasil ditambahkan ke paket!',
          isSuccess: true,
        );
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal menyimpan stiker grup: $e',
          isSuccess: false,
        );
      }
    } finally {
      _stopProcessingEta();
    }
  }

  String get _sheetTitle {
    if (_multiSelectedBytes.isNotEmpty) {
      final kind = _isPackVideoAudio
          ? 'Video Audio'
          : (_isPackAnimated ? 'Animasi GIF' : 'Foto');
      return 'Grup Stiker (${_multiSelectedBytes.length} $kind)';
    }
    if (_isEditingExisting) {
      if (_pendingAudioFilePath != null) return 'Edit Stiker Video Audio';
      return _isAnimatedSticker ? 'Edit Stiker Animasi' : 'Edit Stiker';
    }
    if (_selectedImageBytes != null) {
      if (_pendingAudioFilePath != null) return 'Pratinjau Stiker Video Audio';
      return _isAnimatedSticker ? 'Pratinjau Stiker Animasi' : 'Pratinjau Stiker';
    }
    if (_isPackVideoAudio) return 'Tambah Stiker Video Audio (Maks 10s)';
    if (_isPackAnimated) return 'Tambah Stiker GIF (Maks 10s)';
    return 'Tambah Stiker Baru';
  }

  String get _sheetSubtitle {
    if (_multiSelectedBytes.isNotEmpty) {
      if (_isPackVideoAudio) {
        return 'Video bersuara dikonversi ke stiker gerak (< 500 KB) beserta trek audio.';
      }
      if (_isPackAnimated) {
        return 'Animasi GIF diproses otomatis ke WebP standar WhatsApp (< 500 KB).';
      }
      return 'Foto diproses otomatis ke WebP standar WhatsApp (< 100 KB).';
    }
    if (_isEditingExisting) {
      if (_pendingAudioFilePath != null) {
        return 'Atur bingkai, zoom, atau tagar lalu simpan perubahan stiker.';
      }
      return 'Sesuaikan potongan, teks, atau tagar lalu simpan perubahan.';
    }
    if (_selectedImageBytes != null) {
      if (_pendingAudioFilePath != null) {
        return 'Stiker video bersuara siap disimpan. Putar suara untuk memeriksa audio.';
      }
      if (_isAnimatedSticker) {
        return 'Stiker animasi .gif (< 500 KB) siap disimpan ke paket.';
      }
      return 'Sesuaikan potongan, teks, atau tagar sebelum disimpan ke paket.';
    }
    if (_isPackVideoAudio) {
      return 'Pilih video (.mp4, .mov, .webm) bersuara maksimal 10 detik.';
    }
    if (_isPackAnimated) {
      return 'Pilih berkas animasi .gif (maks 10 detik) untuk stiker bergerak.';
    }
    return 'Pilih foto dari galeri atau kamera untuk dijadikan stiker WhatsApp.';
  }

  Widget _buildPinnedFooter(StickoColors c, bool isDark) {
    final line = _hairline(c, isDark);
    final showSingleFooter =
        !(_isProcessing && _processingMessage != null) && _selectedImageBytes != null;
    final showMultiFooter =
        !(_isProcessing && _processingMessage != null) &&
        _selectedImageBytes == null &&
        _multiSelectedBytes.isNotEmpty;

    if (!showSingleFooter && !showMultiFooter) {
      return const SizedBox.shrink();
    }

    final canDeleteEditing = _isEditingExisting &&
        !DeveloperStickerPacks.isDeveloperPackId(widget.packIdentifier) &&
        !(StickerPackManager().getPack(widget.packIdentifier)?.isDeveloperPack ?? false);

    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        border: Border(top: BorderSide(color: line)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showSingleFooter && _isProcessing && _etaSnapshot != null) ...[
            Center(
              child: StickerProcessingEtaPanel(
                snapshot: _etaSnapshot!,
                accentColor: _processingAccentColor,
                compact: true,
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (showSingleFooter && _isEditingExisting)
            Row(
              children: [
                if (canDeleteEditing) ...[
                  Material(
                    color: c.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(_outerRadius),
                    child: InkWell(
                      key: const Key('editor_delete_sticker_btn'),
                      onTap: _isProcessing ? null : _confirmDeleteEditingSticker,
                      borderRadius: BorderRadius.circular(_outerRadius),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(_outerRadius),
                          border: Border.all(color: line),
                        ),
                        child: Icon(
                          Icons.delete_outline_rounded,
                          size: 19,
                          color: c.error,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                SizedBox(
                  height: 44,
                  child: OutlinedButton(
                    key: const Key('sticker_info_button'),
                    onPressed: _isProcessing ? null : _showStickerInfoDialog,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.onSurface,
                      backgroundColor: c.surfaceContainerLowest,
                      side: BorderSide(color: line),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(_outerRadius),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: c.onSurfaceVariant,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'Informasi',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: FilledButton(
                      key: const Key('save_sticker_changes_button'),
                      onPressed: _isProcessing ? null : _saveSingleSticker,
                      style: FilledButton.styleFrom(
                        backgroundColor: c.primary,
                        foregroundColor: c.onPrimary,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isProcessing)
                            SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.onPrimary,
                              ),
                            )
                          else
                            const Icon(Icons.check_rounded, size: 17),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _isProcessing ? 'Menyimpan...' : 'Simpan Perubahan',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            )
          else if (showSingleFooter)
            SizedBox(
              height: 46,
              child: FilledButton.icon(
                onPressed: _isProcessing ? null : _saveSingleSticker,
                style: FilledButton.styleFrom(
                  backgroundColor: c.primary,
                  foregroundColor: c.onPrimary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_outerRadius),
                  ),
                ),
                icon: _isProcessing
                    ? SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.onPrimary,
                        ),
                      )
                    : Icon(
                        _isAnimatedSticker
                            ? Icons.motion_photos_on_rounded
                            : Icons.check_rounded,
                        size: 18,
                      ),
                label: Text(
                  _isProcessing
                      ? 'Menyimpan...'
                      : (_isAnimatedSticker
                          ? 'Simpan Stiker Animasi ke Paket'
                          : 'Simpan ke Koleksi Stiker'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            )
          else if (showMultiFooter)
            SizedBox(
              height: 46,
              child: FilledButton.icon(
                onPressed: _isProcessing ? null : _saveMultipleStickers,
                style: FilledButton.styleFrom(
                  backgroundColor: c.primary,
                  foregroundColor: c.onPrimary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_outerRadius),
                  ),
                ),
                icon: _isProcessing
                    ? SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.onPrimary,
                        ),
                      )
                    : const Icon(Icons.done_all_rounded, size: 18),
                label: Text(
                  _isProcessing
                      ? 'Memproses $_processingCurrent/$_processingTotal Stiker...'
                      : 'Simpan ${_multiSelectedBytes.length} Stiker ke Paket',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = StickoColors.of(context);
    final line = _hairline(c, isDark);
    final remaining = _remainingSlots;
    final maxSheetHeight = MediaQuery.of(context).size.height * 0.90;
    final audioAccent = const Color(0xFFD9820B);

    return PopScope(
      canPop: !_isProcessing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isProcessing) {
          _showCancelProcessingDialog();
        }
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: Container(
        decoration: BoxDecoration(
          color: c.surfaceContainerLowest,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(_sheetRadius),
          ),
          border: Border(top: BorderSide(color: line)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Pinned Editorial Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: c.outlineVariant.withAlpha(isDark ? 120 : 140),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        _sheetTitle,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color: c.onSurface,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _sheetSubtitle,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: c.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 1, color: line),

                // Scrollable Studio Workspace
                Flexible(
                  child: SingleChildScrollView(
                    physics: _isInteractingWithCanvas
                        ? const NeverScrollableScrollPhysics()
                        : const BouncingScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      20,
                      16,
                      20,
                      (_selectedImageBytes == null && _multiSelectedBytes.isEmpty) ? 20 : 16,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Processing Indicator with Minimal Real-Time Countdown
                        if (_isProcessing && _processingMessage != null) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
                            child: StickerProcessingEtaPanel(
                              snapshot: _etaSnapshot ??
                                  const ProcessingEtaSnapshot(
                                    progress: 0.05,
                                    remainingSeconds: 5,
                                    elapsedSeconds: 0,
                                    isAlmostDone: false,
                                  ),
                              title: _processingMessage!,
                              subtitle: _processingStage ??
                                  (_isPackVideoAudio
                                      ? 'Sedang mengekstrak animasi & trek audio video (durasi maks 10s, WebP 512x512, ukuran < 500 KB).'
                                      : (_isPackAnimated
                                          ? 'Sedang mengoptimalkan animasi .gif agar memenuhi standar WhatsApp (durasi maks 10s, WebP 512x512, ukuran < 500 KB).'
                                          : 'Sedang mengoptimalkan stiker agar memenuhi standar WhatsApp (WebP 512x512, ukuran < 100 KB).')),
                              accentColor: _processingAccentColor,
                              compact: false,
                            ),
                          ),
                        ]
                        // 1. Initial State: Picker Options
                        else if (_selectedImageBytes == null && _multiSelectedBytes.isEmpty) ...[
                          if (_isPackVideoAudio) ...[
                            _PickerOptionCard(
                              icon: Icons.video_library_rounded,
                              label: 'Galeri Video Bersuara (.mp4)',
                              subtitle: 'Video dengan audio suara (maks 10 detik)',
                              color: audioAccent,
                              isHorizontal: true,
                              onTap: _pickVideoAudioMedia,
                            ),
                          ] else if (_isPackAnimated) ...[
                            _PickerOptionCard(
                              icon: Icons.gif_box_rounded,
                              label: 'Galeri Animasi (.gif)',
                              subtitle: 'Hanya mendukung format .gif (maks 10 detik)',
                              color: c.primary,
                              isHorizontal: true,
                              onTap: _pickGifMedia,
                            ),
                          ] else ...[
                            Row(
                              children: [
                                Expanded(
                                  child: _PickerOptionCard(
                                    icon: Icons.photo_library_rounded,
                                    label: 'Galeri Foto',
                                    subtitle: 'Bisa pilih banyak',
                                    color: c.primary,
                                    onTap: _pickFromGallery,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _PickerOptionCard(
                                    icon: Icons.camera_alt_rounded,
                                    label: 'Kamera',
                                    subtitle: 'Ambil foto',
                                    color: c.onSurface,
                                    onTap: _pickFromCamera,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ]
                        // 2. Single Image Preview & Edit Studio
                        else if (_selectedImageBytes != null) ...[
                          // Studio Canvas Stage
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(_outerRadius),
                              border: Border.all(color: line),
                            ),
                            child: Center(
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  // Outer Canvas with Checkerboard Background (exact _canvasSize viewport)
                                  Listener(
                                    onPointerDown: (_) {
                                      if (!_isInteractingWithCanvas) {
                                        setState(() => _isInteractingWithCanvas = true);
                                      }
                                    },
                                    onPointerUp: (_) {
                                      if (_isInteractingWithCanvas) {
                                        setState(() => _isInteractingWithCanvas = false);
                                      }
                                    },
                                    onPointerCancel: (_) {
                                      if (_isInteractingWithCanvas) {
                                        setState(() => _isInteractingWithCanvas = false);
                                      }
                                    },
                                    child: Container(
                                      width: _canvasSize,
                                      height: _canvasSize,
                                    decoration: BoxDecoration(
                                      color: Colors.transparent,
                                      borderRadius: BorderRadius.circular(
                                        _cropMode == _CropMode.circle
                                            ? _canvasSize / 2
                                            : _outerRadius,
                                      ),
                                    ),
                                    foregroundDecoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(
                                        _cropMode == _CropMode.circle
                                            ? _canvasSize / 2
                                            : _outerRadius,
                                      ),
                                      border: Border.all(
                                        color: c.outlineVariant.withAlpha(isDark ? 130 : 120),
                                        width: 1.2,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        Positioned.fill(
                                          child: CustomPaint(
                                            painter: _CheckerboardPainter(
                                              color1: isDark
                                                  ? const Color(0x1EFFFFFF)
                                                  : const Color(0x14000000),
                                              color2: isDark
                                                  ? const Color(0x0AFFFFFF)
                                                  : const Color(0x05000000),
                                            ),
                                          ),
                                        ),
                                        RepaintBoundary(
                                          key: _previewKey,
                                          child: Container(
                                            width: _canvasSize,
                                            height: _canvasSize,
                                            clipBehavior: Clip.antiAlias,
                                            decoration: BoxDecoration(
                                              color: Colors.transparent,
                                              shape: _cropMode == _CropMode.circle
                                                  ? BoxShape.circle
                                                  : BoxShape.rectangle,
                                            ),
                                            child: Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                GestureDetector(
                                                  key: _isAnimatedSticker
                                                      ? const Key('audio_sticker_interactive_viewer')
                                                      : const Key('static_sticker_canvas_gesture'),
                                                  behavior: HitTestBehavior.opaque,
                                                  onScaleStart: _onCanvasScaleStart,
                                                  onScaleUpdate: _onCanvasScaleUpdate,
                                                  child: SizedBox(
                                                    width: _canvasSize,
                                                    height: _canvasSize,
                                                    child: Transform.translate(
                                                      offset: _imageOffset,
                                                      child: Transform.scale(
                                                        scale: _currentScale * _activeModeBaseScale,
                                                        alignment: Alignment.center,
                                                        child: _isAnimatedSticker
                                                            ? RepaintBoundary(
                                                                child: Image.memory(
                                                                  _selectedImageBytes!,
                                                                  fit: BoxFit.contain,
                                                                  gaplessPlayback: true,
                                                                ),
                                                              )
                                                            : RotatedBox(
                                                                quarterTurns: _quarterTurns,
                                                                child: Transform.scale(
                                                                  scaleX: _isFlipped ? -1 : 1,
                                                                  alignment: Alignment.center,
                                                                  child: Image.memory(
                                                                    _selectedImageBytes!,
                                                                    fit: (_cropMode == _CropMode.fill ||
                                                                            _cropMode == _CropMode.circle)
                                                                        ? BoxFit.cover
                                                                        : BoxFit.contain,
                                                                  ),
                                                                ),
                                                              ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                if (!_isAnimatedSticker &&
                                                    _topTextController.text.trim().isNotEmpty)
                                                  _buildDraggableCanvasText(
                                                    dragKey: const Key('draggable_top_text'),
                                                    text: _topTextController.text.trim(),
                                                    position: _topTextOffset,
                                                    onDragDelta: (delta) {
                                                      setState(() {
                                                        _topTextOffset = _clampTextOffset(
                                                          _topTextOffset + delta,
                                                        );
                                                      });
                                                    },
                                                  ),
                                                if (!_isAnimatedSticker &&
                                                    _bottomTextController.text.trim().isNotEmpty)
                                                  _buildDraggableCanvasText(
                                                    dragKey: const Key('draggable_bottom_text'),
                                                    text: _bottomTextController.text.trim(),
                                                    position: _bottomTextOffset,
                                                    onDragDelta: (delta) {
                                                      setState(() {
                                                        _bottomTextOffset = _clampTextOffset(
                                                          _bottomTextOffset + delta,
                                                        );
                                                      });
                                                    },
                                                  ),
                                                if (!_isAnimatedSticker)
                                                  for (int idx = 0;
                                                      idx < _extraTextControllers.length;
                                                      idx++)
                                                    if (_extraTextControllers[idx]
                                                        .text
                                                        .trim()
                                                        .isNotEmpty)
                                                      _buildDraggableCanvasText(
                                                        dragKey: ValueKey('draggable_extra_text_$idx'),
                                                        text: _extraTextControllers[idx]
                                                            .text
                                                            .trim(),
                                                        position: idx < _extraTextOffsets.length
                                                            ? _extraTextOffsets[idx]
                                                            : Offset(
                                                                _canvasSize * 0.5,
                                                                (_canvasSize * 0.5 + idx * 26.0)
                                                                    .clamp(24.0, _canvasSize - 24.0),
                                                              ),
                                                        onDragDelta: (delta) {
                                                          setState(() {
                                                            while (_extraTextOffsets.length <= idx) {
                                                              _extraTextOffsets.add(
                                                                const Offset(
                                                                  _canvasSize * 0.5,
                                                                  _canvasSize * 0.5,
                                                                ),
                                                              );
                                                            }
                                                            _extraTextOffsets[idx] = _clampTextOffset(
                                                              _extraTextOffsets[idx] + delta,
                                                            );
                                                          });
                                                        },
                                                      ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ),

                                  // Badges & Canvas Reset Action (outside RepaintBoundary)
                                  if (_isAnimatedSticker)
                                    Positioned(
                                      top: 8,
                                      left: 8,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withAlpha(185),
                                          borderRadius: BorderRadius.circular(_innerRadius),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              _pendingAudioFilePath != null
                                                  ? Icons.volume_up_rounded
                                                  : Icons.motion_photos_on_rounded,
                                              size: 11.5,
                                              color: _pendingAudioFilePath != null
                                                  ? const Color(0xFFF5B041)
                                                  : const Color(0xFF4ADE80),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              _pendingAudioFilePath != null
                                                  ? 'Video + Suara ≤10s'
                                                  : 'Animasi ≤10s',
                                              style: GoogleFonts.plusJakartaSans(
                                                color: Colors.white,
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                fontFeatures: _tabularNums,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    bottom: 8,
                                    left: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withAlpha(175),
                                        borderRadius: BorderRadius.circular(_innerRadius),
                                      ),
                                      child: Text(
                                        '${(_selectedImageBytes!.lengthInBytes / 1024).toStringAsFixed(0)} KB',
                                        style: GoogleFonts.plusJakartaSans(
                                          color: Colors.white,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: _tabularNums,
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: Material(
                                      color: Colors.black.withAlpha(175),
                                      borderRadius: BorderRadius.circular(_innerRadius),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(_innerRadius),
                                        onTap: () {
                                          WhatsAppStickersService.stopStickerAudio();
                                          setState(() {
                                            if (_isEditingExisting) {
                                              _resetEditState();
                                            } else {
                                              _selectedImageBytes = null;
                                              _isAnimatedSticker = false;
                                              _pendingAudioFilePath = null;
                                              _hasNewPickedAudio = false;
                                              _pendingDurationMs = null;
                                              _resetEditState();
                                            }
                                          });
                                        },
                                        child: const SizedBox(
                                          width: 28,
                                          height: 28,
                                          child: Icon(
                                            Icons.refresh_rounded,
                                            color: Colors.white,
                                            size: 16,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // Audio Controls for Video+Audio Stickers
                          if (_pendingAudioFilePath != null) ...[
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: ValueListenableBuilder<String?>(
                                    valueListenable:
                                        WhatsAppStickersService.activePlayingAudioPath,
                                    builder: (context, playingPath, _) {
                                      final isPlaying =
                                          playingPath == _pendingAudioFilePath;
                                      final durLabel = _pendingDurationMs != null
                                          ? ' (${(_pendingDurationMs! / 1000).toStringAsFixed(1)}s)'
                                          : '';
                                      return SizedBox(
                                        height: 40,
                                        child: OutlinedButton.icon(
                                          key: const Key('preview_audio_toggle_button'),
                                          onPressed: () {
                                            WhatsAppStickersService.toggleStickerAudio(
                                              _pendingAudioFilePath!,
                                              maxDurationMs: _pendingDurationMs ??
                                                  StickerImageProcessor
                                                      .maxAnimatedDurationMs,
                                            );
                                          },
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor:
                                                isPlaying ? audioAccent : c.onSurface,
                                            backgroundColor: isPlaying
                                                ? audioAccent.withAlpha(18)
                                                : c.surfaceContainerLowest,
                                            side: BorderSide(
                                              color: isPlaying ? audioAccent : line,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(_outerRadius),
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                            ),
                                          ),
                                          icon: Icon(
                                            isPlaying
                                                ? Icons.stop_circle_rounded
                                                : Icons.volume_up_rounded,
                                            size: 16,
                                            color: isPlaying ? audioAccent : c.primary,
                                          ),
                                          label: Text(
                                            isPlaying
                                                ? 'Hentikan Suara$durLabel'
                                                : 'Putar Suara Stiker$durLabel',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: GoogleFonts.plusJakartaSans(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12,
                                              fontFeatures: _tabularNums,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: SizedBox(
                                    height: 40,
                                    child: OutlinedButton.icon(
                                      key: const Key('preview_send_via_bot_button'),
                                      onPressed: _isProcessing
                                          ? null
                                          : () async {
                                              await WhatsAppStickersService.stopStickerAudio();
                                              final audioFile = File(_pendingAudioFilePath!);
                                              if (!audioFile.existsSync() ||
                                                  _selectedImageBytes == null) {
                                                return;
                                              }
                                              _startProcessingEta(
                                                kind: _hasUserEdits
                                                    ? StickerProcessingKind.animatedEditTransform
                                                    : StickerProcessingKind.staticSticker,
                                                itemCount: 1,
                                                totalBytes: _selectedImageBytes!.lengthInBytes,
                                                initialStage: _hasUserEdits
                                                    ? 'Menyesuaikan bingkai stiker audio untuk Bot WA...'
                                                    : 'Menyiapkan stiker audio untuk Bot WA...',
                                              );
                                              late final Uint8List renderedWebp;
                                              try {
                                                renderedWebp =
                                                    await _renderEditedStickerBytes(
                                                          onProgress: (p, stage) =>
                                                              _updateProcessingEta(
                                                                p,
                                                                stage: stage,
                                                              ),
                                                        ) ??
                                                        _selectedImageBytes!;
                                              } finally {
                                                _stopProcessingEta(completed: true);
                                              }
                                              final dotIdx =
                                                  _pendingAudioFilePath!.lastIndexOf('.');
                                              final ext = (dotIdx != -1 &&
                                                      dotIdx <
                                                          _pendingAudioFilePath!.length - 1)
                                                  ? _pendingAudioFilePath!
                                                      .substring(dotIdx + 1)
                                                      .toLowerCase()
                                                  : 'm4a';
                                              final item = AudioStickerBridgeItem(
                                                webpBytes: renderedWebp,
                                                audioBytes: audioFile.readAsBytesSync(),
                                                audioExt: ext,
                                                durationMs: _pendingDurationMs ?? 5000,
                                                emojis: List<String>.from(_selectedEmojis),
                                              );
                                              final botService = AudioStickerBotService();
                                              await botService.loadConfig();
                                              if (!context.mounted) return;
                                              if (!botService.isConfigured) {
                                                await AudioBotBridgeSheet.show(
                                                  context,
                                                  title: 'Kirim Stiker Audio ke WA',
                                                  itemsToSend: [item],
                                                );
                                              } else {
                                                final res =
                                                    await botService.sendItemsViaBridge(
                                                  items: [item],
                                                );
                                                if (!context.mounted) return;
                                                AppNotification.show(
                                                  context,
                                                  message: res.message,
                                                  isSuccess: res.success,
                                                );
                                              }
                                            },
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: c.onSurface,
                                        backgroundColor: c.surfaceContainerLowest,
                                        side: BorderSide(color: line),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(_outerRadius),
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                      ),
                                      icon: Icon(
                                        Icons.smart_toy_rounded,
                                        size: 16,
                                        color: audioAccent,
                                      ),
                                      label: Text(
                                        'Kirim via Bot WA',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],

                          // Crop & Zoom Controls for Animated & Audio Stickers
                          if (_isAnimatedSticker) ...[
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: c.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(_outerRadius),
                                border: Border.all(color: line),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: Icons.fit_screen_rounded,
                                      label: 'Fit',
                                      isActive: _cropMode == _CropMode.fit,
                                      accentColor: _isAudioStickerMode ? audioAccent : c.primary,
                                      onTap: () => _selectCropMode(_CropMode.fit),
                                    ),
                                  ),
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: Icons.crop_free_rounded,
                                      label: 'Penuh',
                                      isActive: _cropMode == _CropMode.fill,
                                      accentColor: _isAudioStickerMode ? audioAccent : c.primary,
                                      onTap: () => _selectCropMode(_CropMode.fill),
                                    ),
                                  ),
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: Icons.circle_outlined,
                                      label: 'Bulat',
                                      isActive: _cropMode == _CropMode.circle,
                                      accentColor: _isAudioStickerMode ? audioAccent : c.primary,
                                      onTap: () => _selectCropMode(_CropMode.circle),
                                    ),
                                  ),
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: Icons.restart_alt_rounded,
                                      label: 'Reset',
                                      isActive: false,
                                      accentColor: _isAudioStickerMode ? audioAccent : c.primary,
                                      onTap: _resetTransform,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: c.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(_outerRadius),
                                border: Border.all(color: line),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.zoom_out_rounded,
                                    size: 17,
                                    color: c.onSurfaceVariant,
                                  ),
                                  Expanded(
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 2.5,
                                        thumbShape: const RoundSliderThumbShape(
                                          enabledThumbRadius: 6,
                                        ),
                                        overlayShape: const RoundSliderOverlayShape(
                                          overlayRadius: 14,
                                        ),
                                      ),
                                      child: Slider(
                                        key: const Key('audio_sticker_zoom_slider'),
                                        value: _currentScale,
                                        min: 0.5,
                                        max: 3.5,
                                        activeColor: _isAudioStickerMode ? audioAccent : c.primary,
                                        inactiveColor: c.outlineVariant.withAlpha(90),
                                        onChanged: _onSliderZoomChanged,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.zoom_in_rounded,
                                    size: 17,
                                    color: c.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    width: 36,
                                    child: Text(
                                      '${(_currentScale * 100).toInt()}%',
                                      textAlign: TextAlign.right,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        color: c.onSurfaceVariant,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: _tabularNums,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // Editing Tools for Static Stickers
                          if (!_isAnimatedSticker) ...[
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: c.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(_outerRadius),
                                border: Border.all(color: line),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: _cropMode == _CropMode.fit
                                          ? Icons.fit_screen_rounded
                                          : (_cropMode == _CropMode.fill
                                              ? Icons.crop_free_rounded
                                              : Icons.circle_outlined),
                                      label: _cropMode == _CropMode.fit
                                          ? 'Fit'
                                          : (_cropMode == _CropMode.fill ? 'Penuh' : 'Bulat'),
                                      isActive: true,
                                      onTap: _cycleStaticCropMode,
                                    ),
                                  ),
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: Icons.rotate_right_rounded,
                                      label: 'Putar ${_quarterTurns * 90}°',
                                      isActive: _quarterTurns > 0,
                                      onTap: () {
                                        setState(() {
                                          _quarterTurns = (_quarterTurns + 1) % 4;
                                        });
                                      },
                                    ),
                                  ),
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: Icons.flip_rounded,
                                      label: 'Mirror',
                                      isActive: _isFlipped,
                                      onTap: () {
                                        setState(() {
                                          _isFlipped = !_isFlipped;
                                        });
                                      },
                                    ),
                                  ),
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: Icons.text_fields_rounded,
                                      label: 'Teks',
                                      isActive: _showTextEditor ||
                                          _topTextController.text.isNotEmpty ||
                                          _bottomTextController.text.isNotEmpty,
                                      onTap: () {
                                        setState(() {
                                          _showTextEditor = !_showTextEditor;
                                        });
                                      },
                                    ),
                                  ),
                                  Expanded(
                                    child: _ToolIconButton(
                                      icon: Icons.restart_alt_rounded,
                                      label: 'Reset',
                                      isActive: false,
                                      onTap: _resetTransform,
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Zoom Slider Strip
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: c.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(_outerRadius),
                                border: Border.all(color: line),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.zoom_out_rounded,
                                    size: 17,
                                    color: c.onSurfaceVariant,
                                  ),
                                  Expanded(
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 2.5,
                                        thumbShape: const RoundSliderThumbShape(
                                          enabledThumbRadius: 6,
                                        ),
                                        overlayShape: const RoundSliderOverlayShape(
                                          overlayRadius: 14,
                                        ),
                                      ),
                                      child: Slider(
                                        key: const Key('static_sticker_zoom_slider'),
                                        value: _currentScale,
                                        min: 0.5,
                                        max: 3.5,
                                        activeColor: c.primary,
                                        inactiveColor: c.outlineVariant.withAlpha(90),
                                        onChanged: _onSliderZoomChanged,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.zoom_in_rounded,
                                    size: 17,
                                    color: c.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    width: 36,
                                    child: Text(
                                      '${(_currentScale * 100).toInt()}%',
                                      textAlign: TextAlign.right,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        color: c.onSurfaceVariant,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: _tabularNums,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Expandable Meme Text Editor Card
                            if (_showTextEditor) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: c.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(_outerRadius),
                                  border: Border.all(color: line),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.title_rounded,
                                                size: 16,
                                                color: c.primary,
                                              ),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  'Teks Stiker (Roboto Bold)',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: GoogleFonts.plusJakartaSans(
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 12.5,
                                                    color: c.onSurface,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        InkWell(
                                          borderRadius:
                                              BorderRadius.circular(_innerRadius),
                                          onTap: () => setState(
                                            () => _hasBlackStroke = !_hasBlackStroke,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: _hasBlackStroke
                                                  ? c.surfaceContainerLowest
                                                  : Colors.transparent,
                                              borderRadius:
                                                  BorderRadius.circular(_innerRadius),
                                              border: Border.all(
                                                color: _hasBlackStroke
                                                    ? c.primary.withAlpha(140)
                                                    : line,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  'Stroke Hitam',
                                                  style: GoogleFonts.plusJakartaSans(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: _hasBlackStroke
                                                        ? c.primary
                                                        : c.onSurfaceVariant,
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                                Icon(
                                                  _hasBlackStroke
                                                      ? Icons.check_box_rounded
                                                      : Icons.check_box_outline_blank_rounded,
                                                  size: 15,
                                                  color: _hasBlackStroke
                                                      ? c.primary
                                                      : c.onSurfaceVariant,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Geser teks langsung di kanvas untuk mengatur posisi.',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        color: c.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          _QuickTextChip(
                                            label: 'Atas & Bawah',
                                            onTap: () => setState(_resetTextPositions),
                                          ),
                                          const SizedBox(width: 6),
                                          _QuickTextChip(
                                            label: 'Hanya Atas',
                                            onTap: () {
                                              _bottomTextController.clear();
                                              setState(() {
                                                _topTextOffset = _defaultTopTextOffset;
                                              });
                                            },
                                          ),
                                          const SizedBox(width: 6),
                                          _QuickTextChip(
                                            label: 'Hanya Bawah',
                                            onTap: () {
                                              _topTextController.clear();
                                              setState(() {
                                                _bottomTextOffset = _defaultBottomTextOffset;
                                              });
                                            },
                                          ),
                                          const SizedBox(width: 6),
                                          _QuickTextChip(
                                            label: 'Hapus Teks',
                                            onTap: () {
                                              _topTextController.clear();
                                              _bottomTextController.clear();
                                              for (final ctrl in _extraTextControllers) {
                                                ctrl.clear();
                                              }
                                              setState(_resetTextPositions);
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    TextField(
                                      controller: _topTextController,
                                      textCapitalization: TextCapitalization.characters,
                                      onChanged: (_) => setState(() {}),
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: c.onSurface,
                                      ),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        hintText: 'Teks Atas (Opsional)...',
                                        hintStyle: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          color: c.onSurfaceVariant,
                                        ),
                                        prefixIcon: Icon(
                                          Icons.vertical_align_top_rounded,
                                          size: 17,
                                          color: c.onSurfaceVariant,
                                        ),
                                        suffixIcon: _topTextController.text.isNotEmpty
                                            ? IconButton(
                                                icon: const Icon(Icons.clear, size: 16),
                                                onPressed: () {
                                                  _topTextController.clear();
                                                  setState(() {});
                                                },
                                              )
                                            : null,
                                        filled: true,
                                        fillColor: c.surfaceContainerLowest,
                                        contentPadding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 10,
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(_outerRadius),
                                          borderSide: BorderSide(color: line),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(_outerRadius),
                                          borderSide: BorderSide(
                                            color: c.primary,
                                            width: 1.4,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    TextField(
                                      controller: _bottomTextController,
                                      textCapitalization: TextCapitalization.characters,
                                      onChanged: (_) => setState(() {}),
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: c.onSurface,
                                      ),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        hintText: 'Teks Bawah (Opsional)...',
                                        hintStyle: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          color: c.onSurfaceVariant,
                                        ),
                                        prefixIcon: Icon(
                                          Icons.vertical_align_bottom_rounded,
                                          size: 17,
                                          color: c.onSurfaceVariant,
                                        ),
                                        suffixIcon: _bottomTextController.text.isNotEmpty
                                            ? IconButton(
                                                icon: const Icon(Icons.clear, size: 16),
                                                onPressed: () {
                                                  _bottomTextController.clear();
                                                  setState(() {});
                                                },
                                              )
                                            : null,
                                        filled: true,
                                        fillColor: c.surfaceContainerLowest,
                                        contentPadding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 10,
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(_outerRadius),
                                          borderSide: BorderSide(color: line),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(_outerRadius),
                                          borderSide: BorderSide(
                                            color: c.primary,
                                            width: 1.4,
                                          ),
                                        ),
                                      ),
                                    ),
                                    for (int idx = 0;
                                        idx < _extraTextControllers.length;
                                        idx++) ...[
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              controller: _extraTextControllers[idx],
                                              textCapitalization:
                                                  TextCapitalization.characters,
                                              onChanged: (_) => setState(() {}),
                                              style: GoogleFonts.plusJakartaSans(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                                color: c.onSurface,
                                              ),
                                              decoration: InputDecoration(
                                                isDense: true,
                                                hintText: 'Teks tambahan ${idx + 1}...',
                                                hintStyle: GoogleFonts.plusJakartaSans(
                                                  fontSize: 12,
                                                  color: c.onSurfaceVariant,
                                                ),
                                                filled: true,
                                                fillColor: c.surfaceContainerLowest,
                                                contentPadding: const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 10,
                                                ),
                                                enabledBorder: OutlineInputBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(_outerRadius),
                                                  borderSide: BorderSide(color: line),
                                                ),
                                                focusedBorder: OutlineInputBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(_outerRadius),
                                                  borderSide: BorderSide(
                                                    color: c.primary,
                                                    width: 1.4,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          IconButton(
                                            visualDensity: VisualDensity.compact,
                                            icon: Icon(
                                              Icons.close_rounded,
                                              size: 18,
                                              color: c.onSurfaceVariant,
                                            ),
                                            tooltip: 'Hapus teks tambahan',
                                            onPressed: () {
                                              setState(() {
                                                final ctrl =
                                                    _extraTextControllers.removeAt(idx);
                                                ctrl.dispose();
                                                if (idx < _extraTextOffsets.length) {
                                                  _extraTextOffsets.removeAt(idx);
                                                }
                                              });
                                            },
                                          ),
                                        ],
                                      ),
                                    ],
                                    const SizedBox(height: 6),
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: TextButton.icon(
                                        key: const Key('add_extra_sticker_text_btn'),
                                        onPressed: () {
                                          setState(() {
                                            _extraTextControllers
                                                .add(TextEditingController());
                                            _extraTextOffsets.add(
                                              Offset(
                                                _canvasSize * 0.5,
                                                (_canvasSize * 0.5 +
                                                        _extraTextOffsets.length * 26.0)
                                                    .clamp(24.0, _canvasSize - 24.0),
                                              ),
                                            );
                                          });
                                        },
                                        style: TextButton.styleFrom(
                                          foregroundColor: c.primary,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          minimumSize: Size.zero,
                                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        icon: const Icon(Icons.add_rounded, size: 15),
                                        label: Text(
                                          'Tambah Baris Teks',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],

                          const SizedBox(height: 14),
                          // Hashtag / Category Tags Section (Preset + Custom, NO emoji input)
                          _buildHashtagSection(),
                        ]
                        // 3. Multi-Image (Group) Selection Preview State
                        else if (_multiSelectedBytes.isNotEmpty) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Pratinjau (${_multiSelectedBytes.length} stiker)',
                                style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                  color: c.onSurface,
                                  fontFeatures: _tabularNums,
                                ),
                              ),
                              Row(
                                children: [
                                  if (_multiSelectedBytes.length < remaining)
                                    TextButton.icon(
                                      onPressed:
                                          _isProcessing ? null : _pickMoreFromGallery,
                                      icon: const Icon(
                                        Icons.add_photo_alternate_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('+ Tambah'),
                                      style: TextButton.styleFrom(
                                        foregroundColor: c.primary,
                                        padding: const EdgeInsets.symmetric(horizontal: 8),
                                      ),
                                    ),
                                  TextButton(
                                    onPressed: _isProcessing
                                        ? null
                                        : () => setState(() {
                                              _multiSelectedBytes.clear();
                                              _multiSelectedAudioPaths.clear();
                                              _multiSelectedDurationsMs.clear();
                                            }),
                                    style: TextButton.styleFrom(
                                      foregroundColor: c.error,
                                      padding: const EdgeInsets.symmetric(horizontal: 8),
                                    ),
                                    child: const Text('Reset'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Container(
                            constraints: const BoxConstraints(maxHeight: 220),
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(_outerRadius),
                              border: Border.all(color: line),
                            ),
                            child: GridView.builder(
                              shrinkWrap: true,
                              padding: const EdgeInsets.all(10),
                              physics: const BouncingScrollPhysics(),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 4,
                                crossAxisSpacing: 8,
                                mainAxisSpacing: 8,
                                childAspectRatio: 1.0,
                              ),
                              itemCount: _multiSelectedBytes.length,
                              itemBuilder: (context, index) {
                                final bytes = _multiSelectedBytes[index];
                                return Stack(
                                  children: [
                                    Positioned.fill(
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: c.surfaceContainerLowest,
                                          borderRadius:
                                              BorderRadius.circular(_innerRadius),
                                          border: Border.all(color: line),
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: RepaintBoundary(
                                          child: Image.memory(
                                            bytes,
                                            fit: BoxFit.contain,
                                            gaplessPlayback: true,
                                            cacheWidth: _isPackAnyAnimated ? null : 150,
                                            cacheHeight: _isPackAnyAnimated ? null : 150,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (_isPackVideoAudio)
                                      Positioned(
                                        bottom: 3,
                                        right: 3,
                                        child: Container(
                                          padding: const EdgeInsets.all(3),
                                          decoration: BoxDecoration(
                                            color: audioAccent.withAlpha(230),
                                            borderRadius:
                                                BorderRadius.circular(_innerRadius),
                                          ),
                                          child: const Icon(
                                            Icons.volume_up_rounded,
                                            size: 11,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    Positioned(
                                      bottom: 3,
                                      left: 3,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withAlpha(170),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          '#${index + 1}',
                                          style: GoogleFonts.plusJakartaSans(
                                            color: Colors.white,
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                            fontFeatures: _tabularNums,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      top: 3,
                                      right: 3,
                                      child: Material(
                                        color: Colors.black.withAlpha(175),
                                        borderRadius: BorderRadius.circular(4),
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(4),
                                          onTap: _isProcessing
                                              ? null
                                              : () => _removeMultiImageAt(index),
                                          child: const Padding(
                                            padding: EdgeInsets.all(2.5),
                                            child: Icon(
                                              Icons.close_rounded,
                                              size: 12,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 14),
                          _buildHashtagSection(),
                          if (_isProcessing) ...[
                            const SizedBox(height: 14),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: _processingTotal > 0
                                    ? (_processingCurrent / _processingTotal)
                                    : null,
                                minHeight: 5,
                                backgroundColor: c.outlineVariant.withAlpha(70),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  _processingAccentColor,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Mengompres & memproses stiker $_processingCurrent dari $_processingTotal (< ${_isPackAnyAnimated ? 500 : 100} KB)...',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: c.onSurfaceVariant,
                                fontFeatures: _tabularNums,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            if (_etaSnapshot != null) ...[
                              const SizedBox(height: 10),
                              Center(
                                child: StickerProcessingEtaPanel(
                                  snapshot: _etaSnapshot!,
                                  accentColor: _processingAccentColor,
                                  compact: true,
                                ),
                              ),
                            ],
                          ],
                        ],
                      ],
                    ),
                  ),
                ),

                // Pinned Action Footer
                _buildPinnedFooter(c, isDark),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  Offset _clampTextOffset(Offset raw) {
    return Offset(
      raw.dx.clamp(24.0, _canvasSize - 24.0),
      raw.dy.clamp(20.0, _canvasSize - 20.0),
    );
  }

  Widget _buildDraggableCanvasText({
    required Key dragKey,
    required String text,
    required Offset position,
    required ValueChanged<Offset> onDragDelta,
  }) {
    const double boxWidth = _canvasSize * 0.90;
    return Positioned(
      left: position.dx - boxWidth * 0.5,
      top: position.dy - 24,
      width: boxWidth,
      child: RawGestureDetector(
        key: dragKey,
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          _CanvasPanGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<_CanvasPanGestureRecognizer>(
            () => _CanvasPanGestureRecognizer(),
            (_CanvasPanGestureRecognizer instance) {
              instance.onUpdate = (details) => onDragDelta(details.delta);
            },
          ),
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          child: _buildStickerText(text),
        ),
      ),
    );
  }

  Widget _buildStickerText(String text) {
    final upperText = text.toUpperCase();
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_hasBlackStroke)
            Text(
              upperText,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: GoogleFonts.roboto(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 4.5
                  ..strokeCap = StrokeCap.round
                  ..strokeJoin = StrokeJoin.round
                  ..color = Colors.black,
              ),
            ),
          Text(
            upperText,
            textAlign: TextAlign.center,
            maxLines: 2,
            style: GoogleFonts.roboto(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              shadows: _hasBlackStroke
                  ? null
                  : const [
                      Shadow(
                        blurRadius: 4.0,
                        color: Colors.black54,
                        offset: Offset(1.0, 1.0),
                      ),
                    ],
            ),
          ),
        ],
      ),
    );
  }

  List<String> get _allTagOptions => StickerCategories.deduplicateTags([
        ..._selectedTags,
        ...AppPreferencesService().customTags,
        ...StickerCategories.editorPresetTags,
      ]);

  bool _isTagSelected(String tag) {
    final lower = tag.toLowerCase();
    return _selectedTags.any((t) => t.toLowerCase() == lower);
  }

  void _toggleTag(String tag) {
    final clean = StickerCategories.normalizeTag(tag);
    if (clean.isEmpty) return;
    final lower = clean.toLowerCase();
    if (_selectedTags.any((t) => t.toLowerCase() == lower)) {
      setState(() {
        _selectedTags.removeWhere((t) => t.toLowerCase() == lower);
      });
      return;
    }
    if (_selectedTags.length >= StickerCategories.maxSelectedTags) {
      AppNotification.show(
        context,
        message:
            'Maksimal ${StickerCategories.maxSelectedTags} tagar yang dapat dipilih.',
        isSuccess: false,
      );
      return;
    }
    setState(() {
      _selectedTags.add(clean);
    });
  }

  void _addCustomTag() {
    final clean = StickerCategories.sanitizeCustomTag(_customTagController.text);
    if (clean.isEmpty) return;
    AppPreferencesService().rememberCustomTags([clean]);
    if (!_isTagSelected(clean) &&
        _selectedTags.length >= StickerCategories.maxSelectedTags) {
      setState(() {
        _customTagController.clear();
        _showCustomTagInput = false;
      });
      AppNotification.show(
        context,
        message:
            'Maksimal ${StickerCategories.maxSelectedTags} tagar yang dapat dipilih.',
        isSuccess: false,
      );
      return;
    }
    setState(() {
      if (!_isTagSelected(clean)) {
        _selectedTags.insert(0, clean);
      }
      _customTagController.clear();
      _showCustomTagInput = false;
    });
  }

  Future<void> _confirmDeleteEditingSticker() async {
    if (widget.editingSticker == null) return;
    final c = StickoColors.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Stiker Ini?'),
        content: const Text('Stiker ini akan dihapus dari paket lokal.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await StickerPackManager().removeStickerFromPack(
        packIdentifier: widget.packIdentifier,
        fileName: widget.editingSticker!.imageFileName,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
        AppNotification.show(
          context,
          message: 'Stiker berhasil dihapus.',
          isSuccess: true,
        );
      }
    }
  }

  Widget _buildHashtagSection() {
    final c = StickoColors.of(context);
    final prefs = AppPreferencesService();

    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        final options = _allTagOptions;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Tagar Kategori',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  key: const Key('editor_add_custom_tag_btn'),
                  onTap: () =>
                      setState(() => _showCustomTagInput = !_showCustomTagInput),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 16, color: c.onSurfaceVariant),
                        const SizedBox(width: 2),
                        Text(
                          'Custom',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: options.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final tag = options[idx];
                  final active = _isTagSelected(tag);
                  return GestureDetector(
                    key: ValueKey('editor_tag_chip_${tag.toLowerCase()}'),
                    onTap: () => _toggleTag(tag),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: active ? c.onSurface : c.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(_outerRadius),
                        border: Border.all(
                          color: active
                              ? c.onSurface
                              : c.outlineVariant.withAlpha(90),
                        ),
                      ),
                      child: Text(
                        StickerCategories.formatHashtag(tag),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: active ? c.surface : c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_showCustomTagInput) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 38,
                      child: CustomTagTextField(
                        fieldKey: const Key('editor_custom_tag_input'),
                        controller: _customTagController,
                        hintText: 'Tambah tagar custom...',
                        fontSize: 12,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 12),
                        onSubmitted: (_) => _addCustomTag(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    height: 38,
                    child: FilledButton(
                      key: const Key('editor_custom_tag_submit_btn'),
                      onPressed: _addCustomTag,
                      style: FilledButton.styleFrom(
                        backgroundColor: c.primary,
                        foregroundColor: c.onPrimary,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      child: const Text('Tambah'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

class _CanvasPanGestureRecognizer extends PanGestureRecognizer {
  @override
  void rejectGesture(int pointer) {
    acceptGesture(pointer);
  }
}

class _PickerOptionCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? subtitle;
  final Color color;
  final VoidCallback onTap;
  final bool isHorizontal;

  const _PickerOptionCard({
    required this.icon,
    required this.label,
    this.subtitle,
    required this.color,
    required this.onTap,
    this.isHorizontal = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = StickoColors.of(context);
    final line = c.outlineVariant.withAlpha(isDark ? 95 : 85);

    return Material(
      color: c.surfaceContainerLow,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: line),
          ),
          padding: isHorizontal
              ? const EdgeInsets.symmetric(vertical: 14, horizontal: 14)
              : const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
          child: isHorizontal
              ? Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: line),
                      ),
                      child: Icon(icon, color: color, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            label,
                            style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                              color: c.onSurface,
                            ),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              subtitle!,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: c.onSurfaceVariant,
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: line),
                      ),
                      child: Icon(icon, color: color, size: 20),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: c.onSurface,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class _ToolIconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final Color? accentColor;
  final VoidCallback onTap;

  const _ToolIconButton({
    required this.icon,
    required this.label,
    required this.isActive,
    this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = StickoColors.of(context);
    final activeColor = accentColor ?? c.primary;
    final line = c.outlineVariant.withAlpha(isDark ? 95 : 85);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(5),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
          decoration: BoxDecoration(
            color: isActive ? c.surfaceContainerLowest : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
            border: isActive ? Border.all(color: line) : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: isActive ? activeColor : c.onSurfaceVariant,
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 10.5,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: isActive ? c.onSurface : c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickTextChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _QuickTextChip({
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = StickoColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: c.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: c.outlineVariant.withAlpha(isDark ? 95 : 85),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: c.onSurface,
          ),
        ),
      ),
    );
  }
}

class _CheckerboardPainter extends CustomPainter {
  final Color color1;
  final Color color2;
  static const double cellSize = 12.0;

  _CheckerboardPainter({
    required this.color1,
    required this.color2,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint1 = Paint()..color = color1;
    final paint2 = Paint()..color = color2;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint2);

    for (double y = 0; y < size.height; y += cellSize) {
      for (double x = 0; x < size.width; x += cellSize) {
        if (((x / cellSize).floor() + (y / cellSize).floor()) % 2 == 0) {
          canvas.drawRect(Rect.fromLTWH(x, y, cellSize, cellSize), paint1);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Clean, minimalist real-time ETA countdown display for sticker processing modals
/// (supports Static, GIF, and Video Audio).
class StickerProcessingEtaPanel extends StatelessWidget {
  final ProcessingEtaSnapshot snapshot;
  final String? title;
  final String? subtitle;
  final Color accentColor;
  final bool compact;

  const StickerProcessingEtaPanel({
    super.key,
    required this.snapshot,
    this.title,
    this.subtitle,
    this.accentColor = const Color(0xFF25D366),
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedColor = isDark ? Colors.grey[400] : Colors.grey[600];
    final timePill = _buildTimePill(isDark, mutedColor);

    if (compact) {
      return timePill;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 42,
          height: 42,
          child: CircularProgressIndicator(
            color: accentColor,
            strokeWidth: 3,
          ),
        ),
        if (title != null && title!.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            title!,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            textAlign: TextAlign.center,
          ),
        ],
        if (subtitle != null && subtitle!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            style: TextStyle(color: mutedColor, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 16),
        timePill,
        const SizedBox(height: 10),
        Row(
          key: const Key('keep_screen_on_indicator'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.light_mode_outlined,
              size: 13.5,
              color: mutedColor,
            ),
            const SizedBox(width: 5),
            Text(
              'Layar dijaga tetap menyala',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: mutedColor,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTimePill(bool isDark, Color? mutedColor) {
    final pillBg = isDark
        ? Colors.white.withAlpha(12)
        : Colors.black.withAlpha(8);
    final pillBorder = isDark
        ? Colors.white.withAlpha(24)
        : Colors.black.withAlpha(18);
    final isAlmostDone = snapshot.isAlmostDone || snapshot.remainingSeconds <= 0;

    return Container(
      key: const Key('processing_eta_card'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: pillBg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: pillBorder, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.schedule_rounded,
            size: 15,
            color: accentColor,
          ),
          const SizedBox(width: 7),
          Flexible(
            child: isAlmostDone
                ? Text(
                    'Hampir selesai',
                    key: const Key('processing_eta_clock_text'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        snapshot.countdownClock,
                        key: const Key('processing_eta_clock_text'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                          color: isDark ? Colors.white : Colors.black87,
                          fontFeatures: const [ui.FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'tersisa',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: mutedColor,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}


