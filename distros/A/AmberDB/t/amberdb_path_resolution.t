#!/usr/bin/perl

# t/amberdb_path_resolution.t - Constructor dbase_dir & .amberdb_<databaseid> resolution
# Verifies:
#   - connect => { database => $id } resolves to full "<cwd>/.amberdb_$id" (never $HOME)
#   - relative paths (./dbstore, ./.amberdb, ./a/../b) resolve to full paths
#   - same relative path in two different directories yields distinct full paths & RAM-disk keys
#   - explicit dbase_dir + database uses explicit dbase_dir directly and keeps database id
#   - no-arg AmberDB->new() stays '.' without creating directories
#   - invalid database ids are rejected

use 5.016000;
use strict;
use warnings;
use Test::More;
use Cwd qw(getcwd abs_path);
use File::Temp qw(tempdir);
use File::Path qw(make_path);

use lib 'lib';
use AmberDB;

delete local $ENV{AMBERDB_TEST_RAMDISK};

my $orig_cwd = getcwd();
$orig_cwd =~ s{\\}{/}g;
my $root     = tempdir( CLEANUP => 1 );
$root =~ s{\\}{/}g;
my $app1     = "$root/app1";
my $app2     = "$root/app2";
my $shm      = "$root/shm";
make_path( $app1, $app2, $shm );

sub _norm_path { my $p = shift; $p =~ s{\\}{/}g if defined $p; return $p; }

subtest 'database only -> full <cwd>/.amberdb_<id> (never $HOME)' => sub {
    chdir $app1 or die $!;
    my $fake_home = "$root/fake_home";
    local $ENV{HOME}        = $fake_home;
    local $ENV{USERPROFILE} = $fake_home;

    my $adb = AmberDB->new(
        connect => { database => 'eticaretim' },
        cfg     => { no_mkdir => 1 },
    );
    is( _norm_path( $adb->path('dbase_dir') ), _norm_path( abs_path($app1) ) . '/.amberdb_eticaretim', 'resolved under cwd as .amberdb_eticaretim' );
    ok( !-e $fake_home, 'HOME was not used or created' );
    is( $adb->connect('database'), 'eticaretim', 'database id preserved' );

    my $adb_demo = AmberDB->new(
        database => 'eticaretim_demo',
        cfg      => { no_mkdir => 1 },
    );
    is( _norm_path( $adb_demo->path('dbase_dir') ), _norm_path( abs_path($app1) ) . '/.amberdb_eticaretim_demo', 'top-level database alias creates sibling .amberdb_<id>' );
    isnt( $adb->path('dbase_dir'), $adb_demo->path('dbase_dir'), 'two database ids under same dir are isolated' );

    chdir $orig_cwd or die $!;
};

subtest 'Relative paths become full paths; distinct cwds yield distinct RAM-disk keys' => sub {
    chdir $app1 or die $!;
    my $a1 = AmberDB->new( path => { dbase_dir => './dbstore' }, cfg => { no_mkdir => 1 } );
    is( _norm_path( $a1->path('dbase_dir') ), _norm_path( abs_path($app1) ) . '/dbstore', './dbstore expanded in app1' );
    my $r1 = $a1->ramdisk_setup( ramdisk_base => $shm )->{ramdisk_dir};

    my $a1_dot = AmberDB->new( path => { dbase_dir => './.amberdb' }, cfg => { no_mkdir => 1 } );
    is( _norm_path( $a1_dot->path('dbase_dir') ), _norm_path( abs_path($app1) ) . '/.amberdb', './.amberdb expanded in app1' );

    chdir $app2 or die $!;
    my $a2 = AmberDB->new( path => { dbase_dir => './dbstore' }, cfg => { no_mkdir => 1 } );
    is( _norm_path( $a2->path('dbase_dir') ), _norm_path( abs_path($app2) ) . '/dbstore', './dbstore expanded in app2' );
    my $r2 = $a2->ramdisk_setup( ramdisk_base => $shm )->{ramdisk_dir};

    isnt( $a1->path('dbase_dir'), $a2->path('dbase_dir'), 'same relative ./dbstore in two dirs has distinct full paths' );
    isnt( $r1, $r2, 'same relative ./dbstore in two dirs gets distinct RAM-disk keys' );

    # Dot-dot collapsing and set_datadir
    $a2->set_datadir('./sub/../custom_db');
    is( _norm_path( $a2->path('dbase_dir') ), _norm_path( abs_path($app2) ) . '/custom_db', 'set_datadir collapses ./ and ../ into full path' );

    chdir $orig_cwd or die $!;
};

