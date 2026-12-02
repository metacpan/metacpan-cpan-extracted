package Google::Cloud::Bigquery::V2::StandardSql;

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
Citnb29nbGUvY2xvdWQvYmlncXVlcnkvdjIvc3RhbmRhcmRfc3FsLnByb3RvEhhnb29nbGUu
Y2xvdWQuYmlncXVlcnkudjIaH2dvb2dsZS9hcGkvZmllbGRfYmVoYXZpb3IucHJvdG8ihQUK
E1N0YW5kYXJkU3FsRGF0YVR5cGUSWAoJdHlwZV9raW5kGAEgASgOMjYuZ29vZ2xlLmNsb3Vk
LmJpZ3F1ZXJ5LnYyLlN0YW5kYXJkU3FsRGF0YVR5cGUuVHlwZUtpbmRCA+BBAlIIdHlwZUtp
bmQSXQoSYXJyYXlfZWxlbWVudF90eXBlGAIgASgLMi0uZ29vZ2xlLmNsb3VkLmJpZ3F1ZXJ5
LnYyLlN0YW5kYXJkU3FsRGF0YVR5cGVIAFIQYXJyYXlFbGVtZW50VHlwZRJSCgtzdHJ1Y3Rf
dHlwZRgDIAEoCzIvLmdvb2dsZS5jbG91ZC5iaWdxdWVyeS52Mi5TdGFuZGFyZFNxbFN0cnVj
dFR5cGVIAFIKc3RydWN0VHlwZRJdChJyYW5nZV9lbGVtZW50X3R5cGUYBCABKAsyLS5nb29n
bGUuY2xvdWQuYmlncXVlcnkudjIuU3RhbmRhcmRTcWxEYXRhVHlwZUgAUhByYW5nZUVsZW1l
bnRUeXBlIvUBCghUeXBlS2luZBIZChVUWVBFX0tJTkRfVU5TUEVDSUZJRUQQABIJCgVJTlQ2
NBACEggKBEJPT0wQBRILCgdGTE9BVDY0EAcSCgoGU1RSSU5HEAgSCQoFQllURVMQCRINCglU
SU1FU1RBTVAQExIICgREQVRFEAoSCAoEVElNRRAUEgwKCERBVEVUSU1FEBUSDAoISU5URVJW
QUwQGhINCglHRU9HUkFQSFkQFhILCgdOVU1FUklDEBcSDgoKQklHTlVNRVJJQxAYEggKBEpT
T04QGRIJCgVBUlJBWRAQEgoKBlNUUlVDVBAREgkKBVJBTkdFEB1CCgoIc3ViX3R5cGUicwoQ
U3RhbmRhcmRTcWxGaWVsZBIXCgRuYW1lGAEgASgJQgPgQQFSBG5hbWUSRgoEdHlwZRgCIAEo
CzItLmdvb2dsZS5jbG91ZC5iaWdxdWVyeS52Mi5TdGFuZGFyZFNxbERhdGFUeXBlQgPgQQFS
BHR5cGUiWwoVU3RhbmRhcmRTcWxTdHJ1Y3RUeXBlEkIKBmZpZWxkcxgBIAMoCzIqLmdvb2ds
ZS5jbG91ZC5iaWdxdWVyeS52Mi5TdGFuZGFyZFNxbEZpZWxkUgZmaWVsZHMiXAoUU3RhbmRh
cmRTcWxUYWJsZVR5cGUSRAoHY29sdW1ucxgBIAMoCzIqLmdvb2dsZS5jbG91ZC5iaWdxdWVy
eS52Mi5TdGFuZGFyZFNxbEZpZWxkUgdjb2x1bW5zQm0KHGNvbS5nb29nbGUuY2xvdWQuYmln
cXVlcnkudjJCEFN0YW5kYXJkU3FsUHJvdG9aO2Nsb3VkLmdvb2dsZS5jb20vZ28vYmlncXVl
cnkvdjIvYXBpdjIvYmlncXVlcnlwYjtiaWdxdWVyeXBiSqcmCgcSBQ4ApQEBCrwECgEMEgMO
ABIysQQgQ29weXJpZ2h0IDIwMjYgR29vZ2xlIExMQwoKIExpY2Vuc2VkIHVuZGVyIHRoZSBB
cGFjaGUgTGljZW5zZSwgVmVyc2lvbiAyLjAgKHRoZSAiTGljZW5zZSIpOwogeW91IG1heSBu
b3QgdXNlIHRoaXMgZmlsZSBleGNlcHQgaW4gY29tcGxpYW5jZSB3aXRoIHRoZSBMaWNlbnNl
LgogWW91IG1heSBvYnRhaW4gYSBjb3B5IG9mIHRoZSBMaWNlbnNlIGF0CgogICAgIGh0dHA6
Ly93d3cuYXBhY2hlLm9yZy9saWNlbnNlcy9MSUNFTlNFLTIuMAoKIFVubGVzcyByZXF1aXJl
ZCBieSBhcHBsaWNhYmxlIGxhdyBvciBhZ3JlZWQgdG8gaW4gd3JpdGluZywgc29mdHdhcmUK
IGRpc3RyaWJ1dGVkIHVuZGVyIHRoZSBMaWNlbnNlIGlzIGRpc3RyaWJ1dGVkIG9uIGFuICJB
UyBJUyIgQkFTSVMsCiBXSVRIT1VUIFdBUlJBTlRJRVMgT1IgQ09ORElUSU9OUyBPRiBBTlkg
S0lORCwgZWl0aGVyIGV4cHJlc3Mgb3IgaW1wbGllZC4KIFNlZSB0aGUgTGljZW5zZSBmb3Ig
dGhlIHNwZWNpZmljIGxhbmd1YWdlIGdvdmVybmluZyBwZXJtaXNzaW9ucyBhbmQKIGxpbWl0
YXRpb25zIHVuZGVyIHRoZSBMaWNlbnNlLgoKCAoBAhIDEAAhCgkKAgMAEgMSACkKCAoBCBID
FABSCgkKAggLEgMUAFIKCAoBCBIDFQAxCgkKAggIEgMVADEKCAoBCBIDFgA1CgkKAggBEgMW
ADUKnwYKAgQAEgVCAI4BARqRBiBUaGUgZGF0YSB0eXBlIG9mIGEgdmFyaWFibGUgc3VjaCBh
cyBhIGZ1bmN0aW9uIGFyZ3VtZW50LgogRXhhbXBsZXMgaW5jbHVkZToKCiAqIElOVDY0OiBg
eyJ0eXBlS2luZCI6ICJJTlQ2NCJ9YAoKICogQVJSQVk8U1RSSU5HPjoKCiAgICAgewogICAg
ICAgInR5cGVLaW5kIjogIkFSUkFZIiwKICAgICAgICJhcnJheUVsZW1lbnRUeXBlIjogeyJ0
eXBlS2luZCI6ICJTVFJJTkcifQogICAgIH0KCiAqIFNUUlVDVDx4IFNUUklORywgeSBBUlJB
WTxEQVRFPj46CgogICAgIHsKICAgICAgICJ0eXBlS2luZCI6ICJTVFJVQ1QiLAogICAgICAg
InN0cnVjdFR5cGUiOgogICAgICAgewogICAgICAgICAiZmllbGRzIjoKICAgICAgICAgWwog
ICAgICAgICAgIHsKICAgICAgICAgICAgICJuYW1lIjogIngiLAogICAgICAgICAgICAgInR5
cGUiOiB7InR5cGVLaW5kIjogIlNUUklORyJ9CiAgICAgICAgICAgfSwKICAgICAgICAgICB7
CiAgICAgICAgICAgICAibmFtZSI6ICJ5IiwKICAgICAgICAgICAgICJ0eXBlIjoKICAgICAg
ICAgICAgIHsKICAgICAgICAgICAgICAgInR5cGVLaW5kIjogIkFSUkFZIiwKICAgICAgICAg
ICAgICAgImFycmF5RWxlbWVudFR5cGUiOiB7InR5cGVLaW5kIjogIkRBVEUifQogICAgICAg
ICAgICAgfQogICAgICAgICAgIH0KICAgICAgICAgXQogICAgICAgfQogICAgIH0KCiAqIFJB
TkdFPERBVEU+OgoKICAgICB7CiAgICAgICAidHlwZUtpbmQiOiAiUkFOR0UiLAogICAgICAg
InJhbmdlRWxlbWVudFR5cGUiOiB7InR5cGVLaW5kIjogIkRBVEUifQogICAgIH0KCgoKAwQA
ARIDQggbCikKBAQABAASBEQCfQMaGyBUaGUga2luZCBvZiB0aGUgZGF0YXR5cGUuCgoMCgUE
AAQAARIDRAcPCh4KBgQABAACABIDRgQeGg8gSW52YWxpZCB0eXBlLgoKDgoHBAAEAAIAARID
RgQZCg4KBwQABAACAAISA0YcHQo3CgYEAAQAAgESA0kEDhooIEVuY29kZWQgYXMgYSBzdHJp
bmcgaW4gZGVjaW1hbCBmb3JtYXQuCgoOCgcEAAQAAgEBEgNJBAkKDgoHBAAEAAIBAhIDSQwN
CjgKBgQABAACAhIDTAQNGikgRW5jb2RlZCBhcyBhIGJvb2xlYW4gImZhbHNlIiBvciAidHJ1
ZSIuCgoOCgcEAAQAAgIBEgNMBAgKDgoHBAAEAAICAhIDTAsMClEKBgQABAACAxIDTwQQGkIg
RW5jb2RlZCBhcyBhIG51bWJlciwgb3Igc3RyaW5nICJOYU4iLCAiSW5maW5pdHkiIG9yICIt
SW5maW5pdHkiLgoKDgoHBAAEAAIDARIDTwQLCg4KBwQABAACAwISA08ODworCgYEAAQAAgQS
A1IEDxocIEVuY29kZWQgYXMgYSBzdHJpbmcgdmFsdWUuCgoOCgcEAAQAAgQBEgNSBAoKDgoH
BAAEAAIEAhIDUg0OCkQKBgQABAACBRIDVQQOGjUgRW5jb2RlZCBhcyBhIGJhc2U2NCBzdHJp
bmcgcGVyIFJGQyA0NjQ4LCBzZWN0aW9uIDQuCgoOCgcEAAQAAgUBEgNVBAkKDgoHBAAEAAIF
AhIDVQwNCm8KBgQABAACBhIDWQQTGmAgRW5jb2RlZCBhcyBhbiBSRkMgMzMzOSB0aW1lc3Rh
bXAgd2l0aCBtYW5kYXRvcnkgIloiIHRpbWUgem9uZSBzdHJpbmc6CiAxOTg1LTA0LTEyVDIz
OjIwOjUwLjUyWgoKDgoHBAAEAAIGARIDWQQNCg4KBwQABAACBgISA1kQEgpICgYEAAQAAgcS
A1wEDho5IEVuY29kZWQgYXMgUkZDIDMzMzkgZnVsbC1kYXRlIGZvcm1hdCBzdHJpbmc6IDE5
ODUtMDQtMTIKCg4KBwQABAACBwESA1wECAoOCgcEAAQAAgcCEgNcCw0KTAoGBAAEAAIIEgNf
BA4aPSBFbmNvZGVkIGFzIFJGQyAzMzM5IHBhcnRpYWwtdGltZSBmb3JtYXQgc3RyaW5nOiAy
MzoyMDo1MC41MgoKDgoHBAAEAAIIARIDXwQICg4KBwQABAACCAISA18LDQpXCgYEAAQAAgkS
A2IEEhpIIEVuY29kZWQgYXMgUkZDIDMzMzkgZnVsbC1kYXRlICJUIiBwYXJ0aWFsLXRpbWU6
IDE5ODUtMDQtMTJUMjM6MjA6NTAuNTIKCg4KBwQABAACCQESA2IEDAoOCgcEAAQAAgkCEgNi
DxEKRAoGBAAEAAIKEgNlBBIaNSBFbmNvZGVkIGFzIGZ1bGx5IHF1YWxpZmllZCAzIHBhcnQ6
IDAtNSAxNSAyOjMwOjQ1LjYKCg4KBwQABAACCgESA2UEDAoOCgcEAAQAAgoCEgNlDxEKHwoG
BAAEAAILEgNoBBMaECBFbmNvZGVkIGFzIFdLVAoKDgoHBAAEAAILARIDaAQNCg4KBwQABAAC
CwISA2gQEgotCgYEAAQAAgwSA2sEERoeIEVuY29kZWQgYXMgYSBkZWNpbWFsIHN0cmluZy4K
Cg4KBwQABAACDAESA2sECwoOCgcEAAQAAgwCEgNrDhAKLQoGBAAEAAINEgNuBBQaHiBFbmNv
ZGVkIGFzIGEgZGVjaW1hbCBzdHJpbmcuCgoOCgcEAAQAAg0BEgNuBA4KDgoHBAAEAAINAhID
bhETCiUKBgQABAACDhIDcQQOGhYgRW5jb2RlZCBhcyBhIHN0cmluZy4KCg4KBwQABAACDgES
A3EECAoOCgcEAAQAAg4CEgNxCw0KRwoGBAAEAAIPEgN0BA8aOCBFbmNvZGVkIGFzIGEgbGlz
dCB3aXRoIHR5cGVzIG1hdGNoaW5nIFR5cGUuYXJyYXlfdHlwZS4KCg4KBwQABAACDwESA3QE
CQoOCgcEAAQAAg8CEgN0DA4KkwEKBgQABAACEBIDeAQQGoMBIEVuY29kZWQgYXMgYSBsaXN0
IHdpdGggZmllbGRzIG9mIHR5cGUgVHlwZS5zdHJ1Y3RfdHlwZVtpXS4gTGlzdCBpcyB1c2Vk
CiBiZWNhdXNlIGEgSlNPTiBvYmplY3QgY2Fubm90IGhhdmUgZHVwbGljYXRlIGZpZWxkIG5h
bWVzLgoKDgoHBAAEAAIQARIDeAQKCg4KBwQABAACEAISA3gNDwqOAQoGBAAEAAIREgN8BA8a
fyBFbmNvZGVkIGFzIGEgcGFpciB3aXRoIHR5cGVzIG1hdGNoaW5nIHJhbmdlX2VsZW1lbnRf
dHlwZS4gUGFpcnMgbXVzdAogYmVnaW4gd2l0aCAiWyIsIGVuZCB3aXRoICIpIiwgYW5kIGJl
IHNlcGFyYXRlZCBieSAiLCAiLgoKDgoHBAAEAAIRARIDfAQJCg4KBwQABAACEQISA3wMDgp9
CgQEAAIAEgSBAQJCGm8gUmVxdWlyZWQuIFRoZSB0b3AgbGV2ZWwgdHlwZSBvZiB0aGlzIGZp
ZWxkLgogQ2FuIGJlIGFueSBHb29nbGVTUUwgZGF0YSB0eXBlIChlLmcuLCAiSU5UNjQiLCAi
REFURSIsICJBUlJBWSIpLgoKDQoFBAACAAYSBIEBAgoKDQoFBAACAAESBIEBCxQKDQoFBAAC
AAMSBIEBFxgKDQoFBAACAAgSBIEBGUEKEAoIBAACAAicCAASBIEBGkAKPgoEBAAIABIGhAEC
jQEDGi4gRm9yIGNvbXBsZXggdHlwZXMsIHRoZSBzdWIgdHlwZSBpbmZvcm1hdGlvbi4KCg0K
BQQACAABEgSEAQgQCkkKBAQAAgESBIYBBC8aOyBUaGUgdHlwZSBvZiB0aGUgYXJyYXkncyBl
bGVtZW50cywgaWYgdHlwZV9raW5kID0gIkFSUkFZIi4KCg0KBQQAAgEGEgSGAQQXCg0KBQQA
AgEBEgSGARgqCg0KBQQAAgEDEgSGAS0uCk0KBAQAAgISBIkBBCoaPyBUaGUgZmllbGRzIG9m
IHRoaXMgc3RydWN0LCBpbiBvcmRlciwgaWYgdHlwZV9raW5kID0gIlNUUlVDVCIuCgoNCgUE
AAICBhIEiQEEGQoNCgUEAAICARIEiQEaJQoNCgUEAAICAxIEiQEoKQpJCgQEAAIDEgSMAQQv
GjsgVGhlIHR5cGUgb2YgdGhlIHJhbmdlJ3MgZWxlbWVudHMsIGlmIHR5cGVfa2luZCA9ICJS
QU5HRSIuCgoNCgUEAAIDBhIEjAEEFwoNCgUEAAIDARIEjAEYKgoNCgUEAAIDAxIEjAEtLgok
CgIEARIGkQEAmQEBGhYgQSBmaWVsZCBvciBhIGNvbHVtbi4KCgsKAwQBARIEkQEIGApSCgQE
AQIAEgSTAQI7GkQgT3B0aW9uYWwuIFRoZSBuYW1lIG9mIHRoaXMgZmllbGQuIENhbiBiZSBh
YnNlbnQgZm9yIHN0cnVjdCBmaWVsZHMuCgoNCgUEAQIABRIEkwECCAoNCgUEAQIAARIEkwEJ
DQoNCgUEAQIAAxIEkwEQEQoNCgUEAQIACBIEkwESOgoQCggEAQIACJwIABIEkwETOQraAQoE
BAECARIEmAECSBrLASBPcHRpb25hbC4gVGhlIHR5cGUgb2YgdGhpcyBwYXJhbWV0ZXIuIEFi
c2VudCBpZiBub3QgZXhwbGljaXRseQogc3BlY2lmaWVkIChlLmcuLCBDUkVBVEUgRlVOQ1RJ
T04gc3RhdGVtZW50IGNhbiBvbWl0IHRoZSByZXR1cm4gdHlwZTsKIGluIHRoaXMgY2FzZSB0
aGUgb3V0cHV0IHBhcmFtZXRlciBkb2VzIG5vdCBoYXZlIHRoaXMgInR5cGUiIGZpZWxkKS4K
Cg0KBQQBAgEGEgSYAQIVCg0KBQQBAgEBEgSYARYaCg0KBQQBAgEDEgSYAR0eCg0KBQQBAgEI
EgSYAR9HChAKCAQBAgEInAgAEgSYASBGCjgKAgQCEgacAQCfAQEaKiBUaGUgcmVwcmVzZW50
YXRpb24gb2YgYSBTUUwgU1RSVUNUIHR5cGUuCgoLCgMEAgESBJwBCB0KKQoEBAICABIEngEC
JxobIEZpZWxkcyB3aXRoaW4gdGhlIHN0cnVjdC4KCg0KBQQCAgAEEgSeAQIKCg0KBQQCAgAG
EgSeAQsbCg0KBQQCAgABEgSeARwiCg0KBQQCAgADEgSeASUmChwKAgQDEgaiAQClAQEaDiBB
IHRhYmxlIHR5cGUKCgsKAwQDARIEogEIHAouCgQEAwIAEgSkAQIoGiAgVGhlIGNvbHVtbnMg
aW4gdGhpcyB0YWJsZSB0eXBlCgoNCgUEAwIABBIEpAECCgoNCgUEAwIABhIEpAELGwoNCgUE
AwIAARIEpAEcIwoNCgUEAwIAAxIEpAEmJ2IGcHJvdG8z
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType ===
    # Fields for StandardSqlDataType
    # Field: type_kind Type: 14 (.google.cloud.bigquery.v2.StandardSqlDataType.TypeKind)
    # Field: array_element_type Type: 11 (.google.cloud.bigquery.v2.StandardSqlDataType)
    # Field: struct_type Type: 11 (.google.cloud.bigquery.v2.StandardSqlStructType)
    # Field: range_element_type Type: 11 (.google.cloud.bigquery.v2.StandardSqlDataType)

