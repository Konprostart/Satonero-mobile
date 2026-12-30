import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/core/app_theme.dart';
import 'package:satonero_mobile/core/automation/automation_id.dart';
import 'package:satonero_mobile/core/automation/automation_ids.dart';
import 'package:satonero_mobile/data/models/enums/order_type.dart';
import 'package:satonero_mobile/data/models/order.dart';
import 'package:satonero_mobile/features/order/providers/order_notifier_provider.dart';
import 'package:satonero_mobile/features/order/widgets/action_buttons.dart';
import 'package:satonero_mobile/features/order/widgets/amount_section.dart';
import 'package:satonero_mobile/features/order/widgets/currency_section.dart';
import 'package:satonero_mobile/features/order/widgets/lightning_address_section.dart';
import 'package:satonero_mobile/features/order/widgets/order_type_header.dart';
import 'package:satonero_mobile/features/order/widgets/payment_methods_section.dart';
import 'package:satonero_mobile/features/order/widgets/premium_section.dart';
import 'package:satonero_mobile/features/order/widgets/price_type_section.dart';
import 'package:satonero_mobile/features/order/widgets/form_section.dart';
import 'package:satonero_mobile/features/marketplace/services/marketplace_escrow_prefill.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/providers/order_repository_provider.dart';
// Provides the MostroInstanceExtensions on NostrEvent (minOrderAmount /
// maxOrderAmount) the sats-range validation reads.
import 'package:satonero_mobile/features/mostro/mostro_instance.dart';
import 'package:satonero_mobile/features/cashu/cashu_mint_selector.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/services/logger_service.dart';
import 'package:satonero_mobile/services/nostr_service.dart';
import 'package:uuid/uuid.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/shared/utils/order_amount_limits.dart';
import 'package:satonero_mobile/shared/utils/snack_bar_helper.dart';

class AddOrderScreen extends ConsumerStatefulWidget {
  const AddOrderScreen({super.key});

  @override
  ConsumerState<AddOrderScreen> createState() => _AddOrderScreenState();
}

class _AddOrderScreenState extends ConsumerState<AddOrderScreen> {
  final _formKey = GlobalKey<FormState>();
  final _lightningAddressController = TextEditingController();
  final _scrollController = ScrollController();
  final _customPaymentMethodController = TextEditingController();
  final _satsAmountController = TextEditingController();

  bool _marketRate = true;
  double _premiumValue = 0.0;
  OrderType _orderType = OrderType.sell;
  int? _currentRequestId;

  int? _minFiatAmount;
  int? _maxFiatAmount;
  String? _validationError;
  bool _isRangeMode = false;
  String? _fixedPriceRangeError;
  Timer? _fixedPriceRangeErrorTimer;

  /// The node's kind-38385 info event carries the order limits the amount
  /// validation depends on. It arrives asynchronously, often after the user
  /// has already typed an amount: without this subscription the form kept
  /// the "node information is not available yet" error until some later
  /// user action re-ran the validation.
  StreamSubscription<NostrEvent>? _mostroInstanceSubscription;

  List<String> _selectedPaymentMethods = [];

  /// Optional prefill coming from a Marketplace listing ("With Escrow"): the
  /// whole fiat amount shown in the amount field and the fixed sats amount.
  /// Null for an ordinary AddOrder (behaviour unchanged).
  int? _prefillFiatAmount;

  /// Listing id of the Marketplace listing this escrow order was opened from.
  /// Null for an ordinary Add-Order. Handed to the notifier so the created
  /// order is linked to the listing; never sent to the protocol.
  String? _marketplaceListingId;

  /// Custom payment methods committed via the "Add" button (unlimited).
  List<String> _customPaymentMethods = [];

  /// The Cashu mint the maker chose for this order's escrow (Cashu nodes only).
  String? _cashuMintUrl;

