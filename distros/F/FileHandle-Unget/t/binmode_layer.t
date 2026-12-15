use strict;
use warnings;
use FileHandle::Unget;
use Test::More tests => 1;
use File::Temp;

my $tmp = File::Temp->new();
binmode $tmp;
print $tmp "first line\r\nsecond line\r\n";
close $tmp;

# binmode() must apply the given layer
{
  my $fh = FileHandle::Unget->new($tmp->filename);
  binmode($fh, ':crlf');

  # 1
  is(scalar <$fh>, "first line\n", 'binmode() with a layer');

  $fh->close;
}
