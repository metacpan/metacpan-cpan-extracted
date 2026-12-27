use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno::ABI;
use Xeno::Build;
use Xeno::Lockfile;
use Xeno::Resolver;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_text write_bytes];
#
subtest 'from_plan, write_file / read_file, and all_digests' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
    my $store_dir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($xeno_dir);
    write_text( File::Spec->catfile( $xeno_dir, 'hdr.pl' ), <<~'END' );
        name 'hdr';
        kind 'header_only';
        add_version '1.0.0' => {};
        END
    write_text( File::Spec->catfile( $xeno_dir, 'app.pl' ), <<~'END' );
        name 'app';
        add_version '2.0.0' => {};
        add_deps 'hdr@^1.0';
        on_install sub ($ctx) {
            Xeno::Util::write_bytes( File::Spec->catfile( $ctx->stage_dir, 'app.bin' ), 'BIN' );
        };
        END
    my $abi   = Xeno::ABI->parse('linux-x64-gnu');
    my $store = Xeno::Store->new( root_dir => $store_dir );
    my $res
        = Xeno::Resolver->new( store => $store, target_abi => $abi, host_abi => $abi, no_system => true, xeno_dirs => [$xeno_dir], repo_dir => '' );
    my $plan = $res->plan('app');
    my $lock = Xeno::Lockfile->from_plan($plan);
    isa_ok $lock, 'Xeno::Lockfile';
    is $lock->schema_version, 1, 'schema_version 1';
    my $hdr_ek = Xeno::Lockfile->entry_key( 'hdr', 'target', 'noarch' );
    my $app_ek = Xeno::Lockfile->entry_key( 'app', 'target', $abi->abi_key('library') );
    is $lock->entry($hdr_ek), D(), 'noarch header_only entry keyed cleanly';
    is $lock->entry($app_ek), D(), 'target library entry keyed cleanly';
    is( $lock->entry($app_ek)->{dependencies}, [$hdr_ek], 'dependency edge mapped to lock entry key' );
    is scalar( $lock->all_digests ), 2, 'all_digests lists both digests';
    my $lock_path = File::Spec->catfile( $tmp, 'xeno.lock' );
    $lock->write_file($lock_path);
    is -f $lock_path, T(), 'xeno.lock written';
    my $loaded = Xeno::Lockfile->read_file($lock_path);
    is $loaded->to_hash, $lock->to_hash, 'xeno.lock round-trips losslessly';
};
subtest 'merge() multi-target lockfiles & conflict handling' => sub {
    my $tmp      = tempdir( CLEANUP => 1 );
    my $xeno_dir = File::Spec->catdir( $tmp, 'xenofiles' );
    ensure_dir $xeno_dir;
    write_text File::Spec->catfile( $xeno_dir, 'hdr.pl' ), "name 'hdr'; kind 'header_only'; add_version '1.0.0' => {};\n";
    write_text File::Spec->catfile( $xeno_dir, 'lib.pl' ), "name 'lib'; add_version '1.5.0' => {}; add_deps 'hdr';\n";
    my $store   = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $x64_abi = Xeno::ABI->parse('linux-x64-gnu');
    my $a64_abi = Xeno::ABI->parse('linux-a64-gnu');
    my $res_x64 = Xeno::Resolver->new(
        store      => $store,
        target_abi => $x64_abi,
        host_abi   => $x64_abi,
        no_system  => true,
        xeno_dirs  => [$xeno_dir],
        repo_dir   => ''
    );
    my $res_a64 = Xeno::Resolver->new(
        store      => $store,
        target_abi => $a64_abi,
        host_abi   => $x64_abi,
        no_system  => true,
        xeno_dirs  => [$xeno_dir],
        repo_dir   => ''
    );
    my $lock_x64 = Xeno::Lockfile->from_plan( $res_x64->plan('lib') );
    my $lock_a64 = Xeno::Lockfile->from_plan( $res_a64->plan('lib') );
    my $merged   = $lock_x64->merge($lock_a64);
    is scalar( $merged->requests ),              2, 'merged lockfile preserves requests for both target ABIs';
    is scalar( keys $merged->entries->%* ),      3, 'shared noarch hdr unified; x64 and a64 lib entries coexist';
    is scalar( $merged->all_digests($a64_abi) ), 2, 'all_digests($a64_abi) returns a64 + noarch digests';

    # Conflicting update for same key dies unless overwrite => true
    write_text( File::Spec->catfile( $xeno_dir, 'lib.pl' ), "name 'lib'; add_version '1.6.0' => {}; add_deps 'hdr';\n" );
    my $lock_a64_v2 = Xeno::Lockfile->from_plan( $res_a64->plan('lib') );
    like dies { $merged->merge($lock_a64_v2) }, qr[merge conflict], 'merge conflict dies by default';
    my $overwritten = $merged->merge( $lock_a64_v2, overwrite => true );
    is $overwritten->entry( Xeno::Lockfile->entry_key( 'lib', 'target', $a64_abi->abi_key ) )->{version}, '1.6.0',
        'overwrite => true updates entry cleanly';
};
subtest 'verify() xeno_hash tampering detection & to_plan() locked build' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $xeno_dir  = File::Spec->catdir( $tmp, 'xenofiles' );
    my $store_dir = File::Spec->catdir( $tmp, 'store' );
    ensure_dir($xeno_dir);
    my $rfile         = File::Spec->catfile( $xeno_dir, 'pkg.pl' );
    my $orig_xenofile = <<~'END';
        name 'pkg';
        add_version '1.0.0' => {};
        on_install sub ($ctx) {
            Xeno::Util::write_bytes( File::Spec::Functions::catfile( $ctx->stage_dir, 'ok.txt' ), "locked\n" );
        };
        END
    $orig_xenofile = "use File::Spec::Functions ();\n$orig_xenofile";
    write_text $rfile, $orig_xenofile;
    my $abi   = Xeno::ABI->host_abi;
    my $store = Xeno::Store->new( root_dir => $store_dir );
    my $res
        = Xeno::Resolver->new( store => $store, target_abi => $abi, host_abi => $abi, no_system => true, xeno_dirs => [$xeno_dir], repo_dir => '' );
    my $lock = Xeno::Lockfile->from_plan( $res->plan('pkg') );

    # Tamper with xenofile file on disk
    write_text $rfile, $orig_xenofile . "\n# tampered!\n";
    like dies { $lock->verify($res) }, qr[xeno_hash mismatch], 'strict verify catches xeno_hash tampering';
    my $warns = $lock->verify( $res, strict => false );
    is scalar(@$warns), 1, 'non-strict verify returns warning instead of dying';

    # Restore original xenofile, reconstruct plan from lockfile, and build!
    write_text( $rfile, $orig_xenofile );
    my $locked_plan = $lock->to_plan($res);
    my $builder     = Xeno::Build->new( store => $store );
    my $built       = $builder->build_plan($locked_plan);
    is $built->{roots}[0]->digest, ( $lock->all_digests )[0], 'locked build produced exact locked digest';

    # Second to_plan sees the slot in Store and marks reuse_store
    my $locked_plan2 = $lock->to_plan($res);
    my $ek           = $locked_plan2->{order}[0];
    is $locked_plan2->{nodes}{$ek}{action}, 'reuse_store', 'subsequent to_plan hits store';
};
done_testing;
