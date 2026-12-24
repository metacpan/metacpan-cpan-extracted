use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::NDArray;
use PDL::ML::NDArray::Dev;

ok(PDL::ML::NDArray->has_dlpack, 'has_dlpack returns true');

eval { PDL::ML::NDArray::has_dlpack() };
like($@, qr/class invocant/, 'has_dlpack requires class invocant');

my $inc = PDL::ML::NDArray::Dev->include_dir;
ok(-f PDL::ML::NDArray::Dev->dlpack_header, 'Dev->dlpack_header points to bundled dlpack.h');
like(PDL::ML::NDArray::Dev->cflags, qr/^-I/, 'Dev->cflags returns -I flag');

# PDL_IND must fail closed
my $ind = indx([1, 2, 3]);
eval { PDL::ML::NDArray->from_pdl($ind) };
like($@, qr/PDL_IND/, 'from_pdl rejects PDL_IND fail-closed');

# Zero-copy axis reversal: PDL (3, 2) <-> C row-major [2, 3]
my $p = float([[1, 2, 3], [4, 5, 6]]);
is_deeply([$p->dims], [3, 2], 'PDL dims are (3, 2)');
my $nd  = PDL::ML::NDArray->from_pdl($p, device => 'cpu');
my $cap = $nd->to_dlpack(copy_on_readonly => 1, allow_bad => 0);
isa_ok($cap, 'PDL::ML::NDArray::DLPackCapsule');

my $info = PDL::ML::NDArray::_dlpack_capsule_inspect($cap);
is_deeply($info->{shape}, [2, 3], 'DLPack shape reversed to C row-major [2, 3]');
is_deeply($info->{strides}, [3, 1], 'DLPack strides match row-major [3, 1]');

my $roundtrip = PDL::ML::NDArray->from_dlpack($cap, backend => 'cpu');
is_deeply([$roundtrip->shape], [3, 2], 'from_dlpack reverses [2, 3] back to PDL (3, 2)');
ok(all($roundtrip->to_pdl == $p), 'from_dlpack preserves ndarray values');

done_testing;
