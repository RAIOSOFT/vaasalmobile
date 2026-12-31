import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/uploads.dart';
import '../../../core/widgets.dart';
import '../../auth/auth_repository.dart';
import 'marks.dart';
import 'plan.dart';
import 'plan_api.dart';
import 'plan_repository.dart';
import 'prompts.dart';
import 'sharing.dart';
import 'specs.dart';

/// Results made this session and the one being worked on. Kept outside the screens, so leaving one
/// while a picture is being made never loses a result that was paid for.
class Studio<T> {
  const Studio({this.items = const [], this.index = 0, this.busy = false, this.reading = false, this.error});
  final List<T> items;
  final int index;

  /// A picture is being made.
  final bool busy;

  /// The picture is ready and its notes are on the way.
  final bool reading;
  final String? error;

  /// One at a time: nothing new starts until the last result is complete.
  bool get working => busy || reading;

  T? get current => index < items.length ? items[index] : null;

  Studio<T> copyWith({List<T>? items, int? index, bool? busy, bool? reading, String? error}) => Studio(
      items: items ?? this.items,
      index: index ?? this.index,
      busy: busy ?? this.busy,
      reading: reading ?? this.reading,
      error: error);
}

abstract class StudioController<T> extends Notifier<Studio<T>> {
  Future<void> Function()? _retry;
  bool Function(T a, T b) get same;

  @override
  Studio<T> build() {
    // Starts empty for each person who signs in.
    ref.watch(uidProvider);
    _retry = null;
    return Studio<T>();
  }

  String get _uid => ref.read(uidProvider) ?? (throw const AppError('Sign in to use Plan AI.'));

  void select(int index) => state = state.copyWith(index: index);

  /// Shows an earlier result, to look at or carry on from.
  void open(T item) {
    final at = state.items.indexWhere((i) => same(i, item));
    state = at >= 0 ? state.copyWith(index: at) : state.copyWith(items: [...state.items, item], index: state.items.length);
  }

  void retry() => _retry?.call();
  void dismissError() => state = state.copyWith();

  Future<void> _work(Future<void> Function() job) async {
    if (state.working) return;
    _retry = () => _work(job);
    state = state.copyWith(busy: true);
    try {
      await job();
      if (ref.mounted) state = state.copyWith(busy: false, reading: false);
    } catch (e, st) {
      debugPrint('Plan AI failed: $e\n$st');
      if (ref.mounted) state = state.copyWith(busy: false, reading: false, error: errorText(e));
    }
  }

  void _add(T item, {required bool reading}) {
    if (ref.mounted) state = Studio(items: [...state.items, item], index: state.items.length, reading: reading);
  }

  /// Tokens are taken only once there is a picture to show for them. Failing to take them doesn't hide it.
  Future<void> _charge(Future<void> Function() take) async {
    try {
      await take();
    } catch (e) {
      debugPrint('Tokens not taken: $e');
    }
  }

  /// A web address for the picture. Some answers carry the picture itself, which is too big for the history.
  Future<String> _hosted(Uploader uploader, PlanApi api, String image, String folder, String id) async {
    if (!image.startsWith('data:')) return image;
    final type = image.substring(5, image.indexOf(';'));
    final name = '$id.${type.split('/').last}';
    return (await uploader.upload(folder, PickedMedia(name: name, bytes: await api.picture(image), type: type), fileName: name)).url;
  }
}

final floorStudioProvider = NotifierProvider<FloorStudio, Studio<FloorPlan>>(FloorStudio.new);

class FloorStudio extends StudioController<FloorPlan> {
  @override
  bool Function(FloorPlan a, FloorPlan b) get same => (a, b) => a.imageUrl == b.imageUrl && a.group?.id == b.group?.id;

  Future<void> create(PlanSpec spec) => _work(() async {
        final prompts = await ref.read(promptsProvider.future);
        final guide = await ref.read(planApiProvider).similarPlan(spec) ?? '';
        await _draw(spec,
            job: AiJob.newPlan,
            kind: 'generation',
            prompt: prompts.plan(spec),
            imageUrl: guide,
            description: guide.isEmpty
                ? 'Generate a new floor plan from the prompt requirements'
                : 'Generate a new floor plan from the image reference',
            log: spec.request,
            about: spec.request);
      });

  /// A different layout with the same rooms.
  Future<void> another(FloorPlan from) => _work(() async {
        final prompt = (await ref.read(promptsProvider.future)).plan(from.spec, variation: true);
        await _draw(from.spec,
            job: AiJob.newPlan,
            kind: 'alternative',
            prompt: prompt,
            imageUrl: from.imageUrl,
            description: from.spec.summary,
            from: from,
            log: 'Another layout of ${from.spec.title}',
            about: prompt);
      });

  Future<void> change(FloorPlan from, {String text = '', List<PlanMark> marks = const []}) => _work(() async {
        final prompts = await ref.read(promptsProvider.future);
        var picture = from.imageUrl;
        if (marks.isNotEmpty) {
          final marked = await drawMarks(await ref.read(planApiProvider).picture(from.imageUrl), marks);
          final name = 'marked_image_${nowMs()}.jpg';
          picture = (await ref
                  .read(uploaderProvider)
                  .upload('plan_modifications', PickedMedia(name: name, bytes: marked, type: 'image/jpeg'), fileName: name))
              .url;
        }
        final log = [text, for (final (i, m) in marks.indexed) 'Mark ${i + 1}: ${m.note}'].where((s) => s.isNotEmpty).join('\n');
        await _draw(from.spec,
            job: AiJob.changePlan,
            kind: 'modification',
            prompt: prompts.change(from.spec, imageUrl: from.imageUrl, text: text, marks: marks),
            imageUrl: picture,
            description: from.spec.summary,
            from: from,
            log: log,
            about: text.isEmpty ? 'Architectural floor plan modification based on marked area and user instructions.' : text);
      });

