package SimpleDNSPlus::Error::Parse;

use 5.014;
use strict;
use warnings;

use parent 'SimpleDNSPlus::Error';

our $VERSION = '4.00';

sub line_number { return $_[0]{line_number} }

sub _default_message {
  my ($self) = @_;
  return defined $self->{line_number}
    ? "Unreadable text at line $self->{line_number}"
    : 'Unreadable text';
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Error::Parse - An answer or a zone file could not be read

=head1 SYNOPSIS

  if ($error->isa('SimpleDNSPlus::Error::Parse') && defined $error->line_number) {
    warn 'The problem is at line ' . $error->line_number . " of the zone file\n";
  }

=head1 DESCRIPTION

Thrown when text that should follow a format does not: an answer from the server that is
not the XML or JSON it should be, or a zone file with a mistake in it.

It is a L<SimpleDNSPlus::Error> and has its methods too.

=head1 METHODS

=head2 line_number

The line of the text where the problem was found, counted from 1, when it is known. This is
a line of the text that was being read; C<line> is the line of the Perl code that asked for
it.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
