package Mail::Mbox::MessageParser::MetaInfo;

use 5.008001;
use strict;
use warnings;

use File::Spec;

use Mail::Mbox::MessageParser;

our $VERSION = '0.0204';

our $_DEBUG;
*_DEBUG = \$Mail::Mbox::MessageParser::_DEBUG;

*_dprint = \&Mail::Mbox::MessageParser::_dprint;

sub _dprint;

# The class-wide cache: an entry for each mailbox, keyed by the mailbox's file name. Each mailbox's entry is kept in its
# own file in the cache directory. An entry is read when a folder reader that uses caching is created for the mailbox.
# It is written, and dropped from memory, once the mailbox has been read to the end, so that searching thousands of
# mailboxes doesn't keep all of their entries in memory. Entries left over are written when a different cache
# directory is set up, or when the program exits.
#
# Besides what is written to the file (size, time_stamp and emails), an entry in memory has "modified", set when it
# needs to be written, and "updating", set while the Perl implementation is caching the mailbox's emails.
our $_CACHE = {};

# The options given to SETUP_CACHE()
our %_CACHE_OPTIONS = ();

# The mailboxes whose cache files have been read
my %_ENTRY_READ;

my $_WARNED_ABOUT_FILE_NAME = 0;

#-----------------------------------------------------------------------------------------------------------------------

sub SETUP_CACHE
{
  my $cache_options = shift;

  # Programs written for versions before 1.5300 pass the file that held the whole cache
  if (!defined $cache_options->{'directory'} && defined $cache_options->{'file_name'})
  {
    my $message = 'Mail::Mbox::MessageParser now keeps its cache in a directory, but this program passed a cache ' .
      "file name. Caching is disabled. Upgrading the program (such as grepmail) will fix this.\n";

    warn $message unless $_WARNED_ABOUT_FILE_NAME++;

    return $message;
  }

  return 'Need directory option' unless defined $cache_options->{'directory'};

  # Loaded here, so that programs that don't use the cache don't spend time loading it
  require Storable;

  my $directory = $cache_options->{'directory'};

  unless (-d $directory)
  {
    require File::Path;

    # The cache may hold sensitive information, so protect it from prying eyes.
    local $@;
    eval { File::Path::mkpath($directory, 0, oct(700)) };

    return "Can not create cache directory \"$directory\": $@" unless -d $directory;
  }

  # See if the client is setting up a different cache
  if (exists $_CACHE_OPTIONS{'directory'} && $directory ne $_CACHE_OPTIONS{'directory'})
  {
    _dprint 'New cache directory specified--writing old cache if necessary.';
    WRITE_CACHE();
    $_CACHE = {};
    %_ENTRY_READ = ();
  }

  %_CACHE_OPTIONS = %$cache_options;

  return 'ok';
}

#-----------------------------------------------------------------------------------------------------------------------

