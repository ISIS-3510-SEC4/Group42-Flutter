import 'package:flutter/material.dart';

import '../../core/cache/lru_cache.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_dimensions.dart';
import '../../core/constants/input_limits.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/meeting_repository.dart';
import '../../core/services/meeting_voting_service.dart';
import '../../core/widgets/espoti_button.dart';
import '../../core/widgets/espoti_top_bar.dart';
import '../../models/meeting_record.dart';
import 'meeting_notes_store.dart';

/// "Meeting notes" (Sprint 4, mirror of Kotlin's MeetingNotesScreen): a
/// personal note about one meeting, saved only on this device, so it works
/// the same with or without connection. Open with
/// `arguments: {'meetingId': id}`.
/// Meetings that are not saved on the device (for example, ones the user was
/// invited to) are read from Firestore, which costs a paid read and a network
/// round trip every time the notes are opened. This LRU keeps the last 30 of
/// them (a few KB each) for [_meetingTtl]; after that they are read again,
/// because other participants can change the place or the status. Without
/// connection the last copy is used even if it is older.
final _meetingCache = LruCache<String, (MeetingRecord, DateTime)>(30);
const _meetingTtl = Duration(minutes: 5);

Future<MeetingRecord?> _loadMeeting(String id) async {
  final saved = await MeetingRepository.instance.byId(id);
  if (saved != null) return saved;
  final cached = _meetingCache.get(id);
  if (cached != null && DateTime.now().difference(cached.$2) < _meetingTtl) {
    return cached.$1;
  }
  final fetched = await MeetingVotingService.instance.fetchMeeting(id);
  if (fetched == null) return cached?.$1;
  _meetingCache.put(id, (fetched, DateTime.now()));
  return fetched;
}

class MeetingNotesPage extends StatefulWidget {
  const MeetingNotesPage({super.key});

  @override
  State<MeetingNotesPage> createState() => _MeetingNotesPageState();
}

class _MeetingNotesPageState extends State<MeetingNotesPage> {
  final _controller = TextEditingController();
  String? _meetingId;
  MeetingRecord? _meeting;
  MeetingNote? _note;
  String _savedContent = '';
  bool _didReadArgs = false;
  bool _loading = true;
  bool _saving = false;
  String? _message;
  String? _error;

  String? get _uid => AuthService().currentUser?.uid;

