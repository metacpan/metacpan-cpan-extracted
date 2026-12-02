package Infisical::SDK::Error::Request;

use Moo;
use Types::Standard qw(Any Int Str);

extends 'Infisical::SDK::Error';

has method      => ( is => 'ro', isa => Str, required => 1 );
has url         => ( is => 'ro', isa => Str, required => 1 );
has status_code => ( is => 'ro', isa => Int, required => 1 );
has request_id  => ( is => 'ro', isa => Str );
has body        => ( is => 'ro', isa => Any );

around as_string => sub {
    my ( $orig, $self ) = @_;
    my $prefix = sprintf '[URL=%s] [Method=%s] [StatusCode=%d] ', $self->url, $self->method, $self->status_code;
    return $prefix . $self->$orig;
};

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Error::Request - Infisical answered with an error status

=head1 SYNOPSIS

    my $secret = eval { $infisical->secrets->get(%args) };
    if ( ref $@ && $@->isa('Infisical::SDK::Error::Request') && $@->status_code == 404 ) {
        ...    # no such secret
    }

=head1 DESCRIPTION

Thrown when Infisical responds with a 4xx or 5xx status. The message is the
one Infisical returned, such as C<Secret with name 'API_KEY' not found>, and
the stringified exception leads with the request, matching the other
Infisical SDKs:

    [URL=https://app.infisical.com/api/v4/secrets/API_KEY?...] [Method=GET] [StatusCode=404] Secret with name 'API_KEY' not found at app.pl line 12.

=head1 ATTRIBUTES

=head2 status_code

The HTTP status code, such as C<401>, C<403> or C<404>.

=head2 method, url

The request that failed.

=head2 request_id

Infisical's request ID, when the response included one. Include it when
contacting support.

=head2 body

The decoded response body, unchanged: a hash reference for JSON responses,
otherwise the raw text.

See L<Infisical::SDK::Error> for the attributes every exception has.

=head1 METHODS

=head2 as_string

The message, prefixed with the request's URL, method and status code.

=cut
