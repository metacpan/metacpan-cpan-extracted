package Google::Cloud::Bigquery::V2::JobCreationReason;

use strict;
use warnings;

our $VERSION = '0.14';

use Protobuf::Message;
use Protobuf::DescriptorPool;
use Protobuf::Internal qw(:all);
use MIME::Base64;

BEGIN {
    eval { require Google::Api::FieldBehavior };
    my $descriptor_b64 = <<'EOF';
CjJnb29nbGUvY2xvdWQvYmlncXVlcnkvdjIvam9iX2NyZWF0aW9uX3JlYXNvbi5wcm90bxIY
Z29vZ2xlLmNsb3VkLmJpZ3F1ZXJ5LnYyGh9nb29nbGUvYXBpL2ZpZWxkX2JlaGF2aW9yLnBy
b3RvIrsBChFKb2JDcmVhdGlvblJlYXNvbhJJCgRjb2RlGAEgASgOMjAuZ29vZ2xlLmNsb3Vk
LmJpZ3F1ZXJ5LnYyLkpvYkNyZWF0aW9uUmVhc29uLkNvZGVCA+BBA1IEY29kZSJbCgRDb2Rl
EhQKEENPREVfVU5TUEVDSUZJRUQQABINCglSRVFVRVNURUQQARIQCgxMT05HX1JVTk5JTkcQ
AhIRCg1MQVJHRV9SRVNVTFRTEAMSCQoFT1RIRVIQBEJ1Chxjb20uZ29vZ2xlLmNsb3VkLmJp
Z3F1ZXJ5LnYyQhZKb2JDcmVhdGlvblJlYXNvblByb3RvUAFaO2Nsb3VkLmdvb2dsZS5jb20v
Z28vYmlncXVlcnkvdjIvYXBpdjIvYmlncXVlcnlwYjtiaWdxdWVyeXBiStEPCgYSBA4AOQEK
vAQKAQwSAw4AEjKxBCBDb3B5cmlnaHQgMjAyNiBHb29nbGUgTExDCgogTGljZW5zZWQgdW5k
ZXIgdGhlIEFwYWNoZSBMaWNlbnNlLCBWZXJzaW9uIDIuMCAodGhlICJMaWNlbnNlIik7CiB5
b3UgbWF5IG5vdCB1c2UgdGhpcyBmaWxlIGV4Y2VwdCBpbiBjb21wbGlhbmNlIHdpdGggdGhl
IExpY2Vuc2UuCiBZb3UgbWF5IG9idGFpbiBhIGNvcHkgb2YgdGhlIExpY2Vuc2UgYXQKCiAg
ICAgaHR0cDovL3d3dy5hcGFjaGUub3JnL2xpY2Vuc2VzL0xJQ0VOU0UtMi4wCgogVW5sZXNz
IHJlcXVpcmVkIGJ5IGFwcGxpY2FibGUgbGF3IG9yIGFncmVlZCB0byBpbiB3cml0aW5nLCBz
b2Z0d2FyZQogZGlzdHJpYnV0ZWQgdW5kZXIgdGhlIExpY2Vuc2UgaXMgZGlzdHJpYnV0ZWQg
b24gYW4gIkFTIElTIiBCQVNJUywKIFdJVEhPVVQgV0FSUkFOVElFUyBPUiBDT05ESVRJT05T
IE9GIEFOWSBLSU5ELCBlaXRoZXIgZXhwcmVzcyBvciBpbXBsaWVkLgogU2VlIHRoZSBMaWNl
bnNlIGZvciB0aGUgc3BlY2lmaWMgbGFuZ3VhZ2UgZ292ZXJuaW5nIHBlcm1pc3Npb25zIGFu
ZAogbGltaXRhdGlvbnMgdW5kZXIgdGhlIExpY2Vuc2UuCgoICgECEgMQACEKCQoCAwASAxIA
KQoICgEIEgMUAFIKCQoCCAsSAxQAUgoICgEIEgMVACIKCQoCCAoSAxUAIgoICgEIEgMWADcK
CQoCCAgSAxYANwoICgEIEgMXADUKCQoCCAESAxcANQrZAgoCBAASBCAAOQEazAIgUmVhc29u
IGFib3V0IHdoeSBhIEpvYiB3YXMgY3JlYXRlZCBmcm9tIGEKIFtgam9icy5xdWVyeWBdKGh0
dHBzOi8vY2xvdWQuZ29vZ2xlLmNvbS9iaWdxdWVyeS9kb2NzL3JlZmVyZW5jZS9yZXN0L3Yy
L2pvYnMvcXVlcnkpCiBtZXRob2Qgd2hlbiB1c2VkIHdpdGggYEpPQl9DUkVBVElPTl9PUFRJ
T05BTGAgSm9iIGNyZWF0aW9uIG1vZGUuCgogRm9yCiBbYGpvYnMuaW5zZXJ0YF0oaHR0cHM6
Ly9jbG91ZC5nb29nbGUuY29tL2JpZ3F1ZXJ5L2RvY3MvcmVmZXJlbmNlL3Jlc3QvdjIvam9i
cy9pbnNlcnQpCiBtZXRob2QgY2FsbHMgaXQgd2lsbCBhbHdheXMgYmUgYFJFUVVFU1RFRGAu
CgoKCgMEAAESAyAIGQpGCgQEAAQAEgQiAjUDGjggSW5kaWNhdGVzIHRoZSBoaWdoIGxldmVs
IHJlYXNvbiB3aHkgYSBqb2Igd2FzIGNyZWF0ZWQuCgoMCgUEAAQAARIDIgcLCikKBgQABAAC
ABIDJAQZGhogUmVhc29uIGlzIG5vdCBzcGVjaWZpZWQuCgoOCgcEAAQAAgABEgMkBBQKDgoH
BAAEAAIAAhIDJBcYCiwKBgQABAACARIDJwQSGh0gSm9iIGNyZWF0aW9uIHdhcyByZXF1ZXN0
ZWQuCgoOCgcEAAQAAgEBEgMnBA0KDgoHBAAEAAIBAhIDJxARCqkCCgYEAAQAAgISAy4EFRqZ
AiBUaGUgcXVlcnkgcmVxdWVzdCByYW4gYmV5b25kIGEgc3lzdGVtIGRlZmluZWQgdGltZW91
dCBzcGVjaWZpZWQgYnkgdGhlCiBbdGltZW91dE1zIGZpZWxkIGluIHRoZQogUXVlcnlSZXF1
ZXN0XShodHRwczovL2Nsb3VkLmdvb2dsZS5jb20vYmlncXVlcnkvZG9jcy9yZWZlcmVuY2Uv
cmVzdC92Mi9qb2JzL3F1ZXJ5I3F1ZXJ5cmVxdWVzdCkuCiBBcyBhIHJlc3VsdCBpdCB3YXMg
Y29uc2lkZXJlZCBhIGxvbmcgcnVubmluZyBvcGVyYXRpb24gZm9yIHdoaWNoIGEgam9iCiB3
YXMgY3JlYXRlZC4KCg4KBwQABAACAgESAy4EEAoOCgcEAAQAAgICEgMuExQKRwoGBAAEAAID
EgMxBBYaOCBUaGUgcmVzdWx0cyBmcm9tIHRoZSBxdWVyeSBjYW5ub3QgZml0IGluIHRoZSBy
ZXNwb25zZS4KCg4KBwQABAACAwESAzEEEQoOCgcEAAQAAgMCEgMxFBUKVgoGBAAEAAIEEgM0
BA4aRyBCaWdRdWVyeSBoYXMgZGV0ZXJtaW5lZCB0aGF0IHRoZSBxdWVyeSBuZWVkcyB0byBi
ZSBleGVjdXRlZCBhcyBhIEpvYi4KCg4KBwQABAACBAESAzQECQoOCgcEAAQAAgQCEgM0DA0K
UgoEBAACABIDOAI8GkUgT3V0cHV0IG9ubHkuIFNwZWNpZmllcyB0aGUgaGlnaCBsZXZlbCBy
ZWFzb24gd2h5IGEgSm9iIHdhcyBjcmVhdGVkLgoKDAoFBAACAAYSAzgCBgoMCgUEAAIAARID
OAcLCgwKBQQAAgADEgM4Dg8KDAoFBAACAAgSAzgQOwoPCggEAAIACJwIABIDOBE6YgZwcm90
bzM=
EOF
    Protobuf::DescriptorPool->generated_pool->add_serialized_file(MIME::Base64::decode_base64($descriptor_b64));
}

