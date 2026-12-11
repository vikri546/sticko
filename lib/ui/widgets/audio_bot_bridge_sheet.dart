import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';

/// Studio-styled Bottom Sheet for configuring and sending Audio Stickers via the
/// Sticko WhatsApp Chatbot (auto-connects to centralized server when URL is empty).
class AudioBotBridgeSheet extends StatefulWidget {
  final String title;
  final List<AudioStickerBridgeItem>? itemsToSend;

  const AudioBotBridgeSheet({
    super.key,
    this.title = 'Kirim Stiker Audio ke WhatsApp',
    this.itemsToSend,
  });

  static Future<bool?> show(
    BuildContext context, {
    String title = 'Kirim Stiker Audio ke WhatsApp',
    List<AudioStickerBridgeItem>? itemsToSend,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AudioBotBridgeSheet(
        title: title,
        itemsToSend: itemsToSend,
      ),
    );
  }

  @override
  State<AudioBotBridgeSheet> createState() => _AudioBotBridgeSheetState();
}

class _AudioBotBridgeSheetState extends State<AudioBotBridgeSheet> {
  static const double _outerRadius = 7.0;
  static const double _innerRadius = 5.0;
  static const List<ui.FontFeature> _tabularNums = [
    ui.FontFeature.tabularFigures(),
  ];

  final _service = AudioStickerBotService();
  late final TextEditingController _urlController;
  late final TextEditingController _userPhoneController;
  late final TextEditingController _botPhoneController;
  late final TextEditingController _apiKeyController;

