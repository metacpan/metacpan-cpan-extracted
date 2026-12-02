package Google::Identity::Accesscontextmanager::Type::DeviceResources;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
CkBnb29nbGUvaWRlbnRpdHkvYWNjZXNzY29udGV4dG1hbmFnZXIvdHlwZS9kZXZpY2VfcmVz
b3VyY2VzLnByb3RvEilnb29nbGUuaWRlbnRpdHkuYWNjZXNzY29udGV4dG1hbmFnZXIudHlw
ZSpwChZEZXZpY2VFbmNyeXB0aW9uU3RhdHVzEhoKFkVOQ1JZUFRJT05fVU5TUEVDSUZJRUQQ
ABIaChZFTkNSWVBUSU9OX1VOU1VQUE9SVEVEEAESDwoLVU5FTkNSWVBURUQQAhINCglFTkNS
WVBURUQQAyqCAQoGT3NUeXBlEhIKDk9TX1VOU1BFQ0lGSUVEEAASDwoLREVTS1RPUF9NQUMQ
ARITCg9ERVNLVE9QX1dJTkRPV1MQAhIRCg1ERVNLVE9QX0xJTlVYEAMSFQoRREVTS1RPUF9D
SFJPTUVfT1MQBhILCgdBTkRST0lEEAQSBwoDSU9TEAUqVgoVRGV2aWNlTWFuYWdlbWVudExl
dmVsEhoKFk1BTkFHRU1FTlRfVU5TUEVDSUZJRUQQABIICgROT05FEAESCQoFQkFTSUMQAhIM
CghDT01QTEVURRADQo0CCi1jb20uZ29vZ2xlLmlkZW50aXR5LmFjY2Vzc2NvbnRleHRtYW5h
Z2VyLnR5cGVCCVR5cGVQcm90b1ABWkhnb29nbGUuZ29sYW5nLm9yZy9nZW5wcm90by9nb29n
bGVhcGlzL2lkZW50aXR5L2FjY2Vzc2NvbnRleHRtYW5hZ2VyL3R5cGWqAilHb29nbGUuSWRl
bnRpdHkuQWNjZXNzQ29udGV4dE1hbmFnZXIuVHlwZcoCKUdvb2dsZVxJZGVudGl0eVxBY2Nl
c3NDb250ZXh0TWFuYWdlclxUeXBl6gIsR29vZ2xlOjpJZGVudGl0eTo6QWNjZXNzQ29udGV4
dE1hbmFnZXI6OlR5cGVKuBMKBhIEDgBSAQq8BAoBDBIDDgASMrEEIENvcHlyaWdodCAyMDI1
IEdvb2dsZSBMTEMKCiBMaWNlbnNlZCB1bmRlciB0aGUgQXBhY2hlIExpY2Vuc2UsIFZlcnNp
b24gMi4wICh0aGUgIkxpY2Vuc2UiKTsKIHlvdSBtYXkgbm90IHVzZSB0aGlzIGZpbGUgZXhj
ZXB0IGluIGNvbXBsaWFuY2Ugd2l0aCB0aGUgTGljZW5zZS4KIFlvdSBtYXkgb2J0YWluIGEg
Y29weSBvZiB0aGUgTGljZW5zZSBhdAoKICAgICBodHRwOi8vd3d3LmFwYWNoZS5vcmcvbGlj
ZW5zZXMvTElDRU5TRS0yLjAKCiBVbmxlc3MgcmVxdWlyZWQgYnkgYXBwbGljYWJsZSBsYXcg
b3IgYWdyZWVkIHRvIGluIHdyaXRpbmcsIHNvZnR3YXJlCiBkaXN0cmlidXRlZCB1bmRlciB0
aGUgTGljZW5zZSBpcyBkaXN0cmlidXRlZCBvbiBhbiAiQVMgSVMiIEJBU0lTLAogV0lUSE9V
VCBXQVJSQU5USUVTIE9SIENPTkRJVElPTlMgT0YgQU5ZIEtJTkQsIGVpdGhlciBleHByZXNz
IG9yIGltcGxpZWQuCiBTZWUgdGhlIExpY2Vuc2UgZm9yIHRoZSBzcGVjaWZpYyBsYW5ndWFn
ZSBnb3Zlcm5pbmcgcGVybWlzc2lvbnMgYW5kCiBsaW1pdGF0aW9ucyB1bmRlciB0aGUgTGlj
ZW5zZS4KCggKAQISAxAAMgoICgEIEgMSAEYKCQoCCCUSAxIARgoICgEIEgMTAF8KCQoCCAsS
AxMAXwoICgEIEgMUAEYKCQoCCAESAxQARgoICgEIEgMVACIKCQoCCAoSAxUAIgoICgEIEgMW
ACoKCQoCCAgSAxYAKgoICgEIEgMXAEYKCQoCCCkSAxcARgoICgEIEgMYAEUKCQoCCC0SAxgA
RQoxCgIFABIEGwAnARolIFRoZSBlbmNyeXB0aW9uIHN0YXRlIG9mIHRoZSBkZXZpY2UuCgoK
CgMFAAESAxsFGwpRCgQFAAIAEgMdAh0aRCBUaGUgZW5jcnlwdGlvbiBzdGF0dXMgb2YgdGhl
IGRldmljZSBpcyBub3Qgc3BlY2lmaWVkIG9yIG5vdCBrbm93bi4KCgwKBQUAAgABEgMdAhgK
DAoFBQACAAISAx0bHAo2CgQFAAIBEgMgAh0aKSBUaGUgZGV2aWNlIGRvZXMgbm90IHN1cHBv
cnQgZW5jcnlwdGlvbi4KCgwKBQUAAgEBEgMgAhgKDAoFBQACAQISAyAbHApMCgQFAAICEgMj
AhIaPyBUaGUgZGV2aWNlIHN1cHBvcnRzIGVuY3J5cHRpb24sIGJ1dCBpcyBjdXJyZW50bHkg
dW5lbmNyeXB0ZWQuCgoMCgUFAAICARIDIwINCgwKBQUAAgICEgMjEBEKJwoEBQACAxIDJgIQ
GhogVGhlIGRldmljZSBpcyBlbmNyeXB0ZWQuCgoMCgUFAAIDARIDJgILCgwKBQUAAgMCEgMm
Dg8KQgoCBQESBCsAQAEaNiBUaGUgb3BlcmF0aW5nIHN5c3RlbSB0eXBlIG9mIHRoZSBkZXZp
Y2UuCiBOZXh0IGlkOiA3CgoKCgMFAQESAysFCwpQCgQFAQIAEgMtAhUaQyBUaGUgb3BlcmF0
aW5nIHN5c3RlbSBvZiB0aGUgZGV2aWNlIGlzIG5vdCBzcGVjaWZpZWQgb3Igbm90IGtub3du
LgoKDAoFBQECAAESAy0CEAoMCgUFAQIAAhIDLRMUCi4KBAUBAgESAzACEhohIEEgZGVza3Rv
cCBNYWMgb3BlcmF0aW5nIHN5c3RlbS4KCgwKBQUBAgEBEgMwAg0KDAoFBQECAQISAzAQEQoy
CgQFAQICEgMzAhYaJSBBIGRlc2t0b3AgV2luZG93cyBvcGVyYXRpbmcgc3lzdGVtLgoKDAoF
BQECAgESAzMCEQoMCgUFAQICAhIDMxQVCjAKBAUBAgMSAzYCFBojIEEgZGVza3RvcCBMaW51
eCBvcGVyYXRpbmcgc3lzdGVtLgoKDAoFBQECAwESAzYCDwoMCgUFAQIDAhIDNhITCjMKBAUB
AgQSAzkCGBomIEEgZGVza3RvcCBDaHJvbWVPUyBvcGVyYXRpbmcgc3lzdGVtLgoKDAoFBQEC
BAESAzkCEwoMCgUFAQIEAhIDORYXCisKBAUBAgUSAzwCDhoeIEFuIEFuZHJvaWQgb3BlcmF0
aW5nIHN5c3RlbS4KCgwKBQUBAgUBEgM8AgkKDAoFBQECBQISAzwMDQonCgQFAQIGEgM/Agoa
GiBBbiBpT1Mgb3BlcmF0aW5nIHN5c3RlbS4KCgwKBQUBAgYBEgM/AgUKDAoFBQECBgISAz8I
CQpSCgIFAhIEQwBSARpGIFRoZSBkZWdyZWUgdG8gd2hpY2ggdGhlIGRldmljZSBpcyBtYW5h
Z2VkIGJ5IHRoZSBDbG91ZCBvcmdhbml6YXRpb24uCgoKCgMFAgESA0MFGgpLCgQFAgIAEgNF
Ah0aPiBUaGUgZGV2aWNlJ3MgbWFuYWdlbWVudCBsZXZlbCBpcyBub3Qgc3BlY2lmaWVkIG9y
IG5vdCBrbm93bi4KCgwKBQUCAgABEgNFAhgKDAoFBQICAAISA0UbHAopCgQFAgIBEgNIAgsa
HCBUaGUgZGV2aWNlIGlzIG5vdCBtYW5hZ2VkLgoKDAoFBQICAQESA0gCBgoMCgUFAgIBAhID
SAkKCncKBAUCAgISA0wCDBpqIEJhc2ljIG1hbmFnZW1lbnQgaXMgZW5hYmxlZCwgd2hpY2gg
aXMgZ2VuZXJhbGx5IGxpbWl0ZWQgdG8gbW9uaXRvcmluZyBhbmQKIHdpcGluZyB0aGUgY29y
cG9yYXRlIGFjY291bnQuCgoMCgUFAgICARIDTAIHCgwKBQUCAgICEgNMCgsK2AEKBAUCAgMS
A1ECDxrKASBDb21wbGV0ZSBkZXZpY2UgbWFuYWdlbWVudC4gVGhpcyBpbmNsdWRlcyBtb3Jl
IHRob3JvdWdoIG1vbml0b3JpbmcgYW5kIHRoZQogYWJpbGl0eSB0byBkaXJlY3RseSBtYW5h
Z2UgdGhlIGRldmljZSAoc3VjaCBhcyByZW1vdGUgd2lwaW5nKS4gVGhpcyBjYW4gYmUKIGVu
YWJsZWQgdGhyb3VnaCB0aGUgQW5kcm9pZCBFbnRlcnByaXNlIFBsYXRmb3JtLgoKDAoFBQIC
AwESA1ECCgoMCgUFAgIDAhIDUQ0OYgZwcm90bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus ===
{
    package Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus;
    use constant {
        ENCRYPTION_UNSPECIFIED => 0,
        ENCRYPTION_UNSUPPORTED => 1,
        UNENCRYPTED => 2,
        ENCRYPTED => 3,
    };
}