  bool get _hasUnsavedChanges => !_loading && _controller.text != _savedContent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didReadArgs) return;
    _didReadArgs = true;
    final args = ModalRoute.of(context)?.settings.arguments;
    _meetingId = args is Map ? args['meetingId'] as String? : null;
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = _meetingId;
    final uid = _uid;
    if (id == null || uid == null) {
      setState(() {
        _loading = false;
        _error = 'You must be logged in to view notes.';
      });
      return;
    }
    try {
      // The note (SQLite) and the meeting (device, cache or Firestore) are
      // independent, so they load at the same time instead of one after the
      // other.
      final (note, meeting) = await (
        MeetingNotesStore.instance.get(uid, id),
        _loadMeeting(id),
      ).wait;
      if (!mounted) return;
      _controller.text = note?.content ?? '';
      setState(() {
        _note = note;
        _meeting = meeting;
        _savedContent = _controller.text;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = "Couldn't load your meeting note.";
      });
    }
  }

  Future<void> _save() async {
    final id = _meetingId;
    final uid = _uid;
    if (id == null || uid == null || _saving) return;
    final content = _controller.text;
    setState(() {
      _saving = true;
      _message = null;
      _error = null;
    });
    try {
      final note = await MeetingNotesStore.instance.save(uid, id, content);
      if (!mounted) return;
      setState(() {
        _note = note;
        _savedContent = content;
        _message = 'Note saved on this device.';
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't save your note.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final id = _meetingId;
    final uid = _uid;
    if (id == null || uid == null || _saving) return;
    final confirmed = await _ask(
      title: 'Delete note?',
      message: 'This note will be permanently deleted from this device.',
      cancel: 'Cancel',
      confirm: 'Delete',
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _saving = true;
      _message = null;
      _error = null;
    });
    try {
      await MeetingNotesStore.instance.delete(uid, id);
      if (!mounted) return;
      _controller.clear();
      setState(() {
        _note = null;
        _savedContent = '';
        _message = 'Note deleted.';
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't delete your note.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmLeave() async {
    final leave = await _ask(
      title: 'Unsaved changes',
      message: "Your changes haven't been saved. Leave anyway?",
      cancel: 'Keep editing',
      confirm: 'Leave',
    );
    if (leave && mounted) Navigator.pop(context);
  }

  Future<bool> _ask({
    required String title,
    required String message,
    required String cancel,
    required String confirm,
  }) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(cancel)),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirm)),
        ],
      ),
    );
    return answer == true;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving && !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _confirmLeave();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(AppDimensions.paddingL,
                    AppDimensions.paddingM, AppDimensions.paddingL, AppDimensions.paddingS),
                child: EspotiTopBar(
                  title: 'Meeting notes',
                  trailing: IconButton(
                    icon: const Icon(Icons.arrow_back, color: AppColors.primaryBrown),
                    tooltip: 'Back',
                    onPressed: () => Navigator.maybePop(context),
                  ),
                ),
              ),
              const Divider(height: 1, color: AppColors.mauve30),
              Expanded(
                child: _loading
                    ? const Center(
                        child: CircularProgressIndicator(color: AppColors.primaryBrown))
                    : _body(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    final meeting = _meeting;
    final note = _note;
    const small = TextStyle(fontSize: 12, color: AppColors.textSecondary);
    return ListView(
      padding: const EdgeInsets.all(AppDimensions.paddingL),
      children: [
        const Text('Keep your personal notes about this meeting.', style: small),
        const SizedBox(height: AppDimensions.paddingM),
        if (meeting != null) ...[
          Text(
            meeting.activity,
            style: const TextStyle(
                fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text),
          ),
          Text(
            [
              '${meeting.dayLabel} ${meeting.timeLabel}'.trim(),
              if (meeting.placeName != null) meeting.placeName!,
            ].join(' · '),
            style: small,
          ),
        ] else
          const Text(
            "This meeting's details are not available without connection. Your note still works offline.",
            style: TextStyle(fontSize: 12, color: AppColors.orange),
          ),
        const SizedBox(height: AppDimensions.paddingM),
        TextField(
          controller: _controller,
          enabled: _meetingId != null && _uid != null,
          minLines: 6,
          maxLines: 12,
          maxLength: InputLimits.meetingNote,
          inputFormatters: [InputLimits.noEmoji],
          onChanged: (_) => setState(() {
            _message = null;
            _error = null;
          }),
          decoration: InputDecoration(
            labelText: 'Your notes',
            hintText: 'Write something about this meeting...',
            filled: true,
            fillColor: AppColors.orange50,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppDimensions.radiusM),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const Text(
          'Notes are saved locally on this device, so they also work without connection.',
          style: small,
        ),
        if (note != null)
          Text(
            'Last saved: ${note.updatedAt.toLocal().toString().split('.').first}',
            style: small,
          ),
        if (_hasUnsavedChanges)
          const Text('You have unsaved changes.',
              style: TextStyle(fontSize: 12, color: AppColors.orange)),
        if (_message != null)
          Text(_message!,
              style: const TextStyle(fontSize: 12, color: AppColors.primaryBrown)),
        if (_error != null)
          Text(_error!, style: TextStyle(fontSize: 12, color: Colors.red.shade700)),
        const SizedBox(height: AppDimensions.paddingL),
        SizedBox(
          width: double.infinity,
          child: EspotiButton(
            label: 'Save note',
            isLoading: _saving,
            onPressed: _hasUnsavedChanges ? _save : null,
          ),
        ),
        const SizedBox(height: AppDimensions.paddingM),
        SizedBox(
          width: double.infinity,
          child: EspotiButton(
            label: 'Delete note',
            variant: EspotiButtonVariant.secondary,
            onPressed: note == null || _saving ? null : _delete,
          ),
        ),
      ],
    );
  }
}
