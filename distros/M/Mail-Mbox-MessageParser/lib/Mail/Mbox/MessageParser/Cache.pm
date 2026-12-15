package Mail::Mbox::MessageParser::Cache;

use 5.008001;
use strict;
use warnings;

use Carp;

use Mail::Mbox::MessageParser;
use Mail::Mbox::MessageParser::MetaInfo;

our @ISA = qw(Mail::Mbox::MessageParser);

our $VERSION = '1.3006';

our $_DEBUG;
*_DEBUG = \$Mail::Mbox::MessageParser::_DEBUG;

our $_CACHE;
*_CACHE = \$Mail::Mbox::MessageParser::MetaInfo::_CACHE;

*_dprint = \&Mail::Mbox::MessageParser::_dprint;
*_ENTRY_STILL_VALID = \&Mail::Mbox::MessageParser::MetaInfo::_ENTRY_STILL_VALID;
*_FORGET_ENTRY = \&Mail::Mbox::MessageParser::MetaInfo::_FORGET_ENTRY;
*_INITIALIZE_ENTRY = \&Mail::Mbox::MessageParser::MetaInfo::_INITIALIZE_ENTRY;
*_INVALIDATE_ENTRY = \&Mail::Mbox::MessageParser::MetaInfo::_INVALIDATE_ENTRY;
*_READ_ENTRY = \&Mail::Mbox::MessageParser::MetaInfo::_READ_ENTRY;
*_RESET_ENTRY = \&Mail::Mbox::MessageParser::MetaInfo::_RESET_ENTRY;
*_WRITE_CACHE = \&Mail::Mbox::MessageParser::MetaInfo::WRITE_CACHE;

sub _dprint;
sub _ENTRY_STILL_VALID;
sub _FORGET_ENTRY;
sub _INITIALIZE_ENTRY;
sub _INVALIDATE_ENTRY;
sub _READ_ENTRY;
sub _RESET_ENTRY;
sub _WRITE_CACHE;

#-----------------------------------------------------------------------------------------------------------------------

