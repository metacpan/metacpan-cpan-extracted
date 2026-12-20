package RunRecaman;

# Run bin/recaman in a separate perl, using the same copy of the modules
# the test loaded (lib/ under prove -l, blib/lib/ under make test).

use strict;
use warnings;
use Exporter qw(import);
use File::Temp qw(tempdir);
use Math::Recaman;

our @EXPORT = qw(run_recaman);

(my $LIB = $INC{'Math/Recaman.pm'}) =~ s!/Math/Recaman\.pm\z!!;

# run_recaman(@args): returns (stdout, stderr, exit code).
# Uses list-form system() and files rather than a shell so it also works on Windows.
sub run_recaman {
  my @args = @_;
  my $dir  = tempdir(CLEANUP => 1);
  my ($out_file, $err_file) = ("$dir/out", "$dir/err");

  open(my $saved_out, '>&', \*STDOUT) or die "Can't dup STDOUT: $!";
  open(my $saved_err, '>&', \*STDERR) or die "Can't dup STDERR: $!";
  open(STDOUT, '>', $out_file)        or die "Can't redirect STDOUT: $!";
  open(STDERR, '>', $err_file)        or die "Can't redirect STDERR: $!";
  system($^X, "-I$LIB", 'bin/recaman', @args);
  my $exit = $? >> 8;
  open(STDOUT, '>&', $saved_out)      or die "Can't restore STDOUT: $!";
  open(STDERR, '>&', $saved_err)      or die "Can't restore STDERR: $!";

  return (_slurp($out_file), _slurp($err_file), $exit);
}

# Read a file as bytes, but with Windows line endings (which recaman's text output
# has on Windows) turned back into "\n" so tests can compare text the same everywhere.
# Binary output like MIDI files may change, so only check that by pattern, such as /\AMThd/.
sub _slurp {
  my $file = shift;
  open(my $fh, '<', $file) or die "Can't read $file: $!";
  binmode($fh);
  local $/;
  my $data = <$fh>;
  $data =~ s/\r\n/\n/g;
  return $data;
}

1;
