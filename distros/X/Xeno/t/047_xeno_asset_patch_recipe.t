use v5.40;
use Digest::SHA qw[sha256_hex];
use File::Spec;
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno::ABI;
use Xeno::Build;
use Xeno::Patch;
use Xeno::Recipe;
use Xeno::Recipe::Context;
use Xeno::Store;
use Xeno::Util qw[ensure_dir write_text read_bytes];

# A package-dir xenofile (xrepo-style <shard>/<name>/xenofile.pl) whose patch lives next to it. This mirrors packages
# such as eabase/bitsery where the patch asset must be resolved relative to the recipe, not the CWD.
my $tmp       = tempdir( CLEANUP => 1 );
my $xenofiles = File::Spec->catdir( $tmp,       'xenofiles' );
my $pkgdir    = File::Spec->catdir( $xenofiles, 'p',       'pkgpatch' );
my $patchdir  = File::Spec->catdir( $pkgdir,    'patches', '1.0' );
ensure_dir($patchdir);
#
my $diff = <<~'DIFF';
    --- a/hello.c
    +++ b/hello.c
    @@ -1 +1 @@
    -old
    +new
    DIFF
my $patch_file = File::Spec->catfile( $patchdir, 'fix.patch' );
write_text( $patch_file, $diff );
my $sha = sha256_hex($diff);
write_text( File::Spec->catfile( $pkgdir, 'xenofile.pl' ), <<~"END" );
    use v5.40; use Xeno::Recipe;
    name 'pkgpatch';
    add_version '1.0' => { url => 'https://example.invalid/x.tar.gz' };
    add_patches '1.0', 'patches/1.0/fix.patch', '$sha';
    on_install sub { };
    END
#
my $found    = Xeno::Recipe->find_xenofile( 'pkgpatch', xeno_dirs => [$xenofiles], repo_dir => '' );
my $xenofile = defined($found) ? Xeno::Recipe->load_file($found) : undef;
my $abi      = Xeno::ABI->host_abi;
#
subtest 'package-dir xenofile xenofile with sibling patch is found and named' => sub {
    is $found, D(), 'found xenofile.pl in package dir';
    like $found, qr[xenofile\.pl$], 'xenofile path is xenofile.pl';
    is $xenofile,       D(),        'xenofile loads';
    is $xenofile->name, 'pkgpatch', 'name derived from package dir when xenofile.pl is used';
};
subtest 'relative patch path resolves to sibling asset and keeps digest' => sub {
    my $ctx     = Xeno::Recipe::Context->new( xenofile => $xenofile, abi => $abi );
    my $patches = $xenofile->resolve_patches( '1.0', $ctx );
    is scalar(@$patches), 1, 'one patch resolved for version 1.0';
    my $p = $patches->[0];
    ok -f $p->{path}, 'resolved patch path exists';
    like $p->{path}, qr[patches[\\\/]1\.0[\\\/]fix\.patch\z], 'path points to sibling patch asset';
    is $p->{sha256}, $sha, 'declared sha256 preserved';
    is $p->{strip},  1,    'default strip level applied';
};
subtest 'evaluate carries the patch and changes the effective xenofile hash' => sub {
    my $e = $xenofile->evaluate( $abi, version => '1.0' );
    is scalar( $e->{patches}->@* ), 1,                    'patch present in evaluated plan';
    is $e->{patches}[0]{sha256},    $sha,                 'evaluated patch keeps digest';
    isnt $e->{xeno_hash},           $xenofile->xeno_hash, 'patch changes effective xenofile hash';
};
subtest 'sibling patch is applied to the source tree' => sub {
    my $src = File::Spec->catdir( $tmp, 'src' );
    ensure_dir($src);
    write_text( File::Spec->catfile( $src, 'hello.c' ), "old\n" );
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $build = Xeno::Build->new( store    => $store );
    my $ctx   = Xeno::Recipe::Context->new( xenofile => $xenofile, abi => $abi );
    my $p     = $xenofile->resolve_patches( '1.0', $ctx )->[0];
    $build->_apply_patch_item( $p->{path}, $src, strip => $p->{strip} );
    is read_bytes( File::Spec->catfile( $src, 'hello.c' ) ), "new\n", 'patch from sibling asset applied';
};
subtest 'ported eabase xenofile resolves its real patch asset' => sub {
SKIP: {
        my $path = Xeno::Recipe->find_xenofile( 'eabase', xeno_dirs => [ File::Spec->catdir('xenofiles') ], repo_dir => '' );
        skip 'eabase xenofile not present in this checkout', 3 unless defined $path && -f $path;
        my $r   = Xeno::Recipe->load_file($path);
        my $ctx = Xeno::Recipe::Context->new( xenofile => $r, abi => $abi );
        my $p   = $r->resolve_patches( '2.09.05', $ctx )->[0];
        is -f $p->{path}, T(), 'eabase patch asset exists relative to its xenofile.pl';
        like $p->{path}, qr[add-arm64-windows\.patch\z], 'eabase patch path points to the expected file';
        is $p->{sha256}, 'c140e4587fdb1fc93b16df639da93aac5d331420b86f68363482be31f4bd2bfd', 'eabase patch digest matches declared xrepo value';
    }
};
#
done_testing;
