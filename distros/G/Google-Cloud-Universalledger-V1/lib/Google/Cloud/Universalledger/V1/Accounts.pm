package Google::Cloud::Universalledger::V1::Accounts;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    my $descriptor_b64 = <<'EOF';
Ci5nb29nbGUvY2xvdWQvdW5pdmVyc2FsbGVkZ2VyL3YxL2FjY291bnRzLnByb3RvEh9nb29n
bGUuY2xvdWQudW5pdmVyc2FsbGVkZ2VyLnYxKmcKDUFjY291bnRTdGF0dXMSHgoaQUNDT1VO
VF9TVEFUVVNfVU5TUEVDSUZJRUQQABIZChVBQ0NPVU5UX1NUQVRVU19BQ1RJVkUQARIbChdB
Q0NPVU5UX1NUQVRVU19JTkFDVElWRRACKnkKBFJvbGUSFAoQUk9MRV9VTlNQRUNJRklFRBAA
Eg4KClJPTEVfUEFZRVIQBRIRCg1ST0xFX1JFQ0VJVkVSEAYSGQoVUk9MRV9DT05UUkFDVF9D
UkVBVE9SEAcSHQoZUk9MRV9DT05UUkFDVF9QQVJUSUNJUEFOVBAIKloKEkNvbnRyYWN0UGVy
bWlzc2lvbhIjCh9DT05UUkFDVF9QRVJNSVNTSU9OX1VOU1BFQ0lGSUVEEAASHwobQ09OVFJB
Q1RfUEVSTUlTU0lPTl9TVE9SQUdFEAFC7gEKI2NvbS5nb29nbGUuY2xvdWQudW5pdmVyc2Fs
bGVkZ2VyLnYxQg1BY2NvdW50c1Byb3RvUAFaTWNsb3VkLmdvb2dsZS5jb20vZ28vdW5pdmVy
c2FsbGVkZ2VyL2FwaXYxL3VuaXZlcnNhbGxlZGdlcnBiO3VuaXZlcnNhbGxlZGdlcnBiqgIf
R29vZ2xlLkNsb3VkLlVuaXZlcnNhbExlZGdlci5WMcoCH0dvb2dsZVxDbG91ZFxVbml2ZXJz
YWxMZWRnZXJcVjHqAiJHb29nbGU6OkNsb3VkOjpVbml2ZXJzYWxMZWRnZXI6OlYxSrsSCgYS
BA4ASQEKvAQKAQwSAw4AEjKxBCBDb3B5cmlnaHQgMjAyNiBHb29nbGUgTExDCgogTGljZW5z
ZWQgdW5kZXIgdGhlIEFwYWNoZSBMaWNlbnNlLCBWZXJzaW9uIDIuMCAodGhlICJMaWNlbnNl
Iik7CiB5b3UgbWF5IG5vdCB1c2UgdGhpcyBmaWxlIGV4Y2VwdCBpbiBjb21wbGlhbmNlIHdp
dGggdGhlIExpY2Vuc2UuCiBZb3UgbWF5IG9idGFpbiBhIGNvcHkgb2YgdGhlIExpY2Vuc2Ug
YXQKCiAgICAgaHR0cDovL3d3dy5hcGFjaGUub3JnL2xpY2Vuc2VzL0xJQ0VOU0UtMi4wCgog
VW5sZXNzIHJlcXVpcmVkIGJ5IGFwcGxpY2FibGUgbGF3IG9yIGFncmVlZCB0byBpbiB3cml0
aW5nLCBzb2Z0d2FyZQogZGlzdHJpYnV0ZWQgdW5kZXIgdGhlIExpY2Vuc2UgaXMgZGlzdHJp
YnV0ZWQgb24gYW4gIkFTIElTIiBCQVNJUywKIFdJVEhPVVQgV0FSUkFOVElFUyBPUiBDT05E
SVRJT05TIE9GIEFOWSBLSU5ELCBlaXRoZXIgZXhwcmVzcyBvciBpbXBsaWVkLgogU2VlIHRo
ZSBMaWNlbnNlIGZvciB0aGUgc3BlY2lmaWMgbGFuZ3VhZ2UgZ292ZXJuaW5nIHBlcm1pc3Np
b25zIGFuZAogbGltaXRhdGlvbnMgdW5kZXIgdGhlIExpY2Vuc2UuCgoICgECEgMQACgKCAoB
CBIDEgA8CgkKAgglEgMSADwKCAoBCBIDEwBkCgkKAggLEgMTAGQKCAoBCBIDFAAiCgkKAggK
EgMUACIKCAoBCBIDFQAuCgkKAggIEgMVAC4KCAoBCBIDFgA8CgkKAggBEgMWADwKCAoBCBID
FwA8CgkKAggpEgMXADwKCAoBCBIDGAA7CgkKAggtEgMYADsKJwoCBQASBBsAJgEaGyBUaGUg
c3RhdHVzIG9mIGFuIGFjY291bnQuCgoKCgMFAAESAxsFEgoeCgQFAAIAEgMdAiEaESBJbnZh
bGlkIHN0YXR1cy4KCgwKBQUAAgABEgMdAhwKDAoFBQACAAISAx0fIApfCgQFAAIBEgMhAhwa
UiBBY3RpdmUgc3RhdGUgd2hlcmUgdGhlIGFjY291bnQgY2FuIGNvbmR1Y3QgdGhlIG9wZXJh
dGlvbnMgYWxsb3dlZCBieSBpdHMKIHJvbGVzLgoKDAoFBQACAQESAyECFwoMCgUFAAIBAhID
IRobCp8BCgQFAAICEgMlAh4akQEgSW5hY3RpdmUgc3RhdGUgd2hlcmUgYWxsIHRyYW5zYWN0
aW9ucyBvbiB0aGUgYWNjb3VudCBhcmUgZm9yYmlkZGVuLgogVGhlIG1hbmFnZXIgb2YgdGhl
IGFjY291bnQgY2FuIHN0aWxsIHNlbmQgYWNjb3VudCBtYW5hZ2VtZW50IHRyYW5zYWN0aW9u
cy4KCgwKBQUAAgIBEgMlAhkKDAoFBQACAgISAyUcHQonCgIFARIEKQA4ARobIFRoZSByZWd1
bGFyIHNldCBvZiByb2xlcy4KCgoKAwUBARIDKQUJChwKBAUBAgASAysCFxoPIEludmFsaWQg
cm9sZS4KCgwKBQUBAgABEgMrAhIKDAoFBQECAAISAysVFgpRCgQFAQIBEgMuAhEaRCBUaGUg
cm9sZSB0aGF0IGFsbG93cyBhbiBhY2NvdW50IHRvIGluaXRpYXRlIGEgcGF5bWVudCB0cmFu
c2FjdGlvbi4KCgwKBQUBAgEBEgMuAgwKDAoFBQECAQISAy4PEApDCgQFAQICEgMxAhQaNiBU
aGUgcm9sZSB0aGF0IGFsbG93cyBhbiBhY2NvdW50IHRvIHJlY2VpdmUgcGF5bWVudHMuCgoM
CgUFAQICARIDMQIPCgwKBQUBAgICEgMxEhMKQwoEBQECAxIDNAIcGjYgVGhlIHJvbGUgdGhh
dCBhbGxvd3MgYW4gYWNjb3VudCB0byBkZXBsb3kgY29udHJhY3RzLgoKDAoFBQECAwESAzQC
FwoMCgUFAQIDAhIDNBobClMKBAUBAgQSAzcCIBpGIFRoZSByb2xlIHRoYXQgYWxsb3dzIGFu
IGFjY291bnQgdG8gaW50ZXJhY3Qgd2l0aCBkZXBsb3llZCBjb250cmFjdHMuCgoMCgUFAQIE
ARIDNwIbCgwKBQUBAgQCEgM3Hh8KfAoCBQISBDwASQEacCBUaGUgc2V0IG9mIHBlcm1pc3Np
b25zIHRoYXQgY2FuIGJlIGdyYW50ZWQgdG8gYSBjb250cmFjdC4KIE1vcmUgdmFsdWVzIGFy
ZSBleHBlY3RlZCB0byBiZSBhZGRlZCBpbiB0aGUgZnV0dXJlLgoKCgoDBQIBEgM8BRcKIgoE
BQICABIDPgImGhUgSW52YWxpZCBwZXJtaXNzaW9uLgoKDAoFBQICAAESAz4CIQoMCgUFAgIA
AhIDPiQlCrEDCgQFAgIBEgNIAiIaowMgQWxsb3dzIGEgY29udHJhY3QgdG8gcmVhZCBhbmQg
d3JpdGUgaW50byBzdG9yYWdlIG93bmVkIGJ5IHRoZSBhY2NvdW50IHdobwogZ3JhbnRlZCB0
aGUgcGVybWlzc2lvbi4gVGhlIGNvbnRyYWN0IGNhbiBvbmx5IHJlYWQgYW5kIHdyaXRlIHRo
ZSBwcm9wZXJ0aWVzCiB0aGF0IGl0IGhhcyBwcmV2aW91c2x5IHdyaXR0ZW4uCgogTm90ZSB0
aGlzIGRvZXMgbm90IGFsbG93IHRoZSBjb250cmFjdCB0byByZWFkIG9yIHdyaXRlIGRhdGEg
bWFuYWdlZCBieQogb3RoZXIgY29udHJhY3RzOyBub3IgZG9lcyBpdCBhbGxvdyB0aGUgY29u
dHJhY3QgdG8gZGlyZWN0bHkgdXBkYXRlIG90aGVyCiBhY2NvdW50IHByb3BlcnRpZXMgKGZv
ciBleGFtcGxlLCB0aGUgYmFsYW5jZSBvZiB0aGUgYWNjb3VudCBpbiBpdHMgbmF0aXZlCiBj
dXJyZW5jeSkuCgoMCgUFAgIBARIDSAIdCgwKBQUCAgECEgNIICFiBnByb3RvMw==
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# === Enum: Google::Cloud::Universalledger::V1::Accounts::AccountStatus ===
{
    package Google::Cloud::Universalledger::V1::Accounts::AccountStatus;
    use constant {
        ACCOUNT_STATUS_UNSPECIFIED => 0,
        ACCOUNT_STATUS_ACTIVE => 1,
        ACCOUNT_STATUS_INACTIVE => 2,
    };
}

