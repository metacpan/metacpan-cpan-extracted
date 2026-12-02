package Google::Cloud::Datapipelines::Logging::V1::Logging;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    eval { require Google::Rpc::Status };
    my $descriptor_b64 = <<'EOF';
CjNnb29nbGUvY2xvdWQvZGF0YXBpcGVsaW5lcy9sb2dnaW5nL3YxL2xvZ2dpbmcucHJvdG8S
JWdvb2dsZS5jbG91ZC5kYXRhcGlwZWxpbmVzLmxvZ2dpbmcudjEaF2dvb2dsZS9ycGMvc3Rh
dHVzLnByb3RvItkJCg9SZXF1ZXN0TG9nRW50cnkSZQoMcmVxdWVzdF90eXBlGAEgASgOMkIu
Z29vZ2xlLmNsb3VkLmRhdGFwaXBlbGluZXMubG9nZ2luZy52MS5SZXF1ZXN0TG9nRW50cnku
UmVxdWVzdFR5cGVSC3JlcXVlc3RUeXBlEioKBnN0YXR1cxgCIAEoCzISLmdvb2dsZS5ycGMu
U3RhdHVzUgZzdGF0dXMSYgoLZXJyb3JfY2F1c2UYAyABKA4yQS5nb29nbGUuY2xvdWQuZGF0
YXBpcGVsaW5lcy5sb2dnaW5nLnYxLlJlcXVlc3RMb2dFbnRyeS5FcnJvckNhdXNlUgplcnJv
ckNhdXNlIsQBCgtSZXF1ZXN0VHlwZRIcChhSRVFVRVNUX1RZUEVfVU5TUEVDSUZJRUQQABIT
Cg9DUkVBVEVfUElQRUxJTkUQARITCg9VUERBVEVfUElQRUxJTkUQAhITCg9ERUxFVEVfUElQ
RUxJTkUQAxISCg5MSVNUX1BJUEVMSU5FUxAEEhAKDEdFVF9QSVBFTElORRAFEhEKDVNUT1Bf
UElQRUxJTkUQBhIQCgxSVU5fUElQRUxJTkUQBxINCglMSVNUX0pPQlMQCCKHBgoKRXJyb3JD
YXVzZRIbChdFUlJPUl9DQVVTRV9VTlNQRUNJRklFRBAAEhMKD0lOVkFMSURfUkVRVUVTVBAB
EhwKGFBST0pFQ1RfTlVNQkVSX05PVF9GT1VORBACEh4KGlBJUEVMSU5FX0lEX0FMUkVBRFlf
RVhJU1RTEAMSJAogUElQRUxJTkVfUVVPVEFfQUxMT0NBVElPTl9GQUlMRUQQBBIWChJQSVBF
TElORV9OT1RfRk9VTkQQBRIdChlJTlZBTElEX1BJUEVMSU5FX1dPUktMT0FEEAYSNQoxREFU
QUZMT1dfV09SS0VSX1NFUlZJQ0VfQUNDT1VOVF9QRVJNSVNTSU9OX0RFTklFRBAHEjUKMUNM
T1VEX1NDSEVEVUxFUl9TRVJWSUNFX0FDQ09VTlRfUEVSTUlTU0lPTl9ERU5JRUQQCBIxCi1J
TlRFUk5BTF9EQVRBX1BJUEVMSU5FU19TRVJWSUNFX0FDQ09VTlRfSVNTVUUQCRIkCiBDTE9V
RF9TQ0hFRFVMRVJfSU5WQUxJRF9BUkdVTUVOVBAKEiYKIkNMT1VEX1NDSEVEVUxFUl9SRVNP
VVJDRV9FWEhBVVNURUQQCxIhCh1DTE9VRF9TQ0hFRFVMRVJfSk9CX05PVF9GT1VORBAMEh8K
G09USEVSX0NMT1VEX1NDSEVEVUxFUl9JU1NVRRANEh8KG0RBVEFGTE9XX0pPQl9BTFJFQURZ
X0VYSVNUUxAOEh0KGURBVEFGTE9XX0lOVkFMSURfQVJHVU1FTlQQDxIfChtEQVRBRkxPV19S
RVNPVVJDRV9FWEhBVVNURUQQEBIaChZEQVRBRkxPV19KT0JfTk9UX0ZPVU5EEBESGAoUT1RI
RVJfREFUQUZMT1dfSVNTVUUQEhISCg5EQVRBQkFTRV9FUlJPUhATEhcKE1dST05HX1BJUEVM
SU5FX1RZUEUQFBISCg5JTlRFUk5BTF9FUlJPUhAVEiEKHVBJUEVMSU5FX09SX1BST0pFQ1Rf
Tk9UX0ZPVU5EEBZCgAEKKWNvbS5nb29nbGUuY2xvdWQuZGF0YXBpcGVsaW5lcy5sb2dnaW5n
LnYxQgxMb2dnaW5nUHJvdG9QAVpDY2xvdWQuZ29vZ2xlLmNvbS9nby9kYXRhcGlwZWxpbmVz
L2xvZ2dpbmcvYXBpdjEvbG9nZ2luZ3BiO2xvZ2dpbmdwYkrBIQoHEgUOAIsBAQq8BAoBDBID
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
dGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAALgoJCgIDABIDEgAhCggKAQgS
AxQAWgoJCgIICxIDFABaCggKAQgSAxUAIgoJCgIIChIDFQAiCggKAQgSAxYALQoJCgIICBID
FgAtCggKAQgSAxcAQgoJCgIIARIDFwBCCmcKAgQAEgUbAIsBARpaIENsb3VkIExvZ2dpbmcg
c3RydWN0dXJlZCBwYXlsb2FkIGZvciBldmVudHMgZ2VuZXJhdGVkIGZyb20gRGF0YSBQaXBl
bGluZXMgQVBJCiByZXF1ZXN0cy4KCgoKAwQAARIDGwgXCjUKBAQABAASBB0COAMaJyBUeXBl
IG9mIGEgRGF0YSBQaXBlbGluZXMgQVBJIHJlcXVlc3QuCgoMCgUEAAQAARIDHQcSCjcKBgQA
BAACABIDHwQhGiggRGVmYXVsdCB2YWx1ZS4gVGhpcyB2YWx1ZSBpcyBub3QgdXNlZC4KCg4K
BwQABAACAAESAx8EHAoOCgcEAAQAAgACEgMfHyAKOgoGBAAEAAIBEgMiBBgaKyBBIERhdGEg
UGlwZWxpbmVzIENyZWF0ZSBQaXBlbGluZSByZXF1ZXN0LgoKDgoHBAAEAAIBARIDIgQTCg4K
BwQABAACAQISAyIWFwo6CgYEAAQAAgISAyUEGBorIEEgRGF0YSBQaXBlbGluZXMgVXBkYXRl
IFBpcGVsaW5lIHJlcXVlc3QuCgoOCgcEAAQAAgIBEgMlBBMKDgoHBAAEAAICAhIDJRYXCjoK
BgQABAACAxIDKAQYGisgQSBEYXRhIFBpcGVsaW5lcyBEZWxldGUgUGlwZWxpbmUgcmVxdWVz
dC4KCg4KBwQABAACAwESAygEEwoOCgcEAAQAAgMCEgMoFhcKOQoGBAAEAAIEEgMrBBcaKiBB
IERhdGEgUGlwZWxpbmVzIExpc3QgUGlwZWxpbmVzIHJlcXVlc3QuCgoOCgcEAAQAAgQBEgMr
BBIKDgoHBAAEAAIEAhIDKxUWCjcKBgQABAACBRIDLgQVGiggQSBEYXRhIFBpcGVsaW5lcyBH
ZXQgUGlwZWxpbmUgcmVxdWVzdC4KCg4KBwQABAACBQESAy4EEAoOCgcEAAQAAgUCEgMuExQK
OAoGBAAEAAIGEgMxBBYaKSBBIERhdGEgUGlwZWxpbmVzIFN0b3AgUGlwZWxpbmUgcmVxdWVz
dC4KCg4KBwQABAACBgESAzEEEQoOCgcEAAQAAgYCEgMxFBUKNwoGBAAEAAIHEgM0BBUaKCBB
IERhdGEgUGlwZWxpbmVzIFJ1biBQaXBlbGluZSByZXF1ZXN0LgoKDgoHBAAEAAIHARIDNAQQ
Cg4KBwQABAACBwISAzQTFAo0CgYEAAQAAggSAzcEEholIEEgRGF0YSBQaXBlbGluZXMgTGlz
dCBKb2JzIHJlcXVlc3QuCgoOCgcEAAQAAggBEgM3BA0KDgoHBAAEAAIIAhIDNxARCkMKBAQA
BAESBTsCgQEDGjQgQ2F1c2UgY29kZSBmb3IgYSBEYXRhIFBpcGVsaW5lcyBBUEkgcmVxdWVz
dCBlcnJvci4KCgwKBQQABAEBEgM7BxEKNwoGBAAEAQIAEgM9BCAaKCBEZWZhdWx0IHZhbHVl
LiBUaGlzIHZhbHVlIGlzIG5vdCB1c2VkLgoKDgoHBAAEAQIAARIDPQQbCg4KBwQABAECAAIS
Az0eHwooCgYEAAQBAgESA0AEGBoZIFRoZSByZXF1ZXN0IGlzIGludmFsaWQuCgoOCgcEAAQB
AgEBEgNABBMKDgoHBAAEAQIBAhIDQBYXCkwKBgQABAECAhIDQwQhGj0gRmFpbGVkIHRvIGZl
dGNoIHByb2plY3QgbnVtYmVyIGZvciB0aGUgcHJvdmlkZWQgcHJvamVjdCBpZC4KCg4KBwQA
BAECAgESA0MEHAoOCgcEAAQBAgICEgNDHyAKMwoGBAAEAQIDEgNGBCMaJCBUaGUgZ2l2ZW4g
cGlwZWxpbmUgYWxyZWFkeSBleGlzdHMuCgoOCgcEAAQBAgMBEgNGBB4KDgoHBAAEAQIDAhID
RiEiClUKBgQABAECBBIDSQQpGkYgRmFpbGVkIHRvIGFsbG9jYXRlIGEgdG9rZW4gZm9yIHRo
ZSBwZXIgcHJvamVjdCBwaXBlbGluZSBjb3VudCBxdW90YS4KCg4KBwQABAECBAESA0kEJAoO
CgcEAAQBAgQCEgNJJygKMQoGBAAEAQIFEgNMBBsaIiBUaGUgZ2l2ZW4gcGlwZWxpbmUgaXMg
bm90IGZvdW5kLgoKDgoHBAAEAQIFARIDTAQWCg4KBwQABAECBQISA0wZGgo0CgYEAAQBAgYS
A08EIholIFRoZSBwaXBlbGluZSdzIHdvcmtsb2FkIGlzIGludmFsaWQuCgoOCgcEAAQBAgYB
EgNPBB0KDgoHBAAEAQIGAhIDTyAhCkwKBgQABAECBxIDUgQ6Gj0gVGhlIHVzZXIgY2Fubm90
IGFjdCBhcyB0aGUgRGF0YWZsb3cgd29ya2VyIHNlcnZpY2UgYWNjb3VudC4KCg4KBwQABAEC
BwESA1IENQoOCgcEAAQBAgcCEgNSODkKTAoGBAAEAQIIEgNVBDoaPSBUaGUgdXNlciBjYW5u
b3QgYWN0IGFzIHRoZSBDbG91ZCBTY2hlZHVsZXIgc2VydmljZSBhY2NvdW50LgoKDgoHBAAE
AQIIARIDVQQ1Cg4KBwQABAECCAISA1U4OQpPCgYEAAQBAgkSA1gENhpAIElzc3VlcyByZWxh
dGVkIHRvIHRoZSBwZXIgc2VydmljZSBwZXIgcHJvamVjdCBzZXJ2aWNlIGFjY291bnQuCgoO
CgcEAAQBAgkBEgNYBDEKDgoHBAAEAQIJAhIDWDQ1CkIKBgQABAECChIDWwQqGjMgSW52YWxp
ZCBhcmd1bWVudCBpbiBDbG91ZCBTY2hlZHVsZXIgc2VydmljZSBjYWxsLgoKDgoHBAAEAQIK
ARIDWwQkCg4KBwQABAECCgISA1snKQo9CgYEAAQBAgsSA14ELBouIEV4Y2VlZHMgQ2xvdWQg
U2NoZWR1bGVyIHNlcnZpY2UgcXVvdGEgbGltaXQuCgoOCgcEAAQBAgsBEgNeBCYKDgoHBAAE
AQILAhIDXikrCi8KBgQABAECDBIDYQQnGiAgQ2xvdWQgU2NoZWR1bGVyIGpvYiBub3QgZm91
bmQuCgoOCgcEAAQBAgwBEgNhBCEKDgoHBAAEAQIMAhIDYSQmCjYKBgQABAECDRIDZAQlGicg
T3RoZXIgQ2xvdWQgU2NoZWR1bGVyIHJlbGF0ZWQgaXNzdWVzLgoKDgoHBAAEAQINARIDZAQf
Cg4KBwQABAECDQISA2QiJApACgYEAAQBAg4SA2cEJRoxIERhdGFmbG93IGpvYiB3aXRoIHRo
ZSBzYW1lIG5hbWUgYWxyZWFkeSBleGlzdHMuCgoOCgcEAAQBAg4BEgNnBB8KDgoHBAAEAQIO
AhIDZyIkCjsKBgQABAECDxIDagQjGiwgSW52YWxpZCBhcmd1bWVudCBpbiBEYXRhZmxvdyBz
ZXJ2aWNlIGNhbGwuCgoOCgcEAAQBAg8BEgNqBB0KDgoHBAAEAQIPAhIDaiAiCjYKBgQABAEC
EBIDbQQlGicgRXhjZWVkcyBEYXRhZmxvdyBzZXJ2aWNlIHF1b3RhIGxpbWl0LgoKDgoHBAAE
AQIQARIDbQQfCg4KBwQABAECEAISA20iJAooCgYEAAQBAhESA3AEIBoZIERhdGFmbG93IGpv
YiBub3QgZm91bmQuCgoOCgcEAAQBAhEBEgNwBBoKDgoHBAAEAQIRAhIDcB0fCi8KBgQABAEC
EhIDcwQeGiAgT3RoZXIgRGF0YWZsb3cgcmVsYXRlZCBpc3N1ZXMuCgoOCgcEAAQBAhIBEgNz
BBgKDgoHBAAEAQISAhIDcxsdCikKBgQABAECExIDdgQYGhogRGF0YWJhc2UgcmVsYXRlZCBp
c3N1ZXMuCgoOCgcEAAQBAhMBEgN2BBIKDgoHBAAEAQITAhIDdhUXCnoKBgQABAECFBIDegQd
GmsgUmVxdWVzdCB3aXRoIHRoZSB3cm9uZyBwaXBlbGluZSB0eXBlLiBGb3IgZXhhbXBsZSwg
UnVuUGlwZWxpbmUgY2Fubm90IGJlCiB1c2VkIHdpdGggYSBzdHJlYW1pbmcgcGlwZWxpbmUu
CgoOCgcEAAQBAhQBEgN6BBcKDgoHBAAEAQIUAhIDehocCkoKBgQABAECFRIDfQQYGjsgSXNz
dWVzIHJlbGF0ZWQgdG8gb3RoZXIgR29vZ2xlIGludGVybmFsIHNlcnZpY2VzL3N5c3RlbXMu
CgoOCgcEAAQBAhUBEgN9BBIKDgoHBAAEAQIVAhIDfRUXCjwKBgQABAECFhIEgAEEJxosIENh
bm5vdCBmaW5kIHRoZSBnaXZlbiBwaXBlbGluZSBvciBwcm9qZWN0LgoKDwoHBAAEAQIWARIE
gAEEIQoPCgcEAAQBAhYCEgSAASQmCjcKBAQAAgASBIQBAh8aKSBUeXBlIG9mIHRoZSBEYXRh
IFBpcGVsaW5lcyBBUEkgcmVxdWVzdC4KCg0KBQQAAgAGEgSEAQINCg0KBQQAAgABEgSEAQ4a
Cg0KBQQAAgADEgSEAR0eCkcKBAQAAgESBIcBAh8aOSBUaGUgcmVzdWx0aW5nIHN0YXR1cyBv
ZiB0aGUgRGF0YSBQaXBlbGluZXMgQVBJIHJlcXVlc3QuCgoNCgUEAAIBBhIEhwECEwoNCgUE
AAIBARIEhwEUGgoNCgUEAAIBAxIEhwEdHgoqCgQEAAICEgSKAQIdGhwgQ2F1c2Ugb2YgdGhl
IGVycm9yIHN0YXR1cy4KCg0KBQQAAgIGEgSKAQIMCg0KBQQAAgIBEgSKAQ0YCg0KBQQAAgID
EgSKARscYgZwcm90bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry ===
    # Fields for RequestLogEntry
    # Field: request_type Type: 14 (.google.cloud.datapipelines.logging.v1.RequestLogEntry.RequestType)
    # Field: status Type: 11 (.google.rpc.Status)
    # Field: error_cause Type: 14 (.google.cloud.datapipelines.logging.v1.RequestLogEntry.ErrorCause)

