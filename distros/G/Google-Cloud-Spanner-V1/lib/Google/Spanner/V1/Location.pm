package Google::Spanner::V1::Location;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    eval { require Google::Protobuf::Struct };
    eval { require Google::Spanner::V1::Type };
    my $descriptor_b64 = <<'EOF';
CiBnb29nbGUvc3Bhbm5lci92MS9sb2NhdGlvbi5wcm90bxIRZ29vZ2xlLnNwYW5uZXIudjEa
HGdvb2dsZS9wcm90b2J1Zi9zdHJ1Y3QucHJvdG8aHGdvb2dsZS9zcGFubmVyL3YxL3R5cGUu
cHJvdG8imQEKBVJhbmdlEhsKCXN0YXJ0X2tleRgBIAEoDFIIc3RhcnRLZXkSGwoJbGltaXRf
a2V5GAIgASgMUghsaW1pdEtleRIbCglncm91cF91aWQYAyABKARSCGdyb3VwVWlkEhkKCHNw
bGl0X2lkGAQgASgEUgdzcGxpdElkEh4KCmdlbmVyYXRpb24YBSABKAxSCmdlbmVyYXRpb24i
rQIKBlRhYmxldBIdCgp0YWJsZXRfdWlkGAEgASgEUgl0YWJsZXRVaWQSJQoOc2VydmVyX2Fk
ZHJlc3MYAiABKAlSDXNlcnZlckFkZHJlc3MSGgoIbG9jYXRpb24YAyABKAlSCGxvY2F0aW9u
EjIKBHJvbGUYBCABKA4yHi5nb29nbGUuc3Bhbm5lci52MS5UYWJsZXQuUm9sZVIEcm9sZRIg
CgtpbmNhcm5hdGlvbhgFIAEoDFILaW5jYXJuYXRpb24SGgoIZGlzdGFuY2UYBiABKA1SCGRp
c3RhbmNlEhIKBHNraXAYByABKAhSBHNraXAiOwoEUm9sZRIUChBST0xFX1VOU1BFQ0lGSUVE
EAASDgoKUkVBRF9XUklURRABEg0KCVJFQURfT05MWRACIpwBCgVHcm91cBIbCglncm91cF91
aWQYASABKARSCGdyb3VwVWlkEjMKB3RhYmxldHMYAiADKAsyGS5nb29nbGUuc3Bhbm5lci52
MS5UYWJsZXRSB3RhYmxldHMSIQoMbGVhZGVyX2luZGV4GAMgASgFUgtsZWFkZXJJbmRleBIe
CgpnZW5lcmF0aW9uGAQgASgMUgpnZW5lcmF0aW9uIsgFCglLZXlSZWNpcGUSHwoKdGFibGVf
bmFtZRgBIAEoCUgAUgl0YWJsZU5hbWUSHwoKaW5kZXhfbmFtZRgCIAEoCUgAUglpbmRleE5h
bWUSJQoNb3BlcmF0aW9uX3VpZBgDIAEoBEgAUgxvcGVyYXRpb25VaWQSNQoEcGFydBgEIAMo
CzIhLmdvb2dsZS5zcGFubmVyLnYxLktleVJlY2lwZS5QYXJ0UgRwYXJ0GpAECgRQYXJ0EhAK
A3RhZxgBIAEoDVIDdGFnEj0KBW9yZGVyGAIgASgOMicuZ29vZ2xlLnNwYW5uZXIudjEuS2V5
UmVjaXBlLlBhcnQuT3JkZXJSBW9yZGVyEkoKCm51bGxfb3JkZXIYAyABKA4yKy5nb29nbGUu
c3Bhbm5lci52MS5LZXlSZWNpcGUuUGFydC5OdWxsT3JkZXJSCW51bGxPcmRlchIrCgR0eXBl
GAQgASgLMhcuZ29vZ2xlLnNwYW5uZXIudjEuVHlwZVIEdHlwZRIgCgppZGVudGlmaWVyGAUg
ASgJSABSCmlkZW50aWZpZXISLgoFdmFsdWUYBiABKAsyFi5nb29nbGUucHJvdG9idWYuVmFs
dWVIAFIFdmFsdWUSGAoGcmFuZG9tGAggASgISABSBnJhbmRvbRItChJzdHJ1Y3RfaWRlbnRp
ZmllcnMYByADKAVSEXN0cnVjdElkZW50aWZpZXJzIj0KBU9yZGVyEhUKEU9SREVSX1VOU1BF
Q0lGSUVEEAASDQoJQVNDRU5ESU5HEAESDgoKREVTQ0VORElORxACIlYKCU51bGxPcmRlchIa
ChZOVUxMX09SREVSX1VOU1BFQ0lGSUVEEAASDwoLTlVMTFNfRklSU1QQARIOCgpOVUxMU19M
QVNUEAISDAoITk9UX05VTEwQA0IMCgp2YWx1ZV90eXBlQggKBnRhcmdldCJvCgpSZWNpcGVM
aXN0EisKEXNjaGVtYV9nZW5lcmF0aW9uGAEgASgMUhBzY2hlbWFHZW5lcmF0aW9uEjQKBnJl
Y2lwZRgDIAMoCzIcLmdvb2dsZS5zcGFubmVyLnYxLktleVJlY2lwZVIGcmVjaXBlIs4BCgtD
YWNoZVVwZGF0ZRIfCgtkYXRhYmFzZV9pZBgBIAEoBFIKZGF0YWJhc2VJZBIuCgVyYW5nZRgC
IAMoCzIYLmdvb2dsZS5zcGFubmVyLnYxLlJhbmdlUgVyYW5nZRIuCgVncm91cBgDIAMoCzIY
Lmdvb2dsZS5zcGFubmVyLnYxLkdyb3VwUgVncm91cBI+CgtrZXlfcmVjaXBlcxgFIAEoCzId
Lmdvb2dsZS5zcGFubmVyLnYxLlJlY2lwZUxpc3RSCmtleVJlY2lwZXMi3QMKC1JvdXRpbmdI
aW50EiMKDW9wZXJhdGlvbl91aWQYASABKARSDG9wZXJhdGlvblVpZBIfCgtkYXRhYmFzZV9p
ZBgCIAEoBFIKZGF0YWJhc2VJZBIrChFzY2hlbWFfZ2VuZXJhdGlvbhgDIAEoDFIQc2NoZW1h
R2VuZXJhdGlvbhIQCgNrZXkYBCABKAxSA2tleRIbCglsaW1pdF9rZXkYBSABKAxSCGxpbWl0
S2V5EhsKCWdyb3VwX3VpZBgGIAEoBFIIZ3JvdXBVaWQSGQoIc3BsaXRfaWQYByABKARSB3Nw
bGl0SWQSHQoKdGFibGV0X3VpZBgIIAEoBFIJdGFibGV0VWlkEloKEnNraXBwZWRfdGFibGV0
X3VpZBgJIAMoCzIsLmdvb2dsZS5zcGFubmVyLnYxLlJvdXRpbmdIaW50LlNraXBwZWRUYWJs
ZXRSEHNraXBwZWRUYWJsZXRVaWQSJwoPY2xpZW50X2xvY2F0aW9uGAogASgJUg5jbGllbnRM
b2NhdGlvbhpQCg1Ta2lwcGVkVGFibGV0Eh0KCnRhYmxldF91aWQYASABKARSCXRhYmxldFVp
ZBIgCgtpbmNhcm5hdGlvbhgCIAEoDFILaW5jYXJuYXRpb25CsAEKFWNvbS5nb29nbGUuc3Bh
bm5lci52MUINTG9jYXRpb25Qcm90b1ABWjVjbG91ZC5nb29nbGUuY29tL2dvL3NwYW5uZXIv
YXBpdjEvc3Bhbm5lcnBiO3NwYW5uZXJwYqoCF0dvb2dsZS5DbG91ZC5TcGFubmVyLlYxygIX
R29vZ2xlXENsb3VkXFNwYW5uZXJcVjHqAhpHb29nbGU6OkNsb3VkOjpTcGFubmVyOjpWMUra
hwEKBxIFDgCDAwEKvAQKAQwSAw4AEjKxBCBDb3B5cmlnaHQgMjAyNiBHb29nbGUgTExDCgog
TGljZW5zZWQgdW5kZXIgdGhlIEFwYWNoZSBMaWNlbnNlLCBWZXJzaW9uIDIuMCAodGhlICJM
aWNlbnNlIik7CiB5b3UgbWF5IG5vdCB1c2UgdGhpcyBmaWxlIGV4Y2VwdCBpbiBjb21wbGlh
bmNlIHdpdGggdGhlIExpY2Vuc2UuCiBZb3UgbWF5IG9idGFpbiBhIGNvcHkgb2YgdGhlIExp
Y2Vuc2UgYXQKCiAgICAgaHR0cDovL3d3dy5hcGFjaGUub3JnL2xpY2Vuc2VzL0xJQ0VOU0Ut
Mi4wCgogVW5sZXNzIHJlcXVpcmVkIGJ5IGFwcGxpY2FibGUgbGF3IG9yIGFncmVlZCB0byBp
biB3cml0aW5nLCBzb2Z0d2FyZQogZGlzdHJpYnV0ZWQgdW5kZXIgdGhlIExpY2Vuc2UgaXMg
ZGlzdHJpYnV0ZWQgb24gYW4gIkFTIElTIiBCQVNJUywKIFdJVEhPVVQgV0FSUkFOVElFUyBP
UiBDT05ESVRJT05TIE9GIEFOWSBLSU5ELCBlaXRoZXIgZXhwcmVzcyBvciBpbXBsaWVkLgog
U2VlIHRoZSBMaWNlbnNlIGZvciB0aGUgc3BlY2lmaWMgbGFuZ3VhZ2UgZ292ZXJuaW5nIHBl
cm1pc3Npb25zIGFuZAogbGltaXRhdGlvbnMgdW5kZXIgdGhlIExpY2Vuc2UuCgoICgECEgMQ
ABoKCQoCAwASAxIAJgoJCgIDARIDEwAmCggKAQgSAxUANAoJCgIIJRIDFQA0CggKAQgSAxYA
TAoJCgIICxIDFgBMCggKAQgSAxcAIgoJCgIIChIDFwAiCggKAQgSAxgALgoJCgIICBIDGAAu
CggKAQgSAxkALgoJCgIIARIDGQAuCggKAQgSAxoANAoJCgIIKRIDGgA0CggKAQgSAxsAMwoJ
CgIILRIDGwAzCtgECgIEABIEJgA+ARrLBCBBIGBSYW5nZWAgcmVwcmVzZW50cyBhIHJhbmdl
IG9mIGtleXMgaW4gYSBkYXRhYmFzZS4gVGhlIGtleXMgdGhlbXNlbHZlcwogYXJlIGVuY29k
ZWQgaW4gInNvcnRhYmxlIHN0cmluZyBmb3JtYXQiLCBhbHNvIGtub3duIGFzIHNzZm9ybWF0
LiBDb25zdWx0CiBTcGFubmVyJ3Mgb3BlbiBzb3VyY2UgY2xpZW50IGxpYnJhcmllcyBmb3Ig
ZGV0YWlscyBvbiB0aGUgZW5jb2RpbmcuCgogRWFjaCByYW5nZSByZXByZXNlbnRzIGEgY29u
dGlndW91cyByYW5nZSBvZiByb3dzLCBwb3NzaWJseSBmcm9tIG11bHRpcGxlCiB0YWJsZXMv
aW5kZXhlcy4gRWFjaCByYW5nZSBpcyBhc3NvY2lhdGVkIHdpdGggYSBzaW5nbGUgcGF4b3Mg
Z3JvdXAgKGtub3duIGFzCiBhICJncm91cCIgdGhyb3VnaG91dCB0aGlzIEFQSSksIGEgc3Bs
aXQgKHdoaWNoIG5hbWVzIHRoZSBleGFjdCByYW5nZSB3aXRoaW4KIHRoZSBncm91cCksIGFu
ZCBhIGdlbmVyYXRpb24gdGhhdCBjYW4gYmUgdXNlZCB0byBkZXRlcm1pbmUgd2hldGhlciBh
IGdpdmVuCiBgUmFuZ2VgIHJlcHJlc2VudHMgYSBuZXdlciBvciBvbGRlciBsb2NhdGlvbiBm
b3IgdGhlIGtleSByYW5nZS4KCgoKAwQAARIDJggNCmYKBAQAAgASAykCFhpZIFRoZSBzdGFy
dCBrZXkgb2YgdGhlIHJhbmdlLCBpbmNsdXNpdmUuIEVuY29kZWQgaW4gInNvcnRhYmxlIHN0
cmluZyBmb3JtYXQiCiAoc3Nmb3JtYXQpLgoKDAoFBAACAAUSAykCBwoMCgUEAAIAARIDKQgR
CgwKBQQAAgADEgMpFBUKZgoEBAACARIDLQIWGlkgVGhlIGxpbWl0IGtleSBvZiB0aGUgcmFu
Z2UsIGV4Y2x1c2l2ZS4gRW5jb2RlZCBpbiAic29ydGFibGUgc3RyaW5nIGZvcm1hdCIKIChz
c2Zvcm1hdCkuCgoMCgUEAAIBBRIDLQIHCgwKBQQAAgEBEgMtCBEKDAoFBAACAQMSAy0UFQqJ
AQoEBAACAhIDMQIXGnwgVGhlIFVJRCBvZiB0aGUgcGF4b3MgZ3JvdXAgd2hlcmUgdGhpcyBy
YW5nZSBpcyBzdG9yZWQuIFVJRHMgYXJlIHVuaXF1ZQogd2l0aGluIHRoZSBkYXRhYmFzZS4g
UmVmZXJlbmNlcyBgR3JvdXAuZ3JvdXBfdWlkYC4KCgwKBQQAAgIFEgMxAggKDAoFBAACAgES
AzEJEgoMCgUEAAICAxIDMRUWCuMBCgQEAAIDEgM2AhYa1QEgQSBncm91cCBjYW4gc3RvcmUg
bXVsdGlwbGUgcmFuZ2VzIG9mIGtleXMuIEVhY2gga2V5IHJhbmdlIGlzIG5hbWVkIGJ5IGFu
CiBJRCAodGhlIHNwbGl0IElEKS4gV2l0aGluIGEgZ3JvdXAsIHNwbGl0IElEcyBhcmUgdW5p
cXVlLiBUaGUgYHNwbGl0X2lkYAogbmFtZXMgdGhlIGV4YWN0IHNwbGl0IGluIGBncm91cF91
aWRgIHdoZXJlIHRoaXMgcmFuZ2UgaXMgc3RvcmVkLgoKDAoFBAACAwUSAzYCCAoMCgUEAAID
ARIDNgkRCgwKBQQAAgMDEgM2FBUKvAIKBAQAAgQSAz0CFxquAiBgZ2VuZXJhdGlvbmAgaW5k
aWNhdGVzIHRoZSBmcmVzaG5lc3Mgb2YgdGhlIHJhbmdlIGluZm9ybWF0aW9uIGNvbnRhaW5l
ZAogaW4gdGhpcyBwcm90by4gR2VuZXJhdGlvbnMgY2FuIGJlIGNvbXBhcmVkIGxleGljb2dy
YXBoaWNhbGx5OyBpZiBnZW5lcmF0aW9uCiBBIGlzIGdyZWF0ZXIgdGhhbiBnZW5lcmF0aW9u
IEIsIHRoZW4gdGhlIGBSYW5nZWAgY29ycmVzcG9uZGluZyB0byBBIGlzCiBuZXdlciB0aGFu
IHRoZSBgUmFuZ2VgIGNvcnJlc3BvbmRpbmcgdG8gQiwgYW5kIHNob3VsZCBiZSB1c2VkCiBw
cmVmZXJlbnRpYWxseS4KCgwKBQQAAgQFEgM9AgcKDAoFBAACBAESAz0IEgoMCgUEAAIEAxID
PRUWCsIBCgIEARIFQwCPAQEatAEgQSBgVGFibGV0YCByZXByZXNlbnRzIGEgc2luZ2xlIHJl
cGxpY2Egb2YgYSBgR3JvdXBgLiBBIHRhYmxldCBpcyBzZXJ2ZWQgYnkgYQogc2luZ2xlIHNl
cnZlciBhdCBhIHRpbWUsIGFuZCBjYW4gbW92ZSBiZXR3ZWVuIHNlcnZlcnMgZHVlIHRvIHNl
cnZlciBkZWF0aCBvcgogc2ltcGx5IGxvYWQgYmFsYW5jaW5nLgoKCgoDBAEBEgNDCA4KMQoE
BAEEABIERQJOAxojIEluZGljYXRlcyB0aGUgcm9sZSBvZiB0aGUgdGFibGV0LgoKDAoFBAEE
AAESA0UHCwofCgYEAQQAAgASA0cEGRoQIE5vdCBzcGVjaWZpZWQuCgoOCgcEAQQAAgABEgNH
BBQKDgoHBAEEAAIAAhIDRxcYCk0KBgQBBAACARIDSgQTGj4gVGhlIHRhYmxldCBjYW4gcGVy
Zm9ybSByZWFkcyBhbmQgKGlmIGVsZWN0ZWQgbGVhZGVyKSB3cml0ZXMuCgoOCgcEAQQAAgEB
EgNKBA4KDgoHBAEEAAIBAhIDShESCjMKBgQBBAACAhIDTQQSGiQgVGhlIHRhYmxldCBjYW4g
b25seSBwZXJmb3JtIHJlYWRzLgoKDgoHBAEEAAICARIDTQQNCg4KBwQBBAACAgISA00QEQqH
AQoEBAECABIDUgIYGnogVGhlIFVJRCBvZiB0aGUgdGFibGV0LCB1bmlxdWUgd2l0aGluIHRo
ZSBkYXRhYmFzZS4gTWF0Y2hlcyB0aGUKIGB0YWJsZXRfdWlkc2AgYW5kIGBsZWFkZXJfdGFi
bGV0X3VpZGAgZmllbGRzIGluIGBHcm91cGAuCgoMCgUEAQIABRIDUgIICgwKBQQBAgABEgNS
CRMKDAoFBAECAAMSA1IWFwqAAQoEBAECARIDVgIcGnMgVGhlIGFkZHJlc3Mgb2YgdGhlIHNl
cnZlciB0aGF0IGlzIHNlcnZpbmcgdGhpcyB0YWJsZXQgLS0gZWl0aGVyIGFuIElQCiBhZGRy
ZXNzIG9yIEROUyBob3N0bmFtZSBhbmQgYSBwb3J0IG51bWJlci4KCgwKBQQBAgEFEgNWAggK
DAoFBAECAQESA1YJFwoMCgUEAQIBAxIDVhobCm8KBAQBAgISA1oCFhpiIFdoZXJlIHRoaXMg
dGFibGV0IGlzIGxvY2F0ZWQuIFRoaXMgaXMgdGhlIG5hbWUgb2YgYSBHb29nbGUgQ2xvdWQg
cmVnaW9uLAogc3VjaCBhcyAidXMtY2VudHJhbDEiLgoKDAoFBAECAgUSA1oCCAoMCgUEAQIC
ARIDWgkRCgwKBQQBAgIDEgNaFBUKJgoEBAECAxIDXQIQGhkgVGhlIHJvbGUgb2YgdGhlIHRh
YmxldC4KCgwKBQQBAgMGEgNdAgYKDAoFBAECAwESA10HCwoMCgUEAQIDAxIDXQ4PCsMCCgQE
AQIEEgNkAhgatQIgYGluY2FybmF0aW9uYCBpbmRpY2F0ZXMgdGhlIGZyZXNobmVzcyBvZiB0
aGUgdGFibGV0IGluZm9ybWF0aW9uIGNvbnRhaW5lZAogaW4gdGhpcyBwcm90by4gSW5jYXJu
YXRpb25zIGNhbiBiZSBjb21wYXJlZCBsZXhpY29ncmFwaGljYWxseTsgaWYKIGluY2FybmF0
aW9uIEEgaXMgZ3JlYXRlciB0aGFuIGluY2FybmF0aW9uIEIsIHRoZW4gdGhlIGBUYWJsZXRg
CiBjb3JyZXNwb25kaW5nIHRvIEEgaXMgbmV3ZXIgdGhhbiB0aGUgYFRhYmxldGAgY29ycmVz
cG9uZGluZyB0byBCLCBhbmQKIHNob3VsZCBiZSB1c2VkIHByZWZlcmVudGlhbGx5LgoKDAoF
BAECBAUSA2QCBwoMCgUEAQIEARIDZAgTCgwKBQQBAgQDEgNkFhcK7g0KBAQBAgUSBIcBAhYa
3w0gRGlzdGFuY2VzIGhlbHAgdGhlIGNsaWVudCBwaWNrIHRoZSBjbG9zZXN0IHRhYmxldCBv
dXQgb2YgdGhlIGxpc3Qgb2YKIHRhYmxldHMgZm9yIGEgZ2l2ZW4gcmVxdWVzdC4gVGFibGV0
cyB3aXRoIGxvd2VyIGRpc3RhbmNlcyBzaG91bGQgZ2VuZXJhbGx5CiBiZSBwcmVmZXJyZWQu
IFRhYmxldHMgd2l0aCB0aGUgc2FtZSBkaXN0YW5jZSBhcmUgYXBwcm94aW1hdGVseSBlcXVh
bGx5CiBjbG9zZTsgdGhlIGNsaWVudCBjYW4gY2hvb3NlIGFyYml0cmFyaWx5LgoKIERpc3Rh
bmNlcyBkbyBub3QgY29ycmVzcG9uZCBwcmVjaXNlbHkgdG8gZXhwZWN0ZWQgbGF0ZW5jeSwg
Z2VvZ3JhcGhpY2FsCiBkaXN0YW5jZSwgb3IgYW55dGhpbmcgZWxzZS4gRGlzdGFuY2VzIHNo
b3VsZCBiZSBjb21wYXJlZCBvbmx5IGJldHdlZW4KIHRhYmxldHMgb2YgdGhlIHNhbWUgZ3Jv
dXA7IHRoZXkgYXJlIG5vdCBtZWFuaW5nZnVsIGJldHdlZW4gZGlmZmVyZW50CiBncm91cHMu
CgogQSB2YWx1ZSBvZiB6ZXJvIGluZGljYXRlcyB0aGF0IHRoZSB0YWJsZXQgbWF5IGJlIGlu
IHRoZSBzYW1lIHpvbmUgYXMKIHRoZSBjbGllbnQsIGFuZCBoYXZlIG1pbmltdW0gbmV0d29y
ayBsYXRlbmN5LiBBIHZhbHVlIGxlc3MgdGhhbiBvciBlcXVhbCB0bwogZml2ZSBpbmRpY2F0
ZXMgdGhhdCB0aGUgdGFibGV0IGlzIHRob3VnaHQgdG8gYmUgaW4gdGhlIHNhbWUgcmVnaW9u
IGFzIHRoZQogY2xpZW50LCBhbmQgbWF5IGhhdmUgYSBmZXcgbWlsbGlzZWNvbmRzIG9mIG5l
dHdvcmsgbGF0ZW5jeS4gVmFsdWVzIGdyZWF0ZXIKIHRoYW4gZml2ZSBhcmUgbW9zdCBsaWtl
bHkgaW4gYSBkaWZmZXJlbnQgcmVnaW9uLCB3aXRoIG5vbi10cml2aWFsIG5ldHdvcmsKIGxh
dGVuY3kuCgogQ2xpZW50cyBzaG91bGQgdXNlIHRoZSBmb2xsb3dpbmcgYWxnb3JpdGhtOgog
ICAqIElmIHRoZSByZXF1ZXN0IGlzIHVzaW5nIGEgZGlyZWN0ZWQgcmVhZCwgZWxpbWluYXRl
IGFueSB0YWJsZXRzIHRoYXQKICAgICBkbyBub3QgbWF0Y2ggdGhlIGRpcmVjdGVkIHJlYWQn
cyB0YXJnZXQgem9uZSBhbmQvb3IgcmVwbGljYSB0eXBlLgogICAqIChSZWFkLXdyaXRlIHRy
YW5zYWN0aW9ucyBvbmx5KSBDaG9vc2UgbGVhZGVyIHRhYmxldCBpZiBpdCBoYXMgYW4KICAg
ICBkaXN0YW5jZSA8PTUuCiAgICogR3JvdXAgYW5kIHNvcnQgdGFibGV0cyBieSBkaXN0YW5j
ZS4gQ2hvb3NlIGEgcmFuZG9tCiAgICAgdGFibGV0IHdpdGggdGhlIGxvd2VzdCBkaXN0YW5j
ZS4gSWYgdGhlIHJlcXVlc3QKICAgICBpcyBub3QgYSBkaXJlY3RlZCByZWFkLCBvbmx5IGNv
bnNpZGVyIHJlcGxpY2FzIHdpdGggZGlzdGFuY2VzIDw9NS4KICAgKiBTZW5kIHRoZSByZXF1
ZXN0IHRvIHRoZSBmYWxsYmFjayBlbmRwb2ludC4KCiBUaGUgdGFibGV0IHBpY2tlZCBieSB0
aGlzIGFsZ29yaXRobSBtYXkgYmUgc2tpcHBlZCwgZWl0aGVyIGJlY2F1c2UgaXQgaXMKIG1h
cmtlZCBhcyBgc2tpcGAgYnkgdGhlIHNlcnZlciBvciBiZWNhdXNlIHRoZSBjb3JyZXNwb25k
aW5nIHNlcnZlciBpcwogdW5yZWFjaGFibGUsIGZsb3cgY29udHJvbGxlZCwgZXRjLiBTa2lw
cGVkIHRhYmxldHMgc2hvdWxkIGJlIGFkZGVkIHRvIHRoZQogYHNraXBwZWRfdGFibGV0X3Vp
ZGAgZmllbGQgaW4gYFJvdXRpbmdIaW50YDsgdGhlIGFsZ29yaXRobSBhYm92ZSBzaG91bGQK
IHRoZW4gYmUgcmUtcnVuIHdpdGhvdXQgaW5jbHVkaW5nIHRoZSBza2lwcGVkIHRhYmxldChz
KSB0byBwaWNrIHRoZSBuZXh0CiBiZXN0IHRhYmxldC4KCg0KBQQBAgUFEgSHAQIICg0KBQQB
AgUBEgSHAQkRCg0KBQQBAgUDEgSHARQVCtkCCgQEAQIGEgSOAQIQGsoCIElmIHRydWUsIHRo
ZSB0YWJsZXQgc2hvdWxkIG5vdCBiZSBjaG9zZW4gYnkgdGhlIGNsaWVudC4gVHlwaWNhbGx5
LCB0aGlzCiBzaWduYWxzIHRoYXQgdGhlIHRhYmxldCBpcyB1bmhlYWx0aHkgaW4gc29tZSB3
YXkuIFRhYmxldHMgd2l0aCBgc2tpcGAKIHNldCB0byB0cnVlIHNob3VsZCBiZSByZXBvcnRl
ZCBiYWNrIHRvIHRoZSBzZXJ2ZXIgaW4KIGBSb3V0aW5nSGludC5za2lwcGVkX3RhYmxldF91
aWRgOyB0aGlzIGN1ZXMgdGhlIHNlcnZlciB0byBzZW5kIHVwZGF0ZWQKIGluZm9ybWF0aW9u
IGZvciB0aGlzIHRhYmxldCBzaG91bGQgaXQgYmVjb21lIHVzYWJsZSBhZ2Fpbi4KCg0KBQQB
AgYFEgSOAQIGCg0KBQQBAgYBEgSOAQcLCg0KBQQBAgYDEgSOAQ4PCuMBCgIEAhIGlAEAqgEB
GtQBIEEgYEdyb3VwYCByZXByZXNlbnRzIGEgcGF4b3MgZ3JvdXAgaW4gYSBkYXRhYmFzZS4g
QSBncm91cCBpcyBhIHNldCBvZgogdGFibGV0cyB0aGF0IGFyZSByZXBsaWNhdGVkIGFjcm9z
cyBtdWx0aXBsZSBzZXJ2ZXJzLiBHcm91cHMgbWF5IGhhdmUgYSBsZWFkZXIKIHRhYmxldC4g
R3JvdXBzIHN0b3JlIG9uZSAob3Igc29tZXRpbWVzIG1vcmUpIHJhbmdlcyBvZiBrZXlzLgoK
CwoDBAIBEgSUAQgNCnIKBAQCAgASBJcBAhcaZCBUaGUgVUlEIG9mIHRoZSBwYXhvcyBncm91
cCwgdW5pcXVlIHdpdGhpbiB0aGUgZGF0YWJhc2UuIE1hdGNoZXMgdGhlCiBgZ3JvdXBfdWlk
YCBmaWVsZCBpbiBgUmFuZ2VgLgoKDQoFBAICAAUSBJcBAggKDQoFBAICAAESBJcBCRIKDQoF
BAICAAMSBJcBFRYKlAIKBAQCAgESBJ4BAh4ahQIgQSBsaXN0IG9mIHRhYmxldHMgdGhhdCBh
cmUgcGFydCBvZiB0aGUgZ3JvdXAuIE5vdGUgdGhhdCB0aGlzIGxpc3QgbWF5IG5vdAogYmUg
ZXhoYXVzdGl2ZTsgaXQgd2lsbCBvbmx5IGluY2x1ZGUgdGFibGV0cyB0aGUgc2VydmVyIGNv
bnNpZGVycyB1c2VmdWwKIHRvIHRoZSBjbGllbnQuIFRoZSByZXR1cm5lZCBsaXN0IGlzIG9y
ZGVyZWQgYXNjZW5kaW5nIGJ5IGRpc3RhbmNlLgoKIFRhYmxldCBVSURzIHJlZmVyZW5jZSBg
VGFibGV0LnRhYmxldF91aWRgLgoKDQoFBAICAQQSBJ4BAgoKDQoFBAICAQYSBJ4BCxEKDQoF
BAICAQESBJ4BEhkKDQoFBAICAQMSBJ4BHB0KiAEKBAQCAgISBKIBAhkaeiBUaGUgbGFzdCBr
bm93biBsZWFkZXIgdGFibGV0IG9mIHRoZSBncm91cCBhcyBhbiBpbmRleCBpbnRvIGB0YWJs
ZXRzYC4gTWF5CiBiZSBuZWdhdGl2ZSBpZiB0aGUgZ3JvdXAgaGFzIG5vIGtub3duIGxlYWRl
ci4KCg0KBQQCAgIFEgSiAQIHCg0KBQQCAgIBEgSiAQgUCg0KBQQCAgIDEgSiARcYCtwCCgQE
AgIDEgSpAQIXGs0CIGBnZW5lcmF0aW9uYCBpbmRpY2F0ZXMgdGhlIGZyZXNobmVzcyBvZiB0
aGUgZ3JvdXAgaW5mb3JtYXRpb24gKGluY2x1ZGluZwogbGVhZGVyIGluZm9ybWF0aW9uKSBj
b250YWluZWQgaW4gdGhpcyBwcm90by4gR2VuZXJhdGlvbnMgY2FuIGJlIGNvbXBhcmVkCiBs
ZXhpY29ncmFwaGljYWxseTsgaWYgZ2VuZXJhdGlvbiBBIGlzIGdyZWF0ZXIgdGhhbiBnZW5l
cmF0aW9uIEIsIHRoZW4gdGhlCiBgR3JvdXBgIGNvcnJlc3BvbmRpbmcgdG8gQSBpcyBuZXdl
ciB0aGFuIHRoZSBgR3JvdXBgIGNvcnJlc3BvbmRpbmcgdG8gQiwKIGFuZCBzaG91bGQgYmUg
dXNlZCBwcmVmZXJlbnRpYWxseS4KCg0KBQQCAgMFEgSpAQIHCg0KBQQCAgMBEgSpAQgSCg0K
BQQCAgMDEgSpARUWCqADCgIEAxIGsgEAhQIBGpEDIEEgYEtleVJlY2lwZWAgcHJvdmlkZXMg
dGhlIG1ldGFkYXRhIHJlcXVpcmVkIHRvIHRyYW5zbGF0ZSByZWFkcywgbXV0YXRpb25zLAog
YW5kIHF1ZXJpZXMgaW50byBhIGJ5dGUgYXJyYXkgaW4gInNvcnRhYmxlIHN0cmluZyBmb3Jt
YXQiIChzc2Zvcm1hdCl0aGF0IGNhbgogYmUgdXNlZCB3aXRoIGBSYW5nZWBzIHRvIHJvdXRl
IHJlcXVlc3RzLiBOb3RlIHRoYXQgdGhlIGNsaWVudCAqbXVzdCogdG9sZXJhdGUKIGBLZXlS
ZWNpcGVgcyB0aGF0IGFwcGVhciB0byBiZSBpbnZhbGlkLCBzaW5jZSB0aGUgYEtleVJlY2lw
ZWAgZm9ybWF0IG1heQogY2hhbmdlIG92ZXIgdGltZS4gUmVxdWVzdHMgd2l0aCBpbnZhbGlk
IGBLZXlSZWNpcGVgcyBzaG91bGQgYmUgcm91dGVkIHRvIGEKIGRlZmF1bHQgc2VydmVyLgoK
CwoDBAMBEgSyAQgRCpcBCgQEAwMAEga1AQLzAQMahgEgQW4gc3Nmb3JtYXQga2V5IGlzIGNv
bXBvc2VkIG9mIGEgc2VxdWVuY2Ugb2YgdGFnIG51bWJlcnMgYW5kIGtleSBjb2x1bW4KIHZh
bHVlcy4gYFBhcnRgIHJlcHJlc2VudHMgYSBzaW5nbGUgdGFnIG9yIGtleSBjb2x1bW4gdmFs
dWUuCgoNCgUEAwMAARIEtQEKDgo+CgYEAwMABAASBrcBBMABBRosIFRoZSByZW1haW5pbmcg
ZmllbGRzIGVuY29kZSBjb2x1bW4gdmFsdWVzLgoKDwoHBAMDAAQAARIEtwEJDgo9CggEAwMA
BAACABIEuQEGHBorIERlZmF1bHQgdmFsdWUsIGVxdWl2YWxlbnQgdG8gYEFTQ0VORElOR2Au
CgoRCgkEAwMABAACAAESBLkBBhcKEQoJBAMDAAQAAgACEgS5ARobClkKCAQDAwAEAAIBEgS8
AQYUGkcgVGhlIGtleSBpcyBhc2NlbmRpbmcgLSBjb3JyZXNwb25kcyB0byBgQVNDYCBpbiB0
aGUgc2NoZW1hIGRlZmluaXRpb24uCgoRCgkEAwMABAACAQESBLwBBg8KEQoJBAMDAAQAAgEC
EgS8ARITClsKCAQDAwAEAAICEgS/AQYVGkkgVGhlIGtleSBpcyBkZXNjZW5kaW5nIC0gY29y
cmVzcG9uZHMgdG8gYERFU0NgIGluIHRoZSBzY2hlbWEgZGVmaW5pdGlvbi4KChEKCQQDAwAE
AAICARIEvwEGEAoRCgkEAwMABAACAgISBL8BExQKtgEKBgQDAwAEARIGxQEE0QEFGqMBIFRo
ZSBudWxsIG9yZGVyIG9mIHRoZSBrZXkgY29sdW1uLiBUaGlzIGRpY3RhdGVzIHdoZXJlIE5V
TEwgdmFsdWVzIHNvcnQKIGluIHRoZSBzb3J0ZWQgb3JkZXIuIE5vdGUgdGhhdCBjb2x1bW5z
IHdoaWNoIGFyZSBgTk9UIE5VTExgIGNhbiBoYXZlIGEKIHNwZWNpYWwgZW5jb2RpbmcuCgoP
CgcEAwMABAEBEgTFAQkSCjgKCAQDAwAEAQIAEgTHAQYhGiYgRGVmYXVsdCB2YWx1ZS4gVGhp
cyB2YWx1ZSBpcyB1bnVzZWQuCgoRCgkEAwMABAECAAESBMcBBhwKEQoJBAMDAAQBAgACEgTH
AR8gCkAKCAQDAwAEAQIBEgTKAQYWGi4gTlVMTCB2YWx1ZXMgc29ydCBiZWZvcmUgYW55IG5v
bi1OVUxMIHZhbHVlcy4KChEKCQQDAwAEAQIBARIEygEGEQoRCgkEAwMABAECAQISBMoBFBUK
PwoIBAMDAAQBAgISBM0BBhUaLSBOVUxMIHZhbHVlcyBzb3J0IGFmdGVyIGFueSBub24tTlVM
TCB2YWx1ZXMuCgoRCgkEAwMABAECAgESBM0BBhAKEQoJBAMDAAQBAgICEgTNARMUCjwKCAQD
AwAEAQIDEgTQAQYTGiogVGhlIGNvbHVtbiBkb2VzIG5vdCBzdXBwb3J0IE5VTEwgdmFsdWVz
LgoKEQoJBAMDAAQBAgMBEgTQAQYOChEKCQQDAwAEAQIDAhIE0AEREgqLAQoGBAMDAAIAEgTV
AQQTGnsgSWYgbm9uLXplcm8sIGB0YWdgIGlzIHRoZSBvbmx5IGZpZWxkIHByZXNlbnQgaW4g
dGhpcyBgUGFydGAuIFRoZSBwYXJ0CiBpcyBlbmNvZGVkIGJ5IGFwcGVuZGluZyBgdGFnYCB0
byB0aGUgc3Nmb3JtYXQga2V5LgoKDwoHBAMDAAIABRIE1QEECgoPCgcEAwMAAgABEgTVAQsO
Cg8KBwQDAwACAAMSBNUBERIKawoGBAMDAAIBEgTZAQQUGlsgV2hldGhlciB0aGUga2V5IGNv
bHVtbiBpcyBzb3J0ZWQgYXNjZW5kaW5nIG9yIGRlc2NlbmRpbmcuIE9ubHkgcHJlc2VudAog
aWYgYHRhZ2AgaXMgemVyby4KCg8KBwQDAwACAQYSBNkBBAkKDwoHBAMDAAIBARIE2QEKDwoP
CgcEAwMAAgEDEgTZARITCmQKBgQDAwACAhIE3QEEHRpUIEhvdyBOVUxMcyBhcmUgcmVwcmVz
ZW50ZWQgaW4gdGhlIGVuY29kZWQga2V5IHBhcnQuIE9ubHkgcHJlc2VudCBpZiBgdGFnYAog
aXMgemVyby4KCg8KBwQDAwACAgYSBN0BBA0KDwoHBAMDAAICARIE3QEOGAoPCgcEAwMAAgID
EgTdARscCkoKBgQDAwACAxIE4AEEEho6IFRoZSB0eXBlIG9mIHRoZSBrZXkgcGFydC4gT25s
eSBwcmVzZW50IGlmIGB0YWdgIGlzIHplcm8uCgoPCgcEAwMAAgMGEgTgAQQICg8KBwQDAwAC
AwESBOABCQ0KDwoHBAMDAAIDAxIE4AEQEQoyCgYEAwMACAASBuMBBO4BBRogIE9ubHkgcHJl
c2VudCBpZiBgdGFnYCBpcyB6ZXJvLgoKDwoHBAMDAAgAARIE4wEKFApMCgYEAwMAAgQSBOUB
BhwaPCBgaWRlbnRpZmllcmAgaXMgdGhlIG5hbWUgb2YgdGhlIGNvbHVtbiBvciBxdWVyeSBw
YXJhbWV0ZXIuCgoPCgcEAwMAAgQFEgTlAQYMCg8KBwQDAwACBAESBOUBDRcKDwoHBAMDAAIE
AxIE5QEaGwp1CgYEAwMAAgUSBOkBBiYaZSBUaGUgY29uc3RhbnQgdmFsdWUgb2YgdGhlIGtl
eSBwYXJ0LgogSXQgaXMgcHJlc2VudCB3aGVuIHF1ZXJ5IHVzZXMgYSBjb25zdGFudCBhcyBh
IHBhcnQgb2YgdGhlIGtleS4KCg8KBwQDAwACBQYSBOkBBhsKDwoHBAMDAAIFARIE6QEcIQoP
CgcEAwMAAgUDEgTpASQlCnsKBgQDAwACBhIE7QEGFhprIElmIHRydWUsIHRoZSBjbGllbnQg
aXMgcmVzcG9uc2libGUgdG8gZmlsbCBpbiB0aGUgdmFsdWUgcmFuZG9tbHkuCiBJdCdzIHJl
bGV2YW50IG9ubHkgZm9yIHRoZSBJTlQ2NCB0eXBlLgoKDwoHBAMDAAIGBRIE7QEGCgoPCgcE
AwMAAgYBEgTtAQsRCg8KBwQDAwACBgMSBO0BFBUKgQEKBgQDAwACBxIE8gEEKhpxIEl0IGlz
IGEgcmVwZWF0ZWQgZmllbGQgdG8gc3VwcG9ydCBmZXRjaGluZyBrZXkgY29sdW1ucyBmcm9t
IG5lc3RlZAogc3RydWN0cywgc3VjaCBhcyBgU1RSVUNUYCBxdWVyeSBwYXJhbWV0ZXJzLgoK
DwoHBAMDAAIHBBIE8gEEDAoPCgcEAwMAAgcFEgTyAQ0SCg8KBwQDAwACBwESBPIBEyUKDwoH
BAMDAAIHAxIE8gEoKQreAQoEBAMIABIG+AECgQIDGs0BIEEgcmVjaXBlIGNhbiBiZSBhc3Nv
Y2lhdGVkIHdpdGggYSB0YWJsZSwgaW5kZXgsIG9yIHF1ZXJ5LiBUYWJsZXMgcmVjaXBlcwog
YXJlIHVzZWQgdG8gZW5jb2RlIHJlYWQgYW5kIHdyaXRlIGtleXM7IGluZGV4IHJlY2lwZXMg
YXJlIHVzZWQgZm9yIGluZGV4CiByZWFkcywgYW5kIHF1ZXJ5IHJlY2lwZXMgYXJlIHVzZWQg
b25seSBmb3IgU1FMIHF1ZXJpZXMuCgoNCgUEAwgAARIE+AEIDgpJCgQEAwIAEgT6AQQaGjsg
QSB0YWJsZSBuYW1lLCBtYXRjaGluZyB0aGUgbmFtZSBmcm9tIHRoZSBkYXRhYmFzZSBzY2hl
bWEuCgoNCgUEAwIABRIE+gEECgoNCgUEAwIAARIE+gELFQoNCgUEAwIAAxIE+gEYGQpKCgQE
AwIBEgT9AQQaGjwgQW4gaW5kZXggbmFtZSwgbWF0Y2hpbmcgdGhlIG5hbWUgZnJvbSB0aGUg
ZGF0YWJhc2Ugc2NoZW1hLgoKDQoFBAMCAQUSBP0BBAoKDQoFBAMCAQESBP0BCxUKDQoFBAMC
AQMSBP0BGBkKSAoEBAMCAhIEgAIEHRo6IFRoZSBVSUQgb2YgYSBxdWVyeSwgbWF0Y2hpbmcg
dGhlIFVJRCBmcm9tIGBSb3V0aW5nSGludGAuCgoNCgUEAwICBRIEgAIECgoNCgUEAwICARIE
gAILGAoNCgUEAwICAxIEgAIbHApNCgQEAwIDEgSEAgIZGj8gUGFydHMgYXJlIGluIHRoZSBv
cmRlciB0aGV5IHNob3VsZCBhcHBlYXIgaW4gdGhlIGVuY29kZWQga2V5LgoKDQoFBAMCAwQS
BIQCAgoKDQoFBAMCAwYSBIQCCw8KDQoFBAMCAwESBIQCEBQKDQoFBAMCAwMSBIQCFxgKaAoC
BAQSBokCAJQCARpaIEEgYFJlY2lwZUxpc3RgIGNvbnRhaW5zIGEgbGlzdCBvZiBgS2V5UmVj
aXBlYHMsIHdoaWNoIHNoYXJlIHRoZSBzYW1lCiBzY2hlbWEgZ2VuZXJhdGlvbi4KCgsKAwQE
ARIEiQIIEgqcAwoEBAQCABIEkAICHhqNAyBUaGUgc2NoZW1hIGdlbmVyYXRpb24gb2YgdGhl
IHJlY2lwZXMuIFRvIGJlIHNlbnQgdG8gdGhlIHNlcnZlciBpbgogYFJvdXRpbmdIaW50LnNj
aGVtYV9nZW5lcmF0aW9uYCB3aGVuZXZlciBvbmUgb2YgdGhlIHJlY2lwZXMgaXMgdXNlZC4K
IGBzY2hlbWFfZ2VuZXJhdGlvbmAgdmFsdWVzIGFyZSBjb21wYXJhYmxlIHdpdGggZWFjaCBv
dGhlcjsgaWYgZ2VuZXJhdGlvbiBBCiBjb21wYXJlcyBncmVhdGVyIHRoYW4gZ2VuZXJhdGlv
biBCLCB0aGVuIEEgaXMgYSBtb3JlIHJlY2VudCBzY2hlbWEgdGhhbiBCLgogQ2xpZW50cyBz
aG91bGQgaW4gZ2VuZXJhbCBhaW0gdG8gY2FjaGUgb25seSB0aGUgbGF0ZXN0IHNjaGVtYSBn
ZW5lcmF0aW9uLAogYW5kIGRpc2NhcmQgbW9yZSBzdGFsZSByZWNpcGVzLgoKDQoFBAQCAAUS
BJACAgcKDQoFBAQCAAESBJACCBkKDQoFBAQCAAMSBJACHB0KLwoEBAQCARIEkwICIBohIEEg
bGlzdCBvZiByZWNpcGVzIHRvIGJlIGNhY2hlZC4KCg0KBQQEAgEEEgSTAgIKCg0KBQQEAgEG
EgSTAgsUCg0KBQQEAgEBEgSTAhUbCg0KBQQEAgEDEgSTAh4fCqQDCgIEBRIGnAIAqgIBGpUD
IEEgYENhY2hlVXBkYXRlYCBleHByZXNzZXMgYSBzZXQgb2YgY2hhbmdlcyB0aGUgY2xpZW50
IHNob3VsZCBpbmNvcnBvcmF0ZSBpbnRvCiBpdHMgbG9jYXRpb24gY2FjaGUuIFRoZXNlIGNo
YW5nZXMgbWF5IG9yIG1heSBub3QgYmUgbmV3ZXIgdGhhbiB3aGF0IHRoZQogY2xpZW50IGhh
cyBpbiBpdHMgY2FjaGUsIGFuZCBzaG91bGQgYmUgZGlzY2FyZGVkIGlmIG5lY2Vzc2FyeS4g
YENhY2hlVXBkYXRlYHMKIGNhbiBiZSBvYnRhaW5lZCBpbiByZXNwb25zZSB0byByZXF1ZXN0
cyB0aGF0IGluY2x1ZGVkIGEgYFJvdXRpbmdIaW50YAogZmllbGQsIGJ1dCBtYXkgYWxzbyBi
ZSBvYnRhaW5lZCBieSBleHBsaWNpdCBsb2NhdGlvbi1mZXRjaGluZyBSUENzIHdoaWNoIG1h
eQogYmUgYWRkZWQgaW4gdGhlIGZ1dHVyZS4KCgsKAwQFARIEnAIIEwryAQoEBAUCABIEoAIC
GRrjASBBbiBpbnRlcm5hbCBJRCBmb3IgdGhlIGRhdGFiYXNlLiBEYXRhYmFzZSBuYW1lcyBj
YW4gYmUgcmV1c2VkIGlmIGEgZGF0YWJhc2UKIGlzIGRlbGV0ZWQgYW5kIHJlLWNyZWF0ZWQu
IEVhY2ggdGltZSB0aGUgZGF0YWJhc2UgaXMgcmUtY3JlYXRlZCwgaXQgd2lsbAogZ2V0IGEg
bmV3IGRhdGFiYXNlIElELCB3aGljaCB3aWxsIG5ldmVyIGJlIHJlLXVzZWQgZm9yIGFueSBv
dGhlciBkYXRhYmFzZS4KCg0KBQQFAgAFEgSgAgIICg0KBQQFAgABEgSgAgkUCg0KBQQFAgAD
EgSgAhcYCi4KBAQFAgESBKMCAhsaICBBIGxpc3Qgb2YgcmFuZ2VzIHRvIGJlIGNhY2hlZC4K
Cg0KBQQFAgEEEgSjAgIKCg0KBQQFAgEGEgSjAgsQCg0KBQQFAgEBEgSjAhEWCg0KBQQFAgED
EgSjAhkaCi4KBAQFAgISBKYCAhsaICBBIGxpc3Qgb2YgZ3JvdXBzIHRvIGJlIGNhY2hlZC4K
Cg0KBQQFAgIEEgSmAgIKCg0KBQQFAgIGEgSmAgsQCg0KBQQFAgIBEgSmAhEWCg0KBQQFAgID
EgSmAhkaCi8KBAQFAgMSBKkCAh0aISBBIGxpc3Qgb2YgcmVjaXBlcyB0byBiZSBjYWNoZWQu
CgoNCgUEBQIDBhIEqQICDAoNCgUEBQIDARIEqQINGAoNCgUEBQIDAxIEqQIbHAqQBgoCBAYS
BroCAIMDARqBBiBgUm91dGluZ0hpbnRgIGNhbiBiZSBvcHRpb25hbGx5IGFkZGVkIHRvIGxv
Y2F0aW9uLWF3YXJlIFNwYW5uZXIKIHJlcXVlc3RzLiBJdCBnaXZlcyB0aGUgc2VydmVyIGhp
bnRzIHRoYXQgY2FuIGJlIHVzZWQgdG8gcm91dGUgdGhlIHJlcXVlc3QgdG8KIGFuIGFwcHJv
cHJpYXRlIHNlcnZlciwgcG90ZW50aWFsbHkgc2lnbmlmaWNhbnRseSBkZWNyZWFzaW5nIGxh
dGVuY3kgYW5kCiBpbXByb3ZpbmcgdGhyb3VnaHB1dC4gVG8gYWNoaWV2ZSBpbXByb3ZlZCBw
ZXJmb3JtYW5jZSwgbW9zdCBmaWVsZHMgbXVzdCBiZQogZmlsbGVkIGluIHdpdGggYWNjdXJh
dGUgdmFsdWVzLgoKIFRoZSBwcmVzZW5jZSBvZiBhIHZhbGlkIGBSb3V0aW5nSGludGAgdGVs
bHMgdGhlIHNlcnZlciB0aGF0IHRoZSBjbGllbnQKIGlzIGxvY2F0aW9uLWF3YXJlLgoKIGBS
b3V0aW5nSGludGAgZG9lcyBub3QgY2hhbmdlIHRoZSBzZW1hbnRpY3Mgb2YgdGhlIHJlcXVl
c3Q7IGl0IGlzCiBwdXJlbHkgYSBwZXJmb3JtYW5jZSBoaW50OyB0aGUgcmVxdWVzdCB3aWxs
IHBlcmZvcm0gdGhlIHNhbWUgYWN0aW9ucyBvbiB0aGUKIGRhdGFiYXNlJ3MgZGF0YSBhcyBp
ZiBgUm91dGluZ0hpbnRgIHdlcmUgbm90IHByZXNlbnQuIEhvd2V2ZXIsIGlmCiB0aGUgYFJv
dXRpbmdIaW50YCBpcyBpbmNvbXBsZXRlIG9yIGluY29ycmVjdCwgdGhlIHJlc3BvbnNlIG1h
eSBpbmNsdWRlCiBhIGBDYWNoZVVwZGF0ZWAgdGhlIGNsaWVudCBjYW4gdXNlIHRvIGNvcnJl
Y3QgaXRzIGxvY2F0aW9uIGNhY2hlLgoKCwoDBAYBEgS6AggTCm0KBAQGAwASBr0CAsMCAxpd
IEEgdGFibGV0IHRoYXQgd2FzIHNraXBwZWQgYnkgdGhlIGNsaWVudC4gU2VlIGBUYWJsZXQu
dGFibGV0X3VpZGAgYW5kCiBgVGFibGV0LmluY2FybmF0aW9uYC4KCg0KBQQGAwABEgS9AgoX
ClkKBgQGAwACABIEvwIEGhpJIFRoZSB0YWJsZXQgVUlEIG9mIHRoZSB0YWJsZXQgdGhhdCB3
YXMgc2tpcHBlZC4gU2VlIGBUYWJsZXQudGFibGV0X3VpZGAuCgoPCgcEBgMAAgAFEgS/AgQK
Cg8KBwQGAwACAAESBL8CCxUKDwoHBAYDAAIAAxIEvwIYGQpbCgYEBgMAAgESBMICBBoaSyBU
aGUgaW5jYXJuYXRpb24gb2YgdGhlIHRhYmxldCB0aGF0IHdhcyBza2lwcGVkLiBTZWUgYFRh
YmxldC5pbmNhcm5hdGlvbmAuCgoPCgcEBgMAAgEFEgTCAgQJCg8KBwQGAwACAQESBMICChUK
DwoHBAYDAAIBAxIEwgIYGQreAwoEBAYCABIEzQICGxrPAyBBIHNlc3Npb24tc2NvcGVkIHVu
aXF1ZSBJRCBmb3IgdGhlIG9wZXJhdGlvbiwgY29tcHV0ZWQgY2xpZW50LXNpZGUuCiBSZXF1
ZXN0cyB3aXRoIHRoZSBzYW1lIGBvcGVyYXRpb25fdWlkYCBzaG91bGQgaGF2ZSBhIHNoYXJl
ZCAnc2hhcGUnLAogbWVhbmluZyB0aGF0IHNvbWUgZmllbGRzIGFyZSBleHBlY3RlZCB0byBi
ZSB0aGUgc2FtZSwgc3VjaCBhcyB0aGUgU1FMCiBxdWVyeSwgdGhlIHRhcmdldCB0YWJsZS9j
b2x1bW5zIChmb3IgcmVhZHMpIGV0Yy4gUmVxdWVzdHMgd2l0aCB0aGUgc2FtZQogYG9wZXJh
dGlvbl91aWRgIGFyZSBtZWFudCB0byBkaWZmZXIgb25seSBpbiBmaWVsZHMgbGlrZSBrZXlz
L2tleQogcmFuZ2VzL3F1ZXJ5IHBhcmFtZXRlcnMsIHRyYW5zYWN0aW9uIElEcywgZXRjLgoK
IGBvcGVyYXRpb25fdWlkYCBtdXN0IGJlIG5vbi16ZXJvIGZvciBgUm91dGluZ0hpbnRgIHRv
IGJlIHZhbGlkLgoKDQoFBAYCAAUSBM0CAggKDQoFBAYCAAESBM0CCRYKDQoFBAYCAAMSBM0C
GRoKyQEKBAQGAgESBNICAhkaugEgVGhlIGRhdGFiYXNlIElEIG9mIHRoZSBkYXRhYmFzZSBi
ZWluZyBhY2Nlc3NlZCwgc2VlCiBgQ2FjaGVVcGRhdGUuZGF0YWJhc2VfaWRgLiBTaG91bGQg
bWF0Y2ggdGhlIGNhY2hlIGVudHJpZXMgdGhhdCB3ZXJlIHVzZWQKIHRvIGdlbmVyYXRlIHRo
ZSByZXN0IG9mIHRoZSBmaWVsZHMgaW4gdGhpcyBgUm91dGluZ0hpbnRgLgoKDQoFBAYCAQUS
BNICAggKDQoFBAYCAQESBNICCRQKDQoFBAYCAQMSBNICFxgKjwEKBAQGAgISBNYCAh4agAEg
VGhlIHNjaGVtYSBnZW5lcmF0aW9uIG9mIHRoZSByZWNpcGUgdGhhdCB3YXMgdXNlZCB0byBn
ZW5lcmF0ZSBga2V5YCBhbmQKIGBsaW1pdF9rZXlgLiBTZWUgYWxzbyBgUmVjaXBlTGlzdC5z
Y2hlbWFfZ2VuZXJhdGlvbmAuCgoNCgUEBgICBRIE1gICBwoNCgUEBgICARIE1gIIGQoNCgUE
BgICAxIE1gIcHQrTAwoEBAYCAxIE4AICEBrEAyBUaGUga2V5IC8ga2V5IHJhbmdlIHRoYXQg
dGhpcyByZXF1ZXN0IGFjY2Vzc2VzLiBGb3Igb3BlcmF0aW9ucyB0aGF0CiBhY2Nlc3MgYSBz
aW5nbGUga2V5LCBga2V5YCBzaG91bGQgYmUgc2V0IGFuZCBgbGltaXRfa2V5YCBzaG91bGQg
YmUgZW1wdHkuCiBGb3Igb3BlcmF0aW9ucyB0aGF0IGFjY2VzcyBhIGtleSByYW5nZSwgYGtl
eWAgYW5kIGBsaW1pdF9rZXlgIHNob3VsZCBib3RoCiBiZSBzZXQsIHRvIHRoZSBpbmNsdXNp
dmUgc3RhcnQgYW5kIGV4Y2x1c2l2ZSBlbmQgb2YgdGhlIHJhbmdlIHJlc3BlY3RpdmVseS4K
CiBUaGUga2V5cyBhcmUgZW5jb2RlZCBpbiAic29ydGFibGUgc3RyaW5nIGZvcm1hdCIgKHNz
Zm9ybWF0KSwgdXNpbmcgYQogYEtleVJlY2lwZWAgdGhhdCBpcyBhcHByb3ByaWF0ZSBmb3Ig
dGhlIHJlcXVlc3QuIFNlZSBgS2V5UmVjaXBlYCBmb3IgbW9yZQogZGV0YWlscy4KCg0KBQQG
AgMFEgTgAgIHCg0KBQQGAgMBEgTgAggLCg0KBQQGAgMDEgTgAg4PCnkKBAQGAgQSBOQCAhYa
ayBJZiB0aGlzIHJlcXVlc3QgdGFyZ2V0cyBhIGtleSByYW5nZSwgdGhpcyBpcyB0aGUgZXhj
bHVzaXZlIGVuZCBvZiB0aGUKIHJhbmdlLiBTZWUgYGtleWAgZm9yIG1vcmUgZGV0YWlscy4K
Cg0KBQQGAgQFEgTkAgIHCg0KBQQGAgQBEgTkAggRCg0KBQQGAgQDEgTkAhQVCqABCgQEBgIF
EgToAgIXGpEBIFRoZSBncm91cCBVSUQgb2YgdGhlIGdyb3VwIHRoYXQgdGhlIGNsaWVudCBi
ZWxpZXZlcyBzZXJ2ZXMgdGhlIHJhbmdlCiBkZWZpbmVkIGJ5IGBrZXlgIGFuZCBgbGltaXRf
a2V5YC4gU2VlIGBSYW5nZS5ncm91cF91aWRgIGZvciBtb3JlIGRldGFpbHMuCgoNCgUEBgIF
BRIE6AICCAoNCgUEBgIFARIE6AIJEgoNCgUEBgIFAxIE6AIVFgqgAQoEBAYCBhIE7AICFhqR
ASBUaGUgc3BsaXQgSUQgb2YgdGhlIHNwbGl0IHRoYXQgdGhlIGNsaWVudCBiZWxpZXZlcyBj
b250YWlucyB0aGUgcmFuZ2UKIGRlZmluZWQgYnkgYGtleWAgYW5kIGBsaW1pdF9rZXlgLiBT
ZWUgYFJhbmdlLnNwbGl0X2lkYCBmb3IgbW9yZSBkZXRhaWxzLgoKDQoFBAYCBgUSBOwCAggK
DQoFBAYCBgESBOwCCREKDQoFBAYCBgMSBOwCFBUKuwEKBAQGAgcSBPECAhgarAEgVGhlIHRh
YmxldCBVSUQgb2YgdGhlIHRhYmxldCBmcm9tIGdyb3VwIGBncm91cF91aWRgIHRoYXQgdGhl
IGNsaWVudAogYmVsaWV2ZXMgaXMgYmVzdCB0byBzZXJ2ZSB0aGlzIHJlcXVlc3QuIFNlZSBg
R3JvdXAubG9jYWxfdGFibGV0X3VpZHNgIGFuZAogYEdyb3VwLmxlYWRlcl90YWJsZXRfdWlk
YC4KCg0KBQQGAgcFEgTxAgIICg0KBQQGAgcBEgTxAgkTCg0KBQQGAgcDEgTxAhYXCtcCCgQE
BgIIEgT4AgIwGsgCIElmIHRoZSBjbGllbnQgaGFkIG11bHRpcGxlIG9wdGlvbnMgZm9yIHRh
YmxldCBzZWxlY3Rpb24sIGFuZCBzb21lIG9mIGl0cwogZmlyc3QgY2hvaWNlcyB3ZXJlIHVu
aGVhbHRoeSAoZS5nLiwgdGhlIHNlcnZlciBpcyB1bnJlYWNoYWJsZSwgb3IKIGBUYWJsZXQu
c2tpcGAgaXMgdHJ1ZSksIHRoaXMgZmllbGQgd2lsbCBjb250YWluIHRoZSB0YWJsZXQgVUlE
cyBvZiB0aG9zZQogdGFibGV0cywgd2l0aCB0aGVpciBpbmNhcm5hdGlvbnMuIFRoZSBzZXJ2
ZXIgbWF5IGluY2x1ZGUgYSBgQ2FjaGVVcGRhdGVgCiB3aXRoIG5ldyBsb2NhdGlvbnMgZm9y
IHRob3NlIHRhYmxldHMuCgoNCgUEBgIIBBIE+AICCgoNCgUEBgIIBhIE+AILGAoNCgUEBgII
ARIE+AIZKwoNCgUEBgIIAxIE+AIuLwqQAwoEBAYCCRIEggMCHhqBAyBJZiBwcmVzZW50LCB0
aGUgY2xpZW50J3MgY3VycmVudCBsb2NhdGlvbi4gVGhpcyBzaG91bGQgYmUgdGhlIG5hbWUg
b2YgYQogR29vZ2xlIENsb3VkIHpvbmUgb3IgcmVnaW9uLCBzdWNoIGFzICJ1cy1jZW50cmFs
MSIuCgogSWYgYWJzZW50LCB0aGUgY2xpZW50J3MgbG9jYXRpb24gd2lsbCBiZSBhc3N1bWVk
IHRvIGJlIHRoZSBzYW1lIGFzIHRoZQogbG9jYXRpb24gb2YgdGhlIHNlcnZlciB0aGUgY2xp
ZW50IGVuZHMgdXAgY29ubmVjdGVkIHRvLgoKIExvY2F0aW9ucyBhcmUgcHJpbWFyaWx5IHZh
bHVhYmxlIGZvciBjbGllbnRzIHRoYXQgY29ubmVjdCBmcm9tIHJlZ2lvbnMKIG90aGVyIHRo
YW4gdGhlIG9uZXMgdGhhdCBjb250YWluIHRoZSBTcGFubmVyIGRhdGFiYXNlLgoKDQoFBAYC
CQUSBIIDAggKDQoFBAYCCQESBIIDCRgKDQoFBAYCCQMSBIIDGx1iBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Spanner::V1::Location::Range ===
    # Fields for Range
    # Field: start_key Type: 12 ()
    # Field: limit_key Type: 12 ()
    # Field: group_uid Type: 4 ()
    # Field: split_id Type: 4 ()
    # Field: generation Type: 12 ()

