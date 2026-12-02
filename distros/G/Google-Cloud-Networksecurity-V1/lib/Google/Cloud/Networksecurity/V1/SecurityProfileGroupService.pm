package Google::Cloud::Networksecurity::V1::SecurityProfileGroupService;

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
    eval { require Google::Cloud::Networksecurity::V1::Common };
    eval { require Google::Cloud::Networksecurity::V1::SecurityProfileGroup };
    eval { require Google::Longrunning::Operations };
    eval { require Google::Protobuf::Empty };
    eval { require Google::Protobuf::FieldMask };
    my $descriptor_b64 = <<'EOF';
CkRnb29nbGUvY2xvdWQvbmV0d29ya3NlY3VyaXR5L3YxL3NlY3VyaXR5X3Byb2ZpbGVfZ3Jv
dXBfc2VydmljZS5wcm90bxIfZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MRocZ29v
Z2xlL2FwaS9hbm5vdGF0aW9ucy5wcm90bxoXZ29vZ2xlL2FwaS9jbGllbnQucHJvdG8aH2dv
b2dsZS9hcGkvZmllbGRfYmVoYXZpb3IucHJvdG8aGWdvb2dsZS9hcGkvcmVzb3VyY2UucHJv
dG8aLGdvb2dsZS9jbG91ZC9uZXR3b3Jrc2VjdXJpdHkvdjEvY29tbW9uLnByb3RvGjxnb29n
bGUvY2xvdWQvbmV0d29ya3NlY3VyaXR5L3YxL3NlY3VyaXR5X3Byb2ZpbGVfZ3JvdXAucHJv
dG8aI2dvb2dsZS9sb25ncnVubmluZy9vcGVyYXRpb25zLnByb3RvGhtnb29nbGUvcHJvdG9i
dWYvZW1wdHkucHJvdG8aIGdvb2dsZS9wcm90b2J1Zi9maWVsZF9tYXNrLnByb3RvIr0BCiBM
aXN0U2VjdXJpdHlQcm9maWxlR3JvdXBzUmVxdWVzdBJTCgZwYXJlbnQYASABKAlCO+BBAvpB
NRIzbmV0d29ya3NlY3VyaXR5Lmdvb2dsZWFwaXMuY29tL1NlY3VyaXR5UHJvZmlsZUdyb3Vw
UgZwYXJlbnQSIAoJcGFnZV9zaXplGAIgASgFQgPgQQFSCHBhZ2VTaXplEiIKCnBhZ2VfdG9r
ZW4YAyABKAlCA+BBAVIJcGFnZVRva2VuIroBCiFMaXN0U2VjdXJpdHlQcm9maWxlR3JvdXBz
UmVzcG9uc2USbQoXc2VjdXJpdHlfcHJvZmlsZV9ncm91cHMYASADKAsyNS5nb29nbGUuY2xv
dWQubmV0d29ya3NlY3VyaXR5LnYxLlNlY3VyaXR5UHJvZmlsZUdyb3VwUhVzZWN1cml0eVBy
b2ZpbGVHcm91cHMSJgoPbmV4dF9wYWdlX3Rva2VuGAIgASgJUg1uZXh0UGFnZVRva2VuInEK
HkdldFNlY3VyaXR5UHJvZmlsZUdyb3VwUmVxdWVzdBJPCgRuYW1lGAEgASgJQjvgQQL6QTUK
M25ldHdvcmtzZWN1cml0eS5nb29nbGVhcGlzLmNvbS9TZWN1cml0eVByb2ZpbGVHcm91cFIE
bmFtZSKqAgohQ3JlYXRlU2VjdXJpdHlQcm9maWxlR3JvdXBSZXF1ZXN0ElMKBnBhcmVudBgB
IAEoCUI74EEC+kE1EjNuZXR3b3Jrc2VjdXJpdHkuZ29vZ2xlYXBpcy5jb20vU2VjdXJpdHlQ
cm9maWxlR3JvdXBSBnBhcmVudBI+ChlzZWN1cml0eV9wcm9maWxlX2dyb3VwX2lkGAIgASgJ
QgPgQQJSFnNlY3VyaXR5UHJvZmlsZUdyb3VwSWQScAoWc2VjdXJpdHlfcHJvZmlsZV9ncm91
cBgDIAEoCzI1Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEuU2VjdXJpdHlQcm9m
aWxlR3JvdXBCA+BBAlIUc2VjdXJpdHlQcm9maWxlR3JvdXAi1wEKIVVwZGF0ZVNlY3VyaXR5
UHJvZmlsZUdyb3VwUmVxdWVzdBJACgt1cGRhdGVfbWFzaxgBIAEoCzIaLmdvb2dsZS5wcm90
b2J1Zi5GaWVsZE1hc2tCA+BBAlIKdXBkYXRlTWFzaxJwChZzZWN1cml0eV9wcm9maWxlX2dy
b3VwGAIgASgLMjUuZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5TZWN1cml0eVBy
b2ZpbGVHcm91cEID4EECUhRzZWN1cml0eVByb2ZpbGVHcm91cCKNAQohRGVsZXRlU2VjdXJp
dHlQcm9maWxlR3JvdXBSZXF1ZXN0Ek8KBG5hbWUYASABKAlCO+BBAvpBNQozbmV0d29ya3Nl
Y3VyaXR5Lmdvb2dsZWFwaXMuY29tL1NlY3VyaXR5UHJvZmlsZUdyb3VwUgRuYW1lEhcKBGV0
YWcYAiABKAlCA+BBAVIEZXRhZyKzAQobTGlzdFNlY3VyaXR5UHJvZmlsZXNSZXF1ZXN0Ek4K
BnBhcmVudBgBIAEoCUI24EEC+kEwEi5uZXR3b3Jrc2VjdXJpdHkuZ29vZ2xlYXBpcy5jb20v
U2VjdXJpdHlQcm9maWxlUgZwYXJlbnQSIAoJcGFnZV9zaXplGAIgASgFQgPgQQFSCHBhZ2VT
aXplEiIKCnBhZ2VfdG9rZW4YAyABKAlCA+BBAVIJcGFnZVRva2VuIqUBChxMaXN0U2VjdXJp
dHlQcm9maWxlc1Jlc3BvbnNlEl0KEXNlY3VyaXR5X3Byb2ZpbGVzGAEgAygLMjAuZ29vZ2xl
LmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5TZWN1cml0eVByb2ZpbGVSEHNlY3VyaXR5UHJv
ZmlsZXMSJgoPbmV4dF9wYWdlX3Rva2VuGAIgASgJUg1uZXh0UGFnZVRva2VuImcKGUdldFNl
Y3VyaXR5UHJvZmlsZVJlcXVlc3QSSgoEbmFtZRgBIAEoCUI24EEC+kEwCi5uZXR3b3Jrc2Vj
dXJpdHkuZ29vZ2xlYXBpcy5jb20vU2VjdXJpdHlQcm9maWxlUgRuYW1lIoUCChxDcmVhdGVT
ZWN1cml0eVByb2ZpbGVSZXF1ZXN0Ek4KBnBhcmVudBgBIAEoCUI24EEC+kEwEi5uZXR3b3Jr
c2VjdXJpdHkuZ29vZ2xlYXBpcy5jb20vU2VjdXJpdHlQcm9maWxlUgZwYXJlbnQSMwoTc2Vj
dXJpdHlfcHJvZmlsZV9pZBgCIAEoCUID4EECUhFzZWN1cml0eVByb2ZpbGVJZBJgChBzZWN1
cml0eV9wcm9maWxlGAMgASgLMjAuZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5T
ZWN1cml0eVByb2ZpbGVCA+BBAlIPc2VjdXJpdHlQcm9maWxlIsIBChxVcGRhdGVTZWN1cml0
eVByb2ZpbGVSZXF1ZXN0EkAKC3VwZGF0ZV9tYXNrGAEgASgLMhouZ29vZ2xlLnByb3RvYnVm
LkZpZWxkTWFza0ID4EECUgp1cGRhdGVNYXNrEmAKEHNlY3VyaXR5X3Byb2ZpbGUYAiABKAsy
MC5nb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLlNlY3VyaXR5UHJvZmlsZUID4EEC
Ug9zZWN1cml0eVByb2ZpbGUigwEKHERlbGV0ZVNlY3VyaXR5UHJvZmlsZVJlcXVlc3QSSgoE
bmFtZRgBIAEoCUI24EEC+kEwCi5uZXR3b3Jrc2VjdXJpdHkuZ29vZ2xlYXBpcy5jb20vU2Vj
dXJpdHlQcm9maWxlUgRuYW1lEhcKBGV0YWcYAiABKAlCA+BBAVIEZXRhZzLUFgobU2VjdXJp
dHlQcm9maWxlR3JvdXBTZXJ2aWNlEu4BChlMaXN0U2VjdXJpdHlQcm9maWxlR3JvdXBzEkEu
Z29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5MaXN0U2VjdXJpdHlQcm9maWxlR3Jv
dXBzUmVxdWVzdBpCLmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEuTGlzdFNlY3Vy
aXR5UHJvZmlsZUdyb3Vwc1Jlc3BvbnNlIkqC0+STAjsSOS92MS97cGFyZW50PXByb2plY3Rz
LyovbG9jYXRpb25zLyp9L3NlY3VyaXR5UHJvZmlsZUdyb3Vwc9pBBnBhcmVudBLbAQoXR2V0
U2VjdXJpdHlQcm9maWxlR3JvdXASPy5nb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYx
LkdldFNlY3VyaXR5UHJvZmlsZUdyb3VwUmVxdWVzdBo1Lmdvb2dsZS5jbG91ZC5uZXR3b3Jr
c2VjdXJpdHkudjEuU2VjdXJpdHlQcm9maWxlR3JvdXAiSILT5JMCOxI5L3YxL3tuYW1lPXBy
b2plY3RzLyovbG9jYXRpb25zLyovc2VjdXJpdHlQcm9maWxlR3JvdXBzLyp92kEEbmFtZRLh
AgoaQ3JlYXRlU2VjdXJpdHlQcm9maWxlR3JvdXASQi5nb29nbGUuY2xvdWQubmV0d29ya3Nl
Y3VyaXR5LnYxLkNyZWF0ZVNlY3VyaXR5UHJvZmlsZUdyb3VwUmVxdWVzdBodLmdvb2dsZS5s
b25ncnVubmluZy5PcGVyYXRpb24i3wGC0+STAlMiOS92MS97cGFyZW50PXByb2plY3RzLyov
bG9jYXRpb25zLyp9L3NlY3VyaXR5UHJvZmlsZUdyb3VwczoWc2VjdXJpdHlfcHJvZmlsZV9n
cm91cNpBN3BhcmVudCxzZWN1cml0eV9wcm9maWxlX2dyb3VwLHNlY3VyaXR5X3Byb2ZpbGVf
Z3JvdXBfaWTKQUkKFFNlY3VyaXR5UHJvZmlsZUdyb3VwEjFnb29nbGUuY2xvdWQubmV0d29y
a3NlY3VyaXR5LnYxLk9wZXJhdGlvbk1ldGFkYXRhEuMCChpVcGRhdGVTZWN1cml0eVByb2Zp
bGVHcm91cBJCLmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEuVXBkYXRlU2VjdXJp
dHlQcm9maWxlR3JvdXBSZXF1ZXN0Gh0uZ29vZ2xlLmxvbmdydW5uaW5nLk9wZXJhdGlvbiLh
AYLT5JMCajJQL3YxL3tzZWN1cml0eV9wcm9maWxlX2dyb3VwLm5hbWU9cHJvamVjdHMvKi9s
b2NhdGlvbnMvKi9zZWN1cml0eVByb2ZpbGVHcm91cHMvKn06FnNlY3VyaXR5X3Byb2ZpbGVf
Z3JvdXDaQSJzZWN1cml0eV9wcm9maWxlX2dyb3VwLHVwZGF0ZV9tYXNrykFJChRTZWN1cml0
eVByb2ZpbGVHcm91cBIxZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5PcGVyYXRp
b25NZXRhZGF0YRKXAgoaRGVsZXRlU2VjdXJpdHlQcm9maWxlR3JvdXASQi5nb29nbGUuY2xv
dWQubmV0d29ya3NlY3VyaXR5LnYxLkRlbGV0ZVNlY3VyaXR5UHJvZmlsZUdyb3VwUmVxdWVz
dBodLmdvb2dsZS5sb25ncnVubmluZy5PcGVyYXRpb24ilQGC0+STAjsqOS92MS97bmFtZT1w
cm9qZWN0cy8qL2xvY2F0aW9ucy8qL3NlY3VyaXR5UHJvZmlsZUdyb3Vwcy8qfdpBBG5hbWXK
QUoKFWdvb2dsZS5wcm90b2J1Zi5FbXB0eRIxZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0
eS52MS5PcGVyYXRpb25NZXRhZGF0YRLaAQoUTGlzdFNlY3VyaXR5UHJvZmlsZXMSPC5nb29n
bGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLkxpc3RTZWN1cml0eVByb2ZpbGVzUmVxdWVz
dBo9Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEuTGlzdFNlY3VyaXR5UHJvZmls
ZXNSZXNwb25zZSJFgtPkkwI2EjQvdjEve3BhcmVudD1wcm9qZWN0cy8qL2xvY2F0aW9ucy8q
fS9zZWN1cml0eVByb2ZpbGVz2kEGcGFyZW50EscBChJHZXRTZWN1cml0eVByb2ZpbGUSOi5n
b29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLkdldFNlY3VyaXR5UHJvZmlsZVJlcXVl
c3QaMC5nb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLlNlY3VyaXR5UHJvZmlsZSJD
gtPkkwI2EjQvdjEve25hbWU9cHJvamVjdHMvKi9sb2NhdGlvbnMvKi9zZWN1cml0eVByb2Zp
bGVzLyp92kEEbmFtZRK7AgoVQ3JlYXRlU2VjdXJpdHlQcm9maWxlEj0uZ29vZ2xlLmNsb3Vk
Lm5ldHdvcmtzZWN1cml0eS52MS5DcmVhdGVTZWN1cml0eVByb2ZpbGVSZXF1ZXN0Gh0uZ29v
Z2xlLmxvbmdydW5uaW5nLk9wZXJhdGlvbiLDAYLT5JMCSCI0L3YxL3twYXJlbnQ9cHJvamVj
dHMvKi9sb2NhdGlvbnMvKn0vc2VjdXJpdHlQcm9maWxlczoQc2VjdXJpdHlfcHJvZmlsZdpB
K3BhcmVudCxzZWN1cml0eV9wcm9maWxlLHNlY3VyaXR5X3Byb2ZpbGVfaWTKQUQKD1NlY3Vy
aXR5UHJvZmlsZRIxZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5PcGVyYXRpb25N
ZXRhZGF0YRK9AgoVVXBkYXRlU2VjdXJpdHlQcm9maWxlEj0uZ29vZ2xlLmNsb3VkLm5ldHdv
cmtzZWN1cml0eS52MS5VcGRhdGVTZWN1cml0eVByb2ZpbGVSZXF1ZXN0Gh0uZ29vZ2xlLmxv
bmdydW5uaW5nLk9wZXJhdGlvbiLFAYLT5JMCWTJFL3YxL3tzZWN1cml0eV9wcm9maWxlLm5h
bWU9cHJvamVjdHMvKi9sb2NhdGlvbnMvKi9zZWN1cml0eVByb2ZpbGVzLyp9OhBzZWN1cml0
eV9wcm9maWxl2kEcc2VjdXJpdHlfcHJvZmlsZSx1cGRhdGVfbWFza8pBRAoPU2VjdXJpdHlQ
cm9maWxlEjFnb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLk9wZXJhdGlvbk1ldGFk
YXRhEogCChVEZWxldGVTZWN1cml0eVByb2ZpbGUSPS5nb29nbGUuY2xvdWQubmV0d29ya3Nl
Y3VyaXR5LnYxLkRlbGV0ZVNlY3VyaXR5UHJvZmlsZVJlcXVlc3QaHS5nb29nbGUubG9uZ3J1
bm5pbmcuT3BlcmF0aW9uIpABgtPkkwI2KjQvdjEve25hbWU9cHJvamVjdHMvKi9sb2NhdGlv
bnMvKi9zZWN1cml0eVByb2ZpbGVzLyp92kEEbmFtZcpBSgoVZ29vZ2xlLnByb3RvYnVmLkVt
cHR5EjFnb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLk9wZXJhdGlvbk1ldGFkYXRh
GlLKQR5uZXR3b3Jrc2VjdXJpdHkuZ29vZ2xlYXBpcy5jb23SQS5odHRwczovL3d3dy5nb29n
bGVhcGlzLmNvbS9hdXRoL2Nsb3VkLXBsYXRmb3JtMpIXCidPcmdhbml6YXRpb25TZWN1cml0
eVByb2ZpbGVHcm91cFNlcnZpY2US8wEKGUxpc3RTZWN1cml0eVByb2ZpbGVHcm91cHMSQS5n
b29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLkxpc3RTZWN1cml0eVByb2ZpbGVHcm91
cHNSZXF1ZXN0GkIuZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5MaXN0U2VjdXJp
dHlQcm9maWxlR3JvdXBzUmVzcG9uc2UiT4LT5JMCQBI+L3YxL3twYXJlbnQ9b3JnYW5pemF0
aW9ucy8qL2xvY2F0aW9ucy8qfS9zZWN1cml0eVByb2ZpbGVHcm91cHPaQQZwYXJlbnQS4AEK
F0dldFNlY3VyaXR5UHJvZmlsZUdyb3VwEj8uZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0
eS52MS5HZXRTZWN1cml0eVByb2ZpbGVHcm91cFJlcXVlc3QaNS5nb29nbGUuY2xvdWQubmV0
d29ya3NlY3VyaXR5LnYxLlNlY3VyaXR5UHJvZmlsZUdyb3VwIk2C0+STAkASPi92MS97bmFt
ZT1vcmdhbml6YXRpb25zLyovbG9jYXRpb25zLyovc2VjdXJpdHlQcm9maWxlR3JvdXBzLyp9
2kEEbmFtZRLmAgoaQ3JlYXRlU2VjdXJpdHlQcm9maWxlR3JvdXASQi5nb29nbGUuY2xvdWQu
bmV0d29ya3NlY3VyaXR5LnYxLkNyZWF0ZVNlY3VyaXR5UHJvZmlsZUdyb3VwUmVxdWVzdBod
Lmdvb2dsZS5sb25ncnVubmluZy5PcGVyYXRpb24i5AGC0+STAlgiPi92MS97cGFyZW50PW9y
Z2FuaXphdGlvbnMvKi9sb2NhdGlvbnMvKn0vc2VjdXJpdHlQcm9maWxlR3JvdXBzOhZzZWN1
cml0eV9wcm9maWxlX2dyb3Vw2kE3cGFyZW50LHNlY3VyaXR5X3Byb2ZpbGVfZ3JvdXAsc2Vj
dXJpdHlfcHJvZmlsZV9ncm91cF9pZMpBSQoUU2VjdXJpdHlQcm9maWxlR3JvdXASMWdvb2ds
ZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEuT3BlcmF0aW9uTWV0YWRhdGES6AIKGlVwZGF0
ZVNlY3VyaXR5UHJvZmlsZUdyb3VwEkIuZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52
MS5VcGRhdGVTZWN1cml0eVByb2ZpbGVHcm91cFJlcXVlc3QaHS5nb29nbGUubG9uZ3J1bm5p
bmcuT3BlcmF0aW9uIuYBgtPkkwJvMlUvdjEve3NlY3VyaXR5X3Byb2ZpbGVfZ3JvdXAubmFt
ZT1vcmdhbml6YXRpb25zLyovbG9jYXRpb25zLyovc2VjdXJpdHlQcm9maWxlR3JvdXBzLyp9
OhZzZWN1cml0eV9wcm9maWxlX2dyb3Vw2kEic2VjdXJpdHlfcHJvZmlsZV9ncm91cCx1cGRh
dGVfbWFza8pBSQoUU2VjdXJpdHlQcm9maWxlR3JvdXASMWdvb2dsZS5jbG91ZC5uZXR3b3Jr
c2VjdXJpdHkudjEuT3BlcmF0aW9uTWV0YWRhdGESnAIKGkRlbGV0ZVNlY3VyaXR5UHJvZmls
ZUdyb3VwEkIuZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5EZWxldGVTZWN1cml0
eVByb2ZpbGVHcm91cFJlcXVlc3QaHS5nb29nbGUubG9uZ3J1bm5pbmcuT3BlcmF0aW9uIpoB
gtPkkwJAKj4vdjEve25hbWU9b3JnYW5pemF0aW9ucy8qL2xvY2F0aW9ucy8qL3NlY3VyaXR5
UHJvZmlsZUdyb3Vwcy8qfdpBBG5hbWXKQUoKFWdvb2dsZS5wcm90b2J1Zi5FbXB0eRIxZ29v
Z2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5PcGVyYXRpb25NZXRhZGF0YRLfAQoUTGlz
dFNlY3VyaXR5UHJvZmlsZXMSPC5nb29nbGUuY2xvdWQubmV0d29ya3NlY3VyaXR5LnYxLkxp
c3RTZWN1cml0eVByb2ZpbGVzUmVxdWVzdBo9Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJp
dHkudjEuTGlzdFNlY3VyaXR5UHJvZmlsZXNSZXNwb25zZSJKgtPkkwI7EjkvdjEve3BhcmVu
dD1vcmdhbml6YXRpb25zLyovbG9jYXRpb25zLyp9L3NlY3VyaXR5UHJvZmlsZXPaQQZwYXJl
bnQSzAEKEkdldFNlY3VyaXR5UHJvZmlsZRI6Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJp
dHkudjEuR2V0U2VjdXJpdHlQcm9maWxlUmVxdWVzdBowLmdvb2dsZS5jbG91ZC5uZXR3b3Jr
c2VjdXJpdHkudjEuU2VjdXJpdHlQcm9maWxlIkiC0+STAjsSOS92MS97bmFtZT1vcmdhbml6
YXRpb25zLyovbG9jYXRpb25zLyovc2VjdXJpdHlQcm9maWxlcy8qfdpBBG5hbWUSwAIKFUNy
ZWF0ZVNlY3VyaXR5UHJvZmlsZRI9Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEu
Q3JlYXRlU2VjdXJpdHlQcm9maWxlUmVxdWVzdBodLmdvb2dsZS5sb25ncnVubmluZy5PcGVy
YXRpb24iyAGC0+STAk0iOS92MS97cGFyZW50PW9yZ2FuaXphdGlvbnMvKi9sb2NhdGlvbnMv
Kn0vc2VjdXJpdHlQcm9maWxlczoQc2VjdXJpdHlfcHJvZmlsZdpBK3BhcmVudCxzZWN1cml0
eV9wcm9maWxlLHNlY3VyaXR5X3Byb2ZpbGVfaWTKQUQKD1NlY3VyaXR5UHJvZmlsZRIxZ29v
Z2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5PcGVyYXRpb25NZXRhZGF0YRLCAgoVVXBk
YXRlU2VjdXJpdHlQcm9maWxlEj0uZ29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5V
cGRhdGVTZWN1cml0eVByb2ZpbGVSZXF1ZXN0Gh0uZ29vZ2xlLmxvbmdydW5uaW5nLk9wZXJh
dGlvbiLKAYLT5JMCXjJKL3YxL3tzZWN1cml0eV9wcm9maWxlLm5hbWU9b3JnYW5pemF0aW9u
cy8qL2xvY2F0aW9ucy8qL3NlY3VyaXR5UHJvZmlsZXMvKn06EHNlY3VyaXR5X3Byb2ZpbGXa
QRxzZWN1cml0eV9wcm9maWxlLHVwZGF0ZV9tYXNrykFECg9TZWN1cml0eVByb2ZpbGUSMWdv
b2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEuT3BlcmF0aW9uTWV0YWRhdGESjQIKFURl
bGV0ZVNlY3VyaXR5UHJvZmlsZRI9Lmdvb2dsZS5jbG91ZC5uZXR3b3Jrc2VjdXJpdHkudjEu
RGVsZXRlU2VjdXJpdHlQcm9maWxlUmVxdWVzdBodLmdvb2dsZS5sb25ncnVubmluZy5PcGVy
YXRpb24ilQGC0+STAjsqOS92MS97bmFtZT1vcmdhbml6YXRpb25zLyovbG9jYXRpb25zLyov
c2VjdXJpdHlQcm9maWxlcy8qfdpBBG5hbWXKQUoKFWdvb2dsZS5wcm90b2J1Zi5FbXB0eRIx
Z29vZ2xlLmNsb3VkLm5ldHdvcmtzZWN1cml0eS52MS5PcGVyYXRpb25NZXRhZGF0YRpSykEe
bmV0d29ya3NlY3VyaXR5Lmdvb2dsZWFwaXMuY29t0kEuaHR0cHM6Ly93d3cuZ29vZ2xlYXBp
cy5jb20vYXV0aC9jbG91ZC1wbGF0Zm9ybUKBAgojY29tLmdvb2dsZS5jbG91ZC5uZXR3b3Jr
c2VjdXJpdHkudjFCIFNlY3VyaXR5UHJvZmlsZUdyb3VwU2VydmljZVByb3RvUAFaTWNsb3Vk
Lmdvb2dsZS5jb20vZ28vbmV0d29ya3NlY3VyaXR5L2FwaXYxL25ldHdvcmtzZWN1cml0eXBi
O25ldHdvcmtzZWN1cml0eXBiqgIfR29vZ2xlLkNsb3VkLk5ldHdvcmtTZWN1cml0eS5WMcoC
H0dvb2dsZVxDbG91ZFxOZXR3b3JrU2VjdXJpdHlcVjHqAiJHb29nbGU6OkNsb3VkOjpOZXR3
b3JrU2VjdXJpdHk6OlYxSt1iCgcSBQ4A4AMBCrwECgEMEgMOABIysQQgQ29weXJpZ2h0IDIw
MjYgR29vZ2xlIExMQwoKIExpY2Vuc2VkIHVuZGVyIHRoZSBBcGFjaGUgTGljZW5zZSwgVmVy
c2lvbiAyLjAgKHRoZSAiTGljZW5zZSIpOwogeW91IG1heSBub3QgdXNlIHRoaXMgZmlsZSBl
eGNlcHQgaW4gY29tcGxpYW5jZSB3aXRoIHRoZSBMaWNlbnNlLgogWW91IG1heSBvYnRhaW4g
YSBjb3B5IG9mIHRoZSBMaWNlbnNlIGF0CgogICAgIGh0dHA6Ly93d3cuYXBhY2hlLm9yZy9s
aWNlbnNlcy9MSUNFTlNFLTIuMAoKIFVubGVzcyByZXF1aXJlZCBieSBhcHBsaWNhYmxlIGxh
dyBvciBhZ3JlZWQgdG8gaW4gd3JpdGluZywgc29mdHdhcmUKIGRpc3RyaWJ1dGVkIHVuZGVy
IHRoZSBMaWNlbnNlIGlzIGRpc3RyaWJ1dGVkIG9uIGFuICJBUyBJUyIgQkFTSVMsCiBXSVRI
T1VUIFdBUlJBTlRJRVMgT1IgQ09ORElUSU9OUyBPRiBBTlkgS0lORCwgZWl0aGVyIGV4cHJl
c3Mgb3IgaW1wbGllZC4KIFNlZSB0aGUgTGljZW5zZSBmb3IgdGhlIHNwZWNpZmljIGxhbmd1
YWdlIGdvdmVybmluZyBwZXJtaXNzaW9ucyBhbmQKIGxpbWl0YXRpb25zIHVuZGVyIHRoZSBM
aWNlbnNlLgoKCAoBAhIDEAAoCgkKAgMAEgMSACYKCQoCAwESAxMAIQoJCgIDAhIDFAApCgkK
AgMDEgMVACMKCQoCAwQSAxYANgoJCgIDBRIDFwBGCgkKAgMGEgMYAC0KCQoCAwcSAxkAJQoJ
CgIDCBIDGgAqCggKAQgSAxwAPAoJCgIIJRIDHAA8CggKAQgSAx0AZAoJCgIICxIDHQBkCggK
AQgSAx4AIgoJCgIIChIDHgAiCggKAQgSAx8AQQoJCgIICBIDHwBBCggKAQgSAyAAPAoJCgII
ARIDIAA8CggKAQgSAyEAPAoJCgIIKRIDIQA8CggKAQgSAyIAOwoJCgIILRIDIgA7CnwKAgYA
EgUmAKEBARpvIFNlY3VyaXR5UHJvZmlsZUdyb3VwIGlzIGEgcmVzb3VyY2UgdGhhdCBkZWZp
bmVzIGFuIGFjdGlvbiBmb3Igc3BlY2lmaWMgdGhyZWF0CiBzaWduYXR1cmVzIG9yIHNldmVy
aXR5IGxldmVscy4KCgoKAwYAARIDJggjCgoKAwYAAxIDJwJGCgwKBQYAA5kIEgMnAkYKCwoD
BgADEgQoAik3Cg0KBQYAA5oIEgQoAik3CkwKBAYAAgASBCwCMgMaPiBMaXN0cyBTZWN1cml0
eVByb2ZpbGVHcm91cHMgaW4gYSBnaXZlbiBwcm9qZWN0IGFuZCBsb2NhdGlvbi4KCgwKBQYA
AgABEgMsBh8KDAoFBgACAAISAywgQAoMCgUGAAIAAxIDLQ8wCg0KBQYAAgAEEgQuBDAGChEK
CQYAAgAEsMq8IhIELgQwBgoMCgUGAAIABBIDMQQ0Cg8KCAYAAgAEmwgAEgMxBDQKPgoEBgAC
ARIENQI7AxowIEdldHMgZGV0YWlscyBvZiBhIHNpbmdsZSBTZWN1cml0eVByb2ZpbGVHcm91
cC4KCgwKBQYAAgEBEgM1Bh0KDAoFBgACAQISAzUePAoMCgUGAAIBAxIDNg8jCg0KBQYAAgEE
EgQ3BDkGChEKCQYAAgEEsMq8IhIENwQ5BgoMCgUGAAIBBBIDOgQyCg8KCAYAAgEEmwgAEgM6
BDIKUwoEBgACAhIEPgJKAxpFIENyZWF0ZXMgYSBuZXcgU2VjdXJpdHlQcm9maWxlR3JvdXAg
aW4gYSBnaXZlbiBwcm9qZWN0IGFuZCBsb2NhdGlvbi4KCgwKBQYAAgIBEgM+BiAKDAoFBgAC
AgISAz4hQgoMCgUGAAICAxIDPw8rCg0KBQYAAgIEEgRABEMGChEKCQYAAgIEsMq8IhIEQARD
BgoNCgUGAAICBBIERARFQgoQCggGAAICBJsIABIERARFQgoNCgUGAAICBBIERgRJBgoPCgcG
AAICBJkIEgRGBEkGCkgKBAYAAgMSBE0CWAMaOiBVcGRhdGVzIHRoZSBwYXJhbWV0ZXJzIG9m
IGEgc2luZ2xlIFNlY3VyaXR5UHJvZmlsZUdyb3VwLgoKDAoFBgACAwESA00GIAoMCgUGAAID
AhIDTSFCCgwKBQYAAgMDEgNODysKDQoFBgACAwQSBE8EUgYKEQoJBgACAwSwyrwiEgRPBFIG
CgwKBQYAAgMEEgNTBFAKDwoIBgACAwSbCAASA1MEUAoNCgUGAAIDBBIEVARXBgoPCgcGAAID
BJkIEgRUBFcGCjYKBAYAAgQSBFsCZQMaKCBEZWxldGVzIGEgc2luZ2xlIFNlY3VyaXR5UHJv
ZmlsZUdyb3VwLgoKDAoFBgACBAESA1sGIAoMCgUGAAIEAhIDWyFCCgwKBQYAAgQDEgNcDysK
DQoFBgACBAQSBF0EXwYKEQoJBgACBASwyrwiEgRdBF8GCgwKBQYAAgQEEgNgBDIKDwoIBgAC
BASbCAASA2AEMgoNCgUGAAIEBBIEYQRkBgoPCgcGAAIEBJkIEgRhBGQGCkcKBAYAAgUSBGgC
bgMaOSBMaXN0cyBTZWN1cml0eVByb2ZpbGVzIGluIGEgZ2l2ZW4gcHJvamVjdCBhbmQgbG9j
YXRpb24uCgoMCgUGAAIFARIDaAYaCgwKBQYAAgUCEgNoGzYKDAoFBgACBQMSA2kPKwoNCgUG
AAIFBBIEagRsBgoRCgkGAAIFBLDKvCISBGoEbAYKDAoFBgACBQQSA20ENAoPCggGAAIFBJsI
ABIDbQQ0CjkKBAYAAgYSBHECdgMaKyBHZXRzIGRldGFpbHMgb2YgYSBzaW5nbGUgU2VjdXJp
dHlQcm9maWxlLgoKDAoFBgACBgESA3EGGAoMCgUGAAIGAhIDcRkyCgwKBQYAAgYDEgNxPUwK
DQoFBgACBgQSBHIEdAYKEQoJBgACBgSwyrwiEgRyBHQGCgwKBQYAAgYEEgN1BDIKDwoIBgAC
BgSbCAASA3UEMgpPCgQGAAIHEgV5AoUBAxpAIENyZWF0ZXMgYSBuZXcgU2VjdXJpdHlQcm9m
aWxlIGluIGEgZ2l2ZW4gcHJvamVjdCBhbmQgbG9jYXRpb24uCgoMCgUGAAIHARIDeQYbCgwK
BQYAAgcCEgN5HDgKDAoFBgACBwMSA3oPKwoNCgUGAAIHBBIEewR+BgoRCgkGAAIHBLDKvCIS
BHsEfgYKDgoFBgACBwQSBX8EgAE2ChEKCAYAAgcEmwgAEgV/BIABNgoPCgUGAAIHBBIGgQEE
hAEGChEKBwYAAgcEmQgSBoEBBIQBBgpFCgQGAAIIEgaIAQKTAQMaNSBVcGRhdGVzIHRoZSBw
YXJhbWV0ZXJzIG9mIGEgc2luZ2xlIFNlY3VyaXR5UHJvZmlsZS4KCg0KBQYAAggBEgSIAQYb
Cg0KBQYAAggCEgSIARw4Cg0KBQYAAggDEgSJAQ8rCg8KBQYAAggEEgaKAQSNAQYKEwoJBgAC
CASwyrwiEgaKAQSNAQYKDQoFBgACCAQSBI4BBEoKEAoIBgACCASbCAASBI4BBEoKDwoFBgAC
CAQSBo8BBJIBBgoRCgcGAAIIBJkIEgaPAQSSAQYKMwoEBgACCRIGlgECoAEDGiMgRGVsZXRl
cyBhIHNpbmdsZSBTZWN1cml0eVByb2ZpbGUuCgoNCgUGAAIJARIElgEGGwoNCgUGAAIJAhIE
lgEcOAoNCgUGAAIJAxIElwEPKwoPCgUGAAIJBBIGmAEEmgEGChMKCQYAAgkEsMq8IhIGmAEE
mgEGCg0KBQYAAgkEEgSbAQQyChAKCAYAAgkEmwgAEgSbAQQyCg8KBQYAAgkEEgacAQSfAQYK
EQoHBgACCQSZCBIGnAEEnwEGClAKAgYBEgakAQCfAgEaQiBPcmdhbml6YXRpb24gU2VjdXJp
dHlQcm9maWxlR3JvdXAgaXMgY3JlYXRlZCB1bmRlciBvcmdhbml6YXRpb24uCgoLCgMGAQES
BKQBCC8KCwoDBgEDEgSlAQJGCg0KBQYBA5kIEgSlAQJGCg0KAwYBAxIGpgECpwE3Cg8KBQYB
A5oIEgamAQKnATcKUwoEBgECABIGqgECsAEDGkMgTGlzdHMgU2VjdXJpdHlQcm9maWxlR3Jv
dXBzIGluIGEgZ2l2ZW4gb3JnYW5pemF0aW9uIGFuZCBsb2NhdGlvbi4KCg0KBQYBAgABEgSq
AQYfCg0KBQYBAgACEgSqASBACg0KBQYBAgADEgSrAQ8wCg8KBQYBAgAEEgasAQSuAQYKEwoJ
BgECAASwyrwiEgasAQSuAQYKDQoFBgECAAQSBK8BBDQKEAoIBgECAASbCAASBK8BBDQKQAoE
BgECARIGswECuQEDGjAgR2V0cyBkZXRhaWxzIG9mIGEgc2luZ2xlIFNlY3VyaXR5UHJvZmls
ZUdyb3VwLgoKDQoFBgECAQESBLMBBh0KDQoFBgECAQISBLMBHjwKDQoFBgECAQMSBLQBDyMK
DwoFBgECAQQSBrUBBLcBBgoTCgkGAQIBBLDKvCISBrUBBLcBBgoNCgUGAQIBBBIEuAEEMgoQ
CggGAQIBBJsIABIEuAEEMgpaCgQGAQICEga8AQLIAQMaSiBDcmVhdGVzIGEgbmV3IFNlY3Vy
aXR5UHJvZmlsZUdyb3VwIGluIGEgZ2l2ZW4gb3JnYW5pemF0aW9uIGFuZCBsb2NhdGlvbi4K
Cg0KBQYBAgIBEgS8AQYgCg0KBQYBAgICEgS8ASFCCg0KBQYBAgIDEgS9AQ8rCg8KBQYBAgIE
Ega+AQTBAQYKEwoJBgECAgSwyrwiEga+AQTBAQYKDwoFBgECAgQSBsIBBMMBQgoSCggGAQIC
BJsIABIGwgEEwwFCCg8KBQYBAgIEEgbEAQTHAQYKEQoHBgECAgSZCBIGxAEExwEGCkoKBAYB
AgMSBssBAtYBAxo6IFVwZGF0ZXMgdGhlIHBhcmFtZXRlcnMgb2YgYSBzaW5nbGUgU2VjdXJp
dHlQcm9maWxlR3JvdXAuCgoNCgUGAQIDARIEywEGIAoNCgUGAQIDAhIEywEhQgoNCgUGAQID
AxIEzAEPKwoPCgUGAQIDBBIGzQEE0AEGChMKCQYBAgMEsMq8IhIGzQEE0AEGCg0KBQYBAgME
EgTRAQRQChAKCAYBAgMEmwgAEgTRAQRQCg8KBQYBAgMEEgbSAQTVAQYKEQoHBgECAwSZCBIG
0gEE1QEGCjgKBAYBAgQSBtkBAuMBAxooIERlbGV0ZXMgYSBzaW5nbGUgU2VjdXJpdHlQcm9m
aWxlR3JvdXAuCgoNCgUGAQIEARIE2QEGIAoNCgUGAQIEAhIE2QEhQgoNCgUGAQIEAxIE2gEP
KwoPCgUGAQIEBBIG2wEE3QEGChMKCQYBAgQEsMq8IhIG2wEE3QEGCg0KBQYBAgQEEgTeAQQy
ChAKCAYBAgQEmwgAEgTeAQQyCg8KBQYBAgQEEgbfAQTiAQYKEQoHBgECBASZCBIG3wEE4gEG
Ck4KBAYBAgUSBuYBAuwBAxo+IExpc3RzIFNlY3VyaXR5UHJvZmlsZXMgaW4gYSBnaXZlbiBv
cmdhbml6YXRpb24gYW5kIGxvY2F0aW9uLgoKDQoFBgECBQESBOYBBhoKDQoFBgECBQISBOYB
GzYKDQoFBgECBQMSBOcBDysKDwoFBgECBQQSBugBBOoBBgoTCgkGAQIFBLDKvCISBugBBOoB
BgoNCgUGAQIFBBIE6wEENAoQCggGAQIFBJsIABIE6wEENAo7CgQGAQIGEgbvAQL0AQMaKyBH
ZXRzIGRldGFpbHMgb2YgYSBzaW5nbGUgU2VjdXJpdHlQcm9maWxlLgoKDQoFBgECBgESBO8B
BhgKDQoFBgECBgISBO8BGTIKDQoFBgECBgMSBO8BPUwKDwoFBgECBgQSBvABBPIBBgoTCgkG
AQIGBLDKvCISBvABBPIBBgoNCgUGAQIGBBIE8wEEMgoQCggGAQIGBJsIABIE8wEEMgpVCgQG
AQIHEgb3AQKDAgMaRSBDcmVhdGVzIGEgbmV3IFNlY3VyaXR5UHJvZmlsZSBpbiBhIGdpdmVu
IG9yZ2FuaXphdGlvbiBhbmQgbG9jYXRpb24uCgoNCgUGAQIHARIE9wEGGwoNCgUGAQIHAhIE
9wEcOAoNCgUGAQIHAxIE+AEPKwoPCgUGAQIHBBIG+QEE/AEGChMKCQYBAgcEsMq8IhIG+QEE
/AEGCg8KBQYBAgcEEgb9AQT+ATYKEgoIBgECBwSbCAASBv0BBP4BNgoPCgUGAQIHBBIG/wEE
ggIGChEKBwYBAgcEmQgSBv8BBIICBgpFCgQGAQIIEgaGAgKRAgMaNSBVcGRhdGVzIHRoZSBw
YXJhbWV0ZXJzIG9mIGEgc2luZ2xlIFNlY3VyaXR5UHJvZmlsZS4KCg0KBQYBAggBEgSGAgYb
Cg0KBQYBAggCEgSGAhw4Cg0KBQYBAggDEgSHAg8rCg8KBQYBAggEEgaIAgSLAgYKEwoJBgEC
CASwyrwiEgaIAgSLAgYKDQoFBgECCAQSBIwCBEoKEAoIBgECCASbCAASBIwCBEoKDwoFBgEC
CAQSBo0CBJACBgoRCgcGAQIIBJkIEgaNAgSQAgYKMwoEBgECCRIGlAICngIDGiMgRGVsZXRl
cyBhIHNpbmdsZSBTZWN1cml0eVByb2ZpbGUuCgoNCgUGAQIJARIElAIGGwoNCgUGAQIJAhIE
lAIcOAoNCgUGAQIJAxIElQIPKwoPCgUGAQIJBBIGlgIEmAIGChMKCQYBAgkEsMq8IhIGlgIE
mAIGCg0KBQYBAgkEEgSZAgQyChAKCAYBAgkEmwgAEgSZAgQyCg8KBQYBAgkEEgaaAgSdAgYK
EQoHBgECCQSZCBIGmgIEnQIGCkcKAgQAEgaiAgC1AgEaOSBSZXF1ZXN0IHVzZWQgd2l0aCB0
aGUgTGlzdFNlY3VyaXR5UHJvZmlsZUdyb3VwcyBtZXRob2QuCgoLCgMEAAESBKICCCgKxwEK
BAQAAgASBqYCAqsCBBq2ASBSZXF1aXJlZC4gVGhlIHByb2plY3Qgb3Igb3JnYW5pemF0aW9u
IGFuZCBsb2NhdGlvbiBmcm9tIHdoaWNoIHRoZQogU2VjdXJpdHlQcm9maWxlR3JvdXBzIHNo
b3VsZCBiZSBsaXN0ZWQsIHNwZWNpZmllZCBpbiB0aGUgZm9ybWF0CiBgcHJvamVjdHN8b3Jn
YW5pemF0aW9ucy8qL2xvY2F0aW9ucy97bG9jYXRpb259YC4KCg0KBQQAAgAFEgSmAgIICg0K
BQQAAgABEgSmAgkPCg0KBQQAAgADEgSmAhITCg8KBQQAAgAIEgamAhSrAgMKEAoIBAACAAic
CAASBKcCBCoKEQoHBAACAAifCBIGqAIEqgIFClUKBAQAAgESBK4CAj8aRyBPcHRpb25hbC4g
TWF4aW11bSBudW1iZXIgb2YgU2VjdXJpdHlQcm9maWxlR3JvdXBzIHRvIHJldHVybiBwZXIg
Y2FsbC4KCg0KBQQAAgEFEgSuAgIHCg0KBQQAAgEBEgSuAggRCg0KBQQAAgEDEgSuAhQVCg0K
BQQAAgEIEgSuAhY+ChAKCAQAAgEInAgAEgSuAhc9CuwBCgQEAAICEgS0AgJBGt0BIE9wdGlv
bmFsLiBUaGUgdmFsdWUgcmV0dXJuZWQgYnkgdGhlIGxhc3QKIGBMaXN0U2VjdXJpdHlQcm9m
aWxlR3JvdXBzUmVzcG9uc2VgIEluZGljYXRlcyB0aGF0IHRoaXMgaXMgYQogY29udGludWF0
aW9uIG9mIGEgcHJpb3IgYExpc3RTZWN1cml0eVByb2ZpbGVHcm91cHNgIGNhbGwsIGFuZAog
dGhhdCB0aGUgc3lzdGVtIHNob3VsZCByZXR1cm4gdGhlIG5leHQgcGFnZSBvZiBkYXRhLgoK
DQoFBAACAgUSBLQCAggKDQoFBAACAgESBLQCCRMKDQoFBAACAgMSBLQCFhcKDQoFBAACAggS
BLQCGEAKEAoIBAACAgicCAASBLQCGT8KSgoCBAESBrgCAMACARo8IFJlc3BvbnNlIHJldHVy
bmVkIGJ5IHRoZSBMaXN0U2VjdXJpdHlQcm9maWxlR3JvdXBzIG1ldGhvZC4KCgsKAwQBARIE
uAIIKQo4CgQEAQIAEgS6AgI8GiogTGlzdCBvZiBTZWN1cml0eVByb2ZpbGVHcm91cHMgcmVz
b3VyY2VzLgoKDQoFBAECAAQSBLoCAgoKDQoFBAECAAYSBLoCCx8KDQoFBAECAAESBLoCIDcK
DQoFBAECAAMSBLoCOjsK6QEKBAQBAgESBL8CAh0a2gEgSWYgdGhlcmUgbWlnaHQgYmUgbW9y
ZSByZXN1bHRzIHRoYW4gdGhvc2UgYXBwZWFyaW5nIGluIHRoaXMgcmVzcG9uc2UsIHRoZW4K
IGBuZXh0X3BhZ2VfdG9rZW5gIGlzIGluY2x1ZGVkLiBUbyBnZXQgdGhlIG5leHQgc2V0IG9m
IHJlc3VsdHMsIGNhbGwgdGhpcwogbWV0aG9kIGFnYWluIHVzaW5nIHRoZSB2YWx1ZSBvZiBg
bmV4dF9wYWdlX3Rva2VuYCBhcyBgcGFnZV90b2tlbmAuCgoNCgUEAQIBBRIEvwICCAoNCgUE
AQIBARIEvwIJGAoNCgUEAQIBAxIEvwIbHApDCgIEAhIGwwIAzAIBGjUgUmVxdWVzdCB1c2Vk
IGJ5IHRoZSBHZXRTZWN1cml0eVByb2ZpbGVHcm91cCBtZXRob2QuCgoLCgMEAgESBMMCCCYK
vgEKBAQCAgASBsYCAssCBBqtASBSZXF1aXJlZC4gQSBuYW1lIG9mIHRoZSBTZWN1cml0eVBy
b2ZpbGVHcm91cCB0byBnZXQuIE11c3QgYmUgaW4gdGhlIGZvcm1hdAogYHByb2plY3RzfG9y
Z2FuaXphdGlvbnMvKi9sb2NhdGlvbnMve2xvY2F0aW9ufS9zZWN1cml0eVByb2ZpbGVHcm91
cHMve3NlY3VyaXR5X3Byb2ZpbGVfZ3JvdXB9YC4KCg0KBQQCAgAFEgTGAgIICg0KBQQCAgAB
EgTGAgkNCg0KBQQCAgADEgTGAhARCg8KBQQCAgAIEgbGAhLLAgMKEAoIBAICAAicCAASBMcC
BCoKEQoHBAICAAifCBIGyAIEygIFCkYKAgQDEgbPAgDiAgEaOCBSZXF1ZXN0IHVzZWQgYnkg
dGhlIENyZWF0ZVNlY3VyaXR5UHJvZmlsZUdyb3VwIG1ldGhvZC4KCgsKAwQDARIEzwIIKQqV
AQoEBAMCABIG0gIC1wIEGoQBIFJlcXVpcmVkLiBUaGUgcGFyZW50IHJlc291cmNlIG9mIHRo
ZSBTZWN1cml0eVByb2ZpbGVHcm91cC4gTXVzdCBiZSBpbiB0aGUKIGZvcm1hdCBgcHJvamVj
dHN8b3JnYW5pemF0aW9ucy8qL2xvY2F0aW9ucy97bG9jYXRpb259YC4KCg0KBQQDAgAFEgTS
AgIICg0KBQQDAgABEgTSAgkPCg0KBQQDAgADEgTSAhITCg8KBQQDAgAIEgbSAhTXAgMKEAoI
BAMCAAicCAASBNMCBCoKEQoHBAMCAAifCBIG1AIE1gIFCocCCgQEAwIBEgTdAgJQGvgBIFJl
cXVpcmVkLiBTaG9ydCBuYW1lIG9mIHRoZSBTZWN1cml0eVByb2ZpbGVHcm91cCByZXNvdXJj
ZSB0byBiZSBjcmVhdGVkLgogVGhpcyB2YWx1ZSBzaG91bGQgYmUgMS02MyBjaGFyYWN0ZXJz
IGxvbmcsIGNvbnRhaW5pbmcgb25seQogbGV0dGVycywgbnVtYmVycywgaHlwaGVucywgYW5k
IHVuZGVyc2NvcmVzLCBhbmQgc2hvdWxkIG5vdCBzdGFydAogd2l0aCBhIG51bWJlci4gRS5n
LiAic2VjdXJpdHlfcHJvZmlsZV9ncm91cDEiLgoKDQoFBAMCAQUSBN0CAggKDQoFBAMCAQES
BN0CCSIKDQoFBAMCAQMSBN0CJSYKDQoFBAMCAQgSBN0CJ08KEAoIBAMCAQicCAASBN0CKE4K
SAoEBAMCAhIG4AIC4QIvGjggUmVxdWlyZWQuIFNlY3VyaXR5UHJvZmlsZUdyb3VwIHJlc291
cmNlIHRvIGJlIGNyZWF0ZWQuCgoNCgUEAwICBhIE4AICFgoNCgUEAwICARIE4AIXLQoNCgUE
AwICAxIE4AIwMQoNCgUEAwICCBIE4QIGLgoQCggEAwICCJwIABIE4QIHLQpGCgIEBBIG5QIA
8AIBGjggUmVxdWVzdCB1c2VkIGJ5IHRoZSBVcGRhdGVTZWN1cml0eVByb2ZpbGVHcm91cCBt
ZXRob2QuCgoLCgMEBAESBOUCCCkKnAIKBAQEAgASBuoCAusCLxqLAiBSZXF1aXJlZC4gRmll
bGQgbWFzayBpcyB1c2VkIHRvIHNwZWNpZnkgdGhlIGZpZWxkcyB0byBiZSBvdmVyd3JpdHRl
biBpbiB0aGUKIFNlY3VyaXR5UHJvZmlsZUdyb3VwIHJlc291cmNlIGJ5IHRoZSB1cGRhdGUu
CiBUaGUgZmllbGRzIHNwZWNpZmllZCBpbiB0aGUgdXBkYXRlX21hc2sgYXJlIHJlbGF0aXZl
IHRvIHRoZSByZXNvdXJjZSwgbm90CiB0aGUgZnVsbCByZXF1ZXN0LiBBIGZpZWxkIHdpbGwg
YmUgb3ZlcndyaXR0ZW4gaWYgaXQgaXMgaW4gdGhlIG1hc2suCgoNCgUEBAIABhIE6gICGwoN
CgUEBAIAARIE6gIcJwoNCgUEBAIAAxIE6gIqKwoNCgUEBAIACBIE6wIGLgoQCggEBAIACJwI
ABIE6wIHLQpCCgQEBAIBEgbuAgLvAi8aMiBSZXF1aXJlZC4gVXBkYXRlZCBTZWN1cml0eVBy
b2ZpbGVHcm91cCByZXNvdXJjZS4KCg0KBQQEAgEGEgTuAgIWCg0KBQQEAgEBEgTuAhctCg0K
BQQEAgEDEgTuAjAxCg0KBQQEAgEIEgTvAgYuChAKCAQEAgEInAgAEgTvAgctCkYKAgQFEgbz
AgCBAwEaOCBSZXF1ZXN0IHVzZWQgYnkgdGhlIERlbGV0ZVNlY3VyaXR5UHJvZmlsZUdyb3Vw
IG1ldGhvZC4KCgsKAwQFARIE8wIIKQrCAQoEBAUCABIG9wIC/AIEGrEBIFJlcXVpcmVkLiBB
IG5hbWUgb2YgdGhlIFNlY3VyaXR5UHJvZmlsZUdyb3VwIHRvIGRlbGV0ZS4gTXVzdCBiZSBp
biB0aGUKIGZvcm1hdAogYHByb2plY3RzfG9yZ2FuaXphdGlvbnMvKi9sb2NhdGlvbnMve2xv
Y2F0aW9ufS9zZWN1cml0eVByb2ZpbGVHcm91cHMve3NlY3VyaXR5X3Byb2ZpbGVfZ3JvdXB9
YC4KCg0KBQQFAgAFEgT3AgIICg0KBQQFAgABEgT3AgkNCg0KBQQFAgADEgT3AhARCg8KBQQF
AgAIEgb3AhL8AgMKEAoIBAUCAAicCAASBPgCBCoKEQoHBAUCAAifCBIG+QIE+wIFCnAKBAQF
AgESBIADAjsaYiBPcHRpb25hbC4gSWYgY2xpZW50IHByb3ZpZGVkIGV0YWcgaXMgb3V0IG9m
IGRhdGUsIGRlbGV0ZSB3aWxsIHJldHVybgogRkFJTEVEX1BSRUNPTkRJVElPTiBlcnJvci4K
Cg0KBQQFAgEFEgSAAwIICg0KBQQFAgEBEgSAAwkNCg0KBQQFAgEDEgSAAxARCg0KBQQFAgEI
EgSAAxI6ChAKCAQFAgEInAgAEgSAAxM5CkIKAgQGEgaEAwCXAwEaNCBSZXF1ZXN0IHVzZWQg
d2l0aCB0aGUgTGlzdFNlY3VyaXR5UHJvZmlsZXMgbWV0aG9kLgoKCwoDBAYBEgSEAwgjCsIB
CgQEBgIAEgaIAwKNAwQasQEgUmVxdWlyZWQuIFRoZSBwcm9qZWN0IG9yIG9yZ2FuaXphdGlv
biBhbmQgbG9jYXRpb24gZnJvbSB3aGljaCB0aGUKIFNlY3VyaXR5UHJvZmlsZXMgc2hvdWxk
IGJlIGxpc3RlZCwgc3BlY2lmaWVkIGluIHRoZSBmb3JtYXQKIGBwcm9qZWN0c3xvcmdhbml6
YXRpb25zLyovbG9jYXRpb25zL3tsb2NhdGlvbn1gLgoKDQoFBAYCAAUSBIgDAggKDQoFBAYC
AAESBIgDCQ8KDQoFBAYCAAMSBIgDEhMKDwoFBAYCAAgSBogDFI0DAwoQCggEBgIACJwIABIE
iQMEKgoRCgcEBgIACJ8IEgaKAwSMAwUKUAoEBAYCARIEkAMCPxpCIE9wdGlvbmFsLiBNYXhp
bXVtIG51bWJlciBvZiBTZWN1cml0eVByb2ZpbGVzIHRvIHJldHVybiBwZXIgY2FsbC4KCg0K
BQQGAgEFEgSQAwIHCg0KBQQGAgEBEgSQAwgRCg0KBQQGAgEDEgSQAxQVCg0KBQQGAgEIEgSQ
AxY+ChAKCAQGAgEInAgAEgSQAxc9CuIBCgQEBgICEgSWAwJBGtMBIE9wdGlvbmFsLiBUaGUg
dmFsdWUgcmV0dXJuZWQgYnkgdGhlIGxhc3QKIGBMaXN0U2VjdXJpdHlQcm9maWxlc1Jlc3Bv
bnNlYCBJbmRpY2F0ZXMgdGhhdCB0aGlzIGlzIGEgY29udGludWF0aW9uIG9mIGEKIHByaW9y
IGBMaXN0U2VjdXJpdHlQcm9maWxlc2AgY2FsbCwgYW5kIHRoYXQgdGhlIHN5c3RlbSBzaG91
bGQgcmV0dXJuIHRoZQogbmV4dCBwYWdlIG9mIGRhdGEuCgoNCgUEBgICBRIElgMCCAoNCgUE
BgICARIElgMJEwoNCgUEBgICAxIElgMWFwoNCgUEBgICCBIElgMYQAoQCggEBgICCJwIABIE
lgMZPwpFCgIEBxIGmgMAogMBGjcgUmVzcG9uc2UgcmV0dXJuZWQgYnkgdGhlIExpc3RTZWN1
cml0eVByb2ZpbGVzIG1ldGhvZC4KCgsKAwQHARIEmgMIJAoyCgQEBwIAEgScAwIxGiQgTGlz
dCBvZiBTZWN1cml0eVByb2ZpbGUgcmVzb3VyY2VzLgoKDQoFBAcCAAQSBJwDAgoKDQoFBAcC
AAYSBJwDCxoKDQoFBAcCAAESBJwDGywKDQoFBAcCAAMSBJwDLzAK6QEKBAQHAgESBKEDAh0a
2gEgSWYgdGhlcmUgbWlnaHQgYmUgbW9yZSByZXN1bHRzIHRoYW4gdGhvc2UgYXBwZWFyaW5n
IGluIHRoaXMgcmVzcG9uc2UsIHRoZW4KIGBuZXh0X3BhZ2VfdG9rZW5gIGlzIGluY2x1ZGVk
LiBUbyBnZXQgdGhlIG5leHQgc2V0IG9mIHJlc3VsdHMsIGNhbGwgdGhpcwogbWV0aG9kIGFn
YWluIHVzaW5nIHRoZSB2YWx1ZSBvZiBgbmV4dF9wYWdlX3Rva2VuYCBhcyBgcGFnZV90b2tl
bmAuCgoNCgUEBwIBBRIEoQMCCAoNCgUEBwIBARIEoQMJGAoNCgUEBwIBAxIEoQMbHAo+CgIE
CBIGpQMArgMBGjAgUmVxdWVzdCB1c2VkIGJ5IHRoZSBHZXRTZWN1cml0eVByb2ZpbGUgbWV0
aG9kLgoKCwoDBAgBEgSlAwghCrEBCgQECAIAEgaoAwKtAwQaoAEgUmVxdWlyZWQuIEEgbmFt
ZSBvZiB0aGUgU2VjdXJpdHlQcm9maWxlIHRvIGdldC4gTXVzdCBiZSBpbiB0aGUgZm9ybWF0
CiBgcHJvamVjdHN8b3JnYW5pemF0aW9ucy8qL2xvY2F0aW9ucy97bG9jYXRpb259L3NlY3Vy
aXR5UHJvZmlsZXMve3NlY3VyaXR5X3Byb2ZpbGVfaWR9YC4KCg0KBQQIAgAFEgSoAwIICg0K
BQQIAgABEgSoAwkNCg0KBQQIAgADEgSoAxARCg8KBQQIAgAIEgaoAxKtAwMKEAoIBAgCAAic
CAASBKkDBCoKEQoHBAgCAAifCBIGqgMErAMFCkEKAgQJEgaxAwDDAwEaMyBSZXF1ZXN0IHVz
ZWQgYnkgdGhlIENyZWF0ZVNlY3VyaXR5UHJvZmlsZSBtZXRob2QuCgoLCgMECQESBLEDCCQK
jwEKBAQJAgASBrQDArkDBBp/IFJlcXVpcmVkLiBUaGUgcGFyZW50IHJlc291cmNlIG9mIHRo
ZSBTZWN1cml0eVByb2ZpbGUuIE11c3QgYmUgaW4gdGhlIGZvcm1hdAogYHByb2plY3RzfG9y
Z2FuaXphdGlvbnMvKi9sb2NhdGlvbnMve2xvY2F0aW9ufWAuCgoNCgUECQIABRIEtAMCCAoN
CgUECQIAARIEtAMJDwoNCgUECQIAAxIEtAMSEwoPCgUECQIACBIGtAMUuQMDChAKCAQJAgAI
nAgAEgS1AwQqChEKBwQJAgAInwgSBrYDBLgDBQr8AQoEBAkCARIEvwMCShrtASBSZXF1aXJl
ZC4gU2hvcnQgbmFtZSBvZiB0aGUgU2VjdXJpdHlQcm9maWxlIHJlc291cmNlIHRvIGJlIGNy
ZWF0ZWQuIFRoaXMKIHZhbHVlIHNob3VsZCBiZSAxLTYzIGNoYXJhY3RlcnMgbG9uZywgY29u
dGFpbmluZyBvbmx5IGxldHRlcnMsIG51bWJlcnMsCiBoeXBoZW5zLCBhbmQgdW5kZXJzY29y
ZXMsIGFuZCBzaG91bGQgbm90IHN0YXJ0IHdpdGggYSBudW1iZXIuIEUuZy4KICJzZWN1cml0
eV9wcm9maWxlMSIuCgoNCgUECQIBBRIEvwMCCAoNCgUECQIBARIEvwMJHAoNCgUECQIBAxIE
vwMfIAoNCgUECQIBCBIEvwMhSQoQCggECQIBCJwIABIEvwMiSApBCgQECQICEgTCAwJQGjMg
UmVxdWlyZWQuIFNlY3VyaXR5UHJvZmlsZSByZXNvdXJjZSB0byBiZSBjcmVhdGVkLgoKDQoF
BAkCAgYSBMIDAhEKDQoFBAkCAgESBMIDEiIKDQoFBAkCAgMSBMIDJSYKDQoFBAkCAggSBMID
J08KEAoIBAkCAgicCAASBMIDKE4KQQoCBAoSBsYDANADARozIFJlcXVlc3QgdXNlZCBieSB0
aGUgVXBkYXRlU2VjdXJpdHlQcm9maWxlIG1ldGhvZC4KCgsKAwQKARIExgMIJAqXAgoEBAoC
ABIGywMCzAMvGoYCIFJlcXVpcmVkLiBGaWVsZCBtYXNrIGlzIHVzZWQgdG8gc3BlY2lmeSB0
aGUgZmllbGRzIHRvIGJlIG92ZXJ3cml0dGVuIGluIHRoZQogU2VjdXJpdHlQcm9maWxlIHJl
c291cmNlIGJ5IHRoZSB1cGRhdGUuCiBUaGUgZmllbGRzIHNwZWNpZmllZCBpbiB0aGUgdXBk
YXRlX21hc2sgYXJlIHJlbGF0aXZlIHRvIHRoZSByZXNvdXJjZSwgbm90CiB0aGUgZnVsbCBy
ZXF1ZXN0LiBBIGZpZWxkIHdpbGwgYmUgb3ZlcndyaXR0ZW4gaWYgaXQgaXMgaW4gdGhlIG1h
c2suCgoNCgUECgIABhIEywMCGwoNCgUECgIAARIEywMcJwoNCgUECgIAAxIEywMqKwoNCgUE
CgIACBIEzAMGLgoQCggECgIACJwIABIEzAMHLQo7CgQECgIBEgTPAwJQGi0gUmVxdWlyZWQu
IFVwZGF0ZWQgU2VjdXJpdHlQcm9maWxlIHJlc291cmNlLgoKDQoFBAoCAQYSBM8DAhEKDQoF
BAoCAQESBM8DEiIKDQoFBAoCAQMSBM8DJSYKDQoFBAoCAQgSBM8DJ08KEAoIBAoCAQicCAAS
BM8DKE4KQQoCBAsSBtMDAOADARozIFJlcXVlc3QgdXNlZCBieSB0aGUgRGVsZXRlU2VjdXJp
dHlQcm9maWxlIG1ldGhvZC4KCgsKAwQLARIE0wMIJAq0AQoEBAsCABIG1gMC2wMEGqMBIFJl
cXVpcmVkLiBBIG5hbWUgb2YgdGhlIFNlY3VyaXR5UHJvZmlsZSB0byBkZWxldGUuIE11c3Qg
YmUgaW4gdGhlIGZvcm1hdAogYHByb2plY3RzfG9yZ2FuaXphdGlvbnMvKi9sb2NhdGlvbnMv
e2xvY2F0aW9ufS9zZWN1cml0eVByb2ZpbGVzL3tzZWN1cml0eV9wcm9maWxlX2lkfWAuCgoN
CgUECwIABRIE1gMCCAoNCgUECwIAARIE1gMJDQoNCgUECwIAAxIE1gMQEQoPCgUECwIACBIG
1gMS2wMDChAKCAQLAgAInAgAEgTXAwQqChEKBwQLAgAInwgSBtgDBNoDBQpwCgQECwIBEgTf
AwI7GmIgT3B0aW9uYWwuIElmIGNsaWVudCBwcm92aWRlZCBldGFnIGlzIG91dCBvZiBkYXRl
LCBkZWxldGUgd2lsbCByZXR1cm4KIEZBSUxFRF9QUkVDT05ESVRJT04gZXJyb3IuCgoNCgUE
CwIBBRIE3wMCCAoNCgUECwIBARIE3wMJDQoNCgUECwIBAxIE3wMQEQoNCgUECwIBCBIE3wMS
OgoQCggECwIBCJwIABIE3wMTOWIGcHJvdG8z
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsRequest ===
    # Fields for ListSecurityProfileGroupsRequest
    # Field: parent Type: 9 ()
    # Field: page_size Type: 5 ()
    # Field: page_token Type: 9 ()

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsResponse ===
    # Fields for ListSecurityProfileGroupsResponse
    # Field: security_profile_groups Type: 11 (.google.cloud.networksecurity.v1.SecurityProfileGroup)
    # Field: next_page_token Type: 9 ()

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileGroupRequest ===
    # Fields for GetSecurityProfileGroupRequest
    # Field: name Type: 9 ()

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileGroupRequest ===
    # Fields for CreateSecurityProfileGroupRequest
    # Field: parent Type: 9 ()
    # Field: security_profile_group_id Type: 9 ()
    # Field: security_profile_group Type: 11 (.google.cloud.networksecurity.v1.SecurityProfileGroup)

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileGroupRequest ===
    # Fields for UpdateSecurityProfileGroupRequest
    # Field: update_mask Type: 11 (.google.protobuf.FieldMask)
    # Field: security_profile_group Type: 11 (.google.cloud.networksecurity.v1.SecurityProfileGroup)

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileGroupRequest ===
    # Fields for DeleteSecurityProfileGroupRequest
    # Field: name Type: 9 ()
    # Field: etag Type: 9 ()

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesRequest ===
    # Fields for ListSecurityProfilesRequest
    # Field: parent Type: 9 ()
    # Field: page_size Type: 5 ()
    # Field: page_token Type: 9 ()

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesResponse ===
    # Fields for ListSecurityProfilesResponse
    # Field: security_profiles Type: 11 (.google.cloud.networksecurity.v1.SecurityProfile)
    # Field: next_page_token Type: 9 ()

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileRequest ===
    # Fields for GetSecurityProfileRequest
    # Field: name Type: 9 ()

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileRequest ===
    # Fields for CreateSecurityProfileRequest
    # Field: parent Type: 9 ()
    # Field: security_profile_id Type: 9 ()
    # Field: security_profile Type: 11 (.google.cloud.networksecurity.v1.SecurityProfile)

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileRequest ===
    # Fields for UpdateSecurityProfileRequest
    # Field: update_mask Type: 11 (.google.protobuf.FieldMask)
    # Field: security_profile Type: 11 (.google.cloud.networksecurity.v1.SecurityProfile)

