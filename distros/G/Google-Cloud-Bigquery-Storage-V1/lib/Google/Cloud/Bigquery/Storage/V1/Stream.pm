package Google::Cloud::Bigquery::Storage::V1::Stream;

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
    eval { require Google::Cloud::Bigquery::Storage::V1::Arrow };
    eval { require Google::Cloud::Bigquery::Storage::V1::Avro };
    eval { require Google::Cloud::Bigquery::Storage::V1::Table };
    eval { require Google::Protobuf::Timestamp };
    my $descriptor_b64 = <<'EOF';
Ci1nb29nbGUvY2xvdWQvYmlncXVlcnkvc3RvcmFnZS92MS9zdHJlYW0ucHJvdG8SIGdvb2ds
ZS5jbG91ZC5iaWdxdWVyeS5zdG9yYWdlLnYxGh9nb29nbGUvYXBpL2ZpZWxkX2JlaGF2aW9y
LnByb3RvGhlnb29nbGUvYXBpL3Jlc291cmNlLnByb3RvGixnb29nbGUvY2xvdWQvYmlncXVl
cnkvc3RvcmFnZS92MS9hcnJvdy5wcm90bxorZ29vZ2xlL2Nsb3VkL2JpZ3F1ZXJ5L3N0b3Jh
Z2UvdjEvYXZyby5wcm90bxosZ29vZ2xlL2Nsb3VkL2JpZ3F1ZXJ5L3N0b3JhZ2UvdjEvdGFi
bGUucHJvdG8aH2dvb2dsZS9wcm90b2J1Zi90aW1lc3RhbXAucHJvdG8ijw8KC1JlYWRTZXNz
aW9uEhcKBG5hbWUYASABKAlCA+BBA1IEbmFtZRJACgtleHBpcmVfdGltZRgCIAEoCzIaLmdv
b2dsZS5wcm90b2J1Zi5UaW1lc3RhbXBCA+BBA1IKZXhwaXJlVGltZRJSCgtkYXRhX2Zvcm1h
dBgDIAEoDjIsLmdvb2dsZS5jbG91ZC5iaWdxdWVyeS5zdG9yYWdlLnYxLkRhdGFGb3JtYXRC
A+BBBVIKZGF0YUZvcm1hdBJUCgthdnJvX3NjaGVtYRgEIAEoCzIsLmdvb2dsZS5jbG91ZC5i
aWdxdWVyeS5zdG9yYWdlLnYxLkF2cm9TY2hlbWFCA+BBA0gAUgphdnJvU2NoZW1hElcKDGFy
cm93X3NjaGVtYRgFIAEoCzItLmdvb2dsZS5jbG91ZC5iaWdxdWVyeS5zdG9yYWdlLnYxLkFy
cm93U2NoZW1hQgPgQQNIAFILYXJyb3dTY2hlbWESOwoFdGFibGUYBiABKAlCJeBBBfpBHwod
YmlncXVlcnkuZ29vZ2xlYXBpcy5jb20vVGFibGVSBXRhYmxlEmoKD3RhYmxlX21vZGlmaWVy
cxgHIAEoCzI8Lmdvb2dsZS5jbG91ZC5iaWdxdWVyeS5zdG9yYWdlLnYxLlJlYWRTZXNzaW9u
LlRhYmxlTW9kaWZpZXJzQgPgQQFSDnRhYmxlTW9kaWZpZXJzEmYKDHJlYWRfb3B0aW9ucxgI
IAEoCzI+Lmdvb2dsZS5jbG91ZC5iaWdxdWVyeS5zdG9yYWdlLnYxLlJlYWRTZXNzaW9uLlRh
YmxlUmVhZE9wdGlvbnNCA+BBAVILcmVhZE9wdGlvbnMSSwoHc3RyZWFtcxgKIAMoCzIsLmdv
b2dsZS5jbG91ZC5iaWdxdWVyeS5zdG9yYWdlLnYxLlJlYWRTdHJlYW1CA+BBA1IHc3RyZWFt
cxJGCh1lc3RpbWF0ZWRfdG90YWxfYnl0ZXNfc2Nhbm5lZBgMIAEoA0ID4EEDUhplc3RpbWF0
ZWRUb3RhbEJ5dGVzU2Nhbm5lZBJPCiJlc3RpbWF0ZWRfdG90YWxfcGh5c2ljYWxfZmlsZV9z
aXplGA8gASgDQgPgQQNSHmVzdGltYXRlZFRvdGFsUGh5c2ljYWxGaWxlU2l6ZRIzChNlc3Rp
bWF0ZWRfcm93X2NvdW50GA4gASgDQgPgQQNSEWVzdGltYXRlZFJvd0NvdW50Eh4KCHRyYWNl
X2lkGA0gASgJQgPgQQFSB3RyYWNlSWQaUQoOVGFibGVNb2RpZmllcnMSPwoNc25hcHNob3Rf
dGltZRgBIAEoCzIaLmdvb2dsZS5wcm90b2J1Zi5UaW1lc3RhbXBSDHNuYXBzaG90VGltZRqL
BgoQVGFibGVSZWFkT3B0aW9ucxInCg9zZWxlY3RlZF9maWVsZHMYASADKAlSDnNlbGVjdGVk
RmllbGRzEicKD3Jvd19yZXN0cmljdGlvbhgCIAEoCVIOcm93UmVzdHJpY3Rpb24SggEKG2Fy
cm93X3NlcmlhbGl6YXRpb25fb3B0aW9ucxgDIAEoCzI7Lmdvb2dsZS5jbG91ZC5iaWdxdWVy
eS5zdG9yYWdlLnYxLkFycm93U2VyaWFsaXphdGlvbk9wdGlvbnNCA+BBAUgAUhlhcnJvd1Nl
cmlhbGl6YXRpb25PcHRpb25zEn8KGmF2cm9fc2VyaWFsaXphdGlvbl9vcHRpb25zGAQgASgL
MjouZ29vZ2xlLmNsb3VkLmJpZ3F1ZXJ5LnN0b3JhZ2UudjEuQXZyb1NlcmlhbGl6YXRpb25P
cHRpb25zQgPgQQFIAFIYYXZyb1NlcmlhbGl6YXRpb25PcHRpb25zEjUKEXNhbXBsZV9wZXJj
ZW50YWdlGAUgASgBQgPgQQFIAVIQc2FtcGxlUGVyY2VudGFnZYgBARKfAQoacmVzcG9uc2Vf
Y29tcHJlc3Npb25fY29kZWMYBiABKA4yVy5nb29nbGUuY2xvdWQuYmlncXVlcnkuc3RvcmFn
ZS52MS5SZWFkU2Vzc2lvbi5UYWJsZVJlYWRPcHRpb25zLlJlc3BvbnNlQ29tcHJlc3Npb25D
b2RlY0ID4EEBSAJSGHJlc3BvbnNlQ29tcHJlc3Npb25Db2RlY4gBASJqChhSZXNwb25zZUNv
bXByZXNzaW9uQ29kZWMSKgomUkVTUE9OU0VfQ09NUFJFU1NJT05fQ09ERUNfVU5TUEVDSUZJ
RUQQABIiCh5SRVNQT05TRV9DT01QUkVTU0lPTl9DT0RFQ19MWjQQAkIlCiNvdXRwdXRfZm9y
bWF0X3NlcmlhbGl6YXRpb25fb3B0aW9uc0IUChJfc2FtcGxlX3BlcmNlbnRhZ2VCHQobX3Jl
c3BvbnNlX2NvbXByZXNzaW9uX2NvZGVjOmvqQWgKKmJpZ3F1ZXJ5c3RvcmFnZS5nb29nbGVh
cGlzLmNvbS9SZWFkU2Vzc2lvbhI6cHJvamVjdHMve3Byb2plY3R9L2xvY2F0aW9ucy97bG9j
YXRpb259L3Nlc3Npb25zL3tzZXNzaW9ufUIICgZzY2hlbWEiogEKClJlYWRTdHJlYW0SFwoE
bmFtZRgBIAEoCUID4EEDUgRuYW1lOnvqQXgKKWJpZ3F1ZXJ5c3RvcmFnZS5nb29nbGVhcGlz
LmNvbS9SZWFkU3RyZWFtEktwcm9qZWN0cy97cHJvamVjdH0vbG9jYXRpb25zL3tsb2NhdGlv
bn0vc2Vzc2lvbnMve3Nlc3Npb259L3N0cmVhbXMve3N0cmVhbX0iwQUKC1dyaXRlU3RyZWFt
EhcKBG5hbWUYASABKAlCA+BBA1IEbmFtZRJLCgR0eXBlGAIgASgOMjIuZ29vZ2xlLmNsb3Vk
LmJpZ3F1ZXJ5LnN0b3JhZ2UudjEuV3JpdGVTdHJlYW0uVHlwZUID4EEFUgR0eXBlEkAKC2Ny
ZWF0ZV90aW1lGAMgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRpbWVzdGFtcEID4EEDUgpjcmVh
dGVUaW1lEkAKC2NvbW1pdF90aW1lGAQgASgLMhouZ29vZ2xlLnByb3RvYnVmLlRpbWVzdGFt
cEID4EEDUgpjb21taXRUaW1lElUKDHRhYmxlX3NjaGVtYRgFIAEoCzItLmdvb2dsZS5jbG91
ZC5iaWdxdWVyeS5zdG9yYWdlLnYxLlRhYmxlU2NoZW1hQgPgQQNSC3RhYmxlU2NoZW1hElsK
CndyaXRlX21vZGUYByABKA4yNy5nb29nbGUuY2xvdWQuYmlncXVlcnkuc3RvcmFnZS52MS5X
cml0ZVN0cmVhbS5Xcml0ZU1vZGVCA+BBBVIJd3JpdGVNb2RlEh8KCGxvY2F0aW9uGAggASgJ
QgPgQQNSCGxvY2F0aW9uIkYKBFR5cGUSFAoQVFlQRV9VTlNQRUNJRklFRBAAEg0KCUNPTU1J
VFRFRBABEgsKB1BFTkRJTkcQAhIMCghCVUZGRVJFRBADIjMKCVdyaXRlTW9kZRIaChZXUklU
RV9NT0RFX1VOU1BFQ0lGSUVEEAASCgoGSU5TRVJUEAE6dupBcwoqYmlncXVlcnlzdG9yYWdl
Lmdvb2dsZWFwaXMuY29tL1dyaXRlU3RyZWFtEkVwcm9qZWN0cy97cHJvamVjdH0vZGF0YXNl
dHMve2RhdGFzZXR9L3RhYmxlcy97dGFibGV9L3N0cmVhbXMve3N0cmVhbX0qPgoKRGF0YUZv
cm1hdBIbChdEQVRBX0ZPUk1BVF9VTlNQRUNJRklFRBAAEggKBEFWUk8QARIJCgVBUlJPVxAC
KkkKD1dyaXRlU3RyZWFtVmlldxIhCh1XUklURV9TVFJFQU1fVklFV19VTlNQRUNJRklFRBAA
EgkKBUJBU0lDEAESCAoERlVMTBACQrsBCiRjb20uZ29vZ2xlLmNsb3VkLmJpZ3F1ZXJ5LnN0
b3JhZ2UudjFCC1N0cmVhbVByb3RvUAFaPmNsb3VkLmdvb2dsZS5jb20vZ28vYmlncXVlcnkv
c3RvcmFnZS9hcGl2MS9zdG9yYWdlcGI7c3RvcmFnZXBiqgIgR29vZ2xlLkNsb3VkLkJpZ1F1
ZXJ5LlN0b3JhZ2UuVjHKAiBHb29nbGVcQ2xvdWRcQmlnUXVlcnlcU3RvcmFnZVxWMUq0YgoH
EgUOAM4CAQq8BAoBDBIDDgASMrEEIENvcHlyaWdodCAyMDI2IEdvb2dsZSBMTEMKCiBMaWNl
bnNlZCB1bmRlciB0aGUgQXBhY2hlIExpY2Vuc2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vu
c2UiKTsKIHlvdSBtYXkgbm90IHVzZSB0aGlzIGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ug
d2l0aCB0aGUgTGljZW5zZS4KIFlvdSBtYXkgb2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5z
ZSBhdAoKICAgICBodHRwOi8vd3d3LmFwYWNoZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAK
CiBVbmxlc3MgcmVxdWlyZWQgYnkgYXBwbGljYWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdy
aXRpbmcsIHNvZnR3YXJlCiBkaXN0cmlidXRlZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0
cmlidXRlZCBvbiBhbiAiQVMgSVMiIEJBU0lTLAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENP
TkRJVElPTlMgT0YgQU5ZIEtJTkQsIGVpdGhlciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUg
dGhlIExpY2Vuc2UgZm9yIHRoZSBzcGVjaWZpYyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlz
c2lvbnMgYW5kCiBsaW1pdGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAAKQoJ
CgIDABIDEgApCgkKAgMBEgMTACMKCQoCAwISAxQANgoJCgIDAxIDFQA1CgkKAgMEEgMWADYK
CQoCAwUSAxcAKQoICgEIEgMZAD0KCQoCCCUSAxkAPQoICgEIEgMaAFUKCQoCCAsSAxoAVQoI
CgEIEgMbACIKCQoCCAoSAxsAIgoICgEIEgMcACwKCQoCCAgSAxwALAoICgEIEgMdAD0KCQoC
CAESAx0APQoICgEIEgMeAD4KCQoCCCkSAx4APgozCgIFABIEIQAsARonIERhdGEgZm9ybWF0
IGZvciBpbnB1dCBvciBvdXRwdXQgZGF0YS4KCgoKAwUAARIDIQUPCioKBAUAAgASAyMCHhod
IERhdGEgZm9ybWF0IGlzIHVuc3BlY2lmaWVkLgoKDAoFBQACAAESAyMCGQoMCgUFAAIAAhID
IxwdCnQKBAUAAgESAycCCxpnIEF2cm8gaXMgYSBzdGFuZGFyZCBvcGVuIHNvdXJjZSByb3cg
YmFzZWQgZmlsZSBmb3JtYXQuCiBTZWUgaHR0cHM6Ly9hdnJvLmFwYWNoZS5vcmcvIGZvciBt
b3JlIGRldGFpbHMuCgoMCgUFAAIBARIDJwIGCgwKBQUAAgECEgMnCQoKfAoEBQACAhIDKwIM
Gm8gQXJyb3cgaXMgYSBzdGFuZGFyZCBvcGVuIHNvdXJjZSBjb2x1bW4tYmFzZWQgbWVzc2Fn
ZSBmb3JtYXQuCiBTZWUgaHR0cHM6Ly9hcnJvdy5hcGFjaGUub3JnLyBmb3IgbW9yZSBkZXRh
aWxzLgoKDAoFBQACAgESAysCBwoMCgUFAAICAhIDKwoLCjEKAgQAEgUvAOwBARokIEluZm9y
bWF0aW9uIGFib3V0IHRoZSBSZWFkU2Vzc2lvbi4KCgoKAwQAARIDLwgTCgsKAwQABxIEMAIz
BAoNCgUEAAedCBIEMAIzBAo7CgQEAAMAEgQ2AjkDGi0gQWRkaXRpb25hbCBhdHRyaWJ1dGVz
IHdoZW4gcmVhZGluZyBhIHRhYmxlLgoKDAoFBAADAAESAzYKGApQCgYEAAMAAgASAzgEMBpB
IFRoZSBzbmFwc2hvdCB0aW1lIG9mIHRoZSB0YWJsZS4gSWYgbm90IHNldCwgaW50ZXJwcmV0
ZWQgYXMgbm93LgoKDgoHBAADAAIABhIDOAQdCg4KBwQAAwACAAESAzgeKwoOCgcEAAMAAgAD
EgM4Li8KNwoEBAADARIFPAKgAQMaKCBPcHRpb25zIGRpY3RhdGluZyBob3cgd2UgcmVhZCBh
IHRhYmxlLgoKDAoFBAADAQESAzwKGgrvAwoGBAADAQQAEgREBEoFGt4DIFNwZWNpZmllcyB3
aGljaCBjb21wcmVzc2lvbiBjb2RlYyB0byBhdHRlbXB0IG9uIHRoZSBlbnRpcmUgc2VyaWFs
aXplZAogcmVzcG9uc2UgcGF5bG9hZCAoZWl0aGVyIEFycm93IHJlY29yZCBiYXRjaCBvciBB
dnJvIHJvd3MpLiBUaGlzIGlzCiBub3QgdG8gYmUgY29uZnVzZWQgd2l0aCB0aGUgQXBhY2hl
IEFycm93IG5hdGl2ZSBjb21wcmVzc2lvbiBjb2RlY3MKIHNwZWNpZmllZCBpbiBBcnJvd1Nl
cmlhbGl6YXRpb25PcHRpb25zLiBGb3IgcGVyZm9ybWFuY2UgcmVhc29ucywgd2hlbgogY3Jl
YXRpbmcgYSByZWFkIHNlc3Npb24gcmVxdWVzdGluZyBBcnJvdyByZXNwb25zZXMsIHNldHRp
bmcgYm90aCBuYXRpdmUKIEFycm93IGNvbXByZXNzaW9uIGFuZCBhcHBsaWNhdGlvbi1sZXZl
bCByZXNwb25zZSBjb21wcmVzc2lvbiB3aWxsIG5vdCBiZQogYWxsb3dlZCAtIGNob29zZSwg
YXQgbW9zdCwgb25lIGtpbmQgb2YgY29tcHJlc3Npb24uCgoOCgcEAAMBBAABEgNECSEKLQoI
BAADAQQAAgASA0YGMRocIERlZmF1bHQgaXMgbm8gY29tcHJlc3Npb24uCgoQCgkEAAMBBAAC
AAESA0YGLAoQCgkEAAMBBAACAAISA0YvMAorCggEAAMBBAACARIDSQYpGhogVXNlIHJhdyBM
WjQgY29tcHJlc3Npb24uCgoQCgkEAAMBBAACAQESA0kGJAoQCgkEAAMBBAACAQISA0knKArL
CwoGBAADAQIAEgN7BCgauwsgT3B0aW9uYWwuIFRoZSBuYW1lcyBvZiB0aGUgZmllbGRzIGlu
IHRoZSB0YWJsZSB0byBiZSByZXR1cm5lZC4gSWYgbm8KIGZpZWxkIG5hbWVzIGFyZSBzcGVj
aWZpZWQsIHRoZW4gYWxsIGZpZWxkcyBpbiB0aGUgdGFibGUgYXJlIHJldHVybmVkLgoKIE5l
c3RlZCBmaWVsZHMgLS0gdGhlIGNoaWxkIGVsZW1lbnRzIG9mIGEgU1RSVUNUIGZpZWxkIC0t
IGNhbiBiZSBzZWxlY3RlZAogaW5kaXZpZHVhbGx5IHVzaW5nIHRoZWlyIGZ1bGx5LXF1YWxp
ZmllZCBuYW1lcywgYW5kIHdpbGwgYmUgcmV0dXJuZWQgYXMKIHJlY29yZCBmaWVsZHMgY29u
dGFpbmluZyBvbmx5IHRoZSBzZWxlY3RlZCBuZXN0ZWQgZmllbGRzLiBJZiBhIFNUUlVDVAog
ZmllbGQgaXMgc3BlY2lmaWVkIGluIHRoZSBzZWxlY3RlZCBmaWVsZHMgbGlzdCwgYWxsIG9m
IHRoZSBjaGlsZCBlbGVtZW50cwogd2lsbCBiZSByZXR1cm5lZC4KCiBBcyBhbiBleGFtcGxl
LCBjb25zaWRlciBhIHRhYmxlIHdpdGggdGhlIGZvbGxvd2luZyBzY2hlbWE6CgogICB7CiAg
ICAgICAibmFtZSI6ICJzdHJ1Y3RfZmllbGQiLAogICAgICAgInR5cGUiOiAiUkVDT1JEIiwK
ICAgICAgICJtb2RlIjogIk5VTExBQkxFIiwKICAgICAgICJmaWVsZHMiOiBbCiAgICAgICAg
ICAgewogICAgICAgICAgICAgICAibmFtZSI6ICJzdHJpbmdfZmllbGQxIiwKICAgICAgICAg
ICAgICAgInR5cGUiOiAiU1RSSU5HIiwKIC4gICAgICAgICAgICAgICJtb2RlIjogIk5VTExB
QkxFIgogICAgICAgICAgIH0sCiAgICAgICAgICAgewogICAgICAgICAgICAgICAibmFtZSI6
ICJzdHJpbmdfZmllbGQyIiwKICAgICAgICAgICAgICAgInR5cGUiOiAiU1RSSU5HIiwKICAg
ICAgICAgICAgICAgIm1vZGUiOiAiTlVMTEFCTEUiCiAgICAgICAgICAgfQogICAgICAgXQog
ICB9CgogU3BlY2lmeWluZyAic3RydWN0X2ZpZWxkIiBpbiB0aGUgc2VsZWN0ZWQgZmllbGRz
IGxpc3Qgd2lsbCByZXN1bHQgaW4gYQogcmVhZCBzZXNzaW9uIHNjaGVtYSB3aXRoIHRoZSBm
b2xsb3dpbmcgbG9naWNhbCBzdHJ1Y3R1cmU6CgogICBzdHJ1Y3RfZmllbGQgewogICAgICAg
c3RyaW5nX2ZpZWxkMQogICAgICAgc3RyaW5nX2ZpZWxkMgogICB9CgogU3BlY2lmeWluZyAi
c3RydWN0X2ZpZWxkLnN0cmluZ19maWVsZDEiIGluIHRoZSBzZWxlY3RlZCBmaWVsZHMgbGlz
dCB3aWxsCiByZXN1bHQgaW4gYSByZWFkIHNlc3Npb24gc2NoZW1hIHdpdGggdGhlIGZvbGxv
d2luZyBsb2dpY2FsIHN0cnVjdHVyZToKCiAgIHN0cnVjdF9maWVsZCB7CiAgICAgICBzdHJp
bmdfZmllbGQxCiAgIH0KCiBUaGUgb3JkZXIgb2YgdGhlIGZpZWxkcyBpbiB0aGUgcmVhZCBz
ZXNzaW9uIHNjaGVtYSBpcyBkZXJpdmVkIGZyb20gdGhlCiB0YWJsZSBzY2hlbWEgYW5kIGRv
ZXMgbm90IGNvcnJlc3BvbmQgdG8gdGhlIG9yZGVyIGluIHdoaWNoIHRoZSBmaWVsZHMgYXJl
CiBzcGVjaWZpZWQgaW4gdGhpcyBsaXN0LgoKDgoHBAADAQIABBIDewQMCg4KBwQAAwECAAUS
A3sNEwoOCgcEAAMBAgABEgN7FCMKDgoHBAADAQIAAxIDeyYnCogDCgYEAAMBAgESBIcBBB8a
9wIgU1FMIHRleHQgZmlsdGVyaW5nIHN0YXRlbWVudCwgc2ltaWxhciB0byBhIFdIRVJFIGNs
YXVzZSBpbiBhIHF1ZXJ5LgogQWdncmVnYXRlcyBhcmUgbm90IHN1cHBvcnRlZC4KCiBFeGFt
cGxlczogImludF9maWVsZCA+IDUiCiAgICAgICAgICAgImRhdGVfZmllbGQgPSBDQVNUKCcy
MDE0LTktMjcnIGFzIERBVEUpIgogICAgICAgICAgICJudWxsYWJsZV9maWVsZCBpcyBub3Qg
TlVMTCIKICAgICAgICAgICAic3RfZXF1YWxzKGdlb19maWVsZCwgc3RfZ2VvZnJvbXRleHQo
IlBPSU5UKDIsIDIpIikpIgogICAgICAgICAgICJudW1lcmljX2ZpZWxkIEJFVFdFRU4gMS4w
IEFORCA1LjAiCgogUmVzdHJpY3RlZCB0byBhIG1heGltdW0gbGVuZ3RoIGZvciAxIE1CLgoK
DwoHBAADAQIBBRIEhwEECgoPCgcEAAMBAgEBEgSHAQsaCg8KBwQAAwECAQMSBIcBHR4KEAoG
BAADAQgAEgaJAQSRAQUKDwoHBAADAQgAARIEiQEKLQpRCgYEAAMBAgISBosBBowBMxo/IE9w
dGlvbmFsLiBPcHRpb25zIHNwZWNpZmljIHRvIHRoZSBBcGFjaGUgQXJyb3cgb3V0cHV0IGZv
cm1hdC4KCg8KBwQAAwECAgYSBIsBBh8KDwoHBAADAQICARIEiwEgOwoPCgcEAAMBAgIDEgSL
AT4/Cg8KBwQAAwECAggSBIwBCjIKEgoKBAADAQICCJwIABIEjAELMQpPCgYEAAMBAgMSBo8B
BpABMxo9IE9wdGlvbmFsLiBPcHRpb25zIHNwZWNpZmljIHRvIHRoZSBBcGFjaGUgQXZybyBv
dXRwdXQgZm9ybWF0CgoPCgcEAAMBAgMGEgSPAQYeCg8KBwQAAwECAwESBI8BHzkKDwoHBAAD
AQIDAxIEjwE8PQoPCgcEAAMBAgMIEgSQAQoyChIKCgQAAwECAwicCAASBJABCzEKiwMKBgQA
AwECBBIGmQEEmgExGvgCIE9wdGlvbmFsLiBTcGVjaWZpZXMgYSB0YWJsZSBzYW1wbGluZyBw
ZXJjZW50YWdlLiBTcGVjaWZpY2FsbHksIHRoZSBxdWVyeQogcGxhbm5lciB3aWxsIHVzZSBU
QUJMRVNBTVBMRSBTWVNURU0gKHNhbXBsZV9wZXJjZW50YWdlIFBFUkNFTlQpLiBUaGUKIHNh
bXBsaW5nIHBlcmNlbnRhZ2UgaXMgYXBwbGllZCBhdCB0aGUgZGF0YSBibG9jayBncmFudWxh
cml0eS4gSXQgd2lsbAogcmFuZG9tbHkgY2hvb3NlIGZvciBlYWNoIGRhdGEgYmxvY2sgd2hl
dGhlciB0byByZWFkIHRoZSByb3dzIGluIHRoYXQgZGF0YQogYmxvY2suIEZvciBtb3JlIGRl
dGFpbHMsIHNlZQogaHR0cHM6Ly9jbG91ZC5nb29nbGUuY29tL2JpZ3F1ZXJ5L2RvY3MvdGFi
bGUtc2FtcGxpbmcpCgoPCgcEAAMBAgQEEgSZAQQMCg8KBwQAAwECBAUSBJkBDRMKDwoHBAAD
AQIEARIEmQEUJQoPCgcEAAMBAgQDEgSZASgpCg8KBwQAAwECBAgSBJoBCDAKEgoKBAADAQIE
CJwIABIEmgEJLwqaAQoGBAADAQIFEgaeAQSfATEahwEgT3B0aW9uYWwuIFNldCByZXNwb25z
ZV9jb21wcmVzc2lvbl9jb2RlYyB3aGVuIGNyZWF0aW5nIGEgcmVhZCBzZXNzaW9uIHRvCiBl
bmFibGUgYXBwbGljYXRpb24tbGV2ZWwgY29tcHJlc3Npb24gb2YgUmVhZFJvd3MgcmVzcG9u
c2VzLgoKDwoHBAADAQIFBBIEngEEDAoPCgcEAAMBAgUGEgSeAQ0lCg8KBwQAAwECBQESBJ4B
JkAKDwoHBAADAQIFAxIEngFDRAoPCgcEAAMBAgUIEgSfAQgwChIKCgQAAwECBQicCAASBJ8B
CS8KkQEKBAQAAgASBKQBAj4aggEgT3V0cHV0IG9ubHkuIFVuaXF1ZSBpZGVudGlmaWVyIGZv
ciB0aGUgc2Vzc2lvbiwgaW4gdGhlIGZvcm0KIGBwcm9qZWN0cy97cHJvamVjdF9pZH0vbG9j
YXRpb25zL3tsb2NhdGlvbn0vc2Vzc2lvbnMve3Nlc3Npb25faWR9YC4KCg0KBQQAAgAFEgSk
AQIICg0KBQQAAgABEgSkAQkNCg0KBQQAAgADEgSkARARCg0KBQQAAgAIEgSkARI9ChAKCAQA
AgAInAgAEgSkARM8CvMBCgQEAAIBEgaqAQKrATIa4gEgT3V0cHV0IG9ubHkuIFRpbWUgYXQg
d2hpY2ggdGhlIHNlc3Npb24gYmVjb21lcyBpbnZhbGlkLiBBZnRlciB0aGlzIHRpbWUsCiBz
dWJzZXF1ZW50IHJlcXVlc3RzIHRvIHJlYWQgdGhpcyBTZXNzaW9uIHdpbGwgcmV0dXJuIGVy
cm9ycy4gVGhlCiBleHBpcmVfdGltZSBpcyBhdXRvbWF0aWNhbGx5IGFzc2lnbmVkIGFuZCBj
dXJyZW50bHkgY2Fubm90IGJlIHNwZWNpZmllZCBvcgogdXBkYXRlZC4KCg0KBQQAAgEGEgSq
AQIbCg0KBQQAAgEBEgSqARwnCg0KBQQAAgEDEgSqASorCg0KBQQAAgEIEgSrAQYxChAKCAQA
AgEInAgAEgSrAQcwCmIKBAQAAgISBK8BAkcaVCBJbW11dGFibGUuIERhdGEgZm9ybWF0IG9m
IHRoZSBvdXRwdXQgZGF0YS4gREFUQV9GT1JNQVRfVU5TUEVDSUZJRUQgbm90CiBzdXBwb3J0
ZWQuCgoNCgUEAAICBhIErwECDAoNCgUEAAICARIErwENGAoNCgUEAAICAxIErwEbHAoNCgUE
AAICCBIErwEdRgoQCggEAAICCJwIABIErwEeRQq0AQoEBAAIABIGtAECugEDGqMBIFRoZSBz
Y2hlbWEgZm9yIHRoZSByZWFkLiBJZiByZWFkX29wdGlvbnMuc2VsZWN0ZWRfZmllbGRzIGlz
IHNldCwgdGhlCiBzY2hlbWEgbWF5IGJlIGRpZmZlcmVudCBmcm9tIHRoZSB0YWJsZSBzY2hl
bWEgYXMgaXQgd2lsbCBvbmx5IGNvbnRhaW4KIHRoZSBzZWxlY3RlZCBmaWVsZHMuCgoNCgUE
AAgAARIEtAEIDgopCgQEAAIDEgS2AQRLGhsgT3V0cHV0IG9ubHkuIEF2cm8gc2NoZW1hLgoK
DQoFBAACAwYSBLYBBA4KDQoFBAACAwESBLYBDxoKDQoFBAACAwMSBLYBHR4KDQoFBAACAwgS
BLYBH0oKEAoIBAACAwicCAASBLYBIEkKKgoEBAACBBIEuQEETRocIE91dHB1dCBvbmx5LiBB
cnJvdyBzY2hlbWEuCgoNCgUEAAIEBhIEuQEEDwoNCgUEAAIEARIEuQEQHAoNCgUEAAIEAxIE
uQEfIAoNCgUEAAIECBIEuQEhTAoQCggEAAIECJwIABIEuQEiSwqXAQoEBAACBRIGvgECwQEE
GoYBIEltbXV0YWJsZS4gVGFibGUgdGhhdCB0aGlzIFJlYWRTZXNzaW9uIGlzIHJlYWRpbmcg
ZnJvbSwgaW4gdGhlIGZvcm0KIGBwcm9qZWN0cy97cHJvamVjdF9pZH0vZGF0YXNldHMve2Rh
dGFzZXRfaWR9L3RhYmxlcy97dGFibGVfaWR9YAoKDQoFBAACBQUSBL4BAggKDQoFBAACBQES
BL4BCQ4KDQoFBAACBQMSBL4BERIKDwoFBAACBQgSBr4BE8EBAwoQCggEAAIFCJwIABIEvwEE
KwoPCgcEAAIFCJ8IEgTAAQRPCmEKBAQAAgYSBMUBAk4aUyBPcHRpb25hbC4gQW55IG1vZGlm
aWVycyB3aGljaCBhcmUgYXBwbGllZCB3aGVuIHJlYWRpbmcgZnJvbSB0aGUgc3BlY2lmaWVk
CiB0YWJsZS4KCg0KBQQAAgYGEgTFAQIQCg0KBQQAAgYBEgTFAREgCg0KBQQAAgYDEgTFASMk
Cg0KBQQAAgYIEgTFASVNChAKCAQAAgYInAgAEgTFASZMClkKBAQAAgcSBMgBAk0aSyBPcHRp
b25hbC4gUmVhZCBvcHRpb25zIGZvciB0aGlzIHNlc3Npb24gKGUuZy4gY29sdW1uIHNlbGVj
dGlvbiwgZmlsdGVycykuCgoNCgUEAAIHBhIEyAECEgoNCgUEAAIHARIEyAETHwoNCgUEAAIH
AxIEyAEiIwoNCgUEAAIHCBIEyAEkTAoQCggEAAIHCJwIABIEyAElSwrMAgoEBAACCBIE0AEC
Txq9AiBPdXRwdXQgb25seS4gQSBsaXN0IG9mIHN0cmVhbXMgY3JlYXRlZCB3aXRoIHRoZSBz
ZXNzaW9uLgoKIEF0IGxlYXN0IG9uZSBzdHJlYW0gaXMgY3JlYXRlZCB3aXRoIHRoZSBzZXNz
aW9uLiBJbiB0aGUgZnV0dXJlLCBsYXJnZXIKIHJlcXVlc3Rfc3RyZWFtX2NvdW50IHZhbHVl
cyAqbWF5KiByZXN1bHQgaW4gdGhpcyBsaXN0IGJlaW5nIHVucG9wdWxhdGVkLAogaW4gdGhh
dCBjYXNlLCB0aGUgdXNlciB3aWxsIG5lZWQgdG8gdXNlIGEgTGlzdCBtZXRob2QgdG8gZ2V0
IHRoZSBzdHJlYW1zCiBpbnN0ZWFkLCB3aGljaCBpcyBub3QgeWV0IGF2YWlsYWJsZS4KCg0K
BQQAAggEEgTQAQIKCg0KBQQAAggGEgTQAQsVCg0KBQQAAggBEgTQARYdCg0KBQQAAggDEgTQ
ASAiCg0KBQQAAggIEgTQASNOChAKCAQAAggInAgAEgTQASRNCtsBCgQEAAIJEgbVAQLWATIa
ygEgT3V0cHV0IG9ubHkuIEFuIGVzdGltYXRlIG9uIHRoZSBudW1iZXIgb2YgYnl0ZXMgdGhp
cyBzZXNzaW9uIHdpbGwgc2NhbiB3aGVuCiBhbGwgc3RyZWFtcyBhcmUgY29tcGxldGVseSBj
b25zdW1lZC4gVGhpcyBlc3RpbWF0ZSBpcyBiYXNlZCBvbgogbWV0YWRhdGEgZnJvbSB0aGUg
dGFibGUgd2hpY2ggbWlnaHQgYmUgaW5jb21wbGV0ZSBvciBzdGFsZS4KCg0KBQQAAgkFEgTV
AQIHCg0KBQQAAgkBEgTVAQglCg0KBQQAAgkDEgTVASgqCg0KBQQAAgkIEgTWAQYxChAKCAQA
AgkInAgAEgTWAQcwCsgCCgQEAAIKEgbdAQLeATIatwIgT3V0cHV0IG9ubHkuIEEgcHJlLXBy
b2plY3RlZCBlc3RpbWF0ZSBvZiB0aGUgdG90YWwgcGh5c2ljYWwgc2l6ZSBvZiBmaWxlcwog
KGluIGJ5dGVzKSB0aGF0IHRoaXMgc2Vzc2lvbiB3aWxsIHNjYW4gd2hlbiBhbGwgc3RyZWFt
cyBhcmUgY29uc3VtZWQuIFRoaXMKIGVzdGltYXRlIGlzIGluZGVwZW5kZW50IG9mIHRoZSBz
ZWxlY3RlZCBjb2x1bW5zIGFuZCBjYW4gYmUgYmFzZWQgb24KIGluY29tcGxldGUgb3Igc3Rh
bGUgbWV0YWRhdGEgZnJvbSB0aGUgdGFibGUuICBUaGlzIGZpZWxkIGlzIG9ubHkgc2V0IGZv
cgogQmlnTGFrZSB0YWJsZXMuCgoNCgUEAAIKBRIE3QECBwoNCgUEAAIKARIE3QEIKgoNCgUE
AAIKAxIE3QEtLwoNCgUEAAIKCBIE3gEGMQoQCggEAAIKCJwIABIE3gEHMAq6AQoEBAACCxIE
4wECTRqrASBPdXRwdXQgb25seS4gQW4gZXN0aW1hdGUgb24gdGhlIG51bWJlciBvZiByb3dz
IHByZXNlbnQgaW4gdGhpcyBzZXNzaW9uJ3MKIHN0cmVhbXMuIFRoaXMgZXN0aW1hdGUgaXMg
YmFzZWQgb24gbWV0YWRhdGEgZnJvbSB0aGUgdGFibGUgd2hpY2ggbWlnaHQgYmUKIGluY29t
cGxldGUgb3Igc3RhbGUuCgoNCgUEAAILBRIE4wECBwoNCgUEAAILARIE4wEIGwoNCgUEAAIL
AxIE4wEeIAoNCgUEAAILCBIE4wEhTAoQCggEAAILCJwIABIE4wEiSwrHAgoEBAACDBIE6wEC
QBq4AiBPcHRpb25hbC4gSUQgc2V0IGJ5IGNsaWVudCB0byBhbm5vdGF0ZSBhIHNlc3Npb24g
aWRlbnRpdHkuICBUaGlzIGRvZXMgbm90CiBuZWVkIHRvIGJlIHN0cmljdGx5IHVuaXF1ZSwg
YnV0IGluc3RlYWQgdGhlIHNhbWUgSUQgc2hvdWxkIGJlIHVzZWQgdG8gZ3JvdXAKIGxvZ2lj
YWxseSBjb25uZWN0ZWQgc2Vzc2lvbnMgKGUuZy4gQWxsIHVzaW5nIHRoZSBzYW1lIElEIGZv
ciBhbGwgc2Vzc2lvbnMKIG5lZWRlZCB0byBjb21wbGV0ZSBhIFNwYXJrIFNRTCBxdWVyeSBp
cyByZWFzb25hYmxlKS4KCiBNYXhpbXVtIGxlbmd0aCBpcyAyNTYgYnl0ZXMuCgoNCgUEAAIM
BRIE6wECCAoNCgUEAAIMARIE6wEJEQoNCgUEAAIMAxIE6wEUFgoNCgUEAAIMCBIE6wEXPwoQ
CggEAAIMCJwIABIE6wEYPgrDAQoCBAESBvEBAPoBARq0ASBJbmZvcm1hdGlvbiBhYm91dCBh
IHNpbmdsZSBzdHJlYW0gdGhhdCBnZXRzIGRhdGEgb3V0IG9mIHRoZSBzdG9yYWdlIHN5c3Rl
bS4KIE1vc3Qgb2YgdGhlIGluZm9ybWF0aW9uIGFib3V0IGBSZWFkU3RyZWFtYCBpbnN0YW5j
ZXMgaXMgYWdncmVnYXRlZCwgbWFraW5nCiBgUmVhZFN0cmVhbWAgbGlnaHR3ZWlnaHQuCgoL
CgMEAQESBPEBCBIKDQoDBAEHEgbyAQL1AQQKDwoFBAEHnQgSBvIBAvUBBAqWAQoEBAECABIE
+QECPhqHASBPdXRwdXQgb25seS4gTmFtZSBvZiB0aGUgc3RyZWFtLCBpbiB0aGUgZm9ybQog
YHByb2plY3RzL3twcm9qZWN0X2lkfS9sb2NhdGlvbnMve2xvY2F0aW9ufS9zZXNzaW9ucy97
c2Vzc2lvbl9pZH0vc3RyZWFtcy97c3RyZWFtX2lkfWAuCgoNCgUEAQIABRIE+QECCAoNCgUE
AQIAARIE+QEJDQoNCgUEAQIAAxIE+QEQEQoNCgUEAQIACBIE+QESPQoQCggEAQIACJwIABIE
+QETPApzCgIFARIG/gEAiwIBGmUgV3JpdGVTdHJlYW1WaWV3IGlzIGEgdmlldyBlbnVtIHRo
YXQgY29udHJvbHMgd2hhdCBkZXRhaWxzIGFib3V0IGEgd3JpdGUKIHN0cmVhbSBzaG91bGQg
YmUgcmV0dXJuZWQuCgoLCgMFAQESBP4BBRQKKgoEBQECABIEgAICJBocIFRoZSBkZWZhdWx0
IC8gdW5zZXQgdmFsdWUuCgoNCgUFAQIAARIEgAICHwoNCgUFAQIAAhIEgAIiIwq/AQoEBQEC
ARIEhQICDBqwASBUaGUgQkFTSUMgcHJvamVjdGlvbiByZXR1cm5zIGJhc2ljIG1ldGFkYXRh
IGFib3V0IGEgd3JpdGUgc3RyZWFtLiAgVGhlCiBiYXNpYyB2aWV3IGRvZXMgbm90IGluY2x1
ZGUgc2NoZW1hIGluZm9ybWF0aW9uLiAgVGhpcyBpcyB0aGUgZGVmYXVsdCB2aWV3CiByZXR1
cm5lZCBieSBHZXRXcml0ZVN0cmVhbS4KCg0KBQUBAgEBEgSFAgIHCg0KBQUBAgECEgSFAgoL
CrIBCgQFAQICEgSKAgILGqMBIFRoZSBGVUxMIHByb2plY3Rpb24gcmV0dXJucyBhbGwgYXZh
aWxhYmxlIHdyaXRlIHN0cmVhbSBtZXRhZGF0YSwgaW5jbHVkaW5nCiB0aGUgc2NoZW1hLiAg
Q3JlYXRlV3JpdGVTdHJlYW0gcmV0dXJucyB0aGUgZnVsbCBwcm9qZWN0aW9uIG9mIHdyaXRl
IHN0cmVhbQogbWV0YWRhdGEuCgoNCgUFAQICARIEigICBgoNCgUFAQICAhIEigIJCgpbCgIE
AhIGjgIAzgIBGk0gSW5mb3JtYXRpb24gYWJvdXQgYSBzaW5nbGUgc3RyZWFtIHRoYXQgZ2V0
cyBkYXRhIGluc2lkZSB0aGUgc3RvcmFnZSBzeXN0ZW0uCgoLCgMEAgESBI4CCBMKDQoDBAIH
EgaPAgKSAgQKDwoFBAIHnQgSBo8CApICBAoqCgQEAgQAEgaVAgKiAgMaGiBUeXBlIGVudW0g
b2YgdGhlIHN0cmVhbS4KCg0KBQQCBAABEgSVAgcLCh8KBgQCBAACABIElwIEGRoPIFVua25v
d24gdHlwZS4KCg8KBwQCBAACAAESBJcCBBQKDwoHBAIEAAIAAhIElwIXGApiCgYEAgQAAgES
BJsCBBIaUiBEYXRhIHdpbGwgY29tbWl0IGF1dG9tYXRpY2FsbHkgYW5kIGFwcGVhciBhcyBz
b29uIGFzIHRoZSB3cml0ZSBpcwogYWNrbm93bGVkZ2VkLgoKDwoHBAIEAAIBARIEmwIEDQoP
CgcEAgQAAgECEgSbAhARCkIKBgQCBAACAhIEngIEEBoyIERhdGEgaXMgaW52aXNpYmxlIHVu
dGlsIHRoZSBzdHJlYW0gaXMgY29tbWl0dGVkLgoKDwoHBAIEAAICARIEngIECwoPCgcEAgQA
AgICEgSeAg4PClAKBgQCBAACAxIEoQIEERpAIERhdGEgaXMgb25seSB2aXNpYmxlIHVwIHRv
IHRoZSBvZmZzZXQgdG8gd2hpY2ggaXQgd2FzIGZsdXNoZWQuCgoPCgcEAgQAAgMBEgShAgQM
Cg8KBwQCBAACAwISBKECDxAKKgoEBAIEARIGpQICrAIDGhogTW9kZSBlbnVtIG9mIHRoZSBz
dHJlYW0uCgoNCgUEAgQBARIEpQIHEAofCgYEAgQBAgASBKcCBB8aDyBVbmtub3duIHR5cGUu
CgoPCgcEAgQBAgABEgSnAgQaCg8KBwQCBAECAAISBKcCHR4KbQoGBAIEAQIBEgSrAgQPGl0g
SW5zZXJ0IG5ldyByZWNvcmRzIGludG8gdGhlIHRhYmxlLgogSXQgaXMgdGhlIGRlZmF1bHQg
dmFsdWUgaWYgY3VzdG9tZXJzIGRvIG5vdCBzcGVjaWZ5IGl0LgoKDwoHBAIEAQIBARIEqwIE
CgoPCgcEAgQBAgECEgSrAg0OCoYBCgQEAgIAEgSwAgI+GnggT3V0cHV0IG9ubHkuIE5hbWUg
b2YgdGhlIHN0cmVhbSwgaW4gdGhlIGZvcm0KIGBwcm9qZWN0cy97cHJvamVjdH0vZGF0YXNl
dHMve2RhdGFzZXR9L3RhYmxlcy97dGFibGV9L3N0cmVhbXMve3N0cmVhbX1gLgoKDQoFBAIC
AAUSBLACAggKDQoFBAICAAESBLACCQ0KDQoFBAICAAMSBLACEBEKDQoFBAICAAgSBLACEj0K
EAoIBAICAAicCAASBLACEzwKLgoEBAICARIEswICOhogIEltbXV0YWJsZS4gVHlwZSBvZiB0
aGUgc3RyZWFtLgoKDQoFBAICAQYSBLMCAgYKDQoFBAICAQESBLMCBwsKDQoFBAICAQMSBLMC
Dg8KDQoFBAICAQgSBLMCEDkKEAoIBAICAQicCAASBLMCETgKewoEBAICAhIGtwICuAIyGmsg
T3V0cHV0IG9ubHkuIENyZWF0ZSB0aW1lIG9mIHRoZSBzdHJlYW0uIEZvciB0aGUgX2RlZmF1
bHQgc3RyZWFtLCB0aGlzIGlzCiB0aGUgY3JlYXRpb25fdGltZSBvZiB0aGUgdGFibGUuCgoN
CgUEAgICBhIEtwICGwoNCgUEAgICARIEtwIcJwoNCgUEAgICAxIEtwIqKwoNCgUEAgICCBIE
uAIGMQoQCggEAgICCJwIABIEuAIHMArpAQoEBAICAxIGvgICvwIyGtgBIE91dHB1dCBvbmx5
LiBDb21taXQgdGltZSBvZiB0aGUgc3RyZWFtLgogSWYgYSBzdHJlYW0gaXMgb2YgYENPTU1J
VFRFRGAgdHlwZSwgdGhlbiBpdCB3aWxsIGhhdmUgYSBjb21taXRfdGltZSBzYW1lIGFzCiBg
Y3JlYXRlX3RpbWVgLiBJZiB0aGUgc3RyZWFtIGlzIG9mIGBQRU5ESU5HYCB0eXBlLCBlbXB0
eSBjb21taXRfdGltZQogbWVhbnMgaXQgaXMgbm90IGNvbW1pdHRlZC4KCg0KBQQCAgMGEgS+
AgIbCg0KBQQCAgMBEgS+AhwnCg0KBQQCAgMDEgS+AiorCg0KBQQCAgMIEgS/AgYxChAKCAQC
AgMInAgAEgS/AgcwCqsCCgQEAgIEEgTFAgJLGpwCIE91dHB1dCBvbmx5LiBUaGUgc2NoZW1h
IG9mIHRoZSBkZXN0aW5hdGlvbiB0YWJsZS4gSXQgaXMgb25seSByZXR1cm5lZCBpbgogYENy
ZWF0ZVdyaXRlU3RyZWFtYCByZXNwb25zZS4gQ2FsbGVyIHNob3VsZCBnZW5lcmF0ZSBkYXRh
IHRoYXQncwogY29tcGF0aWJsZSB3aXRoIHRoaXMgc2NoZW1hIHRvIHNlbmQgaW4gaW5pdGlh
bCBgQXBwZW5kUm93c1JlcXVlc3RgLgogVGhlIHRhYmxlIHNjaGVtYSBjb3VsZCBnbyBvdXQg
b2YgZGF0ZSBkdXJpbmcgdGhlIGxpZmUgdGltZSBvZiB0aGUgc3RyZWFtLgoKDQoFBAICBAYS
BMUCAg0KDQoFBAICBAESBMUCDhoKDQoFBAICBAMSBMUCHR4KDQoFBAICBAgSBMUCH0oKEAoI
BAICBAicCAASBMUCIEkKLgoEBAICBRIEyAICRRogIEltbXV0YWJsZS4gTW9kZSBvZiB0aGUg
c3RyZWFtLgoKDQoFBAICBQYSBMgCAgsKDQoFBAICBQESBMgCDBYKDQoFBAICBQMSBMgCGRoK
DQoFBAICBQgSBMgCG0QKEAoIBAICBQicCAASBMgCHEMKqQEKBAQCAgYSBM0CAkIamgEgT3V0
cHV0IG9ubHkuIFRoZSBnZW9ncmFwaGljIGxvY2F0aW9uIHdoZXJlIHRoZSBzdHJlYW0ncyBk
YXRhc2V0IHJlc2lkZXMuCiBTZWUgaHR0cHM6Ly9jbG91ZC5nb29nbGUuY29tL2JpZ3F1ZXJ5
L2RvY3MvbG9jYXRpb25zIGZvciBzdXBwb3J0ZWQKIGxvY2F0aW9ucy4KCg0KBQQCAgYFEgTN
AgIICg0KBQQCAgYBEgTNAgkRCg0KBQQCAgYDEgTNAhQVCg0KBQQCAgYIEgTNAhZBChAKCAQC
AgYInAgAEgTNAhdAYgZwcm90bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Bigquery::Storage::V1::Stream::DataFormat ===
{
    package Google::Cloud::Bigquery::Storage::V1::Stream::DataFormat;
    use constant {
        DATA_FORMAT_UNSPECIFIED => 0,
        AVRO => 1,
        ARROW => 2,
    };
}

