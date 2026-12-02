package Google::Cloud::Securitycenter::V1::MitreAttack;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
CjFnb29nbGUvY2xvdWQvc2VjdXJpdHljZW50ZXIvdjEvbWl0cmVfYXR0YWNrLnByb3RvEh5n
b29nbGUuY2xvdWQuc2VjdXJpdHljZW50ZXIudjEikBQKC01pdHJlQXR0YWNrElkKDnByaW1h
cnlfdGFjdGljGAEgASgOMjIuZ29vZ2xlLmNsb3VkLnNlY3VyaXR5Y2VudGVyLnYxLk1pdHJl
QXR0YWNrLlRhY3RpY1INcHJpbWFyeVRhY3RpYxJkChJwcmltYXJ5X3RlY2huaXF1ZXMYAiAD
KA4yNS5nb29nbGUuY2xvdWQuc2VjdXJpdHljZW50ZXIudjEuTWl0cmVBdHRhY2suVGVjaG5p
cXVlUhFwcmltYXJ5VGVjaG5pcXVlcxJhChJhZGRpdGlvbmFsX3RhY3RpY3MYAyADKA4yMi5n
b29nbGUuY2xvdWQuc2VjdXJpdHljZW50ZXIudjEuTWl0cmVBdHRhY2suVGFjdGljUhFhZGRp
dGlvbmFsVGFjdGljcxJqChVhZGRpdGlvbmFsX3RlY2huaXF1ZXMYBCADKA4yNS5nb29nbGUu
Y2xvdWQuc2VjdXJpdHljZW50ZXIudjEuTWl0cmVBdHRhY2suVGVjaG5pcXVlUhRhZGRpdGlv
bmFsVGVjaG5pcXVlcxIYCgd2ZXJzaW9uGAUgASgJUgd2ZXJzaW9uIrQCCgZUYWN0aWMSFgoS
VEFDVElDX1VOU1BFQ0lGSUVEEAASEgoOUkVDT05OQUlTU0FOQ0UQARIYChRSRVNPVVJDRV9E
RVZFTE9QTUVOVBACEhIKDklOSVRJQUxfQUNDRVNTEAUSDQoJRVhFQ1VUSU9OEAMSDwoLUEVS
U0lTVEVOQ0UQBhIYChRQUklWSUxFR0VfRVNDQUxBVElPThAIEhMKD0RFRkVOU0VfRVZBU0lP
ThAHEhUKEUNSRURFTlRJQUxfQUNDRVNTEAkSDQoJRElTQ09WRVJZEAoSFAoQTEFURVJBTF9N
T1ZFTUVOVBALEg4KCkNPTExFQ1RJT04QDBIXChNDT01NQU5EX0FORF9DT05UUk9MEAQSEAoM
RVhGSUxUUkFUSU9OEA0SCgoGSU1QQUNUEA4inw4KCVRlY2huaXF1ZRIZChVURUNITklRVUVf
VU5TUEVDSUZJRUQQABIQCgxNQVNRVUVSQURJTkcQMRIlCiFNQVRDSF9MRUdJVElNQVRFX05B
TUVfT1JfTE9DQVRJT04QMhIoCiRCT09UX09SX0xPR09OX0lOSVRJQUxJWkFUSU9OX1NDUklQ
VFMQJRIRCg1TVEFSVFVQX0lURU1TECYSHQoZTkVUV09SS19TRVJWSUNFX0RJU0NPVkVSWRAg
EhUKEVBST0NFU1NfRElTQ09WRVJZEDgSJQohQ09NTUFORF9BTkRfU0NSSVBUSU5HX0lOVEVS
UFJFVEVSEAYSDgoKVU5JWF9TSEVMTBAHEgoKBlBZVEhPThA7EikKJUVYUExPSVRBVElPTl9G
T1JfUFJJVklMRUdFX0VTQ0FMQVRJT04QPxIfChtQRVJNSVNTSU9OX0dST1VQU19ESVNDT1ZF
UlkQEhIQCgxDTE9VRF9HUk9VUFMQExIjCh9JTkRJQ0FUT1JfUkVNT1ZBTF9GSUxFX0RFTEVU
SU9OEEASHgoaQVBQTElDQVRJT05fTEFZRVJfUFJPVE9DT0wQLRIHCgNETlMQLhIdChlTT0ZU
V0FSRV9ERVBMT1lNRU5UX1RPT0xTEC8SEgoOVkFMSURfQUNDT1VOVFMQDhIUChBERUZBVUxU
X0FDQ09VTlRTECMSEgoOTE9DQUxfQUNDT1VOVFMQDxISCg5DTE9VRF9BQ0NPVU5UUxAQEgkK
BVBST1hZEAkSEgoORVhURVJOQUxfUFJPWFkQChITCg9NVUxUSV9IT1BfUFJPWFkQCxIYChRB
Q0NPVU5UX01BTklQVUxBVElPThAWEiAKHEFERElUSU9OQUxfQ0xPVURfQ1JFREVOVElBTFMQ
KBIXChNTU0hfQVVUSE9SSVpFRF9LRVlTEBcSJgoiQURESVRJT05BTF9DT05UQUlORVJfQ0xV
U1RFUl9ST0xFUxA6EhkKFUlOR1JFU1NfVE9PTF9UUkFOU0ZFUhADEg4KCk5BVElWRV9BUEkQ
BBIPCgtCUlVURV9GT1JDRRAsEhIKDlNIQVJFRF9NT0RVTEVTEAUSHQoZQUNDRVNTX1RPS0VO
X01BTklQVUxBVElPThAhEiAKHFRPS0VOX0lNUEVSU09OQVRJT05fT1JfVEhFRlQQJxIlCiFF
WFBMT0lUX1BVQkxJQ19GQUNJTkdfQVBQTElDQVRJT04QGxIeChpET01BSU5fUE9MSUNZX01P
RElGSUNBVElPThAeEhQKEERBVEFfREVTVFJVQ1RJT04QHRIQCgxTRVJWSUNFX1NUT1AQNBIb
ChdJTkhJQklUX1NZU1RFTV9SRUNPVkVSWRAkEhYKElJFU09VUkNFX0hJSkFDS0lORxAIEh0K
GU5FVFdPUktfREVOSUFMX09GX1NFUlZJQ0UQERIbChdDTE9VRF9TRVJWSUNFX0RJU0NPVkVS
WRAwEiIKHlNURUFMX0FQUExJQ0FUSU9OX0FDQ0VTU19UT0tFThAqEhoKFkFDQ09VTlRfQUND
RVNTX1JFTU9WQUwQMxIcChhTVEVBTF9XRUJfU0VTU0lPTl9DT09LSUUQGRIjCh9DUkVBVEVf
T1JfTU9ESUZZX1NZU1RFTV9QUk9DRVNTEBgSJQohQUJVU0VfRUxFVkFUSU9OX0NPTlRST0xf
TUVDSEFOSVNNECISGQoVVU5TRUNVUkVEX0NSRURFTlRJQUxTEA0SIQodTU9ESUZZX0FVVEhF
TlRJQ0FUSU9OX1BST0NFU1MQHBITCg9JTVBBSVJfREVGRU5TRVMQHxIbChdESVNBQkxFX09S
X01PRElGWV9UT09MUxA3EiEKHUVYRklMVFJBVElPTl9PVkVSX1dFQl9TRVJWSUNFEBQSIQod
RVhGSUxUUkFUSU9OX1RPX0NMT1VEX1NUT1JBR0UQFRIWChJEWU5BTUlDX1JFU09MVVRJT04Q
DBIZChVMQVRFUkFMX1RPT0xfVFJBTlNGRVIQKRInCiNNT0RJRllfQ0xPVURfQ09NUFVURV9J
TkZSQVNUUlVDVFVSRRAaEhMKD0NSRUFURV9TTkFQU0hPVBA2EiIKHkNMT1VEX0lORlJBU1RS
VUNUVVJFX0RJU0NPVkVSWRA1EhcKE09CVEFJTl9DQVBBQklMSVRJRVMQKxITCg9BQ1RJVkVf
U0NBTk5JTkcQARIWChJTQ0FOTklOR19JUF9CTE9DS1MQAhIkCiBDT05UQUlORVJfQURNSU5J
U1RSQVRJT05fQ09NTUFORBA8EhIKDkVTQ0FQRV9UT19IT1NUED0SJAogQ09OVEFJTkVSX0FO
RF9SRVNPVVJDRV9ESVNDT1ZFUlkQORIuCipTVEVBTF9PUl9GT1JHRV9BVVRIRU5USUNBVElP
Tl9DRVJUSUZJQ0FURVMQPkLqAQoiY29tLmdvb2dsZS5jbG91ZC5zZWN1cml0eWNlbnRlci52
MUIQTWl0cmVBdHRhY2tQcm90b1ABWkpjbG91ZC5nb29nbGUuY29tL2dvL3NlY3VyaXR5Y2Vu
dGVyL2FwaXYxL3NlY3VyaXR5Y2VudGVycGI7c2VjdXJpdHljZW50ZXJwYqoCHkdvb2dsZS5D
bG91ZC5TZWN1cml0eUNlbnRlci5WMcoCHkdvb2dsZVxDbG91ZFxTZWN1cml0eUNlbnRlclxW
MeoCIUdvb2dsZTo6Q2xvdWQ6OlNlY3VyaXR5Q2VudGVyOjpWMUriNgoHEgUOAKoCAQq8BAoB
DBIDDgASMrEEIENvcHlyaWdodCAyMDI1IEdvb2dsZSBMTEMKCiBMaWNlbnNlZCB1bmRlciB0
aGUgQXBhY2hlIExpY2Vuc2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vuc2UiKTsKIHlvdSBt
YXkgbm90IHVzZSB0aGlzIGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ugd2l0aCB0aGUgTGlj
ZW5zZS4KIFlvdSBtYXkgb2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5zZSBhdAoKICAgICBo
dHRwOi8vd3d3LmFwYWNoZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAKCiBVbmxlc3MgcmVx
dWlyZWQgYnkgYXBwbGljYWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdyaXRpbmcsIHNvZnR3
YXJlCiBkaXN0cmlidXRlZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0cmlidXRlZCBvbiBh
biAiQVMgSVMiIEJBU0lTLAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENPTkRJVElPTlMgT0Yg
QU5ZIEtJTkQsIGVpdGhlciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUgdGhlIExpY2Vuc2Ug
Zm9yIHRoZSBzcGVjaWZpYyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlzc2lvbnMgYW5kCiBs
aW1pdGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAAJwoICgEIEgMSADsKCQoC
CCUSAxIAOwoICgEIEgMTAGEKCQoCCAsSAxMAYQoICgEIEgMUACIKCQoCCAoSAxQAIgoICgEI
EgMVADEKCQoCCAgSAxUAMQoICgEIEgMWADsKCQoCCAESAxYAOwoICgEIEgMXADsKCQoCCCkS
AxcAOwoICgEIEgMYADoKCQoCCC0SAxgAOgpqCgIEABIFHACqAgEaXSBNSVRSRSBBVFQmQ0sg
dGFjdGljcyBhbmQgdGVjaG5pcXVlcyByZWxhdGVkIHRvIHRoaXMgZmluZGluZy4KIFNlZTog
aHR0cHM6Ly9hdHRhY2subWl0cmUub3JnCgoKCgMEAAESAxwIEwp/CgQEAAQAEgQfAkwDGnEg
TUlUUkUgQVRUJkNLIHRhY3RpY3MgdGhhdCBjYW4gYmUgcmVmZXJlbmNlZCBieSBTQ0MgZmlu
ZGluZ3MuCiBTZWU6IGh0dHBzOi8vYXR0YWNrLm1pdHJlLm9yZy90YWN0aWNzL2VudGVycHJp
c2UvCgoMCgUEAAQAARIDHwcNCiMKBgQABAACABIDIQQbGhQgVW5zcGVjaWZpZWQgdmFsdWUu
CgoOCgcEAAQAAgABEgMhBBYKDgoHBAAEAAIAAhIDIRkaChcKBgQABAACARIDJAQXGgggVEEw
MDQzCgoOCgcEAAQAAgEBEgMkBBIKDgoHBAAEAAIBAhIDJBUWChcKBgQABAACAhIDJwQdGggg
VEEwMDQyCgoOCgcEAAQAAgIBEgMnBBgKDgoHBAAEAAICAhIDJxscChcKBgQABAACAxIDKgQX
GgggVEEwMDAxCgoOCgcEAAQAAgMBEgMqBBIKDgoHBAAEAAIDAhIDKhUWChcKBgQABAACBBID
LQQSGgggVEEwMDAyCgoOCgcEAAQAAgQBEgMtBA0KDgoHBAAEAAIEAhIDLRARChcKBgQABAAC
BRIDMAQUGgggVEEwMDAzCgoOCgcEAAQAAgUBEgMwBA8KDgoHBAAEAAIFAhIDMBITChcKBgQA
BAACBhIDMwQdGgggVEEwMDA0CgoOCgcEAAQAAgYBEgMzBBgKDgoHBAAEAAIGAhIDMxscChcK
BgQABAACBxIDNgQYGgggVEEwMDA1CgoOCgcEAAQAAgcBEgM2BBMKDgoHBAAEAAIHAhIDNhYX
ChcKBgQABAACCBIDOQQaGgggVEEwMDA2CgoOCgcEAAQAAggBEgM5BBUKDgoHBAAEAAIIAhID
ORgZChcKBgQABAACCRIDPAQTGgggVEEwMDA3CgoOCgcEAAQAAgkBEgM8BA0KDgoHBAAEAAIJ
AhIDPBASChcKBgQABAACChIDPwQaGgggVEEwMDA4CgoOCgcEAAQAAgoBEgM/BBQKDgoHBAAE
AAIKAhIDPxcZChcKBgQABAACCxIDQgQUGgggVEEwMDA5CgoOCgcEAAQAAgsBEgNCBA4KDgoH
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
AQQnCg8KBwQABAECNwISBPgBKiwKGwoGBAAEAQI4EgT7AQQZGgsgVDE1NzguMDAxCgoPCgcE
AAQBAjgBEgT7AQQTCg8KBwQABAECOAISBPsBFhgKFwoGBAAEAQI5EgT+AQQoGgcgVDE1ODAK
Cg8KBwQABAECOQESBP4BBCIKDwoHBAAEAQI5AhIE/gElJwoXCgYEAAQBAjoSBIECBB0aByBU
MTU4OAoKDwoHBAAEAQI6ARIEgQIEFwoPCgcEAAQBAjoCEgSBAhocChcKBgQABAECOxIEhAIE
GBoHIFQxNTk1CgoPCgcEAAQBAjsBEgSEAgQTCg8KBwQABAECOwISBIQCFhcKGwoGBAAEAQI8
EgSHAgQbGgsgVDE1OTUuMDAxCgoPCgcEAAQBAjwBEgSHAgQWCg8KBwQABAECPAISBIcCGRoK
FwoGBAAEAQI9EgSKAgQqGgcgVDE2MDkKCg8KBwQABAECPQESBIoCBCQKDwoHBAAEAQI9AhIE
igInKQoXCgYEAAQBAj4SBI0CBBgaByBUMTYxMQoKDwoHBAAEAQI+ARIEjQIEEgoPCgcEAAQB
Aj4CEgSNAhUXChcKBgQABAECPxIEkAIEKhoHIFQxNjEzCgoPCgcEAAQBAj8BEgSQAgQkCg8K
BwQABAECPwISBJACJykKFwoGBAAEAQJAEgSTAgQ0GgcgVDE2NDkKCg8KBwQABAECQAESBJMC
BC4KDwoHBAAEAQJAAhIEkwIxMwpZCgQEAAIAEgSXAgIcGksgVGhlIE1JVFJFIEFUVCZDSyB0
YWN0aWMgbW9zdCBjbG9zZWx5IHJlcHJlc2VudGVkIGJ5IHRoaXMgZmluZGluZywgaWYgYW55
LgoKDQoFBAACAAYSBJcCAggKDQoFBAACAAESBJcCCRcKDQoFBAACAAMSBJcCGhsKpAMKBAQA
AgESBJ8CAiwalQMgVGhlIE1JVFJFIEFUVCZDSyB0ZWNobmlxdWUgbW9zdCBjbG9zZWx5IHJl
cHJlc2VudGVkIGJ5IHRoaXMgZmluZGluZywgaWYKIGFueS4gcHJpbWFyeV90ZWNobmlxdWVz
IGlzIGEgcmVwZWF0ZWQgZmllbGQgYmVjYXVzZSB0aGVyZSBhcmUgbXVsdGlwbGUKIGxldmVs
cyBvZiBNSVRSRSBBVFQmQ0sgdGVjaG5pcXVlcy4gIElmIHRoZSB0ZWNobmlxdWUgbW9zdCBj
bG9zZWx5CiByZXByZXNlbnRlZCBieSB0aGlzIGZpbmRpbmcgaXMgYSBzdWItdGVjaG5pcXVl
IChlLmcuIGBTQ0FOTklOR19JUF9CTE9DS1NgKSwKIGJvdGggdGhlIHN1Yi10ZWNobmlxdWUg
YW5kIGl0cyBwYXJlbnQgdGVjaG5pcXVlKHMpIHdpbGwgYmUgbGlzdGVkIChlLmcuCiBgU0NB
Tk5JTkdfSVBfQkxPQ0tTYCwgYEFDVElWRV9TQ0FOTklOR2ApLgoKDQoFBAACAQQSBJ8CAgoK
DQoFBAACAQYSBJ8CCxQKDQoFBAACAQESBJ8CFScKDQoFBAACAQMSBJ8CKisKUAoEBAACAhIE
ogICKRpCIEFkZGl0aW9uYWwgTUlUUkUgQVRUJkNLIHRhY3RpY3MgcmVsYXRlZCB0byB0aGlz
IGZpbmRpbmcsIGlmIGFueS4KCg0KBQQAAgIEEgSiAgIKCg0KBQQAAgIGEgSiAgsRCg0KBQQA
AgIBEgSiAhIkCg0KBQQAAgIDEgSiAicoCooBCgQEAAIDEgSmAgIvGnwgQWRkaXRpb25hbCBN
SVRSRSBBVFQmQ0sgdGVjaG5pcXVlcyByZWxhdGVkIHRvIHRoaXMgZmluZGluZywgaWYgYW55
LCBhbG9uZwogd2l0aCBhbnkgb2YgdGhlaXIgcmVzcGVjdGl2ZSBwYXJlbnQgdGVjaG5pcXVl
cy4KCg0KBQQAAgMEEgSmAgIKCg0KBQQAAgMGEgSmAgsUCg0KBQQAAgMBEgSmAhUqCg0KBQQA
AgMDEgSmAi0uClIKBAQAAgQSBKkCAhUaRCBUaGUgTUlUUkUgQVRUJkNLIHZlcnNpb24gcmVm
ZXJlbmNlZCBieSB0aGUgYWJvdmUgZmllbGRzLiBFLmcuICI4Ii4KCg0KBQQAAgQFEgSpAgII
Cg0KBQQAAgQBEgSpAgkQCg0KBQQAAgQDEgSpAhMUYgZwcm90bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack ===
    # Fields for MitreAttack
    # Field: primary_tactic Type: 14 (.google.cloud.securitycenter.v1.MitreAttack.Tactic)
    # Field: primary_techniques Type: 14 (.google.cloud.securitycenter.v1.MitreAttack.Technique)
    # Field: additional_tactics Type: 14 (.google.cloud.securitycenter.v1.MitreAttack.Tactic)
    # Field: additional_techniques Type: 14 (.google.cloud.securitycenter.v1.MitreAttack.Technique)
    # Field: version Type: 9 ()

