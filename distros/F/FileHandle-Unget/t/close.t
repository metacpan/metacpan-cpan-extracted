use strict;
use warnings;
use FileHandle::Unget;
use Test::More tests => 1;

# close() must report a failed child process, as it does for a plain filehandle
{
  my $fh = FileHandle::Unget->new(qq{"$^X" -e "exit 3" |});

  # 1
  ok(!close($fh), 'close() of a pipe to a failed command');
}