# Enum: Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType
{
    package Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType;
    use constant {
        REQUEST_TYPE_UNSPECIFIED => 0,
        CREATE_PIPELINE => 1,
        UPDATE_PIPELINE => 2,
        DELETE_PIPELINE => 3,
        LIST_PIPELINES => 4,
        GET_PIPELINE => 5,
        STOP_PIPELINE => 6,
        RUN_PIPELINE => 7,
        LIST_JOBS => 8,
    };
}
our $RequestLogEntry_REQUEST_TYPE_UNSPECIFIED = 0;
our $RequestLogEntry_CREATE_PIPELINE = 1;
our $RequestLogEntry_UPDATE_PIPELINE = 2;
our $RequestLogEntry_DELETE_PIPELINE = 3;
our $RequestLogEntry_LIST_PIPELINES = 4;
our $RequestLogEntry_GET_PIPELINE = 5;
our $RequestLogEntry_STOP_PIPELINE = 6;
our $RequestLogEntry_RUN_PIPELINE = 7;
our $RequestLogEntry_LIST_JOBS = 8;

# Enum: Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause
{
    package Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause;
    use constant {
        ERROR_CAUSE_UNSPECIFIED => 0,
        INVALID_REQUEST => 1,
        PROJECT_NUMBER_NOT_FOUND => 2,
        PIPELINE_ID_ALREADY_EXISTS => 3,
        PIPELINE_QUOTA_ALLOCATION_FAILED => 4,
        PIPELINE_NOT_FOUND => 5,
        INVALID_PIPELINE_WORKLOAD => 6,
        DATAFLOW_WORKER_SERVICE_ACCOUNT_PERMISSION_DENIED => 7,
        CLOUD_SCHEDULER_SERVICE_ACCOUNT_PERMISSION_DENIED => 8,
        INTERNAL_DATA_PIPELINES_SERVICE_ACCOUNT_ISSUE => 9,
        CLOUD_SCHEDULER_INVALID_ARGUMENT => 10,
        CLOUD_SCHEDULER_RESOURCE_EXHAUSTED => 11,
        CLOUD_SCHEDULER_JOB_NOT_FOUND => 12,
        OTHER_CLOUD_SCHEDULER_ISSUE => 13,
        DATAFLOW_JOB_ALREADY_EXISTS => 14,
        DATAFLOW_INVALID_ARGUMENT => 15,
        DATAFLOW_RESOURCE_EXHAUSTED => 16,
        DATAFLOW_JOB_NOT_FOUND => 17,
        OTHER_DATAFLOW_ISSUE => 18,
        DATABASE_ERROR => 19,
        WRONG_PIPELINE_TYPE => 20,
        INTERNAL_ERROR => 21,
        PIPELINE_OR_PROJECT_NOT_FOUND => 22,
    };
}
our $RequestLogEntry_ERROR_CAUSE_UNSPECIFIED = 0;
our $RequestLogEntry_INVALID_REQUEST = 1;
our $RequestLogEntry_PROJECT_NUMBER_NOT_FOUND = 2;
our $RequestLogEntry_PIPELINE_ID_ALREADY_EXISTS = 3;
our $RequestLogEntry_PIPELINE_QUOTA_ALLOCATION_FAILED = 4;
our $RequestLogEntry_PIPELINE_NOT_FOUND = 5;
our $RequestLogEntry_INVALID_PIPELINE_WORKLOAD = 6;
our $RequestLogEntry_DATAFLOW_WORKER_SERVICE_ACCOUNT_PERMISSION_DENIED = 7;
our $RequestLogEntry_CLOUD_SCHEDULER_SERVICE_ACCOUNT_PERMISSION_DENIED = 8;
our $RequestLogEntry_INTERNAL_DATA_PIPELINES_SERVICE_ACCOUNT_ISSUE = 9;
our $RequestLogEntry_CLOUD_SCHEDULER_INVALID_ARGUMENT = 10;
our $RequestLogEntry_CLOUD_SCHEDULER_RESOURCE_EXHAUSTED = 11;
our $RequestLogEntry_CLOUD_SCHEDULER_JOB_NOT_FOUND = 12;
our $RequestLogEntry_OTHER_CLOUD_SCHEDULER_ISSUE = 13;
our $RequestLogEntry_DATAFLOW_JOB_ALREADY_EXISTS = 14;
our $RequestLogEntry_DATAFLOW_INVALID_ARGUMENT = 15;
our $RequestLogEntry_DATAFLOW_RESOURCE_EXHAUSTED = 16;
our $RequestLogEntry_DATAFLOW_JOB_NOT_FOUND = 17;
our $RequestLogEntry_OTHER_DATAFLOW_ISSUE = 18;
our $RequestLogEntry_DATABASE_ERROR = 19;
our $RequestLogEntry_WRONG_PIPELINE_TYPE = 20;
our $RequestLogEntry_INTERNAL_ERROR = 21;
our $RequestLogEntry_PIPELINE_OR_PROJECT_NOT_FOUND = 22;

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Datapipelines::Logging::V1::Logging - Compiled Protocol Buffers messages for google/cloud/datapipelines/logging/v1/logging.proto

