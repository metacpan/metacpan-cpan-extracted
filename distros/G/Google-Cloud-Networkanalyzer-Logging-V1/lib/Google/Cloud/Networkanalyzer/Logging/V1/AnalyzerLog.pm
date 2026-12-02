package Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    eval { require Google::Protobuf::Timestamp };
    my $descriptor_b64 = <<'EOF';
Cjpnb29nbGUvY2xvdWQvbmV0d29ya2FuYWx5emVyL2xvZ2dpbmcvdjEvYW5hbHl6ZXJfbG9n
LnByb3RvEidnb29nbGUuY2xvdWQubmV0d29ya2FuYWx5emVyLmxvZ2dpbmcudjEaH2dvb2ds
ZS9wcm90b2J1Zi90aW1lc3RhbXAucHJvdG8i4gIKEUlwVXRpbGl6YXRpb25JbmZvEoIBChVz
dWJuZXRfaXBfdXRpbGl6YXRpb24YASADKAsyTi5nb29nbGUuY2xvdWQubmV0d29ya2FuYWx5
emVyLmxvZ2dpbmcudjEuSXBVdGlsaXphdGlvbkluZm8uU3VibmV0SXBVdGlsaXphdGlvblIT
c3VibmV0SXBVdGlsaXphdGlvbhrHAQoTU3VibmV0SXBVdGlsaXphdGlvbhIdCgpzdWJuZXRf
dXJpGAEgASgJUglzdWJuZXRVcmkSMAoUc2Vjb25kYXJ5X3JhbmdlX25hbWUYAiABKAlSEnNl
Y29uZGFyeVJhbmdlTmFtZRI0ChZ0b3RhbF91c2FibGVfYWRkcmVzc2VzGAMgASgEUhR0b3Rh
bFVzYWJsZUFkZHJlc3NlcxIpChBhbGxvY2F0aW9uX3JhdGlvGAQgASgBUg9hbGxvY2F0aW9u
UmF0aW8iiwkKBlJlcG9ydBIOCgJpZBgBIAEoCVICaWQSVAoIcHJpb3JpdHkYAiABKA4yOC5n
b29nbGUuY2xvdWQubmV0d29ya2FuYWx5emVyLmxvZ2dpbmcudjEuUmVwb3J0LlByaW9yaXR5
Ughwcmlvcml0eRJICgR0eXBlGAMgASgOMjQuZ29vZ2xlLmNsb3VkLm5ldHdvcmthbmFseXpl
ci5sb2dnaW5nLnYxLlJlcG9ydC5UeXBlUgR0eXBlElQKBnN0YXR1cxgEIAEoDjI8Lmdvb2ds
ZS5jbG91ZC5uZXR3b3JrYW5hbHl6ZXIubG9nZ2luZy52MS5SZXBvcnQuUmVwb3J0U3RhdHVz
UgZzdGF0dXMSRgoRZmlyc3RfcmVwb3J0X3RpbWUYCSABKAsyGi5nb29nbGUucHJvdG9idWYu
VGltZXN0YW1wUg9maXJzdFJlcG9ydFRpbWUSVwoKY2F1c2VfY29kZRgMIAEoDjI4Lmdvb2ds
ZS5jbG91ZC5uZXR3b3JrYW5hbHl6ZXIubG9nZ2luZy52MS5SZXBvcnRDYXVzZUNvZGVSCWNh
dXNlQ29kZRIjCg1yZXNvdXJjZV9uYW1lGA8gASgJUgxyZXNvdXJjZU5hbWUSGgoIbG9jYXRp
b24YECABKAlSCGxvY2F0aW9uEjgKGHJlcG9ydF9kb2N1bWVudGF0aW9uX3VyaRgRIAEoCVIW
cmVwb3J0RG9jdW1lbnRhdGlvblVyaRJgCg1yZXBvcnRfZ3JvdXBzGBIgAygOMjsuZ29vZ2xl
LmNsb3VkLm5ldHdvcmthbmFseXplci5sb2dnaW5nLnYxLlJlcG9ydC5SZXBvcnRHcm91cFIM
cmVwb3J0R3JvdXBzEmwKE2lwX3V0aWxpemF0aW9uX2luZm8YEyABKAsyOi5nb29nbGUuY2xv
dWQubmV0d29ya2FuYWx5emVyLmxvZ2dpbmcudjEuSXBVdGlsaXphdGlvbkluZm9IAFIRaXBV
dGlsaXphdGlvbkluZm8iUQoIUHJpb3JpdHkSGAoUU0VWRVJJVFlfVU5TUEVDSUZJRUQQABIM
CghDUklUSUNBTBABEggKBEhJR0gQAhIKCgZNRURJVU0QAxIHCgNMT1cQBCJFCgRUeXBlEhsK
F1JFUE9SVF9UWVBFX1VOU1BFQ0lGSUVEEAASCAoESU5GTxABEgsKB1dBUk5JTkcQAhIJCgVF
UlJPUhADIlMKDFJlcG9ydFN0YXR1cxIdChlSRVBPUlRfU1RBVFVTX1VOU1BFQ0lGSUVEEAAS
CgoGQUNUSVZFEAESCQoFRklYRUQQAhINCglESVNNSVNTRUQQAyKUAQoLUmVwb3J0R3JvdXAS
GAoUQ0FURUdPUllfVU5TUEVDSUZJRUQQABIPCgtWUENfTkVUV09SSxABEhQKEE5FVFdPUktf
U0VSVklDRVMQAhIVChFLVUJFUk5FVEVTX0VOR0lORRADEhcKE0hZQlJJRF9DT05ORUNUSVZJ
VFkQBBIUChBNQU5BR0VEX1NFUlZJQ0VTEAVCCQoHY29udGVudCqYFwoPUmVwb3J0Q2F1c2VD
b2RlEiEKHVJFUE9SVF9DQVVTRV9DT0RFX1VOU1BFQ0lGSUVEEAASNAowUk9VVEVfSU5WQUxJ
RF9ORVhUX0hPUF9WTV9JUF9GT1JXQVJESU5HX0RJU0FCTEVEEAESJQohUk9VVEVfSU5WQUxJ
RF9ORVhUX0hPUF9WTV9ERUxFVEVEEAISJQohUk9VVEVfSU5WQUxJRF9ORVhUX0hPUF9WTV9T
VE9QUEVEEAMSLAooUk9VVEVfSU5WQUxJRF9ORVhUX0hPUF9JTEJfTUlTQ09ORklHVVJFRBAE
Ei0KKVJPVVRFX0lOVkFMSURfTkVYVF9IT1BfVlBOX1RVTk5FTF9ERUxFVEVEEAUSQQo5Uk9V
VEVfSU5WQUxJRF9ORVhUX0hPUF9JTEJfQkFDS0VORF9JUF9GT1JXQVJESU5HX0RJU0FCTEVE
EAYaAggBEi8KK1JPVVRFX0lOVkFMSURfTkVYVF9IT1BfSUxCX1ZJUF9OT1RfQVNTSUdORUQQ
BxIrCidST1VURV9JTlZBTElEX05FWFRfSE9QX1ZNX1dST05HX05FVFdPUksQCBIsCihST1VU
RV9JTlZBTElEX05FWFRfSE9QX1ZNX05PTl9QUklNQVJZX0lQEAkSNQoxUk9VVEVfSU5WQUxJ
RF9ORVhUX0hPUF9WUE5fVFVOTkVMX05PVF9FU1RBQkxJU0hFRBAKEioKJlJPVVRFX0lOVkFM
SURfTkVYVF9IT1BfSVBfTk9UX0FTU0lHTkVEEAsSNgoyUk9VVEVfSU5WQUxJRF9ORVhUX0hP
UF9GT1JXQVJESU5HX1JVTEVfSVBfTUlTTUFUQ0gQDBI3CjNST1VURV9JTlZBTElEX05FWFRf
SE9QX0ZPUldBUkRJTkdfUlVMRV9UWVBFX0lOVkFMSUQQDRIrCidJUF9VVElMSVpBVElPTl9J
UF9BTExPQ0FUSU9OX1JBVElPX0hJR0gQFBIoCiRJUF9VVElMSVpBVElPTl9JUF9BTExPQ0FU
SU9OX1NVTU1BUlkQFRI3CjJHS0VfTk9ERV9UT19DT05UUk9MX1BMQU5FX0JMT0NLRURfQllf
Uk9VVElOR19JU1NVRRDJARJNCkRHS0VfTk9ERV9UT19DT05UUk9MX1BMQU5FX1BVQkxJQ19F
TkRQT0lOVF9CTE9DS0VEX0JZX0VHUkVTU19GSVJFV0FMTBDKARoCCAESSgpFR0tFX05PREVf
VE9fQ09OVFJPTF9QTEFORV9QUklWQVRFX0VORFBPSU5UX0JMT0NLRURfQllfRUdSRVNTX0ZJ
UkVXQUxMEMsBEjsKMkdLRV9DT05UUk9MX1BMQU5FX1RPX05PREVfQkxPQ0tFRF9CWV9ST1VU
SU5HX0lTU1VFENMBGgIIARJGCj1HS0VfQ09OVFJPTF9QTEFORV9UT19OT0RFX0JMT0NLRURf
QllfSU5HUkVTU19GSVJFV0FMTF9PTl9OT0RFENQBGgIIARIyCi1HS0VfSVBfVVRJTElaQVRJ
T05fUE9EX1JBTkdFU19BTExPQ0FUSU9OX0hJR0gQ3QESQQo8R0tFX0lQX1VUSUxJWkFUSU9O
X1BPRF9SQU5HRVNfQUxMT0NBVElPTl9MSU1JVEVTX0FVVE9TQ0FMSU5HEN4BEjYKMUdLRV9O
T0RFX1NFUlZJQ0VfQUNDT1VOVF9TRVJWSUNFX0FDQ09VTlRfRElTQUJMRUQQ8wESOgo1R0tF
X05PREVfU0VSVklDRV9BQ0NPVU5UX0RFRkFVTFRfU0VSVklDRV9BQ0NPVU5UX1VTRUQQ9AES
LgopR0tFX05PREVfU0VSVklDRV9BQ0NPVU5UX0JBRF9PQVVUSF9TQ09QRVMQ9QESNwoyR0tF
X0lQX01BU1FfQUdFTlRfQ09ORklHX01BUF9OT1RfQ09WRVJJTkdfUE9EX0NJRFIQ+wESOgo1
R0tFX0lQX01BU1FfQUdFTlRfQ1VTVE9NX0NPTkZJR19OT1RfQ09WRVJJTkdfUE9EX0NJRFIQ
/AESOAovQ0xPVURfU1FMX1BSSVZBVEVfSVBfQkxPQ0tFRF9CWV9FR1JFU1NfRklSRVdBTEwQ
2QQaAggBEjYKLUNMT1VEX1NRTF9QUklWQVRFX0lQX0JMT0NLRURfQllfUk9VVElOR19JU1NV
RRDaBBoCCAESMgopQ0xPVURfU1FMX1BSSVZBVEVfSVBfSU5TVEFOQ0VfTk9UX1JVTk5JTkcQ
2wQaAggBEjoKNURZTkFNSUNfUk9VVEVfU0hBRE9XRURfRlVMTFlfU0hBRE9XRURfQllfU1VC
TkVUX1JPVVRFEKEGEkIKPURZTkFNSUNfUk9VVEVfU0hBRE9XRURfRlVMTFlfU0hBRE9XRURf
QllfUEVFUklOR19TVUJORVRfUk9VVEUQogYSOgo1RFlOQU1JQ19ST1VURV9TSEFET1dFRF9G
VUxMWV9TSEFET1dFRF9CWV9TVEFUSUNfUk9VVEUQowYSQgo9RFlOQU1JQ19ST1VURV9TSEFE
T1dFRF9GVUxMWV9TSEFET1dFRF9CWV9QRUVSSU5HX1NUQVRJQ19ST1VURRCkBhI+CjlEWU5B
TUlDX1JPVVRFX1NIQURPV0VEX0ZVTExZX1NIQURPV0VEX0JZX05DQ19TVUJORVRfUk9VVEUQ
tQYSPgo5TkNDX0RZTkFNSUNfUk9VVEVfU0hBRE9XRURfRlVMTFlfU0hBRE9XRURfQllfU1VC
TkVUX1JPVVRFELYGEkYKQU5DQ19EWU5BTUlDX1JPVVRFX1NIQURPV0VEX0ZVTExZX1NIQURP
V0VEX0JZX1BFRVJJTkdfU1VCTkVUX1JPVVRFELcGEj4KOU5DQ19EWU5BTUlDX1JPVVRFX1NI
QURPV0VEX0ZVTExZX1NIQURPV0VEX0JZX1NUQVRJQ19ST1VURRC4BhJCCjlEWU5BTUlDX1JP
VVRFX1NIQURPV0VEX1BBUlRJQUxMWV9TSEFET1dFRF9CWV9TVUJORVRfUk9VVEUQpQYaAggB
EkoKQURZTkFNSUNfUk9VVEVfU0hBRE9XRURfUEFSVElBTExZX1NIQURPV0VEX0JZX1BFRVJJ
TkdfU1VCTkVUX1JPVVRFEKYGGgIIARJCCjlEWU5BTUlDX1JPVVRFX1NIQURPV0VEX1BBUlRJ
QUxMWV9TSEFET1dFRF9CWV9TVEFUSUNfUk9VVEUQpwYaAggBEkoKQURZTkFNSUNfUk9VVEVf
U0hBRE9XRURfUEFSVElBTExZX1NIQURPV0VEX0JZX1BFRVJJTkdfU1RBVElDX1JPVVRFEKgG
GgIIARJNCkhMT0FEX0JBTEFOQ0VSX0hFQUxUSF9DSEVDS19GSVJFV0FMTF9IRUFMVEhfQ0hF
Q0tfRklSRVdBTExfTk9UX0NPTkZJR1VSRUQQ6QcSQwo+TE9BRF9CQUxBTkNFUl9IRUFMVEhf
Q0hFQ0tfRklSRVdBTExfSEVBTFRIX0NIRUNLX1JBTkdFX0JMT0NLRUQQ6gcSRQpATE9BRF9C
QUxBTkNFUl9IRUFMVEhfQ0hFQ0tfRklSRVdBTExfRklSRVdBTExfQ09ORklHX0lOQ09OU0lT
VEVOVBDrBxJNCkhMT0FEX0JBTEFOQ0VSX0hFQUxUSF9DSEVDS19GSVJFV0FMTF9IRUFMVEhf
Q0hFQ0tfUkFOR0VfUEFSVElBTExZX0JMT0NLRUQQ7AcSWApTTE9BRF9CQUxBTkNFUl9CRVNU
X1BSQUNUSUNFU19CQUNLRU5EX1NFUlZJQ0VfQkFMQU5DSU5HX01PREVfQlJFQUtTX1NFU1NJ
T05fQUZGSU5JVFkQ/QcSTApHTE9BRF9CQUxBTkNFUl9CRVNUX1BSQUNUSUNFU19CQUNLRU5E
X1NFUlZJQ0VfSEVBTFRIX0NIRUNLX1BPUlRfTUlTTUFUQ0gQgAhCigIKK2NvbS5nb29nbGUu
Y2xvdWQubmV0d29ya2FuYWx5emVyLmxvZ2dpbmcudjFCEEFuYWx5emVyTG9nUHJvdG9QAVpF
Y2xvdWQuZ29vZ2xlLmNvbS9nby9uZXR3b3JrYW5hbHl6ZXIvbG9nZ2luZy9hcGl2MS9sb2dn
aW5ncGI7bG9nZ2luZ3BiqgInR29vZ2xlLkNsb3VkLk5ldHdvcmtBbmFseXplci5Mb2dnaW5n
LlYxygInR29vZ2xlXENsb3VkXE5ldHdvcmtBbmFseXplclxMb2dnaW5nXFYx6gIrR29vZ2xl
OjpDbG91ZDo6TmV0d29ya0FuYWx5emVyOjpMb2dnaW5nOjpWMUqlMwoHEgUOAP0BAQq8BAoB
DBIDDgASMrEEIENvcHlyaWdodCAyMDI1IEdvb2dsZSBMTEMKCiBMaWNlbnNlZCB1bmRlciB0
aGUgQXBhY2hlIExpY2Vuc2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vuc2UiKTsKIHlvdSBt
YXkgbm90IHVzZSB0aGlzIGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ugd2l0aCB0aGUgTGlj
ZW5zZS4KIFlvdSBtYXkgb2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5zZSBhdAoKICAgICBo
dHRwOi8vd3d3LmFwYWNoZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAKCiBVbmxlc3MgcmVx
dWlyZWQgYnkgYXBwbGljYWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdyaXRpbmcsIHNvZnR3
YXJlCiBkaXN0cmlidXRlZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0cmlidXRlZCBvbiBh
biAiQVMgSVMiIEJBU0lTLAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENPTkRJVElPTlMgT0Yg
QU5ZIEtJTkQsIGVpdGhlciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUgdGhlIExpY2Vuc2Ug
Zm9yIHRoZSBzcGVjaWZpYyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlzc2lvbnMgYW5kCiBs
aW1pdGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAAMAoJCgIDABIDEgApCggK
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
CgYEAAMAAgASBJQBBBoaECBVUkkgb2Ygc3VibmV0LgoKDwoHBAADAAIABRIElAEECgoPCgcE
AAMAAgABEgSUAQsVCg8KBwQAAwACAAMSBJQBGBkKbgoGBAADAAIBEgSYAQQkGl4gU2Vjb25k
YXJ5IHJhbmdlIG5hbWUuIElmIHRoZSByYW5nZSBpcyB0aGUgcHJpbWFyeSByYW5nZSBvZiB0
aGUgc3VibmV0LAogdGhpcyBmaWVsZCBpcyBlbXB0eS4KCg8KBwQAAwACAQUSBJgBBAoKDwoH
BAADAAIBARIEmAELHwoPCgcEAAMAAgEDEgSYASIjCkYKBgQAAwACAhIEmwEEJho2IFRvdGFs
IG51bWJlciBvZiB1c2FibGUgSVAgYWRkcmVzc2VzIGluIHRoZSBJUCByYW5nZS4KCg8KBwQA
AwACAgUSBJsBBAoKDwoHBAADAAICARIEmwELIQoPCgcEAAMAAgIDEgSbASQlClYKBgQAAwAC
AxIEngEEIBpGIFRoZSByYXRpbyBvZiBhbGxvY2F0ZWQgSVAgYWRkcmVzc2VzIGZyb20gdGhl
IHRvdGFsIHVzYWJsZSBhZGRyZXNzZXMuCgoPCgcEAAMAAgMFEgSeAQQKCg8KBwQAAwACAwES
BJ4BCxsKDwoHBAADAAIDAxIEngEeHwoMCgQEAAIAEgShAQI5Cg0KBQQAAgAEEgShAQIKCg0K
BQQAAgAGEgShAQseCg0KBQQAAgABEgShAR80Cg0KBQQAAgADEgShATc4CkgKAgQBEgalAQD9
AQEaOiBMb2cgZW50cnkgdGhhdCBkZXNjcmliZXMgYSByZXBvcnQgZnJvbSBOZXR3b3JrIEFu
YWx5emVyLgoKCwoDBAEBEgSlAQgOCi4KBAQBBAASBqcBArEBAxoeIFByaW9yaXR5IGxldmVs
IG9mIGFuIHJlcG9ydC4KCg0KBQQBBAABEgSnAQcPCg4KBgQBBAACABIEqAEEHQoPCgcEAQQA
AgABEgSoAQQYCg8KBwQBBAACAAISBKgBGxwKDgoGBAEEAAIBEgSqAQQRCg8KBwQBBAACAQES
BKoBBAwKDwoHBAEEAAIBAhIEqgEPEAoOCgYEAQQAAgISBKwBBA0KDwoHBAEEAAICARIErAEE
CAoPCgcEAQQAAgICEgSsAQsMCg4KBgQBBAACAxIErgEEDwoPCgcEAQQAAgMBEgSuAQQKCg8K
BwQBBAACAwISBK4BDQ4KDgoGBAEEAAIEEgSwAQQMCg8KBwQBBAACBAESBLABBAcKDwoHBAEE
AAIEAhIEsAEKCwokCgQEAQQBEga0AQK8AQMaFCBUeXBlIG9mIGFuIHJlcG9ydC4KCg0KBQQB
BAEBEgS0AQcLCg4KBgQBBAECABIEtQEEIAoPCgcEAQQBAgABEgS1AQQbCg8KBwQBBAECAAIS
BLUBHh8KDgoGBAEEAQIBEgS3AQQNCg8KBwQBBAECAQESBLcBBAgKDwoHBAEEAQIBAhIEtwEL
DAoOCgYEAQQBAgISBLkBBBAKDwoHBAEEAQICARIEuQEECwoPCgcEAQQBAgICEgS5AQ4PCg4K
BgQBBAECAxIEuwEEDgoPCgcEAQQBAgMBEgS7AQQJCg8KBwQBBAECAwISBLsBDA0KJgoEBAEE
AhIGvwECxwEDGhYgU3RhdHVzIG9mIGFuIHJlcG9ydC4KCg0KBQQBBAIBEgS/AQcTCg4KBgQB
BAICABIEwAEEIgoPCgcEAQQCAgABEgTAAQQdCg8KBwQBBAICAAISBMABICEKDgoGBAEEAgIB
EgTCAQQPCg8KBwQBBAICAQESBMIBBAoKDwoHBAEEAgIBAhIEwgENDgoOCgYEAQQCAgISBMQB
BA4KDwoHBAEEAgICARIExAEECQoPCgcEAQQCAgICEgTEAQwNCg4KBgQBBAICAxIExgEEEgoP
CgcEAQQCAgMBEgTGAQQNCg8KBwQBBAICAwISBMYBEBEKJgoEBAEEAxIGygEC1gEDGhYgR3Jv
dXBzIG9mIGFuIHJlcG9ydC4KCg0KBQQBBAMBEgTKAQcSCg4KBgQBBAMCABIEywEEHQoPCgcE
AQQDAgABEgTLAQQYCg8KBwQBBAMCAAISBMsBGxwKDgoGBAEEAwIBEgTNAQQUCg8KBwQBBAMC
AQESBM0BBA8KDwoHBAEEAwIBAhIEzQESEwoOCgYEAQQDAgISBM8BBBkKDwoHBAEEAwICARIE
zwEEFAoPCgcEAQQDAgICEgTPARcYCg4KBgQBBAMCAxIE0QEEGgoPCgcEAQQDAgMBEgTRAQQV
Cg8KBwQBBAMCAwISBNEBGBkKDgoGBAEEAwIEEgTTAQQcCg8KBwQBBAMCBAESBNMBBBcKDwoH
BAEEAwIEAhIE0wEaGwoOCgYEAQQDAgUSBNUBBBkKDwoHBAEEAwIFARIE1QEEFAoPCgcEAQQD
AgUCEgTVARcYCjQKBAQBAgASBNkBAhAaJiBUaGUgdW5pcXVlIGlkZW50aWZpZXIgb2YgdGhl
IHJlcG9ydC4KCg0KBQQBAgAFEgTZAQIICg0KBQQBAgABEgTZAQkLCg0KBQQBAgADEgTZAQ4P
CicKBAQBAgESBNwBAhgaGSBQcmlvcml0eSBvZiB0aGUgcmVwb3J0LgoKDQoFBAECAQYSBNwB
AgoKDQoFBAECAQESBNwBCxMKDQoFBAECAQMSBNwBFhcKIwoEBAECAhIE3wECEBoVIFR5cGUg
b2YgdGhlIHJlcG9ydC4KCg0KBQQBAgIGEgTfAQIGCg0KBQQBAgIBEgTfAQcLCg0KBQQBAgID
EgTfAQ4PCiUKBAQBAgMSBOIBAhoaFyBTdGF0dXMgb2YgdGhlIHJlcG9ydC4KCg0KBQQBAgMG
EgTiAQIOCg0KBQQBAgMBEgTiAQ8VCg0KBQQBAgMDEgTiARgZClcKBAQBAgQSBOUBAjIaSSBU
aGUgdGltZXN0YW1wIHdoZW4gdGhlIHJlcG9ydCB3YXMgZmlyc3QgZGlzY292ZXJlZCBieSBO
ZXR3b3JrIEFuYWx5emVyLgoKDQoFBAECBAYSBOUBAhsKDQoFBAECBAESBOUBHC0KDQoFBAEC
BAMSBOUBMDEKKQoEBAECBRIE6AECIhobIENhdXNlIGNvZGUgb2YgdGhlIHJlcG9ydC4KCg0K
BQQBAgUGEgToAQIRCg0KBQQBAgUBEgToARIcCg0KBQQBAgUDEgToAR8hCsABCgQEAQIGEgTu
AQIcGrEBIFRoZSByZXNvdXJjZSB0aGF0IGFyZSByZXBvcnRlZCB3aXRoIHRoZSByZXBvcnQu
CiBDb250YWlucyB0aGUgZnVsbHkgcXVhbGlmaWVkIHJlc291cmNlIG5hbWUuCiBlLmcuLAog
YC8vY29tcHV0ZS5nb29nbGVhcGlzLmNvbS9wcm9qZWN0cy97cHJvamVjdF9pZH0vZ2xvYmFs
L25ldHdvcmtzL3tuZXR3b3JrfWAKCg0KBQQBAgYFEgTuAQIICg0KBQQBAgYBEgTuAQkWCg0K
BQQBAgYDEgTuARkbCpwBCgQEAQIHEgTyAQIXGo0BIExvY2F0aW9uIGFzc29jaWF0ZWQgd2l0
aCB0aGUgcmVwb3J0LiBJdCBjYW4gYmUgZ2xvYmFsIG9yIEdDUCByZWdpb25zCiBhbmQgem9u
ZXMuIGUuZy4sIGh0dHBzOi8vY2xvdWQuZ29vZ2xlLmNvbS9jb21wdXRlL2RvY3MvcmVnaW9u
cy16b25lcy8KCg0KBQQBAgcFEgTyAQIICg0KBQQBAgcBEgTyAQkRCg0KBQQBAgcDEgTyARQW
CjcKBAQBAggSBPUBAicaKSBVUkkgdG8gdGhlIGRvY3VtZW50YXRpb24gb2YgdGhlIHJlcG9y
dC4KCg0KBQQBAggFEgT1AQIICg0KBQQBAggBEgT1AQkhCg0KBQQBAggDEgT1ASQmClcKBAQB
AgkSBPgBAioaSSBUaGUgZ3JvdXBzIG9mIHRoZSByZXBvcnQuIE9uZSByZXBvcnQgbWF5IGJl
IHByZXNlbnQgaW4gbXVsdGlwbGUgZ3JvdXBzLgoKDQoFBAECCQQSBPgBAgoKDQoFBAECCQYS
BPgBCxYKDQoFBAECCQESBPgBFyQKDQoFBAECCQMSBPgBJykKDgoEBAEIABIG+gEC/AEDCg0K
BQQBCAABEgT6AQgPCgwKBAQBAgoSBPsBBC8KDQoFBAECCgYSBPsBBBUKDQoFBAECCgESBPsB
FikKDQoFBAECCgMSBPsBLC5iBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode ===
{
    package Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode;
    use constant {
        REPORT_CAUSE_CODE_UNSPECIFIED => 0,
        ROUTE_INVALID_NEXT_HOP_VM_IP_FORWARDING_DISABLED => 1,
        ROUTE_INVALID_NEXT_HOP_VM_DELETED => 2,
        ROUTE_INVALID_NEXT_HOP_VM_STOPPED => 3,
        ROUTE_INVALID_NEXT_HOP_ILB_MISCONFIGURED => 4,
        ROUTE_INVALID_NEXT_HOP_VPN_TUNNEL_DELETED => 5,
        ROUTE_INVALID_NEXT_HOP_ILB_BACKEND_IP_FORWARDING_DISABLED => 6,
        ROUTE_INVALID_NEXT_HOP_ILB_VIP_NOT_ASSIGNED => 7,
        ROUTE_INVALID_NEXT_HOP_VM_WRONG_NETWORK => 8,
        ROUTE_INVALID_NEXT_HOP_VM_NON_PRIMARY_IP => 9,
        ROUTE_INVALID_NEXT_HOP_VPN_TUNNEL_NOT_ESTABLISHED => 10,
        ROUTE_INVALID_NEXT_HOP_IP_NOT_ASSIGNED => 11,
        ROUTE_INVALID_NEXT_HOP_FORWARDING_RULE_IP_MISMATCH => 12,
        ROUTE_INVALID_NEXT_HOP_FORWARDING_RULE_TYPE_INVALID => 13,
        IP_UTILIZATION_IP_ALLOCATION_RATIO_HIGH => 20,
        IP_UTILIZATION_IP_ALLOCATION_SUMMARY => 21,
        GKE_NODE_TO_CONTROL_PLANE_BLOCKED_BY_ROUTING_ISSUE => 201,
        GKE_NODE_TO_CONTROL_PLANE_PUBLIC_ENDPOINT_BLOCKED_BY_EGRESS_FIREWALL => 202,
        GKE_NODE_TO_CONTROL_PLANE_PRIVATE_ENDPOINT_BLOCKED_BY_EGRESS_FIREWALL => 203,
        GKE_CONTROL_PLANE_TO_NODE_BLOCKED_BY_ROUTING_ISSUE => 211,
        GKE_CONTROL_PLANE_TO_NODE_BLOCKED_BY_INGRESS_FIREWALL_ON_NODE => 212,
        GKE_IP_UTILIZATION_POD_RANGES_ALLOCATION_HIGH => 221,
        GKE_IP_UTILIZATION_POD_RANGES_ALLOCATION_LIMITES_AUTOSCALING => 222,
        GKE_NODE_SERVICE_ACCOUNT_SERVICE_ACCOUNT_DISABLED => 243,
        GKE_NODE_SERVICE_ACCOUNT_DEFAULT_SERVICE_ACCOUNT_USED => 244,
        GKE_NODE_SERVICE_ACCOUNT_BAD_OAUTH_SCOPES => 245,
        GKE_IP_MASQ_AGENT_CONFIG_MAP_NOT_COVERING_POD_CIDR => 251,
        GKE_IP_MASQ_AGENT_CUSTOM_CONFIG_NOT_COVERING_POD_CIDR => 252,
        CLOUD_SQL_PRIVATE_IP_BLOCKED_BY_EGRESS_FIREWALL => 601,
        CLOUD_SQL_PRIVATE_IP_BLOCKED_BY_ROUTING_ISSUE => 602,
        CLOUD_SQL_PRIVATE_IP_INSTANCE_NOT_RUNNING => 603,
        DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_SUBNET_ROUTE => 801,
        DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_PEERING_SUBNET_ROUTE => 802,
        DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_STATIC_ROUTE => 803,
        DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_PEERING_STATIC_ROUTE => 804,
        DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_NCC_SUBNET_ROUTE => 821,
        NCC_DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_SUBNET_ROUTE => 822,
        NCC_DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_PEERING_SUBNET_ROUTE => 823,
        NCC_DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_STATIC_ROUTE => 824,
        DYNAMIC_ROUTE_SHADOWED_PARTIALLY_SHADOWED_BY_SUBNET_ROUTE => 805,
        DYNAMIC_ROUTE_SHADOWED_PARTIALLY_SHADOWED_BY_PEERING_SUBNET_ROUTE => 806,
        DYNAMIC_ROUTE_SHADOWED_PARTIALLY_SHADOWED_BY_STATIC_ROUTE => 807,
        DYNAMIC_ROUTE_SHADOWED_PARTIALLY_SHADOWED_BY_PEERING_STATIC_ROUTE => 808,
        LOAD_BALANCER_HEALTH_CHECK_FIREWALL_HEALTH_CHECK_FIREWALL_NOT_CONFIGURED => 1001,
        LOAD_BALANCER_HEALTH_CHECK_FIREWALL_HEALTH_CHECK_RANGE_BLOCKED => 1002,
        LOAD_BALANCER_HEALTH_CHECK_FIREWALL_FIREWALL_CONFIG_INCONSISTENT => 1003,
        LOAD_BALANCER_HEALTH_CHECK_FIREWALL_HEALTH_CHECK_RANGE_PARTIALLY_BLOCKED => 1004,
        LOAD_BALANCER_BEST_PRACTICES_BACKEND_SERVICE_BALANCING_MODE_BREAKS_SESSION_AFFINITY => 1021,
        LOAD_BALANCER_BEST_PRACTICES_BACKEND_SERVICE_HEALTH_CHECK_PORT_MISMATCH => 1024,
    };
}

