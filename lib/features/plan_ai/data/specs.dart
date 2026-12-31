import 'dart:convert';

import '../../../core/format.dart';

const planFacings = ['NORTH', 'SOUTH', 'EAST', 'WEST', 'NORTH-EAST'];
const planBedrooms = ['1', '2', '3', '4+'];

String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();

String facingName(String facing) => facing.split('-').map(_capital).join('-');

/// What the person asks a floor plan to have.
class PlanSpec {
  const PlanSpec({this.floors = 1, this.area = 1500, this.bhk = '3', this.facing = 'NORTH', this.vastu = true});
  final int floors;

  /// Built-up area in square feet.
  final int area;
  final String bhk;
  final String facing;
  final bool vastu;

  int get bedrooms => int.parse(bhk.replaceAll('+', ''));
  String get facingLabel => facingName(facing);
  String get floorType => switch (floors) { 1 => 'Ground floor', 2 => 'Ground + 1 floor', _ => 'Ground + 2 floors' };
  String get title => '$bhk BHK, $facingLabel facing, ${grouped(area)} sqft';

  /// The requirements as the services expect to read them.
  String get request {
    final json = const JsonEncoder.withIndent('    ').convert({
      'directionFacing': _capital(facing),
      'builtupArea': '$area sqft',
      'bedrooms': bedrooms,
      'floorType': floorType,
      'vastuCompliance': vastu ? 'Strict Indian Vastu Shastra Standards' : 'None (Vastu principles disabled)',
    });
    return json.substring(2, json.length - 2);
  }

  String get summary => '$bedrooms BHK, ${_capital(facing)} Facing, $floorType, $area sqft specification.';

  PlanSpec copyWith({int? floors, int? area, String? bhk, String? facing, bool? vastu}) => PlanSpec(
      floors: floors ?? this.floors,
      area: area ?? this.area,
      bhk: bhk ?? this.bhk,
      facing: facing ?? this.facing,
      vastu: vastu ?? this.vastu);
}

/// A numbered mark on a plan. [x] and [y] run from 0 to 1 across the picture.
class PlanMark {
  const PlanMark(this.x, this.y, [this.note = '']);
  final double x;
  final double y;
  final String note;
}

class RoomSpec {
  const RoomSpec({
    this.room = 'Living Room',
    this.style = 'Modern Minimalist',
    this.palette = 'Warm Earthy',
    this.lighting = 'Natural Daylight',
    this.area = 200,
    this.budget = 500000,
    this.request = '',
  });
  final String room;
  final String style;
  final String palette;
  final String lighting;
  final int area;
  final int budget;
  final String request;

  String get title => '$room - $style';

  RoomSpec copyWith({String? room, String? style, String? palette, String? lighting, int? area, int? budget, String? request}) =>
      RoomSpec(
          room: room ?? this.room,
          style: style ?? this.style,
          palette: palette ?? this.palette,
          lighting: lighting ?? this.lighting,
          area: area ?? this.area,
          budget: budget ?? this.budget,
          request: request ?? this.request);
}
