package Google::Cloud::Networksecurity::V1::SecurityProfileGroup;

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
    eval { require Google::Cloud::Networksecurity::V1::SecurityProfileGroupIntercept };
    eval { require Google::Cloud::Networksecurity::V1::SecurityProfileGroupMirroring };
    eval { require Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention };
    eval { require Google::Cloud::Networksecurity::V1::SecurityProfileGroupUrlfiltering };
    eval { require Google::Protobuf::Timestamp };
    my $descriptor_b64 = <<'EOF';
Cjxnb29nbGUvY2xvdWQvbmV0d29ya3NlY3VyaXR5L3YxL3NlY3VyaXR5X3Byb2ZpbGVfZ3Jv
dXAucHJvdG8SH2dvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEaH2dvb2dsZS9hcGkv
ZmllbGRfYmVoYXZpb3IucHJvdG8aGWdvb2dsZS9hcGkvcmVzb3VyY2UucHJvdG8aRmdvb2ds
ZS9jbG91ZC9uZXR3b3Jrc2VjdXJpdHkvdjEvc2VjdXJpdHlfcHJvZmlsZV9ncm91cF9pbnRl
cmNlcHQucHJvdG8aRmdvb2dsZS9jbG91ZC9uZXR3b3Jrc2VjdXJpdHkvdjEvc2VjdXJpdHlf
cHJvZmlsZV9ncm91cF9taXJyb3JpbmcucHJvdG8aTWdvb2dsZS9jbG91ZC9uZXR3b3Jrc2Vj
dXJpdHkvdjEvc2VjdXJpdHlfcHJvZmlsZV9ncm91cF90aHJlYXRwcmV2ZW50aW9uLnByb3Rv
Gklnb29nbGUvY2xvdWQvbmV0d29ya3NlY3VyaXR5L3YxL3NlY3VyaXR5X3Byb2ZpbGVfZ3Jv
dXBfdXJsZmlsdGVyaW5nLnByb3RvGh9nb29nbGUvcHJvdG9idWYvdGltZXN0YW1wLnByb3Rv
IvIIChRTZWN1cml0eVByb2ZpbGVHcm91cBIaCgRuYW1lGAEgASgJQgbgQQXgQQhSBG5hbWUS
JQoLZGVzY3JpcHRpb24YAiABKAlCA+BBAVILZGVzY3JpcHRpb24SQAoLY3JlYXRlX3RpbWUY
AyABKAsyGi5nb29nbGUucHJvdG9idWYuVGltZXN0YW1wQgPgQQNSCmNyZWF0ZVRpbWUSQAoL
dXBkYXRlX3RpbWUYBCABKAsyGi5nb29nbGUucHJvdG9idWYuVGltZXN0YW1wQgPgQQNSCnVw
ZGF0ZVRpbWUSFwoEZXRhZxgFIAEoCUID4EEDUgRldGFnEiUKDGRhdGFfcGF0aF9pZBgMIAEo
BEID4EEDUgpkYXRhUGF0aElkEl4KBmxhYmVscxgHIAMoCzJBLmdvb2dsZS5jbG91ZC5uZXR3
b3Jrc2VjdXJpdHkudjEuU2VjdXJpdHlQcm9maWxlR3JvdXAuTGFiZWxzRW50cnlCA+BBAVIG
bGFiZWxzEnIKGXRocmVhdF9wcmV2ZW50aW9uX3Byb2ZpbGUYBiABKAlCNuBBAfpBMAoubmV0
d29ya3NlY3VyaXR5Lmdvb2dsZWFwaXMuY29tL1NlY3VyaXR5UHJvZmlsZVIXdGhyZWF0UHJl
dmVudGlvblByb2ZpbGUScAoYY3VzdG9tX21pcnJvcmluZ19wcm9maWxlGAggASgJQjbgQQH6
QTAKLm5ldHdvcmtzZWN1cml0eS5nb29nbGVhcGlzLmNvbS9TZWN1cml0eVByb2ZpbGVSFmN1
c3RvbU1pcnJvcmluZ1Byb2ZpbGUScAoYY3VzdG9tX2ludGVyY2VwdF9wcm9maWxlGAkgASgJ
QjbgQQH6QTAKLm5ldHdvcmtzZWN1cml0eS5nb29nbGVhcGlzLmNvbS9TZWN1cml0eVByb2Zp
bGVSFmN1c3RvbUludGVyY2VwdFByb2ZpbGUSagoVdXJsX2ZpbHRlcmluZ19wcm9maWxlGAsg
ASgJQjbgQQH6QTAKLm5ldHdvcmtzZWN1cml0eS5nb29nbGVhcGlzLmNvbS9TZWN1cml0eVBy
b2ZpbGVSE3VybEZpbHRlcmluZ1Byb2ZpbGUaOQoLTGFiZWxzRW50cnkSEAoDa2V5GAEgASgJ
UgNrZXkSFAoFdmFsdWUYAiABKAlSBXZhbHVlOgI4ATrzAepB7wEKM25ldHdvcmtzZWN1cml0
eS5nb29nbGVhcGlzLmNvbS9TZWN1cml0eVByb2ZpbGVHcm91cBJgb3JnYW5pemF0aW9ucy97
b3JnYW5pemF0aW9ufS9sb2NhdGlvbnMve2xvY2F0aW9ufS9zZWN1cml0eVByb2ZpbGVHcm91
cHMve3NlY3VyaXR5X3Byb2ZpbGVfZ3JvdXB9ElZwcm9qZWN0cy97cHJvamVjdH0vbG9jYXRp
b25zL3tsb2NhdGlvbn0vc2VjdXJpdHlQcm9maWxlR3JvdXBzL3tzZWN1cml0eV9wcm9maWxl
X2dyb3VwfSKWCgoPU2VjdXJpdHlQcm9maWxlEnYKGXRocmVhdF9wcmV2ZW50aW9uX3Byb2Zp
bGUYByABKAsyOC5nb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLlRocmVhdFByZXZl
bnRpb25Qcm9maWxlSABSF3RocmVhdFByZXZlbnRpb25Qcm9maWxlEnMKGGN1c3RvbV9taXJy
b3JpbmdfcHJvZmlsZRgJIAEoCzI3Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEu
Q3VzdG9tTWlycm9yaW5nUHJvZmlsZUgAUhZjdXN0b21NaXJyb3JpbmdQcm9maWxlEnMKGGN1
c3RvbV9pbnRlcmNlcHRfcHJvZmlsZRgKIAEoCzI3Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2Vj
dXJpdHkudjEuQ3VzdG9tSW50ZXJjZXB0UHJvZmlsZUgAUhZjdXN0b21JbnRlcmNlcHRQcm9m
aWxlEmoKFXVybF9maWx0ZXJpbmdfcHJvZmlsZRgMIAEoCzI0Lmdvb2dsZS5jbG91ZC5uZXR3
b3Jrc2VjdXJpdHkudjEuVXJsRmlsdGVyaW5nUHJvZmlsZUgAUhN1cmxGaWx0ZXJpbmdQcm9m
aWxlEhoKBG5hbWUYASABKAlCBuBBBeBBCFIEbmFtZRIlCgtkZXNjcmlwdGlvbhgCIAEoCUID
4EEBUgtkZXNjcmlwdGlvbhJACgtjcmVhdGVfdGltZRgDIAEoCzIaLmdvb2dsZS5wcm90b2J1
Zi5UaW1lc3RhbXBCA+BBA1IKY3JlYXRlVGltZRJACgt1cGRhdGVfdGltZRgEIAEoCzIaLmdv
b2dsZS5wcm90b2J1Zi5UaW1lc3RhbXBCA+BBA1IKdXBkYXRlVGltZRIXCgRldGFnGAUgASgJ
QgPgQQNSBGV0YWcSWQoGbGFiZWxzGAggAygLMjwuZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1
cml0eS52MS5TZWN1cml0eVByb2ZpbGUuTGFiZWxzRW50cnlCA+BBAVIGbGFiZWxzElUKBHR5
cGUYBiABKA4yPC5nb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLlNlY3VyaXR5UHJv
ZmlsZS5Qcm9maWxlVHlwZUID4EEFUgR0eXBlGjkKC0xhYmVsc0VudHJ5EhAKA2tleRgBIAEo
CVIDa2V5EhQKBXZhbHVlGAIgASgJUgV2YWx1ZToCOAEigQEKC1Byb2ZpbGVUeXBlEhwKGFBS
T0ZJTEVfVFlQRV9VTlNQRUNJRklFRBAAEhUKEVRIUkVBVF9QUkVWRU5USU9OEAESFAoQQ1VT
VE9NX01JUlJPUklORxACEhQKEENVU1RPTV9JTlRFUkNFUFQQAxIRCg1VUkxfRklMVEVSSU5H
EAU62AHqQdQBCi5uZXR3b3Jrc2VjdXJpdHkuZ29vZ2xlYXBpcy5jb20vU2VjdXJpdHlQcm9m
aWxlElVvcmdhbml6YXRpb25zL3tvcmdhbml6YXRpb259L2xvY2F0aW9ucy97bG9jYXRpb259
L3NlY3VyaXR5UHJvZmlsZXMve3NlY3VyaXR5X3Byb2ZpbGV9Ektwcm9qZWN0cy97cHJvamVj
dH0vbG9jYXRpb25zL3tsb2NhdGlvbn0vc2VjdXJpdHlQcm9maWxlcy97c2VjdXJpdHlfcHJv
ZmlsZX1CCQoHcHJvZmlsZUL6AQojY29tLmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHku
djFCGVNlY3VyaXR5UHJvZmlsZUdyb3VwUHJvdG9QAVpNY2xvdWQuZ29vZ2xlLmNvbS9nby9u
ZXR3b3Jrc2VjdXJpdHkvYXBpdjEvbmV0d29ya3NlY3VyaXR5cGI7bmV0d29ya3NlY3VyaXR5
cGKqAh9Hb29nbGUuQ2xvdWQuTmV0d29ya1NlY3VyaXR5LlYxygIfR29vZ2xlXENsb3VkXE5l
dHdvcmtTZWN1cml0eVxWMeoCIkdvb2dsZTo6Q2xvdWQ6Ok5ldHdvcmtTZWN1cml0eTo6VjFK
7CwKBxIFDgC7AQEKvAQKAQwSAw4AEjKxBCBDb3B5cmlnaHQgMjAyNiBHb29nbGUgTExDCgog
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
ACgKCQoCAwASAxIAKQoJCgIDARIDEwAjCgkKAgMCEgMUAFAKCQoCAwMSAxUAUAoJCgIDBBID
FgBXCgkKAgMFEgMXAFMKCQoCAwYSAxgAKQoICgEIEgMaADwKCQoCCCUSAxoAPAoICgEIEgMb
AGQKCQoCCAsSAxsAZAoICgEIEgMcACIKCQoCCAoSAxwAIgoICgEIEgMdADoKCQoCCAgSAx0A
OgoICgEIEgMeADwKCQoCCAESAx4APAoICgEIEgMfADwKCQoCCCkSAx8APAoICgEIEgMgADsK
CQoCCC0SAyAAOwplCgIEABIEJABuARpZIFNlY3VyaXR5UHJvZmlsZUdyb3VwIGlzIGEgcmVz
b3VyY2UgdGhhdCBkZWZpbmVzIHRoZSBiZWhhdmlvciBmb3IgdmFyaW91cwogUHJvZmlsZVR5
cGVzLgoKCgoDBAABEgMkCBwKCwoDBAAHEgQlAikECg0KBQQAB50IEgQlAikECscBCgQEAAIA
EgQuAjEEGrgBIEltbXV0YWJsZS4gSWRlbnRpZmllci4gTmFtZSBvZiB0aGUgU2VjdXJpdHlQ
cm9maWxlR3JvdXAgcmVzb3VyY2UuIEl0CiBtYXRjaGVzIHBhdHRlcm4KIGBwcm9qZWN0c3xv
cmdhbml6YXRpb25zLyovbG9jYXRpb25zL3tsb2NhdGlvbn0vc2VjdXJpdHlQcm9maWxlR3Jv
dXBzL3tzZWN1cml0eV9wcm9maWxlX2dyb3VwfWAuCgoMCgUEAAIABRIDLgIICgwKBQQAAgAB
EgMuCQ0KDAoFBAACAAMSAy4QEQoNCgUEAAIACBIELhIxAwoPCggEAAIACJwIABIDLwQrCg8K
CAQAAgAInAgBEgMwBCwKYwoEBAACARIDNQJCGlYgT3B0aW9uYWwuIEFuIG9wdGlvbmFsIGRl
c2NyaXB0aW9uIG9mIHRoZSBwcm9maWxlIGdyb3VwLiBNYXggbGVuZ3RoIDIwNDgKIGNoYXJh
Y3RlcnMuCgoMCgUEAAIBBRIDNQIICgwKBQQAAgEBEgM1CRQKDAoFBAACAQMSAzUXGAoMCgUE
AAIBCBIDNRlBCg8KCAQAAgEInAgAEgM1GkAKOQoEBAACAhIEOAI5MhorIE91dHB1dCBvbmx5
LiBSZXNvdXJjZSBjcmVhdGlvbiB0aW1lc3RhbXAuCgoMCgUEAAICBhIDOAIbCgwKBQQAAgIB
EgM4HCcKDAoFBAACAgMSAzgqKwoMCgUEAAICCBIDOQYxCg8KCAQAAgIInAgAEgM5BzAKPAoE
BAACAxIEPAI9MhouIE91dHB1dCBvbmx5LiBMYXN0IHJlc291cmNlIHVwZGF0ZSB0aW1lc3Rh
bXAuCgoMCgUEAAIDBhIDPAIbCgwKBQQAAgMBEgM8HCcKDAoFBAACAwMSAzwqKwoMCgUEAAID
CBIDPQYxCg8KCAQAAgMInAgAEgM9BzAK2AEKBAQAAgQSA0ICPhrKASBPdXRwdXQgb25seS4g
VGhpcyBjaGVja3N1bSBpcyBjb21wdXRlZCBieSB0aGUgc2VydmVyIGJhc2VkIG9uIHRoZSB2
YWx1ZSBvZgogb3RoZXIgZmllbGRzLCBhbmQgbWF5IGJlIHNlbnQgb24gdXBkYXRlIGFuZCBk
ZWxldGUgcmVxdWVzdHMgdG8gZW5zdXJlIHRoZQogY2xpZW50IGhhcyBhbiB1cC10by1kYXRl
IHZhbHVlIGJlZm9yZSBwcm9jZWVkaW5nLgoKDAoFBAACBAUSA0ICCAoMCgUEAAIEARIDQgkN
CgwKBQQAAgQDEgNCEBEKDAoFBAACBAgSA0ISPQoPCggEAAIECJwIABIDQhM8CmUKBAQAAgUS
A0YCRxpYIE91dHB1dCBvbmx5LiBJZGVudGlmaWVyIHVzZWQgYnkgdGhlIGRhdGEtcGF0aC4g
VW5pcXVlIHdpdGhpbiBge2NvbnRhaW5lciwKIGxvY2F0aW9ufWAuCgoMCgUEAAIFBRIDRgII
CgwKBQQAAgUBEgNGCRUKDAoFBAACBQMSA0YYGgoMCgUEAAIFCBIDRhtGCg8KCAQAAgUInAgA
EgNGHEUKMwoEBAACBhIDSQJKGiYgT3B0aW9uYWwuIExhYmVscyBhcyBrZXkgdmFsdWUgcGFp
cnMuCgoMCgUEAAIGBhIDSQIVCgwKBQQAAgYBEgNJFhwKDAoFBAACBgMSA0kfIAoMCgUEAAIG
CBIDSSFJCg8KCAQAAgYInAgAEgNJIkgKYgoEBAACBxIETQJSBBpUIE9wdGlvbmFsLiBSZWZl
cmVuY2UgdG8gYSBTZWN1cml0eVByb2ZpbGUgd2l0aCB0aGUgVGhyZWF0UHJldmVudGlvbgog
Y29uZmlndXJhdGlvbi4KCgwKBQQAAgcFEgNNAggKDAoFBAACBwESA00JIgoMCgUEAAIHAxID
TSUmCg0KBQQAAgcIEgRNJ1IDCg8KCAQAAgcInAgAEgNOBCoKDwoHBAACBwifCBIETwRRBQph
CgQEAAIIEgRWAlsEGlMgT3B0aW9uYWwuIFJlZmVyZW5jZSB0byBhIFNlY3VyaXR5UHJvZmls
ZSB3aXRoIHRoZSBDdXN0b21NaXJyb3JpbmcKIGNvbmZpZ3VyYXRpb24uCgoMCgUEAAIIBRID
VgIICgwKBQQAAggBEgNWCSEKDAoFBAACCAMSA1YkJQoNCgUEAAIICBIEViZbAwoPCggEAAII
CJwIABIDVwQqCg8KBwQAAggInwgSBFgEWgUKYQoEBAACCRIEXwJkBBpTIE9wdGlvbmFsLiBS
ZWZlcmVuY2UgdG8gYSBTZWN1cml0eVByb2ZpbGUgd2l0aCB0aGUgQ3VzdG9tSW50ZXJjZXB0
CiBjb25maWd1cmF0aW9uLgoKDAoFBAACCQUSA18CCAoMCgUEAAIJARIDXwkhCgwKBQQAAgkD
EgNfJCUKDQoFBAACCQgSBF8mZAMKDwoIBAACCQicCAASA2AEKgoPCgcEAAIJCJ8IEgRhBGMF
Cl4KBAQAAgoSBGgCbQQaUCBPcHRpb25hbC4gUmVmZXJlbmNlIHRvIGEgU2VjdXJpdHlQcm9m
aWxlIHdpdGggdGhlIFVybEZpbHRlcmluZwogY29uZmlndXJhdGlvbi4KCgwKBQQAAgoFEgNo
AggKDAoFBAACCgESA2gJHgoMCgUEAAIKAxIDaCEjCg0KBQQAAgoIEgRoJG0DCg8KCAQAAgoI
nAgAEgNpBCoKDwoHBAACCgifCBIEagRsBQplCgIEARIFcgC7AQEaWCBTZWN1cml0eVByb2Zp
bGUgaXMgYSByZXNvdXJjZSB0aGF0IGRlZmluZXMgdGhlIGJlaGF2aW9yIGZvciBvbmUgb2Yg
bWFueQogUHJvZmlsZVR5cGVzLgoKCgoDBAEBEgNyCBcKCwoDBAEHEgRzAncECg0KBQQBB50I
EgRzAncEClQKBAQBBAASBXoCiQEDGkUgVGhlIHBvc3NpYmxlIHR5cGVzIHRoYXQgdGhlIFNl
Y3VyaXR5UHJvZmlsZSByZXNvdXJjZSBjYW4gY29uZmlndXJlLgoKDAoFBAEEAAESA3oHEgos
CgYEAQQAAgASA3wEIRodIFByb2ZpbGUgdHlwZSBub3Qgc3BlY2lmaWVkLgoKDgoHBAEEAAIA
ARIDfAQcCg4KBwQBBAACAAISA3wfIAo0CgYEAQQAAgESA38EGholIFByb2ZpbGUgdHlwZSBm
b3IgdGhyZWF0IHByZXZlbnRpb24uCgoOCgcEAQQAAgEBEgN/BBUKDgoHBAEEAAIBAhIDfxgZ
CjYKBgQBBAACAhIEggEEGRomIFByb2ZpbGUgdHlwZSBmb3IgcGFja2V0IG1pcnJvcmluZyB2
MgoKDwoHBAEEAAICARIEggEEFAoPCgcEAQQAAgICEgSCARcYCigKBgQBBAACAxIEhQEEGRoY
IFByb2ZpbGUgdHlwZSBmb3IgVFBQSS4KCg8KBwQBBAACAwESBIUBBBQKDwoHBAEEAAIDAhIE
hQEXGAoxCgYEAQQAAgQSBIgBBBYaISBQcm9maWxlIHR5cGUgZm9yIFVSTCBmaWx0ZXJpbmcu
CgoPCgcEAQQAAgQBEgSIAQQRCg8KBwQBBAACBAISBIgBFBUKtAEKBAQBCAASBo4BApoBAxqj
ASBUaGUgYmVoYXZpb3IgZm9yIHRoZSBQcm9maWxlVHlwZSB0aGF0IHRoZSBTZWN1cml0eVBy
b2ZpbGUgcmVzb3VyY2UgaXMgbWVhbnQKIHRvIGNvbmZpZ3VyZS4gVGhpcyBmaWVsZCBtdXN0
IGNvcnJlc3BvbmQgdG8gdGhlIFByb2ZpbGVUeXBlIG9mIHRoZQogU2VjdXJpdHlQcm9maWxl
LgoKDQoFBAEIAAESBI4BCA8KTAoEBAECABIEkAEEOho+IFRoZSB0aHJlYXQgcHJldmVudGlv
biBjb25maWd1cmF0aW9uIGZvciB0aGUgU2VjdXJpdHlQcm9maWxlLgoKDQoFBAECAAYSBJAB
BBsKDQoFBAECAAESBJABHDUKDQoFBAECAAMSBJABODkKVQoEBAECARIEkwEEOBpHIFRoZSBj
dXN0b20gUGFja2V0IE1pcnJvcmluZyB2MiBjb25maWd1cmF0aW9uIGZvciB0aGUgU2VjdXJp
dHlQcm9maWxlLgoKDQoFBAECAQYSBJMBBBoKDQoFBAECAQESBJMBGzMKDQoFBAECAQMSBJMB
NjcKRgoEBAECAhIElgEEORo4IFRoZSBjdXN0b20gVFBQSSBjb25maWd1cmF0aW9uIGZvciB0
aGUgU2VjdXJpdHlQcm9maWxlLgoKDQoFBAECAgYSBJYBBBoKDQoFBAECAgESBJYBGzMKDQoF
BAECAgMSBJYBNjgKSAoEBAECAxIEmQEEMxo6IFRoZSBVUkwgZmlsdGVyaW5nIGNvbmZpZ3Vy
YXRpb24gZm9yIHRoZSBTZWN1cml0eVByb2ZpbGUuCgoNCgUEAQIDBhIEmQEEFwoNCgUEAQID
ARIEmQEYLQoNCgUEAQIDAxIEmQEwMgq5AQoEBAECBBIGnwECogEEGqgBIEltbXV0YWJsZS4g
SWRlbnRpZmllci4gTmFtZSBvZiB0aGUgU2VjdXJpdHlQcm9maWxlIHJlc291cmNlLiBJdCBt
YXRjaGVzCiBwYXR0ZXJuCiBgcHJvamVjdHN8b3JnYW5pemF0aW9ucy8qL2xvY2F0aW9ucy97
bG9jYXRpb259L3NlY3VyaXR5UHJvZmlsZXMve3NlY3VyaXR5X3Byb2ZpbGV9YC4KCg0KBQQB
AgQFEgSfAQIICg0KBQQBAgQBEgSfAQkNCg0KBQQBAgQDEgSfARARCg8KBQQBAgQIEgafARKi
AQMKEAoIBAECBAicCAASBKABBCsKEAoIBAECBAicCAESBKEBBCwKXQoEBAECBRIEpgECQhpP
IE9wdGlvbmFsLiBBbiBvcHRpb25hbCBkZXNjcmlwdGlvbiBvZiB0aGUgcHJvZmlsZS4gTWF4
IGxlbmd0aCA1MTIKIGNoYXJhY3RlcnMuCgoNCgUEAQIFBRIEpgECCAoNCgUEAQIFARIEpgEJ
FAoNCgUEAQIFAxIEpgEXGAoNCgUEAQIFCBIEpgEZQQoQCggEAQIFCJwIABIEpgEaQAo7CgQE
AQIGEgapAQKqATIaKyBPdXRwdXQgb25seS4gUmVzb3VyY2UgY3JlYXRpb24gdGltZXN0YW1w
LgoKDQoFBAECBgYSBKkBAhsKDQoFBAECBgESBKkBHCcKDQoFBAECBgMSBKkBKisKDQoFBAEC
BggSBKoBBjEKEAoIBAECBgicCAASBKoBBzAKPgoEBAECBxIGrQECrgEyGi4gT3V0cHV0IG9u
bHkuIExhc3QgcmVzb3VyY2UgdXBkYXRlIHRpbWVzdGFtcC4KCg0KBQQBAgcGEgStAQIbCg0K
BQQBAgcBEgStARwnCg0KBQQBAgcDEgStASorCg0KBQQBAgcIEgSuAQYxChAKCAQBAgcInAgA
EgSuAQcwCtkBCgQEAQIIEgSzAQI+GsoBIE91dHB1dCBvbmx5LiBUaGlzIGNoZWNrc3VtIGlz
IGNvbXB1dGVkIGJ5IHRoZSBzZXJ2ZXIgYmFzZWQgb24gdGhlIHZhbHVlIG9mCiBvdGhlciBm
aWVsZHMsIGFuZCBtYXkgYmUgc2VudCBvbiB1cGRhdGUgYW5kIGRlbGV0ZSByZXF1ZXN0cyB0
byBlbnN1cmUgdGhlCiBjbGllbnQgaGFzIGFuIHVwLXRvLWRhdGUgdmFsdWUgYmVmb3JlIHBy
b2NlZWRpbmcuCgoNCgUEAQIIBRIEswECCAoNCgUEAQIIARIEswEJDQoNCgUEAQIIAxIEswEQ
EQoNCgUEAQIICBIEswESPQoQCggEAQIICJwIABIEswETPAo0CgQEAQIJEgS2AQJKGiYgT3B0
aW9uYWwuIExhYmVscyBhcyBrZXkgdmFsdWUgcGFpcnMuCgoNCgUEAQIJBhIEtgECFQoNCgUE
AQIJARIEtgEWHAoNCgUEAQIJAxIEtgEfIAoNCgUEAQIJCBIEtgEhSQoQCggEAQIJCJwIABIE
tgEiSApgCgQEAQIKEgS6AQJBGlIgSW1tdXRhYmxlLiBUaGUgc2luZ2xlIFByb2ZpbGVUeXBl
IHRoYXQgdGhlIFNlY3VyaXR5UHJvZmlsZSByZXNvdXJjZQogY29uZmlndXJlcy4KCg0KBQQB
AgoGEgS6AQINCg0KBQQBAgoBEgS6AQ4SCg0KBQQBAgoDEgS6ARUWCg0KBQQBAgoIEgS6ARdA
ChAKCAQBAgoInAgAEgS6ARg/YgZwcm90bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup ===
    # Fields for SecurityProfileGroup
    # Field: name Type: 9 ()
    # Field: description Type: 9 ()
    # Field: create_time Type: 11 (.google.protobuf.Timestamp)
    # Field: update_time Type: 11 (.google.protobuf.Timestamp)
    # Field: etag Type: 9 ()
    # Field: data_path_id Type: 4 ()
    # Field: labels Type: 11 (.google.cloud.networksecurity.v1.SecurityProfileGroup.LabelsEntry)
    # Field: threat_prevention_profile Type: 9 ()
    # Field: custom_mirroring_profile Type: 9 ()
    # Field: custom_intercept_profile Type: 9 ()
    # Field: url_filtering_profile Type: 9 ()

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile ===
    # Fields for SecurityProfile
    # Field: threat_prevention_profile Type: 11 (.google.cloud.networksecurity.v1.ThreatPreventionProfile)
    # Field: custom_mirroring_profile Type: 11 (.google.cloud.networksecurity.v1.CustomMirroringProfile)
    # Field: custom_intercept_profile Type: 11 (.google.cloud.networksecurity.v1.CustomInterceptProfile)
    # Field: url_filtering_profile Type: 11 (.google.cloud.networksecurity.v1.UrlFilteringProfile)
    # Field: name Type: 9 ()
    # Field: description Type: 9 ()
    # Field: create_time Type: 11 (.google.protobuf.Timestamp)
    # Field: update_time Type: 11 (.google.protobuf.Timestamp)
    # Field: etag Type: 9 ()
    # Field: labels Type: 11 (.google.cloud.networksecurity.v1.SecurityProfile.LabelsEntry)
    # Field: type Type: 14 (.google.cloud.networksecurity.v1.SecurityProfile.ProfileType)

