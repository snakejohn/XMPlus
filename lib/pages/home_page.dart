import 'dart:async';

import 'package:flutter/material.dart';

import '../common/widgets/app_icon.dart';
import '../common/widgets/app_scrollbar.dart';
import '../api/xmly_experience.dart';
import '../api/xmly_client.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_header.dart';
import '../common/widgets/app_tab_button.dart';
import '../common/widgets/content_cross_fade.dart';
import '../common/widgets/logged_network_image.dart';
import '../models/download_task.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/playback_policy.dart';
import 'catalogue_page.dart';
import 'discovery_browse_page.dart';
import 'home_album_section.dart';
import 'home_browse_page.dart';
import 'home_ranking_section.dart';
import 'player_panel.dart' show playbackTime;

void _recordHomeError(
  String operation,
  Object error,
  StackTrace stack, {
  bool recoverable = false,
}) {
  AppLog.instance.trace("lib/pages/home_page.dart::_recordHomeError");

  final log = AppLog.instance;
  if (log.errorWasRecorded(error)) return;
  final expected =
      error is XmlyException &&
      const {
        'client_closed',
        'request_cancelled',
        'cancelled',
        'download_stopped',
        'stopped',
        'closed',
        'login_required',
        'login_expired',
        'auth_required',
        'account_changed',
        'account_mismatch',
        'missing_account',
        'confirmation_required',
        'confirmation_changed',
        'insufficient_quota',
        'usage_uncertain',
        'rate_limited',
        'queue_full',
        'catalogue_limit',
      }.contains(error.code);
  log.write(
    recoverable || expected ? AppLogLevel.warning : AppLogLevel.error,
    'home_page',
    operation,
    error: error,
    stackTrace: stack,
    promptUser: !recoverable && !expected,
  );
}

class HomePage extends StatefulWidget {
  const HomePage({
    required this.runtime,
    required this.onDownload,
    required this.onPlayAlbum,
    super.key,
  });
  final AppRuntime runtime;
  final TrackDownload onDownload;
  final AlbumPlayback onPlayAlbum;

  @override
  State<HomePage> createState() {
    AppLog.instance.trace("lib/pages/home_page.dart::HomePage.createState");
    return _HomePageState();
  }
}

