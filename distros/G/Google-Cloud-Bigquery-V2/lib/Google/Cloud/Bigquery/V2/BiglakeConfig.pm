package Google::Cloud::Bigquery::V2::BiglakeConfig;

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
Ci1nb29nbGUvY2xvdWQvYmlncXVlcnkvdjIvYmlnbGFrZV9jb25maWcucHJvdG8SGGdvb2ds
ZS5jbG91ZC5iaWdxdWVyeS52MhofZ29vZ2xlL2FwaS9maWVsZF9iZWhhdmlvci5wcm90byKd
AwoUQmlnTGFrZUNvbmZpZ3VyYXRpb24SKAoNY29ubmVjdGlvbl9pZBgBIAEoCUID4EEBUgxj
b25uZWN0aW9uSWQSJAoLc3RvcmFnZV91cmkYAiABKAlCA+BBAVIKc3RvcmFnZVVyaRJfCgtm
aWxlX2Zvcm1hdBgDIAEoDjI5Lmdvb2dsZS5jbG91ZC5iaWdxdWVyeS52Mi5CaWdMYWtlQ29u
ZmlndXJhdGlvbi5GaWxlRm9ybWF0QgPgQQFSCmZpbGVGb3JtYXQSYgoMdGFibGVfZm9ybWF0
GAQgASgOMjouZ29vZ2xlLmNsb3VkLmJpZ3F1ZXJ5LnYyLkJpZ0xha2VDb25maWd1cmF0aW9u
LlRhYmxlRm9ybWF0QgPgQQFSC3RhYmxlRm9ybWF0IjYKCkZpbGVGb3JtYXQSGwoXRklMRV9G
T1JNQVRfVU5TUEVDSUZJRUQQABILCgdQQVJRVUVUEAEiOAoLVGFibGVGb3JtYXQSHAoYVEFC
TEVfRk9STUFUX1VOU1BFQ0lGSUVEEAASCwoHSUNFQkVSRxABQnEKHGNvbS5nb29nbGUuY2xv
dWQuYmlncXVlcnkudjJCEkJpZ0xha2VDb25maWdQcm90b1ABWjtjbG91ZC5nb29nbGUuY29t
L2dvL2JpZ3F1ZXJ5L3YyL2FwaXYyL2JpZ3F1ZXJ5cGI7YmlncXVlcnlwYkq6EQoGEgQOAD4B
CrwECgEMEgMOABIysQQgQ29weXJpZ2h0IDIwMjYgR29vZ2xlIExMQwoKIExpY2Vuc2VkIHVu
ZGVyIHRoZSBBcGFjaGUgTGljZW5zZSwgVmVyc2lvbiAyLjAgKHRoZSAiTGljZW5zZSIpOwog
eW91IG1heSBub3QgdXNlIHRoaXMgZmlsZSBleGNlcHQgaW4gY29tcGxpYW5jZSB3aXRoIHRo
ZSBMaWNlbnNlLgogWW91IG1heSBvYnRhaW4gYSBjb3B5IG9mIHRoZSBMaWNlbnNlIGF0Cgog
ICAgIGh0dHA6Ly93d3cuYXBhY2hlLm9yZy9saWNlbnNlcy9MSUNFTlNFLTIuMAoKIFVubGVz
cyByZXF1aXJlZCBieSBhcHBsaWNhYmxlIGxhdyBvciBhZ3JlZWQgdG8gaW4gd3JpdGluZywg
c29mdHdhcmUKIGRpc3RyaWJ1dGVkIHVuZGVyIHRoZSBMaWNlbnNlIGlzIGRpc3RyaWJ1dGVk
IG9uIGFuICJBUyBJUyIgQkFTSVMsCiBXSVRIT1VUIFdBUlJBTlRJRVMgT1IgQ09ORElUSU9O
UyBPRiBBTlkgS0lORCwgZWl0aGVyIGV4cHJlc3Mgb3IgaW1wbGllZC4KIFNlZSB0aGUgTGlj
ZW5zZSBmb3IgdGhlIHNwZWNpZmljIGxhbmd1YWdlIGdvdmVybmluZyBwZXJtaXNzaW9ucyBh
bmQKIGxpbWl0YXRpb25zIHVuZGVyIHRoZSBMaWNlbnNlLgoKCAoBAhIDEAAhCgkKAgMAEgMS
ACkKCAoBCBIDFABSCgkKAggLEgMUAFIKCAoBCBIDFQAiCgkKAggKEgMVACIKCAoBCBIDFgAz
CgkKAggIEgMWADMKCAoBCBIDFwA1CgkKAggBEgMXADUKZgoCBAASBBsAPgEaWiBDb25maWd1
cmF0aW9uIGZvciBCaWdRdWVyeSB0YWJsZXMgZm9yIEFwYWNoZSBJY2ViZXJnIChmb3JtZXJs
eSBCaWdMYWtlCiBtYW5hZ2VkIHRhYmxlcy4pCgoKCgMEAAESAxsIHApOCgQEAAQAEgQdAiMD
GkAgU3VwcG9ydGVkIGZpbGUgZm9ybWF0cyBmb3IgQmlnUXVlcnkgdGFibGVzIGZvciBBcGFj
aGUgSWNlYmVyZy4KCgwKBQQABAABEgMdBxEKHwoGBAAEAAIAEgMfBCAaECBEZWZhdWx0IFZh
bHVlLgoKDgoHBAAEAAIAARIDHwQbCg4KBwQABAACAAISAx8eHwonCgYEAAQAAgESAyIEEBoY
IEFwYWNoZSBQYXJxdWV0IGZvcm1hdC4KCg4KBwQABAACAQESAyIECwoOCgcEAAQAAgECEgMi
Dg8KTwoEBAAEARIEJgIsAxpBIFN1cHBvcnRlZCB0YWJsZSBmb3JtYXRzIGZvciBCaWdRdWVy
eSB0YWJsZXMgZm9yIEFwYWNoZSBJY2ViZXJnLgoKDAoFBAAEAQESAyYHEgofCgYEAAQBAgAS
AygEIRoQIERlZmF1bHQgVmFsdWUuCgoOCgcEAAQBAgABEgMoBBwKDgoHBAAEAQIAAhIDKB8g
CicKBgQABAECARIDKwQQGhggQXBhY2hlIEljZWJlcmcgZm9ybWF0LgoKDgoHBAAEAQIBARID
KwQLCg4KBwQABAECAQISAysODwqkAgoEBAACABIDMgJEGpYCIE9wdGlvbmFsLiBUaGUgY29u
bmVjdGlvbiBzcGVjaWZ5aW5nIHRoZSBjcmVkZW50aWFscyB0byBiZSB1c2VkIHRvIHJlYWQg
YW5kCiB3cml0ZSB0byBleHRlcm5hbCBzdG9yYWdlLCBzdWNoIGFzIENsb3VkIFN0b3JhZ2Uu
IFRoZSBjb25uZWN0aW9uX2lkIGNhbgogaGF2ZSB0aGUgZm9ybSBge3Byb2plY3R9Lntsb2Nh
dGlvbn0ue2Nvbm5lY3Rpb25faWR9YCBvcgogYHByb2plY3RzL3twcm9qZWN0fS9sb2NhdGlv
bnMve2xvY2F0aW9ufS9jb25uZWN0aW9ucy97Y29ubmVjdGlvbl9pZH0iLgoKDAoFBAACAAUS
AzICCAoMCgUEAAIAARIDMgkWCgwKBQQAAgADEgMyGRoKDAoFBAACAAgSAzIbQwoPCggEAAIA
CJwIABIDMhxCCtoBCgQEAAIBEgM3AkIazAEgT3B0aW9uYWwuIFRoZSBmdWxseSBxdWFsaWZp
ZWQgbG9jYXRpb24gcHJlZml4IG9mIHRoZSBleHRlcm5hbCBmb2xkZXIgd2hlcmUKIHRhYmxl
IGRhdGEgaXMgc3RvcmVkLiBUaGUgJyonIHdpbGRjYXJkIGNoYXJhY3RlciBpcyBub3QgYWxs
b3dlZC4gVGhlIFVSSQogc2hvdWxkIGJlIGluIHRoZSBmb3JtYXQgYGdzOi8vYnVja2V0L3Bh
dGhfdG9fdGFibGUvYAoKDAoFBAACAQUSAzcCCAoMCgUEAAIBARIDNwkUCgwKBQQAAgEDEgM3
FxgKDAoFBAACAQgSAzcZQQoPCggEAAIBCJwIABIDNxpACkUKBAQAAgISAzoCRho4IE9wdGlv
bmFsLiBUaGUgZmlsZSBmb3JtYXQgdGhlIHRhYmxlIGRhdGEgaXMgc3RvcmVkIGluLgoKDAoF
BAACAgYSAzoCDAoMCgUEAAICARIDOg0YCgwKBQQAAgIDEgM6GxwKDAoFBAACAggSAzodRQoP
CggEAAICCJwIABIDOh5EClQKBAQAAgMSAz0CSBpHIE9wdGlvbmFsLiBUaGUgdGFibGUgZm9y
bWF0IHRoZSBtZXRhZGF0YSBvbmx5IHNuYXBzaG90cyBhcmUgc3RvcmVkIGluLgoKDAoFBAAC
AwYSAz0CDQoMCgUEAAIDARIDPQ4aCgwKBQQAAgMDEgM9HR4KDAoFBAACAwgSAz0fRwoPCggE
AAIDCJwIABIDPSBGYgZwcm90bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration ===
    # Fields for BigLakeConfiguration
    # Field: connection_id Type: 9 ()
    # Field: storage_uri Type: 9 ()
    # Field: file_format Type: 14 (.google.cloud.bigquery.v2.BigLakeConfiguration.FileFormat)
    # Field: table_format Type: 14 (.google.cloud.bigquery.v2.BigLakeConfiguration.TableFormat)

