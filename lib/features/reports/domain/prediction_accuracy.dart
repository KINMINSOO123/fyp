class AccuracySample {
  const AccuracySample({
    required this.fromDate,
    this.toDate,
    required this.sampleCount,
    required this.mae,
  });

  final String fromDate;
  final String? toDate;
  final int sampleCount;
  final double? mae;

  factory AccuracySample.fromJson(
    Map<String, dynamic> json, {
    bool monthly = false,
  }) {
    final from = json[monthly ? 'month' : 'fromDate'];
    final to = json['toDate'];
    final count = json['sampleCount'];
    final mae = json['mae'];
    if (from is! String ||
        DateTime.tryParse(from) == null ||
        (!monthly && (to is! String || DateTime.tryParse(to) == null)) ||
        count is! int ||
        count < 0 ||
        (count == 0 ? mae != null : mae is! num || !mae.isFinite || mae < 0)) {
      throw const FormatException('Invalid prediction accuracy response.');
    }
    return AccuracySample(
      fromDate: from,
      toDate: monthly ? null : to as String,
      sampleCount: count,
      mae: (mae as num?)?.toDouble(),
    );
  }
}

class AccuracyComparison {
  const AccuracyComparison({required this.selected, required this.previous});

  final AccuracySample selected;
  final AccuracySample previous;
}
