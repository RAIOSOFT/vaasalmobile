import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import '../data/property.dart';
import '../data/property_repository.dart';
import '../data/rent.dart';

class PropertyForm extends ConsumerStatefulWidget {
  const PropertyForm({super.key, this.property});
  final Property? property;
  @override
  ConsumerState<PropertyForm> createState() => _PropertyFormState();
}

class _PropertyFormState extends ConsumerState<PropertyForm> {
  TextEditingController _of(String key) => TextEditingController(text: widget.property?.data[key]?.toString() ?? '');
  late final _title = _of('title'), _address = _of('address'), _city = _of('city'), _state = _of('state');
  late final _pincode = _of('pincode'), _size = _of('sizeArea'), _description = _of('description');
  late final _electricity = _of('electricityConsumerNumber'), _water = _of('waterConsumerNumber'), _gas = _of('gasConsumerNumber');
  late String _type = widget.property?.type ?? 'House';
  late String _status = widget.property?.status ?? 'Self Occupied';
  List<PickedMedia> _photo = const [];

  @override
  void dispose() {
    for (final c in [_title, _address, _city, _state, _pincode, _size, _description, _electricity, _water, _gas]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final user = ref.read(appUserProvider).value!;
    final repo = ref.read(propertyRepositoryProvider);
    String? image;
    if (_photo.firstOrNull case final photo?) {
      final folder = 'vaasal-properties/${user.uid}/${widget.property?.id ?? 'new_${DateTime.now().millisecondsSinceEpoch}'}';
      image = (await ref.read(uploaderProvider).upload(folder, photo)).url;
    }
    final data = <String, dynamic>{
      'title': _title.text.trim(),
      'propertyType': _type,
      'status': _status,
      'address': _address.text.trim(),
      'city': _city.text.trim(),
      'state': _state.text.trim(),
      'pincode': _pincode.text.trim(),
      'sizeArea': _size.text.trim(),
      'description': _description.text.trim(),
      'electricityConsumerNumber': _electricity.text.trim(),
      'waterConsumerNumber': _water.text.trim(),
      'gasConsumerNumber': _gas.text.trim(),
      'profileImageUrl': ?image,
    };
    widget.property == null ? await repo.add(user, data) : await repo.update(widget.property!.id, data);
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: widget.property == null ? 'Add property' : 'Edit property',
        onSave: _save,
        children: [
          AppField('Name', _title, required: true, hint: 'Lake View House'),
          ChoiceField(label: 'Type', value: _type, options: {...propertyTypes, _type}.toList(), onChanged: (v) => _type = v),
          ChoiceField(label: 'Status', value: _status, options: {...propertyStatuses, _status}.toList(), onChanged: (v) => _status = v),
          AppField('Address', _address, required: true, lines: 3),
          Row(children: [
            Expanded(child: AppField('City', _city)),
            const SizedBox(width: 12),
            Expanded(child: AppField('State', _state)),
          ]),
          Row(children: [
            Expanded(
                child: AppField('Pincode', _pincode,
                    keyboard: TextInputType.number,
                    validator: (v) => v.isEmpty || RegExp(r'^\d{6}$').hasMatch(v) ? null : '6 digits')),
            const SizedBox(width: 12),
            Expanded(child: AppField('Size', _size, hint: '1200 sq.ft')),
          ]),
          AppField('Electricity consumer no.', _electricity, keyboard: TextInputType.text),
          AppField('Water consumer no.', _water, keyboard: TextInputType.text),
          AppField('Gas consumer no.', _gas, keyboard: TextInputType.text),
          AppField('Notes', _description, lines: 3),
          AttachmentField(files: _photo, limit: 1, photosOnly: true, onChanged: (v) => setState(() => _photo = v)),
        ],
      );
}

class UnitForm extends ConsumerStatefulWidget {
  const UnitForm(this.property, {super.key, this.unit});
  final Property property;
  final PropertyUnit? unit;
  @override
  ConsumerState<UnitForm> createState() => _UnitFormState();
}

class _UnitFormState extends ConsumerState<UnitForm> {
  late final _label = TextEditingController(text: widget.unit?.data['houseNumber'] as String? ?? '');
  late final _size = TextEditingController(text: widget.unit?.data['sizeArea']?.toString() ?? '');
  late final _notes = TextEditingController(text: widget.unit?.data['notes'] as String? ?? '');
  late String _status = widget.unit?.status ?? 'Available';

