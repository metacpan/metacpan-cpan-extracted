package Infisical::SDK::Auth;

use Moo;
use Types::Standard qw(InstanceOf);

use Infisical::SDK::Auth::UniversalAuth;

use namespace::clean;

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

has universal_auth => (
    is       => 'lazy',
    init_arg => undef,
);

sub _build_universal_auth {
    my ($self) = @_;
    return Infisical::SDK::Auth::UniversalAuth->new( sdk => $self->_sdk, http => $self->_http );
}

sub access_token {
    my ($self) = @_;
    return $self->_http->access_token;
}

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Auth - Authentication methods for Infisical::SDK

=head1 SYNOPSIS

    $infisical->auth->universal_auth->login(
        client_id     => $client_id,
        client_secret => $client_secret,
    );

    my $token = $infisical->auth->access_token;

=head1 DESCRIPTION

The authentication client, reached through L<Infisical::SDK/auth>. Each
authentication method is an attribute; logging in through one stores the
access token on the client, so every later call is authenticated.

=head1 ATTRIBUTES

=head2 universal_auth

Returns the L<Infisical::SDK::Auth::UniversalAuth> client.

=head1 METHODS

=head2 access_token

Returns the access token the client currently sends, or C<undef> before
logging in.

=cut
