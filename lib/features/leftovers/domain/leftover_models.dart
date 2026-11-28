class LeftoverRow {
  const LeftoverRow({
    required this.dailyResultId,
    required this.breadCategoryName,
    required this.leftover,
    required this.donated,
    this.reserved = 0,
    required this.wasted,
    required this.remainingUnallocated,
  });
  final String dailyResultId;
  final String breadCategoryName;
  final int leftover;
  final int donated;
  final int reserved;
  final int wasted;
  final int remainingUnallocated;

  factory LeftoverRow.fromJson(Map<String, dynamic> json) {
    if (json['dailyResultId'] is! String ||
        json['breadCategoryName'] is! String ||
        json['dataOrigin'] != 'SIMULATION_GENERATED' ||
        json['leftover'] is! int ||
        json['donated'] is! int ||
        json['wasted'] is! int ||
        json['remainingUnallocated'] is! int) {
      throw const FormatException('Invalid leftover result.');
    }
    final leftover = json['leftover'] as int;
    final donated = json['donated'] as int;
    final reserved = json['reservedForHandover'] as int? ?? 0;
    if (reserved < 0 || reserved > donated) {
      throw const FormatException('Invalid donation balance.');
    }
    final wasted = json['wasted'] as int;
    final remaining = json['remainingUnallocated'] as int;
    if (leftover < 0 ||
        donated < 0 ||
        wasted < 0 ||
        remaining < 0 ||
        leftover != donated + wasted + remaining) {
      throw const FormatException('Leftover quantities do not reconcile.');
    }
    return LeftoverRow(
      dailyResultId: json['dailyResultId'] as String,
      breadCategoryName: json['breadCategoryName'] as String,
      leftover: leftover,
      donated: donated - reserved,
      reserved: reserved,
      wasted: wasted,
      remainingUnallocated: remaining,
    );
  }
}

class LeftoverDay {
  const LeftoverDay({
    required this.date,
    required this.bakeryToday,
    required this.items,
    this.nextBoundaryAt,
  });
  final String date;
  final String bakeryToday;
  final DateTime? nextBoundaryAt;
  final List<LeftoverRow> items;
  bool get allocationOpen => date == bakeryToday;
  factory LeftoverDay.fromJson(Map<String, dynamic> json) {
    final items = json['items'];
    if (json['date'] is! String ||
        json['bakeryToday'] is! String ||
        (json['nextBoundaryAt'] != null &&
            (json['nextBoundaryAt'] is! String ||
                DateTime.tryParse(json['nextBoundaryAt'] as String) == null)) ||
        items is! List ||
        items.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid leftover list.');
    }
    return LeftoverDay(
      date: json['date'] as String,
      bakeryToday: json['bakeryToday'] as String,
      nextBoundaryAt: json['nextBoundaryAt'] == null
          ? null
          : DateTime.parse(json['nextBoundaryAt'] as String),
      items: items
          .map((item) => LeftoverRow.fromJson(item as Map<String, dynamic>))
          .toList(),
    );
  }
}

class WasteRow {
  const WasteRow({
    this.createdAt,
    required this.dailyResultId,
    required this.quantity,
    required this.reason,
    this.notes,
  });
  final String dailyResultId;
  final int quantity;
  final String reason;
  final DateTime? createdAt;
  final String? notes;
  factory WasteRow.fromJson(Map<String, dynamic> json) {
    const labels = {
      'OVERPRODUCTION': 'Overproduction',
      'EXPIRED': 'Expired',
      'QUALITY_ISSUE': 'Quality issue',
      'DAMAGED': 'Damaged',
      'OTHER': 'Other',
      'UNALLOCATED_AT_CUTOFF': 'End-of-day unsold bread',
    };
    if (json['dailyResultId'] is! String ||
        json['quantity'] is! int ||
        json['quantity'] <= 0) {
      throw const FormatException('Invalid disposal record.');
    }
    final code = json['reasonCode'];
    final legacy = json['legacyReason'];
    return WasteRow(
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
      dailyResultId: json['dailyResultId'] as String,
      quantity: json['quantity'] as int,
      reason: code == null
          ? (legacy is String ? legacy : 'Legacy / Unclassified')
          : labels[code] ?? 'Legacy / Unclassified',
      notes: json['notes'] as String?,
    );
  }
}

class CharityPartner {
  const CharityPartner({
    required this.id,
    required this.name,
    required this.contactInfo,
    required this.isActive,
  });
  final String id;
  final String name;
  final String? contactInfo;
  final bool isActive;
  factory CharityPartner.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! String ||
        json['name'] is! String ||
        json['isActive'] is! bool ||
        (json['contactInfo'] != null && json['contactInfo'] is! String)) {
      throw const FormatException('Invalid charity partner.');
    }
    return CharityPartner(
      id: json['id'] as String,
      name: json['name'] as String,
      contactInfo: json['contactInfo'] as String?,
      isActive: json['isActive'] as bool,
    );
  }
}

class DonationRow {
  const DonationRow({
    this.dailyResultId,
    this.createdAt,
    required this.id,
    required this.charityPartnerName,
    required this.quantity,
    required this.status,
  });
  final String id;
  final String charityPartnerName;
  final String? dailyResultId;
  final DateTime? createdAt;
  final int quantity;
  final String status;
  factory DonationRow.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! String ||
        json['quantity'] is! int ||
        json['quantity'] <= 0 ||
        json['status'] is! String ||
        json['charityPartnerName'] is! String) {
      throw const FormatException('Invalid donation record.');
    }
    return DonationRow(
      dailyResultId: json['dailyResultId'] as String?,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
      id: json['id'] as String,
      charityPartnerName: json['charityPartnerName'] as String,
      quantity: json['quantity'] as int,
      status: json['status'] as String,
    );
  }
}
