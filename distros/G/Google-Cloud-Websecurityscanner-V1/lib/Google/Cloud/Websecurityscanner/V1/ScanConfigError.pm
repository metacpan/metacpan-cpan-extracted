package Google::Cloud::Websecurityscanner::V1::ScanConfigError;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
Cjpnb29nbGUvY2xvdWQvd2Vic2VjdXJpdHlzY2FubmVyL3YxL3NjYW5fY29uZmlnX2Vycm9y
LnByb3RvEiJnb29nbGUuY2xvdWQud2Vic2VjdXJpdHlzY2FubmVyLnYxIvoLCg9TY2FuQ29u
ZmlnRXJyb3ISTAoEY29kZRgBIAEoDjI4Lmdvb2dsZS5jbG91ZC53ZWJzZWN1cml0eXNjYW5u
ZXIudjEuU2NhbkNvbmZpZ0Vycm9yLkNvZGVSBGNvZGUSHQoKZmllbGRfbmFtZRgCIAEoCVIJ
ZmllbGROYW1lIvkKCgRDb2RlEhQKEENPREVfVU5TUEVDSUZJRUQQABIGCgJPSxAAEhIKDklO
VEVSTkFMX0VSUk9SEAESHwobQVBQRU5HSU5FX0FQSV9CQUNLRU5EX0VSUk9SEAISIAocQVBQ
RU5HSU5FX0FQSV9OT1RfQUNDRVNTSUJMRRADEiIKHkFQUEVOR0lORV9ERUZBVUxUX0hPU1Rf
TUlTU0lORxAEEiEKHUNBTk5PVF9VU0VfR09PR0xFX0NPTV9BQ0NPVU5UEAYSHAoYQ0FOTk9U
X1VTRV9PV05FUl9BQ0NPVU5UEAcSHQoZQ09NUFVURV9BUElfQkFDS0VORF9FUlJPUhAIEh4K
GkNPTVBVVEVfQVBJX05PVF9BQ0NFU1NJQkxFEAkSNwozQ1VTVE9NX0xPR0lOX1VSTF9ET0VT
X05PVF9CRUxPTkdfVE9fQ1VSUkVOVF9QUk9KRUNUEAoSHgoaQ1VTVE9NX0xPR0lOX1VSTF9N
QUxGT1JNRUQQCxIzCi9DVVNUT01fTE9HSU5fVVJMX01BUFBFRF9UT19OT05fUk9VVEFCTEVf
QUREUkVTUxAMEjEKLUNVU1RPTV9MT0dJTl9VUkxfTUFQUEVEX1RPX1VOUkVTRVJWRURfQURE
UkVTUxANEjAKLENVU1RPTV9MT0dJTl9VUkxfSEFTX05PTl9ST1VUQUJMRV9JUF9BRERSRVNT
EA4SLgoqQ1VTVE9NX0xPR0lOX1VSTF9IQVNfVU5SRVNFUlZFRF9JUF9BRERSRVNTEA8SFwoT
RFVQTElDQVRFX1NDQU5fTkFNRRAQEhcKE0lOVkFMSURfRklFTERfVkFMVUUQEhIkCiBGQUlM
RURfVE9fQVVUSEVOVElDQVRFX1RPX1RBUkdFVBATEhwKGEZJTkRJTkdfVFlQRV9VTlNQRUNJ
RklFRBAUEh0KGUZPUkJJRERFTl9UT19TQ0FOX0NPTVBVVEUQFRIkCiBGT1JCSURERU5fVVBE
QVRFX1RPX01BTkFHRURfU0NBThArEhQKEE1BTEZPUk1FRF9GSUxURVIQFhIbChdNQUxGT1JN
RURfUkVTT1VSQ0VfTkFNRRAXEhQKEFBST0pFQ1RfSU5BQ1RJVkUQGBISCg5SRVFVSVJFRF9G
SUVMRBAZEh4KGlJFU09VUkNFX05BTUVfSU5DT05TSVNURU5UEBoSGAoUU0NBTl9BTFJFQURZ
X1JVTk5JTkcQGxIUChBTQ0FOX05PVF9SVU5OSU5HEBwSLworU0VFRF9VUkxfRE9FU19OT1Rf
QkVMT05HX1RPX0NVUlJFTlRfUFJPSkVDVBAdEhYKElNFRURfVVJMX01BTEZPUk1FRBAeEisK
J1NFRURfVVJMX01BUFBFRF9UT19OT05fUk9VVEFCTEVfQUREUkVTUxAfEikKJVNFRURfVVJM
X01BUFBFRF9UT19VTlJFU0VSVkVEX0FERFJFU1MQIBIoCiRTRUVEX1VSTF9IQVNfTk9OX1JP
VVRBQkxFX0lQX0FERFJFU1MQIRImCiJTRUVEX1VSTF9IQVNfVU5SRVNFUlZFRF9JUF9BRERS
RVNTECMSIgoeU0VSVklDRV9BQ0NPVU5UX05PVF9DT05GSUdVUkVEECQSEgoOVE9PX01BTllf
U0NBTlMQJRIiCh5VTkFCTEVfVE9fUkVTT0xWRV9QUk9KRUNUX0lORk8QJhIoCiRVTlNVUFBP
UlRFRF9CTEFDS0xJU1RfUEFUVEVSTl9GT1JNQVQQJxIWChJVTlNVUFBPUlRFRF9GSUxURVIQ
KBIcChhVTlNVUFBPUlRFRF9GSU5ESU5HX1RZUEUQKRIaChZVTlNVUFBPUlRFRF9VUkxfU0NI
RU1FECoaAhABQooCCiZjb20uZ29vZ2xlLmNsb3VkLndlYnNlY3VyaXR5c2Nhbm5lci52MUIU
U2NhbkNvbmZpZ0Vycm9yUHJvdG9QAVpWY2xvdWQuZ29vZ2xlLmNvbS9nby93ZWJzZWN1cml0
eXNjYW5uZXIvYXBpdjEvd2Vic2VjdXJpdHlzY2FubmVycGI7d2Vic2VjdXJpdHlzY2FubmVy
cGKqAiJHb29nbGUuQ2xvdWQuV2ViU2VjdXJpdHlTY2FubmVyLlYxygIiR29vZ2xlXENsb3Vk
XFdlYlNlY3VyaXR5U2Nhbm5lclxWMeoCJUdvb2dsZTo6Q2xvdWQ6OldlYlNlY3VyaXR5U2Nh
bm5lcjo6VjFKxDQKBxIFDgC8AQEKvAQKAQwSAw4AEjKxBCBDb3B5cmlnaHQgMjAyNSBHb29n
bGUgTExDCgogTGljZW5zZWQgdW5kZXIgdGhlIEFwYWNoZSBMaWNlbnNlLCBWZXJzaW9uIDIu
MCAodGhlICJMaWNlbnNlIik7CiB5b3UgbWF5IG5vdCB1c2UgdGhpcyBmaWxlIGV4Y2VwdCBp
biBjb21wbGlhbmNlIHdpdGggdGhlIExpY2Vuc2UuCiBZb3UgbWF5IG9idGFpbiBhIGNvcHkg
b2YgdGhlIExpY2Vuc2UgYXQKCiAgICAgaHR0cDovL3d3dy5hcGFjaGUub3JnL2xpY2Vuc2Vz
L0xJQ0VOU0UtMi4wCgogVW5sZXNzIHJlcXVpcmVkIGJ5IGFwcGxpY2FibGUgbGF3IG9yIGFn
cmVlZCB0byBpbiB3cml0aW5nLCBzb2Z0d2FyZQogZGlzdHJpYnV0ZWQgdW5kZXIgdGhlIExp
Y2Vuc2UgaXMgZGlzdHJpYnV0ZWQgb24gYW4gIkFTIElTIiBCQVNJUywKIFdJVEhPVVQgV0FS
UkFOVElFUyBPUiBDT05ESVRJT05TIE9GIEFOWSBLSU5ELCBlaXRoZXIgZXhwcmVzcyBvciBp
bXBsaWVkLgogU2VlIHRoZSBMaWNlbnNlIGZvciB0aGUgc3BlY2lmaWMgbGFuZ3VhZ2UgZ292
ZXJuaW5nIHBlcm1pc3Npb25zIGFuZAogbGltaXRhdGlvbnMgdW5kZXIgdGhlIExpY2Vuc2Uu
CgoICgECEgMQACsKCAoBCBIDEgA/CgkKAgglEgMSAD8KCAoBCBIDEwBtCgkKAggLEgMTAG0K
CAoBCBIDFAAiCgkKAggKEgMUACIKCAoBCBIDFQA1CgkKAggIEgMVADUKCAoBCBIDFgA/CgkK
AggBEgMWAD8KCAoBCBIDFwA/CgkKAggpEgMXAD8KCAoBCBIDGAA+CgkKAggtEgMYAD4KhQIK
AgQAEgUeALwBARr3ASBEZWZpbmVzIGEgY3VzdG9tIGVycm9yIG1lc3NhZ2UgdXNlZCBieSBD
cmVhdGVTY2FuQ29uZmlnIGFuZCBVcGRhdGVTY2FuQ29uZmlnCiBBUElzIHdoZW4gc2NhbiBj
b25maWd1cmF0aW9uIHZhbGlkYXRpb24gZmFpbHMuIEl0IGlzIGFsc28gcmVwb3J0ZWQgYXMg
cGFydCBvZgogYSBTY2FuUnVuRXJyb3JUcmFjZSBtZXNzYWdlIGlmIHNjYW4gdmFsaWRhdGlv
biBmYWlscyBkdWUgdG8gYSBzY2FuCiBjb25maWd1cmF0aW9uIGVycm9yLgoKCgoDBAABEgMe
CBcKSQoEBAAEABIFIgKyAQMaOiBPdXRwdXQgb25seS4KIERlZmluZXMgYW4gZXJyb3IgcmVh
c29uIGNvZGUuCiBOZXh0IGlkOiA0NAoKDAoFBAAEAAESAyIHCwoMCgUEAAQAAxIDIwQeCg0K
BgQABAADAhIDIwQeCiMKBgQABAACABIDJgQZGhQgVGhlcmUgaXMgbm8gZXJyb3IuCgoOCgcE
AAQAAgABEgMmBBQKDgoHBAAEAAIAAhIDJhcYCiMKBgQABAACARIDKQQLGhQgVGhlcmUgaXMg
bm8gZXJyb3IuCgoOCgcEAAQAAgEBEgMpBAYKDgoHBAAEAAIBAhIDKQkKCn8KBgQABAACAhID
LQQXGnAgSW5kaWNhdGVzIGFuIGludGVybmFsIHNlcnZlciBlcnJvci4KIFBsZWFzZSBETyBO
T1QgVVNFIFRISVMgRVJST1IgQ09ERSB1bmxlc3MgdGhlIHJvb3QgY2F1c2UgaXMgdHJ1bHkg
dW5rbm93bi4KCg4KBwQABAACAgESAy0EEgoOCgcEAAQAAgICEgMtFRYKjAEKBgQABAACAxID
MQQkGn0gT25lIG9mIHRoZSBzZWVkIFVSTHMgaXMgYW4gQXBwIEVuZ2luZSBVUkwgYnV0IHdl
IGNhbm5vdCB2YWxpZGF0ZSB0aGUgc2Nhbgogc2V0dGluZ3MgZHVlIHRvIGFuIEFwcCBFbmdp
bmUgQVBJIGJhY2tlbmQgZXJyb3IuCgoOCgcEAAQAAgMBEgMxBB8KDgoHBAAEAAIDAhIDMSIj
Cn4KBgQABAACBBIDNQQlGm8gT25lIG9mIHRoZSBzZWVkIFVSTHMgaXMgYW4gQXBwIEVuZ2lu
ZSBVUkwgYnV0IHdlIGNhbm5vdCBhY2Nlc3MgdGhlCiBBcHAgRW5naW5lIEFQSSB0byB2YWxp
ZGF0ZSBzY2FuIHNldHRpbmdzLgoKDgoHBAAEAAIEARIDNQQgCg4KBwQABAACBAISAzUjJApu
CgYEAAQAAgUSAzkEJxpfIE9uZSBvZiB0aGUgc2VlZCBVUkxzIGlzIGFuIEFwcCBFbmdpbmUg
VVJMIGJ1dCB0aGUgRGVmYXVsdCBIb3N0IG9mIHRoZQogQXBwIEVuZ2luZSBpcyBub3Qgc2V0
LgoKDgoHBAAEAAIFARIDOQQiCg4KBwQABAACBQISAzklJgpICgYEAAQAAgYSAzwEJho5IEdv
b2dsZSBjb3Jwb3JhdGUgYWNjb3VudHMgY2FuIG5vdCBiZSB1c2VkIGZvciBzY2FubmluZy4K
Cg4KBwQABAACBgESAzwEIQoOCgcEAAQAAgYCEgM8JCUKTgoGBAAEAAIHEgM/BCEaPyBUaGUg
YWNjb3VudCBvZiB0aGUgc2NhbiBjcmVhdG9yIGNhbiBub3QgYmUgdXNlZCBmb3Igc2Nhbm5p
bmcuCgoOCgcEAAQAAgcBEgM/BBwKDgoHBAAEAAIHAhIDPx8gCoMBCgYEAAQAAggSA0MEIhp0
IFRoaXMgc2NhbiB0YXJnZXRzIENvbXB1dGUgRW5naW5lLCBidXQgd2UgY2Fubm90IHZhbGlk
YXRlIHNjYW4gc2V0dGluZ3MKIGR1ZSB0byBhIENvbXB1dGUgRW5naW5lIEFQSSBiYWNrZW5k
IGVycm9yLgoKDgoHBAAEAAIIARIDQwQdCg4KBwQABAACCAISA0MgIQp+CgYEAAQAAgkSA0cE
IxpvIFRoaXMgc2NhbiB0YXJnZXRzIENvbXB1dGUgRW5naW5lLCBidXQgd2UgY2Fubm90IGFj
Y2VzcyB0aGUgQ29tcHV0ZSBFbmdpbmUKIEFQSSB0byB2YWxpZGF0ZSB0aGUgc2NhbiBzZXR0
aW5ncy4KCg4KBwQABAACCQESA0cEHgoOCgcEAAQAAgkCEgNHISIKTQoGBAAEAAIKEgNKBD0a
PiBUaGUgQ3VzdG9tIExvZ2luIFVSTCBkb2VzIG5vdCBiZWxvbmcgdG8gdGhlIGN1cnJlbnQg
cHJvamVjdC4KCg4KBwQABAACCgESA0oENwoOCgcEAAQAAgoCEgNKOjwKRwoGBAAEAAILEgNN
BCQaOCBUaGUgQ3VzdG9tIExvZ2luIFVSTCBpcyBtYWxmb3JtZWQgKGNhbiBub3QgYmUgcGFy
c2VkKS4KCg4KBwQABAACCwESA00EHgoOCgcEAAQAAgsCEgNNISMKVAoGBAAEAAIMEgNQBDka
RSBUaGUgQ3VzdG9tIExvZ2luIFVSTCBpcyBtYXBwZWQgdG8gYSBub24tcm91dGFibGUgSVAg
YWRkcmVzcyBpbiBETlMuCgoOCgcEAAQAAgwBEgNQBDMKDgoHBAAEAAIMAhIDUDY4CnAKBgQA
BAACDRIDVAQ3GmEgVGhlIEN1c3RvbSBMb2dpbiBVUkwgaXMgbWFwcGVkIHRvIGFuIElQIGFk
ZHJlc3Mgd2hpY2ggaXMgbm90IHJlc2VydmVkIGZvcgogdGhlIGN1cnJlbnQgcHJvamVjdC4K
Cg4KBwQABAACDQESA1QEMQoOCgcEAAQAAg0CEgNUNDYKRAoGBAAEAAIOEgNXBDYaNSBUaGUg
Q3VzdG9tIExvZ2luIFVSTCBoYXMgYSBub24tcm91dGFibGUgSVAgYWRkcmVzcy4KCg4KBwQA
BAACDgESA1cEMAoOCgcEAAQAAg4CEgNXMzUKZwoGBAAEAAIPEgNbBDQaWCBUaGUgQ3VzdG9t
IExvZ2luIFVSTCBoYXMgYW4gSVAgYWRkcmVzcyB3aGljaCBpcyBub3QgcmVzZXJ2ZWQgZm9y
IHRoZQogY3VycmVudCBwcm9qZWN0LgoKDgoHBAAEAAIPARIDWwQuCg4KBwQABAACDwISA1sx
MwpRCgYEAAQAAhASA14EHRpCIEFub3RoZXIgc2NhbiB3aXRoIHRoZSBzYW1lIG5hbWUgKGNh
c2Utc2Vuc2l0aXZlKSBhbHJlYWR5IGV4aXN0cy4KCg4KBwQABAACEAESA14EFwoOCgcEAAQA
AhACEgNeGhwKNAoGBAAEAAIREgNhBB0aJSBBIGZpZWxkIGlzIHNldCB0byBhbiBpbnZhbGlk
IHZhbHVlLgoKDgoHBAAEAAIRARIDYQQXCg4KBwQABAACEQISA2EaHApOCgYEAAQAAhISA2QE
Kho/IFRoZXJlIHdhcyBhbiBlcnJvciB0cnlpbmcgdG8gYXV0aGVudGljYXRlIHRvIHRoZSBz
Y2FuIHRhcmdldC4KCg4KBwQABAACEgESA2QEJAoOCgcEAAQAAhICEgNkJykKUgoGBAAEAAIT
EgNnBCIaQyBGaW5kaW5nIHR5cGUgdmFsdWUgaXMgbm90IHNwZWNpZmllZCBpbiB0aGUgbGlz
dCBmaW5kaW5ncyByZXF1ZXN0LgoKDgoHBAAEAAITARIDZwQcCg4KBwQABAACEwISA2cfIQqH
AQoGBAAEAAIUEgNrBCMaeCBTY2FuIHRhcmdldHMgQ29tcHV0ZSBFbmdpbmUsIHlldCBjdXJy
ZW50IHByb2plY3Qgd2FzIG5vdCB3aGl0ZWxpc3RlZCBmb3IKIEdvb2dsZSBDb21wdXRlIEVu
Z2luZSBTY2FubmluZyBBbHBoYSBhY2Nlc3MuCgoOCgcEAAQAAhQBEgNrBB0KDgoHBAAEAAIU
AhIDayAiCjIKBgQABAACFRIDbgQqGiMgVXNlciB0cmllcyB0byB1cGRhdGUgbWFuYWdlZCBz
Y2FuCgoOCgcEAAQAAhUBEgNuBCQKDgoHBAAEAAIVAhIDbicpCrMBCgYEAAQAAhYSA3MEGhqj
ASBUaGUgc3VwcGxpZWQgZmlsdGVyIGlzIG1hbGZvcm1lZC4gRm9yIGV4YW1wbGUsIGl0IGNh
biBub3QgYmUgcGFyc2VkLCBkb2VzCiBub3QgaGF2ZSBhIGZpbHRlciB0eXBlIGluIGV4cHJl
c3Npb24sIG9yIHRoZSBzYW1lIGZpbHRlciB0eXBlIGFwcGVhcnMKIG1vcmUgdGhhbiBvbmNl
LgoKDgoHBAAEAAIWARIDcwQUCg4KBwQABAACFgISA3MXGQpNCgYEAAQAAhcSA3YEIRo+IFRo
ZSBzdXBwbGllZCByZXNvdXJjZSBuYW1lIGlzIG1hbGZvcm1lZCAoY2FuIG5vdCBiZSBwYXJz
ZWQpLgoKDgoHBAAEAAIXARIDdgQbCg4KBwQABAACFwISA3YeIAo/CgYEAAQAAhgSA3kEGhow
IFRoZSBjdXJyZW50IHByb2plY3QgaXMgbm90IGluIGFuIGFjdGl2ZSBzdGF0ZS4KCg4KBwQA
BAACGAESA3kEFAoOCgcEAAQAAhgCEgN5FxkKLQoGBAAEAAIZEgN8BBgaHiBBIHJlcXVpcmVk
IGZpZWxkIGlzIG5vdCBzZXQuCgoOCgcEAAQAAhkBEgN8BBIKDgoHBAAEAAIZAhIDfBUXCnwK
BgQABAACGhIEgAEEJBpsIFByb2plY3QgaWQsIHNjYW5jb25maWcgaWQsIHNjYW5ydW4gaWQs
IG9yIGZpbmRpbmcgaWQgYXJlIG5vdCBjb25zaXN0ZW50CiB3aXRoIGVhY2ggb3RoZXIgaW4g
cmVzb3VyY2UgbmFtZS4KCg8KBwQABAACGgESBIABBB4KDwoHBAAEAAIaAhIEgAEhIwpHCgYE
AAQAAhsSBIMBBB4aNyBUaGUgc2NhbiBiZWluZyByZXF1ZXN0ZWQgdG8gc3RhcnQgaXMgYWxy
ZWFkeSBydW5uaW5nLgoKDwoHBAAEAAIbARIEgwEEGAoPCgcEAAQAAhsCEgSDARsdCksKBgQA
BAACHBIEhgEEGho7IFRoZSBzY2FuIHRoYXQgd2FzIHJlcXVlc3RlZCB0byBiZSBzdG9wcGVk
IGlzIG5vdCBydW5uaW5nLgoKDwoHBAAEAAIcARIEhgEEFAoPCgcEAAQAAhwCEgSGARcZCk4K
BgQABAACHRIEiQEENRo+IE9uZSBvZiB0aGUgc2VlZCBVUkxzIGRvZXMgbm90IGJlbG9uZyB0
byB0aGUgY3VycmVudCBwcm9qZWN0LgoKDwoHBAAEAAIdARIEiQEELwoPCgcEAAQAAh0CEgSJ
ATI0CkgKBgQABAACHhIEjAEEHBo4IE9uZSBvZiB0aGUgc2VlZCBVUkxzIGlzIG1hbGZvcm1l
ZCAoY2FuIG5vdCBiZSBwYXJzZWQpLgoKDwoHBAAEAAIeARIEjAEEFgoPCgcEAAQAAh4CEgSM
ARkbClUKBgQABAACHxIEjwEEMRpFIE9uZSBvZiB0aGUgc2VlZCBVUkxzIGlzIG1hcHBlZCB0
byBhIG5vbi1yb3V0YWJsZSBJUCBhZGRyZXNzIGluIEROUy4KCg8KBwQABAACHwESBI8BBCsK
DwoHBAAEAAIfAhIEjwEuMApxCgYEAAQAAiASBJMBBC8aYSBPbmUgb2YgdGhlIHNlZWQgVVJM
cyBpcyBtYXBwZWQgdG8gYW4gSVAgYWRkcmVzcyB3aGljaCBpcyBub3QgcmVzZXJ2ZWQKIGZv
ciB0aGUgY3VycmVudCBwcm9qZWN0LgoKDwoHBAAEAAIgARIEkwEEKQoPCgcEAAQAAiACEgST
ASwuCkIKBgQABAACIRIElgEELhoyIE9uZSBvZiB0aGUgc2VlZCBVUkxzIGhhcyBvbi1yb3V0
YWJsZSBJUCBhZGRyZXNzLgoKDwoHBAAEAAIhARIElgEEKAoPCgcEAAQAAiECEgSWASstCmcK
BgQABAACIhIEmgEELBpXIE9uZSBvZiB0aGUgc2VlZCBVUkxzIGhhcyBhbiBJUCBhZGRyZXNz
IHRoYXQgaXMgbm90IHJlc2VydmVkCiBmb3IgdGhlIGN1cnJlbnQgcHJvamVjdC4KCg8KBwQA
BAACIgESBJoBBCYKDwoHBAAEAAIiAhIEmgEpKwpgCgYEAAQAAiMSBJ4BBCgaUCBUaGUgV2Vi
IFNlY3VyaXR5IFNjYW5uZXIgc2VydmljZSBhY2NvdW50IGlzIG5vdCBjb25maWd1cmVkIHVu
ZGVyIHRoZQogcHJvamVjdC4KCg8KBwQABAACIwESBJ4BBCIKDwoHBAAEAAIjAhIEngElJwpE
CgYEAAQAAiQSBKEBBBgaNCBBIHByb2plY3QgaGFzIHJlYWNoZWQgdGhlIG1heGltdW0gbnVt
YmVyIG9mIHNjYW5zLgoKDwoHBAAEAAIkARIEoQEEEgoPCgcEAAQAAiQCEgShARUXCkUKBgQA
BAACJRIEpAEEKBo1IFJlc29sdmluZyB0aGUgZGV0YWlscyBvZiB0aGUgY3VycmVudCBwcm9q
ZWN0IGZhaWxzLgoKDwoHBAAEAAIlARIEpAEEIgoPCgcEAAQAAiUCEgSkASUnCkoKBgQABAAC
JhIEpwEELho6IE9uZSBvciBtb3JlIGJsYWNrbGlzdCBwYXR0ZXJucyB3ZXJlIGluIHRoZSB3
cm9uZyBmb3JtYXQuCgoPCgcEAAQAAiYBEgSnAQQoCg8KBwQABAACJgISBKcBKy0KNwoGBAAE
AAInEgSqAQQcGicgVGhlIHN1cHBsaWVkIGZpbHRlciBpcyBub3Qgc3VwcG9ydGVkLgoKDwoH
BAAEAAInARIEqgEEFgoPCgcEAAQAAicCEgSqARkbCoEBCgYEAAQAAigSBK4BBCIacSBUaGUg
c3VwcGxpZWQgZmluZGluZyB0eXBlIGlzIG5vdCBzdXBwb3J0ZWQuIEZvciBleGFtcGxlLCB3
ZSBkbyBub3QKIHByb3ZpZGUgZmluZGluZ3Mgb2YgdGhlIGdpdmVuIGZpbmRpbmcgdHlwZS4K
Cg8KBwQABAACKAESBK4BBBwKDwoHBAAEAAIoAhIErgEfIQpWCgYEAAQAAikSBLEBBCAaRiBU
aGUgVVJMIHNjaGVtZSBvZiBvbmUgb3IgbW9yZSBvZiB0aGUgc3VwcGxpZWQgVVJMcyBpcyBu
b3Qgc3VwcG9ydGVkLgoKDwoHBAAEAAIpARIEsQEEGgoPCgcEAAQAAikCEgSxAR0fClMKBAQA
AgASBLUBAhAaRSBPdXRwdXQgb25seS4gSW5kaWNhdGVzIHRoZSByZWFzb24gY29kZSBmb3Ig
YSBjb25maWd1cmF0aW9uIGZhaWx1cmUuCgoNCgUEAAIABhIEtQECBgoNCgUEAAIAARIEtQEH
CwoNCgUEAAIAAxIEtQEODwr1AQoEBAACARIEuwECGBrmASBPdXRwdXQgb25seS4gSW5kaWNh
dGVzIHRoZSBmdWxsIG5hbWUgb2YgdGhlIFNjYW5Db25maWcgZmllbGQgdGhhdCB0cmlnZ2Vy
cyB0aGlzIGVycm9yLAogZm9yIGV4YW1wbGUgInNjYW5fY29uZmlnLm1heF9xcHMiLiBUaGlz
IGZpZWxkIGlzIHByb3ZpZGVkIGZvcgogdHJvdWJsZXNob290aW5nIHB1cnBvc2VzIG9ubHkg
YW5kIGl0cyBhY3R1YWwgdmFsdWUgY2FuIGNoYW5nZSBpbiB0aGUKIGZ1dHVyZS4KCg0KBQQA
AgEFEgS7AQIICg0KBQQAAgEBEgS7AQkTCg0KBQQAAgEDEgS7ARYXYgZwcm90bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError ===
    # Fields for ScanConfigError
    # Field: code Type: 14 (.google.cloud.websecurityscanner.v1.ScanConfigError.Code)
    # Field: field_name Type: 9 ()

