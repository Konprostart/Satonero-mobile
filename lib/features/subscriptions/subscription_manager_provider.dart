import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/features/subscriptions/subscription_manager.dart';

final subscriptionManagerProvider =
    Provider<SubscriptionManager>(
  (ref) {
    final manager = SubscriptionManager(ref);
    manager.cashuSignaturesSubscriptionEnabled = true;
    return manager;
  },
);