  @override
  void dispose() {
    _label.dispose();
    _size.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: widget.unit == null ? 'Add unit' : 'Edit unit',
        onSave: () {
          final repo = ref.read(propertyRepositoryProvider);
          final data = {
            'houseNumber': _label.text.trim(), 'status': _status, 'sizeArea': _size.text.trim(), 'notes': _notes.text.trim(),
          };
          return widget.unit == null
              ? repo.addUnit(widget.property, {
                  ...data, 'address': widget.property.address, 'city': widget.property.city, 'state': widget.property.data['state'],
                })
              : repo.updateUnit(widget.property.id, widget.unit!.id, data);
        },
        children: [
          AppField('Unit name', _label, required: true, hint: 'Flat 3B'),
          ChoiceField(label: 'Status', value: _status, options: {...propertyStatuses, _status}.toList(), onChanged: (v) => _status = v),
          AppField('Size', _size, hint: '900 sq.ft'),
          AppField('Notes', _notes, lines: 3),
        ],
      );
}

class TenantForm extends ConsumerStatefulWidget {
  const TenantForm(this.place, {super.key});
  final Place place;
  @override
  ConsumerState<TenantForm> createState() => _TenantFormState();
}

class _TenantFormState extends ConsumerState<TenantForm> {
  late final Tenant? _before = widget.place.tenant;
  late final _name = TextEditingController(text: _before?.name);
  late final _phone = TextEditingController(text: _before?.phone);
  late final _username = TextEditingController(text: _before?.username);
  late final _rent = TextEditingController(text: _before?.rentAmount?.toString());
  late DateTime? _start = parseIsoDate(_before?.leaseStart), _end = parseIsoDate(_before?.leaseEnd);

  @override
  void dispose() {
    for (final c in [_name, _phone, _username, _rent]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final repo = ref.read(propertyRepositoryProvider);
    final me = ref.read(appUserProvider).value!;
    if (_start != null && _end != null && _end!.isBefore(_start!)) {
      throw const AppError('The lease must end after it starts.');
    }
    final typed = _username.text.trim().replaceFirst('@', '').toLowerCase();
    var uid = _before?.userId, username = _before?.username;
    if (typed.isEmpty) {
      uid = username = null;
    } else if (typed != username) {
      final account = await repo.findByUsername(typed);
      if (account.uid == me.uid) throw const AppError("You can't be your own tenant.");
      (uid, username) = (account.uid, account.username);
    }
    final kept = {...?_before?.raw}..removeWhere((k, _) => const {'userId', 'username', 'phone', 'rentAmount', 'leaseStartDate', 'leaseEndDate'}.contains(k));
    final tenant = Tenant(
      name: _name.text.trim(),
      phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
      email: _before?.email,
      rentAmount: AmountField.parse(_rent.text),
      leaseStart: _start == null ? null : isoDate(_start!),
      leaseEnd: _end == null ? null : isoDate(_end!),
      userId: uid,
      username: username,
      raw: kept,
    );
    await repo.saveTenant(widget.place, tenant);
    if (tenant.isLinked && !(_before?.isLinked ?? false)) {
      await ref.read(rentRepositoryProvider).handOverToTenant(me.uid, widget.place, tenant);
    }
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: _before == null ? 'Add tenant' : 'Edit tenant',
        onSave: _save,
        children: [
          AppField('Tenant name', _name, required: true),
          AppField('Mobile', _phone, keyboard: TextInputType.phone),
          AppField('Vaasal username', _username, keyboard: TextInputType.text, prefix: '@', hint: 'optional, sends rent requests to their app'),
          AmountField(_rent, label: 'Monthly rent', required: false),
          DateField(label: 'Lease starts', value: _start, clearable: true, onChanged: (v) => setState(() => _start = v)),
          DateField(label: 'Lease ends', value: _end, clearable: true, onChanged: (v) => setState(() => _end = v)),
        ],
      );
}
