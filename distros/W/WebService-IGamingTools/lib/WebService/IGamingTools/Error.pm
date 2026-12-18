package WebService::IGamingTools::Error;

use 5.014;
use strict;
use warnings;

use Carp ();

our $VERSION = '0.01';

use overload
  '""'     => sub { $_[0]->message },
  bool     => sub { 1 },
  fallback => 1;

sub new {
    my ( $class, %args ) = @_;
    return bless {
        message      => defined $args{message} ? $args{message} : 'iGaming Tools API error',
        status       => $args{status} || 0,
        detail       => $args{detail},
        code         => $args{code},
        field_errors => $args{field_errors} || {},
    }, $class;
}

# Dies with a new error object. croak passes a reference through untouched.
sub throw {
    my $class = shift;
    Carp::croak( $class->new(@_) );
}

sub message      { $_[0]{message} }
sub status       { $_[0]{status} }
sub detail       { $_[0]{detail} }
sub code         { $_[0]{code} }
sub field_errors { $_[0]{field_errors} }

1;

__END__

=encoding utf8

=head1 NAME

WebService::IGamingTools::Error - error object raised by WebService::IGamingTools

=head1 SYNOPSIS

    use Scalar::Util qw(blessed);

    my $page = eval { $igt->search_slots( rtp_min => 'abc' ) };
    if ( blessed $@ && $@->isa('WebService::IGamingTools::Error') ) {
        my $err = $@;
        print $err->status, ' ', $err->detail, "\n";
        print "$_: @{ $err->field_errors->{$_} }\n" for sort keys %{ $err->field_errors };
    }

=head1 DESCRIPTION

L<WebService::IGamingTools> dies with an object of this class when the API answers
with an HTTP error status, when it cannot be reached, when its answer is not a JSON
object, and when a call is made without an API key. The object stringifies to its
message, so an uncaught error still prints a readable line. The message never
contains the API key.

=head1 METHODS

=head2 message

The full text, such as C<iGaming Tools API answered HTTP 404: Not found.>

=head2 status

The HTTP status of the answer, or 0 when no HTTP error status applies (no API key,
network failure, an answer that is not JSON).

=head2 detail

The API's C<detail> message. When the error body has no C<detail>, its fields are
joined into one line as C<field: message; ...>; when the body is not JSON, this is the
HTTP reason phrase. C<undef> when C<status> is 0.

=head2 code

The API's machine-readable C<code>, such as C<not_found> or C<validation_error>,
or C<undef> when the API sent none.

=head2 field_errors

A hash reference of per-field validation messages from the API's C<field_errors>,
such as C<< { rtp_min => ['Enter a number.'] } >>. Empty when there are none.

=head2 new

    my $err = WebService::IGamingTools::Error->new(%fields);

Builds an object from C<message>, C<status>, C<detail>, C<code> and C<field_errors>.

=head2 throw

    WebService::IGamingTools::Error->throw(%fields);

Builds an object and dies with it.

=head1 SEE ALSO

L<WebService::IGamingTools>, L<https://i-gaming.tools/>, L<https://i-gaming.tools/docs/>

=head1 AUTHOR

iGaming Tools E<lt>hello@i-gaming.toolsE<gt>

=head1 LICENSE

Copyright (c) 2026 iGaming Tools.

This library is free software, released under the MIT License.
See the F<LICENSE> file in the distribution.

=cut
