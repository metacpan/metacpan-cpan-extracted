package Google::Cloud::Networkservices::V1::AgentGateway;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    eval { require Google::Api::FieldBehavior };
    eval { require Google::Api::Resource };
    eval { require Google::Protobuf::FieldMask };
    eval { require Google::Protobuf::Timestamp };
    my $descriptor_b64 = <<'EOF';
CjNnb29nbGUvY2xvdWQvbmV0d29ya3NlcnZpY2VzL3YxL2FnZW50X2dhdGV3YXkucHJvdG8S
H2dvb2dsZS5jbG91ZC5uZXR3b3Jrc2VydmljZXMudjEaH2dvb2dsZS9hcGkvZmllbGRfYmVo
YXZpb3IucHJvdG8aGWdvb2dsZS9hcGkvcmVzb3VyY2UucHJvdG8aIGdvb2dsZS9wcm90b2J1
Zi9maWVsZF9tYXNrLnByb3RvGh9nb29nbGUvcHJvdG9idWYvdGltZXN0YW1wLnByb3RvIt0S
CgxBZ2VudEdhdGV3YXkSaQoOZ29vZ2xlX21hbmFnZWQYCCABKAsyOy5nb29nbGUuY2xvdWQu
bmV0d29ya3NlcnZpY2VzLnYxLkFnZW50R2F0ZXdheS5Hb29nbGVNYW5hZ2VkQgPgQQFIAFIN
Z29vZ2xlTWFuYWdlZBJjCgxzZWxmX21hbmFnZWQYCSABKAsyOS5nb29nbGUuY2xvdWQubmV0
d29ya3NlcnZpY2VzLnYxLkFnZW50R2F0ZXdheS5TZWxmTWFuYWdlZEID4EEBSABSC3NlbGZN
YW5hZ2VkEhcKBG5hbWUYASABKAlCA+BBCFIEbmFtZRJACgtjcmVhdGVfdGltZRgCIAEoCzIa
Lmdvb2dsZS5wcm90b2J1Zi5UaW1lc3RhbXBCA+BBA1IKY3JlYXRlVGltZRJACgt1cGRhdGVf
dGltZRgDIAEoCzIaLmdvb2dsZS5wcm90b2J1Zi5UaW1lc3RhbXBCA+BBA1IKdXBkYXRlVGlt
ZRJWCgZsYWJlbHMYBCADKAsyOS5nb29nbGUuY2xvdWQubmV0d29ya3NlcnZpY2VzLnYxLkFn
ZW50R2F0ZXdheS5MYWJlbHNFbnRyeUID4EEBUgZsYWJlbHMSJQoLZGVzY3JpcHRpb24YBSAB
KAlCA+BBAVILZGVzY3JpcHRpb24SFwoEZXRhZxgGIAEoCUID4EEBUgRldGFnElsKCXByb3Rv
Y29scxgMIAMoDjI2Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VydmljZXMudjEuQWdlbnRHYXRl
d2F5LlByb3RvY29sQgUYAeBBAVIJcHJvdG9jb2xzEiMKCnJlZ2lzdHJpZXMYDSADKAlCA+BB
AVIKcmVnaXN0cmllcxJnCg5uZXR3b3JrX2NvbmZpZxgKIAEoCzI7Lmdvb2dsZS5jbG91ZC5u
ZXR3b3Jrc2VydmljZXMudjEuQWdlbnRHYXRld2F5Lk5ldHdvcmtDb25maWdCA+BBAVINbmV0
d29ya0NvbmZpZxJ3ChJhZ2VudF9nYXRld2F5X2NhcmQYCyABKAsyRC5nb29nbGUuY2xvdWQu
bmV0d29ya3NlcnZpY2VzLnYxLkFnZW50R2F0ZXdheS5BZ2VudEdhdGV3YXlPdXRwdXRDYXJk
QgPgQQNSEGFnZW50R2F0ZXdheUNhcmQa/wEKDUdvb2dsZU1hbmFnZWQShQEKFGdvdmVybmVk
X2FjY2Vzc19wYXRoGAEgASgOMk4uZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZXJ2aWNlcy52MS5B
Z2VudEdhdGV3YXkuR29vZ2xlTWFuYWdlZC5Hb3Zlcm5lZEFjY2Vzc1BhdGhCA+BBAVISZ292
ZXJuZWRBY2Nlc3NQYXRoImYKEkdvdmVybmVkQWNjZXNzUGF0aBIkCiBHT1ZFUk5FRF9BQ0NF
U1NfUEFUSF9VTlNQRUNJRklFRBAAEhUKEUFHRU5UX1RPX0FOWVdIRVJFEAESEwoPQ0xJRU5U
X1RPX0FHRU5UEAIaawoLU2VsZk1hbmFnZWQSLAoMcmVzb3VyY2VfdXJpGAEgASgJQgngQQH6
QQMKASpSC3Jlc291cmNlVXJpEi4KDXJlc291cmNlX3VyaXMYAiADKAlCCeBBAfpBAwoBKlIM
cmVzb3VyY2VVcmlzGpYFCg1OZXR3b3JrQ29uZmlnEl8KBmVncmVzcxgBIAEoCzJCLmdvb2ds
ZS5jbG91ZC5uZXR3b3Jrc2VydmljZXMudjEuQWdlbnRHYXRld2F5Lk5ldHdvcmtDb25maWcu
RWdyZXNzQgPgQQFSBmVncmVzcxJ/ChJkbnNfcGVlcmluZ19jb25maWcYAiABKAsyTC5nb29n
bGUuY2xvdWQubmV0d29ya3NlcnZpY2VzLnYxLkFnZW50R2F0ZXdheS5OZXR3b3JrQ29uZmln
LkRuc1BlZXJpbmdDb25maWdCA+BBAVIQZG5zUGVlcmluZ0NvbmZpZxrzAQoGRWdyZXNzEjIK
Em5ldHdvcmtfYXR0YWNobWVudBgBIAEoCUID4EEBUhFuZXR3b3JrQXR0YWNobWVudBJ2Cgx0
cnVzdF9jb25maWcYAiABKAsyTi5nb29nbGUuY2xvdWQubmV0d29ya3NlcnZpY2VzLnYxLkFn
ZW50R2F0ZXdheS5OZXR3b3JrQ29uZmlnLkVncmVzcy5UcnVzdENvbmZpZ0ID4EEBUgt0cnVz
dENvbmZpZxo9CgtUcnVzdENvbmZpZxIuChBwZW1fY2VydGlmaWNhdGVzGAEgAygJQgPgQQJS
D3BlbUNlcnRpZmljYXRlcxqsAQoQRG5zUGVlcmluZ0NvbmZpZxIdCgdkb21haW5zGAEgAygJ
QgPgQQJSB2RvbWFpbnMSKgoOdGFyZ2V0X3Byb2plY3QYAiABKAlCA+BBAlINdGFyZ2V0UHJv
amVjdBJNCg50YXJnZXRfbmV0d29yaxgDIAEoCUIm4EEC+kEgCh5jb21wdXRlLmdvb2dsZWFw
aXMuY29tL05ldHdvcmtSDXRhcmdldE5ldHdvcmsaxgEKFkFnZW50R2F0ZXdheU91dHB1dENh
cmQSKAoNbXRsc19lbmRwb2ludBgBIAEoCUID4EEDUgxtdGxzRW5kcG9pbnQSMAoRcm9vdF9j
ZXJ0aWZpY2F0ZXMYBSADKAlCA+BBA1IQcm9vdENlcnRpZmljYXRlcxJQCiJzZXJ2aWNlX2V4
dGVuc2lvbnNfc2VydmljZV9hY2NvdW50GAQgASgJQgPgQQNSH3NlcnZpY2VFeHRlbnNpb25z
U2VydmljZUFjY291bnQaOQoLTGFiZWxzRW50cnkSEAoDa2V5GAEgASgJUgNrZXkSFAoFdmFs
dWUYAiABKAlSBXZhbHVlOgI4ASItCghQcm90b2NvbBIYChRQUk9UT0NPTF9VTlNQRUNJRklF
RBAAEgcKA01DUBABOpUB6kGRAQorbmV0d29ya3NlcnZpY2VzLmdvb2dsZWFwaXMuY29tL0Fn
ZW50R2F0ZXdheRJFcHJvamVjdHMve3Byb2plY3R9L2xvY2F0aW9ucy97bG9jYXRpb259L2Fn
ZW50R2F0ZXdheXMve2FnZW50X2dhdGV3YXl9Kg1hZ2VudEdhdGV3YXlzMgxhZ2VudEdhdGV3
YXlCEQoPZGVwbG95bWVudF9tb2RlIugBChhMaXN0QWdlbnRHYXRld2F5c1JlcXVlc3QSSwoG
cGFyZW50GAEgASgJQjPgQQL6QS0SK25ldHdvcmtzZXJ2aWNlcy5nb29nbGVhcGlzLmNvbS9B
Z2VudEdhdGV3YXlSBnBhcmVudBIgCglwYWdlX3NpemUYAiABKAVCA+BBAVIIcGFnZVNpemUS
IgoKcGFnZV90b2tlbhgDIAEoCUID4EEBUglwYWdlVG9rZW4SOQoWcmV0dXJuX3BhcnRpYWxf
c3VjY2VzcxgEIAEoCEID4EEBUhRyZXR1cm5QYXJ0aWFsU3VjY2VzcyK7AQoZTGlzdEFnZW50
R2F0ZXdheXNSZXNwb25zZRJUCg5hZ2VudF9nYXRld2F5cxgBIAMoCzItLmdvb2dsZS5jbG91
ZC5uZXR3b3Jrc2VydmljZXMudjEuQWdlbnRHYXRld2F5Ug1hZ2VudEdhdGV3YXlzEiYKD25l
eHRfcGFnZV90b2tlbhgCIAEoCVINbmV4dFBhZ2VUb2tlbhIgCgt1bnJlYWNoYWJsZRgDIAMo
CVILdW5yZWFjaGFibGUiYQoWR2V0QWdlbnRHYXRld2F5UmVxdWVzdBJHCgRuYW1lGAEgASgJ
QjPgQQL6QS0KK25ldHdvcmtzZXJ2aWNlcy5nb29nbGVhcGlzLmNvbS9BZ2VudEdhdGV3YXlS
BG5hbWUi8AEKGUNyZWF0ZUFnZW50R2F0ZXdheVJlcXVlc3QSSwoGcGFyZW50GAEgASgJQjPg
QQL6QS0SK25ldHdvcmtzZXJ2aWNlcy5nb29nbGVhcGlzLmNvbS9BZ2VudEdhdGV3YXlSBnBh
cmVudBItChBhZ2VudF9nYXRld2F5X2lkGAIgASgJQgPgQQJSDmFnZW50R2F0ZXdheUlkElcK
DWFnZW50X2dhdGV3YXkYAyABKAsyLS5nb29nbGUuY2xvdWQubmV0d29ya3NlcnZpY2VzLnYx
LkFnZW50R2F0ZXdheUID4EECUgxhZ2VudEdhdGV3YXkitgEKGVVwZGF0ZUFnZW50R2F0ZXdh
eVJlcXVlc3QSQAoLdXBkYXRlX21hc2sYASABKAsyGi5nb29nbGUucHJvdG9idWYuRmllbGRN
YXNrQgPgQQFSCnVwZGF0ZU1hc2sSVwoNYWdlbnRfZ2F0ZXdheRgCIAEoCzItLmdvb2dsZS5j
bG91ZC5uZXR3b3Jrc2VydmljZXMudjEuQWdlbnRHYXRld2F5QgPgQQJSDGFnZW50R2F0ZXdh
eSJ9ChlEZWxldGVBZ2VudEdhdGV3YXlSZXF1ZXN0EkcKBG5hbWUYASABKAlCM+BBAvpBLQor
bmV0d29ya3NlcnZpY2VzLmdvb2dsZWFwaXMuY29tL0FnZW50R2F0ZXdheVIEbmFtZRIXCgRl
dGFnGAIgASgJQgPgQQFSBGV0YWdC8gEKI2NvbS5nb29nbGUuY2xvdWQubmV0d29ya3NlcnZp
Y2VzLnYxQhFBZ2VudEdhdGV3YXlQcm90b1ABWk1jbG91ZC5nb29nbGUuY29tL2dvL25ldHdv
cmtzZXJ2aWNlcy9hcGl2MS9uZXR3b3Jrc2VydmljZXNwYjtuZXR3b3Jrc2VydmljZXNwYqoC
H0dvb2dsZS5DbG91ZC5OZXR3b3JrU2VydmljZXMuVjHKAh9Hb29nbGVcQ2xvdWRcTmV0d29y
a1NlcnZpY2VzXFYx6gIiR29vZ2xlOjpDbG91ZDo6TmV0d29ya1NlcnZpY2VzOjpWMUrOWQoH
EgUOALICAQq8BAoBDBIDDgASMrEEIENvcHlyaWdodCAyMDI2IEdvb2dsZSBMTEMKCiBMaWNl
bnNlZCB1bmRlciB0aGUgQXBhY2hlIExpY2Vuc2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vu
c2UiKTsKIHlvdSBtYXkgbm90IHVzZSB0aGlzIGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ug
d2l0aCB0aGUgTGljZW5zZS4KIFlvdSBtYXkgb2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5z
ZSBhdAoKICAgICBodHRwOi8vd3d3LmFwYWNoZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAK
CiBVbmxlc3MgcmVxdWlyZWQgYnkgYXBwbGljYWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdy
aXRpbmcsIHNvZnR3YXJlCiBkaXN0cmlidXRlZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0
cmlidXRlZCBvbiBhbiAiQVMgSVMiIEJBU0lTLAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENP
TkRJVElPTlMgT0YgQU5ZIEtJTkQsIGVpdGhlciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUg
dGhlIExpY2Vuc2UgZm9yIHRoZSBzcGVjaWZpYyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlz
c2lvbnMgYW5kCiBsaW1pdGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAAKAoJ
CgIDABIDEgApCgkKAgMBEgMTACMKCQoCAwISAxQAKgoJCgIDAxIDFQApCggKAQgSAxcAPAoJ
CgIIJRIDFwA8CggKAQgSAxgAZAoJCgIICxIDGABkCggKAQgSAxkAIgoJCgIIChIDGQAiCggK
AQgSAxoAMgoJCgIICBIDGgAyCggKAQgSAxsAPAoJCgIIARIDGwA8CggKAQgSAxwAPAoJCgII
KRIDHAA8CggKAQgSAx0AOwoJCgIILRIDHQA7CkIKAgQAEgUgAM4BARo1IEFnZW50R2F0ZXdh
eSByZXByZXNlbnRzIHRoZSBhZ2VudCBnYXRld2F5IHJlc291cmNlLgoKCgoDBAABEgMgCBQK
CwoDBAAHEgQhAiYECg0KBQQAB50IEgQhAiYECogBCgQEAAMAEgQqAjoDGnogQ29uZmlndXJh
dGlvbiBmb3IgR29vZ2xlIE1hbmFnZWQgZGVwbG95bWVudCBtb2RlLgogUHJveHkgaXMgb3Jj
aGVzdHJhdGVkIGFuZCBtYW5hZ2VkIGJ5IEdvb2dsZUNsb3VkIGluIGEgdGVuYW50IHByb2pl
Y3QuCgoMCgUEAAMAARIDKgoXCksKBgQAAwAEABIELAQ1BRo7IEdvdmVybmVkQWNjZXNzUGF0
aCBkZWZpbmVzIHRoZSB0eXBlIG9mIGFjY2VzcyB0byBwcm90ZWN0LgoKDgoHBAADAAQAARID
LAkbCjkKCAQAAwAEAAIAEgMuBisaKCBHb3Zlcm5lZCBhY2Nlc3MgcGF0aCBpcyBub3Qgc3Bl
Y2lmaWVkLgoKEAoJBAADAAQAAgABEgMuBiYKEAoJBAADAAQAAgACEgMuKSoKOwoIBAADAAQA
AgESAzEGHBoqIEdvdmVybiBhZ2VudCBjb25lY3Rpb25zIHRvIGRlc3RpbmF0aW9ucy4KChAK
CQQAAwAEAAIBARIDMQYXChAKCQQAAwAEAAIBAhIDMRobCjcKCAQAAwAEAAICEgM0BhoaJiBQ
cm90ZWN0IGNvbm5lY3Rpb24gdG8gQWdlbnQgb3IgVG9vbC4KChAKCQQAAwAEAAICARIDNAYV
ChAKCQQAAwAEAAICAhIDNBgZCjwKBgQAAwACABIEOAQ5MRosIE9wdGlvbmFsLiBPcGVyYXRp
bmcgTW9kZSBvZiBBZ2VudCBHYXRld2F5LgoKDgoHBAADAAIABhIDOAQWCg4KBwQAAwACAAES
AzgXKwoOCgcEAAMAAgADEgM4Li8KDgoHBAADAAIACBIDOQgwChEKCgQAAwACAAicCAASAzkJ
LwqFAQoEBAADARIEPgJNAxp3IENvbmZpZ3VyYXRpb24gZm9yIFNlbGYgTWFuYWdlZCBkZXBs
b3ltZW50IG1vZGUuCiBBdHRhY2ggdG8gZXhpc3RpbmcgQXBwbGljYXRpb24gTG9hZCBCYWxh
bmNlcnMgb3IgU2VjdXJlIFdlYiBQcm94aWVzLgoKDAoFBAADAQESAz4KFQpiCgYEAAMBAgAS
BEEERAYaUiBPcHRpb25hbC4gQSBzdXBwb3J0ZWQgR29vZ2xlIENsb3VkIG5ldHdvcmtpbmcg
cHJveHkgaW4gdGhlIFByb2plY3QgYW5kCiBMb2NhdGlvbgoKDgoHBAADAQIABRIDQQQKCg4K
BwQAAwECAAESA0ELFwoOCgcEAAMBAgADEgNBGhsKDwoHBAADAQIACBIEQRxEBQoRCgoEAAMB
AgAInAgAEgNCBiwKEAoJBAADAQIACJ8IEgNDBjUKpAEKBgQAAwECARIESQRMBhqTASBPcHRp
b25hbC4gTGlzdCBvZiBzdXBwb3J0ZWQgR29vZ2xlIENsb3VkIG5ldHdvcmtpbmcgcHJveGll
cyBpbiB0aGUgUHJvamVjdCBhbmQKIExvY2F0aW9uLgogcmVzb3VyY2VfdXJpcyBpcyBtdXR1
YWxseSBleGNsdXNpdmUgd2l0aCByZXNvdXJjZV91cmkuCgoOCgcEAAMBAgEEEgNJBAwKDgoH
BAADAQIBBRIDSQ0TCg4KBwQAAwECAQESA0kUIQoOCgcEAAMBAgEDEgNJJCUKDwoHBAADAQIB
CBIESSZMBQoRCgoEAAMBAgEInAgAEgNKBiwKEAoJBAADAQIBCJ8IEgNLBjUKVAoEBAADAhIF
UAKAAQMaRSBOZXR3b3JrQ29uZmlnIGNvbnRhaW5zIG5ldHdvcmsgY29uZmlndXJhdGlvbnMg
Zm9yIHRoZSBBZ2VudEdhdGV3YXkuCgoMCgUEAAMCARIDUAoXCioKBgQAAwIDABIEUgRgBRoa
IENvbmZpZ3VyYXRpb24gZm9yIEVncmVzcwoKDgoHBAADAgMAARIDUgwSCksKCAQAAwIDAAMA
EgRUBlkHGjkgVHJ1c3RDb25maWcgZGVmaW5lcyB0aGUgdHJ1c3QgY29uZmlndXJhdGlvbiBm
b3IgZWdyZXNzLgoKEAoJBAADAgMAAwABEgNUDhkKnQEKCgQAAwIDAAMAAgASBFcIWDUaiAEg
UmVxdWlyZWQuIFBFTSBlbmNvZGVkIHJvb3QgY2VydGlmaWNhdGVzIHVzZWQgdG8gdmFsaWRh
dGUgdGhlIGlkZW50aXR5CiBvZiB0aGUgdXBzdHJlYW0gc2VydmVycy9kZXN0aW5hdGlvbnMg
ZHVyaW5nIGVncmVzcyBjb25uZWN0aW9ucy4KChIKCwQAAwIDAAMAAgAEEgNXCBAKEgoLBAAD
AgMAAwACAAUSA1cRFwoSCgsEAAMCAwADAAIAARIDVxgoChIKCwQAAwIDAAMAAgADEgNXKywK
EgoLBAADAgMAAwACAAgSA1gMNAoVCg4EAAMCAwADAAIACJwIABIDWA0zCkgKCAQAAwIDAAIA
EgNcBk0aNyBPcHRpb25hbC4gVGhlIFVSSSBvZiB0aGUgTmV0d29yayBBdHRhY2htZW50IHJl
c291cmNlLgoKEAoJBAADAgMAAgAFEgNcBgwKEAoJBAADAgMAAgABEgNcDR8KEAoJBAADAgMA
AgADEgNcIiMKEAoJBAADAgMAAgAIEgNcJEwKEwoMBAADAgMAAgAInAgAEgNcJUsKVAoIBAAD
AgMAAgESA18GTBpDIE9wdGlvbmFsLiBUcnVzdENvbmZpZyBkZWZpbmVzIHRoZSB0cnVzdCBj
b25maWd1cmF0aW9uIGZvciBlZ3Jlc3MuCgoQCgkEAAMCAwACAQYSA18GEQoQCgkEAAMCAwAC
AQESA18SHgoQCgkEAAMCAwACAQMSA18hIgoQCgkEAAMCAwACAQgSA18jSwoTCgwEAAMCAwAC
AQicCAASA18kSgo+CgYEAAMCAwESBGMEdgUaLiBETlMgcGVlcmluZyBjb25maWcgZm9yIHRo
ZSB1c2VyIFZQQyBuZXR3b3JrLgoKDgoHBAADAgMBARIDYwwcCmsKCAQAAwIDAQIAEgNmBksa
WiBSZXF1aXJlZC4gRG9tYWluIG5hbWVzIGZvciB3aGljaCBETlMgcXVlcmllcyBzaG91bGQg
YmUgZm9yd2FyZGVkIHRvIHRoZQogdGFyZ2V0IG5ldHdvcmsuCgoQCgkEAAMCAwECAAQSA2YG
DgoQCgkEAAMCAwECAAUSA2YPFQoQCgkEAAMCAwECAAESA2YWHQoQCgkEAAMCAwECAAMSA2Yg
IQoQCgkEAAMCAwECAAgSA2YiSgoTCgwEAAMCAwECAAicCAASA2YjSQqyAQoIBAADAgMBAgES
A2sGSRqgASBSZXF1aXJlZC4gVGFyZ2V0IHByb2plY3QgSUQgdG8gd2hpY2ggRE5TIHF1ZXJp
ZXMgc2hvdWxkIGJlIGZvcndhcmRlZAogdG8uIFRoaXMgY2FuIGJlIHRoZSBzYW1lIHByb2pl
Y3QgdGhhdCBjb250YWlucyB0aGUgQWdlbnRHYXRld2F5IG9yIGEKIGRpZmZlcmVudCBwcm9q
ZWN0LgoKEAoJBAADAgMBAgEFEgNrBgwKEAoJBAADAgMBAgEBEgNrDRsKEAoJBAADAgMBAgED
EgNrHh8KEAoJBAADAgMBAgEIEgNrIEgKEwoMBAADAgMBAgEInAgAEgNrIUcKtQEKCAQAAwID
AQICEgRwBnUIGqIBIFJlcXVpcmVkLiBUYXJnZXQgbmV0d29yayBpbiAndGFyZ2V0IHByb2pl
Y3QnIHRvIHdoaWNoIEROUyBxdWVyaWVzCiBzaG91bGQgYmUgZm9yd2FyZGVkIHRvLiBNdXN0
IGJlIGluIGZvcm1hdCBvZgogYHByb2plY3RzL3twcm9qZWN0fS9nbG9iYWwvbmV0d29ya3Mv
e25ldHdvcmt9YC4KChAKCQQAAwIDAQICBRIDcAYMChAKCQQAAwIDAQICARIDcA0bChAKCQQA
AwIDAQICAxIDcB4fChEKCQQAAwIDAQICCBIEcCB1BwoTCgwEAAMCAwECAgicCAASA3EILgoT
CgsEAAMCAwECAgifCBIEcgh0CQp0CgYEAAMCAgASA3oEPxplIE9wdGlvbmFsLiBPcHRpb25h
bCBQU0MtSW50ZXJmYWNlIG5ldHdvcmsgYXR0YWNobWVudCBmb3IgY29ubmVjdGl2aXR5IHRv
CiB5b3VyIHByaXZhdGUgVlBDcyBuZXR3b3JrLgoKDgoHBAADAgIABhIDegQKCg4KBwQAAwIC
AAESA3oLEQoOCgcEAAMCAgADEgN6FBUKDgoHBAADAgIACBIDehY+ChEKCgQAAwICAAicCAAS
A3oXPQptCgYEAAMCAgESBH4EfzEaXSBPcHRpb25hbC4gT3B0aW9uYWwgRE5TIHBlZXJpbmcg
Y29uZmlndXJhdGlvbiBmb3IgY29ubmVjdGl2aXR5IHRvIHlvdXIKIHByaXZhdGUgVlBDIG5l
dHdvcmsuCgoOCgcEAAMCAgEGEgN+BBQKDgoHBAADAgIBARIDfhUnCg4KBwQAAwICAQMSA34q
KwoOCgcEAAMCAgEIEgN/CDAKEQoKBAADAgIBCJwIABIDfwkvClIKBAQAAwMSBoMBAo4BAxpC
IEFnZW50R2F0ZXdheU91dHB1dENhcmQgY29udGFpbnMgaW5mb3JtYXRpb25hbCBvdXRwdXQt
b25seSBmaWVsZHMKCg0KBQQAAwMBEgSDAQogCk4KBgQAAwMCABIEhQEESRo+IE91dHB1dCBv
bmx5LiBtVExTIEVuZHBvaW50IGFzc29jaWF0ZWQgd2l0aCB0aGlzIEFnZW50R2F0ZXdheQoK
DwoHBAADAwIABRIEhQEECgoPCgcEAAMDAgABEgSFAQsYCg8KBwQAAwMCAAMSBIUBGxwKDwoH
BAADAwIACBIEhQEdSAoSCgoEAAMDAgAInAgAEgSFAR5HClsKBgQAAwMCARIGiAEEiQE0Gkkg
T3V0cHV0IG9ubHkuIFJvb3QgQ2VydGlmaWNhdGVzIGZvciBBZ2VudHMgdG8gdmFsaWRhdGUg
dGhpcyBBZ2VudEdhdGV3YXkKCg8KBwQAAwMCAQQSBIgBBAwKDwoHBAADAwIBBRIEiAENEwoP
CgcEAAMDAgEBEgSIARQlCg8KBwQAAwMCAQMSBIgBKCkKDwoHBAADAwIBCBIEiQEIMwoSCgoE
AAMDAgEInAgAEgSJAQkyClcKBgQAAwMCAhIGjAEEjQE0GkUgT3V0cHV0IG9ubHkuIFNlcnZp
Y2UgQWNjb3VudCB1c2VkIGJ5IFNlcnZpY2UgRXh0ZW5zaW9ucyB0byBvcGVyYXRlLgoKDwoH
BAADAwICBRIEjAEECgoPCgcEAAMDAgIBEgSMAQstCg8KBwQAAwMCAgMSBIwBMDEKDwoHBAAD
AwICCBIEjQEIMwoSCgoEAAMDAgIInAgAEgSNAQkyCjIKBAQABAASBpEBApcBAxoiIEVudW1z
IG9mIGFsbCBzdXBwb3J0ZWQgcHJvdG9jb2xzCgoNCgUEAAQAARIEkQEHDwonCgYEAAQAAgAS
BJMBBB0aFyBVbnNwZWNpZmllZCBwcm90b2NvbC4KCg8KBwQABAACAAESBJMBBBgKDwoHBAAE
AAIAAhIEkwEbHAoxCgYEAAQAAgESBJYBBAwaISBNZXNzYWdlIENvbnRyb2wgUGxhbmUgcHJv
dG9jb2wuCgoPCgcEAAQAAgEBEgSWAQQHCg8KBwQABAACAQISBJYBCgsKbwoEBAAIABIGmwEC
owEDGl8gRGVwbG95bWVudCBtb2RlIG9mIHRoZSBuZXR3b3JrIHByb3h5LiBFeGFjdGx5IG9u
ZSBvZiB0aGUgZmllbGRzIGluIHRoaXMKIGBvbmVvZmAgbXVzdCBiZSBzZXQuCgoNCgUEAAgA
ARIEmwEIFwpgCgQEAAIAEgSeAQROGlIgT3B0aW9uYWwuIFByb3h5IGlzIG9yY2hlc3RyYXRl
ZCBhbmQgbWFuYWdlZCBieSBHb29nbGVDbG91ZCBpbiBhIHRlbmFudAogcHJvamVjdC4KCg0K
BQQAAgAGEgSeAQQRCg0KBQQAAgABEgSeARIgCg0KBQQAAgADEgSeASMkCg0KBQQAAgAIEgSe
ASVNChAKCAQAAgAInAgAEgSeASZMCl8KBAQAAgESBKIBBEoaUSBPcHRpb25hbC4gQXR0YWNo
IHRvIGV4aXN0aW5nIEFwcGxpY2F0aW9uIExvYWQgQmFsYW5jZXJzIG9yIFNlY3VyZSBXZWIK
IFByb3hpZXMuCgoNCgUEAAIBBhIEogEEDwoNCgUEAAIBARIEogEQHAoNCgUEAAIBAxIEogEf
IAoNCgUEAAIBCBIEogEhSQoQCggEAAIBCJwIABIEogEiSAqKAQoEBAACAhIEpwECPRp8IElk
ZW50aWZpZXIuIE5hbWUgb2YgdGhlIEFnZW50R2F0ZXdheSByZXNvdXJjZS4gSXQgbWF0Y2hl
cyBwYXR0ZXJuCiBgcHJvamVjdHMvKi9sb2NhdGlvbnMvKi9hZ2VudEdhdGV3YXlzLzxhZ2Vu
dF9nYXRld2F5PmAuCgoNCgUEAAICBRIEpwECCAoNCgUEAAICARIEpwEJDQoNCgUEAAICAxIE
pwEQEQoNCgUEAAICCBIEpwESPAoQCggEAAICCJwIABIEpwETOwpLCgQEAAIDEgaqAQKrATIa
OyBPdXRwdXQgb25seS4gVGhlIHRpbWVzdGFtcCB3aGVuIHRoZSByZXNvdXJjZSB3YXMgY3Jl
YXRlZC4KCg0KBQQAAgMGEgSqAQIbCg0KBQQAAgMBEgSqARwnCg0KBQQAAgMDEgSqASorCg0K
BQQAAgMIEgSrAQYxChAKCAQAAgMInAgAEgSrAQcwCksKBAQAAgQSBq4BAq8BMho7IE91dHB1
dCBvbmx5LiBUaGUgdGltZXN0YW1wIHdoZW4gdGhlIHJlc291cmNlIHdhcyB1cGRhdGVkLgoK
DQoFBAACBAYSBK4BAhsKDQoFBAACBAESBK4BHCcKDQoFBAACBAMSBK4BKisKDQoFBAACBAgS
BK8BBjEKEAoIBAACBAicCAASBK8BBzAKVgoEBAACBRIEsgECShpIIE9wdGlvbmFsLiBTZXQg
b2YgbGFiZWwgdGFncyBhc3NvY2lhdGVkIHdpdGggdGhlIEFnZW50R2F0ZXdheSByZXNvdXJj
ZS4KCg0KBQQAAgUGEgSyAQIVCg0KBQQAAgUBEgSyARYcCg0KBQQAAgUDEgSyAR8gCg0KBQQA
AgUIEgSyASFJChAKCAQAAgUInAgAEgSyASJICl8KBAQAAgYSBLYBAkIaUSBPcHRpb25hbC4g
QSBmcmVlLXRleHQgZGVzY3JpcHRpb24gb2YgdGhlIHJlc291cmNlLiBNYXggbGVuZ3RoIDEw
MjQKIGNoYXJhY3RlcnMuCgoNCgUEAAIGBRIEtgECCAoNCgUEAAIGARIEtgEJFAoNCgUEAAIG
AxIEtgEXGAoNCgUEAAIGCBIEtgEZQQoQCggEAAIGCJwIABIEtgEaQArQAQoEBAACBxIEvAEC
OxrBASBPcHRpb25hbC4gRXRhZyBvZiB0aGUgcmVzb3VyY2UuCiBJZiB0aGlzIGlzIHByb3Zp
ZGVkLCBpdCBtdXN0IG1hdGNoIHRoZSBzZXJ2ZXIncyBldGFnLiBJZiB0aGUgcHJvdmlkZWQg
ZXRhZwogZG9lcyBub3QgbWF0Y2ggdGhlIHNlcnZlcidzIGV0YWcsIHRoZSByZXF1ZXN0IHdp
bGwgZmFpbCB3aXRoIGEgNDA5IEFCT1JURUQKIGVycm9yLgoKDQoFBAACBwUSBLwBAggKDQoF
BAACBwESBLwBCQ0KDQoFBAACBwMSBLwBEBEKDQoFBAACBwgSBLwBEjoKEAoIBAACBwicCAAS
BLwBEzkKJwoEBAACCBIGvwECwAFCGhcgT3B0aW9uYWwuIERlcHJlY2F0ZWQuCgoNCgUEAAII
BBIEvwECCgoNCgUEAAIIBhIEvwELEwoNCgUEAAIIARIEvwEUHQoNCgUEAAIIAxIEvwEgIgoN
CgUEAAIICBIEwAEGQQoOCgYEAAIICAMSBMABBxgKEAoIBAACCAicCAASBMABGkAKlQIKBAQA
AgkSBMYBAksahgIgT3B0aW9uYWwuIEEgbGlzdCBvZiBBZ2VudCByZWdpc3RyaWVzIGNvbnRh
aW5pbmcgdGhlIGFnZW50cywgTUNQIHNlcnZlcnMgYW5kCiB0b29scyBnb3Zlcm5lZCBieSB0
aGUgQWdlbnQgR2F0ZXdheS4gTm90ZTogQ3VycmVudGx5IGxpbWl0ZWQgdG8KIHByb2plY3Qt
c2NvcGVkIHJlZ2lzdHJpZXMgTXVzdCBiZSBvZiBmb3JtYXQKIGAvL2FnZW50cmVnaXN0cnku
Z29vZ2xlYXBpcy5jb20vcHJvamVjdHMve3Byb2plY3R9L2xvY2F0aW9ucy97bG9jYXRpb259
L2AKCg0KBQQAAgkEEgTGAQIKCg0KBQQAAgkFEgTGAQsRCg0KBQQAAgkBEgTGARIcCg0KBQQA
AgkDEgTGAR8hCg0KBQQAAgkIEgTGASJKChAKCAQAAgkInAgAEgTGASNJCkUKBAQAAgoSBMkB
Ak0aNyBPcHRpb25hbC4gTmV0d29yayBjb25maWd1cmF0aW9uIGZvciB0aGUgQWdlbnRHYXRl
d2F5LgoKDQoFBAACCgYSBMkBAg8KDQoFBAACCgESBMkBEB4KDQoFBAACCgMSBMkBISMKDQoF
BAACCggSBMkBJEwKEAoIBAACCgicCAASBMkBJUsKRQoEBAACCxIGzAECzQEyGjUgT3V0cHV0
IG9ubHkuIEZpZWxkIGZvciBwb3B1bGF0ZWQgQWdlbnRHYXRld2F5IGNhcmQuCgoNCgUEAAIL
BhIEzAECGAoNCgUEAAILARIEzAEZKwoNCgUEAAILAxIEzAEuMAoNCgUEAAILCBIEzQEGMQoQ
CggEAAILCJwIABIEzQEHMAo/CgIEARIG0QEA5wEBGjEgUmVxdWVzdCB1c2VkIHdpdGggdGhl
IExpc3RBZ2VudEdhdGV3YXlzIG1ldGhvZC4KCgsKAwQBARIE0QEIIAqXAQoEBAECABIG1AEC
2QEEGoYBIFJlcXVpcmVkLiBUaGUgcHJvamVjdCBhbmQgbG9jYXRpb24gZnJvbSB3aGljaCB0
aGUgQWdlbnRHYXRld2F5cyBzaG91bGQgYmUKIGxpc3RlZCwgc3BlY2lmaWVkIGluIHRoZSBm
b3JtYXQgYHByb2plY3RzLyovbG9jYXRpb25zLypgLgoKDQoFBAECAAUSBNQBAggKDQoFBAEC
AAESBNQBCQ8KDQoFBAECAAMSBNQBEhMKDwoFBAECAAgSBtQBFNkBAwoQCggEAQIACJwIABIE
1QEEKgoRCgcEAQIACJ8IEgbWAQTYAQUKTQoEBAECARIE3AECPxo/IE9wdGlvbmFsLiBNYXhp
bXVtIG51bWJlciBvZiBBZ2VudEdhdGV3YXlzIHRvIHJldHVybiBwZXIgY2FsbC4KCg0KBQQB
AgEFEgTcAQIHCg0KBQQBAgEBEgTcAQgRCg0KBQQBAgEDEgTcARQVCg0KBQQBAgEIEgTcARY+
ChAKCAQBAgEInAgAEgTcARc9CtsBCgQEAQICEgThAQJBGswBIE9wdGlvbmFsLiBUaGUgdmFs
dWUgcmV0dXJuZWQgYnkgdGhlIGxhc3QgYExpc3RBZ2VudEdhdGV3YXlzUmVzcG9uc2VgCiBJ
bmRpY2F0ZXMgdGhhdCB0aGlzIGlzIGEgY29udGludWF0aW9uIG9mIGEgcHJpb3IgYExpc3RB
Z2VudEdhdGV3YXlzYAogY2FsbCwgYW5kIHRoYXQgdGhlIHN5c3RlbSBzaG91bGQgcmV0dXJu
IHRoZSBuZXh0IHBhZ2Ugb2YgZGF0YS4KCg0KBQQBAgIFEgThAQIICg0KBQQBAgIBEgThAQkT
Cg0KBQQBAgIDEgThARYXCg0KBQQBAgIIEgThARhAChAKCAQBAgIInAgAEgThARk/CssBCgQE
AQIDEgTmAQJLGrwBIE9wdGlvbmFsLiBJZiB0cnVlLCBhbGxvdyBwYXJ0aWFsIHJlc3BvbnNl
cyBmb3IgbXVsdGktcmVnaW9uYWwgQWdncmVnYXRlZAogTGlzdCByZXF1ZXN0cy4gT3RoZXJ3
aXNlIGlmIG9uZSBvZiB0aGUgbG9jYXRpb25zIGlzIGRvd24gb3IgdW5yZWFjaGFibGUsCiB0
aGUgQWdncmVnYXRlZCBMaXN0IHJlcXVlc3Qgd2lsbCBmYWlsLgoKDQoFBAECAwUSBOYBAgYK
DQoFBAECAwESBOYBBx0KDQoFBAECAwMSBOYBICEKDQoFBAECAwgSBOYBIkoKEAoIBAECAwic
CAASBOYBI0kKQgoCBAISBuoBAPcBARo0IFJlc3BvbnNlIHJldHVybmVkIGJ5IHRoZSBMaXN0
QWdlbnRHYXRld2F5cyBtZXRob2QuCgoLCgMEAgESBOoBCCEKLwoEBAICABIE7AECKxohIExp
c3Qgb2YgQWdlbnRHYXRld2F5IHJlc291cmNlcy4KCg0KBQQCAgAEEgTsAQIKCg0KBQQCAgAG
EgTsAQsXCg0KBQQCAgABEgTsARgmCg0KBQQCAgADEgTsASkqCukBCgQEAgIBEgTxAQIdGtoB
IElmIHRoZXJlIG1pZ2h0IGJlIG1vcmUgcmVzdWx0cyB0aGFuIHRob3NlIGFwcGVhcmluZyBp
biB0aGlzIHJlc3BvbnNlLCB0aGVuCiBgbmV4dF9wYWdlX3Rva2VuYCBpcyBpbmNsdWRlZC4g
VG8gZ2V0IHRoZSBuZXh0IHNldCBvZiByZXN1bHRzLCBjYWxsIHRoaXMKIG1ldGhvZCBhZ2Fp
biB1c2luZyB0aGUgdmFsdWUgb2YgYG5leHRfcGFnZV90b2tlbmAgYXMgYHBhZ2VfdG9rZW5g
LgoKDQoFBAICAQUSBPEBAggKDQoFBAICAQESBPEBCRgKDQoFBAICAQMSBPEBGxwKtQEKBAQC
AgISBPYBAiIapgEgVW5yZWFjaGFibGUgcmVzb3VyY2VzLiBQb3B1bGF0ZWQgd2hlbiB0aGUg
cmVxdWVzdCBhdHRlbXB0cyB0byBsaXN0IGFsbAogcmVzb3VyY2VzIGFjcm9zcyBhbGwgc3Vw
cG9ydGVkIGxvY2F0aW9ucywgd2hpbGUgc29tZSBsb2NhdGlvbnMgYXJlCiB0ZW1wb3Jhcmls
eSB1bmF2YWlsYWJsZS4KCg0KBQQCAgIEEgT2AQIKCg0KBQQCAgIFEgT2AQsRCg0KBQQCAgIB
EgT2ARIdCg0KBQQCAgIDEgT2ASAhCjsKAgQDEgb6AQCDAgEaLSBSZXF1ZXN0IHVzZWQgYnkg
dGhlIEdldEFnZW50R2F0ZXdheSBtZXRob2QuCgoLCgMEAwESBPoBCB4KfwoEBAMCABIG/QEC
ggIEGm8gUmVxdWlyZWQuIEEgbmFtZSBvZiB0aGUgQWdlbnRHYXRld2F5IHRvIGdldC4gTXVz
dCBiZSBpbiB0aGUgZm9ybWF0CiBgcHJvamVjdHMvKi9sb2NhdGlvbnMvKi9hZ2VudEdhdGV3
YXlzLypgLgoKDQoFBAMCAAUSBP0BAggKDQoFBAMCAAESBP0BCQ0KDQoFBAMCAAMSBP0BEBEK
DwoFBAMCAAgSBv0BEoICAwoQCggEAwIACJwIABIE/gEEKgoRCgcEAwIACJ8IEgb/AQSBAgUK
PgoCBAQSBoYCAJUCARowIFJlcXVlc3QgdXNlZCBieSB0aGUgQ3JlYXRlQWdlbnRHYXRld2F5
IG1ldGhvZC4KCgsKAwQEARIEhgIIIQp1CgQEBAIAEgaJAgKOAgQaZSBSZXF1aXJlZC4gVGhl
IHBhcmVudCByZXNvdXJjZSBvZiB0aGUgQWdlbnRHYXRld2F5LiBNdXN0IGJlIGluIHRoZQog
Zm9ybWF0IGBwcm9qZWN0cy8qL2xvY2F0aW9ucy8qYC4KCg0KBQQEAgAFEgSJAgIICg0KBQQE
AgABEgSJAgkPCg0KBQQEAgADEgSJAhITCg8KBQQEAgAIEgaJAhSOAgMKEAoIBAQCAAicCAAS
BIoCBCoKEQoHBAQCAAifCBIGiwIEjQIFClAKBAQEAgESBJECAkcaQiBSZXF1aXJlZC4gU2hv
cnQgbmFtZSBvZiB0aGUgQWdlbnRHYXRld2F5IHJlc291cmNlIHRvIGJlIGNyZWF0ZWQuCgoN
CgUEBAIBBRIEkQICCAoNCgUEBAIBARIEkQIJGQoNCgUEBAIBAxIEkQIcHQoNCgUEBAIBCBIE
kQIeRgoQCggEBAIBCJwIABIEkQIfRQo+CgQEBAICEgSUAgJKGjAgUmVxdWlyZWQuIEFnZW50
R2F0ZXdheSByZXNvdXJjZSB0byBiZSBjcmVhdGVkLgoKDQoFBAQCAgYSBJQCAg4KDQoFBAQC
AgESBJQCDxwKDQoFBAQCAgMSBJQCHyAKDQoFBAQCAggSBJQCIUkKEAoIBAQCAgicCAASBJQC
IkgKPgoCBAUSBpgCAKMCARowIFJlcXVlc3QgdXNlZCBieSB0aGUgVXBkYXRlQWdlbnRHYXRl
d2F5IG1ldGhvZC4KCgsKAwQFARIEmAIIIQreAgoEBAUCABIGngICnwIvGs0CIE9wdGlvbmFs
LiBGaWVsZCBtYXNrIGlzIHVzZWQgdG8gc3BlY2lmeSB0aGUgZmllbGRzIHRvIGJlIG92ZXJ3
cml0dGVuIGluIHRoZQogQWdlbnRHYXRld2F5IHJlc291cmNlIGJ5IHRoZSB1cGRhdGUuCiBU
aGUgZmllbGRzIHNwZWNpZmllZCBpbiB0aGUgdXBkYXRlX21hc2sgYXJlIHJlbGF0aXZlIHRv
IHRoZSByZXNvdXJjZSwgbm90CiB0aGUgZnVsbCByZXF1ZXN0LiBBIGZpZWxkIHdpbGwgYmUg
b3ZlcndyaXR0ZW4gaWYgaXQgaXMgaW4gdGhlIG1hc2suIElmIHRoZQogdXNlciBkb2VzIG5v
dCBwcm92aWRlIGEgbWFzayB0aGVuIGFsbCBmaWVsZHMgd2lsbCBiZSBvdmVyd3JpdHRlbi4K
Cg0KBQQFAgAGEgSeAgIbCg0KBQQFAgABEgSeAhwnCg0KBQQFAgADEgSeAiorCg0KBQQFAgAI
EgSfAgYuChAKCAQFAgAInAgAEgSfAgctCjgKBAQFAgESBKICAkoaKiBSZXF1aXJlZC4gVXBk
YXRlZCBBZ2VudEdhdGV3YXkgcmVzb3VyY2UuCgoNCgUEBQIBBhIEogICDgoNCgUEBQIBARIE
ogIPHAoNCgUEBQIBAxIEogIfIAoNCgUEBQIBCBIEogIhSQoQCggEBQIBCJwIABIEogIiSAo+
CgIEBhIGpgIAsgIBGjAgUmVxdWVzdCB1c2VkIGJ5IHRoZSBEZWxldGVBZ2VudEdhdGV3YXkg
bWV0aG9kLgoKCwoDBAYBEgSmAgghCoIBCgQEBgIAEgapAgKuAgQaciBSZXF1aXJlZC4gQSBu
YW1lIG9mIHRoZSBBZ2VudEdhdGV3YXkgdG8gZGVsZXRlLiBNdXN0IGJlIGluIHRoZSBmb3Jt
YXQKIGBwcm9qZWN0cy8qL2xvY2F0aW9ucy8qL2FnZW50R2F0ZXdheXMvKmAuCgoNCgUEBgIA
BRIEqQICCAoNCgUEBgIAARIEqQIJDQoNCgUEBgIAAxIEqQIQEQoPCgUEBgIACBIGqQISrgID
ChAKCAQGAgAInAgAEgSqAgQqChEKBwQGAgAInwgSBqsCBK0CBQpBCgQEBgIBEgSxAgI7GjMg
T3B0aW9uYWwuIFRoZSBldGFnIG9mIHRoZSBBZ2VudEdhdGV3YXkgdG8gZGVsZXRlLgoKDQoF
BAYCAQUSBLECAggKDQoFBAYCAQESBLECCQ0KDQoFBAYCAQMSBLECEBEKDQoFBAYCAQgSBLEC
EjoKEAoIBAYCAQicCAASBLECEzliBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway ===
    # Fields for AgentGateway
    # Field: google_managed Type: 11 (.google.cloud.networkservices.v1.AgentGateway.GoogleManaged)
    # Field: self_managed Type: 11 (.google.cloud.networkservices.v1.AgentGateway.SelfManaged)
    # Field: name Type: 9 ()
    # Field: create_time Type: 11 (.google.protobuf.Timestamp)
    # Field: update_time Type: 11 (.google.protobuf.Timestamp)
    # Field: labels Type: 11 (.google.cloud.networkservices.v1.AgentGateway.LabelsEntry)
    # Field: description Type: 9 ()
    # Field: etag Type: 9 ()
    # Field: protocols Type: 14 (.google.cloud.networkservices.v1.AgentGateway.Protocol)
    # Field: registries Type: 9 ()
    # Field: network_config Type: 11 (.google.cloud.networkservices.v1.AgentGateway.NetworkConfig)
    # Field: agent_gateway_card Type: 11 (.google.cloud.networkservices.v1.AgentGateway.AgentGatewayOutputCard)

