import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/meal_plan.dart';
import '../services/api_service.dart';
import '../web/web_breakpoints.dart';
import '../web/web_page_frame.dart';
import '../widgets/app_header.dart';
import '../widgets/food_type_selector.dart';
import '../widgets/meal_plan_widgets.dart';
import '../widgets/photo_source_sheet.dart';
import '../widgets/preorder_widgets.dart';
import '../widgets/simple_time_picker.dart';

/// Local hint only. The server quote is the price a buyer pays.
int mealPlanHintCount({
  required List<int> cookDays,
  required int durationDays,
  required String cadence,
  DateTime? today,
}) {
  if (cookDays.isEmpty || durationDays < 1) return 0;
  final step = switch (cadence) {
    'EVERY_2ND_DAY' => 2,
    'EVERY_3RD_DAY' => 3,
    _ => 1,
  };
  final start = _hintStart(cookDays, today ?? DateTime.now());
  var eligible = 0;
  var meals = 0;
  for (var i = 0; i < durationDays; i++) {
    final day = start.add(Duration(days: i));
    if (!cookDays.contains(day.weekday)) continue;
    if (eligible % step == 0) meals += 1;
    eligible += 1;
  }
  return meals;
}

DateTime _hintStart(List<int> cookDays, DateTime now) {
  final utc = now.toUtc().add(const Duration(hours: 5, minutes: 30));
  var cursor = DateTime.utc(utc.year, utc.month, utc.day);
  for (var i = 0; i < 7; i++) {
    if (cookDays.contains(cursor.weekday)) return cursor;
    cursor = cursor.add(const Duration(days: 1));
  }
  return cursor;
}

class CreateMealPlanScreen extends StatefulWidget {
  const CreateMealPlanScreen({
    super.key,
    this.existing,
    this.savePlan,
  });

  final MealPlan? existing;

  /// Test seam. Production calls create or update on the API.
  final Future<MealPlan> Function(Map<String, dynamic> body, {required bool publish})?
      savePlan;

  @override
  State<CreateMealPlanScreen> createState() => _CreateMealPlanScreenState();
}

