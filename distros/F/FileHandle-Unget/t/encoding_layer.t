use strict;
use warnings;
use FileHandle;
use FileHandle::Unget;
use Test::More tests => 2;
use File::Temp;

my $tmp = File::Temp->new();
binmode $tmp;
print $tmp "h\xc3\xa9llo w\xc3\xb6rld\nsecond \xe2\x82\xac line\n";
close $tmp;

sub open_utf8
{
  my $class = shift;

  my $fh = $class->new($tmp->filename);
  # :raw drops the :crlf layer on Windows, whose tell() is unreliable under a decoding layer
  binmode $fh, ':raw:encoding(UTF-8)';

  return $fh;
}

# With a decoding layer, reads must return characters and tell() must count bytes, as for a plain FileHandle
sub read_with
{
  my $class = shift;

  my $fh = open_utf8($class);

  my @results = (getc $fh, getc $fh, tell $fh, scalar <$fh>, tell $fh);

  my $buffer;
  push @results, read($fh, $buffer, 9), $buffer, tell $fh, scalar <$fh>;

  $fh->close;

  return \@results;
}

# 1
is_deeply(read_with('FileHandle::Unget'), read_with('FileHandle'), 'Same results as FileHandle with :encoding(UTF-8)');

# FileHandle's own ungetc() isn't a reference here: with a decoding layer it varies across perl versions and platforms
{
  my $fh = open_utf8('FileHandle::Unget');

  my @results = (getc $fh, getc $fh);

  $fh->ungetc(ord $results[1]);
  push @results, tell $fh, scalar <$fh>;

  $fh->ungetc(0x20AC);
  push @results, getc $fh;

  $fh->close;

  # 2
  is_deeply(\@results, ['h', "\x{e9}", 1, "\x{e9}llo w\x{f6}rld\n", "\x{20ac}"], 'ungetc() with :encoding(UTF-8)');
}