class _HomePageState extends State<HomePage> {
  Duration get _motionDuration {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._motionDuration.get",
    );
    return MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
  }

  Timer? _loadingDelay;
  bool _showLoading = false;
  List<HomeChannel> _channels = const [];
  List<HomeTab> _tabs = const [];
  int? _tabsPageId;
  int? _tabId;
  HomeContent? _content;
  int? _pageId;
  int _generation = 0;
  bool _busy = true;
  String? _error;
  late String _identity;
  int _section = 0;
  final Set<int> _visitedSections = {0};

  @override
  void initState() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState.initState");

    super.initState();
    _identity = widget.runtime.client.cacheIdentity;
    widget.runtime.addListener(_accountChanged);
    _loadChannels(reset: true);
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState.didUpdateWidget",
    );

    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) {
      oldWidget.runtime.removeListener(_accountChanged);
      widget.runtime.addListener(_accountChanged);
      _identity = widget.runtime.client.cacheIdentity;
      _loadChannels(reset: true);
    }
  }

  void _accountChanged() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._accountChanged",
    );

    final identity = widget.runtime.client.cacheIdentity;
    if (identity == _identity) return;
    _identity = identity;
    _loadChannels(reset: true);
  }

  bool _current(int generation, String identity) {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState._current");
    return mounted &&
        generation == _generation &&
        identity == widget.runtime.client.cacheIdentity;
  }

  void _startLoading(int generation, String identity) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._startLoading",
    );

    _loadingDelay?.cancel();
    _showLoading = false;
    _loadingDelay = Timer(const Duration(milliseconds: 240), () {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._startLoading.closure#1",
      );

      if (_current(generation, identity) && _busy) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._startLoading.closure#1.closure#1",
          );
          _showLoading = true;
        });
      }
    });
  }

  void _stopLoading() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._stopLoading",
    );

    _loadingDelay?.cancel();
    _showLoading = false;
    _busy = false;
  }

  Future<void> _loadChannels({bool reset = false}) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._loadChannels",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._loadChannels.closure#1",
      );

      final generation = ++_generation;
      final client = widget.runtime.client;
      final identity = client.cacheIdentity;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/home_page.dart::_HomePageState._loadChannels.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
        if (reset) {
          _content = null;
          _channels = const [];
          _tabs = const [];
          _tabsPageId = null;
          _pageId = null;
          _tabId = null;
        }
      });
      _startLoading(generation, identity);
      try {
        final api = XmlyExperience(client);
        final channels = await api.channels();
        if (!_current(generation, identity)) return;
        if (channels.isEmpty)
          throw const XmlyException('empty_channels', '暂时没有可用频道');
        final selected =
            channels.any((channel) {
              AppLog.instance.trace(
                "lib/pages/home_page.dart::_HomePageState._loadChannels.closure#1.closure#2",
              );
              return channel.pageId == _pageId;
            })
            ? _pageId!
            : channels.first.pageId;
        final selectedTab = selected == _pageId ? _tabId : null;
        setState(() {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._loadChannels.closure#1.closure#3",
          );

          _channels = channels;
          _pageId = selected;
          _tabId = selectedTab;
        });
        await _fetchHome(
          api,
          selected,
          generation,
          identity,
          tabId: selectedTab,
        );
      } catch (error, stack) {
        _recordHomeError('Home channels load failed', error, stack);
        if (_current(generation, identity)) _loadFailed(error);
      }
    });
  }

  Future<void> _loadHome(int pageId, {int? tabId}) {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState._loadHome");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._loadHome.closure#1",
      );

      final generation = ++_generation;
      final client = widget.runtime.client;
      final identity = client.cacheIdentity;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/home_page.dart::_HomePageState._loadHome.closure#1.closure#1",
        );

        if (_pageId != pageId || _tabId != tabId) _content = null;
        _pageId = pageId;
        _tabId = tabId;
        _busy = true;
        _error = null;
      });
      _startLoading(generation, identity);
      try {
        await _fetchHome(
          XmlyExperience(client),
          pageId,
          generation,
          identity,
          tabId: tabId,
        );
      } catch (error, stack) {
        _recordHomeError('Home content load failed', error, stack);
        if (_current(generation, identity)) _loadFailed(error);
      }
    });
  }

  void _loadFailed(Object error) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._loadFailed",
    );
    setState(() {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._loadFailed.closure#1",
      );

      _error = _safeError(error);
      _stopLoading();
      if (_tabsPageId != _pageId) {
        _tabs = const [];
        _tabsPageId = null;
      }
    });
  }

  Future<void> _fetchHome(
    XmlyExperience api,
    int pageId,
    int generation,
    String identity, {
    int? tabId,
  }) async {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._fetchHome",
    );

    var content = await api.home(pageId, tabId: tabId);
    if (!_current(generation, identity)) return;
    var tabs = content.tabs;
    var selectedTab = tabId;
    if (tabs.isNotEmpty && selectedTab == null) {
      selectedTab = tabs.first.tabId;
      content = await api.home(pageId, tabId: selectedTab);
      if (!_current(generation, identity)) return;
    }
    if (content.tabs.isNotEmpty) {
      tabs = content.tabs;
    } else if (tabs.isEmpty && tabId != null && _tabsPageId == pageId) {
      tabs = _tabs;
    }
    final covers = content.sections
        .expand((section) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#1",
          );
          return section.albums;
        })
        .map((album) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#2",
          );
          return album.coverUrl;
        })
        .whereType<Uri>()
        .take(12);
    await Future.wait([
      for (final uri in covers)
        precacheImage(
          LoggedNetworkImage(uri.toString()),
          context,
          onError: (_, _) {
            AppLog.instance.trace(
              "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#3",
            );
          },
        ),
    ]).timeout(
      const Duration(milliseconds: 180),
      onTimeout: () {
        AppLog.instance.trace(
          "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#4",
        );
        return [];
      },
    );
    if (!_current(generation, identity)) return;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._fetchHome.closure#5",
      );

      // Keep the controls and their content in the same loaded snapshot.
      _tabs = tabs;
      _tabsPageId = pageId;
      _tabId = selectedTab;
      _content = content;
      _stopLoading();
    });
  }

  void _search() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState._search");
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._search.closure#1",
          );
          return Scaffold(
            appBar: AppHeader(title: const Text('搜索')),
            body: DiscoveryPage(
              runtime: widget.runtime,
              onDownload: widget.onDownload,
              onPlayAlbum: widget.onPlayAlbum,
            ),
          );
        },
      ),
    );
  }

  void _openBrowse([int? categoryId]) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._openBrowse",
    );

    final current = _channels.where((channel) {
      AppLog.instance.trace(
        "lib/pages/home_page.dart::_HomePageState._openBrowse.closure#1",
      );
      return channel.pageId == _pageId;
    }).firstOrNull;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._openBrowse.closure#2",
          );
          return HomeBrowsePage(
            runtime: widget.runtime,
            categoryId: categoryId ?? current?.categoryId ?? 0,
            onOpenAlbum: _openAlbum,
            onSearch: _search,
          );
        },
      ),
    );
  }

  void _openAlbum(Album album) {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._openAlbum",
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomePageState._openAlbum.closure#1",
          );
          return AlbumPageView(
            runtime: widget.runtime,
            albumId: album.id,
            onDownload: widget.onDownload,
            onPlayAlbum: widget.onPlayAlbum,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState.dispose");

    _generation++;
    widget.runtime.removeListener(_accountChanged);
    _loadingDelay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomePageState.build");

    final tabsCurrent = _tabsPageId == _pageId;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: _discoveryHeader(),
        ),
        _HomeContinueListening(runtime: widget.runtime),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: AppTabStrip(
            children: [
              for (final (index, label) in const ['推荐', '分类', '排行'].indexed)
                AppTabButton(
                  label: label,
                  selected: _section == index,
                  onPressed: () {
                    AppLog.instance.trace(
                      'lib/pages/home_page.dart::_HomePageState.build.closure#1',
                    );
                    setState(() {
                      AppLog.instance.trace(
                        'lib/pages/home_page.dart::_HomePageState.build.closure#1.closure#1',
                      );
                      _section = index;
                      _visitedSections.add(index);
                    });
                  },
                ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (final index in _visitedSections)
                Offstage(
                  key: ValueKey(index),
                  offstage: _section != index,
                  child: TickerMode(
                    enabled: _section == index,
                    child: switch (index) {
                      1 => DiscoveryCategoriesView(
                        runtime: widget.runtime,
                        onDownload: widget.onDownload,
                        onPlayAlbum: widget.onPlayAlbum,
                      ),
                      2 => DiscoveryRankingView(
                        runtime: widget.runtime,
                        onDownload: widget.onDownload,
                        onPlayAlbum: widget.onPlayAlbum,
                      ),
                      _ => _recommendations(tabsCurrent),
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _recommendations(bool tabsCurrent) {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomePageState._recommendations',
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/home_page.dart::_HomePageState._recommendations.closure#1",
        );

        final horizontal = constraints.maxWidth < 360
            ? 12.0
            : (constraints.maxWidth * .02).clamp(12.0, 24.0);
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * .55,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_channels.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 16, bottom: 4),
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context)
                                .copyWith(scrollbars: false),
                            child: SingleChildScrollView(
                              key: const ValueKey('homeCategoryTabs'),
                              primary: false,
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final channel in _channels)
                                    AppTabButton(
                                      key: ValueKey(channel.pageId),
                                      label: channel.title,
                                      selected: channel.pageId == _pageId,
                                      onPressed: () {
                                        AppLog.instance.trace(
                                          "lib/pages/home_page.dart::_HomePageState._recommendations.closure#1.closure#1",
                                        );
                                        if (channel.pageId != _pageId) {
                                          _loadHome(channel.pageId);
                                        }
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      AnimatedSize(
                        duration: _motionDuration,
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topLeft,
                        child: _tabs.isEmpty
                            ? const SizedBox(width: double.infinity, height: 0)
                            : IgnorePointer(
                                ignoring: !tabsCurrent,
                                child: ExcludeFocus(
                                  excluding: !tabsCurrent,
                                  child: ExcludeSemantics(
                                    excluding: !tabsCurrent,
                                    child: Padding(
                                      key: ValueKey(_tabsPageId),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      child: ScrollConfiguration(
                                        behavior: ScrollConfiguration.of(
                                          context,
                                        ).copyWith(scrollbars: false),
                                        child: SingleChildScrollView(
                                          key: const ValueKey(
                                            'homeSubcategoryTabs',
                                          ),
                                          primary: false,
                                          scrollDirection: Axis.horizontal,
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              for (final tab in _tabs)
                                                AppTabButton(
                                                  key: ValueKey(tab.tabId),
                                                  label: tab.title,
                                                  selected: tab.tabId == _tabId,
                                                  onPressed: () {
                                                    AppLog.instance.trace(
                                                      "lib/pages/home_page.dart::_HomePageState._recommendations.closure#1.closure#2",
                                                    );
                                                    if (tabsCurrent &&
                                                        tab.tabId != _tabId) {
                                                      _loadHome(
                                                        _pageId!,
                                                        tabId: tab.tabId,
                                                      );
                                                    }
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
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontal),
              child: SizedBox(
                height: 2,
                child: AnimatedOpacity(
                  opacity: _showLoading ? 1 : 0,
                  duration: _motionDuration,
                  child: TickerMode(
                    enabled: _showLoading,
                    child: const LinearProgressIndicator(
                      semanticsLabel: '正在加载频道',
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ContentCrossFade(
                key: ValueKey(_identity),
                child: _HomeFeed(
                  key: ObjectKey(_content ?? _error ?? 'initial-home'),
                  content: _content,
                  client: widget.runtime.client,
                  categoryId:
                      _channels
                          .where((channel) {
                            AppLog.instance.trace(
                              "lib/pages/home_page.dart::_HomePageState._recommendations.closure#1.closure#3",
                            );

                            return channel.pageId == _pageId;
                          })
                          .firstOrNull
                          ?.categoryId ??
                      0,
                  busy: _busy,
                  error: _error,
                  horizontal: horizontal,
                  onRefresh: _loadChannels,
                  onOpenAlbum: _busy ? null : _openAlbum,
                  onBrowse: (section) {
                    AppLog.instance.trace(
                      "lib/pages/home_page.dart::_HomePageState._recommendations.closure#1.closure#4",
                    );

                    return _openBrowse(section.moreCategoryId);
                  },
                  onRetry: _busy
                      ? null
                      : _pageId == null || _channels.isEmpty
                      ? _loadChannels
                      : () {
                          AppLog.instance.trace(
                            "lib/pages/home_page.dart::_HomePageState._recommendations.closure#1.closure#5",
                          );
                          _loadHome(_pageId!, tabId: _tabId);
                        },
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _discoveryHeader() {
    AppLog.instance.trace(
      "lib/pages/home_page.dart::_HomePageState._discoveryHeader",
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/home_page.dart::_HomePageState._discoveryHeader.closure#1",
        );

        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final title = Text(
          '发现好声音',
          style: theme.textTheme.headlineLarge?.copyWith(
            fontSize: 30,
            fontWeight: FontWeight.w600,
            letterSpacing: .5,
          ),
        );
        final search = Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _search,
                style: FilledButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  backgroundColor: colors.surfaceContainerHigh,
                  foregroundColor: colors.onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                ),
                icon: const AppIcon(Icons.search, size: 20),
                label: const AdaptiveText('搜索专辑、声音、主播'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              key: const ValueKey('homeBrowseAlbums'),
              tooltip: '全部专辑',
              onPressed: () {
                AppLog.instance.trace(
                  "lib/pages/home_page.dart::_HomePageState._discoveryHeader.closure#1.closure#1",
                );
                return _openBrowse();
              },
              icon: const AppIcon(Icons.grid_view_rounded),
            ),
            if (_section == 0)
              IconButton(
                tooltip: '刷新推荐',
                onPressed: _busy ? null : _loadChannels,
                icon: const AppIcon(Icons.refresh_rounded),
              ),
          ],
        );
        if (constraints.maxWidth <
            720 * MediaQuery.textScalerOf(context).scale(14) / 14) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [title, const SizedBox(height: 16), search],
          );
        }
        return Row(
          children: [
            Expanded(child: title),
            const SizedBox(width: 32),
            SizedBox(
              width: (constraints.maxWidth * .45).clamp(320.0, 560.0),
              child: search,
            ),
          ],
        );
      },
    );
  }
}

typedef _HomeResumeRecord = ({
  Track track,
  String identity,
  double position,
  int updatedAt,
});

class _HomeContinueListening extends StatefulWidget {
  const _HomeContinueListening({required this.runtime});

  final AppRuntime runtime;

  @override
  State<_HomeContinueListening> createState() {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomeContinueListening.createState',
    );
    return _HomeContinueListeningState();
  }
}

class _HomeContinueListeningState extends State<_HomeContinueListening> {
  Object? _library, _settings, _downloads;
  String? _accounts;
  int _generation = -1;
  _HomeResumeRecord? _record;
  bool _busy = false;

  @override
  void initState() {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomeContinueListeningState.initState',
    );
    super.initState();
    widget.runtime.albumCache.addListener(_cacheChanged);
  }

  @override
  void didUpdateWidget(covariant _HomeContinueListening oldWidget) {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomeContinueListeningState.didUpdateWidget',
    );
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) {
      oldWidget.runtime.albumCache.removeListener(_cacheChanged);
      widget.runtime.albumCache.addListener(_cacheChanged);
      _library = null;
    }
  }

  void _cacheChanged() {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomeContinueListeningState._cacheChanged',
    );
    setState(() {
      AppLog.instance.trace(
        'lib/pages/home_page.dart::_HomeContinueListeningState._cacheChanged.closure#1',
      );
      _library = null;
    });
  }

  _HomeResumeRecord? _latestRecord() {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomeContinueListeningState._latestRecord',
    );
    final runtime = widget.runtime;
    final state = runtime.storage.state;
    final identities = {'anonymous', ...runtime.accounts.accountIds};
    final accounts = identities.join('|');
    if (identical(_library, state['library']) &&
        identical(_settings, state['settings']) &&
        identical(_downloads, state['downloads']) &&
        _accounts == accounts &&
        _generation == runtime.player.generation) {
      return _record;
    }
    _library = state['library'];
    _settings = state['settings'];
    _downloads = state['downloads'];
    _accounts = accounts;
    _generation = runtime.player.generation;
    _record = null;
    final settings = state['settings'] as Map;
    if (PlaybackSettings.resolve(settings['playback'] as Map? ?? const {})
        .disableLocalResume) {
      return null;
    }
    Map<String, Track>? known;
    Track? restoreTrack(String id, Object? metadata) {
      AppLog.instance.trace(
        'lib/pages/home_page.dart::_HomeContinueListeningState._latestRecord.restoreTrack',
      );
      if (metadata is Map) {
        try {
          final track = Track.fromJson(Map<String, dynamic>.from(metadata));
          if (track.id == id) return track;
        } on FormatException {
          // Older or imported entries can still use catalogue metadata.
        } on ArgumentError {
          // An invalid optional track does not invalidate its saved position.
        }
      }
      known ??= {
        for (final album in runtime.albumCache.albums)
          for (final track in album.tracks) track.id: track,
        for (final task in runtime.downloads.tasks) task.track.id: task.track,
        for (final track in runtime.player.queue) track.id: track,
      };
      return known![id];
    }

    final library = state['library'] as Map;
    for (final identity in identities) {
      final owner = library[identity];
      final progress = owner is Map ? owner['playbackProgress'] : null;
      if (progress is! Map) continue;
      for (final entry in progress.entries) {
        final saved = entry.value;
        if (entry.key is! String ||
            saved is! Map ||
            saved['completed'] == true) {
          continue;
        }
        final position = saved['position'], updatedAt = saved['updatedAt'];
        if (position is! num ||
            !position.isFinite ||
            position <= 0 ||
            position > 2147483647 ||
            updatedAt is! int ||
            updatedAt < 0 ||
            (_record != null && updatedAt <= _record!.updatedAt)) {
          continue;
        }
        final track = restoreTrack(entry.key as String, saved['track']);
        if (track == null || track.duration <= 0) continue;
        final playback = PlaybackSettings.resolve(
          settings['playback'] as Map? ?? const {},
          (settings['albumOverrides'] as Map?)?[track.albumId] as Map? ??
              const {},
        );
        final skip = playback.skipIntroSeconds + playback.skipOutroSeconds;
        final end =
            track.duration -
            (skip < track.duration ? playback.skipOutroSeconds : 0);
        if (position >= end) continue;
        _record = (
          track: track,
          identity: identity,
          position: position.toDouble(),
          updatedAt: updatedAt,
        );
      }
    }
    return _record;
  }

  Future<void> _continue(_HomeResumeRecord record) async {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomeContinueListeningState._continue',
    );
    final runtime = widget.runtime;
    if (_busy ||
        runtime.restoringBackup ||
        runtime.restoreNeedsReload ||
        runtime.closing ||
        (record.identity != 'anonymous' &&
            !runtime.accounts.accountIds.contains(record.identity)))
      return;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/home_page.dart::_HomeContinueListeningState._continue.closure#1',
      );
      _busy = true;
    });
    try {
      final historyProgress = (
        position: record.position,
        updatedAt: record.updatedAt,
        fromCloud: false,
      );
      final downloaded = runtime.downloads.tasks.any((task) {
        AppLog.instance.trace(
          'lib/pages/home_page.dart::_HomeContinueListeningState._continue.closure#2',
        );
        return task.track.id == record.track.id &&
            task.state == DownloadState.completed;
      });
      if (downloaded || record.track.albumId.isEmpty) {
        await runtime.player.playTrack(
          record.track,
          accountIdentity: record.identity,
          historyProgress: historyProgress,
        );
      } else {
        await runtime.player.playAlbum(
          record.track.albumId,
          record.track.id,
          track: record.track,
          accountIdentity: record.identity,
          historyProgress: historyProgress,
        );
      }
    } catch (error, stack) {
      _recordHomeError('Continue playback failed', error, stack);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_safeError(error))));
      }
    } finally {
      if (mounted) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/home_page.dart::_HomeContinueListeningState._continue.closure#3',
          );
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomeContinueListeningState.build',
    );
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        AppLog.instance.trace(
          'lib/pages/home_page.dart::_HomeContinueListeningState.build.closure#1',
        );
        final runtime = widget.runtime;
        if (runtime.restoringBackup || runtime.restoreNeedsReload) {
          return const SizedBox.shrink();
        }
        final record = _latestRecord();
        final player = runtime.player;
        if (record == null || player.current?.id == record.track.id) {
          return const SizedBox.shrink();
        }
        return Card(
          key: const ValueKey('homeContinueListening'),
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          elevation: 0,
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                CoverImage(
                  uri: record.track.coverUrl,
                  localPath: record.track.albumId.isEmpty
                      ? null
                      : runtime.albumCache[record.track.albumId]?.coverPath,
                  size: 48,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '继续收听',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      Text(
                        record.track.title.isEmpty
                            ? record.track.id
                            : record.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        '${playbackTime(record.position)} / ${playbackTime(record.track.duration)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: record.position / record.track.duration,
                        minHeight: 2,
                        semanticsLabel: '已听进度',
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _busy || player.loading || runtime.closing
                      ? null
                      : () {
                          AppLog.instance.trace(
                            'lib/pages/home_page.dart::_HomeContinueListeningState.build.closure#1.closure#1',
                          );
                          _continue(record);
                        },
                  child: Text(_busy ? '准备中' : '继续'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/pages/home_page.dart::_HomeContinueListeningState.dispose',
    );
    widget.runtime.albumCache.removeListener(_cacheChanged);
    super.dispose();
  }
}

class _HomeFeed extends StatefulWidget {
  const _HomeFeed({
    required this.content,
    required this.client,
    required this.categoryId,
    required this.busy,
    required this.error,
    required this.horizontal,
    required this.onRefresh,
    required this.onOpenAlbum,
    required this.onBrowse,
    required this.onRetry,
    super.key,
  });

  final HomeContent? content;
  final XmlyClient client;
  final int categoryId;
  final bool busy;
  final String? error;
  final double horizontal;
  final Future<void> Function() onRefresh;
  final ValueChanged<Album>? onOpenAlbum;
  final ValueChanged<HomeSection> onBrowse;
  final VoidCallback? onRetry;

  @override
  State<_HomeFeed> createState() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomeFeed.createState");
    return _HomeFeedState();
  }
}

