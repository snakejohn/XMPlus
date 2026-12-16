import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:pub_semver/pub_semver.dart';

import '../storage/app_storage.dart';
import 'app_log.dart';
import 'update_service.dart';

class Announcement {
  const Announcement._(
    this.id,
    this.title,
    this.markdown,
    this.minReadSeconds,
    this.once,
  );

  final String id, title, markdown;
  final int minReadSeconds;
  final bool once;

  static List<Announcement> pending(
    Object? feed,
    String? version,
    Set<String> read,
  ) {
    AppLog.instance.trace(
      'lib/services/announcement_service.dart::Announcement.pending',
    );
    if (feed is! List || feed.isEmpty) return const [];
    final current = _version(version);
    final seen = <String>{};
    final result = <Announcement>[];
    for (final item in feed) {
      if (item is! Map) continue;
      final id = item['id'];
      final mode = item['mode'];
      final title = item['title'] ?? '公告';
      final markdown = item['markdown'];
      final seconds = item['minReadSeconds'] ?? 0;
      if (id is! String ||
          id.trim().isEmpty ||
          (mode != 'once' && mode != 'always') ||
          title is! String ||
          title.trim().isEmpty ||
          markdown is! String ||
          markdown.trim().isEmpty ||
          seconds is! int ||
          seconds < 0 ||
          !_matches(current, item['minVersion'], item['maxVersion']) ||
          !seen.add(id) ||
          mode == 'once' && read.contains(id))
        continue;
      result.add(Announcement._(id, title, markdown, seconds, mode == 'once'));
    }
    return result;
  }

  static Version? _version(Object? text) {
    AppLog.instance.trace(
      'lib/services/announcement_service.dart::Announcement._version',
    );
    if (text is! String) return null;
    try {
      return UpdateRelease.precedence(UpdateRelease.parseVersion(text));
    } on FormatException {
      return null;
    }
  }

  static bool _matches(Version? current, Object? min, Object? max) {
    AppLog.instance.trace(
      'lib/services/announcement_service.dart::Announcement._matches',
    );
    // Invalid bounds must not silently broaden the audience.
    if (min == null && max == null) return true;
    if (current == null) return false;
    if (min != null) {
      final lower = _version(min);
      if (lower == null || current < lower) return false;
    }
    if (max == null) return true;
    final upper = _version(max);
    return upper != null && current <= upper;
  }
}

class AnnouncementService {
  AnnouncementService(this.storage) {
    AppLog.instance.trace(
      'lib/services/announcement_service.dart::AnnouncementService.new',
    );
  }

  final AppStorage storage;
  static const _url = 'https://xmplus.vivian-ancestor.cv/announcements.json';
  static const _readKey = 'readAnnouncementIds';
  final _http = Dio(
    BaseOptions(
      followRedirects: false,
      responseType: ResponseType.plain,
      headers: const {
        'Accept': 'application/json',
        'Cache-Control': 'no-cache',
      },
    ),
  );

  Future<List<Announcement>> fetch(Future<String?> installedVersion) {
    AppLog.instance.trace(
      'lib/services/announcement_service.dart::AnnouncementService.fetch',
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        'lib/services/announcement_service.dart::AnnouncementService.fetch.closure#1',
      );
      final cancel = CancelToken();
      final timeout = Timer(const Duration(seconds: 6), cancel.cancel);
      try {
        final response = await _http.get<String>(_url, cancelToken: cancel);
        final feed = jsonDecode(response.data ?? '');
        if (feed is! List) throw const FormatException();
        if (feed.isEmpty) return const <Announcement>[];
        final version = await installedVersion;
        final read = (storage.state['settings'] as Map)[_readKey];
        return Announcement.pending(feed, version, {
          if (read is List) ...read.whereType<String>(),
        });
      } on Exception catch (error) {
        AppLog.instance.write(
          AppLogLevel.warning,
          'announcements',
          '公告获取失败 (${error.runtimeType})',
        );
        return const <Announcement>[];
      } finally {
        timeout.cancel();
      }
    }, localOnly: true);
  }

  Future<void> acknowledge(Announcement announcement) {
    AppLog.instance.trace(
      'lib/services/announcement_service.dart::AnnouncementService.acknowledge',
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        'lib/services/announcement_service.dart::AnnouncementService.acknowledge.closure#1',
      );
      if (!announcement.once) return;
      try {
        await storage.transaction((state) {
          AppLog.instance.trace(
            'lib/services/announcement_service.dart::AnnouncementService.acknowledge.closure#1.closure#1',
          );
          final settings = state['settings'] as Map;
          final read = settings[_readKey];
          settings[_readKey] = <String>[
            if (read is List) ...read.whereType<String>(),
            announcement.id,
          ];
        });
      } on StorageException catch (error) {
        AppLog.instance.write(
          AppLogLevel.warning,
          'announcements',
          '公告已读状态保存失败 (${error.code})',
        );
      }
    }, localOnly: true);
  }

  void dispose() {
    AppLog.instance.trace(
      'lib/services/announcement_service.dart::AnnouncementService.dispose',
    );
    _http.close(force: true);
  }
}
