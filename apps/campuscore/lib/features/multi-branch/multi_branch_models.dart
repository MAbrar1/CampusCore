List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

List<String> _stringList(Object? value) => <String>[
      if (value is List)
        for (final item in value)
          if (item != null) '$item',
    ];

int _intOf(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

/// Stale and reversal windows in hours for the multi-branch group.
class MultiBranchSettings {
  const MultiBranchSettings({this.staleAfterHours = 72, this.undoHours = 72});

  final int staleAfterHours;
  final int undoHours;

  factory MultiBranchSettings.fromJson(Map<String, Object?> json) => MultiBranchSettings(
        staleAfterHours: _intOf(json['staleAfterHours']),
        undoHours: _intOf(json['undoHours']),
      );
}

/// One setting area in the Branch Manager delegation matrix.
class DelegationRow {
  const DelegationRow({
    this.area = '',
    this.mode = 'admin_only',
    this.locked = false,
    this.lockedBy = '',
    this.lockedAt = '',
    this.updatedBy = '',
    this.updatedAt = '',
  });

  final String area;
  final String mode;
  final bool locked;
  final String lockedBy;
  final String lockedAt;
  final String updatedBy;
  final String updatedAt;

  bool get isDelegable => mode == 'delegable';

  factory DelegationRow.fromJson(Map<String, Object?> json) => DelegationRow(
        area: '${json['area'] ?? ''}',
        mode: '${json['mode'] ?? 'admin_only'}',
        locked: json['locked'] == true,
        lockedBy: '${json['lockedBy'] ?? ''}',
        lockedAt: '${json['lockedAt'] ?? ''}',
        updatedBy: '${json['updatedBy'] ?? ''}',
        updatedAt: '${json['updatedAt'] ?? ''}',
      );
}

/// One branch's figures with computed rates, health score, rank and risks.
class BranchComparison {
  const BranchComparison({
    this.branchId = '',
    this.branchName = '',
    this.asOfDate = '',
    this.syncedAt = '',
    this.activeStudents = 0,
    this.feeCollectedMinor = 0,
    this.feeExpectedMinor = 0,
    this.attendancePresent = 0,
    this.attendanceTotal = 0,
    this.cashInMinor = 0,
    this.expensesMinor = 0,
    this.collectionRateBps = 0,
    this.attendanceRateBps = 0,
    this.collectedPerStudentMinor = 0,
    this.healthScore = 0,
    this.stale = false,
    this.rank = 0,
    this.risks = const <String>[],
  });

  final String branchId;
  final String branchName;
  final String asOfDate;
  final String syncedAt;
  final int activeStudents;
  final int feeCollectedMinor;
  final int feeExpectedMinor;
  final int attendancePresent;
  final int attendanceTotal;
  final int cashInMinor;
  final int expensesMinor;
  final int collectionRateBps;
  final int attendanceRateBps;
  final int collectedPerStudentMinor;
  final int healthScore;
  final bool stale;
  final int rank;
  final List<String> risks;

  factory BranchComparison.fromJson(Map<String, Object?> json) => BranchComparison(
        branchId: '${json['branchId'] ?? ''}',
        branchName: '${json['branchName'] ?? ''}',
        asOfDate: '${json['asOfDate'] ?? ''}',
        syncedAt: '${json['syncedAt'] ?? ''}',
        activeStudents: _intOf(json['activeStudents']),
        feeCollectedMinor: _intOf(json['feeCollectedMinor']),
        feeExpectedMinor: _intOf(json['feeExpectedMinor']),
        attendancePresent: _intOf(json['attendancePresent']),
        attendanceTotal: _intOf(json['attendanceTotal']),
        cashInMinor: _intOf(json['cashInMinor']),
        expensesMinor: _intOf(json['expensesMinor']),
        collectionRateBps: _intOf(json['collectionRateBps']),
        attendanceRateBps: _intOf(json['attendanceRateBps']),
        collectedPerStudentMinor: _intOf(json['collectedPerStudentMinor']),
        healthScore: _intOf(json['healthScore']),
        stale: json['stale'] == true,
        rank: _intOf(json['rank']),
        risks: _stringList(json['risks']),
      );
}

/// Sums of the fresh branches only. Stale branches are listed separately.
class LiveTotals {
  const LiveTotals({
    this.freshBranches = 0,
    this.staleBranches = 0,
    this.excludedStale = const <String>[],
    this.activeStudents = 0,
    this.feeCollectedMinor = 0,
    this.feeExpectedMinor = 0,
    this.attendancePresent = 0,
    this.attendanceTotal = 0,
    this.cashInMinor = 0,
    this.expensesMinor = 0,
    this.collectionRateBps = 0,
    this.attendanceRateBps = 0,
    this.collectedPerStudentMinor = 0,
  });

  final int freshBranches;
  final int staleBranches;
  final List<String> excludedStale;
  final int activeStudents;
  final int feeCollectedMinor;
  final int feeExpectedMinor;
  final int attendancePresent;
  final int attendanceTotal;
  final int cashInMinor;
  final int expensesMinor;
  final int collectionRateBps;
  final int attendanceRateBps;
  final int collectedPerStudentMinor;

  factory LiveTotals.fromJson(Map<String, Object?> json) => LiveTotals(
        freshBranches: _intOf(json['freshBranches']),
        staleBranches: _intOf(json['staleBranches']),
        excludedStale: _stringList(json['excludedStale']),
        activeStudents: _intOf(json['activeStudents']),
        feeCollectedMinor: _intOf(json['feeCollectedMinor']),
        feeExpectedMinor: _intOf(json['feeExpectedMinor']),
        attendancePresent: _intOf(json['attendancePresent']),
        attendanceTotal: _intOf(json['attendanceTotal']),
        cashInMinor: _intOf(json['cashInMinor']),
        expensesMinor: _intOf(json['expensesMinor']),
        collectionRateBps: _intOf(json['collectionRateBps']),
        attendanceRateBps: _intOf(json['attendanceRateBps']),
        collectedPerStudentMinor: _intOf(json['collectedPerStudentMinor']),
      );
}

class BriefItem {
  const BriefItem({this.code = '', this.branchId = '', this.ref = ''});

  final String code;
  final String branchId;
  final String ref;

  factory BriefItem.fromJson(Map<String, Object?> json) => BriefItem(
        code: '${json['code'] ?? ''}',
        branchId: '${json['branchId'] ?? ''}',
        ref: '${json['ref'] ?? ''}',
      );
}

class PairLine {
  const PairLine({
    this.branchId = '',
    this.account = '',
    this.debitMinor = 0,
    this.creditMinor = 0,
  });

  final String branchId;
  final String account;
  final int debitMinor;
  final int creditMinor;

  factory PairLine.fromJson(Map<String, Object?> json) => PairLine(
        branchId: '${json['branchId'] ?? ''}',
        account: '${json['account'] ?? ''}',
        debitMinor: _intOf(json['debitMinor']),
        creditMinor: _intOf(json['creditMinor']),
      );
}

class TransferEvent {
  const TransferEvent({this.action = '', this.actor = '', this.branchId = '', this.detail = '', this.at = ''});

  final String action;
  final String actor;
  final String branchId;
  final String detail;
  final String at;

  factory TransferEvent.fromJson(Map<String, Object?> json) => TransferEvent(
        action: '${json['action'] ?? ''}',
        actor: '${json['actor'] ?? ''}',
        branchId: '${json['branchId'] ?? ''}',
        detail: '${json['detail'] ?? ''}',
        at: '${json['at'] ?? ''}',
      );
}

/// A student transfer with its paired ledger entries, moved history and
/// reversal record.
class BranchTransfer {
  const BranchTransfer({
    this.id = '',
    this.studentId = '',
    this.studentReference = '',
    this.fromBranchId = '',
    this.toBranchId = '',
    this.balanceMinor = 0,
    this.currency = '',
    this.reason = '',
    this.status = '',
    this.requestedBy = '',
    this.requestedAt = '',
    this.approvedBy = '',
    this.approvedAt = '',
    this.reversibleUntil = '',
    this.pairedEntries = const <PairLine>[],
    this.reversalEntries = const <PairLine>[],
    this.studentHistory = const <TransferEvent>[],
    this.reversedBy = '',
    this.reversedAt = '',
    this.reversalReason = '',
  });

  final String id;
  final String studentId;
  final String studentReference;
  final String fromBranchId;
  final String toBranchId;
  final int balanceMinor;
  final String currency;
  final String reason;
  final String status;
  final String requestedBy;
  final String requestedAt;
  final String approvedBy;
  final String approvedAt;
  final String reversibleUntil;
  final List<PairLine> pairedEntries;
  final List<PairLine> reversalEntries;
  final List<TransferEvent> studentHistory;
  final String reversedBy;
  final String reversedAt;
  final String reversalReason;

  factory BranchTransfer.fromJson(Map<String, Object?> json) => BranchTransfer(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        studentReference: '${json['studentReference'] ?? ''}',
        fromBranchId: '${json['fromBranchId'] ?? ''}',
        toBranchId: '${json['toBranchId'] ?? ''}',
        balanceMinor: _intOf(json['balanceMinor']),
        currency: '${json['currency'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        status: '${json['status'] ?? ''}',
        requestedBy: '${json['requestedBy'] ?? ''}',
        requestedAt: '${json['requestedAt'] ?? ''}',
        approvedBy: '${json['approvedBy'] ?? ''}',
        approvedAt: '${json['approvedAt'] ?? ''}',
        reversibleUntil: '${json['reversibleUntil'] ?? ''}',
        pairedEntries: [for (final row in _mapList(json['pairedEntries'])) PairLine.fromJson(row)],
        reversalEntries: [for (final row in _mapList(json['reversalEntries'])) PairLine.fromJson(row)],
        studentHistory: [for (final row in _mapList(json['studentHistory'])) TransferEvent.fromJson(row)],
        reversedBy: '${json['reversedBy'] ?? ''}',
        reversedAt: '${json['reversedAt'] ?? ''}',
        reversalReason: '${json['reversalReason'] ?? ''}',
      );
}

class InterBranchEntry {
  const InterBranchEntry({
    this.id = '',
    this.fromBranchId = '',
    this.toBranchId = '',
    this.amountMinor = 0,
    this.currency = '',
    this.description = '',
    this.status = '',
    this.requestedBy = '',
    this.requestedAt = '',
    this.approvedBy = '',
    this.approvedAt = '',
  });

  final String id;
  final String fromBranchId;
  final String toBranchId;
  final int amountMinor;
  final String currency;
  final String description;
  final String status;
  final String requestedBy;
  final String requestedAt;
  final String approvedBy;
  final String approvedAt;

  factory InterBranchEntry.fromJson(Map<String, Object?> json) => InterBranchEntry(
        id: '${json['id'] ?? ''}',
        fromBranchId: '${json['fromBranchId'] ?? ''}',
        toBranchId: '${json['toBranchId'] ?? ''}',
        amountMinor: _intOf(json['amountMinor']),
        currency: '${json['currency'] ?? ''}',
        description: '${json['description'] ?? ''}',
        status: '${json['status'] ?? ''}',
        requestedBy: '${json['requestedBy'] ?? ''}',
        requestedAt: '${json['requestedAt'] ?? ''}',
        approvedBy: '${json['approvedBy'] ?? ''}',
        approvedAt: '${json['approvedAt'] ?? ''}',
      );
}

class FeeHead {
  const FeeHead({this.code = '', this.label = '', this.amountMinor = 0, this.locked = false});

  final String code;
  final String label;
  final int amountMinor;
  final bool locked;

  factory FeeHead.fromJson(Map<String, Object?> json) => FeeHead(
        code: '${json['code'] ?? ''}',
        label: '${json['label'] ?? ''}',
        amountMinor: _intOf(json['amountMinor']),
        locked: json['locked'] == true,
      );
}

class OverrideHead {
  const OverrideHead({this.code = '', this.amountMinor = 0});

  final String code;
  final int amountMinor;

  factory OverrideHead.fromJson(Map<String, Object?> json) => OverrideHead(
        code: '${json['code'] ?? ''}',
        amountMinor: _intOf(json['amountMinor']),
      );
}

class BranchOverride {
  const BranchOverride({
    this.id = '',
    this.branchId = '',
    this.effectiveFrom = '',
    this.reason = '',
    this.heads = const <OverrideHead>[],
    this.createdBy = '',
    this.createdAt = '',
  });

  final String id;
  final String branchId;
  final String effectiveFrom;
  final String reason;
  final List<OverrideHead> heads;
  final String createdBy;
  final String createdAt;

  factory BranchOverride.fromJson(Map<String, Object?> json) => BranchOverride(
        id: '${json['id'] ?? ''}',
        branchId: '${json['branchId'] ?? ''}',
        effectiveFrom: '${json['effectiveFrom'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        heads: [for (final row in _mapList(json['heads'])) OverrideHead.fromJson(row)],
        createdBy: '${json['createdBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class FeeStructure {
  const FeeStructure({
    this.id = '',
    this.name = '',
    this.currency = '',
    this.effectiveFrom = '',
    this.status = '',
    this.version = 0,
    this.heads = const <FeeHead>[],
    this.overrides = const <BranchOverride>[],
    this.createdBy = '',
    this.createdAt = '',
    this.publishedBy = '',
    this.publishedAt = '',
  });

  final String id;
  final String name;
  final String currency;
  final String effectiveFrom;
  final String status;
  final int version;
  final List<FeeHead> heads;
  final List<BranchOverride> overrides;
  final String createdBy;
  final String createdAt;
  final String publishedBy;
  final String publishedAt;

  factory FeeStructure.fromJson(Map<String, Object?> json) => FeeStructure(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        currency: '${json['currency'] ?? ''}',
        effectiveFrom: '${json['effectiveFrom'] ?? ''}',
        status: '${json['status'] ?? ''}',
        version: _intOf(json['version']),
        heads: [for (final row in _mapList(json['heads'])) FeeHead.fromJson(row)],
        overrides: [for (final row in _mapList(json['overrides'])) BranchOverride.fromJson(row)],
        createdBy: '${json['createdBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
        publishedBy: '${json['publishedBy'] ?? ''}',
        publishedAt: '${json['publishedAt'] ?? ''}',
      );
}

class PairNet {
  const PairNet({this.fromBranchId = '', this.toBranchId = '', this.netMinor = 0});

  final String fromBranchId;
  final String toBranchId;
  final int netMinor;

  factory PairNet.fromJson(Map<String, Object?> json) => PairNet(
        fromBranchId: '${json['fromBranchId'] ?? ''}',
        toBranchId: '${json['toBranchId'] ?? ''}',
        netMinor: _intOf(json['netMinor']),
      );
}

class BranchPosition {
  const BranchPosition({
    this.branchId = '',
    this.receivableMinor = 0,
    this.payableMinor = 0,
    this.netMinor = 0,
  });

  final String branchId;
  final int receivableMinor;
  final int payableMinor;
  final int netMinor;

  factory BranchPosition.fromJson(Map<String, Object?> json) => BranchPosition(
        branchId: '${json['branchId'] ?? ''}',
        receivableMinor: _intOf(json['receivableMinor']),
        payableMinor: _intOf(json['payableMinor']),
        netMinor: _intOf(json['netMinor']),
      );
}

class ConsolidatedBooks {
  const ConsolidatedBooks({
    this.netted = const <PairNet>[],
    this.positions = const <BranchPosition>[],
    this.eliminationsMinor = 0,
    this.netGroupMinor = 0,
  });

  final List<PairNet> netted;
  final List<BranchPosition> positions;
  final int eliminationsMinor;
  final int netGroupMinor;

  factory ConsolidatedBooks.fromJson(Map<String, Object?> json) => ConsolidatedBooks(
        netted: [for (final row in _mapList(json['netted'])) PairNet.fromJson(row)],
        positions: [for (final row in _mapList(json['positions'])) BranchPosition.fromJson(row)],
        eliminationsMinor: _intOf(json['eliminationsMinor']),
        netGroupMinor: _intOf(json['netGroupMinor']),
      );
}

/// The multi-branch group overview.
class MultiBranchOverview {
  const MultiBranchOverview({
    this.generatedAt = '',
    this.settings = const MultiBranchSettings(),
    this.branches = const <BranchComparison>[],
    this.liveTotals = const LiveTotals(),
    this.league = const <String>[],
    this.brief = const <BriefItem>[],
    this.transfers = const <BranchTransfer>[],
    this.interBranch = const <InterBranchEntry>[],
    this.consolidated = const ConsolidatedBooks(),
    this.feeStructures = const <FeeStructure>[],
    this.delegationMatrix = const <DelegationRow>[],
    this.isEmpty = false,
  });

  final String generatedAt;
  final MultiBranchSettings settings;
  final List<BranchComparison> branches;
  final LiveTotals liveTotals;
  final List<String> league;
  final List<BriefItem> brief;
  final List<BranchTransfer> transfers;
  final List<InterBranchEntry> interBranch;
  final ConsolidatedBooks consolidated;
  final List<FeeStructure> feeStructures;
  final List<DelegationRow> delegationMatrix;
  final bool isEmpty;

  factory MultiBranchOverview.fromJson(Map<String, Object?> json) => MultiBranchOverview(
        generatedAt: '${json['generatedAt'] ?? ''}',
        settings: json['settings'] is Map
            ? MultiBranchSettings.fromJson(Map<String, Object?>.from(json['settings'] as Map))
            : const MultiBranchSettings(),
        branches: [for (final row in _mapList(json['branches'])) BranchComparison.fromJson(row)],
        liveTotals: json['liveTotals'] is Map
            ? LiveTotals.fromJson(Map<String, Object?>.from(json['liveTotals'] as Map))
            : const LiveTotals(),
        league: _stringList(json['league']),
        brief: [for (final row in _mapList(json['brief'])) BriefItem.fromJson(row)],
        transfers: [for (final row in _mapList(json['transfers'])) BranchTransfer.fromJson(row)],
        interBranch: [for (final row in _mapList(json['interBranch'])) InterBranchEntry.fromJson(row)],
        consolidated: json['consolidated'] is Map
            ? ConsolidatedBooks.fromJson(Map<String, Object?>.from(json['consolidated'] as Map))
            : const ConsolidatedBooks(),
        feeStructures: [for (final row in _mapList(json['feeStructures'])) FeeStructure.fromJson(row)],
        delegationMatrix: [for (final row in _mapList(json['delegationMatrix'])) DelegationRow.fromJson(row)],
        isEmpty: json['empty'] == true,
      );
}
