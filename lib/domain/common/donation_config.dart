/// Immutable definition of a cryptocurrency donation wallet displayed in
/// `Settings -> Support & Donate`.
class CryptoDonationWallet {
  const CryptoDonationWallet({
    required this.id,
    required this.name,
    required this.symbol,
    required this.network,
    required this.address,
    this.note,
  });

  /// Stable identifier used for widget keys (e.g. `btc`, `eth`, `usdt_trc20`).
  final String id;

  /// Human-readable currency name (e.g. `Bitcoin`).
  final String name;

  /// Ticker symbol (e.g. `BTC`).
  final String symbol;

  /// Network / chain label shown alongside the address (e.g. `Bitcoin Mainnet`).
  final String network;

  /// Public receiving wallet address.
  final String address;

  /// Optional short network warning or address format hint.
  final String? note;

  /// Returns `true` when [address] still holds a template placeholder that the
  /// maintainer has not replaced yet.
  bool get isPlaceholder => address.contains('YOUR_') || address.contains('REPLACE_');
}

/// Central configuration for FolioAgent's voluntary donation & community links.
///
/// Replace the placeholder wallet addresses below with your real public
/// addresses before publishing a release. Keep the same addresses in sync with
/// the Support & Donations table in `README.md`.
///
/// Example of a filled-in entry:
/// ```dart
/// CryptoDonationWallet(
///   id: 'btc',
///   name: 'Bitcoin',
///   symbol: 'BTC',
///   network: 'Bitcoin Mainnet (Native SegWit)',
///   address: 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh',
///   note: 'Send only BTC on the Bitcoin network.',
/// )
/// ```
class DonationConfig {
  DonationConfig._();

  static const String repositoryUrl = 'https://github.com/agapa-co/FolioAgent';
  static const String issuesUrl = 'https://github.com/agapa-co/FolioAgent/issues';
  static const String discussionsUrl = 'https://github.com/agapa-co/FolioAgent/discussions';

  /// Voluntary cryptocurrency donation wallets.
  static const List<CryptoDonationWallet> cryptoWallets = [
    CryptoDonationWallet(
      id: 'bch',
      name: 'Bitcoin Cash',
      symbol: 'BCH',
      network: 'Bitcoin Cash Mainnet',
      address: 'qryuxykmfrm8u2cu7pss73d6qr2gav4czc93xvmxph',
    ),
    CryptoDonationWallet(id: 'trx', name: 'TRON', symbol: 'TRX', network: 'Tron', address: '0x93ec146FCD30F3A72AfE095240a13A408E1feb75'),
    CryptoDonationWallet(
      id: 'usdt_bep20',
      name: 'Tether',
      symbol: 'USDT',
      network: 'BNB Smart Chain (BEP-20)',
      address: '0x93ec146FCD30F3A72AfE095240a13A408E1feb75',
      note: 'Send only USDT on the BEP20 network.',
    ),
    CryptoDonationWallet(
      id: 'xmr',
      name: 'Monero',
      symbol: 'XMR',
      network: 'Monero Mainnet',
      address: '0x93ec146FCD30F3A72AfE095240a13A408E1feb75',
      note: 'Private, censorship-resistant donations.',
    ),
  ];
}