# === Message: Google::Spanner::V1::Location::Tablet ===
    # Fields for Tablet
    # Field: tablet_uid Type: 4 ()
    # Field: server_address Type: 9 ()
    # Field: location Type: 9 ()
    # Field: role Type: 14 (.google.spanner.v1.Tablet.Role)
    # Field: incarnation Type: 12 ()
    # Field: distance Type: 13 ()
    # Field: skip Type: 8 ()

# Enum: Google::Spanner::V1::Location::Tablet::Role
{
    package Google::Spanner::V1::Location::Tablet::Role;
    use constant {
        ROLE_UNSPECIFIED => 0,
        READ_WRITE => 1,
        READ_ONLY => 2,
    };
}
our $Tablet_ROLE_UNSPECIFIED = 0;
our $Tablet_READ_WRITE = 1;
our $Tablet_READ_ONLY = 2;

# === Message: Google::Spanner::V1::Location::Group ===
    # Fields for Group
    # Field: group_uid Type: 4 ()
    # Field: tablets Type: 11 (.google.spanner.v1.Tablet)
    # Field: leader_index Type: 5 ()
    # Field: generation Type: 12 ()

# === Message: Google::Spanner::V1::Location::KeyRecipe ===
    # Fields for KeyRecipe
    # Field: table_name Type: 9 ()
    # Field: index_name Type: 9 ()
    # Field: operation_uid Type: 4 ()
    # Field: part Type: 11 (.google.spanner.v1.KeyRecipe.Part)

