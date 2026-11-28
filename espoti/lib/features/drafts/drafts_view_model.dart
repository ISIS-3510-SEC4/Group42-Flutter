import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../../models/meeting_draft.dart';
import 'drafts_repository.dart';

enum DraftsStatus { loading, ready, error }

/// State of the "My drafts" screen.
class DraftsViewModel extends ChangeNotifier {
  DraftsViewModel({
    DraftsRepository? repository,
    String? Function()? currentUserId,
  })  : _repository = repository ?? DraftsRepository.instance,
        _currentUserId =
            currentUserId ?? (() => FirebaseAuth.instance.currentUser?.uid);

  final DraftsRepository _repository;
  final String? Function() _currentUserId;

  DraftsStatus _status = DraftsStatus.loading;
  List<MeetingDraft> _drafts = const [];
  String? _error;
  bool _disposed = false;

  DraftsStatus get status => _status;
  List<MeetingDraft> get drafts => _drafts;
  String? get error => _error;

  Future<void> load() async {
    final uid = _currentUserId();
    if (uid == null) {
      _drafts = const [];
      _status = DraftsStatus.ready;
      _notify();
      return;
    }
    try {
      _drafts = await _repository.list(uid);
      _error = null;
      _status = DraftsStatus.ready;
    } catch (e) {
      debugPrint('DraftsViewModel: $e');
      _error = 'Drafts could not be loaded from this device.';
      _status = DraftsStatus.error;
    }
    _notify();
  }

  Future<void> delete(MeetingDraft draft) async {
    // Optimistic removal; reload if the delete fails.
    _drafts = [..._drafts]..removeWhere((d) => d.id == draft.id);
    _notify();
    try {
      await _repository.delete(draft.id, ownerUid: draft.ownerUid);
    } catch (e) {
      debugPrint('DraftsViewModel delete: $e');
      await load();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