# Message definitions

# === Message: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::IpUtilizationInfo ===
    # Fields for IpUtilizationInfo
    # Field: subnet_ip_utilization Type: 11 (.google.cloud.networkanalyzer.logging.v1.IpUtilizationInfo.SubnetIpUtilization)

# === Message: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report ===
    # Fields for Report
    # Field: id Type: 9 ()
    # Field: priority Type: 14 (.google.cloud.networkanalyzer.logging.v1.Report.Priority)
    # Field: type Type: 14 (.google.cloud.networkanalyzer.logging.v1.Report.Type)
    # Field: status Type: 14 (.google.cloud.networkanalyzer.logging.v1.Report.ReportStatus)
    # Field: first_report_time Type: 11 (.google.protobuf.Timestamp)
    # Field: cause_code Type: 14 (.google.cloud.networkanalyzer.logging.v1.ReportCauseCode)
    # Field: resource_name Type: 9 ()
    # Field: location Type: 9 ()
    # Field: report_documentation_uri Type: 9 ()
    # Field: report_groups Type: 14 (.google.cloud.networkanalyzer.logging.v1.Report.ReportGroup)
    # Field: ip_utilization_info Type: 11 (.google.cloud.networkanalyzer.logging.v1.IpUtilizationInfo)

# Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority
{
    package Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority;
    use constant {
        SEVERITY_UNSPECIFIED => 0,
        CRITICAL => 1,
        HIGH => 2,
        MEDIUM => 3,
        LOW => 4,
    };
}
our $Report_SEVERITY_UNSPECIFIED = 0;
our $Report_CRITICAL = 1;
our $Report_HIGH = 2;
our $Report_MEDIUM = 3;
our $Report_LOW = 4;

# Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type
{
    package Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type;
    use constant {
        REPORT_TYPE_UNSPECIFIED => 0,
        INFO => 1,
        WARNING => 2,
        ERROR => 3,
    };
}
our $Report_REPORT_TYPE_UNSPECIFIED = 0;
our $Report_INFO = 1;
our $Report_WARNING = 2;
our $Report_ERROR = 3;

# Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus
{
    package Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus;
    use constant {
        REPORT_STATUS_UNSPECIFIED => 0,
        ACTIVE => 1,
        FIXED => 2,
        DISMISSED => 3,
    };
}
our $Report_REPORT_STATUS_UNSPECIFIED = 0;
our $Report_ACTIVE = 1;
our $Report_FIXED = 2;
our $Report_DISMISSED = 3;

# Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup
{
    package Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup;
    use constant {
        CATEGORY_UNSPECIFIED => 0,
        VPC_NETWORK => 1,
        NETWORK_SERVICES => 2,
        KUBERNETES_ENGINE => 3,
        HYBRID_CONNECTIVITY => 4,
        MANAGED_SERVICES => 5,
    };
}
our $Report_CATEGORY_UNSPECIFIED = 0;
our $Report_VPC_NETWORK = 1;
our $Report_NETWORK_SERVICES = 2;
our $Report_KUBERNETES_ENGINE = 3;
our $Report_HYBRID_CONNECTIVITY = 4;
our $Report_MANAGED_SERVICES = 5;

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog - Compiled Protocol Buffers messages for google/cloud/networkanalyzer/logging/v1/analyzer_log.proto

