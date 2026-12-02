package Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention;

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
Ck1nb29nbGUvY2xvdWQvbmV0d29ya3NlY3VyaXR5L3YxL3NlY3VyaXR5X3Byb2ZpbGVfZ3Jv
dXBfdGhyZWF0cHJldmVudGlvbi5wcm90bxIfZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0
eS52MRofZ29vZ2xlL2FwaS9maWVsZF9iZWhhdmlvci5wcm90byLLAgoXVGhyZWF0UHJldmVu
dGlvblByb2ZpbGUSZQoSc2V2ZXJpdHlfb3ZlcnJpZGVzGAEgAygLMjEuZ29vZ2xlLmNsb3Vk
Lm5ldHdvcmtzZWN1cml0eS52MS5TZXZlcml0eU92ZXJyaWRlQgPgQQFSEXNldmVyaXR5T3Zl
cnJpZGVzEl8KEHRocmVhdF9vdmVycmlkZXMYAiADKAsyLy5nb29nbGUuY2xvdWQubmV0d29y
a3NlY3VyaXR5LnYxLlRocmVhdE92ZXJyaWRlQgPgQQFSD3RocmVhdE92ZXJyaWRlcxJoChNh
bnRpdmlydXNfb3ZlcnJpZGVzGAQgAygLMjIuZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0
eS52MS5BbnRpdmlydXNPdmVycmlkZUID4EEBUhJhbnRpdmlydXNPdmVycmlkZXMiqgEKEFNl
dmVyaXR5T3ZlcnJpZGUSSgoIc2V2ZXJpdHkYASABKA4yKS5nb29nbGUuY2xvdWQubmV0d29y
a3NlY3VyaXR5LnYxLlNldmVyaXR5QgPgQQJSCHNldmVyaXR5EkoKBmFjdGlvbhgCIAEoDjIt
Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEuVGhyZWF0QWN0aW9uQgPgQQJSBmFj
dGlvbiLEAQoOVGhyZWF0T3ZlcnJpZGUSIAoJdGhyZWF0X2lkGAEgASgJQgPgQQJSCHRocmVh
dElkEkQKBHR5cGUYAiABKA4yKy5nb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLlRo
cmVhdFR5cGVCA+BBA1IEdHlwZRJKCgZhY3Rpb24YAyABKA4yLS5nb29nbGUuY2xvdWQubmV0
d29ya3NlY3VyaXR5LnYxLlRocmVhdEFjdGlvbkID4EECUgZhY3Rpb24iqwEKEUFudGl2aXJ1
c092ZXJyaWRlEkoKCHByb3RvY29sGAEgASgOMikuZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1
cml0eS52MS5Qcm90b2NvbEID4EECUghwcm90b2NvbBJKCgZhY3Rpb24YAiABKA4yLS5nb29n
bGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLlRocmVhdEFjdGlvbkID4EECUgZhY3Rpb24q
ZAoIU2V2ZXJpdHkSGAoUU0VWRVJJVFlfVU5TUEVDSUZJRUQQABIRCg1JTkZPUk1BVElPTkFM
EAESBwoDTE9XEAISCgoGTUVESVVNEAMSCAoESElHSBAEEgwKCENSSVRJQ0FMEAUqbgoKVGhy
ZWF0VHlwZRIbChdUSFJFQVRfVFlQRV9VTlNQRUNJRklFRBAAEgsKB1VOS05PV04QARIRCg1W
VUxORVJBQklMSVRZEAISDQoJQU5USVZJUlVTEAMSCwoHU1BZV0FSRRAEEgcKA0ROUxAFKmEK
DFRocmVhdEFjdGlvbhIdChlUSFJFQVRfQUNUSU9OX1VOU1BFQ0lGSUVEEAASEgoOREVGQVVM
VF9BQ1RJT04QBBIJCgVBTExPVxABEgkKBUFMRVJUEAISCAoEREVOWRADKmkKCFByb3RvY29s
EhgKFFBST1RPQ09MX1VOU1BFQ0lGSUVEEAASCAoEU01UUBABEgcKA1NNQhACEggKBFBPUDMQ
AxIICgRJTUFQEAQSCQoFSFRUUDIQBRIICgRIVFRQEAYSBwoDRlRQEAdCigIKI2NvbS5nb29n
bGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxQilTZWN1cml0eVByb2ZpbGVHcm91cFRocmVh
dFByZXZlbnRpb25Qcm90b1ABWk1jbG91ZC5nb29nbGUuY29tL2dvL25ldHdvcmtzZWN1cml0
eS9hcGl2MS9uZXR3b3Jrc2VjdXJpdHlwYjtuZXR3b3Jrc2VjdXJpdHlwYqoCH0dvb2dsZS5D
bG91ZC5OZXR3b3JrU2VjdXJpdHkuVjHKAh9Hb29nbGVcQ2xvdWRcTmV0d29ya1NlY3VyaXR5
XFYx6gIiR29vZ2xlOjpDbG91ZDo6TmV0d29ya1NlY3VyaXR5OjpWMUr7MgoHEgUOALgBAQq8
BAoBDBIDDgASMrEEIENvcHlyaWdodCAyMDI2IEdvb2dsZSBMTEMKCiBMaWNlbnNlZCB1bmRl
ciB0aGUgQXBhY2hlIExpY2Vuc2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vuc2UiKTsKIHlv
dSBtYXkgbm90IHVzZSB0aGlzIGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ugd2l0aCB0aGUg
TGljZW5zZS4KIFlvdSBtYXkgb2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5zZSBhdAoKICAg
ICBodHRwOi8vd3d3LmFwYWNoZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAKCiBVbmxlc3Mg
cmVxdWlyZWQgYnkgYXBwbGljYWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdyaXRpbmcsIHNv
ZnR3YXJlCiBkaXN0cmlidXRlZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0cmlidXRlZCBv
biBhbiAiQVMgSVMiIEJBU0lTLAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENPTkRJVElPTlMg
T0YgQU5ZIEtJTkQsIGVpdGhlciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUgdGhlIExpY2Vu
c2UgZm9yIHRoZSBzcGVjaWZpYyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlzc2lvbnMgYW5k
CiBsaW1pdGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAAKAoJCgIDABIDEgAp
CggKAQgSAxQAPAoJCgIIJRIDFAA8CggKAQgSAxUAZAoJCgIICxIDFQBkCggKAQgSAxYAIgoJ
CgIIChIDFgAiCggKAQgSAxcASgoJCgIICBIDFwBKCggKAQgSAxgAPAoJCgIIARIDGAA8CggK
AQgSAxkAPAoJCgIIKRIDGQA8CggKAQgSAxoAOwoJCgIILRIDGgA7Ch0KAgUAEgQdADwBGhEg
U2V2ZXJpdHkgbGV2ZWwuCgoKCgMFAAESAx0FDQosCgQFAAIAEgMfAhsaHyBTZXZlcml0eSBs
ZXZlbCBub3Qgc3BlY2lmaWVkLgoKDAoFBQACAAESAx8CFgoMCgUFAAIAAhIDHxkaCp4BCgQF
AAIBEgMjAhQakAEgU3VzcGljaW91cyBldmVudHMgdGhhdCBkbyBub3QgcG9zZSBhbiBpbW1l
ZGlhdGUgdGhyZWF0LCBidXQgdGhhdCBhcmUKIHJlcG9ydGVkIHRvIGNhbGwgYXR0ZW50aW9u
IHRvIGRlZXBlciBwcm9ibGVtcyB0aGF0IGNvdWxkIHBvc3NpYmx5IGV4aXN0LgoKDAoFBQAC
AQESAyMCDwoMCgUFAAIBAhIDIxITCuUBCgQFAAICEgMoAgoa1wEgV2FybmluZy1sZXZlbCB0
aHJlYXRzIHRoYXQgaGF2ZSB2ZXJ5IGxpdHRsZSBpbXBhY3Qgb24gYW4gb3JnYW5pemF0aW9u
J3MKIGluZnJhc3RydWN0dXJlLiBUaGV5IHVzdWFsbHkgcmVxdWlyZSBsb2NhbCBvciBwaHlz
aWNhbCBzeXN0ZW0gYWNjZXNzIGFuZAogbWF5IG9mdGVuIHJlc3VsdCBpbiB2aWN0aW0gcHJp
dmFjeSBpc3N1ZXMgYW5kIGluZm9ybWF0aW9uIGxlYWthZ2UuCgoMCgUFAAICARIDKAIFCgwK
BQUAAgICEgMoCAkKmQIKBAUAAgMSAy4CDRqLAiBNaW5vciB0aHJlYXRzIGluIHdoaWNoIGlt
cGFjdCBpcyBtaW5pbWl6ZWQsIHRoYXQgZG8gbm90IGNvbXByb21pc2UgdGhlCiB0YXJnZXQg
b3IgZXhwbG9pdHMgdGhhdCByZXF1aXJlIGFuIGF0dGFja2VyIHRvIHJlc2lkZSBvbiB0aGUg
c2FtZSBsb2NhbAogbmV0d29yayBhcyB0aGUgdmljdGltLCBhZmZlY3Qgb25seSBub24tc3Rh
bmRhcmQgY29uZmlndXJhdGlvbnMgb3Igb2JzY3VyZQogYXBwbGljYXRpb25zLCBvciBwcm92
aWRlIHZlcnkgbGltaXRlZCBhY2Nlc3MuCgoMCgUFAAIDARIDLgIICgwKBQUAAgMCEgMuCwwK
2AEKBAUAAgQSAzMCCxrKASBUaHJlYXRzIHRoYXQgaGF2ZSB0aGUgYWJpbGl0eSB0byBiZWNv
bWUgY3JpdGljYWwgYnV0IGhhdmUgbWl0aWdhdGluZwogZmFjdG9yczsgZm9yIGV4YW1wbGUs
IHRoZXkgbWF5IGJlIGRpZmZpY3VsdCB0byBleHBsb2l0LCBkbyBub3QgcmVzdWx0IGluCiBl
bGV2YXRlZCBwcml2aWxlZ2VzLCBvciBkbyBub3QgaGF2ZSBhIGxhcmdlIHZpY3RpbSBwb29s
LgoKDAoFBQACBAESAzMCBgoMCgUFAAIEAhIDMwkKCpkDCgQFAAIFEgM7Ag8aiwMgU2VyaW91
cyB0aHJlYXRzLCBzdWNoIGFzIHRob3NlIHRoYXQgYWZmZWN0IGRlZmF1bHQgaW5zdGFsbGF0
aW9ucyBvZiB3aWRlbHkKIGRlcGxveWVkIHNvZnR3YXJlLCByZXN1bHQgaW4gcm9vdCBjb21w
cm9taXNlIG9mIHNlcnZlcnMsIGFuZCB0aGUgZXhwbG9pdAogY29kZSBpcyB3aWRlbHkgYXZh
aWxhYmxlIHRvIGF0dGFja2Vycy4gVGhlIGF0dGFja2VyIHVzdWFsbHkgZG9lcyBub3QgbmVl
ZAogYW55IHNwZWNpYWwgYXV0aGVudGljYXRpb24gY3JlZGVudGlhbHMgb3Iga25vd2xlZGdl
IGFib3V0IHRoZSBpbmRpdmlkdWFsCiB2aWN0aW1zIGFuZCB0aGUgdGFyZ2V0IGRvZXMgbm90
IG5lZWQgdG8gYmUgbWFuaXB1bGF0ZWQgaW50byBwZXJmb3JtaW5nIGFueQogc3BlY2lhbCBm
dW5jdGlvbnMuCgoMCgUFAAIFARIDOwIKCgwKBQUAAgUCEgM7DQ4KHQoCBQESBD8AVwEaESBU
eXBlIG9mIHRocmVhdC4KCgoKAwUBARIDPwUPCiwKBAUBAgASA0ECHhofIFR5cGUgb2YgdGhy
ZWF0IG5vdCBzcGVjaWZpZWQuCgoMCgUFAQIAARIDQQIZCgwKBQUBAgACEgNBHB0KwgEKBAUB
AgESA0YCDhq0ASBUeXBlIG9mIHRocmVhdCBpcyBub3QgZGVyaXZhYmxlIGZyb20gdGhyZWF0
IElELiBBbiBvdmVycmlkZSB3aWxsIGJlCiBjcmVhdGVkIGZvciBhbGwgdHlwZXMuIEZpcmV3
YWxsIHdpbGwgaWdub3JlIG92ZXJyaWRkZW4gc2lnbmF0dXJlIElEJ3MKIHRoYXQgZG9uJ3Qg
ZXhpc3QgaW4gdGhlIHNwZWNpZmljIHR5cGUuCgoMCgUFAQIBARIDRgIJCgwKBQUBAgECEgNG
DA0KZAoEBQECAhIDSgIUGlcgVGhyZWF0cyByZWxhdGVkIHRvIHN5c3RlbSBmbGF3cyB0aGF0
IGFuIGF0dGFja2VyIG1pZ2h0IG90aGVyd2lzZSBhdHRlbXB0CiB0byBleHBsb2l0LgoKDAoF
BQECAgESA0oCDwoMCgUFAQICAhIDShITClsKBAUBAgMSA04CEBpOIFRocmVhdHMgcmVsYXRl
ZCB0byB2aXJ1c2VzIGFuZCBtYWx3YXJlIGZvdW5kIGluIGV4ZWN1dGFibGVzIGFuZCBmaWxl
CiB0eXBlcy4KCgwKBQUBAgMBEgNOAgsKDAoFBQECAwISA04ODwrGAQoEBQECBBIDUwIOGrgB
IFRocmVhdHMgcmVsYXRlZCB0byBjb21tYW5kLWFuZC1jb250cm9sIChDMikgYWN0aXZpdHks
IHdoZXJlIHNweXdhcmUgb24gYW4KIGluZmVjdGVkIGNsaWVudCBpcyBjb2xsZWN0aW5nIGRh
dGEgd2l0aG91dCB0aGUgdXNlcidzIGNvbnNlbnQgYW5kL29yCiBjb21tdW5pY2F0aW5nIHdp
dGggYSByZW1vdGUgYXR0YWNrZXIuCgoMCgUFAQIEARIDUwIJCgwKBQUBAgQCEgNTDA0KJgoE
BQECBRIDVgIKGhkgVGhyZWF0cyByZWxhdGVkIHRvIEROUy4KCgwKBQUBAgUBEgNWAgUKDAoF
BQECBQISA1YICQolCgIFAhIEWgBrARoZIFRocmVhdCBhY3Rpb24gb3ZlcnJpZGUuCgoKCgMF
AgESA1oFEQorCgQFAgIAEgNcAiAaHiBUaHJlYXQgYWN0aW9uIG5vdCBzcGVjaWZpZWQuCgoM
CgUFAgIAARIDXAIbCgwKBQUCAgACEgNcHh8KSAoEBQICARIDXwIVGjsgVGhlIGRlZmF1bHQg
YWN0aW9uIChhcyBzcGVjaWZpZWQgYnkgdGhlIHZlbmRvcikgaXMgdGFrZW4uCgoMCgUFAgIB
ARIDXwIQCgwKBQUCAgECEgNfExQKSQoEBQICAhIDYgIMGjwgVGhlIHBhY2tldCBtYXRjaGlu
ZyB0aGlzIHJ1bGUgd2lsbCBiZSBhbGxvd2VkIHRvIHRyYW5zbWl0LgoKDAoFBQICAgESA2IC
BwoMCgUFAgICAhIDYgoLCocBCgQFAgIDEgNmAgwaeiBUaGUgcGFja2V0IG1hdGNoaW5nIHRo
aXMgcnVsZSB3aWxsIGJlIGFsbG93ZWQgdG8gdHJhbnNtaXQsIGJ1dCBhIHRocmVhdF9sb2cK
IGVudHJ5IHdpbGwgYmUgc2VudCB0byB0aGUgY29uc3VtZXIgcHJvamVjdC4KCgwKBQUCAgMB
EgNmAgcKDAoFBQICAwISA2YKCwp7CgQFAgIEEgNqAgsabiBUaGUgcGFja2V0IG1hdGNoaW5n
IHRoaXMgcnVsZSB3aWxsIGJlIGRyb3BwZWQsIGFuZCBhIHRocmVhdF9sb2cgZW50cnkgd2ls
bAogYmUgc2VudCB0byB0aGUgY29uc3VtZXIgcHJvamVjdC4KCgwKBQUCAgQBEgNqAgYKDAoF
BQICBAISA2oJCgoiCgIFAxIFbgCGAQEaFSBBbnRpdmlydXMgcHJvdG9jb2wuCgoKCgMFAwES
A24FDQomCgQFAwIAEgNwAhsaGSBQcm90b2NvbCBub3Qgc3BlY2lmaWVkLgoKDAoFBQMCAAES
A3ACFgoMCgUFAwIAAhIDcBkaChwKBAUDAgESA3MCCxoPIFNNVFAgcHJvdG9jb2wKCgwKBQUD
AgEBEgNzAgYKDAoFBQMCAQISA3MJCgobCgQFAwICEgN2AgoaDiBTTUIgcHJvdG9jb2wKCgwK
BQUDAgIBEgN2AgUKDAoFBQMCAgISA3YICQocCgQFAwIDEgN5AgsaDyBQT1AzIHByb3RvY29s
CgoMCgUFAwIDARIDeQIGCgwKBQUDAgMCEgN5CQoKHAoEBQMCBBIDfAILGg8gSU1BUCBwcm90
b2NvbAoKDAoFBQMCBAESA3wCBgoMCgUFAwIEAhIDfAkKCh0KBAUDAgUSA38CDBoQIEhUVFAy
IHByb3RvY29sCgoMCgUFAwIFARIDfwIHCgwKBQUDAgUCEgN/CgsKHQoEBQMCBhIEggECCxoP
IEhUVFAgcHJvdG9jb2wKCg0KBQUDAgYBEgSCAQIGCg0KBQUDAgYCEgSCAQkKChwKBAUDAgcS
BIUBAgoaDiBGVFAgcHJvdG9jb2wKCg0KBQUDAgcBEgSFAQIFCg0KBQUDAgcCEgSFAQgJCm0K
AgQAEgaKAQCYAQEaXyBUaHJlYXRQcmV2ZW50aW9uUHJvZmlsZSBkZWZpbmVzIGFuIGFjdGlv
biBmb3Igc3BlY2lmaWMgdGhyZWF0IHNpZ25hdHVyZXMgb3IKIHNldmVyaXR5IGxldmVscy4K
CgsKAwQAARIEigEIHwpbCgQEAAIAEgaMAQKNAS8aSyBPcHRpb25hbC4gQ29uZmlndXJhdGlv
biBmb3Igb3ZlcnJpZGluZyB0aHJlYXRzIGFjdGlvbnMgYnkgc2V2ZXJpdHkgbWF0Y2guCgoN
CgUEAAIABBIEjAECCgoNCgUEAAIABhIEjAELGwoNCgUEAAIAARIEjAEcLgoNCgUEAAIAAxIE
jAExMgoNCgUEAAIACBIEjQEGLgoQCggEAAIACJwIABIEjQEHLQrpAQoEBAACARIGkgECkwEv
GtgBIE9wdGlvbmFsLiBDb25maWd1cmF0aW9uIGZvciBvdmVycmlkaW5nIHRocmVhdHMgYWN0
aW9ucyBieSB0aHJlYXRfaWQgbWF0Y2guCiBJZiBhIHRocmVhdCBpcyBtYXRjaGVkIGJvdGgg
YnkgY29uZmlndXJhdGlvbiBwcm92aWRlZCBpbiBzZXZlcml0eV9vdmVycmlkZXMKIGFuZCB0
aHJlYXRfb3ZlcnJpZGVzLCB0aGUgdGhyZWF0X292ZXJyaWRlcyBhY3Rpb24gaXMgYXBwbGll
ZC4KCg0KBQQAAgEEEgSSAQIKCg0KBQQAAgEGEgSSAQsZCg0KBQQAAgEBEgSSARoqCg0KBQQA
AgEDEgSSAS0uCg0KBQQAAgEIEgSTAQYuChAKCAQAAgEInAgAEgSTAQctClgKBAQAAgISBpYB
ApcBLxpIIE9wdGlvbmFsLiBDb25maWd1cmF0aW9uIGZvciBvdmVycmlkaW5nIGFudGl2aXJ1
cyBhY3Rpb25zIHBlciBwcm90b2NvbC4KCg0KBQQAAgIEEgSWAQIKCg0KBQQAAgIGEgSWAQsc
Cg0KBQQAAgIBEgSWAR0wCg0KBQQAAgIDEgSWATM0Cg0KBQQAAgIIEgSXAQYuChAKCAQAAgII
nAgAEgSXAQctCkoKAgQBEgabAQChAQEaPCBEZWZpbmVzIHdoYXQgYWN0aW9uIHRvIHRha2Ug
Zm9yIGEgc3BlY2lmaWMgc2V2ZXJpdHkgbWF0Y2guCgoLCgMEAQESBJsBCBgKMgoEBAECABIE
nQECQRokIFJlcXVpcmVkLiBTZXZlcml0eSBsZXZlbCB0byBtYXRjaC4KCg0KBQQBAgAGEgSd
AQIKCg0KBQQBAgABEgSdAQsTCg0KBQQBAgADEgSdARYXCg0KBQQBAgAIEgSdARhAChAKCAQB
AgAInAgAEgSdARk/CjEKBAQBAgESBKABAkMaIyBSZXF1aXJlZC4gVGhyZWF0IGFjdGlvbiBv
dmVycmlkZS4KCg0KBQQBAgEGEgSgAQIOCg0KBQQBAgEBEgSgAQ8VCg0KBQQBAgEDEgSgARgZ
Cg0KBQQBAgEIEgSgARpCChAKCAQBAgEInAgAEgSgARtBCksKAgQCEgakAQCuAQEaPSBEZWZp
bmVzIHdoYXQgYWN0aW9uIHRvIHRha2UgZm9yIGEgc3BlY2lmaWMgdGhyZWF0X2lkIG1hdGNo
LgoKCwoDBAIBEgSkAQgWCkUKBAQCAgASBKYBAkAaNyBSZXF1aXJlZC4gVmVuZG9yLXNwZWNp
ZmljIElEIG9mIGEgdGhyZWF0IHRvIG92ZXJyaWRlLgoKDQoFBAICAAUSBKYBAggKDQoFBAIC
AAESBKYBCRIKDQoFBAICAAMSBKYBFRYKDQoFBAICAAgSBKYBFz8KEAoIBAICAAicCAASBKYB
GD4KPAoEBAICARIEqQECQhouIE91dHB1dCBvbmx5LiBUeXBlIG9mIHRoZSB0aHJlYXQgKHJl
YWQgb25seSkuCgoNCgUEAgIBBhIEqQECDAoNCgUEAgIBARIEqQENEQoNCgUEAgIBAxIEqQEU
FQoNCgUEAgIBCBIEqQEWQQoQCggEAgIBCJwIABIEqQEXQAprCgQEAgICEgStAQJDGl0gUmVx
dWlyZWQuIFRocmVhdCBhY3Rpb24gb3ZlcnJpZGUuIEZvciBzb21lIHRocmVhdCB0eXBlcywg
b25seSBhIHN1YnNldCBvZgogYWN0aW9ucyBhcHBsaWVzLgoKDQoFBAICAgYSBK0BAg4KDQoF
BAICAgESBK0BDxUKDQoFBAICAgMSBK0BGBkKDQoFBAICAggSBK0BGkIKEAoIBAICAgicCAAS
BK0BG0EKTwoCBAMSBrEBALgBARpBIERlZmluZXMgd2hhdCBhY3Rpb24gdG8gdGFrZSBmb3Ig
YW50aXZpcnVzIHRocmVhdHMgcGVyIHByb3RvY29sLgoKCwoDBAMBEgSxAQgZCiwKBAQDAgAS
BLMBAkEaHiBSZXF1aXJlZC4gUHJvdG9jb2wgdG8gbWF0Y2guCgoNCgUEAwIABhIEswECCgoN
CgUEAwIAARIEswELEwoNCgUEAwIAAxIEswEWFwoNCgUEAwIACBIEswEYQAoQCggEAwIACJwI
ABIEswEZPwprCgQEAwIBEgS3AQJDGl0gUmVxdWlyZWQuIFRocmVhdCBhY3Rpb24gb3ZlcnJp
ZGUuIEZvciBzb21lIHRocmVhdCB0eXBlcywgb25seSBhIHN1YnNldCBvZgogYWN0aW9ucyBh
cHBsaWVzLgoKDQoFBAMCAQYSBLcBAg4KDQoFBAMCAQESBLcBDxUKDQoFBAMCAQMSBLcBGBkK
DQoFBAMCAQgSBLcBGkIKEAoIBAMCAQicCAASBLcBG0FiBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity ===
{
    package Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity;
    use constant {
        SEVERITY_UNSPECIFIED => 0,
        INFORMATIONAL => 1,
        LOW => 2,
        MEDIUM => 3,
        HIGH => 4,
        CRITICAL => 5,
    };
}

