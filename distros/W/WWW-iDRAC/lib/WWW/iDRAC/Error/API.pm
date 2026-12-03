package WWW::iDRAC::Error::API;

# ABSTRACT: Raised when the iDRAC answers with an HTTP error or racadm prints ERROR:

use Moo;
extends 'WWW::iDRAC::Error';

our $VERSION = '0.001';


has http_status => ( is => 'ro' );


has message_id => ( is => 'ro' );


has api_message => ( is => 'ro' );


has resolution => ( is => 'ro' );


# what racadm says when the object, the group or the job asked for is not there
my %RACADM_NOT_FOUND = map { $_ => 1 } qw( RAC992 RAC1019 RAC1020 );

sub is_not_found {
  my ( $self ) = @_;
  return $self->http_status == 404 ? 1 : 0 if defined $self->http_status;
  return defined $self->message_id && $RACADM_NOT_FOUND{ $self->message_id } ? 1 : 0;
}

sub is_unauthorized { defined $_[0]->http_status && $_[0]->http_status == 401 ? 1 : 0 }


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Error::API - Raised when the iDRAC answers with an HTTP error or racadm prints ERROR:

=head1 VERSION

version 0.001

=head1 DESCRIPTION

Raised for an HTTP answer with an error status, and for an error that racadm
printed (see L<WWW::iDRAC::Racadm>), which has no HTTP status.

Redfish reports an error as C<< {"error": {"code", "message",
"@Message.ExtendedInfo": [...]}} >>. The first entry of the extended
information is what Dell fills with the useful part, and it ends up in
L</message_id>, L</api_message> and L</resolution>.

=head2 http_status

The HTTP status code as a number, for example 404. C<undef> for an error that
racadm printed, which comes over SSH and has no status.

=head2 message_id

Dell's identifier of the message, for example C<IDRAC.1.6.SYS403> from
Redfish or C<RAC1019> from racadm, when the iDRAC sent one.

=head2 api_message

What the iDRAC said, if it said anything.

=head2 resolution

What Dell suggests doing about it, if the iDRAC sent a suggestion.

=head2 is_not_found

True for status 404, and for the racadm errors that say the object, the
group or the job asked for does not exist (C<RAC992>, C<RAC1019>,
C<RAC1020>).

=head2 is_unauthorized

True for status 401.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-idrac/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