subtest 'Both dbase_dir and database -> uses dbase_dir directly' => sub {
    chdir $app1 or die $!;
    my $adb = AmberDB->new(
        connect => { database => 'eticaretim' },
        path    => { dbase_dir => './foobar' },
        cfg     => { no_mkdir => 1 },
    );
    is( _norm_path( $adb->path('dbase_dir') ), _norm_path( abs_path($app1) ) . '/foobar', 'explicit dbase_dir used directly' );
    is( $adb->connect('database'), 'eticaretim', 'database id preserved' );
    chdir $orig_cwd or die $!;
};

subtest 'No-arg new() and srv inheritance' => sub {
    chdir $app2 or die $!;
    my $def = AmberDB->new();
    is( $def->path('dbase_dir'), '.', 'no-arg new() keeps dbase_dir as "."' );
    ok( !-d "$app2/table", 'no-arg new() does not create directories in cwd' );

    my $master = AmberDB->new(
        connect => { database => 'shop' },
        cfg     => { no_mkdir => 1 },
    );
    my $child = AmberDB->new( srv => $master, cfg => { no_mkdir => 1 } );
    is( $child->path('dbase_dir'), $master->path('dbase_dir'), 'srv child inherits master dbase_dir' );
    chdir $orig_cwd or die $!;
};

subtest 'Invalid database ids rejected' => sub {
    use utf8;
    for my $bad ( '../escape', 'a/b', 'a\\b', '.hidden', 'foo..bar', 'bad space', 'my-db', 'my.db', 'mağaza', 'şirket_1' ) {
        eval { AmberDB->new( connect => { database => $bad }, cfg => { no_mkdir => 1 } ) };
        like( $@, qr/\[AMBERDB_PATH_ERROR\]/, "rejected invalid database id" );
        eval { AmberDB->new( connect => { database => $bad }, path => { dbase_dir => "$app1/explicit" }, cfg => { no_mkdir => 1 } ) };
        like( $@, qr/\[AMBERDB_PATH_ERROR\]/, "rejected invalid database id even with explicit dbase_dir" );
    }
};

