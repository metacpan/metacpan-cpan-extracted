package Google::Cloud::Bigquery::V2::JsonExtension;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
Ci1nb29nbGUvY2xvdWQvYmlncXVlcnkvdjIvanNvbl9leHRlbnNpb24ucHJvdG8SGGdvb2ds
ZS5jbG91ZC5iaWdxdWVyeS52Mio8Cg1Kc29uRXh0ZW5zaW9uEh4KGkpTT05fRVhURU5TSU9O
X1VOU1BFQ0lGSUVEEAASCwoHR0VPSlNPThABQnEKHGNvbS5nb29nbGUuY2xvdWQuYmlncXVl
cnkudjJCEkpzb25FeHRlbnNpb25Qcm90b1ABWjtjbG91ZC5nb29nbGUuY29tL2dvL2JpZ3F1
ZXJ5L3YyL2FwaXYyL2JpZ3F1ZXJ5cGI7YmlncXVlcnlwYkqhCQoGEgQOACEBCrwECgEMEgMO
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
YXRpb25zIHVuZGVyIHRoZSBMaWNlbnNlLgoKCAoBAhIDEAAhCggKAQgSAxIAUgoJCgIICxID
EgBSCggKAQgSAxMAIgoJCgIIChIDEwAiCggKAQgSAxQAMwoJCgIICBIDFAAzCggKAQgSAxUA
NQoJCgIIARIDFQA1CrgBCgIFABIEGgAhARqrASBVc2VkIHRvIGluZGljYXRlIHRoYXQgYSBK
U09OIHZhcmlhbnQsIHJhdGhlciB0aGFuIG5vcm1hbCBKU09OLCBpcyBiZWluZyB1c2VkCiBh
cyB0aGUgc291cmNlX2Zvcm1hdC4gVGhpcyBzaG91bGQgb25seSBiZSB1c2VkIGluIGNvbWJp
bmF0aW9uIHdpdGggdGhlCiBKU09OIHNvdXJjZSBmb3JtYXQuCgoKCgMFAAESAxoFEgqkAQoE
BQACABIDHQIhGpYBIFRoZSBkZWZhdWx0IGlmIHByb3ZpZGVkIHZhbHVlIGlzIG5vdCBvbmUg
aW5jbHVkZWQgaW4gdGhlIGVudW0sIG9yIHRoZSB2YWx1ZQogaXMgbm90IHNwZWNpZmllZC4g
VGhlIHNvdXJjZSBmb3JtYXQgaXMgcGFyc2VkIHdpdGhvdXQgYW55IG1vZGlmaWNhdGlvbi4K
CgwKBQUAAgABEgMdAhwKDAoFBQACAAISAx0fIApUCgQFAAIBEgMgAg4aRyBVc2UgR2VvSlNP
TiB2YXJpYW50IG9mIEpTT04uIFNlZSBodHRwczovL3Rvb2xzLmlldGYub3JnL2h0bWwvcmZj
Nzk0Ni4KCgwKBQUAAgEBEgMgAgkKDAoFBQACAQISAyAMDWIGcHJvdG8z
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Bigquery::V2::JsonExtension::JsonExtension ===
{
    package Google::Cloud::Bigquery::V2::JsonExtension::JsonExtension;
    use constant {
        JSON_EXTENSION_UNSPECIFIED => 0,
        GEOJSON => 1,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::V2::JsonExtension - Compiled Protocol Buffers messages for google/cloud/bigquery/v2/json_extension.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/v2/json_extension.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Bigquery::V2::JsonExtension::JsonExtension

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::JsonExtension::JsonExtension> (e.g. C<Google::Cloud::Bigquery::V2::JsonExtension::JsonExtension::JSON_EXTENSION_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::JsonExtension::JsonExtension::JSON_EXTENSION_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::V2::JsonExtension::JsonExtension::GEOJSON> => C<1>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::V2::JsonExtension::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
