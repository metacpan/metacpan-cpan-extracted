use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

use Vips::Image;
use VipsTest;

# with_progress(): reports from libvips while an image is computed, and
# cancelling from the callback. gaussnoise is float: 4 bytes per pixel.
my $big = Vips::Image->gaussnoise(1500, 1500);

subtest 'progress reports' => sub {
    plan tests => 8;

    my @reports;
    my $tracked = $big->with_progress(sub { push @reports, {@_}; 1 });
    isa_ok($tracked, 'Vips::Image', 'with_progress result');
    ok(!$tracked->isa('Vips::MutableImage'), 'an ordinary image');

    my $mem = $tracked->write_to_memory;
    is(length $mem, 1500 * 1500 * 4, 'image computed');
    ok(@reports > 1, 'several reports (' . scalar(@reports) . ')');
    is_deeply([ sort keys %{ $reports[-1] } ], [qw(eta npels percent run tpels)], 'report keys');
    is($reports[-1]{percent}, 100, 'last report is 100%');
    ok(!(grep { $_->{percent} < 0 || $_->{percent} > 100 } @reports), 'percent within 0..100');
    ok(!(grep { $reports[$_]{npels} < $reports[$_ - 1]{npels} } 1 .. $#reports),
        'npels never decreases');
};

subtest 'the pipeline downstream reports too' => sub {
    plan tests => 2;

    my @percent;
    my $small = $big->with_progress(sub { push @percent, {@_}->{percent}; 1 })->resize(0.5);
    $small->write_to_memory;
    ok(@percent > 0, 'reports while computing a derived image');
    is($percent[-1], 100, 'ends at 100%');
};

subtest 'cancel' => sub {
    plan tests => 6;

    my $calls = 0;
    my $cancel = $big->with_progress(sub { my %p = @_; $calls++; return $p{percent} < 30 });
    my $ok = eval { $cancel->write_to_memory; 1 };
    ok(!$ok, 'computation fails after a false result');
    isa_ok($@, 'Vips::Error', 'error');
    ok($calls > 0, "callback was called ($calls times)");

    my $dies = $big->with_progress(sub { die "boom\n" });
    $ok = eval { $dies->write_to_memory; 1 };
    ok(!$ok, 'computation fails after an exception in the callback');
    like($@, qr/progress callback died: boom/, 'the exception text is in the error');

    is(length $big->write_to_memory, 1500 * 1500 * 4, 'the original image still works');
};

subtest 'undef from the callback continues' => sub {
    plan tests => 1;
    my $tracked = Vips::Image->black(64, 64)->with_progress(sub { return });
    is(length $tracked->write_to_memory, 64 * 64, 'computed to the end');
};

subtest 'errors' => sub {
    plan tests => 2;
    eval { $big->with_progress('not code') };
    like($@, qr/argument must be a code reference/, 'code ref required');
    eval { Vips::Image->with_progress(sub { 1 }) };
    like($@, qr/must be called on an image/, 'object method');
};

done_testing();
