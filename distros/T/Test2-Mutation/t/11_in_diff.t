# Only the lines of a diff
use v5.38;
use Test2::V0;

use lib 't/lib';
use Project qw(mutate statuses);
use Test2::Mutation::Diff qw(read_diff);

my $module = <<'PERL';
package My; use v5.38;
sub first ($n) { return $n + 1 }
sub second ($n) {
    return $n > 5;
}
sub third ($n) { return $n - 1 }
1;
PERL
my $test  = "use v5.38; use Test2::V0; use My; is My::first(1), 2; ok My::second(6); is My::third(3), 2; done_testing;\n";
my @files = ('lib/My.pm' => $module, 't/my.t' => $test);
my $diff  = <<'DIFF';
diff --git a/lib/My.pm b/lib/My.pm
index 4e1c0f7..d1f3a55 100644
--- a/lib/My.pm
+++ b/lib/My.pm
@@ -1,7 +1,7 @@
 package My; use v5.38;
 sub first ($n) { return $n + 1 }
 sub second ($n) {
-    return $n > 4;
+    return $n > 5;
 }
 sub third ($n) { return $n - 1 }
 1;
DIFF

my sub file ($lines, @paths) { return { paths => \@paths, lines => $lines } }

subtest 'the lines of a diff' => sub {
    is read_diff(''), [], 'nothing has changed';
    is read_diff($diff), [ file({ 4 => '    return $n > 5;' }, 'b/lib/My.pm', 'lib/My.pm') ], 'a changed line';
    is read_diff(<<'DIFF'), [ file({ 2 => '-- two', 3 => '', 11 => '++ eleven' }, 'b/lib/A.pm', 'lib/A.pm'), file({ 1 => 'one' }, 'b/lib/New.pm', 'lib/New.pm') ], 'several hunks and files';
diff --git a/lib/A.pm b/lib/A.pm
--- a/lib/A.pm
+++ b/lib/A.pm
@@ -1,2 +1,4 @@ sub a {
 one
+-- two
+
 three
@@ -9,3 +11 @@
--- a/lib/B.pm
-ten
-eleven
+++ eleven
\ No newline at end of file
diff --git a/lib/Gone.pm b/lib/Gone.pm
deleted file mode 100644
--- a/lib/Gone.pm
+++ /dev/null
@@ -1 +0,0 @@
-one
diff --git a/lib/New.pm b/lib/New.pm
new file mode 100644
--- /dev/null
+++ b/lib/New.pm
@@ -0,0 +1 @@
+one
diff --git a/logo.png b/logo.png
Binary files a/logo.png and b/logo.png differ
DIFF
    is read_diff("--- A.pm\t2026-01-01 00:00:00\n+++ A.pm\t2026-01-02 00:00:00\n\@\@ -1,2 +1,3 \@\@\n one\n+two\n\n"),
       [ file({ 2 => 'two' }, 'A.pm') ], 'the times of diff -u, and an empty line at the end without its space';
    is read_diff(qq{+++ "b/lib/\\303\\251\\t\\"\\\\.pm"\n\@\@ -0,0 +1 \@\@\n+one\n}), [ file({ 1 => 'one' }, map { qq{$_\xc3\xa9\t"\\.pm} } 'b/lib/', 'lib/') ], 'a quoted path';
    is scalar read_diff("$diff-- \n2.55.0\n\nFrom 1234 Mon Sep 17 00:00:00 2001\nSubject: another one\n\n+ this\n+ that\n---\n$diff")->@*, 2, 'the messages of git format-patch';
};

