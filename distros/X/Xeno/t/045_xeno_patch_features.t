#!/usr/bin/env perl
use v5.40;
use Cwd          qw[getcwd];
use Digest::SHA  qw[sha256_hex];
use File::Spec   ();
use File::Temp   qw[tempdir];
use Archive::Tar ();
use Test2::V1 -ipP;
use blib;
use Xeno::Patch;
use Xeno::Recipe;
use Xeno::Util qw[ensure_dir write_text read_bytes];
my $tmp = tempdir( CLEANUP => 1 );
subtest 'reverse applies a unified diff backwards' => sub {
    my $dir = File::Spec->catdir( $tmp, 'rev' );
    ensure_dir($dir);
    write_text( File::Spec->catfile( $dir, 'hello.c' ), "int main() {\n    return 1;\n}\n" );
    my $diff = <<'END_DIFF';
--- a/hello.c
+++ b/hello.c
@@ -1,3 +1,4 @@
 int main() {
-    return 1;
+    int x = 2;
+    return x;
 }
END_DIFF
    Xeno::Patch->apply_text( $diff, $dir );
    is( read_bytes( File::Spec->catfile( $dir, 'hello.c' ) ), "int main() {\n    int x = 2;\n    return x;\n}\n", 'forward applied' );
    Xeno::Patch->apply_text( $diff, $dir, reverse => 1 );
    is( read_bytes( File::Spec->catfile( $dir, 'hello.c' ) ), "int main() {\n    return 1;\n}\n", 'reverse restored original' );
};
subtest 'recipe patch DSL supports xmake-style flat args and version ranges' => sub {
    my $dir = File::Spec->catdir( $tmp, 'xeno' );
    ensure_dir($dir);
    my $p1 = File::Spec->catfile( $dir, 'a.patch' );
    my $p2 = File::Spec->catfile( $dir, 'b.patch' );
    write_text( $p1, "p1\n" );
    write_text( $p2, "p2\n" );
    my $sha1  = sha256_hex("p1\n");
    my $sha2  = sha256_hex("p2\n");
    my $rfile = File::Spec->catfile( $dir, 'pkg.pl' );
    write_text( $rfile,
        qq{use v5.40; use Xeno::Recipe;\n} .
            qq{name 'pkg';\n} .
            qq{add_version '1.2.3' => { url => 'https://example.invalid/x.tar.gz' };\n} .
            qq{add_version '2.0.0' => { url => 'https://example.invalid/x.tar.gz' };\n} .
            qq{add_patches '>=1.0.0 <2.0.0', 'a.patch', '$sha1', 'b.patch', '$sha2', { reverse => 0 };\n} .
            qq{add_patches '2.0.0', 'b.patch', '$sha2', { reverse => 1 };\n} );
    my $xenofile = Xeno::Recipe->load_file($rfile);
    my $ctx      = Xeno::Recipe::Context->new( xenofile => $xenofile, abi => Xeno::ABI->host_abi );
    my $p123     = $xenofile->resolve_patches( '1.2.3', $ctx );
    is( scalar(@$p123),     2,     'range selects both patches for 1.2.3' );
    is( $p123->[0]{sha256}, $sha1, 'first sha preserved' );
    is( $p123->[1]{sha256}, $sha2, 'second sha preserved' );
    ok( !$p123->[0]{reverse}, 'reverse false/default' );
    my $p200 = $xenofile->resolve_patches( '2.0.0', $ctx );
    is( scalar(@$p200), 1, 'exact version selects patch' );
    ok( $p200->[0]{reverse}, 'reverse option captured' );
    is( $p200->[0]{sha256}, $sha2, 'sha preserved for exact patch' );
};
subtest 'local patch path is resolved relative to xenofile dir and digest is computed' => sub {
    my $dir = File::Spec->catdir( $tmp, 'reldir', 'pkg' );
    ensure_dir($dir);
    my $patch_dir = File::Spec->catdir( $dir, 'patches' );
    ensure_dir($patch_dir);
    write_text( File::Spec->catfile( $patch_dir, 'fix.patch' ), "hello\n" );
    my $rfile = File::Spec->catfile( $dir, 'pkg.pl' );
    write_text( $rfile,
        "use v5.40; use Xeno::Recipe;\nname 'pkg'; add_version '1.0' => { url => 'https://example.invalid/x.tar.gz' }; add_patches '1.0', 'patches/fix.patch';\n"
    );
    my $xenofile = Xeno::Recipe->load_file($rfile);
    my $ctx      = Xeno::Recipe::Context->new( xenofile => $xenofile, abi => Xeno::ABI->host_abi );
    my $p        = $xenofile->resolve_patches( '1.0', $ctx )->[0];
    ok( -f $p->{path}, 'resolved patch path exists' );
    like( $p->{path}, qr/fix\.patch$/, 'points to patch file' );
    is( $p->{sha256}, sha256_hex("hello\n"), 'sha256 computed from file' );
};
subtest 'patch changes invalidate effective xenofile hash' => sub {
    my $dir = File::Spec->catdir( $tmp, 'hash' );
    ensure_dir($dir);
    my $p     = File::Spec->catfile( $dir, 'fix.patch' );
    my $rfile = File::Spec->catfile( $dir, 'pkg.pl' );
    my $write = sub ($content) {
        write_text( $p, $content );
        write_text( $rfile,
            "use v5.40; use Xeno::Recipe;\nname 'pkg'; add_version '1.0' => { url => 'https://example.invalid/x.tar.gz' }; add_patches '1.0', 'fix.patch';\n"
        );
        return Xeno::Recipe->load_file($rfile);
    };
    my $r1 = $write->("one\n");
    my $e1 = $r1->evaluate( undef, version => '1.0' );
    my $r2 = $write->("two\n");
    my $e2 = $r2->evaluate( undef, version => '1.0' );
    isnt( $e1->{xeno_hash}, $r1->xeno_hash,   'effective hash differs from raw xenofile hash when patches exist' );
    isnt( $e1->{xeno_hash}, $e2->{xeno_hash}, 'changing patch content changes effective xenofile hash' );
};
subtest 'directory patch bundle applies contained patch files' => sub {
    my $dir  = File::Spec->catdir( $tmp, 'dirpatch' );
    my $src  = File::Spec->catdir( $dir, 'src' );
    my $pdir = File::Spec->catdir( $dir, 'patches' );
    ensure_dir($src);
    ensure_dir($pdir);
    write_text( File::Spec->catfile( $src,  'a.txt' ),      "a\n" );
    write_text( File::Spec->catfile( $src,  'b.txt' ),      "b\n" );
    write_text( File::Spec->catfile( $pdir, '01-a.patch' ), <<'DIFF' );
--- a/a.txt
+++ b/a.txt
@@ -1 +1 @@
-a
+A
DIFF
    write_text( File::Spec->catfile( $pdir, '02-b.patch' ), <<'DIFF' );
--- a/b.txt
+++ b/b.txt
@@ -1 +1 @@
-b
+B
DIFF
    require Xeno::Build;
    require Xeno::Store;
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store' ) );
    my $build = Xeno::Build->new( store    => $store );
    $build->_apply_patch_item( $pdir, $src, strip => 1 );
    is( read_bytes( File::Spec->catfile( $src, 'a.txt' ) ), "A\n", 'first patch in dir applied' );
    is( read_bytes( File::Spec->catfile( $src, 'b.txt' ) ), "B\n", 'second patch in dir applied' );
};
subtest 'archive patch bundle applies contained patch files' => sub {
    my $dir  = File::Spec->catdir( $tmp, 'arpatch' );
    my $src  = File::Spec->catdir( $dir, 'src' );
    my $pdir = File::Spec->catdir( $dir, 'p' );
    ensure_dir($src);
    ensure_dir($pdir);
    write_text( File::Spec->catfile( $src,  'a.txt' ),     "a\n" );
    write_text( File::Spec->catfile( $pdir, 'fix.patch' ), <<'DIFF' );
--- a/a.txt
+++ b/a.txt
@@ -1 +1 @@
-a
+A
DIFF
    my $tar = File::Spec->catfile( $dir, 'patches.tar' );
    my $cwd = getcwd();
    chdir $pdir or die $!;
    my $arc = Archive::Tar->new;
    $arc->add_files('fix.patch');
    $arc->write($tar);
    chdir $cwd or die $!;
    require Xeno::Build;
    require Xeno::Store;
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store2' ) );
    my $build = Xeno::Build->new( store    => $store );
    $build->_apply_patch_item( $tar, $src, strip => 1, work_dir => $dir );
    is( read_bytes( File::Spec->catfile( $src, 'a.txt' ) ), "A\n", 'patch from tar bundle applied' );
};
subtest 'patches apply to source subdir target' => sub {
    my $dir   = File::Spec->catdir( $tmp, 'subdir' );
    my $src   = File::Spec->catdir( $dir, 'src' );
    my $inner = File::Spec->catdir( $src, 'inner' );
    ensure_dir($inner);
    write_text( File::Spec->catfile( $inner, 'a.txt' ), "a\n" );
    my $pfile = File::Spec->catfile( $dir, 'fix.patch' );
    write_text( $pfile, <<'DIFF' );
--- a/a.txt
+++ b/a.txt
@@ -1 +1 @@
-a
+A
DIFF
    require Xeno::Build;
    require Xeno::Store;
    my $store  = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store3' ) );
    my $build  = Xeno::Build->new( store    => $store );
    my $target = File::Spec->catdir( $src, 'inner' );
    $build->_apply_patch_item( $pfile, $target, strip => 1 );
    is( read_bytes( File::Spec->catfile( $inner, 'a.txt' ) ), "A\n", 'patch applied in subdir target' );
};
subtest 'driver auto-detection sees common build systems' => sub {
    require Xeno::Build;
    require Xeno::Store;
    my $store = Xeno::Store->new( root_dir => File::Spec->catdir( $tmp, 'store4' ) );
    my $build = Xeno::Build->new( store    => $store );
    my $root  = File::Spec->catdir( $tmp, 'detect' );
    ensure_dir($root);
    my $cm = File::Spec->catdir( $root, 'cm' );
    ensure_dir($cm);
    write_text( File::Spec->catfile( $cm, 'CMakeLists.txt' ), "project(x)\n" );
    is( $build->detect_driver($cm), 'cmake', 'cmake detected' );
    my $mes = File::Spec->catdir( $root, 'mes' );
    ensure_dir($mes);
    write_text( File::Spec->catfile( $mes, 'meson.build' ), "project('x')\n" );
    is( $build->detect_driver($mes), 'meson', 'meson detected' );
    my $car = File::Spec->catdir( $root, 'car' );
    ensure_dir($car);
    write_text( File::Spec->catfile( $car, 'Cargo.toml' ), "[package]\nname='x'\n" );
    is( $build->detect_driver($car), 'cargo', 'cargo detected' );
    my $mk = File::Spec->catdir( $root, 'mk' );
    ensure_dir($mk);
    write_text( File::Spec->catfile( $mk, 'Makefile' ), 'all:' . "\n\t" . '@echo ok' . "\n" );
    is( $build->detect_driver($mk), 'make', 'make detected' );
};
done_testing;
