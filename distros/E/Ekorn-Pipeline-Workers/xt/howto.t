use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

use File::Basename qw(dirname);
use File::Path     qw(make_path);
use File::Spec     qw();
use File::Temp     qw(tempdir);

use lib 'xt/lib';
use Examples qw(md_examples        expected matches);
use Programs qw(sections_and_files run_in   write_file);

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
# A recipe's files, each a code block after a line
# <!-- file: lib/My/Module.pm --> (xt/lib/Programs.pm), are written to
# their paths in the folder of each program after them in the same
# recipe, up to the next heading, with a #line naming the how-to's. The
# programs find them with FindBin, as the guide tells readers to
# (Ekorn-Pipeline's 2026-0065, D10).

my $HOWTO = 'docs/HOWTO.md';
skip_all "$HOWTO isn't here" unless -e $HOWTO;

my($recipe_of, $file_at) = sections_and_files($HOWTO);
my @examples = md_examples($HOWTO);
ok scalar @examples, 'the how-to has examples' or done_testing, exit;

my $lib = File::Spec->rel2abs('lib');

my(%files, $recipe);
for my $example (@examples) {
    my($line, $code) = @$example;
    %files  = () if ($recipe // -1) != $recipe_of->[$line];
    $recipe = $recipe_of->[$line];
    if (my $path = $file_at->{$line}) {
        $files{$path} = qq{#line $line "$HOWTO"\n$code};
        next;
    }
    my $dir = tempdir(CLEANUP => 1);
    for my $path (sort keys %files) {
        make_path(dirname("$dir/$path"));
        write_file("$dir/$path", $files{$path});
    }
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

