package Google::Cloud::Essentialcontacts::V1::Enums;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
Ci1nb29nbGUvY2xvdWQvZXNzZW50aWFsY29udGFjdHMvdjEvZW51bXMucHJvdG8SIWdvb2ds
ZS5jbG91ZC5lc3NlbnRpYWxjb250YWN0cy52MSq5AQoUTm90aWZpY2F0aW9uQ2F0ZWdvcnkS
JQohTk9USUZJQ0FUSU9OX0NBVEVHT1JZX1VOU1BFQ0lGSUVEEAASBwoDQUxMEAISDgoKU1VT
UEVOU0lPThADEgwKCFNFQ1VSSVRZEAUSDQoJVEVDSE5JQ0FMEAYSCwoHQklMTElORxAHEgkK
BUxFR0FMEAgSEwoPUFJPRFVDVF9VUERBVEVTEAkSFwoTVEVDSE5JQ0FMX0lOQ0lERU5UUxAK
KksKD1ZhbGlkYXRpb25TdGF0ZRIgChxWQUxJREFUSU9OX1NUQVRFX1VOU1BFQ0lGSUVEEAAS
CQoFVkFMSUQQARILCgdJTlZBTElEEAJC+QEKJWNvbS5nb29nbGUuY2xvdWQuZXNzZW50aWFs
Y29udGFjdHMudjFCCkVudW1zUHJvdG9QAVpTY2xvdWQuZ29vZ2xlLmNvbS9nby9lc3NlbnRp
YWxjb250YWN0cy9hcGl2MS9lc3NlbnRpYWxjb250YWN0c3BiO2Vzc2VudGlhbGNvbnRhY3Rz
cGKqAiFHb29nbGUuQ2xvdWQuRXNzZW50aWFsQ29udGFjdHMuVjHKAiFHb29nbGVcQ2xvdWRc
RXNzZW50aWFsQ29udGFjdHNcVjHqAiRHb29nbGU6OkNsb3VkOjpFc3NlbnRpYWxDb250YWN0
czo6VjFK8RUKBhIEDgBPAQq8BAoBDBIDDgASMrEEIENvcHlyaWdodCAyMDI1IEdvb2dsZSBM
TEMKCiBMaWNlbnNlZCB1bmRlciB0aGUgQXBhY2hlIExpY2Vuc2UsIFZlcnNpb24gMi4wICh0
aGUgIkxpY2Vuc2UiKTsKIHlvdSBtYXkgbm90IHVzZSB0aGlzIGZpbGUgZXhjZXB0IGluIGNv
bXBsaWFuY2Ugd2l0aCB0aGUgTGljZW5zZS4KIFlvdSBtYXkgb2J0YWluIGEgY29weSBvZiB0
aGUgTGljZW5zZSBhdAoKICAgICBodHRwOi8vd3d3LmFwYWNoZS5vcmcvbGljZW5zZXMvTElD
RU5TRS0yLjAKCiBVbmxlc3MgcmVxdWlyZWQgYnkgYXBwbGljYWJsZSBsYXcgb3IgYWdyZWVk
IHRvIGluIHdyaXRpbmcsIHNvZnR3YXJlCiBkaXN0cmlidXRlZCB1bmRlciB0aGUgTGljZW5z
ZSBpcyBkaXN0cmlidXRlZCBvbiBhbiAiQVMgSVMiIEJBU0lTLAogV0lUSE9VVCBXQVJSQU5U
SUVTIE9SIENPTkRJVElPTlMgT0YgQU5ZIEtJTkQsIGVpdGhlciBleHByZXNzIG9yIGltcGxp
ZWQuCiBTZWUgdGhlIExpY2Vuc2UgZm9yIHRoZSBzcGVjaWZpYyBsYW5ndWFnZSBnb3Zlcm5p
bmcgcGVybWlzc2lvbnMgYW5kCiBsaW1pdGF0aW9ucyB1bmRlciB0aGUgTGljZW5zZS4KCggK
AQISAxAAKgoICgEIEgMSAD4KCQoCCCUSAxIAPgoICgEIEgMTAGoKCQoCCAsSAxMAagoICgEI
EgMUACIKCQoCCAoSAxQAIgoICgEIEgMVACsKCQoCCAgSAxUAKwoICgEIEgMWAD4KCQoCCAES
AxYAPgoICgEIEgMXAD4KCQoCCCkSAxcAPgoICgEIEgMYAD0KCQoCCC0SAxgAPQqIAgoCBQAS
BB4AQAEa+wEgVGhlIG5vdGlmaWNhdGlvbiBjYXRlZ29yaWVzIHRoYXQgYW4gZXNzZW50aWFs
IGNvbnRhY3QgY2FuIGJlIHN1YnNjcmliZWQgdG8uCiBFYWNoIG5vdGlmaWNhdGlvbiB3aWxs
IGJlIGNhdGVnb3JpemVkIGJ5IHRoZSBzZW5kZXIgaW50byBvbmUgb2YgdGhlIGZvbGxvd2lu
ZwogY2F0ZWdvcmllcy4gQWxsIGNvbnRhY3RzIHRoYXQgYXJlIHN1YnNjcmliZWQgdG8gdGhh
dCBjYXRlZ29yeSB3aWxsIHJlY2VpdmUKIHRoZSBub3RpZmljYXRpb24uCgoKCgMFAAESAx4F
GQpECgQFAAIAEgMgAigaNyBOb3RpZmljYXRpb24gY2F0ZWdvcnkgaXMgdW5yZWNvZ25pemVk
IG9yIHVuc3BlY2lmaWVkLgoKDAoFBQACAAESAyACIwoMCgUFAAIAAhIDICYnCoABCgQFAAIB
EgMkAgoacyBBbGwgbm90aWZpY2F0aW9ucyByZWxhdGVkIHRvIHRoZSByZXNvdXJjZSwgaW5j
bHVkaW5nIG5vdGlmaWNhdGlvbnMKIHBlcnRhaW5pbmcgdG8gY2F0ZWdvcmllcyBhZGRlZCBp
biB0aGUgZnV0dXJlLgoKDAoFBQACAQESAyQCBQoMCgUFAAIBAhIDJAgJCkQKBAUAAgISAycC
ERo3IE5vdGlmaWNhdGlvbnMgcmVsYXRlZCB0byBpbW1pbmVudCBhY2NvdW50IHN1c3BlbnNp
b24uCgoMCgUFAAICARIDJwIMCgwKBQUAAgICEgMnDxAKaAoEBQACAxIDKwIPGlsgTm90aWZp
Y2F0aW9ucyByZWxhdGVkIHRvIHNlY3VyaXR5L3ByaXZhY3kgaW5jaWRlbnRzLCBub3RpZmlj
YXRpb25zLCBhbmQKIHZ1bG5lcmFiaWxpdGllcy4KCgwKBQUAAgMBEgMrAgoKDAoFBQACAwIS
AysNDgpmCgQFAAIEEgMvAhAaWSBOb3RpZmljYXRpb25zIHJlbGF0ZWQgdG8gdGVjaG5pY2Fs
IGV2ZW50cyBhbmQgaXNzdWVzIHN1Y2ggYXMgb3V0YWdlcywKIGVycm9ycywgb3IgYnVncy4K
CgwKBQUAAgQBEgMvAgsKDAoFBQACBAISAy8ODwpvCgQFAAIFEgMzAg4aYiBOb3RpZmljYXRp
b25zIHJlbGF0ZWQgdG8gYmlsbGluZyBhbmQgcGF5bWVudHMgbm90aWZpY2F0aW9ucywgcHJp
Y2UgdXBkYXRlcywKIGVycm9ycywgb3IgY3JlZGl0cy4KCgwKBQUAAgUBEgMzAgkKDAoFBQAC
BQISAzMMDQprCgQFAAIGEgM3AgwaXiBOb3RpZmljYXRpb25zIHJlbGF0ZWQgdG8gZW5mb3Jj
ZW1lbnQgYWN0aW9ucywgcmVndWxhdG9yeSBjb21wbGlhbmNlLCBvcgogZ292ZXJubWVudCBu
b3RpY2VzLgoKDAoFBQACBgESAzcCBwoMCgUFAAIGAhIDNwoLCl4KBAUAAgcSAzsCFhpRIE5v
dGlmaWNhdGlvbnMgcmVsYXRlZCB0byBuZXcgdmVyc2lvbnMsIHByb2R1Y3QgdGVybXMgdXBk
YXRlcywgb3IKIGRlcHJlY2F0aW9ucy4KCgwKBQUAAgcBEgM7AhEKDAoFBQACBwISAzsUFQqK
AQoEBQACCBIDPwIbGn0gQ2hpbGQgY2F0ZWdvcnkgb2YgVEVDSE5JQ0FMLiBJZiBhc3NpZ25l
ZCwgdGVjaG5pY2FsIGluY2lkZW50IG5vdGlmaWNhdGlvbnMKIHdpbGwgZ28gdG8gdGhlc2Ug
Y29udGFjdHMgaW5zdGVhZCBvZiBURUNITklDQUwuCgoMCgUFAAIIARIDPwIVCgwKBQUAAggC
EgM/GBoKmAEKAgUBEgREAE8BGosBIEEgY29udGFjdCdzIHZhbGlkYXRpb24gc3RhdGUgaW5k
aWNhdGVzIHdoZXRoZXIgb3Igbm90IGl0IGlzIHRoZSBjb3JyZWN0CiBjb250YWN0IHRvIGJl
IHJlY2VpdmluZyBub3RpZmljYXRpb25zIGZvciBhIHBhcnRpY3VsYXIgcmVzb3VyY2UuCgoK
CgMFAQESA0QFFAo+CgQFAQIAEgNGAiMaMSBUaGUgdmFsaWRhdGlvbiBzdGF0ZSBpcyB1bmtu
b3duIG9yIHVuc3BlY2lmaWVkLgoKDAoFBQECAAESA0YCHgoMCgUFAQIAAhIDRiEiCo8BCgQF
AQIBEgNKAgwagQEgVGhlIGNvbnRhY3QgaXMgbWFya2VkIGFzIHZhbGlkLiBUaGlzIGlzIHVz
dWFsbHkgZG9uZSBtYW51YWxseSBieSB0aGUKIGNvbnRhY3QgYWRtaW4uIEFsbCBuZXcgY29u
dGFjdHMgYmVnaW4gaW4gdGhlIHZhbGlkIHN0YXRlLgoKDAoFBQECAQESA0oCBwoMCgUFAQIB
AhIDSgoLCn8KBAUBAgISA04CDhpyIFRoZSBjb250YWN0IGlzIGNvbnNpZGVyZWQgaW52YWxp
ZC4gVGhpcyBtYXkgYmVjb21lIHRoZSBzdGF0ZSBpZiB0aGUKIGNvbnRhY3QncyBlbWFpbCBp
cyBmb3VuZCB0byBiZSB1bnJlYWNoYWJsZS4KCgwKBQUBAgIBEgNOAgkKDAoFBQECAgISA04M
DWIGcHJvdG8z
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory ===
{
    package Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory;
    use constant {
        NOTIFICATION_CATEGORY_UNSPECIFIED => 0,
        ALL => 2,
        SUSPENSION => 3,
        SECURITY => 5,
        TECHNICAL => 6,
        BILLING => 7,
        LEGAL => 8,
        PRODUCT_UPDATES => 9,
        TECHNICAL_INCIDENTS => 10,
    };
}