# Enum: Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code
{
    package Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code;
    use constant {
        CODE_UNSPECIFIED => 0,
        OK => 0,
        INTERNAL_ERROR => 1,
        APPENGINE_API_BACKEND_ERROR => 2,
        APPENGINE_API_NOT_ACCESSIBLE => 3,
        APPENGINE_DEFAULT_HOST_MISSING => 4,
        CANNOT_USE_GOOGLE_COM_ACCOUNT => 6,
        CANNOT_USE_OWNER_ACCOUNT => 7,
        COMPUTE_API_BACKEND_ERROR => 8,
        COMPUTE_API_NOT_ACCESSIBLE => 9,
        CUSTOM_LOGIN_URL_DOES_NOT_BELONG_TO_CURRENT_PROJECT => 10,
        CUSTOM_LOGIN_URL_MALFORMED => 11,
        CUSTOM_LOGIN_URL_MAPPED_TO_NON_ROUTABLE_ADDRESS => 12,
        CUSTOM_LOGIN_URL_MAPPED_TO_UNRESERVED_ADDRESS => 13,
        CUSTOM_LOGIN_URL_HAS_NON_ROUTABLE_IP_ADDRESS => 14,
        CUSTOM_LOGIN_URL_HAS_UNRESERVED_IP_ADDRESS => 15,
        DUPLICATE_SCAN_NAME => 16,
        INVALID_FIELD_VALUE => 18,
        FAILED_TO_AUTHENTICATE_TO_TARGET => 19,
        FINDING_TYPE_UNSPECIFIED => 20,
        FORBIDDEN_TO_SCAN_COMPUTE => 21,
        FORBIDDEN_UPDATE_TO_MANAGED_SCAN => 43,
        MALFORMED_FILTER => 22,
        MALFORMED_RESOURCE_NAME => 23,
        PROJECT_INACTIVE => 24,
        REQUIRED_FIELD => 25,
        RESOURCE_NAME_INCONSISTENT => 26,
        SCAN_ALREADY_RUNNING => 27,
        SCAN_NOT_RUNNING => 28,
        SEED_URL_DOES_NOT_BELONG_TO_CURRENT_PROJECT => 29,
        SEED_URL_MALFORMED => 30,
        SEED_URL_MAPPED_TO_NON_ROUTABLE_ADDRESS => 31,
        SEED_URL_MAPPED_TO_UNRESERVED_ADDRESS => 32,
        SEED_URL_HAS_NON_ROUTABLE_IP_ADDRESS => 33,
        SEED_URL_HAS_UNRESERVED_IP_ADDRESS => 35,
        SERVICE_ACCOUNT_NOT_CONFIGURED => 36,
        TOO_MANY_SCANS => 37,
        UNABLE_TO_RESOLVE_PROJECT_INFO => 38,
        UNSUPPORTED_BLACKLIST_PATTERN_FORMAT => 39,
        UNSUPPORTED_FILTER => 40,
        UNSUPPORTED_FINDING_TYPE => 41,
        UNSUPPORTED_URL_SCHEME => 42,
    };
}
our $ScanConfigError_CODE_UNSPECIFIED = 0;
our $ScanConfigError_OK = 0;
our $ScanConfigError_INTERNAL_ERROR = 1;
our $ScanConfigError_APPENGINE_API_BACKEND_ERROR = 2;
our $ScanConfigError_APPENGINE_API_NOT_ACCESSIBLE = 3;
our $ScanConfigError_APPENGINE_DEFAULT_HOST_MISSING = 4;
our $ScanConfigError_CANNOT_USE_GOOGLE_COM_ACCOUNT = 6;
our $ScanConfigError_CANNOT_USE_OWNER_ACCOUNT = 7;
our $ScanConfigError_COMPUTE_API_BACKEND_ERROR = 8;
our $ScanConfigError_COMPUTE_API_NOT_ACCESSIBLE = 9;
our $ScanConfigError_CUSTOM_LOGIN_URL_DOES_NOT_BELONG_TO_CURRENT_PROJECT = 10;
our $ScanConfigError_CUSTOM_LOGIN_URL_MALFORMED = 11;
our $ScanConfigError_CUSTOM_LOGIN_URL_MAPPED_TO_NON_ROUTABLE_ADDRESS = 12;
our $ScanConfigError_CUSTOM_LOGIN_URL_MAPPED_TO_UNRESERVED_ADDRESS = 13;
our $ScanConfigError_CUSTOM_LOGIN_URL_HAS_NON_ROUTABLE_IP_ADDRESS = 14;
our $ScanConfigError_CUSTOM_LOGIN_URL_HAS_UNRESERVED_IP_ADDRESS = 15;
our $ScanConfigError_DUPLICATE_SCAN_NAME = 16;
our $ScanConfigError_INVALID_FIELD_VALUE = 18;
our $ScanConfigError_FAILED_TO_AUTHENTICATE_TO_TARGET = 19;
our $ScanConfigError_FINDING_TYPE_UNSPECIFIED = 20;
our $ScanConfigError_FORBIDDEN_TO_SCAN_COMPUTE = 21;
our $ScanConfigError_FORBIDDEN_UPDATE_TO_MANAGED_SCAN = 43;
our $ScanConfigError_MALFORMED_FILTER = 22;
our $ScanConfigError_MALFORMED_RESOURCE_NAME = 23;
our $ScanConfigError_PROJECT_INACTIVE = 24;
our $ScanConfigError_REQUIRED_FIELD = 25;
our $ScanConfigError_RESOURCE_NAME_INCONSISTENT = 26;
our $ScanConfigError_SCAN_ALREADY_RUNNING = 27;
our $ScanConfigError_SCAN_NOT_RUNNING = 28;
our $ScanConfigError_SEED_URL_DOES_NOT_BELONG_TO_CURRENT_PROJECT = 29;
our $ScanConfigError_SEED_URL_MALFORMED = 30;
our $ScanConfigError_SEED_URL_MAPPED_TO_NON_ROUTABLE_ADDRESS = 31;
our $ScanConfigError_SEED_URL_MAPPED_TO_UNRESERVED_ADDRESS = 32;
our $ScanConfigError_SEED_URL_HAS_NON_ROUTABLE_IP_ADDRESS = 33;
our $ScanConfigError_SEED_URL_HAS_UNRESERVED_IP_ADDRESS = 35;
our $ScanConfigError_SERVICE_ACCOUNT_NOT_CONFIGURED = 36;
our $ScanConfigError_TOO_MANY_SCANS = 37;
our $ScanConfigError_UNABLE_TO_RESOLVE_PROJECT_INFO = 38;
our $ScanConfigError_UNSUPPORTED_BLACKLIST_PATTERN_FORMAT = 39;
our $ScanConfigError_UNSUPPORTED_FILTER = 40;
our $ScanConfigError_UNSUPPORTED_FINDING_TYPE = 41;
our $ScanConfigError_UNSUPPORTED_URL_SCHEME = 42;

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Websecurityscanner::V1::ScanConfigError - Compiled Protocol Buffers messages for google/cloud/websecurityscanner/v1/scan_config_error.proto

