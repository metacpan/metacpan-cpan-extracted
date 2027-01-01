use strict; use warnings;
use Test::More;
use Test::PDL;
use File::Temp;
use PDL;
use PDL::IO::Matlab qw(matlab_read);

BEGIN {
  eval { require PDL::CCS::Nd; PDL::CCS::Nd->VERSION('1.24.1'); 1 }
    or plan skip_all => 'PDL::CCS 1.24.1 or later is needed to read sparse arrays';
}

my ($dir) = glob 'matio-*/test/datasets' or die "no matio test datasets found";

# as in matio_test_cases.m
my $m = sequence(4,5) + 1;
my $c = $m + i() * ($m + 20);
my $upper = xvals(4,5) <= yvals(4,5);         # triu
my ($triu, $ctriu) = map $_ * $upper, $m, $c;
my $diag = sequence(5) + 1;
my $eye = identity(5);

for my $f ('compressed_le', 'uncompressed_be',
    PDL::IO::Matlab::_have_hdf5() ? 'compressed_hdf_le' : ()) {
  my $mat = PDL::IO::Matlab->new("$dir/matio_test_cases_$f.mat", '<');
  my $s = $mat->read('var21');
  isa_ok $s, 'PDL::CCS::Nd', "$f: sparse";
  is $s->nstored, 5, "$f: only the elements that are not zero";
  is_pdl $s->decode, $eye * $diag, "$f: double";
  is_pdl $mat->read('var22')->decode, $eye * ($diag + i() * ($diag + 5)), "$f: complex double";
  is_pdl $mat->read('var48')->{field1}->decode, $triu, "$f: in a struct, not square";
  is_pdl $mat->read('var48')->{field2}->decode, $triu->transpose, "$f: transposed";
  is_pdl $mat->read('var49')->{field1}->decode, $ctriu, "$f: complex in a struct";
  is_pdl $mat->read('var63')->[1]->decode, $triu->transpose, "$f: in a cell";
  $mat->close;

  $mat = PDL::IO::Matlab->new("$dir/matio_test_cases_$f.mat", '<');
  my ($n, @warnings) = 0;
  local $SIG{__WARN__} = sub { push @warnings, @_ };
  while (1) {
    my ($eof, $x, $name) = $mat->read_next;
    last if $eof;
    $n++;
    is_pdl $x->decode, $eye * $diag, "$f: read_next" if $name eq 'var21';
  }
  cmp_ok $n, '>', 90, "$f: can read the whole file";
  is_deeply \@warnings, [], "$f: without warnings";
  $mat->close;
}

# Writes a version 5 file with one sparse variable, for cases that are not in the
# files above.
my $tmp = File::Temp->newdir;
sub element { my ($type, $data) = @_; pack('LL', $type, length $data) . $data . "\0" x (-length($data) % 8) }
sub sparse_file {
  my ($flags, $rows, $cols, $ir, $jc, @data) = @_; # @data: type and packed data
  my $file = "$tmp/sparse.mat";
  open my $fh, '>:raw', $file or die "$file: $!";
  print $fh pack('A124 S S', 'MATLAB 5.0 MAT-file', 0x0100, 0x4D49),
    element(14, join '', element(6, pack 'LL', $flags << 8 | 5, scalar @$ir),
      element(5, pack 'll', $rows, $cols), element(1, 's'),
      element(5, pack 'l*', @$ir), element(5, pack 'l*', @$jc), element(@data));
  close $fh or die "$file: $!";
  $file;
}
my $LOGICAL = 2;
my @ok = ([0,2,1], [0,2,2,3]); # rows, start of columns
my $expected = pdl([1,0,200],[0,0,0],[0,3,0]);
is_pdl matlab_read(sparse_file(0, 3, 3, @ok, 2, pack 'C*', 1, 200, 3))->decode,
  $expected, 'double stored as uint8';
is_pdl matlab_read(sparse_file(0, 3, 3, @ok, 3, pack 's*', 1, -200, 3))->decode,
  pdl([1,0,-200],[0,0,0],[0,3,0]), 'double stored as int16';
is_pdl matlab_read(sparse_file(0, 3, 3, @ok, 7, pack 'f*', 1, 200, 3))->decode,
  $expected->float, 'single';
is_pdl matlab_read(sparse_file($LOGICAL, 3, 3, @ok, 2, pack 'C*', 1, 1, 1))->decode,
  $expected->byte != 0, 'logical';
is_pdl matlab_read(sparse_file(0, 1, 3, [0], [0,0,0,1], 9, pack 'd*', 0.5))->decode,
  pdl([0],[0],[0.5]), '1xn has two dimensions';
{
  my $s = matlab_read(sparse_file(0, 3, 4, [], [0,0,0,0,0], 9, ''));
  is $s->nstored, 0, 'all zero';
  is_pdl $s->decode, zeroes(3,4), 'all zero, decoded';
}
for (
  ['row too large', qr/Invalid row/, [0,3,1], [0,2,2,3]],
  ['columns not in order', qr/Invalid column/, [0,2,1], [0,3,2,3]],
  ['too few columns', qr/Invalid column/, [0,2,1], [0,2,3]],
  ['too few rows', qr/Invalid row/, [0,2], [0,2,2,3]],
) {
  my ($label, $re, @index) = @$_;
  eval { matlab_read(sparse_file(0, 3, 3, @index, 9, pack 'd*', 1..3)) };
  like $@, $re, "broken file: $label";
}

done_testing;
