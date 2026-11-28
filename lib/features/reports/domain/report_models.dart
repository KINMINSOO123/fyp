class ReportCategory {
  const ReportCategory({required this.id, required this.name});
  final String id;
  final String name;

  factory ReportCategory.fromJson(Map<String, dynamic> json) {
    if (json['id'] is! String || json['name'] is! String) {
      throw const FormatException('Invalid report category.');
    }
    return ReportCategory(
      id: json['id'] as String,
      name: json['name'] as String,
    );
  }
}

class ReportFilters {
  const ReportFilters({
    required this.period,
    required this.fromDate,
    required this.toDate,
    required this.breadCategoryId,
  });
  final String period;
  final String fromDate;
  final String toDate;
  final String? breadCategoryId;

  factory ReportFilters.fromJson(Map<String, dynamic> json) {
    if (json['period'] is! String ||
        json['fromDate'] is! String ||
        json['toDate'] is! String ||
        (json['breadCategoryId'] != null &&
            json['breadCategoryId'] is! String)) {
      throw const FormatException('Invalid report filters.');
    }
    return ReportFilters(
      period: json['period'] as String,
      fromDate: json['fromDate'] as String,
      toDate: json['toDate'] as String,
      breadCategoryId: json['breadCategoryId'] as String?,
    );
  }
}

num _number(Map<String, dynamic> json, String name) {
  final value = json[name];
  if (value is! num || !value.isFinite) {
    throw FormatException('Invalid report $name.');
  }
  return value;
}

num? _rate(Map<String, dynamic> json, String name) {
  final value = json[name];
  if (value == null) return null;
  if (value is! num || !value.isFinite) {
    throw FormatException('Invalid report $name.');
  }
  return value;
}

class ReportTotals {
  const ReportTotals({
    required this.resultCount,
    required this.predictedUnitsSold,
    required this.produced,
    required this.unitsSold,
    required this.lostSales,
    required this.estimatedDemand,
    required this.leftover,
    required this.donated,
    required this.wasted,
    required this.remainingUnallocated,
    required this.salesPredictionError,
    required this.revenue,
    required this.ingredientCost,
    required this.grossProfit,
    required this.leftoverRatePct,
    required this.discardedWasteRatePct,
    required this.salesFulfilmentPct,
    required this.grossProfitMarginPct,
  });
  final num resultCount, predictedUnitsSold, produced, unitsSold, lostSales;
  final num estimatedDemand, leftover, donated, wasted, remainingUnallocated;
  final num salesPredictionError, revenue, ingredientCost, grossProfit;
  final num? leftoverRatePct, discardedWasteRatePct, salesFulfilmentPct;
  final num? grossProfitMarginPct;

  factory ReportTotals.fromJson(Map<String, dynamic> json) => ReportTotals(
    resultCount: _number(json, 'resultCount'),
    predictedUnitsSold: _number(json, 'predictedUnitsSold'),
    produced: _number(json, 'produced'),
    unitsSold: _number(json, 'unitsSold'),
    lostSales: _number(json, 'lostSales'),
    estimatedDemand: _number(json, 'estimatedDemand'),
    leftover: _number(json, 'leftover'),
    donated: _number(json, 'donated'),
    wasted: _number(json, 'wasted'),
    remainingUnallocated: _number(json, 'remainingUnallocated'),
    salesPredictionError: _number(json, 'salesPredictionError'),
    revenue: _number(json, 'revenue'),
    ingredientCost: _number(json, 'ingredientCost'),
    grossProfit: _number(json, 'grossProfit'),
    leftoverRatePct: _rate(json, 'leftoverRatePct'),
    discardedWasteRatePct: _rate(json, 'discardedWasteRatePct'),
    salesFulfilmentPct: _rate(json, 'salesFulfilmentPct'),
    grossProfitMarginPct: _rate(json, 'grossProfitMarginPct'),
  );
}

