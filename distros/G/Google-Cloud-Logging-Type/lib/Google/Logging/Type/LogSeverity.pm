package Google::Logging::Type::LogSeverity;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
CiZnb29nbGUvbG9nZ2luZy90eXBlL2xvZ19zZXZlcml0eS5wcm90bxITZ29vZ2xlLmxvZ2dp
bmcudHlwZSqCAQoLTG9nU2V2ZXJpdHkSCwoHREVGQVVMVBAAEgkKBURFQlVHEGQSCQoESU5G
TxDIARILCgZOT1RJQ0UQrAISDAoHV0FSTklORxCQAxIKCgVFUlJPUhD0AxINCghDUklUSUNB
TBDYBBIKCgVBTEVSVBC8BRIOCglFTUVSR0VOQ1kQoAZCxQEKF2NvbS5nb29nbGUubG9nZ2lu
Zy50eXBlQhBMb2dTZXZlcml0eVByb3RvUAFaOGdvb2dsZS5nb2xhbmcub3JnL2dlbnByb3Rv
L2dvb2dsZWFwaXMvbG9nZ2luZy90eXBlO2x0eXBlogIER0xPR6oCGUdvb2dsZS5DbG91ZC5M
b2dnaW5nLlR5cGXKAhlHb29nbGVcQ2xvdWRcTG9nZ2luZ1xUeXBl6gIcR29vZ2xlOjpDbG91
ZDo6TG9nZ2luZzo6VHlwZUqEEwoGEgQOAEYBCrwECgEMEgMOABIysQQgQ29weXJpZ2h0IDIw
MjUgR29vZ2xlIExMQwoKIExpY2Vuc2VkIHVuZGVyIHRoZSBBcGFjaGUgTGljZW5zZSwgVmVy
c2lvbiAyLjAgKHRoZSAiTGljZW5zZSIpOwogeW91IG1heSBub3QgdXNlIHRoaXMgZmlsZSBl
eGNlcHQgaW4gY29tcGxpYW5jZSB3aXRoIHRoZSBMaWNlbnNlLgogWW91IG1heSBvYnRhaW4g
YSBjb3B5IG9mIHRoZSBMaWNlbnNlIGF0CgogICAgIGh0dHA6Ly93d3cuYXBhY2hlLm9yZy9s
aWNlbnNlcy9MSUNFTlNFLTIuMAoKIFVubGVzcyByZXF1aXJlZCBieSBhcHBsaWNhYmxlIGxh
dyBvciBhZ3JlZWQgdG8gaW4gd3JpdGluZywgc29mdHdhcmUKIGRpc3RyaWJ1dGVkIHVuZGVy
IHRoZSBMaWNlbnNlIGlzIGRpc3RyaWJ1dGVkIG9uIGFuICJBUyBJUyIgQkFTSVMsCiBXSVRI
T1VUIFdBUlJBTlRJRVMgT1IgQ09ORElUSU9OUyBPRiBBTlkgS0lORCwgZWl0aGVyIGV4cHJl
c3Mgb3IgaW1wbGllZC4KIFNlZSB0aGUgTGljZW5zZSBmb3IgdGhlIHNwZWNpZmljIGxhbmd1
YWdlIGdvdmVybmluZyBwZXJtaXNzaW9ucyBhbmQKIGxpbWl0YXRpb25zIHVuZGVyIHRoZSBM
aWNlbnNlLgoKCAoBAhIDEAAcCggKAQgSAxIANgoJCgIIJRIDEgA2CggKAQgSAxMATwoJCgII
CxIDEwBPCggKAQgSAxQAIgoJCgIIChIDFAAiCggKAQgSAxUAMQoJCgIICBIDFQAxCggKAQgS
AxYAMAoJCgIIARIDFgAwCggKAQgSAxcAIgoJCgIIJBIDFwAiCggKAQgSAxgANgoJCgIIKRID
GAA2CggKAQgSAxkANQoJCgIILRIDGQA1CosGCgIFABIEKgBGARr+BSBUaGUgc2V2ZXJpdHkg
b2YgdGhlIGV2ZW50IGRlc2NyaWJlZCBpbiBhIGxvZyBlbnRyeSwgZXhwcmVzc2VkIGFzIG9u
ZSBvZiB0aGUKIHN0YW5kYXJkIHNldmVyaXR5IGxldmVscyBsaXN0ZWQgYmVsb3cuICBGb3Ig
eW91ciByZWZlcmVuY2UsIHRoZSBsZXZlbHMgYXJlCiBhc3NpZ25lZCB0aGUgbGlzdGVkIG51
bWVyaWMgdmFsdWVzLiBUaGUgZWZmZWN0IG9mIHVzaW5nIG51bWVyaWMgdmFsdWVzIG90aGVy
CiB0aGFuIHRob3NlIGxpc3RlZCBpcyB1bmRlZmluZWQuCgogWW91IGNhbiBmaWx0ZXIgZm9y
IGxvZyBlbnRyaWVzIGJ5IHNldmVyaXR5LiAgRm9yIGV4YW1wbGUsIHRoZSBmb2xsb3dpbmcK
IGZpbHRlciBleHByZXNzaW9uIHdpbGwgbWF0Y2ggbG9nIGVudHJpZXMgd2l0aCBzZXZlcml0
aWVzIGBJTkZPYCwgYE5PVElDRWAsCiBhbmQgYFdBUk5JTkdgOgoKICAgICBzZXZlcml0eSA+
IERFQlVHIEFORCBzZXZlcml0eSA8PSBXQVJOSU5HCgogSWYgeW91IGFyZSB3cml0aW5nIGxv
ZyBlbnRyaWVzLCB5b3Ugc2hvdWxkIG1hcCBvdGhlciBzZXZlcml0eSBlbmNvZGluZ3MgdG8K
IG9uZSBvZiB0aGVzZSBzdGFuZGFyZCBsZXZlbHMuIEZvciBleGFtcGxlLCB5b3UgbWlnaHQg
bWFwIGFsbCBvZiBKYXZhJ3MgRklORSwKIEZJTkVSLCBhbmQgRklORVNUIGxldmVscyB0byBg
TG9nU2V2ZXJpdHkuREVCVUdgLiBZb3UgY2FuIHByZXNlcnZlIHRoZQogb3JpZ2luYWwgc2V2
ZXJpdHkgbGV2ZWwgaW4gdGhlIGxvZyBlbnRyeSBwYXlsb2FkIGlmIHlvdSB3aXNoLgoKCgoD
BQABEgMqBRAKQAoEBQACABIDLAIOGjMgKDApIFRoZSBsb2cgZW50cnkgaGFzIG5vIGFzc2ln
bmVkIHNldmVyaXR5IGxldmVsLgoKDAoFBQACAAESAywCCQoMCgUFAAIAAhIDLAwNCjAKBAUA
AgESAy8CDhojICgxMDApIERlYnVnIG9yIHRyYWNlIGluZm9ybWF0aW9uLgoKDAoFBQACAQES
Ay8CBwoMCgUFAAIBAhIDLwoNClAKBAUAAgISAzICDRpDICgyMDApIFJvdXRpbmUgaW5mb3Jt
YXRpb24sIHN1Y2ggYXMgb25nb2luZyBzdGF0dXMgb3IgcGVyZm9ybWFuY2UuCgoMCgUFAAIC
ARIDMgIGCgwKBQUAAgICEgMyCQwKbAoEBQACAxIDNgIPGl8gKDMwMCkgTm9ybWFsIGJ1dCBz
aWduaWZpY2FudCBldmVudHMsIHN1Y2ggYXMgc3RhcnQgdXAsIHNodXQgZG93biwgb3IKIGEg
Y29uZmlndXJhdGlvbiBjaGFuZ2UuCgoMCgUFAAIDARIDNgIICgwKBQUAAgMCEgM2Cw4KOQoE
BQACBBIDOQIQGiwgKDQwMCkgV2FybmluZyBldmVudHMgbWlnaHQgY2F1c2UgcHJvYmxlbXMu
CgoMCgUFAAIEARIDOQIJCgwKBQUAAgQCEgM5DA8KPwoEBQACBRIDPAIOGjIgKDUwMCkgRXJy
b3IgZXZlbnRzIGFyZSBsaWtlbHkgdG8gY2F1c2UgcHJvYmxlbXMuCgoMCgUFAAIFARIDPAIH
CgwKBQUAAgUCEgM8Cg0KSwoEBQACBhIDPwIRGj4gKDYwMCkgQ3JpdGljYWwgZXZlbnRzIGNh
dXNlIG1vcmUgc2V2ZXJlIHByb2JsZW1zIG9yIG91dGFnZXMuCgoMCgUFAAIGARIDPwIKCgwK
BQUAAgYCEgM/DRAKPgoEBQACBxIDQgIOGjEgKDcwMCkgQSBwZXJzb24gbXVzdCB0YWtlIGFu
IGFjdGlvbiBpbW1lZGlhdGVseS4KCgwKBQUAAgcBEgNCAgcKDAoFBQACBwISA0IKDQo2CgQF
AAIIEgNFAhIaKSAoODAwKSBPbmUgb3IgbW9yZSBzeXN0ZW1zIGFyZSB1bnVzYWJsZS4KCgwK
BQUAAggBEgNFAgsKDAoFBQACCAISA0UOEWIGcHJvdG8z
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Logging::Type::LogSeverity::LogSeverity ===
{
    package Google::Logging::Type::LogSeverity::LogSeverity;
    use constant {
        DEFAULT => 0,
        DEBUG => 100,
        INFO => 200,
        NOTICE => 300,
        WARNING => 400,
        ERROR => 500,
        CRITICAL => 600,
        ALERT => 700,
        EMERGENCY => 800,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Logging::Type::LogSeverity - Compiled Protocol Buffers messages for google/logging/type/log_severity.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/logging/type/log_severity.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Logging::Type::LogSeverity::LogSeverity

Enum values are exposed as constants in C<Google::Logging::Type::LogSeverity::LogSeverity> (e.g. C<Google::Logging::Type::LogSeverity::LogSeverity::DEFAULT>).

=over 4

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::DEFAULT> => C<0>

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::DEBUG> => C<100>

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::INFO> => C<200>

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::NOTICE> => C<300>

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::WARNING> => C<400>

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::ERROR> => C<500>

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::CRITICAL> => C<600>

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::ALERT> => C<700>

=item * C<Google::Logging::Type::LogSeverity::LogSeverity::EMERGENCY> => C<800>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Logging::Type::LogSeverity::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
