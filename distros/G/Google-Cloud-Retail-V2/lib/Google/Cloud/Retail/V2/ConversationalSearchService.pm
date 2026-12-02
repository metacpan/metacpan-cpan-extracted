package Google::Cloud::Retail::V2::ConversationalSearchService;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    eval { require Google::Api::Annotations };
    eval { require Google::Api::Client };
    eval { require Google::Api::FieldBehavior };
    eval { require Google::Api::Resource };
    eval { require Google::Cloud::Retail::V2::Common };
    eval { require Google::Cloud::Retail::V2::Safety };
    eval { require Google::Cloud::Retail::V2::SearchService };
    my $descriptor_b64 = <<'EOF';
Cjpnb29nbGUvY2xvdWQvcmV0YWlsL3YyL2NvbnZlcnNhdGlvbmFsX3NlYXJjaF9zZXJ2aWNl
LnByb3RvEhZnb29nbGUuY2xvdWQucmV0YWlsLnYyGhxnb29nbGUvYXBpL2Fubm90YXRpb25z
LnByb3RvGhdnb29nbGUvYXBpL2NsaWVudC5wcm90bxofZ29vZ2xlL2FwaS9maWVsZF9iZWhh
dmlvci5wcm90bxoZZ29vZ2xlL2FwaS9yZXNvdXJjZS5wcm90bxojZ29vZ2xlL2Nsb3VkL3Jl
dGFpbC92Mi9jb21tb24ucHJvdG8aI2dvb2dsZS9jbG91ZC9yZXRhaWwvdjIvc2FmZXR5LnBy
b3RvGitnb29nbGUvY2xvdWQvcmV0YWlsL3YyL3NlYXJjaF9zZXJ2aWNlLnByb3RvIrkOChtD
b252ZXJzYXRpb25hbFNlYXJjaFJlcXVlc3QSIQoJcGxhY2VtZW50GAEgASgJQgPgQQJSCXBs
YWNlbWVudBI8CgZicmFuY2gYAiABKAlCJOBBAvpBHgoccmV0YWlsLmdvb2dsZWFwaXMuY29t
L0JyYW5jaFIGYnJhbmNoEhkKBXF1ZXJ5GAMgASgJQgPgQQFSBXF1ZXJ5EiwKD3BhZ2VfY2F0
ZWdvcmllcxgEIAMoCUID4EEBUg5wYWdlQ2F0ZWdvcmllcxIsCg9jb252ZXJzYXRpb25faWQY
BSABKAlCA+BBAVIOY29udmVyc2F0aW9uSWQSagoNc2VhcmNoX3BhcmFtcxgGIAEoCzJALmdv
b2dsZS5jbG91ZC5yZXRhaWwudjIuQ29udmVyc2F0aW9uYWxTZWFyY2hSZXF1ZXN0LlNlYXJj
aFBhcmFtc0ID4EEBUgxzZWFyY2hQYXJhbXMSIgoKdmlzaXRvcl9pZBgJIAEoCUID4EECUgl2
aXNpdG9ySWQSQgoJdXNlcl9pbmZvGAcgASgLMiAuZ29vZ2xlLmNsb3VkLnJldGFpbC52Mi5V
c2VySW5mb0ID4EEBUgh1c2VySW5mbxKYAQodY29udmVyc2F0aW9uYWxfZmlsdGVyaW5nX3Nw
ZWMYCCABKAsyTy5nb29nbGUuY2xvdWQucmV0YWlsLnYyLkNvbnZlcnNhdGlvbmFsU2VhcmNo
UmVxdWVzdC5Db252ZXJzYXRpb25hbEZpbHRlcmluZ1NwZWNCA+BBAVIbY29udmVyc2F0aW9u
YWxGaWx0ZXJpbmdTcGVjEmkKC3VzZXJfbGFiZWxzGAwgAygLMkMuZ29vZ2xlLmNsb3VkLnJl
dGFpbC52Mi5Db252ZXJzYXRpb25hbFNlYXJjaFJlcXVlc3QuVXNlckxhYmVsc0VudHJ5QgPg
QQFSCnVzZXJMYWJlbHMSUwoPc2FmZXR5X3NldHRpbmdzGA4gAygLMiUuZ29vZ2xlLmNsb3Vk
LnJldGFpbC52Mi5TYWZldHlTZXR0aW5nQgPgQQFSDnNhZmV0eVNldHRpbmdzGs4BCgxTZWFy
Y2hQYXJhbXMSGwoGZmlsdGVyGAEgASgJQgPgQQFSBmZpbHRlchIuChBjYW5vbmljYWxfZmls
dGVyGAIgASgJQgPgQQFSD2Nhbm9uaWNhbEZpbHRlchIcCgdzb3J0X2J5GAMgASgJQgPgQQFS
BnNvcnRCeRJTCgpib29zdF9zcGVjGAQgASgLMi8uZ29vZ2xlLmNsb3VkLnJldGFpbC52Mi5T
ZWFyY2hSZXF1ZXN0LkJvb3N0U3BlY0ID4EEBUglib29zdFNwZWMatAIKClVzZXJBbnN3ZXIS
IQoLdGV4dF9hbnN3ZXIYASABKAlIAFIKdGV4dEFuc3dlchJ9Cg9zZWxlY3RlZF9hbnN3ZXIY
AiABKAsyTS5nb29nbGUuY2xvdWQucmV0YWlsLnYyLkNvbnZlcnNhdGlvbmFsU2VhcmNoUmVx
dWVzdC5Vc2VyQW5zd2VyLlNlbGVjdGVkQW5zd2VyQgPgQQFIAFIOc2VsZWN0ZWRBbnN3ZXIa
fAoOU2VsZWN0ZWRBbnN3ZXISagoXcHJvZHVjdF9hdHRyaWJ1dGVfdmFsdWUYASABKAsyLS5n
b29nbGUuY2xvdWQucmV0YWlsLnYyLlByb2R1Y3RBdHRyaWJ1dGVWYWx1ZUID4EEBUhVwcm9k
dWN0QXR0cmlidXRlVmFsdWVCBgoEdHlwZRrLAwobQ29udmVyc2F0aW9uYWxGaWx0ZXJpbmdT
cGVjEk0KH2VuYWJsZV9jb252ZXJzYXRpb25hbF9maWx0ZXJpbmcYASABKAhCBRgB4EEBUh1l
bmFibGVDb252ZXJzYXRpb25hbEZpbHRlcmluZxJkCgt1c2VyX2Fuc3dlchgCIAEoCzI+Lmdv
b2dsZS5jbG91ZC5yZXRhaWwudjIuQ29udmVyc2F0aW9uYWxTZWFyY2hSZXF1ZXN0LlVzZXJB
bnN3ZXJCA+BBAVIKdXNlckFuc3dlchKdAQodY29udmVyc2F0aW9uYWxfZmlsdGVyaW5nX21v
ZGUYBCABKA4yVC5nb29nbGUuY2xvdWQucmV0YWlsLnYyLkNvbnZlcnNhdGlvbmFsU2VhcmNo
UmVxdWVzdC5Db252ZXJzYXRpb25hbEZpbHRlcmluZ1NwZWMuTW9kZUID4EEBUhtjb252ZXJz
YXRpb25hbEZpbHRlcmluZ01vZGUiVwoETW9kZRIUChBNT0RFX1VOU1BFQ0lGSUVEEAASDAoI
RElTQUJMRUQQARILCgdFTkFCTEVEEAISHgoaQ09OVkVSU0FUSU9OQUxfRklMVEVSX09OTFkQ
Axo9Cg9Vc2VyTGFiZWxzRW50cnkSEAoDa2V5GAEgASgJUgNrZXkSFAoFdmFsdWUYAiABKAlS
BXZhbHVlOgI4ASLQCwocQ29udmVyc2F0aW9uYWxTZWFyY2hSZXNwb25zZRIoChB1c2VyX3F1
ZXJ5X3R5cGVzGAogAygJUg51c2VyUXVlcnlUeXBlcxJAChxjb252ZXJzYXRpb25hbF90ZXh0
X3Jlc3BvbnNlGAIgASgJUhpjb252ZXJzYXRpb25hbFRleHRSZXNwb25zZRJyChFmb2xsb3d1
cF9xdWVzdGlvbhgDIAEoCzJFLmdvb2dsZS5jbG91ZC5yZXRhaWwudjIuQ29udmVyc2F0aW9u
YWxTZWFyY2hSZXNwb25zZS5Gb2xsb3d1cFF1ZXN0aW9uUhBmb2xsb3d1cFF1ZXN0aW9uEicK
D2NvbnZlcnNhdGlvbl9pZBgEIAEoCVIOY29udmVyc2F0aW9uSWQSaQoOcmVmaW5lZF9zZWFy
Y2gYBiADKAsyQi5nb29nbGUuY2xvdWQucmV0YWlsLnYyLkNvbnZlcnNhdGlvbmFsU2VhcmNo
UmVzcG9uc2UuUmVmaW5lZFNlYXJjaFINcmVmaW5lZFNlYXJjaBKaAQofY29udmVyc2F0aW9u
YWxfZmlsdGVyaW5nX3Jlc3VsdBgHIAEoCzJSLmdvb2dsZS5jbG91ZC5yZXRhaWwudjIuQ29u
dmVyc2F0aW9uYWxTZWFyY2hSZXNwb25zZS5Db252ZXJzYXRpb25hbEZpbHRlcmluZ1Jlc3Vs
dFIdY29udmVyc2F0aW9uYWxGaWx0ZXJpbmdSZXN1bHQSVQoFc3RhdGUYCSABKA4yOi5nb29n
bGUuY2xvdWQucmV0YWlsLnYyLkNvbnZlcnNhdGlvbmFsU2VhcmNoUmVzcG9uc2UuU3RhdGVC
A+BBA1IFc3RhdGUavgIKEEZvbGxvd3VwUXVlc3Rpb24SKwoRZm9sbG93dXBfcXVlc3Rpb24Y
ASABKAlSEGZvbGxvd3VwUXVlc3Rpb24SggEKEXN1Z2dlc3RlZF9hbnN3ZXJzGAIgAygLMlUu
Z29vZ2xlLmNsb3VkLnJldGFpbC52Mi5Db252ZXJzYXRpb25hbFNlYXJjaFJlc3BvbnNlLkZv
bGxvd3VwUXVlc3Rpb24uU3VnZ2VzdGVkQW5zd2VyUhBzdWdnZXN0ZWRBbnN3ZXJzGngKD1N1
Z2dlc3RlZEFuc3dlchJlChdwcm9kdWN0X2F0dHJpYnV0ZV92YWx1ZRgBIAEoCzItLmdvb2ds
ZS5jbG91ZC5yZXRhaWwudjIuUHJvZHVjdEF0dHJpYnV0ZVZhbHVlUhVwcm9kdWN0QXR0cmli
dXRlVmFsdWUaJQoNUmVmaW5lZFNlYXJjaBIUCgVxdWVyeRgBIAEoCVIFcXVlcnkaoQMKHUNv
bnZlcnNhdGlvbmFsRmlsdGVyaW5nUmVzdWx0EnIKEWZvbGxvd3VwX3F1ZXN0aW9uGAEgASgL
MkUuZ29vZ2xlLmNsb3VkLnJldGFpbC52Mi5Db252ZXJzYXRpb25hbFNlYXJjaFJlc3BvbnNl
LkZvbGxvd3VwUXVlc3Rpb25SEGZvbGxvd3VwUXVlc3Rpb24SkAEKEWFkZGl0aW9uYWxfZmls
dGVyGAIgASgLMmMuZ29vZ2xlLmNsb3VkLnJldGFpbC52Mi5Db252ZXJzYXRpb25hbFNlYXJj
aFJlc3BvbnNlLkNvbnZlcnNhdGlvbmFsRmlsdGVyaW5nUmVzdWx0LkFkZGl0aW9uYWxGaWx0
ZXJSEGFkZGl0aW9uYWxGaWx0ZXIaeQoQQWRkaXRpb25hbEZpbHRlchJlChdwcm9kdWN0X2F0
dHJpYnV0ZV92YWx1ZRgBIAEoCzItLmdvb2dsZS5jbG91ZC5yZXRhaWwudjIuUHJvZHVjdEF0
dHJpYnV0ZVZhbHVlUhVwcm9kdWN0QXR0cmlidXRlVmFsdWUiPAoFU3RhdGUSFQoRU1RBVEVf
VU5TUEVDSUZJRUQQABINCglTVFJFQU1JTkcQARINCglTVUNDRUVERUQQAjKuAwobQ29udmVy
c2F0aW9uYWxTZWFyY2hTZXJ2aWNlEsMCChRDb252ZXJzYXRpb25hbFNlYXJjaBIzLmdvb2ds
ZS5jbG91ZC5yZXRhaWwudjIuQ29udmVyc2F0aW9uYWxTZWFyY2hSZXF1ZXN0GjQuZ29vZ2xl
LmNsb3VkLnJldGFpbC52Mi5Db252ZXJzYXRpb25hbFNlYXJjaFJlc3BvbnNlIr0BgtPkkwK2
ASJTL3YyL3twbGFjZW1lbnQ9cHJvamVjdHMvKi9sb2NhdGlvbnMvKi9jYXRhbG9ncy8qL3Bs
YWNlbWVudHMvKn06Y29udmVyc2F0aW9uYWxTZWFyY2g6ASpaXCJXL3YyL3twbGFjZW1lbnQ9
cHJvamVjdHMvKi9sb2NhdGlvbnMvKi9jYXRhbG9ncy8qL3NlcnZpbmdDb25maWdzLyp9OmNv
bnZlcnNhdGlvbmFsU2VhcmNoOgEqMAEaScpBFXJldGFpbC5nb29nbGVhcGlzLmNvbdJBLmh0
dHBzOi8vd3d3Lmdvb2dsZWFwaXMuY29tL2F1dGgvY2xvdWQtcGxhdGZvcm1CywEKGmNvbS5n
b29nbGUuY2xvdWQucmV0YWlsLnYyQiBDb252ZXJzYXRpb25hbFNlYXJjaFNlcnZpY2VQcm90
b1ABWjJjbG91ZC5nb29nbGUuY29tL2dvL3JldGFpbC9hcGl2Mi9yZXRhaWxwYjtyZXRhaWxw
YqICBlJFVEFJTKoCFkdvb2dsZS5DbG91ZC5SZXRhaWwuVjLKAhZHb29nbGVcQ2xvdWRcUmV0
YWlsXFYy6gIZR29vZ2xlOjpDbG91ZDo6UmV0YWlsOjpWMkqGbwoHEgUOAOYCAQq8BAoBDBID
DgASMrEEIENvcHlyaWdodCAyMDI1IEdvb2dsZSBMTEMKCiBMaWNlbnNlZCB1bmRlciB0aGUg
QXBhY2hlIExpY2Vuc2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vuc2UiKTsKIHlvdSBtYXkg
bm90IHVzZSB0aGlzIGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ugd2l0aCB0aGUgTGljZW5z
ZS4KIFlvdSBtYXkgb2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5zZSBhdAoKICAgICBodHRw
Oi8vd3d3LmFwYWNoZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAKCiBVbmxlc3MgcmVxdWly
ZWQgYnkgYXBwbGljYWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdyaXRpbmcsIHNvZnR3YXJl
CiBkaXN0cmlidXRlZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0cmlidXRlZCBvbiBhbiAi
QVMgSVMiIEJBU0lTLAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENPTkRJVElPTlMgT0YgQU5Z
IEtJTkQsIGVpdGhlciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUgdGhlIExpY2Vuc2UgZm9y
IHRoZSBzcGVjaWZpYyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlzc2lvbnMgYW5kCiBsaW1p
dGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAAHwoJCgIDABIDEgAmCgkKAgMB
EgMTACEKCQoCAwISAxQAKQoJCgIDAxIDFQAjCgkKAgMEEgMWAC0KCQoCAwUSAxcALQoJCgID
BhIDGAA1CggKAQgSAxoAMwoJCgIIJRIDGgAzCggKAQgSAxsASQoJCgIICxIDGwBJCggKAQgS
AxwAIgoJCgIIChIDHAAiCggKAQgSAx0AQQoJCgIICBIDHQBBCggKAQgSAx4AMwoJCgIIARID
HgAzCggKAQgSAx8AJAoJCgIIJBIDHwAkCggKAQgSAyAAMwoJCgIIKRIDIAAzCggKAQgSAyEA
MgoJCgIILRIDIQAyCuQBCgIGABIEKAA8ARrXASBTZXJ2aWNlIGZvciByZXRhaWwgY29udmVy
c2F0aW9uYWwgc2VhcmNoLgoKIFRoaXMgZmVhdHVyZSBpcyBvbmx5IGF2YWlsYWJsZSBmb3Ig
dXNlcnMgd2hvIGhhdmUgUmV0YWlsIENvbnZlcnNhdGlvbmFsCiBTZWFyY2ggZW5hYmxlZC4g
RW5hYmxlIFJldGFpbCBDb252ZXJzYXRpb25hbCBTZWFyY2ggb24gQ2xvdWQgQ29uc29sZQog
YmVmb3JlIHVzaW5nIHRoaXMgZmVhdHVyZS4KCgoKAwYAARIDKAgjCgoKAwYAAxIDKQI9CgwK
BQYAA5kIEgMpAj0KCwoDBgADEgQqAis3Cg0KBQYAA5oIEgQqAis3CoUBCgQGAAIAEgQxAjsD
GncgUGVyZm9ybXMgYSBjb252ZXJzYXRpb25hbCBzZWFyY2guCgogVGhpcyBmZWF0dXJlIGlz
IG9ubHkgYXZhaWxhYmxlIGZvciB1c2VycyB3aG8gaGF2ZSBDb252ZXJzYXRpb25hbCBTZWFy
Y2gKIGVuYWJsZWQuCgoMCgUGAAIAARIDMQYaCgwKBQYAAgACEgMxGzYKDAoFBgACAAYSAzIP
FQoMCgUGAAIAAxIDMhYyCg0KBQYAAgAEEgQzBDoGChEKCQYAAgAEsMq8IhIEMwQ6BgqpAQoC
BAASBUEA/AEBGpsBIFJlcXVlc3QgbWVzc2FnZSBmb3IKIFtDb252ZXJzYXRpb25hbFNlYXJj
aFNlcnZpY2UuQ29udmVyc2F0aW9uYWxTZWFyY2hdW2dvb2dsZS5jbG91ZC5yZXRhaWwudjIu
Q29udmVyc2F0aW9uYWxTZWFyY2hTZXJ2aWNlLkNvbnZlcnNhdGlvbmFsU2VhcmNoXQogbWV0
aG9kLgoKCgoDBAABEgNBCCMKIgoEBAADABIEQwJcAxoUIFNlYXJjaCBwYXJhbWV0ZXJzLgoK
DAoFBAADAAESA0MKFgrAAQoGBAADAAIAEgNIBD8asAEgT3B0aW9uYWwuIFRoZSBmaWx0ZXIg
c3RyaW5nIHRvIHJlc3RyaWN0IHNlYXJjaCByZXN1bHRzLgoKIFRoZSBzeW50YXggb2YgdGhl
IGZpbHRlciBzdHJpbmcgaXMgdGhlIHNhbWUgYXMKIFtTZWFyY2hSZXF1ZXN0LmZpbHRlcl1b
Z29vZ2xlLmNsb3VkLnJldGFpbC52Mi5TZWFyY2hSZXF1ZXN0LmZpbHRlcl0uCgoOCgcEAAMA
AgAFEgNIBAoKDgoHBAADAAIAARIDSAsRCg4KBwQAAwACAAMSA0gUFQoOCgcEAAMAAgAIEgNI
Fj4KEQoKBAADAAIACJwIABIDSBc9CugBCgYEAAMAAgESA04ESRrYASBPcHRpb25hbC4gVGhl
IGNhbm9uaWNhbCBmaWx0ZXIgc3RyaW5nIHRvIHJlc3RyaWN0IHNlYXJjaCByZXN1bHRzLgoK
IFRoZSBzeW50YXggb2YgdGhlIGNhbm9uaWNhbCBmaWx0ZXIgc3RyaW5nIGlzIHRoZSBzYW1l
IGFzCiBbU2VhcmNoUmVxdWVzdC5jYW5vbmljYWxfZmlsdGVyXVtnb29nbGUuY2xvdWQucmV0
YWlsLnYyLlNlYXJjaFJlcXVlc3QuY2Fub25pY2FsX2ZpbHRlcl0uCgoOCgcEAAMAAgEFEgNO
BAoKDgoHBAADAAIBARIDTgsbCg4KBwQAAwACAQMSA04eHwoOCgcEAAMAAgEIEgNOIEgKEQoK
BAADAAIBCJwIABIDTiFHCp0BCgYEAAMAAgISA1QEQBqNASBPcHRpb25hbC4gVGhlIHNvcnQg
c3RyaW5nIHRvIHNwZWNpZnkgdGhlIHNvcnRpbmcgb2Ygc2VhcmNoIHJlc3VsdHMuCgogVGhl
IHN5bnRheCBvZiB0aGUgc29ydCBzdHJpbmcgaXMgdGhlIHNhbWUgYXMKIFtTZWFyY2hSZXF1
ZXN0LnNvcnRdW10uCgoOCgcEAAMAAgIFEgNUBAoKDgoHBAADAAICARIDVAsSCg4KBwQAAwAC
AgMSA1QVFgoOCgcEAAMAAgIIEgNUFz8KEQoKBAADAAICCJwIABIDVBg+CtIBCgYEAAMAAgMS
BFoEWzEawQEgT3B0aW9uYWwuIFRoZSBib29zdCBzcGVjIHRvIHNwZWNpZnkgdGhlIGJvb3N0
aW5nIG9mIHNlYXJjaCByZXN1bHRzLgoKIFRoZSBzeW50YXggb2YgdGhlIGJvb3N0IHNwZWMg
aXMgdGhlIHNhbWUgYXMKIFtTZWFyY2hSZXF1ZXN0LmJvb3N0X3NwZWNdW2dvb2dsZS5jbG91
ZC5yZXRhaWwudjIuU2VhcmNoUmVxdWVzdC5ib29zdF9zcGVjXS4KCg4KBwQAAwACAwYSA1oE
GwoOCgcEAAMAAgMBEgNaHCYKDgoHBAADAAIDAxIDWikqCg4KBwQAAwACAwgSA1sIMAoRCgoE
AAMAAgMInAgAEgNbCS8KvQEKBAQAAwESBGECdwMargEgVGhpcyBmaWVsZCBzcGVjaWZpZXMg
dGhlIGN1cnJlbnQgdXNlciBhbnN3ZXIgZHVyaW5nIHRoZSBjb252ZXJzYXRpb25hbAogZmls
dGVyaW5nIHNlYXJjaC4gVGhpcyBjYW4gYmUgZWl0aGVyIHVzZXIgc2VsZWN0ZWQgZnJvbSBz
dWdnZXN0ZWQgYW5zd2Vycwogb3IgdXNlciBpbnB1dCBwbGFpbiB0ZXh0LgoKDAoFBAADAQES
A2EKFApeCgYEAAMBAwASBGQEaQUaTiBUaGlzIGZpZWxkIHNwZWNpZmllcyB0aGUgc2VsZWN0
ZWQgYW5zd2VycyBkdXJpbmcgdGhlIGNvbnZlcnNhdGlvbmFsCiBzZWFyY2guCgoOCgcEAAMB
AwABEgNkDBoKZwoIBAADAQMAAgASBGcGaDMaVSBPcHRpb25hbC4gVGhpcyBmaWVsZCBzcGVj
aWZpZXMgdGhlIHNlbGVjdGVkIGFuc3dlciB3aGljaCBpcyBhIGF0dHJpYnV0ZQoga2V5LXZh
bHVlLgoKEAoJBAADAQMAAgAGEgNnBhsKEAoJBAADAQMAAgABEgNnHDMKEAoJBAADAQMAAgAD
EgNnNjcKEAoJBAADAQMAAgAIEgNoCjIKEwoMBAADAQMAAgAInAgAEgNoCzEKPwoGBAADAQgA
EgRsBHYFGi8gVGhpcyBmaWVsZCBzcGVjaWZpZXMgdGhlIHR5cGUgb2YgdXNlciBhbnN3ZXIu
CgoOCgcEAAMBCAABEgNsCg4KcQoGBAADAQIAEgNvBh0aYiBUaGlzIGZpZWxkIHNwZWNpZmll
cyB0aGUgaW5jcmVtZW50YWwgaW5wdXQgdGV4dCBmcm9tIHRoZSB1c2VyIGR1cmluZwogdGhl
IGNvbnZlcnNhdGlvbmFsIHNlYXJjaC4KCg4KBwQAAwECAAUSA28GDAoOCgcEAAMBAgABEgNv
DRgKDgoHBAADAQIAAxIDbxscCsoBCgYEAAMBAgESBHQGdTMauQEgT3B0aW9uYWwuIFRoaXMg
ZmllbGQgc3BlY2lmaWVzIHRoZSBzZWxlY3RlZCBhbnN3ZXIgZHVyaW5nIHRoZQogY29udmVy
c2F0aW9uYWwgc2VhcmNoLiBUaGlzIHNob3VsZCBiZSBhIHN1YnNldCBvZgogW0NvbnZlcnNh
dGlvbmFsU2VhcmNoUmVzcG9uc2UuZm9sbG93dXBfcXVlc3Rpb24uc3VnZ2VzdGVkX2Fuc3dl
cnNdW10uCgoOCgcEAAMBAgEGEgN0BhQKDgoHBAADAQIBARIDdBUkCg4KBwQAAwECAQMSA3Qn
KAoOCgcEAAMBAgEIEgN1CjIKEQoKBAADAQIBCJwIABIDdQsxCoABCgQEAAMCEgV7Ap8BAxpx
IFRoaXMgZmllbGQgc3BlY2lmaWVzIGFsbCBjb252ZXJzYXRpb25hbCBmaWx0ZXJpbmcgcmVs
YXRlZCBwYXJhbWV0ZXJzCiBhZGRpdGlvbiB0byBjb252ZXJzYXRpb25hbCByZXRhaWwgc2Vh
cmNoLgoKDAoFBAADAgESA3sKJQrvAQoGBAADAgQAEgaAAQSMAQUa3AEgRW51bSB0byBjb250
cm9sIENvbnZlcnNhdGlvbmFsIEZpbHRlcmluZyBtb2RlLgogQSBzaW5nbGUgY29udmVyc2F0
aW9uIHNlc3Npb24gaW5jbHVkaW5nIG11bHRpcGxlIHR1cm5zIHN1cHBvcnRzIG1vZGVzIGZv
cgogQ29udmVyc2F0aW9uYWwgU2VhcmNoIE9SIENvbnZlcnNhdGlvbmFsIEZpbHRlcmluZyB3
aXRob3V0CiBDb252ZXJzYXRpb25hbCBTZWFyY2gsIGJ1dCBub3QgYm90aC4KCg8KBwQAAwIE
AAESBIABCQ0KIgoIBAADAgQAAgASBIIBBhsaECBEZWZhdWx0IHZhbHVlLgoKEQoJBAADAgQA
AgABEgSCAQYWChEKCQQAAwIEAAIAAhIEggEZGgpXCggEAAMCBAACARIEhQEGExpFIERpc2Fi
bGVzIENvbnZlcnNhdGlvbmFsIEZpbHRlcmluZyB3aGVuIHVzaW5nIENvbnZlcnNhdGlvbmFs
IFNlYXJjaC4KChEKCQQAAwIEAAIBARIEhQEGDgoRCgkEAAMCBAACAQISBIUBERIKVgoIBAAD
AgQAAgISBIgBBhIaRCBFbmFibGVzIENvbnZlcnNhdGlvbmFsIEZpbHRlcmluZyB3aGVuIHVz
aW5nIENvbnZlcnNhdGlvbmFsIFNlYXJjaC4KChEKCQQAAwIEAAICARIEiAEGDQoRCgkEAAMC
BAACAgISBIgBEBEKUwoIBAADAgQAAgMSBIsBBiUaQSBFbmFibGVzIENvbnZlcnNhdGlvbmFs
IEZpbHRlcmluZyB3aXRob3V0IENvbnZlcnNhdGlvbmFsIFNlYXJjaC4KChEKCQQAAwIEAAID
ARIEiwEGIAoRCgkEAAMCBAACAwISBIsBIyQK+AEKBgQAAwICABIGkQEEkgFEGuUBIE9wdGlv
bmFsLiBUaGlzIGZpZWxkIGlzIGRlcHJlY2F0ZWQuIFBsZWFzZSB1c2UKIFtDb252ZXJzYXRp
b25hbEZpbHRlcmluZ1NwZWMuY29udmVyc2F0aW9uYWxfZmlsdGVyaW5nX21vZGVdW2dvb2ds
ZS5jbG91ZC5yZXRhaWwudjIuQ29udmVyc2F0aW9uYWxTZWFyY2hSZXF1ZXN0LkNvbnZlcnNh
dGlvbmFsRmlsdGVyaW5nU3BlYy5jb252ZXJzYXRpb25hbF9maWx0ZXJpbmdfbW9kZV0KIGlu
c3RlYWQuCgoPCgcEAAMCAgAFEgSRAQQICg8KBwQAAwICAAESBJEBCSgKDwoHBAADAgIAAxIE
kQErLAoPCgcEAAMCAgAIEgSSAQhDChAKCAQAAwICAAgDEgSSAQkaChIKCgQAAwICAAicCAAS
BJIBHEIKxwEKBgQAAwICARIElwEESBq2ASBPcHRpb25hbC4gVGhpcyBmaWVsZCBzcGVjaWZp
ZXMgdGhlIGN1cnJlbnQgdXNlciBhbnN3ZXIgZHVyaW5nIHRoZQogY29udmVyc2F0aW9uYWwg
ZmlsdGVyaW5nIHNlYXJjaC4gSXQgY2FuIGJlIGVpdGhlciB1c2VyIHNlbGVjdGVkIGZyb20K
IHN1Z2dlc3RlZCBhbnN3ZXJzIG9yIHVzZXIgaW5wdXQgcGxhaW4gdGV4dC4KCg8KBwQAAwIC
AQYSBJcBBA4KDwoHBAADAgIBARIElwEPGgoPCgcEAAMCAgEDEgSXAR0eCg8KBwQAAwICAQgS
BJcBH0cKEgoKBAADAgIBCJwIABIElwEgRgrUAQoGBAADAgICEgadAQSeATEawQEgT3B0aW9u
YWwuIE1vZGUgdG8gY29udHJvbCBDb252ZXJzYXRpb25hbCBGaWx0ZXJpbmcuCiBEZWZhdWx0
cyB0bwogW01vZGUuRElTQUJMRURdW2dvb2dsZS5jbG91ZC5yZXRhaWwudjIuQ29udmVyc2F0
aW9uYWxTZWFyY2hSZXF1ZXN0LkNvbnZlcnNhdGlvbmFsRmlsdGVyaW5nU3BlYy5Nb2RlLkRJ
U0FCTEVEXQogaWYgaXQncyB1bnNldC4KCg8KBwQAAwICAgYSBJ0BBAgKDwoHBAADAgICARIE
nQEJJgoPCgcEAAMCAgIDEgSdASkqCg8KBwQAAwICAggSBJ4BCDAKEgoKBAADAgICCJwIABIE
ngEJLwr9AgoEBAACABIEpwECQBruAiBSZXF1aXJlZC4gVGhlIHJlc291cmNlIG5hbWUgb2Yg
dGhlIHNlYXJjaCBlbmdpbmUgcGxhY2VtZW50LCBzdWNoIGFzCiBgcHJvamVjdHMvKi9sb2Nh
dGlvbnMvZ2xvYmFsL2NhdGFsb2dzL2RlZmF1bHRfY2F0YWxvZy9wbGFjZW1lbnRzL2RlZmF1
bHRfc2VhcmNoYAogb3IKIGBwcm9qZWN0cy8qL2xvY2F0aW9ucy9nbG9iYWwvY2F0YWxvZ3Mv
ZGVmYXVsdF9jYXRhbG9nL3NlcnZpbmdDb25maWdzL2RlZmF1bHRfc2VydmluZ19jb25maWdg
CiBUaGlzIGZpZWxkIGlzIHVzZWQgdG8gaWRlbnRpZnkgdGhlIHNlcnZpbmcgY29uZmlnIG5h
bWUgYW5kIHRoZSBzZXQKIG9mIG1vZGVscyB0aGF0IHdpbGwgYmUgdXNlZCB0byBtYWtlIHRo
ZSBzZWFyY2guCgoNCgUEAAIABRIEpwECCAoNCgUEAAIAARIEpwEJEgoNCgUEAAIAAxIEpwEV
FgoNCgUEAAIACBIEpwEXPwoQCggEAAIACJwIABIEpwEYPgrzAQoEBAACARIGrgECsQEEGuIB
IFJlcXVpcmVkLiBUaGUgYnJhbmNoIHJlc291cmNlIG5hbWUsIHN1Y2ggYXMKIGBwcm9qZWN0
cy8qL2xvY2F0aW9ucy9nbG9iYWwvY2F0YWxvZ3MvZGVmYXVsdF9jYXRhbG9nL2JyYW5jaGVz
LzBgLgoKIFVzZSAiZGVmYXVsdF9icmFuY2giIGFzIHRoZSBicmFuY2ggSUQgb3IgbGVhdmUg
dGhpcyBmaWVsZCBlbXB0eSwgdG8gc2VhcmNoCiBwcm9kdWN0cyB1bmRlciB0aGUgZGVmYXVs
dCBicmFuY2guCgoNCgUEAAIBBRIErgECCAoNCgUEAAIBARIErgEJDwoNCgUEAAIBAxIErgES
EwoPCgUEAAIBCBIGrgEUsQEDChAKCAQAAgEInAgAEgSvAQQqCg8KBwQAAgEInwgSBLABBE4K
kQEKBAQAAgISBLcBAjwaggEgT3B0aW9uYWwuIFJhdyBzZWFyY2ggcXVlcnkgdG8gYmUgc2Vh
cmNoZWQgZm9yLgoKIElmIHRoaXMgZmllbGQgaXMgZW1wdHksIHRoZSByZXF1ZXN0IGlzIGNv
bnNpZGVyZWQgYSBjYXRlZ29yeSBicm93c2luZwogcmVxdWVzdC4KCg0KBQQAAgIFEgS3AQII
Cg0KBQQAAgIBEgS3AQkOCg0KBQQAAgIDEgS3ARESCg0KBQQAAgIIEgS3ARM7ChAKCAQAAgII
nAgAEgS3ARQ6CusECgQEAAIDEgTFAQJPGtwEIE9wdGlvbmFsLiBUaGUgY2F0ZWdvcmllcyBh
c3NvY2lhdGVkIHdpdGggYSBjYXRlZ29yeSBwYWdlLiBNdXN0IGJlIHNldCBmb3IKIGNhdGVn
b3J5IG5hdmlnYXRpb24gcXVlcmllcyB0byBhY2hpZXZlIGdvb2Qgc2VhcmNoIHF1YWxpdHku
IFRoZSBmb3JtYXQKIHNob3VsZCBiZSB0aGUgc2FtZSBhcwogW1VzZXJFdmVudC5wYWdlX2Nh
dGVnb3JpZXNdW2dvb2dsZS5jbG91ZC5yZXRhaWwudjIuVXNlckV2ZW50LnBhZ2VfY2F0ZWdv
cmllc107CgogVG8gcmVwcmVzZW50IGZ1bGwgcGF0aCBvZiBjYXRlZ29yeSwgdXNlICc+JyBz
aWduIHRvIHNlcGFyYXRlIGRpZmZlcmVudAogaGllcmFyY2hpZXMuIElmICc+JyBpcyBwYXJ0
IG9mIHRoZSBjYXRlZ29yeSBuYW1lLCByZXBsYWNlIGl0IHdpdGgKIG90aGVyIGNoYXJhY3Rl
cihzKS4KCiBDYXRlZ29yeSBwYWdlcyBpbmNsdWRlIHNwZWNpYWwgcGFnZXMgc3VjaCBhcyBz
YWxlcyBvciBwcm9tb3Rpb25zLiBGb3IKIGluc3RhbmNlLCBhIHNwZWNpYWwgc2FsZSBwYWdl
IG1heSBoYXZlIHRoZSBjYXRlZ29yeSBoaWVyYXJjaHk6CiAicGFnZUNhdGVnb3JpZXMiIDog
WyJTYWxlcyA+IDIwMTcgQmxhY2sgRnJpZGF5IERlYWxzIl0uCgoNCgUEAAIDBBIExQECCgoN
CgUEAAIDBRIExQELEQoNCgUEAAIDARIExQESIQoNCgUEAAIDAxIExQEkJQoNCgUEAAIDCBIE
xQEmTgoQCggEAAIDCJwIABIExQEnTQrfAgoEBAACBBIEzAECRhrQAiBPcHRpb25hbC4gVGhp
cyBmaWVsZCBzcGVjaWZpZXMgdGhlIGNvbnZlcnNhdGlvbiBpZCwgd2hpY2ggbWFpbnRhaW5z
IHRoZQogc3RhdGUgb2YgdGhlIGNvbnZlcnNhdGlvbiBiZXR3ZWVuIGNsaWVudCBzaWRlIGFu
ZCBzZXJ2ZXIgc2lkZS4gVXNlIHRoZQogdmFsdWUgZnJvbSB0aGUgcHJldmlvdXMKIFtDb252
ZXJzYXRpb25hbFNlYXJjaFJlc3BvbnNlLmNvbnZlcnNhdGlvbl9pZF1bZ29vZ2xlLmNsb3Vk
LnJldGFpbC52Mi5Db252ZXJzYXRpb25hbFNlYXJjaFJlc3BvbnNlLmNvbnZlcnNhdGlvbl9p
ZF0uCiBGb3IgdGhlIGluaXRpYWwgcmVxdWVzdCwgdGhpcyBzaG91bGQgYmUgZW1wdHkuCgoN
CgUEAAIEBRIEzAECCAoNCgUEAAIEARIEzAEJGAoNCgUEAAIEAxIEzAEbHAoNCgUEAAIECBIE
zAEdRQoQCggEAAIECJwIABIEzAEeRAosCgQEAAIFEgTPAQJKGh4gT3B0aW9uYWwuIFNlYXJj
aCBwYXJhbWV0ZXJzLgoKDQoFBAACBQYSBM8BAg4KDQoFBAACBQESBM8BDxwKDQoFBAACBQMS
BM8BHyAKDQoFBAACBQgSBM8BIUkKEAoIBAACBQicCAASBM8BIkgKlgQKBAQAAgYSBNsBAkEa
hwQgUmVxdWlyZWQuIEEgdW5pcXVlIGlkZW50aWZpZXIgZm9yIHRyYWNraW5nIHZpc2l0b3Jz
LiBGb3IgZXhhbXBsZSwgdGhpcwogY291bGQgYmUgaW1wbGVtZW50ZWQgd2l0aCBhbiBIVFRQ
IGNvb2tpZSwgd2hpY2ggc2hvdWxkIGJlIGFibGUgdG8gdW5pcXVlbHkKIGlkZW50aWZ5IGEg
dmlzaXRvciBvbiBhIHNpbmdsZSBkZXZpY2UuIFRoaXMgdW5pcXVlIGlkZW50aWZpZXIgc2hv
dWxkIG5vdAogY2hhbmdlIGlmIHRoZSB2aXNpdG9yIGxvZ3MgaW4gb3Igb3V0IG9mIHRoZSB3
ZWJzaXRlLgoKIFRoaXMgc2hvdWxkIGJlIHRoZSBzYW1lIGlkZW50aWZpZXIgYXMKIFtVc2Vy
RXZlbnQudmlzaXRvcl9pZF1bZ29vZ2xlLmNsb3VkLnJldGFpbC52Mi5Vc2VyRXZlbnQudmlz
aXRvcl9pZF0uCgogVGhlIGZpZWxkIG11c3QgYmUgYSBVVEYtOCBlbmNvZGVkIHN0cmluZyB3
aXRoIGEgbGVuZ3RoIGxpbWl0IG9mIDEyOAogY2hhcmFjdGVycy4gT3RoZXJ3aXNlLCBhbiBJ
TlZBTElEX0FSR1VNRU5UIGVycm9yIGlzIHJldHVybmVkLgoKDQoFBAACBgUSBNsBAggKDQoF
BAACBgESBNsBCRMKDQoFBAACBgMSBNsBFhcKDQoFBAACBggSBNsBGEAKEAoIBAACBgicCAAS
BNsBGT8KKwoEBAACBxIE3gECQhodIE9wdGlvbmFsLiBVc2VyIGluZm9ybWF0aW9uLgoKDQoF
BAACBwYSBN4BAgoKDQoFBAACBwESBN4BCxQKDQoFBAACBwMSBN4BFxgKDQoFBAACBwgSBN4B
GUEKEAoIBAACBwicCAASBN4BGkAKYgoEBAACCBIG4gEC4wEvGlIgT3B0aW9uYWwuIFRoaXMg
ZmllbGQgc3BlY2lmaWVzIGFsbCBjb252ZXJzYXRpb25hbCBmaWx0ZXJpbmcgcmVsYXRlZAog
cGFyYW1ldGVycy4KCg0KBQQAAggGEgTiAQIdCg0KBQQAAggBEgTiAR47Cg0KBQQAAggDEgTi
AT4/Cg0KBQQAAggIEgTjAQYuChAKCAQAAggInAgAEgTjAQctCvcGCgQEAAIJEgT3AQJQGugG
IE9wdGlvbmFsLiBUaGUgdXNlciBsYWJlbHMgYXBwbGllZCB0byBhIHJlc291cmNlIG11c3Qg
bWVldCB0aGUgZm9sbG93aW5nCiByZXF1aXJlbWVudHM6CgogKiBFYWNoIHJlc291cmNlIGNh
biBoYXZlIG11bHRpcGxlIGxhYmVscywgdXAgdG8gYSBtYXhpbXVtIG9mIDY0LgogKiBFYWNo
IGxhYmVsIG11c3QgYmUgYSBrZXktdmFsdWUgcGFpci4KICogS2V5cyBoYXZlIGEgbWluaW11
bSBsZW5ndGggb2YgMSBjaGFyYWN0ZXIgYW5kIGEgbWF4aW11bSBsZW5ndGggb2YgNjMKICAg
Y2hhcmFjdGVycyBhbmQgY2Fubm90IGJlIGVtcHR5LiBWYWx1ZXMgY2FuIGJlIGVtcHR5IGFu
ZCBoYXZlIGEgbWF4aW11bQogICBsZW5ndGggb2YgNjMgY2hhcmFjdGVycy4KICogS2V5cyBh
bmQgdmFsdWVzIGNhbiBjb250YWluIG9ubHkgbG93ZXJjYXNlIGxldHRlcnMsIG51bWVyaWMg
Y2hhcmFjdGVycywKICAgdW5kZXJzY29yZXMsIGFuZCBkYXNoZXMuIEFsbCBjaGFyYWN0ZXJz
IG11c3QgdXNlIFVURi04IGVuY29kaW5nLCBhbmQKICAgaW50ZXJuYXRpb25hbCBjaGFyYWN0
ZXJzIGFyZSBhbGxvd2VkLgogKiBUaGUga2V5IHBvcnRpb24gb2YgYSBsYWJlbCBtdXN0IGJl
IHVuaXF1ZS4gSG93ZXZlciwgeW91IGNhbiB1c2UgdGhlIHNhbWUKICAga2V5IHdpdGggbXVs
dGlwbGUgcmVzb3VyY2VzLgogKiBLZXlzIG11c3Qgc3RhcnQgd2l0aCBhIGxvd2VyY2FzZSBs
ZXR0ZXIgb3IgaW50ZXJuYXRpb25hbCBjaGFyYWN0ZXIuCgogU2VlIFtHb29nbGUgQ2xvdWQK
IERvY3VtZW50XShodHRwczovL2Nsb3VkLmdvb2dsZS5jb20vcmVzb3VyY2UtbWFuYWdlci9k
b2NzL2NyZWF0aW5nLW1hbmFnaW5nLWxhYmVscyNyZXF1aXJlbWVudHMpCiBmb3IgbW9yZSBk
ZXRhaWxzLgoKDQoFBAACCQYSBPcBAhUKDQoFBAACCQESBPcBFiEKDQoFBAACCQMSBPcBJCYK
DQoFBAACCQgSBPcBJ08KEAoIBAACCQicCAASBPcBKE4KVwoEBAACChIG+gEC+wEvGkcgT3B0
aW9uYWwuIFRoZSBzYWZldHkgc2V0dGluZ3MgdG8gYmUgYXBwbGllZCB0byB0aGUgZ2VuZXJh
dGVkIGNvbnRlbnQuCgoNCgUEAAIKBBIE+gECCgoNCgUEAAIKBhIE+gELGAoNCgUEAAIKARIE
+gEZKAoNCgUEAAIKAxIE+gErLQoNCgUEAAIKCBIE+wEGLgoQCggEAAIKCJwIABIE+wEHLQqr
AQoCBAESBoECAOYCARqcASBSZXNwb25zZSBtZXNzYWdlIGZvcgogW0NvbnZlcnNhdGlvbmFs
U2VhcmNoU2VydmljZS5Db252ZXJzYXRpb25hbFNlYXJjaF1bZ29vZ2xlLmNsb3VkLnJldGFp
bC52Mi5Db252ZXJzYXRpb25hbFNlYXJjaFNlcnZpY2UuQ29udmVyc2F0aW9uYWxTZWFyY2hd
CiBtZXRob2QuCgoLCgMEAQESBIECCCQKVwoEBAEDABIGgwICkgIDGkcgVGhlIGNvbnZlcnNh
dGlvbmFsIGZvbGxvd3VwIHF1ZXN0aW9uIGdlbmVyYXRlZCBmb3IgSW50ZW50IHJlZmluZW1l
bnQuCgoNCgUEAQMAARIEgwIKGgrOAQoGBAEDAAMAEgaHAgSLAgUauwEgU3VnZ2VzdGVkIGFu
c3dlcnMgdG8gdGhlIGZvbGxvdy11cCBxdWVzdGlvbi4KIElmIGl0J3MgbnVtZXJpY2FsIGF0
dHJpYnV0ZSwgb25seSBQcm9kdWN0QXR0cmlidXRlSW50ZXJ2YWwgd2lsbCBiZSBzZXQuCiBJ
ZiBpdCdzIHRleHR1YWwgYXR0cmlidXRlLCBvbmx5IHByb2R1Y3RBdHRyaWJ1dGVWYWx1ZSB3
aWxsIGJlIHNldC4KCg8KBwQBAwADAAESBIcCDBsKjQEKCAQBAwADAAIAEgSKAgY4GnsgUHJv
ZHVjdCBhdHRyaWJ1dGUgdmFsdWUsIGluY2x1ZGluZyBhbiBhdHRyaWJ1dGUga2V5IGFuZCBh
bgogYXR0cmlidXRlIHZhbHVlLiBPdGhlciB0eXBlcyBjYW4gYmUgYWRkZWQgaGVyZSBpbiB0
aGUgZnV0dXJlLgoKEQoJBAEDAAMAAgAGEgSKAgYbChEKCQQBAwADAAIAARIEigIcMwoRCgkE
AQMAAwACAAMSBIoCNjcKVwoGBAEDAAIAEgSOAgQhGkcgVGhlIGNvbnZlcnNhdGlvbmFsIGZv
bGxvd3VwIHF1ZXN0aW9uIGdlbmVyYXRlZCBmb3IgSW50ZW50IHJlZmluZW1lbnQuCgoPCgcE
AQMAAgAFEgSOAgQKCg8KBwQBAwACAAESBI4CCxwKDwoHBAEDAAIAAxIEjgIfIApTCgYEAQMA
AgESBJECBDMaQyBUaGUgYW5zd2VyIG9wdGlvbnMgcHJvdmlkZWQgdG8gY2xpZW50IGZvciB0
aGUgZm9sbG93LXVwIHF1ZXN0aW9uLgoKDwoHBAEDAAIBBBIEkQIEDAoPCgcEAQMAAgEGEgSR
Ag0cCg8KBwQBAwACAQESBJECHS4KDwoHBAEDAAIBAxIEkQIxMgrQAQoEBAEDARIGlwICmgID
Gr8BIFRoZSBwcm9wb3NlZCByZWZpbmVkIHNlYXJjaCBmb3IgaW50ZW50LXJlZmluZW1lbnQv
YnVuZGxlZCBzaG9wcGluZwogY29udmVyc2F0aW9uLiBXaGVuIHVzaW5nIENPTlZFUlNBVElP
TkFMX0ZJTFRFUl9PTkxZIG1vZGUsIHRoZQogcmVmaW5lZF9xdWVyeSBmcm9tIHNlYXJjaCBy
ZXNwb25zZSB3aWxsIGJlIHBvcHVsYXRlZCBoZXJlLgoKDQoFBAEDAQESBJcCChcKMgoGBAED
AQIAEgSZAgQVGiIgVGhlIHF1ZXJ5IHRvIGJlIHVzZWQgZm9yIHNlYXJjaC4KCg8KBwQBAwEC
AAUSBJkCBAoKDwoHBAEDAQIAARIEmQILEAoPCgcEAQMBAgADEgSZAhMUCpMBCgQEAQMCEgae
AgKvAgMaggEgVGhpcyBmaWVsZCBzcGVjaWZpZXMgYWxsIHJlbGF0ZWQgaW5mb3JtYXRpb24g
dGhhdCBpcyBuZWVkZWQgb24gY2xpZW50CiBzaWRlIGZvciBVSSByZW5kZXJpbmcgb2YgY29u
dmVyc2F0aW9uYWwgZmlsdGVyaW5nIHNlYXJjaC4KCg0KBQQBAwIBEgSeAgonCkUKBgQBAwID
ABIGoAIEpAIFGjMgQWRkaXRpb25hbCBmaWx0ZXIgdGhhdCBjbGllbnQgc2lkZSBuZWVkIHRv
IGFwcGx5LgoKDwoHBAEDAgMAARIEoAIMHAqNAQoIBAEDAgMAAgASBKMCBjgaeyBQcm9kdWN0
IGF0dHJpYnV0ZSB2YWx1ZSwgaW5jbHVkaW5nIGFuIGF0dHJpYnV0ZSBrZXkgYW5kIGFuCiBh
dHRyaWJ1dGUgdmFsdWUuIE90aGVyIHR5cGVzIGNhbiBiZSBhZGRlZCBoZXJlIGluIHRoZSBm
dXR1cmUuCgoRCgkEAQMCAwACAAYSBKMCBhsKEQoJBAEDAgMAAgABEgSjAhwzChEKCQQBAwID
AAIAAxIEowI2Nwo4CgYEAQMCAgASBKcCBCsaKCBUaGUgY29udmVyc2F0aW9uYWwgZmlsdGVy
aW5nIHF1ZXN0aW9uLgoKDwoHBAEDAgIABhIEpwIEFAoPCgcEAQMCAgABEgSnAhUmCg8KBwQB
AwICAAMSBKcCKSoK2gIKBgQBAwICARIErgIEKxrJAiBUaGlzIGlzIHRoZSBpbmNyZW1lbnRh
bCBhZGRpdGlvbmFsIGZpbHRlcnMgaW1wbGllZCBmcm9tIHRoZSBjdXJyZW50CiB1c2VyIGFu
c3dlci4gVXNlciBzaG91bGQgYWRkIHRoZSBzdWdnZXN0ZWQgYWRkaXRpb24gZmlsdGVycyB0
byB0aGUKIHByZXZpb3VzIFtDb252ZXJzYXRpb25hbFNlYXJjaFJlcXVlc3Quc2VhcmNoX3Bh
cmFtcy5maWx0ZXJdW10gYW5kCiBbU2VhcmNoUmVxdWVzdC5maWx0ZXJdW2dvb2dsZS5jbG91
ZC5yZXRhaWwudjIuU2VhcmNoUmVxdWVzdC5maWx0ZXJdLCAgYW5kCiB1c2UgdGhlIG1lcmdl
ZCBmaWx0ZXIgaW4gdGhlIGZvbGxvdyB1cCByZXF1ZXN0cy4KCg8KBwQBAwICAQYSBK4CBBQK
DwoHBAEDAgIBARIErgIVJgoPCgcEAQMCAgEDEgSuAikqCjcKBAQBBAASBrICArsCAxonIFRo
ZSBzdGF0ZSBvZiB0aGUgcmVzcG9uc2UgZ2VuZXJhdGlvbi4KCg0KBQQBBAABEgSyAgcMChoK
BgQBBAACABIEtAIEGhoKIFVua25vd24uCgoPCgcEAQQAAgABEgS0AgQVCg8KBwQBBAACAAIS
BLQCGBkKOAoGBAEEAAIBEgS3AgQSGiggUmVzcG9uc2UgZ2VuZXJhdGlvbiBpcyBiZWluZyBz
dHJlYW1lZC4KCg8KBwQBBAACAQESBLcCBA0KDwoHBAEEAAIBAhIEtwIQEQo0CgYEAQQAAgIS
BLoCBBIaJCBSZXNwb25zZSBnZW5lcmF0aW9uIGhhcyBzdWNjZWVkZWQuCgoPCgcEAQQAAgIB
EgS6AgQNCg8KBwQBBAACAgISBLoCEBEKvAIKBAQBAgASBMwCAigarQIgVGhlIHR5cGVzIFJl
dGFpbCBjbGFzc2lmaWVzIHRoZSBzZWFyY2ggcXVlcnkgYXMuCgogU3VwcG9ydGVkIHZhbHVl
cyBhcmU6CgogLSAiT1JERVJfU1VQUE9SVCIKIC0gIlNJTVBMRV9QUk9EVUNUX1NFQVJDSCIK
IC0gIklOVEVOVF9SRUZJTkVNRU5UIgogLSAiUFJPRFVDVF9ERVRBSUxTIgogLSAiUFJPRFVD
VF9DT01QQVJJU09OIgogLSAiREVBTFNfQU5EX0NPVVBPTlMiCiAtICJTVE9SRV9SRUxFVkFO
VCIKIC0gIkJMT0NLTElTVEVEIgogLSAiQkVTVF9QUk9EVUNUIgogLSAiUkVUQUlMX1NVUFBP
UlQiCiAtICJESVNBQkxFRCIKCg0KBQQBAgAEEgTMAgIKCg0KBQQBAgAFEgTMAgsRCg0KBQQB
AgABEgTMAhIiCg0KBQQBAgADEgTMAiUnClYKBAQBAgESBM8CAioaSCBUaGUgY29udmVyc2F0
aW9uYWwgYW5zd2VyLWJhc2VkIHRleHQgcmVzcG9uc2UgZ2VuZXJhdGVkIGJ5IHRoZSBTZXJ2
ZXIuCgoNCgUEAQIBBRIEzwICCAoNCgUEAQIBARIEzwIJJQoNCgUEAQIBAxIEzwIoKQpVCgQE
AQICEgTSAgIpGkcgVGhlIGNvbnZlcnNhdGlvbmFsIGZvbGxvd3VwIHF1ZXN0aW9uIGdlbmVy
YXRlZCBmb3IgSW50ZW50IHJlZmluZW1lbnQuCgoNCgUEAQICBhIE0gICEgoNCgUEAQICARIE
0gITJAoNCgUEAQICAxIE0gInKArPAgoEBAECAxIE2QICHRrAAiBDb252ZXJzYXRpb24gVVVJ
RC4gVGhpcyBmaWVsZCB3aWxsIGJlIHN0b3JlZCBpbiBjbGllbnQgc2lkZSBzdG9yYWdlIHRv
CiBtYWludGFpbiB0aGUgY29udmVyc2F0aW9uIHNlc3Npb24gd2l0aCBzZXJ2ZXIgYW5kIHdp
bGwgYmUgdXNlZCBmb3IgbmV4dAogc2VhcmNoIHJlcXVlc3QncwogW0NvbnZlcnNhdGlvbmFs
U2VhcmNoUmVxdWVzdC5jb252ZXJzYXRpb25faWRdW2dvb2dsZS5jbG91ZC5yZXRhaWwudjIu
Q29udmVyc2F0aW9uYWxTZWFyY2hSZXF1ZXN0LmNvbnZlcnNhdGlvbl9pZF0KIHRvIHJlc3Rv
cmUgY29udmVyc2F0aW9uIHN0YXRlIGluIHNlcnZlci4KCg0KBQQBAgMFEgTZAgIICg0KBQQB
AgMBEgTZAgkYCg0KBQQBAgMDEgTZAhscCtkBCgQEAQIEEgTeAgIsGsoBIFRoZSBwcm9wb3Nl
ZCByZWZpbmVkIHNlYXJjaCBxdWVyaWVzLiBUaGV5IGNhbiBiZSB1c2VkIHRvIGZldGNoIHRo
ZSByZWxldmFudAogc2VhcmNoIHJlc3VsdHMuIFdoZW4gdXNpbmcgQ09OVkVSU0FUSU9OQUxf
RklMVEVSX09OTFkgbW9kZSwgdGhlCiByZWZpbmVkX3F1ZXJ5IGZyb20gc2VhcmNoIHJlc3Bv
bnNlIHdpbGwgYmUgcG9wdWxhdGVkIGhlcmUuCgoNCgUEAQIEBBIE3gICCgoNCgUEAQIEBhIE
3gILGAoNCgUEAQIEARIE3gIZJwoNCgUEAQIEAxIE3gIqKwqRAQoEBAECBRIE4gICRBqCASBU
aGlzIGZpZWxkIHNwZWNpZmllcyBhbGwgcmVsYXRlZCBpbmZvcm1hdGlvbiB0aGF0IGlzIG5l
ZWRlZCBvbiBjbGllbnQKIHNpZGUgZm9yIFVJIHJlbmRlcmluZyBvZiBjb252ZXJzYXRpb25h
bCBmaWx0ZXJpbmcgc2VhcmNoLgoKDQoFBAECBQYSBOICAh8KDQoFBAECBQESBOICID8KDQoF
BAECBQMSBOICQkMKQgoEBAECBhIE5QICPho0IE91dHB1dCBvbmx5LiBUaGUgc3RhdGUgb2Yg
dGhlIHJlc3BvbnNlIGdlbmVyYXRpb24uCgoNCgUEAQIGBhIE5QICBwoNCgUEAQIGARIE5QII
DQoNCgUEAQIGAxIE5QIQEQoNCgUEAQIGCBIE5QISPQoQCggEAQIGCJwIABIE5QITPGIGcHJv
dG8z
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest ===
    # Fields for ConversationalSearchRequest
    # Field: placement Type: 9 ()
    # Field: branch Type: 9 ()
    # Field: query Type: 9 ()
    # Field: page_categories Type: 9 ()
    # Field: conversation_id Type: 9 ()
    # Field: search_params Type: 11 (.google.cloud.retail.v2.ConversationalSearchRequest.SearchParams)
    # Field: visitor_id Type: 9 ()
    # Field: user_info Type: 11 (.google.cloud.retail.v2.UserInfo)
    # Field: conversational_filtering_spec Type: 11 (.google.cloud.retail.v2.ConversationalSearchRequest.ConversationalFilteringSpec)
    # Field: user_labels Type: 11 (.google.cloud.retail.v2.ConversationalSearchRequest.UserLabelsEntry)
    # Field: safety_settings Type: 11 (.google.cloud.retail.v2.SafetySetting)

