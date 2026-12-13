import 'package:dart_nostr/nostr/model/event/event.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/core/automation/automation_id.dart';
import 'package:satonero_mobile/core/automation/automation_ids.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/data/models/enums/action.dart' as mostro_action;
import 'package:satonero_mobile/data/models/enums/status.dart';
import 'package:satonero_mobile/data/models/enums/order_type.dart';
import 'package:satonero_mobile/data/models/nostr_event.dart';
import 'package:satonero_mobile/features/cashu/cashu_mint_info_card.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/order/widgets/order_app_bar.dart';
import 'package:satonero_mobile/shared/providers.dart';
import 'package:satonero_mobile/shared/widgets/order_cards.dart';

import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/utils/currency_utils.dart';

import 'package:satonero_mobile/shared/widgets/custom_card.dart';
import 'package:satonero_mobile/shared/providers/time_provider.dart';
import 'package:satonero_mobile/shared/widgets/dynamic_countdown_widget.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/mostro_service.dart'
    show CashuEscrowUnsupportedException;
import 'package:satonero_mobile/shared/utils/snack_bar_helper.dart';

class TakeOrderScreen extends ConsumerStatefulWidget {
  final String orderId;
  final OrderType orderType;
  final TextEditingController _fiatAmountController = TextEditingController();
  final TextEditingController _lndAddressController = TextEditingController();
  final TextTheme textTheme = AppTheme.theme.textTheme;

  TakeOrderScreen({super.key, required this.orderId, required this.orderType});

  @override
  ConsumerState<TakeOrderScreen> createState() => _TakeOrderScreenState();
}

class _TakeOrderScreenState extends ConsumerState<TakeOrderScreen> {
  /// Surface a failed take to the user.
  ///
  /// A Cashu-escrow node refuses the trade before publishing anything, so the
  /// only thing the user needs is the localized explanation. Any other failure
  /// keeps the previous behaviour: it is logged by the caller and stays silent
  /// here, as it was before this method existed.
  ///
  /// [messenger], [overlay] and the metrics are captured by the caller *before*
  /// the await, because a [ScaffoldMessengerState] sits above the Navigator and
  /// cannot reach an overlay once the frame has moved on.
  void _showTakeFailure(
    Object error, {
    required ScaffoldMessengerState messenger,
    required OverlayState? overlay,
    required double screenHeight,
    required double statusBarHeight,
  }) {
    if (error is! CashuEscrowUnsupportedException) return;
    SnackBarHelper.showTopSnackBarAsync(
      messenger: messenger,
      screenHeight: screenHeight,
      statusBarHeight: statusBarHeight,
      overlay: overlay,
      message: S.of(context)!.cashuEscrowUnsupported,
    );
  }

  bool _isSubmitting = false;
  dynamic _lastSeenAction;

