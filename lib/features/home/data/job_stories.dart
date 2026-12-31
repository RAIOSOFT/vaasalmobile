import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../home_owner/data/jobs.dart';

/// When each job was last opened on this phone, so Home can ring the ones with something new.
class SeenJobs extends Notifier<Map<String, int>> {
  static const _prefix = 'job-seen-';

  @override
  Map<String, int> build() {
    final prefs = ref.watch(prefsProvider);
    return {
      for (final k in prefs.getKeys())
        if (k.startsWith(_prefix)) k.substring(_prefix.length): prefs.getInt(k) ?? 0,
    };
  }

  void see(Job job) {
    if ((state[job.id] ?? 0) >= job.activeAt) return;
    state = {...state, job.id: job.activeAt};
    ref.read(prefsProvider).setInt('$_prefix${job.id}', job.activeAt);
  }
}

final seenJobsProvider = NotifierProvider<SeenJobs, Map<String, int>>(SeenJobs.new);