# Message definitions

# === Message: Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason ===
    # Fields for JobCreationReason
    # Field: code Type: 14 (.google.cloud.bigquery.v2.JobCreationReason.Code)

# Enum: Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code
{
    package Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code;
    use constant {
        CODE_UNSPECIFIED => 0,
        REQUESTED => 1,
        LONG_RUNNING => 2,
        LARGE_RESULTS => 3,
        OTHER => 4,
    };
}
our $JobCreationReason_CODE_UNSPECIFIED = 0;
our $JobCreationReason_REQUESTED = 1;
our $JobCreationReason_LONG_RUNNING = 2;
our $JobCreationReason_LARGE_RESULTS = 3;
our $JobCreationReason_OTHER = 4;

1;

__END__

=encoding UTF-8

=head1 NAME

Google::Cloud::Bigquery::V2::JobCreationReason - Compiled Protocol Buffers messages for google/cloud/bigquery/v2/job_creation_reason.proto

=head1 SYNOPSIS

    use Google::Cloud::Bigquery::V2::JobCreationReason;

    my $msg = Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason->new({
        code => $code,
    });

    # Read or update a field
    my $val = $msg->code();

    # Binary wire-format roundtrip
    my $bytes   = $msg->serialize();
    my $decoded = Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason->parse($bytes);

    # Canonical ProtoJSON
    my $json = $msg->to_json();

