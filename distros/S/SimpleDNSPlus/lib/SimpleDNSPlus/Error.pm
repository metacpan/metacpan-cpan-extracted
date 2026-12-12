package SimpleDNSPlus::Error;

use 5.014;
use strict;
use warnings;

# fallback lets an error be compared, matched and concatenated as the string it shows.
use overload
  q{""}    => 'as_string',
  bool     => sub { 1 },
  fallback => 1;

our $VERSION = '4.00';

sub new {
  my ($class, %fields) = @_;
  my $self = bless {%fields}, $class;
  $self->{message} = $self->_default_message if !defined $self->{message};
  @{$self}{qw(file line)} = _calling_code() if !defined $self->{file};
  return $self;
}

sub throw {
  my ($class, %fields) = @_;

  # The object knows where the failed call is, so there is no message for croak to place.
  die $class->new(%fields);    ## no critic (ErrorHandling::RequireCarping)
}

sub message { return $_[0]{message} }
sub file    { return $_[0]{file} }
sub line    { return $_[0]{line} }

sub as_string {
  my ($self) = @_;
  my $message = $self->{message};
  return $message if $message =~ /\n\z/ || !defined $self->{file};
  return "$message at $self->{file} line $self->{line}.\n";
}

sub _default_message { return 'Unknown error' }

# The place to report is the code that called the module, as croak does, and not the line
# inside the module that noticed the problem.
sub _calling_code {
  my $depth = 0;
  while (my ($package, $file, $line) = caller $depth++) {
    return ($file, $line) if $package !~ /\ASimpleDNSPlus(?:::|\z)/;
  }
  return;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Error - What SimpleDNSPlus dies with

=head1 SYNOPSIS

  use Scalar::Util qw(blessed);

  my $zones = eval { $dns->zones };
  if (my $error = $@) {
    die $error if !blessed $error || !$error->isa('SimpleDNSPlus::Error');

    if ($error->isa('SimpleDNSPlus::Error::HTTP') && $error->status == 401) {
      warn "Wrong user name or password\n";
    }
    else {
      warn 'Could not list the zones: ' . $error->message . "\n";
    }
  }

=head1 DESCRIPTION

Every error L<SimpleDNSPlus> reports is an object of this class or of one of its
subclasses, thrown with C<die>. Code that does not catch it sees the usual message with the
file and line of the call that failed, because the object turns into that text when it is
used as a string. Code that catches it can ask what kind of error it is and read its
details.

The subclasses say what went wrong:

=over

=item L<SimpleDNSPlus::Error::Transport>

No answer came from the server: it could not be reached, or it did not answer in time.

=item L<SimpleDNSPlus::Error::HTTP>

The server answered with an error status.

=item L<SimpleDNSPlus::Error::Unsupported>

The server's version cannot do what was asked.

=item L<SimpleDNSPlus::Error::Invalid>

An argument was refused before anything was sent to the server.

=item L<SimpleDNSPlus::Error::Parse>

An answer from the server, or a zone file, could not be read.

=back

=head1 METHODS

=head2 new

  my $error = SimpleDNSPlus::Error->new(message => 'Something failed');

Builds an error without throwing it. C<message> is the text that describes the problem;
each subclass takes its own details as further named arguments. The file and line of the
code that called the module are recorded, unless C<file> and C<line> are given.

=head2 throw

  SimpleDNSPlus::Error->throw(message => 'Something failed');

Builds an error with the same arguments as L</new> and dies with it.

=head2 message

The description of the problem, without the place where it happened.

=head2 file

The file of the code that called the module.

=head2 line

The line of that call.

=head2 as_string

The message followed by the file and line, in the form Perl's own errors have. This is what
the object gives when it is used as a string. A message that ends with a line break is
given as it is, as C<die> does.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
