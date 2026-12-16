import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_log.dart';
import '../../services/error_reporting.dart';

class AnnouncementDialog extends StatefulWidget {
  const AnnouncementDialog({
    super.key,
    required this.title,
    required this.markdown,
    required this.minReadSeconds,
    required this.index,
    required this.total,
  });

  final String title;
  final String markdown;
  final int minReadSeconds;
  final int index;
  final int total;

  @override
  State<AnnouncementDialog> createState() {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::AnnouncementDialog.createState',
    );
    return _AnnouncementDialogState();
  }
}

class _AnnouncementDialogState extends State<AnnouncementDialog>
    with WidgetsBindingObserver {
  late final _remaining = ValueNotifier(widget.minReadSeconds);
  late ModalRoute<dynamic> _route;
  final _partialSecond = Stopwatch();
  Timer? _timer;
  bool _closing = false;
  bool _linkFailed = false;
  Dio? _images;
  late final _downloads = <Uri, Future<Response<Uint8List>>>{};

  @override
  void initState() {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState.initState',
    );
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState.didChangeDependencies',
    );
    super.didChangeDependencies();
    _route = ModalRoute.of(context)!;
    _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState.didChangeAppLifecycleState',
    );
    _syncTimer();
  }

  void _syncTimer() {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState._syncTimer',
    );
    if (!_route.isCurrent ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      _timer?.cancel();
      _timer = null;
      _partialSecond.stop();
      return;
    }
    if (_timer != null || _remaining.value <= 0) return;
    // Preserve the foreground fraction across interruptions, rounding up to ms.
    _partialSecond.start();
    _timer = Timer(
      Duration(milliseconds: 1000 - _partialSecond.elapsedMilliseconds),
      _tick,
    );
  }

  void _tick() {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState._tick',
    );
    _timer = null;
    _partialSecond
      ..stop()
      ..reset();
    if (_route.isCurrent &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _remaining.value--;
    }
    _syncTimer();
  }

  void _confirm() {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState._confirm',
    );
    if (_closing || !_route.isCurrent || _remaining.value > 0) return;
    _closing = true;
    Navigator.pop(context, true);
  }

  Future<void> _openLink(String text, String? href, String title) async {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState._openLink',
    );
    final uri = Uri.tryParse(href ?? '');
    var opened = false;
    if (uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty) {
      try {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } on Exception {
        // The platform may have no browser available.
      }
    }
    if (!mounted || _linkFailed == !opened) return;
    setState(() {
      AppLog.instance.trace(
        'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState._openLink.closure#1',
      );
      _linkFailed = !opened;
    });
  }

  Widget _image(Uri uri, String? title, String? alt) {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState._image',
    );
    final label = alt?.isNotEmpty == true ? alt : title;
    final fallback = label == null ? const SizedBox.shrink() : Text(label);
    if (uri.scheme != 'https' || uri.host.isEmpty) return fallback;
    // The default Markdown loader reads files, and NetworkImage follows HTTP redirects.
    final client = _images ??= Dio(
      BaseOptions(
        responseType: ResponseType.bytes,
        followRedirects: false,
        receiveDataWhenStatusError: false,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    return FutureBuilder(
      future: _downloads[uri] ??= client.getUri<Uint8List>(uri),
      builder: (context, snapshot) {
        AppLog.instance.trace(
          'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState._image.closure#1',
        );
        final bytes = snapshot.data?.data;
        if (bytes == null || bytes.isEmpty) return fallback;
        return Image.memory(
          bytes,
          semanticLabel: label,
          errorBuilder: (context, error, stack) {
            AppLog.instance.trace(
              'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState._image.closure#1.closure#1',
            );
            return fallback;
          },
        );
      },
    );
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState.dispose',
    );
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _remaining.dispose();
    _images?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState.build',
    );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final action = widget.index < widget.total ? '下一条' : '知道了';
    return PopScope<bool>(
      canPop: false,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(16),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.total > 1) ...[
              Text(
                '公告 ${widget.index} / ${widget.total}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
            ],
            Text(widget.title),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: MarkdownBody(
            data: widget.markdown,
            forceStrutHeight: false,
            styleSheet: MarkdownStyleSheet(
              p: theme.textTheme.bodyLarge?.copyWith(height: 1.55),
              a: TextStyle(
                color: colors.primary,
                decoration: TextDecoration.underline,
              ),
            ),
            onTapLink: _openLink,
            imageBuilder: _image,
          ),
        ),
        actions: [
          if (_linkFailed)
            Text('无法打开链接', style: TextStyle(color: colors.error)),
          ValueListenableBuilder<int>(
            valueListenable: _remaining,
            builder: (context, seconds, child) {
              AppLog.instance.trace(
                'lib/common/widgets/announcement_dialog.dart::_AnnouncementDialogState.build.closure#1',
              );
              return LocalOnlyInteraction(
                child: FilledButton(
                  onPressed: seconds > 0 ? null : _confirm,
                  child: Text(seconds > 0 ? '$action（$seconds 秒）' : action),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