# === Message: Google::Spanner::V1::Location::RecipeList ===
    # Fields for RecipeList
    # Field: schema_generation Type: 12 ()
    # Field: recipe Type: 11 (.google.spanner.v1.KeyRecipe)

# === Message: Google::Spanner::V1::Location::CacheUpdate ===
    # Fields for CacheUpdate
    # Field: database_id Type: 4 ()
    # Field: range Type: 11 (.google.spanner.v1.Range)
    # Field: group Type: 11 (.google.spanner.v1.Group)
    # Field: key_recipes Type: 11 (.google.spanner.v1.RecipeList)

# === Message: Google::Spanner::V1::Location::RoutingHint ===
    # Fields for RoutingHint
    # Field: operation_uid Type: 4 ()
    # Field: database_id Type: 4 ()
    # Field: schema_generation Type: 12 ()
    # Field: key Type: 12 ()
    # Field: limit_key Type: 12 ()
    # Field: group_uid Type: 4 ()
    # Field: split_id Type: 4 ()
    # Field: tablet_uid Type: 4 ()
    # Field: skipped_tablet_uid Type: 11 (.google.spanner.v1.RoutingHint.SkippedTablet)
    # Field: client_location Type: 9 ()

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Spanner::V1::Location - Compiled Protocol Buffers messages for google/spanner/v1/location.proto