# === Message: Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse ===
    # Fields for ConversationalSearchResponse
    # Field: user_query_types Type: 9 ()
    # Field: conversational_text_response Type: 9 ()
    # Field: followup_question Type: 11 (.google.cloud.retail.v2.ConversationalSearchResponse.FollowupQuestion)
    # Field: conversation_id Type: 9 ()
    # Field: refined_search Type: 11 (.google.cloud.retail.v2.ConversationalSearchResponse.RefinedSearch)
    # Field: conversational_filtering_result Type: 11 (.google.cloud.retail.v2.ConversationalSearchResponse.ConversationalFilteringResult)
    # Field: state Type: 14 (.google.cloud.retail.v2.ConversationalSearchResponse.State)

# Enum: Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::State
{
    package Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::State;
    use constant {
        STATE_UNSPECIFIED => 0,
        STREAMING => 1,
        SUCCEEDED => 2,
    };
}
our $ConversationalSearchResponse_STATE_UNSPECIFIED = 0;
our $ConversationalSearchResponse_STREAMING = 1;
our $ConversationalSearchResponse_SUCCEEDED = 2;

# === Service Client: Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchServiceClient ===
package Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchServiceClient;

use Moo;
use Google::Auth;
use Google::gRPC::Client;

has credentials => ( is => 'ro', default => sub { Google::Auth->default() } );
has target      => ( is => 'ro', default => 'retail.googleapis.com:443' );

