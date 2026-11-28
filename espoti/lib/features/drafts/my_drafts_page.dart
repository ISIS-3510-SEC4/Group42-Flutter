import 'package:flutter/material.dart';

import '../../app/routes.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_dimensions.dart';
import '../../core/widgets/espoti_top_bar.dart';
import '../../models/meeting_draft.dart';
import 'drafts_view_model.dart';

/// "My drafts": meetings saved on this device but not scheduled yet.
/// Tap to resume in Create meeting; swipe or use the icon to delete.
class MyDraftsPage extends StatefulWidget {
  const MyDraftsPage({super.key});

  @override
  State<MyDraftsPage> createState() => _MyDraftsPageState();
}

class _MyDraftsPageState extends State<MyDraftsPage> {
  final _vm = DraftsViewModel();

  @override
  void initState() {
    super.initState();
    _vm.load();
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  Future<void> _resume(MeetingDraft draft) async {
    await Navigator.pushNamed(context, AppRoutes.createMeeting,
        arguments: {'draft': draft});
    // The draft may have been updated or turned into a meeting.
    if (mounted) _vm.load();
  }

  Future<bool> _confirmDelete(MeetingDraft draft) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete draft?'),
        content: Text('"${draft.title}" will be removed from this device.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red.shade700),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _deleteWithConfirm(MeetingDraft draft) async {
    if (await _confirmDelete(draft)) await _delete(draft);
  }

  Future<void> _delete(MeetingDraft draft) async {
    await _vm.delete(draft);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Draft deleted')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppDimensions.paddingL,
                  AppDimensions.paddingM, AppDimensions.paddingL, 0),
              child: EspotiTopBar(
                title: 'My drafts',
                trailing: IconButton(
                  icon: const Icon(Icons.arrow_back,
                      color: AppColors.primaryBrown),
                  tooltip: 'Back',
                  onPressed: () => Navigator.maybePop(context),
                ),
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: _vm,
                builder: (context, _) {
                  if (_vm.status == DraftsStatus.loading) {
                    return const Center(
                      child: CircularProgressIndicator(
                          color: AppColors.primaryBrown),
                    );
                  }
                  if (_vm.status == DraftsStatus.error) {
                    return _Message(
                      icon: Icons.error_outline,
                      text: _vm.error ?? 'Drafts could not be loaded.',
                      action: TextButton(
                          onPressed: _vm.load, child: const Text('Retry')),
                    );
                  }
                  final drafts = _vm.drafts;
                  if (drafts.isEmpty) {
                    return _Message(
                      icon: Icons.edit_note,
                      text: 'No drafts yet.\nUse "Save as draft" while '
                          'creating a meeting to finish it later.',
                      action: TextButton(
                        onPressed: () => Navigator.pushNamed(
                            context, AppRoutes.createMeeting),
                        child: const Text('Create meeting'),
                      ),
                    );
                  }
                  return RefreshIndicator(
                    onRefresh: _vm.load,
                    child: ListView.builder(
                      padding: const EdgeInsets.all(AppDimensions.paddingL),
                      itemCount: drafts.length,
                      itemBuilder: (context, i) {
                        final draft = drafts[i];
                        return Dismissible(
                          key: ValueKey(draft.id),
                          direction: DismissDirection.endToStart,
                          confirmDismiss: (_) => _confirmDelete(draft),
                          onDismissed: (_) => _delete(draft),
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 20),
                            margin: const EdgeInsets.only(
                                bottom: AppDimensions.paddingS),
                            decoration: BoxDecoration(
                              color: Colors.red.shade700,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.delete,
                                color: AppColors.white),
                          ),
                          child: _DraftTile(
                            draft: draft,
                            onTap: () => _resume(draft),
                            onDelete: () => _deleteWithConfirm(draft),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DraftTile extends StatelessWidget {
  final MeetingDraft draft;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _DraftTile(
      {required this.draft, required this.onTap, required this.onDelete});

  String _two(int v) => v.toString().padLeft(2, '0');

  String get _edited {
    final d = draft.updatedAt;
    return 'Edited ${d.year}-${_two(d.month)}-${_two(d.day)} '
        '${_two(d.hour)}:${_two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final when = [draft.date, draft.time].where((s) => s.isNotEmpty).join(' · ');
    final details = [
      if (when.isNotEmpty) when,
      if (draft.transitMode != null) draft.transitMode!.label,
      if (draft.invitees.isNotEmpty)
        '${draft.invitees.length} invitee${draft.invitees.length == 1 ? '' : 's'}',
      if (draft.hasPoint) 'Point chosen',
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(bottom: AppDimensions.paddingS),
      color: AppColors.white,
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.mauve30),
      ),
      child: ListTile(
        onTap: onTap,
        leading: const CircleAvatar(
          backgroundColor: AppColors.orange50,
          child: Icon(Icons.edit_note, color: AppColors.primaryBrown),
        ),
        title: Text(draft.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontWeight: FontWeight.w600, color: AppColors.text)),
        subtitle: Text(
          details.isEmpty ? _edited : '$details\n$_edited',
          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
        isThreeLine: details.isNotEmpty,
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline, color: AppColors.primaryBrown),
          tooltip: 'Delete draft',
          onPressed: onDelete,
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;

  const _Message({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppDimensions.paddingL),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: AppColors.textSecondary),
            const SizedBox(height: AppDimensions.paddingM),
            Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary)),
            if (action != null) action!,
          ],
        ),
      ),
    );
  }
}