# === Enum: Google::Cloud::Universalledger::V1::Accounts::Role ===
{
    package Google::Cloud::Universalledger::V1::Accounts::Role;
    use constant {
        ROLE_UNSPECIFIED => 0,
        ROLE_PAYER => 5,
        ROLE_RECEIVER => 6,
        ROLE_CONTRACT_CREATOR => 7,
        ROLE_CONTRACT_PARTICIPANT => 8,
    };
}

# === Enum: Google::Cloud::Universalledger::V1::Accounts::ContractPermission ===
{
    package Google::Cloud::Universalledger::V1::Accounts::ContractPermission;
    use constant {
        CONTRACT_PERMISSION_UNSPECIFIED => 0,
        CONTRACT_PERMISSION_STORAGE => 1,
    };
}

# Message definitions

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Universalledger::V1::Accounts - Compiled Protocol Buffers messages for google/cloud/universalledger/v1/accounts.proto

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/universalledger/v1/accounts.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 ENUMS

=head2 Google::Cloud::Universalledger::V1::Accounts::AccountStatus

Enum values are exposed as constants in C<Google::Cloud::Universalledger::V1::Accounts::AccountStatus> (e.g. C<Google::Cloud::Universalledger::V1::Accounts::AccountStatus::ACCOUNT_STATUS_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Universalledger::V1::Accounts::AccountStatus::ACCOUNT_STATUS_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Universalledger::V1::Accounts::AccountStatus::ACCOUNT_STATUS_ACTIVE> => C<1>

=item * C<Google::Cloud::Universalledger::V1::Accounts::AccountStatus::ACCOUNT_STATUS_INACTIVE> => C<2>

=back

=head2 Google::Cloud::Universalledger::V1::Accounts::Role

Enum values are exposed as constants in C<Google::Cloud::Universalledger::V1::Accounts::Role> (e.g. C<Google::Cloud::Universalledger::V1::Accounts::Role::ROLE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Universalledger::V1::Accounts::Role::ROLE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Universalledger::V1::Accounts::Role::ROLE_PAYER> => C<5>

=item * C<Google::Cloud::Universalledger::V1::Accounts::Role::ROLE_RECEIVER> => C<6>

=item * C<Google::Cloud::Universalledger::V1::Accounts::Role::ROLE_CONTRACT_CREATOR> => C<7>

=item * C<Google::Cloud::Universalledger::V1::Accounts::Role::ROLE_CONTRACT_PARTICIPANT> => C<8>

=back

=head2 Google::Cloud::Universalledger::V1::Accounts::ContractPermission

Enum values are exposed as constants in C<Google::Cloud::Universalledger::V1::Accounts::ContractPermission> (e.g. C<Google::Cloud::Universalledger::V1::Accounts::ContractPermission::CONTRACT_PERMISSION_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Universalledger::V1::Accounts::ContractPermission::CONTRACT_PERMISSION_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Universalledger::V1::Accounts::ContractPermission::CONTRACT_PERMISSION_STORAGE> => C<1>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Universalledger::V1::Accounts::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
