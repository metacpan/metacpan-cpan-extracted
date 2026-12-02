package Google::Spanner::V1::Type;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    eval { require Google::Api::FieldBehavior };
    my $descriptor_b64 = <<'EOF';
Chxnb29nbGUvc3Bhbm5lci92MS90eXBlLnByb3RvEhFnb29nbGUuc3Bhbm5lci52MRofZ29v
Z2xlL2FwaS9maWVsZF9iZWhhdmlvci5wcm90byK5AgoEVHlwZRI0CgRjb2RlGAEgASgOMhsu
Z29vZ2xlLnNwYW5uZXIudjEuVHlwZUNvZGVCA+BBAlIEY29kZRJFChJhcnJheV9lbGVtZW50
X3R5cGUYAiABKAsyFy5nb29nbGUuc3Bhbm5lci52MS5UeXBlUhBhcnJheUVsZW1lbnRUeXBl
Ej4KC3N0cnVjdF90eXBlGAMgASgLMh0uZ29vZ2xlLnNwYW5uZXIudjEuU3RydWN0VHlwZVIK
c3RydWN0VHlwZRJOCg90eXBlX2Fubm90YXRpb24YBCABKA4yJS5nb29nbGUuc3Bhbm5lci52
MS5UeXBlQW5ub3RhdGlvbkNvZGVSDnR5cGVBbm5vdGF0aW9uEiQKDnByb3RvX3R5cGVfZnFu
GAUgASgJUgxwcm90b1R5cGVGcW4ikwEKClN0cnVjdFR5cGUSOwoGZmllbGRzGAEgAygLMiMu
Z29vZ2xlLnNwYW5uZXIudjEuU3RydWN0VHlwZS5GaWVsZFIGZmllbGRzGkgKBUZpZWxkEhIK
BG5hbWUYASABKAlSBG5hbWUSKwoEdHlwZRgCIAEoCzIXLmdvb2dsZS5zcGFubmVyLnYxLlR5
cGVSBHR5cGUq3wEKCFR5cGVDb2RlEhkKFVRZUEVfQ09ERV9VTlNQRUNJRklFRBAAEggKBEJP
T0wQARIJCgVJTlQ2NBACEgsKB0ZMT0FUNjQQAxILCgdGTE9BVDMyEA8SDQoJVElNRVNUQU1Q
EAQSCAoEREFURRAFEgoKBlNUUklORxAGEgkKBUJZVEVTEAcSCQoFQVJSQVkQCBIKCgZTVFJV
Q1QQCRILCgdOVU1FUklDEAoSCAoESlNPThALEgkKBVBST1RPEA0SCAoERU5VTRAOEgwKCElO
VEVSVkFMEBASCAoEVVVJRBARKmQKElR5cGVBbm5vdGF0aW9uQ29kZRIkCiBUWVBFX0FOTk9U
QVRJT05fQ09ERV9VTlNQRUNJRklFRBAAEg4KClBHX05VTUVSSUMQAhIMCghQR19KU09OQhAD
EgoKBlBHX09JRBAEQqwBChVjb20uZ29vZ2xlLnNwYW5uZXIudjFCCVR5cGVQcm90b1ABWjVj
bG91ZC5nb29nbGUuY29tL2dvL3NwYW5uZXIvYXBpdjEvc3Bhbm5lcnBiO3NwYW5uZXJwYqoC
F0dvb2dsZS5DbG91ZC5TcGFubmVyLlYxygIXR29vZ2xlXENsb3VkXFNwYW5uZXJcVjHqAhpH
b29nbGU6OkNsb3VkOjpTcGFubmVyOjpWMUrPQgoHEgUOANUBAQq8BAoBDBIDDgASMrEEIENv
cHlyaWdodCAyMDI2IEdvb2dsZSBMTEMKCiBMaWNlbnNlZCB1bmRlciB0aGUgQXBhY2hlIExp
Y2Vuc2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vuc2UiKTsKIHlvdSBtYXkgbm90IHVzZSB0
aGlzIGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ugd2l0aCB0aGUgTGljZW5zZS4KIFlvdSBt
YXkgb2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5zZSBhdAoKICAgICBodHRwOi8vd3d3LmFw
YWNoZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAKCiBVbmxlc3MgcmVxdWlyZWQgYnkgYXBw
bGljYWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdyaXRpbmcsIHNvZnR3YXJlCiBkaXN0cmli
dXRlZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0cmlidXRlZCBvbiBhbiAiQVMgSVMiIEJB
U0lTLAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENPTkRJVElPTlMgT0YgQU5ZIEtJTkQsIGVp
dGhlciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUgdGhlIExpY2Vuc2UgZm9yIHRoZSBzcGVj
aWZpYyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlzc2lvbnMgYW5kCiBsaW1pdGF0aW9ucyB1
bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAAGgoJCgIDABIDEgApCggKAQgSAxQANAoJCgII
JRIDFAA0CggKAQgSAxUATAoJCgIICxIDFQBMCggKAQgSAxYAIgoJCgIIChIDFgAiCggKAQgS
AxcAKgoJCgIICBIDFwAqCggKAQgSAxgALgoJCgIIARIDGAAuCggKAQgSAxkANAoJCgIIKRID
GQA0CggKAQgSAxoAMwoJCgIILRIDGgAzCoQBCgIEABIEHgA8ARp4IGBUeXBlYCBpbmRpY2F0
ZXMgdGhlIHR5cGUgb2YgYSBDbG91ZCBTcGFubmVyIHZhbHVlLCBhcyBtaWdodCBiZSBzdG9y
ZWQgaW4gYQogdGFibGUgY2VsbCBvciByZXR1cm5lZCBmcm9tIGFuIFNRTCBxdWVyeS4KCgoK
AwQAARIDHggMClIKBAQAAgASAyACPRpFIFJlcXVpcmVkLiBUaGUgW1R5cGVDb2RlXVtnb29n
bGUuc3Bhbm5lci52MS5UeXBlQ29kZV0gZm9yIHRoaXMgdHlwZS4KCgwKBQQAAgAGEgMgAgoK
DAoFBAACAAESAyALDwoMCgUEAAIAAxIDIBITCgwKBQQAAgAIEgMgFDwKDwoIBAACAAicCAAS
AyAVOwqjAQoEBAACARIDJQIeGpUBIElmIFtjb2RlXVtnb29nbGUuc3Bhbm5lci52MS5UeXBl
LmNvZGVdID09CiBbQVJSQVldW2dvb2dsZS5zcGFubmVyLnYxLlR5cGVDb2RlLkFSUkFZXSwg
dGhlbiBgYXJyYXlfZWxlbWVudF90eXBlYCBpcyB0aGUKIHR5cGUgb2YgdGhlIGFycmF5IGVs
ZW1lbnRzLgoKDAoFBAACAQYSAyUCBgoMCgUEAAIBARIDJQcZCgwKBQQAAgEDEgMlHB0KrgEK
BAQAAgISAyoCHRqgASBJZiBbY29kZV1bZ29vZ2xlLnNwYW5uZXIudjEuVHlwZS5jb2RlXSA9
PQogW1NUUlVDVF1bZ29vZ2xlLnNwYW5uZXIudjEuVHlwZUNvZGUuU1RSVUNUXSwgdGhlbiBg
c3RydWN0X3R5cGVgIHByb3ZpZGVzCiB0eXBlIGluZm9ybWF0aW9uIGZvciB0aGUgc3RydWN0
J3MgZmllbGRzLgoKDAoFBAACAgYSAyoCDAoMCgUEAAICARIDKg0YCgwKBQQAAgIDEgMqGxwK
pAQKBAQAAgMSAzQCKRqWBCBUaGUgW1R5cGVBbm5vdGF0aW9uQ29kZV1bZ29vZ2xlLnNwYW5u
ZXIudjEuVHlwZUFubm90YXRpb25Db2RlXSB0aGF0CiBkaXNhbWJpZ3VhdGVzIFNRTCB0eXBl
IHRoYXQgU3Bhbm5lciB3aWxsIHVzZSB0byByZXByZXNlbnQgdmFsdWVzIG9mIHRoaXMKIHR5
cGUgZHVyaW5nIHF1ZXJ5IHByb2Nlc3NpbmcuIFRoaXMgaXMgbmVjZXNzYXJ5IGZvciBzb21l
IHR5cGUgY29kZXMgYmVjYXVzZQogYSBzaW5nbGUgW1R5cGVDb2RlXVtnb29nbGUuc3Bhbm5l
ci52MS5UeXBlQ29kZV0gY2FuIGJlIG1hcHBlZCB0byBkaWZmZXJlbnQKIFNRTCB0eXBlcyBk
ZXBlbmRpbmcgb24gdGhlIFNRTCBkaWFsZWN0LgogW3R5cGVfYW5ub3RhdGlvbl1bZ29vZ2xl
LnNwYW5uZXIudjEuVHlwZS50eXBlX2Fubm90YXRpb25dIHR5cGljYWxseSBpcyBub3QKIG5l
ZWRlZCB0byBwcm9jZXNzIHRoZSBjb250ZW50IG9mIGEgdmFsdWUgKGl0IGRvZXNuJ3QgYWZm
ZWN0IHNlcmlhbGl6YXRpb24pCiBhbmQgY2xpZW50cyBjYW4gaWdub3JlIGl0IG9uIHRoZSBy
ZWFkIHBhdGguCgoMCgUEAAIDBhIDNAIUCgwKBQQAAgMBEgM0FSQKDAoFBAACAwMSAzQnKAqm
AgoEBAACBBIDOwIcGpgCIElmIFtjb2RlXVtnb29nbGUuc3Bhbm5lci52MS5UeXBlLmNvZGVd
ID09CiBbUFJPVE9dW2dvb2dsZS5zcGFubmVyLnYxLlR5cGVDb2RlLlBST1RPXSBvcgogW2Nv
ZGVdW2dvb2dsZS5zcGFubmVyLnYxLlR5cGUuY29kZV0gPT0KIFtFTlVNXVtnb29nbGUuc3Bh
bm5lci52MS5UeXBlQ29kZS5FTlVNXSwgdGhlbiBgcHJvdG9fdHlwZV9mcW5gIGlzIHRoZSBm
dWxseQogcXVhbGlmaWVkIG5hbWUgb2YgdGhlIHByb3RvIHR5cGUgcmVwcmVzZW50aW5nIHRo
ZSBwcm90by9lbnVtIGRlZmluaXRpb24uCgoMCgUEAAIEBRIDOwIICgwKBQQAAgQBEgM7CRcK
DAoFBAACBAMSAzsaGwplCgIEARIEQABXARpZIGBTdHJ1Y3RUeXBlYCBkZWZpbmVzIHRoZSBm
aWVsZHMgb2YgYQogW1NUUlVDVF1bZ29vZ2xlLnNwYW5uZXIudjEuVHlwZUNvZGUuU1RSVUNU
XSB0eXBlLgoKCgoDBAEBEgNACBIKQAoEBAEDABIEQgJOAxoyIE1lc3NhZ2UgcmVwcmVzZW50
aW5nIGEgc2luZ2xlIGZpZWxkIG9mIGEgc3RydWN0LgoKDAoFBAEDAAESA0IKDwqZAwoGBAED
AAIAEgNKBBQaiQMgVGhlIG5hbWUgb2YgdGhlIGZpZWxkLiBGb3IgcmVhZHMsIHRoaXMgaXMg
dGhlIGNvbHVtbiBuYW1lLiBGb3IKIFNRTCBxdWVyaWVzLCBpdCBpcyB0aGUgY29sdW1uIGFs
aWFzIChlLmcuLCBgIldvcmQiYCBpbiB0aGUKIHF1ZXJ5IGAiU0VMRUNUICdoZWxsbycgQVMg
V29yZCJgKSwgb3IgdGhlIGNvbHVtbiBuYW1lIChlLmcuLAogYCJDb2xOYW1lImAgaW4gdGhl
IHF1ZXJ5IGAiU0VMRUNUIENvbE5hbWUgRlJPTSBUYWJsZSJgKS4gU29tZQogY29sdW1ucyBt
aWdodCBoYXZlIGFuIGVtcHR5IG5hbWUgKGUuZy4sIGAiU0VMRUNUCiBVUFBFUihDb2xOYW1l
KSJgKS4gTm90ZSB0aGF0IGEgcXVlcnkgcmVzdWx0IGNhbiBjb250YWluCiBtdWx0aXBsZSBm
aWVsZHMgd2l0aCB0aGUgc2FtZSBuYW1lLgoKDgoHBAEDAAIABRIDSgQKCg4KBwQBAwACAAES
A0oLDwoOCgcEAQMAAgADEgNKEhMKJwoGBAEDAAIBEgNNBBIaGCBUaGUgdHlwZSBvZiB0aGUg
ZmllbGQuCgoOCgcEAQMAAgEGEgNNBAgKDgoHBAEDAAIBARIDTQkNCg4KBwQBAwACAQMSA00Q
EQqKAwoEBAECABIDVgIcGvwCIFRoZSBsaXN0IG9mIGZpZWxkcyB0aGF0IG1ha2UgdXAgdGhp
cyBzdHJ1Y3QuIE9yZGVyIGlzCiBzaWduaWZpY2FudCwgYmVjYXVzZSB2YWx1ZXMgb2YgdGhp
cyBzdHJ1Y3QgdHlwZSBhcmUgcmVwcmVzZW50ZWQgYXMKIGxpc3RzLCB3aGVyZSB0aGUgb3Jk
ZXIgb2YgZmllbGQgdmFsdWVzIG1hdGNoZXMgdGhlIG9yZGVyIG9mCiBmaWVsZHMgaW4gdGhl
IFtTdHJ1Y3RUeXBlXVtnb29nbGUuc3Bhbm5lci52MS5TdHJ1Y3RUeXBlXS4gSW4gdHVybiwg
dGhlCiBvcmRlciBvZiBmaWVsZHMgbWF0Y2hlcyB0aGUgb3JkZXIgb2YgY29sdW1ucyBpbiBh
IHJlYWQgcmVxdWVzdCwgb3IgdGhlCiBvcmRlciBvZiBmaWVsZHMgaW4gdGhlIGBTRUxFQ1Rg
IGNsYXVzZSBvZiBhIHF1ZXJ5LgoKDAoFBAECAAQSA1YCCgoMCgUEAQIABhIDVgsQCgwKBQQB
AgABEgNWERcKDAoFBAECAAMSA1YaGwraAgoCBQASBWAAtQEBGswCIGBUeXBlQ29kZWAgaXMg
dXNlZCBhcyBwYXJ0IG9mIFtUeXBlXVtnb29nbGUuc3Bhbm5lci52MS5UeXBlXSB0bwogaW5k
aWNhdGUgdGhlIHR5cGUgb2YgYSBDbG91ZCBTcGFubmVyIHZhbHVlLgoKIEVhY2ggbGVnYWwg
dmFsdWUgb2YgYSB0eXBlIGNhbiBiZSBlbmNvZGVkIHRvIG9yIGRlY29kZWQgZnJvbSBhIEpT
T04KIHZhbHVlLCB1c2luZyB0aGUgZW5jb2RpbmdzIGRlc2NyaWJlZCBiZWxvdy4gQWxsIENs
b3VkIFNwYW5uZXIgdmFsdWVzIGNhbgogYmUgYG51bGxgLCByZWdhcmRsZXNzIG9mIHR5cGU7
IGBudWxsYHMgYXJlIGFsd2F5cyBlbmNvZGVkIGFzIGEgSlNPTgogYG51bGxgLgoKCgoDBQAB
EgNgBQ0KHQoEBQACABIDYgIcGhAgTm90IHNwZWNpZmllZC4KCgwKBQUAAgABEgNiAhcKDAoF
BQACAAISA2IaGwoxCgQFAAIBEgNlAgsaJCBFbmNvZGVkIGFzIEpTT04gYHRydWVgIG9yIGBm
YWxzZWAuCgoMCgUFAAIBARIDZQIGCgwKBQUAAgECEgNlCQoKNgoEBQACAhIDaAIMGikgRW5j
b2RlZCBhcyBgc3RyaW5nYCwgaW4gZGVjaW1hbCBmb3JtYXQuCgoMCgUFAAICARIDaAIHCgwK
BQUAAgICEgNoCgsKXAoEBQACAxIDbAIOGk8gRW5jb2RlZCBhcyBgbnVtYmVyYCwgb3IgdGhl
IHN0cmluZ3MgYCJOYU4iYCwgYCJJbmZpbml0eSJgLCBvcgogYCItSW5maW5pdHkiYC4KCgwK
BQUAAgMBEgNsAgkKDAoFBQACAwISA2wMDQpcCgQFAAIEEgNwAg8aTyBFbmNvZGVkIGFzIGBu
dW1iZXJgLCBvciB0aGUgc3RyaW5ncyBgIk5hTiJgLCBgIkluZmluaXR5ImAsIG9yCiBgIi1J
bmZpbml0eSJgLgoKDAoFBQACBAESA3ACCQoMCgUFAAIEAhIDcAwOCt0CCgQFAAIFEgN6AhAa
zwIgRW5jb2RlZCBhcyBgc3RyaW5nYCBpbiBSRkMgMzMzOSB0aW1lc3RhbXAgZm9ybWF0LiBU
aGUgdGltZSB6b25lCiBtdXN0IGJlIHByZXNlbnQsIGFuZCBtdXN0IGJlIGAiWiJgLgoKIElm
IHRoZSBzY2hlbWEgaGFzIHRoZSBjb2x1bW4gb3B0aW9uCiBgYWxsb3dfY29tbWl0X3RpbWVz
dGFtcD10cnVlYCwgdGhlIHBsYWNlaG9sZGVyIHN0cmluZwogYCJzcGFubmVyLmNvbW1pdF90
aW1lc3RhbXAoKSJgIGNhbiBiZSB1c2VkIHRvIGluc3RydWN0IHRoZSBzeXN0ZW0KIHRvIGlu
c2VydCB0aGUgY29tbWl0IHRpbWVzdGFtcCBhc3NvY2lhdGVkIHdpdGggdGhlIHRyYW5zYWN0
aW9uCiBjb21taXQuCgoMCgUFAAIFARIDegILCgwKBQUAAgUCEgN6Dg8KOwoEBQACBhIDfQIL
Gi4gRW5jb2RlZCBhcyBgc3RyaW5nYCBpbiBSRkMgMzMzOSBkYXRlIGZvcm1hdC4KCgwKBQUA
AgYBEgN9AgYKDAoFBQACBgISA30JCgokCgQFAAIHEgSAAQINGhYgRW5jb2RlZCBhcyBgc3Ry
aW5nYC4KCg0KBQUAAgcBEgSAAQIICg0KBQUAAgcCEgSAAQsMClsKBAUAAggSBIQBAgwaTSBF
bmNvZGVkIGFzIGEgYmFzZTY0LWVuY29kZWQgYHN0cmluZ2AsIGFzIGRlc2NyaWJlZCBpbiBS
RkMgNDY0OCwKIHNlY3Rpb24gNC4KCg0KBQUAAggBEgSEAQIHCg0KBQUAAggCEgSEAQoLCpsB
CgQFAAIJEgSJAQIMGowBIEVuY29kZWQgYXMgYGxpc3RgLCB3aGVyZSB0aGUgbGlzdCBlbGVt
ZW50cyBhcmUgcmVwcmVzZW50ZWQKIGFjY29yZGluZyB0bwogW2FycmF5X2VsZW1lbnRfdHlw
ZV1bZ29vZ2xlLnNwYW5uZXIudjEuVHlwZS5hcnJheV9lbGVtZW50X3R5cGVdLgoKDQoFBQAC
CQESBIkBAgcKDQoFBQACCQISBIkBCgsKlQEKBAUAAgoSBI0BAg0ahgEgRW5jb2RlZCBhcyBg
bGlzdGAsIHdoZXJlIGxpc3QgZWxlbWVudCBgaWAgaXMgcmVwcmVzZW50ZWQgYWNjb3JkaW5n
CiB0byBbc3RydWN0X3R5cGUuZmllbGRzW2ldXVtnb29nbGUuc3Bhbm5lci52MS5TdHJ1Y3RU
eXBlLmZpZWxkc10uCgoNCgUFAAIKARIEjQECCAoNCgUFAAIKAhIEjQELDArFAgoEBQACCxIE
mAECDxq2AiBFbmNvZGVkIGFzIGBzdHJpbmdgLCBpbiBkZWNpbWFsIGZvcm1hdCBvciBzY2ll
bnRpZmljIG5vdGF0aW9uIGZvcm1hdC4KIERlY2ltYWwgZm9ybWF0OgogYFsrLV1EaWdpdHNb
LltEaWdpdHNdXWAgb3IKIGBbKy1dW0RpZ2l0c10uRGlnaXRzYAoKIFNjaWVudGlmaWMgbm90
YXRpb246CiBgWystXURpZ2l0c1suW0RpZ2l0c11dW0V4cG9uZW50SW5kaWNhdG9yWystXURp
Z2l0c11gIG9yCiBgWystXVtEaWdpdHNdLkRpZ2l0c1tFeHBvbmVudEluZGljYXRvclsrLV1E
aWdpdHNdYAogKEV4cG9uZW50SW5kaWNhdG9yIGlzIGAiZSJgIG9yIGAiRSJgKQoKDQoFBQAC
CwESBJgBAgkKDQoFBQACCwISBJgBDA4KiAMKBAUAAgwSBKIBAgwa+QIgRW5jb2RlZCBhcyBh
IEpTT04tZm9ybWF0dGVkIGBzdHJpbmdgIGFzIGRlc2NyaWJlZCBpbiBSRkMgNzE1OS4gVGhl
CiBmb2xsb3dpbmcgcnVsZXMgYXJlIGFwcGxpZWQgd2hlbiBwYXJzaW5nIEpTT04gaW5wdXQ6
CgogLSBXaGl0ZXNwYWNlIGNoYXJhY3RlcnMgYXJlIG5vdCBwcmVzZXJ2ZWQuCiAtIElmIGEg
SlNPTiBvYmplY3QgaGFzIGR1cGxpY2F0ZSBrZXlzLCBvbmx5IHRoZSBmaXJzdCBrZXkgaXMg
cHJlc2VydmVkLgogLSBNZW1iZXJzIG9mIGEgSlNPTiBvYmplY3QgYXJlIG5vdCBndWFyYW50
ZWVkIHRvIGhhdmUgdGhlaXIgb3JkZXIKICAgcHJlc2VydmVkLgogLSBKU09OIGFycmF5IGVs
ZW1lbnRzIHdpbGwgaGF2ZSB0aGVpciBvcmRlciBwcmVzZXJ2ZWQuCgoNCgUFAAIMARIEogEC
BgoNCgUFAAIMAhIEogEJCwpbCgQFAAINEgSmAQINGk0gRW5jb2RlZCBhcyBhIGJhc2U2NC1l
bmNvZGVkIGBzdHJpbmdgLCBhcyBkZXNjcmliZWQgaW4gUkZDIDQ2NDgsCiBzZWN0aW9uIDQu
CgoNCgUFAAINARIEpgECBwoNCgUFAAINAhIEpgEKDAo3CgQFAAIOEgSpAQIMGikgRW5jb2Rl
ZCBhcyBgc3RyaW5nYCwgaW4gZGVjaW1hbCBmb3JtYXQuCgoNCgUFAAIOARIEqQECBgoNCgUF
AAIOAhIEqQEJCwqEAgoEBQACDxIEsAECEBr1ASBFbmNvZGVkIGFzIGBzdHJpbmdgLCBpbiBg
SVNPODYwMWAgZHVyYXRpb24gZm9ybWF0IC0KIGBQW25dWVtuXU1bbl1EVFtuXUhbbl1NW25b
LmZyYWN0aW9uXV1TYAogd2hlcmUgYG5gIGlzIGFuIGludGVnZXIuCiBGb3IgZXhhbXBsZSwg
YFAxWTJNM0RUNEg1TTYuNVNgIHJlcHJlc2VudHMgdGltZSBkdXJhdGlvbiBvZiAxIHllYXIs
IDIKIG1vbnRocywgMyBkYXlzLCA0IGhvdXJzLCA1IG1pbnV0ZXMsIGFuZCA2LjUgc2Vjb25k
cy4KCg0KBQUAAg8BEgSwAQIKCg0KBQUAAg8CEgSwAQ0PCm0KBAUAAhASBLQBAgwaXyBFbmNv
ZGVkIGFzIGBzdHJpbmdgLCBpbiBsb3dlci1jYXNlIGhleGEtZGVjaW1hbCBmb3JtYXQsIGFz
IGRlc2NyaWJlZAogaW4gUkZDIDk1NjIsIHNlY3Rpb24gNC4KCg0KBQUAAhABEgS0AQIGCg0K
BQUAAhACEgS0AQkLCucCCgIFARIGvAEA1QEBGtgCIGBUeXBlQW5ub3RhdGlvbkNvZGVgIGlz
IHVzZWQgYXMgYSBwYXJ0IG9mIFtUeXBlXVtnb29nbGUuc3Bhbm5lci52MS5UeXBlXSB0bwog
ZGlzYW1iaWd1YXRlIFNRTCB0eXBlcyB0aGF0IHNob3VsZCBiZSB1c2VkIGZvciBhIGdpdmVu
IENsb3VkIFNwYW5uZXIgdmFsdWUuCiBEaXNhbWJpZ3VhdGlvbiBpcyBuZWVkZWQgYmVjYXVz
ZSB0aGUgc2FtZSBDbG91ZCBTcGFubmVyIHR5cGUgY2FuIGJlIG1hcHBlZCB0bwogZGlmZmVy
ZW50IFNRTCB0eXBlcyBkZXBlbmRpbmcgb24gU1FMIGRpYWxlY3QuIFR5cGVBbm5vdGF0aW9u
Q29kZSBkb2Vzbid0CiBhZmZlY3QgdGhlIHdheSB2YWx1ZSBpcyBzZXJpYWxpemVkLgoKCwoD
BQEBEgS8AQUXCh4KBAUBAgASBL4BAicaECBOb3Qgc3BlY2lmaWVkLgoKDQoFBQECAAESBL4B
AiIKDQoFBQECAAISBL4BJSYKvQMKBAUBAgESBMcBAhEargMgUG9zdGdyZVNRTCBjb21wYXRp
YmxlIE5VTUVSSUMgdHlwZS4gVGhpcyBhbm5vdGF0aW9uIG5lZWRzIHRvIGJlIGFwcGxpZWQg
dG8KIFtUeXBlXVtnb29nbGUuc3Bhbm5lci52MS5UeXBlXSBpbnN0YW5jZXMgaGF2aW5nCiBb
TlVNRVJJQ11bZ29vZ2xlLnNwYW5uZXIudjEuVHlwZUNvZGUuTlVNRVJJQ10gdHlwZSBjb2Rl
IHRvIHNwZWNpZnkgdGhhdAogdmFsdWVzIG9mIHRoaXMgdHlwZSBzaG91bGQgYmUgdHJlYXRl
ZCBhcyBQb3N0Z3JlU1FMIE5VTUVSSUMgdmFsdWVzLgogQ3VycmVudGx5IHRoaXMgYW5ub3Rh
dGlvbiBpcyBhbHdheXMgbmVlZGVkIGZvcgogW05VTUVSSUNdW2dvb2dsZS5zcGFubmVyLnYx
LlR5cGVDb2RlLk5VTUVSSUNdIHdoZW4gYSBjbGllbnQgaW50ZXJhY3RzIHdpdGgKIFBvc3Rn
cmVTUUwtZW5hYmxlZCBTcGFubmVyIGRhdGFiYXNlcy4KCg0KBQUBAgEBEgTHAQIMCg0KBQUB
AgECEgTHAQ8QCqwDCgQFAQICEgTPAQIPGp0DIFBvc3RncmVTUUwgY29tcGF0aWJsZSBKU09O
QiB0eXBlLiBUaGlzIGFubm90YXRpb24gbmVlZHMgdG8gYmUgYXBwbGllZCB0bwogW1R5cGVd
W2dvb2dsZS5zcGFubmVyLnYxLlR5cGVdIGluc3RhbmNlcyBoYXZpbmcKIFtKU09OXVtnb29n
bGUuc3Bhbm5lci52MS5UeXBlQ29kZS5KU09OXSB0eXBlIGNvZGUgdG8gc3BlY2lmeSB0aGF0
IHZhbHVlcyBvZgogdGhpcyB0eXBlIHNob3VsZCBiZSB0cmVhdGVkIGFzIFBvc3RncmVTUUwg
SlNPTkIgdmFsdWVzLiBDdXJyZW50bHkgdGhpcwogYW5ub3RhdGlvbiBpcyBhbHdheXMgbmVl
ZGVkIGZvciBbSlNPTl1bZ29vZ2xlLnNwYW5uZXIudjEuVHlwZUNvZGUuSlNPTl0KIHdoZW4g
YSBjbGllbnQgaW50ZXJhY3RzIHdpdGggUG9zdGdyZVNRTC1lbmFibGVkIFNwYW5uZXIgZGF0
YWJhc2VzLgoKDQoFBQECAgESBM8BAgoKDQoFBQECAgISBM8BDQ4K3gEKBAUBAgMSBNQBAg0a
zwEgUG9zdGdyZVNRTCBjb21wYXRpYmxlIE9JRCB0eXBlLiBUaGlzIGFubm90YXRpb24gY2Fu
IGJlIHVzZWQgYnkgYSBjbGllbnQKIGludGVyYWN0aW5nIHdpdGggUG9zdGdyZVNRTC1lbmFi
bGVkIFNwYW5uZXIgZGF0YWJhc2UgdG8gc3BlY2lmeSB0aGF0IGEKIHZhbHVlIHNob3VsZCBi
ZSB0cmVhdGVkIHVzaW5nIHRoZSBzZW1hbnRpY3Mgb2YgdGhlIE9JRCB0eXBlLgoKDQoFBQEC
AwESBNQBAggKDQoFBQECAwISBNQBCwxiBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Spanner::V1::Type::TypeCode ===
{
    package Google::Spanner::V1::Type::TypeCode;
    use constant {
        TYPE_CODE_UNSPECIFIED => 0,
        BOOL => 1,
        INT64 => 2,
        FLOAT64 => 3,
        FLOAT32 => 15,
        TIMESTAMP => 4,
        DATE => 5,
        STRING => 6,
        BYTES => 7,
        ARRAY => 8,
        STRUCT => 9,
        NUMERIC => 10,
        JSON => 11,
        PROTO => 13,
        ENUM => 14,
        INTERVAL => 16,
        UUID => 17,
    };
}