has _grpc_client => (
    is => 'ro',
    lazy => 1,
    builder => sub {
        my $self = shift;
        return Google::gRPC::Client->new(
            target     => $self->target,
            auth_token => $self->credentials->get_token(),
        );
    }
);

sub conversational_search {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.retail.v2.ConversationalSearchService',
        method         => 'ConversationalSearch',
        request        => $req,
        response_class => 'Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse',
    });
}

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Retail::V2::ConversationalSearchService - Compiled Protocol Buffers messages for google/cloud/retail/v2/conversational_search_service.proto

=head1 SYNOPSIS

    use Google::Cloud::Retail::V2::ConversationalSearchService;

    my $msg = Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest->new({
        placement => $placement,
        branch => $branch,
        query => $query,
        page_categories => $page_categories,
    });

    # Read or update a field
    my $val = $msg->placement();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

    # Invoke a gRPC RPC
    my $client = Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchServiceClient->new();
    my $resp   = $client->conversational_search($msg);

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/retail/v2/conversational_search_service.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 SERVICES

=head2 Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchServiceClient

gRPC client stub for C<google.cloud.retail.v2.ConversationalSearchService> (delegates to L<Google::gRPC::Client>).

    my $client = Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchServiceClient->new(
        target      => 'retail.googleapis.com:443',
        credentials => Google::Auth->default(),
    );