# Enum: Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType
{
    package Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType;
    use constant {
        PROFILE_TYPE_UNSPECIFIED => 0,
        THREAT_PREVENTION => 1,
        CUSTOM_MIRRORING => 2,
        CUSTOM_INTERCEPT => 3,
        URL_FILTERING => 5,
    };
}
our $SecurityProfile_PROFILE_TYPE_UNSPECIFIED = 0;
our $SecurityProfile_THREAT_PREVENTION = 1;
our $SecurityProfile_CUSTOM_MIRRORING = 2;
our $SecurityProfile_CUSTOM_INTERCEPT = 3;
our $SecurityProfile_URL_FILTERING = 5;

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Networksecurity::V1::SecurityProfileGroup - Compiled Protocol Buffers messages for google/cloud/networksecurity/v1/security_profile_group.proto

=head1 SYNOPSIS

    use Google::Cloud::Networksecurity::V1::SecurityProfileGroup;

    my $msg = Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup->new({
        name => $name,
        description => $description,
        create_time => $create_time,
        update_time => $update_time,
    });

    # Read or update a field
    my $val = $msg->name();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/networksecurity/v1/security_profile_group.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup

SecurityProfileGroup is a resource that defines the behavior for various
ProfileTypes.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Immutable. Identifier. Name of the SecurityProfileGroup resource. It
matches pattern
`projects|organizations/*/locations/{location}/securityProfileGroups/{security_profile_group}`.

