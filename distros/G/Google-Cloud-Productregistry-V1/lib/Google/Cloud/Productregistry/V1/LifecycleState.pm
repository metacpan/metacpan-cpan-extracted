package Google::Cloud::Productregistry::V1::LifecycleState;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
CjVnb29nbGUvY2xvdWQvcHJvZHVjdHJlZ2lzdHJ5L3YxL2xpZmVjeWNsZV9zdGF0ZS5wcm90
bxIfZ29vZ2xlLmNsb3VkLnByb2R1Y3RyZWdpc3RyeS52MSqtAQoOTGlmZWN5Y2xlU3RhdGUS
HwobTElGRUNZQ0xFX1NUQVRFX1VOU1BFQ0lGSUVEEAASIgoeTElGRUNZQ0xFX1NUQVRFX1BV
QkxJQ19QUkVWSUVXEAESHgoaTElGRUNZQ0xFX1NUQVRFX1BSSVZBVEVfR0EQAhIWChJMSUZF
Q1lDTEVfU1RBVEVfR0EQAxIeChpMSUZFQ1lDTEVfU1RBVEVfREVQUkVDQVRFRBAEQvQBCiNj
b20uZ29vZ2xlLmNsb3VkLnByb2R1Y3RyZWdpc3RyeS52MUITTGlmZWN5Y2xlU3RhdGVQcm90
b1ABWk1jbG91ZC5nb29nbGUuY29tL2dvL3Byb2R1Y3RyZWdpc3RyeS9hcGl2MS9wcm9kdWN0
cmVnaXN0cnlwYjtwcm9kdWN0cmVnaXN0cnlwYqoCH0dvb2dsZS5DbG91ZC5Qcm9kdWN0UmVn
aXN0cnkuVjHKAh9Hb29nbGVcQ2xvdWRcUHJvZHVjdFJlZ2lzdHJ5XFYx6gIiR29vZ2xlOjpD
bG91ZDo6UHJvZHVjdFJlZ2lzdHJ5OjpWMUq8DAoGEgQOAC4BCrwECgEMEgMOABIysQQgQ29w
eXJpZ2h0IDIwMjYgR29vZ2xlIExMQwoKIExpY2Vuc2VkIHVuZGVyIHRoZSBBcGFjaGUgTGlj
ZW5zZSwgVmVyc2lvbiAyLjAgKHRoZSAiTGljZW5zZSIpOwogeW91IG1heSBub3QgdXNlIHRo
aXMgZmlsZSBleGNlcHQgaW4gY29tcGxpYW5jZSB3aXRoIHRoZSBMaWNlbnNlLgogWW91IG1h
eSBvYnRhaW4gYSBjb3B5IG9mIHRoZSBMaWNlbnNlIGF0CgogICAgIGh0dHA6Ly93d3cuYXBh
Y2hlLm9yZy9saWNlbnNlcy9MSUNFTlNFLTIuMAoKIFVubGVzcyByZXF1aXJlZCBieSBhcHBs
aWNhYmxlIGxhdyBvciBhZ3JlZWQgdG8gaW4gd3JpdGluZywgc29mdHdhcmUKIGRpc3RyaWJ1
dGVkIHVuZGVyIHRoZSBMaWNlbnNlIGlzIGRpc3RyaWJ1dGVkIG9uIGFuICJBUyBJUyIgQkFT
SVMsCiBXSVRIT1VUIFdBUlJBTlRJRVMgT1IgQ09ORElUSU9OUyBPRiBBTlkgS0lORCwgZWl0
aGVyIGV4cHJlc3Mgb3IgaW1wbGllZC4KIFNlZSB0aGUgTGljZW5zZSBmb3IgdGhlIHNwZWNp
ZmljIGxhbmd1YWdlIGdvdmVybmluZyBwZXJtaXNzaW9ucyBhbmQKIGxpbWl0YXRpb25zIHVu
ZGVyIHRoZSBMaWNlbnNlLgoKCAoBAhIDEAAoCggKAQgSAxIAPAoJCgIIJRIDEgA8CggKAQgS
AxMAZAoJCgIICxIDEwBkCggKAQgSAxQAIgoJCgIIChIDFAAiCggKAQgSAxUANAoJCgIICBID
FQA0CggKAQgSAxYAPAoJCgIIARIDFgA8CggKAQgSAxcAPAoJCgIIKRIDFwA8CggKAQgSAxgA
OwoJCgIILRIDGAA7Ck0KAgUAEgQbAC4BGkEgRW51bSByZXByZXNlbnRpbmcgdGhlIGxpZmVj
eWNsZSBzdGF0ZSBvZiB0aGUgdW5kZXJseWluZyBlbnRpdHkuCgoKCgMFAAESAxsFEwpXCgQF
AAIAEgMdAiIaSiBUaGUgZGVmYXVsdCB2YWx1ZS4gVGhpcyB2YWx1ZSBpcyB1c2VkIGlmIHRo
ZSBsaWZlY3ljbGUgc3RhdGUgaXMgbm90IHNldC4KCgwKBQUAAgABEgMdAh0KDAoFBQACAAIS
Ax0gIQqUAQoEBQACARIDIQIlGoYBIFRoZSBlbnRpdHkgaXMgaW4gUHVibGljIFByZXZpZXcu
IEl0IGlzIGF2YWlsYWJsZSB0byBhbGwKIGN1c3RvbWVycywgYnV0IG1heSBub3QgYmUgZmVh
dHVyZS1jb21wbGV0ZSBvciBoYXZlIGZ1bGwgc3VwcG9ydCBndWFyYW50ZWVzLgoKDAoFBQAC
AQESAyECIAoMCgUFAAIBAhIDISMkCpQBCgQFAAICEgMlAiEahgEgVGhlIGVudGl0eSBpcyBp
biBQcml2YXRlIEdlbmVyYWwgQXZhaWxhYmlsaXR5LiBJdCBpcyBmdWxseQogc3VwcG9ydGVk
IGFuZCBzdGFibGUsIGJ1dCBvbmx5IGF2YWlsYWJsZSB0byBhIHNlbGVjdCBncm91cCBvZiBj
dXN0b21lcnMuCgoMCgUFAAICARIDJQIcCgwKBQUAAgICEgMlHyAKcQoEBQACAxIDKQIZGmQg
VGhlIGVudGl0eSBpcyBHZW5lcmFsbHkgQXZhaWxhYmxlLiBJdCBpcyBmdWxseSBzdXBwb3J0
ZWQsIHN0YWJsZSwgYW5kCiBhdmFpbGFibGUgdG8gYWxsIGN1c3RvbWVycy4KCgwKBQUAAgMB
EgMpAhQKDAoFBQACAwISAykXGAp1CgQFAAIEEgMtAiEaaCBUaGUgZW50aXR5IGlzIGRlcHJl
Y2F0ZWQuIEl0IGlzIG5vIGxvbmdlciByZWNvbW1lbmRlZCBmb3IgdXNlCiBhbmQgbWF5IGJl
IHJlbW92ZWQgaW4gYSBmdXR1cmUgdmVyc2lvbi4KCgwKBQUAAgQBEgMtAhwKDAoFBQACBAIS
Ay0fIGIGcHJvdG8z
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState ===
{
    package Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState;
    use constant {
        LIFECYCLE_STATE_UNSPECIFIED => 0,
        LIFECYCLE_STATE_PUBLIC_PREVIEW => 1,
        LIFECYCLE_STATE_PRIVATE_GA => 2,
        LIFECYCLE_STATE_GA => 3,
        LIFECYCLE_STATE_DEPRECATED => 4,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Productregistry::V1::LifecycleState - Compiled Protocol Buffers messages for google/cloud/productregistry/v1/lifecycle_state.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/productregistry/v1/lifecycle_state.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState

Enum values are exposed as constants in C<Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState> (e.g. C<Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState::LIFECYCLE_STATE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState::LIFECYCLE_STATE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState::LIFECYCLE_STATE_PUBLIC_PREVIEW> => C<1>

=item * C<Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState::LIFECYCLE_STATE_PRIVATE_GA> => C<2>

=item * C<Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState::LIFECYCLE_STATE_GA> => C<3>

=item * C<Google::Cloud::Productregistry::V1::LifecycleState::LifecycleState::LIFECYCLE_STATE_DEPRECATED> => C<4>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Productregistry::V1::LifecycleState::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
