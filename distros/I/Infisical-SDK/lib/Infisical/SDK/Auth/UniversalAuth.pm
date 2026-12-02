package Infisical::SDK::Auth::UniversalAuth;

use Moo;
use Types::Standard qw(InstanceOf);

use Infisical::SDK::Args qw(named_args);
use Infisical::SDK::Error;
use Infisical::SDK::Types qw(NonEmptyString);

use namespace::clean;

my %ENV_NAME = (
    client_id     => 'INFISICAL_UNIVERSAL_AUTH_CLIENT_ID',
    client_secret => 'INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET',
);

has _sdk => (
    init_arg => 'sdk',
    is       => 'ro',
    isa      => InstanceOf ['Infisical::SDK'],
    weak_ref => 1,
    required => 1,
);

has _http => (
    init_arg => 'http',
    is       => 'ro',
    isa      => InstanceOf ['Infisical::SDK::HTTP'],
    required => 1,
);

#<<< signature tables stay aligned
my $login_args = named_args(
    __PACKAGE__ . '->login',
    client_id         => NonEmptyString, { optional => 1 },
    client_secret     => NonEmptyString, { optional => 1 },
    organization_slug => NonEmptyString, { optional => 1 },
);
#>>>

sub login {
    my ( $self, @args ) = @_;
    my $args = $login_args->(@args);

    for my $name (qw(client_id client_secret)) {
        $args->{$name} //= $ENV{ $ENV_NAME{$name} };
        next if length( $args->{$name} // q{} );
        Infisical::SDK::Error::Validation->throw(
            __PACKAGE__ . "->login: pass $name or set the $ENV_NAME{$name} environment variable" );
    }

    my $res = $self->_http->post(
        '/api/v1/auth/universal-auth/login',
        json => {
            clientId     => $args->{client_id},
            clientSecret => $args->{client_secret},
            ( defined $args->{organization_slug} ? ( organizationSlug => $args->{organization_slug} ) : () ),
        },
        idempotent => 1,
    );

    # Keep any token from an earlier login unless this one returned a usable token.
    my $token = ref $res eq 'HASH' ? $res->{accessToken} : undef;
    Infisical::SDK::Error->throw( __PACKAGE__ . '->login: the login response has no access token' )
        if !defined $token || ref $token || !length $token;

    $self->_http->access_token($token);

    return $self->_sdk;
}

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Auth::UniversalAuth - Log in with a Universal Auth machine identity

=head1 SYNOPSIS

    $infisical->auth->universal_auth->login(
        client_id     => $client_id,
        client_secret => $client_secret,
    );

    # Or read the credentials from INFISICAL_UNIVERSAL_AUTH_CLIENT_ID
    # and INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET
    my $infisical = Infisical::SDK->new->auth->universal_auth->login;

=head1 DESCRIPTION

L<Universal Auth|https://infisical.com/docs/documentation/platform/identities/universal-auth>
authenticates a machine identity with a client ID and client secret. Create
them under B<Organization Settings> > B<Access Control> > B<Identities>, and
give the identity access to the projects it needs.

=head1 METHODS

=head2 login

    $infisical->auth->universal_auth->login(%args);

Exchanges the credentials for an access token and stores it on the client.
Returns the L<Infisical::SDK> object, so construction and login can be
chained.

Throws an L<Infisical::SDK::Error::Request> with status 401 if the
credentials are wrong, and an L<Infisical::SDK::Error> if the response has no
access token. In both cases the token from an earlier login stays in place.

=over 4

=item client_id

The identity's client ID. Defaults to the
C<INFISICAL_UNIVERSAL_AUTH_CLIENT_ID> environment variable.

=item client_secret

The identity's client secret. Defaults to the
C<INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET> environment variable.

=item organization_slug

Log in to this sub-organization of the identity's organization.

=back

=cut
