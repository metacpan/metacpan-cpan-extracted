package Google::Cloud::Bigquery::V2::DecimalTargetTypes;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
CjNnb29nbGUvY2xvdWQvYmlncXVlcnkvdjIvZGVjaW1hbF90YXJnZXRfdHlwZXMucHJvdG8S
GGdvb2dsZS5jbG91ZC5iaWdxdWVyeS52MiphChFEZWNpbWFsVGFyZ2V0VHlwZRIjCh9ERUNJ
TUFMX1RBUkdFVF9UWVBFX1VOU1BFQ0lGSUVEEAASCwoHTlVNRVJJQxABEg4KCkJJR05VTUVS
SUMQAhIKCgZTVFJJTkcQA0J2Chxjb20uZ29vZ2xlLmNsb3VkLmJpZ3F1ZXJ5LnYyQhdEZWNp
bWFsVGFyZ2V0VHlwZXNQcm90b1ABWjtjbG91ZC5nb29nbGUuY29tL2dvL2JpZ3F1ZXJ5L3Yy
L2FwaXYyL2JpZ3F1ZXJ5cGI7YmlncXVlcnlwYkrvCAoGEgQOACcBCrwECgEMEgMOABIysQQg
Q29weXJpZ2h0IDIwMjYgR29vZ2xlIExMQwoKIExpY2Vuc2VkIHVuZGVyIHRoZSBBcGFjaGUg
TGljZW5zZSwgVmVyc2lvbiAyLjAgKHRoZSAiTGljZW5zZSIpOwogeW91IG1heSBub3QgdXNl
IHRoaXMgZmlsZSBleGNlcHQgaW4gY29tcGxpYW5jZSB3aXRoIHRoZSBMaWNlbnNlLgogWW91
IG1heSBvYnRhaW4gYSBjb3B5IG9mIHRoZSBMaWNlbnNlIGF0CgogICAgIGh0dHA6Ly93d3cu
YXBhY2hlLm9yZy9saWNlbnNlcy9MSUNFTlNFLTIuMAoKIFVubGVzcyByZXF1aXJlZCBieSBh
cHBsaWNhYmxlIGxhdyBvciBhZ3JlZWQgdG8gaW4gd3JpdGluZywgc29mdHdhcmUKIGRpc3Ry
aWJ1dGVkIHVuZGVyIHRoZSBMaWNlbnNlIGlzIGRpc3RyaWJ1dGVkIG9uIGFuICJBUyBJUyIg
QkFTSVMsCiBXSVRIT1VUIFdBUlJBTlRJRVMgT1IgQ09ORElUSU9OUyBPRiBBTlkgS0lORCwg
ZWl0aGVyIGV4cHJlc3Mgb3IgaW1wbGllZC4KIFNlZSB0aGUgTGljZW5zZSBmb3IgdGhlIHNw
ZWNpZmljIGxhbmd1YWdlIGdvdmVybmluZyBwZXJtaXNzaW9ucyBhbmQKIGxpbWl0YXRpb25z
IHVuZGVyIHRoZSBMaWNlbnNlLgoKCAoBAhIDEAAhCggKAQgSAxIAUgoJCgIICxIDEgBSCggK
AQgSAxMAIgoJCgIIChIDEwAiCggKAQgSAxQAOAoJCgIICBIDFAA4CggKAQgSAxUANQoJCgII
ARIDFQA1CmEKAgUAEgQZACcBGlUgVGhlIGRhdGEgdHlwZXMgdGhhdCBjb3VsZCBiZSB1c2Vk
IGFzIGEgdGFyZ2V0IHR5cGUgd2hlbiBjb252ZXJ0aW5nIGRlY2ltYWwKIHZhbHVlcy4KCgoK
AwUAARIDGQUWChwKBAUAAgASAxsCJhoPIEludmFsaWQgdHlwZS4KCgwKBQUAAgABEgMbAiEK
DAoFBQACAAISAxskJQpCCgQFAAIBEgMfAg4aNSBEZWNpbWFsIHZhbHVlcyBjb3VsZCBiZSBj
b252ZXJ0ZWQgdG8gTlVNRVJJQwogdHlwZS4KCgwKBQUAAgEBEgMfAgkKDAoFBQACAQISAx8M
DQpFCgQFAAICEgMjAhEaOCBEZWNpbWFsIHZhbHVlcyBjb3VsZCBiZSBjb252ZXJ0ZWQgdG8g
QklHTlVNRVJJQwogdHlwZS4KCgwKBQUAAgIBEgMjAgwKDAoFBQACAgISAyMPEApACgQFAAID
EgMmAg0aMyBEZWNpbWFsIHZhbHVlcyBjb3VsZCBiZSBjb252ZXJ0ZWQgdG8gU1RSSU5HIHR5
cGUuCgoMCgUFAAIDARIDJgIICgwKBQUAAgMCEgMmCwxiBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType ===
{
    package Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType;
    use constant {
        DECIMAL_TARGET_TYPE_UNSPECIFIED => 0,
        NUMERIC => 1,
        BIGNUMERIC => 2,
        STRING => 3,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::V2::DecimalTargetTypes - Compiled Protocol Buffers messages for google/cloud/bigquery/v2/decimal_target_types.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/v2/decimal_target_types.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType> (e.g. C<Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType::DECIMAL_TARGET_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType::DECIMAL_TARGET_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType::NUMERIC> => C<1>

=item * C<Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType::BIGNUMERIC> => C<2>

=item * C<Google::Cloud::Bigquery::V2::DecimalTargetTypes::DecimalTargetType::STRING> => C<3>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::V2::DecimalTargetTypes::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