sub CLEAR_CACHE
{
  if (defined $_CACHE_OPTIONS{'directory'} && opendir(my $directory_handle, $_CACHE_OPTIONS{'directory'}))
  {
    foreach my $file (grep { /^[0-9a-f]{32}(\.\w+\.tmp)?$/ } readdir $directory_handle)
    {
      unlink File::Spec->catfile($_CACHE_OPTIONS{'directory'}, $file);
    }

    closedir $directory_handle;
  }

  $_CACHE = {};
  %_ENTRY_READ = ();

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# The mailbox's absolute file name, with symbolic links and ".." resolved, so that every name for the mailbox shares a
# cache entry
sub _ABSOLUTE_NAME
{
  my $file_name = shift;

  require Cwd;

  my $absolute_name = Cwd::abs_path($file_name);

  return defined $absolute_name ? $absolute_name : File::Spec->rel2abs($file_name);
}

#-----------------------------------------------------------------------------------------------------------------------

# The file that holds a mailbox's cache entry: the MD5 of the mailbox's absolute file name, in the cache directory.
sub _CACHE_FILE
{
  my $file_name = shift;

  require Digest::MD5;

  return File::Spec->catfile($_CACHE_OPTIONS{'directory'}, Digest::MD5::md5_hex(_ABSOLUTE_NAME($file_name)));
}

#-----------------------------------------------------------------------------------------------------------------------

# Reads a mailbox's cache entry from its file, the first time only
sub _READ_ENTRY
{
  my $file_name = shift;

  return if $_ENTRY_READ{$file_name}++;

  my $cache_file = _CACHE_FILE($file_name);

  return unless -f $cache_file;

  _dprint "Reading cache file \"$cache_file\" for \"$file_name\"";

  local $@;

  my $data;
  eval { $data = Storable::retrieve($cache_file) };

  if ($@)
  {
    _dprint 'Invalid cache file detected, and will be ignored.';
    _dprint "Message from Storable module: \"$@\"";
    return;
  }

  # Each release of the module starts with a new cache, in case it parses some mailboxes differently than the release
  # that made the cache.
  unless (ref $data eq 'HASH' &&
          defined $data->{'module_version'} &&
          !ref $data->{'module_version'} &&
          $data->{'module_version'} eq $Mail::Mbox::MessageParser::VERSION &&
          defined $data->{'file_name'} &&
          $data->{'file_name'} eq _ABSOLUTE_NAME($file_name) &&
          ref $data->{'entry'} eq 'HASH' &&
          ref $data->{'entry'}{'emails'} eq 'ARRAY')
  {
    _dprint 'Cache file was made by a different version of Mail::Mbox::MessageParser, or for another mailbox, and ' .
      'will be ignored.';
    return;
  }

  $_CACHE->{$file_name} = $data->{'entry'};
  $_CACHE->{$file_name}{'modified'} = 0;
  $_CACHE->{$file_name}{'updating'} = 0;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _INITIALIZE_ENTRY
{
  my $file_name = shift;

  my @stat = stat $file_name;

  return 0 unless @stat;

  my $size = $stat[7];
  my $time_stamp = $stat[9];

  _READ_ENTRY($file_name);

  my $entry = $_CACHE->{$file_name};

  if (defined $entry && defined $entry->{'size'} && defined $entry->{'time_stamp'} &&
      $entry->{'size'} == $size && $entry->{'time_stamp'} == $time_stamp)
  {
    _dprint 'Cache is valid';

    # Another folder reader is caching this mailbox. Start over.
    if ($entry->{'updating'})
    {
      _dprint "Resetting cache entry for \"$file_name\"\n";

      _RESET_ENTRY($file_name, $size, $time_stamp);
      $_CACHE->{$file_name}{'updating'} = 1;
    }

    return;
  }

  if (defined $entry && !$entry->{'updating'} && _MAILBOX_GREW($file_name, $size))
  {
    _dprint "Mailbox \"$file_name\" grew. Using the cache for the emails that were already there";

    # The Cache implementation reads the cached emails but the last, then hands off to the Perl implementation to read
    # the last one again, along with the new data, and cache them. The new data may continue the last email (a blank
    # line, or the rest of an email that was being written).
    $entry->{'size'} = $size;
    $entry->{'time_stamp'} = $time_stamp;

    return;
  }

  if (defined $entry)
  {
    _dprint "Size or time stamp has changed for file \"$file_name\". Invalidating cache entry";
  }
  else
  {
    _dprint "Cache is invalid: \"$file_name\" has not yet been parsed";
  }

  _RESET_ENTRY($file_name, $size, $time_stamp);
  $_CACHE->{$file_name}{'updating'} = 1;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _RESET_ENTRY
{
  my $file_name = shift;
  my $size = shift;
  my $time_stamp = shift;

  $_CACHE->{$file_name} = {
    'size' => $size,
    'time_stamp' => $time_stamp,
    'emails' => [],
    'modified' => 0,
    'updating' => 0,
  };

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# True if the Perl implementation should add the emails it reads from the mailbox to the cache
sub _UPDATING_ENTRY
{
  my $file_name = shift;

  return defined $file_name && exists $_CACHE->{$file_name} && $_CACHE->{$file_name}{'updating'};
}

#-----------------------------------------------------------------------------------------------------------------------

# The number of bytes of the mailbox that the cached emails cover, or undef if there are no cached emails.
sub _CACHED_LENGTH
{
  my $file_name = shift;

  my $emails = $_CACHE->{$file_name}{'emails'};

  return undef ## no critic (ProhibitExplicitReturnUndef)
    unless defined $emails && @$emails && defined $emails->[-1]{'offset'} && defined $emails->[-1]{'length'};

  return $emails->[-1]{'offset'} + $emails->[-1]{'length'};
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns true if the mailbox is bigger than the part that the cached emails cover. If the mailbox was changed in some
# other way than by appending to it, the Cache implementation will notice that a cached email no longer ends where the
# next one starts.
sub _MAILBOX_GREW
{
  my $file_name = shift;
  my $size = shift;

  my $cached_length = _CACHED_LENGTH($file_name);

  return defined $cached_length && $size > $cached_length;
}

#-----------------------------------------------------------------------------------------------------------------------

# Called by the Perl implementation when it has read and cached the last email of the mailbox.
sub _FINISH_ENTRY
{
  my $file_name = shift;

  my $entry = $_CACHE->{$file_name};

  my @stat = stat $file_name;
  my $cached_length = _CACHED_LENGTH($file_name);

  # The mailbox could have grown while it was read, so record the part that the cached emails cover. If it's smaller
  # than the mailbox, the next run reads the last cached email again, along with the rest.
  $entry->{'size'} = defined $cached_length ? $cached_length : $stat[7];
  $entry->{'time_stamp'} = $stat[9];

  $entry->{'updating'} = 0;
  $entry->{'modified'} = 1;

  _WRITE_ENTRY($file_name);
  _FORGET_ENTRY($file_name);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Drops a mailbox's cache entry from memory. It is read from its file again if it is needed.
sub _FORGET_ENTRY
{
  my $file_name = shift;

  delete $_CACHE->{$file_name};
  delete $_ENTRY_READ{$file_name};

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Throws away the cache entry for a mailbox, so that the next run parses it again from the start.
sub _INVALIDATE_ENTRY
{
  my $file_name = shift;

  _RESET_ENTRY($file_name, undef, undef);

  unlink _CACHE_FILE($file_name);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _ENTRY_STILL_VALID
{
  my $file_name = shift;

  my $entry = $_CACHE->{$file_name};

  # The first email's offset is checked so that we can at least determine the prologue length
  return 0 unless exists $_CACHE->{$file_name} &&
                  defined $entry->{'size'} &&
                  defined $entry->{'time_stamp'} &&
                  defined $entry->{'emails'}[0]{'offset'};

  my @stat = stat $file_name;

  return 0 unless @stat;

  my $size = $stat[7];
  my $time_stamp = $stat[9];

  return ($entry->{'size'} == $size && $entry->{'time_stamp'} == $time_stamp);
}

#-----------------------------------------------------------------------------------------------------------------------

sub WRITE_CACHE
{
  return unless defined $_CACHE_OPTIONS{'directory'};

  _WRITE_ENTRY($_) foreach keys %$_CACHE;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Writes a mailbox's cache entry to its file, if it was modified and is complete
sub _WRITE_ENTRY
{
  my $file_name = shift;

  my $entry = $_CACHE->{$file_name};

  # An entry that is still being made would be missing emails
  return unless $entry->{'modified'} && !$entry->{'updating'};

  _dprint "Writing cache entry for \"$file_name\"";

  my $cache_file = _CACHE_FILE($file_name);
  my ($temp_handle, $temp_file);

  # The mail box cache may contain sensitive information, so protect it from prying eyes.
  my $oldmask = umask(077);

  # Write a temporary file next to the cache file, then rename it over the cache file. Another process or thread
  # writing the same cache file at the same time can't mix its data with ours, and readers never see a partly written
  # file. The last writer wins.
  local $@;

  eval
  {
    require File::Temp;
    ($temp_handle, $temp_file) = File::Temp::tempfile("$cache_file.XXXXXXXX", SUFFIX => '.tmp', UNLINK => 0);
    binmode $temp_handle;

    my $data = {
      'module_version' => $Mail::Mbox::MessageParser::VERSION,
      'file_name' => _ABSOLUTE_NAME($file_name),
      'entry' => {
        'size' => $entry->{'size'},
        'time_stamp' => $entry->{'time_stamp'},
        'emails' => $entry->{'emails'},
      },
    };

    Storable::store_fd($data, $temp_handle) or die "Storable could not write \"$temp_file\"\n";

    close $temp_handle or die "Could not write \"$temp_file\": $!\n";

    rename $temp_file, $cache_file or die "Could not rename \"$temp_file\" to \"$cache_file\": $!\n";
  };

  umask($oldmask);

  if ($@)
  {
    _dprint "Couldn't write cache entry: $@";

    if (defined $temp_file)
    {
      close $temp_handle;
      unlink $temp_file;
    }
  }

  $entry->{'modified'} = 0;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Write the cache when the program exits
sub END
{
  _dprint 'Exiting and writing cache if necessary' if defined(&_dprint);

  WRITE_CACHE();
}

#-----------------------------------------------------------------------------------------------------------------------

1;
__END__

# --------------------------------------------------------------------------

=head1 NAME

Mail::Mbox::MessageParser::MetaInfo - A cache for folder metadata

=head1 DESCRIPTION

This module implements a cache for meta-information for mbox folders. The
information includes such items such as the file position, the line number,
and the byte offset of the start of each email.

=head2 METHODS AND FUNCTIONS

=over 4

=item SETUP_CACHE(...)

  SETUP_CACHE( { 'directory' => <cache directory> } );

  <cache directory> - the directory that holds the cache

Call this function once to set up the cache before creating any parsers. You
must provide the cache directory. There is no default value. See
L<Mail::Mbox::MessageParser/SETUP_CACHE(...)>.

Returns 'ok', or a string describing the error.

=item CLEAR_CACHE();

Use this function to clear the cache and delete the cache files.  Normally you
should not need to clear the cache--the module will automatically update the
cache when the mailbox changes. Call this function after I<SETUP_CACHE>.


=item WRITE_CACHE();

Use this function to force the module to write the in-memory cache information
to the cache files. Normally you do not need to do this--the module will
automatically write the information when the program exits.


=item $ref = new( { 'file_name' => <mailbox file name>,
                    'file_handle' => <mailbox file handle>, });

    <file_name> - The full filename of the mailbox
    <file_handle> - An opened file handle for the mailbox

The constructor for the class takes two parameters. I<file_name> is the
filename of the mailbox. This will be used as the cache key, so it's important
that it fully defines the path to the mailbox. The I<file_handle> argument is
the opened file handle to the mailbox. Both arguments are required.

Returns a reference to a Mail::Mbox::MessageParser object, or a string
describing the error.

=back


=head1 BUGS

No known bugs.

Please report bugs and suggestions at
L<https://github.com/coppit/mail-mbox-messageparser/issues>.


=head1 AUTHOR

David Coppit <david@coppit.org>.


=head1 LICENSE

This code is distributed under the GNU General Public License (GPL) Version 2.
See the file LICENSE in the distribution for details.


=head1 HISTORY

This code was originally part of the grepmail distribution. See
http://grepmail.sf.net/ for previous versions of grepmail which included early
versions of this code.


=head1 SEE ALSO

Mail::Mbox::MessageParser

=cut
