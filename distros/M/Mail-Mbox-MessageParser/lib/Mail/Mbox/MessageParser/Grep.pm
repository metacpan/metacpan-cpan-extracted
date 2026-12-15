package Mail::Mbox::MessageParser::Grep;

use 5.008001;
use strict;
use warnings;

use Carp;

use Mail::Mbox::MessageParser;
use Mail::Mbox::MessageParser::Config;

our @ISA = qw(Mail::Mbox::MessageParser);

our $VERSION = '1.7008';

our $_DEBUG;
*_DEBUG = \$Mail::Mbox::MessageParser::_DEBUG;

our $_CACHE;
*_CACHE = \$Mail::Mbox::MessageParser::MetaInfo::_CACHE;

*_dprint = \&Mail::Mbox::MessageParser::_dprint;
*_ENTRY_STILL_VALID = \&Mail::Mbox::MessageParser::MetaInfo::_ENTRY_STILL_VALID;

sub _dprint;
sub _ENTRY_STILL_VALID;

#-----------------------------------------------------------------------------------------------------------------------

sub new
{
  my ($proto, $self) = @_;

  carp "Need file_name option" unless defined $self->{'file_name'};
  carp "Need file_handle option" unless defined $self->{'file_handle'};

  return 'Mail::Mbox::MessageParser::Grep not configured to use GNU grep. Perhaps it is not installed'
    unless defined $Mail::Mbox::MessageParser::Config{'programs'}{'grep'};

  bless($self, __PACKAGE__);

  $self->_init();

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _init
{
  my $self = shift;

  # Reading grep data provides us with an array of potential email starting locations. However, due to included emails
  # and attachments, we have to validate these locations as actually being the start of emails. As a result, there may
  # be more "chunks" in the array than emails. So CHUNK_INDEX >= email_number-1.
  $self->{'CHUNK_INDEX'} = -1;

  $self->{'READ_BUFFER'} = '';
  $self->{'START_OF_EMAIL'} = 0;
  $self->{'START_OF_BODY'} = 0;
  $self->{'END_OF_EMAIL'} = 0;

  $self->SUPER::_init();

  $self->_initialize_cache_entry();

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub reset
{
  my $self = shift;

  $self->{'CHUNK_INDEX'} = 0;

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

  # Reset eof in case the file was appended to. See perldoc -f seek for details.
  seek($self->{'file_handle'}, 0, 1) if eof $self->{'file_handle'};

  return eof $self->{'file_handle'} && $self->{'END_OF_EMAIL'} == length($self->{'READ_BUFFER'});
}

#-----------------------------------------------------------------------------------------------------------------------

sub _read_prologue
{
  my $self = shift;

  _dprint 'Reading mailbox prologue using grep';

  $self->_read_until_match(qr/$Mail::Mbox::MessageParser::Config{'from_pattern'}/m, 0);

  my $start_of_email = pos($self->{'READ_BUFFER'});
  $self->{'prologue'} = substr($self->{'READ_BUFFER'}, 0, $start_of_email);

  # Set up for read_next_email
  $self->{'END_OF_EMAIL'} = $start_of_email;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub read_next_email
{
  my $self = shift;

  my $emails = $_CACHE->{$self->{'file_name'}}{'emails'};

  unless (defined $self->{'file_name'} && _ENTRY_STILL_VALID($self->{'file_name'}))
  {
    # Patch up the data structures for the Perl implementation
    undef $self->{'CHUNK_INDEX'};
    $self->{'CURRENT_LINE_NUMBER'} = $emails->[$self->{'email_number'}]{'line_number'};
    $self->{'CURRENT_OFFSET'} = $emails->[$self->{'email_number'}]{'offset'};
    $self->{'READ_CHUNK_SIZE'} = $Mail::Mbox::MessageParser::Config{'read_chunk_size'};

    # Invalidate the remaining data
    $#$emails = $self->{'email_number'};

    bless($self, 'Mail::Mbox::MessageParser::Perl');

    return $self->read_next_email();
  }

  return undef if $self->end_of_file(); ## no critic (ProhibitExplicitReturnUndef)

  $self->{'email_line_number'} = $emails->[$self->{'email_number'}]{'line_number'};
  $self->{'email_offset'} = $emails->[$self->{'email_number'}]{'offset'};

  $self->{'START_OF_EMAIL'} = $self->{'END_OF_EMAIL'};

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

sub _read_rest_of_email
{
  my $self = shift;

  # Look for the start of the next email
  while (1)
  {
    while ($self->{'READ_BUFFER'} =~ m/$Mail::Mbox::MessageParser::Config{'from_pattern'}/mg)
    {
      $self->{'END_OF_EMAIL'} = pos($self->{'READ_BUFFER'}) - length($1);

      my $endline = $self->{'endline'};

      # Keep looking if the header we found is part of a "Begin Included Message".
      my $end_of_string = '';
      my $backup_amount = 100;

      do
      {
        $backup_amount *= 2;
        $end_of_string = substr($self->{'READ_BUFFER'}, $self->{'END_OF_EMAIL'} - $backup_amount, $backup_amount);
      } while (index($end_of_string, "$endline$endline") == -1 && $backup_amount < $self->{'END_OF_EMAIL'});

      next if $end_of_string =~
        /$endline-----(?: Begin Included Message |Original Message)-----$endline[^\r\n]*(?:$endline)*$/i;

      next unless $end_of_string =~ /$endline$endline$/;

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
    unless ($self->_read_until_match(qr/$Mail::Mbox::MessageParser::Config{'from_pattern'}/m, 90))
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

  return undef ## no critic (ProhibitExplicitReturnUndef)
    unless $header =~ /^(content-type: *multipart[^\n\r]*$endline( [^\n\r]*$endline)*)/im;

  my $content_type_header = $1;
  $content_type_header =~ s/$endline//g;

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

  # RFC 1521 says the boundary can be no longer than 70 characters. Back up a little more than that.
  my $endline = $self->{'endline'};

  return $self->_read_until_match(qr/^--\Q$boundary\E--$endline/m, 76) ? 1 : 0;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _extract_email_and_finalize
{
  my $self = shift;

  $self->{'email_length'} = $self->{'END_OF_EMAIL'} - $self->{'START_OF_EMAIL'};

  my $email = substr($self->{'READ_BUFFER'}, $self->{'START_OF_EMAIL'}, $self->{'email_length'});

  while ($self->{'email_length'} > $_CACHE->{$self->{'file_name'}}{'emails'}[$self->{'email_number'}]{'length'})
  {
    $self->_adjust_cache_data();
  }

  $self->{'email_number'}++;

  $self->SUPER::read_next_email();

  return \$email;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _read_header
{
  my $self = shift;

  $self->_read_until_match(qr/$self->{'endline'}$self->{'endline'}/m, 0) or return 0;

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
    if ($self->{'READ_BUFFER'} =~ m/($pattern)/mg)
    {
      pos($self->{'READ_BUFFER'}) -= length($1);
      return 1;
    }

    pos($self->{'READ_BUFFER'}) = length($self->{'READ_BUFFER'});

    unless ($self->_read_chunk())
    {
      $self->{'END_OF_EMAIL'} = length($self->{'READ_BUFFER'});
      return 0;
    }

    if (pos($self->{'READ_BUFFER'}) - $backup <= 0)
    {
      pos($self->{'READ_BUFFER'}) = 0;
    }
    else
    {
      pos($self->{'READ_BUFFER'}) -= $backup;
    }
  }
}

#-----------------------------------------------------------------------------------------------------------------------

# Appends the given number of bytes of the file to the read buffer
sub _read_into_buffer
{
  my $self = shift;
  my $length_to_read = shift;

  my $total_amount_read = 0;

  do
  {
    $total_amount_read += read($self->{'file_handle'}, $self->{'READ_BUFFER'}, $length_to_read - $total_amount_read,
                               length($self->{'READ_BUFFER'}));
  } while ($total_amount_read != $length_to_read);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Reads the next chunk that grep found. Maintains pos($self->{'READ_BUFFER'}).
sub _read_chunk
{
  my $self = shift;

  my $search_position = pos($self->{'READ_BUFFER'});
  my $emails = $_CACHE->{$self->{'file_name'}}{'emails'};

  # Reading the prologue, so use the offset of the first email
  if ($self->{'CHUNK_INDEX'} == -1)
  {
    $self->_read_into_buffer($emails->[0]{'offset'});

    pos($self->{'READ_BUFFER'}) = $search_position;

    $self->{'CHUNK_INDEX'}++;
  }

  return 0 if $self->{'CHUNK_INDEX'} == $#$emails + 1;

  $self->_read_into_buffer($emails->[$self->{'CHUNK_INDEX'}]{'length'});

  pos($self->{'READ_BUFFER'}) = $search_position;

  $self->{'CHUNK_INDEX'}++;

  return 1;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _adjust_cache_data
{
  my $self = shift;

  my $emails = $_CACHE->{$self->{'file_name'}}{'emails'};
  my $email_number = $self->{'email_number'};
  my $last_email_index = $#$emails;

  die <<'EOF' if $email_number == $last_email_index;
Error: Cannot adjust cache data. Please email the author with your mailbox to
have him fix the problem. In the meantime, disable the grep implementation.
EOF

  $emails->[$email_number]{'length'} += $emails->[$email_number + 1]{'length'};

  if ($email_number + 2 <= $last_email_index)
  {
    @$emails[$email_number + 1 .. $last_email_index - 1] = @$emails[$email_number + 2 .. $last_email_index];
  }

  pop @$emails;

  $self->{'CHUNK_INDEX'}--;

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _initialize_cache_entry
{
  my $self = shift;

  my @stat = stat $self->{'file_name'};

  my $size = $stat[7];
  my $time_stamp = $stat[9];

  $_CACHE->{$self->{'file_name'}}{'size'} = $size;
  $_CACHE->{$self->{'file_name'}}{'time_stamp'} = $time_stamp;
  $_CACHE->{$self->{'file_name'}}{'emails'} = _READ_GREP_DATA($self->{'file_name'});

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _READ_GREP_DATA
{
  my $filename = shift;

  _dprint 'Reading grep data';

  my $grep = $Mail::Mbox::MessageParser::Config{'programs'}{'grep'};
  my $from_pattern = "^From [^:]+(:[0-9][0-9]){1,2}(  *([A-Z]{2,6}|[+-]?[0-9]{4})){1,3}( remote from .*)?\r?\$";

  my $command = 'unset LC_ALL LC_COLLATE LANG LC_CTYPE LC_MESSAGES; ' .
    "$grep --extended-regexp --line-number --byte-offset --binary-files=text \"$from_pattern\" \"$filename\"";

  my @grep_results = `$command`;

  _dprint 'Read ' . scalar(@grep_results) . ' lines of grep data';

  my @lines_and_offsets;

  foreach my $match_result (@grep_results)
  {
    my ($line_number, $byte_offset) = $match_result =~ /^(\d+):(\d+):/;
    push @lines_and_offsets, { 'line number' => $line_number, 'byte offset' => $byte_offset };
  }

  my @emails;

  for my $match_number (0 .. $#lines_and_offsets)
  {
    my $end_offset = $match_number == $#lines_and_offsets ? -s $filename
                                                          : $lines_and_offsets[$match_number + 1]{'byte offset'};

    $emails[$match_number] = {
      'length' => $end_offset - $lines_and_offsets[$match_number]{'byte offset'},
      'line_number' => $lines_and_offsets[$match_number]{'line number'},
      'offset' => $lines_and_offsets[$match_number]{'byte offset'},
      'validated' => 0,
    };
  }

  return \@emails;
}

#-----------------------------------------------------------------------------------------------------------------------

1;
__END__

# --------------------------------------------------------------------------

=head1 NAME

Mail::Mbox::MessageParser::Grep - A GNU grep-based mbox folder reader

=head1 SYNOPSIS

  #!/usr/bin/perl

  use Mail::Mbox::MessageParser;

  my $filename = 'mail/saved-mail';
  my $filehandle = FileHandle->new($filename);

  my $folder_reader =
    Mail::Mbox::MessageParser->new( {
      'file_name' => $filename,
      'file_handle' => $filehandle,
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

This module implements a GNU grep-based mbox folder reader. It can only be
used when GNU grep is installed on the system. Users must not instantiate this
class directly--use Mail::Mbox::MessageParser instead. The base MessageParser
module will automatically manage the use of grep and non-grep implementations.

=head2 METHODS AND FUNCTIONS

The following methods and functions are specific to the
Mail::Mbox::MessageParser::Grep package. For additional inherited ones, see
the Mail::Mbox::MessageParser documentation.

=over 4

=item $ref = new( { 'file_name' => <mailbox file name>,
                    'file_handle' => <mailbox file handle> });

    <file_name> - The full filename of the mailbox
    <file_handle> - An opened file handle for the mailbox

The constructor for the class takes two parameters. The I<file_name> parameter
is the filename of the mailbox. The I<file_handle> argument is the opened file
handle to the mailbox. 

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
