use v5.40;
use experimental qw[builtin];
use Test2::V0;
use File::Path qw[make_path];
use File::Spec ();
use File::Temp qw[tempdir];
use blib;
use Xeno;
use Xeno::ABI;
use Xeno::Provider::Apt;
use Xeno::Provider::Cargo;
use Xeno::Repo;
use Xeno::Resolver;
use Xeno::Store;
use Xeno::Util;
#
my $tmp       = tempdir( CLEANUP => 1 );
my $store     = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
my $local_rec = File::Spec->catdir( $tmp, 'xenofiles' );
make_path($local_rec);
Xeno::Util::write_text( File::Spec->catfile( $local_rec, 'demo.pl' ), <<~'REC' );
        use v5.40;
        use Xeno::Recipe;
        name 'demo';
        description 'Demo xenofile';
        add_version '1.0.0' => {};
        REC
my $linux_abi = Xeno::ABI->parse('linux-x64');
my $win_abi   = Xeno::ABI->parse('windows-x64');
#
subtest 'Cross-target rejection for system-mutating providers' => sub {
    my $res = Xeno::Resolver->new( store => $store, target_abi => $linux_abi, host_abi => $win_abi, repo_dir => '', no_system => true );
    like dies { $res->plan('apt::zlib1g-dev') }, qr/cannot be used for cross-target/i, 'Resolver rejects system-mutating apt:: on cross target';
    like dies { $res->plan('winget::Git.Git') }, qr/cannot be used for cross-target/i, 'Resolver rejects system-mutating winget:: on cross target';
};
subtest 'End-to-end Xeno->install dispatch with injected provider' => sub {
    my $apt = Xeno::Provider::Apt->new(
        store      => $store,
        bin_path   => '/usr/bin/apt-fake',
        cmd_runner => sub ( $op, $cmd ) { $op eq 'capture' ? ( "Version: 1.3.1-1\n", 0 ) : 1 }
    );
    my $cargo = Xeno::Provider::Cargo->new(
        store      => $store,
        bin_path   => '/usr/bin/cargo',
        cmd_runner => sub ( $op, $cmd ) {
            return ( qq{bat = "0.24.0" # cat clone\n}, 0 ) if $op eq 'capture';
            for my $i ( 0 .. $#$cmd ) {
                if ( $cmd->[$i] eq '--root' ) {
                    my $b = File::Spec->catdir( $cmd->[ $i + 1 ], 'bin' );
                    make_path($b);
                    Xeno::Util::write_bytes( File::Spec->catfile( $b, 'bat' ), 'bin' );
                }
            }
            return 1;
        }
    );
    my $res = Xeno::Resolver->new(
        store         => $store,
        target_abi    => $linux_abi,
        host_abi      => $linux_abi,
        repo_dir      => '',
        no_system     => true,
        providers_map => { apt => $apt, cargo => $cargo }
    );
    my $plan = $res->plan('apt::zlib1g-dev@^1.3');
    is $plan->{nodes}{ $plan->{roots}[0] }{action}, 'provider_install', 'apt:: plans provider_install on matching host';
    my $build = Xeno::Build->new(
        store              => $store,
        provider_installer => sub ( $node, $deps, $tools ) {
            return $res->get_provider( $node->{provider} )->install( $node->{spec}, abi => $node->{abi} );
        }
    );
    my $built = $build->build_plan($plan);
    is $built->{roots}[0]->provider, 'apt',    'apt:: dispatch returned apt receipt';
    is $built->{roots}[0]->source,   'system', 'apt:: receipt source is system';
    my $cplan  = $res->plan('cargo::bat@^0.24');
    my $cbuilt = $build->build_plan($cplan);
    is $cbuilt->{roots}[0]->provider, 'cargo',   'cargo:: dispatch returned cargo receipt';
    is $cbuilt->{roots}[0]->source,   'sandbox', 'cargo:: receipt promoted to sandbox store';
};
subtest 'Cross-provider search aggregation' => sub {
    my $fake_cargo = Xeno::Provider::Cargo->new(
        store      => $store,
        bin_path   => '/usr/bin/cargo',
        cmd_runner => sub ( $op, $cmd ) {
            return ( qq{ripgrep = "14.1.0" # fast grep\n}, 0 );
        }
    );
    my $repo
        = Xeno::Repo->new( cache_dir => File::Spec->catdir( $tmp, 'cache' ), local_dirs => [$local_rec], repos => [], use_default_paths => false );
    my $res = Xeno::Resolver->new( store => $store, repo => $repo, fallback_providers => ['cargo'], providers_map => { cargo => $fake_cargo } );
    my @local_hits = $res->search('demo');
    is $local_hits[0]{results}[0]{name},     'demo', 'unqualified search finds local xenofile';
    is $local_hits[0]{results}[0]{provider}, 'xeno', 'local xenofile provider is xenofile';
    my @agg_hits = $res->search( 'ripgrep', all => true );
    is $agg_hits[0]{results}[0]{name},     'ripgrep', 'fallback search aggregates cargo results';
    is $agg_hits[0]{results}[0]{provider}, 'cargo',   'aggregated hit keeps provider tag';
    my @explicit_hits = $res->search('cargo::ripgrep');
    is $explicit_hits[0]{results}[0]{version}, '14.1.0', 'provider::query routes directly to cargo';
};
#
done_testing();