# === Enum: Google::Cloud::Bigquery::Storage::V1::Stream::WriteStreamView ===
{
    package Google::Cloud::Bigquery::Storage::V1::Stream::WriteStreamView;
    use constant {
        WRITE_STREAM_VIEW_UNSPECIFIED => 0,
        BASIC => 1,
        FULL => 2,
    };
}

# Message definitions

# === Message: Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession ===
    # Fields for ReadSession
    # Field: name Type: 9 ()
    # Field: expire_time Type: 11 (.google.protobuf.Timestamp)
    # Field: data_format Type: 14 (.google.cloud.bigquery.storage.v1.DataFormat)
    # Field: avro_schema Type: 11 (.google.cloud.bigquery.storage.v1.AvroSchema)
    # Field: arrow_schema Type: 11 (.google.cloud.bigquery.storage.v1.ArrowSchema)
    # Field: table Type: 9 ()
    # Field: table_modifiers Type: 11 (.google.cloud.bigquery.storage.v1.ReadSession.TableModifiers)
    # Field: read_options Type: 11 (.google.cloud.bigquery.storage.v1.ReadSession.TableReadOptions)
    # Field: streams Type: 11 (.google.cloud.bigquery.storage.v1.ReadStream)
    # Field: estimated_total_bytes_scanned Type: 3 ()
    # Field: estimated_total_physical_file_size Type: 3 ()
    # Field: estimated_row_count Type: 3 ()
    # Field: trace_id Type: 9 ()

