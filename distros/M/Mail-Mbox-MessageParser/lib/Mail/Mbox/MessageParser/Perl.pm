package Mail::Mbox::MessageParser::Perl;

use 5.008001;
use strict;
use warnings;

use Carp;

use Mail::Mbox::MessageParser;
use Mail::Mbox::MessageParser::Config;

our @ISA = qw(Mail::Mbox::MessageParser);

our $VERSION = '1.6010';

our $_DEBUG;
*_DEBUG = \$Mail::Mbox::MessageParser::_DEBUG;

*_dprint = \&Mail::Mbox::MessageParser::_dprint;

sub _dprint;

#-----------------------------------------------------------------------------------------------------------------------

# Returns the compiled pattern for a regex source, compiling it the first time only. The cache is keyed by source, so
# each line ending gets its own pattern, and a changed from_pattern in the config is compiled anew.
{
  my %compiled_patterns;

  sub _compiled_pattern
  {
    my $source = shift;

    return $compiled_patterns{$source} ||= qr/$source/m;
  }
}

#-----------------------------------------------------------------------------------------------------------------------

sub new
{
  my ($proto, $self) = @_;

  carp "Need file_handle option" unless defined $self->{'file_handle'};

  bless($self, __PACKAGE__);

  $self->_init();

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _init
{
  my $self = shift;

  $self->{'CURRENT_LINE_NUMBER'} = 1;
  $self->{'CURRENT_OFFSET'} = 0;

  $self->{'READ_BUFFER'} = '';
  $self->{'START_OF_EMAIL'} = 0;
  $self->{'START_OF_BODY'} = 0;
  $self->{'END_OF_EMAIL'} = 0;

  $self->{'READ_CHUNK_SIZE'} = $Mail::Mbox::MessageParser::Config{'read_chunk_size'};

  $self->SUPER::_init();

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub reset
{
  my $self = shift;

  $self->{'CURRENT_LINE_NUMBER'} = ($self->{'prologue'} =~ tr/\n//) + 1;
  $self->{'CURRENT_OFFSET'} = length($self->{'prologue'});

  $self->{'READ_BUFFER'} = '';
  $self->{'START_OF_EMAIL'} = 0;
  $self->{'END_OF_EMAIL'} = 0;

  $self->SUPER::reset();

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub end_of_file
{
  my $self = shift;

  # Emails that are already in the buffer are read first
  return 0 unless $self->{'END_OF_EMAIL'} == length($self->{'READ_BUFFER'});

  # Reset eof in case the file was appended to. See perldoc -f seek for details.
  seek($self->{'file_handle'}, 0, 1) if eof $self->{'file_handle'};

  return eof $self->{'file_handle'};
}

#-----------------------------------------------------------------------------------------------------------------------

sub _read_prologue
{
  my $self = shift;

  _dprint 'Reading mailbox prologue using Perl';

  $self->_read_until_match(_compiled_pattern($Mail::Mbox::MessageParser::Config{'from_pattern'}), 0);

  my $start_of_email = pos($self->{'READ_BUFFER'});
  $self->{'prologue'} = substr($self->{'READ_BUFFER'}, 0, $start_of_email);

  # Set up for read_next_email
  $self->{'CURRENT_LINE_NUMBER'} += ($self->{'prologue'} =~ tr/\n//);
  $self->{'CURRENT_OFFSET'} = $start_of_email;
  $self->{'END_OF_EMAIL'} = $start_of_email;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub read_next_email
{
  my $self = shift;

  return undef if $self->end_of_file(); ## no critic (ProhibitExplicitReturnUndef)

  $self->{'email_line_number'} = $self->{'CURRENT_LINE_NUMBER'};
  $self->{'email_offset'} = $self->{'CURRENT_OFFSET'};

  $self->{'START_OF_EMAIL'} = $self->{'END_OF_EMAIL'};

  $self->_drop_read_emails();

  # Slurp in an entire multipart email (but continue looking for the next header so that we can get any following
  # newlines as well)
  return $self->_extract_email_and_finalize() unless $self->_read_header();

  unless ($self->_read_email_parts())
  {
    _dprint 'Inconsistent multi-part message. Could not find ending for boundary "' .
      $self->_multipart_boundary() . '"';

    # Use the content length if there is one, and otherwise the start of the body, as the place to start looking for
    # the next email
    my $email_header = substr($self->{'READ_BUFFER'}, $self->{'START_OF_EMAIL'},
                              $self->{'START_OF_BODY'} - $self->{'START_OF_EMAIL'});

    if ($email_header =~ /^Content-Length:[ \t]*(\d+)/im)
    {
      pos($self->{'READ_BUFFER'}) = $self->{'START_OF_BODY'} + $1;
    }
    else
    {
      pos($self->{'READ_BUFFER'}) = $self->{'START_OF_BODY'};
    }
  }

  $self->_read_rest_of_email();

  return $self->_extract_email_and_finalize();
}

#-----------------------------------------------------------------------------------------------------------------------

# Removes the emails that have been returned from the front of the read buffer, once they take up more than a read
# chunk. Otherwise the buffer can grow to megabytes while the parts of multipart emails are read, and appending to it
# and searching it gets slow.
sub _drop_read_emails
{
  my $self = shift;

  my $amount = $self->{'START_OF_EMAIL'};

  return if $self->{'READ_CHUNK_SIZE'} == 0 || $amount <= $self->{'READ_CHUNK_SIZE'};

  my $search_position = pos($self->{'READ_BUFFER'});

  substr($self->{'READ_BUFFER'}, 0, $amount) = '';

  $self->{'START_OF_EMAIL'} = 0;
  $self->{'END_OF_EMAIL'} -= $amount;
  pos($self->{'READ_BUFFER'}) = $search_position - $amount if defined $search_position && $search_position >= $amount;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# The patterns that depend on the line ending and are used for every email, compiled once for each line ending instead
# of each time they are used
{
  my %endline_patterns;

  sub _endline_patterns
  {
    my $endline = shift;

    return $endline_patterns{$endline} ||= {
      'endline' => qr/$endline/,
      'included_message' =>
        qr/$endline-----(?: Begin Included Message |Original Message)-----$endline[^\r\n]*(?:$endline)*$/i,
      'ends_with_blank_line' => qr/$endline$endline$/,
      'multipart_content_type' => qr/^(content-type: *multipart[^\n\r]*$endline( [^\n\r]*$endline)*)/im,
    };
  }
}

#-----------------------------------------------------------------------------------------------------------------------

sub _read_rest_of_email
{
  my $self = shift;

  my $previous_backup;
  my $from_pattern = _compiled_pattern($Mail::Mbox::MessageParser::Config{'from_pattern'});

  # Look for the start of the next email
  while (1)
  {
    while ($self->{'READ_BUFFER'} =~ m/$from_pattern/g)
    {
      $self->{'END_OF_EMAIL'} = pos($self->{'READ_BUFFER'}) - length($1);

      my $endline = $self->{'endline'};
      my $email_length = $self->{'END_OF_EMAIL'} - $self->{'START_OF_EMAIL'};

      # Look back to the blank line before the "From " line, to see whether it's part of a "Begin Included Message"
      my $end_of_string = '';
      my $backup_amount = 100;

      do
      {
        $backup_amount *= 2;
        $backup_amount = $email_length if $backup_amount > $email_length;

        $end_of_string = substr($self->{'READ_BUFFER'}, $self->{'END_OF_EMAIL'} - $backup_amount, $backup_amount);
      } while (index($end_of_string, "$endline$endline") == -1 && $backup_amount < $email_length);

      my $patterns = _endline_patterns($endline);

      next if $end_of_string =~ $patterns->{'included_message'};

      next unless $end_of_string =~ $patterns->{'ends_with_blank_line'};

      # Found the next email!
      return;
    }

    # Didn't find the next email in the current buffer, so we need to read more of the mailbox. Shift the current
    # email to the front of the buffer unless we've already done so.
    my $shift_amount = $self->{'START_OF_EMAIL'};
    $self->{'READ_BUFFER'} = substr($self->{'READ_BUFFER'}, $self->{'START_OF_EMAIL'});
    $self->{'START_OF_EMAIL'} -= $shift_amount;
    $self->{'START_OF_BODY'} -= $shift_amount;
    pos($self->{'READ_BUFFER'}) = length($self->{'READ_BUFFER'});

    # Start looking at the end of the buffer, but back up some in case the edge of the newly read buffer contains the
    # start of a new header. Header lines should be at most 90 characters long.
    my $backup_amount = 90;
    $backup_amount = length($self->{'READ_BUFFER'}) - 1 if length($self->{'READ_BUFFER'}) < $backup_amount;

    # Avoid an infinite loop that can occur if the pattern is within the 90-character lookback, but doesn't indicate
    # the start of the next email. We detect this case as one where we previously shifted the email to the start of
    # the buffer.
    if ($shift_amount == 0)
    {
      $previous_backup--;
      $backup_amount = $previous_backup;
    }
    else
    {
      $previous_backup = $backup_amount;
    }

    unless ($self->_read_until_match($from_pattern, $backup_amount))
    {
      $self->{'END_OF_EMAIL'} = length($self->{'READ_BUFFER'});
      return;
    }
  }
}

#-----------------------------------------------------------------------------------------------------------------------

sub _multipart_boundary
{
  my $self = shift;

  my $endline = $self->{'endline'};

  my $header = substr($self->{'READ_BUFFER'}, $self->{'START_OF_EMAIL'},
                      $self->{'START_OF_BODY'} - $self->{'START_OF_EMAIL'});

  my $patterns = _endline_patterns($endline);

  return undef ## no critic (ProhibitExplicitReturnUndef)
    unless $header =~ $patterns->{'multipart_content_type'};

  my $content_type_header = $1;
  $content_type_header =~ s/$patterns->{'endline'}//g;

  return $1 if $content_type_header =~ /boundary *= *"([^"]*)"/i ||
               $content_type_header =~ /boundary *= *([-0-9A-Za-z'()+_,.\/:=? ]*[-0-9A-Za-z'()+_,.\/:=?])/i;

  return undef; ## no critic (ProhibitExplicitReturnUndef)
}

#-----------------------------------------------------------------------------------------------------------------------

sub _read_email_parts
{
  my $self = shift;

  my $boundary = $self->_multipart_boundary();

  return 1 unless defined $boundary;

  # Some messages say they are multipart but have no parts. If the next email starts before the first boundary line,
  # treat this one as having a single part. Otherwise the search below for the closing boundary would read on into
  # later emails, and could take them all as part of this one if a later email uses the same boundary.
  pos($self->{'READ_BUFFER'}) = $self->{'START_OF_BODY'};

  return 1 unless $self->_find_opening_boundary($boundary);

  # RFC 2046 says the closing boundary ends the message, but some messages don't have one. Searching for it on through
  # the rest of the mailbox would read the whole mailbox into memory, and a later email with the same boundary would
  # swallow all the emails in between. So stop at a "From " line after a blank line, unless one of this message's
  # boundary lines comes before the next such "From " line. That way a part can still hold an unescaped "From " line,
  # such as a forwarded message.
  return $self->_read_to_closing_boundary($boundary);
}

#-----------------------------------------------------------------------------------------------------------------------

# Searches for the opening boundary line, or a blank line followed by a "From " line, whichever comes first. Returns 0
# with the search position at the blank line if the next email comes first. Otherwise returns 1, with the search
# position at the opening boundary line, or at the end of the mailbox if neither was found.
#
# The pattern holds the boundary, so it is compiled for each message. To keep that fast, only a short pattern is
# compiled, and the "From " line is checked with the from_pattern, which is compiled once.
sub _find_opening_boundary
{
  my $self = shift;
  my $boundary = shift;

  my $endline = $self->{'endline'};
  my $from_pattern = _compiled_pattern($Mail::Mbox::MessageParser::Config{'from_pattern'});

  my $pattern = qr/^--\Q$boundary\E[ \t]*$endline|$endline$endline(?=From )/m;

  while ($self->_read_until_match($pattern, 0))
  {
    my $match_start = pos($self->{'READ_BUFFER'});

    # The opening boundary line
    return 1 if substr($self->{'READ_BUFFER'}, $match_start, 2) eq '--';

    # A blank line. Check the line after it once all of it has been read.
    my $from_start = $match_start + 2 * length($endline);

    if (index($self->{'READ_BUFFER'}, "\n", $from_start) == -1 && $self->_read_chunk())
    {
      pos($self->{'READ_BUFFER'}) = $match_start;
      next;
    }

    pos($self->{'READ_BUFFER'}) = $from_start;
    my $is_from_line = $self->{'READ_BUFFER'} =~ m/\G$from_pattern/g;
    pos($self->{'READ_BUFFER'}) = $match_start;

    return 0 if $is_from_line;

    pos($self->{'READ_BUFFER'}) = $match_start + 1;
  }

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

# Searches from the opening boundary line, which the search position is at. Returns 1 with the search position at the
# closing boundary line, or at the blank line before the next email if the message has no closing boundary. Returns 0
# if neither is found before the end of the mailbox.
sub _read_to_closing_boundary
{
  my $self = shift;
  my $boundary = shift;

  my $endline = $self->{'endline'};
  my $endline_length = length($endline);

  # Finds this message's boundary lines, and blank lines followed by what may be a "From " line. Each match starts at
  # the end of the line before it. Starting with a plain string keeps this search fast.
  my $pattern = qr/$endline(?:--\Q$boundary\E(--)?[ \t]*$endline|$endline(?=From ))/;
  my $from_pattern = _compiled_pattern($Mail::Mbox::MessageParser::Config{'from_pattern'});
  my $lookahead = $Mail::Mbox::MessageParser::Config{'max_multipart_lookahead'};

  # The blank line before the first "From " line after the last boundary line
  my $possible_next_email;
  my $search_position = pos($self->{'READ_BUFFER'});

  while (1)
  {
    pos($self->{'READ_BUFFER'}) = $search_position;

    while ($self->{'READ_BUFFER'} =~ m/$pattern/g)
    {
      my $match_start = $-[0] + $endline_length;
      my $match_end = $+[0];

      # A boundary line
      if ($match_end - $match_start > $endline_length)
      {
        if (defined $1)
        {
          pos($self->{'READ_BUFFER'}) = $match_start;
          return 1;
        }

        # Any "From " line before it was inside a part.
        undef $possible_next_email;
        $search_position = $match_end - $endline_length;
        pos($self->{'READ_BUFFER'}) = $search_position;
        next;
      }

      # A blank line. Check the line after it once all of it has been read.
      if (index($self->{'READ_BUFFER'}, "\n", $match_end) == -1)
      {
        $search_position = $-[0];
        last;
      }

      $search_position = $match_end;
      pos($self->{'READ_BUFFER'}) = $match_end;
      my $is_from_line = $self->{'READ_BUFFER'} =~ m/\G$from_pattern/g;
      pos($self->{'READ_BUFFER'}) = $match_end;
      next unless $is_from_line;

      if (!defined $possible_next_email)
      {
        $possible_next_email = $match_start;
        next;
      }

      # A part can hold a whole mailbox, with more than one "From " line. But if none of this message's boundary lines
      # has come for a while, the message has no closing boundary, and ends at the first "From " line.
      if ($match_start - $possible_next_email > $lookahead)
      {
        _dprint "Inconsistent multi-part message. Could not find ending for boundary \"$boundary\"";
        pos($self->{'READ_BUFFER'}) = $possible_next_email;
        return 1;
      }
    }

    # Search again from the end of the third to last line of the old data. A match that starts earlier had all the
    # lines it needs in the old data.
    my $old_length = length($self->{'READ_BUFFER'});
    my $restart = $old_length;

    for (1 .. 3)
    {
      $restart = rindex($self->{'READ_BUFFER'}, "\n", $restart - 1);
      last if $restart <= 0;
    }

    $restart -= $endline_length - 1;
    $search_position = $restart if $restart > $search_position;

    pos($self->{'READ_BUFFER'}) = $old_length;

    next if $self->_read_chunk();

    $self->{'END_OF_EMAIL'} = length($self->{'READ_BUFFER'});

    return 0 unless defined $possible_next_email;

    pos($self->{'READ_BUFFER'}) = $possible_next_email;
    return 1;
  }
}

#-----------------------------------------------------------------------------------------------------------------------

sub _extract_email_and_finalize
{
  my $self = shift;

  $self->{'email_length'} = $self->{'END_OF_EMAIL'} - $self->{'START_OF_EMAIL'};

  my $email = substr($self->{'READ_BUFFER'}, $self->{'START_OF_EMAIL'}, $self->{'email_length'});

  $self->{'CURRENT_LINE_NUMBER'} += ($email =~ tr/\n//);
  $self->{'CURRENT_OFFSET'} += $self->{'email_length'};

  $self->{'email_number'}++;

  $self->SUPER::read_next_email();

  return \$email;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _read_header
{
  my $self = shift;

  $self->_read_until_match(_compiled_pattern($self->{'endline'} x 2), 0) or return 0;

  $self->{'START_OF_BODY'} = pos($self->{'READ_BUFFER'}) + 2 * length($self->{'endline'});

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

# The search position is at the start of the pattern when this function returns 1.
sub _read_until_match
{
  my $self = shift;
  my $pattern = shift;
  my $backup = shift;

  # Start looking at the end of the buffer, but back up some in case the edge of the newly read buffer contains part
  # of the pattern.
  if (!defined pos($self->{'READ_BUFFER'}) || pos($self->{'READ_BUFFER'}) - $backup <= 0)
  {
    pos($self->{'READ_BUFFER'}) = 0;
  }
  else
  {
    pos($self->{'READ_BUFFER'}) -= $backup;
  }

  while (1)
  {
    # Use the pattern as it is. Wrapping it in more parentheses would make a new pattern, and perl would compile it
    # again on every call.
    if ($self->{'READ_BUFFER'} =~ m/$pattern/g)
    {
      pos($self->{'READ_BUFFER'}) = $-[0];
      return 1;
    }

    # Search again from the last line ending before the new data, so that a match that starts in the old data and
    # ends in the new data is found. The patterns are anchored at the start of a line or begin with a line ending, so
    # the last line of the old data is the most that can hold the start of a match, however long that line is. A dos
    # line ending starts with the "\r" before the newline. Back up at least $backup characters.
    my $old_length = length($self->{'READ_BUFFER'});
    my $search_start = $old_length - $backup;
    my $last_newline = rindex($self->{'READ_BUFFER'}, "\n", $old_length - 1);
    $search_start = $last_newline - 1 if $last_newline >= 0 && $last_newline - 1 < $search_start;
    $search_start = 0 if $search_start < 0 || $last_newline < 0;

    # Read at least as much new data as we will search again. Otherwise a very long last line (or data with no
    # newlines at all) is searched again after every chunk, and the time taken grows with the square of the line's
    # length.
    my $amount_to_read = $old_length - $search_start;
    $amount_to_read = $self->{'READ_CHUNK_SIZE'} if $amount_to_read < $self->{'READ_CHUNK_SIZE'};

    pos($self->{'READ_BUFFER'}) = $old_length;

    unless ($self->_read_chunk($amount_to_read))
    {
      $self->{'END_OF_EMAIL'} = length($self->{'READ_BUFFER'});
      return 0;
    }

    pos($self->{'READ_BUFFER'}) = $search_start;
  }
}

#-----------------------------------------------------------------------------------------------------------------------

# Maintains pos($self->{'READ_BUFFER'}). Reads $amount_to_read bytes, or READ_CHUNK_SIZE bytes if it isn't given. A
# READ_CHUNK_SIZE of 0 reads the rest of the file.
sub _read_chunk
{
  my $self = shift;
  my $amount_to_read = shift;

  my $search_position = pos($self->{'READ_BUFFER'});

  # Can't use sysread because it doesn't work with ungetc
  if ($self->{'READ_CHUNK_SIZE'} == 0)
  {
    local $/ = undef;

    return 0 if eof $self->{'file_handle'};

    # <$self->{'file_handle'}> doesn't work, so we use readline. Appending keeps the email being read if the mailbox
    # grew.
    $self->{'READ_BUFFER'} .= readline($self->{'file_handle'});
    pos($self->{'READ_BUFFER'}) = $search_position;

    return 1;
  }

  $amount_to_read = $self->{'READ_CHUNK_SIZE'} unless defined $amount_to_read;

  my $total_amount_read = 0;

  while ($total_amount_read < $amount_to_read)
  {
    my $amount_read = read($self->{'file_handle'}, $self->{'READ_BUFFER'}, $amount_to_read - $total_amount_read,
                           length($self->{'READ_BUFFER'}));

    pos($self->{'READ_BUFFER'}) = $search_position;

    return $total_amount_read == 0 ? 0 : 1 if $amount_read == 0;

    $total_amount_read += $amount_read;
  }

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

1;
__END__

# --------------------------------------------------------------------------

=head1 NAME

Mail::Mbox::MessageParser::Perl - A Perl-based mbox folder reader

=head1 SYNOPSIS

  #!/usr/bin/perl

  use Mail::Mbox::MessageParser;

  my $filename = 'mail/saved-mail';
  my $filehandle = FileHandle->new($filename);

  my $folder_reader =
    Mail::Mbox::MessageParser->new( {
      'file_name' => $filename,
      'file_handle' => $filehandle,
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

This module implements a Perl-based mbox folder reader.  Users must not
instantiate this class directly--use Mail::Mbox::MessageParser instead. The
base MessageParser module will automatically manage the use of faster
implementations if they can be used.

=head2 METHODS AND FUNCTIONS

The following methods and functions are specific to the
Mail::Mbox::MessageParser::Perl package. For additional inherited ones, see
the Mail::Mbox::MessageParser documentation.

=over 4

=item $ref = new( { 'file_name' => <mailbox file name>,
                    'file_handle' => <mailbox file handle> });

    <file_name> - The full filename of the mailbox
    <file_handle> - An opened file handle for the mailbox

The constructor for the class takes two parameters. The optional I<file_name>
parameter is the filename of the mailbox. The required I<file_handle> argument
is the opened file handle to the mailbox. 

Returns a reference to a Mail::Mbox::MessageParser object, or a string
describing the error.

=item end_of_file()

=item reset()

=item read_next_email()

These methods are overridden in this subclass of Mail::Mbox::MessageParser.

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