# Enum: Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::Protocol
{
    package Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::Protocol;
    use constant {
        PROTOCOL_UNSPECIFIED => 0,
        MCP => 1,
    };
}
our $AgentGateway_PROTOCOL_UNSPECIFIED = 0;
our $AgentGateway_MCP = 1;

# === Message: Google::Cloud::Networkservices::V1::AgentGateway::ListAgentGatewaysRequest ===
    # Fields for ListAgentGatewaysRequest
    # Field: parent Type: 9 ()
    # Field: page_size Type: 5 ()
    # Field: page_token Type: 9 ()
    # Field: return_partial_success Type: 8 ()

# === Message: Google::Cloud::Networkservices::V1::AgentGateway::ListAgentGatewaysResponse ===
    # Fields for ListAgentGatewaysResponse
    # Field: agent_gateways Type: 11 (.google.cloud.networkservices.v1.AgentGateway)
    # Field: next_page_token Type: 9 ()
    # Field: unreachable Type: 9 ()

# === Message: Google::Cloud::Networkservices::V1::AgentGateway::GetAgentGatewayRequest ===
    # Fields for GetAgentGatewayRequest
    # Field: name Type: 9 ()

# === Message: Google::Cloud::Networkservices::V1::AgentGateway::CreateAgentGatewayRequest ===
    # Fields for CreateAgentGatewayRequest
    # Field: parent Type: 9 ()
    # Field: agent_gateway_id Type: 9 ()
    # Field: agent_gateway Type: 11 (.google.cloud.networkservices.v1.AgentGateway)

