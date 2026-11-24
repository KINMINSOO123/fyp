import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/network/api_exception.dart';
import '../data/model_management_service.dart';
import '../domain/model_review.dart';
import 'model_detail_screen.dart';
import 'model_training_sheet.dart';

class ModelListScreen extends StatefulWidget {
  const ModelListScreen({this.gateway, super.key});
  final ModelManagementGateway? gateway;
  @override
  State<ModelListScreen> createState() => _ModelListScreenState();
}

class _ModelListScreenState extends State<ModelListScreen> {
  late final ModelManagementGateway _gateway;
  final _versionInput = TextEditingController();
  List<TrainingCategory> _categories = [];
  List<TrainingCategory> _browseCategories = [];
  ModelReviewPage? _page;
  String? _categoryId, _status, _type, _error;
  String? _trainingCategoryId;
  int? _version;
  DateTimeRange? _range;
  bool _loading = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? ModelManagementService();
    _load(1, categories: true);
  }

  @override
  void dispose() {
    _request++;
    _versionInput.dispose();
    if (widget.gateway == null) (_gateway as ModelManagementService).close();
    super.dispose();
  }

  String _iso(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
  bool get _filtered =>
      _categoryId != null ||
      _status != null ||
      _type != null ||
      _version != null ||
      _range != null;
  String _errorText(Object error) => error is ApiException
      ? error.message
      : error is FormatException
      ? error.message
      : 'Unable to load model versions. Please try again.';

  Future<void> _load(int number, {bool categories = false}) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final catalogue = categories
          ? await _gateway.listCategories()
          : _categories;
      final browse = categories
          ? await _gateway.listBrowseCategories()
          : _browseCategories;
      final result = await _gateway.listModels(
        breadCategoryId: _categoryId,
        lifecycleStatus: _status,
        modelType: _type,
        version: _version,
        dateFrom: _range == null ? null : _iso(_range!.start),
        dateTo: _range == null ? null : _iso(_range!.end),
        page: number,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _categories = catalogue;
        _browseCategories = browse;
        _page = result;
      });
    } catch (error) {
      if (mounted && request == _request) {
        setState(() => _error = _errorText(error));
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _change(VoidCallback update) {
    setState(() {
      update();
      _page = null;
    });
    _load(1);
  }

  void _searchVersion() {
    final text = _versionInput.text.trim();
    final next = text.isEmpty ? null : int.tryParse(text);
    if (text.isNotEmpty && (next == null || next < 1)) {
      setState(() => _error = 'Enter a positive version number.');
      return;
    }
    if (_version != next) _change(() => _version = next);
  }

  void _clear() {
    _versionInput.clear();
    _change(() {
      _categoryId = null;
      _status = null;
      _type = null;
      _version = null;
      _range = null;
    });
  }

  Future<void> _pickRange() async {
    final value = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: _range,
      helpText: 'Select created dates',
    );
    if (value != null && mounted) _change(() => _range = value);
  }

  Future<void> _train() async {
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ModelTrainingSheet(
        gateway: _gateway,
        categories: _categories,
        initialCategoryId: _trainingCategoryId,
        onCategorySelected: (id) => _trainingCategoryId = id,
      ),
    );
    if (!mounted || done != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Candidates saved. Evaluate before activation.'),
      ),
    );
    await _load(1, categories: true);
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    return Scaffold(
      appBar: AppBar(title: const Text('Model Management')),
      body: SafeArea(
        child: Column(
          children: [
            if (_loading) const LinearProgressIndicator(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _load(page?.page ?? 1, categories: true),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _categories.isEmpty ? null : _train,
                        icon: const Icon(Icons.model_training),
                        label: const Text('Train models'),
                      ),
                    ),
                    Card(
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Theme(
                        data: Theme.of(
                          context,
                        ).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          title: const Text('Filters'),
                          subtitle: Text(
                            _filtered
                                ? 'Filters applied'
                                : 'All model versions',
                          ),
                          leading: const Icon(Icons.filter_list),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            16,
                            24,
                            16,
                            16,
                          ),
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LayoutBuilder(
                              builder: (context, box) => DropdownMenu<String>(
                                key: ValueKey('browse-$_categoryId'),
                                width: box.maxWidth,
                                enableFilter: true,
                                requestFocusOnTap: true,
                                label: const Text('Browse model category'),
                                initialSelection: _categoryId ?? '',
                                dropdownMenuEntries: [
                                  const DropdownMenuEntry(
                                    value: '',
                                    label: 'All categories',
                                  ),
                                  for (final item in _browseCategories)
                                    DropdownMenuEntry(
                                      value: item.id,
                                      label: item.name,
                                    ),
                                ],
                                onSelected: (value) => _change(
                                  () =>
                                      _categoryId = value == '' ? null : value,
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            _dropdown(
                              'Lifecycle status',
                              _status ?? '',
                              const [
                                DropdownMenuItem(
                                  value: '',
                                  child: Text('All statuses'),
                                ),
                                DropdownMenuItem(
                                  value: 'ACTIVE',
                                  child: Text('Active'),
                                ),
                                DropdownMenuItem(
                                  value: 'CANDIDATE',
                                  child: Text('Candidate'),
                                ),
                                DropdownMenuItem(
                                  value: 'INACTIVE',
                                  child: Text('Inactive'),
                                ),
                                DropdownMenuItem(
                                  value: 'REJECTED',
                                  child: Text('Rejected'),
                                ),
                              ],
                              (value) => _change(
                                () => _status = value == '' ? null : value,
                              ),
                            ),
                            const SizedBox(height: 16),
                            _dropdown(
                              'Model type',
                              _type ?? '',
                              const [
                                DropdownMenuItem(
                                  value: '',
                                  child: Text('All types'),
                                ),
                                DropdownMenuItem(
                                  value: 'RANDOM_FOREST',
                                  child: Text('Random Forest'),
                                ),
                                DropdownMenuItem(
                                  value: 'LINEAR_REGRESSION',
                                  child: Text('Linear Regression'),
                                ),
                              ],
                              (value) => _change(
                                () => _type = value == '' ? null : value,
                              ),
                            ),
                            const SizedBox(height: 16),
                            TextField(
                              controller: _versionInput,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: InputDecoration(
                                labelText: 'Version number',
                                hintText: 'Exact number',
                                suffixIcon: IconButton(
                                  tooltip: 'Search version',
                                  onPressed: _searchVersion,
                                  icon: const Icon(Icons.search),
                                ),
                              ),
                              onSubmitted: (_) => _searchVersion(),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Created date',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _pickRange,
                                  icon: const Icon(Icons.date_range),
                                  label: Text(
                                    _range == null
                                        ? 'Choose date range'
                                        : '${_iso(_range!.start)} to ${_iso(_range!.end)}',
                                  ),
                                ),
                                if (_range != null)
                                  TextButton.icon(
                                    onPressed: () =>
                                        _change(() => _range = null),
                                    icon: const Icon(Icons.clear),
                                    label: const Text('Clear date range'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_filtered) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (_categoryId != null)
                            InputChip(
                              label: Text(
                                _browseCategories
                                        .where((item) => item.id == _categoryId)
                                        .firstOrNull
                                        ?.name ??
                                    'Category',
                              ),
                              onDeleted: () =>
                                  _change(() => _categoryId = null),
                            ),
                          if (_status != null)
                            InputChip(
                              label: Text(_status!),
                              onDeleted: () => _change(() => _status = null),
                            ),
                          if (_type != null)
                            InputChip(
                              label: Text(
                                _type == 'RANDOM_FOREST'
                                    ? 'Random Forest'
                                    : 'Linear Regression',
                              ),
                              onDeleted: () => _change(() => _type = null),
                            ),
                          if (_version != null)
                            InputChip(
                              label: Text('v$_version'),
                              onDeleted: () {
                                _versionInput.clear();
                                _change(() => _version = null);
                              },
                            ),
                          if (_range != null)
                            InputChip(
                              label: Text(
                                'Created: ${_iso(_range!.start)} to '
                                '${_iso(_range!.end)}',
                              ),
                              onDeleted: () => _change(() => _range = null),
                            ),
                          TextButton(
                            onPressed: _clear,
                            child: const Text('Clear filters'),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    if (_error != null) ...[
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            _load(page?.page ?? 1, categories: true),
                        child: const Text('Retry'),
                      ),
                    ],
                    if (page != null) ...[
                      Text(
                        '${page.total} matching model versions',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      if (page.items.isEmpty)
                        Card(
                          color: Colors.white,
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'No model versions match these filters.',
                                ),
                                if (_filtered)
                                  TextButton(
                                    onPressed: _clear,
                                    child: const Text('Clear filters'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      for (final model in page.items) _card(model, page.page),
                      if (page.total > page.pageSize) _pager(page),
                    ] else if (_loading)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(40),
                          child: CircularProgressIndicator(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dropdown(
    String label,
    String value,
    List<DropdownMenuItem<String>> items,
    ValueChanged<String?> changed,
  ) => DropdownButtonFormField<String>(
    key: ValueKey('$label-$value'),
    isExpanded: true,
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    items: items,
    onChanged: changed,
  );

  Widget _card(ModelVersionReview model, int number) => Card(
    color: Colors.white,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                ModelDetailScreen(modelId: model.id, gateway: _gateway),
          ),
        );
        if (mounted) await _load(number);
      },
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${model.breadCategoryName} · v${model.version}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    model.modelType == ModelType.randomForest
                        ? 'Random Forest'
                        : 'Linear Regression',
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          model.lifecycleStatus == ModelStatus.active
                              ? Icons.check_circle
                              : Icons.circle_outlined,
                          size: 16,
                        ),
                        label: Text(model.lifecycleStatus.name.toUpperCase()),
                        backgroundColor:
                            model.lifecycleStatus == ModelStatus.active
                            ? const Color(0xFFE7F4E9)
                            : null,
                      ),
                      Text(
                        model.latestEvaluation == null
                            ? 'Not evaluated'
                            : 'MAE ${model.latestEvaluation!.mae.toStringAsFixed(2)}',
                      ),
                    ],
                  ),
                  if (model.isHistoricalSimulationModel)
                    Text(
                      model.historicalSelectedFromDate == null
                          ? 'Historical simulation model'
                          : 'Used for saved simulated operations from ${model.historicalSelectedFromDate}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  Text(
                    'Registered: ${model.registeredBakeryDateTime ?? 'Unavailable'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  Text(
                    'Training data through ${model.trainingEnd}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    ),
  );

  Widget _pager(ModelReviewPage page) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      children: [
        Text(
          'Page ${page.page} of '
          '${(page.total + page.pageSize - 1) ~/ page.pageSize}',
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: page.page > 1 && !_loading
                    ? () => _load(page.page - 1)
                    : null,
                child: const Text('Previous'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: page.page * page.pageSize < page.total && !_loading
                    ? () => _load(page.page + 1)
                    : null,
                child: const Text('Next'),
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
