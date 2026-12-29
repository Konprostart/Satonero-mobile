import 'package:equatable/equatable.dart';

/// One direct message exchanged between a buyer and a seller about a listing.
///
/// Transport: NIP-44 encrypted kind-14 event, tagged `t=satonero-marketplace-chat`
/// and `listing=<listingId>`, with `p` pointing at the recipient. This is the
/// Marketplace-only conversation channel; the trade chat stays untouched.
class MarketplaceMessage extends Equatable {
  final String id;
  final String listingId;
  final String fromPubkey;
  final String toPubkey;
  final String text;
  final DateTime createdAt;

  const MarketplaceMessage({
    required this.id,
    required this.listingId,
    required this.fromPubkey,
    required this.toPubkey,
    required this.text,
    required this.createdAt,
  });

  bool isMine(String myPubkey) =>
      fromPubkey.toLowerCase() == myPubkey.toLowerCase();

  /// The other participant of this message, seen from [myPubkey].
  String peerFor(String myPubkey) =>
      isMine(myPubkey) ? toPubkey : fromPubkey;

  @override
  List<Object?> get props => [id];
}

/// A Marketplace conversation row (buyer <-> seller about a listing).
class MarketplaceConversation extends Equatable {
  /// Stable id: the two pubkeys, sorted and joined with ':'.
  final String id;
  final String peerPubkey;
  final String? listingId;
  final MarketplaceMessage? lastMessage;
  final int unread;

  const MarketplaceConversation({
    required this.id,
    required this.peerPubkey,
    this.listingId,
    this.lastMessage,
    this.unread = 0,
  });

  DateTime? get updatedAt => lastMessage?.createdAt;

  @override
  List<Object?> get props => [id, listingId, lastMessage?.id, unread];
}