=head1 SYNOPSIS

    use Google::Spanner::V1::Location;

    my $msg = Google::Spanner::V1::Location::Range->new({
        start_key => $start_key,
        limit_key => $limit_key,
        group_uid => $group_uid,
        split_id => $split_id,
    });

    # Read or update a field
    my $val = $msg->start_key();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Spanner::V1::Location::Range->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/spanner/v1/location.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Spanner::V1::Location::Range

A `Range` represents a range of keys in a database. The keys themselves
are encoded in "sortable string format", also known as ssformat. Consult
Spanner's open source client libraries for details on the encoding.

Each range represents a contiguous range of rows, possibly from multiple
tables/indexes. Each range is associated with a single paxos group (known as
a "group" throughout this API), a split (which names the exact range within
the group), and a generation that can be used to determine whether a given
`Range` represents a newer or older location for the key range.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->start_key() >> / C<< $msg->start_key($value) >>

Type: C<Bytes>

The start key of the range, inclusive. Encoded in "sortable string format"
(ssformat).

=item * C<< $msg->limit_key() >> / C<< $msg->limit_key($value) >>

Type: C<Bytes>

The limit key of the range, exclusive. Encoded in "sortable string format"
(ssformat).

=item * C<< $msg->group_uid() >> / C<< $msg->group_uid($value) >>

