package Mail::Mbox::MessageParser;

use 5.008001;
use strict;
use warnings;

use File::Spec;
use FileHandle;
use Scalar::Util qw(blessed);

use Mail::Mbox::MessageParser::Config;
use Mail::Mbox::MessageParser::MetaInfo;

use Mail::Mbox::MessageParser::Cache;
use Mail::Mbox::MessageParser::Grep;
use Mail::Mbox::MessageParser::Perl;

our $VERSION = '1.5302';

# Whether to push characters back with perl's own ungetc. Since perl 5.8.9 it takes back any number of characters, also
# on pipes, and reading a plain file handle is much faster than reading a tied one: about 20% of the time it takes to
# search a mailbox of small emails went to FileHandle::Unget's tied methods. Older perls use FileHandle::Unget. (5.8.9
# could use ungetc too, but leaving all of 5.8 on FileHandle::Unget means CI's 5.8 tests that path.)
my $CORE_UNGETC = $] >= 5.010;

require FileHandle::Unget unless $CORE_UNGETC;

# Set by the debug option of new(). Debug messages are printed to STDERR while it's true.
our $_DEBUG = 0;

# The class-wide cache. See Mail::Mbox::MessageParser::MetaInfo.
our $_CACHE;
*_CACHE = \$Mail::Mbox::MessageParser::MetaInfo::_CACHE;

*SETUP_CACHE = \&Mail::Mbox::MessageParser::MetaInfo::SETUP_CACHE;

sub SETUP_CACHE;
sub _dprint;

#-----------------------------------------------------------------------------------------------------------------------