=head1 SYNOPSIS

    use Google::Cloud::Websecurityscanner::V1::ScanConfigError;

    my $msg = Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError->new({
        code => $code,
        field_name => $field_name,
    });

    # Read or update a field
    my $val = $msg->code();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/websecurityscanner/v1/scan_config_error.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError

Defines a custom error message used by CreateScanConfig and UpdateScanConfig
APIs when scan configuration validation fails. It is also reported as part of
a ScanRunErrorTrace message if scan validation fails due to a scan
configuration error.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->code() >> / C<< $msg->code($value) >>

Type: C<Enum> (L<Google::Cloud::Websecurityscanner::V1::ScanConfigError::Code>)

Output only. Indicates the reason code for a configuration failure.

=item * C<< $msg->field_name() >> / C<< $msg->field_name($value) >>

Type: C<String>

Output only. Indicates the full name of the ScanConfig field that triggers this error,
for example "scan_config.max_qps". This field is provided for
troubleshooting purposes only and its actual value can change in the
future.

=back

=head3 Enum: Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code

Enum values are exposed as constants in C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code> (e.g. C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CODE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CODE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::OK> => C<0>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::INTERNAL_ERROR> => C<1>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::APPENGINE_API_BACKEND_ERROR> => C<2>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::APPENGINE_API_NOT_ACCESSIBLE> => C<3>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::APPENGINE_DEFAULT_HOST_MISSING> => C<4>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CANNOT_USE_GOOGLE_COM_ACCOUNT> => C<6>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CANNOT_USE_OWNER_ACCOUNT> => C<7>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::COMPUTE_API_BACKEND_ERROR> => C<8>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::COMPUTE_API_NOT_ACCESSIBLE> => C<9>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CUSTOM_LOGIN_URL_DOES_NOT_BELONG_TO_CURRENT_PROJECT> => C<10>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CUSTOM_LOGIN_URL_MALFORMED> => C<11>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CUSTOM_LOGIN_URL_MAPPED_TO_NON_ROUTABLE_ADDRESS> => C<12>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CUSTOM_LOGIN_URL_MAPPED_TO_UNRESERVED_ADDRESS> => C<13>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CUSTOM_LOGIN_URL_HAS_NON_ROUTABLE_IP_ADDRESS> => C<14>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::CUSTOM_LOGIN_URL_HAS_UNRESERVED_IP_ADDRESS> => C<15>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::DUPLICATE_SCAN_NAME> => C<16>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::INVALID_FIELD_VALUE> => C<18>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::FAILED_TO_AUTHENTICATE_TO_TARGET> => C<19>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::FINDING_TYPE_UNSPECIFIED> => C<20>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::FORBIDDEN_TO_SCAN_COMPUTE> => C<21>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::FORBIDDEN_UPDATE_TO_MANAGED_SCAN> => C<43>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::MALFORMED_FILTER> => C<22>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::MALFORMED_RESOURCE_NAME> => C<23>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::PROJECT_INACTIVE> => C<24>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::REQUIRED_FIELD> => C<25>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::RESOURCE_NAME_INCONSISTENT> => C<26>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SCAN_ALREADY_RUNNING> => C<27>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SCAN_NOT_RUNNING> => C<28>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SEED_URL_DOES_NOT_BELONG_TO_CURRENT_PROJECT> => C<29>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SEED_URL_MALFORMED> => C<30>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SEED_URL_MAPPED_TO_NON_ROUTABLE_ADDRESS> => C<31>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SEED_URL_MAPPED_TO_UNRESERVED_ADDRESS> => C<32>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SEED_URL_HAS_NON_ROUTABLE_IP_ADDRESS> => C<33>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SEED_URL_HAS_UNRESERVED_IP_ADDRESS> => C<35>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::SERVICE_ACCOUNT_NOT_CONFIGURED> => C<36>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::TOO_MANY_SCANS> => C<37>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::UNABLE_TO_RESOLVE_PROJECT_INFO> => C<38>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::UNSUPPORTED_BLACKLIST_PATTERN_FORMAT> => C<39>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::UNSUPPORTED_FILTER> => C<40>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::UNSUPPORTED_FINDING_TYPE> => C<41>

=item * C<Google::Cloud::Websecurityscanner::V1::ScanConfigError::ScanConfigError::Code::UNSUPPORTED_URL_SCHEME> => C<42>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Websecurityscanner::V1::ScanConfigError::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