  @override
  void initState() {
    super.initState();
    _customPaymentMethodController.addListener(_onCustomPaymentMethodChanged);

    // Re-run the amount validation when the node's info event arrives (or a
    // newer one replaces it): the limits it carries decide whether the
    // user's amount is valid. The user may have typed it before the node
    // answered, so the first validation can have failed with
    // `mostroInstanceNotAvailable`.
    _mostroInstanceSubscription = ref
        .read(orderRepositoryProvider)
        .mostroInstanceStream
        .listen(_onMostroInstanceChanged, onError: (Object e) {
      // A broken stream must never break the form; the next amount edit
      // still re-validates against whatever the repository has cached.
      logger.w('mostro instance listener error: $e');
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final GoRouterState state = GoRouterState.of(context);
      final extras = state.extra;

      if (extras != null && extras is Map<String, dynamic>) {
        final orderTypeStr = extras['orderType'] as String?;
        if (orderTypeStr == 'buy') {
          setState(() {
            _orderType = OrderType.buy;
          });
        }
      }

      // Reset selectedFiatCodeProvider to default from settings for each new order
      final settings = ref.read(settingsProvider);
      ref.read(selectedFiatCodeProvider.notifier).state =
          settings.defaultFiatCode;

      // Pre-populate lightning address from settings if available
      if (settings.defaultLightningAddress != null &&
          settings.defaultLightningAddress!.isNotEmpty) {
        _lightningAddressController.text = settings.defaultLightningAddress!;
      }

      // Marketplace "With Escrow" prefill (validated by the caller). Only the
      // strict shape is accepted; anything else leaves the ordinary AddOrder
      // form untouched. The user still confirms the order manually.
      final mpPrefill = parseMarketplaceAddOrderPrefill(extras);
      if (mpPrefill != null) {
        setState(() {
          _orderType = OrderType.buy;
          _marketRate = false;
          _satsAmountController.text = '${mpPrefill.priceSats}';
          _prefillFiatAmount = mpPrefill.fiatAmount;
          _marketplaceListingId = mpPrefill.listingId;
        });
        ref.read(selectedFiatCodeProvider.notifier).state = mpPrefill.fiatCode;
      } else if (extras is Map && extras['marketplaceListing'] != null) {
        logger.w('AddOrder: ignoring malformed marketplace prefill');
      }
    });
  }

  @override
  void dispose() {
    _mostroInstanceSubscription?.cancel();
    _fixedPriceRangeErrorTimer?.cancel();
    _scrollController.dispose();
    _lightningAddressController.dispose();
    _customPaymentMethodController
        .removeListener(_onCustomPaymentMethodChanged);
    _customPaymentMethodController.dispose();
    _satsAmountController.dispose();
    super.dispose();
  }

  void _onCustomPaymentMethodChanged() {
    setState(() {});
  }

  /// The node's limits changed (or arrived for the first time): recompute
  /// the amount validation so the "node information is not available" error
  /// disappears and Submit enables without the user touching the form again.
  void _onMostroInstanceChanged(NostrEvent _) {
    if (!mounted) return;
    // Only re-validate once the user has entered something to validate; an
    // untouched form must not suddenly show a limits error.
    final hasAmount = (_minFiatAmount != null && _minFiatAmount! > 0) ||
        (_maxFiatAmount != null && _maxFiatAmount! > 0) ||
        _satsAmountController.text.trim().isNotEmpty;
    if (!hasAmount && _validationError == null) return;
    setState(() {
      _validationError = _validateAllAmounts();
    });
  }

