class SimulationItem {
  const SimulationItem({
    required this.breadCategoryName,
    required this.predictedUnitsSold,
    required this.simulatedDemand,
    required this.simulationMethod,
    required this.simulationSnapshot,
    required this.predictionMode,
    required this.confidence,
    required this.produced,
    required this.unitsSold,
    required this.lostSales,
    required this.leftover,
    required this.remainingUnallocatedLeftover,
    required this.salesPredictionError,
    required this.revenue,
    required this.ingredientCost,
    required this.grossProfit,
  });

  final String breadCategoryName;
  final int predictedUnitsSold;
  final int simulatedDemand;
  final String simulationMethod;
  final Map<String, dynamic>? simulationSnapshot;
  final String predictionMode;
  final double? confidence;
  final int produced;
  final int unitsSold;
  final int lostSales;
  final int leftover;
  final int remainingUnallocatedLeftover;
  final int salesPredictionError;
  final double revenue;
  final double ingredientCost;
  final double grossProfit;

  factory SimulationItem.fromJson(Map<String, dynamic> json) {
    const integers = [
      'predictedUnitsSold',
      'simulatedDemand',
      'produced',
      'unitsSold',
      'lostSales',
      'leftover',
      'remainingUnallocatedLeftover',
      'salesPredictionError',
    ];
    if (json['breadCategoryName'] is! String ||
        json['dataOrigin'] != 'SIMULATION_GENERATED' ||
        integers.any((key) => json[key] is! int) ||
        json['revenue'] is! num ||
        json['ingredientCost'] is! num ||
        json['grossProfit'] is! num) {
      throw const FormatException('Invalid simulation result.');
    }
    final mode = json['predictionMode'];
    final method = json['simulationMethod'];
    final snapshot = json['simulationSnapshot'];
    if ((method == 'PREDICTION_SCALED_V1' && snapshot != null) ||
        ((method == 'INDEPENDENT_BASELINE_V2' ||
                method == 'INDEPENDENT_CURRENT_WEATHER_V3') &&
            snapshot is! Map<String, dynamic>) ||
        (method != 'PREDICTION_SCALED_V1' &&
            method != 'INDEPENDENT_BASELINE_V2' &&
            method != 'INDEPENDENT_CURRENT_WEATHER_V3')) {
      throw const FormatException('Invalid simulation method.');
    }
    final confidence = json['confidence'];
    final modelVersionId = json['modelVersionId'];
    if ((mode == 'MODEL' &&
            (confidence is! num ||
                confidence < 0 ||
                confidence > 100 ||
                modelVersionId is! String)) ||
        (mode == 'COLD_START' &&
            (confidence != null || modelVersionId != null)) ||
        (mode != 'MODEL' && mode != 'COLD_START')) {
      throw const FormatException('Invalid simulation prediction context.');
    }
    return SimulationItem(
      breadCategoryName: json['breadCategoryName'] as String,
      predictedUnitsSold: json['predictedUnitsSold'] as int,
      simulatedDemand: json['simulatedDemand'] as int,
      simulationMethod: method as String,
      simulationSnapshot: snapshot as Map<String, dynamic>?,
      predictionMode: mode as String,
      confidence: (confidence as num?)?.toDouble(),
      produced: json['produced'] as int,
      unitsSold: json['unitsSold'] as int,
      lostSales: json['lostSales'] as int,
      leftover: json['leftover'] as int,
      remainingUnallocatedLeftover: json['remainingUnallocatedLeftover'] as int,
      salesPredictionError: json['salesPredictionError'] as int,
      revenue: (json['revenue'] as num).toDouble(),
      ingredientCost: (json['ingredientCost'] as num).toDouble(),
      grossProfit: (json['grossProfit'] as num).toDouble(),
    );
  }
}

class SimulationResult {
  const SimulationResult({required this.date, required this.items});
  final String date;
  final List<SimulationItem> items;

  // The API returns an empty items list until daily results are committed.
  bool isCompleteFor(String date) => this.date == date && items.isNotEmpty;

  factory SimulationResult.fromJson(Map<String, dynamic> json) {
    final items = json['items'];
    if (json['date'] is! String ||
        items is! List ||
        items.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid simulation response.');
    }
    return SimulationResult(
      date: json['date'] as String,
      items: items
          .map((item) => SimulationItem.fromJson(item as Map<String, dynamic>))
          .toList(),
    );
  }
}
