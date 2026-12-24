use strict;
use warnings;
use Test::More;
use File::Spec;
use PDL::LiteF;
use PDL::ML::Engine::LibTorch;

# Values, types and dims through load() + run(). Models: t/data/make_models.py
my $class = 'PDL::ML::Engine::LibTorch';
sub model { File::Spec->catfile(qw(t data), "$_[0].pt") }

sub same_ok {
    my ($got, $want, $label) = @_;
    is($got->type . '', $want->type . '', "$label: type");
    is_deeply([$got->dims], [$want->dims], "$label: dims") or return;
    ok(all($got == $want), "$label: values") or diag("got $got\nwant $want");
}

my $x = float(sequence(3, 2) - 2.5);    # not square, so swapped dims would show

my $id = $class->load(model('identity'), device => 'cpu');
is($id->device, 'cpu', 'device is cpu');
same_ok($id->predict($_), $_, 'identity ' . $_->type)
    for $x, $x->double, sequence(long, 3, 2), sequence(longlong, 3, 2);
same_ok($id->predict(sequence(short, 3, 2)), sequence(float, 3, 2),
    'identity short (passed as float)');

my $affine = $class->load(model('affine'), device => 'cpu');
same_ok($affine->predict($x), float($x * 2 + 1), 'affine float');

same_ok($class->load(model('half'), device => 'cpu')->predict($x), $x,
    'float16 output comes back as float');
same_ok($class->load(model('positive'), device => 'cpu')->predict($x),
    byte($x > 0), 'bool output comes back as byte');

my $has_mps = grep { $_ eq 'mps' } $class->available_devices;
SKIP: {
    # 'mps' can be listed where nothing can be allocated (e.g. macOS CI VMs)
    my $usable = $has_mps && eval {
        require PDL::ML::Engine::LibTorch::Tensor;
        PDL::ML::Engine::LibTorch::Tensor->from_pdl(float(1), device => 'mps');
        1;
    };
    skip 'MPS is not usable here', 1 if !$usable;
    subtest 'load on mps' => sub {
        my $m = $class->load(model('affine'), device => 'mps');
        is($m->device, 'mps:0', 'device is mps:0');
        same_ok($m->predict($x), float($x * 2 + 1), 'mps float');
        same_ok($m->predict($x->double), float($x * 2 + 1),
            'mps double (converted to float)');
        same_ok($class->load(model('identity'), device => 'mps:0')
                ->predict(sequence(longlong, 3, 2)),
            sequence(longlong, 3, 2), 'mps longlong');
    };
}

if (!$has_mps) {
    eval { $class->load(model('affine'), device => 'mps') };
    like($@, qr/not available/, 'mps croaks where there is no MPS');
}

done_testing;