# === Enum: Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType ===
{
    package Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType;
    use constant {
        THREAT_TYPE_UNSPECIFIED => 0,
        UNKNOWN => 1,
        VULNERABILITY => 2,
        ANTIVIRUS => 3,
        SPYWARE => 4,
        DNS => 5,
    };
}

# === Enum: Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction ===
{
    package Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction;
    use constant {
        THREAT_ACTION_UNSPECIFIED => 0,
        DEFAULT_ACTION => 4,
        ALLOW => 1,
        ALERT => 2,
        DENY => 3,
    };
}

# === Enum: Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol ===
{
    package Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol;
    use constant {
        PROTOCOL_UNSPECIFIED => 0,
        SMTP => 1,
        SMB => 2,
        POP3 => 3,
        IMAP => 4,
        HTTP2 => 5,
        HTTP => 6,
        FTP => 7,
    };
}

# Message definitions

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatPreventionProfile ===
    # Fields for ThreatPreventionProfile
    # Field: severity_overrides Type: 11 (.google.cloud.networksecurity.v1.SeverityOverride)
    # Field: threat_overrides Type: 11 (.google.cloud.networksecurity.v1.ThreatOverride)
    # Field: antivirus_overrides Type: 11 (.google.cloud.networksecurity.v1.AntivirusOverride)

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::SeverityOverride ===
    # Fields for SeverityOverride
    # Field: severity Type: 14 (.google.cloud.networksecurity.v1.Severity)
    # Field: action Type: 14 (.google.cloud.networksecurity.v1.ThreatAction)

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatOverride ===
    # Fields for ThreatOverride
    # Field: threat_id Type: 9 ()
    # Field: type Type: 14 (.google.cloud.networksecurity.v1.ThreatType)
    # Field: action Type: 14 (.google.cloud.networksecurity.v1.ThreatAction)

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::AntivirusOverride ===
    # Fields for AntivirusOverride
    # Field: protocol Type: 14 (.google.cloud.networksecurity.v1.Protocol)
    # Field: action Type: 14 (.google.cloud.networksecurity.v1.ThreatAction)

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention - Compiled Protocol Buffers messages for google/cloud/networksecurity/v1/security_profile_group_threatprevention.proto