# Enum: Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic
{
    package Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic;
    use constant {
        TACTIC_UNSPECIFIED => 0,
        RECONNAISSANCE => 1,
        RESOURCE_DEVELOPMENT => 2,
        INITIAL_ACCESS => 5,
        EXECUTION => 3,
        PERSISTENCE => 6,
        PRIVILEGE_ESCALATION => 8,
        DEFENSE_EVASION => 7,
        CREDENTIAL_ACCESS => 9,
        DISCOVERY => 10,
        LATERAL_MOVEMENT => 11,
        COLLECTION => 12,
        COMMAND_AND_CONTROL => 4,
        EXFILTRATION => 13,
        IMPACT => 14,
    };
}
our $MitreAttack_TACTIC_UNSPECIFIED = 0;
our $MitreAttack_RECONNAISSANCE = 1;
our $MitreAttack_RESOURCE_DEVELOPMENT = 2;
our $MitreAttack_INITIAL_ACCESS = 5;
our $MitreAttack_EXECUTION = 3;
our $MitreAttack_PERSISTENCE = 6;
our $MitreAttack_PRIVILEGE_ESCALATION = 8;
our $MitreAttack_DEFENSE_EVASION = 7;
our $MitreAttack_CREDENTIAL_ACCESS = 9;
our $MitreAttack_DISCOVERY = 10;
our $MitreAttack_LATERAL_MOVEMENT = 11;
our $MitreAttack_COLLECTION = 12;
our $MitreAttack_COMMAND_AND_CONTROL = 4;
our $MitreAttack_EXFILTRATION = 13;
our $MitreAttack_IMPACT = 14;

