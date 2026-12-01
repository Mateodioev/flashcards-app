import 'dart:async';
import 'dart:isolate';

/// Runs a computation and returns its result asynchronously.
///
/// This seam enables deterministic failure and lifecycle tests while production
/// keeps CPU-heavy work on a separate isolate.
typedef IsolateRunner = Future<T> Function<T>(
  FutureOr<T> Function() computation,
);

/// Runs [computation] on a new isolate.
Future<T> runInIsolate<T>(FutureOr<T> Function() computation) =>
    Isolate.run(computation);