# Enum: Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::FileFormat
{
    package Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::FileFormat;
    use constant {
        FILE_FORMAT_UNSPECIFIED => 0,
        PARQUET => 1,
    };
}
our $BigLakeConfiguration_FILE_FORMAT_UNSPECIFIED = 0;
our $BigLakeConfiguration_PARQUET = 1;

# Enum: Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::TableFormat
{
    package Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::TableFormat;
    use constant {
        TABLE_FORMAT_UNSPECIFIED => 0,
        ICEBERG => 1,
    };
}
our $BigLakeConfiguration_TABLE_FORMAT_UNSPECIFIED = 0;
our $BigLakeConfiguration_ICEBERG = 1;

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::V2::BiglakeConfig - Compiled Protocol Buffers messages for google/cloud/bigquery/v2/biglake_config.proto

=head1 SYNOPSIS

    use Google::Cloud::Bigquery::V2::BiglakeConfig;

    my $msg = Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration->new({
        connection_id => $connection_id,
        storage_uri => $storage_uri,
        file_format => $file_format,
        table_format => $table_format,
    });

    # Read or update a field
    my $val = $msg->connection_id();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/v2/biglake_config.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration

Configuration for BigQuery tables for Apache Iceberg (formerly BigLake
managed tables.)

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->connection_id() >> / C<< $msg->connection_id($value) >>