=head1 SYNOPSIS

    use Google::Cloud::Datapipelines::Logging::V1::Logging;

    my $msg = Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry->new({
        request_type => $request_type,
        status => $status,
        error_cause => $error_cause,
    });

    # Read or update a field
    my $val = $msg->request_type();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/datapipelines/logging/v1/logging.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry

Cloud Logging structured payload for events generated from Data Pipelines API
requests.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->request_type() >> / C<< $msg->request_type($value) >>

Type: C<Enum> (L<Google::Cloud::Datapipelines::Logging::V1::RequestLogEntry::RequestType>)

Type of the Data Pipelines API request.

=item * C<< $msg->status() >> / C<< $msg->status($value) >>

Type: C<Message> (L<Google::Rpc::Status::Status>)

The resulting status of the Data Pipelines API request.

=item * C<< $msg->error_cause() >> / C<< $msg->error_cause($value) >>

Type: C<Enum> (L<Google::Cloud::Datapipelines::Logging::V1::RequestLogEntry::ErrorCause>)

Cause of the error status.

=back

=head3 Enum: Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType

Enum values are exposed as constants in C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType> (e.g. C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::REQUEST_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::REQUEST_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::CREATE_PIPELINE> => C<1>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::UPDATE_PIPELINE> => C<2>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::DELETE_PIPELINE> => C<3>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::LIST_PIPELINES> => C<4>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::GET_PIPELINE> => C<5>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::STOP_PIPELINE> => C<6>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::RUN_PIPELINE> => C<7>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::RequestType::LIST_JOBS> => C<8>

=back

=head3 Enum: Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause

Enum values are exposed as constants in C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause> (e.g. C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::ERROR_CAUSE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::ERROR_CAUSE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::INVALID_REQUEST> => C<1>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::PROJECT_NUMBER_NOT_FOUND> => C<2>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::PIPELINE_ID_ALREADY_EXISTS> => C<3>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::PIPELINE_QUOTA_ALLOCATION_FAILED> => C<4>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::PIPELINE_NOT_FOUND> => C<5>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::INVALID_PIPELINE_WORKLOAD> => C<6>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::DATAFLOW_WORKER_SERVICE_ACCOUNT_PERMISSION_DENIED> => C<7>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::CLOUD_SCHEDULER_SERVICE_ACCOUNT_PERMISSION_DENIED> => C<8>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::INTERNAL_DATA_PIPELINES_SERVICE_ACCOUNT_ISSUE> => C<9>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::CLOUD_SCHEDULER_INVALID_ARGUMENT> => C<10>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::CLOUD_SCHEDULER_RESOURCE_EXHAUSTED> => C<11>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::CLOUD_SCHEDULER_JOB_NOT_FOUND> => C<12>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::OTHER_CLOUD_SCHEDULER_ISSUE> => C<13>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::DATAFLOW_JOB_ALREADY_EXISTS> => C<14>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::DATAFLOW_INVALID_ARGUMENT> => C<15>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::DATAFLOW_RESOURCE_EXHAUSTED> => C<16>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::DATAFLOW_JOB_NOT_FOUND> => C<17>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::OTHER_DATAFLOW_ISSUE> => C<18>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::DATABASE_ERROR> => C<19>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::WRONG_PIPELINE_TYPE> => C<20>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::INTERNAL_ERROR> => C<21>

=item * C<Google::Cloud::Datapipelines::Logging::V1::Logging::RequestLogEntry::ErrorCause::PIPELINE_OR_PROJECT_NOT_FOUND> => C<22>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Datapipelines::Logging::V1::Logging::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