# Enum: Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind
{
    package Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind;
    use constant {
        TYPE_KIND_UNSPECIFIED => 0,
        INT64 => 2,
        BOOL => 5,
        FLOAT64 => 7,
        STRING => 8,
        BYTES => 9,
        TIMESTAMP => 19,
        DATE => 10,
        TIME => 20,
        DATETIME => 21,
        INTERVAL => 26,
        GEOGRAPHY => 22,
        NUMERIC => 23,
        BIGNUMERIC => 24,
        JSON => 25,
        ARRAY => 16,
        STRUCT => 17,
        RANGE => 29,
    };
}
our $StandardSqlDataType_TYPE_KIND_UNSPECIFIED = 0;
our $StandardSqlDataType_INT64 = 2;
our $StandardSqlDataType_BOOL = 5;
our $StandardSqlDataType_FLOAT64 = 7;
our $StandardSqlDataType_STRING = 8;
our $StandardSqlDataType_BYTES = 9;
our $StandardSqlDataType_TIMESTAMP = 19;
our $StandardSqlDataType_DATE = 10;
our $StandardSqlDataType_TIME = 20;
our $StandardSqlDataType_DATETIME = 21;
our $StandardSqlDataType_INTERVAL = 26;
our $StandardSqlDataType_GEOGRAPHY = 22;
our $StandardSqlDataType_NUMERIC = 23;
our $StandardSqlDataType_BIGNUMERIC = 24;
our $StandardSqlDataType_JSON = 25;
our $StandardSqlDataType_ARRAY = 16;
our $StandardSqlDataType_STRUCT = 17;
our $StandardSqlDataType_RANGE = 29;