# === Message: Google::Cloud::Networkservices::V1::AgentGateway::UpdateAgentGatewayRequest ===
    # Fields for UpdateAgentGatewayRequest
    # Field: update_mask Type: 11 (.google.protobuf.FieldMask)
    # Field: agent_gateway Type: 11 (.google.cloud.networkservices.v1.AgentGateway)

# === Message: Google::Cloud::Networkservices::V1::AgentGateway::DeleteAgentGatewayRequest ===
    # Fields for DeleteAgentGatewayRequest
    # Field: name Type: 9 ()
    # Field: etag Type: 9 ()

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Networkservices::V1::AgentGateway - Compiled Protocol Buffers messages for google/cloud/networkservices/v1/agent_gateway.proto

=head1 SYNOPSIS

    use Google::Cloud::Networkservices::V1::AgentGateway;

    my $msg = Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway->new({
        google_managed => $google_managed,
        self_managed => $self_managed,
        name => $name,
        create_time => $create_time,
    });

    # Read or update a field
    my $val = $msg->google_managed();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/networkservices/v1/agent_gateway.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway

AgentGateway represents the agent gateway resource.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->google_managed() >> / C<< $msg->google_managed($value) >>

Type: C<Message> (L<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::GoogleManaged>)

Optional. Proxy is orchestrated and managed by GoogleCloud in a tenant
project.