# Enum: Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique
{
    package Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique;
    use constant {
        TECHNIQUE_UNSPECIFIED => 0,
        MASQUERADING => 49,
        MATCH_LEGITIMATE_NAME_OR_LOCATION => 50,
        BOOT_OR_LOGON_INITIALIZATION_SCRIPTS => 37,
        STARTUP_ITEMS => 38,
        NETWORK_SERVICE_DISCOVERY => 32,
        PROCESS_DISCOVERY => 56,
        COMMAND_AND_SCRIPTING_INTERPRETER => 6,
        UNIX_SHELL => 7,
        PYTHON => 59,
        EXPLOITATION_FOR_PRIVILEGE_ESCALATION => 63,
        PERMISSION_GROUPS_DISCOVERY => 18,
        CLOUD_GROUPS => 19,
        INDICATOR_REMOVAL_FILE_DELETION => 64,
        APPLICATION_LAYER_PROTOCOL => 45,
        DNS => 46,
        SOFTWARE_DEPLOYMENT_TOOLS => 47,
        VALID_ACCOUNTS => 14,
        DEFAULT_ACCOUNTS => 35,
        LOCAL_ACCOUNTS => 15,
        CLOUD_ACCOUNTS => 16,
        PROXY => 9,
        EXTERNAL_PROXY => 10,
        MULTI_HOP_PROXY => 11,
        ACCOUNT_MANIPULATION => 22,
        ADDITIONAL_CLOUD_CREDENTIALS => 40,
        SSH_AUTHORIZED_KEYS => 23,
        ADDITIONAL_CONTAINER_CLUSTER_ROLES => 58,
        INGRESS_TOOL_TRANSFER => 3,
        NATIVE_API => 4,
        BRUTE_FORCE => 44,
        SHARED_MODULES => 5,
        ACCESS_TOKEN_MANIPULATION => 33,
        TOKEN_IMPERSONATION_OR_THEFT => 39,
        EXPLOIT_PUBLIC_FACING_APPLICATION => 27,
        DOMAIN_POLICY_MODIFICATION => 30,
        DATA_DESTRUCTION => 29,
        SERVICE_STOP => 52,
        INHIBIT_SYSTEM_RECOVERY => 36,
        RESOURCE_HIJACKING => 8,
        NETWORK_DENIAL_OF_SERVICE => 17,
        CLOUD_SERVICE_DISCOVERY => 48,
        STEAL_APPLICATION_ACCESS_TOKEN => 42,
        ACCOUNT_ACCESS_REMOVAL => 51,
        STEAL_WEB_SESSION_COOKIE => 25,
        CREATE_OR_MODIFY_SYSTEM_PROCESS => 24,
        ABUSE_ELEVATION_CONTROL_MECHANISM => 34,
        UNSECURED_CREDENTIALS => 13,
        MODIFY_AUTHENTICATION_PROCESS => 28,
        IMPAIR_DEFENSES => 31,
        DISABLE_OR_MODIFY_TOOLS => 55,
        EXFILTRATION_OVER_WEB_SERVICE => 20,
        EXFILTRATION_TO_CLOUD_STORAGE => 21,
        DYNAMIC_RESOLUTION => 12,
        LATERAL_TOOL_TRANSFER => 41,
        MODIFY_CLOUD_COMPUTE_INFRASTRUCTURE => 26,
        CREATE_SNAPSHOT => 54,
        CLOUD_INFRASTRUCTURE_DISCOVERY => 53,
        OBTAIN_CAPABILITIES => 43,
        ACTIVE_SCANNING => 1,
        SCANNING_IP_BLOCKS => 2,
        CONTAINER_ADMINISTRATION_COMMAND => 60,
        ESCAPE_TO_HOST => 61,
        CONTAINER_AND_RESOURCE_DISCOVERY => 57,
        STEAL_OR_FORGE_AUTHENTICATION_CERTIFICATES => 62,
    };
}
our $MitreAttack_TECHNIQUE_UNSPECIFIED = 0;
our $MitreAttack_MASQUERADING = 49;
our $MitreAttack_MATCH_LEGITIMATE_NAME_OR_LOCATION = 50;
our $MitreAttack_BOOT_OR_LOGON_INITIALIZATION_SCRIPTS = 37;
our $MitreAttack_STARTUP_ITEMS = 38;
our $MitreAttack_NETWORK_SERVICE_DISCOVERY = 32;
our $MitreAttack_PROCESS_DISCOVERY = 56;
our $MitreAttack_COMMAND_AND_SCRIPTING_INTERPRETER = 6;
our $MitreAttack_UNIX_SHELL = 7;
our $MitreAttack_PYTHON = 59;
our $MitreAttack_EXPLOITATION_FOR_PRIVILEGE_ESCALATION = 63;
our $MitreAttack_PERMISSION_GROUPS_DISCOVERY = 18;
our $MitreAttack_CLOUD_GROUPS = 19;
our $MitreAttack_INDICATOR_REMOVAL_FILE_DELETION = 64;
our $MitreAttack_APPLICATION_LAYER_PROTOCOL = 45;
our $MitreAttack_DNS = 46;
our $MitreAttack_SOFTWARE_DEPLOYMENT_TOOLS = 47;
our $MitreAttack_VALID_ACCOUNTS = 14;
our $MitreAttack_DEFAULT_ACCOUNTS = 35;
our $MitreAttack_LOCAL_ACCOUNTS = 15;
our $MitreAttack_CLOUD_ACCOUNTS = 16;
our $MitreAttack_PROXY = 9;
our $MitreAttack_EXTERNAL_PROXY = 10;
our $MitreAttack_MULTI_HOP_PROXY = 11;
our $MitreAttack_ACCOUNT_MANIPULATION = 22;
our $MitreAttack_ADDITIONAL_CLOUD_CREDENTIALS = 40;
our $MitreAttack_SSH_AUTHORIZED_KEYS = 23;
our $MitreAttack_ADDITIONAL_CONTAINER_CLUSTER_ROLES = 58;
our $MitreAttack_INGRESS_TOOL_TRANSFER = 3;
our $MitreAttack_NATIVE_API = 4;
our $MitreAttack_BRUTE_FORCE = 44;
our $MitreAttack_SHARED_MODULES = 5;
our $MitreAttack_ACCESS_TOKEN_MANIPULATION = 33;
our $MitreAttack_TOKEN_IMPERSONATION_OR_THEFT = 39;
our $MitreAttack_EXPLOIT_PUBLIC_FACING_APPLICATION = 27;
our $MitreAttack_DOMAIN_POLICY_MODIFICATION = 30;
our $MitreAttack_DATA_DESTRUCTION = 29;
our $MitreAttack_SERVICE_STOP = 52;
our $MitreAttack_INHIBIT_SYSTEM_RECOVERY = 36;
our $MitreAttack_RESOURCE_HIJACKING = 8;
our $MitreAttack_NETWORK_DENIAL_OF_SERVICE = 17;
our $MitreAttack_CLOUD_SERVICE_DISCOVERY = 48;
our $MitreAttack_STEAL_APPLICATION_ACCESS_TOKEN = 42;
our $MitreAttack_ACCOUNT_ACCESS_REMOVAL = 51;
our $MitreAttack_STEAL_WEB_SESSION_COOKIE = 25;
our $MitreAttack_CREATE_OR_MODIFY_SYSTEM_PROCESS = 24;
our $MitreAttack_ABUSE_ELEVATION_CONTROL_MECHANISM = 34;
our $MitreAttack_UNSECURED_CREDENTIALS = 13;
our $MitreAttack_MODIFY_AUTHENTICATION_PROCESS = 28;
our $MitreAttack_IMPAIR_DEFENSES = 31;
our $MitreAttack_DISABLE_OR_MODIFY_TOOLS = 55;
our $MitreAttack_EXFILTRATION_OVER_WEB_SERVICE = 20;
our $MitreAttack_EXFILTRATION_TO_CLOUD_STORAGE = 21;
our $MitreAttack_DYNAMIC_RESOLUTION = 12;
our $MitreAttack_LATERAL_TOOL_TRANSFER = 41;
our $MitreAttack_MODIFY_CLOUD_COMPUTE_INFRASTRUCTURE = 26;
our $MitreAttack_CREATE_SNAPSHOT = 54;
our $MitreAttack_CLOUD_INFRASTRUCTURE_DISCOVERY = 53;
our $MitreAttack_OBTAIN_CAPABILITIES = 43;
our $MitreAttack_ACTIVE_SCANNING = 1;
our $MitreAttack_SCANNING_IP_BLOCKS = 2;
our $MitreAttack_CONTAINER_ADMINISTRATION_COMMAND = 60;
our $MitreAttack_ESCAPE_TO_HOST = 61;
our $MitreAttack_CONTAINER_AND_RESOURCE_DISCOVERY = 57;
our $MitreAttack_STEAL_OR_FORGE_AUTHENTICATION_CERTIFICATES = 62;

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Securitycenter::V1::MitreAttack - Compiled Protocol Buffers messages for google/cloud/securitycenter/v1/mitre_attack.proto

