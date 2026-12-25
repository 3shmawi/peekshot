import 'dart:io';

typedef HostAddress = ({String interfaceName, String ip});

/// The addresses other phones can reach this one at, best first. A phone can
/// have several (WiFi and its own hotspot), so the invite carries a few and
/// guests try them all.
Future<List<String>> findHostAddresses() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return rankHostAddresses([
    for (final i in interfaces)
      for (final a in i.addresses) (interfaceName: i.name, ip: a.address),
  ]);
}

/// Drops mobile data, VPN and public addresses. A running hotspot comes
/// first: the other phones are most likely on it.
List<String> rankHostAddresses(List<HostAddress> addresses) {
  final usable = [
    for (final a in addresses)
      if (isPrivateIPv4(a.ip) && !_neverLocal.hasMatch(a.interfaceName)) a,
  ];
  int rank(HostAddress a) => _hotspot.hasMatch(a.interfaceName)
      ? 0
      : a.ip == '172.20.10.1'
      ? 0
      : _wifi.hasMatch(a.interfaceName)
      ? 1
      : 2;
  final order = {for (final (i, a) in usable.indexed) a: i};
  usable.sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    return byRank != 0 ? byRank : order[a]!.compareTo(order[b]!);
  });
  return {for (final a in usable) a.ip}.toList();
}

/// Mobile data, VPN, USB debugging and phone-to-phone interfaces.
final _neverLocal = RegExp(
  '^(lo|rmnet|ccmni|pdp_ip|utun|tun|tap|ppp|ipsec|wg|dummy|awdl|llw|p2p)',
);

/// iOS: bridge100. Android: ap0, swlan0, softap0, wlan1 …
final _hotspot = RegExp(r'^(bridge|ap\d|ap_|swlan|softap|wlan[1-9])');
final _wifi = RegExp(r'^(en\d|wlan0|wifi)');

/// 10/8, 172.16/12, 192.168/16 and link-local.
bool isPrivateIPv4(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  final n = <int>[];
  for (final part in parts) {
    if (!RegExp(r'^(0|[1-9]\d{0,2})$').hasMatch(part)) return false;
    final value = int.parse(part);
    if (value > 255) return false;
    n.add(value);
  }
  return n[0] == 10 ||
      (n[0] == 172 && n[1] >= 16 && n[1] <= 31) ||
      (n[0] == 192 && n[1] == 168) ||
      (n[0] == 169 && n[1] == 254);
}