# === Enum: Google::Spanner::V1::Type::TypeAnnotationCode ===
{
    package Google::Spanner::V1::Type::TypeAnnotationCode;
    use constant {
        TYPE_ANNOTATION_CODE_UNSPECIFIED => 0,
        PG_NUMERIC => 2,
        PG_JSONB => 3,
        PG_OID => 4,
    };
}

# Message definitions

# === Message: Google::Spanner::V1::Type::Type ===
    # Fields for Type
    # Field: code Type: 14 (.google.spanner.v1.TypeCode)
    # Field: array_element_type Type: 11 (.google.spanner.v1.Type)
    # Field: struct_type Type: 11 (.google.spanner.v1.StructType)
    # Field: type_annotation Type: 14 (.google.spanner.v1.TypeAnnotationCode)
    # Field: proto_type_fqn Type: 9 ()

# === Message: Google::Spanner::V1::Type::StructType ===
    # Fields for StructType
    # Field: fields Type: 11 (.google.spanner.v1.StructType.Field)

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Spanner::V1::Type - Compiled Protocol Buffers messages for google/spanner/v1/type.proto

=head1 SYNOPSIS

    use Google::Spanner::V1::Type;

    my $msg = Google::Spanner::V1::Type::Type->new({
        code => $code,
        array_element_type => $array_element_type,
        struct_type => $struct_type,
        type_annotation => $type_annotation,
    });

    # Read or update a field
    my $val = $msg->code();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Spanner::V1::Type::Type->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/spanner/v1/type.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Spanner::V1::Type::TypeCode