class ReportRow {
  const ReportRow({
    required this.date,
    required this.breadCategoryName,
    required this.dataOrigin,
    required this.simulationMethod,
    required this.forecastHorizon,
    required this.predictedUnitsSold,
    required this.produced,
    required this.unitsSold,
    required this.leftover,
    this.lostSales,
    required this.donated,
    required this.wasted,
    required this.completedDonated,
    required this.trendToAllocate,
    required this.unfinishedDonationUnits,
    required this.salesPredictionError,
    required this.revenue,
    required this.ingredientCost,
    required this.grossProfit,
    required this.evaluationDataOrigin,
    required this.evaluationUnitsSold,
    required this.evaluationPredictionError,
  });
  final String date, breadCategoryName, dataOrigin, simulationMethod;
  final String forecastHorizon;
  final num predictedUnitsSold, produced, unitsSold, leftover, donated, wasted;
  final num? lostSales;
  final num completedDonated, trendToAllocate, unfinishedDonationUnits;
  final num salesPredictionError, revenue, ingredientCost, grossProfit;
  final String? evaluationDataOrigin;
  final num? evaluationUnitsSold, evaluationPredictionError;

  factory ReportRow.fromJson(Map<String, dynamic> json) {
    if (json['date'] is! String ||
        json['breadCategoryName'] is! String ||
        json['dataOrigin'] != 'SIMULATION_GENERATED' ||
        json['simulationMethod'] is! String ||
        (json['forecastHorizon'] != null &&
            json['forecastHorizon'] != 'NEXT_DAY' &&
            json['forecastHorizon'] != 'SAME_DAY') ||
        (json['evaluationDataOrigin'] != null &&
            !const [
              'ACTUAL_TRANSACTION',
              'IMPORTED_HISTORICAL',
              'SIMULATION_GENERATED',
            ].contains(json['evaluationDataOrigin'])) ||
        (json['evaluationUnitsSold'] == null) !=
            (json['evaluationDataOrigin'] == null) ||
        (json['evaluationPredictionError'] == null) !=
            (json['evaluationDataOrigin'] == null)) {
      throw const FormatException('Invalid report row.');
    }
    final row = ReportRow(
      date: json['date'] as String,
      breadCategoryName: json['breadCategoryName'] as String,
      dataOrigin: json['dataOrigin'] as String,
      simulationMethod: json['simulationMethod'] as String,
      forecastHorizon: json['forecastHorizon'] as String? ?? 'NEXT_DAY',
      predictedUnitsSold: _number(json, 'predictedUnitsSold'),
      produced: _number(json, 'produced'),
      unitsSold: _number(json, 'unitsSold'),
      leftover: _number(json, 'leftover'),
      lostSales: json['lostSales'] == null ? null : _number(json, 'lostSales'),
      donated: _number(json, 'donated'),
      wasted: _number(json, 'wasted'),
      completedDonated: _number(json, 'completedDonated'),
      trendToAllocate: _number(json, 'trendToAllocate'),
      unfinishedDonationUnits: _number(json, 'unfinishedDonationUnits'),
      salesPredictionError: _number(json, 'salesPredictionError'),
      revenue: _number(json, 'revenue'),
      ingredientCost: _number(json, 'ingredientCost'),
      grossProfit: _number(json, 'grossProfit'),
      evaluationDataOrigin: json['evaluationDataOrigin'] as String?,
      evaluationUnitsSold: json['evaluationUnitsSold'] == null
          ? null
          : _number(json, 'evaluationUnitsSold'),
      evaluationPredictionError: json['evaluationPredictionError'] == null
          ? null
          : _number(json, 'evaluationPredictionError'),
    );
    if (row.leftover != row.produced - row.unitsSold ||
        row.leftover != row.completedDonated + row.wasted +
            row.trendToAllocate ||
        row.unfinishedDonationUnits != row.donated - row.completedDonated ||
        row.trendToAllocate < 0 || row.completedDonated < 0 ||
        row.unfinishedDonationUnits < 0) {
      throw const FormatException('Waste trend quantities do not reconcile.');
    }
    return row;
  }
}

class DailyRecordsPage {
  const DailyRecordsPage({required this.page, required this.hasMore, required this.rows});

  final int page;
  final bool hasMore;
  final List<ReportRow> rows;

  factory DailyRecordsPage.fromJson(Map<String, dynamic> json) {
    final page = json['page'];
    final hasMore = json['hasMore'];
    final rows = json['rows'];
    if (page is! int || page < 1 || hasMore is! bool || rows is! List ||
        rows.any((row) => row is! Map<String, dynamic>)) {
      throw const FormatException('Invalid daily records response.');
    }
    return DailyRecordsPage(
      page: page,
      hasMore: hasMore,
      rows: [
        for (final row in rows) ReportRow.fromJson(row as Map<String, dynamic>),
      ],
    );
  }
}

