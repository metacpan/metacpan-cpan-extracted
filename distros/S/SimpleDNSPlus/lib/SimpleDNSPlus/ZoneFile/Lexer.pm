package SimpleDNSPlus::ZoneFile::Lexer;

use 5.014;
use strict;
use warnings;

use SimpleDNSPlus::Error::Parse;

our $VERSION = '4.00';

# A backslash is followed by three digits (the code of a byte) or by one character that is
# not a digit and is taken as it is.
my $ESCAPE = qr/\\(?:\d{3}|\D)/;
my $QUOTED = qr/"(?:[^"\\]|$ESCAPE)*"/;

# Quoted text may be part of a longer token, as in the alpn="h2" of an HTTPS record.
my $TOKEN = qr/(?:[^\s"();\\]|$ESCAPE|$QUOTED)+/;

my $MAX_BYTE = 255;

sub entries {
  my ($text) = @_;
  my $state = { entries => [], line_number => 0 };
  for my $line (split /\r\n?|\n/, $text) {
    $state->{line_number}++;
    _read_line($state, $line);
  }
  _fail('a "(" is never closed', $state->{opened_at}) if $state->{opened_at};
  return @{ $state->{entries} };
}

sub _read_line {
  my ($state, $line) = @_;
  my $entry = $state->{entry} //=
    { line_number => $state->{line_number}, indented => scalar($line =~ /\A\s/), tokens => [] };
  $entry->{lines}++;

  my $comment = _read_tokens($state, $line);
  return if $state->{opened_at};

  # A record written over several lines has a note on each line, as the SOA of the server's
  # own files does. Those describe the fields and are not the comment of the record.
  $entry->{comment} = delete($entry->{lines}) == 1 ? $comment : undef;
  delete $state->{entry};
  push @{ $state->{entries} }, $entry if @{ $entry->{tokens} };
  return;
}

# Adds the tokens of one line to the entry being read and returns the comment of the line.
sub _read_tokens {
  my ($state, $line) = @_;
  my $number = $state->{line_number};
  while ((pos($line) // 0) < length $line) {
    next if $line =~ /\G\s+/gc;
    if ($line =~ /\G;(.*)/gc) {
      return _trimmed($1);
    }
    if ($line =~ /\G([()])/gc) {
      _read_parenthesis($state, $1);
      next;
    }
    if ($line =~ /\G($TOKEN)/gc) {
      push @{ $state->{entry}{tokens} }, _checked_token($1, $number);
      next;
    }

    # Only a quote or a backslash can be left where no token starts.
    my $is_quote = substr($line, pos($line) // 0, 1) eq q{"};
    _fail($is_quote ? 'a quoted text is never closed' : 'a backslash that escapes nothing',
      $number);
  }
  return;
}

sub _read_parenthesis {
  my ($state, $parenthesis) = @_;
  my $number = $state->{line_number};
  if ($parenthesis eq '(') {
    _fail('a "(" inside parentheses', $number) if $state->{opened_at};
    $state->{opened_at} = $number;
    return;
  }
  _fail('a ")" with no "(" before it', $number) if !$state->{opened_at};
  delete $state->{opened_at};
  return;
}

sub _checked_token {
  my ($token, $number) = @_;
  for my $code (grep { defined } $token =~ /\\(?:(\d{3})|\D)/g) {
    _fail("\\$code is more than a byte can hold", $number) if $code > $MAX_BYTE;
  }
  return $token;
}

sub _trimmed {
  my ($comment) = @_;
  $comment =~ s/\A\s+|\s+\z//g;
  return length $comment ? $comment : undef;
}

sub _fail {
  my ($problem, $number) = @_;
  return SimpleDNSPlus::Error::Parse->throw(
    message     => "Zone file line $number: $problem",
    line_number => $number,
  );
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::ZoneFile::Lexer - Splits the text of a zone file into its entries

=head1 SYNOPSIS

  use SimpleDNSPlus::ZoneFile::Lexer;

  for my $entry (SimpleDNSPlus::ZoneFile::Lexer::entries($text)) {
    printf "line %d: %s\n", $entry->{line_number}, join q{ }, @{$entry->{tokens}};
  }

=head1 DESCRIPTION

The first step of L<SimpleDNSPlus::ZoneFile>, which is the module to use for reading a zone
file. This one only knows the layout rules of the master file format of RFC 1035, section 5,
and nothing about what the words mean.

=head1 FUNCTIONS

=head2 entries

  my @entries = SimpleDNSPlus::ZoneFile::Lexer::entries($text);

Returns the entries of the text in order. An entry is a record or a directive: what one line
holds, or several lines when parentheses join them. Empty lines and lines with only a comment
give no entry.

Each entry is a hash reference with:

=over

=item tokens

The words of the entry, as a reference to a list. A word keeps its quotes and its backslash
escapes exactly as written. Parentheses are not words and are left out.

=item line_number

The line of the text where the entry starts, counted from 1.

=item indented

True when that line starts with a space or a tab, which in a zone file means that the record
has the name of the one before it.

=item comment

What follows the C<;> of the entry, without the spaces around it, or C<undef>. Only an entry
written on one line has a comment: the comments of an entry that takes several lines are
dropped.

=back

Lines may end with CR LF, LF or CR. Text that breaks the rules (a quoted text or a
parenthesis that is not closed, a parenthesis inside another, a backslash that escapes
nothing, an escape such as C<\999> that is more than a byte) is refused with a
L<SimpleDNSPlus::Error::Parse> that has the line number.

=head1 SEE ALSO

L<SimpleDNSPlus::ZoneFile>.

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