Enum values are exposed as constants in C<Google::Spanner::V1::Type::TypeCode> (e.g. C<Google::Spanner::V1::Type::TypeCode::TYPE_CODE_UNSPECIFIED>).

=over 4

=item * C<Google::Spanner::V1::Type::TypeCode::TYPE_CODE_UNSPECIFIED> => C<0>

=item * C<Google::Spanner::V1::Type::TypeCode::BOOL> => C<1>

=item * C<Google::Spanner::V1::Type::TypeCode::INT64> => C<2>

=item * C<Google::Spanner::V1::Type::TypeCode::FLOAT64> => C<3>

=item * C<Google::Spanner::V1::Type::TypeCode::FLOAT32> => C<15>

=item * C<Google::Spanner::V1::Type::TypeCode::TIMESTAMP> => C<4>

=item * C<Google::Spanner::V1::Type::TypeCode::DATE> => C<5>

=item * C<Google::Spanner::V1::Type::TypeCode::STRING> => C<6>

=item * C<Google::Spanner::V1::Type::TypeCode::BYTES> => C<7>

=item * C<Google::Spanner::V1::Type::TypeCode::ARRAY> => C<8>

=item * C<Google::Spanner::V1::Type::TypeCode::STRUCT> => C<9>

=item * C<Google::Spanner::V1::Type::TypeCode::NUMERIC> => C<10>

