import 'package:flutter/material.dart';

import '../engine/models.dart';

enum SponsorBlockMode { off, mark, remove }

enum UpdateChannel { stable, nightly }

/// Every user preference, persisted as one JSON blob.
@immutable
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.localeCode,
    this.dynamicColor = true,
    this.seedColor = 0xFF6750A4,
    this.downloadDir,
    this.filenameTemplate = defaultFilenameTemplate,
    this.defaultMode = DownloadMode.video,
    this.defaultQuality = VideoQuality.best,
    this.defaultAudioFormat = AudioFormat.mp3,
    this.preferCompatible = true,
    this.embedMetadata = true,
    this.embedThumbnail = true,
    this.embedChapters = true,
    this.embedSubtitles = false,
    this.subtitleLangs = 'en.*',
    this.sponsorBlock = SponsorBlockMode.off,
    this.cookiesFile,
    this.cookiesFromBrowser,
    this.proxy,
    this.rateLimit,
    this.useAria2c = false,
    this.concurrency = 2,
    this.connections = 8,
    this.seedHours = 0,
    this.restrictFilenames = false,
    this.ytDlpPath,
    this.ffmpegPath,
    this.updateChannel = UpdateChannel.stable,
    this.autoPaste = true,
    this.keepInTray = false,
    this.browserBridgeEnabled = false,
    this.browserBridgePort = 47653,
    this.browserBridgeToken,
    this.scheduleEnabled = false,
    this.scheduleStart = 1380,
    this.scheduleStop = 420,
    this.automationEnabled = false,
    this.automationPort = 47654,
    this.automationToken,
    this.extraArgs = '',
    this.setupDone = false,
    this.supportAskedAt = 0,
  });

  static const defaultFilenameTemplate = '%(title).180B [%(id)s].%(ext)s';

  final ThemeMode themeMode;

  /// UI language, e.g. 'fa'. Null follows the system.
  final String? localeCode;
  final bool dynamicColor;
  final int seedColor;

  /// Null means the platform default (Downloads/Snag).
  final String? downloadDir;
  final String filenameTemplate;
  final DownloadMode defaultMode;
  final VideoQuality defaultQuality;
  final AudioFormat defaultAudioFormat;

  /// Prefer H.264/AAC in MP4 so the file plays on anything.
  final bool preferCompatible;
  final bool embedMetadata;
  final bool embedThumbnail;
  final bool embedChapters;
  final bool embedSubtitles;
  final String subtitleLangs;
  final SponsorBlockMode sponsorBlock;

  final String? cookiesFile;
  final String? cookiesFromBrowser;
  final String? proxy;
  final String? rateLimit;
  final bool useAria2c;
  final int concurrency;

  /// aria2 connections per file download (and per video, with aria2 on).
  final int connections;

  /// Hours a finished torrent keeps uploading; 0 stops right away.
  final int seedHours;
  final bool restrictFilenames;

  /// Manual binary overrides (desktop). Null = managed by Snag.
  final String? ytDlpPath;
  final String? ffmpegPath;
  final UpdateChannel updateChannel;

  final bool autoPaste;

  /// Desktop: closing the window hides it to the tray while downloads run.
  final bool keepInTray;

  /// Desktop: listen on localhost for the Send to Snag browser extension.
  final bool browserBridgeEnabled;
  final int browserBridgePort;
  final String? browserBridgeToken;

  /// Desktop: only download during this daily window (minutes after midnight).
  final bool scheduleEnabled;
  final int scheduleStart;
  final int scheduleStop;

  /// Desktop: loopback API used by the bundled CLI and MCP server.
  final bool automationEnabled;
  final int automationPort;
  final String? automationToken;

  /// Free-form yt-dlp arguments appended to every download.
  final String extraArgs;
  final bool setupDone;

  /// Library size when the donation card on Home was last closed.
  final int supportAskedAt;

  AppSettings copyWith({
    ThemeMode? themeMode,
    String? Function()? localeCode,
    bool? dynamicColor,
    int? seedColor,
    String? Function()? downloadDir,
    String? filenameTemplate,
    DownloadMode? defaultMode,
    VideoQuality? defaultQuality,
    AudioFormat? defaultAudioFormat,
    bool? preferCompatible,
    bool? embedMetadata,
    bool? embedThumbnail,
    bool? embedChapters,
    bool? embedSubtitles,
    String? subtitleLangs,
    SponsorBlockMode? sponsorBlock,
    String? Function()? cookiesFile,
    String? Function()? cookiesFromBrowser,
    String? Function()? proxy,
    String? Function()? rateLimit,
    bool? useAria2c,
    int? concurrency,
    int? connections,
    int? seedHours,
    bool? restrictFilenames,
    String? Function()? ytDlpPath,
    String? Function()? ffmpegPath,
    UpdateChannel? updateChannel,
    bool? autoPaste,
    bool? keepInTray,
    bool? browserBridgeEnabled,
    int? browserBridgePort,
    String? Function()? browserBridgeToken,
    bool? scheduleEnabled,
    int? scheduleStart,
    int? scheduleStop,
    bool? automationEnabled,
    int? automationPort,
    String? Function()? automationToken,
    String? extraArgs,
    bool? setupDone,
    int? supportAskedAt,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      localeCode: localeCode != null ? localeCode() : this.localeCode,
      dynamicColor: dynamicColor ?? this.dynamicColor,
      seedColor: seedColor ?? this.seedColor,
      downloadDir: downloadDir != null ? downloadDir() : this.downloadDir,
      filenameTemplate: filenameTemplate ?? this.filenameTemplate,
      defaultMode: defaultMode ?? this.defaultMode,
      defaultQuality: defaultQuality ?? this.defaultQuality,
      defaultAudioFormat: defaultAudioFormat ?? this.defaultAudioFormat,
      preferCompatible: preferCompatible ?? this.preferCompatible,
      embedMetadata: embedMetadata ?? this.embedMetadata,
      embedThumbnail: embedThumbnail ?? this.embedThumbnail,
      embedChapters: embedChapters ?? this.embedChapters,
      embedSubtitles: embedSubtitles ?? this.embedSubtitles,
      subtitleLangs: subtitleLangs ?? this.subtitleLangs,
      sponsorBlock: sponsorBlock ?? this.sponsorBlock,
      cookiesFile: cookiesFile != null ? cookiesFile() : this.cookiesFile,
      cookiesFromBrowser: cookiesFromBrowser != null
          ? cookiesFromBrowser()
          : this.cookiesFromBrowser,
      proxy: proxy != null ? proxy() : this.proxy,
      rateLimit: rateLimit != null ? rateLimit() : this.rateLimit,
      useAria2c: useAria2c ?? this.useAria2c,
      concurrency: concurrency ?? this.concurrency,
      connections: connections ?? this.connections,
      seedHours: seedHours ?? this.seedHours,
      restrictFilenames: restrictFilenames ?? this.restrictFilenames,
      ytDlpPath: ytDlpPath != null ? ytDlpPath() : this.ytDlpPath,
      ffmpegPath: ffmpegPath != null ? ffmpegPath() : this.ffmpegPath,
      updateChannel: updateChannel ?? this.updateChannel,
      autoPaste: autoPaste ?? this.autoPaste,
      keepInTray: keepInTray ?? this.keepInTray,
      browserBridgeEnabled: browserBridgeEnabled ?? this.browserBridgeEnabled,
      browserBridgePort: browserBridgePort ?? this.browserBridgePort,
      browserBridgeToken:
          browserBridgeToken != null ? browserBridgeToken() : this.browserBridgeToken,
      scheduleEnabled: scheduleEnabled ?? this.scheduleEnabled,
      scheduleStart: scheduleStart ?? this.scheduleStart,
      scheduleStop: scheduleStop ?? this.scheduleStop,
      automationEnabled: automationEnabled ?? this.automationEnabled,
      automationPort: automationPort ?? this.automationPort,
      automationToken:
          automationToken != null ? automationToken() : this.automationToken,
      extraArgs: extraArgs ?? this.extraArgs,
      setupDone: setupDone ?? this.setupDone,
      supportAskedAt: supportAskedAt ?? this.supportAskedAt,
    );
  }

  Map<String, Object?> toJson() => {
        'themeMode': themeMode.name,
        'localeCode': localeCode,
        'dynamicColor': dynamicColor,
        'seedColor': seedColor,
        'downloadDir': downloadDir,
        'filenameTemplate': filenameTemplate,
        'defaultMode': defaultMode.name,
        'defaultQuality': defaultQuality.name,
        'defaultAudioFormat': defaultAudioFormat.name,
        'preferCompatible': preferCompatible,
        'embedMetadata': embedMetadata,
        'embedThumbnail': embedThumbnail,
        'embedChapters': embedChapters,
        'embedSubtitles': embedSubtitles,
        'subtitleLangs': subtitleLangs,
        'sponsorBlock': sponsorBlock.name,
        'cookiesFile': cookiesFile,
        'cookiesFromBrowser': cookiesFromBrowser,
        'proxy': proxy,
        'rateLimit': rateLimit,
        'useAria2c': useAria2c,
        'concurrency': concurrency,
        'connections': connections,
        'seedHours': seedHours,
        'restrictFilenames': restrictFilenames,
        'ytDlpPath': ytDlpPath,
        'ffmpegPath': ffmpegPath,
        'updateChannel': updateChannel.name,
        'autoPaste': autoPaste,
        'keepInTray': keepInTray,
        'browserBridgeEnabled': browserBridgeEnabled,
        'browserBridgePort': browserBridgePort,
        'browserBridgeToken': browserBridgeToken,
        'scheduleEnabled': scheduleEnabled,
        'scheduleStart': scheduleStart,
        'scheduleStop': scheduleStop,
        'automationEnabled': automationEnabled,
        'automationPort': automationPort,
        'automationToken': automationToken,
        'extraArgs': extraArgs,
        'setupDone': setupDone,
        'supportAskedAt': supportAskedAt,
      };

  factory AppSettings.fromJson(Map<String, Object?> j) {
    const d = AppSettings();
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.where((v) => v.name == name).firstOrNull ?? fallback;
    return AppSettings(
      themeMode: pick(ThemeMode.values, j['themeMode'], d.themeMode),
      localeCode: j['localeCode'] as String?,
      dynamicColor: j['dynamicColor'] as bool? ?? d.dynamicColor,
      seedColor: j['seedColor'] as int? ?? d.seedColor,
      downloadDir: j['downloadDir'] as String?,
      filenameTemplate: j['filenameTemplate'] as String? ?? d.filenameTemplate,
      defaultMode: pick(DownloadMode.values, j['defaultMode'], d.defaultMode),
      defaultQuality:
          pick(VideoQuality.values, j['defaultQuality'], d.defaultQuality),
      defaultAudioFormat: pick(
          AudioFormat.values, j['defaultAudioFormat'], d.defaultAudioFormat),
      preferCompatible: j['preferCompatible'] as bool? ?? d.preferCompatible,
      embedMetadata: j['embedMetadata'] as bool? ?? d.embedMetadata,
      embedThumbnail: j['embedThumbnail'] as bool? ?? d.embedThumbnail,
      embedChapters: j['embedChapters'] as bool? ?? d.embedChapters,
      embedSubtitles: j['embedSubtitles'] as bool? ?? d.embedSubtitles,
      subtitleLangs: j['subtitleLangs'] as String? ?? d.subtitleLangs,
      sponsorBlock:
          pick(SponsorBlockMode.values, j['sponsorBlock'], d.sponsorBlock),
      cookiesFile: j['cookiesFile'] as String?,
      cookiesFromBrowser: j['cookiesFromBrowser'] as String?,
      proxy: j['proxy'] as String?,
      rateLimit: j['rateLimit'] as String?,
      useAria2c: j['useAria2c'] as bool? ?? d.useAria2c,
      concurrency: (j['concurrency'] as int? ?? d.concurrency).clamp(1, 8),
      connections: (j['connections'] as int? ?? d.connections).clamp(1, 16),
      seedHours: (j['seedHours'] as int? ?? d.seedHours).clamp(0, 24),
      restrictFilenames: j['restrictFilenames'] as bool? ?? d.restrictFilenames,
      ytDlpPath: j['ytDlpPath'] as String?,
      ffmpegPath: j['ffmpegPath'] as String?,
      updateChannel:
          pick(UpdateChannel.values, j['updateChannel'], d.updateChannel),
      autoPaste: j['autoPaste'] as bool? ?? d.autoPaste,
      keepInTray: j['keepInTray'] as bool? ?? d.keepInTray,
      browserBridgeEnabled:
          j['browserBridgeEnabled'] as bool? ?? d.browserBridgeEnabled,
      browserBridgePort:
          (j['browserBridgePort'] as int? ?? d.browserBridgePort).clamp(1024, 65535),
      browserBridgeToken: j['browserBridgeToken'] as String?,
      scheduleEnabled: j['scheduleEnabled'] as bool? ?? d.scheduleEnabled,
      scheduleStart: (j['scheduleStart'] as int? ?? d.scheduleStart).clamp(0, 1439),
      scheduleStop: (j['scheduleStop'] as int? ?? d.scheduleStop).clamp(0, 1439),
      automationEnabled: j['automationEnabled'] as bool? ?? d.automationEnabled,
      automationPort:
          (j['automationPort'] as int? ?? d.automationPort).clamp(1024, 65535),
      automationToken: j['automationToken'] as String?,
      extraArgs: j['extraArgs'] as String? ?? d.extraArgs,
      setupDone: j['setupDone'] as bool? ?? d.setupDone,
      supportAskedAt: j['supportAskedAt'] as int? ?? d.supportAskedAt,
    );
  }
}