class BakeryReport {
  const BakeryReport({
    required this.filters,
    required this.totals,
    required this.rows,
    required this.generatedAt,
    this.disposalByReason = const [],
    required this.suggestedActions,
    this.planningComparison,
  });
  final ReportFilters filters;
  final ReportTotals totals;
  final List<ReportRow> rows;
  final String generatedAt;
  final List<DisposalReasonTotal> disposalByReason;
  final SuggestionResult suggestedActions;
  final PlanningComparison? planningComparison;

  factory BakeryReport.fromJson(Map<String, dynamic> json) {
    if (json['filters'] is! Map<String, dynamic> ||
        json['totals'] is! Map<String, dynamic> ||
        json['rows'] is! List ||
        json['generatedAt'] is! String ||
        json['sourceLabel'] != 'SIMULATED_OPERATIONAL_RESULTS') {
      throw const FormatException('Invalid report response.');
    }
    final rawRows = json['rows'] as List;
    if (rawRows.any((row) => row is! Map<String, dynamic>)) {
      throw const FormatException('Invalid report rows.');
    }
    return BakeryReport(
      filters: ReportFilters.fromJson(json['filters'] as Map<String, dynamic>),
      totals: ReportTotals.fromJson(json['totals'] as Map<String, dynamic>),
      rows: rawRows
          .map((row) => ReportRow.fromJson(row as Map<String, dynamic>))
          .toList(),
      generatedAt: json['generatedAt'] as String,
      disposalByReason: (json['disposalByReason'] as List? ?? const [])
          .map(
            (item) =>
                DisposalReasonTotal.fromJson(item as Map<String, dynamic>),
          )
          .toList(),
      suggestedActions: SuggestionResult.fromJson(
        json['suggestedActions'] as Map<String, dynamic>),
      planningComparison: json['planningComparison'] is Map<String, dynamic>
          ? PlanningComparison.fromJson(
              json['planningComparison'] as Map<String, dynamic>) : null,
    );
  }
}

class PlanningComparison {
  const PlanningComparison({required this.status, required this.pairs,
    required this.categories, required this.modelSurplus,
    required this.meanSurplus, required this.modelLostSales,
    required this.meanLostSales, required this.demandUnits,
    required this.importedProxyPairs, required this.excluded});
  final String status;
  final int pairs, categories, modelSurplus, meanSurplus,
      modelLostSales, meanLostSales, demandUnits, importedProxyPairs;
  final Map<String, dynamic> excluded;

  factory PlanningComparison.fromJson(Map<String, dynamic> json) {
    int count(String key) {
      final value = json[key];
      if (value is! int || value < 0) {
        throw const FormatException('Invalid planning comparison.');
      }
      return value;
    }
    if (!const ['MATCHES', 'NO_MATCH'].contains(json['status']) ||
        json['excluded'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid planning comparison.');
    }
    return PlanningComparison(status: json['status'] as String,
      pairs: count('pairedCategoryDays'), categories: count('categoryCount'),
      modelSurplus: count('modelSurplus'),
      meanSurplus: count('historicalMeanSurplus'),
      modelLostSales: count('modelLostSales'),
      meanLostSales: count('historicalMeanLostSales'),
      demandUnits: count('demandUnits'),
      importedProxyPairs: count('importedProxyPairs'),
      excluded: json['excluded'] as Map<String, dynamic>);
  }
}

class SuggestedAction {
  const SuggestedAction({required this.kind, required this.title,
    required this.evidence, required this.why, required this.actionLabel,
    required this.details, this.breadCategoryName, this.affectedUnits});
  final int? affectedUnits;
  final String kind, title, evidence, why, actionLabel;
  final List<(String, String)> details;
  final String? breadCategoryName;

