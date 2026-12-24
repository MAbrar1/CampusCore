import '../academics/academics_models.dart';
import '../academics/academics_repository.dart';
import 'parent_models.dart';

class ParentRepositoryException implements Exception {
  const ParentRepositoryException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// The server side of the guardian app: activation and one child's home data.
/// The office binds each single-use activation code to one guardian record and
/// the PIN is checked with it.
abstract interface class ParentDataSource {
  Future<ParentSession> activate({
    required String schoolCode,
    required String activationCode,
    required String pin,
  });

  Future<ParentHome> loadHome({
    required String guardianId,
    required String childId,
    required String sessionToken,
  });

  Future<ParentQuranSummary> loadQuranSummary({
    required String guardianId,
    required String childId,
    required String sessionToken,
  });
}

/// Honest source for a workspace that has no server address configured yet.
class UnavailableParentDataSource implements ParentDataSource {
  const UnavailableParentDataSource();

  Never _unavailable() => throw const ParentRepositoryException(
        'unavailable',
        'The parent routes are not set up. Check the server address and try again.',
      );

  @override
  Future<ParentSession> activate({
    required String schoolCode,
    required String activationCode,
    required String pin,
  }) async =>
      _unavailable();

  @override
  Future<ParentHome> loadHome({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async =>
      _unavailable();

  @override
  Future<ParentQuranSummary> loadQuranSummary({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async =>
      _unavailable();
}

abstract interface class ParentCacheStore {
  Future<ParentSnapshot?> read(String guardianId, String childId);

  Future<void> write(String guardianId, String childId, ParentHome home, DateTime cachedAt);
}

/// In-memory cache used by tests and previews. A later slice can persist the
/// same snapshots in the local workspace database.
class MemoryParentCacheStore implements ParentCacheStore {
  final Map<String, ParentSnapshot> _entries = <String, ParentSnapshot>{};

  String _key(String guardianId, String childId) => '$guardianId|$childId';

  @override
  Future<ParentSnapshot?> read(String guardianId, String childId) async =>
      _entries[_key(guardianId, childId)];

  @override
  Future<void> write(String guardianId, String childId, ParentHome home, DateTime cachedAt) async {
    _entries[_key(guardianId, childId)] = ParentSnapshot(home: home, cachedAt: cachedAt);
  }
}

/// Applies the guardian scope and the offline cache over a data source.
class ParentRepository {
  ParentRepository({
    required this.source,
    ParentCacheStore? cache,
    ParentDiaryDataSource? diarySource,
    DateTime Function()? clock,
    this.online = true,
  })  : cache = cache ?? MemoryParentCacheStore(),
        diarySource = diarySource ?? const UnavailableParentDiaryDataSource(),
        _clock = clock ?? DateTime.now;

  final ParentDataSource source;
  final ParentCacheStore cache;
  final ParentDiaryDataSource diarySource;
  final bool online;
  final DateTime Function() _clock;

  Future<ParentSession> activate({
    required String schoolCode,
    required String activationCode,
    required String pin,
  }) async {
    final school = schoolCode.trim();
    final code = activationCode.trim();
    final secret = pin.trim();
    if (school.isEmpty || code.isEmpty || secret.isEmpty) {
      throw const ParentRepositoryException(
        'activation_incomplete',
        'Enter the school code, activation code and PIN.',
      );
    }
    if (code.length < 6) {
      throw const ParentRepositoryException(
        'activation_invalid',
        'The activation code is not valid.',
      );
    }
    if (secret.length < 4) {
      throw const ParentRepositoryException('pin_invalid', 'Enter the 4-digit PIN.');
    }
    try {
      return await source.activate(schoolCode: school, activationCode: code, pin: secret);
    } on ParentRepositoryException {
      rethrow;
    } catch (_) {
      throw const ParentRepositoryException(
        'activation_failed',
        'Activation could not be completed. Check the code and try again.',
      );
    }
  }

  /// Loads the linked child's diary with the parent session token. A child
  /// outside this guardian session is refused before any request; the server
  /// checks the real guardian-child link again.
  Future<ParentDiaryPage> loadDiary({required ParentSession session, required String childId}) async {
    if (!session.ownsChild(childId)) {
      throw const ParentRepositoryException('scope_denied', 'This child is not linked to your guardian profile.');
    }
    try {
      return await diarySource.loadDiary(
        guardianId: session.guardianId,
        childId: childId,
        sessionToken: session.sessionToken,
      );
    } on AcademicsRepositoryException catch (error) {
      throw ParentRepositoryException(error.code, error.message);
    }
  }

  /// Marks one diary entry read for this child only.
  Future<ParentDiaryEntry> markDiaryRead({
    required ParentSession session,
    required String childId,
    required String entryId,
    required String operationId,
  }) async {
    if (!session.ownsChild(childId)) {
      throw const ParentRepositoryException('scope_denied', 'This child is not linked to your guardian profile.');
    }
    try {
      return await diarySource.markRead(
        entryId,
        guardianId: session.guardianId,
        childId: childId,
        sessionToken: session.sessionToken,
        operationId: operationId,
      );
    } on AcademicsRepositoryException catch (error) {
      throw ParentRepositoryException(error.code, error.message);
    }
  }

  /// Loads one child's approved Quran summary with the parent session. A child
  /// outside the session is refused before any request, and a summary for
  /// another child is refused after the reply.
  Future<ParentQuranSummary> loadQuranSummary({
    required ParentSession session,
    required String childId,
  }) async {
    if (!session.ownsChild(childId)) {
      throw const ParentRepositoryException(
        'scope_denied',
        'This child is not linked to your guardian profile.',
      );
    }
    final summary = await source.loadQuranSummary(
      guardianId: session.guardianId,
      childId: childId,
      sessionToken: session.sessionToken,
    );
    if (summary.studentId.isNotEmpty && summary.studentId != childId) {
      throw const ParentRepositoryException('scope_denied', 'The server returned another child.');
    }
    return summary;
  }

  /// Loads one child's home for a guardian session. A child outside the
  /// session is refused before any request. When the source fails, the last
  /// saved snapshot is returned with its age; with no snapshot the error is
  /// shown instead of invented data.
  Future<ParentHomeResult> loadHome({
    required ParentSession session,
    required String childId,
  }) async {
    if (!session.ownsChild(childId)) {
      throw const ParentRepositoryException(
        'scope_denied',
        'This child is not linked to your guardian profile.',
      );
    }
    if (online) {
      try {
        final home = await source.loadHome(
          guardianId: session.guardianId,
          childId: childId,
          sessionToken: session.sessionToken,
        );
        if (home.guardianId != session.guardianId || home.childId != childId) {
          throw const ParentRepositoryException(
            'scope_denied',
            'The server returned another child.',
          );
        }
        final now = _clock().toUtc();
        await cache.write(session.guardianId, childId, home, now);
        return ParentHomeResult(home: home, cachedAt: now, fromCache: false);
      } on ParentRepositoryException {
        rethrow;
      } catch (_) {
        // A transport failure falls through to the saved snapshot below.
      }
    }
    final cached = await cache.read(session.guardianId, childId);
    if (cached == null) {
      throw const ParentRepositoryException(
        'offline_no_cache',
        'No connection and no saved data for this child.',
      );
    }
    return ParentHomeResult(home: cached.home, cachedAt: cached.cachedAt, fromCache: true);
  }
}
