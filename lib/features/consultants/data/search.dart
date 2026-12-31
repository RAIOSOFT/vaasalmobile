import 'consultant.dart';

/// The web's search rules (location-hierarchy.service.ts), without its online place lookup.
const _alias = {
  'trivandrum': 'thiruvananthapuram', 'thiruvanathapuram': 'thiruvananthapuram', 'thiruvanandapuram': 'thiruvananthapuram',
  'tvm': 'thiruvananthapuram', 'cochin': 'kochi', 'ernakulam': 'kochi', 'ekm': 'kochi', 'calicut': 'kozhikode',
  'clt': 'kozhikode', 'kkd': 'kozhikode', 'quilon': 'kollam', 'qln': 'kollam', 'trichur': 'thrissur', 'tcr': 'thrissur',
  'palghat': 'palakkad', 'pkd': 'palakkad', 'cannanore': 'kannur', 'cnr': 'kannur', 'alleppey': 'alappuzha',
  'alp': 'alappuzha', 'ktm': 'kottayam', 'mlp': 'malappuram', 'pta': 'pathanamthitta', 'kasargod': 'kasaragod',
  'ksd': 'kasaragod', 'idk': 'idukki', 'wynad': 'wayanad', 'wyd': 'wayanad', 'bangalore': 'bengaluru', 'blr': 'bengaluru',
  'madras': 'chennai', 'maa': 'chennai', 'bombay': 'mumbai', 'bom': 'mumbai', 'gurgaon': 'gurugram', 'calcutta': 'kolkata',
  'baroda': 'vadodara', 'poona': 'pune', 'benares': 'varanasi', 'pondicherry': 'puducherry', 'secunderabad': 'hyderabad',
  'hyd': 'hyderabad', 'ncr': 'delhi', 'new delhi': 'delhi', 'del': 'delhi', 'dxb': 'dubai', 'uae': 'united arab emirates',
};
const _filler = {
  'city', 'town', 'district', 'north', 'south', 'east', 'west', 'central', 'junction', 'road', 'post', 'office',
};
const _joining = {'in', 'at', 'near', 'for', 'and', 'the'};

String _clean(String s) => s.toLowerCase().replaceAll(RegExp(r"[.,\-/_()']"), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
String _known(String s) => _alias[s] ?? s;

/// Whole words only, so "Pala" does not find Palakkad.
bool _samePlace(String place, String query) {
  final a = _clean(place);
  if (a.isEmpty) return false;
  if (_known(a) == _known(query)) return true;
  Set<String> words(String s) => {for (final w in s.split(' ')) if (w.length > 2 && !_filler.contains(w)) _known(w)};
  return words(a).intersection(words(query)).isNotEmpty;
}

bool _matchesPlace(Area p, String query) =>
    p.pincode == query || _clean(p.state) == query || [p.name, p.city, p.district].any((s) => _samePlace(s, query));

bool servesPlace(Consultant c, String place) => [...c.places, ...c.serves].any((p) => _matchesPlace(p, _clean(place)));

/// Matches name, skill or place, or a mix such as "architect in Kochi".
bool matchesSearch(Consultant c, String text) {
  final query = _clean(text);
  if (query.isEmpty) return true;
  final about = [c.name, c.firm, c.role, c.category, c.type, ...c.skills].map(_clean).join(' | ');
  bool one(String q) => about.contains(q) || servesPlace(c, q);
  if (one(query)) return true;
  final words = query.split(' ').where((w) => w.length > 1 && !_joining.contains(w)).toList();
  return words.isNotEmpty && words.every(one);
}