=item * C<Google::Spanner::V1::Type::TypeCode::JSON> => C<11>

=item * C<Google::Spanner::V1::Type::TypeCode::PROTO> => C<13>

=item * C<Google::Spanner::V1::Type::TypeCode::ENUM> => C<14>

=item * C<Google::Spanner::V1::Type::TypeCode::INTERVAL> => C<16>

=item * C<Google::Spanner::V1::Type::TypeCode::UUID> => C<17>

=back

=head2 Google::Spanner::V1::Type::TypeAnnotationCode

Enum values are exposed as constants in C<Google::Spanner::V1::Type::TypeAnnotationCode> (e.g. C<Google::Spanner::V1::Type::TypeAnnotationCode::TYPE_ANNOTATION_CODE_UNSPECIFIED>).

=over 4

=item * C<Google::Spanner::V1::Type::TypeAnnotationCode::TYPE_ANNOTATION_CODE_UNSPECIFIED> => C<0>

=item * C<Google::Spanner::V1::Type::TypeAnnotationCode::PG_NUMERIC> => C<2>

=item * C<Google::Spanner::V1::Type::TypeAnnotationCode::PG_JSONB> => C<3>

=item * C<Google::Spanner::V1::Type::TypeAnnotationCode::PG_OID> => C<4>

