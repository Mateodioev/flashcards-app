import 'dart:async';

import 'package:flashcards2/domain/ai/ai_client.dart';
import 'package:flashcards2/domain/ai/flashcard_prompt.dart';
import 'package:flashcards2/domain/ai/isolate_runner.dart';
import 'package:flashcards2/domain/entities/card.dart' as domain;
import 'package:flashcards2/domain/entities/theme.dart';
import 'package:flashcards2/domain/enums.dart';
import 'package:flashcards2/presentation/import/image_import_job.dart';
import 'package:flashcards2/presentation/import/image_import_runner.dart';
import 'package:flashcards2/presentation/providers.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'image_import_controller.g.dart';

const _configurationError =
    'Configure an API and choose a model in Settings first.';

/// Immutable snapshot of the in-app queue for one shared theme.
class ImageImportQueueState {
  new({
    this.theme,
    List<ImageImportJob> jobs = const <ImageImportJob>[],
    this.savedCount = 0,
  }) : jobs = List<ImageImportJob>.unmodifiable(jobs);

  final Theme? theme;
  final List<ImageImportJob> jobs;
  final int savedCount;

  ImageImportQueueState copyWith({
    Theme? theme,
    List<ImageImportJob>? jobs,
    int? savedCount,
  }) {
    return ImageImportQueueState(
      theme: theme ?? this.theme,
      jobs: jobs ?? this.jobs,
      savedCount: savedCount ?? this.savedCount,
    );
  }
}

/// FIFO image processing with bounded concurrency and independent job outcomes.
@riverpod
class ImageImportController extends _$ImageImportController {
  /// Maximum source-bearing jobs retained before another selection can start.
  static const int maxPendingImages = 10;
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
    if (_sources.length + sources.length > maxPendingImages) {
      throw ArgumentError(
        'At most $maxPendingImages unprocessed images can be held at a time.',
      );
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

  /// Persists edited, approved drafts without ever re-running the AI request.
  Future<void> saveApproved(int id, List<CardDraft> approved) async {
    if (_disposed || approved.isEmpty) return;
    final job = _job(id);
    final theme = state.theme;
    if (job == null || theme == null) return;
    if (job.status != ImageImportJobStatus.review && !job.canRetrySave) return;

    _replaceJob(
      id,
      (current) => current.copyWith(
        status: ImageImportJobStatus.saving,
        drafts: approved,
        saveFailed: false,
        clearError: true,
      ),
    );
    try {
      final repository = ref.read(cardRepositoryProvider);
      final now = DateTime.now();
      var persistedCount = job.savedCount;
      for (final draft in approved.skip(job.savedCount)) {
        await repository.createCard(
          domain.Card(
            id: 0,
            themeId: theme.id,
            front: draft.front,
            back: draft.back,
            source: CardSource.aiGenerated,
            createdAt: now,
            updatedAt: now,
          ),
        );
        if (_disposed || !ref.mounted) return;
        persistedCount++;
        _replaceJob(
          id,
          (current) => current.copyWith(savedCount: persistedCount),
        );
        state = state.copyWith(savedCount: state.savedCount + 1);
      }
      if (_disposed || !ref.mounted) return;
      _replaceJob(
        id,
        (current) => current.copyWith(
          status: ImageImportJobStatus.saved,
          savedCount: approved.length,
          saveFailed: false,
          clearError: true,
        ),
      );
      ref.invalidate(cardsProvider(theme.id));
    } on Object {
      if (_disposed || !ref.mounted) return;
      _replaceJob(
        id,
        (current) => current.copyWith(
          status: ImageImportJobStatus.failed,
          error: 'Could not save these cards. Try saving again.',
          saveFailed: true,
        ),
      );
    }
  }

  /// Reuses retained drafts; a failed save never triggers another paid AI call.
  Future<void> retrySave(int id) {
    final job = _job(id);
    if (job == null || !job.canRetrySave) return Future<void>.value();
    return saveApproved(id, job.drafts);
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