# === Message: Google::Cloud::Bigquery::Storage::V1::Stream::ReadStream ===
    # Fields for ReadStream
    # Field: name Type: 9 ()

# === Message: Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream ===
    # Fields for WriteStream
    # Field: name Type: 9 ()
    # Field: type Type: 14 (.google.cloud.bigquery.storage.v1.WriteStream.Type)
    # Field: create_time Type: 11 (.google.protobuf.Timestamp)
    # Field: commit_time Type: 11 (.google.protobuf.Timestamp)
    # Field: table_schema Type: 11 (.google.cloud.bigquery.storage.v1.TableSchema)
    # Field: write_mode Type: 14 (.google.cloud.bigquery.storage.v1.WriteStream.WriteMode)
    # Field: location Type: 9 ()

# Enum: Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type
{
    package Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type;
    use constant {
        TYPE_UNSPECIFIED => 0,
        COMMITTED => 1,
        PENDING => 2,
        BUFFERED => 3,
    };
}
our $WriteStream_TYPE_UNSPECIFIED = 0;
our $WriteStream_COMMITTED = 1;
our $WriteStream_PENDING = 2;
our $WriteStream_BUFFERED = 3;

# Enum: Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::WriteMode
{
    package Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::WriteMode;
    use constant {
        WRITE_MODE_UNSPECIFIED => 0,
        INSERT => 1,
    };
}
our $WriteStream_WRITE_MODE_UNSPECIFIED = 0;
our $WriteStream_INSERT = 1;

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::Storage::V1::Stream - Compiled Protocol Buffers messages for google/cloud/bigquery/storage/v1/stream.proto