=head1 DESCRIPTION

Auto-generated L<Protobuf> message classes compiled from C<google/cloud/bigquery/v2/job_creation_reason.proto>. All message classes inherit from
L<Protobuf::Message> and support C<new()>, C<serialize()>, C<parse()>,
C<to_json()>, C<from_json()>, C<to_text()>, and C<to_perl()>.

=head1 MESSAGES

=head2 Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason

Reason about why a Job was created from a
[`jobs.query`](https://cloud.google.com/bigquery/docs/reference/rest/v2/jobs/query)
method when used with `JOB_CREATION_OPTIONAL` Job creation mode.

For
[`jobs.insert`](https://cloud.google.com/bigquery/docs/reference/rest/v2/jobs/insert)
method calls it will always be `REQUESTED`.

Inherits from L<Protobuf::Message>.

=head3 Accessors

=over 4

=item * C<< $msg->code() >> / C<< $msg->code($value) >>

Type: C<Enum> (L<Google::Cloud::Bigquery::V2::JobCreationReason::Code>)

Output only. Specifies the high level reason why a Job was created.

=back

=head3 Enum: Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code

Enum values are exposed as constants in C<Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code> (e.g. C<Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code::CODE_UNSPECIFIED>).

=over 4

=item * C<Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code::CODE_UNSPECIFIED> => C<0>

=item * C<Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code::REQUESTED> => C<1>

=item * C<Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code::LONG_RUNNING> => C<2>

=item * C<Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code::LARGE_RESULTS> => C<3>

=item * C<Google::Cloud::Bigquery::V2::JobCreationReason::JobCreationReason::Code::OTHER> => C<4>

=back

=head1 SEE ALSO

L<Protobuf>, L<Protobuf::Message>, L<Google::Cloud::Bigquery::V2::JobCreationReason::Types>, L<https://protobuf.dev/>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