=back

=head1 MESSAGES

=head2 Google::Spanner::V1::Type::Type

`Type` indicates the type of a Cloud Spanner value, as might be stored in a
table cell or returned from an SQL query.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->code() >> / C<< $msg->code($value) >>

Type: C<Enum> (L<Google::Spanner::V1::TypeCode>)

Required. The [TypeCode][google.spanner.v1.TypeCode] for this type.

=item * C<< $msg->array_element_type() >> / C<< $msg->array_element_type($value) >>

Type: C<Message> (L<Google::Spanner::V1::Type::Type>)

If [code][google.spanner.v1.Type.code] ==
[ARRAY][google.spanner.v1.TypeCode.ARRAY], then `array_element_type` is the
type of the array elements.

=item * C<< $msg->struct_type() >> / C<< $msg->struct_type($value) >>

Type: C<Message> (L<Google::Spanner::V1::Type::StructType>)

If [code][google.spanner.v1.Type.code] ==
[STRUCT][google.spanner.v1.TypeCode.STRUCT], then `struct_type` provides
type information for the struct's fields.

=item * C<< $msg->type_annotation() >> / C<< $msg->type_annotation($value) >>

Type: C<Enum> (L<Google::Spanner::V1::TypeAnnotationCode>)

The [TypeAnnotationCode][google.spanner.v1.TypeAnnotationCode] that
disambiguates SQL type that Spanner will use to represent values of this
type during query processing. This is necessary for some type codes because
a single [TypeCode][google.spanner.v1.TypeCode] can be mapped to different
SQL types depending on the SQL dialect.
[type_annotation][google.spanner.v1.Type.type_annotation] typically is not
needed to process the content of a value (it doesn't affect serialization)
and clients can ignore it on the read path.

=item * C<< $msg->proto_type_fqn() >> / C<< $msg->proto_type_fqn($value) >>

Type: C<String>

If [code][google.spanner.v1.Type.code] ==
[PROTO][google.spanner.v1.TypeCode.PROTO] or
[code][google.spanner.v1.Type.code] ==
[ENUM][google.spanner.v1.TypeCode.ENUM], then `proto_type_fqn` is the fully
qualified name of the proto type representing the proto/enum definition.

=back

=head2 Google::Spanner::V1::Type::StructType

`StructType` defines the fields of a
[STRUCT][google.spanner.v1.TypeCode.STRUCT] type.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->fields() >> / C<< $msg->fields($value) >>

Type: C<Message> (L<Google::Spanner::V1::Type::StructType::Field>)

The list of fields that make up this struct. Order is
significant, because values of this struct type are represented as
lists, where the order of field values matches the order of
fields in the [StructType][google.spanner.v1.StructType]. In turn, the
order of fields matches the order of columns in a read request, or the
order of fields in the `SELECT` clause of a query.

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Spanner::V1::Type::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