subtest 'the paths of a diff' => sub {
    my sub paths ($old, $new) { return read_diff("--- $old\n+++ $new\n\@\@ -0,0 +1 \@\@\n+one\n")->[0]{paths} }

    is paths('a/lib/A.pm', 'b/lib/A.pm'), [ 'b/lib/A.pm', 'lib/A.pm' ], 'git diff';
    is paths('i/lib/A.pm', 'w/lib/A.pm'), [ 'w/lib/A.pm', 'lib/A.pm' ], 'git diff with other letters';
    is paths('a/lib/A.pm', 'b/lib/B.pm'), [ 'b/lib/B.pm', 'lib/B.pm' ], 'another name';
    is paths('/dev/null', 'b/lib/A.pm'), [ 'b/lib/A.pm', 'lib/A.pm' ], 'a new file';
    is paths('old/lib/A.pm', 'new/lib/A.pm'), [ 'new/lib/A.pm', 'lib/A.pm' ], 'diff -r';
    is paths('eg/lib/A.pm', 'eg/lib/A.pm'), ['eg/lib/A.pm'], 'git diff --no-prefix';
    is paths('/dev/null', 'eg/lib/A.pm'), ['eg/lib/A.pm'], 'a new file without a prefix';
    is paths('b/lib/A.pm', 'b/lib/A.pm'), ['b/lib/A.pm'], 'a directory like a prefix';
};

