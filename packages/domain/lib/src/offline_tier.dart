enum OfflineTier { t1, t2, t3 }

extension OfflineTierRules on OfflineTier {
  bool get supportsLocalWrite => this == OfflineTier.t1;
  bool get mayQueueIntent => this == OfflineTier.t1 || this == OfflineTier.t2;
  bool get requiresNetwork => this == OfflineTier.t3;
}
