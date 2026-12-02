package Infisical::SDK::Error::Network;

use Moo;
use Types::Standard qw(Str);

extends 'Infisical::SDK::Error';

has method => ( is => 'ro', isa => Str, required => 1 );
has url    => ( is => 'ro', isa => Str, required => 1 );

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Error::Network - A request got no response

=head1 SYNOPSIS

    use Scalar::Util qw(blessed);

    my @secrets = eval { $infisical->secrets->list(%args) };
    if ( blessed $@ && $@->isa('Infisical::SDK::Error::Network') ) {
        warn 'Infisical is unreachable (', $@->method, ' ', $@->url, "), using the cached copy\n";
        @secrets = load_cached_secrets();
    }

=head1 DESCRIPTION

Thrown when a request never got a response: the connection failed, TLS could
not be negotiated, or the request timed out. The SDK has already retried it
where that was safe (see L<Infisical::SDK/max_retries>).

=head1 ATTRIBUTES

=head2 method, url

The request that failed.

See L<Infisical::SDK::Error> for the attributes every exception has.

=cut