  @override
  Widget build(BuildContext context) {
    final order = ref.watch(eventProvider(widget.orderId));
    final orderEventsAsync = ref.watch(orderEventsProvider);

    // Listen for messages to reset loading state on CantDo
    ref.listen(mostroMessageStreamProvider(widget.orderId), (_, next) {
      next.whenData((msg) {
        if (msg == null || msg.action == _lastSeenAction) return;
        _lastSeenAction = msg.action;

        // Reset loading state when Mostro rejects or cancels the take attempt.
        // Only cantDo and canceled can arrive for an order in pending status
        // per the Mostro protocol — cooperative/admin actions and later-stage
        // outcomes (released, paymentFailed, etc.) cannot occur at this point.
        if ((msg.action == mostro_action.Action.cantDo ||
                msg.action == mostro_action.Action.canceled) &&
            _isSubmitting) {
          setState(() {
            _isSubmitting = false;
          });
        }
      });
    });

    return Scaffold(
      backgroundColor: AppTheme.colors(context).scaffoldBackground,
      appBar: OrderAppBar(
        title: widget.orderType == OrderType.buy
            ? S.of(context)!.buyOrderDetailsTitle
            : S.of(context)!.sellOrderDetailsTitle,
      ),
      body: order == null
          ? Center(
              // Show spinner until the stream has emitted at least once.
              // isLoading is not reliable here because orderEventsProvider
              // is a StreamProvider backed by a repository that updates in
              // place on settings changes (e.g. updateMostroInstance),
              // so the stream never re-enters loading after a Mostro switch.
              // Using !hasValue ensures we wait for the first emission
              // before showing the empty-state icon.
              child: !orderEventsAsync.hasValue
                  ? const CircularProgressIndicator()
                  : Icon(
                      Icons.search_off,
                      size: 48,
                      color: AppTheme.colors(context).textInactive,
                    ),
            )
          : SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16.0,
                16.0,
                16.0,
                16.0 + MediaQuery.of(context).viewPadding.bottom,
              ),
              child: Column(
                children: [
                  const SizedBox(height: 16),
                  _buildSellerAmount(ref, order),
                  const SizedBox(height: 16),
                  _buildPaymentMethod(context, order),
                  const SizedBox(height: 16),
                  // Escrow summary: shows the backend (Cashu/Lightning) and —
                  // for a Cashu order — the exact mint being trusted, so the
                  // taker sees it before committing to the trade.
                  CashuMintInfoCard(mintUrl: order.cashuMintUrl),
                  const SizedBox(height: 16),
                  _buildCreatedOn(order),
                  const SizedBox(height: 16),
                  _buildOrderId(context),
                  const SizedBox(height: 16),
                  _buildCreatorReputation(order),
                  const SizedBox(height: 24),
                  if (order.status == Status.pending)
                    _CountdownWidget(order: order),
                  const SizedBox(height: 36),
                  _buildActionButtons(context, ref, order),
                ],
              ),
            ),
    );
  }

  Widget _buildSellerAmount(WidgetRef ref, NostrEvent order) {
    return Builder(
      builder: (context) {
        final currencyData = ref.watch(currencyCodesProvider).asData?.value;
        final currencyFlag = CurrencyUtils.getFlagFromCurrencyData(
          order.currency!,
          currencyData,
        );
        final amountString = '${order.fiatAmount} $currencyFlag';
        String priceText = '';
        if (order.amount == '0') {
          final premium = order.premium;
          final premiumValue =
              premium != null ? double.tryParse(premium) ?? 0.0 : 0.0;

          if (premiumValue == 0) {
            // No premium - show only market price
            priceText = S.of(context)!.atMarketPrice;
          } else {
            // Has premium/discount - show market price with percentage
            final isPremiumPositive = premiumValue >= 0;
            final premiumDisplay =
                isPremiumPositive ? '(+$premiumValue%)' : '($premiumValue%)';
            priceText = '${S.of(context)!.atMarketPrice} $premiumDisplay';
          }
        }

        final hasFixedSatsAmount = order.amount != '0';

        return CustomCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hasFixedSatsAmount
                    ? (widget.orderType == OrderType.sell
                        ? "${S.of(context)!.someoneIsSellingTitle.replaceAll(' Sats', '')} ${order.amount} Sats"
                        : "${S.of(context)!.someoneIsBuyingTitle.replaceAll(' Sats', '')} ${order.amount} Sats")
                    : (widget.orderType == OrderType.sell
                        ? S.of(context)!.someoneIsSellingTitle
                        : S.of(context)!.someoneIsBuyingTitle),
                style: TextStyle(
                  color: AppTheme.colors(context).textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Flexible(
                    child: RichText(
                      text: TextSpan(
                        text: S.of(context)!.forAmountWithCurrency(
                              amountString,
                              order.currency ?? '',
                            ),
                        style: TextStyle(
                          color: AppTheme.colors(context).textSecondary,
                          fontSize: 16,
                        ),
                        children: [
                          if (priceText.isNotEmpty)
                            TextSpan(
                              text: ' $priceText',
                              style: TextStyle(
                                color: AppTheme.colors(context).textSubtle,
                                fontSize: 15,
                              ),
                            ),
                        ],
                      ),
                      softWrap: true,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildOrderId(BuildContext context) {
    return OrderIdCard(orderId: widget.orderId);
  }

  Widget _buildPaymentMethod(BuildContext context, NostrEvent order) {
    final methods = order.paymentMethods.isNotEmpty
        ? order.paymentMethods.join(', ')
        : S.of(context)!.noPaymentMethod;

    return PaymentMethodCard(paymentMethod: methods);
  }

  Widget _buildCreatedOn(NostrEvent order) {
    return Builder(
      builder: (context) {
        return CreatedDateCard(
          createdDate: formatDateTime(order.createdAt!, context),
        );
      },
    );
  }

  Widget _buildCreatorReputation(NostrEvent order) {
    final ratingInfo = order.rating;

    final rating = ratingInfo?.totalRating ?? 0.0;
    final reviews = ratingInfo?.totalReviews ?? 0;
    final days = ratingInfo?.daysOnMostro ?? 0;

    return CreatorReputationCard(rating: rating, reviews: reviews, days: days);
  }

  Widget _buildActionButtons(
    BuildContext context,
    WidgetRef ref,
    NostrEvent order,
  ) {
    final orderDetailsNotifier = ref.read(
      orderNotifierProvider(widget.orderId).notifier,
    );

    final buttonText = widget.orderType == OrderType.buy
        ? S.of(context)!.sell
        : S.of(context)!.buy;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: () => context.pop(),
            style: AppTheme.theme.outlinedButtonTheme.style,
            child: Text(S.of(context)!.close),
          ).withAutomationId(AutomationIds.orderTakeClose),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: ElevatedButton(
            onPressed: _isSubmitting
                ? null
                : () async {
                    setState(() {
                      _isSubmitting = true;
                    });
                    // Check if this is a range order
                    if (order.fiatAmount.maximum != null &&
                        order.fiatAmount.minimum != order.fiatAmount.maximum) {
                      // Show dialog to get the amount
                      String? errorText;
                      final enteredAmount = await showDialog<int>(
                        context: context,
                        builder: (context) {
                          return StatefulBuilder(
                            builder: (context, setState) {
                              return AlertDialog(
                                backgroundColor: AppTheme.colors(context).cardBackground,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(
                                    color: AppTheme.colors(context).textPrimary.withValues(alpha: 0.1),
                                  ),
                                ),
                                title: Text(
                                  S.of(context)!.enterAmount,
                                  style: TextStyle(
                                    color: AppTheme.colors(context).textPrimary,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                content: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppTheme.colors(context).inputBackground,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: 0.1,
                                      ),
                                    ),
                                  ),
                                  child: TextField(
                                    controller: widget._fiatAmountController,
                                    keyboardType: TextInputType.number,
                                    style: TextStyle(
                                      color: AppTheme.colors(context).textPrimary,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: S
                                          .of(context)!
                                          .enterAmountBetween(
                                            order.fiatAmount.minimum.toString(),
                                            order.fiatAmount.maximum.toString(),
                                            order.currency ?? '',
                                          ),
                                      hintStyle: TextStyle(
                                        color: AppTheme.colors(context).textSecondary,
                                      ),
                                      errorText: errorText,
                                      errorStyle: TextStyle(
                                        color: AppTheme.colors(context).danger,
                                      ),
                                      border: InputBorder.none,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                    ),
                                  ).withAutomationId(
                                      AutomationIds.orderTakeAmount),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => context.pop(),
                                    child: Text(
                                      S.of(context)!.cancel,
                                      style: TextStyle(
                                        color: AppTheme.colors(context).textSecondary,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  ElevatedButton(
                                    key: const Key('submitAmountButton'),
                                    onPressed: () {
                                      final inputAmount = int.tryParse(
                                        widget._fiatAmountController.text
                                            .trim(),
                                      );
                                      if (inputAmount == null) {
                                        setState(() {
                                          errorText = S
                                              .of(context)!
                                              .pleaseEnterValidNumber;
                                        });
                                      } else if (inputAmount <
                                              order.fiatAmount.minimum ||
                                          (order.fiatAmount.maximum != null &&
                                              inputAmount >
                                                  order.fiatAmount.maximum!)) {
                                        setState(() {
                                          errorText = S
                                              .of(context)!
                                              .amountMustBeBetween(
                                                order.fiatAmount.minimum
                                                    .toString(),
                                                order.fiatAmount.maximum
                                                    .toString(),
                                              );
                                        });
                                      } else {
                                        context.pop(inputAmount);
                                      }
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.colors(context).accent,
                                      foregroundColor: AppTheme.colors(context).onAccent,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 12,
                                      ),
                                    ),
                                    child: Text(
                                      S.of(context)!.submit,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ).withAutomationId(
                                      AutomationIds.orderTakeAmountConfirm),
                                ],
                              );
                            },
                          );
                        },
                      );

                      if (enteredAmount != null) {
                        // Captured before the await: a ScaffoldMessengerState
                        // sits above the Navigator and cannot reach an overlay
                        // once the frame has moved on.
                        final messenger = ScaffoldMessenger.of(context);
                        final overlay =
                            Overlay.maybeOf(context, rootOverlay: true);
                        final mediaQuery = MediaQuery.of(context);
                        try {
                          if (widget.orderType == OrderType.buy) {
                            await orderDetailsNotifier.takeBuyOrder(
                              order.orderId!,
                              enteredAmount,
                            );
                          } else {
                            final lndAddress =
                                widget._lndAddressController.text.trim();
                            await orderDetailsNotifier.takeSellOrder(
                              order.orderId!,
                              enteredAmount,
                              lndAddress.isEmpty ? null : lndAddress,
                            );
                          }
                        } catch (e, stackTrace) {
                          logger.e(
                            'Failed to take order',
                            error: e,
                            stackTrace: stackTrace,
                          );
                          if (!mounted) return;
                          setState(() {
                            _isSubmitting = false;
                          });
                          _showTakeFailure(
                            e,
                            messenger: messenger,
                            overlay: overlay,
                            screenHeight: mediaQuery.size.height,
                            statusBarHeight: mediaQuery.padding.top,
                          );
                        }
                      } else {
                        // Dialog was dismissed without entering amount, reset loading state
                        if (!mounted) return;
                        setState(() {
                          _isSubmitting = false;
                        });
                      }
                    } else {
                      // Not a range order – use the existing logic.
                      final fiatAmount = int.tryParse(
                        widget._fiatAmountController.text.trim(),
                      );
                      // Captured before the await; see the range branch above.
                      final messenger = ScaffoldMessenger.of(context);
                      final overlay =
                          Overlay.maybeOf(context, rootOverlay: true);
                      final mediaQuery = MediaQuery.of(context);
                      try {
                        if (widget.orderType == OrderType.buy) {
                          await orderDetailsNotifier.takeBuyOrder(
                            order.orderId!,
                            fiatAmount,
                          );
                        } else {
                          final lndAddress =
                              widget._lndAddressController.text.trim();
                          await orderDetailsNotifier.takeSellOrder(
                            order.orderId!,
                            fiatAmount,
                            lndAddress.isEmpty ? null : lndAddress,
                          );
                        }
                      } catch (e, stackTrace) {
                        logger.e(
                          'Failed to take order',
                          error: e,
                          stackTrace: stackTrace,
                        );
                        if (!mounted) return;
                        setState(() {
                          _isSubmitting = false;
                        });
                        _showTakeFailure(
                          e,
                          messenger: messenger,
                          overlay: overlay,
                          screenHeight: mediaQuery.size.height,
                          statusBarHeight: mediaQuery.padding.top,
                        );
                      }
                    }
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.colors(context).accent,
            ),
            child: _isSubmitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : Text(buttonText),
          ).withAutomationId(AutomationIds.orderTakeConfirm),
        ),
      ],
    );
  }

  String formatDateTime(DateTime dt, [BuildContext? context]) {
    if (context != null) {
      // Use internationalized date format
      final dateFormatter = DateFormat.yMMMd(
        Localizations.localeOf(context).languageCode,
      );
      final timeFormatter = DateFormat.Hm(
        Localizations.localeOf(context).languageCode,
      );
      final formattedDate = dateFormatter.format(dt);
      final formattedTime = timeFormatter.format(dt);

      // Use the internationalized string for "Created on: date"
      return S.of(context)!.createdOnDate('$formattedDate $formattedTime');
    } else {
      // Fallback if context is not available
      final dateFormatter = DateFormat('EEE, MMM dd yyyy');
      final timeFormatter = DateFormat('HH:mm');
      final formattedDate = dateFormatter.format(dt);
      final formattedTime = timeFormatter.format(dt);

      return '$formattedDate at $formattedTime';
    }
  }
}

