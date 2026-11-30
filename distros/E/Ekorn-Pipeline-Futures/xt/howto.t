use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

use Cwd        qw(getcwd);
use File::Spec qw();
use File::Temp qw(tempdir);

use lib 'xt/lib';
use Examples qw(md_examples expected matches);

# Run each recipe in docs/HOWTO.md, the user guide, as it stands, so
# none can drift from the code (Ekorn-Pipeline's 2026-0064, D7). Unlike
# Ekorn-Pipeline's xt/howto.t, which runs its how-to as one program,
# each recipe here runs alone: in a fresh perl, in an empty folder of
# its own, with nothing added to it but a #line, so that its errors
# name the how-to's line. So a recipe missing a `use` fails, as it
# would for a reader, rather than passing on an earlier one's.
#
# Each must exit 0, write nothing to STDERR, and print what its comments
# say, as xt/lib/Examples.pm reads them. An example marked
# <!-- not run --> is left out. What the recipes use, the loops,
# clients and async subs, is required on develop in the cpanfile, so a
# recipe without it fails here, rather than being skipped.
#
# It runs perl with a list, and STDOUT and STDERR sent to files, rather
# than through a shell, so that it runs alike on Linux, macOS and
# Windows, where CI runs it.

my $HOWTO = 'docs/HOWTO.md';
skip_all "$HOWTO isn't here" unless -e $HOWTO;

my @examples = md_examples($HOWTO);
ok scalar @examples, 'the how-to has examples' or done_testing, exit;

my $lib  = File::Spec->rel2abs('lib');
my $home = getcwd;

for my $example (@examples) {
    my($line, $code) = @$example;
    my $dir = tempdir(CLEANUP => 1);
    write_file("$dir/recipe.pl", qq{#line $line "$HOWTO"\n$code});

    my($status, $printed, $errors) = run_in($dir, $^X, "-I$lib", 'recipe.pl');
    my @said = expected($code);
    my @got  = map { s( \s+ \z )()xr } split m( \n )x, $printed;
    my $ok
        = $status == 0
        && $errors eq ''
        && @got == @said
        && !grep { !matches($got[$_], $said[$_]) } 0 .. $#said;
    ok $ok, "the recipe at line $line runs, and prints what its comments say"
        or diag "exit status: $status\n", "STDERR:\n$errors",
        "printed:\n", map({ "    $_\n" } @got), "its comments say:\n",
        map { "    $_\n" } @said;
}

done_testing;


# Run a command in a folder, giving its exit status, what it printed and
# what it wrote to STDERR.
sub run_in ($dir, @command) {
    open my $stdout, '>&', \*STDOUT or die "Can't keep STDOUT: $!";
    open my $stderr, '>&', \*STDERR or die "Can't keep STDERR: $!";
    chdir $dir or die "Can't change to $dir: $!";
    open STDOUT, '>', 'stdout' or die "Can't write $dir/stdout: $!";
    open STDERR, '>', 'stderr' or die "Can't write $dir/stderr: $!";
    my $status = system { $command[0] } @command;
    open STDOUT, '>&', $stdout or die "Can't restore STDOUT: $!";
    open STDERR, '>&', $stderr or die "Can't restore STDERR: $!";
    my @output = map { read_file("$dir/$_") } qw(stdout stderr);
    chdir $home or die "Can't change back to $home: $!";
    return $status, @output;
}


sub write_file ($path, $text) {
    open my $out, '>:encoding(UTF-8)', $path or die "Can't write $path: $!";
    print { $out } $text;
    close $out or die "Can't write $path: $!";
    return;
}


sub read_file ($path) {
    open my $in, '<:encoding(UTF-8)', $path or die "Can't read $path: $!";
    my $text = do { local $/ = undef; <$in> };
    close $in;
    return $text;
}
