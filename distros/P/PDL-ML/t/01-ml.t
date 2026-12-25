use strict;
use warnings;
use File::Temp qw(tempfile);
use Test::More;
use Test::PDL qw(is_pdl);
use PDL::LiteF;
use PDL::ML;
use PDL::Demos::ML;

subtest 'engines discovery and opt-in ::Trivial (never auto-fallback)' => sub {
    my @engs = PDL::ML->engines;
    ok((grep { $_ eq 'trivial' } @engs), 'trivial engine is discovered');

    # Unknown extension MUST croak, never fall back to ::Trivial
    eval { PDL::ML->load('model.unknown_ext') };
    like($@, qr/Cannot infer backend/, 'unknown extension croaks instead of falling back to Trivial');

    # Explicit engine => 'trivial' works
    my $eng = PDL::ML->load('dummy.trivial', engine => 'trivial', scale => 3.0);
    isa_ok($eng, 'PDL::ML::Engine::Trivial');
    is_pdl($eng->predict(float([1, 2, 3])), float([3, 6, 9]), 'explicit trivial engine runs');
};

subtest 'file: URI loading and multi-artifact arrayref' => sub {
    my (undef, $tmp) = tempfile(SUFFIX => '.trivial', UNLINK => 1);
    my $uri = "file://$tmp";

    my $eng = PDL::ML->load($uri, engine => 'trivial');
    is($eng->engine_name, 'trivial', 'file: URI resolves and loads');

    my ($e1, $e2) = PDL::ML->load([$uri, $uri], engine => 'trivial', scale => 4.0);
    is_pdl($e1->predict(float([2])), float([8]), 'arrayref load item 1');
    is_pdl($e2->predict(float([3])), float([12]), 'arrayref load item 2');
};

subtest 'device option validation and multi-output predict()' => sub {
    eval { PDL::ML->load('x.trivial', engine => 'trivial', device => 'bogus') };
    like($@, qr/Invalid device/, 'invalid device string croaks');

    eval { PDL::ML->load('x.trivial', engine => 'trivial', device => 'edgetpu:0') };
    like($@, qr/only supports device 'cpu'/, 'ordinal edgetpu:0 accepted by interface and rejected by CPU-only engine');

    eval { PDL::ML->load('x.trivial', engine => 'trivial', device => 'npu:0') };
    like($@, qr/only supports device 'cpu'/, 'ordinal npu:0 accepted by interface and rejected by CPU-only engine');

    my $m = PDL::ML->load('x.trivial', engine => 'trivial', multi_output => 1, scale => 2.0);
    my $in = float([1, 2, 3]);
    my $scalar_out = $m->predict($in);
    is_pdl($scalar_out, float([2, 4, 6]), 'multi-output predict() returns output 0 in scalar context');

    my ($y, $z) = $m->predict($in);
    is_pdl($y, float([2, 4, 6]), 'multi-output predict() list context output 0');
    is_pdl($z, float([2, 3, 4]), 'multi-output predict() list context output 1');
};

subtest 'register_backend and PDL::Demos::ML' => sub {
    ok(PDL::ML->register_backend('trivial', 'PDL::ML::Engine::Trivial', ['.triv']),
        'register_backend registers custom extension');
    my $e = PDL::ML->load('demo.triv');
    is($e->engine_name, 'trivial', 'registered extension dispatches cleanly');

    my ($key, $desc) = PDL::Demos::ML::info();
    is($key, 'ml', 'PDL::Demos::ML info key');
    ok(length $desc, 'PDL::Demos::ML info description');
    my @steps = PDL::Demos::ML::demo();
    ok(scalar(@steps) >= 2, 'PDL::Demos::ML demo returns steps');
};

done_testing();
