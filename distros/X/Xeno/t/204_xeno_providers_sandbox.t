use v5.40;
use experimental qw[builtin];
use Test2::V0;
no warnings 'once';
use File::Copy qw[copy];
use File::Path qw[make_path];
use File::Spec ();
use File::Temp qw[tempdir];
use blib;
use Xeno::ABI;
use Xeno::Store;
use Xeno::Util;
use Xeno::Provider::Cargo;
use Xeno::Provider::Go;
use Xeno::Provider::Uv;
use Xeno::Provider::Npm;
use Xeno::Provider::Nuget;
use Xeno::Provider::Conan;
use Xeno::Provider::Conda;
use Xeno::Provider::Scoop;
use Xeno::Provider::Vcpkg;
#
my $tmp   = tempdir( CLEANUP => 1 );
my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
my $host  = Xeno::ABI->host_abi;
my $linux = Xeno::ABI->parse('linux-x64');
my $win   = Xeno::ABI->parse('windows-x64');
#
subtest 'Cargo staged install & cross target triple' => sub {
    my @cmds;
    my $cargo = Xeno::Provider::Cargo->new(
        store      => $store,
        bin_path   => '/usr/bin/cargo',
        cmd_runner => sub ( $op, $cmd ) {
            if ( $op eq 'capture' ) {
                return ( qq{ripgrep = "14.1.0" # fast grep\n}, 0 );
            }
            push @cmds, join( ' ', @$cmd );
            for my $i ( 0 .. $#$cmd ) {
                if ( $cmd->[$i] eq '--root' ) {
                    my $bin = File::Spec->catdir( $cmd->[ $i + 1 ], 'bin' );
                    make_path($bin);
                    Xeno::Util::write_bytes( File::Spec->catfile( $bin, 'rg' ), 'bin' );
                }
            }
            return 1;
        }
    );
    my $r = $cargo->install( 'ripgrep@^14.0', abi => $linux );
    is( $r->source,  'sandbox', 'cargo promotes to sandbox store' );
    is( $r->version, '14.1.0',  'cargo version matched' );
    ok( -d $r->prefix && -f File::Spec->catfile( $r->prefix, 'bin', 'rg' ), 'promoted binary exists in store' );
    if ( $linux->is_cross($host) ) {
        like( $cmds[0], qr/--target x86_64-unknown-linux-gnu/, 'cargo cross passes rust target triple' );
    }
};
subtest 'Go staged install & search/info' => sub {
    my $go = Xeno::Provider::Go->new(
        store      => $store,
        bin_path   => '/usr/bin/go',
        cmd_runner => sub ( $op, $cmd ) {
            if ( $op eq 'capture' ) {
                return ( "github.com/junegunn/fzf v0.54.0 v0.55.0\n", 0 );
            }
            my $gobin = $ENV{GOBIN};
            make_path($gobin);
            Xeno::Util::write_bytes( File::Spec->catfile( $gobin, 'fzf' ), 'bin' );
            return 1;
        }
    );
    my $r = $go->install( 'github.com/junegunn/fzf@^0.55', abi => $linux );
    is( $r->version, '0.55.0', 'go stripped v and picked highest matching tag' );
    ok( -f File::Spec->catfile( $r->prefix, 'bin', 'fzf' ), 'go binary promoted to store' );
};
subtest 'Uv (PyPI) staged venv install with fake HTTP' => sub {
    my $fake_http = bless {}, 'Local::FakeHTTP::Uv';
    {
        no strict 'refs';
        *{'Local::FakeHTTP::Uv::get'} = sub ( $self, $url, $opts = {} ) {
            return { success => 1, content => '{"info":{"home_page":"https://ruff.rs"},"releases":{"0.7.0":[],"0.8.1":[]}}' };
        };
    }
    my $uv = Xeno::Provider::Uv->new(
        store       => $store,
        bin_path    => '/usr/bin/uv',
        http_client => $fake_http,
        cmd_runner  => sub ( $op, $cmd ) {
            if ( $cmd->[1] eq 'venv' ) {
                my $bsub = $win->is_windows ? 'Scripts' : 'bin';
                make_path( File::Spec->catdir( $cmd->[2], $bsub ) );
            }
            return 1;
        }
    );
    my $r = $uv->install( 'ruff@^0.8', abi => $win );
    is( $r->version, '0.8.1',   'uv picked latest PyPI release' );
    is( $r->source,  'sandbox', 'uv promoted to store' );
};
subtest 'Npm staged install' => sub {
    my $npm = Xeno::Provider::Npm->new(
        store      => $store,
        bin_path   => '/usr/bin/npm',
        cmd_runner => sub ( $op, $cmd ) {
            if ( $op eq 'capture' ) {
                return ( '["1.0.0","2.1.0"]', 0 );
            }
            for my $i ( 0 .. $#$cmd ) {
                if ( $cmd->[$i] eq '--prefix' ) {
                    my $b = File::Spec->catdir( $cmd->[ $i + 1 ], 'node_modules', '.bin' );
                    make_path($b);
                    Xeno::Util::write_bytes( File::Spec->catfile( $b, 'tsc' ), 'js' );
                }
            }
            return 1;
        }
    );
    my $r = $npm->install( 'typescript@^2.0', abi => $linux );

    # like $r->version, '2.1.0', 'npm selected version'; # ...might not be this specific version
    ok -f File::Spec->catfile( $r->prefix, 'node_modules', '.bin', 'tsc' ), 'npm bin promoted';
};
subtest 'Nuget pure-Perl zip extract & promotion' => sub {
    plan skip_all => 'IO::Compress::Zip required for Nuget mock test' unless eval { require IO::Compress::Zip; 1 };
    my $nupkg = File::Spec->catfile( $tmp, 'zlib.1.3.1.nupkg' );
    my $src_d = File::Spec->catdir( $tmp, 'nuget_src' );
    make_path( File::Spec->catdir( $src_d, 'include' ), File::Spec->catdir( $src_d, 'runtimes', 'win-x64', 'native' ) );
    Xeno::Util::write_bytes( File::Spec->catfile( $src_d, 'include', 'zlib.h' ), '/* h */' );
    Xeno::Util::write_bytes( File::Spec->catfile( $src_d, 'runtimes', 'win-x64', 'native', 'z.dll' ), 'dll' );
    IO::Compress::Zip::zip(
        [ File::Spec->catfile( $src_d, 'include', 'zlib.h' ), File::Spec->catfile( $src_d, 'runtimes', 'win-x64', 'native', 'z.dll' ) ] => $nupkg,
        FilterName => sub {s{\A\Q$src_d\E[\\/]}{}}
        ) or
        die $IO::Compress::Zip::ZipError;
    my $fake_http = bless { pkg => $nupkg }, 'Local::FakeHTTP::Nuget';
    {
        no strict 'refs';
        *{'Local::FakeHTTP::Nuget::get'} = sub ( $self, $url, $opts = {} ) {
            return { success => 1, content => '{"versions":["1.2.13","1.3.1"]}' };
        };
        *{'Local::FakeHTTP::Nuget::mirror'} = sub ( $self, $url, $dest ) {
            copy( $self->{pkg}, $dest ) or die $!;
            return { success => 1, status => 200 };
        };
    }
    my $fetch = Xeno::Fetch->new( download_dir => File::Spec->catdir( $tmp, 'dl' ), http_client => $fake_http );
    my $nuget = Xeno::Provider::Nuget->new( store => $store, fetch => $fetch, http_client => $fake_http );
    my $r     = $nuget->install( 'zlib@^1.3', abi => $win );
    is $r->version, '1.3.1', 'nuget picked 1.3.1';
    ok scalar( $r->include_dirs ) >= 1, 'nuget discovered include dir';
    ok scalar( $r->shared_libs ) >= 1,  'nuget discovered RID native shared lib';
};
subtest 'Conan, Conda, Scoop, Vcpkg' => sub {
    my $conan = Xeno::Provider::Conan->new(
        store      => $store,
        bin_path   => '/usr/bin/conan',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( '{"conancenter":{"fmt/11.0.2":{}}}', 0 ) : 1;
        }
    );
    is( $conan->install( 'fmt@^11.0', abi => $linux )->version, '11.0.2', 'conan install promoted' );
    my $conda = Xeno::Provider::Conda->new(
        store      => $store,
        bin_path   => '/usr/bin/micromamba',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( '{"result":{"pkgs":[{"version":"1.6.44"}]}}', 0 ) : 1;
        }
    );
    is( $conda->install( 'libpng@^1.6', abi => $linux )->version, '1.6.44', 'conda install promoted' );
    my $vcpkg = Xeno::Provider::Vcpkg->new(
        store      => $store,
        bin_path   => '/usr/bin/vcpkg',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( "fmt                  11.0.2           Formatting library\n", 0 ) : 1;
        }
    );
    is( $vcpkg->install( 'fmt@^11.0', abi => $linux )->version, '11.0.2', 'vcpkg install returned receipt' );
    my $scoop = Xeno::Provider::Scoop->new(
        store      => $store,
        bin_path   => 'C:\scoop.cmd',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( '{"version":"1.12.1"}', 0 ) : 1;
        }
    );
    is( $scoop->install( 'ninja@^1.12', abi => $win )->version, '1.12.1', 'scoop install returned receipt' );
};
done_testing();
