use v5.40;
use File::Spec;
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno;
use Xeno::Util qw[ensure_dir write_text write_bytes write_json];
#
subtest 'Namespace hygiene & caller(0) -e one-liner auto-export' => sub {
    is main->can('install'), F(), 'use Xeno in a .t/.pl/.pm file does NOT pollute caller namespace';
    ok Xeno->can('install') && Xeno->can('xs_args'), 'class methods exist on Xeno';

    # Verify -MXeno -e auto-exports :dsl cleanly in a subprocess
    # Forward the active test @INC cleanly to the child perl process
    my @inc_args = map {qq{-I"$_"}} @INC;
    my $perl_bin = qq{"$^X"};
    my $out      = qx($perl_bin @inc_args -MXeno -e "print defined(&install) && defined(&xs_args) ? 'OK' : 'NO'" 2>&1);
    is $out, 'OK', 'perl -MXeno -e auto-exports :dsl functions';
    my $suppressed = qx($perl_bin @inc_args -e "use Xeno (); print defined(&install) ? 'LEAK' : 'CLEAN'" 2>&1);
    is $suppressed, 'CLEAN', 'use Xeno () suppresses auto-export even inside -e';
};
subtest 'Xeno->install, receipt with /components, xs_args, and activate_env' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofile' );
    my $store_dir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($xeno_dir);
    write_text( File::Spec->catfile( $xeno_dir, 'boost.pl' ), <<~'END' );
        use File::Spec::Functions;
        name 'boost';
        add_version '1.84.0' => {};
        on_install sub ($ctx) {
            my $inc = File::Spec::Functions::catdir( $ctx->stage_dir, 'include' );
            my $bin = File::Spec::Functions::catdir( $ctx->stage_dir, 'bin' );
            Xeno::Util::ensure_dir($inc);
            Xeno::Util::ensure_dir($bin);
            Xeno::Util::write_text( File::Spec::Functions::catfile( $inc, 'boost.hpp' ), "// boost\n" );
        };
        on_load sub ($ctx) {
            $ctx->add_libs('boost_system', 'boost_filesystem');
        };
        END
    my $xeno = Xeno->new(
        store      => Xeno::Store->new( root_dir => $store_dir ),
        target_abi => Xeno::ABI->perl_abi,
        host_abi   => Xeno::ABI->perl_abi,
        no_system  => true,
        xeno_dirs  => [$xeno_dir],
        repo_dir   => ''
    );
    my $r = $xeno->install('boost@^1.80');
    isa_ok( $r, 'Xeno::Receipt' );
    is $r->version,                        '1.84.0', 'installed boost 1.84.0';
    is scalar( $xeno->store->list_roots ), 1,        'install pinned root';
    my %xs = $xeno->xs_args('boost@^1.80');
    like $xs{INC},     qr/\Q@{[ $r->prefix ]}\E/, 'xs_args INC points into store prefix';
    like $xs{LIBS}[0], qr/boost_filesystem/,      'xs_args LIBS contains boost_filesystem';
    my $info = $xeno->info('boost@^1.80');
    isa_ok( $info, 'Xeno::Receipt' );
    is $info->version, '1.84.0', 'info() returns the resolved receipt';
    like $xeno->cflags('boost@^1.80'), qr/-I.*include/,      'cflags() renders include flags';
    like $xeno->libs('boost@^1.80'),   qr/boost_filesystem/, 'libs() renders link flags';
    is $xeno->ffi_libs('boost@^1.80'), U(), 'ffi_libs() is empty for a header-only package';
    my $fi = $xeno->fetch_info('boost@^1.80');
    ok( ( ref( $fi->{includedirs} ) eq 'ARRAY' && @{ $fi->{includedirs} } ), 'fetch_info() exposes include dirs' );
    ok( ( ref( $fi->{links} ) eq 'ARRAY'       && @{ $fi->{links} } ),       'fetch_info() exposes link names' );
    my ( $combined, $merged, $delta ) = $xeno->env_for( ['boost@^1.80'], base_env => { PATH => '' } );
    isa_ok( $combined, 'Xeno::Receipt' );
    is $delta->{PATH}, E(), 'env_for() reports PATH changes';
    my $tested = $xeno->test( 'boost@^1.80', skip_test => 1 );
    isa_ok( $tested, 'Xeno::Receipt' );
    is $tested->digest, $r->digest, 'test() rebuilt and returned the same artifact digest';

    # activate_env mutates %ENV safely under local
    {
        local %ENV = %ENV;
        $xeno->activate_env($r);
        like( $ENV{PATH}, qr/\Q@{[ File::Spec->catdir( $r->prefix, 'bin' ) ]}\E/, 'activate_env prepended bin_dir to PATH' );
    }
};
subtest 'xs_args_from_meta (META.json x_xeno) & providers()' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $dist_dir  = File::Spec->catdir( $tmp,      'mydist' );
    my $rec_dir   = File::Spec->catdir( $dist_dir, 'xenofiles', 'd' );
    my $store_dir = File::Spec->catdir( $tmp,      'store' );
    ensure_dir($rec_dir);
    write_text( File::Spec->catfile( $rec_dir, 'demolib.pl' ), <<~'END' );
        use File::Spec::Functions;
        name 'demolib';
        add_version '1.2.0' => {};
        on_install sub ($ctx) {
            my $inc = File::Spec::Functions::catdir( $ctx->stage_dir, 'include' );
            Xeno::Util::ensure_dir($inc);
            Xeno::Util::write_text( File::Spec::Functions::catfile( $inc, 'demo.h' ), "/* demo */\n" );
        };
        on_load sub ($ctx) { $ctx->add_libs('demo'); };
        END
    my $meta_path = File::Spec->catfile( $dist_dir, 'META.json' );
    write_json( $meta_path,
        { name => 'My-Demo', version => '0.01', x_xeno => { schema_version => 1, xeno_dir => 'xenofiles', requires => ['dist::demolib@^1.0'] } } );
    my $xeno = Xeno->new(
        store      => Xeno::Store->new( root_dir => $store_dir ),
        target_abi => Xeno::ABI->perl_abi,
        host_abi   => Xeno::ABI->perl_abi,
        no_system  => true,
        repo_dir   => ''
    );
    my %xs = $xeno->xs_args_from_meta($meta_path);
    like $xs{INC},     qr[include], 'xs_args_from_meta resolved dist:: xenofile include dir';
    like $xs{LIBS}[0], qr[demo],    'xs_args_from_meta resolved dist:: xenofile lib';
    my @win_provs = Xeno->providers( abi => Xeno::ABI->parse('windows-x64-msvc') );
    ok( ( grep { $_->{name} eq 'scoop' } @win_provs ), 'windows providers include scoop' );
    ok( !( grep { $_->{name} eq 'apt' } @win_provs ),  'windows providers exclude apt' );
    my @all_provs = Xeno->providers( all => true );
    ok( ( grep { $_->{name} eq 'apt' } @all_provs ), 'all => true includes apt regardless of OS' );
};
#
done_testing;
