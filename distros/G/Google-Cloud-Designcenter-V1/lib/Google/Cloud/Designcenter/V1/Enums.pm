package Google::Cloud::Designcenter::V1::Enums;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
Cihnb29nbGUvY2xvdWQvZGVzaWduY2VudGVyL3YxL2VudW1zLnByb3RvEhxnb29nbGUuY2xv
dWQuZGVzaWduY2VudGVyLnYxKo0CChRBcHBsaWNhdGlvbk9wZXJhdGlvbhIlCiFBUFBMSUNB
VElPTl9PUEVSQVRJT05fVU5TUEVDSUZJRUQQABIgChxBUFBMSUNBVElPTl9PUEVSQVRJT05f
Q1JFQVRFEAESIAocQVBQTElDQVRJT05fT1BFUkFUSU9OX1VQREFURRACEiEKHUFQUExJQ0FU
SU9OX09QRVJBVElPTl9QUkVWSUVXEAMSIAocQVBQTElDQVRJT05fT1BFUkFUSU9OX0RFUExP
WRAEEh0KGUFQUExJQ0FUSU9OX09QRVJBVElPTl9HRVQQBRImCiJBUFBMSUNBVElPTl9PUEVS
QVRJT05fR0VORVJBVEVfSUFDEAYqlwMKHEFwcGxpY2F0aW9uVGVtcGxhdGVPcGVyYXRpb24S
LgoqQVBQTElDQVRJT05fVEVNUExBVEVfT1BFUkFUSU9OX1VOU1BFQ0lGSUVEEAASKQolQVBQ
TElDQVRJT05fVEVNUExBVEVfT1BFUkFUSU9OX0NSRUFURRABEikKJUFQUExJQ0FUSU9OX1RF
TVBMQVRFX09QRVJBVElPTl9VUERBVEUQAhIpCiVBUFBMSUNBVElPTl9URU1QTEFURV9PUEVS
QVRJT05fQ09NTUlUEAMSLworQVBQTElDQVRJT05fVEVNUExBVEVfT1BFUkFUSU9OX0dFTkVS
QVRFX0lBQxAEEiYKIkFQUExJQ0FUSU9OX1RFTVBMQVRFX09QRVJBVElPTl9HRVQQBRItCilB
UFBMSUNBVElPTl9URU1QTEFURV9PUEVSQVRJT05fSU1QT1JUX0lBQxAGEj4KOkFQUExJQ0FU
SU9OX1RFTVBMQVRFX09QRVJBVElPTl9VUERBVEVfQ09NUE9ORU5UX1BBUkFNRVRFUlMQByqj
AQoQVGVtcGxhdGVDYXRlZ29yeRIhCh1URU1QTEFURV9DQVRFR09SWV9VTlNQRUNJRklFRBAA
EhYKEkNPTVBPTkVOVF9URU1QTEFURRABEhgKFEFQUExJQ0FUSU9OX1RFTVBMQVRFEAISIwob
Q09NUE9TSVRFX1NPTFVUSU9OX1RFTVBMQVRFEAMaAggBEhUKEUlOU1RBTkNFX1RFTVBMQVRF
EAQqZwoaQXBwbGljYXRpb25Db21wb3NpdGlvblR5cGUSLAooQVBQTElDQVRJT05fQ09NUE9T
SVRJT05fVFlQRV9VTlNQRUNJRklFRBAAEgwKCFNUQU5EQVJEEAESDQoJQ09NUE9TSVRFEAIq
jAIKDFRlbXBsYXRlVHlwZRIdChlURU1QTEFURV9UWVBFX1VOU1BFQ0lGSUVEEAASCwoHU0VS
VklDRRABEgwKCFdPUktMT0FEEAISCQoFQVNTRVQQAxITCgtBUFBMSUNBVElPThAEGgIIARIU
CgxKU1NfU09MVVRJT04QBRoCCAESGwoTU0VSVklDRV9EQVRBX1NPVVJDRRAGGgIIARIYChBI
RUxNX0FQUExJQ0FUSU9OEAcaAggBEiEKHVNUQU5EQVJEX0FQUExJQ0FUSU9OX1RFTVBMQVRF
EAgSIgoeQ09NUE9TSVRFX0FQUExJQ0FUSU9OX1RFTVBMQVRFEAkSDgoKSEVMTV9DSEFSVBAK
KqUBChxEaXNwbGF5VmFyaWFibGVBbHRlcm5hdGVUeXBlEi8KK0RJU1BMQVlfVkFSSUFCTEVf
QUxURVJOQVRFX1RZUEVfVU5TUEVDSUZJRUQQABIsCihESVNQTEFZX1ZBUklBQkxFX0FMVEVS
TkFURV9UWVBFX1NFQ1VSSVRZEAESJgoiRElTUExBWV9WQVJJQUJMRV9BTFRFUk5BVEVfVFlQ
RV9EQxACKm4KGURpc3BsYXlWYXJpYWJsZVZpc2liaWxpdHkSKwonRElTUExBWV9WQVJJQUJM
RV9WSVNJQklMSVRZX1VOU1BFQ0lGSUVEEAASJAogRElTUExBWV9WQVJJQUJMRV9WSVNJQklM
SVRZX1JPT1QQASpACglJQUNGb3JtYXQSGgoWSUFDX0ZPUk1BVF9VTlNQRUNJRklFRBAAEg0K
CVRFUlJBRk9STRABEggKBEhFTE0QAipUCg9BcHBsaWNhdGlvblR5cGUSIAocQVBQTElDQVRJ
T05fVFlQRV9VTlNQRUNJRklFRBAAEhEKDVRFUlJBRk9STV9BUFAQARIMCghIRUxNX0FQUBAC
KlUKCUlBQ1NvdXJjZRIaChZJQUNfU09VUkNFX1VOU1BFQ0lGSUVEEAASEgoOSUFDX1NPVVJD
RV9TQVQQARIYChRJQUNfU09VUkNFX1RFUlJBRk9STRACKpMBChhDb25uZWN0aW9uRGVwZW5k
ZW5jeVR5cGUSKgomQ09OTkVDVElPTl9ERVBFTkRFTkNZX1RZUEVfVU5TUEVDSUZJRUQQABIj
Ch9DT05ORUNUSU9OX0RFUEVOREVOQ1lfVFlQRV9EQVRBEAESJgoiQ09OTkVDVElPTl9ERVBF
TkRFTkNZX1RZUEVfTE9HSUNBTBACQtYBCiBjb20uZ29vZ2xlLmNsb3VkLmRlc2lnbmNlbnRl
ci52MUIKRW51bXNQcm90b1ABWkRjbG91ZC5nb29nbGUuY29tL2dvL2Rlc2lnbmNlbnRlci9h
cGl2MS9kZXNpZ25jZW50ZXJwYjtkZXNpZ25jZW50ZXJwYqoCHEdvb2dsZS5DbG91ZC5EZXNp
Z25DZW50ZXIuVjHKAhxHb29nbGVcQ2xvdWRcRGVzaWduQ2VudGVyXFYx6gIfR29vZ2xlOjpD
bG91ZDo6RGVzaWduQ2VudGVyOjpWMUqhMgoHEgUOAN0BAQq8BAoBDBIDDgASMrEEIENvcHly
aWdodCAyMDI2IEdvb2dsZSBMTEMKCiBMaWNlbnNlZCB1bmRlciB0aGUgQXBhY2hlIExpY2Vu
c2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vuc2UiKTsKIHlvdSBtYXkgbm90IHVzZSB0aGlz
IGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ugd2l0aCB0aGUgTGljZW5zZS4KIFlvdSBtYXkg
b2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5zZSBhdAoKICAgICBodHRwOi8vd3d3LmFwYWNo
ZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAKCiBVbmxlc3MgcmVxdWlyZWQgYnkgYXBwbGlj
YWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdyaXRpbmcsIHNvZnR3YXJlCiBkaXN0cmlidXRl
ZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0cmlidXRlZCBvbiBhbiAiQVMgSVMiIEJBU0lT
LAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENPTkRJVElPTlMgT0YgQU5ZIEtJTkQsIGVpdGhl
ciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUgdGhlIExpY2Vuc2UgZm9yIHRoZSBzcGVjaWZp
YyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlzc2lvbnMgYW5kCiBsaW1pdGF0aW9ucyB1bmRl
ciB0aGUgTGljZW5zZS4KCggKAQISAxAAJQoICgEIEgMSADkKCQoCCCUSAxIAOQoICgEIEgMT
AFsKCQoCCAsSAxMAWwoICgEIEgMUACIKCQoCCAoSAxQAIgoICgEIEgMVACsKCQoCCAgSAxUA
KwoICgEIEgMWADkKCQoCCAESAxYAOQoICgEIEgMXADkKCQoCCCkSAxcAOQoICgEIEgMYADgK
CQoCCC0SAxgAOApMCgIFABIEGwAwARpAIFJlcHJlc2VudHMgdGhlIHR5cGUgb2Ygb3BlcmF0
aW9uIHRvIHBlcmZvcm0gb24gYW4gYXBwbGljYXRpb24uCgoKCgMFAAESAxsFGQo3CgQFAAIA
EgMdAigaKiBUaGUgZGVmYXVsdCB2YWx1ZS4gVGhpcyB2YWx1ZSBpcyB1bnVzZWQuCgoMCgUF
AAIAARIDHQIjCgwKBQUAAgACEgMdJicKKQoEBQACARIDIAIjGhwgQ3JlYXRlcyBhIG5ldyBh
cHBsaWNhdGlvbi4KCgwKBQUAAgEBEgMgAh4KDAoFBQACAQISAyAhIgovCgQFAAICEgMjAiMa
IiBVcGRhdGVzIGFuIGV4aXN0aW5nIGFwcGxpY2F0aW9uLgoKDAoFBQACAgESAyMCHgoMCgUF
AAICAhIDIyEiCjcKBAUAAgMSAyYCJBoqIFByZXZpZXdzIGEgZGVwbG95bWVudCBvZiBhbiBh
cHBsaWNhdGlvbi4KCgwKBQUAAgMBEgMmAh8KDAoFBQACAwISAyYiIwomCgQFAAIEEgMpAiMa
GSBEZXBsb3lzIGFuIGFwcGxpY2F0aW9uLgoKDAoFBQACBAESAykCHgoMCgUFAAIEAhIDKSEi
CiMKBAUAAgUSAywCIBoWIEdldHMgYW4gYXBwbGljYXRpb24uCgoMCgUFAAIFARIDLAIbCgwK
BQUAAgUCEgMsHh8KMAoEBQACBhIDLwIpGiMgR2VuZXJhdGVzIElhQyBmb3IgYW4gYXBwbGlj
YXRpb24uCgoMCgUFAAIGARIDLwIkCgwKBQUAAgYCEgMvJygKVQoCBQESBDMASwEaSSBSZXBy
ZXNlbnRzIHRoZSB0eXBlIG9mIG9wZXJhdGlvbiB0byBwZXJmb3JtIG9uIGFuIGFwcGxpY2F0
aW9uIHRlbXBsYXRlLgoKCgoDBQEBEgMzBSEKNwoEBQECABIDNQIxGiogVGhlIGRlZmF1bHQg
dmFsdWUuIFRoaXMgdmFsdWUgaXMgdW51c2VkLgoKDAoFBQECAAESAzUCLAoMCgUFAQIAAhID
NS8wCjIKBAUBAgESAzgCLBolIENyZWF0ZXMgYSBuZXcgYXBwbGljYXRpb24gdGVtcGxhdGUu
CgoMCgUFAQIBARIDOAInCgwKBQUBAgECEgM4KisKOAoEBQECAhIDOwIsGisgVXBkYXRlcyBh
biBleGlzdGluZyBhcHBsaWNhdGlvbiB0ZW1wbGF0ZS4KCgwKBQUBAgIBEgM7AicKDAoFBQEC
AgISAzsqKwpICgQFAQIDEgM+AiwaOyBDb21taXRzIGFuIGFwcGxpY2F0aW9uIHRlbXBsYXRl
IHRvIGNyZWF0ZSBhIG5ldyByZXZpc2lvbi4KCgwKBQUBAgMBEgM+AicKDAoFBQECAwISAz4q
Kwo5CgQFAQIEEgNBAjIaLCBHZW5lcmF0ZXMgSWFDIGZvciBhbiBhcHBsaWNhdGlvbiB0ZW1w
bGF0ZS4KCgwKBQUBAgQBEgNBAi0KDAoFBQECBAISA0EwMQosCgQFAQIFEgNEAikaHyBHZXRz
IGFuIGFwcGxpY2F0aW9uIHRlbXBsYXRlLgoKDAoFBQECBQESA0QCJAoMCgUFAQIFAhIDRCco
CjgKBAUBAgYSA0cCMBorIEltcG9ydHMgYW4gYXBwbGljYXRpb24gdGVtcGxhdGUgZnJvbSBJ
YUMuCgoMCgUFAQIGARIDRwIrCgwKBQUBAgYCEgNHLi8KNQoEBQECBxIDSgJBGiggVXBkYXRl
cyBjb21wb25lbnQgcGFyYW1ldGVycyBmcm9tIElhQy4KCgwKBQUBAgcBEgNKAjwKDAoFBQEC
BwISA0o/QApACgIFAhIETgBdARo0IFN1cHBvcnRlZCBjYXRlZ29yaWVzIGluIEFwcGxpY2F0
aW9uIERlc2lnbiBDZW50ZXIuCgoKCgMFAgESA04FFQokCgQFAgIAEgNQAiQaFyBVbnNwZWNp
ZmllZCBjYXRlZ29yeS4KCgwKBQUCAgABEgNQAh8KDAoFBQICAAISA1AiIwoiCgQFAgIBEgNT
AhkaFSBDb21wb25lbnQgdGVtcGxhdGUuCgoMCgUFAgIBARIDUwIUCgwKBQUCAgECEgNTFxgK
JAoEBQICAhIDVgIbGhcgQXBwbGljYXRpb24gdGVtcGxhdGUuCgoMCgUFAgICARIDVgIWCgwK
BQUCAgICEgNWGRoKWAoEBQICAxIDWQI2GksgSW1wb3J0ZWQgYXMgYSBzaW5nbGUsIGNvbXBs
ZXggdW5pdCB3aXRob3V0IGRpc2Fzc2VtYmxpbmcgaW50byBjb21wb25lbnRzLgoKDAoFBQIC
AwESA1kCHQoMCgUFAgIDAhIDWSAhCgwKBQUCAgMDEgNZIjUKDQoGBQICAwMBEgNZIzQKIQoE
BQICBBIDXAIYGhQgSW5zdGFuY2UgdGVtcGxhdGUuCgoMCgUFAgIEARIDXAITCgwKBQUCAgQC
EgNcFhcKZQoCBQMSBGEAbgEaWSBUaGUgY29tcG9zaXRpb24gdHlwZSBvZiB0aGUgYXBwbGlj
YXRpb25UZW1wbGF0ZSBvciBhcHBsaWNhdGlvbjogU1RBTkRBUkQgT1IKIENPTVBPU0lURS4K
CgoKAwUDARIDYQUfCjkKBAUDAgASA2MCLxosIEFwcGxpY2F0aW9uQ29tcG9zaXRpb25UeXBl
IGlzIFVOU1BFQ0lGSUVELgoKDAoFBQMCAAESA2MCKgoMCgUFAwIAAhIDYy0uCs4BCgQFAwIB
EgNoAg8awAEgQXBwbGljYXRpb25Db21wb3NpdGlvblR5cGUgaXMgU1RBTkRBUkQuIFRoZSBh
cHBsaWNhdGlvblRlbXBsYXRlIG9yCiBhcHBsaWNhdGlvbiBpcyBjb21wb3NlZCBvZiBjb21w
b25lbnRzIG9ubHkgb2YgdHlwZSBzZXJ2aWNlL3dvcmtsb2FkL2Fzc2V0CiBhbmQgaGFzIGEg
c2luZ2xlIHJvb3QgbW9kdWxlIGluIHRlcnJhZm9ybSBjb2RlLgoKDAoFBQMCAQESA2gCCgoM
CgUFAwIBAhIDaA0OCrMBCgQFAwICEgNtAhAapQEgQXBwbGljYXRpb25Db21wb3NpdGlvblR5
cGUgaXMgQ09NUE9TSVRFLiBUaGUgdGVtcGxhdGUgaXMgY29tcG9zZWQgb2YKIFNUQU5EQVJE
IGFwcGxpY2F0aW9uVGVtcGxhdGUocykgYW5kIG1pZ2h0IGJlIGhhdmluZyBtdWx0aXBsZSBy
b290IG1vZHVsZXMKIGluIHRlcnJhZm9ybSBjb2RlLgoKDAoFBQMCAgESA20CCwoMCgUFAwIC
AhIDbQ4PCicKAgUEEgVxAJQBARoaIEFzc2VtYmx5IHRlbXBsYXRlIHR5cGVzLgoKCgoDBQQB
EgNxBREKFwoEBQQCABIDcwIgGgogRGVmYXVsdC4KCgwKBQUEAgABEgNzAhsKDAoFBQQCAAIS
A3MeHwo4CgQFBAIBEgN2Ag4aKyBBIHNlcnZpY2UgdGVtcGxhdGUgaXMgYW4gQXBwIEh1YiBz
ZXJ2aWNlLgoKDAoFBQQCAQESA3YCCQoMCgUFBAIBAhIDdgwNCjoKBAUEAgISA3kCDxotIEEg
d29ya2xvYWQgdGVtcGxhdGUgaXMgYW4gQXBwIEh1YiB3b3JrbG9hZC4KCgwKBQUEAgIBEgN5
AgoKDAoFBQQCAgISA3kNDgpoCgQFBAIDEgN9AgwaWyBBbiBhc3NldCB0ZW1wbGF0ZSBjYW4g
YmUgdXNlZCB0byBwcm92aXNpb24gcmVzb3VyY2VzIHRoYXQgYXJlIG5vdCBzZXJ2aWNlcwog
b3Igd29ya2xvYWRzLgoKDAoFBQQCAwESA30CBwoMCgUFBAIDAhIDfQoLCl4KBAUEAgQSBIEB
AiYaUCBBbiBhcHBsaWNhdGlvbiB0ZW1wbGF0ZSBpcyBhIGNvbXBvc2l0aW9uIG9mIHdvcmts
b2FkL3NlcnZpY2UvYXNzZXQKIHRlbXBsYXRlcy4KCg0KBQUEAgQBEgSBAQINCg0KBQUEAgQC
EgSBARARCg0KBQUEAgQDEgSBARIlCg4KBgUEAgQDARIEgQETJAouCgQFBAIFEgSEAQInGiAg
QSBKdW1wc3RhcnQgU29sdXRpb24gdGVtcGxhdGUuCgoNCgUFBAIFARIEhAECDgoNCgUFBAIF
AhIEhAEREgoNCgUFBAIFAxIEhAETJgoOCgYFBAIFAwESBIQBFCUKLwoEBQQCBhIEhwECLhoh
IEEgc2VydmljZSBkYXRhIHNvdXJjZSB0ZW1wbGF0ZS4KCg0KBQUEAgYBEgSHAQIVCg0KBQUE
AgYCEgSHARgZCg0KBQUEAgYDEgSHARotCg4KBgUEAgYDARIEhwEbLAosCgQFBAIHEgSKAQIr
Gh4gQSBoZWxtIGNoYXJ0IGJhc2VkIHRlbXBsYXRlLgoKDQoFBQQCBwESBIoBAhIKDQoFBQQC
BwISBIoBFRYKDQoFBQQCBwMSBIoBFyoKDgoGBQQCBwMBEgSKARgpCjAKBAUEAggSBI0BAiQa
IiBBIHN0YW5kYXJkIGFwcGxpY2F0aW9uIHRlbXBsYXRlLgoKDQoFBQQCCAESBI0BAh8KDQoF
BQQCCAISBI0BIiMKMQoEBQQCCRIEkAECJRojIEEgY29tcG9zaXRlIGFwcGxpY2F0aW9uIHRl
bXBsYXRlLgoKDQoFBQQCCQESBJABAiAKDQoFBQQCCQISBJABIyQKLAoEBQQCChIEkwECEhoe
IEEgaGVsbSBjaGFydCBiYXNlZCB0ZW1wbGF0ZS4KCg0KBQUEAgoBEgSTAQIMCg0KBQUEAgoC
EgSTAQ8RCt8BCgIFBRIGmgEAowEBGtABIEFsdGVybmF0ZSBkZWZhdWx0IHZhbHVlIHR5cGUu
CiBBbGxvd3MgeW91IHRvIGRlZmluZSBhbiBhbHRlcm5hdGl2ZSB2YWx1ZSBmb3IgcHJlZGVm
aW5lZCB1c2UgY2FzZXMsIHN1Y2ggYXMKIHNlY3VyaXR5LiBJZiBzcGVjaWZpZWQsIHRoaXMg
dmFsdWUgY2FuIGJlIHVzZWQgaW5zdGVhZCBvZiB0aGUgZGVmYXVsdCB2YWx1ZQogaW4gQmx1
ZXByaW50VmFyaWFibGUuCgoLCgMFBQESBJoBBSEKFwoEBQUCABIEnAECMhoJIERlZmF1bHQK
Cg0KBQUFAgABEgScAQItCg0KBQUFAgACEgScATAxCiYKBAUFAgESBJ8BAi8aGCBBIG1vcmUg
c2VjdXJlIGRlZmF1bHQuCgoNCgUFBQIBARIEnwECKgoNCgUFBQIBAhIEnwEtLgpMCgQFBQIC
EgSiAQIpGj4gQSBkZWZhdWx0IHNwZWNpZmljYWxseSBuZWVkZWQgZm9yIEFwcGxpY2F0aW9u
IERlc2lnbiBjZW50ZXIuCgoNCgUFBQICARIEogECJAoNCgUFBQICAhIEogEnKAo9CgIFBhIG
pgEArAEBGi8gVmlzaWJpbGl0eSBkZWZpbmVzIGhvdyB0aGUgb3V0cHV0IGlzIGV4cG9zZWQu
CgoLCgMFBgESBKYBBR4KFwoEBQYCABIEqAECLhoJIERlZmF1bHQKCg0KBQUGAgABEgSoAQIp
Cg0KBQUGAgACEgSoASwtCjQKBAUGAgESBKsBAicaJiBFeHBvc2Ugb3V0cHV0IGFzIHJvb3Qg
bW9kdWxlIG91dHB1dC4KCg0KBQUGAgEBEgSrAQIiCg0KBQUGAgECEgSrASUmCisKAgUHEgav
AQC4AQEaHSBUaGUgSWFDIGZvcm1hdCB0byBnZW5lcmF0ZS4KCgsKAwUHARIErwEFDgoqCgQF
BwIAEgSxAQIdGhwgSWFDIGZvcm1hdCBpcyB1bnNwZWNpZmllZC4KCg0KBQUHAgABEgSxAQIY
Cg0KBQUHAgACEgSxARscCigKBAUHAgESBLQBAhAaGiBJYUMgZm9ybWF0IGlzIFRlcnJhZm9y
bS4KCg0KBQUHAgEBEgS0AQILCg0KBQUHAgECEgS0AQ4PCiMKBAUHAgISBLcBAgsaFSBJYUMg
Zm9ybWF0IGlzIEhFTE0uCgoNCgUFBwICARIEtwECBgoNCgUFBwICAhIEtwEJCgosCgIFCBIG
uwEAxAEBGh4gVGhlIHR5cGUgb2YgdGhlIGFwcGxpY2F0aW9uLgoKCwoDBQgBEgS7AQUUCjAK
BAUIAgASBL0BAiMaIiBBcHBsaWNhdGlvbiB0eXBlIGlzIHVuc3BlY2lmaWVkLgoKDQoFBQgC
AAESBL0BAh4KDQoFBQgCAAISBL0BISIKOgoEBQgCARIEwAECFBosIEFwcGxpY2F0aW9uIHR5
cGUgaXMgdGVycmFmb3JtIGFwcGxpY2F0aW9uLgoKDQoFBQgCAQESBMABAg8KDQoFBQgCAQIS
BMABEhMKNQoEBQgCAhIEwwECDxonIEFwcGxpY2F0aW9uIHR5cGUgaXMgaGVsbSBhcHBsaWNh
dGlvbi4KCg0KBQUIAgIBEgTDAQIKCg0KBQUIAgICEgTDAQ0OCj0KAgUJEgbHAQDQAQEaLyBF
bnVtIHRvIHNwZWNpZnkgdGhlIHNvdXJjZSBmb3JtYXQgb2YgdGhlIElhQy4KCgsKAwUJARIE
xwEFDgosCgQFCQIAEgTJAQIdGh4gVGhlIHNvdXJjZSBpcyBub3Qgc3BlY2lmaWVkLgoKDQoF
BQkCAAESBMkBAhgKDQoFBQkCAAISBMkBGxwKVQoEBQkCARIEzAECFRpHIFRoZSBJYUMgc291
cmNlIGlzIFNBVC4gVGhpcyBpcyB1c2VkIHRvIGdlbmVyYXRlIGVxdWl2YWxlbnQgVGVycmFm
b3JtLgoKDQoFBQkCAQESBMwBAhAKDQoFBQkCAQISBMwBExQKLAoEBQkCAhIEzwECGxoeIFRo
ZSBJYUMgc291cmNlIGlzIFRlcnJhZm9ybS4KCg0KBQUJAgIBEgTPAQIWCg0KBQUJAgICEgTP
ARkaCkAKAgUKEgbTAQDdAQEaMiBJbmRpY2F0ZXMgdGhlIGRlcGVuZGVuY3kgdHlwZSBvZiB0
aGUgY29ubmVjdGlvbi4KCgsKAwUKARIE0wEFHQozCgQFCgIAEgTVAQItGiUgVGhlIGRlcGVu
ZGVuY3kgdHlwZSBpcyB1bnNwZWNpZmllZC4KCg0KBQUKAgABEgTVAQIoCg0KBQUKAgACEgTV
ASssClQKBAUKAgESBNgBAiYaRiBEYXRhIGRlcGVuZGVuY3k6IG91dHB1dCBwYXJhbWV0ZXIg
b2Ygb25lIG1vZHVsZSBpcyBpbnB1dCB0byBhbm90aGVyLgoKDQoFBQoCAQESBNgBAiEKDQoF
BQoCAQISBNgBJCUKYQoEBQoCAhIE3AECKRpTIExvZ2ljYWwgZGVwZW5kZW5jeTogZXhwbGlj
aXRseSBkZWNsYXJlZCBleGVjdXRpb24gb3JkZXIgZGVwZW5kZW5jeQogKGRlcGVuZHNfb24p
LgoKDQoFBQoCAgESBNwBAiQKDQoFBQoCAgISBNwBJyhiBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::ApplicationOperation ===
{
    package Google::Cloud::Designcenter::V1::Enums::ApplicationOperation;
    use constant {
        APPLICATION_OPERATION_UNSPECIFIED => 0,
        APPLICATION_OPERATION_CREATE => 1,
        APPLICATION_OPERATION_UPDATE => 2,
        APPLICATION_OPERATION_PREVIEW => 3,
        APPLICATION_OPERATION_DEPLOY => 4,
        APPLICATION_OPERATION_GET => 5,
        APPLICATION_OPERATION_GENERATE_IAC => 6,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation ===
{
    package Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation;
    use constant {
        APPLICATION_TEMPLATE_OPERATION_UNSPECIFIED => 0,
        APPLICATION_TEMPLATE_OPERATION_CREATE => 1,
        APPLICATION_TEMPLATE_OPERATION_UPDATE => 2,
        APPLICATION_TEMPLATE_OPERATION_COMMIT => 3,
        APPLICATION_TEMPLATE_OPERATION_GENERATE_IAC => 4,
        APPLICATION_TEMPLATE_OPERATION_GET => 5,
        APPLICATION_TEMPLATE_OPERATION_IMPORT_IAC => 6,
        APPLICATION_TEMPLATE_OPERATION_UPDATE_COMPONENT_PARAMETERS => 7,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::TemplateCategory ===
{
    package Google::Cloud::Designcenter::V1::Enums::TemplateCategory;
    use constant {
        TEMPLATE_CATEGORY_UNSPECIFIED => 0,
        COMPONENT_TEMPLATE => 1,
        APPLICATION_TEMPLATE => 2,
        COMPOSITE_SOLUTION_TEMPLATE => 3,
        INSTANCE_TEMPLATE => 4,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::ApplicationCompositionType ===
{
    package Google::Cloud::Designcenter::V1::Enums::ApplicationCompositionType;
    use constant {
        APPLICATION_COMPOSITION_TYPE_UNSPECIFIED => 0,
        STANDARD => 1,
        COMPOSITE => 2,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::TemplateType ===
{
    package Google::Cloud::Designcenter::V1::Enums::TemplateType;
    use constant {
        TEMPLATE_TYPE_UNSPECIFIED => 0,
        SERVICE => 1,
        WORKLOAD => 2,
        ASSET => 3,
        APPLICATION => 4,
        JSS_SOLUTION => 5,
        SERVICE_DATA_SOURCE => 6,
        HELM_APPLICATION => 7,
        STANDARD_APPLICATION_TEMPLATE => 8,
        COMPOSITE_APPLICATION_TEMPLATE => 9,
        HELM_CHART => 10,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::DisplayVariableAlternateType ===
{
    package Google::Cloud::Designcenter::V1::Enums::DisplayVariableAlternateType;
    use constant {
        DISPLAY_VARIABLE_ALTERNATE_TYPE_UNSPECIFIED => 0,
        DISPLAY_VARIABLE_ALTERNATE_TYPE_SECURITY => 1,
        DISPLAY_VARIABLE_ALTERNATE_TYPE_DC => 2,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::DisplayVariableVisibility ===
{
    package Google::Cloud::Designcenter::V1::Enums::DisplayVariableVisibility;
    use constant {
        DISPLAY_VARIABLE_VISIBILITY_UNSPECIFIED => 0,
        DISPLAY_VARIABLE_VISIBILITY_ROOT => 1,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::IACFormat ===
{
    package Google::Cloud::Designcenter::V1::Enums::IACFormat;
    use constant {
        IAC_FORMAT_UNSPECIFIED => 0,
        TERRAFORM => 1,
        HELM => 2,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::ApplicationType ===
{
    package Google::Cloud::Designcenter::V1::Enums::ApplicationType;
    use constant {
        APPLICATION_TYPE_UNSPECIFIED => 0,
        TERRAFORM_APP => 1,
        HELM_APP => 2,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::IACSource ===
{
    package Google::Cloud::Designcenter::V1::Enums::IACSource;
    use constant {
        IAC_SOURCE_UNSPECIFIED => 0,
        IAC_SOURCE_SAT => 1,
        IAC_SOURCE_TERRAFORM => 2,
    };
}

# === Enum: Google::Cloud::Designcenter::V1::Enums::ConnectionDependencyType ===
{
    package Google::Cloud::Designcenter::V1::Enums::ConnectionDependencyType;
    use constant {
        CONNECTION_DEPENDENCY_TYPE_UNSPECIFIED => 0,
        CONNECTION_DEPENDENCY_TYPE_DATA => 1,
        CONNECTION_DEPENDENCY_TYPE_LOGICAL => 2,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Designcenter::V1::Enums - Compiled Protocol Buffers messages for google/cloud/designcenter/v1/enums.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/designcenter/v1/enums.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Designcenter::V1::Enums::ApplicationOperation

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation> (e.g. C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation::APPLICATION_OPERATION_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation::APPLICATION_OPERATION_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation::APPLICATION_OPERATION_CREATE> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation::APPLICATION_OPERATION_UPDATE> => C<2>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation::APPLICATION_OPERATION_PREVIEW> => C<3>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation::APPLICATION_OPERATION_DEPLOY> => C<4>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation::APPLICATION_OPERATION_GET> => C<5>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationOperation::APPLICATION_OPERATION_GENERATE_IAC> => C<6>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation> (e.g. C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_CREATE> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_UPDATE> => C<2>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_COMMIT> => C<3>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_GENERATE_IAC> => C<4>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_GET> => C<5>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_IMPORT_IAC> => C<6>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationTemplateOperation::APPLICATION_TEMPLATE_OPERATION_UPDATE_COMPONENT_PARAMETERS> => C<7>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::TemplateCategory

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::TemplateCategory> (e.g. C<Google::Cloud::Designcenter::V1::Enums::TemplateCategory::TEMPLATE_CATEGORY_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateCategory::TEMPLATE_CATEGORY_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateCategory::COMPONENT_TEMPLATE> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateCategory::APPLICATION_TEMPLATE> => C<2>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateCategory::COMPOSITE_SOLUTION_TEMPLATE> => C<3>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateCategory::INSTANCE_TEMPLATE> => C<4>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::ApplicationCompositionType

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::ApplicationCompositionType> (e.g. C<Google::Cloud::Designcenter::V1::Enums::ApplicationCompositionType::APPLICATION_COMPOSITION_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationCompositionType::APPLICATION_COMPOSITION_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationCompositionType::STANDARD> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationCompositionType::COMPOSITE> => C<2>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::TemplateType

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::TemplateType> (e.g. C<Google::Cloud::Designcenter::V1::Enums::TemplateType::TEMPLATE_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::TEMPLATE_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::SERVICE> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::WORKLOAD> => C<2>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::ASSET> => C<3>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::APPLICATION> => C<4>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::JSS_SOLUTION> => C<5>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::SERVICE_DATA_SOURCE> => C<6>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::HELM_APPLICATION> => C<7>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::STANDARD_APPLICATION_TEMPLATE> => C<8>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::COMPOSITE_APPLICATION_TEMPLATE> => C<9>

=item * C<Google::Cloud::Designcenter::V1::Enums::TemplateType::HELM_CHART> => C<10>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::DisplayVariableAlternateType

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableAlternateType> (e.g. C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableAlternateType::DISPLAY_VARIABLE_ALTERNATE_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableAlternateType::DISPLAY_VARIABLE_ALTERNATE_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableAlternateType::DISPLAY_VARIABLE_ALTERNATE_TYPE_SECURITY> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableAlternateType::DISPLAY_VARIABLE_ALTERNATE_TYPE_DC> => C<2>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::DisplayVariableVisibility

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableVisibility> (e.g. C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableVisibility::DISPLAY_VARIABLE_VISIBILITY_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableVisibility::DISPLAY_VARIABLE_VISIBILITY_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::DisplayVariableVisibility::DISPLAY_VARIABLE_VISIBILITY_ROOT> => C<1>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::IACFormat

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::IACFormat> (e.g. C<Google::Cloud::Designcenter::V1::Enums::IACFormat::IAC_FORMAT_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::IACFormat::IAC_FORMAT_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::IACFormat::TERRAFORM> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::IACFormat::HELM> => C<2>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::ApplicationType

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::ApplicationType> (e.g. C<Google::Cloud::Designcenter::V1::Enums::ApplicationType::APPLICATION_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationType::APPLICATION_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationType::TERRAFORM_APP> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::ApplicationType::HELM_APP> => C<2>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::IACSource

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::IACSource> (e.g. C<Google::Cloud::Designcenter::V1::Enums::IACSource::IAC_SOURCE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::IACSource::IAC_SOURCE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::IACSource::IAC_SOURCE_SAT> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::IACSource::IAC_SOURCE_TERRAFORM> => C<2>

=back

=head2 Google::Cloud::Designcenter::V1::Enums::ConnectionDependencyType

Enum values are exposed as constants in C<Google::Cloud::Designcenter::V1::Enums::ConnectionDependencyType> (e.g. C<Google::Cloud::Designcenter::V1::Enums::ConnectionDependencyType::CONNECTION_DEPENDENCY_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Designcenter::V1::Enums::ConnectionDependencyType::CONNECTION_DEPENDENCY_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Designcenter::V1::Enums::ConnectionDependencyType::CONNECTION_DEPENDENCY_TYPE_DATA> => C<1>

=item * C<Google::Cloud::Designcenter::V1::Enums::ConnectionDependencyType::CONNECTION_DEPENDENCY_TYPE_LOGICAL> => C<2>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Designcenter::V1::Enums::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
