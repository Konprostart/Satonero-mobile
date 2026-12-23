import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:satonero_mobile/features/settings/settings.dart';
import 'package:satonero_mobile/features/settings/settings_provider.dart';
import 'package:satonero_mobile/services/nostr_service.dart';

final nostrServiceProvider = Provider<NostrService>((ref) {
  final nostrService = NostrService();

  ref.listen<Settings>(settingsProvider, (previous, next) {
    nostrService.updateSettings(next);
  });

  // The handshake retry schedule reschedules itself while a relay stays
  // unreachable, so a disposed service must cancel it rather than leave a timer
  // running after the container (and the widget tree owning it) is gone.
  ref.onDispose(nostrService.stopConnectivitySupervision);

  return nostrService;
});
