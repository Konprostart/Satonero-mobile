import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/data/models/enums/action.dart' as mostro_action;
import 'package:satonero_mobile/features/notifications/services/background_notification_service.dart';
import 'package:satonero_mobile/features/settings/settings.dart';

/// Notification categories: per-category switches are independent from each
/// other and from the master switch.
void main() {
  Settings settingsWith({
    bool master = true,
    bool bitcoin = true,
    bool chat = true,
    bool marketplace = true,
    bool disputes = true,
  }) {
    return Settings(
      relays: const [],
      fullPrivacyMode: false,
      mostroPublicKey: '',
      pushNotificationsEnabled: master,
      notifyBitcoinTradingEnabled: bitcoin,
      notifyTradeChatEnabled: chat,
      notifyMarketplaceEnabled: marketplace,
      notifyDisputesAdminEnabled: disputes,
    );
  }

  setUp(() {
    // Reset the module globals before every test.
    localNotificationsEnabled = true;
    notificationsBitcoinTradingEnabled = true;
    notificationsTradeChatEnabled = true;
    notificationsMarketplaceEnabled = true;
    notificationsDisputesAdminEnabled = true;
  });

  group('Settings — notification category fields', () {
    test('default to on', () {
      final s = Settings(relays: const [], fullPrivacyMode: false, mostroPublicKey: '');
      expect(s.notifyBitcoinTradingEnabled, isTrue);
      expect(s.notifyTradeChatEnabled, isTrue);
      expect(s.notifyMarketplaceEnabled, isTrue);
      expect(s.notifyDisputesAdminEnabled, isTrue);
    });

    test('round-trip through toJson/fromJson', () {
      final s = settingsWith(bitcoin: false, chat: true, marketplace: false, disputes: true);
      final back = Settings.fromJson(s.toJson());
      expect(back.notifyBitcoinTradingEnabled, isFalse);
      expect(back.notifyTradeChatEnabled, isTrue);
      expect(back.notifyMarketplaceEnabled, isFalse);
      expect(back.notifyDisputesAdminEnabled, isTrue);
    });

    test('a payload without the new keys keeps everything on', () {
      final s = Settings.fromJson({
        'relays': <String>[],
        'fullPrivacyMode': false,
        'mostroPublicKey': '',
      });
      expect(s.notifyBitcoinTradingEnabled, isTrue);
      expect(s.notifyTradeChatEnabled, isTrue);
      expect(s.notifyMarketplaceEnabled, isTrue);
      expect(s.notifyDisputesAdminEnabled, isTrue);
    });
  });

  group('applyNotificationSettings', () {
    test('copies the master and the four categories into the isolate', () {
      applyNotificationSettings(
        settingsWith(master: true, bitcoin: false, chat: false, marketplace: true, disputes: false),
      );
      expect(localNotificationsEnabled, isTrue);
      expect(notificationsBitcoinTradingEnabled, isFalse);
      expect(notificationsTradeChatEnabled, isFalse);
      expect(notificationsMarketplaceEnabled, isTrue);
      expect(notificationsDisputesAdminEnabled, isFalse);
    });
  });

  group('isNotificationCategoryEnabled', () {
    test('trade chat off – trade chat event is suppressed, trading still allowed', () {
      notificationsTradeChatEnabled = false;
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.chatMessage),
        isFalse,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.newOrder),
        isTrue,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.cancel),
        isTrue,
      );
    });

    test('bitcoin trading off – trading events suppressed, chat stays on', () {
      notificationsBitcoinTradingEnabled = false;
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.newOrder),
        isFalse,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.cancel),
        isFalse,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.chatMessage),
        isTrue,
      );
    });

    test('disputes/admin off – dispute and admin events suppressed, trading stays on', () {
      notificationsDisputesAdminEnabled = false;
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.sendDm),
        isFalse,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.disputeInitiatedByPeer),
        isFalse,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.adminSettled),
        isFalse,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.newOrder),
        isTrue,
      );
    });

    test('marketplace switch does not affect the trade categories', () {
      notificationsMarketplaceEnabled = false;
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.newOrder),
        isTrue,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.chatMessage),
        isTrue,
      );
      expect(
        isNotificationCategoryEnabled(mostro_action.Action.sendDm),
        isTrue,
      );
    });
  });
}
