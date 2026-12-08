package TestHelpers;

# Small helpers shared by the tests, so that they need only core modules.

use strict;
use warnings;

use Exporter 'import';

our @EXPORT_OK = qw( read_text );

# Read a whole file, normalizing Windows line endings
sub read_text
{
  my $filename = shift;

  open my $fh, '<', $filename or die "Can't open $filename: $!";
  local $/;
  my $text = <$fh>;
  close $fh;

  $text =~ s/\r\n/\n/g;
  return $text;
}

1;
