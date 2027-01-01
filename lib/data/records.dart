import 'package:flutter/foundation.dart';

import '../engine/models.dart';
import '../engine/ytdlp_engine.dart';

/// A finished download, shown in the Library.
@immutable
class HistoryItem {
  const HistoryItem({
    required this.id,
    required this.spec,
    required this.meta,
    required this.finishedAt,
    this.filePath,
    this.fileSize,
  });

  final String id;
  final DownloadSpec spec;
  final MediaMeta meta;
  final DateTime finishedAt;
  final String? filePath;
  final int? fileSize;

  String get title => meta.title ?? spec.url;

  Map<String, Object?> toJson() => {
        'id': id,
        'spec': spec.toJson(),
        'meta': meta.toJson(),
        'finishedAt': finishedAt.toIso8601String(),
        'filePath': filePath,
        'fileSize': fileSize,
      };

  factory HistoryItem.fromJson(Map<String, dynamic> j) => HistoryItem(
        id: j['id'] as String,
        spec: DownloadSpec.fromJson(j['spec'] as Map<String, dynamic>),
        meta: MediaMeta.fromJson(j['meta'] as Map<String, dynamic>),
        finishedAt: DateTime.parse(j['finishedAt'] as String),
        filePath: j['filePath'] as String?,
        fileSize: j['fileSize'] as int?,
      );
}

/// A named set of raw yt-dlp arguments.
@immutable
class CommandTemplate {
  const CommandTemplate({
    required this.id,
    required this.name,
    required this.args,
  });

  final String id;
  final String name;
  final String args;

  CommandTemplate copyWith({String? name, String? args}) =>
      CommandTemplate(id: id, name: name ?? this.name, args: args ?? this.args);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'args': args};

  factory CommandTemplate.fromJson(Map<String, dynamic> j) => CommandTemplate(
        id: j['id'] as String,
        name: j['name'] as String,
        args: j['args'] as String,
      );

  static const defaults = [
    CommandTemplate(
      id: 'builtin-mkv-subs',
      name: 'Best quality MKV + all subtitles',
      args: '-f "bv*+ba/b" --merge-output-format mkv '
          '--write-subs --sub-langs all --embed-subs --embed-chapters',
    ),
    CommandTemplate(
      id: 'builtin-original-audio',
      name: 'Original audio, no conversion',
      args: '-f ba/b -x --embed-metadata --embed-thumbnail',
    ),
    CommandTemplate(
      id: 'builtin-thumbnail',
      name: 'Thumbnail only',
      args: '--skip-download --write-thumbnail --convert-thumbnails png',
    ),
  ];
}


/// Lifecycle of one row in the Downloads table.
enum TaskStatus {
  queued,
  running,
  paused,
  processing,
  completed,
  failed,
  cancelled,
}

/// One download in the queue or the finished list. Persisted as-is so the
/// Downloads table survives restarts and crashes.
@immutable
class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.spec,
    required this.meta,
    required this.createdAt,
    this.status = TaskStatus.queued,
    this.progress,
    this.stage,
    this.filePath,
    this.outputDir,
    this.failure,
    this.log = const [],
    this.finishedAt,
    this.fileSize,
    this.restored = false,
    this.pausedBySchedule = false,
    this.autoRetries = 0,
  });

  final String id;
  final DownloadSpec spec;
  final MediaMeta meta;
  final DateTime createdAt;
  final TaskStatus status;
  final ProgressUpdate? progress;

  /// Name of the yt-dlp post-processor that is running (e.g. "Merger").
  final String? stage;
  final String? filePath;

  /// Where the current attempt writes its files, so a resume finds them.
  final String? outputDir;

  /// Why it failed; localized by the UI.
  final EngineException? failure;
  final List<String> log;
  final DateTime? finishedAt;
  final int? fileSize;

  /// Paused because the app closed/crashed while this row was active.
  /// Shows the "paused from last session" banner until resumed or dismissed.
  final bool restored;

  /// Paused because the download schedule's window is closed.
  final bool pausedBySchedule;

  /// Automatic retries already scheduled for a transient network failure.
  final int autoRetries;

  String get title => meta.title ?? spec.url;
  bool get isActive =>
      status == TaskStatus.queued ||
      status == TaskStatus.running ||
      status == TaskStatus.paused ||
      status == TaskStatus.processing;
  bool get isFinished => !isActive;
  bool get isCompleted => status == TaskStatus.completed;

  static const _unset = Object();

  DownloadTask copyWith({
    MediaMeta? meta,
    TaskStatus? status,
    ProgressUpdate? Function()? progress,
    String? Function()? stage,
    String? filePath,
    String? outputDir,
    EngineException? Function()? failure,
    List<String>? log,
    Object? finishedAt = _unset,
    Object? fileSize = _unset,
    bool? restored,
    bool? pausedBySchedule,
    int? autoRetries,
  }) {
    return DownloadTask(
      id: id,
      spec: spec,
      createdAt: createdAt,
      meta: meta ?? this.meta,
      status: status ?? this.status,
      progress: progress != null ? progress() : this.progress,
      stage: stage != null ? stage() : this.stage,
      filePath: filePath ?? this.filePath,
      outputDir: outputDir ?? this.outputDir,
      failure: failure != null ? failure() : this.failure,
      log: log ?? this.log,
      finishedAt: identical(finishedAt, _unset)
          ? this.finishedAt
          : finishedAt as DateTime?,
      fileSize: identical(fileSize, _unset) ? this.fileSize : fileSize as int?,
      restored: restored ?? this.restored,
      pausedBySchedule: pausedBySchedule ?? this.pausedBySchedule,
      autoRetries: autoRetries ?? this.autoRetries,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'spec': spec.toJson(),
        'meta': meta.toJson(),
        'createdAt': createdAt.toIso8601String(),
        'status': status.name,
        'progress': progress?.toJson(),
        'stage': stage,
        'filePath': filePath,
        'outputDir': outputDir,
        'failure': failure?.toJson(),
        'log': log.length > 50 ? log.sublist(log.length - 50) : log,
        'finishedAt': finishedAt?.toIso8601String(),
        'fileSize': fileSize,
        'restored': restored,
        'pausedBySchedule': pausedBySchedule,
        'autoRetries': autoRetries,
      };

  factory DownloadTask.fromJson(Map<String, dynamic> j) => DownloadTask(
        id: j['id'] as String,
        spec: DownloadSpec.fromJson(j['spec'] as Map<String, dynamic>),
        meta: MediaMeta.fromJson((j['meta'] as Map?)?.cast<String, dynamic>() ?? const {}),
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
            DateTime.now(),
        status: TaskStatus.values
                .where((v) => v.name == j['status'])
                .firstOrNull ??
            TaskStatus.queued,
        progress: j['progress'] is Map
            ? ProgressUpdate.fromJson(
                (j['progress'] as Map).cast<String, dynamic>())
            : null,
        stage: j['stage'] as String?,
        filePath: j['filePath'] as String?,
        outputDir: j['outputDir'] as String?,
        failure: j['failure'] is Map
            ? EngineException.fromJson(
                (j['failure'] as Map).cast<String, dynamic>())
            : null,
        log: ((j['log'] as List?) ?? const [])
            .whereType<String>()
            .toList(),
        finishedAt: j['finishedAt'] is String
            ? DateTime.tryParse(j['finishedAt'] as String)
            : null,
        fileSize: j['fileSize'] as int?,
        restored: j['restored'] as bool? ?? false,
        pausedBySchedule: j['pausedBySchedule'] as bool? ?? false,
        autoRetries: j['autoRetries'] as int? ?? 0,
      );
}