=head1 SYNOPSIS

    use Google::Cloud::Securitycenter::V1::MitreAttack;

    my $msg = Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack->new({
        primary_tactic => $primary_tactic,
        primary_techniques => $primary_techniques,
        additional_tactics => $additional_tactics,
        additional_techniques => $additional_techniques,
    });

    # Read or update a field
    my $val = $msg->primary_tactic();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/securitycenter/v1/mitre_attack.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack

MITRE ATT&CK tactics and techniques related to this finding.
See: https://attack.mitre.org

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->primary_tactic() >> / C<< $msg->primary_tactic($value) >>

Type: C<Enum> (L<Google::Cloud::Securitycenter::V1::MitreAttack::Tactic>)

The MITRE ATT&CK tactic most closely represented by this finding, if any.

=item * C<< $msg->primary_techniques() >> / C<< $msg->primary_techniques($value) >>

Type: C<Enum> (L<Google::Cloud::Securitycenter::V1::MitreAttack::Technique>)

The MITRE ATT&CK technique most closely represented by this finding, if
any. primary_techniques is a repeated field because there are multiple
levels of MITRE ATT&CK techniques.  If the technique most closely
represented by this finding is a sub-technique (e.g. `SCANNING_IP_BLOCKS`),
both the sub-technique and its parent technique(s) will be listed (e.g.
`SCANNING_IP_BLOCKS`, `ACTIVE_SCANNING`).

