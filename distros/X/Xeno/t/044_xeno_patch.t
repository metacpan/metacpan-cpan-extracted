#!/usr/bin/env perl
use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno::Patch;
use Xeno::Util qw[ensure_dir write_text read_bytes];
my $tmp = tempdir( CLEANUP => 1 );
subtest 'apply a unified diff to an existing file' => sub {
    my $dir = File::Spec->catdir( $tmp, 'edit' );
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
    my @modified = Xeno::Patch->apply_text( $diff, $dir );
    is( scalar(@modified), 1,         'returns one modified path' );
    is( $modified[0],      'hello.c', 'returns the modified relative path' );
    is(
        read_bytes( File::Spec->catfile( $dir, 'hello.c' ) ),
        "int main() {\n    int x = 2;\n    return x;\n}\n",
        'hunk was applied with context preserved'
    );
};
subtest 'create a new file from /dev/null' => sub {
    my $dir = File::Spec->catdir( $tmp, 'create' );
    ensure_dir($dir);
    my $diff = <<'END_DIFF';
--- /dev/null
+++ b/include/generated.h
@@ -0,0 +1,2 @@
+#pragma once
+#define GENERATED 1
END_DIFF
    Xeno::Patch->apply_text( $diff, $dir );
    is(
        read_bytes( File::Spec->catfile( $dir, 'include', 'generated.h' ) ),
        "#pragma once\n#define GENERATED 1\n",
        'new file and parent directories were created'
    );
};
subtest 'delete a file via /dev/null' => sub {
    my $dir = File::Spec->catdir( $tmp, 'delete' );
    ensure_dir($dir);
    write_text( File::Spec->catfile( $dir, 'obsolete.txt' ), "bye\ngone\n" );
    my $diff = <<'END_DIFF';
--- a/obsolete.txt
+++ /dev/null
@@ -1,2 +0,0 @@
-bye
-gone
END_DIFF
    Xeno::Patch->apply_text( $diff, $dir );
    ok( !-e File::Spec->catfile( $dir, 'obsolete.txt' ), 'file was removed' );
};
subtest 'strip => 0 keeps the patch path as-is' => sub {
    my $dir = File::Spec->catdir( $tmp, 'nostrip' );
    ensure_dir($dir);
    write_text( File::Spec->catfile( $dir, 'tool.c' ), "old\n" );
    my $diff = <<'END_DIFF';
--- tool.c
+++ tool.c
@@ -1 +1 @@
-old
+new
END_DIFF
    Xeno::Patch->apply_text( $diff, $dir, strip => 0 );
    is( read_bytes( File::Spec->catfile( $dir, 'tool.c' ) ), "new\n", 'strip 0 targets the path exactly' );
};
subtest 'no-newline markers are preserved' => sub {
    my $dir = File::Spec->catdir( $tmp, 'nonewline' );
    ensure_dir($dir);
    write_text( File::Spec->catfile( $dir, 'nonl.txt' ), 'old' );
    my $diff = <<'END_DIFF';
--- a/nonl.txt
+++ b/nonl.txt
@@ -1 +1 @@
-old
\ No newline at end of file
+new
\ No newline at end of file
END_DIFF
    Xeno::Patch->apply_text( $diff, $dir );
    is( read_bytes( File::Spec->catfile( $dir, 'nonl.txt' ) ), 'new', 'missing trailing newline is preserved' );
};
subtest 'unsafe paths are rejected' => sub {
    my $dir = File::Spec->catdir( $tmp, 'unsafe' );
    ensure_dir($dir);
    my $diff = <<'END_DIFF';
--- a/../escape.txt
+++ b/../escape.txt
@@ -1 +1 @@
-old
+new
END_DIFF
    like( dies { Xeno::Patch->apply_text( $diff, $dir ) }, qr/Unsafe traversal/, 'parent-directory traversal is rejected' );
};
subtest 'apply_file reads a patch from disk' => sub {
    my $dir = File::Spec->catdir( $tmp, 'file' );
    ensure_dir($dir);
    write_text( File::Spec->catfile( $dir, 'file.c' ), "before\n" );
    my $patch = File::Spec->catfile( $tmp, 'file.patch' );
    write_text( $patch, "--- a/file.c\n+++ b/file.c\n@@ -1 +1 @@\n-before\n+after\n" );
    Xeno::Patch->apply_file( $patch, $dir );
    is( read_bytes( File::Spec->catfile( $dir, 'file.c' ) ), "after\n", 'apply_file applies the patch text' );
};
done_testing;