# Prints debug messages to STDERR if $_DEBUG is true. Always returns 1, so that code like '_dprint "blah\n" and exit'
# works.
sub _dprint
{
  return 1 unless $_DEBUG;

  my $message = join '', @_;

  foreach my $line (split /\n/, $message)
  {
    warn 'DEBUG (' . __PACKAGE__ . "): $line\n";
  }

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub new
{
  my ($proto, $options, $cache_options) = @_;

  # The options become the parser object, so copy them rather than change the caller's hash
  $options = { %$options };

  return 'You must provide either a file name or a file handle'
    unless defined $options->{'file_name'} || defined $options->{'file_handle'};

  # The cache and grep implementations need a file name
  unless (defined $options->{'file_name'})
  {
    $options->{'enable_cache'} = 0;
    $options->{'enable_grep'} = 0;
  }

  $_DEBUG = $options->{'debug'} if defined $options->{'debug'};

  my ($file_type, $need_to_close_filehandle, $error, $endline);

  ($options->{'file_handle'}, $file_type, $need_to_close_filehandle, $error, $endline) =
    _PREPARE_FILE_HANDLE($options->{'file_name'}, $options->{'file_handle'});

  if (defined $error)
  {
    # These are the only errors for which the file handle is open, and the only ones that force_processing overrides
    my $is_forcible = $error eq 'Not a mailbox' || $error =~ /Found a mix of unix and Windows line endings/;

    unless ($is_forcible && $options->{'force_processing'})
    {
      close $options->{'file_handle'} if $is_forcible;
      return $error;
    }
  }

  # The grep implementation doesn't support compression
  $options->{'enable_grep'} = 0 if _IS_COMPRESSED_TYPE($file_type);

  $options->{'enable_cache'} = 1 unless defined $options->{'enable_cache'};
  $options->{'enable_grep'} = 1 unless defined $options->{'enable_grep'};

  my $self = _NEW_IMPLEMENTATION($options, $cache_options);

  $self->{'need_to_close_filehandle'} = $need_to_close_filehandle;
  $self->{'endline'} = $endline;

  _dprint 'Instantiate mailbox parser implementation: ' . ref $self;

  $self->_print_debug_information();

  $self->_read_prologue();

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

# Creates the first of the cache, grep and Perl implementations that is enabled and works
sub _NEW_IMPLEMENTATION
{
  my $options = shift;
  my $cache_options = shift;

  my $self = undef;

  if ($options->{'enable_cache'})
  {
    $self = Mail::Mbox::MessageParser::Cache->new($options, $cache_options);

    unless (ref $self)
    {
      warn "Couldn't instantiate Mail::Mbox::MessageParser::Cache: $self";
      $self = undef;
    }

    if (ref $self && Mail::Mbox::MessageParser::MetaInfo::_UPDATING_ENTRY($options->{'file_name'}))
    {
      _dprint "Couldn't instantiate Mail::Mbox::MessageParser::Cache: Updating cache";
      $self = undef;
    }
  }

  if (!defined $self && $options->{'enable_grep'})
  {
    $self = Mail::Mbox::MessageParser::Grep->new($options);

    unless (ref $self)
    {
      if ($self =~ /not installed/)
      {
        _dprint "Couldn't instantiate Mail::Mbox::MessageParser::Grep: $self";
      }
      else
      {
        warn "Couldn't instantiate Mail::Mbox::MessageParser::Grep: $self";
      }

      $self = undef;
    }
  }

  if (!defined $self)
  {
    $self = Mail::Mbox::MessageParser::Perl->new($options);

    warn "Couldn't instantiate Mail::Mbox::MessageParser::Perl: $self" unless ref $self;
  }

  die "Couldn't instantiate any mailbox parser implementation" unless defined $self;

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _init
{
  my $self = shift;

  $self->{'prologue'} = '';

  $self->{'email_line_number'} = 0;
  $self->{'email_offset'} = 0;
  $self->{'email_length'} = 0;
  $self->{'email_number'} = 0;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub DESTROY
{
  my $self = shift;

  $self->{'file_handle'}->close() if $self->{'need_to_close_filehandle'};

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns:
# - a file handle to the decompressed mailbox
# - the file type (see _GET_FILE_TYPE)
# - a boolean indicating whether the caller needs to close the file handle
# - an error message (or undef)
# - the endline: "\n", "\r\n", or undef
sub _PREPARE_FILE_HANDLE
{
  my $file_name = shift;
  my $file_handle = shift;

  _dprint 'Preparing file handle';

  unless (defined $file_handle)
  {
    my $file_type = _GET_FILE_TYPE(\$file_name);
    _dprint "Filename \"$file_name\" file type: $file_type";

    my ($opened_file_handle, $error) = _OPEN_FILE_HANDLE($file_name, $file_type);

    return ($file_handle, $file_type, 0, $error, undef) unless defined $opened_file_handle;

    my $endline;
    ($endline, $error) = _GET_ENDLINE(\$opened_file_handle);

    if (_IS_COMPRESSED_TYPE($file_type))
    {
      return ($opened_file_handle, $file_type, 1, 'Not a mailbox', $endline)
        if _GET_FILE_TYPE(\$opened_file_handle) ne 'mailbox';
    }
    elsif ($file_type ne 'mailbox')
    {
      return ($opened_file_handle, $file_type, 1, 'Not a mailbox', $endline);
    }

    return ($opened_file_handle, $file_type, 1, $error, $endline);
  }

  # Older perls need a FileHandle::Unget to push characters back
  $file_handle = FileHandle::Unget->new($file_handle)
    unless $CORE_UNGETC || blessed($file_handle) && $file_handle->isa('FileHandle::Unget');

  binmode $file_handle;

  my $file_type = _GET_FILE_TYPE(\$file_handle);
  _dprint "Filehandle file type: $file_type";

  unless (_IS_COMPRESSED_TYPE($file_type))
  {
    _dprint 'Filehandle is not compressed';

    my ($endline, $error) = _GET_ENDLINE(\$file_handle);

    return ($file_handle, $file_type, 0, 'Not a mailbox', $endline) if !eof($file_handle) && $file_type ne 'mailbox';

    return ($file_handle, $file_type, 0, $error, $endline);
  }

  my ($decompressed_file_handle, $error) = _DO_DECOMPRESSION($file_handle, $file_type);

  return ($file_handle, $file_type, 0, $error, undef) unless defined $decompressed_file_handle;

  return ($decompressed_file_handle, $file_type, 0, 'Not a mailbox', undef)
    if _GET_FILE_TYPE(\$decompressed_file_handle) ne 'mailbox';

  my $endline;
  ($endline, $error) = _GET_ENDLINE(\$decompressed_file_handle);

  return ($decompressed_file_handle, $file_type, 0, $error, $endline);
}

#-----------------------------------------------------------------------------------------------------------------------

# Opens the file, through a decompressor if it's compressed. Doesn't check whether it's a mailbox.
sub _OPEN_FILE_HANDLE
{
  my $file_name = shift;
  my $file_type = shift;

  _dprint "Opening file \"$file_name\"";

  unless (_IS_COMPRESSED_TYPE($file_type))
  {
    my $file_handle = _NEW_FILE_HANDLE($file_name);
    return (undef, "Can't open $file_name: $!") unless defined $file_handle;

    binmode $file_handle;

    _dprint "File \"$file_name\" is not compressed";

    return ($file_handle, undef);
  }

  my $program = $Mail::Mbox::MessageParser::Config{'programs'}{$file_type};

  return (undef, "Can't decompress $file_name--no decompressor available") unless defined $program;

  my $filter_command = qq{"$program" -cd "$file_name" |};

  _dprint "Calling \"$filter_command\" to decompress file \"$file_name\".";

  open my $oldstderr, '>&', \*STDERR or die "Can't save STDERR: $!\n";
  open STDERR, '>', File::Spec->devnull() or die "Can't redirect STDERR to " . File::Spec->devnull() . ": $!\n";

  my $file_handle = _NEW_FILE_HANDLE($filter_command);

  return (undef, "Can't execute \"$filter_command\" for file \"$file_name\": $!") unless defined $file_handle;

  binmode $file_handle;

  open STDERR, '>&', $oldstderr or die "Can't restore STDERR: $!\n";

  if (eof($file_handle))
  {
    $file_handle->close();
    return (undef, "Can't execute \"$filter_command\" for file \"$file_name\"");
  }

  return ($file_handle, undef);
}

#-----------------------------------------------------------------------------------------------------------------------

# Opens a file or command, as FileHandle->new does. Returns a FileHandle::Unget on perls whose ungetc can't push back
# more than one character.
sub _NEW_FILE_HANDLE
{
  return $CORE_UNGETC ? FileHandle->new(@_) : FileHandle::Unget->new(@_);
}

#-----------------------------------------------------------------------------------------------------------------------

# Pushes text back onto a file handle, so that it is read again next. FileHandle::Unget's ungets is used if the handle
# is one; otherwise perl's ungetc, one character at a time from the last.
sub _UNGETS
{
  my $file_handle = shift;
  my $text = shift;

  if (blessed($file_handle) && $file_handle->isa('FileHandle::Unget'))
  {
    $file_handle->ungets($text);
    return;
  }

  IO::Handle::ungetc($file_handle, $_) foreach reverse unpack('C*', $text);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Reads the start of a file, until it holds one of the given strings, looks binary, or is longer than
# max_testchar_buffer_size. Then ungets it, so that the file handle is left where it was. Returns what was read, or
# undef if the file is empty or can't be read.
sub _READ_TEST_CHARS
{
  my $file_handle = shift;
  my @terminators = @_;

  my $test_chars = '';
  my $read_result;

  until (grep { index($test_chars, $_) != -1 } @terminators)
  {
    $read_result = read($file_handle, $test_chars, 4000, CORE::length($test_chars));

    last unless $read_result;

    last if _IS_BINARY_MAILBOX(\$test_chars);

    if (CORE::length($test_chars) > $Mail::Mbox::MessageParser::Config{'max_testchar_buffer_size'})
    {
      _dprint "Couldn't find the end of the first line or paragraph after " .
        "$Mail::Mbox::MessageParser::Config{'max_testchar_buffer_size'} bytes.";

      last;
    }
  }

  _UNGETS($file_handle, $test_chars);

  return $read_result ? $test_chars : undef;
}

#-----------------------------------------------------------------------------------------------------------------------

# Takes a reference to a file name or a file handle. A file handle is left where it was. Returns one of: unknown,
# unknown binary, mailbox, non-mailbox ascii, bzip, bzip2, gzip, compress, xz, lzip
sub _GET_FILE_TYPE
{
  my $file_name_or_handle_ref = shift;

  my $is_file_name = ref $file_name_or_handle_ref eq 'SCALAR';
  my $file_handle = $is_file_name ? _NEW_FILE_HANDLE($$file_name_or_handle_ref) : $$file_name_or_handle_ref;

  return 'unknown' unless defined $file_handle;

  # Read up to the end of the first paragraph
  my $test_chars = _READ_TEST_CHARS($file_handle, "\n\n", "\r\n\r\n");

  $file_handle->close() if $is_file_name;

  return 'unknown' unless defined $test_chars;

  unless (_IS_BINARY_MAILBOX(\$test_chars))
  {
    return 'mailbox' if _IS_MAILBOX(\$test_chars);
    return 'non-mailbox ascii';
  }

  # See "magic" on unix systems for details on how to identify file types
  return 'bzip2' if substr($test_chars, 0, 3) eq 'BZh';
  return 'bzip' if substr($test_chars, 0, 2) eq 'BZ';
  return 'xz' if substr($test_chars, 1, 4) eq '7zXZ';
  return 'lzip' if substr($test_chars, 0, 4) eq 'LZIP';
  return 'gzip' if substr($test_chars, 0, 2) eq "\x1f\x8b";
  return 'compress' if substr($test_chars, 0, 2) eq "\x1f\x9d";

  return 'unknown binary';
}

#-----------------------------------------------------------------------------------------------------------------------

# Takes a reference to a file handle, and leaves the file handle where it was. Returns the endline (undef, "\r\n" or
# "\n") and an error message (or undef).
sub _GET_ENDLINE
{
  my $file_handle_ref = shift;

  # Read up to the end of the first line
  my $test_chars = _READ_TEST_CHARS($$file_handle_ref, "\n");

  return undef unless defined $test_chars; ## no critic (ProhibitExplicitReturnUndef)

  return undef if _IS_BINARY_MAILBOX(\$test_chars); ## no critic (ProhibitExplicitReturnUndef)

  my $windows_count = () = $test_chars =~ /\r\n/g;
  my $unix_count = () = $test_chars =~ /(?<!\r)\n/g;

  _dprint "Found $unix_count UNIX line endings and $windows_count Windows line endings in a sample of length " .
    CORE::length($test_chars);

  return ("\r\n", undef) if $windows_count > 0 && $unix_count == 0;
  return ("\n", undef) if $windows_count == 0 && $unix_count > 0;

  my $guess = $windows_count > $unix_count ? 'Windows' : 'Unix';

  return ($windows_count > $unix_count ? "\r\n" : "\n",
          'Found a mix of unix and Windows line endings. Please normalize the line endings using a tool like ' .
          "\"dos2unix\". Use the force option to ignore this error and process using $guess line endings (best " .
          'guess).');
}

#-----------------------------------------------------------------------------------------------------------------------

sub _IS_COMPRESSED_TYPE
{
  my $file_type = shift;

  return $file_type =~ /^(gzip|bzip|bzip2|xz|lzip|compress)$/;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _DO_WINDOWS_DECOMPRESSION
{
  my $file_handle = shift;
  my $file_type = shift;

  my $program = $Mail::Mbox::MessageParser::Config{'programs'}{$file_type};

  return (undef, "Can't decompress file handle--no decompressor available") unless defined $program;

  my $filter_command = qq{"$program" -cd};

  require File::Temp;

  my ($temp_file_handle, $temp_file_name) =
    File::Temp::tempfile('mail-mbox-messageparser-XXXXXX', SUFFIX => '.tmp', TMPDIR => 1, UNLINK => 1);

  while (my $line = <$file_handle>)
  {
    print $temp_file_handle $line;
  }

  # The temporary file is left open so that it isn't deleted until the program exits
  close $file_handle;

  _dprint "Calling \"$filter_command\" to decompress filehandle";

  my $decompressed_file_handle = _NEW_FILE_HANDLE("$filter_command $temp_file_name |");

  binmode $decompressed_file_handle;

  return ($decompressed_file_handle, undef);
}

#-----------------------------------------------------------------------------------------------------------------------

sub _DO_NONWINDOWS_DECOMPRESSION
{
  my $file_handle = shift;
  my $file_type = shift;

  my $program = $Mail::Mbox::MessageParser::Config{'programs'}{$file_type};

  return (undef, "Can't decompress file handle--no decompressor available") unless defined $program;

  my $filter_command = qq{"$program" -cd};

  _dprint "Calling \"$filter_command\" to decompress filehandle";

  # Fork a child process whose standard output is read through $decompressed_output
  my $pid = open(my $decompressed_output, '-|');

  unless (defined($pid))
  {
    $file_handle->close();
    die "Can't fork to decompress file handle: $!";
  }

  # The child feeds all of the data to the decompressor, which writes to the parent. Other methods such as open2 would
  # require us to feed the decompressor as we use its output. This way the rest of the code is the same for compressed
  # and uncompressed input.
  #
  # The child ends with POSIX::_exit(), so that it doesn't return into the caller's code or run its END blocks. If the
  # decompressor can't be run, the parent reads nothing, and reports that it isn't a mailbox.
  unless ($pid)
  {
    my $opened = open(my $front_of_pipe, '|-', "$filter_command 2>" . File::Spec->devnull());

    if ($opened)
    {
      binmode $front_of_pipe;

      print $front_of_pipe (<$file_handle>);

      # Errors aren't checked, because the parent may have stopped reading, in which case it reports the error. (e.g.
      # Non-mailbox standard input.)
      close $front_of_pipe;
    }

    require POSIX;
    POSIX::_exit($opened ? 0 : 1);
  }

  my $decompressed_file_handle = $CORE_UNGETC ? $decompressed_output : FileHandle::Unget->new($decompressed_output);

  binmode $decompressed_file_handle;

  return ($decompressed_file_handle, undef);
}

#-----------------------------------------------------------------------------------------------------------------------

sub _DO_DECOMPRESSION
{
  my $file_handle = shift;
  my $file_type = shift;

  return _DO_WINDOWS_DECOMPRESSION($file_handle, $file_type) if $^O eq 'MSWin32';

  return _DO_NONWINDOWS_DECOMPRESSION($file_handle, $file_type);
}

#-----------------------------------------------------------------------------------------------------------------------

# Simulates -B, which consumes data on a stream. Only the first paragraph is checked, because the body may have
# binary-like characters.
sub _IS_BINARY_MAILBOX
{
  my $data_ref = shift;

  my ($start, $end) = _FIRST_PARAGRAPH($data_ref, "\n\n");
  ($start, $end) = _FIRST_PARAGRAPH($data_ref, "\r\n\r\n") if $end == -1;

  # Didn't find any kind of empty line. Use the whole buffer.
  $end = CORE::length($$data_ref) if $end == -1;

  my $data_length = $end - $start;

  return 0 if $data_length == 0;

  my $bin_length = substr($$data_ref, $start, $data_length) =~ tr/[\t\n\x20-\x7e]//c;

  my $non_bin_length = $data_length - $bin_length;

  return (($non_bin_length / $data_length) <= .70);
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns the start and end of the first paragraph, skipping empty lines at the start. The end is -1 if there's no
# empty line after the paragraph.
sub _FIRST_PARAGRAPH
{
  my $data_ref = shift;
  my $empty_line = shift;

  my $start = 0;
  $start += CORE::length($empty_line) while index($$data_ref, $empty_line, $start) == $start;

  return ($start, index($$data_ref, $empty_line, $start));
}

#-----------------------------------------------------------------------------------------------------------------------

# Detects whether ASCII data is a mailbox, based on whether it has a "From " line, and another line that starts with
# 'Received ', 'Date:', 'Subject:', 'X-Status:', 'Status:', or 'To:'.
sub _IS_MAILBOX
{
  my $test_characters = shift;

  return 0 unless $$test_characters =~ /$Mail::Mbox::MessageParser::Config{'from_pattern'}/im;

  return 0 unless $$test_characters =~ /^(Received[ :]|Date:|Subject:|X-Status:|Status:|To:)/sm;

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub reset
{
  my $self = shift;

  if (_IS_A_PIPE($self->{'file_handle'}))
  {
    _dprint 'Avoiding seek() on a pipe';
  }
  else
  {
    seek $self->{'file_handle'}, CORE::length($self->{'prologue'}), 0;
  }

  $self->{'email_line_number'} = 0;
  $self->{'email_offset'} = 0;
  $self->{'email_length'} = 0;
  $self->{'email_number'} = 0;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Ceci n'est pas une pipe
sub _IS_A_PIPE
{
  my $file_handle = shift;

  return (-t $file_handle || -S $file_handle || -p $file_handle || ## no critic (ProhibitInteractiveTest)
          !-f $file_handle || !(seek $file_handle, 0, 1));
}

#-----------------------------------------------------------------------------------------------------------------------

sub endline
{
  my $self = shift;

  return $self->{'endline'};
}

#-----------------------------------------------------------------------------------------------------------------------

sub prologue
{
  my $self = shift;

  return $self->{'prologue'};
}

#-----------------------------------------------------------------------------------------------------------------------

sub _print_debug_information
{
  return unless $_DEBUG;

  my $self = shift;

  _dprint "Version: $VERSION";

  foreach my $key (keys %$self)
  {
    my $value = $self->{$key};

    if (!defined $value)
    {
      $value = '<undef>';
    }
    elsif (ref \$value ne 'SCALAR')
    {
      $value = '<non-scalar>';
    }

    _dprint "$key: $value";
  }

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns true if the file handle has been fully read
sub end_of_file
{
  my $self = shift;

  # Reset eof in case the file was appended to. See perldoc -f seek for details.
  seek($self->{'file_handle'}, 0, 1) if eof $self->{'file_handle'};

  return eof $self->{'file_handle'};
}

#-----------------------------------------------------------------------------------------------------------------------

# The line number of the last email read
sub line_number
{
  my $self = shift;

  return $self->{'email_line_number'};
}

#-----------------------------------------------------------------------------------------------------------------------

sub number
{
  my $self = shift;

  return $self->{'email_number'};
}

#-----------------------------------------------------------------------------------------------------------------------

# The length of the last email read
sub length
{
  my $self = shift;

  return $self->{'email_length'};
}

#-----------------------------------------------------------------------------------------------------------------------

# The offset of the last email read
sub offset
{
  my $self = shift;

  return $self->{'email_offset'};
}

#-----------------------------------------------------------------------------------------------------------------------

sub _read_prologue
{
  die "Derived class must provide an implementation";
}

#-----------------------------------------------------------------------------------------------------------------------

# Called by the implementations after each email is read. Adds the email to the cache entry if the mailbox is being
# cached.
sub read_next_email
{
  my $self = shift;

  return unless $self->{'enable_cache'} &&
                Mail::Mbox::MessageParser::MetaInfo::_UPDATING_ENTRY($self->{'file_name'});

  _dprint 'Storing data into cache, length ' . $self->{'email_length'};

  my $entry = $Mail::Mbox::MessageParser::Cache::_CACHE->{$self->{'file_name'}};

  $entry->{'emails'}[$self->{'email_number'} - 1] = {
    'length' => $self->{'email_length'},
    'line_number' => $self->{'email_line_number'},
    'offset' => $self->{'email_offset'},
    'validated' => 1,
  };

  $entry->{'modified'} = 1;

  Mail::Mbox::MessageParser::MetaInfo::_FINISH_ENTRY($self->{'file_name'}) if $self->end_of_file();

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

1;
__END__

# --------------------------------------------------------------------------

=head1 NAME

Mail::Mbox::MessageParser - A fast and simple mbox folder reader

=head1 SYNOPSIS

  #!/usr/bin/perl

  use Mail::Mbox::MessageParser;

  # Compression support
  my $file_name = 'mail/saved-mail.xz';
  my $file_handle = FileHandle->new($file_name);

  # Set up cache. (Not necessary if enable_cache is false.)
  Mail::Mbox::MessageParser::SETUP_CACHE(
    { 'directory' => "$ENV{HOME}/.cache/myprogram" } );

  my $folder_reader =
    Mail::Mbox::MessageParser->new( {
      'file_name' => $file_name,
      'file_handle' => $file_handle,
      'enable_cache' => 1,
      'enable_grep' => 1,
    } );

  die $folder_reader unless ref $folder_reader;

  # Any newlines or such before the start of the first email
  my $prologue = $folder_reader->prologue;
  print $prologue;

  # This is the main loop. It's executed once for each email
  while (!$folder_reader->end_of_file())
  {
    my $email = $folder_reader->read_next_email();
    print $$email;
  }

=head1 DESCRIPTION

This module reads the emails in an mbox mailbox one at a time, as fast as it
can. It splits the mailbox into emails, but doesn't parse the emails. It reads
mailboxes compressed with bzip2, gzip, lzip or xz, and mailboxes with DOS line
endings, and it keeps a multipart email whole when one of its parts has a
"From " line, such as a forwarded email.

There are two implementations, and I<new()> picks one. The Perl
implementation parses the mailbox. The cache implementation uses the offset
and length of each email that the Perl implementation found the last time it
read the mailbox, and is about two and a half times as fast. See
I<SETUP_CACHE()>. A third implementation, which used GNU grep to find the
emails, is disabled.


=head2 METHODS AND FUNCTIONS

=over 4

=item SETUP_CACHE(...)

  SETUP_CACHE( { 'directory' => <cache directory> } );

  <cache directory> - the directory that holds the cache

Call this function once to set up the cache before creating any parsers. You
must provide the cache directory. There is no default value. The directory is
created if it doesn't exist. Each mailbox's cache is kept in its own file in
the directory, named by the MD5 of the mailbox's absolute file name, and
readable only by its owner. Returns 'ok', or a string describing the error.

Versions before 1.5300 kept the cache in one file, given as I<file_name>. If
I<file_name> is given instead of I<directory>, a warning is printed once,
caching is disabled, and an error string is returned.

A cache made by a different version of this module is ignored, and replaced
when the program exits. The cache for a mailbox is used while the mailbox's
size and modification time are unchanged. If the mailbox grew, the cached
emails are still used, except the last one, which is parsed again along with
the new data. To detect other changes to the mailbox, the cache implementation
checks that each cached email ends where the next one starts. If one doesn't,
the Perl implementation takes over from that email, and caches it and the
emails after it.

=item new(...)

  new( { 'file_name' => <mailbox file name>,
    'file_handle' => <mailbox file handle>,
    'enable_cache' => <1 or 0>,
    'enable_grep' => <1 or 0>,
    'force_processing' => <1 or 0>,
    'debug' => <1 or 0>,
  } );

  <mailbox file name> - the file name of the mailbox
  <mailbox file handle> - the already opened file handle for the mailbox
  <enable_cache> - true to attempt to use the cache implementation
  <enable_grep> - true to attempt to use the grep implementation
  <force_processing> - true to force processing of files that look invalid
  <debug> - true to print some debugging information to STDERR

The constructor takes either a file name or a file handle, or both. If the
file handle is not defined, Mail::Mbox::MessageParser will attempt to open the
file using the file name. You should always pass the file name if you have it,
so that the parser can cache the mailbox information.

This module will automatically decompress the mailbox as necessary. If a
filename is available but the file handle is undef, the module will call bzip,
bzip2, gzip, lzip, xz to decompress the file in memory if the filename ends
with the appropriate suffix. If the file handle is defined, it will detect the
type of compression and apply the correct decompression program.

The Cache, Grep, or Perl implementation of the parser will be loaded,
whichever is most appropriate. For example, the first time you use caching,
there will be no cache. In this case, the grep implementation can be used
instead. The cache will be updated in memory as the grep implementation parses
the mailbox, and the cache will be written after the program exits. The file
name is optional, in which case I<enable_cache> and I<enable_grep> must both
be false.

I<force_processing> will cause the module to process folders that look to be
binary, or whose text data doesn't look like a mailbox.

Returns a reference to a Mail::Mbox::MessageParser object on success, and a
scalar describing an error on failure, such as "Not a mailbox", "Can't open
<filename>: <system error>", or "Can't execute <uncompress command> for file
<filename>".


=item reset()

Reset the filehandle and all internal state. Note that this will not work with
filehandles which are streams. If there is enough demand, I may add the
ability to store the previously read stream data internally so that I<reset()>
will work correctly.


=item endline()

Returns "\n" or "\r\n", depending on the file format.


=item prologue()

Returns any newlines or other content at the start of the mailbox prior to the
first email.


=item end_of_file()

Returns true if the end of the file has been encountered.


=item line_number()

Returns the line number for the start of the last email read.


=item number()

Returns the number of the last email read. (i.e. The first email will have a
number of 1.)


=item length()

Returns the length of the last email read.


=item offset()

Returns the byte offset of the last email read.


=item read_next_email()

Returns a reference to a scalar holding the text of the next email in the
mailbox, or undef at the end of the file.

=back


=head1 EXTERNAL PROGRAMS

To read compressed mailboxes, the module runs bzip2, gzip, lzip or xz. The
first time it needs one, it looks for it in the PATH as it was when the module
was loaded.

To use a specific program instead, or to protect a privileged script from
whatever else is in its PATH, set the matching environment variable to the
program's path before the module is loaded: C<MMMP_BZIP2>, C<MMMP_GZIP>,
C<MMMP_LZIP> or C<MMMP_XZ>. Set a variable to an empty string to disable that
program. For example:

  BEGIN { $ENV{'MMMP_GZIP'} = '/usr/bin/gzip' }
  use Mail::Mbox::MessageParser;

The locations in use are in
C<$Mail::Mbox::MessageParser::Config{'programs'}>. Reading an entry looks for
that program if it hasn't been looked for yet.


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


=head1 ALTERNATIVES

Other modules that read mbox mailboxes do more with them, but are slower, and
don't read compressed mailboxes or give each email's line number:

=over 4

=item L<Email::Folder::Mbox>

Returns the text of each email. It also reads mailboxes whose emails are
delimited by their Content-Length headers (mboxcl2), and can remove the ">"
from ">From " lines (mboxrd). It takes about twice as long as this module.

=item L<Mail::Box>

A library for mail folders of many kinds (mbox, Maildir, MH, IMAP and more),
which parses each email into its header and body, and can change and write
folders. It takes about eight times as long as this module.

=item L<Mail::MboxParser>

Parses each email into header fields, body and attachments, and uses this
module to split the mailbox if it is installed. It hasn't been released since
2005.

=back

Email::Folder::Mbox and Mail::Box also take a "From " line after a blank line
inside an email, such as one in a forwarded email, as the start of a new email
more often than this module does.


=head1 SEE ALSO

L<Email::Folder::Mbox>, L<Mail::Box>, L<Mail::MboxParser>

=cut