class _HomeFeedState extends State<_HomeFeed> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomeFeedState.dispose");

    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/home_page.dart::_HomeFeedState.build");

    final sections =
        widget.content?.sections.where((section) {
          AppLog.instance.trace(
            "lib/pages/home_page.dart::_HomeFeedState.build.closure#1",
          );

          return !section.isRanking;
        }).toList() ??
        const <HomeSection>[];
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: AppScrollbar(
        controller: _scroll,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                widget.horizontal,
                0,
                widget.horizontal,
                16,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (widget.error != null)
                    SliverToBoxAdapter(
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: widget.onRetry,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (widget.error == null &&
                      !widget.busy &&
                      widget.content == null)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: Text('这个频道暂时没有推荐专辑')),
                    ),
                  if (widget.content != null)
                    SliverIgnorePointer(
                      key: const ValueKey('home-content'),
                      ignoring: widget.busy,
                      sliver: SliverMainAxisGroup(
                        slivers: [
                          if (widget.content != null)
                            HomeRankingSection(
                              client: widget.client,
                              categoryId: widget.categoryId,
                              onOpenAlbum: widget.onOpenAlbum,
                            ),
                          for (final section in sections)
                            HomeAlbumSection(
                              section: section,
                              onOpenAlbum: widget.onOpenAlbum,
                              moreLabel: '全部专辑',
                              onMore: section.moreCategoryId == null
                                  ? null
                                  : () {
                                      AppLog.instance.trace(
                                        "lib/pages/home_page.dart::_HomeFeedState.build.closure#2",
                                      );
                                      return widget.onBrowse(section);
                                    },
                            ),
                        ],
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
}

String _safeError(Object error) {
  AppLog.instance.trace("lib/pages/home_page.dart::_safeError");
  return error is XmlyException ? error.message : '加载失败，请稍后重试';
}