Type: C<UInt64>

The UID of the paxos group where this range is stored. UIDs are unique
within the database. References `Group.group_uid`.

=item * C<< $msg->split_id() >> / C<< $msg->split_id($value) >>

Type: C<UInt64>

A group can store multiple ranges of keys. Each key range is named by an
ID (the split ID). Within a group, split IDs are unique. The `split_id`
names the exact split in `group_uid` where this range is stored.

=item * C<< $msg->generation() >> / C<< $msg->generation($value) >>

Type: C<Bytes>

`generation` indicates the freshness of the range information contained
in this proto. Generations can be compared lexicographically; if generation
A is greater than generation B, then the `Range` corresponding to A is
newer than the `Range` corresponding to B, and should be used
preferentially.

=back

=head2 Google::Spanner::V1::Location::Tablet

A `Tablet` represents a single replica of a `Group`. A tablet is served by a
single server at a time, and can move between servers due to server death or
simply load balancing.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->tablet_uid() >> / C<< $msg->tablet_uid($value) >>

Type: C<UInt64>

The UID of the tablet, unique within the database. Matches the
`tablet_uids` and `leader_tablet_uid` fields in `Group`.

=item * C<< $msg->server_address() >> / C<< $msg->server_address($value) >>

Type: C<String>

The address of the server that is serving this tablet -- either an IP
address or DNS hostname and a port number.