=head1 SYNOPSIS

    use Google::Cloud::Bigquery::Storage::V1::Stream;

    my $msg = Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession->new({
        name => $name,
        expire_time => $expire_time,
        data_format => $data_format,
        avro_schema => $avro_schema,
    });

    # Read or update a field
    my $val = $msg->name();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/storage/v1/stream.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Bigquery::Storage::V1::Stream::DataFormat

Enum values are exposed as constants in C<Google::Cloud::Bigquery::Storage::V1::Stream::DataFormat> (e.g. C<Google::Cloud::Bigquery::Storage::V1::Stream::DataFormat::DATA_FORMAT_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::DataFormat::DATA_FORMAT_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::DataFormat::AVRO> => C<1>

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::DataFormat::ARROW> => C<2>

=back

=head2 Google::Cloud::Bigquery::Storage::V1::Stream::WriteStreamView

Enum values are exposed as constants in C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStreamView> (e.g. C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStreamView::WRITE_STREAM_VIEW_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStreamView::WRITE_STREAM_VIEW_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStreamView::BASIC> => C<1>

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStreamView::FULL> => C<2>

=back

=head1 MESSAGES

=head2 Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession

Information about the ReadSession.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Output only. Unique identifier for the session, in the form
`projects/{project_id}/locations/{location}/sessions/{session_id}`.

=item * C<< $msg->expire_time() >> / C<< $msg->expire_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. Time at which the session becomes invalid. After this time,
subsequent requests to read this Session will return errors. The
expire_time is automatically assigned and currently cannot be specified or
updated.

=item * C<< $msg->data_format() >> / C<< $msg->data_format($value) >>

Type: C<Enum> (L<Google::Cloud::Bigquery::Storage::V1::DataFormat>)

Immutable. Data format of the output data. DATA_FORMAT_UNSPECIFIED not
supported.

=item * C<< $msg->avro_schema() >> / C<< $msg->avro_schema($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::Storage::V1::Avro::AvroSchema>)

Output only. Avro schema.

=item * C<< $msg->arrow_schema() >> / C<< $msg->arrow_schema($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::Storage::V1::Arrow::ArrowSchema>)

Output only. Arrow schema.

=item * C<< $msg->table() >> / C<< $msg->table($value) >>

Type: C<String>

Immutable. Table that this ReadSession is reading from, in the form
`projects/{project_id}/datasets/{dataset_id}/tables/{table_id}`

=item * C<< $msg->table_modifiers() >> / C<< $msg->table_modifiers($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession::TableModifiers>)

Optional. Any modifiers which are applied when reading from the specified
table.

=item * C<< $msg->read_options() >> / C<< $msg->read_options($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::Storage::V1::Stream::ReadSession::TableReadOptions>)

Optional. Read options for this session (e.g. column selection, filters).

=item * C<< $msg->streams() >> / C<< $msg->streams($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::Storage::V1::Stream::ReadStream>)

Output only. A list of streams created with the session.

At least one stream is created with the session. In the future, larger
request_stream_count values *may* result in this list being unpopulated,
in that case, the user will need to use a List method to get the streams
instead, which is not yet available.

=item * C<< $msg->estimated_total_bytes_scanned() >> / C<< $msg->estimated_total_bytes_scanned($value) >>

Type: C<Int64>

Output only. An estimate on the number of bytes this session will scan when
all streams are completely consumed. This estimate is based on
metadata from the table which might be incomplete or stale.

=item * C<< $msg->estimated_total_physical_file_size() >> / C<< $msg->estimated_total_physical_file_size($value) >>

Type: C<Int64>

Output only. A pre-projected estimate of the total physical size of files
(in bytes) that this session will scan when all streams are consumed. This
estimate is independent of the selected columns and can be based on
incomplete or stale metadata from the table.  This field is only set for
BigLake tables.

=item * C<< $msg->estimated_row_count() >> / C<< $msg->estimated_row_count($value) >>

Type: C<Int64>

Output only. An estimate on the number of rows present in this session's
streams. This estimate is based on metadata from the table which might be
incomplete or stale.

=item * C<< $msg->trace_id() >> / C<< $msg->trace_id($value) >>

Type: C<String>

Optional. ID set by client to annotate a session identity.  This does not
need to be strictly unique, but instead the same ID should be used to group
logically connected sessions (e.g. All using the same ID for all sessions
needed to complete a Spark SQL query is reasonable).

Maximum length is 256 bytes.

=back

=head2 Google::Cloud::Bigquery::Storage::V1::Stream::ReadStream

Information about a single stream that gets data out of the storage system.
Most of the information about `ReadStream` instances is aggregated, making
`ReadStream` lightweight.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Output only. Name of the stream, in the form
`projects/{project_id}/locations/{location}/sessions/{session_id}/streams/{stream_id}`.

=back

=head2 Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream

Information about a single stream that gets data inside the storage system.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Output only. Name of the stream, in the form
`projects/{project}/datasets/{dataset}/tables/{table}/streams/{stream}`.

=item * C<< $msg->type() >> / C<< $msg->type($value) >>

Type: C<Enum> (L<Google::Cloud::Bigquery::Storage::V1::WriteStream::Type>)

Immutable. Type of the stream.

=item * C<< $msg->create_time() >> / C<< $msg->create_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. Create time of the stream. For the _default stream, this is
the creation_time of the table.

=item * C<< $msg->commit_time() >> / C<< $msg->commit_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. Commit time of the stream.
If a stream is of `COMMITTED` type, then it will have a commit_time same as
`create_time`. If the stream is of `PENDING` type, empty commit_time
means it is not committed.

=item * C<< $msg->table_schema() >> / C<< $msg->table_schema($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::Storage::V1::Table::TableSchema>)

Output only. The schema of the destination table. It is only returned in
`CreateWriteStream` response. Caller should generate data that's
compatible with this schema to send in initial `AppendRowsRequest`.
The table schema could go out of date during the life time of the stream.

=item * C<< $msg->write_mode() >> / C<< $msg->write_mode($value) >>

Type: C<Enum> (L<Google::Cloud::Bigquery::Storage::V1::WriteStream::WriteMode>)

Immutable. Mode of the stream.

=item * C<< $msg->location() >> / C<< $msg->location($value) >>

Type: C<String>

Output only. The geographic location where the stream's dataset resides.
See https://cloud.google.com/bigquery/docs/locations for supported
locations.

=back

=head3 Enum: Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type

Enum values are exposed as constants in C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type> (e.g. C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type::TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type::TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type::COMMITTED> => C<1>

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type::PENDING> => C<2>

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::Type::BUFFERED> => C<3>

=back

=head3 Enum: Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::WriteMode

Enum values are exposed as constants in C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::WriteMode> (e.g. C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::WriteMode::WRITE_MODE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::WriteMode::WRITE_MODE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::Storage::V1::Stream::WriteStream::WriteMode::INSERT> => C<1>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::Storage::V1::Stream::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