=item * C<< $msg->description() >> / C<< $msg->description($value) >>

Type: C<String>

Optional. An optional description of the profile group. Max length 2048
characters.

=item * C<< $msg->create_time() >> / C<< $msg->create_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. Resource creation timestamp.

=item * C<< $msg->update_time() >> / C<< $msg->update_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. Last resource update timestamp.

=item * C<< $msg->etag() >> / C<< $msg->etag($value) >>

Type: C<String>

Output only. This checksum is computed by the server based on the value of
other fields, and may be sent on update and delete requests to ensure the
client has an up-to-date value before proceeding.

=item * C<< $msg->data_path_id() >> / C<< $msg->data_path_id($value) >>

Type: C<UInt64>

Output only. Identifier used by the data-path. Unique within `{container,
location}`.

=item * C<< $msg->labels() >> / C<< $msg->labels($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup::LabelsEntry>)

Optional. Labels as key value pairs.

=item * C<< $msg->threat_prevention_profile() >> / C<< $msg->threat_prevention_profile($value) >>

Type: C<String>

Optional. Reference to a SecurityProfile with the ThreatPrevention
configuration.

=item * C<< $msg->custom_mirroring_profile() >> / C<< $msg->custom_mirroring_profile($value) >>

Type: C<String>

Optional. Reference to a SecurityProfile with the CustomMirroring
configuration.

