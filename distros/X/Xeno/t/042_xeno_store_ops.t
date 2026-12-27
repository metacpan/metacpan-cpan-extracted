#!/usr/bin/env perl
use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Archive::Tar ();
use Xeno::ABI;
use Xeno::Receipt;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_bytes];
#
sub make_slot ( $store, $abi, $name = 'zlib', $ver = '1.3.1' ) {
    my $dig  = $store->compute_digest( name => $name, version => $ver, abi => $abi );
    my $work = $store->prepare_work($dig);
    my $inc  = File::Spec->catdir( $work->{stage}, 'include' );
    my $lib  = File::Spec->catdir( $work->{stage}, 'lib' );
    ensure_dir($inc);
    ensure_dir($lib);
    write_bytes File::Spec->catfile( $inc, 'zlib.h' ), "/* zlib */\n";
    write_bytes File::Spec->catfile( $lib, 'libz.a' ), 'Z' x 32;
    my $r = Xeno::Receipt->new(
        name         => $name,
        version      => $ver,
        abi_key      => $abi->abi_key,
        digest       => $dig,
        include_dirs => [$inc],
        lib_dirs     => [$lib],
        cflags       => ["-I$inc"],
        libs         => ['z']
    );
    return $store->promote( $work->{stage}, $r );
}
#
subtest 'export_slot tarball and import_slot relocation' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    my $abi = Xeno::ABI->parse('linux-x64-gnu');
    my $s1  = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store_a' ) );
    my $r1  = make_slot( $s1, $abi );
    my $tgz = File::Spec->catfile( $tmp, 'zlib-bundle.tar.gz' );
    is $s1->export_slot( 'zlib', $tgz ), $tgz, 'export returns archive path';
    ok -f $tgz, 'export archive written';
    my $tar = Archive::Tar->new;
    ok $tar->read($tgz), 'export archive is a readable tarball';
    ok( ( grep { $_->full_path eq '.xeno/receipt.json' } $tar->get_files ), 'archive contains relocatable receipt' );
    ok( ( grep { $_->full_path eq 'include/zlib.h' } $tar->get_files ),     'archive contains payload' );
    my $s2 = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store_b' ) );
    my $r2 = $s2->import_slot($tgz);
    isa_ok $r2, 'Xeno::Receipt';
    is $r2->name, 'zlib', 'imported receipt keeps name';
    like $r2->prefix, qr/\Q@{[ File::Spec->catdir( $tmp, 'store_b' ) ]}\E/, 'imported prefix is rebased under new store';
    ok -f File::Spec->catfile( ( $r2->include_dirs )[0], 'zlib.h' ), 'imported payload is relocated and present';
    is scalar( grep { $_->{digest} eq $r2->digest } $s2->list_roots ), 1, 'import pins root by default';
    my $again = $s2->import_slot($tgz);
    is $again->prefix, $r2->prefix, 're-import without --force returns existing slot';
    ok -d $r2->prefix, 'existing slot preserved';
};
subtest 'directory export and forced import' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    my $abi = Xeno::ABI->parse('linux-x64-gnu');
    my $s1  = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store_a' ) );
    make_slot( $s1, $abi );
    my $dir = File::Spec->catdir( $tmp, 'bundle' );
    is $s1->export_slot( 'zlib', $dir ), File::Spec->canonpath($dir), 'directory export returns destination';
    ok -f File::Spec->catfile( $dir, '.xeno', 'receipt.json' ), 'directory export contains receipt';
    my $s2 = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store_b' ) );
    my $r  = $s2->import_slot( $dir, pin => false );
    is $r->name,                  'zlib', 'directory import works';
    is scalar( $s2->list_roots ), 0,      'pin => false skips root pinning';
};
subtest 'scan_packages reports healthy and broken slots' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    my $abi = Xeno::ABI->parse('linux-x64-gnu');
    my $s   = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $r   = make_slot( $s, $abi );
    my @all = $s->scan_packages;
    is scalar(@all),                      1,    'one installed slot scanned';
    is $all[0]{status},                   'ok', 'healthy slot is ok';
    is join( '|', $all[0]{missing}->@* ), '',   'healthy slot has no missing paths';
    unlink File::Spec->catfile( ( $r->include_dirs )[0], 'zlib.h' );
    rmdir( ( $r->include_dirs )[0] );
    my @broken = $s->scan_packages('z*');
    is scalar(@broken),    1,        'glob pattern matches slot';
    is $broken[0]{status}, 'broken', 'missing include dir is reported broken';
    like join( ';', $broken[0]{missing}->@* ), qr/include_dir/, 'missing path detail lists include_dir';
    is scalar( $s->scan_packages('nomatch') ), 0, 'non-matching pattern yields nothing';
};
subtest 'clean_cache removes downloads/raw/repos' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    local $ENV{XENO_CACHE} = File::Spec->catdir( $tmp, 'cache' );
    my $s = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    for my $sub (qw[downloads raw repos]) {
        my $d = File::Spec->catdir( $ENV{XENO_CACHE}, $sub, 'nested' );
        ensure_dir($d);
        write_bytes File::Spec->catfile( $d, 'f.bin' ), 'x' x 100;
    }
    my $dry = $s->clean_cache( dry_run => true );
    ok $dry->{freed_bytes} >= 300,                             'dry-run accounts for cache bytes';
    ok -d File::Spec->catdir( $ENV{XENO_CACHE}, 'downloads' ), 'dry-run keeps cache directories';
    my $res = $s->clean_cache;
    ok $res->{freed_bytes} >= 300, 'clean reports freed bytes';
    ok !-d File::Spec->catdir( $ENV{XENO_CACHE}, 'downloads' ), 'downloads cache removed';
    ok !-d File::Spec->catdir( $ENV{XENO_CACHE}, 'raw' ),       'raw cache removed';
    ok !-d File::Spec->catdir( $ENV{XENO_CACHE}, 'repos' ),     'repo cache removed';
};
subtest 'prune_work removes stale build directories' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    my $s   = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $w   = $s->prepare_work( 'ab' x 32 );
    write_bytes File::Spec->catfile( $w->{src}, 'x.c' ), 'int x;' x 20;
    my $dry = $s->prune_work( dry_run => true );
    is scalar( $dry->{removed}->@* ), 1, 'dry-run finds work dir';
    ok -d $w->{root}, 'dry-run keeps work dir';
    my $res = $s->prune_work;
    is scalar( $res->{removed}->@* ), 1, 'prune removes work dir';
    ok !-d $w->{root},          'work dir gone';
    ok $res->{freed_bytes} > 0, 'prune reports freed bytes';
};
#
done_testing;