=item * C<< $msg->self_managed() >> / C<< $msg->self_managed($value) >>

Type: C<Message> (L<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::SelfManaged>)

Optional. Attach to existing Application Load Balancers or Secure Web
Proxies.

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Identifier. Name of the AgentGateway resource. It matches pattern
`projects/*/locations/*/agentGateways/<agent_gateway>`.

=item * C<< $msg->create_time() >> / C<< $msg->create_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. The timestamp when the resource was created.

=item * C<< $msg->update_time() >> / C<< $msg->update_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. The timestamp when the resource was updated.

=item * C<< $msg->labels() >> / C<< $msg->labels($value) >>

Type: C<Message> (L<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::LabelsEntry>)

Optional. Set of label tags associated with the AgentGateway resource.

=item * C<< $msg->description() >> / C<< $msg->description($value) >>

Type: C<String>

Optional. A free-text description of the resource. Max length 1024
characters.

=item * C<< $msg->etag() >> / C<< $msg->etag($value) >>

Type: C<String>

Optional. Etag of the resource.
If this is provided, it must match the server's etag. If the provided etag
does not match the server's etag, the request will fail with a 409 ABORTED
error.

=item * C<< $msg->protocols() >> / C<< $msg->protocols($value) >>

Type: C<Enum> (L<Google::Cloud::Networkservices::V1::AgentGateway::Protocol>)