=item * C<< $msg->additional_tactics() >> / C<< $msg->additional_tactics($value) >>

Type: C<Enum> (L<Google::Cloud::Securitycenter::V1::MitreAttack::Tactic>)

Additional MITRE ATT&CK tactics related to this finding, if any.

=item * C<< $msg->additional_techniques() >> / C<< $msg->additional_techniques($value) >>

Type: C<Enum> (L<Google::Cloud::Securitycenter::V1::MitreAttack::Technique>)

Additional MITRE ATT&CK techniques related to this finding, if any, along
with any of their respective parent techniques.

=item * C<< $msg->version() >> / C<< $msg->version($value) >>

Type: C<String>

The MITRE ATT&CK version referenced by the above fields. E.g. "8".

=back

=head3 Enum: Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic

Enum values are exposed as constants in C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic> (e.g. C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::TACTIC_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::TACTIC_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::RECONNAISSANCE> => C<1>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::RESOURCE_DEVELOPMENT> => C<2>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::INITIAL_ACCESS> => C<5>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::EXECUTION> => C<3>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::PERSISTENCE> => C<6>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::PRIVILEGE_ESCALATION> => C<8>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::DEFENSE_EVASION> => C<7>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::CREDENTIAL_ACCESS> => C<9>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::DISCOVERY> => C<10>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::LATERAL_MOVEMENT> => C<11>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::COLLECTION> => C<12>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::COMMAND_AND_CONTROL> => C<4>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::EXFILTRATION> => C<13>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Tactic::IMPACT> => C<14>

=back

=head3 Enum: Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique

Enum values are exposed as constants in C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique> (e.g. C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::TECHNIQUE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::TECHNIQUE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::MASQUERADING> => C<49>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::MATCH_LEGITIMATE_NAME_OR_LOCATION> => C<50>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::BOOT_OR_LOGON_INITIALIZATION_SCRIPTS> => C<37>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::STARTUP_ITEMS> => C<38>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::NETWORK_SERVICE_DISCOVERY> => C<32>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::PROCESS_DISCOVERY> => C<56>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::COMMAND_AND_SCRIPTING_INTERPRETER> => C<6>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::UNIX_SHELL> => C<7>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::PYTHON> => C<59>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::EXPLOITATION_FOR_PRIVILEGE_ESCALATION> => C<63>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::PERMISSION_GROUPS_DISCOVERY> => C<18>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::CLOUD_GROUPS> => C<19>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::INDICATOR_REMOVAL_FILE_DELETION> => C<64>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::APPLICATION_LAYER_PROTOCOL> => C<45>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::DNS> => C<46>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::SOFTWARE_DEPLOYMENT_TOOLS> => C<47>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::VALID_ACCOUNTS> => C<14>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::DEFAULT_ACCOUNTS> => C<35>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::LOCAL_ACCOUNTS> => C<15>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::CLOUD_ACCOUNTS> => C<16>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::PROXY> => C<9>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::EXTERNAL_PROXY> => C<10>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::MULTI_HOP_PROXY> => C<11>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::ACCOUNT_MANIPULATION> => C<22>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::ADDITIONAL_CLOUD_CREDENTIALS> => C<40>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::SSH_AUTHORIZED_KEYS> => C<23>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::ADDITIONAL_CONTAINER_CLUSTER_ROLES> => C<58>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::INGRESS_TOOL_TRANSFER> => C<3>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::NATIVE_API> => C<4>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::BRUTE_FORCE> => C<44>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::SHARED_MODULES> => C<5>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::ACCESS_TOKEN_MANIPULATION> => C<33>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::TOKEN_IMPERSONATION_OR_THEFT> => C<39>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::EXPLOIT_PUBLIC_FACING_APPLICATION> => C<27>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::DOMAIN_POLICY_MODIFICATION> => C<30>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::DATA_DESTRUCTION> => C<29>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::SERVICE_STOP> => C<52>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::INHIBIT_SYSTEM_RECOVERY> => C<36>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::RESOURCE_HIJACKING> => C<8>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::NETWORK_DENIAL_OF_SERVICE> => C<17>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::CLOUD_SERVICE_DISCOVERY> => C<48>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::STEAL_APPLICATION_ACCESS_TOKEN> => C<42>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::ACCOUNT_ACCESS_REMOVAL> => C<51>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::STEAL_WEB_SESSION_COOKIE> => C<25>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::CREATE_OR_MODIFY_SYSTEM_PROCESS> => C<24>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::ABUSE_ELEVATION_CONTROL_MECHANISM> => C<34>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::UNSECURED_CREDENTIALS> => C<13>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::MODIFY_AUTHENTICATION_PROCESS> => C<28>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::IMPAIR_DEFENSES> => C<31>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::DISABLE_OR_MODIFY_TOOLS> => C<55>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::EXFILTRATION_OVER_WEB_SERVICE> => C<20>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::EXFILTRATION_TO_CLOUD_STORAGE> => C<21>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::DYNAMIC_RESOLUTION> => C<12>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::LATERAL_TOOL_TRANSFER> => C<41>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::MODIFY_CLOUD_COMPUTE_INFRASTRUCTURE> => C<26>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::CREATE_SNAPSHOT> => C<54>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::CLOUD_INFRASTRUCTURE_DISCOVERY> => C<53>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::OBTAIN_CAPABILITIES> => C<43>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::ACTIVE_SCANNING> => C<1>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::SCANNING_IP_BLOCKS> => C<2>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::CONTAINER_ADMINISTRATION_COMMAND> => C<60>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::ESCAPE_TO_HOST> => C<61>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::CONTAINER_AND_RESOURCE_DISCOVERY> => C<57>

=item * C<Google::Cloud::Securitycenter::V1::MitreAttack::MitreAttack::Technique::STEAL_OR_FORGE_AUTHENTICATION_CERTIFICATES> => C<62>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Securitycenter::V1::MitreAttack::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
