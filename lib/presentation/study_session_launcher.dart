import 'dart:math' as math;

import 'package:flashcards2/domain/entities/course.dart';
import 'package:flashcards2/domain/entities/theme.dart' as domain;
import 'package:flashcards2/domain/onboarding/memory_span.dart';
import 'package:flashcards2/domain/repositories/card_repository.dart';
import 'package:flashcards2/domain/scheduling/fsrs6_adapter.dart';
import 'package:flashcards2/domain/scheduling/global_session.dart';
import 'package:flashcards2/domain/scheduling/scheduler.dart';
import 'package:flashcards2/domain/scheduling/session.dart';
import 'package:flashcards2/presentation/providers.dart';
import 'package:flashcards2/presentation/screens/review_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The single production scheduling configuration: FSRS-6 adapter with
/// Anki-compatible interval fuzzing ON (the library default is fuzz-OFF,
/// deterministic, for tests) plus the user's day-cutoff.
///
/// One factory — and only one — owns this policy so the per-course and
/// global launch paths cannot desynchronize: the earlier two inline copies
/// were caught by the native review (R2-launcher-duplicate-engine-wiring).
/// docs/fsrs6_migration_plan.md Phase 2 decision 5.
SchedulerConfig productionSchedulerConfig({required int dayCutoffHour}) {
  return SchedulerConfig(
    dayCutoffHour: dayCutoffHour,
    memoryEngine: Fsrs6SchedulerAdapter(),
  );
}

Future<Map<int, ReviewCardContext>> _loadReviewContexts(
  CardRepository repository, {
  int? courseId,
}) async {
  final cards = await repository.findCardsWithContext(courseId: courseId);
  return <int, ReviewCardContext>{
    for (final scoped in cards)
      scoped.card.id: ReviewCardContext(
        courseName: scoped.courseName,
        themeName: scoped.theme.name,
      ),
  };
}

/// Builds and opens one study session.
///
/// [theme] scopes the session to a single theme; when null the session spans
/// the whole [course]. The new-card allowance is always the course's business:
/// cards introduced in *any* of the course's themes today count against the
/// course's daily cap, because the cap lives on the course, not the theme.
Future<void> startStudySession({
  required BuildContext context,
  required WidgetRef ref,
  required Course course,
  domain.Theme? theme,
}) async {
  final cardRepository = ref.read(cardRepositoryProvider);
  final now = DateTime.now();
  final settings = await ref.read(settingsRepositoryProvider).read();

  final due = await cardRepository.findDueEntries(
    dueBefore: now,
    courseId: course.id,
    themeId: theme?.id,
  );
  final fresh = await cardRepository.findNewEntries(
    courseId: course.id,
    themeId: theme?.id,
  );

  // Count across the whole course so the daily cap is genuinely per course,
  // even when the learner opens a single theme.
  final alreadyToday = await ref
      .read(reviewLogRepositoryProvider)
      .countNewCardsIntroducedToday(
        now: now,
        dayCutoffHour: settings.dayCutoffHour,
        courseId: course.id,
      );

  final session = SessionBuilder.build(
    request: SessionRequest(
      now: now,
      courseId: course.id,
      themeId: theme?.id,
      interleaveMode: course.interleaveMode,
      newCardsPerDay: course.newCardsPerDay,
      newCardsAlreadyToday: alreadyToday,
    ),
    due: due,
    fresh: fresh,
  );

  if (!context.mounted) return;

  if (session.isEmpty) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Nothing to study here yet.')));
    return;
  }

  final cardContexts = theme == null
      ? await _loadReviewContexts(cardRepository, courseId: course.id)
      : const <int, ReviewCardContext>{};
  if (!context.mounted) return;

  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ReviewScreen(
        items: session.items,
        scheduler: Scheduler(
          productionSchedulerConfig(dayCutoffHour: settings.dayCutoffHour),
        ),
        barrierEnabled: settings.forcedGenerationBarrier,
        scope: theme == null ? ReviewScope.course : ReviewScope.theme,
        cardContexts: cardContexts,
      ),
    ),
  );

  if (theme != null) {
    ref.invalidate(cardsProvider(theme.id));
  }
}

/// Builds and opens one session spanning every non-archived course.
///
/// Policy stays per course (each course's interleave mode and intake cap), and
/// a global ceiling derived from the working-memory span bounds total new-card
/// intake so a wide account cannot flood a session with new material.
Future<void> startGlobalStudySession({
  required BuildContext context,
  required WidgetRef ref,
}) async {
  final cardRepository = ref.read(cardRepositoryProvider);
  final courseRepository = ref.read(courseRepositoryProvider);
  final reviewLogRepository = ref.read(reviewLogRepositoryProvider);
  final now = DateTime.now();
  final settings = await ref.read(settingsRepositoryProvider).read();

  final courses = await courseRepository.findAll();
  final alreadyToday = await reviewLogRepository
      .countNewCardsIntroducedTodayByCourse(
        now: now,
        dayCutoffHour: settings.dayCutoffHour,
      );

  // The global queue must not surface archived courses. `findAll` already
  // defaults to non-archived, but the filter is explicit here so the contract
  // does not silently depend on that default.
  final policies = <CourseStudyPolicy>[
    for (final course in courses.where((course) => !course.archived))
      CourseStudyPolicy(
        courseId: course.id,
        interleaveMode: course.interleaveMode,
        newCardsPerDay: course.newCardsPerDay,
        newCardsAlreadyToday: alreadyToday[course.id] ?? 0,
      ),
  ];

  // The global ceiling is daily: it caps the total new cards introduced across
  // every course today, so it must subtract what today has already introduced
  // — the same "daily, not per-session" semantics the per-course allowances
  // already carry.
  final span = settings.memorySpan ?? MemorySpanDefaults.fallbackSpan;
  final dailyCeiling = MemorySpanDefaults.newCardsPerDay(span);
  final totalAlreadyToday = alreadyToday.values.fold<int>(
    0,
    (sum, c) => sum + c,
  );
  final globalCeiling = math.max(0, dailyCeiling - totalAlreadyToday);

  final due = await cardRepository.findDueEntries(dueBefore: now);
  final fresh = await cardRepository.findNewEntries();

  final session = GlobalSessionBuilder.build(
    request: GlobalSessionRequest(
      policies: policies,
      globalNewCardCeiling: globalCeiling,
    ),
    due: due,
    fresh: fresh,
  );

  if (!context.mounted) return;

  if (session.isEmpty) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Nothing to study here yet.')));
    return;
  }

  final cardContexts = await _loadReviewContexts(cardRepository);
  if (!context.mounted) return;

  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ReviewScreen(
        items: session.items,
        scheduler: Scheduler(
          productionSchedulerConfig(dayCutoffHour: settings.dayCutoffHour),
        ),
        barrierEnabled: settings.forcedGenerationBarrier,
        scope: ReviewScope.global,
        cardContexts: cardContexts,
      ),
    ),
  );

  // Study changed schedule state across many courses; refresh the main course
  // list so any progress/due surface it gains cannot stay stale.
  ref.invalidate(coursesProvider);
}