/// Widget that displays a real-time countdown timer for pending orders
class _CountdownWidget extends ConsumerWidget {
  final NostrEvent order;

  const _CountdownWidget({required this.order});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The provider is only a 1 s rebuild ticker; its DateTime is never read
    // (_buildCountDownTime calls DateTime.now() itself). Rendering is not
    // gated on the AsyncValue: now that the provider is autoDispose its first
    // frame after every screen entry is `loading`, and gating would flash a
    // spinner over the countdown on each visit instead of only the first.
    ref.watch(countdownTimeProvider);

    return _buildCountDownTime(context, ref, order);
  }

  Widget _buildCountDownTime(
    BuildContext context,
    WidgetRef ref,
    NostrEvent order,
  ) {
    // Use exact timestamps from expires_at
    if (order.expiresAt == null) {
      // No valid expiration timestamp available
      return const SizedBox.shrink();
    }

    final expiresAtSeconds = int.tryParse(order.expiresAt.toString());
    if (expiresAtSeconds == null || expiresAtSeconds <= 0) {
      return const SizedBox.shrink();
    }
    final expiration = DateTime.fromMillisecondsSinceEpoch(
      expiresAtSeconds * 1000,
    );
    final createdAt = order.createdAt;
    if (createdAt == null) {
      return const SizedBox.shrink();
    }

    return DynamicCountdownWidget(expiration: expiration, createdAt: createdAt);
  }
}
