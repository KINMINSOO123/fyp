import 'dart:math';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../../../core/network/api_exception.dart';
import 'category_thumbnail.dart';
import 'category_photo_picker.dart';

String _creationRequestId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class CategoryFormScreen extends StatefulWidget {
  const CategoryFormScreen({
    required this.initialOrder,
    required this.save,
    required this.errorMessage,
    this.existing,
    this.pickPhoto,
    super.key,
  });
  final int initialOrder;
  final Map<String, dynamic>? existing;
  final Future<void> Function(Map<String, dynamic> values, String? id) save;
  final String Function(Object error) errorMessage;
  final Future<Uint8List?> Function()? pickPhoto;

  @override
  State<CategoryFormScreen> createState() => _CategoryFormScreenState();
}

class _CategoryFormScreenState extends State<CategoryFormScreen> {
  late final String _requestId;
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _order;
  late final TextEditingController _shelfLife;
  late final TextEditingController _price;
  late bool _active;
  bool _saving = false;
  bool _completed = false;
  bool _picking = false;
  bool _removePhoto = false;
  Uint8List? _photo;
  String? _photoError;
  String? _saveError;
  String? _positionError;
  final _positionField = GlobalKey();
  final _moreSettings = ExpansibleController();

  @override
  void initState() {
    super.initState();
    _requestId = _creationRequestId();
    final existing = widget.existing;
    _name = TextEditingController(text: existing?['name'] as String? ?? '');
    _description = TextEditingController(
      text: existing?['description'] as String? ?? '',
    );
    _order = TextEditingController(
      text: '${existing?['displayOrder'] ?? widget.initialOrder}',
    );
    _shelfLife = TextEditingController(
      text: '${existing?['shelfLifeHours'] ?? 24}',
    );
    _price = TextEditingController(text: '${existing?['sellingPrice'] ?? 0}');
    _active = existing?['isActive'] == true;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _order.dispose();
    _shelfLife.dispose();
    _price.dispose();
    _moreSettings.dispose();
    super.dispose();
  }

  void _notice(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _pickPhoto() async {
    if (_saving || _picking) return;
    setState(() {
      _picking = true;
      _photoError = null;
    });
    try {
      final jpeg = await pickCategoryPhoto(pickBytes: widget.pickPhoto);
      if (jpeg != null && mounted) {
        setState(() {
          _photo = jpeg;
          _removePhoto = false;
          _saveError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _photoError =
              'Could not prepare this photo. Choose another photo.',
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _submit() async {
    if (_saving || _picking) return;
    final displayOrder = int.tryParse(_order.text);
    final hours = int.tryParse(_shelfLife.text);
    final sellingPrice = double.tryParse(_price.text);
    if (displayOrder == null ||
        hours == null ||
        sellingPrice == null ||
        _name.text.trim().isEmpty) {
      _notice('Enter valid category fields.');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      if (widget.existing?['isActive'] == true && !_active) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (confirmationContext) => AlertDialog(
            title: Text('Deactivate ${widget.existing!['name']}?'),
            content: const Text(
              'It will be hidden from new planning. Saved history remains available.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(confirmationContext, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(confirmationContext, true),
                child: const Text('Confirm deactivation'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      final values = <String, dynamic>{
        if (widget.existing == null) 'requestId': _requestId,
        'name': _name.text.trim(),
        'description': _description.text.trim().isEmpty
            ? null
            : _description.text.trim(),
        'displayOrder': displayOrder,
        'shelfLifeHours': hours,
        'sellingPrice': sellingPrice,
        'isActive': _active,
        if (_photo != null)
          'photoJpeg': base64Encode(_photo!)
        else if (_removePhoto)
          'photoJpeg': null,
      };
      await widget.save(values, widget.existing?['id'] as String?);
      if (mounted) {
        setState(() => _completed = true);
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) return;
      final message = widget.errorMessage(error);
      if ((error is ApiException &&
              error.code == 'CATEGORY_POSITION_CONFLICT') ||
          message.contains('bread_categories_display_order_key')) {
        setState(
          () => _positionError =
              'This position is already in use. Choose a different position.',
        );
        _moreSettings.expand();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final field = _positionField.currentContext;
          if (field != null) Scrollable.ensureVisible(field);
        });
      } else {
        setState(() => _saveError = message);
      }
    } finally {
      if (mounted && !_completed) setState(() => _saving = false);
    }
  }

  Widget _photoField() {
    final prior = _removePhoto ? null : widget.existing?['photoUrl'] as String?;
    final preview = _photo;
    final hasSavedPhoto = widget.existing?['hasPhoto'] == true || prior != null;
    final hasPhoto = preview != null || (!_removePhoto && hasSavedPhoto);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Category photo'),
        const SizedBox(height: 8),
        if (preview != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              preview,
              width: 96,
              height: 96,
              fit: BoxFit.cover,
            ),
          )
        else
          CategoryThumbnail(url: prior, size: 96),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: _saving || _picking ? null : _pickPhoto,
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(
                _picking
                    ? 'Preparing photo...'
                    : hasPhoto
                    ? 'Change photo'
                    : 'Add photo',
              ),
            ),
            if (hasPhoto)
              TextButton(
                onPressed: _saving || _picking
                    ? null
                    : () => setState(() {
                        _photo = null;
                        _removePhoto = hasSavedPhoto;
                        _photoError = null;
                        _saveError = null;
                      }),
                child: const Text('Remove photo'),
              ),
          ],
        ),
        if (_photoError case final error?) Text(error),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving || _completed,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Add bread' : 'Edit bread'),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _photoField(),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: 'Bread name',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _description,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _shelfLife,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Shelf life (hours)',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _price,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Selling price (RM)',
                      ),
                    ),
                    SwitchListTile(
                      title: const Text('Active'),
                      value: _active,
                      onChanged: widget.existing == null || _saving
                          ? null
                          : (value) => setState(() => _active = value),
                    ),
                    if (widget.existing == null)
                      const Text(
                        'Create inactive, add a recipe, then activate.',
                      ),
                    const SizedBox(height: 12),
                    ExpansionTile(
                      controller: _moreSettings,
                      onExpansionChanged: (expanded) {
                        if (!expanded || _positionError == null) return;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          final field = _positionField.currentContext;
                          if (field != null) Scrollable.ensureVisible(field);
                        });
                      },
                      tilePadding: EdgeInsets.zero,
                      shape: const Border(),
                      collapsedShape: const Border(),
                      title: const Text('More settings'),
                      childrenPadding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
                      children: [
                        TextField(
                          key: _positionField,
                          controller: _order,
                          onChanged: (_) {
                            if (_positionError != null) {
                              setState(() => _positionError = null);
                            }
                          },
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Position in the list',
                            errorText: _positionError,
                            errorMaxLines: 3,
                          ),
                        ),
                        if (widget.existing != null)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'If another bread uses this position, the two breads swap positions.',
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_saveError case final error?)
                    Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    spacing: 8,
                    overflowSpacing: 4,
                    children: [
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.pop(context, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: _saving || _picking ? null : _submit,
                        child: Text(
                          _saving
                              ? 'Saving...'
                              : _saveError == null
                              ? 'Save changes'
                              : 'Try again',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
