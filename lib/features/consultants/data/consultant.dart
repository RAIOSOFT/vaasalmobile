/// `vaasal-consultant/{id}`. Only what the public profile shows is read here.
class Consultant {
  Consultant(this.id, Map<String, dynamic> d)
      : ownerUid = _s(d['createdBy']),
        name = _s(d['name']),
        firm = _s(d['firmName']),
        role = _s(d['role']),
        category = _s(d['category']),
        type = _s(d['consultantType']),
        status = _s(d['status']),
        bio = _s(d['bio']),
        office = _s(d['location']),
        pincode = _s(d['pincode']),
        avatar = _s(d['avatarUrl']),
        cover = _first([d['coverImageUrl'], d['coverImage']]),
        experience = experienceText(d['experienceYears']),
        rating = d['rating'] is num ? d['rating'] as num : 0,
        reviewCount = d['reviewCount'] is num ? (d['reviewCount'] as num).toInt() : 0,
        availableNow = d['availableNow'] == true,
        skills = _skills(d),
        languages = _list(d['languagesSpoken']),
        places = [
          if (_s(d['location']).isNotEmpty || _s(d['city']).isNotEmpty || _s(d['pincode']).isNotEmpty)
            Area(name: '', city: _first([d['city'], d['location']]), district: _s(d['district']), state: _s(d['state']),
                country: _s(d['country']), pincode: _s(d['pincode'])),
        ],
        serves = [
          if (d['serviceLocations'] case final List<dynamic> l)
            for (final p in l)
              if (p is Map)
                Area(name: _s(p['placeName']), city: _s(p['city']), district: _s(p['district']), state: _s(p['state']),
                    country: _s(p['country']), pincode: _s(p['pincode']))
              else if (_s(p).isNotEmpty)
                Area(name: _s(p)),
        ],
        links = _links(d);

  final String id, ownerUid, name, firm, role, category, type, status, bio, office, pincode, avatar, cover, experience;
  final num rating;
  final int reviewCount;
  final bool availableNow;
  final List<String> skills, languages;
  final List<Area> places, serves;

  /// Label to web address.
  final Map<String, String> links;

  String get title => firm.isNotEmpty ? firm : (name.isEmpty ? 'Consultant' : name);
  String get kind => [type, role, category].firstWhere((s) => s.isNotEmpty, orElse: () => 'Consultant');
  bool get verified => status == 'Approved';
  bool get listed => status != 'Rejected';
  bool get rated => reviewCount > 0 && rating > 0;
  bool isOwn(String? uid) => uid != null && (ownerUid == uid || id == uid);

  /// The office, or the first area served. The web saves "India" when no office was given.
  String get place {
    if (office.isNotEmpty && office.toLowerCase() != 'india') return office;
    final areas = serves.map((p) => p.label).where((l) => l.isNotEmpty).toSet().toList();
    return switch (areas.length) { 0 => '', 1 => areas.first, final n => '${areas.first} and ${n - 1} more' };
  }
}

class Area {
  const Area({required this.name, this.city = '', this.district = '', this.state = '', this.country = '', this.pincode = ''});
  final String name, city, district, state, country, pincode;

  String get label {
    final main = [name, city, district].firstWhere((s) => s.isNotEmpty, orElse: () => '');
    final parts = [if (main.isNotEmpty) main, if (state.isNotEmpty && state.toLowerCase() != main.toLowerCase()) state];
    if (parts.isEmpty && country.isNotEmpty) parts.add(country);
    return [...parts, if (pincode.isNotEmpty && !main.contains(pincode)) pincode].join(', ');
  }
}

