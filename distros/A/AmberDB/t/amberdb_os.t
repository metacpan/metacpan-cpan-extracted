use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Time::HiRes ();

use AmberDB;
use AmberDB::Base::OS;

my $tmp = tempdir( CLEANUP => 1 );
$tmp =~ s{\\}{/}g;

subtest '1. Platform detection helpers' => sub {
    my $plat = AmberDB::Base::OS::os_platform();
    ok( $plat eq 'windows' || $plat eq 'macos' || $plat eq 'linux', "os_platform returned valid tier: $plat" );

    my $w32  = AmberDB::Base::OS::os_is_win32();
    my $msys = AmberDB::Base::OS::os_is_msys();
    my $sh   = AmberDB::Base::OS::os_is_win_shell();
    my $unix = AmberDB::Base::OS::os_is_unix();

    is( $sh, ( $w32 || $msys ) ? 1 : 0, 'os_is_win_shell matches win32 || msys' );
    is( $unix, ( !$w32 && !$msys ) ? 1 : 0, 'os_is_unix matches !(win32 || msys)' );
    is( AmberDB->os_platform(), $plat, 'class method invocation on AmberDB works' );
};

subtest '2. Filesystem durability (os_sync_handle, os_sync_dir, os_atomic_rename)' => sub {
    my $src = "$tmp/src.dat";
    my $dst = "$tmp/dst.dat";

    open my $fh, '>', $src or die $!;
    binmode($fh);
    print {$fh} "amberdb-os-test\n";
    ok( AmberDB::Base::OS::os_sync_handle($fh), 'os_sync_handle succeeded' );
    close $fh;

    ok( AmberDB::Base::OS::os_sync_dir($tmp), 'os_sync_dir succeeded' );
    ok( AmberDB::Base::OS::os_atomic_rename( $src, $dst ), 'os_atomic_rename moved file' );
    ok( !-e $src && -e $dst, 'source removed and destination exists' );

    # Overwrite destination
    open my $fh2, '>', $src or die $!;
    print {$fh2} "v2\n";
    close $fh2;
    ok( AmberDB::Base::OS::os_atomic_rename( $src, $dst ), 'os_atomic_rename overwrote existing dst' );
    ok( !AmberDB::Base::OS::os_atomic_rename( "$tmp/missing_src", $dst ), 'missing source fails cleanly' );
};

subtest '3. PID locks, O(1) flock liveness, and spawn/stop lifecycle' => sub {
    my $pid_file = "$tmp/daemon.pid";
    is( AmberDB::Base::OS::os_is_pid_locked($pid_file), 0, 'os_is_pid_locked returns 0 when file absent' );

    my $lfh = AmberDB::Base::OS::os_acquire_pid_lock( $pid_file, 'TestAmberDB' );
    ok( $lfh, 'os_acquire_pid_lock returned handle' );
    ok( -s $pid_file, 'PID written to lock file' );

    eval { AmberDB::Base::OS::os_acquire_pid_lock( $pid_file, 'TestAmberDB' ) };
    like( $@, qr/already running/, 'second acquire in same process throws already running' );

    ok( AmberDB::Base::OS::os_release_pid_lock( $pid_file, $lfh ), 'os_release_pid_lock succeeded' );
    is( AmberDB::Base::OS::os_is_pid_locked($pid_file), 0, 'os_is_pid_locked returns 0 after release' );

    # Cross-process flock + spawn + is_pid_alive + stop_process
    my $holder_pl = "$tmp/lock_holder.pl";
    open my $hfh, '>', $holder_pl or die $!;
    print {$hfh} <<'EOF';
use strict;
use warnings;
use lib 'lib';
use AmberDB::Base::OS;
my $fh = AmberDB::Base::OS::os_acquire_pid_lock($ARGV[0], $ARGV[1] || 'Holder');
select(undef, undef, undef, 5);
EOF
    close $hfh;

    my $child_pid = AmberDB::Base::OS::os_spawn_process( [ $^X, $holder_pl, $pid_file, 'Holder' ] );
    ok( $child_pid && $child_pid > 0, "os_spawn_process started child PID=$child_pid" );

    my $locked = 0;
    for ( 1 .. 40 ) {
        if ( AmberDB::Base::OS::os_is_pid_locked($pid_file) ) {
            $locked = 1;
            last;
        }
        Time::HiRes::sleep(0.05);
    }
    is( $locked, 1, 'os_is_pid_locked detects live child flock holder' );
    ok( AmberDB::Base::OS::os_is_pid_alive($child_pid), 'os_is_pid_alive reports spawned child alive' );

    my $stopped = AmberDB::Base::OS::os_stop_process( $child_pid, timeout => 3 );
    ok( $stopped eq 'exited' || $stopped eq 'killed', "os_stop_process stopped child ($stopped)" );
    my $alive = 1;
    my $still_locked = 1;
    for ( 1 .. 40 ) {
        $alive        = AmberDB::Base::OS::os_is_pid_alive($child_pid);
        $still_locked = AmberDB::Base::OS::os_is_pid_locked($pid_file);
        last if !$alive && !$still_locked;
        Time::HiRes::sleep(0.05);
    }
    ok( !$alive, 'child no longer alive after stop' );
    is( $still_locked, 0, 'lock dropped cleanly after child exit' );

    # Safety guards
    eval { AmberDB::Base::OS::os_stop_process($$) };
    like( $@, qr/refusing to signal self/, 'os_stop_process refuses to signal self' );
    eval { AmberDB::Base::OS::os_stop_process(1) };
    like( $@, qr/refusing to signal self/, 'os_stop_process refuses to signal PID 1' );
};

subtest '4. AmberDB->ramdisk_daemon_pid_file & ramdisk_ensure_daemon fast-path' => sub {
    local $ENV{AMBERDB_TEST_RAMDISK} = '0';
    my $db_dir = "$tmp/db_daemon";
    my $adb    = AmberDB->new( path => { dbase_dir => $db_dir } );

    my $pfile = $adb->ramdisk_daemon_pid_file();
    is( $pfile, "$db_dir/lock/amberdb_daemon.pid", 'daemon PID file anchored under get_path(lock, ram)' );

    # Cross-process active lock -> ramdisk_ensure_daemon returns 1 via O(1) probe without spawning
    my $holder_pl = "$tmp/daemon_holder.pl";
    open my $hfh, '>', $holder_pl or die $!;
    print {$hfh} <<'EOF';
use strict;
use warnings;
use lib 'lib';
use AmberDB::Base::OS;
my $fh = AmberDB::Base::OS::os_acquire_pid_lock($ARGV[0], $ARGV[1] || 'Daemon');
select(undef, undef, undef, 5);
EOF
    close $hfh;

    my $dpid = AmberDB::Base::OS::os_spawn_process( [ $^X, $holder_pl, $pfile, 'Daemon' ] );
    for ( 1 .. 40 ) {
        last if AmberDB::Base::OS::os_is_pid_locked($pfile);
        Time::HiRes::sleep(0.05);
    }

    is( $adb->ramdisk_ensure_daemon( force => 1 ), 1, 'ramdisk_ensure_daemon fast-paths to 1 when lock held' );
    AmberDB::Base::OS::os_stop_process( $dpid, timeout => 3 );
};

done_testing();