subtest 'get_path() instance & pre-new() class contract (disk/ram fallback)' => sub {
    chdir $app1 or die $!;

    my $fresh_db = "$root/fresh_uninitialized_db";

    # 1. Pre-new() class calls with AMBERDB_TEST_RAMDISK=0 (unmounted -> fallback to disk)
    {
        local $ENV{AMBERDB_TEST_RAMDISK} = '0';
        my $cls_root = AmberDB->get_path( { dbase_dir => $fresh_db } );
        is( $cls_root, $root =~ s{\\}{/}r . "/fresh_uninitialized_db", 'class get_path default type=disk resolves full dbase_dir' );
        is( AmberDB->get_path( 'queue', { dbase_dir => $fresh_db } ), "$cls_root/queue", 'class get_path("queue") returns disk subpath' );
        is( AmberDB->get_path( 'lock', { type => 'ram', dbase_dir => $fresh_db } ), "$cls_root/lock", 'class get_path("lock", { type => "ram" }) falls back to disk when unmounted' );
        is( _norm_path( AmberDB->get_path( 'queue', { database => 'shop1' } ) ), _norm_path( abs_path($app1) ) . '/.amberdb_shop1/queue', 'class get_path resolves database => shop1 under cwd' );
        ok( !-e $fresh_db, 'class get_path is read-only and did not create dbase_dir' );
    }

    # 2. Pre-new() class call vs post-new() instance call with RAM-disk mounted
    {
        local $ENV{AMBERDB_TEST_RAMDISK} = '1';
        my @shm_before = glob("$shm/amberdb_*");
        my $pre_lock = AmberDB->get_path( 'lock', { type => 'ram', dbase_dir => $fresh_db, ramdisk_base => $shm } );
        like( $pre_lock, qr{/amberdb_[0-9a-f]{12}/lock\z}, 'pre-new() get_path(ram) resolves deterministic amberdb_<12hex>/lock' );
        ok( !-e $fresh_db, 'pre-new() get_path(ram) did not create dbase_dir' );
        my @shm_after = glob("$shm/amberdb_*");
        is( scalar(@shm_after), scalar(@shm_before), 'pre-new() get_path(ram) did not create RAM-disk dirs or .origin' );

        make_path($fresh_db);
        my $adb = AmberDB->new(
            path => { dbase_dir => $fresh_db },
            cfg  => { no_mkdir  => 1 },
        );
        my $info = $adb->ramdisk_setup( ramdisk_base => $shm );
        ok( $info->{is_mounted}, 'instance ramdisk_setup mounted' );
        is( $adb->get_path(), $adb->path('dbase_dir'), 'instance get_path() returns dbase_dir' );
        is( $adb->get_path('queue'), $adb->path('dbase_dir') . '/queue', 'instance get_path("queue") returns disk/queue' );
        is( $adb->get_path( 'lock', { type => 'ram' } ), $pre_lock, 'instance get_path("lock", { type => "ram" }) matches pre-new() class resolution byte-for-byte' );
        is( $adb->get_path( { type => 'ram' } ), $info->{ramdisk_dir}, 'instance get_path({ type => "ram" }) returns ramdisk_dir root' );
    }

    # 3. Instance fallback when RAM-disk is unmounted
    {
        local $ENV{AMBERDB_TEST_RAMDISK} = '0';
        my $unmounted = AmberDB->new(
            path => { dbase_dir => "$root/unmounted_db" },
            cfg  => { no_mkdir  => 1 },
        );
        is( _norm_path( $unmounted->get_path( 'lock', { type => 'ram' } ) ), "$root/unmounted_db/lock", 'instance get_path(ram) falls back to disk when unmounted' );
    }

    # 4. Validation guards (type, single ASCII directory name, database id)
    eval { AmberDB->get_path( 'lock', { type => 'cloud', dbase_dir => $fresh_db } ) };
    like( $@, qr/\[AMBERDB_PATH_ERROR\]/, 'invalid get_path type croaks' );
    {
        use utf8;
        for my $bad_dir ( 'a/b', 'a\\b', '../etc', '.', '..', 'my dir', 'özel' ) {
            eval { AmberDB->get_path( $bad_dir, { dbase_dir => $fresh_db } ) };
            like( $@, qr/\[AMBERDB_PATH_ERROR\]/, 'non-ASCII or multi-segment directory name rejected' );
        }
    }
    eval { AmberDB->get_path( 'queue', { database => '../bad' } ) };
    like( $@, qr/\[AMBERDB_PATH_ERROR\]/, 'invalid database id in get_path croaks' );

    # 5. make => 1 creates target directory on demand (without creating when omitted)
    {
        my $make_db = "$root/make_opt_db";
        local $ENV{AMBERDB_TEST_RAMDISK} = '1';
        my $q_ro = AmberDB->get_path( 'queue', { type => 'disk', dbase_dir => $make_db } );
        ok( !-d $q_ro, 'get_path without make => 1 does not create disk directory' );

        my $q_made = AmberDB->get_path( 'queue', { type => 'disk', dbase_dir => $make_db, make => 1 } );
        is( $q_made, $q_ro, 'make => 1 returns identical disk path' );
        ok( -d $q_made, 'make => 1 created disk queue directory' );

        my $r_made = AmberDB->get_path( 'worker_lock', { type => 'ram', dbase_dir => $make_db, ramdisk_base => $shm, make => 1 } );
        ok( -d $r_made, 'make => 1 created RAM-disk worker_lock directory' );
    }

    chdir $orig_cwd or die $!;
};

done_testing();
