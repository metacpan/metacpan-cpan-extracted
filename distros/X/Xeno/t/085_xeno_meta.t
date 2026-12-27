use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno::ABI;
use Xeno::Meta;
use Xeno::Util qw[write_json];
#
subtest 'find_meta and missing x_xeno' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    is Xeno::Meta->find_meta($tmp), undef, 'returns undef when no META.json exists';
    my $meta_path = File::Spec->catfile( $tmp, 'META.json' );
    write_json $meta_path, { name => 'Plain-Dist', version => '1.00' };
    is Xeno::Meta->find_meta($tmp),       $meta_path, 'find_meta locates META.json';
    is Xeno::Meta->from_file($meta_path), undef,      'from_file returns undef when x_xeno absent';
};
subtest 'x_xeno parsing, relative xeno_dir, and target filtering' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $meta_path = File::Spec->catfile( $tmp, 'META.json' );
    write_json $meta_path,
        {
        name    => 'Alien-SDL3',
        version => '0.01',
        x_xeno  => {
            schema_version => 1,
            xeno_dir       => 'xenofiles',
            requires       => [
                'dist::libsdl3@^3.4',
                { spec => 'wayland@>=1.20', when => { plat  => 'linux' } },
                { spec => 'winlibs@1.0',    when => { plat  => 'windows', linkage => 'static' } },
                { spec => 'crosshelper',    when => { cross => true } }
            ],
            requires_tool => [ 'cmake@>=3.25', { spec => 'ninja', when => { plat => [ 'windows', 'linux' ] } } ]
        }
        };
    my $meta = Xeno::Meta->from_file($meta_path);
    isa_ok $meta, 'Xeno::Meta';
    is $meta->xeno_dir, File::Spec->catdir( $tmp, 'xenofiles' ), 'relative xeno_dir resolved against META.json directory';
    my $host    = Xeno::ABI->parse('linux-x64-gnu');
    my $lin_arm = Xeno::ABI->parse('linux-a64-gnu');
    my $win_st  = Xeno::ABI->parse('windows-x64-msvc-msvc-static');
    my $mac_arm = Xeno::ABI->parse('macosx-a64');

    # Native linux
    my $r_lin = $meta->resolve_specs( $host, host_abi => $host );
    is [ map {"$_"} $r_lin->{requires}->@* ],      [ 'dist::libsdl3@^3.4', 'wayland@>=1.20' ], 'native linux matches wayland, skips cross/windows';
    is [ map {"$_"} $r_lin->{requires_tool}->@* ], [ 'cmake@>=3.25',       'ninja' ],          'native linux includes ninja';

    # Cross linux-a64 from linux-x64
    my $r_cross = $meta->resolve_specs( $lin_arm, host_abi => $host );
    is [ map {"$_"} $r_cross->{requires}->@* ], [ 'dist::libsdl3@^3.4', 'wayland@>=1.20', 'crosshelper' ], 'cross target includes crosshelper';

    # Windows static
    my $r_win = $meta->resolve_specs( $win_st, host_abi => $host );
    is [ map {"$_"} $r_win->{requires}->@* ], [ 'dist::libsdl3@^3.4', 'winlibs@1.0', 'crosshelper' ], 'windows static matches winlibs';

    # macOS
    my $r_mac = $meta->resolve_specs( $mac_arm, host_abi => $mac_arm );
    is [ map {"$_"} $r_mac->{requires}->@* ],      ['dist::libsdl3@^3.4'], 'macosx excludes linux/windows/cross';
    is [ map {"$_"} $r_mac->{requires_tool}->@* ], ['cmake@>=3.25'],       'macosx excludes ninja rule';
};
#
done_testing;
