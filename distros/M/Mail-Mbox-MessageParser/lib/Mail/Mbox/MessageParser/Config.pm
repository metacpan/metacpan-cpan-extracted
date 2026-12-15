package Mail::Mbox::MessageParser::Config;

use 5.008001;
use strict;
use warnings;

our $VERSION = '0.0106';

our %Config;

#-----------------------------------------------------------------------------------------------------------------------

# The environment as it was when the module was loaded. Programs are looked for later, when they are first needed, but
# with these settings.
my %LOAD_ENV = map { $_ => $ENV{$_} } grep { /^MMMP_|^PATH$/ } keys %ENV;

#-----------------------------------------------------------------------------------------------------------------------

# Finds a program. An environment variable such as MMMP_GZIP overrides the search: set it to the program's path to use
# that program, or to an empty string to disable it. Otherwise the program is looked for in the PATH. Returns undef if
# it isn't found.
sub _find_program
{
  my $name = shift;

  my $variable = 'MMMP_' . uc $name;

  if (defined $LOAD_ENV{$variable})
  {
    return $LOAD_ENV{$variable} eq '' ? undef : $LOAD_ENV{$variable};
  }

  local $ENV{'PATH'} = $LOAD_ENV{'PATH'};

  return _search_path($name);
}

#-----------------------------------------------------------------------------------------------------------------------

# Looks for a program in the PATH, the way IPC::Cmd's can_run() does: the first executable file of that name, or on
# Windows the first file with one of the PATHEXT extensions, looking in the current folder last. Returns undef if it
# isn't found.
#
# This doesn't use can_run() because loading IPC::Cmd, which loads ExtUtils::MakeMaker, takes about 25 ms of CPU, more
# than parsing a small mailbox, and every compressed mailbox needs a program. File::Which is fast but isn't a core
# module. The search itself is a few lines.
sub _search_path
{
  my $name = shift;

  require File::Spec;

  my @extensions = ('');
  my @folders = File::Spec->path;

  if ($^O eq 'MSWin32')
  {
    my $pathext = defined $ENV{'PATHEXT'} ? $ENV{'PATHEXT'} : '.com;.exe;.bat;.cmd';
    @extensions = grep { $_ ne '' } split /;/, $pathext;
    unshift @extensions, '' if grep { $name =~ /\Q$_\E$/i } @extensions;
    push @folders, File::Spec->curdir;
  }

  foreach my $folder (@folders)
  {
    next if !defined $folder || $folder eq '' || !-d $folder;

    foreach my $extension (@extensions)
    {
      my $path = File::Spec->catfile($folder, $name . $extension);

      if ($^O eq 'MSWin32')
      {
        return $path if -e $path && !-d _;
      }
      else
      {
        return $path if -x $path && !-d _;
      }
    }
  }

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# The programs, by the file type or job they are used for. Each is looked for the first time it is used, and the result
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
  # The paths of the external programs, or undef for those that aren't available
  'programs' => \%programs,

  # The most bytes to read from the start of a file to decide whether it's a mailbox and which line endings it uses
  'max_testchar_buffer_size' => 1048576,

  # How many bytes the Perl implementation reads at a time. 0 reads the whole mailbox at once.
  'read_chunk_size' => 65536,

  # How far past a "From " line to look for more boundary lines of a multipart message, before deciding that the
  # message has no closing boundary and ends at that "From " line
  'max_multipart_lookahead' => 1048576,

  # The pattern for the "From " line that starts each email. $1 must hold the whole line.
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

#-----------------------------------------------------------------------------------------------------------------------

# A hash of program locations that finds each program on its first lookup. Storing a value replaces the lookup.
package Mail::Mbox::MessageParser::Config::Programs;

sub TIEHASH
{
  my ($class, %names) = @_;

  return bless { 'names' => \%names, 'paths' => {}, 'keys' => [] }, $class;
}

#-----------------------------------------------------------------------------------------------------------------------

sub FETCH
{
  my ($self, $key) = @_;

  if (!exists $self->{'paths'}{$key} && exists $self->{'names'}{$key})
  {
    $self->{'paths'}{$key} = Mail::Mbox::MessageParser::Config::_find_program($self->{'names'}{$key});
  }

  return $self->{'paths'}{$key};
}

#-----------------------------------------------------------------------------------------------------------------------

sub STORE
{
  my ($self, $key, $value) = @_;

  $self->{'paths'}{$key} = $value;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub EXISTS
{
  my ($self, $key) = @_;

  return exists $self->{'paths'}{$key} || exists $self->{'names'}{$key};
}

#-----------------------------------------------------------------------------------------------------------------------

sub DELETE
{
  my ($self, $key) = @_;

  delete $self->{'names'}{$key};

  return delete $self->{'paths'}{$key};
}

#-----------------------------------------------------------------------------------------------------------------------

sub CLEAR
{
  my $self = shift;

  %{$self->{'names'}} = ();
  %{$self->{'paths'}} = ();

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub FIRSTKEY
{
  my $self = shift;

  my %keys = (%{$self->{'names'}}, %{$self->{'paths'}});
  $self->{'keys'} = [sort keys %keys];

  return shift @{$self->{'keys'}};
}

#-----------------------------------------------------------------------------------------------------------------------

sub NEXTKEY
{
  my $self = shift;

  return shift @{$self->{'keys'}};
}

#-----------------------------------------------------------------------------------------------------------------------

1;
__END__

# --------------------------------------------------------------------------

=head1 NAME

Mail::Mbox::MessageParser::Config - An internal configuration class

=cut
