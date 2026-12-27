use v5.40;
use experimental qw[builtin];
use Test2::V0;
use File::Temp qw[tempdir];
use blib;
use Xeno::ABI;
use Xeno::Store;
use Xeno::Provider::Apt;
use Xeno::Provider::Apk;
use Xeno::Provider::Brew;
use Xeno::Provider::Dnf;
use Xeno::Provider::Yum;
use Xeno::Provider::Pacman;
use Xeno::Provider::Pkg;
use Xeno::Provider::Winget;
use Xeno::Provider::Zypper;
use Xeno::Provider::Nix;
#
my $tmp         = tempdir( CLEANUP => 1 );
my $store       = Xeno::Store->new( root_dir => $tmp );
my $linux_abi   = Xeno::ABI->parse('linux-x64');
my $darwin_abi  = Xeno::ABI->parse('macosx-a64');
my $win_abi     = Xeno::ABI->parse('windows-x64');
my $freebsd_abi = Xeno::ABI->parse('freebsd-x64');
#
subtest 'Apt info, version match/mismatch, and install' => sub {
    my @ran;
    my $apt = Xeno::Provider::Apt->new(
        store      => $store,
        bin_path   => '/usr/bin/apt-fake',
        cmd_runner => sub ( $op, $cmd ) {
            if ( $op eq 'capture' ) {
                return ( "Package: zlib1g-dev\nVersion: 1:1.3.1+dfsg-2ubuntu1\n", 0 );
            }
            push @ran, join( ' ', @$cmd );
            return 1;
        }
    );
    ok( $apt->is_system_mutating,                                    'apt is system-mutating' );
    ok( !$apt->supports_cross,                                       'apt does not support cross' );
    ok( $apt->supports_os('linux') && !$apt->supports_os('windows'), 'OS filter' );
    my $r = $apt->info( 'zlib1g-dev@^1.3', abi => $linux_abi );
    ok( defined $r, 'apt info matched distro-normalized ^1.3' );
    is( $r->version,                                         '1:1.3.1+dfsg-2ubuntu1', 'preserves raw distro version' );
    is( $r->source,                                          'system',                'source is system' );
    is( $apt->info( 'zlib1g-dev@>=2.0', abi => $linux_abi ), undef,                   'rejects incompatible version' );
    is( $apt->info( 'zlib1g-dev', abi => $win_abi ),         undef,                   'rejects unsupported target OS' );
    my $inst = $apt->install( 'zlib1g-dev@^1.3', abi => $linux_abi );
    is( $inst->provider, 'apt', 'install returns receipt' );
    like( $ran[0], qr/install -y zlib1g-dev/, 'apt install command invoked' );
};
subtest 'Pacman -Q / -Si fallback and regex safety' => sub {
    my $pacman = Xeno::Provider::Pacman->new(
        store      => $store,
        bin_path   => '/usr/bin/pacman-fake',
        cmd_runner => sub ( $op, $cmd ) {
            my $s = join( ' ', @$cmd );
            return ( '',                                     1 ) if $s =~ /-Q/;
            return ( "Name : libfoo++\nVersion : 2.4.1-3\n", 0 ) if $s =~ /-Si/;
            return 1;
        }
    );
    my $r = $pacman->info( 'libfoo++@^2.4', abi => $linux_abi );
    ok( defined $r, 'pacman falls back from -Q to -Si and matches regex-meta pkg name' );
    is( $r->version, '2.4.1-3', 'pacman version captured' );
};
subtest 'Brew JSON info and search' => sub {
    my $brew = Xeno::Provider::Brew->new(
        store      => $store,
        bin_path   => '/opt/homebrew/bin/brew',
        cmd_runner => sub ( $op, $cmd ) {
            my $s = join( ' ', @$cmd );
            if ( $s =~ /info --json=v2/ ) {
                return ( '{"formulae":[{"versions":{"stable":"8.9.1"}}]}', 0 );
            }
            if ( $s =~ /search/ ) {
                return ( qq{curl = "8.9.1" # HTTP tool\n}, 0 );
            }
            return 1;
        }
    );
    my $r = $brew->info( 'curl@^8.0', abi => $darwin_abi );
    ok( defined $r && $r->version eq '8.9.1', 'brew JSON info parsed' );
    my @hits = $brew->search('curl');
    is( scalar(@hits),      1,      'brew search parsed 1 hit' );
    is( $hits[0]{provider}, 'brew', 'brew search provider' );
};
subtest 'Dnf, Yum, Apk, Zypper' => sub {
    my $dnf = Xeno::Provider::Dnf->new(
        store      => $store,
        bin_path   => '/usr/bin/dnf',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( "Version     : 3.2.1\nRelease     : 4.fc40\n", 0 ) : 1;
        }
    );
    is( $dnf->info( 'openssl@^3.2', abi => $linux_abi )->version, '3.2.1-4.fc40', 'dnf combines Version-Release' );
    my $yum = Xeno::Provider::Yum->new(
        store      => $store,
        bin_path   => '/usr/bin/yum',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( "Version : 1.2.3\n", 0 ) : 1;
        }
    );
    is( $yum->id,                                        'yum',   'yum id' );
    is( $yum->info( 'foo', abi => $linux_abi )->version, '1.2.3', 'yum info' );
    my $apk = Xeno::Provider::Apk->new(
        store      => $store,
        bin_path   => '/sbin/apk',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( "zlib-dev-1.3.1-r0 description\n", 0 ) : 1;
        }
    );
    is( $apk->info( 'zlib-dev@^1.3', abi => $linux_abi )->version, '1.3.1-r0', 'apk info parsed' );
    my $zypper = Xeno::Provider::Zypper->new(
        store      => $store,
        bin_path   => '/usr/bin/zypper',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( "Version        : 1.6.44-1.2\n", 0 ) : 1;
        }
    );
    is( $zypper->info( 'libpng@^1.6', abi => $linux_abi )->version, '1.6.44-1.2', 'zypper info parsed' );
};
subtest 'Pkg (FreeBSD) and Winget (Windows)' => sub {
    my $pkg = Xeno::Provider::Pkg->new(
        store      => $store,
        bin_path   => '/usr/sbin/pkg',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( "1.3.1_2,1|https://zlib.net\n", 0 ) : 1;
        }
    );
    my $pr = $pkg->info( 'zlib@^1.3', abi => $freebsd_abi );
    ok( defined $pr, 'pkg strips PORTEPOCH/PORTREVISION when matching ^1.3' );
    is( $pr->env->{XENO_HOMEPAGE}, 'https://zlib.net', 'pkg captured homepage' );
    my $winget = Xeno::Provider::Winget->new(
        store      => $store,
        bin_path   => 'C:\winget.exe',
        cmd_runner => sub ( $op, $cmd ) {
            $op eq 'capture' ? ( "Found Git\r\nVersion: 2.47.1\r\nHomepage: https://git-scm.com\r\n", 0 ) : 1;
        }
    );
    my $wr = $winget->info( 'Git.Git@^2.40', abi => $win_abi );
    ok( defined $wr && $wr->version eq '2.47.1', 'winget parsed CRLF output' );
    is( $wr->kind, 'binary', 'winget receipt kind is binary' );
};
subtest 'Nix info and install' => sub {
    my $nix = Xeno::Provider::Nix->new(
        store      => $store,
        bin_path   => '/nix/var/nix/profiles/default/bin/nix',
        cmd_runner => sub ( $op, $cmd ) {
            my $s = join( ' ', @$cmd );
            return ( '{"legacyPackages.x86_64-linux.ripgrep":{"pname":"ripgrep","version":"14.1.0"}}', 0 ) if $s =~ /search/;
            return ( "$tmp/nix-store-rg\n",                                                            0 ) if $s =~ /build/;
            return ( '',                                                                               1 );
        }
    );
    my $nr = $nix->install( 'ripgrep@^14.0', abi => $linux_abi );
    is( $nr->source,  'sandbox', 'nix installs into sandbox' );
    is( $nr->version, '14.1.0',  'nix version matched' );
};
done_testing();
