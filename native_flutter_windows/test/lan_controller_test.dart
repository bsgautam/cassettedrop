import 'package:flutter_test/flutter_test.dart';
import '../lib/transfer.dart';
void main(){
  test('LAN address policy accepts only actual canonical RFC1918 /24 peers',(){
    expect(lanIpv4Octets('192.168.4.12'),[192,168,4,12]);
    expect(lanIpv4Octets('192.168.004.12'),isNull);
    expect(lanIpv4Octets('8.8.8.8'),isNull);
    expect(lanIpv4Octets('fe80::1'),isNull);
    expect(sameLanSubnet('192.168.4.12','192.168.4.14'),true);
    expect(sameLanSubnet('192.168.4.12','192.168.5.14'),false);
    expect(sameLanSubnet('192.168.4.12','192.168.4.12'),false);
  });
  test('selected IPv4 filter preserves fingerprint and rejects relay, srflx, mDNS, other interfaces',(){
    const selected='a=candidate:1 1 udp 2122260223 192.168.4.12 50001 typ host generation 0\r\n';
    const sdp='v=0\r\na=fingerprint:sha-256 AB:CD\r\n'+selected+'a=candidate:2 1 udp 2122260223 192.168.5.12 50002 typ host\r\na=candidate:3 1 udp 2122260223 192.168.4.12 50003 typ srflx\r\na=candidate:4 1 udp 2122260223 somename.local 50004 typ host\r\na=end-of-candidates\r\n';
    expect(filterLanSdp(sdp,'192.168.4.12'),'v=0\r\na=fingerprint:sha-256 AB:CD\r\n'+selected+'a=end-of-candidates\r\n');
    expect(()=>filterLanSdp(sdp,'192.168.4.99'),throwsStateError);
    expect(()=>filterLanSdp(sdp,'8.8.8.8'),throwsStateError);
    expect(filterLanSdp('c=IN IP4 0.0.0.0\r\n'+sdp,'192.168.4.12').startsWith('c=IN IP4 0.0.0.0'),true);
    final normalized=filterLanSdp('m=application 50002 UDP/DTLS/SCTP webrtc-datachannel\r\nc=IN IP4 192.168.5.12\r\n'+sdp,'192.168.4.12');
    expect(normalized,contains('m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n'));
    expect(normalized,contains('c=IN IP4 0.0.0.0\r\n'));
    expect(normalized,contains(selected));
    expect(normalized,contains('a=fingerprint:sha-256 AB:CD'));
    expect(normalized,isNot(contains('192.168.5.12')));
    expect(()=>filterLanSdp('c=IN IP4 192.168.5.12\r\n'+sdp,'192.168.4.99'),throwsStateError);
  });
}