# === Enum: Google::Cloud::Essentialcontacts::V1::Enums::ValidationState ===
{
    package Google::Cloud::Essentialcontacts::V1::Enums::ValidationState;
    use constant {
        VALIDATION_STATE_UNSPECIFIED => 0,
        VALID => 1,
        INVALID => 2,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Essentialcontacts::V1::Enums - Compiled Protocol Buffers messages for google/cloud/essentialcontacts/v1/enums.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/essentialcontacts/v1/enums.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory

Enum values are exposed as constants in C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory> (e.g. C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::NOTIFICATION_CATEGORY_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::NOTIFICATION_CATEGORY_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::ALL> => C<2>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::SUSPENSION> => C<3>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::SECURITY> => C<5>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::TECHNICAL> => C<6>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::BILLING> => C<7>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::LEGAL> => C<8>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::PRODUCT_UPDATES> => C<9>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::NotificationCategory::TECHNICAL_INCIDENTS> => C<10>

=back

=head2 Google::Cloud::Essentialcontacts::V1::Enums::ValidationState

Enum values are exposed as constants in C<Google::Cloud::Essentialcontacts::V1::Enums::ValidationState> (e.g. C<Google::Cloud::Essentialcontacts::V1::Enums::ValidationState::VALIDATION_STATE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::ValidationState::VALIDATION_STATE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::ValidationState::VALID> => C<1>

=item * C<Google::Cloud::Essentialcontacts::V1::Enums::ValidationState::INVALID> => C<2>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Essentialcontacts::V1::Enums::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