  /// Strips characters that would corrupt the comma-separated
  /// `payment_method` field sent to the daemon.
  String _sanitizePaymentMethod(String raw) {
    final problematicChars = RegExp(r'[,"\\\[\]{}]');
    return raw
        .replaceAll(problematicChars, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  void _onAddCustomPaymentMethod() {
    final sanitized =
        _sanitizePaymentMethod(_customPaymentMethodController.text);
    if (sanitized.isEmpty) return;
    setState(() {
      if (!_customPaymentMethods.contains(sanitized)) {
        _customPaymentMethods = [..._customPaymentMethods, sanitized];
      }
    });
    _customPaymentMethodController.clear();
  }

  void _onRemoveCustomPaymentMethod(String method) {
    setState(() {
      _customPaymentMethods =
          _customPaymentMethods.where((m) => m != method).toList();
    });
  }

  void _onAmountChanged(int? minAmount, int? maxAmount) {
    setState(() {
      _minFiatAmount = minAmount;
      _maxFiatAmount = maxAmount;

      // Use comprehensive validation to check all error conditions
      _validationError = _validateAllAmounts();
    });
  }

  void _showFixedPriceRangeError() {
    _fixedPriceRangeErrorTimer?.cancel();
    setState(() {
      _fixedPriceRangeError = S.of(context)!.fixedPriceDisabledForRange;
    });
    _fixedPriceRangeErrorTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) {
        setState(() {
          _fixedPriceRangeError = null;
        });
      }
    });
  }

  void _onRangeModeChanged(bool isRange) {
    final wasFixedPrice = !_marketRate;
    setState(() {
      _isRangeMode = isRange;
      if (isRange && wasFixedPrice) {
        _marketRate = true;
        _satsAmountController.clear();
      }
      if (!isRange) {
        _fixedPriceRangeError = null;
      }
      _validationError = _validateAllAmounts();
    });
    if (isRange && wasFixedPrice) {
      _showFixedPriceRangeError();
    }
  }

  /// Converts fiat amount to sats using exchange rate
  /// Formula: fiatAmount / exchangeRate * 100000000 (sats per BTC)
  int _calculateSatsFromFiat(double fiatAmount, double exchangeRate) {
    if (exchangeRate <= 0) return 0;
    return (fiatAmount / exchangeRate * 100000000).round();
  }

  /// Validates if sats amount is within mostro instance allowed range
  /// Returns error message if validation fails or data is missing
  String? _validateSatsRange(double fiatAmount) {
    // Ensure fiat code is selected
    final selectedFiatCode = ref.read(selectedFiatCodeProvider);
    if (selectedFiatCode == null || selectedFiatCode.isEmpty) {
      return S.of(context)!.pleaseSelectCurrency;
    }

    // Get exchange rate - return error if not available
    final exchangeRateAsync = ref.read(exchangeRateProvider(selectedFiatCode));
    final exchangeRate = exchangeRateAsync.asData?.value;
    if (exchangeRate == null) {
      // Check if it's loading or error
      if (exchangeRateAsync.isLoading) {
        return S.of(context)!.exchangeRateNotAvailable;
      } else if (exchangeRateAsync.hasError) {
        return S.of(context)!.exchangeRateNotAvailable;
      }
      // Fallback for any other case where rate is null
      return S.of(context)!.exchangeRateNotAvailable;
    }

    // Get mostro instance limits - return error if not available
    final mostroInstance = ref.read(orderRepositoryProvider).mostroInstance;
    if (mostroInstance == null) {
      return S.of(context)!.mostroInstanceNotAvailable;
    }

    // Calculate sats equivalent
    final satsAmount = _calculateSatsFromFiat(fiatAmount, exchangeRate);
    final minAllowed = mostroInstance.minOrderAmount;
    final maxAllowed = mostroInstance.maxOrderAmount;

    if (satsAmount >= minAllowed && satsAmount <= maxAllowed) {
      return null; // Validation passed
    }

    // Express the limits in the fiat currency the user typed in, since the
    // sats bounds mean nothing to most users. Fall back to sats when the range
    // collapses below 1 fiat unit (no whole number would be enterable).
    final fiatLimits = fiatAmountLimits(
      minSats: minAllowed,
      maxSats: maxAllowed,
      exchangeRate: exchangeRate,
    );

    if (satsAmount < minAllowed) {
      return fiatLimits.isDisplayable
          ? S.of(context)!.fiatAmountTooLowRange(
                fiatLimits.minFiat.toString(),
                fiatLimits.maxFiat.toString(),
                selectedFiatCode,
                minAllowed.toString(),
                maxAllowed.toString(),
              )
          : S.of(context)!.fiatAmountTooLow(
                minAllowed.toString(),
                maxAllowed.toString(),
              );
    } else {
      return fiatLimits.isDisplayable
          ? S.of(context)!.fiatAmountTooHighRange(
                fiatLimits.minFiat.toString(),
                fiatLimits.maxFiat.toString(),
                selectedFiatCode,
                minAllowed.toString(),
                maxAllowed.toString(),
              )
          : S.of(context)!.fiatAmountTooHigh(
                minAllowed.toString(),
                maxAllowed.toString(),
              );
    }
  }

  /// Comprehensive validation for all fiat amount inputs
  /// Returns error message if validation fails, null if all validations pass
  String? _validateAllAmounts() {
    // Check min/max relationship for range orders
    if (_minFiatAmount != null && _maxFiatAmount != null) {
      if (_maxFiatAmount! <= _minFiatAmount!) {
        return S.of(context)!.maxMustBeGreaterThanMin;
      }
    }

    // Check sats range validation for min amount
    if (_minFiatAmount != null) {
      final minError = _validateSatsRange(_minFiatAmount!.toDouble());
      if (minError != null) return minError;
    }

    // Check sats range validation for max amount
    if (_maxFiatAmount != null) {
      final maxError = _validateSatsRange(_maxFiatAmount!.toDouble());
      if (maxError != null) return maxError;
    }

    return null; // All validations passed
  }

  @override
  Widget build(BuildContext context) {
    // Proactively fetch exchange rate when currency is selected
    // This triggers the fetch before user enters amounts, preventing "exchangeRateNotAvailable" error
    final selectedFiatCode = ref.watch(selectedFiatCodeProvider);
    if (selectedFiatCode != null && selectedFiatCode.isNotEmpty) {
      ref.watch(exchangeRateProvider(selectedFiatCode));
    }

    // Listen for fiat code changes and reset payment methods when currency changes
    // This prevents stale payment methods from previous currency selection
    ref.listen<String?>(selectedFiatCodeProvider, (previous, next) {
      // Only reset if there was a previous value and it changed
      // Skip on initial load (previous == null)
      if (previous != null && previous != next && context.mounted) {
        setState(() {
          _selectedPaymentMethods = [];
          _customPaymentMethodController.clear();
        });
      }
    });

    return Scaffold(
      backgroundColor: AppTheme.colors(context).scaffoldBackground,
      appBar: AppBar(
        backgroundColor: AppTheme.colors(context).scaffoldBackground,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: AppTheme.colors(context).textPrimary),
          onPressed: () => context.pop(),
        ),
        title: Text(
          S.of(context)!.creatingNewOrder,
          style: TextStyle(
            color: AppTheme.colors(context).textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: true,
      ),
      body: Stack(
        children: [
          Column(
            children: [
              OrderTypeHeader(orderType: _orderType),
              Expanded(
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: EdgeInsets.fromLTRB(
                    16,
                    16,
                    16,
                    16 + MediaQuery.of(context).viewPadding.bottom,
                  ),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CurrencySection(
                          orderType: _orderType,
                          onCurrencySelected: () {
                            setState(() {
                              // Re-validate after currency change since rates/limits differ
                              _validationError = _validateAllAmounts();
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        AmountSection(
                          orderType: _orderType,
                          onAmountChanged: _onAmountChanged,
                          validateSatsRange: _validateSatsRange,
                          validationError: _validationError,
                          onRangeModeChanged: _onRangeModeChanged,
                          fiatCode: selectedFiatCode,
                          initialAmount: _prefillFiatAmount?.toString(),
                        ),
                        const SizedBox(height: 16),
                        PaymentMethodsSection(
                          selectedMethods: _selectedPaymentMethods,
                          customMethods: _customPaymentMethods,
                          customController: _customPaymentMethodController,
                          onMethodsChanged: (methods) {
                            setState(() {
                              _selectedPaymentMethods = methods;
                            });
                          },
                          onAddCustomMethod: _onAddCustomPaymentMethod,
                          onRemoveCustomMethod: _onRemoveCustomPaymentMethod,
                        ),
                        const SizedBox(height: 16),
                        // Cashu escrow: only rendered when the connected node
                        // runs Cashu. The maker names the mint that will hold
                        // the escrow before the order is published.
                        CashuMintSelector(
                          selectedMintUrl: _cashuMintUrl,
                          onChanged: (mint) {
                            setState(() {
                              _cashuMintUrl = mint;
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        PriceTypeSection(
                          isMarketRate: _marketRate,
                          errorMessage: _fixedPriceRangeError,
                          fixedEnabled: !_isRangeMode,
                          onToggle: (value) {
                            if (!value && _isRangeMode) {
                              _showFixedPriceRangeError();
                              return;
                            }
                            setState(() {
                              _fixedPriceRangeError = null;
                              _marketRate = value;
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        // Conditionally show Premium section for market rate
                        if (_marketRate) ...[
                          PremiumSection(
                            value: _premiumValue,
                            onChanged: (value) {
                              setState(() {
                                _premiumValue = value;
                              });
                            },
                          ),
                        ] else ...[
                          // Show sats amount input field for fixed price
                          FormSection(
                            title: _orderType == OrderType.buy
                                ? S.of(context)!.enterSatsAmountBuy
                                : S.of(context)!.enterSatsAmountSell,
                            icon: Icon(Icons.bolt,
                                color: AppTheme.colors(context).accent,
                                size: 18),
                            iconBackgroundColor: AppTheme.colors(context)
                                .accent
                                .withValues(alpha: 0.3),
                            child: TextFormField(
                              controller: _satsAmountController,
                              style: TextStyle(
                                  color: AppTheme.colors(context).textPrimary),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                hintText: S.of(context)!.enterSatsAmount,
                                hintStyle: TextStyle(
                                    color:
                                        AppTheme.colors(context).hintText),
                              ),
                              keyboardType: TextInputType.number,
                              validator: (value) {
                                if (!_marketRate &&
                                    (value == null || value.isEmpty)) {
                                  return S.of(context)!.pleaseEnterSatsAmount;
                                }
                                if (!_marketRate &&
                                    !RegExp(r'^[0-9]+$').hasMatch(value!)) {
                                  return S.of(context)!.pleaseEnterNumbersOnly;
                                }
                                return null;
                              },
                              // Restricting input to numbers only
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                            ).withAutomationId(
                                AutomationIds.orderCreateSatsAmount),
                          ),
                        ],
                        const SizedBox(height: 16),
                        if (_orderType == OrderType.buy) ...[
                          LightningAddressSection(
                            controller: _lightningAddressController,
                          ),
                          const SizedBox(height: 16),
                        ],
                        const SizedBox(height: 32),
                        Container(
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(
                                color: AppTheme.colors(context)
                                    .textPrimary
                                    .withValues(alpha: 0.1),
                                width: 1,
                              ),
                            ),
                          ),
                          padding: const EdgeInsets.only(top: 16),
                          child: ActionButtons(
                            key: const Key('addOrderButtons'),
                            onCancel: () => context.pop(),
                            onSubmit: _getSubmitCallback(),
                            currentRequestId: _currentRequestId,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Returns submit callback only when form is valid, null otherwise
  /// This prevents button loading state when validation errors exist
  VoidCallback? _getSubmitCallback() {
    // Don't allow submission if validation errors exist
    if (_validationError != null) {
      return null; // Disables button, prevents loading state
    }

    // Ensure at least a minimum amount is entered
    if (_minFiatAmount == null) {
      return null;
    }

    // Check other basic conditions that would prevent submission
    final selectedFiatCode = ref.read(selectedFiatCodeProvider);
    if (selectedFiatCode == null || selectedFiatCode.isEmpty) {
      return null;
    }

    if (_selectedPaymentMethods.isEmpty &&
        _customPaymentMethods.isEmpty &&
        _customPaymentMethodController.text.trim().isEmpty) {
      return null;
    }

    return _submitOrder; // Form is valid - allow submission
  }

  Future<void> _submitOrder() async {
    // Force-commit any pending text field changes (e.g. premium debounce timer)
    primaryFocus?.unfocus();
    if (_formKey.currentState?.validate() ?? false) {
      final selectedFiatCode = ref.read(selectedFiatCodeProvider);

      if (selectedFiatCode == null || selectedFiatCode.isEmpty) {
        SnackBarHelper.showTopSnackBar(
          context,
          S.of(context)!.pleaseSelectCurrency,
        );
        return;
      }

      // Now we know selectedFiatCode is non-null and non-empty
      final fiatCode = selectedFiatCode;
      final l10n = S.of(context)!;

      if (_selectedPaymentMethods.isEmpty &&
          _customPaymentMethods.isEmpty &&
          _customPaymentMethodController.text.trim().isEmpty) {
        SnackBarHelper.showTopSnackBar(
          context,
          S.of(context)!.pleaseSelectPaymentMethod,
        );
        return;
      }

      // Enhanced validation: check sats range for both min and max amounts
      // This is a critical final validation before submission
      if (_validationError != null) {
        debugPrint(
            'Submission blocked: Validation error present: $_validationError');
        // Validation error is already displayed inline, just prevent submission
        return;
      }

      // Additional safety check: ensure we have valid data for submission
      final exchangeRateAsync = ref.read(exchangeRateProvider(fiatCode));
      final mostroInstance =
          await ref.read(orderRepositoryProvider).awaitMostroInstance();

      if (!mounted) return;

      if (!exchangeRateAsync.hasValue || mostroInstance == null) {
        debugPrint(
            'Submission blocked: Required data not available - Exchange rate: ${exchangeRateAsync.hasValue}, Mostro instance: ${mostroInstance != null}');
        SnackBarHelper.showTopSnackBar(
          context,
          mostroInstance == null
              ? l10n.mostroInstanceNotAvailable
              : l10n.exchangeRateNotAvailable,
          duration: const Duration(seconds: 3),
        );
        return;
      }

      // Cashu escrow: the maker must name the mint that will hold the escrow.
      // A node with exactly one advertised mint defaults to it; an open node
      // (no advertised mints) or a node with several mints still requires an
      // explicit choice.
      String? cashuMintUrl;
      if (mostroInstance.escrowMode == EscrowMode.cashu) {
        final advertised = mostroInstance.cashuMintUrls;
        cashuMintUrl =
            _cashuMintUrl ?? (advertised.length == 1 ? advertised.first : null);
        if (cashuMintUrl == null || cashuMintUrl.trim().isEmpty) {
          SnackBarHelper.showTopSnackBar(
            context,
            l10n.cashuMintNotSelected,
            duration: const Duration(seconds: 3),
          );
          return;
        }
        cashuMintUrl = cashuMintUrl.trim();
      }

      try {
        final uuid = const Uuid();
        final tempOrderId = uuid.v4();
        final notifier = ref.read(
          addOrderNotifierProvider(tempOrderId).notifier,
        );

        // Marketplace escrow purchase: hand the listing id to the notifier so
        // the order is linked to the listing once the node confirms it. No
        // protocol field is added — the link stays in app preferences.
        notifier.marketplaceListingId = _marketplaceListingId;

        final requestId = notifier.requestId;

        setState(() {
          _currentRequestId = requestId;
        });

        final fiatAmount = _maxFiatAmount != null ? 0 : _minFiatAmount;
        final minAmount = _maxFiatAmount != null ? _minFiatAmount : null;
        final maxAmount = _maxFiatAmount;

        final satsAmount = int.tryParse(_satsAmountController.text) ?? 0;

        List<String> paymentMethods =
            List<String>.from(_selectedPaymentMethods);
        // Include custom methods committed via the "Add" button.
        paymentMethods.addAll(_customPaymentMethods);
        // Flush any text still sitting in the field (user typed but did not
        // press "Add") so nothing is silently dropped.
        final pendingCustom =
            _sanitizePaymentMethod(_customPaymentMethodController.text);
        if (pendingCustom.isNotEmpty && !paymentMethods.contains(pendingCustom)) {
          paymentMethods.add(pendingCustom);
        }

        final buyerInvoice = _orderType == OrderType.buy &&
                _lightningAddressController.text.isNotEmpty
            ? _lightningAddressController.text
            : null;

        final order = Order(
          kind: _orderType,
          fiatCode: fiatCode,
          fiatAmount: fiatAmount!,
          minAmount: minAmount,
          maxAmount: maxAmount,
          paymentMethod: paymentMethods.join(','),
          amount: _marketRate ? 0 : satsAmount,
          premium: _marketRate ? _premiumValue.toInt() : 0,
          buyerInvoice: buyerInvoice,
          cashuMintUrl: cashuMintUrl,
        );

        // Await the publish so a failure reaches the catch below and is shown
        // to the user instead of becoming an unhandled async exception.
        await notifier.submitOrder(order);
      } catch (e) {
        logger.w('Publishing the order failed', error: e);
        if (mounted) {
          // The two failure kinds need different wording: a definite failure
          // means nothing was sent, while a publish timeout leaves the delivery
          // outcome unknown — the order may already exist, so the user must
          // not be told to simply try again.
          final deliveryUnknown = e is PublishOutcomeUnknownException;
          showDialog(
            context: context,
            builder: (context) => AlertDialog(
              backgroundColor: AppTheme.colors(context).cardBackground,
              title: Text(
                  deliveryUnknown
                      ? l10n.orderPublishOutcomeUnknownTitle
                      : l10n.error,
                  style: TextStyle(color: AppTheme.colors(context).textPrimary)),
              content: Text(
                  deliveryUnknown
                      ? l10n.orderPublishOutcomeUnknown
                      : l10n.orderPublishFailed,
                  style: TextStyle(color: AppTheme.colors(context).textSecondary)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(S.of(context)!.ok,
                      style: TextStyle(color: AppTheme.colors(context).accentText)),
                ),
              ],
            ),
          );
        }
      }
    }
  }
}
