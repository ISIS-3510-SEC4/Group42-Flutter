import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_dimensions.dart';
import '../../core/widgets/espoti_button.dart';
import '../../core/widgets/espoti_top_bar.dart';
import '../../core/widgets/sync_status_banner.dart';
import '../../models/coffee_contribution.dart';
import 'coffee_config.dart';
import 'coffee_view_model.dart';

/// Sprint 4 · New view: "Buy Me a Coffee" (Laura Sofia Vallejo).
///
/// Voluntary contributions in COP to support Espoti. It never blocks any
/// other feature and is reached from the main menu. See CoffeeViewModel for
/// the rules (verified results only, idempotent payment, offline recovery).
class BuyMeACoffeePage extends StatefulWidget {
  const BuyMeACoffeePage({super.key});

  @override
  State<BuyMeACoffeePage> createState() => _BuyMeACoffeePageState();
}

class _BuyMeACoffeePageState extends State<BuyMeACoffeePage> {
  late final CoffeeViewModel _viewModel = CoffeeViewModel(
    launcher: (url) => launchUrl(url, mode: LaunchMode.externalApplication),
  )..start();

  @override
  void dispose() {
    _viewModel.dispose();
    super.dispose();
  }

  Future<void> _confirmCancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel contribution?'),
        content: const Text(
            'If you already paid on the Wompi page, do not cancel: the result will appear here once it is verified.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep it')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Cancel contribution')),
        ],
      ),
    );
    if (ok == true) await _viewModel.cancelActive();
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
                  AppDimensions.paddingM, AppDimensions.paddingL, AppDimensions.paddingS),
              child: EspotiTopBar(
                title: 'Buy Me a Coffee',
                trailing: IconButton(
                  icon: const Icon(Icons.arrow_back, color: AppColors.primaryBrown),
                  tooltip: 'Back',
                  onPressed: () => Navigator.maybePop(context),
                ),
              ),
            ),
            const Divider(height: 1, color: AppColors.mauve30),
            Expanded(
              child: ListenableBuilder(
                listenable: _viewModel,
                builder: (context, _) => ListView(
                  padding: const EdgeInsets.all(AppDimensions.paddingL),
                  children: [
                    const SyncStatusBanner(),
                    const _Intro(),
                    const SizedBox(height: AppDimensions.paddingM),
                    _ModeBanner(configured: _viewModel.paymentsConfigured),
                    const SizedBox(height: AppDimensions.paddingL),
                    if (_viewModel.active == null ||
                        _viewModel.state == CoffeeFlowState.selecting ||
                        _viewModel.state == CoffeeFlowState.registering)
                      _AmountPicker(viewModel: _viewModel)
                    else
                      _ActiveContribution(
                        viewModel: _viewModel,
                        onCancel: _confirmCancel,
                      ),
                    if (_viewModel.history.isNotEmpty) ...[
                      const SizedBox(height: AppDimensions.paddingXL),
                      _History(items: _viewModel.history),
                    ],
                    const SizedBox(height: AppDimensions.paddingM),
                    Center(
                      child: TextButton(
                        onPressed: () => Navigator.maybePop(context),
                        child: const Text('Not now, back to Espoti'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: const BoxDecoration(
              color: AppColors.mauve30, shape: BoxShape.circle),
          child: const Icon(Icons.local_cafe, color: AppColors.primaryBrown, size: 30),
        ),
        const SizedBox(width: AppDimensions.paddingM),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Support Espoti', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              const Text(
                'Espoti is free and has no ads, so recommendations stay fair. '
                'A small, voluntary contribution helps us keep the servers running. '
                'Everything in the app keeps working whether you contribute or not.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 6),
              const Text('Thank you for being part of Espoti! ☕',
                  style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Transparency: sandbox (no real money) and prototype (no backend) notices.
class _ModeBanner extends StatelessWidget {
  final bool configured;
  const _ModeBanner({required this.configured});

  @override
  Widget build(BuildContext context) {
    final text = !configured
        ? 'Prototype: the payment backend is not configured. Contributions are registered but no payment is made.'
        : CoffeeConfig.isSandbox
            ? 'Test mode (Wompi sandbox): no real money is charged.'
            : 'Payments are processed by Wompi. Espoti never sees your card details.';
    return Container(
      padding: const EdgeInsets.all(AppDimensions.paddingM),
      decoration: BoxDecoration(
        color: AppColors.accent1,
        borderRadius: BorderRadius.circular(AppDimensions.radiusM),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, color: AppColors.primaryBrown, size: 20),
          const SizedBox(width: AppDimensions.paddingS),
          Expanded(
              child: Text(text,
                  style: const TextStyle(fontSize: 12, color: AppColors.text))),
        ],
      ),
    );
  }
}

class _AmountPicker extends StatelessWidget {
  final CoffeeViewModel viewModel;
  const _AmountPicker({required this.viewModel});

  @override
  Widget build(BuildContext context) {
    final amount = viewModel.amount;
    final error = viewModel.customSelected && viewModel.customText.isNotEmpty
        ? viewModel.amountError
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Choose an amount',
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: AppDimensions.paddingS),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final value in CoffeeConfig.suggestedAmountsCop)
              ChoiceChip(
                label: Text(CoffeeConfig.formatCop(value)),
                selected: viewModel.selectedSuggested == value,
                selectedColor: AppColors.orange50,
                onSelected: viewModel.busy ? null : (_) => viewModel.selectAmount(value),
              ),
            ChoiceChip(
              label: const Text('Other amount'),
              selected: viewModel.customSelected,
              selectedColor: AppColors.orange50,
              onSelected: viewModel.busy ? null : (_) => viewModel.selectCustom(),
            ),
          ],
        ),
        if (viewModel.customSelected) ...[
          const SizedBox(height: AppDimensions.paddingM),
          TextField(
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            onChanged: viewModel.setCustomText,
            decoration: InputDecoration(
              prefixText: '\$ ',
              suffixText: 'COP',
              hintText:
                  '${CoffeeConfig.minAmountCop} – ${CoffeeConfig.maxAmountCop}',
              errorText: error,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppDimensions.radiusS)),
            ),
          ),
        ],
        const SizedBox(height: AppDimensions.paddingL),
        // Summary
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppDimensions.paddingM),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.mauve30),
            borderRadius: BorderRadius.circular(AppDimensions.radiusM),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Summary',
                  style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.text)),
              const SizedBox(height: 6),
              _SummaryRow('Contribution',
                  amount == null ? '—' : CoffeeConfig.formatCop(amount)),
              _SummaryRow('Payment provider',
                  CoffeeConfig.isSandbox ? 'Wompi (sandbox)' : 'Wompi'),
              const _SummaryRow('Type', 'One-time, voluntary'),
            ],
          ),
        ),
        if (viewModel.message != null) ...[
          const SizedBox(height: AppDimensions.paddingM),
          Text(viewModel.message!,
              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        ],
        const SizedBox(height: AppDimensions.paddingL),
        EspotiButton(
          label: 'Continue to payment',
          isLoading: viewModel.busy,
          onPressed: viewModel.amountError == null ? viewModel.continueToPayment : null,
        ),
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final String value;
  const _SummaryRow(this.label, this.value);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            Flexible(
              child: Text(value,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text)),
            ),
          ],
        ),
      );
}

