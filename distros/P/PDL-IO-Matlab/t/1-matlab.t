use strict; use warnings;

use Test::More;
use Test::PDL;

use PDL;
use PDL::IO::Matlab qw ( matlab_read matlab_write );

# allows any 1.{5,6}.*
my @got_v = PDL::IO::Matlab::get_library_version;
ok($got_v[0] == 1 && $got_v[1] >= 5, 'library version') or diag explain \@got_v;

# Write one pdl
my $f = 'testf.mat';
END { unlink $f }
my $mat = PDL::IO::Matlab->new($f, '>', {format => 'MAT5'});
ok( $mat != 0 , 'file opened for write');
$mat->write(sequence(10));
$mat->close();

# Read the pdl
$mat = PDL::IO::Matlab->new($f, '<');
ok($mat != 0 , 'file opened for read');
ok($mat->get_version eq 'MAT5', 'file format MAT5');
ok($mat->get_header, 'read header');

my $x = $mat->read_next;
$mat->close();

is_pdl $x,sequence(10), 'read data same as write data';


$mat = PDL::IO::Matlab->new($f, '>', {format => 'MAT5'});

my @types = ( double, float, long, byte, short, ushort  );
map { $mat->write(sequence($_,10)) } @types;

$mat->close;


$mat = PDL::IO::Matlab->new($f, '<');
while(1) {
    my ($err,$x) = $mat->read_next;
    last if $err;
#    last unless ref($x); #  this works as well
    my $type = shift @types;
    ok($x->type == $type, "trying type $type ");
}
$mat->close;

$mat = PDL::IO::Matlab->new($f, '<');
my @pdls = $mat->read_all;
ok( scalar(@pdls) == 6 , 'read_all');

$mat->rewind;
 @pdls = $mat->read_all;
ok( scalar(@pdls) == 6 , 'rewind');
$mat->close;

matlab_write('tst.mat',zeroes(10),ones(5));
END { unlink 'tst.mat' }
($x,my $y) = matlab_read('tst.mat');

is_pdl $x,zeroes(10), 'matlab_read matlab_write 1';
is_pdl $y,ones(5), 'matlab_read matlab_write 2';

my @type_values = (
  [sbyte, -128, 127], [byte, 1, 200], [short, -32768, 32767], [ushort, 1, 65535],
  [long, -2147483648, 2147483647], [ulong, 1, 4294967295],
  [longlong, -2, 5000000000], [ulonglong, 1, 5000000000],
  [float, -0.5, 2], [double, -0.5, 1e300],
);
for my $format ('MAT5', PDL::IO::Matlab::_have_hdf5() ? 'MAT73' : ()) {
  for (@type_values) {
    my ($type, @values) = @$_;
    my $in = pdl($type, @values, 3);
    matlab_write('tst.mat', $format, $in);
    is_pdl scalar(matlab_read('tst.mat')), $in, "$format $type round trip";
  }
}
eval { matlab_write('tst.mat', cdouble(1,2)) };
like $@, qr/No matlab class/, 'unsupported type throws';
eval { matlab_write('tst.mat', indx(1,2)) };
like $@, qr/indx.*convert/, 'indx throws';

{ # a file with all sorts of variables
  my $mat = PDL::IO::Matlab->new('matio-1.5.30/test/datasets/matio_test_cases_compressed_le.mat', '<');
  my %errors;
  while (1) {
    my ($err) = eval { $mat->read_next };
    if ($@) { $errors{$1}++ if $@ =~ /matvar_to_pdl: (.*?)\.? at /; next }
    last if $err;
  }
  $mat->close;
  ok $errors{'Complex matlab variables not supported'}, 'reading complex throws';
  ok $errors{"No pdl data type corresponding to matlab data class '$_'"}, "reading $_ throws"
    for 'Structure', 'Cell Array', 'Character Array', 'Sparse Array';
}

if (PDL::IO::Matlab::_have_hdf5()) {
  matlab_write('tst.mat', 'MAT73', zeroes(10));
  ($x) = matlab_read('tst.mat');
  is_pdl $x,zeroes(10), 'matlab_read matlab_write, MAT73';

  matlab_write('tst.mat', sequence(5));
  $x = matlab_read('tst.mat', {onedr => 0} );
  is_pdl $x->shape, indx([5, 1]), 'onedr => 0';

  matlab_write('tst.mat', sequence(5), {onedw => 2} );
  $x = matlab_read('tst.mat', {onedr => 0} );
  is_pdl $x->shape, indx([1, 5]), 'onedr => 0 , onedw => 2';
} else {
  diag "no HDF5, skipping";
}

done_testing();
