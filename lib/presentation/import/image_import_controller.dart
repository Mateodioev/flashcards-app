import 'dart:async';

import 'package:flashcards2/domain/ai/ai_client.dart';
import 'package:flashcards2/domain/ai/flashcard_prompt.dart';
import 'package:flashcards2/domain/ai/isolate_runner.dart';
import 'package:flashcards2/domain/entities/theme.dart';
import 'package:flashcards2/presentation/import/image_import_job.dart';
import 'package:flashcards2/presentation/import/image_import_runner.dart';
import 'package:flashcards2/presentation/providers.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'image_import_controller.g.dart';

const _configurationError =
    'Configure an API and choose a model in Settings first.';

/// Immutable snapshot of the in-app queue for one shared theme.
class ImageImportQueueState {
  new({this.theme, List<ImageImportJob> jobs = const <ImageImportJob>[]})
    : jobs = List<ImageImportJob>.unmodifiable(jobs);

  final Theme? theme;
  final List<ImageImportJob> jobs;

  ImageImportQueueState copyWith({Theme? theme, List<ImageImportJob>? jobs}) {
    return ImageImportQueueState(
      theme: theme ?? this.theme,
      jobs: jobs ?? this.jobs,
    );
  }
}

/// FIFO image processing with bounded concurrency and independent job outcomes.
@riverpod
class ImageImportController extends _$ImageImportController {
  static const int _maxActive = 2;

  final _sources = <int, ImageImportSource>{};
  final _isolateRunners = <int, IsolateRunner>{};
  final _waiting = <int>[];
  final _attempts = <int, int>{};
  final _active = <int, int>{};
  var _nextId = 0;
  var _disposed = false;

  @override
  ImageImportQueueState build() {
    ref.onDispose(() {
      _disposed = true;
      _sources.clear();
      _isolateRunners.clear();
      _waiting.clear();
      _active.clear();
    });
    return ImageImportQueueState();
  }

  /// Adds images to the shared-theme batch and starts available slots.
  void enqueue({
    required Theme theme,
    required List<ImageImportSource> sources,
    IsolateRunner isolateRunner = runInIsolate,
  }) {
    if (_disposed || sources.isEmpty) return;
    final selectedTheme = state.theme;
    if (selectedTheme != null && selectedTheme.id != theme.id) {
      throw ArgumentError('An import batch cannot change themes.');
    }

    final additions = <ImageImportJob>[];
    for (final source in sources) {
      final id = ++_nextId;
      _sources[id] = source;
      _isolateRunners[id] = isolateRunner;
      _waiting.add(id);
      additions.add(
        ImageImportJob(
          id: id,
          fileName: source.fileName,
          mimeType: source.mimeType,
        ),
      );
    }
    state = state.copyWith(
      theme: theme,
      jobs: <ImageImportJob>[...state.jobs, ...additions],
    );
    _pump();
  }

  /// Re-runs a failed AI attempt; save failures use save-only retry instead.
  void retryProcessing(int id) {
    if (_disposed) return;
    final job = _job(id);
    if (job == null ||
        job.status != ImageImportJobStatus.failed ||
        job.saveFailed ||
        !_sources.containsKey(id)) {
      return;
    }
    _replaceJob(
      id,
      (current) => current.copyWith(
        status: ImageImportJobStatus.queued,
        drafts: const <CardDraft>[],
        dropped: 0,
        saveFailed: false,
        clearError: true,
        clearNotice: true,
      ),
    );
    _waiting
      ..remove(id)
      ..add(id);
    _pump();
  }

  void _pump() {
    if (_disposed) return;
    while (_active.length < _maxActive && _waiting.isNotEmpty) {
      final id = _waiting.removeAt(0);
      final job = _job(id);
      if (job == null ||
          (job.status != ImageImportJobStatus.queued &&
              job.status != ImageImportJobStatus.failed)) {
        continue;
      }
      final attempt = (_attempts[id] ?? 0) + 1;
      _attempts[id] = attempt;
      _active[id] = attempt;
      _replaceJob(
        id,
        (current) => current.copyWith(
          status: ImageImportJobStatus.processing,
          clearError: true,
        ),
      );
      unawaited(_process(id, attempt, _isolateRunners[id] ?? runInIsolate));
    }
  }

  Future<void> _process(
    int id,
    int attempt,
    IsolateRunner isolateRunner,
  ) async {
    try {
      final settings = ref.read(aiSettingsServiceProvider);
      final config = await settings.read();
      if (!_isCurrent(id, attempt)) return;
      if (config == null || !config.hasModel) {
        _fail(id, attempt, _configurationError);
        return;
      }

      final client = await settings.client();
      if (client == null) {
        _fail(id, attempt, _configurationError);
        return;
      }
      final source = _sources[id];
      if (!_isCurrent(id, attempt) || source == null) return;
      final parsed = await ImageImportRunner(isolateRunner: isolateRunner)
          .run(source: source, client: client, modelId: config.modelId!);
      if (!_isCurrent(id, attempt)) return;

      if (!parsed.hasDrafts) {
        _fail(id, attempt, parsed.error ?? 'No cards were produced.');
        return;
      }
      _sources.remove(id);
      _isolateRunners.remove(id);
      _replaceJob(
        id,
        (current) => current.copyWith(
          status: ImageImportJobStatus.review,
          drafts: parsed.drafts,
          dropped: parsed.dropped,
          notice: parsed.dropped > 0
              ? '${parsed.dropped} malformed '
                    '${parsed.dropped == 1 ? 'entry was' : 'entries were'} '
                    'skipped.'
              : null,
          clearError: true,
          clearNotice: parsed.dropped == 0,
        ),
      );
    } on AiException catch (error) {
      _fail(id, attempt, error.message);
    } on ImageImportException catch (error) {
      _fail(id, attempt, error.message);
    } on Exception {
      _fail(id, attempt, 'The image could not be processed. Try again.');
    } finally {
      if (_active[id] == attempt) {
        _active.remove(id);
        if (!_disposed) _pump();
      }
    }
  }

  void _fail(int id, int attempt, String message) {
    if (!_isCurrent(id, attempt)) return;
    _replaceJob(
      id,
      (current) => current.copyWith(
        status: ImageImportJobStatus.failed,
        error: message,
        saveFailed: false,
      ),
    );
  }

  bool _isCurrent(int id, int attempt) =>
      !_disposed && ref.mounted && _active[id] == attempt;

  ImageImportJob? _job(int id) {
    for (final job in state.jobs) {
      if (job.id == id) return job;
    }
    return null;
  }

  void _replaceJob(
    int id,
    ImageImportJob Function(ImageImportJob current) update,
  ) {
    if (_disposed || !ref.mounted) return;
    state = state.copyWith(
      jobs: <ImageImportJob>[
        for (final job in state.jobs)
          if (job.id == id) update(job) else job,
      ],
    );
  }
}