=head3 RPC Methods

=over 4

=item * B<conversational_search>( $request | \%args )

Invokes gRPC RPC C<google.cloud.retail.v2.ConversationalSearchService.ConversationalSearch>.
Accepts a C<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest> object (or hashref) and returns a C<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse> object.

=back

=head1 MESSAGES

=head2 Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest

Request message for
[ConversationalSearchService.ConversationalSearch][google.cloud.retail.v2.ConversationalSearchService.ConversationalSearch]
method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->placement() >> / C<< $msg->placement($value) >>

Type: C<String>

Required. The resource name of the search engine placement, such as
`projects/*/locations/global/catalogs/default_catalog/placements/default_search`
or
`projects/*/locations/global/catalogs/default_catalog/servingConfigs/default_serving_config`
This field is used to identify the serving config name and the set
of models that will be used to make the search.

=item * C<< $msg->branch() >> / C<< $msg->branch($value) >>

Type: C<String>

Required. The branch resource name, such as
`projects/*/locations/global/catalogs/default_catalog/branches/0`.

Use "default_branch" as the branch ID or leave this field empty, to search
products under the default branch.

=item * C<< $msg->query() >> / C<< $msg->query($value) >>

Type: C<String>

Optional. Raw search query to be searched for.

If this field is empty, the request is considered a category browsing
request.