# === Enum: Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType ===
{
    package Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType;
    use constant {
        OS_UNSPECIFIED => 0,
        DESKTOP_MAC => 1,
        DESKTOP_WINDOWS => 2,
        DESKTOP_LINUX => 3,
        DESKTOP_CHROME_OS => 6,
        ANDROID => 4,
        IOS => 5,
    };
}

# === Enum: Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel ===
{
    package Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel;
    use constant {
        MANAGEMENT_UNSPECIFIED => 0,
        NONE => 1,
        BASIC => 2,
        COMPLETE => 3,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Identity::Accesscontextmanager::Type::DeviceResources - Compiled Protocol Buffers messages for google/identity/accesscontextmanager/type/device_resources.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/identity/accesscontextmanager/type/device_resources.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus

Enum values are exposed as constants in C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus> (e.g. C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus::ENCRYPTION_UNSPECIFIED>).

=over 4

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus::ENCRYPTION_UNSPECIFIED> => C<0>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus::ENCRYPTION_UNSUPPORTED> => C<1>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus::UNENCRYPTED> => C<2>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceEncryptionStatus::ENCRYPTED> => C<3>

=back

=head2 Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType

Enum values are exposed as constants in C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType> (e.g. C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType::OS_UNSPECIFIED>).

=over 4

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType::OS_UNSPECIFIED> => C<0>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType::DESKTOP_MAC> => C<1>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType::DESKTOP_WINDOWS> => C<2>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType::DESKTOP_LINUX> => C<3>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType::DESKTOP_CHROME_OS> => C<6>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType::ANDROID> => C<4>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::OsType::IOS> => C<5>

=back

=head2 Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel

Enum values are exposed as constants in C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel> (e.g. C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel::MANAGEMENT_UNSPECIFIED>).

=over 4

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel::MANAGEMENT_UNSPECIFIED> => C<0>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel::NONE> => C<1>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel::BASIC> => C<2>

=item * C<Google::Identity::Accesscontextmanager::Type::DeviceResources::DeviceManagementLevel::COMPLETE> => C<3>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Identity::Accesscontextmanager::Type::DeviceResources::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
