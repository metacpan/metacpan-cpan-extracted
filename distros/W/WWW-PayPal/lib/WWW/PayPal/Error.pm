package WWW::PayPal::Error;

# ABSTRACT: Exception object thrown for failed PayPal API calls

use Moo;
use Carp qw(croak);
use namespace::clean;
# after namespace::clean on purpose: it would sweep the overload entries
use overload
    '""'     => sub { $_[0]->to_string },
    'bool'   => sub { 1 },
    fallback => 1;

our $VERSION = '0.004';


has message => ( is => 'ro', default => sub { 'unknown error' } );


has method => ( is => 'ro' );


has path => ( is => 'ro' );


has status => ( is => 'ro' );


has name => ( is => 'ro' );


has issue => ( is => 'ro' );


has details => ( is => 'ro', default => sub { [] } );


has debug_id => ( is => 'ro' );


has data => ( is => 'ro' );


has body => ( is => 'ro' );


has is_network => ( is => 'ro', default => sub { 0 } );


sub throw {
    my ( $class, %args ) = @_;
    croak $class->new(%args);
}


sub to_string {
    my ($self) = @_;
    return defined $self->method && defined $self->path
        ? 'PayPal API error (' . $self->method . ' ' . $self->path . '): ' . $self->message
        : $self->message;
}



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::PayPal::Error - Exception object thrown for failed PayPal API calls

=head1 VERSION

version 0.004

=head1 SYNOPSIS

    use Scalar::Util qw(blessed);

    my $order = eval { $pp->orders->get($id) };
    if ( my $err = $@ ) {
        if ( blessed $err && $err->isa('WWW::PayPal::Error') ) {
            if ( ( $err->name // '' ) eq 'RESOURCE_NOT_FOUND' ) { ... }
            warn 'retry later' if $err->is_network;
            warn $err->debug_id;
        }
        die $err;    # stringifies to "PayPal API error (GET /v2/...): ..."
    }

=head1 DESCRIPTION

Thrown by L<WWW::PayPal::Role::HTTP> whenever a call to PayPal fails: a
non-2xx response, a response body that is not valid JSON, a transport failure
or a failed OAuth2 token exchange.

The object stringifies to the same message the library used to croak as a
plain string, so C<$@ =~ /PayPal API error \(POST \/v2\/[^)]*\): .../> keeps
working. The string carries no C<at FILE line N> suffix and no trailing
newline. It is always true in boolean context.

=head2 message

Human readable message: PayPal's C<message>, else its C<error_description>,
else its C<error>, falling back to the HTTP status line. Defaults to
C<unknown error> when the object is built without one.

=head2 method

HTTP method of the failed request. Undefined for OAuth2 token failures.

=head2 path

Request path of the failed call. Undefined for OAuth2 token failures.

=head2 status

HTTP status code, e.g. C<422>. Also C<500> for network failures, where it is
LWP's own synthetic status.

=head2 name

PayPal's error name, e.g. C<UNPROCESSABLE_ENTITY> or C<RESOURCE_NOT_FOUND>.
Undefined if the body carried none.

=head2 issue

The C<issue> of the first entry in C<details>, e.g. C<ORDER_ALREADY_CAPTURED>,
or undef.

=head2 details

ArrayRef of PayPal's C<details> entries. Empty when there are none.

=head2 debug_id

PayPal's C<debug_id>, the value to quote to PayPal support. Undef if absent.

=head2 data

The decoded response body, or undef if it was missing or not valid JSON.
Undef for a failed OAuth2 token exchange: the token endpoint's answer does
not go into the error.

=head2 body

The raw response body as received. Undef for a failed OAuth2 token exchange.

=head2 is_network

True when no HTTP answer came back from PayPal at all (DNS, connect, TLS,
timeout), as opposed to PayPal answering with an error.

=head2 throw

    WWW::PayPal::Error->throw( message => '...', status => 500 );

Constructs the object and throws it.

=head2 to_string

The string form: C<PayPal API error (METHOD PATH): message> for API calls,
the bare C<message> (C<PayPal OAuth2 failed: ...>) for token failures.

=head1 SEE ALSO

=over 4

=item * L<WWW::PayPal::Role::HTTP>

=back

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-paypal/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