# === Message: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileRequest ===
    # Fields for DeleteSecurityProfileRequest
    # Field: name Type: 9 ()
    # Field: etag Type: 9 ()

# === Service Client: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::SecurityProfileGroupServiceClient ===
package Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::SecurityProfileGroupServiceClient;

use Moo;
use Google::Auth;
use Google::gRPC::Client;

has credentials => ( is => 'ro', default => sub { Google::Auth->default() } );
has target      => ( is => 'ro', default => 'networksecurity.googleapis.com:443' );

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

sub list_security_profile_groups {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'ListSecurityProfileGroups',
        request        => $req,
        response_class => 'Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsResponse',
    });
}

sub get_security_profile_group {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileGroupRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'GetSecurityProfileGroup',
        request        => $req,
        response_class => 'Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup',
    });
}

sub create_security_profile_group {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileGroupRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'CreateSecurityProfileGroup',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub update_security_profile_group {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileGroupRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'UpdateSecurityProfileGroup',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub delete_security_profile_group {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileGroupRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'DeleteSecurityProfileGroup',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub list_security_profiles {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'ListSecurityProfiles',
        request        => $req,
        response_class => 'Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesResponse',
    });
}

sub get_security_profile {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'GetSecurityProfile',
        request        => $req,
        response_class => 'Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile',
    });
}