  bool _isChecking = false;
  bool _isSending = false;
  AudioBotBridgeResult? _statusResult;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: _service.bridgeUrl);
    _userPhoneController =
        TextEditingController(text: _service.userWhatsAppNumber);
    _botPhoneController =
        TextEditingController(text: _service.botWhatsAppNumber);
    _apiKeyController = TextEditingController(text: _service.apiKey);
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    await _service.loadConfig();
    if (!mounted) return;
    setState(() {
      if (_urlController.text.isEmpty) {
        _urlController.text = _service.bridgeUrl;
      }
      if (_userPhoneController.text.isEmpty) {
        _userPhoneController.text = _service.userWhatsAppNumber;
      }
      if (_botPhoneController.text.isEmpty) {
        _botPhoneController.text = _service.botWhatsAppNumber;
      }
      if (_apiKeyController.text.isEmpty) {
        _apiKeyController.text = _service.apiKey;
      }
    });
  }

  @override
  void dispose() {
    _urlController.dispose();
    _userPhoneController.dispose();
    _botPhoneController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  Color _hairline(StickoColors c, bool isDark) {
    return c.outlineVariant.withAlpha(isDark ? 95 : 85);
  }

  Future<void> _persistInputs() async {
    await _service.saveConfig(
      bridgeUrl: _urlController.text,
      userWhatsAppNumber: _userPhoneController.text,
      botWhatsAppNumber: _botPhoneController.text,
      apiKey: _apiKeyController.text,
    );
  }

  Future<void> _checkConnection() async {
    setState(() => _isChecking = true);
    await _persistInputs();
    final res = await _service.checkBridgeStatus(
      bridgeUrlOverride: _urlController.text,
    );
    if (!mounted) return;
    setState(() {
      _isChecking = false;
      _statusResult = res;
      if (res.botNumber != null &&
          res.botNumber!.isNotEmpty &&
          _botPhoneController.text.trim().isEmpty) {
        _botPhoneController.text = res.botNumber!;
      }
    });
  }

  Future<void> _saveOrSend() async {
    final rawUrl = _urlController.text.trim();
    if (rawUrl.isNotEmpty) {
      if (AudioStickerBotService.isWildcardBindHost(rawUrl) ||
          AudioStickerBotService.normalizeBridgeBaseUrl(rawUrl) == null) {
        AppNotification.show(
          context,
          message:
              'URL Server manual tidak valid (jangan gunakan 0.0.0.0, atau kosongkan untuk Server Otomatis Sticko).',
          isSuccess: false,
        );
        return;
      }
    }

    final normalizedPhone =
        AudioStickerBotService.normalizePhoneNumber(_userPhoneController.text);
    if (normalizedPhone == null) {
      AppNotification.show(
        context,
        message: 'Masukkan nomor WhatsApp Anda yang valid (contoh: 08123456789).',
        isSuccess: false,
      );
      return;
    }

    await _persistInputs();

    final items = widget.itemsToSend;
    if (items == null || items.isEmpty) {
      if (!mounted) return;
      Navigator.of(context).pop(true);
      AppNotification.show(
        context,
        message: 'Pengaturan nomor penerima Stiker Audio berhasil disimpan!',
        isSuccess: true,
      );
      return;
    }

    setState(() => _isSending = true);
    final result = await _service.sendItemsViaBridge(items: items);
    if (!mounted) return;
    setState(() => _isSending = false);

    if (result.success) {
      Navigator.of(context).pop(true);
      AppNotification.show(
        context,
        message: result.message,
        isSuccess: true,
      );
    } else {
      AppNotification.show(
        context,
        message: result.message,
        isSuccess: false,
      );
    }
  }

  Future<void> _openChatHandshake() async {
    await _persistInputs();
    final opened = await _service.openBotWhatsAppChat(
      botPhoneOverride: _botPhoneController.text,
    );
    if (!opened && mounted) {
      AppNotification.show(
        context,
        message:
            'Ketuk Cek Bot terlebih dahulu atau isi Nomor WA Bot untuk menyapa bot.',
        isSuccess: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final line = _hairline(c, isDark);
    final hasItems =
        widget.itemsToSend != null && widget.itemsToSend!.isNotEmpty;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(top: BorderSide(color: line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Handle + Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: c.outlineVariant
                                .withAlpha(isDark ? 120 : 140),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLow,
                              borderRadius:
                                  BorderRadius.circular(_innerRadius),
                              border: Border.all(color: line),
                            ),
                            alignment: Alignment.center,
                            child: WhatsAppLogo(
                              variant: WhatsAppLogoVariant.bot,
                              size: 21,
                              color: c.onSurface,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.title,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.25,
                                    color: c.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Masukkan nomor WA Anda agar chatbot resmi Sticko dapat mengirimkan stiker audio secara otomatis.',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: c.onSurfaceVariant,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                Divider(height: 1, thickness: 1, color: line),

                // Form Body
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. Primary Field: Target WhatsApp Number
                      _buildFieldLabel(
                        c,
                        label: 'NOMOR WHATSAPP PENERIMA',
                        hint: 'Wajib',
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('bot_target_phone_field'),
                        controller: _userPhoneController,
                        keyboardType: TextInputType.phone,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: c.onSurface,
                          fontFeatures: _tabularNums,
                        ),
                        decoration: _inputDecoration(
                          c: c,
                          line: line,
                          hint: 'Contoh: 081234567890',
                          icon: Icons.phone_android_rounded,
                        ),
                      ),

                      const SizedBox(height: 14),

                      // 2. Optional Server URL + Check Bot button
                      _buildFieldLabel(
                        c,
                        label: 'SERVER BOT',
                        hint: 'Kosongkan = Otomatis',
                      ),
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('bot_bridge_url_field'),
                              controller: _urlController,
                              keyboardType: TextInputType.url,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: c.onSurface,
                              ),
                              decoration: _inputDecoration(
                                c: c,
                                line: line,
                                hint: 'Otomatis (Server Sticko)',
                                icon: Icons.dns_outlined,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 44,
                            child: OutlinedButton(
                              key: const Key('bot_check_status_button'),
                              onPressed: (_isChecking || _isSending)
                                  ? null
                                  : _checkConnection,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: c.onSurface,
                                backgroundColor: c.surfaceContainerLowest,
                                side: BorderSide(color: line),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius:
                                      BorderRadius.circular(_outerRadius),
                                ),
                              ),
                              child: _isChecking
                                  ? SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: c.onSurface,
                                      ),
                                    )
                                  : Text(
                                      'Cek Bot',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12.5,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),

                      if (_statusResult != null) ...[
                        const SizedBox(height: 10),
                        _buildStatusBanner(c, isDark),
                      ],
                    ],
                  ),
                ),

                Divider(height: 1, thickness: 1, color: line),

                // Footer Actions
                Container(
                  color: c.surfaceContainerLow.withAlpha(isDark ? 90 : 140),
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 44,
                        child: FilledButton.icon(
                          key: const Key('bot_submit_send_button'),
                          onPressed: _isSending ? null : _saveOrSend,
                          style: FilledButton.styleFrom(
                            backgroundColor: c.primary,
                            foregroundColor: c.onPrimary,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(_outerRadius),
                            ),
                          ),
                          icon: _isSending
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.onPrimary,
                                  ),
                                )
                              : Icon(
                                  hasItems
                                      ? Icons.send_rounded
                                      : Icons.check_rounded,
                                  size: 17,
                                ),
                          label: Text(
                            _isSending
                                ? 'Memproses & Mengirim via Bot WA...'
                                : (hasItems
                                    ? 'Kirim ${widget.itemsToSend!.length} Stiker Bersuara ke WA Saya'
                                    : 'Simpan Pengaturan Nomor WA'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              fontFeatures: _tabularNums,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 40,
                        child: OutlinedButton.icon(
                          onPressed: _isSending ? null : _openChatHandshake,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: c.onSurface,
                            backgroundColor: c.surfaceContainerLowest,
                            side: BorderSide(color: line),
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(_outerRadius),
                            ),
                          ),
                          icon: Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 15,
                            color: c.onSurfaceVariant,
                          ),
                          label: Text(
                            'Baru pertama kali? Sapa bot di WA (!ping)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                              color: c.onSurfaceVariant,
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
        ),
      ),
    );
  }

  Widget _buildFieldLabel(
    StickoColors c, {
    required String label,
    required String hint,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
              color: c.onSurfaceVariant,
            ),
          ),
        ),
        Text(
          hint,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: c.outline,
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBanner(StickoColors c, bool isDark) {
    final res = _statusResult!;
    final isConnected = res.success && res.waConnected;

    final bgColor = isConnected
        ? c.success.withAlpha(isDark ? 30 : 20)
        : c.tertiaryFixed;
    final borderColor = isConnected
        ? c.success.withAlpha(isDark ? 70 : 55)
        : c.onTertiaryFixed.withAlpha(40);
    final iconColor = isConnected ? c.success : c.onTertiaryFixed;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(_outerRadius),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              isConnected
                  ? Icons.check_circle_rounded
                  : Icons.info_outline_rounded,
              size: 16,
              color: iconColor,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              res.message,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: isConnected ? c.onSurface : c.onTertiaryFixed,
                height: 1.4,
                fontFeatures: _tabularNums,
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration({
    required StickoColors c,
    required Color line,
    required String hint,
    required IconData icon,
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(_outerRadius),
      borderSide: BorderSide(color: line),
    );
    return InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: GoogleFonts.plusJakartaSans(
        fontSize: 12.5,
        color: c.outline,
      ),
      prefixIcon: Icon(icon, size: 17, color: c.onSurfaceVariant),
      prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 44),
      filled: true,
      fillColor: c.surfaceContainerLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(_outerRadius),
        borderSide: BorderSide(color: c.primary, width: 1.3),
      ),
    );
  }
}