  factory SuggestedAction.fromJson(Map<String, dynamic> json) {
    final rawDetails = json['details'];
    if (json['kind'] is! String || (json['kind'] as String).trim().isEmpty ||
        json['title'] is! String || json['evidence'] is! String ||
        json['why'] is! String || json['actionLabel'] is! String ||
        (json['breadCategoryName'] != null &&
            json['breadCategoryName'] is! String) ||
        rawDetails is! List) {
      throw const FormatException('Invalid suggested action.');
    }
    return SuggestedAction(
      kind: json['kind'] as String,
      affectedUnits: json['affectedUnits'] is int ? json['affectedUnits'] as int : null,
      title: json['title'] as String,
      evidence: json['evidence'] as String,
      why: json['why'] as String,
      actionLabel: json['actionLabel'] as String,
      breadCategoryName: json['breadCategoryName'] as String?,
      details: rawDetails.map<(String, String)>((item) {
        if (item is! Map<String, dynamic> || item['label'] is! String ||
            item['value'] is! String) {
          throw const FormatException('Invalid action detail.');
        }
        return (item['label'] as String, item['value'] as String);
      }).toList(),
    );
  }
}

class TodayTaskSet {
  const TodayTaskSet({required this.date, required this.status,
    required this.actions, this.nextBoundaryAt,
    this.hasUnverifiedBread = false});
  final String date, status;
  final List<SuggestedAction> actions;
  final DateTime? nextBoundaryAt;
  final bool hasUnverifiedBread;

  factory TodayTaskSet.fromJson(Map<String, dynamic> json) {
    final date = json['date'];
    final status = json['status'];
    final raw = json['actions'];
    final boundary = json['nextBoundaryAt'];
    if (date is! String || DateTime.tryParse(date) == null ||
        !const ['NO_COMPLETED_RESULTS', 'NO_ACTIONS',
          'ELIGIBILITY_UNVERIFIED', 'MATCHES'].contains(status) ||
        raw is! List || raw.any((item) => item is! Map<String, dynamic>) ||
        (json['hasUnverifiedBread'] != null &&
          json['hasUnverifiedBread'] is! bool) ||
        (boundary != null && (boundary is! String ||
          DateTime.tryParse(boundary) == null))) {
      throw const FormatException('Invalid today actions.');
    }
    return TodayTaskSet(date: date, status: status as String,
      actions: raw.map((item) =>
        SuggestedAction.fromJson(item as Map<String, dynamic>)).toList(),
      hasUnverifiedBread: json['hasUnverifiedBread'] == true,
      nextBoundaryAt: boundary == null ? null : DateTime.parse(boundary as String));
  }
}

class SuggestionResult {
  const SuggestionResult(this.status, this.actions);
  final String status;
  final List<SuggestedAction> actions;
  factory SuggestionResult.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final raw = json['actions'];
    if (!const ['NO_COMPLETED_RESULTS', 'INSUFFICIENT_HISTORY',
              'MISSING_LOST_SALES', 'NO_MATCH', 'NO_ACTIONS', 'MATCHES',
              'UNAVAILABLE'].contains(status) || raw is! List ||
        raw.length > 3) {
      throw const FormatException('Invalid suggested actions.');
    }
    return SuggestionResult(status as String, raw.map((item) =>
      SuggestedAction.fromJson(item as Map<String, dynamic>)).toList());
  }
}

class DisposalEvidenceRecord {
  const DisposalEvidenceRecord({
    required this.categoryName,
    required this.resultDate,
    required this.disposalDate,
    required this.quantity,
    this.notes,
  });

  final String categoryName, resultDate, disposalDate;
  final int quantity;
  final String? notes;

  factory DisposalEvidenceRecord.fromJson(Map<String, dynamic> json) {
    final category = json['categoryName'];
    final date = json['resultDate'];
    final disposal = json['disposalDate'];
    final quantity = json['quantity'];
    final notes = json['notes'];
    if (category is! String || date is! String || disposal is! String ||
        DateTime.tryParse(date) == null || DateTime.tryParse(disposal) == null ||
        quantity is! int || quantity <= 0 || (notes != null && notes is! String)) {
      throw const FormatException('Invalid disposal evidence record.');
    }
    return DisposalEvidenceRecord(
      categoryName: category, resultDate: date, disposalDate: disposal,
      quantity: quantity, notes: notes as String?,
    );
  }
}

class DisposalReasonTotal {
  const DisposalReasonTotal(this.label, this.quantity, {this.reasonCode});
  final String label;
  final int quantity;
  final String? reasonCode;
  factory DisposalReasonTotal.fromJson(Map<String, dynamic> json) {
    if (json['label'] is! String || json['quantity'] is! num) {
      throw const FormatException('Invalid disposal breakdown.');
    }
    return DisposalReasonTotal(
      json['label'] as String,
      (json['quantity'] as num).toInt(),
      reasonCode: json['reasonCode'] as String?,
    );
  }
}
