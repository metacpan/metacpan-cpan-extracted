use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

use File::Basename qw(dirname);
use File::Path     qw(make_path);
use File::Spec     qw();
use File::Temp     qw(tempdir);

use lib 'xt/lib';
use Examples qw(md_examples pod_examples expected matches);
use Programs qw(sections_and_files run_in write_file);

# Copied as it is from Ekorn-Pipeline-Workers' xt/examples.t, on
# 2026-11-29; a change to it that suits that copy goes to it.
#
# Run each example in docs/REFERENCE.md, so none can drift from the
# code, as xt/howto.t runs the how-to's recipes, and Ekorn-Pipeline's
# xt/examples.t its reference's (its 2026-0053).
#
# The reference's files, each a code block after a line
# <!-- file: lib/My/Module.pm --> (xt/lib/Programs.pm), are shared by
# all its examples, wherever they are, so each example runs in a folder
# of its own holding every one, with a #line naming the reference's.
# An example starting `use v5.36;` is a whole program, and runs as it
# stands; any other runs after the first one's start, its lines up to
# its first blank line, which the reference says the examples after it
# leave out. Each runs alone, in a fresh perl, as many use the same
# names.
#
# Each must exit 0, write nothing to STDERR, and print what its comments
# say, as xt/lib/Examples.pm reads them. An example marked
# <!-- not run --> is left out.
#
# The README's examples use what a reader has, such as files of photos
# or pages on the web, so each is compiled, as it stands, rather than
# run. One that isn't Perl is marked =for not-run.

my $REFERENCE = 'docs/REFERENCE.md';
my $README    = 'README.pod';
skip_all "$REFERENCE isn't here" unless -e $REFERENCE;

my(undef, $file_at) = sections_and_files($REFERENCE);
my(@programs, %files);
for my $example (md_examples($REFERENCE)) {
    my($line, $code) = @$example;
    if (my $path = $file_at->{$line}) {
        $files{$path} = qq{#line $line "$REFERENCE"\n$code};
    }
    else {
        push @programs, $example;
    }
}
my($whole) = grep { $_->[1] =~ m( \A use\ v5\.36; )x } @programs;
ok $whole, 'the reference has a whole program' or done_testing, exit;
my($start) = $whole->[1] =~ m( \A (.*?\n) \n )xs;
ok $start, 'whose start is its lines up to a blank line' or done_testing, exit;

my $lib = File::Spec->rel2abs('lib');

for my $example (@programs) {
    my($line, $code) = @$example;
    my $dir = tempdir(CLEANUP => 1);
    for my $path (sort keys %files) {
        make_path(dirname("$dir/$path"));
        write_file("$dir/$path", $files{$path});
    }
    my $program
        = $code =~ m( \A use\ v5\.36; )x
        ? qq{#line $line "$REFERENCE"\n$code}
        : qq{$start#line $line "$REFERENCE"\n$code};
    write_file("$dir/example.pl", $program);

    my($status, $printed, $errors) = run_in($dir, $^X, "-I$lib", 'example.pl');
    my @said = expected($code);
    my @got  = map { s( \s+ \z )()xr } split m( \n )x, $printed;
    my $ok
        = $status == 0
        && $errors eq ''
        && @got == @said
        && !grep { !matches($got[$_], $said[$_]) } 0 .. $#said;
    ok $ok, "$REFERENCE line $line runs, and prints what its comments say"
        or diag "exit status: $status\n", "STDERR:\n$errors",
        "printed:\n", map({ "    $_\n" } @got), "its comments say:\n",
        map { "    $_\n" } @said;
}

for my $example (pod_examples($README)) {
    my($line, $code) = @$example;
    my $dir = tempdir(CLEANUP => 1);
    write_file("$dir/example.pl", qq{#line $line "$README"\n$code});
    my($status, undef, $errors) = run_in($dir, $^X, "-I$lib", '-c', 'example.pl');
    is [$status, $errors =~ s( ^ \S+\ syntax\ OK \n )()xmr], [0, ''],
        "$README line $line compiles";
}

done_testing;
