use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK ();
use Azure::SDK::Core::Pipeline;
use Azure::SDK::Core::Transport::Default;
use Azure::SDK::Core::Policy::Headers;
use Azure::SDK::Core::Policy::Telemetry;
use Azure::SDK::Core::Policy::Diagnostics;
use Azure::SDK::Core::Policy::Retry;
use Azure::SDK::Core::Policy::Credential;

class Azure::SDK::Core::ClientOptions {
    field $api_version         :param :reader = '2026-05-08-preview';
    field $diagnostics_enabled :param :reader = 1;
    field $user_agent          :param :reader = undef;
    field $max_retries         :param :reader = 3;
    field $base_delay          :param :reader = 0.5;
    field $default_headers     :param :reader = {};
    field $transport           :param :reader = undef;
    field $credential          :param :reader = undef;
    field $logger              :param :reader = undef;
    field $max_response_bytes  :param :reader = 64 * 1024 * 1024;
    field $per_call_policies   :param :reader = [];
    field $per_try_policies    :param :reader = [];

    ADJUST {
        $user_agent //= 'azure-sdk-perl/' . ( $Azure::SDK::VERSION // '0.001' );
        $transport  //= Azure::SDK::Core::Transport::Default->new(
            max_response_bytes => $max_response_bytes,
        );
    }

    method build_pipeline () {
        my @policies = (
            Azure::SDK::Core::Policy::Headers->new( headers => $default_headers ),
            Azure::SDK::Core::Policy::Telemetry->new( user_agent => $user_agent ),
            Azure::SDK::Core::Policy::Diagnostics->new(
                enabled => $diagnostics_enabled,
                logger  => $logger,
            ),
            $per_call_policies->@*,
            Azure::SDK::Core::Policy::Retry->new(
                max_retries => $max_retries,
                base_delay  => $base_delay,
            ),
            $per_try_policies->@*,
        );

        push @policies,
            Azure::SDK::Core::Policy::Credential->new( credential => $credential )
            if defined $credential && $credential->applies_to_request;

        return Azure::SDK::Core::Pipeline->new(
            policies  => \@policies,
            transport => $transport,
        );
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::ClientOptions - shared client configuration and pipeline factory

=head1 SYNOPSIS

  my $options = Azure::SDK::Core::ClientOptions->new(
      api_version => '2025-01-05',
      credential  => $credential,
      logger      => sub ($line) { warn "$line\n" },
  );

  my $pipeline = $options->build_pipeline;

=head1 DESCRIPTION

C<Azure::SDK::Core::ClientOptions> holds the configuration every client shares:
API version, diagnostics, user-agent, retry tuning, default headers, transport,
credential, and any custom policies. Its C<build_pipeline> method assembles a
default pipeline with sensible policy ordering so service clients do not have to
wire the pipeline by hand.

=head2 Default pipeline ordering

=over 4

=item 1.

Headers (per-call)

=item 2.

Telemetry (per-call)

=item 3.

Diagnostics (per-call)

=item 4.

Custom per-call policies

=item 5.

Retry (the per-try boundary)

=item 6.

Custom per-try policies

=item 7.

Credential (per-try, only when a credential is configured)

=back

=head1 CONSTRUCTOR

=head2 new

Named parameters (all optional):

=over 4

=item C<api_version>

Service API version. Defaults to C<2026-05-08-preview>.

=item C<diagnostics_enabled>

Whether the diagnostics policy emits log lines. Defaults to true.

=item C<user_agent>

User-agent string. Defaults to C<azure-sdk-perl/$VERSION>.

=item C<max_retries>

Maximum retry attempts. Defaults to 3.

=item C<base_delay>

Base retry backoff in seconds. Defaults to 0.5.

=item C<default_headers>

Hashref of headers applied to every request. Defaults to empty.

=item C<max_response_bytes>

Maximum response body size buffered by the default
L<Azure::SDK::Core::Transport::Default> transport. Defaults to 64 MiB. When a
response exceeds the cap, the transport throws L<Azure::SDK::Core::Error> with
C<code> set to C<ResponseTooLarge> and a message that names the configured cap.
Set to C<0> to disable the cap for workloads that intentionally buffer larger
responses.

=item C<transport>

Transport implementation. Defaults to a new
L<Azure::SDK::Core::Transport::Default>. C<max_response_bytes> is applied when
this default transport is created; custom transports are responsible for their
own response-size behavior.

=item C<credential>

Optional L<Azure::SDK::Core::Credential>. When set, a credential policy is added
to the per-try stage.

=item C<logger>

Optional coderef passed to the diagnostics policy.

=item C<per_call_policies>

Optional arrayref of extra per-call policies inserted before the retry boundary.

=item C<per_try_policies>

Optional arrayref of extra per-try policies inserted after the retry boundary.

=back

=head1 METHODS

=head2 build_pipeline

Returns an L<Azure::SDK::Core::Pipeline> wired with the default policy ordering.

=head1 SEE ALSO

L<Azure::SDK::Core::Pipeline>, L<Azure::SDK::Core>

=cut
