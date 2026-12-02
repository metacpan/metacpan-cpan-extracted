package Infisical::SDK;

use Moo;

use Infisical::SDK::Args qw(named_args);
use Infisical::SDK::Auth;
use Infisical::SDK::Error;
use Infisical::SDK::HTTP;
use Infisical::SDK::Secrets;
use Infisical::SDK::Types qw(PositiveNumber SiteUrl UserAgent WholeNumber);

use namespace::clean;

our $VERSION = '0.002';

# BUILDARGS checks the types of these options.
has site_url => (
    is      => 'ro',
    default => 'https://app.infisical.com',
);

has timeout => (
    is      => 'ro',
    default => 10,
);

has max_retries => (
    is      => 'ro',
    default => 4,
);

has ua => ( is => 'ro' );

has _http => (
    is       => 'lazy',
    init_arg => undef,
);

has auth => (
    is       => 'lazy',
    init_arg => undef,
);

has secrets => (
    is       => 'lazy',
    init_arg => undef,
);

#<<< signature tables stay aligned
my $new_args = named_args(
    __PACKAGE__ . '->new',
    site_url    => SiteUrl,        { optional => 1 },
    timeout     => PositiveNumber, { optional => 1 },
    max_retries => WholeNumber,    { optional => 1 },
    ua          => UserAgent,      { optional => 1 },
);
#>>>

# Checked here, so a bad option throws an Infisical::SDK::Error::Validation
# like every other method.
sub BUILDARGS {
    my ( undef, @args ) = @_;
    return $new_args->(@args);
}

sub _build__http {
    my ($self) = @_;
    return Infisical::SDK::HTTP->new(
        base_url    => $self->site_url,
        timeout     => $self->timeout,
        max_retries => $self->max_retries,
        ( defined $self->ua ? ( ua => $self->ua ) : () ),
    );
}

sub _build_auth {
    my ($self) = @_;
    return Infisical::SDK::Auth->new( sdk => $self, http => $self->_http );
}

sub _build_secrets {
    my ($self) = @_;
    return Infisical::SDK::Secrets->new( http => $self->_http );
}

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK - Perl client for the Infisical secrets management platform

=head1 SYNOPSIS

    use Infisical::SDK;

    my $project_id = $ENV{INFISICAL_PROJECT_ID};

    my $infisical = Infisical::SDK->new(
        site_url => 'https://app.infisical.com',    # the default
    );

    $infisical->auth->universal_auth->login(
        client_id     => $ENV{INFISICAL_UNIVERSAL_AUTH_CLIENT_ID},
        client_secret => $ENV{INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET},
    );

    my $secret = $infisical->secrets->create(
        project_id   => $project_id,
        environment  => 'dev',
        secret_name  => 'DATABASE_URL',
        secret_value => 'postgres://app@db/app',
    );

    my $db_url = $infisical->secrets->get(
        project_id  => $project_id,
        environment => 'dev',
        secret_name => 'DATABASE_URL',
    )->secret_value;

    $infisical->secrets->update(
        project_id   => $project_id,
        environment  => 'dev',
        secret_name  => 'DATABASE_URL',
        secret_value => 'postgres://app@replica/app',
    );

    # Load every secret under /backend (and its subfolders) into %ENV
    my @secrets = $infisical->secrets->list(
        project_id    => $project_id,
        environment   => 'prod',
        secret_path   => '/backend',
        recursive     => 1,
        attach_to_env => 1,
    );

=head1 DESCRIPTION

Infisical::SDK is the official Perl client for L<Infisical|https://infisical.com>.
It authenticates as a machine identity and reads and writes secrets through
the Infisical REST API.

The client is split into areas of concern, each reached through an accessor
on the main object:

=over 4

=item * L<< C<auth>|Infisical::SDK::Auth >> - authentication methods. Logging
in stores the access token on the client, so every later call is
authenticated.

=item * L<< C<secrets>|Infisical::SDK::Secrets >> - create, update, fetch,
list and delete secrets.

=back

Every method takes named arguments, validates them before any request is
made, and throws an L<Infisical::SDK::Error> object when something goes wrong.

=head1 CONSTRUCTOR

=head2 new

    my $infisical = Infisical::SDK->new(%options);

All options are optional. An unknown option or an invalid value throws an
L<Infisical::SDK::Error::Validation>, so a typo such as C<siteUrl> fails
instead of silently sending your credentials to Infisical Cloud.

=over 4

=item site_url

Base URL of the Infisical instance, starting with C<http://> or C<https://>.
Defaults to C<https://app.infisical.com>.
Use C<https://eu.infisical.com> for the EU region, or the URL of your own
instance when self-hosting.

=item timeout

Seconds to wait for each HTTP request before giving up. Defaults to C<10>.

=item max_retries

How many times a request is retried after the server rate-limits it (HTTP
429) or a temporary network error, such as a refused connection or a timeout.
Defaults to C<4>. Errors that a retry cannot fix, such as an untrusted TLS
certificate, fail at once. Retries back off
exponentially, starting at one second, and honour the C<Retry-After> header.
A request that changes data is retried after a network error only when the
connection was never opened, so a lost response can never make the server
apply a change twice.

=item ua

An object that implements L<HTTP::Tiny>'s C<request> method, used instead of
the default L<HTTP::Tiny> instance. Use it to route traffic through a proxy,
add custom TLS settings, or stub the network in tests:

    my $infisical = Infisical::SDK->new(
        ua => HTTP::Tiny->new( proxy => 'http://proxy.internal:3128' ),
    );

=back

=head1 ATTRIBUTES

=head2 auth

Returns the L<Infisical::SDK::Auth> client.

=head2 secrets

Returns the L<Infisical::SDK::Secrets> client.

=head2 site_url, timeout, max_retries, ua

The values passed to L</new>.

=head1 ERROR HANDLING

Methods throw exceptions on failure. Every exception is an
L<Infisical::SDK::Error>, with subclasses for each kind of failure:

    use Scalar::Util qw(blessed);

    my $secret = eval { $infisical->secrets->get(%args) };
    if ( my $err = $@ ) {
        die $err unless blessed $err && $err->isa('Infisical::SDK::Error');

        if ( $err->isa('Infisical::SDK::Error::Request') && $err->status_code == 404 ) {
            ...    # the secret does not exist
        }
    }

See L<Infisical::SDK::Error> for the full hierarchy.

=head1 SEE ALSO

L<Infisical::SDK::Auth::UniversalAuth>, L<Infisical::SDK::Secrets>,
L<Infisical::SDK::Secret>, L<Infisical::SDK::Error>,
L<https://infisical.com/docs>

=head1 AUTHOR

Infisical E<lt>support@infisical.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Infisical.

This library is free software, released under the MIT License. See the
F<LICENSE> file in the distribution.

=cut
