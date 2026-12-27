use v5.40;
use experimental qw[builtin];
use Test2::V0;
use File::Path qw[make_path remove_tree];
use File::Spec;
use File::Temp qw[tempdir];
use blib;
use Xeno::ABI;
use Xeno::Lockfile;
use Xeno::Patch;
use Xeno::Receipt;
use Xeno::Recipe;
use Xeno::Resolver;
use Xeno::Store;
use Xeno::Util;
#
my $tmp = tempdir( CLEANUP => 1 );
subtest 'Xeno::Patch forward, reverse, fuzzy, and traversal guards' => sub {
    my $dir = File::Spec->catdir( $tmp, 'patch_work' );
    make_path($dir);
    my $target = File::Spec->catfile( $dir, 'hello.txt' );
    Xeno::Util::write_bytes( $target, "line1\nline2\nold\nline4\n" );
    my $diff = <<~'DIFF';
        --- a/hello.txt
        +++ b/hello.txt
        @@ -1,4 +1,4 @@
         line1
         line2
        -old
        +new
         line4
        DIFF
    my @mod = Xeno::Patch->apply_text( $diff, $dir );
    is \@mod,                           ['hello.txt'],                'apply_text modified hello.txt';
    is Xeno::Util::read_bytes($target), "line1\nline2\nnew\nline4\n", 'patch applied';
    Xeno::Patch->apply_text( $diff, $dir, reverse => true );
    is Xeno::Util::read_bytes($target), "line1\nline2\nold\nline4\n", 'reverse patch restored original';

    # Fuzzy offset test
    Xeno::Util::write_bytes( $target, "extra0\nextra1\nline1\nline2\nold\nline4\n" );
    Xeno::Patch->apply_text( $diff, $dir );
    is( Xeno::Util::read_bytes($target), "extra0\nextra1\nline1\nline2\nnew\nline4\n", 'fuzzy hunk offset matched' );
    like( dies { Xeno::Patch->apply_text( "--- a/../evil\n+++ b/../evil\n@@ -1 +1 @@\n-a\n+b\n", $dir ) },
        qr[traversal|\.\.]i, 'rejects .. traversal' );
    like dies { Xeno::Patch->apply_text( "--- /etc/passwd\n+++ /etc/passwd\n@@ -1 +1 @@\n-a\n+b\n", $dir, strip => 0 ) }, qr[absolute]i,
        'rejects absolute path';
};
subtest 'Xeno::Store relocation, export/import, scan, and GC' => sub {
    my $store1 = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store1' ) );
    my $store2 = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store2' ) );
    my $abi    = Xeno::ABI->parse('linux-x64');
    my $dig    = $store1->compute_digest( name => 'pkgA', version => '1.0.0', kind => 'library', abi => $abi );
    my $work   = $store1->prepare_work($dig);
    make_path( File::Spec->catdir( $work->{stage}, 'include' ), File::Spec->catdir( $work->{stage}, 'lib' ) );
    Xeno::Util::write_bytes( File::Spec->catfile( $work->{stage}, 'include', 'a.h' ), '/* h */' );
    my $draft = Xeno::Receipt->new(
        name         => 'pkgA',
        version      => '1.0.0',
        kind         => 'library',
        source       => 'sandbox',
        provider     => 'xeno',
        abi_key      => $abi->abi_key('library'),
        digest       => $dig,
        prefix       => $work->{stage},
        include_dirs => [ File::Spec->catdir( $work->{stage}, 'include' ) ],
        lib_dirs     => [ File::Spec->catdir( $work->{stage}, 'lib' ) ]
    );
    my $promoted = $store1->promote( $work->{stage}, $draft );
    like $promoted->prefix, qr[store1], 'promoted into store1';
    my $raw_json = Xeno::Util::read_bytes( $store1->receipt_path( $promoted->prefix ) );
    like $raw_json, qr[\$\{prefix\}], 'on-disk receipt uses relocatable ${prefix} token';
    my @scan = $store1->scan_packages('pkgA');
    is $scan[0]{status}, 'ok', 'scan_packages reports ok';

    # Export from store1 and import into store2
    my $bundle = File::Spec->catfile( $tmp, 'pkgA.tar.gz' );
    $store1->export_slot( $promoted, $bundle );
    ok -f $bundle, 'export_slot created tarball';
    my $imported = $store2->import_slot($bundle);
    like $imported->prefix, qr[store2], 'import_slot relocated prefix to store2';
    like( ( $imported->include_dirs )[0], qr[store2], 'include_dirs relocated to store2' );
    is -f File::Spec->catfile( ( $imported->include_dirs )[0], 'a.h' ), T(), 'imported header exists';

    # Unpin and GC in store1
    $store1->pin_root($promoted);
    my $dry = $store1->gc( dry_run => true );
    is scalar( $dry->{removed}->@* ), 0, 'pinned slot kept by GC';
    $store1->remove( $promoted, gc => true );
    is scalar( $store1->list_installed ), 0, 'unpinned slot swept by GC';
};
subtest 'Xeno::Lockfile round-trip and strict verify' => sub {
    my $rdir = File::Spec->catdir( $tmp, 'lock_xenofiles' );
    my $sdir = File::Spec->catdir( $tmp, 'lock_store' );
    make_path($rdir);
    Xeno::Util::write_text( File::Spec->catfile( $rdir, 'leaf.pl' ),
        q[use v5.40; use Xeno::Recipe; name 'leaf'; kind 'header_only'; add_version '1.2.0' => {};] );
    my $store = Xeno::Store->new( root_dir => $sdir );
    my $abi   = Xeno::ABI->parse('linux-x64');
    my $res   = Xeno::Resolver->new( store => $store, target_abi => $abi, host_abi => $abi, xeno_dirs => [$rdir], repo_dir => '', no_system => true );
    my $plan  = $res->plan('leaf');
    my $lock  = Xeno::Lockfile->from_plan($plan);
    my $lpath = File::Spec->catfile( $tmp, 'xeno.lock' );
    $lock->write_file($lpath);
    my $reloaded = Xeno::Lockfile->read_file($lpath);
    my $to_plan  = $reloaded->to_plan( $res, strict => true, target_abi => $abi );
    is $to_plan->{nodes}{ $to_plan->{roots}[0] }{version}, '1.2.0', 'Lockfile to_plan preserved version';

    # Pass via local environment for the system call
    my $blib_lib  = File::Spec->rel2abs( File::Spec->catdir( -f '../blib' ? '../blib' : 'blib', 'lib' ) );
    my $blib_arch = File::Spec->rel2abs( File::Spec->catdir( -f '../blib' ? '../blib' : 'blib', 'arch' ) );
    local $ENV{PERL5LIB} = join( $Config::Config{path_sep} || ':', $blib_arch, $blib_lib, $ENV{PERL5LIB} || '' );

    # Tampering xenofile invalidates strict verify
    Xeno::Util::write_text( File::Spec->catfile( $rdir, 'leaf.pl' ),
        q[use v5.40; use Xeno::Recipe; name 'leaf'; kind 'header_only'; add_version '1.2.1' => {};] );
    like dies { $reloaded->to_plan( $res, strict => true, target_abi => $abi ) }, qr[xeno_hash mismatch], 'strict verify catches xenofile edit';
};
#
done_testing();