=item * C<< $msg->custom_intercept_profile() >> / C<< $msg->custom_intercept_profile($value) >>

Type: C<String>

Optional. Reference to a SecurityProfile with the CustomIntercept
configuration.

=item * C<< $msg->url_filtering_profile() >> / C<< $msg->url_filtering_profile($value) >>

Type: C<String>

Optional. Reference to a SecurityProfile with the UrlFiltering
configuration.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile

SecurityProfile is a resource that defines the behavior for one of many
ProfileTypes.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->threat_prevention_profile() >> / C<< $msg->threat_prevention_profile($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupThreatprevention::ThreatPreventionProfile>)

The threat prevention configuration for the SecurityProfile.

=item * C<< $msg->custom_mirroring_profile() >> / C<< $msg->custom_mirroring_profile($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupMirroring::CustomMirroringProfile>)

The custom Packet Mirroring v2 configuration for the SecurityProfile.

=item * C<< $msg->custom_intercept_profile() >> / C<< $msg->custom_intercept_profile($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupIntercept::CustomInterceptProfile>)

The custom TPPI configuration for the SecurityProfile.

=item * C<< $msg->url_filtering_profile() >> / C<< $msg->url_filtering_profile($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupUrlfiltering::UrlFilteringProfile>)

The URL filtering configuration for the SecurityProfile.

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Immutable. Identifier. Name of the SecurityProfile resource. It matches
pattern
`projects|organizations/*/locations/{location}/securityProfiles/{security_profile}`.