sub create_security_profile {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'CreateSecurityProfile',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub update_security_profile {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'UpdateSecurityProfile',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub delete_security_profile {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.SecurityProfileGroupService',
        method         => 'DeleteSecurityProfile',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

# === Service Client: Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::OrganizationSecurityProfileGroupServiceClient ===
package Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::OrganizationSecurityProfileGroupServiceClient;

use Moo;
use Google::Auth;
use Google::gRPC::Client;

has credentials => ( is => 'ro', default => sub { Google::Auth->default() } );
has target      => ( is => 'ro', default => 'networksecurity.googleapis.com:443' );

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

sub list_security_profile_groups {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'ListSecurityProfileGroups',
        request        => $req,
        response_class => 'Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsResponse',
    });
}

sub get_security_profile_group {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileGroupRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'GetSecurityProfileGroup',
        request        => $req,
        response_class => 'Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup',
    });
}

sub create_security_profile_group {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileGroupRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'CreateSecurityProfileGroup',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub update_security_profile_group {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileGroupRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'UpdateSecurityProfileGroup',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub delete_security_profile_group {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileGroupRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'DeleteSecurityProfileGroup',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub list_security_profiles {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'ListSecurityProfiles',
        request        => $req,
        response_class => 'Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesResponse',
    });
}

sub get_security_profile {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'GetSecurityProfile',
        request        => $req,
        response_class => 'Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile',
    });
}

