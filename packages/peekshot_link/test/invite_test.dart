import 'dart:math';

import 'package:peekshot_link/peekshot_link.dart';
import 'package:test/test.dart';

void main() {
  RoomInvite create() => RoomInvite.create(
    addresses: const ['192.168.1.5', '172.20.10.1'],
    port: 40123,
    random: Random(1),
  );

  test('the QR text round-trips and stays short enough to scan easily', () {
    final text = create().encode();
    final back = RoomInvite.parse(text);
    expect(back.encode(), text);
    expect(back.addresses, ['192.168.1.5', '172.20.10.1']);
    expect(text.length, lessThan(100));
  });

  test('never prints the secret', () {
    final invite = create();
    expect('$invite', isNot(contains(invite.secret)));
  });

  test('refuses other QR codes and addresses outside this network', () {
    final good = create().encode();
    for (final bad in [
      '',
      'https://example.com',
      good.replaceFirst('PEEKSHOT1', 'PEEKSHOT9'),
      good.replaceFirst('192.168.1.5', '8.8.8.8'),
      good.replaceFirst('192.168.1.5', 'evil.example.com'),
      good.replaceFirst('192.168.1.5', '127.0.0.1'),
      good.replaceFirst('192.168.1.5', '192.168.1.5,10.0.0.1,10.0.0.2'),
      good.replaceFirst('40123', '80'),
      good.replaceFirst('40123', '99999'),
      '$good|x',
      good.substring(0, good.length - 1),
      'x' * 5000,
    ]) {
      expect(
        () => RoomInvite.parse(bad),
        throwsA(isA<LinkFormatException>()),
        reason: bad,
      );
    }
  });

  group('host address', () {
    test('iPhone hotspot comes before WiFi; mobile data and VPN never', () {
      expect(
        rankHostAddresses([
          (interfaceName: 'pdp_ip0', ip: '10.9.8.7'),
          (interfaceName: 'utun3', ip: '10.0.0.2'),
          (interfaceName: 'en0', ip: '192.168.1.5'),
          (interfaceName: 'bridge100', ip: '172.20.10.1'),
        ]),
        ['172.20.10.1', '192.168.1.5'],
      );
    });

    test('Android hotspot comes before WiFi', () {
      expect(
        rankHostAddresses([
          (interfaceName: 'rmnet_data0', ip: '10.9.8.7'),
          (interfaceName: 'wlan0', ip: '192.168.1.5'),
          (interfaceName: 'swlan0', ip: '192.168.43.1'),
        ]),
        ['192.168.43.1', '192.168.1.5'],
      );
    });

    test('unknown names are kept, last', () {
      expect(
        rankHostAddresses([
          (interfaceName: 'eth9', ip: '10.1.1.1'),
          (interfaceName: 'wlan0', ip: '192.168.1.5'),
        ]),
        ['192.168.1.5', '10.1.1.1'],
      );
    });

    test('only private addresses', () {
      for (final ip in [
        '10.0.0.1',
        '172.16.0.1',
        '172.31.9.9',
        '169.254.1.1',
      ]) {
        expect(isPrivateIPv4(ip), isTrue, reason: ip);
      }
      for (final ip in [
        '172.32.0.1',
        '100.64.0.1',
        '1.2.3',
        '010.0.0.1',
        '10.0.0.256',
        'fe80::1',
      ]) {
        expect(isPrivateIPv4(ip), isFalse, reason: ip);
      }
    });
  });
}