# === Message: Google::Cloud::Bigquery::V2::StandardSql::StandardSqlField ===
    # Fields for StandardSqlField
    # Field: name Type: 9 ()
    # Field: type Type: 11 (.google.cloud.bigquery.v2.StandardSqlDataType)

# === Message: Google::Cloud::Bigquery::V2::StandardSql::StandardSqlStructType ===
    # Fields for StandardSqlStructType
    # Field: fields Type: 11 (.google.cloud.bigquery.v2.StandardSqlField)

# === Message: Google::Cloud::Bigquery::V2::StandardSql::StandardSqlTableType ===
    # Fields for StandardSqlTableType
    # Field: columns Type: 11 (.google.cloud.bigquery.v2.StandardSqlField)

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::V2::StandardSql - Compiled Protocol Buffers messages for google/cloud/bigquery/v2/standard_sql.proto

=head1 SYNOPSIS

    use Google::Cloud::Bigquery::V2::StandardSql;

    my $msg = Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType->new({
        type_kind => $type_kind,
        array_element_type => $array_element_type,
        struct_type => $struct_type,
        range_element_type => $range_element_type,
    });

    # Read or update a field
    my $val = $msg->type_kind();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/v2/standard_sql.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType

The data type of a variable such as a function argument.
Examples include:

* INT64: `{"typeKind": "INT64"}`

* ARRAY<STRING>:

    {
      "typeKind": "ARRAY",
      "arrayElementType": {"typeKind": "STRING"}
    }

* STRUCT<x STRING, y ARRAY<DATE>>:

    {
      "typeKind": "STRUCT",
      "structType":
      {
        "fields":
        [
          {
            "name": "x",
            "type": {"typeKind": "STRING"}
          },
          {
            "name": "y",
            "type":
            {
              "typeKind": "ARRAY",
              "arrayElementType": {"typeKind": "DATE"}
            }
          }
        ]
      }
    }

* RANGE<DATE>:

    {
      "typeKind": "RANGE",
      "rangeElementType": {"typeKind": "DATE"}
    }

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->type_kind() >> / C<< $msg->type_kind($value) >>

Type: C<Enum> (L<Google::Cloud::Bigquery::V2::StandardSqlDataType::TypeKind>)

Required. The top level type of this field.
Can be any GoogleSQL data type (e.g., "INT64", "DATE", "ARRAY").

=item * C<< $msg->array_element_type() >> / C<< $msg->array_element_type($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType>)

The type of the array's elements, if type_kind = "ARRAY".

=item * C<< $msg->struct_type() >> / C<< $msg->struct_type($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlStructType>)

