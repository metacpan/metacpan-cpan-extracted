use strict;
use warnings;

use FileHandle;
use FileHandle::Unget;
use File::Temp;
use Test::More tests => 3;

my $data = "a.b|c\nd|e\r\n\npara2 line\n\n\nend|\n\n|x";

my $tmp = File::Temp->new();
binmode $tmp;
print $tmp $data;
close $tmp;

#-----------------------------------------------------------------------------------------------------------------------

# Open the file, read $count characters and unget them, in two pieces if $split is set
sub open_ungot
{
  my $count = shift;
  my $split = shift;

  my $fh = FileHandle::Unget->new($tmp->filename);
  binmode $fh;

  my $buffer = '';
  read($fh, $buffer, $count);

  my $half = $split ? int(length($buffer) / 2) : 0;
  $fh->ungets(substr($buffer, $half));
  $fh->ungets(substr($buffer, 0, $half));

  return $fh;
}

#-----------------------------------------------------------------------------------------------------------------------

sub read_records
{
  my $fh = shift;
  my $context = shift;

  return [<$fh>] if $context eq 'list';

  my @records;

  while (defined(my $record = <$fh>))
  {
    push @records, $record;
  }

  return \@records;
}

#-----------------------------------------------------------------------------------------------------------------------

# Whatever has been ungot, and whatever $/ is, readline() must return the same records as for a FileHandle
{
  my @mismatches;

  for my $separator ("\n", '|', '.', "\r\n", "\n\n", '', \3, undef)
  {
    local $/ = $separator;

    for my $context ('scalar', 'list')
    {
      my $plain_fh = FileHandle->new($tmp->filename);
      binmode $plain_fh;
      my $expected = read_records($plain_fh, $context);

      for my $count (0 .. length $data)
      {
        for my $split (0, 1)
        {
          my $records = read_records(open_ungot($count, $split), $context);

          push @mismatches, "\$/ = " . (defined $separator ? "'$separator'" : 'undef') . ", $context, $count, $split"
            unless join("\0", @$records) eq join("\0", @$expected) && @$records == @$expected;
        }
      }
    }
  }

  # 1
  is_deeply(\@mismatches, [], 'readline() with each $/');
}

#-----------------------------------------------------------------------------------------------------------------------

# read() must handle lengths and offsets as for a FileHandle, including padding and errors
{
  my @mismatches;

  for my $count (0 .. 6)
  {
    for my $length (0 .. 8)
    {
      for my $offset (undef, 0, 3, 6, -1, -2)
      {
        for my $initial (undef, '', 'xyz')
        {
          my @results;

          for my $fh (FileHandle->new($tmp->filename), open_ungot($count, 0))
          {
            binmode $fh;

            my $scalar = $initial;
            my $result = eval { defined $offset ? read($fh, $scalar, $length, $offset) : read($fh, $scalar, $length) };
            $result = $@ =~ /^Offset outside string/ ? 'died' : 'error' unless defined $result;

            push @results, join("\0", $result, defined $scalar ? $scalar : 'undef', tell $fh);
          }

          push @mismatches, join(', ', $count, $length, map { defined $_ ? $_ : 'undef' } $offset, $initial)
            unless $results[0] eq $results[1];
        }
      }
    }
  }

  # 2
  is_deeply(\@mismatches, [], 'read() with each length and offset');
}

#-----------------------------------------------------------------------------------------------------------------------

# Closing the filehandle discards the unget buffer
{
  my $fh = open_ungot(3, 0);
  close $fh;

  # The warning comes from inside the module, so 'no warnings' here can't silence it
  local $SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /on closed filehandle/ };

  # 3
  ok(!defined <$fh>, 'readline() after close()');
}
