package Google::Cloud::Bigquery::V2::ManagedTableType;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
CjFnb29nbGUvY2xvdWQvYmlncXVlcnkvdjIvbWFuYWdlZF90YWJsZV90eXBlLnByb3RvEhhn
b29nbGUuY2xvdWQuYmlncXVlcnkudjIqTwoQTWFuYWdlZFRhYmxlVHlwZRIiCh5NQU5BR0VE
X1RBQkxFX1RZUEVfVU5TUEVDSUZJRUQQABIKCgZOQVRJVkUQARILCgdCSUdMQUtFEAJCdAoc
Y29tLmdvb2dsZS5jbG91ZC5iaWdxdWVyeS52MkIVTWFuYWdlZFRhYmxlVHlwZVByb3RvUAFa
O2Nsb3VkLmdvb2dsZS5jb20vZ28vYmlncXVlcnkvdjIvYXBpdjIvYmlncXVlcnlwYjtiaWdx
dWVyeXBiSpcICgYSBA4AIQEKvAQKAQwSAw4AEjKxBCBDb3B5cmlnaHQgMjAyNiBHb29nbGUg
TExDCgogTGljZW5zZWQgdW5kZXIgdGhlIEFwYWNoZSBMaWNlbnNlLCBWZXJzaW9uIDIuMCAo
dGhlICJMaWNlbnNlIik7CiB5b3UgbWF5IG5vdCB1c2UgdGhpcyBmaWxlIGV4Y2VwdCBpbiBj
b21wbGlhbmNlIHdpdGggdGhlIExpY2Vuc2UuCiBZb3UgbWF5IG9idGFpbiBhIGNvcHkgb2Yg
dGhlIExpY2Vuc2UgYXQKCiAgICAgaHR0cDovL3d3dy5hcGFjaGUub3JnL2xpY2Vuc2VzL0xJ
Q0VOU0UtMi4wCgogVW5sZXNzIHJlcXVpcmVkIGJ5IGFwcGxpY2FibGUgbGF3IG9yIGFncmVl
ZCB0byBpbiB3cml0aW5nLCBzb2Z0d2FyZQogZGlzdHJpYnV0ZWQgdW5kZXIgdGhlIExpY2Vu
c2UgaXMgZGlzdHJpYnV0ZWQgb24gYW4gIkFTIElTIiBCQVNJUywKIFdJVEhPVVQgV0FSUkFO
VElFUyBPUiBDT05ESVRJT05TIE9GIEFOWSBLSU5ELCBlaXRoZXIgZXhwcmVzcyBvciBpbXBs
aWVkLgogU2VlIHRoZSBMaWNlbnNlIGZvciB0aGUgc3BlY2lmaWMgbGFuZ3VhZ2UgZ292ZXJu
aW5nIHBlcm1pc3Npb25zIGFuZAogbGltaXRhdGlvbnMgdW5kZXIgdGhlIExpY2Vuc2UuCgoI
CgECEgMQACEKCAoBCBIDEgBSCgkKAggLEgMSAFIKCAoBCBIDEwAiCgkKAggKEgMTACIKCAoB
CBIDFAA2CgkKAggIEgMUADYKCAoBCBIDFQA1CgkKAggBEgMVADUKTAoCBQASBBgAIQEaQCBU
aGUgY2xhc3NpZmljYXRpb24gb2YgbWFuYWdlZCB0YWJsZSB0eXBlcyB0aGF0IGNhbiBiZSBj
cmVhdGVkLgoKCgoDBQABEgMYBRUKLwoEBQACABIDGgIlGiIgTm8gbWFuYWdlZCB0YWJsZSB0
eXBlIHNwZWNpZmllZC4KCgwKBQUAAgABEgMaAiAKDAoFBQACAAISAxojJAo8CgQFAAIBEgMd
Ag0aLyBUaGUgbWFuYWdlZCB0YWJsZSBpcyBhIG5hdGl2ZSBCaWdRdWVyeSB0YWJsZS4KCgwK
BQUAAgEBEgMdAggKDAoFBQACAQISAx0LDApTCgQFAAICEgMgAg4aRiBUaGUgbWFuYWdlZCB0
YWJsZSBpcyBhIEJpZ0xha2UgdGFibGUgZm9yIEFwYWNoZSBJY2ViZXJnIGluIEJpZ1F1ZXJ5
LgoKDAoFBQACAgESAyACCQoMCgUFAAICAhIDIAwNYgZwcm90bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Bigquery::V2::ManagedTableType::ManagedTableType ===
{
    package Google::Cloud::Bigquery::V2::ManagedTableType::ManagedTableType;
    use constant {
        MANAGED_TABLE_TYPE_UNSPECIFIED => 0,
        NATIVE => 1,
        BIGLAKE => 2,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::V2::ManagedTableType - Compiled Protocol Buffers messages for google/cloud/bigquery/v2/managed_table_type.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/v2/managed_table_type.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Bigquery::V2::ManagedTableType::ManagedTableType

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::ManagedTableType::ManagedTableType> (e.g. C<Google::Cloud::Bigquery::V2::ManagedTableType::ManagedTableType::MANAGED_TABLE_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::ManagedTableType::ManagedTableType::MANAGED_TABLE_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::V2::ManagedTableType::ManagedTableType::NATIVE> => C<1>

=item * C<Google::Cloud::Bigquery::V2::ManagedTableType::ManagedTableType::BIGLAKE> => C<2>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::V2::ManagedTableType::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
