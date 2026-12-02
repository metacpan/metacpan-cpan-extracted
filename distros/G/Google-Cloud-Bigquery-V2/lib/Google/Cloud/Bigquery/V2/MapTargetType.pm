package Google::Cloud::Bigquery::V2::MapTargetType;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
Ci5nb29nbGUvY2xvdWQvYmlncXVlcnkvdjIvbWFwX3RhcmdldF90eXBlLnByb3RvEhhnb29n
bGUuY2xvdWQuYmlncXVlcnkudjIqRQoNTWFwVGFyZ2V0VHlwZRIfChtNQVBfVEFSR0VUX1RZ
UEVfVU5TUEVDSUZJRUQQABITCg9BUlJBWV9PRl9TVFJVQ1QQAUJxChxjb20uZ29vZ2xlLmNs
b3VkLmJpZ3F1ZXJ5LnYyQhJNYXBUYXJnZXRUeXBlUHJvdG9QAVo7Y2xvdWQuZ29vZ2xlLmNv
bS9nby9iaWdxdWVyeS92Mi9hcGl2Mi9iaWdxdWVyeXBiO2JpZ3F1ZXJ5cGJKuwgKBhIEDgAg
AQq8BAoBDBIDDgASMrEEIENvcHlyaWdodCAyMDI2IEdvb2dsZSBMTEMKCiBMaWNlbnNlZCB1
bmRlciB0aGUgQXBhY2hlIExpY2Vuc2UsIFZlcnNpb24gMi4wICh0aGUgIkxpY2Vuc2UiKTsK
IHlvdSBtYXkgbm90IHVzZSB0aGlzIGZpbGUgZXhjZXB0IGluIGNvbXBsaWFuY2Ugd2l0aCB0
aGUgTGljZW5zZS4KIFlvdSBtYXkgb2J0YWluIGEgY29weSBvZiB0aGUgTGljZW5zZSBhdAoK
ICAgICBodHRwOi8vd3d3LmFwYWNoZS5vcmcvbGljZW5zZXMvTElDRU5TRS0yLjAKCiBVbmxl
c3MgcmVxdWlyZWQgYnkgYXBwbGljYWJsZSBsYXcgb3IgYWdyZWVkIHRvIGluIHdyaXRpbmcs
IHNvZnR3YXJlCiBkaXN0cmlidXRlZCB1bmRlciB0aGUgTGljZW5zZSBpcyBkaXN0cmlidXRl
ZCBvbiBhbiAiQVMgSVMiIEJBU0lTLAogV0lUSE9VVCBXQVJSQU5USUVTIE9SIENPTkRJVElP
TlMgT0YgQU5ZIEtJTkQsIGVpdGhlciBleHByZXNzIG9yIGltcGxpZWQuCiBTZWUgdGhlIExp
Y2Vuc2UgZm9yIHRoZSBzcGVjaWZpYyBsYW5ndWFnZSBnb3Zlcm5pbmcgcGVybWlzc2lvbnMg
YW5kCiBsaW1pdGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggKAQISAxAAIQoICgEIEgMS
AFIKCQoCCAsSAxIAUgoICgEIEgMTACIKCQoCCAoSAxMAIgoICgEIEgMUADMKCQoCCAgSAxQA
MwoICgEIEgMVADUKCQoCCAESAxUANQpKCgIFABIEGAAgARo+IEluZGljYXRlcyB0aGUgbWFw
IHRhcmdldCB0eXBlLiBPbmx5IGFwcGxpZXMgdG8gcGFycXVldCBtYXBzLgoKCgoDBQABEgMY
BRIKjAEKBAUAAgASAxsCIhp/IEluIHRoaXMgbW9kZSwgdGhlIG1hcCB3aWxsIGhhdmUgdGhl
IGZvbGxvd2luZyBzY2hlbWE6CiBzdHJ1Y3QgbWFwX2ZpZWxkX25hbWUgeyAgcmVwZWF0ZWQg
c3RydWN0IGtleV92YWx1ZSB7ICBrZXkgIHZhbHVlICB9IH0uCgoMCgUFAAIAARIDGwIdCgwK
BQUAAgACEgMbICEKdQoEBQACARIDHwIWGmggSW4gdGhpcyBtb2RlLCB0aGUgbWFwIHdpbGwg
aGF2ZSB0aGUgZm9sbG93aW5nIHNjaGVtYToKIHJlcGVhdGVkIHN0cnVjdCBtYXBfZmllbGRf
bmFtZSB7ICBrZXkgIHZhbHVlIH0uCgoMCgUFAAIBARIDHwIRCgwKBQUAAgECEgMfFBViBnBy
b3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Bigquery::V2::MapTargetType::MapTargetType ===
{
    package Google::Cloud::Bigquery::V2::MapTargetType::MapTargetType;
    use constant {
        MAP_TARGET_TYPE_UNSPECIFIED => 0,
        ARRAY_OF_STRUCT => 1,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::V2::MapTargetType - Compiled Protocol Buffers messages for google/cloud/bigquery/v2/map_target_type.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/v2/map_target_type.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Bigquery::V2::MapTargetType::MapTargetType

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::MapTargetType::MapTargetType> (e.g. C<Google::Cloud::Bigquery::V2::MapTargetType::MapTargetType::MAP_TARGET_TYPE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::MapTargetType::MapTargetType::MAP_TARGET_TYPE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::V2::MapTargetType::MapTargetType::ARRAY_OF_STRUCT> => C<1>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::V2::MapTargetType::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
