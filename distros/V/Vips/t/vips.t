use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test::More;

use Vips::Image;
use VipsTest;

subtest 'version' => sub {
    plan tests => 3;
    my @version = Vips::version();
    is(scalar @version, 3, 'major, minor, micro');
    ok(!grep({ !/^\d+$/ } @version), 'all integers');
    like(Vips::version_string(), qr/^\Q$version[0].$version[1].$version[2]\E/, 'version_string');
};

subtest 'cache' => sub {
    plan tests => 4;
    my @saved = (Vips::cache_get_max(), Vips::cache_get_max_mem(), Vips::cache_get_max_files());

    Vips::cache_set_max(42);
    is(Vips::cache_get_max(), 42, 'cache_set_max');
    Vips::cache_set_max_mem(12345678);
    is(Vips::cache_get_max_mem(), 12345678, 'cache_set_max_mem');
    Vips::cache_set_max_files(7);
    is(Vips::cache_get_max_files(), 7, 'cache_set_max_files');
    ok(Vips::cache_get_size() >= 0, 'cache_get_size');

    Vips::cache_set_max($saved[0]);
    Vips::cache_set_max_mem($saved[1]);
    Vips::cache_set_max_files($saved[2]);
};

subtest 'concurrency' => sub {
    plan tests => 1;
    my $saved = Vips::concurrency_get();
    Vips::concurrency_set(2);
    is(Vips::concurrency_get(), 2, 'concurrency_set');
    Vips::concurrency_set($saved);
};

subtest 'operation blocking' => sub {
    VipsTest::needs('.png');
    plan tests => 5;

    my $img = Vips::Image->black(8, 8);
    my $png = $img->write_to_buffer('.png');
    my $skips = VipsTest::skips_blocked_loaders();
    my %blocked = (    # the error: no loader, or a blocked one found (libvips < 8.15.1)
        buffer => $skips ? qr/Can't find loader for buffer/ : qr/operation is blocked/,
        file   => $skips ? qr/Can't find loader for file/   : qr/operation is blocked/,
    );

    Vips::operation_block_set('VipsForeignLoad', 1);
    eval { Vips::Image->new_from_buffer($png, '') };
    like($@, $blocked{buffer}, 'all loaders blocked');
    Vips::operation_block_set('VipsForeignLoad', 0);
    is(Vips::Image->new_from_buffer($png, '')->width, 8, 'loaders unblocked');

    SKIP: {
        skip 'libvips < 8.15.1 does not skip blocked loaders', 1 unless $skips;
        Vips::operation_block_set('VipsForeignLoadPng', 1);
        my $loader = eval { Vips::Operation::_foreign_find_load_buffer($png) } // 'none';
        unlike($loader, qr/Png/, "blocked png loader is skipped (found: $loader)");
        Vips::operation_block_set('VipsForeignLoadPng', 0);
    }

    SKIP: {
        # which loaders are flagged untrusted depends on the libvips version
        my ($vipsload) = grep { $_->[0] eq 'vipsload' } Vips::Operation::_operations();
        skip 'vipsload is not flagged untrusted in this libvips', 2
            unless $vipsload && ($vipsload->[2] & 16);    # VIPS_OPERATION_UNTRUSTED

        require File::Temp;
        my $tmp = File::Temp->new(SUFFIX => '.v');
        $img->write_to_file($tmp->filename);

        Vips::block_untrusted_set(1);
        eval { Vips::Image->new_from_file($tmp->filename) };
        like($@, $blocked{file}, 'untrusted loader blocked');
        Vips::block_untrusted_set(0);
        is(Vips::Image->new_from_file($tmp->filename)->width, 8, 'untrusted loader unblocked');
    }
};

subtest 'get_suffixes and at_least' => sub {
    plan tests => 5;

    my @suffixes = Vips::get_suffixes();
    ok(@suffixes > 0, 'some suffixes (' . scalar(@suffixes) . ')');
    ok(!(grep { !/^\.\w+$/ } @suffixes), 'all look like .ext');
    my %seen;
    ok(!(grep { $seen{$_}++ } @suffixes), 'no repeats');
    is_deeply(\@suffixes, [ sort @suffixes ], 'sorted');

    my ($major, $minor) = Vips::version();
    ok(Vips::at_least($major, $minor) && Vips::at_least(8) && Vips::at_least(8, 14)
        && !Vips::at_least($major + 1) && !Vips::at_least($major, $minor + 1), 'at_least');
};


done_testing();
