package SimpleDNSPlus::Error::Unsupported;

use 5.014;
use strict;
use warnings;

use parent 'SimpleDNSPlus::Error';

our $VERSION = '4.00';

sub operation      { return $_[0]{operation} }
sub server_version { return $_[0]{server_version} }

sub _default_message {
  my ($self) = @_;
  my $what   = defined $self->{operation}      ? "'$self->{operation}'"     : 'This operation';
  my $server = defined $self->{server_version} ? " $self->{server_version}" : q{};
  return "$what is not available on Simple DNS Plus$server";
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Error::Unsupported - The server's version cannot do what was asked

=head1 SYNOPSIS

  if ($error->isa('SimpleDNSPlus::Error::Unsupported')) {
    warn 'Skipping ' . $error->operation . ' on version ' . $error->server_version . "\n";
  }

=head1 DESCRIPTION

Thrown when an operation was asked of a server whose version does not have it and offers
nothing it could be translated into. Nothing was changed on the server.

Asking C<< $dns->supports(...) >> first avoids the error.

It is a L<SimpleDNSPlus::Error> and has its methods too.

=head1 METHODS

=head2 operation

The name of what was asked for.

=head2 server_version

The version of the server, such as C<5.2.129>.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
