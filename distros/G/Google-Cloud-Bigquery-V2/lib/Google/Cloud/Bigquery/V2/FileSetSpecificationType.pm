package Google::Cloud::Bigquery::V2::FileSetSpecificationType;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
Cjpnb29nbGUvY2xvdWQvYmlncXVlcnkvdjIvZmlsZV9zZXRfc3BlY2lmaWNhdGlvbl90eXBl
LnByb3RvEhhnb29nbGUuY2xvdWQuYmlncXVlcnkudjIqbwoPRmlsZVNldFNwZWNUeXBlEigK
JEZJTEVfU0VUX1NQRUNfVFlQRV9GSUxFX1NZU1RFTV9NQVRDSBAAEjIKLkZJTEVfU0VUX1NQ
RUNfVFlQRV9ORVdfTElORV9ERUxJTUlURURfTUFOSUZFU1QQAUJ8Chxjb20uZ29vZ2xlLmNs
b3VkLmJpZ3F1ZXJ5LnYyQh1GaWxlU2V0U3BlY2lmaWNhdGlvblR5cGVQcm90b1ABWjtjbG91
ZC5nb29nbGUuY29tL2dvL2JpZ3F1ZXJ5L3YyL2FwaXYyL2JpZ3F1ZXJ5cGI7YmlncXVlcnlw
Ykr+CAoGEgQOACEBCrwECgEMEgMOABIysQQgQ29weXJpZ2h0IDIwMjYgR29vZ2xlIExMQwoK
IExpY2Vuc2VkIHVuZGVyIHRoZSBBcGFjaGUgTGljZW5zZSwgVmVyc2lvbiAyLjAgKHRoZSAi
TGljZW5zZSIpOwogeW91IG1heSBub3QgdXNlIHRoaXMgZmlsZSBleGNlcHQgaW4gY29tcGxp
YW5jZSB3aXRoIHRoZSBMaWNlbnNlLgogWW91IG1heSBvYnRhaW4gYSBjb3B5IG9mIHRoZSBM
aWNlbnNlIGF0CgogICAgIGh0dHA6Ly93d3cuYXBhY2hlLm9yZy9saWNlbnNlcy9MSUNFTlNF
LTIuMAoKIFVubGVzcyByZXF1aXJlZCBieSBhcHBsaWNhYmxlIGxhdyBvciBhZ3JlZWQgdG8g
aW4gd3JpdGluZywgc29mdHdhcmUKIGRpc3RyaWJ1dGVkIHVuZGVyIHRoZSBMaWNlbnNlIGlz
IGRpc3RyaWJ1dGVkIG9uIGFuICJBUyBJUyIgQkFTSVMsCiBXSVRIT1VUIFdBUlJBTlRJRVMg
T1IgQ09ORElUSU9OUyBPRiBBTlkgS0lORCwgZWl0aGVyIGV4cHJlc3Mgb3IgaW1wbGllZC4K
IFNlZSB0aGUgTGljZW5zZSBmb3IgdGhlIHNwZWNpZmljIGxhbmd1YWdlIGdvdmVybmluZyBw
ZXJtaXNzaW9ucyBhbmQKIGxpbWl0YXRpb25zIHVuZGVyIHRoZSBMaWNlbnNlLgoKCAoBAhID
EAAhCggKAQgSAxIAUgoJCgIICxIDEgBSCggKAQgSAxMAIgoJCgIIChIDEwAiCggKAQgSAxQA
PgoJCgIICBIDFAA+CggKAQgSAxUANQoJCgIIARIDFQA1CmAKAgUAEgQZACEBGlQgVGhpcyBl
bnVtIGRlZmluZXMgaG93IHRvIGludGVycHJldCBzb3VyY2UgVVJJcyBmb3IgbG9hZCBqb2Jz
IGFuZCBleHRlcm5hbAogdGFibGVzLgoKCgoDBQABEgMZBRQKkgEKBAUAAgASAxwCKxqEASBU
aGlzIG9wdGlvbiBleHBhbmRzIHNvdXJjZSBVUklzIGJ5IGxpc3RpbmcgZmlsZXMgZnJvbSB0
aGUgb2JqZWN0IHN0b3JlLiBJdAogaXMgdGhlIGRlZmF1bHQgYmVoYXZpb3IgaWYgRmlsZVNl
dFNwZWNUeXBlIGlzIG5vdCBzZXQuCgoMCgUFAAIAARIDHAImCgwKBQUAAgACEgMcKSoKmwEK
BAUAAgESAyACNRqNASBUaGlzIG9wdGlvbiBpbmRpY2F0ZXMgdGhhdCB0aGUgcHJvdmlkZWQg
VVJJcyBhcmUgbmV3bGluZS1kZWxpbWl0ZWQgbWFuaWZlc3QKIGZpbGVzLCB3aXRoIG9uZSBV
UkkgcGVyIGxpbmUuIFdpbGRjYXJkIFVSSXMgYXJlIG5vdCBzdXBwb3J0ZWQuCgoMCgUFAAIB
ARIDIAIwCgwKBQUAAgECEgMgMzRiBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Bigquery::V2::FileSetSpecificationType::FileSetSpecType ===
{
    package Google::Cloud::Bigquery::V2::FileSetSpecificationType::FileSetSpecType;
    use constant {
        FILE_SET_SPEC_TYPE_FILE_SYSTEM_MATCH => 0,
        FILE_SET_SPEC_TYPE_NEW_LINE_DELIMITED_MANIFEST => 1,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::V2::FileSetSpecificationType - Compiled Protocol Buffers messages for google/cloud/bigquery/v2/file_set_specification_type.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/v2/file_set_specification_type.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Bigquery::V2::FileSetSpecificationType::FileSetSpecType

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::FileSetSpecificationType::FileSetSpecType> (e.g. C<Google::Cloud::Bigquery::V2::FileSetSpecificationType::FileSetSpecType::FILE_SET_SPEC_TYPE_FILE_SYSTEM_MATCH>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::FileSetSpecificationType::FileSetSpecType::FILE_SET_SPEC_TYPE_FILE_SYSTEM_MATCH> => C<0>

=item * C<Google::Cloud::Bigquery::V2::FileSetSpecificationType::FileSetSpecType::FILE_SET_SPEC_TYPE_NEW_LINE_DELIMITED_MANIFEST> => C<1>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::V2::FileSetSpecificationType::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