=item * C<< $msg->description() >> / C<< $msg->description($value) >>

Type: C<String>

Optional. An optional description of the profile. Max length 512
characters.

=item * C<< $msg->create_time() >> / C<< $msg->create_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. Resource creation timestamp.

=item * C<< $msg->update_time() >> / C<< $msg->update_time($value) >>

Type: C<Message> (L<Google::Protobuf::Timestamp::Timestamp>)

Output only. Last resource update timestamp.

=item * C<< $msg->etag() >> / C<< $msg->etag($value) >>

Type: C<String>

Output only. This checksum is computed by the server based on the value of
other fields, and may be sent on update and delete requests to ensure the
client has an up-to-date value before proceeding.

=item * C<< $msg->labels() >> / C<< $msg->labels($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::LabelsEntry>)

Optional. Labels as key value pairs.

=item * C<< $msg->type() >> / C<< $msg->type($value) >>

Type: C<Enum> (L<Google::Cloud::Networksecurity::V1::SecurityProfile::ProfileType>)

Immutable. The single ProfileType that the SecurityProfile resource
configures.

=back

=head3 Enum: Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType

Enum values are exposed as constants in C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType> (e.g. C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType::PROFILE_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType::PROFILE_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType::THREAT_PREVENTION> => C<1>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType::CUSTOM_MIRRORING> => C<2>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType::CUSTOM_INTERCEPT> => C<3>

=item * C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile::ProfileType::URL_FILTERING> => C<5>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