sub new
{
  my ($proto, $self) = @_;

  carp "Need file_name option" unless defined $self->{'file_name'};
  carp "Need file_handle option" unless defined $self->{'file_handle'};

  carp "Call SETUP_CACHE() before calling new()"
    unless exists $Mail::Mbox::MessageParser::MetaInfo::_CACHE_OPTIONS{'directory'};

  bless($self, __PACKAGE__);

  $self->_init();

  return $self;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _init
{
  my $self = shift;

  _WRITE_CACHE();

  $self->SUPER::_init();

  _INITIALIZE_ENTRY($self->{'file_name'});

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub reset
{
  my $self = shift;

  $self->SUPER::reset();

  # If we're in the middle of parsing this file, we need to reset the cache
  _INITIALIZE_ENTRY($self->{'file_name'});

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _read_prologue
{
  my $self = shift;

  _dprint 'Reading mailbox prologue using cache';

  my $prologue_length = $_CACHE->{$self->{'file_name'}}{'emails'}[0]{'offset'};

  my $total_amount_read = 0;

  do
  {
    $total_amount_read += read($self->{'file_handle'}, $self->{'prologue'}, $prologue_length - $total_amount_read,
                               $total_amount_read);
  } while ($total_amount_read != $prologue_length);

  # Nothing has been returned to the caller yet, so if the first email isn't where the cache says, parse the whole
  # mailbox again.
  return if $self->_email_starts_here();

  _dprint "Cache entry doesn't match the mailbox. Parsing it again.";

  my @stat = stat $self->{'file_name'};
  _RESET_ENTRY($self->{'file_name'}, $stat[7], $stat[9]);
  $_CACHE->{$self->{'file_name'}}{'updating'} = 1;

  seek $self->{'file_handle'}, 0, 0;
  $self->{'prologue'} = '';

  bless($self, 'Mail::Mbox::MessageParser::Perl');
  $self->_init();
  $self->_read_prologue();

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns true if the file handle is at the end of the file, or at a "From " line. Leaves the file handle where it
# was.
sub _email_starts_here
{
  my $self = shift;

  my $next_bytes = '';
  my $amount_read = read($self->{'file_handle'}, $next_bytes, 5);

  return 0 unless defined $amount_read;
  return 1 if $amount_read == 0;

  Mail::Mbox::MessageParser::_UNGETS($self->{'file_handle'}, $next_bytes);

  return $next_bytes =~ /\AFrom\s/;
}

#-----------------------------------------------------------------------------------------------------------------------

# Switches to the Perl implementation, which goes on reading from the given email. If $cache_new_emails is true, the
# Perl implementation replaces the cached emails from that one on with the ones it reads. Otherwise the cache entry is
# thrown away.
sub _switch_to_perl
{
  my $self = shift;
  my $email_number = shift;
  my $offset = shift;
  my $line_number = shift;
  my $cache_new_emails = shift;

  my $file_name = $self->{'file_name'};

  if ($cache_new_emails)
  {
    $#{ $_CACHE->{$file_name}{'emails'} } = $email_number - 1;
    $_CACHE->{$file_name}{'updating'} = 1;
  }
  else
  {
    _INVALIDATE_ENTRY($file_name);
  }

  seek $self->{'file_handle'}, $offset, 0;

  # Patch up the data structures for the Perl implementation
  $self->{'email_number'} = $email_number;
  $self->{'CURRENT_LINE_NUMBER'} = $line_number;
  $self->{'CURRENT_OFFSET'} = $offset;
  $self->{'READ_CHUNK_SIZE'} = $Mail::Mbox::MessageParser::Config{'read_chunk_size'};
  $self->{'READ_BUFFER'} = '';
  $self->{'START_OF_EMAIL'} = 0;
  $self->{'START_OF_BODY'} = 0;
  $self->{'END_OF_EMAIL'} = 0;

  bless($self, 'Mail::Mbox::MessageParser::Perl');

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

sub read_next_email
{
  my $self = shift;

  my $file_name = $self->{'file_name'};

  if ($self->end_of_file())
  {
    # Nothing more to read from the cache entry. Free its memory.
    my $entry = $_CACHE->{$file_name};
    _FORGET_ENTRY($file_name) if defined $entry && !$entry->{'modified'} && !$entry->{'updating'};

    return undef; ## no critic (ProhibitExplicitReturnUndef)
  }

  # Another reader of this mailbox may have dropped the entry from memory
  _READ_ENTRY($file_name);

  my $emails = $_CACHE->{$file_name}{'emails'};
  my $email_number = $self->{'email_number'};

  unless (defined $file_name && _ENTRY_STILL_VALID($file_name))
  {
    _dprint 'Mailbox changed while it was being read. Switching to Perl.';

    $self->_switch_to_perl($email_number, $emails->[$email_number]{'offset'},
                           $emails->[$email_number]{'line_number'}, 0);

    return $self->read_next_email();
  }

  # If the mailbox grew, the last cached email may have been incomplete, or the new data may continue it. Read it and
  # the new emails with the Perl implementation, and cache them.
  if ($email_number == $#$emails &&
      $emails->[-1]{'offset'} + $emails->[-1]{'length'} < $_CACHE->{$file_name}{'size'})
  {
    _dprint 'Mailbox grew. Switching to Perl for the last cached email.';

    $self->_switch_to_perl($email_number, $emails->[-1]{'offset'}, $emails->[-1]{'line_number'}, 1);

    return $self->read_next_email();
  }

  my $entry = $emails->[$email_number];

  $self->{'email_line_number'} = $entry->{'line_number'};
  $self->{'email_offset'} = $entry->{'offset'};
  $self->{'email_length'} = $entry->{'length'};

  my $email = '';
  my $total_amount_read = 0;

  do
  {
    my $amount_read = read($self->{'file_handle'}, $email, $self->{'email_length'} - $total_amount_read,
                           $total_amount_read);
    last unless $amount_read;

    $total_amount_read += $amount_read;
  } while ($total_amount_read != $self->{'email_length'});

  # The email must end where the next one starts. Otherwise the mailbox has changed in a way that the size and time
  # stamp didn't show. The start of this email was checked when the previous one (or the prologue) was read, so the
  # Perl implementation can take over from here, and cache this email and the rest.
  unless (length($email) == $self->{'email_length'} && $self->_email_starts_here())
  {
    _dprint "Cached email $email_number doesn't match the mailbox. Switching to Perl.";

    $self->_switch_to_perl($email_number, $entry->{'offset'}, $entry->{'line_number'}, 1);

    return $self->read_next_email();
  }

  $self->_die_unvalidated() unless $entry->{'validated'};

  $self->{'email_number'}++;

  $self->SUPER::read_next_email();

  return \$email;
}

#-----------------------------------------------------------------------------------------------------------------------

# Dies with a request for a bug report. The Perl implementation validates every email it caches, so this shouldn't
# happen.
sub _die_unvalidated
{
  my $self = shift;

  my $cache_file = Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($self->{'file_name'});

  my $current_time = localtime;
  my $email_last_modified_time = localtime((stat($self->{'file_name'}))[9]);
  my $cache_last_modified_time = localtime((stat($cache_file))[9]);

  die <<"EOF";
Cache data not validated. This should not occur. Please send an email to
david\@coppit.org with the following information.

Debugging info:
- Current time: $current_time
- Email file: $self->{'file_name'}
- Email file last modified time: $email_last_modified_time
- Cache file: $cache_file
- Cache file last modified time: $cache_last_modified_time
- Email number: $self->{'email_number'}
- Email line number: $self->{'email_line_number'}
- Email offset: $self->{'email_offset'}
- Email length: $self->{'email_length'}

It would also be really helpful if you could send the cache and email file,
but I realize that many would not be comfortable doing that.
EOF
}

#-----------------------------------------------------------------------------------------------------------------------

sub _print_debug_information
{
  return unless $_DEBUG;

  my $self = shift;

  $self->SUPER::_print_debug_information();

  _dprint 'Valid cache entry exists: ' . ($#{ $_CACHE->{$self->{'file_name'}}{'emails'} } != -1 ? 'Yes' : 'No');

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

1;
__END__

# --------------------------------------------------------------------------

=head1 NAME

Mail::Mbox::MessageParser::Cache - A cache-based mbox folder reader

=head1 SYNOPSIS

  #!/usr/bin/perl

  use Mail::Mbox::MessageParser;

  my $filename = 'mail/saved-mail';
  my $filehandle = FileHandle->new($filename);

  # Set up cache
  Mail::Mbox::MessageParser::SETUP_CACHE(
    { 'directory' => "$ENV{HOME}/.cache/myprogram" } );

  my $folder_reader =
    Mail::Mbox::MessageParser->new( {
      'file_name' => $filename,
      'file_handle' => $filehandle,
      'enable_cache' => 1,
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

This module implements a cached-based mbox folder reader. It can only be used
when cache information already exists. Users must not instantiate this class
directly--use Mail::Mbox::MessageParser instead. The base MessageParser module
will automatically manage the use of cache and non-cache implementations.

=head2 METHODS AND FUNCTIONS

The following methods and functions are specific to the
Mail::Mbox::MessageParser::Cache package. For additional inherited ones, see
the Mail::Mbox::MessageParser documentation.

=over 4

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
