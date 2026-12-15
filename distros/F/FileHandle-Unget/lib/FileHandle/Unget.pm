package FileHandle::Unget;

use 5.008001;
use strict;
use warnings;

use Exporter;
use FileHandle;
use Symbol ();
use Scalar::Util qw( weaken );

our @ISA = qw( Exporter FileHandle );

our $VERSION = '0.1703';

our @EXPORT = @FileHandle::EXPORT;
our @EXPORT_OK = @FileHandle::EXPORT_OK;

#-----------------------------------------------------------------------------------------------------------------------

# Define a wrapper in this package for every method of FileHandle and its parent classes, so that each one is called
# on the untied filehandle. AUTOLOAD can't do this, because it isn't called for inherited methods. Based on
# dump_methods from this post by MJD: http://groups.google.com/groups?selm=20020621182734.15920.qmail%40plover.com
sub wrap_methods
{
  no strict 'refs'; ## no critic (strict)

  my $class = shift or return;
  my $seen = shift || {};

  my $symtab = \%{"$class\::"};

  for my $method (keys %$symtab)
  {
    my $fullname = "$class\::$method";

    next unless defined &$fullname;
    next if defined &{__PACKAGE__ . "::$method"};
    next if $method eq 'import';
    next if $seen->{$method};

    $seen->{$method} = $fullname;

    *{$method} = sub
    {
      my $self = $_[0];

      if (ref $self eq __PACKAGE__)
      {
        shift @_;
        my $super = "SUPER::$method";
        return $self->$super(@_);
      }

      my $function = "FileHandle::$method";
      return &$function(@_);
    };
  }

  wrap_methods($_, $seen) for @{"$class\::ISA"};

  return;
}

wrap_methods('FileHandle');

#-----------------------------------------------------------------------------------------------------------------------

sub DESTROY
{
}

#-----------------------------------------------------------------------------------------------------------------------

sub new
{
  my $class = shift;

  # An existing filehandle gets unget support added to it. A glob such as *FH is replaced by a reference to
  # it.
  if (defined $_[0] && defined fileno $_[0])
  {
    my $fh = shift;
    $fh = Symbol::qualify_to_ref("$fh", scalar caller) unless ref $fh;

    return $class->_tie_unget_buffer($fh);
  }

  my $self = $class->SUPER::new(@_);
  return undef unless defined $self; ## no critic (ProhibitExplicitReturnUndef)

  return $class->_tie_unget_buffer($self);
}

#-----------------------------------------------------------------------------------------------------------------------

sub new_from_fd
{
  my $class = shift;

  my $self = $class->SUPER::new_from_fd(@_);
  return undef unless defined $self; ## no critic (ProhibitExplicitReturnUndef)

  return $class->_tie_unget_buffer($self);
}

#-----------------------------------------------------------------------------------------------------------------------

sub new_tmpfile
{
  my $class = shift;

  my $self = $class->SUPER::new_tmpfile(@_);
  return undef unless defined $self; ## no critic (ProhibitExplicitReturnUndef)

  return $class->_tie_unget_buffer($self);
}

#-----------------------------------------------------------------------------------------------------------------------

