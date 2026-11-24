import 'package:flutter/material.dart';

import '../../../core/network/api_client.dart';

class SevenDayPreviewScreen extends StatefulWidget {
  const SevenDayPreviewScreen({super.key});
  @override
  State<SevenDayPreviewScreen> createState() => _SevenDayPreviewScreenState();
}

class _SevenDayPreviewScreenState extends State<SevenDayPreviewScreen> {
  final _api = ApiClient();
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;
  int _selectedCategory = 0;
  int _selectedDay = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await _api.getJson(
        '/api/predictions/preview/seven-days',
      );
      final data = response['data'];
      if (data is! Map<String, dynamic> ||
          data['categories'] is! List ||
          data['unavailable'] is! List) {
        throw const FormatException('Invalid preview.');
      }
      if (mounted) {
        setState(() {
          _data = data;
          _selectedCategory = 0;
          _selectedDay = 0;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Preview unavailable. Please retry.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = (_data?['categories'] as List?) ?? const [];
    final unavailable = (_data?['unavailable'] as List?) ?? const [];
    final category = categories.isEmpty
        ? null
        : categories[_selectedCategory] as Map<String, dynamic>;
    final days = (category?['days'] as List?) ?? const [];
    final maxUnits = days.fold<int>(1, (max, day) {
      final units = (day as Map<String, dynamic>)['predictedUnitsSold'] as int;
      return units > max ? units : max;
    });
    return Scaffold(
      appBar: AppBar(title: const Text('7-day preview')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Forecast · Read-only'),
              if (_data != null)
                Text('${_data!['startDate']} – ${_data!['endDate']}'),
          if (_data != null) Text('Updated at ${_data!['updatedAtBakery']}'),
              if (_loading) const Center(child: CircularProgressIndicator()),
              if (_error != null) ...[
                Text(_error!),
                TextButton(onPressed: _load, child: const Text('Retry')),
              ],
              if (!_loading && _error == null && categories.isEmpty)
                const Text('No forecasts available for active categories.'),
              if (category != null) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: _selectedCategory,
                  decoration: const InputDecoration(
                    labelText: 'Bread category',
                  ),
                  isExpanded: true,
                  items: [
                    for (var i = 0; i < categories.length; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(
                          (categories[i] as Map)['breadCategoryName'] as String,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() {
                        _selectedCategory = value;
                        _selectedDay = 0;
                      });
                    }
                  },
                ),
                const SizedBox(height: 16),
                Card(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${category['totalUnits']} units · 7 days',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 180,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (var i = 0; i < days.length; i++)
                                Expanded(
                                  child: InkWell(
                                    onTap: () =>
                                        setState(() => _selectedDay = i),
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        Text(
                                          '${(days[i] as Map)['predictedUnitsSold']}',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.labelSmall,
                                        ),
                                        const SizedBox(height: 4),
                                        Container(
                                          height:
                                              110 *
                                              ((days[i]
                                                      as Map)['predictedUnitsSold']
                                                  as int) /
                                              maxUnits,
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: i == _selectedDay
                                                ? Theme.of(
                                                    context,
                                                  ).colorScheme.primary
                                                : Theme.of(
                                                    context,
                                                  ).colorScheme.secondary,
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          '${(days[i] as Map)['targetDate']}'
                                              .substring(5),
                                          style: Theme.of(
                                            context,
                                          ).textTheme.labelSmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '${(days[_selectedDay] as Map)['targetDate']}: '
                          '${(days[_selectedDay] as Map)['predictedUnitsSold']} units',
                        ),
                      ],
                    ),
                  ),
                ),
                ExpansionTile(
                  title: const Text('Details'),
                  children: [
                    const Text(
                      'Later dates use earlier projected demand for lag and rolling features. Projections remain separate from observed history.',
                    ),
                    Text(
                      'Method: ${(days[_selectedDay] as Map)['predictionMode']}',
                    ),
                    Text(
                      'Weather: ${(days[_selectedDay] as Map)['weatherSource']}',
                    ),
                    Text(
                      'Calendar: ${(days[_selectedDay] as Map)['calendarSource']}',
                    ),
                  ],
                ),
              ],
              if (unavailable.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('${unavailable.length} categories unavailable'),
                for (final item in unavailable)
                  Text(
                    '${(item as Map)['breadCategoryName']}: ${item['reason']}',
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