class _CreateMealPlanScreenState extends State<CreateMealPlanScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _price = TextEditingController();
  final _cap = TextEditingController();
  final _dishes = <int, TextEditingController>{
    for (final day in mealPlanWeekdays.keys) day: TextEditingController(),
  };
  final _picker = ImagePicker();

  String? _foodType;
  final _cookDays = <int>{};
  final _durations = <int>{};
  final _cadences = <String>{};
  int _notice = 24;
  int _minute = 13 * 60;
  String _fulfilment = 'pickup';
  Uint8List? _photoBytes;
  String? _imageUrl;
  bool _saving = false;
  String? _error;
  bool _showDishErrors = false;

  @override
  void initState() {
    super.initState();
    final plan = widget.existing;
    if (plan == null) return;
    _name.text = plan.name;
    _description.text = plan.description ?? '';
    _price.text = plan.pricePerMeal == plan.pricePerMeal.roundToDouble()
        ? plan.pricePerMeal.toStringAsFixed(0)
        : plan.pricePerMeal.toString();
    _foodType = plan.foodType;
    _cookDays.addAll(plan.cookDays);
    _durations.addAll(plan.durationsDays);
    _cadences.addAll(plan.cadences);
    _notice = plan.noticeHours;
    _minute = plan.deliveryMinute;
    _fulfilment = plan.fulfilmentMethod;
    _imageUrl = plan.imageUrl;
    if (plan.maxSubscribers != null) {
      _cap.text = '${plan.maxSubscribers}';
    }
    plan.dayMenu.forEach((key, value) {
      final day = int.tryParse(key);
      if (day != null && _dishes[day] != null) _dishes[day]!.text = value;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _price.dispose();
    _cap.dispose();
    for (final controller in _dishes.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final source = await showPhotoSourceSheet(context, title: 'Add Food Photo');
    if (source == null || !mounted) return;
    final file = await _picker.pickImage(
      source: source,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    setState(() => _photoBytes = bytes);
  }

  Map<String, String> _dayMenu() {
    final menu = <String, String>{};
    for (final day in _cookDays) {
      final label = _dishes[day]!.text.trim();
      if (label.isNotEmpty) menu['$day'] = label;
    }
    return menu;
  }

  String? _validate({required bool publish}) {
    if (_name.text.trim().length < 2) return 'Name must be 2 to 80 characters';
    if (_foodType == null) return 'Choose Veg or Non-veg';
    final price = double.tryParse(_price.text.trim());
    if (price == null || price <= 0) return 'Enter a price per meal';
    if (_cookDays.isEmpty) return 'Choose at least one cook day';
    if (_durations.isEmpty) return 'Choose at least one pack length';
    if (_cadences.isEmpty) return 'Choose how often buyers get a meal';
    if (publish) {
      final missing = _cookDays.any((day) => _dishes[day]!.text.trim().length < 2);
      if (missing) return 'Name every cook day before publishing this meal plan';
    }
    return null;
  }

  Future<void> _save({required bool publish}) async {
    setState(() {
      _showDishErrors = publish;
      _error = _validate(publish: publish);
    });
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      var imageUrl = _imageUrl;
      if (_photoBytes != null && widget.savePlan == null) {
        imageUrl = await ApiService.uploadListingImage(bytes: _photoBytes!);
      }
      final body = <String, dynamic>{
        'name': _name.text.trim(),
        'description': _description.text.trim(),
        'foodType': _foodType,
        'pricePerMeal': double.parse(_price.text.trim()),
        'cookDays': _cookDays.toList()..sort(),
        'dayMenu': _dayMenu(),
        'deliveryMinute': _minute,
        'noticeHours': _notice,
        'durationsDays': _durations.toList()..sort(),
        'cadences': _cadences.toList(),
        'fulfilmentMethod': _fulfilment,
        if (_cap.text.trim().isNotEmpty) 'maxSubscribers': int.parse(_cap.text.trim()),
        if (imageUrl != null) 'imageUrl': imageUrl,
        if (widget.existing == null) 'publish': publish,
      };
      final save = widget.savePlan;
      if (save != null) {
        await save(body, publish: publish);
      } else if (widget.existing == null) {
        await ApiService.createMealPlan(body);
      } else {
        await ApiService.updateMealPlan(id: widget.existing!.id, body: body);
        if (publish && widget.existing!.status != 'open') {
          await ApiService.setMealPlanStatus(
            id: widget.existing!.id,
            status: 'open',
          );
        }
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = cleanApiError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final duration = _durations.isEmpty
        ? null
        : (_durations.toList()..sort()).first;
    final cadence = _cadences.isEmpty ? null : _cadences.first;
    final price = double.tryParse(_price.text.trim());
    final meals = duration == null || cadence == null
        ? 0
        : mealPlanHintCount(
            cookDays: _cookDays.toList(),
            durationDays: duration,
            cadence: cadence,
          );
    return centerOnWeb(
      context,
      Scaffold(
        backgroundColor: preorderBackground,
        body: SafeArea(
          child: Column(
            children: [
              AppHeader(
                padding: const EdgeInsets.fromLTRB(4, 10, 20, 0),
                leading: IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  children: [
                    Text(
                      widget.existing == null ? 'New meal plan' : 'Edit meal plan',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: preorderText,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const MealPlanSectionHeader(title: 'What you serve'),
                    const SizedBox(height: 8),
                    if (_photoBytes != null ||
                        (_imageUrl != null && _imageUrl!.trim().isNotEmpty)) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: SizedBox(
                          width: double.infinity,
                          height: 160,
                          child: _photoBytes != null
                              ? Image.memory(
                                  _photoBytes!,
                                  fit: BoxFit.cover,
                                )
                              : PreOrderCoverImage(
                                  imageUrl: _imageUrl,
                                  height: 160,
                                  borderRadius: 16,
                                ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _pickPhoto,
                      icon: const Icon(Icons.photo_outlined),
                      label: Text(_photoBytes == null && _imageUrl == null
                          ? 'Add photo'
                          : 'Change photo'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('meal-plan-name'),
                      controller: _name,
                      decoration: const InputDecoration(labelText: 'Name'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _description,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Description',
                        helperText: 'The plate that stays the same.',
                      ),
                    ),
                    const SizedBox(height: 10),
                    FoodTypeSelector(
                      value: _foodType,
                      onChanged: (value) => setState(() => _foodType = value),
                    ),
                    const SizedBox(height: 18),
                    const MealPlanSectionHeader(title: 'Price'),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('meal-plan-price'),
                      controller: _price,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Price per meal'),
                      onChanged: (_) => setState(() {}),
                    ),
                    if (meals > 0 && price != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'A $duration-day pack of $meals meals = ${formatMoney(price * meals)}',
                        style: const TextStyle(
                          color: preorderMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    const MealPlanSectionHeader(title: 'Which days do you cook'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final day in mealPlanWeekdays.keys)
                          FilterChip(
                            key: Key('meal-plan-cook-$day'),
                            label: Text(mealPlanWeekdayShort[day]!),
                            selected: _cookDays.contains(day),
                            onSelected: (selected) {
                              setState(() {
                                if (selected) {
                                  _cookDays.add(day);
                                } else {
                                  _cookDays.remove(day);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                    if (_cookDays.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'The description above is the plate. This is what changes each day.',
                        style: TextStyle(color: preorderMuted, fontSize: 13),
                      ),
                      for (final day in (List<int>.from(_cookDays)..sort())) ...[
                        const SizedBox(height: 8),
                        TextField(
                          key: Key('meal-plan-dish-$day'),
                          controller: _dishes[day],
                          decoration: InputDecoration(
                            labelText: "${mealPlanWeekdays[day]}'s dish",
                            hintText: 'Rajma',
                            errorText: _showDishErrors &&
                                    _dishes[day]!.text.trim().length < 2
                                ? 'Name this dish'
                                : null,
                          ),
                        ),
                      ],
                    ],
                    const SizedBox(height: 18),
                    const MealPlanSectionHeader(title: 'Meal time'),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () async {
                        final picked = await showSimpleTimePicker(
                          context,
                          initialTime: TimeOfDay(
                            hour: _minute ~/ 60,
                            minute: _minute % 60,
                          ),
                          minuteSteps: const [
                            0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55,
                          ],
                        );
                        if (picked == null) return;
                        setState(() => _minute = picked.hour * 60 + picked.minute);
                      },
                      child: Text('Delivered or ready by ${mealMinuteLabel(_minute)}'),
                    ),
                    const SizedBox(height: 18),
                    const MealPlanSectionHeader(title: 'Notice for skips'),
                    const SizedBox(height: 4),
                    const Text(
                      'Buyers can skip free until this long before the meal. After that the meal is still charged.',
                      style: TextStyle(color: preorderMuted, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final hours in [6, 12, 24, 48])
                          ChoiceChip(
                            label: Text('$hours h'),
                            selected: _notice == hours,
                            onSelected: (_) => setState(() => _notice = hours),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const MealPlanSectionHeader(title: 'Pack lengths'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final days in [3, 7, 10])
                          FilterChip(
                            key: Key('meal-plan-duration-$days'),
                            label: Text('$days days'),
                            selected: _durations.contains(days),
                            onSelected: (selected) {
                              setState(() {
                                if (selected) {
                                  _durations.add(days);
                                } else {
                                  _durations.remove(days);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const MealPlanSectionHeader(title: 'How often buyers get a meal'),
                    const SizedBox(height: 4),
                    const Text(
                      'Buyers pick one of the options you turn on. Every cook day means a meal on each day you cook. Every 2nd cook day skips one. Every 3rd cook day skips two.',
                      style: TextStyle(color: preorderMuted, fontSize: 13, height: 1.4),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final cadence in const [
                          'EVERY_DAY',
                          'EVERY_2ND_DAY',
                          'EVERY_3RD_DAY',
                        ])
                          FilterChip(
                            key: Key('meal-plan-cadence-$cadence'),
                            label: Text(mealPlanCadenceLabel(cadence)),
                            selected: _cadences.contains(cadence),
                            onSelected: (selected) {
                              setState(() {
                                if (selected) {
                                  _cadences.add(cadence);
                                } else {
                                  _cadences.remove(cadence);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const MealPlanSectionHeader(title: 'Pickup or delivery'),
                    const SizedBox(height: 4),
                    const Text(
                      "Delivery means you bring it to the buyer's flat. No extra charge.",
                      style: TextStyle(color: preorderMuted, fontSize: 13),
                    ),
                    RadioListTile<String>(
                      value: 'pickup',
                      groupValue: _fulfilment,
                      onChanged: (value) => setState(() => _fulfilment = value!),
                      title: const Text('Pickup'),
                      contentPadding: EdgeInsets.zero,
                    ),
                    RadioListTile<String>(
                      value: 'seller_delivery',
                      groupValue: _fulfilment,
                      onChanged: (value) => setState(() => _fulfilment = value!),
                      title: const Text('Delivery'),
                      contentPadding: EdgeInsets.zero,
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _cap,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Limit subscribers (optional)',
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        key: const Key('meal-plan-form-error'),
                        style: const TextStyle(
                          color: Color(0xFFD94F4F),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('meal-plan-save-draft'),
                        onPressed: _saving ? null : () => _save(publish: false),
                        child: const Text('Save draft'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        key: const Key('meal-plan-publish'),
                        onPressed: _saving ? null : () => _save(publish: true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: preorderGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                        ),
                        child: const Text('Publish'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      maxWidth: webSellerContentMaxWidth,
    );
  }
}