=head1 SYNOPSIS

    use Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog;

    my $msg = Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::IpUtilizationInfo->new({
        subnet_ip_utilization => $subnet_ip_utilization,
    });

    # Read or update a field
    my $val = $msg->subnet_ip_utilization();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::IpUtilizationInfo->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/networkanalyzer/logging/v1/analyzer_log.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode

Enum values are exposed as constants in C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode> (e.g. C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::REPORT_CAUSE_CODE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::REPORT_CAUSE_CODE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_VM_IP_FORWARDING_DISABLED> => C<1>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_VM_DELETED> => C<2>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_VM_STOPPED> => C<3>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_ILB_MISCONFIGURED> => C<4>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_VPN_TUNNEL_DELETED> => C<5>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_ILB_BACKEND_IP_FORWARDING_DISABLED> => C<6>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_ILB_VIP_NOT_ASSIGNED> => C<7>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_VM_WRONG_NETWORK> => C<8>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_VM_NON_PRIMARY_IP> => C<9>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_VPN_TUNNEL_NOT_ESTABLISHED> => C<10>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_IP_NOT_ASSIGNED> => C<11>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_FORWARDING_RULE_IP_MISMATCH> => C<12>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::ROUTE_INVALID_NEXT_HOP_FORWARDING_RULE_TYPE_INVALID> => C<13>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::IP_UTILIZATION_IP_ALLOCATION_RATIO_HIGH> => C<20>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::IP_UTILIZATION_IP_ALLOCATION_SUMMARY> => C<21>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_NODE_TO_CONTROL_PLANE_BLOCKED_BY_ROUTING_ISSUE> => C<201>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_NODE_TO_CONTROL_PLANE_PUBLIC_ENDPOINT_BLOCKED_BY_EGRESS_FIREWALL> => C<202>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_NODE_TO_CONTROL_PLANE_PRIVATE_ENDPOINT_BLOCKED_BY_EGRESS_FIREWALL> => C<203>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_CONTROL_PLANE_TO_NODE_BLOCKED_BY_ROUTING_ISSUE> => C<211>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_CONTROL_PLANE_TO_NODE_BLOCKED_BY_INGRESS_FIREWALL_ON_NODE> => C<212>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_IP_UTILIZATION_POD_RANGES_ALLOCATION_HIGH> => C<221>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_IP_UTILIZATION_POD_RANGES_ALLOCATION_LIMITES_AUTOSCALING> => C<222>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_NODE_SERVICE_ACCOUNT_SERVICE_ACCOUNT_DISABLED> => C<243>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_NODE_SERVICE_ACCOUNT_DEFAULT_SERVICE_ACCOUNT_USED> => C<244>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_NODE_SERVICE_ACCOUNT_BAD_OAUTH_SCOPES> => C<245>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_IP_MASQ_AGENT_CONFIG_MAP_NOT_COVERING_POD_CIDR> => C<251>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::GKE_IP_MASQ_AGENT_CUSTOM_CONFIG_NOT_COVERING_POD_CIDR> => C<252>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::CLOUD_SQL_PRIVATE_IP_BLOCKED_BY_EGRESS_FIREWALL> => C<601>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::CLOUD_SQL_PRIVATE_IP_BLOCKED_BY_ROUTING_ISSUE> => C<602>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::CLOUD_SQL_PRIVATE_IP_INSTANCE_NOT_RUNNING> => C<603>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_SUBNET_ROUTE> => C<801>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_PEERING_SUBNET_ROUTE> => C<802>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_STATIC_ROUTE> => C<803>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_PEERING_STATIC_ROUTE> => C<804>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_NCC_SUBNET_ROUTE> => C<821>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::NCC_DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_SUBNET_ROUTE> => C<822>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::NCC_DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_PEERING_SUBNET_ROUTE> => C<823>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::NCC_DYNAMIC_ROUTE_SHADOWED_FULLY_SHADOWED_BY_STATIC_ROUTE> => C<824>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_PARTIALLY_SHADOWED_BY_SUBNET_ROUTE> => C<805>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_PARTIALLY_SHADOWED_BY_PEERING_SUBNET_ROUTE> => C<806>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_PARTIALLY_SHADOWED_BY_STATIC_ROUTE> => C<807>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::DYNAMIC_ROUTE_SHADOWED_PARTIALLY_SHADOWED_BY_PEERING_STATIC_ROUTE> => C<808>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::LOAD_BALANCER_HEALTH_CHECK_FIREWALL_HEALTH_CHECK_FIREWALL_NOT_CONFIGURED> => C<1001>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::LOAD_BALANCER_HEALTH_CHECK_FIREWALL_HEALTH_CHECK_RANGE_BLOCKED> => C<1002>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::LOAD_BALANCER_HEALTH_CHECK_FIREWALL_FIREWALL_CONFIG_INCONSISTENT> => C<1003>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::LOAD_BALANCER_HEALTH_CHECK_FIREWALL_HEALTH_CHECK_RANGE_PARTIALLY_BLOCKED> => C<1004>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::LOAD_BALANCER_BEST_PRACTICES_BACKEND_SERVICE_BALANCING_MODE_BREAKS_SESSION_AFFINITY> => C<1021>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::ReportCauseCode::LOAD_BALANCER_BEST_PRACTICES_BACKEND_SERVICE_HEALTH_CHECK_PORT_MISMATCH> => C<1024>

=back

=head1 MESSAGES

=head2 Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::IpUtilizationInfo

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->subnet_ip_utilization() >> / C<< $msg->subnet_ip_utilization($value) >>

Type: C<Message> (L<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::IpUtilizationInfo::SubnetIpUtilization>)

=back

=head2 Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report

Log entry that describes a report from Network Analyzer.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->id() >> / C<< $msg->id($value) >>

Type: C<String>

The unique identifier of the report.

=item * C<< $msg->priority() >> / C<< $msg->priority($value) >>

Type: C<Enum> (L<Google::Cloud::Networkanalyzer::Logging::V1::Report::Priority>)

Priority of the report.

=item * C<< $msg->type() >> / C<< $msg->type($value) >>

Type: C<Enum> (L<Google::Cloud::Networkanalyzer::Logging::V1::Report::Type>)

Type of the report.

=item * C<< $msg->status() >> / C<< $msg->status($value) >>

Type: C<Enum> (L<Google::Cloud::Networkanalyzer::Logging::V1::Report::ReportStatus>)

Status of the report.

=item * C<< $msg->first_report_time() >> / C<< $msg->first_report_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

The timestamp when the report was first discovered by Network Analyzer.

=item * C<< $msg->cause_code() >> / C<< $msg->cause_code($value) >>

Type: C<Enum> (L<Google::Cloud::Networkanalyzer::Logging::V1::ReportCauseCode>)

Cause code of the report.

=item * C<< $msg->resource_name() >> / C<< $msg->resource_name($value) >>

Type: C<String>

The resource that are reported with the report.
Contains the fully qualified resource name.
e.g.,
`//compute.googleapis.com/projects/{project_id}/global/networks/{network}`

=item * C<< $msg->location() >> / C<< $msg->location($value) >>

Type: C<String>

Location associated with the report. It can be global or GCP regions
and zones. e.g., https://cloud.google.com/compute/docs/regions-zones/

=item * C<< $msg->report_documentation_uri() >> / C<< $msg->report_documentation_uri($value) >>

Type: C<String>

URI to the documentation of the report.

=item * C<< $msg->report_groups() >> / C<< $msg->report_groups($value) >>

Type: C<Enum> (L<Google::Cloud::Networkanalyzer::Logging::V1::Report::ReportGroup>)

The groups of the report. One report may be present in multiple groups.

=item * C<< $msg->ip_utilization_info() >> / C<< $msg->ip_utilization_info($value) >>

Type: C<Message> (L<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::IpUtilizationInfo>)

=back

=head3 Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority

Enum values are exposed as constants in C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority> (e.g. C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority::SEVERITY_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority::SEVERITY_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority::CRITICAL> => C<1>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority::HIGH> => C<2>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority::MEDIUM> => C<3>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Priority::LOW> => C<4>

=back

=head3 Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type

Enum values are exposed as constants in C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type> (e.g. C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type::REPORT_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type::REPORT_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type::INFO> => C<1>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type::WARNING> => C<2>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::Type::ERROR> => C<3>

=back

=head3 Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus

Enum values are exposed as constants in C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus> (e.g. C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus::REPORT_STATUS_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus::REPORT_STATUS_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus::ACTIVE> => C<1>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus::FIXED> => C<2>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportStatus::DISMISSED> => C<3>

=back

=head3 Enum: Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup

Enum values are exposed as constants in C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup> (e.g. C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup::CATEGORY_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup::CATEGORY_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup::VPC_NETWORK> => C<1>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup::NETWORK_SERVICES> => C<2>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup::KUBERNETES_ENGINE> => C<3>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup::HYBRID_CONNECTIVITY> => C<4>

=item * C<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Report::ReportGroup::MANAGED_SERVICES> => C<5>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Networkanalyzer::Logging::V1::AnalyzerLog::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