=item * C<< $msg->location() >> / C<< $msg->location($value) >>

Type: C<String>

Where this tablet is located. This is the name of a Google Cloud region,
such as "us-central1".

=item * C<< $msg->role() >> / C<< $msg->role($value) >>

Type: C<Enum> (L<Google::Spanner::V1::Tablet::Role>)

The role of the tablet.

=item * C<< $msg->incarnation() >> / C<< $msg->incarnation($value) >>

Type: C<Bytes>

`incarnation` indicates the freshness of the tablet information contained
in this proto. Incarnations can be compared lexicographically; if
incarnation A is greater than incarnation B, then the `Tablet`
corresponding to A is newer than the `Tablet` corresponding to B, and
should be used preferentially.

=item * C<< $msg->distance() >> / C<< $msg->distance($value) >>

Type: C<UInt32>

Distances help the client pick the closest tablet out of the list of
tablets for a given request. Tablets with lower distances should generally
be preferred. Tablets with the same distance are approximately equally
close; the client can choose arbitrarily.

Distances do not correspond precisely to expected latency, geographical
distance, or anything else. Distances should be compared only between
tablets of the same group; they are not meaningful between different
groups.

A value of zero indicates that the tablet may be in the same zone as
the client, and have minimum network latency. A value less than or equal to
five indicates that the tablet is thought to be in the same region as the
client, and may have a few milliseconds of network latency. Values greater
than five are most likely in a different region, with non-trivial network
latency.