The fields of this struct, in order, if type_kind = "STRUCT".

=item * C<< $msg->range_element_type() >> / C<< $msg->range_element_type($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType>)

The type of the range's elements, if type_kind = "RANGE".

=back

=head3 Enum: Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind> (e.g. C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::TYPE_KIND_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::TYPE_KIND_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::INT64> => C<2>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::BOOL> => C<5>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::FLOAT64> => C<7>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::STRING> => C<8>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::BYTES> => C<9>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::TIMESTAMP> => C<19>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::DATE> => C<10>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::TIME> => C<20>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::DATETIME> => C<21>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::INTERVAL> => C<26>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::GEOGRAPHY> => C<22>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::NUMERIC> => C<23>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::BIGNUMERIC> => C<24>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::JSON> => C<25>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::ARRAY> => C<16>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::STRUCT> => C<17>

=item * C<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType::TypeKind::RANGE> => C<29>

=back

=head2 Google::Cloud::Bigquery::V2::StandardSql::StandardSqlField

A field or a column.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->name() >> / C<< $msg->name($value) >>

Type: C<String>

Optional. The name of this field. Can be absent for struct fields.

=item * C<< $msg->type() >> / C<< $msg->type($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlDataType>)

Optional. The type of this parameter. Absent if not explicitly
specified (e.g., CREATE FUNCTION statement can omit the return type;
in this case the output parameter does not have this "type" field).

=back

=head2 Google::Cloud::Bigquery::V2::StandardSql::StandardSqlStructType

The representation of a SQL STRUCT type.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->fields() >> / C<< $msg->fields($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlField>)

Fields within the struct.

=back

=head2 Google::Cloud::Bigquery::V2::StandardSql::StandardSqlTableType

A table type

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->columns() >> / C<< $msg->columns($value) >>

Type: C<Message> (L<Google::Cloud::Bigquery::V2::StandardSql::StandardSqlField>)

The columns in this table type

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::V2::StandardSql::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