=item * C<< $msg->page_categories() >> / C<< $msg->page_categories($value) >>

Type: C<String>

Optional. The categories associated with a category page. Must be set for
category navigation queries to achieve good search quality. The format
should be the same as
[UserEvent.page_categories][google.cloud.retail.v2.UserEvent.page_categories];

To represent full path of category, use '>' sign to separate different
hierarchies. If '>' is part of the category name, replace it with
other character(s).

Category pages include special pages such as sales or promotions. For
instance, a special sale page may have the category hierarchy:
"pageCategories" : ["Sales > 2017 Black Friday Deals"].

=item * C<< $msg->conversation_id() >> / C<< $msg->conversation_id($value) >>

Type: C<String>

Optional. This field specifies the conversation id, which maintains the
state of the conversation between client side and server side. Use the
value from the previous
[ConversationalSearchResponse.conversation_id][google.cloud.retail.v2.ConversationalSearchResponse.conversation_id].
For the initial request, this should be empty.

=item * C<< $msg->search_params() >> / C<< $msg->search_params($value) >>

Type: C<Message> (L<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest::SearchParams>)

Optional. Search parameters.

=item * C<< $msg->visitor_id() >> / C<< $msg->visitor_id($value) >>

Type: C<String>

Required. A unique identifier for tracking visitors. For example, this
could be implemented with an HTTP cookie, which should be able to uniquely
identify a visitor on a single device. This unique identifier should not
change if the visitor logs in or out of the website.