=head1 SYNOPSIS

    use Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention;

    my $msg = Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatPreventionProfile->new({
        severity_overrides => $severity_overrides,
        threat_overrides => $threat_overrides,
        antivirus_overrides => $antivirus_overrides,
    });

    # Read or update a field
    my $val = $msg->severity_overrides();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatPreventionProfile->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/networksecurity/v1/security_profile_group_threatprevention.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity

Enum values are exposed as constants in C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity> (e.g. C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity::SEVERITY_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity::SEVERITY_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity::INFORMATIONAL> => C<1>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity::LOW> => C<2>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity::MEDIUM> => C<3>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity::HIGH> => C<4>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Severity::CRITICAL> => C<5>

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType

Enum values are exposed as constants in C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType> (e.g. C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType::THREAT_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType::THREAT_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType::UNKNOWN> => C<1>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType::VULNERABILITY> => C<2>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType::ANTIVIRUS> => C<3>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType::SPYWARE> => C<4>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatType::DNS> => C<5>

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction

Enum values are exposed as constants in C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction> (e.g. C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction::THREAT_ACTION_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction::THREAT_ACTION_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction::DEFAULT_ACTION> => C<4>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction::ALLOW> => C<1>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction::ALERT> => C<2>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatAction::DENY> => C<3>

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol

Enum values are exposed as constants in C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol> (e.g. C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::PROTOCOL_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::PROTOCOL_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::SMTP> => C<1>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::SMB> => C<2>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::POP3> => C<3>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::IMAP> => C<4>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::HTTP2> => C<5>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::HTTP> => C<6>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Protocol::FTP> => C<7>

=back

=head1 MESSAGES

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatPreventionProfile

ThreatPreventionProfile defines an action for specific threat signatures or
severity levels.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->severity_overrides() >> / C<< $msg->severity_overrides($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::SeverityOverride>)

Optional. Configuration for overriding threats actions by severity match.

=item * C<< $msg->threat_overrides() >> / C<< $msg->threat_overrides($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatOverride>)

Optional. Configuration for overriding threats actions by threat_id match.
If a threat is matched both by configuration provided in severity_overrides
and threat_overrides, the threat_overrides action is applied.

=item * C<< $msg->antivirus_overrides() >> / C<< $msg->antivirus_overrides($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::AntivirusOverride>)

Optional. Configuration for overriding antivirus actions per protocol.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::SeverityOverride

Defines what action to take for a specific severity match.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->severity() >> / C<< $msg->severity($value) >>

Type: C<Enum> (L<Google::Cloud::Networksecurity::V1::Severity>)

Required. Severity level to match.

=item * C<< $msg->action() >> / C<< $msg->action($value) >>

Type: C<Enum> (L<Google::Cloud::Networksecurity::V1::ThreatAction>)

Required. Threat action override.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatOverride

Defines what action to take for a specific threat_id match.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->threat_id() >> / C<< $msg->threat_id($value) >>

Type: C<String>

Required. Vendor-specific ID of a threat to override.

=item * C<< $msg->type() >> / C<< $msg->type($value) >>

Type: C<Enum> (L<Google::Cloud::Networksecurity::V1::ThreatType>)

Output only. Type of the threat (read only).

=item * C<< $msg->action() >> / C<< $msg->action($value) >>

Type: C<Enum> (L<Google::Cloud::Networksecurity::V1::ThreatAction>)

Required. Threat action override. For some threat types, only a subset of
actions applies.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::AntivirusOverride

Defines what action to take for antivirus threats per protocol.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->protocol() >> / C<< $msg->protocol($value) >>

Type: C<Enum> (L<Google::Cloud::Networksecurity::V1::Protocol>)

Required. Protocol to match.

=item * C<< $msg->action() >> / C<< $msg->action($value) >>

Type: C<Enum> (L<Google::Cloud::Networksecurity::V1::ThreatAction>)

Required. Threat action override. For some threat types, only a subset of
actions applies.

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
