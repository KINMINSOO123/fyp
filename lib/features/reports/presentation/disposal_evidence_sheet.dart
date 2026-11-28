import 'package:flutter/material.dart';

import '../data/report_service.dart';
import '../domain/report_models.dart';
import 'report_quantity_chart.dart';

class DisposalEvidenceSheet extends StatefulWidget {
  const DisposalEvidenceSheet({
    required this.gateway,
    required this.filters,
    required this.categoryName,
    required this.reason,
    required this.label,
    super.key,
  });

  final ReportGateway gateway;
  final ReportFilters filters;
  final String categoryName, reason, label;

  @override
  State<DisposalEvidenceSheet> createState() => _DisposalEvidenceSheetState();
}

class _DisposalEvidenceSheetState extends State<DisposalEvidenceSheet> {
  late Future<List<DisposalEvidenceRecord>> _records;

  @override
  void initState() {
    super.initState();
    _records = _load();
  }

  Future<List<DisposalEvidenceRecord>> _load() async =>
      widget.gateway.getDisposalEvidence(widget.filters, widget.reason);

  @override
  Widget build(BuildContext context) {
    final from = shortReportDate(widget.filters.fromDate);
    final to = shortReportDate(widget.filters.toDate);
    final style = Theme.of(context).textTheme;
    return FractionallySizedBox(
      heightFactor: 0.8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: FutureBuilder<List<DisposalEvidenceRecord>>(
            future: _records,
            builder: (context, snapshot) {
              final ready = snapshot.connectionState == ConnectionState.done;
              final records = ready ? snapshot.data : null;
              return ListView.builder(
                itemCount: 1 + (records?.length ?? 0),
                itemBuilder: (context, index) {
                  if (index > 0) {
                    final record = records![index - 1];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(record.categoryName),
                      subtitle: Text(
                        [
                          '${record.quantity} ${record.quantity == 1 ? 'unit' : 'units'} discarded',
                          'Result: ${shortReportDate(record.resultDate)}',
                          if (record.disposalDate != record.resultDate)
                            'Disposed: ${shortReportDate(record.disposalDate)}',
                          if (record.notes?.isNotEmpty == true) record.notes!,
                        ].join('\n'),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${widget.label} disposal evidence',
                              style: style.titleLarge,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            onPressed: () => Navigator.of(
                              context,
                              rootNavigator: true,
                            ).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      Text(from == to ? from : '$from – $to'),
                      Text(widget.categoryName, style: style.bodySmall),
                      const SizedBox(height: 12),
                      if (!ready) ...[
                        const LinearProgressIndicator(),
                        const Text('Loading disposal evidence…'),
                      ] else if (snapshot.hasError) ...[
                        const Text('Couldn’t load disposal evidence.'),
                        TextButton(
                          onPressed: () {
                            final request = _load();
                            setState(() {
                              _records = request;
                            });
                          },
                          child: const Text('Retry'),
                        ),
                      ] else if (records?.isEmpty == true)
                        const Text('No matching disposal records.'),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
