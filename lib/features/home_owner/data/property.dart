import 'package:cloud_firestore/cloud_firestore.dart';

import '../../../core/providers.dart';

const propertyTypes = [
  'House', 'Apartment', 'Villa', 'Farmhouse', 'Shop', 'Company', 'Warehouse', 'Industrial Unit',
  'Land', 'Agricultural Land', 'Commercial Land', 'Other',
];
const propertyStatuses = ['Available', 'Self Occupied', 'Rented Out', 'Under Construction'];

/// The parts of a property a collaborator can be given. Names match the stored permission keys.
enum PropertyModule { overview, documents, bills, warranties, floorplans, memories, jobs }

/// What someone a property is shared with may do. Owners have [Access.owner].
class Access {
  const Access({this.permissions = const {}, this.editor = false, this.isOwner = false});
  factory Access.fromIndex(Map<String, dynamic> data) => Access(
        permissions: (data['permissions'] as Map?)?.cast<String, dynamic>() ?? const {},
        editor: (data['role'] ?? 'editor') == 'editor',
      );
  static const owner = Access(isOwner: true, editor: true);

  final Map<String, dynamic> permissions;
  final bool editor;
  final bool isOwner;

  bool canView(PropertyModule module) => isOwner || permissions[module.name] == true;
  bool canEdit(PropertyModule module) => isOwner || (editor && canView(module));
  bool get mainProperty => isOwner || permissions['mainProperty'] != false;
  bool canSeeUnit(String unitId) {
    if (isOwner) return true;
    if (permissions['units'] == false) return false;
    final ids = permissions['unitIds'];
    return ids is! List || ids.contains(unitId);
  }
}

class Tenant {
  const Tenant({required this.name, this.phone, this.email, this.rentAmount, this.leaseStart, this.leaseEnd, this.userId, this.username, this.raw = const {}});

  static Tenant? tryParse(Object? value) {
    if (value is! Map || value['name'] is! String) return null;
    return Tenant(
      name: value['name'] as String,
      phone: value['phone'] as String?,
      email: value['email'] as String?,
      rentAmount: value['rentAmount'] as num?,
      leaseStart: value['leaseStartDate'] as String?,
      leaseEnd: value['leaseEndDate'] as String?,
      userId: value['userId'] as String?,
      username: value['username'] as String?,
      raw: value.cast<String, dynamic>(),
    );
  }

  final String name;
  final String? phone;
  final String? email;
  final num? rentAmount;
  final String? leaseStart;
  final String? leaseEnd;
  final String? userId;
  final String? username;

  /// The stored map, so agreement terms and other web-only fields survive an edit here.
  final Map<String, dynamic> raw;

  bool get isLinked => userId?.isNotEmpty ?? false;

  Map<String, dynamic> toMap() {
    final own = {
      'name': name, 'phone': phone, 'email': email, 'rentAmount': rentAmount,
      'leaseStartDate': leaseStart, 'leaseEndDate': leaseEnd, 'userId': userId, 'username': username,
    };
    return withoutNulls({...raw, ...own});
  }
}

/// `vaasal-properties/{id}`
class Property {
  const Property(this.id, this.data, {this.access = Access.owner});
  final String id;
  final Map<String, dynamic> data;
  final Access access;

  String get ownerUid => data['userId'] as String? ?? '';
  String get title => data['title'] as String? ?? 'Untitled property';
  String get type => data['propertyType'] as String? ?? 'House';
  String get status => data['status'] as String? ?? 'Available';
  String get address => data['address'] as String? ?? '';
  String get city => data['city'] as String? ?? '';
  String get imageUrl => (data['profileImageUrl'] ?? data['headerImageUrl']) as String? ?? '';
  bool get isDeleted => data['isDeleted'] == true;
  bool get isArchived => data['isArchived'] == true;
  bool get isRentedOut => status == 'Rented Out';
  Tenant? get tenant => Tenant.tryParse(data['tenant']);
  int get touchedAt => ((data['updatedAt'] ?? data['createdAt']) as num?)?.toInt() ?? 0;
  List<Map<String, dynamic>> get amenities =>
      [for (final a in data['amenities'] as List? ?? const []) if (a is Map) a.cast<String, dynamic>()];
  String get location => [address, city].where((s) => s.isNotEmpty).join(', ');
  Property withAccess(Access access) => Property(id, data, access: access);
}

/// `vaasal-properties/{propertyId}/units/{id}` — a flat, shop or floor inside a property.
class PropertyUnit {
  const PropertyUnit(this.id, this.data);
  final String id;
  final Map<String, dynamic> data;

  String get label => data['houseNumber'] as String? ?? 'Unit';
  String get status => data['status'] as String? ?? 'Available';
  bool get isRentedOut => status == 'Rented Out';
  Tenant? get tenant => Tenant.tryParse(data['tenant']);
}

/// A property, or one unit inside it: what bills, jobs and rent are listed for.
class Place {
  const Place(this.property, [this.unit]);
  final Property property;
  final PropertyUnit? unit;

  String? get unitId => unit?.id;
  Tenant? get tenant => unit == null ? property.tenant : unit!.tenant;
  bool get isRentedOut => unit?.isRentedOut ?? property.isRentedOut;
  String get label => unit == null ? property.title : '${unit!.label}, ${property.title}';

  /// Whether a record stored with [recordUnitId] belongs here.
  bool holds(String? recordUnitId) => (recordUnitId ?? '') == (unit?.id ?? '');
}

/// Reads a query as typed records, leaving out soft-deleted ones.
Stream<List<T>> watchLive<T>(Query<Map<String, dynamic>> query, T Function(String id, Map<String, dynamic> data) parse) =>
    query.snapshots().map((s) => [
          for (final d in s.docs)
            if (d.data()['isDeleted'] != true) parse(d.id, d.data()),
        ]);
