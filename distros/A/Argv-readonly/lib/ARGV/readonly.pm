package ARGV::readonly;

use 5.006;
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '1.01';


sub ensure {
    for (@ARGV) {
        # Tom Christiansen in Message-ID: <24692.1217339882@chthon>
        # recommends essentially the following:
        s/^(\s+)/.\/$1/;    # leading whitespace preserved
        s/^/< /;            # force open for input
        $_ .= qq/\0/;       # trailing whitespace preserved & pipes forbidden
    }
}

sub import {
    ensure();
}


1;
__END__

=head1 NAME

ARGV::readonly - make <> open files regardless of leading/trailing whitespace and/or control characters such as |, >, and <.

=head1 SYNOPSIS

To be safer in hostile environments. See rants on P5P from July, 2008.
Modify the elements of C<@ARGV> so that 2-argument open will treat them as input files.

Modify C<@ARGV> immediately upon import:

  use ARGV::readonly;
  while( <> ){
      ...
  }


Or after handling some leading arguments.

  use ARGV::readonly();  # @ARGV unmodified, due to trailing ()

  my $arg1 = shift;

  ARGV::readonly::ensure();  # Modify @ARGV
  while( <> ){
      ...
  }


=head1 DESCRIPTION

Modifies elements of C<@ARGV> to make them safer to use with the 2-argument form of C<open>.

It cleanses C<@ARGV> of many potential surprises, but still allows '-' to be
used as a pseudo-filename indicating STDIN.

The newer builtin double diamond operator C<while(E<lt>E<lt>E<gt>E<gt>)> offers
similar protection, but does not allow using '-' for STDIN.

The code of this module is shorter than the documentation.
Please take a look at it.


=head2 FUNCTIONS

=head3 ensure

Modify @ARGV when called. Convenient to pop a few leading arguments
off of @ARGV in unmodified form, before treating the rest of it as filenames which
should be cleansed. Use with C<use ARGV::readonly()> ending in parentheses.


=head2 EXPORT

None by default.


=head1 HISTORY

=over 8

=item 0.01

modified suggestion made by Tom Christiansen in Message-ID: <24692.1217339882@chthon>

=item 1.01

The C<ensure> function was added by Paul Horton.

=back

=head1 SEE ALSO

The double diamond operator C<while(E<lt>E<lt>E<gt>E<gt>)> described in the L<perlop> documentation.

L<Encode::Argv>

July 2008 perl5 porters archive

=head1 AUTHOR

furtively assembled by
David Nicol <davidnico@cpan.org>

Minor modifications by Paul Horton <paulh@iscb.org>


=head1 COPYRIGHT AND LICENSE

Version 0.01  Was placed in the public domain.

Version 1.01  The Perl Artistic License 2.0

=cut