subtest 'what cannot be read' => sub {
    my $header = "--- a/lib/A.pm\n+++ b/lib/A.pm\n";
    like dies { read_diff("lib/My.pm\n") }, qr/^not a unified diff$/, 'a list of files';
    like dies { read_diff($diff =~ s/ 1;\n\z//r) }, qr/^the diff ends in the middle of a hunk$/, 'only a part of it';
    like dies { read_diff("$header\@\@ -1 +1 \@\@\n$_\n") }, qr/^the diff ends in the middle of a hunk$/, "only $_" for '-one', '+two';
    like dies { read_diff("$header\@\@ -1 +1") }, qr/^not a unified diff: \@\@ -1 \+1$/, 'only a part of the first line of a hunk';
    like dies { read_diff("\@\@ -1 +1 \@\@\n-one\n+two\n") }, qr/^not a unified diff$/, 'no path';
    like dies { read_diff("diff --git a/A.pm b/A.pm\n\@\@ -1 +1 \@\@\n-one\n+two\n") }, qr/^not a unified diff: \@\@/, 'no path after a line of diff';
    like dies { read_diff("$header\@\@ -1 +1 \@\@\n-one\n+two\n+three\n") }, qr/^not a unified diff: \+three$/, 'more lines than the hunk has';
    like dies { read_diff("$header\@\@ -1 +1,2 \@\@\n one\n two\n") }, qr/^the diff has a hunk with too many lines$/, 'more of the old lines';
    like dies { read_diff("diff A.pm B.pm\n1c1\n< one\n---\n> two\n") }, qr/^not a unified diff$/, 'diff without -u';
    like dies { read_diff($header) }, qr/^the diff has a file without a hunk$/, 'only the paths';
    like dies { read_diff("$header\@\@ -1 +1 \@\@\none\n") }, qr/^not a unified diff: one$/, 'a line that does not tell what it is';
    is read_diff("diff --git a/tool b/tool\nold mode 100644\nnew mode 100755\n"), [], 'another mode is no change';
    like dies { read_diff("$header+one\n") }, qr/^not a unified diff: \+one$/, 'no first line of the hunk';
    like dies { read_diff("$header\@\@ -0,0 +1 \@\@\n+one\ndiff --git a/lib/B.pm b/lib/B.pm\n\@\@ -0,0 +1 \@\@\n+one\n") }, qr/^not a unified diff: \@\@/, 'no path of the second file';
    like dies { read_diff("$header\@\@ -0,0 +1 \@\@\n+one\n--- a/lib/B.pm\n\@\@ -0,0 +1 \@\@\n+one\n") }, qr/^not a unified diff: \@\@/, 'only its old path';
    like dies { read_diff("$header\@\@ -0,0 +0 \@\@\n+one\n") }, qr/^not a unified diff: \@\@/, 'a line 0';
    like dies { read_diff("diff --cc lib/A.pm\n$header\@\@\@ -1,1 -1,1 +1,1 \@\@\@\n++one\n") }, qr/^the diff of a merge /, 'a merge';
};

subtest 'only these are changed' => sub {
    is statuses(mutate(@files)), [ '2:27 + -> - killed', '4:14 > -> >= survived', '4:14 > -> <= killed', '6:27 - -> + killed' ], 'without a diff';
    for my $jobs (1, 2) {
        is statuses(mutate(@files, { in_diff => $diff, jobs => $jobs })), [ '4:14 > -> >= survived', '4:14 > -> <= killed' ], "with one, and jobs => $jobs";
    }
    is statuses(mutate(@files, { in_diff => $diff =~ s{b/lib}{./lib}r })), [ '4:14 > -> >= survived', '4:14 > -> <= killed' ], 'another way to write the path';
    is statuses(mutate(@files, { in_diff => $diff, exact => 1 })), [ '4:14 > -> >= survived', '4:14 > -> <= killed' ], 'exact';
    is statuses(mutate(@files, { in_diff => $diff =~ s{(?<=[-+] )[ab]/}{}gr })), [ '4:14 > -> >= survived', '4:14 > -> <= killed' ], 'a path without a prefix';
};

subtest 'the files of a diff' => sub {
    my @others = (@files, 'lib/Other.pm' => "package Other; use v5.38;\nsub f (\$n) { return \$n + 1 }\n1;\n");
    is mutate(@others)->{unused}, ['lib/Other.pm'], 'without a diff, all of them count';
    is mutate(@others, { in_diff => $diff })->{unused}, [], 'with one, the others do not';
    is mutate(@others, { in_diff => "+++ b/lib/Other.pm\n\@\@ -1,0 +2 \@\@\n+sub f (\$n) { return \$n + 1 }\n" }), hash { field unused => ['lib/Other.pm']; field mutants => []; etc },
       'a changed file that no test loads';

    my %nothing = (mutants => [], broken => [], unused => []);
    is mutate(@files, { in_diff => '' }), \%nothing, 'an empty diff';
    is mutate(@files, { in_diff => $diff =~ s{lib/My}{eg/My}gr }), \%nothing, 'other files';
    is mutate(@files, { in_diff => $diff, files => ['lib/My.pm'] })->{mutants}, [ D, D ], 'a file that is also given';
    is mutate(@others, { in_diff => $diff, files => ['lib/Other.pm'] }), \%nothing, 'another one is given';

    like dies { mutate(@files, { in_diff => $diff =~ s/^\+    return \$n > 5;$/+    return \$n > 6;/mr }) },
         qr{^lib/My\.pm:4: the diff has another line here}, 'the diff of another version';
    like dies { mutate(@files, { in_diff => "+++ b/lib/My.pm\n\@\@ -7,0 +8 \@\@\n+\n" }) }, qr{^lib/My\.pm:8: }, 'a line after the last one';
    is mutate(@files, 'eg/lib/My.pm' => $module, { in_diff => $diff =~ s{(?<=[-+] )[ab]/}{eg/}gr }), \%nothing, 'the same name in another directory';
    is mutate('lib/My.pm' => "\n", 't/my.t' => $test, { in_diff => "+++ b/lib/My.pm\n\@\@ -0,0 +1 \@\@\n+\n" })->{mutants}, [], 'a file with one empty line';
    is scalar mutate(@files, { in_diff => $diff . "--- a/lib/My.pm\n+++ b/lib/My.pm\n\@\@ -1,0 +2 \@\@\n+sub first (\$n) { return \$n + 1 }\n" })->{mutants}->@*, 3,
       'a file that is there twice';
    my $windows = $module =~ s/\n/\r\n/gr;
    is scalar mutate('lib/My.pm' => $windows, 't/my.t' => $test, { in_diff => $diff })->{mutants}->@*, 2, 'lines that end as on Windows';
};

done_testing;
