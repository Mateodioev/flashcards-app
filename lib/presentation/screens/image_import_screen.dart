import 'dart:async';

import 'package:flashcards2/domain/ai/flashcard_prompt.dart';
import 'package:flashcards2/domain/ai/isolate_runner.dart';
import 'package:flashcards2/domain/entities/course.dart';
import 'package:flashcards2/domain/entities/theme.dart' as domain;
import 'package:flashcards2/presentation/import/image_import_controller.dart';
import 'package:flashcards2/presentation/import/image_import_job.dart';
import 'package:flashcards2/presentation/import/image_import_runner.dart';
import 'package:flashcards2/presentation/providers.dart';
import 'package:flashcards2/presentation/widgets/card_content.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

/// Imports cards from a photo of study material.
///
/// The flow enforces two rules that are not negotiable:
///  1. a course must be chosen **before** anything is sent anywhere, and
///  2. every generated card is reviewed by the learner before it is saved.
///
/// Both exist because model output is not trustworthy enough to enter a
/// spaced-repetition schedule unread: a wrong card gets memorised as if
/// correct, and the schedule then works against the learner.
class ImageImportScreen extends ConsumerStatefulWidget {
  const new({super.key, this.isolateRunner = runInIsolate, this.picker});

  /// Isolate execution seam for deterministic failure and lifecycle tests.
  final IsolateRunner isolateRunner;

  /// Injectable picker used by widget tests; production uses [ImagePicker].
  final ImagePicker? picker;

  @override
  ConsumerState<ImageImportScreen> createState() => _ImageImportScreenState();
}

enum _Stage { chooseCourse, pickImage }

class _ImageImportScreenState extends ConsumerState<ImageImportScreen> {
  late final ImagePicker _picker = widget.picker ?? ImagePicker();