  Future<void> _draw(PlanSpec spec,
      {required AiJob job,
      required String kind,
      required String prompt,
      required String imageUrl,
      required String description,
      required String log,
      required String about,
      FloorPlan? from}) async {
    final uid = _uid, me = ref.read(appUserProvider).value, email = ref.read(emailProvider) ?? '', group = from?.group;
    final api = ref.read(planApiProvider), repository = ref.read(planRepositoryProvider), uploader = ref.read(uploaderProvider);
    final sharing = ref.read(sharingRepositoryProvider);
    final prompts = await ref.read(promptsProvider.future);
    final cost = await repository.price(job);
    final id = newId('plan');

    final answer = await api.draw(prompt: prompt, id: id, imageUrl: imageUrl, description: description);
    if (answer.image.isEmpty) throw const AppError('Plan AI answered without a drawing. No tokens were used. Please try again.');
    final url = await _hosted(uploader, api, answer.image, 'floor-plans', id);
    var plan = FloorPlan(id: id, imageUrl: url, spec: spec, kind: kind, group: group).withAnswer(answer);
    _add(plan, reading: true);
    await _charge(() => group == null ? repository.charge(uid, job, cost, log) : sharing.charge(uid, email, group, cost));

    // The group sees the drawing straight away; its notes follow.
    String? messageId;
    if (group != null && me != null) {
      try {
        messageId = await sharing.send(me, group, kind == 'alternative' ? 'Drew another layout.' : 'Changed the plan: $log',
            picture: url, drawn: true, notes: plan.notes);
      } catch (e) {
        debugPrint('Drawing not sent to the chat: $e');
      }
    }

    String? historyId;
    try {
      historyId = await repository.logPlan(uid, plan, prompt: log, fromUrl: from?.imageUrl);
    } catch (e) {
      debugPrint('History not saved: $e');
    }
    try {
      final request = prompts.describe(spec, about, compare: from != null);
      plan = plan.withAnswer(await api.describe(prompt: request, imageUrl: url, previousUrl: from?.imageUrl));
      if (ref.mounted) state = state.copyWith(items: [for (final p in state.items) p.id == id ? plan : p], reading: false);
      if (historyId != null) await repository.updateLog(uid, historyId, plan);
      if (messageId != null) await sharing.edit(group!.id, messageId, plan.notes);
    } catch (e) {
      // The drawing stands on its own; the screen says the sizes are missing.
      debugPrint('No details for the plan: $e');
    }
  }
}

final roomStudioProvider = NotifierProvider<RoomStudio, Studio<RoomDesign>>(RoomStudio.new);

class RoomStudio extends StudioController<RoomDesign> {
  @override
  bool Function(RoomDesign a, RoomDesign b) get same => (a, b) => a.imageUrl == b.imageUrl;

  /// Designs from a photo just taken or picked, or from [photoUrl] when it is already online.
  Future<void> create(RoomSpec spec, {PickedMedia? photo, String? photoUrl}) {
    var url = photoUrl;
    return _work(() async {
      final id = newId('room');
      // Kept across retries, so the photo is uploaded once.
      url ??= (await ref.read(uploaderProvider).upload('vimana-uploads', photo!, fileName: '$id.${photo.extension}')).url;
      await _render(spec, id: id, job: AiJob.newRoom, from: url!, fromPhoto: true);
    });
  }

  Future<void> restyle(RoomDesign from, RoomSpec spec) =>
      _work(() => _render(spec, id: newId('modify'), job: AiJob.changeRoom, from: from.imageUrl, fromPhoto: false));

  Future<void> _render(RoomSpec spec, {required String id, required AiJob job, required String from, required bool fromPhoto}) async {
    final uid = _uid;
    final api = ref.read(planApiProvider), repository = ref.read(planRepositoryProvider), uploader = ref.read(uploaderProvider);
    final prompts = await ref.read(promptsProvider.future);
    final cost = await repository.price(job);

    final answer = await api.room(prompt: prompts.room(spec, change: !fromPhoto), id: id, imageUrl: from, spec: spec, change: !fromPhoto);
    if (answer.image.isEmpty || answer.image == from) {
      throw const AppError('Plan AI answered without a new picture. No tokens were used. Please try again.');
    }
    final design = RoomDesign(
        id: 'vimana_${nowMs()}',
        imageUrl: await _hosted(uploader, api, answer.image, 'vimana-uploads', '${id}_result'),
        beforeUrl: from,
        fromPhoto: fromPhoto,
        spec: spec);
    _add(design, reading: false);
    final what = '${spec.style} ${spec.room}';
    await _charge(() => repository.charge(uid, job, cost,
        fromPhoto ? '$what interior design' : 'Modify design: $what${spec.request.isEmpty ? '' : ' - ${spec.request}'}'));
    try {
      await repository.logRoom(uid, design, job: job);
    } catch (e) {
      debugPrint('History not saved: $e');
    }
  }
}

/// Rejects files that aren't a usable photo before anything is spent on them.
Future<void> checkRoomPhoto(PickedMedia photo) async {
  try {
    final info = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(photo.bytes));
    final small = info.width < 120 || info.height < 120;
    info.dispose();
    if (small) throw const AppError('That photo is too small. Choose a clearer one of the room.');
  } on AppError {
    rethrow;
  } catch (_) {
    throw const AppError("That file can't be read as a photo. Choose another one.");
  }
}