sub create_security_profile {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'CreateSecurityProfile',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub update_security_profile {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'UpdateSecurityProfile',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

sub delete_security_profile {
    my ($self, $args) = @_;
    my $req = ref($args) eq 'HASH'
        ? Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileRequest->new($args)
        : $args;
    return $self->_grpc_client->call({
        service        => 'google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService',
        method         => 'DeleteSecurityProfile',
        request        => $req,
        response_class => 'Google::Longrunning::Operations::Operation',
    });
}

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Networksecurity::V1::SecurityProfileGroupService - Compiled Protocol Buffers messages for google/cloud/networksecurity/v1/security_profile_group_service.proto

=head1 SYNOPSIS

    use Google::Cloud::Networksecurity::V1::SecurityProfileGroupService;

    my $msg = Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsRequest->new({
        parent => $parent,
        page_size => $page_size,
        page_token => $page_token,
    });

    # Read or update a field
    my $val = $msg->parent();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsRequest->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

    # Invoke a gRPC RPC
    my $client = Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::SecurityProfileGroupServiceClient->new();
    my $resp   = $client->list_security_profile_groups($msg);

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/networksecurity/v1/security_profile_group_service.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 SERVICES

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::SecurityProfileGroupServiceClient

gRPC client stub for C<google.cloud.networksecurity.v1.SecurityProfileGroupService> (delegates to L<Google::gRPC::Client>).

    my $client = Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::SecurityProfileGroupServiceClient->new(
        target      => 'networksecurity.googleapis.com:443',
        credentials => Google::Auth->default(),
    );

=head3 RPC Methods

=over 4

=item * B<list_security_profile_groups>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.ListSecurityProfileGroups>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsRequest> object (or hashref) and returns a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsResponse> object.

=item * B<get_security_profile_group>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.GetSecurityProfileGroup>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileGroupRequest> object (or hashref) and returns a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup> object.

=item * B<create_security_profile_group>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.CreateSecurityProfileGroup>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileGroupRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<update_security_profile_group>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.UpdateSecurityProfileGroup>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileGroupRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<delete_security_profile_group>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.DeleteSecurityProfileGroup>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileGroupRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<list_security_profiles>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.ListSecurityProfiles>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesRequest> object (or hashref) and returns a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesResponse> object.

=item * B<get_security_profile>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.GetSecurityProfile>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileRequest> object (or hashref) and returns a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile> object.

=item * B<create_security_profile>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.CreateSecurityProfile>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<update_security_profile>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.UpdateSecurityProfile>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<delete_security_profile>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.SecurityProfileGroupService.DeleteSecurityProfile>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::OrganizationSecurityProfileGroupServiceClient

gRPC client stub for C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService> (delegates to L<Google::gRPC::Client>).

    my $client = Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::OrganizationSecurityProfileGroupServiceClient->new(
        target      => 'networksecurity.googleapis.com:443',
        credentials => Google::Auth->default(),
    );

=head3 RPC Methods

=over 4

=item * B<list_security_profile_groups>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.ListSecurityProfileGroups>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsRequest> object (or hashref) and returns a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsResponse> object.

=item * B<get_security_profile_group>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.GetSecurityProfileGroup>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileGroupRequest> object (or hashref) and returns a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup> object.

=item * B<create_security_profile_group>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.CreateSecurityProfileGroup>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileGroupRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<update_security_profile_group>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.UpdateSecurityProfileGroup>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileGroupRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<delete_security_profile_group>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.DeleteSecurityProfileGroup>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileGroupRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<list_security_profiles>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.ListSecurityProfiles>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesRequest> object (or hashref) and returns a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesResponse> object.

=item * B<get_security_profile>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.GetSecurityProfile>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileRequest> object (or hashref) and returns a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile> object.

=item * B<create_security_profile>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.CreateSecurityProfile>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<update_security_profile>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.UpdateSecurityProfile>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=item * B<delete_security_profile>( $request | \%args )

Invokes gRPC RPC C<google.cloud.networksecurity.v1.OrganizationSecurityProfileGroupService.DeleteSecurityProfile>.
Accepts a C<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileRequest> object (or hashref) and returns a C<Google::Longrunning::Operations::Operation> object.

=back

=head1 MESSAGES

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsRequest

Request used with the ListSecurityProfileGroups method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->parent() >> / C<< $msg->parent($value) >>

Type: C<String>

Required. The project or organization and location from which the
SecurityProfileGroups should be listed, specified in the format
`projects|organizations/*/locations/{location}`.

=item * C<< $msg->page_size() >> / C<< $msg->page_size($value) >>

Type: C<Int32>

Optional. Maximum number of SecurityProfileGroups to return per call.

=item * C<< $msg->page_token() >> / C<< $msg->page_token($value) >>

Type: C<String>

Optional. The value returned by the last
`ListSecurityProfileGroupsResponse` Indicates that this is a
continuation of a prior `ListSecurityProfileGroups` call, and
that the system should return the next page of data.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfileGroupsResponse

Response returned by the ListSecurityProfileGroups method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->security_profile_groups() >> / C<< $msg->security_profile_groups($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup>)

List of SecurityProfileGroups resources.

=item * C<< $msg->next_page_token() >> / C<< $msg->next_page_token($value) >>

Type: C<String>

If there might be more results than those appearing in this response, then
`next_page_token` is included. To get the next set of results, call this
method again using the value of `next_page_token` as `page_token`.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileGroupRequest

Request used by the GetSecurityProfileGroup method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Required. A name of the SecurityProfileGroup to get. Must be in the format
`projects|organizations/*/locations/{location}/securityProfileGroups/{security_profile_group}`.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileGroupRequest

Request used by the CreateSecurityProfileGroup method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->parent() >> / C<< $msg->parent($value) >>

Type: C<String>

Required. The parent resource of the SecurityProfileGroup. Must be in the
format `projects|organizations/*/locations/{location}`.

=item * C<< $msg->security_profile_group_id() >> / C<< $msg->security_profile_group_id($value) >>

Type: C<String>

Required. Short name of the SecurityProfileGroup resource to be created.
This value should be 1-63 characters long, containing only
letters, numbers, hyphens, and underscores, and should not start
with a number. E.g. "security_profile_group1".

=item * C<< $msg->security_profile_group() >> / C<< $msg->security_profile_group($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup>)

Required. SecurityProfileGroup resource to be created.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileGroupRequest

Request used by the UpdateSecurityProfileGroup method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->update_mask() >> / C<< $msg->update_mask($value) >>

Type: C<Message> (L<Google::Protobuf::FieldMask::FieldMask>)

Required. Field mask is used to specify the fields to be overwritten in the
SecurityProfileGroup resource by the update.
The fields specified in the update_mask are relative to the resource, not
the full request. A field will be overwritten if it is in the mask.

=item * C<< $msg->security_profile_group() >> / C<< $msg->security_profile_group($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfileGroup>)

Required. Updated SecurityProfileGroup resource.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileGroupRequest

Request used by the DeleteSecurityProfileGroup method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Required. A name of the SecurityProfileGroup to delete. Must be in the
format
`projects|organizations/*/locations/{location}/securityProfileGroups/{security_profile_group}`.

=item * C<< $msg->etag() >> / C<< $msg->etag($value) >>

Type: C<String>

Optional. If client provided etag is out of date, delete will return
FAILED_PRECONDITION error.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesRequest

Request used with the ListSecurityProfiles method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->parent() >> / C<< $msg->parent($value) >>

Type: C<String>

Required. The project or organization and location from which the
SecurityProfiles should be listed, specified in the format
`projects|organizations/*/locations/{location}`.

=item * C<< $msg->page_size() >> / C<< $msg->page_size($value) >>

Type: C<Int32>

Optional. Maximum number of SecurityProfiles to return per call.

=item * C<< $msg->page_token() >> / C<< $msg->page_token($value) >>

Type: C<String>

Optional. The value returned by the last
`ListSecurityProfilesResponse` Indicates that this is a continuation of a
prior `ListSecurityProfiles` call, and that the system should return the
next page of data.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::ListSecurityProfilesResponse

Response returned by the ListSecurityProfiles method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->security_profiles() >> / C<< $msg->security_profiles($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile>)

List of SecurityProfile resources.

=item * C<< $msg->next_page_token() >> / C<< $msg->next_page_token($value) >>

Type: C<String>

If there might be more results than those appearing in this response, then
`next_page_token` is included. To get the next set of results, call this
method again using the value of `next_page_token` as `page_token`.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::GetSecurityProfileRequest

Request used by the GetSecurityProfile method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Required. A name of the SecurityProfile to get. Must be in the format
`projects|organizations/*/locations/{location}/securityProfiles/{security_profile_id}`.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::CreateSecurityProfileRequest

Request used by the CreateSecurityProfile method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->parent() >> / C<< $msg->parent($value) >>

Type: C<String>

Required. The parent resource of the SecurityProfile. Must be in the format
`projects|organizations/*/locations/{location}`.

=item * C<< $msg->security_profile_id() >> / C<< $msg->security_profile_id($value) >>

Type: C<String>

Required. Short name of the SecurityProfile resource to be created. This
value should be 1-63 characters long, containing only letters, numbers,
hyphens, and underscores, and should not start with a number. E.g.
"security_profile1".

=item * C<< $msg->security_profile() >> / C<< $msg->security_profile($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile>)

Required. SecurityProfile resource to be created.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::UpdateSecurityProfileRequest

Request used by the UpdateSecurityProfile method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->update_mask() >> / C<< $msg->update_mask($value) >>

Type: C<Message> (L<Google::Protobuf::FieldMask::FieldMask>)

Required. Field mask is used to specify the fields to be overwritten in the
SecurityProfile resource by the update.
The fields specified in the update_mask are relative to the resource, not
the full request. A field will be overwritten if it is in the mask.

=item * C<< $msg->security_profile() >> / C<< $msg->security_profile($value) >>

Type: C<Message> (L<Google::Cloud::Networksecurity::V1::SecurityProfileGroup::SecurityProfile>)

Required. Updated SecurityProfile resource.

=back

=head2 Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::DeleteSecurityProfileRequest

Request used by the DeleteSecurityProfile method.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Required. A name of the SecurityProfile to delete. Must be in the format
`projects|organizations/*/locations/{location}/securityProfiles/{security_profile_id}`.

=item * C<< $msg->etag() >> / C<< $msg->etag($value) >>

Type: C<String>

Optional. If client provided etag is out of date, delete will return
FAILED_PRECONDITION error.

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Networksecurity::V1::SecurityProfileGroupService::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