  _Stage _stage = _Stage.chooseCourse;
  late Course _course;
  domain.Theme? _selectedTheme;
  String? _error;
  var _picking = false;
  var _closing = false;

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(imageImportControllerProvider);
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close(queue);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(
            key: const ValueKey('image-import-back'),
            onPressed: () => _close(queue),
          ),
          title: const Text('Import from image'),
        ),
        body: switch (_stage) {
          _Stage.chooseCourse => _buildCourseChoice(context),
          _Stage.pickImage => _buildPickImage(context),
        },
      ),
    );
  }

  void _close(ImageImportQueueState queue) {
    if (_closing) return;
    final saving = queue.jobs.any(
      (job) => job.status == ImageImportJobStatus.saving,
    );
    if (saving) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Wait for the current saves to finish.')),
      );
      return;
    }
    _closing = true;
    final theme = queue.theme;
    if (theme == null || queue.savedCount == 0) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pop((count: queue.savedCount, theme: theme.name));
    }
  }

  /// Step 1: the course gate. Nothing leaves the device before this.
  Widget _buildCourseChoice(BuildContext context) {
    final courses = ref.watch(coursesProvider);

    return courses.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => const Center(child: Text('Could not load courses.')),
      data: (list) {
        if (list.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text(
                'Create a course first. Imported cards need somewhere to go, '
                'and the course decides how they are scheduled.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return ListView(
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Which course are these cards for?',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            for (final course in list)
              ListTile(
                title: Text(course.name),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => setState(() {
                  _course = course;
                  _stage = _Stage.pickImage;
                }),
              ),
          ],
        );
      },
    );
  }

  /// Step 2: one shared theme, then any number of independent image jobs.
  Widget _buildPickImage(BuildContext context) {
    final selected = _selectedTheme;
    if (selected != null) return _buildQueue(selected);
    final themes = ref.watch(themesProvider(_course.id));

    return themes.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => const Center(child: Text('Could not load themes.')),
      data: (list) {
        if (list.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text(
                'This course has no themes yet. Add a theme, then import.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return ListView(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Course: ${_course.name}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: _ErrorBanner(message: _error!),
              ),
            for (final theme in list)
              ListTile(
                title: Text(theme.name),
                subtitle: const Text(
                  'Choose a theme, then pick one or more images',
                ),
                trailing: const Icon(Icons.add_a_photo_outlined),
                onTap: _picking ? null : () => _pickImages(theme),
              ),
          ],
        );
      },
    );
  }

  Widget _buildQueue(domain.Theme theme) {
    final queue = ref.watch(imageImportControllerProvider);
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${_course.name} / ${theme.name}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _ErrorBanner(message: _error!),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: _picking ? null : () => _pickImages(theme),
              icon: _picking
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_photo_alternate_outlined),
              label: Text(_picking ? 'Selecting images...' : 'Add images'),
            ),
          ),
        ),
        Expanded(
          child: queue.jobs.isEmpty
              ? const Center(child: Text('Select one or more images to begin.'))
              : ListView.builder(
                  itemCount: queue.jobs.length,
                  itemBuilder: (context, index) =>
                      _buildJobTile(queue.jobs[index]),
                ),
        ),
      ],
    );
  }

  Widget _buildJobTile(ImageImportJob job) {
    final busy = switch (job.status) {
      ImageImportJobStatus.queued ||
      ImageImportJobStatus.processing ||
      ImageImportJobStatus.saving => true,
      _ => false,
    };
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.image_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(job.fileName),
                      const SizedBox(height: 4),
                      Text(_statusText(job)),
                    ],
                  ),
                ),
                if (busy)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (job.status == ImageImportJobStatus.saved)
                  const Icon(Icons.check_circle_outline),
              ],
            ),
            if (job.notice != null) ...<Widget>[
              const SizedBox(height: 12),
              _ErrorBanner(message: job.notice!),
            ],
            if (job.error != null) ...<Widget>[
              const SizedBox(height: 12),
              _ErrorBanner(message: job.error!),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => job.canRetrySave
                    ? ref
                          .read(imageImportControllerProvider.notifier)
                          .retrySave(job.id)
                    : ref
                          .read(imageImportControllerProvider.notifier)
                          .retryProcessing(job.id),
                child: Text(job.canRetrySave ? 'Retry save' : 'Retry'),
              ),
            ],
            if (job.status == ImageImportJobStatus.review) ...<Widget>[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _review(job),
                icon: const Icon(Icons.rate_review_outlined),
                label: const Text('Review'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _statusText(ImageImportJob job) => switch (job.status) {
    ImageImportJobStatus.queued => 'Queued',
    ImageImportJobStatus.processing => 'Processing...',
    ImageImportJobStatus.review =>
      '${job.drafts.length} ${job.drafts.length == 1 ? 'card' : 'cards'} ready '
          'for review',
    ImageImportJobStatus.saving => 'Saving...',
    ImageImportJobStatus.saved =>
      '${job.savedCount} ${job.savedCount == 1 ? 'card' : 'cards'} saved',
    ImageImportJobStatus.failed => 'Needs attention',
  };

  int _remainingImageCapacity() {
    final sourceJobs = ref
        .read(imageImportControllerProvider)
        .jobs
        .where(
          (job) =>
              job.status == ImageImportJobStatus.queued ||
              job.status == ImageImportJobStatus.processing ||
              (job.status == ImageImportJobStatus.failed && !job.saveFailed),
        )
        .length;
    return ImageImportController.maxPendingImages - sourceJobs;
  }

  Future<void> _review(ImageImportJob job) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (reviewContext) => Scaffold(
          appBar: AppBar(title: Text('Review ${job.fileName}')),
          body: _ReviewDrafts(
            drafts: job.drafts,
            notice: job.notice,
            onCancel: () => Navigator.of(reviewContext).pop(),
            onSave: (approved) {
              Navigator.of(reviewContext).pop();
              unawaited(
                ref
                    .read(imageImportControllerProvider.notifier)
                    .saveApproved(job.id, approved),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _pickImages(domain.Theme theme) async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    _selectedTheme = theme;
    try {
      final config = await ref.read(aiSettingsServiceProvider).read();
      if (!mounted) return;
      if (config == null || !config.hasModel) {
        setState(() {
          _error = 'Configure an API and choose a model in Settings first.';
        });
        return;
      }

      final remainingCapacity = _remainingImageCapacity();
      if (remainingCapacity == 0) {
        setState(() {
          _error = 'Finish processing the current images before adding more.';
        });
        return;
      }
      final files = await _picker.pickMultiImage(
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (files.isEmpty || !mounted) return;
      if (files.length > remainingCapacity) {
        setState(() {
          _error =
              'You can add up to $remainingCapacity more images at a time.';
        });
        return;
      }
      final sources = <ImageImportSource>[];
      for (final file in files) {
        sources.add(
          ImageImportSource(
            bytes: await file.readAsBytes(),
            mimeType: file.mimeType ?? 'image/jpeg',
            fileName: file.name,
          ),
        );
      }
      if (!mounted) return;
      ref
          .read(imageImportControllerProvider.notifier)
          .enqueue(
            theme: theme,
            sources: sources,
            isolateRunner: widget.isolateRunner,
          );
    } on Exception {
      if (!mounted) return;
      setState(() {
        _error = 'Could not select images. Try again.';
      });
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }
}

class _ErrorBanner extends StatelessWidget {
  const new({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline, color: scheme.onErrorContainer, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

/// Review, edit and approve generated drafts before they are persisted.
class _ReviewDrafts extends StatefulWidget {
  const new({
    required this.drafts,
    required this.onCancel,
    required this.onSave,
    this.notice,
  });

  final List<CardDraft> drafts;
  final String? notice;
  final VoidCallback onCancel;
  final ValueChanged<List<CardDraft>> onSave;

  @override
  State<_ReviewDrafts> createState() => _ReviewDraftsState();
}

class _ReviewDraftsState extends State<_ReviewDrafts> {
  late List<_EditableDraft> _editable;

  @override
  void initState() {
    super.initState();
    _editable = <_EditableDraft>[
      for (final d in widget.drafts) _EditableDraft(draft: d),
    ];
  }

  @override
  void dispose() {
    for (final e in _editable) {
      e.front.dispose();
      e.back.dispose();
    }
    super.dispose();
  }

  List<CardDraft> get _approved => <CardDraft>[
    for (final e in _editable)
      if (e.approved.value)
        CardDraft(front: e.front.text.trim(), back: e.back.text.trim()),
  ];

  @override
  Widget build(BuildContext context) {
    final count = _approved.length;

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${widget.drafts.length} cards proposed. '
                'Review and edit before saving.',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                'These came from a model. A wrong card gets memorised as if it '
                'were correct, so check each one.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (widget.notice != null) ...<Widget>[
                const SizedBox(height: 12),
                _ErrorBanner(message: widget.notice!),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.separated(
            itemCount: _editable.length,
            separatorBuilder: (context, index) => const Divider(height: 1),
            itemBuilder: (context, index) =>
                _DraftEditor(draft: _editable[index], onChanged: _refresh),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: widget.onCancel,
                    child: const Text('Discard'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: count == 0
                        ? null
                        : () => widget.onSave(_approved),
                    child: Text('Save $count'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _refresh() => setState(() {});
}

class _EditableDraft {
  new({required this.draft})
    : front = TextEditingController(text: draft.front),
      back = TextEditingController(text: draft.back);

  final CardDraft draft;
  final TextEditingController front;
  final TextEditingController back;

  /// Approved by default: the learner rejects what is wrong rather than
  /// accepting what is right, which matches how review actually reads.
  final approved = _BoolValue(value: true);
}

/// Mutable approval flag.
///
/// A small holder rather than a `ValueNotifier`, so the surrounding list
/// rebuild stays explicit and no listener is left dangling.
class _BoolValue {
  new({required this.value});

  bool value;
}

class _DraftEditor extends StatelessWidget {
  const new({required this.draft, required this.onChanged});

  final _EditableDraft draft;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = draft.approved.value;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Checkbox(
                value: enabled,
                onChanged: (value) {
                  draft.approved.value = value ?? false;
                  onChanged();
                },
              ),
              Text(
                enabled ? 'Will be saved' : 'Rejected',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
          ),
          TextField(
            controller: draft.front,
            onChanged: (_) => onChanged(),
            enabled: enabled,
            maxLines: null,
            decoration: const InputDecoration(
              labelText: 'Front',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: draft.back,
            onChanged: (_) => onChanged(),
            enabled: enabled,
            maxLines: null,
            decoration: const InputDecoration(
              labelText: 'Back',
              border: OutlineInputBorder(),
            ),
          ),
          if (enabled) ...<Widget>[
            const SizedBox(height: 12),
            // Rendered with the same widget the review screen uses, so a broken
            // formula is caught here rather than mid-session.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: CardContent(draft.front.text),
            ),
          ],
        ],
      ),
    );
  }
}