Clients should use the following algorithm:
  * If the request is using a directed read, eliminate any tablets that
    do not match the directed read's target zone and/or replica type.
  * (Read-write transactions only) Choose leader tablet if it has an
    distance <=5.
  * Group and sort tablets by distance. Choose a random
    tablet with the lowest distance. If the request
    is not a directed read, only consider replicas with distances <=5.
  * Send the request to the fallback endpoint.

The tablet picked by this algorithm may be skipped, either because it is
marked as `skip` by the server or because the corresponding server is
unreachable, flow controlled, etc. Skipped tablets should be added to the
`skipped_tablet_uid` field in `RoutingHint`; the algorithm above should
then be re-run without including the skipped tablet(s) to pick the next
best tablet.

=item * C<< $msg->skip() >> / C<< $msg->skip($value) >>

Type: C<Bool>

If true, the tablet should not be chosen by the client. Typically, this
signals that the tablet is unhealthy in some way. Tablets with `skip`
set to true should be reported back to the server in
`RoutingHint.skipped_tablet_uid`; this cues the server to send updated
information for this tablet should it become usable again.

=back

=head3 Enum: Google::Spanner::V1::Location::Tablet::Role

Enum values are exposed as constants in C<Google::Spanner::V1::Location::Tablet::Role> (e.g. C<Google::Spanner::V1::Location::Tablet::Role::ROLE_UNSPECIFIED>).

