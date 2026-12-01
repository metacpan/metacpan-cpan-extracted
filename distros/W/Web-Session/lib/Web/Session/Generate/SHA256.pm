package Web::Session::Generate::SHA256;

use strict;
use Crypt::URandom;

our $VERSION = '1.2.0';

sub generate {
    my $session = shift;
    my $length  = 64;

    if ( exists $session->{args}->{IDLength} ) {
        $length = $session->{args}->{IDLength};
    }

    # No fallback: an ID derived from time(), rand() and the PID could be
    # guessed, failing to create the session is safer.
    my $bytes =
      eval { Crypt::URandom::urandom( int( ( $length + 1 ) / 2 ) ) };
    unless ( defined $bytes ) {

        # Apache::Session::TIEHASH has already flagged the session as new and
        # its DESTROY saves new sessions: without this, the session would be
        # written without ID (lock file "Apache-Session-.lock", SQL row with
        # a NULL id).
        $session->{status} = 0;
        die "Unable to generate a session ID, no secure random source: $@";
    }
    $session->{data}->{_session_id} =
      substr( unpack( 'H*', $bytes ), 0, $length );
}

sub validate {

    #This routine checks to ensure that the session ID is in the form
    #we expect.  This must be called before we start diddling around
    #in the database or the disk.

    my $session = shift;

    if ( $session->{data}->{_session_id} =~ /^([a-fA-F0-9]+)$/ ) {
        $session->{data}->{_session_id} = $1;
    }
    else {
        die "Invalid session ID: " . $session->{data}->{_session_id};
    }
}

1;

__END__

=head1 NAME

=encoding utf8

Web::Session::Generate::SHA256 - Generate random session IDs

=head1 SYNOPSIS

 use Web::Session::Generate::SHA256;

 Web::Session::Generate::SHA256::generate($session);
 Web::Session::Generate::SHA256::validate($session);

=head1 DESCRIPTION

This module fulfills the ID generation interface of L<Apache::Session>. It
is the generator of every Web::Session backend.

generate() sets C<$session-E<gt>{data}-E<gt>{_session_id}> to an
hexadecimal string read from the system random source by
L<Crypt::URandom>: 64 characters (256 bits), or C<IDLength> characters if
this argument is set.

If the random source can't be read, generate() dies: creating the session
fails instead of using a predictable ID. The name is kept for
compatibility with Apache::Session::Generate::SHA256; the ID is not a
SHA-256 digest.

validate() dies if the session ID given to C<tie> is not an hexadecimal
string, before the backend is queried.

=head1 SEE ALSO

L<Crypt::URandom>, L<Apache::Session>

=head1 BUG REPORT

Use OW2 system to report bug or ask for features:
L<http://jira.ow2.org>

=head1 COPYRIGHT AND LICENSE

=over

=item 2009-2026 by Xavier Guimard

=item 2013-2025 by Clément Oudot

=item 2019-2025 by Maxime Besson

=item 2013-2025 by Worteks

=item 2023-2026 by Linagora

=back

This library is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2, or (at your option)
any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see L<http://www.gnu.org/licenses/>.

=cut
