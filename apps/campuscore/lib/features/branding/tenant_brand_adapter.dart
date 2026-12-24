import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/foundation.dart';

import 'branding_models.dart';
import 'branding_repository.dart';

/// Maps the studio's brand model to the shared runtime brand model.
TenantBrandVersion tenantBrandFromVersion(BrandVersion version) =>
    TenantBrandVersion(
      version: version.version,
      tenantId: version.tenantId,
      nameLatin: version.nameLatin,
      nameUrdu: version.nameUrdu,
      logoUrl: version.logoUrl,
      primaryColor: version.primaryColor,
      receiptFooter: version.receiptFooter,
      idFooter: version.idFooter,
      publishedAt: version.publishedAt,
      publishedBy: version.publishedBy,
      active: version.active,
    );

/// Server brand source for the theme loader.
class BrandingTenantBrandSource implements TenantBrandSource {
  const BrandingTenantBrandSource(this.repository);

  final BrandingRepository repository;

  @override
  Future<TenantBrandVersion?> fetchActive() async {
    final active = await repository.activeBrand();
    return active == null ? null : tenantBrandFromVersion(active);
  }
}

/// Keeps the cached brand and runtime theme notifier in step after a publish
/// or rollback, so receipts, ID templates and the shell read the same version.
class WorkspaceBrandingRepository implements BrandingRepository {
  WorkspaceBrandingRepository({
    required this.inner,
    required this.cache,
    this.notifier,
  });

  final BrandingRepository inner;
  final TenantBrandCache cache;
  final ValueNotifier<TenantBrandVersion?>? notifier;

  @override
  Future<BrandVersion?> activeBrand() => inner.activeBrand();

  @override
  Future<List<BrandVersion>> listVersions() => inner.listVersions();

  @override
  Future<BrandVersion> publish(BrandDraft draft, {required String actor}) async {
    final published = await inner.publish(draft, actor: actor);
    _remember(published);
    return published;
  }

  @override
  Future<BrandVersion> rollback(int version) async {
    final rolled = await inner.rollback(version);
    _remember(rolled);
    return rolled;
  }

  void _remember(BrandVersion version) {
    final brand = tenantBrandFromVersion(version);
    cache.write(brand);
    final target = notifier;
    if (target != null) target.value = brand;
  }
}