=over 4

=item * C<Google::Spanner::V1::Location::Tablet::Role::ROLE_UNSPECIFIED> => C<0>

=item * C<Google::Spanner::V1::Location::Tablet::Role::READ_WRITE> => C<1>

=item * C<Google::Spanner::V1::Location::Tablet::Role::READ_ONLY> => C<2>

=back

=head2 Google::Spanner::V1::Location::Group

A `Group` represents a paxos group in a database. A group is a set of
tablets that are replicated across multiple servers. Groups may have a leader
tablet. Groups store one (or sometimes more) ranges of keys.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->group_uid() >> / C<< $msg->group_uid($value) >>

Type: C<UInt64>

The UID of the paxos group, unique within the database. Matches the
`group_uid` field in `Range`.

=item * C<< $msg->tablets() >> / C<< $msg->tablets($value) >>

Type: C<Message> (L<Google::Spanner::V1::Location::Tablet>)

A list of tablets that are part of the group. Note that this list may not
be exhaustive; it will only include tablets the server considers useful
to the client. The returned list is ordered ascending by distance.

Tablet UIDs reference `Tablet.tablet_uid`.

=item * C<< $msg->leader_index() >> / C<< $msg->leader_index($value) >>

Type: C<Int32>

The last known leader tablet of the group as an index into `tablets`. May
be negative if the group has no known leader.

=item * C<< $msg->generation() >> / C<< $msg->generation($value) >>

Type: C<Bytes>

`generation` indicates the freshness of the group information (including
leader information) contained in this proto. Generations can be compared
lexicographically; if generation A is greater than generation B, then the
`Group` corresponding to A is newer than the `Group` corresponding to B,
and should be used preferentially.

=back

=head2 Google::Spanner::V1::Location::KeyRecipe

A `KeyRecipe` provides the metadata required to translate reads, mutations,
and queries into a byte array in "sortable string format" (ssformat)that can
be used with `Range`s to route requests. Note that the client *must* tolerate
`KeyRecipe`s that appear to be invalid, since the `KeyRecipe` format may
change over time. Requests with invalid `KeyRecipe`s should be routed to a
default server.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->table_name() >> / C<< $msg->table_name($value) >>

Type: C<String>

A table name, matching the name from the database schema.

=item * C<< $msg->index_name() >> / C<< $msg->index_name($value) >>

Type: C<String>

An index name, matching the name from the database schema.

=item * C<< $msg->operation_uid() >> / C<< $msg->operation_uid($value) >>

Type: C<UInt64>

The UID of a query, matching the UID from `RoutingHint`.

=item * C<< $msg->part() >> / C<< $msg->part($value) >>

Type: C<Message> (L<Google::Spanner::V1::Location::KeyRecipe::Part>)

Parts are in the order they should appear in the encoded key.

=back

=head2 Google::Spanner::V1::Location::RecipeList

A `RecipeList` contains a list of `KeyRecipe`s, which share the same
schema generation.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->schema_generation() >> / C<< $msg->schema_generation($value) >>

Type: C<Bytes>

The schema generation of the recipes. To be sent to the server in
`RoutingHint.schema_generation` whenever one of the recipes is used.
`schema_generation` values are comparable with each other; if generation A
compares greater than generation B, then A is a more recent schema than B.
Clients should in general aim to cache only the latest schema generation,
and discard more stale recipes.

=item * C<< $msg->recipe() >> / C<< $msg->recipe($value) >>

Type: C<Message> (L<Google::Spanner::V1::Location::KeyRecipe>)

A list of recipes to be cached.

=back

=head2 Google::Spanner::V1::Location::CacheUpdate

A `CacheUpdate` expresses a set of changes the client should incorporate into
its location cache. These changes may or may not be newer than what the
client has in its cache, and should be discarded if necessary. `CacheUpdate`s
can be obtained in response to requests that included a `RoutingHint`
field, but may also be obtained by explicit location-fetching RPCs which may
be added in the future.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->database_id() >> / C<< $msg->database_id($value) >>

Type: C<UInt64>

An internal ID for the database. Database names can be reused if a database
is deleted and re-created. Each time the database is re-created, it will
get a new database ID, which will never be re-used for any other database.

=item * C<< $msg->range() >> / C<< $msg->range($value) >>

Type: C<Message> (L<Google::Spanner::V1::Location::Range>)

A list of ranges to be cached.

=item * C<< $msg->group() >> / C<< $msg->group($value) >>

Type: C<Message> (L<Google::Spanner::V1::Location::Group>)

A list of groups to be cached.

=item * C<< $msg->key_recipes() >> / C<< $msg->key_recipes($value) >>

Type: C<Message> (L<Google::Spanner::V1::Location::RecipeList>)

A list of recipes to be cached.

=back

=head2 Google::Spanner::V1::Location::RoutingHint

`RoutingHint` can be optionally added to location-aware Spanner
requests. It gives the server hints that can be used to route the request to
an appropriate server, potentially significantly decreasing latency and
improving throughput. To achieve improved performance, most fields must be
filled in with accurate values.

The presence of a valid `RoutingHint` tells the server that the client
is location-aware.

`RoutingHint` does not change the semantics of the request; it is
purely a performance hint; the request will perform the same actions on the
database's data as if `RoutingHint` were not present. However, if
the `RoutingHint` is incomplete or incorrect, the response may include
a `CacheUpdate` the client can use to correct its location cache.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->operation_uid() >> / C<< $msg->operation_uid($value) >>

Type: C<UInt64>

A session-scoped unique ID for the operation, computed client-side.
Requests with the same `operation_uid` should have a shared 'shape',
meaning that some fields are expected to be the same, such as the SQL
query, the target table/columns (for reads) etc. Requests with the same
`operation_uid` are meant to differ only in fields like keys/key
ranges/query parameters, transaction IDs, etc.

`operation_uid` must be non-zero for `RoutingHint` to be valid.

=item * C<< $msg->database_id() >> / C<< $msg->database_id($value) >>

Type: C<UInt64>

The database ID of the database being accessed, see
`CacheUpdate.database_id`. Should match the cache entries that were used
to generate the rest of the fields in this `RoutingHint`.

=item * C<< $msg->schema_generation() >> / C<< $msg->schema_generation($value) >>

Type: C<Bytes>

The schema generation of the recipe that was used to generate `key` and
`limit_key`. See also `RecipeList.schema_generation`.

=item * C<< $msg->key() >> / C<< $msg->key($value) >>

Type: C<Bytes>

The key / key range that this request accesses. For operations that
access a single key, `key` should be set and `limit_key` should be empty.
For operations that access a key range, `key` and `limit_key` should both
be set, to the inclusive start and exclusive end of the range respectively.

The keys are encoded in "sortable string format" (ssformat), using a
`KeyRecipe` that is appropriate for the request. See `KeyRecipe` for more
details.

=item * C<< $msg->limit_key() >> / C<< $msg->limit_key($value) >>

Type: C<Bytes>

If this request targets a key range, this is the exclusive end of the
range. See `key` for more details.

=item * C<< $msg->group_uid() >> / C<< $msg->group_uid($value) >>

Type: C<UInt64>

The group UID of the group that the client believes serves the range
defined by `key` and `limit_key`. See `Range.group_uid` for more details.

=item * C<< $msg->split_id() >> / C<< $msg->split_id($value) >>

Type: C<UInt64>

The split ID of the split that the client believes contains the range
defined by `key` and `limit_key`. See `Range.split_id` for more details.

=item * C<< $msg->tablet_uid() >> / C<< $msg->tablet_uid($value) >>

Type: C<UInt64>

The tablet UID of the tablet from group `group_uid` that the client
believes is best to serve this request. See `Group.local_tablet_uids` and
`Group.leader_tablet_uid`.

=item * C<< $msg->skipped_tablet_uid() >> / C<< $msg->skipped_tablet_uid($value) >>

Type: C<Message> (L<Google::Spanner::V1::Location::RoutingHint::SkippedTablet>)

If the client had multiple options for tablet selection, and some of its
first choices were unhealthy (e.g., the server is unreachable, or
`Tablet.skip` is true), this field will contain the tablet UIDs of those
tablets, with their incarnations. The server may include a `CacheUpdate`
with new locations for those tablets.

=item * C<< $msg->client_location() >> / C<< $msg->client_location($value) >>

Type: C<String>

If present, the client's current location. This should be the name of a
Google Cloud zone or region, such as "us-central1".

If absent, the client's location will be assumed to be the same as the
location of the server the client ends up connected to.

Locations are primarily valuable for clients that connect from regions
other than the ones that contain the Spanner database.

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Spanner::V1::Location::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
