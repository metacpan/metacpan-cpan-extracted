package Mail::Mbox::MessageParser::Config;

use 5.008001;
use strict;
use warnings;

our $VERSION = '0.0104';
our %Config;

# The environment as it was when the module was loaded. Programs are looked
# for later, when they are first needed, but with these settings.
my %LOAD_ENV = map { $_ => $ENV{$_} } grep { /^MMMP_|^PATH$/ } keys %ENV;

# Find a program. An environment variable such as MMMP_GZIP overrides the
# search: set it to the program's path to use that program, or to an empty
# string to disable it. Otherwise the program is looked for in the PATH with
# IPC::Cmd's can_run(). Returns undef if it isn't found.
sub _find_program
{
  my $name = shift;

  my $variable = 'MMMP_' . uc $name;
  if (defined $LOAD_ENV{$variable})
  {
    return $LOAD_ENV{$variable} eq '' ? undef : $LOAD_ENV{$variable};
  }

  local $ENV{'PATH'} = $LOAD_ENV{'PATH'};

  # Loading IPC::Cmd and calling can_run() takes about 0.09s of CPU, more than
  # parsing a small mailbox, so it is only done when a program is needed.
  require IPC::Cmd;

  # Older versions of IPC::Cmd return an empty string, not undef, when the
  # program isn't found
  my $path = IPC::Cmd::can_run($name);
  return defined $path && $path ne '' ? $path : undef;
}

# The programs are looked for the first time each one is used, and the result
# is kept. See Mail::Mbox::MessageParser::Config::Programs below.
tie my %programs, 'Mail::Mbox::MessageParser::Config::Programs', (
  'bzip' => 'bzip2',
  'bzip2' => 'bzip2',
  'cat' => 'cat',
  'diff' => 'diff',
  'gzip' => 'gzip',
  'lzip' => 'lzip',
  'xz' => 'xz',
);

# Grep support is disabled
$programs{'grep'} = undef;

%Mail::Mbox::MessageParser::Config = (
  'programs' => \%programs,

  'max_testchar_buffer_size' => 1048576,

  'read_chunk_size' => 65536,

  # How far past a "From " line to look for more boundary lines of a
  # multipart message, before deciding that the message has no closing
  # boundary and ends at that "From " line
  'max_multipart_lookahead' => 1048576,

  'from_pattern' => q/(?mx)^
    (From\s
      # Skip names, months, days
      (?> [^:\n]+ )
      # Match time
      (?: :\d\d){1,2}
      # Match time zone (EST), hour shift (+0500), and-or year
      (?: \s+ (?: [A-Z]{2,6} | [+-]?\d{4} ) ){1,3}
      # smail compatibility
      (\sremote\sfrom\s.*)?
    )/,

);

# --------------------------------------------------------------------------

# A hash of program locations that finds each program on its first lookup.
# Storing a value replaces the lookup.
package Mail::Mbox::MessageParser::Config::Programs;

sub TIEHASH
{
  my ($class, %names) = @_;

  return bless { 'names' => \%names, 'paths' => {} }, $class;
}

sub FETCH
{
  my ($self, $key) = @_;

  $self->{'paths'}{$key} =
    Mail::Mbox::MessageParser::Config::_find_program($self->{'names'}{$key})
    if !exists $self->{'paths'}{$key} && exists $self->{'names'}{$key};

  return $self->{'paths'}{$key};
}

sub STORE
{
  my ($self, $key, $value) = @_;

  $self->{'paths'}{$key} = $value;
}

sub EXISTS
{
  my ($self, $key) = @_;

  return exists $self->{'paths'}{$key} || exists $self->{'names'}{$key};
}

sub DELETE
{
  my ($self, $key) = @_;

  delete $self->{'names'}{$key};
  return delete $self->{'paths'}{$key};
}

sub CLEAR
{
  my $self = shift;

  %{$self->{'names'}} = ();
  %{$self->{'paths'}} = ();
}

sub FIRSTKEY
{
  my $self = shift;

  my %keys = (%{$self->{'names'}}, %{$self->{'paths'}});
  $self->{'keys'} = [sort keys %keys];

  return shift @{$self->{'keys'}};
}

sub NEXTKEY
{
  my $self = shift;

  return shift @{$self->{'keys'}};
}

1;

__END__

# --------------------------------------------------------------------------

=head1 NAME

Mail::Mbox::MessageParser::Config - An internal configuration class

=cut