This should be the same identifier as
[UserEvent.visitor_id][google.cloud.retail.v2.UserEvent.visitor_id].

The field must be a UTF-8 encoded string with a length limit of 128
characters. Otherwise, an INVALID_ARGUMENT error is returned.

=item * C<< $msg->user_info() >> / C<< $msg->user_info($value) >>

Type: C<Message> (L<Google::Cloud::Retail::V2::Common::UserInfo>)

Optional. User information.

=item * C<< $msg->conversational_filtering_spec() >> / C<< $msg->conversational_filtering_spec($value) >>

Type: C<Message> (L<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest::ConversationalFilteringSpec>)

Optional. This field specifies all conversational filtering related
parameters.

=item * C<< $msg->user_labels() >> / C<< $msg->user_labels($value) >>

Type: C<Message> (L<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchRequest::UserLabelsEntry>)

Optional. The user labels applied to a resource must meet the following
requirements:

* Each resource can have multiple labels, up to a maximum of 64.
* Each label must be a key-value pair.
* Keys have a minimum length of 1 character and a maximum length of 63
  characters and cannot be empty. Values can be empty and have a maximum
  length of 63 characters.
* Keys and values can contain only lowercase letters, numeric characters,
  underscores, and dashes. All characters must use UTF-8 encoding, and
  international characters are allowed.