# Tie the filehandle to FileHandle::Unget::Tie, which holds the unget buffer and serves reads from it before the
# filehandle, then bless the filehandle into $class.
sub _tie_unget_buffer
{
  my $class = shift;
  my $self = shift;

  my $values = {
    'fh' => $self,
    'eof_called' => 0,
    'filehandle_unget_buffer' => '',
    'has_input_record_separator' => 0,
    'input_record_separator' => undef,
  };

  # The tie object refers back to the filehandle that holds it; weaken that to avoid a reference cycle.
  weaken($values->{'fh'});

  tie *$self, "${class}::Tie", $values;

  bless $self, $class;

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

sub ungetc
{
  my $self = shift;
  my $ord = shift;

  substr(tied(*$self)->{'filehandle_unget_buffer'}, 0, 0) = chr($ord);
}

#-----------------------------------------------------------------------------------------------------------------------

sub ungets
{
  my $self = shift;
  my $string = shift;

  substr(tied(*$self)->{'filehandle_unget_buffer'}, 0, 0) = $string;
}

#-----------------------------------------------------------------------------------------------------------------------

sub buffer
{
  my $self = shift;

  tied(*$self)->{'filehandle_unget_buffer'} = shift if @_;

  return tied(*$self)->{'filehandle_unget_buffer'};
}

#-----------------------------------------------------------------------------------------------------------------------

sub input_record_separator
{
  my $self = shift;

  if (@_)
  {
    tied(*$self)->{'has_input_record_separator'} = 1;
    tied(*$self)->{'input_record_separator'} = shift;
  }

  return tied(*$self)->{'input_record_separator'};
}

#-----------------------------------------------------------------------------------------------------------------------

sub clear_input_record_separator
{
  my $self = shift;

  tied(*$self)->{'has_input_record_separator'} = 0;
  tied(*$self)->{'input_record_separator'} = undef;
}

#-----------------------------------------------------------------------------------------------------------------------

package FileHandle::Unget::Tie;

use strict;
use warnings;

use Carp ();
use bytes ();

our $VERSION = '0.10';

#-----------------------------------------------------------------------------------------------------------------------

sub TIEHANDLE
{
  my $class = shift;
  my $self = shift;

  bless($self, $class);

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

# These tie methods call the real filehandle's method. Closing or reopening the filehandle discards the unget buffer,
# as it does PerlIO's own.
{
  my %methods = (PRINT => 'print', PRINTF => 'printf', WRITE => 'syswrite', CLOSE => 'close', OPEN => 'open');

  for my $tie_method (keys %methods)
  {
    my $method = $methods{$tie_method};

    no strict 'refs'; ## no critic (strict)
    *{$tie_method} = sub
    {
      my $self = shift;

      $self->{'filehandle_unget_buffer'} = '' if $method eq 'close' || $method eq 'open';

      $self->_untie;
      my @result = wantarray ? $self->{'fh'}->$method(@_) : scalar $self->{'fh'}->$method(@_);
      $self->_retie;

      return wantarray ? @result : $result[0];
    };
  }
}


#-----------------------------------------------------------------------------------------------------------------------

# Each tie method untie()s the filehandle before using it, so that the call reaches the real filehandle instead of
# recursing back into this package, and re-tie()s it afterward. untie() warns "untie attempted while N inner references
# still exist" because the FileHandle::Unget object still refers to this one, which is expected here.
sub _untie
{
  my $self = shift;

  no warnings 'untie';
  untie *{$self->{'fh'}};

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _retie
{
  my $self = shift;

  tie *{$self->{'fh'}}, __PACKAGE__, $self;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub BINMODE
{
  my $self = shift;

  warn "Under windows, calling binmode after eof exposes a bug that exists in some versions of Perl.\n"
    if $self->{'eof_called'};

  $self->_untie;

  my $result = @_ ? binmode($self->{'fh'}, $_[0]) : binmode($self->{'fh'});

  $self->_retie;

  return $result;
}

#-----------------------------------------------------------------------------------------------------------------------

sub FILENO
{
  my $self = shift;

  $self->_untie;
  my $fileno = fileno $self->{'fh'};
  $self->_retie;

  return $fileno;
}

#-----------------------------------------------------------------------------------------------------------------------

sub READLINE
{
  goto &getlines if wantarray;
  goto &getline;
}

#-----------------------------------------------------------------------------------------------------------------------

sub getline
{
  my $self = shift;

  $self->_untie;

  local $/ = $self->{'input_record_separator'} if $self->{'has_input_record_separator'};

  my $line = $self->_read_record;

  $self->_retie;

  return $line;
}

#-----------------------------------------------------------------------------------------------------------------------

sub getlines
{
  my $self = shift;

  $self->_untie;

  local $/ = $self->{'input_record_separator'} if $self->{'has_input_record_separator'};

  my @lines;

  push @lines, $self->_read_record while $self->{'filehandle_unget_buffer'} ne '';

  push @lines, $self->{'fh'}->getlines;

  $self->_retie;

  return @lines;
}

#-----------------------------------------------------------------------------------------------------------------------

# Read one record, as readline() does for the current $/: the rest of the file if it's undef, a paragraph if it's '',
# N characters if it's a reference to N, and otherwise up to and including the separator. The handle must be untied.
#
# Records come from the unget buffer first. Once it's empty, the real filehandle does the reading, so that the results
# are exactly those of readline(), including its end-of-file behavior.
sub _read_record
{
  my $self = shift;

  my $buffer = \$self->{'filehandle_unget_buffer'};

  # Paragraph mode skips leading newlines
  $$buffer =~ s/^\n+// if defined $/ && !ref $/ && $/ eq '';

  return $self->{'fh'}->getline if $$buffer eq '';

  if (!defined $/)
  {
    my $rest = $self->{'fh'}->getline;
    my $record = $$buffer . (defined $rest ? $rest : '');
    $$buffer = '';

    return $record;
  }

  if (ref $/)
  {
    my $record = substr($$buffer, 0, ${$/}, '');
    read($self->{'fh'}, $record, ${$/} - length $record, length $record) if length $record < ${$/};

    return $record;
  }

  my $separator = $/ eq '' ? "\n\n" : $/;

  my $record = $$buffer;
  $$buffer = '';

  if (index($record, $separator) == -1)
  {
    local $/ = $separator;
    my $rest = $self->{'fh'}->getline;
    $record .= $rest if defined $rest;
  }

  # The separator can be in the buffer, or span the end of the buffer and the start of the line read from the file.
  # Either way, put back whatever follows it.
  my $end = index($record, $separator);
  $$buffer = substr($record, $end + length $separator, length $record, '') if $end != -1;

  return $record;
}

#-----------------------------------------------------------------------------------------------------------------------

sub GETC
{
  my $self = shift;

  $self->_untie;

  my $char;

  if ($self->{'filehandle_unget_buffer'} ne '')
  {
    $char = substr($self->{'filehandle_unget_buffer'}, 0, 1, '');
  }
  else
  {
    $char = $self->{'fh'}->getc(@_);
  }

  $self->_retie;

  return $char;
}

#-----------------------------------------------------------------------------------------------------------------------

# Arguments are (self, scalar, length, offset), as for the built-in read(). The scalar is used through $_[0] so that
# the caller's variable is modified.
sub READ
{
  my $self = shift;

  # Like read(), make the scalar a string first, then reject an offset before its start
  $_[0] = '' unless defined $_[0];
  Carp::croak('Offset outside string') if defined $_[2] && $_[2] < -length $_[0];

  $self->_untie;

  my $scalar = \$_[0];
  my $length = $_[1];
  my $offset = $_[2];

  my $num_bytes_read = 0;

  if ($self->{'filehandle_unget_buffer'} ne '')
  {
    my $read_string = substr($self->{'filehandle_unget_buffer'}, 0, $length, '');
    my $num_bytes_buffer = length $read_string;

    # Read the rest from the filehandle
    $num_bytes_read = read($self->{'fh'}, $read_string, $length - $num_bytes_buffer, $num_bytes_buffer)
      if $num_bytes_buffer < $length;

    if (defined $offset)
    {
      # Like read(), pad with nulls up to an offset past the end
      $$scalar .= "\0" x ($offset - length $$scalar) if $offset > length $$scalar;

      substr($$scalar, $offset) = $read_string;
    }
    else
    {
      $$scalar = $read_string;
    }

    $num_bytes_read += $num_bytes_buffer;
  }
  elsif (defined $offset)
  {
    $num_bytes_read = read($self->{'fh'}, $_[0], $length, $offset);
  }
  else
  {
    $num_bytes_read = read($self->{'fh'}, $_[0], $length);
  }

  $self->_retie;

  return $num_bytes_read;
}

#-----------------------------------------------------------------------------------------------------------------------

# Use the built-in seek if it works. Otherwise (e.g. on a pipe), seek forward within the unget buffer.
sub SEEK
{
  my $self = shift;
  my $position = shift;
  my $whence = shift;

  $self->_untie;

  if ($whence != 0 && $whence != 1 && $whence != 2)
  {
    $self->_retie;
    return 0;
  }

  if (seek($self->{'fh'}, $position, $whence))
  {
    $self->{'filehandle_unget_buffer'} = '';
    $self->_retie;
    return 1;
  }

  # Positions in the file, and in the stream that the reader sees, which starts with the unget buffer
  my $file_position = tell $self->{'fh'};
  my $read_position = $file_position - $self->_byte_length($self->{'filehandle_unget_buffer'});

  my $absolute_position;

  $absolute_position = $position if $whence == 0;
  $absolute_position = $read_position + $position if $whence == 1;
  $absolute_position = -s $self->{'fh'} + $position if $whence == 2;

  my $status = 0;

  if ($absolute_position > $file_position)
  {
    warn "Seeking forward is not yet implemented in " . __PACKAGE__ . "\n";
  }
  # Bytes before the unget buffer have been consumed, so we can't seek backward to them
  elsif ($absolute_position >= $read_position)
  {
    # Skip whole characters until the requested number of bytes is reached
    my $bytes_to_skip = $absolute_position - $read_position;
    my $chars_to_skip = 0;

    while ($bytes_to_skip > 0)
    {
      $bytes_to_skip -= $self->_byte_length(substr($self->{'filehandle_unget_buffer'}, $chars_to_skip, 1));
      $chars_to_skip++;
    }

    substr($self->{'filehandle_unget_buffer'}, 0, $chars_to_skip) = '';
    $status = 1;
  }

  $self->_retie;

  return $status;
}

#-----------------------------------------------------------------------------------------------------------------------

# Report the position of the next byte to be read, which is the filehandle's position minus the unget buffer's length
sub TELL
{
  my $self = shift;

  $self->_untie;

  my $file_position = tell $self->{'fh'};
  $file_position -= $self->_byte_length($self->{'filehandle_unget_buffer'}) unless $file_position == -1;

  $self->_retie;

  return $file_position;
}

#-----------------------------------------------------------------------------------------------------------------------

sub EOF
{
  my $self = shift;

  $self->_untie;
  my $eof = $self->{'filehandle_unget_buffer'} ne '' ? 0 : $self->{'fh'}->eof();
  $self->_retie;

  $self->{'eof_called'} = 1;

  return $eof;
}

#-----------------------------------------------------------------------------------------------------------------------

# The length in bytes of text from the unget buffer. Like the built-ins, tell() and seek() count bytes, but the unget
# buffer holds characters, which can take more than one byte each when the handle has a layer such as
# :encoding(UTF-8). The handle must be untied.
sub _byte_length
{
  my $self = shift;
  my $text = shift;

  utf8::upgrade($text) if grep { $_ eq 'utf8' } PerlIO::get_layers($self->{'fh'});

  return bytes::length($text);
}

1;

__END__

=head1 NAME

FileHandle::Unget - FileHandle which supports multi-byte unget


=head1 SYNOPSIS

  use FileHandle::Unget;
  
  # open file handle
  my $fh = FileHandle::Unget->new('file')
    or die "cannot open filehandle: $!";
  
  my $buffer;
  read($fh,$buffer,100);
  print $buffer;

  print <$fh>;
  
  $fh->close;


=head1 DESCRIPTION

FileHandle::Unget operates exactly the same as FileHandle, except that it
provides a version of ungetc that allows you to unget more than one character.
It also provides ungets to unget a string.

This module is useful if the filehandle refers to a stream for which you can't
just C<seek()> backwards.

Since Perl 5.8, the C<ungetc()> method of a plain FileHandle can also push back
any number of characters, including on pipes and after reaching the end of the
file, so this module is no longer needed for that alone. It still provides
C<ungets()> to push back a string in one call, C<buffer()> to inspect or
replace the pushed-back data, and a per-filehandle input record separator.

NOTE: Using C<sysread()> with C<ungetc()> and other buffering functions is
still a bad idea.

=head1 METHODS

The methods for this package are the same as those of the FileHandle package,
with the following exceptions.

=over 4

=item new ( ARGS )

The constructor is exactly the same as that of FileHandle, except that you can
also call it with an existing IO::Handle object, or a filehandle glob such as
*FH or \*FH, to "attach" unget semantics to a pre-existing handle.


=item $fh->ungetc ( ORD )

Pushes a character with the given ordinal value back onto the given handle's
input stream. This method can be called more than once in a row to put
multiple values back on the stream. Memory usage is equal to the total number
of bytes pushed back.


=item $fh->ungets ( BUF )

Pushes a buffer back onto the given handle's input stream. This method can be
called more than once in a row to put multiple buffers of characters back on
the stream.  Memory usage is equal to the total number of bytes pushed back.

The buffer is not processed in any way--managing end-of-line characters and
whatnot is your responsibility.


=item $fh->buffer ( [BUF] )

Get or set the pushback buffer directly.


=item $fh->input_record_separator ( STRING )

Get or set the per-filehandle input record separator. If an argument is
specified, the input record separator for the filehandle is made independent of
the global $/. Until this method is called (and after
clear_input_record_separator is called) the global $/ is used.
Every value of $/ works, including undef, "" (paragraph mode) and a reference to
an integer (record mode).

Note that a return value of "undef" is ambiguous. It can either mean that this
method has never been called with an argument, or it can mean that it was called
with an argument of "undef".


=item $fh->clear_input_record_separator ()

Clear the per-filehandle input record separator. This removes the
per-filehandle input record separator semantics, reverting the filehandle to
the normal global $/ semantics.


=item tell ( $fh )

C<tell> returns the actual file position minus the length of the unget buffer.
If you read three bytes, then unget three bytes, C<tell> will report a file
position of 0. 

Everything works as expected if you are careful to unget the exact same bytes
which you read.  However, things get tricky if you unget different bytes.
First, the next bytes you read won't be the actual bytes on the filehandle at
the position indicated by C<tell>.  Second, C<tell> will return a negative
number if you unget more bytes than you read. (This can be problematic since
this function returns -1 on error.)


=item seek ( $fh, [POSITION], [WHENCE] )

C<seek> defaults to the standard seek if possible, clearing the unget buffer
if it succeeds. If the standard seek fails, then C<seek> will attempt to seek
within the unget buffer. Note that in this case, you will not be able to seek
backward--FileHandle::Unget will only save a buffer for the next bytes to be
read.

For example, let's say you read 10 bytes from a pipe, then unget the 10 bytes.
If you seek 5 bytes forward, you won't be able to read the first five bytes.
(Otherwise this module would have to keep around a lot of probably useless
data!)

=back


=head1 BUGS

There is a bug in Perl on Windows that is exposed if you open a stream, then
check for eof, then call binmode. For example:

  # First line
  # Second line

  open my $fh, "$^X -e \"open F, '$0';binmode STDOUT;print <F>\" |";

  eof($fh);
  binmode($fh);

  print "First line:", scalar <$fh>, "\n";
  print "Second line:", scalar <$fh>, "\n";

  close $fh;

One solution is to make sure that you only call binmode immediately after
opening the filehandle. I'm not aware of any workaround for this bug that
FileHandle::Unget could implement. However, the module does detect this
situation and prints a warning.

Please report bugs and suggestions at
L<https://github.com/coppit/filehandle-unget/issues>.


=head1 AUTHOR

David Coppit <david@coppit.org>.


=head1 LICENSE

This code is distributed under the GNU General Public License (GPL) Version 2.
See the file LICENSE in the distribution for details.


=head1 SEE ALSO

Mail::Mbox::MessageParser for an example of how to use this package.

=cut
