package SimpleDNSPlus::Error::Invalid;

use 5.014;
use strict;
use warnings;

use parent 'SimpleDNSPlus::Error';

our $VERSION = '4.00';

sub argument { return $_[0]{argument} }

sub _default_message {
  my ($self) = @_;
  return defined $self->{argument} ? "Invalid value for '$self->{argument}'" : 'Invalid argument';
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Error::Invalid - An argument was refused before anything was sent

=head1 SYNOPSIS

  if ($error->isa('SimpleDNSPlus::Error::Invalid')) {
    warn 'Check the value given for ' . $error->argument . "\n";
  }

=head1 DESCRIPTION

Thrown when the module itself refuses what it was given: an argument is missing, or its
value is one the server would not accept or would handle badly. Nothing was sent to the
server.

Some of these checks are there because the server does not make them. Certain malformed
requests stop the Simple DNS Plus service altogether, and the module refuses to send them.

It is a L<SimpleDNSPlus::Error> and has its methods too.

=head1 METHODS

=head2 argument

The name of the argument that was refused, when the problem is in one argument.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