/// Contribution in progress or its result.
class _ActiveContribution extends StatelessWidget {
  final CoffeeViewModel viewModel;
  final VoidCallback onCancel;
  const _ActiveContribution({required this.viewModel, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final c = viewModel.active!;
    final state = viewModel.state;
    final (IconData icon, Color color, String title) = switch (state) {
      CoffeeFlowState.approved => (Icons.check_circle, Colors.green.shade700, 'Contribution verified'),
      CoffeeFlowState.failed => (Icons.error_outline, Colors.red.shade700, 'Payment not completed'),
      CoffeeFlowState.cancelled => (Icons.cancel_outlined, AppColors.textSecondary, 'Contribution cancelled'),
      CoffeeFlowState.savedOffline => (Icons.cloud_off, AppColors.orange, 'Saved, waiting for connection'),
      CoffeeFlowState.prototype => (Icons.science_outlined, AppColors.orange, 'Registered (prototype)'),
      CoffeeFlowState.openingCheckout => (Icons.open_in_new, AppColors.orange, 'Opening the payment page…'),
      _ => (Icons.hourglass_top, AppColors.orange, 'Pending verification'),
    };
    final pending = c.isPending;
    return Container(
      padding: const EdgeInsets.all(AppDimensions.paddingL),
      decoration: BoxDecoration(
        color: AppColors.mauve30.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppDimensions.radiusL),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, color: color),
            const SizedBox(width: AppDimensions.paddingS),
            Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text))),
          ]),
          const SizedBox(height: AppDimensions.paddingS),
          Text(CoffeeConfig.formatCop(c.amountCop),
              style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.bold, color: AppColors.primaryBrown)),
          Text('Reference ${c.reference.substring(0, 8)}',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          if (viewModel.message != null) ...[
            const SizedBox(height: AppDimensions.paddingS),
            Text(viewModel.message!,
                style: const TextStyle(fontSize: 13, color: AppColors.text)),
          ],
          const SizedBox(height: AppDimensions.paddingM),
          if (pending) ...[
            if (viewModel.paymentsConfigured)
              EspotiButton(
                label: c.status == CoffeeStatus.created
                    ? 'Continue to payment'
                    : 'Open payment page',
                isLoading: viewModel.busy,
                onPressed: viewModel.continueToPayment,
              ),
            const SizedBox(height: AppDimensions.paddingS),
            Row(
              children: [
                TextButton.icon(
                  onPressed: viewModel.busy ? null : viewModel.checkStatus,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Check status'),
                ),
                const Spacer(),
                TextButton(
                  onPressed: viewModel.busy ? null : onCancel,
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ] else
            EspotiButton(
              label: 'Done',
              variant: EspotiButtonVariant.secondary,
              onPressed: viewModel.startOver,
            ),
        ],
      ),
    );
  }
}

class _History extends StatelessWidget {
  final List<CoffeeContribution> items;
  const _History({required this.items});

  static String _label(CoffeeContribution c) {
    if (c.isVerifiedSuccess) return 'Verified';
    switch (c.status) {
      case CoffeeStatus.created:
        return 'Registered';
      case CoffeeStatus.checkoutOpened:
      case CoffeeStatus.approved:
        return 'Pending verification';
      case CoffeeStatus.declined:
        return 'Declined';
      case CoffeeStatus.voided:
        return 'Voided';
      case CoffeeStatus.error:
        return 'Error';
      case CoffeeStatus.cancelled:
        return 'Cancelled';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Your contributions',
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: AppDimensions.paddingS),
        for (final c in items.take(10))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              c.isVerifiedSuccess ? Icons.local_cafe : Icons.local_cafe_outlined,
              color: AppColors.primaryBrown,
            ),
            title: Text(CoffeeConfig.formatCop(c.amountCop)),
            subtitle: Text(DateTime.fromMillisecondsSinceEpoch(c.createdAt)
                .toLocal()
                .toString()
                .split('.')
                .first),
            trailing: Chip(
              label: Text(_label(c), style: const TextStyle(fontSize: 11)),
              backgroundColor:
                  c.isVerifiedSuccess ? AppColors.accent1 : AppColors.mauve30,
            ),
          ),
      ],
    );
  }
}
