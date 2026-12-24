/// Shared tenant brand model and offline cache contract (BRD-02).
///
/// The active brand version is the single source for the tenant theme, receipts
/// and ID card bindings. Platform chrome colours never live in this model.
class TenantBrandVersion {
  const TenantBrandVersion({
    required this.version,
    required this.tenantId,
    required this.nameLatin,
    required this.nameUrdu,
    required this.logoUrl,
    required this.primaryColor,
    this.receiptFooter = '',
    this.idFooter = '',
    this.publishedAt,
    this.publishedBy = '',
    this.active = false,
  });

  final int version;
  final String tenantId;
  final String nameLatin;
  final String nameUrdu;
  final String logoUrl;
  final String primaryColor;
  final String receiptFooter;
  final String idFooter;
  final DateTime? publishedAt;
  final String publishedBy;
  final bool active;

  String displayName({required bool urdu}) =>
      urdu && nameUrdu.trim().isNotEmpty ? nameUrdu.trim() : nameLatin.trim();

  factory TenantBrandVersion.fromJson(Map<String, Object?> raw) {
    final version = raw['version'];
    return TenantBrandVersion(
      version: version is num ? version.toInt() : 0,
      tenantId: _text(raw['tenantId']),
      nameLatin: _text(raw['nameLatin']),
      nameUrdu: _text(raw['nameUrdu']),
      logoUrl: _text(raw['logoUrl']),
      primaryColor: _text(raw['primaryColor']),
      receiptFooter: _text(raw['receiptFooter']),
      idFooter: _text(raw['idFooter']),
      publishedAt: DateTime.tryParse(_text(raw['publishedAt']))?.toUtc(),
      publishedBy: _text(raw['publishedBy']),
      active: raw['active'] == true,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'version': version,
        'tenantId': tenantId,
        'nameLatin': nameLatin,
        'nameUrdu': nameUrdu,
        'logoUrl': logoUrl,
        'primaryColor': primaryColor,
        'receiptFooter': receiptFooter,
        'idFooter': idFooter,
        if (publishedAt != null) 'publishedAt': publishedAt!.toIso8601String(),
        'publishedBy': publishedBy,
        'active': active,
      };
}

String _text(Object? value) => value == null ? '' : '$value';

/// Offline store for the last active brand version.
abstract interface class TenantBrandCache {
  TenantBrandVersion? read();

  void write(TenantBrandVersion brand);

  void clear();
}

/// Simple in-memory cache for tests and short-lived hosts.
class MemoryTenantBrandCache implements TenantBrandCache {
  TenantBrandVersion? _brand;

  @override
  TenantBrandVersion? read() => _brand;

  @override
  void write(TenantBrandVersion brand) {
    _brand = brand;
  }

  @override
  void clear() {
    _brand = null;
  }
}

/// Reads the active brand from the server.
abstract interface class TenantBrandSource {
  Future<TenantBrandVersion?> fetchActive();
}

/// Loads the active brand, caches it and keeps the cached brand when offline.
class TenantBrandLoader {
  const TenantBrandLoader({required this.source, required this.cache});

  final TenantBrandSource source;
  final TenantBrandCache cache;

  /// The brand available before any network call.
  TenantBrandVersion? get cached => cache.read();

  /// Fetches the active brand and caches it. Returns the cached brand when the
  /// server has no version yet. Throws on a transport failure so callers can
  /// keep the cached brand and retry later.
  Future<TenantBrandVersion?> refresh() async {
    final remote = await source.fetchActive();
    if (remote == null) return cache.read();
    cache.write(remote);
    return remote;
  }

  /// Offline-safe load: tries the server, then falls back to the cache.
  Future<TenantBrandVersion?> load() async {
    final fallback = cache.read();
    try {
      return await refresh() ?? fallback;
    } catch (_) {
      return fallback;
    }
  }
}

/// Resolves an ID template's semantic brand bindings from one brand version.
///
/// The primary colour, logo and school name come from the same active version
/// used by the theme. The accent falls back to the platform gold token because
/// a brand version stores only one primary colour.
Map<String, String> resolveTenantBrandBindings(
  TenantBrandVersion brand, {
  required String accentHex,
}) =>
    <String, String>{
      'primary': brand.primaryColor,
      'accent': accentHex,
      'logo': brand.logoUrl,
      'schoolName': brand.nameLatin,
      'schoolNameUr': brand.nameUrdu,
    };
