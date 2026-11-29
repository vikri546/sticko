import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sticker_flutter/services/app_permission_service.dart';
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/services/processing_eta_estimator.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/audio_bot_bridge_sheet.dart';

enum _CropMode {
  fit,    // Kotak 1:1, seluruh gambar masuk kanvas
  fill,   // Kotak 1:1, gambar memenuhi seluruh kanvas
  circle, // Masking bulat/lingkaran
}

/// Modal bottom sheet to pick single or multiple images, preview, tag with emojis, and add or edit a sticker in a pack.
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
  final GlobalKey _previewKey = GlobalKey();
  final TransformationController _transformationController = TransformationController();
  final TextEditingController _topTextController = TextEditingController();
  final TextEditingController _bottomTextController = TextEditingController();

  _CropMode _cropMode = _CropMode.fit;
  int _quarterTurns = 0;
  bool _isFlipped = false;
  double _currentScale = 1.0;
  double _contentAutoFitScale = 1.0;
  double _contentAutoFillScale = 1.0;
  bool _hasExplicitCropSelection = false;
  bool _showTextEditor = false;
  bool _hasBlackStroke = true;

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

  final List<String> _commonEmojis = [
    '😀', '😂', '🔥', '❤️', '🎉', '👍', '😎', '🥳', '🙏', '😍', '🤩', '✨'
  ];

  bool get _isEditingExisting => widget.editingSticker != null;

  @override
  void initState() {
    super.initState();
    _transformationController.addListener(_onTransformationChanged);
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
    }

    if (widget.editingSticker != null) {
      if (widget.editingSticker!.emojis.isNotEmpty) {
        _selectedEmojis
          ..clear()
          ..addAll(widget.editingSticker!.emojis.take(3));
      }
      if (widget.editingSticker!.hasAudio) {
        _pendingAudioFilePath = StickerPackManager().getAudioFilePath(
          widget.packIdentifier,
          widget.editingSticker!.audioFileName,
        );
        _pendingDurationMs = widget.editingSticker!.durationMs;
        if (_selectedImageBytes != null) {
          final metrics =
              StickerImageProcessor.computeContentScaleMetrics(_selectedImageBytes!);
          _contentAutoFitScale = metrics.fitScale;
          _contentAutoFillScale = metrics.fillScale;
        }
      }
    }
  }

  @override
  void dispose() {
    _etaTimer?.cancel();
    _etaTimer = null;
    _etaEstimator.stop();
    WhatsAppStickersService.stopStickerAudio();
    final tempDir = _tempVideoWorkDir;
    _tempVideoWorkDir = null;
    if (tempDir != null && tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
    _transformationController.removeListener(_onTransformationChanged);
    _transformationController.dispose();
    _topTextController.dispose();
    _bottomTextController.dispose();
    super.dispose();
  }

  void _onTransformationChanged() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    if ((scale - _currentScale).abs() > 0.05) {
      setState(() {
        _currentScale = scale.clamp(0.5, 3.5);
      });
    }
  }

  void _onSliderZoomChanged(double newScale) {
    final clampedScale = newScale.clamp(0.5, 3.5);
    final oldMatrix = _transformationController.value;
    final oldScale = oldMatrix.getMaxScaleOnAxis().clamp(0.25, 6.0);
    final oldTx = oldMatrix.storage[12];
    final oldTy = oldMatrix.storage[13];
    const center = _canvasSize * 0.5;
    // Keep the current visual center anchored while zooming in/out
    final focusX = (center - oldTx) / oldScale;
    final focusY = (center - oldTy) / oldScale;
    final newTx = center - focusX * clampedScale;
    final newTy = center - focusY * clampedScale;

    setState(() {
      _currentScale = clampedScale;
      _transformationController.value = Matrix4.identity()
        ..storage[0] = clampedScale
        ..storage[5] = clampedScale
        ..storage[10] = 1.0
        ..storage[12] = newTx
        ..storage[13] = newTy;
    });
  }

  void _selectAudioCropMode(_CropMode mode) {
    setState(() {
      _cropMode = mode;
      _hasExplicitCropSelection = true;
      _currentScale = 1.0;
      _transformationController.value = Matrix4.identity();
    });
  }

  double get _activeAudioModeBaseScale {
    if (_cropMode == _CropMode.fit) {
      return _hasExplicitCropSelection ? _contentAutoFitScale : 1.0;
    }
    return _contentAutoFillScale;
  }

  void _resetTransform() {
    setState(() {
      _currentScale = 1.0;
      _quarterTurns = 0;
      _isFlipped = false;
      _cropMode = _CropMode.fit;
      _hasExplicitCropSelection = false;
      _transformationController.value = Matrix4.identity();
    });
  }

  void _resetEditState() {
    _cropMode = _CropMode.fit;
    _quarterTurns = 0;
    _isFlipped = false;
    _currentScale = 1.0;
    _hasExplicitCropSelection = false;
    _transformationController.value = Matrix4.identity();
    _topTextController.clear();
    _bottomTextController.clear();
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
          maxDurationMs: 10000,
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
          maxDurationMs: 10000,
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

  void _toggleEmoji(String emoji) {
    setState(() {
      if (_selectedEmojis.contains(emoji)) {
        if (_selectedEmojis.length > 1) {
          _selectedEmojis.remove(emoji);
        }
      } else {
        if (_selectedEmojis.length < 3) {
          _selectedEmojis.add(emoji);
        } else {
          _selectedEmojis[0] = emoji;
        }
      }
    });
  }

  bool get _hasUserEdits =>
      _cropMode != _CropMode.fit ||
      (_hasExplicitCropSelection && (_activeAudioModeBaseScale - 1.0).abs() > 0.01) ||
      _quarterTurns != 0 ||
      _isFlipped ||
      (_currentScale - 1.0).abs() > 0.01 ||
      !_transformationController.value.isIdentity() ||
      _topTextController.text.trim().isNotEmpty ||
      _bottomTextController.text.trim().isNotEmpty;

  bool get _isAudioStickerMode =>
      _pendingAudioFilePath != null ||
      (widget.editingSticker?.hasAudio ?? false);

  Future<Uint8List?> _renderEditedStickerBytes({
    void Function(double progress, String? stage)? onProgress,
  }) async {
    if (_selectedImageBytes == null) return null;
    if (!_hasUserEdits) return _selectedImageBytes;

    if (_isAnimatedSticker) {
      if (!_isAudioStickerMode) return _selectedImageBytes;
      final matrix = _transformationController.value;
      final scale = matrix.getMaxScaleOnAxis().clamp(0.5, 3.5);
      final tx = matrix.storage[12];
      final ty = matrix.storage[13];
      return StickerImageProcessor.transformAnimatedStickerWebp(
        webpBytes: _selectedImageBytes!,
        userScale: scale,
        panX: tx,
        panY: ty,
        canvasSize: _canvasSize,
        modeBaseScale: _activeAudioModeBaseScale,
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
      _updateProcessingEta(0.84, stage: 'Menyimpan stiker ke paket...');
      if (_isEditingExisting) {
        await StickerPackManager().replaceStickerInPack(
          packIdentifier: widget.packIdentifier,
          oldFileName: widget.editingSticker!.imageFileName,
          newImageBytes: imageBytesToSave,
          newEmojis: List<String>.from(_selectedEmojis),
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

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.info_outline_rounded, color: Color(0xFF25D366)),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Informasi Stiker',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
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
            const SizedBox(height: 10),
            _buildInfoDetailRow(
              label: 'Size',
              value: '$sizeKb KB ($byteSize Bytes)',
              isDark: isDark,
            ),
            const SizedBox(height: 10),
            _buildInfoDetailRow(
              label: 'Waktu Simpan',
              value: _formatStickerDateTime(createdAt),
              isDark: isDark,
            ),
            const SizedBox(height: 10),
            _buildInfoDetailRow(
              label: 'Waktu Perubahan',
              value: _formatStickerDateTime(updatedAt),
              isDark: isDark,
            ),
            if (sticker != null) ...[
              const SizedBox(height: 10),
              _buildInfoDetailRow(
                label: 'Nama File',
                value: sticker.imageFileName,
                isDark: isDark,
              ),
            ],
          ],
        ),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2C34) : const Color(0xFFF4F6F8),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.grey[400] : Colors.grey[600],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black87,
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

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final remaining = _remainingSlots;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle bar
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withAlpha(80),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Sheet Title
            Text(
              _multiSelectedBytes.isNotEmpty
                  ? 'Grup Stiker (${_multiSelectedBytes.length} ${_isPackVideoAudio ? "Video Audio" : (_isPackAnimated ? "Animasi GIF" : "Foto")})'
                  : (_isEditingExisting
                      ? (_pendingAudioFilePath != null
                          ? 'Edit Stiker Video Audio'
                          : (_isAnimatedSticker ? 'Edit Stiker Animasi' : 'Edit Stiker'))
                      : (_selectedImageBytes != null
                          ? (_pendingAudioFilePath != null
                              ? 'Pratinjau Stiker Video Audio'
                              : (_isAnimatedSticker ? 'Pratinjau Stiker Animasi' : 'Pratinjau Stiker'))
                          : (_isPackVideoAudio
                              ? 'Tambah Stiker Video Audio (Maks 10s)'
                              : (_isPackAnimated
                                  ? 'Tambah Stiker GIF (Maks 10s)'
                                  : 'Tambah Stiker Baru')))),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              _multiSelectedBytes.isNotEmpty
                  ? (_isPackVideoAudio
                      ? 'Video bersuara ini telah dikonversi ke stiker bergerak (< 500 KB) beserta trek suaranya (maks 10 detik).'
                      : (_isPackAnimated
                          ? 'Animasi GIF ini akan diproses otomatis ke format WebP sesuai standar WhatsApp (< 500 KB).'
                          : 'Foto-foto ini akan diproses otomatis ke format WebP sesuai standar WhatsApp (< 100 KB).'))
                  : (_isEditingExisting
                      ? 'Sesuaikan gambar, teks, atau emoji stiker ini lalu simpan perubahan.'
                      : (_selectedImageBytes != null
                          ? (_pendingAudioFilePath != null
                              ? 'Stiker video bersuara siap disimpan (maks 10 detik). Ketuk tombol suara untuk mendengarkan audio.'
                              : (_isAnimatedSticker
                                  ? 'Stiker animasi dari berkas .gif (maks 10 detik, < 500 KB). Pilih emoji lalu simpan.'
                                  : 'Sesuaikan emoji untuk stiker ini sebelum disimpan ke koleksi.'))
                          : (_isPackVideoAudio
                              ? 'Pilih berkas video (.mp4, .mov, .webm, dsb.) maksimal 10 detik yang memiliki suara.'
                              : (_isPackAnimated
                                  ? 'Pilih berkas animasi .gif saja (maks 10 detik) untuk dijadikan stiker bergerak WhatsApp.'
                                  : 'Pilih foto dari galeri atau ambil foto baru dengan kamera untuk dijadikan stiker WhatsApp.')))),
              style: const TextStyle(color: Colors.grey, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),

            // Processing Indicator with Minimal Real-Time Countdown
            if (_isProcessing && _processingMessage != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32.0, horizontal: 16.0),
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
                // Panel Stiker Video Bersuara: HANYA 1 BUTTON khusus Video + Audio (<= 10s)
                _PickerOptionCard(
                  icon: Icons.video_library_rounded,
                  label: 'Galeri Video Bersuara (.mp4)',
                  subtitle: 'Video dengan audio suara (maks 10 detik)',
                  color: const Color(0xFFF09A06),
                  isHorizontal: true,
                  onTap: _pickVideoAudioMedia,
                ),
              ] else if (_isPackAnimated) ...[
                // Panel Stiker Animasi: HANYA 1 BUTTON khusus .gif
                _PickerOptionCard(
                  icon: Icons.gif_box_rounded,
                  label: 'Galeri Animasi (.gif)',
                  subtitle: 'Hanya mendukung format .gif (maks 10 detik)',
                  color: const Color(0xFF00A884),
                  isHorizontal: true,
                  onTap: _pickGifMedia,
                ),
              ] else ...[
                // Panel Stiker Statis Biasa: HANYA 2 BUTTON (Galeri Foto dan Kamera)
                Row(
                  children: [
                    Expanded(
                      child: _PickerOptionCard(
                        icon: Icons.photo_library_rounded,
                        label: 'Galeri Foto',
                        subtitle: 'Bisa pilih banyak',
                        color: const Color(0xFF25D366),
                        onTap: _pickFromGallery,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _PickerOptionCard(
                        icon: Icons.camera_alt_rounded,
                        label: 'Kamera',
                        subtitle: 'Ambil foto',
                        color: const Color(0xFF128C7E),
                        onTap: _pickFromCamera,
                      ),
                    ),
                  ],
                ),
              ],
            ]
            // 2. Single Image Preview State
            // 2. Single Image Preview State with Interactive Edit, Crop & Meme Text
            else if (_selectedImageBytes != null) ...[
              Center(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Outer Canvas with Checkerboard Background (border in foregroundDecoration keeps inner viewport exact _canvasSize)
                    Container(
                      width: _canvasSize,
                      height: _canvasSize,
                      decoration: BoxDecoration(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(_cropMode == _CropMode.circle ? _canvasSize / 2 : 18),
                      ),
                      foregroundDecoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(_cropMode == _CropMode.circle ? _canvasSize / 2 : 18),
                        border: Border.all(
                          color: _isAnimatedSticker ? const Color(0xFF00A884) : const Color(0xFF25D366),
                          width: 2.2,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // 1. Checkerboard Pattern (outside RepaintBoundary so transparent areas are visible)
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _CheckerboardPainter(
                                color1: isDark ? const Color(0x22FFFFFF) : const Color(0x18000000),
                                color2: isDark ? const Color(0x0DFFFFFF) : const Color(0x06000000),
                              ),
                            ),
                          ),

                          // 2. RepaintBoundary captures EXACT 512x512 rendered result with transparent background
                          RepaintBoundary(
                            key: _previewKey,
                            child: Container(
                              width: _canvasSize,
                              height: _canvasSize,
                              clipBehavior: Clip.antiAlias,
                              decoration: BoxDecoration(
                                color: Colors.transparent,
                                shape: _cropMode == _CropMode.circle ? BoxShape.circle : BoxShape.rectangle,
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (_isAnimatedSticker && !_isAudioStickerMode)
                                    RepaintBoundary(
                                      child: Image.memory(
                                        _selectedImageBytes!,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                      ),
                                    )
                                  else if (_isAnimatedSticker && _isAudioStickerMode)
                                    InteractiveViewer(
                                      key: const Key('audio_sticker_interactive_viewer'),
                                      transformationController: _transformationController,
                                      minScale: 0.5,
                                      maxScale: 3.5,
                                      boundaryMargin: const EdgeInsets.all(160.0),
                                      clipBehavior: Clip.none,
                                      child: SizedBox(
                                        width: _canvasSize,
                                        height: _canvasSize,
                                        child: Transform.scale(
                                          scale: _activeAudioModeBaseScale,
                                          child: RepaintBoundary(
                                            child: Image.memory(
                                              _selectedImageBytes!,
                                              fit: BoxFit.contain,
                                              gaplessPlayback: true,
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  else
                                    InteractiveViewer(
                                      transformationController: _transformationController,
                                      minScale: 0.5,
                                      maxScale: 4.0,
                                      boundaryMargin: const EdgeInsets.all(120.0),
                                      clipBehavior: Clip.none,
                                      child: RotatedBox(
                                        quarterTurns: _quarterTurns,
                                        child: Transform.scale(
                                          scaleX: _isFlipped ? -1 : 1,
                                          child: Image.memory(
                                            _selectedImageBytes!,
                                            fit: _cropMode == _CropMode.fill ? BoxFit.cover : BoxFit.contain,
                                          ),
                                        ),
                                      ),
                                    ),

                                  // Top Text Overlay (Roboto Bold, Uppercase, White, Black Stroke)
                                  if (!_isAnimatedSticker && _topTextController.text.trim().isNotEmpty)
                                    Positioned(
                                      top: 10,
                                      left: 10,
                                      right: 10,
                                      child: _buildStickerText(_topTextController.text.trim()),
                                    ),

                                  // Bottom Text Overlay (Roboto Bold, Uppercase, White, Black Stroke)
                                  if (!_isAnimatedSticker && _bottomTextController.text.trim().isNotEmpty)
                                    Positioned(
                                      bottom: 10,
                                      left: 10,
                                      right: 10,
                                      child: _buildStickerText(_bottomTextController.text.trim()),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Badges & Action Buttons (OUTSIDE RepaintBoundary so they are not captured in sticker)
                    if (_isAnimatedSticker)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: (_pendingAudioFilePath != null
                                    ? const Color(0xFFF09A06)
                                    : const Color(0xFF00A884))
                                .withAlpha(225),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _pendingAudioFilePath != null
                                    ? Icons.volume_up_rounded
                                    : Icons.motion_photos_on_rounded,
                                size: 12,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _pendingAudioFilePath != null
                                    ? 'Video + Suara ≤10s'
                                    : 'Animasi ≤10s',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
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
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(160),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${(_selectedImageBytes!.lengthInBytes / 1024).toStringAsFixed(0)} KB',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Material(
                        color: Colors.black.withAlpha(160),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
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
                          child: const Padding(
                            padding: EdgeInsets.all(6.0),
                            child: Icon(Icons.refresh_rounded, color: Colors.white, size: 18),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Tap-to-Play & Send-via-Bot Audio Controls for Video+Audio Stickers
              if (_pendingAudioFilePath != null) ...[
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ValueListenableBuilder<String?>(
                      valueListenable: WhatsAppStickersService.activePlayingAudioPath,
                      builder: (context, playingPath, _) {
                        final isPlaying = playingPath == _pendingAudioFilePath;
                        final durLabel = _pendingDurationMs != null
                            ? ' (${(_pendingDurationMs! / 1000).toStringAsFixed(1)}s)'
                            : '';
                        return OutlinedButton.icon(
                          key: const Key('preview_audio_toggle_button'),
                          onPressed: () {
                            WhatsAppStickersService.toggleStickerAudio(
                              _pendingAudioFilePath!,
                              maxDurationMs: _pendingDurationMs ?? 10000,
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isPlaying
                                ? const Color(0xFFF09A06)
                                : const Color(0xFF25D366),
                            side: BorderSide(
                              color: isPlaying
                                  ? const Color(0xFFF09A06)
                                  : const Color(0xFF25D366),
                              width: 1.4,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                          ),
                          icon: Icon(
                            isPlaying
                                ? Icons.stop_circle_rounded
                                : Icons.volume_up_rounded,
                            size: 18,
                          ),
                          label: Text(
                            isPlaying
                                ? 'Hentikan Suara$durLabel'
                                : 'Putar Suara Stiker$durLabel',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                        );
                      },
                    ),
                    OutlinedButton.icon(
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
                                renderedWebp = await _renderEditedStickerBytes(
                                      onProgress: (p, stage) =>
                                          _updateProcessingEta(p, stage: stage),
                                    ) ??
                                    _selectedImageBytes!;
                              } finally {
                                _stopProcessingEta(completed: true);
                              }
                              final dotIdx = _pendingAudioFilePath!.lastIndexOf('.');
                              final ext = (dotIdx != -1 &&
                                      dotIdx < _pendingAudioFilePath!.length - 1)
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
                                final res = await botService.sendItemsViaBridge(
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
                        foregroundColor: const Color(0xFFF09A06),
                        side: const BorderSide(
                          color: Color(0xFFF09A06),
                          width: 1.4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      icon: const Icon(Icons.smart_toy_rounded, size: 18),
                      label: const Text(
                        'Kirim via Bot WA',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ],

              // Crop & Zoom Controls for Audio Stickers
              if (_isAnimatedSticker && _isAudioStickerMode) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1F2C34) : const Color(0xFFF0F2F5),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Expanded(
                        child: _ToolIconButton(
                          icon: Icons.fit_screen_rounded,
                          label: 'Fit',
                          isActive: _cropMode == _CropMode.fit,
                          onTap: () => _selectAudioCropMode(_CropMode.fit),
                        ),
                      ),
                      Expanded(
                        child: _ToolIconButton(
                          icon: Icons.crop_free_rounded,
                          label: 'Penuh',
                          isActive: _cropMode == _CropMode.fill,
                          onTap: () => _selectAudioCropMode(_CropMode.fill),
                        ),
                      ),
                      Expanded(
                        child: _ToolIconButton(
                          icon: Icons.circle_outlined,
                          label: 'Bulat',
                          isActive: _cropMode == _CropMode.circle,
                          onTap: () => _selectAudioCropMode(_CropMode.circle),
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
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.zoom_out_rounded, size: 18, color: Colors.grey),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                          ),
                          child: Slider(
                            key: const Key('audio_sticker_zoom_slider'),
                            value: _currentScale,
                            min: 0.5,
                            max: 3.5,
                            activeColor: const Color(0xFFF09A06),
                            onChanged: _onSliderZoomChanged,
                          ),
                        ),
                      ),
                      const Icon(Icons.zoom_in_rounded, size: 18, color: Colors.grey),
                      const SizedBox(width: 6),
                      Text(
                        '${(_currentScale * 100).toInt()}%',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.grey,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // Editing Tools for Static Stickers
              if (!_isAnimatedSticker) ...[
                const SizedBox(height: 12),

                // Quick Tool Action Bar (Fit, Putar, Mirror, Teks, Reset)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1F2C34) : const Color(0xFFF0F2F5),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      // Fit Mode Button (Fit Kotak, Fill Penuh, Bulat)
                      Expanded(
                        child: _ToolIconButton(
                          icon: _cropMode == _CropMode.fit
                              ? Icons.fit_screen_rounded
                              : (_cropMode == _CropMode.fill ? Icons.crop_free_rounded : Icons.circle_outlined),
                          label: _cropMode == _CropMode.fit
                              ? 'Fit'
                              : (_cropMode == _CropMode.fill ? 'Penuh' : 'Bulat'),
                          isActive: true,
                          onTap: () {
                            setState(() {
                              if (_cropMode == _CropMode.fit) {
                                _cropMode = _CropMode.fill;
                              } else if (_cropMode == _CropMode.fill) {
                                _cropMode = _CropMode.circle;
                              } else {
                                _cropMode = _CropMode.fit;
                              }
                            });
                          },
                        ),
                      ),
                      // Rotate Button (0° -> 90° -> 180° -> 270°)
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
                      // Mirror Button (Flip Horizontal)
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
                      // Text Editor Toggle Button
                      Expanded(
                        child: _ToolIconButton(
                          icon: Icons.text_fields_rounded,
                          label: 'Teks',
                          isActive: _showTextEditor || _topTextController.text.isNotEmpty || _bottomTextController.text.isNotEmpty,
                          onTap: () {
                            setState(() {
                              _showTextEditor = !_showTextEditor;
                            });
                          },
                        ),
                      ),
                      // Reset Transform Button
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

                // Zoom Slider Row
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.zoom_out_rounded, size: 18, color: Colors.grey),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                          ),
                          child: Slider(
                            value: _currentScale,
                            min: 0.5,
                            max: 3.5,
                            activeColor: const Color(0xFF25D366),
                            onChanged: _onSliderZoomChanged,
                          ),
                        ),
                      ),
                      const Icon(Icons.zoom_in_rounded, size: 18, color: Colors.grey),
                      const SizedBox(width: 6),
                      Text(
                        '${(_currentScale * 100).toInt()}%',
                        style: const TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),

                // Expandable Meme Text Editor Card
                if (_showTextEditor) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1F2C34) : const Color(0xFFF8F9FA),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: const Color(0xFF25D366).withAlpha(80),
                        width: 1.2,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.title_rounded, size: 18, color: Color(0xFF25D366)),
                                SizedBox(width: 6),
                                Text(
                                  'Teks Stiker (Roboto Bold)',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                              ],
                            ),
                            // Black stroke toggle
                            InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () => setState(() => _hasBlackStroke = !_hasBlackStroke),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                child: Row(
                                  children: [
                                    Text(
                                      'Stroke Hitam',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: _hasBlackStroke ? const Color(0xFF25D366) : Colors.grey,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      _hasBlackStroke ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                      size: 18,
                                      color: _hasBlackStroke ? const Color(0xFF25D366) : Colors.grey,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),

                        // Quick Position Helpers
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _QuickTextChip(
                                label: 'Atas & Bawah',
                                onTap: () {},
                              ),
                              const SizedBox(width: 6),
                              _QuickTextChip(
                                label: 'Hanya Atas',
                                onTap: () {
                                  _bottomTextController.clear();
                                  setState(() {});
                                },
                              ),
                              const SizedBox(width: 6),
                              _QuickTextChip(
                                label: 'Hanya Bawah',
                                onTap: () {
                                  _topTextController.clear();
                                  setState(() {});
                                },
                              ),
                              const SizedBox(width: 6),
                              _QuickTextChip(
                                label: 'Hapus Teks',
                                onTap: () {
                                  _topTextController.clear();
                                  _bottomTextController.clear();
                                  setState(() {});
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Input Teks Atas
                        TextField(
                          controller: _topTextController,
                          textCapitalization: TextCapitalization.characters,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Teks Atas (Opsional)...',
                            hintStyle: const TextStyle(fontSize: 12),
                            prefixIcon: const Icon(Icons.vertical_align_top_rounded, size: 18),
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
                            fillColor: isDark ? const Color(0xFF2A3942) : Colors.white,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),

                        // Input Teks Bawah
                        TextField(
                          controller: _bottomTextController,
                          textCapitalization: TextCapitalization.characters,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Teks Bawah (Opsional)...',
                            hintStyle: const TextStyle(fontSize: 12),
                            prefixIcon: const Icon(Icons.vertical_align_bottom_rounded, size: 18),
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
                            fillColor: isDark ? const Color(0xFF2A3942) : Colors.white,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 18),

              // Emoji Selection Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Pilih Emoji Stiker (Maksimal 3)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Terpilih: ${_selectedEmojis.join(" ")}',
                    style: const TextStyle(fontSize: 14),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Emoji Chips
              _buildEmojiChips(),
              const SizedBox(height: 18),

              // Real-time ETA Countdown for Single Sticker Save / Edit
              if (_isProcessing && _etaSnapshot != null) ...[
                Center(
                  child: StickerProcessingEtaPanel(
                    snapshot: _etaSnapshot!,
                    accentColor: _processingAccentColor,
                    compact: true,
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // Save Single Button (or Info + Save Changes when editing existing sticker)
              if (_isEditingExisting)
                Row(
                  children: [
                    OutlinedButton.icon(
                      key: const Key('sticker_info_button'),
                      onPressed: _isProcessing ? null : _showStickerInfoDialog,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: isDark ? Colors.white : Colors.black87,
                        side: BorderSide(
                          color: isDark
                              ? Colors.white.withAlpha(70)
                              : Colors.black.withAlpha(50),
                          width: 1.4,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(
                        Icons.info_outline_rounded,
                        size: 20,
                        color: Color(0xFF25D366),
                      ),
                      label: const Text(
                        'Informasi',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('save_sticker_changes_button'),
                        onPressed: _isProcessing ? null : _saveSingleSticker,
                        style: FilledButton.styleFrom(
                          backgroundColor: _isAnimatedSticker
                              ? const Color(0xFF00A884)
                              : const Color(0xFF25D366),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: _isProcessing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.save_rounded),
                        label: Text(
                          _isProcessing ? 'Menyimpan...' : 'Simpan Perubahan',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              else
                FilledButton.icon(
                  onPressed: _isProcessing ? null : _saveSingleSticker,
                  style: FilledButton.styleFrom(
                    backgroundColor: _isAnimatedSticker
                        ? const Color(0xFF00A884)
                        : const Color(0xFF25D366),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _isProcessing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(_isAnimatedSticker
                          ? Icons.motion_photos_on_rounded
                          : Icons.check_circle_rounded),
                  label: Text(
                    _isProcessing
                        ? 'Menyimpan...'
                        : (_isAnimatedSticker
                            ? 'Simpan Stiker Animasi ke Paket'
                            : 'Simpan ke Koleksi Stiker'),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ]
            // 3. Multi-Image (Group) Selection Preview State
            else if (_multiSelectedBytes.isNotEmpty) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Pratinjau (${_multiSelectedBytes.length} stiker)',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  Row(
                    children: [
                      if (_multiSelectedBytes.length < remaining)
                        TextButton.icon(
                          onPressed: _isProcessing ? null : _pickMoreFromGallery,
                          icon: const Icon(Icons.add_photo_alternate_rounded, size: 16),
                          label: const Text('+ Tambah'),
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFF25D366),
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
                        child: const Text('Reset', style: TextStyle(color: Colors.redAccent)),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Thumbnails Grid
              Container(
                constraints: const BoxConstraints(maxHeight: 220),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withAlpha(10) : Colors.black.withAlpha(8),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Theme.of(context).dividerColor.withAlpha(30),
                  ),
                ),
                child: GridView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(10),
                  physics: const BouncingScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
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
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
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
                                color: const Color(0xFFF09A06).withAlpha(220),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.volume_up_rounded,
                                size: 11,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        // Number badge
                        Positioned(
                          bottom: 3,
                          left: 3,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.black.withAlpha(160),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '#${index + 1}',
                              style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                        // Remove button
                        Positioned(
                          top: 2,
                          right: 2,
                          child: Material(
                            color: Colors.black.withAlpha(170),
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: _isProcessing ? null : () => _removeMultiImageAt(index),
                              child: const Padding(
                                padding: EdgeInsets.all(3.0),
                                child: Icon(Icons.close_rounded, size: 13, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),

              // Emoji Selection Header for Group
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Pilih Emoji Grup (Maksimal 3)',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                  ),
                  Text(
                    'Terpilih: ${_selectedEmojis.join(" ")}',
                    style: const TextStyle(fontSize: 13.5),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Emoji Chips
              _buildEmojiChips(),
              const SizedBox(height: 16),

              // Processing indicator with Minimal Real-Time Countdown if running
              if (_isProcessing) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: _processingTotal > 0 ? (_processingCurrent / _processingTotal) : null,
                    minHeight: 5,
                    backgroundColor: Colors.black12,
                    valueColor: AlwaysStoppedAnimation<Color>(_processingAccentColor),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Mengompres & memproses stiker $_processingCurrent dari $_processingTotal (< ${_isPackAnyAnimated ? 500 : 100} KB)...',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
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
                const SizedBox(height: 14),
              ],

              // Save Batch Button
              FilledButton.icon(
                onPressed: _isProcessing ? null : _saveMultipleStickers,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: _isProcessing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.done_all_rounded),
                label: Text(
                  _isProcessing
                      ? 'Memproses $_processingCurrent/$_processingTotal Stiker...'
                      : 'Simpan ${_multiSelectedBytes.length} Stiker ke Paket',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ],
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

  Widget _buildEmojiChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _commonEmojis.map((emoji) {
        final isSelected = _selectedEmojis.contains(emoji);
        return ChoiceChip(
          label: Text(emoji, style: const TextStyle(fontSize: 18)),
          selected: isSelected,
          onSelected: (_) => _toggleEmoji(emoji),
          selectedColor: const Color(0xFF25D366).withAlpha(50),
          side: BorderSide(
            color: isSelected
                ? const Color(0xFF25D366)
                : Colors.grey.withAlpha(60),
          ),
        );
      }).toList(),
    );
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
    return Material(
      color: color.withAlpha(25),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: isHorizontal
              ? const EdgeInsets.symmetric(vertical: 20, horizontal: 20)
              : const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
          child: isHorizontal
              ? Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: Colors.white, size: 28),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            label,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: color,
                            ),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              subtitle!,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 16,
                      color: color.withAlpha(150),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: Colors.white, size: 24),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                        color: color,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.grey.shade600,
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
  final VoidCallback onTap;

  const _ToolIconButton({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeColor = const Color(0xFF25D366);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isActive ? activeColor.withAlpha(35) : (isDark ? Colors.white10 : Colors.black.withAlpha(12)),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 20,
                color: isActive ? activeColor : (isDark ? Colors.white70 : Colors.black87),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                color: isActive ? activeColor : Colors.grey,
              ),
            ),
          ],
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF2A3942) : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: Colors.grey.withAlpha(50),
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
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