Type: C<String>

Optional. The connection specifying the credentials to be used to read and
write to external storage, such as Cloud Storage. The connection_id can
have the form `{project}.{location}.{connection_id}` or
`projects/{project}/locations/{location}/connections/{connection_id}".

=item * C<< $msg->storage_uri() >> / C<< $msg->storage_uri($value) >>

Type: C<String>

Optional. The fully qualified location prefix of the external folder where
table data is stored. The '*' wildcard character is not allowed. The URI
should be in the format `gs://bucket/path_to_table/`

=item * C<< $msg->file_format() >> / C<< $msg->file_format($value) >>

Type: C<Enum> (L<Google::Cloud::Bigquery::V2::BigLakeConfiguration::FileFormat>)

Optional. The file format the table data is stored in.

=item * C<< $msg->table_format() >> / C<< $msg->table_format($value) >>

Type: C<Enum> (L<Google::Cloud::Bigquery::V2::BigLakeConfiguration::TableFormat>)

Optional. The table format the metadata only snapshots are stored in.

=back

=head3 Enum: Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::FileFormat

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::FileFormat> (e.g. C<Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::FileFormat::FILE_FORMAT_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::FileFormat::FILE_FORMAT_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::FileFormat::PARQUET> => C<1>

=back

=head3 Enum: Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::TableFormat

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::TableFormat> (e.g. C<Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::TableFormat::TABLE_FORMAT_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::TableFormat::TABLE_FORMAT_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::V2::BiglakeConfig::BigLakeConfiguration::TableFormat::ICEBERG> => C<1>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::V2::BiglakeConfig::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