* The key portion of a label must be unique. However, you can use the same
  key with multiple resources.
* Keys must start with a lowercase letter or international character.

See [Google Cloud
Document](https://cloud.google.com/resource-manager/docs/creating-managing-labels#requirements)
for more details.

=item * C<< $msg->safety_settings() >> / C<< $msg->safety_settings($value) >>

Type: C<Message> (L<Google::Cloud::Retail::V2::Safety::SafetySetting>)

Optional. The safety settings to be applied to the generated content.

=back

=head2 Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse

Response message for
[ConversationalSearchService.ConversationalSearch][google.cloud.retail.v2.ConversationalSearchService.ConversationalSearch]
method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->user_query_types() >> / C<< $msg->user_query_types($value) >>

Type: C<String>

The types Retail classifies the search query as.

Supported values are:

- "ORDER_SUPPORT"
- "SIMPLE_PRODUCT_SEARCH"
- "INTENT_REFINEMENT"
- "PRODUCT_DETAILS"
- "PRODUCT_COMPARISON"
- "DEALS_AND_COUPONS"
- "STORE_RELEVANT"
- "BLOCKLISTED"
- "BEST_PRODUCT"
- "RETAIL_SUPPORT"
- "DISABLED"

=item * C<< $msg->conversational_text_response() >> / C<< $msg->conversational_text_response($value) >>

Type: C<String>

The conversational answer-based text response generated by the Server.

=item * C<< $msg->followup_question() >> / C<< $msg->followup_question($value) >>

Type: C<Message> (L<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::FollowupQuestion>)

The conversational followup question generated for Intent refinement.

=item * C<< $msg->conversation_id() >> / C<< $msg->conversation_id($value) >>

Type: C<String>

Conversation UUID. This field will be stored in client side storage to
maintain the conversation session with server and will be used for next
search request's
[ConversationalSearchRequest.conversation_id][google.cloud.retail.v2.ConversationalSearchRequest.conversation_id]
to restore conversation state in server.

=item * C<< $msg->refined_search() >> / C<< $msg->refined_search($value) >>

Type: C<Message> (L<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::RefinedSearch>)

The proposed refined search queries. They can be used to fetch the relevant
search results. When using CONVERSATIONAL_FILTER_ONLY mode, the
refined_query from search response will be populated here.

=item * C<< $msg->conversational_filtering_result() >> / C<< $msg->conversational_filtering_result($value) >>

Type: C<Message> (L<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::ConversationalFilteringResult>)

This field specifies all related information that is needed on client
side for UI rendering of conversational filtering search.

=item * C<< $msg->state() >> / C<< $msg->state($value) >>

Type: C<Enum> (L<Google::Cloud::Retail::V2::ConversationalSearchResponse::State>)

Output only. The state of the response generation.

=back

=head3 Enum: Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::State

Enum values are exposed as constants in C<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::State> (e.g. C<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::State::STATE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::State::STATE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::State::STREAMING> => C<1>

=item * C<Google::Cloud::Retail::V2::ConversationalSearchService::ConversationalSearchResponse::State::SUCCEEDED> => C<2>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Retail::V2::ConversationalSearchService::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
