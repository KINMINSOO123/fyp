import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/bakery_theme.dart';
import '../../../core/theme/bakery_widgets.dart';
import '../data/ai_suggestions_service.dart';
import '../../inventory/presentation/category_photo_picker.dart';
import 'ai_review_screen.dart';

class AiSuggestionsScreen extends StatefulWidget {
  const AiSuggestionsScreen({
    this.gateway,
    this.pickPhoto,
    this.reviewService,
    super.key,
  });
  final AiSuggestionsGateway? gateway;
  final Future<Uint8List?> Function()? pickPhoto;
  final AiReviewGateway? reviewService;

  @override
  State<AiSuggestionsScreen> createState() => _AiSuggestionsScreenState();
}

class _AiSuggestionsScreenState extends State<AiSuggestionsScreen> {
  late final AiSuggestionsGateway _gateway;
  final _description = TextEditingController();
  bool _busy = false;
  bool _picking = false;
  bool _generationFailed = false;
  Uint8List? _photo;
  Uint8List? _draftPhoto;
  String? _error;
  List<AiBreadSuggestion>? _suggestions;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? AiSuggestionsService();
  }

  @override
  void dispose() {
    _description.dispose();
    if (widget.gateway == null) (_gateway as AiSuggestionsService).close();
    super.dispose();
  }

  Future<void> _selectPhoto() async {
    if (_busy || _picking) return;
    setState(() {
      _picking = true;
      _error = null;
      _generationFailed = false;
    });
    try {
      final photo = await pickCategoryPhoto(pickBytes: widget.pickPhoto);
      if (mounted && photo != null) setState(() => _replacePhoto(photo));
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not prepare this photo. Choose another photo.',
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _replacePhoto(Uint8List? photo) {
    _photo = photo;
    _draftPhoto = null;
    _suggestions = null;
    _error = null;
    _generationFailed = false;
  }

  Future<void> _generate() async {
    if (_busy || _picking) return;
    final description = _description.text.trim();
    final photo = _photo;
    if (photo == null && description.length < 10) {
      setState(
        () => _error =
            'Add a bread photo or describe the bread in at least 10 characters.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _generationFailed = false;
    });
    try {
      final suggestions = await _gateway.generate(
        description,
        photoJpeg: photo == null ? null : base64Encode(photo),
      );
      if (mounted) {
        setState(() {
          _suggestions = suggestions;
          _draftPhoto = photo;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _generationFailed = true;
          _error = error is ApiException
              ? error.message
              : 'Unable to generate suggestions. Please retry.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _review(AiBreadSuggestion suggestion) async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AiReviewScreen(
          draft: suggestion,
          photo: _draftPhoto,
          reviewService: widget.reviewService,
        ),
      ),
    );
    if (created == true && mounted) {
      final current = _suggestions;
      if (current != null) {
        setState(
          () => _suggestions = current
              .where((item) => !identical(item, suggestion))
              .toList(),
        );
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Bread category and recipe added. Inventory will show the updated catalogue.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('AI Bread Suggestions')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          const BakeryNotice(
            'Draft recipes need review and trial baking before use.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _description,
            enabled: !_busy,
            minLines: 3,
            maxLines: 5,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Bread description or notes',
              hintText: 'Suggest a bun similar to Coconut Bun.',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _generate(),
          ),
          if (_photo case final photo?)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  photo,
                  width: 96,
                  height: 96,
                  fit: BoxFit.cover,
                  semanticLabel: 'Selected bread photo',
                ),
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: _busy || _picking ? null : _selectPhoto,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(
                  _picking
                      ? 'Preparing photo…'
                      : _photo == null
                      ? 'Add photo'
                      : 'Change photo',
                ),
              ),
              if (_photo != null)
                TextButton(
                  onPressed: _busy || _picking
                      ? null
                      : () => setState(() => _replacePhoto(null)),
                  child: const Text('Remove photo'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy || _picking ? null : _generate,
            icon: const Icon(Icons.auto_awesome_outlined),
            label: Text(
              _generationFailed ? 'Try again' : 'Generate suggestions',
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text('Generating up to three draft recipes...'),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            BakeryNotice(_error!, kind: BakeryNoticeKind.error),
          ],
          if (_suggestions != null) ...[
            BakerySectionHeader('Draft suggestions (${_suggestions!.length})'),
            for (final suggestion in _suggestions!)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          suggestion.name,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 6),
                        Text(suggestion.description),
                        const SizedBox(height: 8),
                        Divider(color: Theme.of(context).dividerColor),
                        ExpansionTile(
                          shape: const Border(),
                          collapsedShape: const Border(),
                          tilePadding: EdgeInsets.zero,
                          title: const Text('Why this bread?'),
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Text(suggestion.reason),
                              ),
                            ),
                          ],
                        ),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(
                            'Recipe - ${suggestion.recipe.length} ingredient${suggestion.recipe.length == 1 ? '' : 's'}',
                          ),
                          subtitle: Text(
                            '${suggestion.recipe.where((item) => item.availability == 'NOT_IN_INVENTORY').length} new',
                          ),
                          children: [
                            for (final ingredient in suggestion.recipe)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 5,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Wrap(
                                        spacing: 6,
                                        runSpacing: 3,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(ingredient.name),
                                          if (ingredient.availability ==
                                              'NOT_IN_INVENTORY')
                                            Chip(
                                              label: const Text('New'),
                                              backgroundColor: const Color(
                                                0xFFFFE7C4,
                                              ),
                                              labelStyle: const TextStyle(
                                                color: BakeryColors.primary,
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          if (ingredient.availability ==
                                              'OUT_OF_STOCK')
                                            const Text(
                                              'Registered - out of stock',
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text('${ingredient.gramsPerBread} g'),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(
                            onPressed: _busy ? null : () => _review(suggestion),
                            icon: const Icon(Icons.rate_review_outlined),
                            label: const Text('Review & Add'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    ),
  );
}
