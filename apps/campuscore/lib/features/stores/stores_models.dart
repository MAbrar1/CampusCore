int _asInt(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

List<String> _stringList(Object? value) => <String>[
      if (value is List)
        for (final item in value)
          if (item != null && '$item'.trim().isNotEmpty) '$item',
    ];

class StoreSupplier {
  const StoreSupplier({required this.id, required this.name, this.contact = ''});

  final String id;
  final String name;
  final String contact;

  factory StoreSupplier.fromJson(Map<String, Object?> json) =>
      StoreSupplier(id: '${json['id'] ?? ''}', name: '${json['name'] ?? ''}', contact: '${json['contact'] ?? ''}');
}

class StoreItem {
  const StoreItem({
    required this.id,
    required this.barcode,
    required this.name,
    required this.category,
    required this.unitPricePaisa,
    this.costPaisa = 0,
    this.reorderLevel = 0,
    this.supplierId = '',
    this.active = true,
    this.stockQty = 0,
    this.reservedQty = 0,
  });

  final String id;
  final String barcode;
  final String name;
  final String category;
  final int unitPricePaisa;
  final int costPaisa;
  final int reorderLevel;
  final String supplierId;
  final bool active;
  final int stockQty;
  final int reservedQty;

  int get availableQty => stockQty - reservedQty;

  factory StoreItem.fromJson(Map<String, Object?> json) => StoreItem(
        id: '${json['id'] ?? ''}',
        barcode: '${json['barcode'] ?? ''}',
        name: '${json['name'] ?? ''}',
        category: '${json['category'] ?? ''}',
        unitPricePaisa: _asInt(json['unitPricePaisa']),
        costPaisa: _asInt(json['costPaisa']),
        reorderLevel: _asInt(json['reorderLevel']),
        supplierId: '${json['supplierId'] ?? ''}',
        active: json['active'] != false,
        stockQty: _asInt(json['stockQty']),
        reservedQty: _asInt(json['reservedQty']),
      );
}

class StoreSale {
  const StoreSale({
    required this.id,
    required this.itemId,
    required this.qty,
    required this.unitPricePaisa,
    required this.totalPaisa,
    this.counterCode = '',
    this.override = false,
    this.overrideReason = '',
    this.actor = '',
    this.createdAt = '',
  });

  final String id;
  final String itemId;
  final int qty;
  final int unitPricePaisa;
  final int totalPaisa;
  final String counterCode;
  final bool override;
  final String overrideReason;
  final String actor;
  final String createdAt;

  factory StoreSale.fromJson(Map<String, Object?> json) => StoreSale(
        id: '${json['id'] ?? ''}',
        itemId: '${json['itemId'] ?? ''}',
        qty: _asInt(json['qty']),
        unitPricePaisa: _asInt(json['unitPricePaisa']),
        totalPaisa: _asInt(json['totalPaisa']),
        counterCode: '${json['counterCode'] ?? ''}',
        override: json['override'] == true,
        overrideReason: '${json['overrideReason'] ?? ''}',
        actor: '${json['actor'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class StoreOrder {
  const StoreOrder({
    required this.id,
    required this.kind,
    required this.studentId,
    required this.guardianId,
    required this.itemId,
    required this.slot,
    required this.qty,
    required this.unitPricePaisa,
    this.menuEntryId = '',
    this.size = '',
    this.status = 'reserved',
    this.createdAt = '',
    this.collectedAt = '',
  });

  final String id;
  final String kind;
  final String studentId;
  final String guardianId;
  final String itemId;
  final String menuEntryId;
  final String size;
  final String slot;
  final int qty;
  final int unitPricePaisa;
  final String status;
  final String createdAt;
  final String collectedAt;

  bool get isReserved => status == 'reserved';

  factory StoreOrder.fromJson(Map<String, Object?> json) => StoreOrder(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        itemId: '${json['itemId'] ?? ''}',
        menuEntryId: '${json['menuEntryId'] ?? ''}',
        size: '${json['size'] ?? ''}',
        slot: '${json['slot'] ?? ''}',
        qty: _asInt(json['qty']),
        unitPricePaisa: _asInt(json['unitPricePaisa']),
        status: '${json['status'] ?? 'reserved'}',
        createdAt: '${json['createdAt'] ?? ''}',
        collectedAt: '${json['collectedAt'] ?? ''}',
      );
}

class StoreMenuEntry {
  const StoreMenuEntry({required this.id, required this.day, required this.itemId, this.allergens = const <String>[]});

  final String id;
  final String day;
  final String itemId;
  final List<String> allergens;

  factory StoreMenuEntry.fromJson(Map<String, Object?> json) => StoreMenuEntry(
        id: '${json['id'] ?? ''}',
        day: '${json['day'] ?? ''}',
        itemId: '${json['itemId'] ?? ''}',
        allergens: _stringList(json['allergens']),
      );
}

class StoreAllergy {
  const StoreAllergy({required this.id, required this.studentId, required this.guardianId, required this.allergen});

  final String id;
  final String studentId;
  final String guardianId;
  final String allergen;

  factory StoreAllergy.fromJson(Map<String, Object?> json) => StoreAllergy(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        allergen: '${json['allergen'] ?? ''}',
      );
}

class StoreWalletEntry {
  const StoreWalletEntry({
    required this.id,
    required this.studentId,
    required this.kind,
    required this.amountPaisa,
    this.reason = '',
    this.createdAt = '',
  });

  final String id;
  final String studentId;
  final String kind;
  final int amountPaisa;
  final String reason;
  final String createdAt;

  factory StoreWalletEntry.fromJson(Map<String, Object?> json) => StoreWalletEntry(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        amountPaisa: _asInt(json['amountPaisa']),
        reason: '${json['reason'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class StoreWalletAccount {
  const StoreWalletAccount({
    required this.studentId,
    required this.balancePaisa,
    required this.dailyLimitPaisa,
    required this.spentTodayPaisa,
  });

  final String studentId;
  final int balancePaisa;
  final int dailyLimitPaisa;
  final int spentTodayPaisa;

  factory StoreWalletAccount.fromJson(Map<String, Object?> json) => StoreWalletAccount(
        studentId: '${json['studentId'] ?? ''}',
        balancePaisa: _asInt(json['balancePaisa']),
        dailyLimitPaisa: _asInt(json['dailyLimitPaisa']),
        spentTodayPaisa: _asInt(json['spentTodayPaisa']),
      );
}

class StoreReorderSuggestion {
  const StoreReorderSuggestion({
    required this.id,
    required this.itemId,
    required this.status,
    required this.suggestedQty,
  });

  final String id;
  final String itemId;
  final String status;
  final int suggestedQty;

  bool get isOpen => status == 'open';

  factory StoreReorderSuggestion.fromJson(Map<String, Object?> json) => StoreReorderSuggestion(
        id: '${json['id'] ?? ''}',
        itemId: '${json['itemId'] ?? ''}',
        status: '${json['status'] ?? 'open'}',
        suggestedQty: _asInt(json['suggestedQty']),
      );
}

class StoresOverview {
  const StoresOverview({
    this.suppliers = const <StoreSupplier>[],
    this.items = const <StoreItem>[],
    this.sales = const <StoreSale>[],
    this.orders = const <StoreOrder>[],
    this.menu = const <StoreMenuEntry>[],
    this.allergies = const <StoreAllergy>[],
    this.wallet = const <StoreWalletEntry>[],
    this.accounts = const <StoreWalletAccount>[],
    this.reorders = const <StoreReorderSuggestion>[],
    this.auditCount = 0,
  });

  final List<StoreSupplier> suppliers;
  final List<StoreItem> items;
  final List<StoreSale> sales;
  final List<StoreOrder> orders;
  final List<StoreMenuEntry> menu;
  final List<StoreAllergy> allergies;
  final List<StoreWalletEntry> wallet;
  final List<StoreWalletAccount> accounts;
  final List<StoreReorderSuggestion> reorders;
  final int auditCount;

  factory StoresOverview.fromJson(Map<String, Object?> json) => StoresOverview(
        suppliers: [for (final item in _mapList(json['suppliers'])) StoreSupplier.fromJson(item)],
        items: [for (final item in _mapList(json['items'])) StoreItem.fromJson(item)],
        sales: [for (final item in _mapList(json['sales'])) StoreSale.fromJson(item)],
        orders: [for (final item in _mapList(json['orders'])) StoreOrder.fromJson(item)],
        menu: [for (final item in _mapList(json['menu'])) StoreMenuEntry.fromJson(item)],
        allergies: [for (final item in _mapList(json['allergies'])) StoreAllergy.fromJson(item)],
        wallet: [for (final item in _mapList(json['wallet'])) StoreWalletEntry.fromJson(item)],
        accounts: [for (final item in _mapList(json['accounts'])) StoreWalletAccount.fromJson(item)],
        reorders: [for (final item in _mapList(json['reorders'])) StoreReorderSuggestion.fromJson(item)],
        auditCount: _asInt(json['auditCount']),
      );
}