Optional. Deprecated.

=item * C<< $msg->registries() >> / C<< $msg->registries($value) >>

Type: C<String>

Optional. A list of Agent registries containing the agents, MCP servers and
tools governed by the Agent Gateway. Note: Currently limited to
project-scoped registries Must be of format
`//agentregistry.googleapis.com/projects/{project}/locations/{location}/`

=item * C<< $msg->network_config() >> / C<< $msg->network_config($value) >>

Type: C<Message> (L<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::NetworkConfig>)

Optional. Network configuration for the AgentGateway.

=item * C<< $msg->agent_gateway_card() >> / C<< $msg->agent_gateway_card($value) >>

Type: C<Message> (L<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::AgentGatewayOutputCard>)

Output only. Field for populated AgentGateway card.

=back

=head3 Enum: Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::Protocol

Enum values are exposed as constants in C<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::Protocol> (e.g. C<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::Protocol::PROTOCOL_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::Protocol::PROTOCOL_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway::Protocol::MCP> => C<1>

=back

=head2 Google::Cloud::Networkservices::V1::AgentGateway::ListAgentGatewaysRequest

Request used with the ListAgentGateways method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->parent() >> / C<< $msg->parent($value) >>

Type: C<String>

Required. The project and location from which the AgentGateways should be
listed, specified in the format `projects/*/locations/*`.

=item * C<< $msg->page_size() >> / C<< $msg->page_size($value) >>

Type: C<Int32>

Optional. Maximum number of AgentGateways to return per call.

=item * C<< $msg->page_token() >> / C<< $msg->page_token($value) >>

Type: C<String>

Optional. The value returned by the last `ListAgentGatewaysResponse`
Indicates that this is a continuation of a prior `ListAgentGateways`
call, and that the system should return the next page of data.

=item * C<< $msg->return_partial_success() >> / C<< $msg->return_partial_success($value) >>

Type: C<Bool>

Optional. If true, allow partial responses for multi-regional Aggregated
List requests. Otherwise if one of the locations is down or unreachable,
the Aggregated List request will fail.

=back

=head2 Google::Cloud::Networkservices::V1::AgentGateway::ListAgentGatewaysResponse

Response returned by the ListAgentGateways method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->agent_gateways() >> / C<< $msg->agent_gateways($value) >>

Type: C<Message> (L<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway>)

List of AgentGateway resources.

=item * C<< $msg->next_page_token() >> / C<< $msg->next_page_token($value) >>

Type: C<String>

If there might be more results than those appearing in this response, then
`next_page_token` is included. To get the next set of results, call this
method again using the value of `next_page_token` as `page_token`.

=item * C<< $msg->unreachable() >> / C<< $msg->unreachable($value) >>

Type: C<String>

Unreachable resources. Populated when the request attempts to list all
resources across all supported locations, while some locations are
temporarily unavailable.

=back

=head2 Google::Cloud::Networkservices::V1::AgentGateway::GetAgentGatewayRequest

Request used by the GetAgentGateway method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Required. A name of the AgentGateway to get. Must be in the format
`projects/*/locations/*/agentGateways/*`.

=back

=head2 Google::Cloud::Networkservices::V1::AgentGateway::CreateAgentGatewayRequest

Request used by the CreateAgentGateway method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->parent() >> / C<< $msg->parent($value) >>

Type: C<String>

Required. The parent resource of the AgentGateway. Must be in the
format `projects/*/locations/*`.

=item * C<< $msg->agent_gateway_id() >> / C<< $msg->agent_gateway_id($value) >>

Type: C<String>

Required. Short name of the AgentGateway resource to be created.

=item * C<< $msg->agent_gateway() >> / C<< $msg->agent_gateway($value) >>

Type: C<Message> (L<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway>)

Required. AgentGateway resource to be created.

=back

=head2 Google::Cloud::Networkservices::V1::AgentGateway::UpdateAgentGatewayRequest

Request used by the UpdateAgentGateway method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->update_mask() >> / C<< $msg->update_mask($value) >>

Type: C<Message> (L<Google::Protobuf::FieldMask::FieldMask>)

Optional. Field mask is used to specify the fields to be overwritten in the
AgentGateway resource by the update.
The fields specified in the update_mask are relative to the resource, not
the full request. A field will be overwritten if it is in the mask. If the
user does not provide a mask then all fields will be overwritten.

=item * C<< $msg->agent_gateway() >> / C<< $msg->agent_gateway($value) >>

Type: C<Message> (L<Google::Cloud::Networkservices::V1::AgentGateway::AgentGateway>)

Required. Updated AgentGateway resource.

=back

=head2 Google::Cloud::Networkservices::V1::AgentGateway::DeleteAgentGatewayRequest

Request used by the DeleteAgentGateway method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Required. A name of the AgentGateway to delete. Must be in the format
`projects/*/locations/*/agentGateways/*`.

=item * C<< $msg->etag() >> / C<< $msg->etag($value) >>

Type: C<String>

Optional. The etag of the AgentGateway to delete.

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Networkservices::V1::AgentGateway::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
