use v5.40;
use experimental qw[builtin];
use Test2::V0;
use File::Path qw[make_path];
use File::Spec ();
use File::Temp qw[tempdir];
use lib 'lib';
use Xeno::ABI;
use Xeno::Build;
use Xeno::Build::Context;
use Xeno::Receipt;
use Xeno::Tool::Cmake;
use Xeno::Tool::Make;
use Xeno::Util ();
#
my $tmp     = tempdir( CLEANUP => 1 );
my $host    = Xeno::ABI->host_abi;
my $bin_dir = File::Spec->catdir( $tmp, 'sandbox_cmake', 'bin' );
make_path($bin_dir);
#
my $exe_name = $host->is_windows ? 'cmake.exe' : 'cmake';
my $fake_exe = File::Spec->catfile( $bin_dir, $exe_name );
Xeno::Util::write_bytes( $fake_exe, 'fake' );
chmod 0755, $fake_exe unless $host->is_windows;
#
my $cmake_tool = Xeno::Receipt->new(
    name     => 'cmake',
    version  => '4.5.1',
    kind     => 'binary',
    source   => 'sandbox',
    abi_key  => $host->abi_key('binary'),
    bin_dirs => [$bin_dir]
);
#
my @cmds;
my $ctx = Xeno::Build::Context->new(
    abi        => $host,
    host_abi   => $host,
    name       => 'demo',
    version    => '1.0.0',
    src_dir    => File::Spec->catdir( $tmp, 'src' ),
    build_dir  => File::Spec->catdir( $tmp, 'bld' ),
    stage_dir  => File::Spec->catdir( $tmp, 'stage' ),
    tools      => [$cmake_tool],
    env        => { PATH => '' },
    cmd_runner => sub ( $cmd, %opts ) { push @cmds, $cmd; return 1 }
);
#
is( $ctx->tool_bin('cmake'), $fake_exe, 'tool_bin resolves sandboxed cmake from tool receipt bin_dirs even with empty PATH' );
#
$ctx->run_tool( 'cmake', '--version' );
is( $cmds[-1], [ $fake_exe, '--version' ], 'run_tool invokes resolved tool binary' );
#
@cmds = ();
Xeno::Tool::Cmake->new->run_all( $ctx, ['-DFOO=ON'] );
is( scalar(@cmds), 3,         'Tool::Cmake ran configure, build, install' );
is( $cmds[0][0],   $fake_exe, 'Tool::Cmake used sandboxed cmake binary' );
ok( scalar( grep { $_ eq '-DFOO=ON' } @{ $cmds[0] } ), 'Tool::Cmake forwarded driver_args' );
#
@cmds = ();
my $b = Xeno::Build->new( cmd_runner => sub ( $cmd, %opts ) { push @cmds, $cmd; return 1 } );
$b->run_driver( 'make', $ctx, ['TARGET=all'] );
is( scalar(@cmds), 2, 'Build->run_driver(make) delegated to Tool::Make (build + install)' );
ok( scalar( grep { $_ eq 'TARGET=all' } @{ $cmds[0] } ), 'Tool::Make forwarded config args' );
#
done_testing();