/// `vaasal-consultant/{id}/projects/{projectId}`.
class Project {
  Project(this.id, Map<String, dynamic> d)
      : name = _s(d['name']),
        category = _s(d['category']),
        role = _s(d['role']),
        status = _s(d['status']),
        year = _s(d['completionYear']),
        place = [_s(d['city']), _s(d['state'])].where((s) => s.isNotEmpty).join(', '),
        description = _s(d['description']),
        cover = _first([d['coverImage'], ..._list(d['galleryImages'])]),
        gallery = _list(d['galleryImages']),
        beforeAfter = [
          if (d['beforeAfterImages'] case final List<dynamic> l)
            for (final p in l.whereType<Map<dynamic, dynamic>>())
              if (_s(p['before']).isNotEmpty && _s(p['after']).isNotEmpty) (before: _s(p['before']), after: _s(p['after'])),
        ],
        // The web form once saved this sample clip for everyone.
        video = _s(d['videoUrl']).contains('w3schools.com') ? '' : _s(d['videoUrl']),
        facts = [
          if (d['metrics'] case final Map<dynamic, dynamic> m)
            for (final (key, label) in const [
              ('area', 'Area'), ('budget', 'Budget'), ('duration', 'Duration'), ('floors', 'Floors'), ('clientType', 'Client'),
            ])
              if (_s(m[key]).isNotEmpty) (label, _s(m[key])),
        ],
        files = [
          if (d['attachments'] case final List<dynamic> l)
            for (final f in l.whereType<Map<dynamic, dynamic>>())
              if (_s(f['fileUrl']).startsWith('http')) (name: _s(f['name']), url: _s(f['fileUrl'])),
        ],
        featured = d['featured'] == true,
        shown = d['isDeleted'] != true && (_s(d['visibility']).isEmpty || d['visibility'] == 'Public'),
        createdAt = _ms(d['timestamp']);

  final String id, name, category, role, status, year, place, description, cover, video;
  final List<String> gallery;
  final List<({String before, String after})> beforeAfter;
  final List<(String, String)> facts;
  final List<({String name, String url})> files;
  final bool featured, shown;
  final int createdAt;
}

/// `vaasal-consultant/{id}/reviews/{reviewId}`.
class Review {
  Review(Map<String, dynamic> d)
      : name = _first([d['reviewerName'], 'Customer']),
        rating = d['rating'] is num ? d['rating'] as num : 0,
        comment = _s(d['comment']),
        createdAt = _ms(d['createdAt']);
  final String name, comment;
  final num rating;
  final int createdAt;
}

/// "5+" and 5 become "5+ years of experience" and "5 years of experience".
String experienceText(Object? value) {
  final raw = _s(value);
  if (raw.isEmpty || raw == '0' || raw == '—') return '';
  if (raw.toLowerCase() == 'fresher') return 'Fresher';
  final n = raw.replaceAll(RegExp(r'\s*(years|year|yrs|yr)\b', caseSensitive: false), '').trim();
  return n == '1' ? '1 year of experience' : '$n years of experience';
}

String _s(Object? v) => v == null || v is Map || v is List ? '' : '$v'.trim();
String _first(List<Object?> values) => values.map(_s).firstWhere((s) => s.isNotEmpty, orElse: () => '');
int _ms(Object? v) => v is num ? v.toInt() : 0;
List<String> _list(Object? v) => switch (v) {
      List() => [for (final x in v) if (_s(x).isNotEmpty) _s(x)],
      String() => [for (final x in v.split(',')) if (x.trim().isNotEmpty) x.trim()],
      _ => const [],
    };

/// The web has saved these under four names over time.
List<String> _skills(Map<String, dynamic> d) =>
    [for (final k in const ['skills', 'specializations', 'specialization', 'services']) _list(d[k])]
        .firstWhere((l) => l.isNotEmpty, orElse: () => const []);

Map<String, String> _links(Map<String, dynamic> d) {
  final socials = d['socials'] is Map ? d['socials'] as Map<dynamic, dynamic> : const <dynamic, dynamic>{};
  final links = <String, String>{};
  for (final (key, label) in const [
    ('website', 'Website'), ('instagram', 'Instagram'), ('facebook', 'Facebook'), ('youtube', 'YouTube'),
    ('linkedin', 'LinkedIn'), ('pinterest', 'Pinterest'), ('behance', 'Behance'), ('socialLink', 'Other link'),
  ]) {
    final raw = _first([socials[key], d[key]]);
    if (raw.isEmpty) continue;
    final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    // Typed by other people: only ever open web pages.
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme) || !uri.host.contains('.')) continue;
    if (!links.containsValue('$uri')) links[label] = '$uri';
  }
  return links;
}
