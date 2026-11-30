#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Cwd ();
use File::Spec ();
use File::Temp ();

# The harness that has no perl in it, ctest/main.c, run against the very
# objects the module was built from.
#
# `make ctest` compiles the engine's sources a second time, by themselves.
# Here only ctest/main.c is compiled, with the sources of the two
# distributions the engine stands on, and it is linked with src/*.o as make
# left them: the objects that are inside the bundle, built with the flags
# perl was built with. So the harness's checks are made of the code that
# ships, and where the two builds would differ this is the one that tells.
#
# It is also what makes a count of coverage whole. What only C can hand the
# engine, a NULL, a count out of its range, an allocation that fails at its
# third asking, is met by lines that no test in t/ can reach, since the
# binding never hands one over. The harness hands over every one of them.
# Under a build with counters its run lands in the counters of those same
# objects, and xs_cover, which reads them whoever ran the code, then counts
# the suite and the harness together. The file .xs_cover names this test for
# that reason.
#
# However the objects were built, with counters or with a sanitizer, the
# link is tried with what such objects ask for until one links.

plan skip_all => 'this is not tried where the compiler is not called as cc is' if $^O eq 'MSWin32';

my @sources = sort glob 'src/*.c';
my @objects = map { (my $o = $_) =~ s/\.c\z/$Config{_o}/; $o } @sources;
plan skip_all => 'ctest/main.c is not here' unless -f 'ctest/main.c' && @sources;
my @unbuilt = grep { !-f $objects[$_] || -M $objects[$_] > -M $sources[$_] } 0 .. $#sources;
plan skip_all => 'the module is not built here, or not since ' . join(' ', map { $sources[$_] } @unbuilt[ 0 .. ($#unbuilt < 2 ? $#unbuilt : 2) ]) . ' was changed'
    if @unbuilt;

my ($symprim) = grep { -f "$_/symprim.c" } grep { defined } $ENV{SYMPRIM_SRC}, '../Crypt-Symmetric-Primitives/src';
my ($imgpix)  = grep { -f "$_/../include/imgpix/abi.h" } grep { defined } $ENV{IMGPIX_SRC}, '../Image-Pixels/src';
plan skip_all => 'the sources of Crypt::Symmetric::Primitives are not beside this: SYMPRIM_SRC says where they are' unless $symprim;
plan skip_all => 'the sources of Image::Pixels are not beside this: IMGPIX_SRC says where they are' unless $imgpix;
$_ = Cwd::abs_path($_) for $symprim, $imgpix;

my $cc   = $Config{cc};
my $here = Cwd::getcwd();
my $work = File::Temp::tempdir(CLEANUP => 1);
my $exe  = File::Spec->catfile($work, "linked$Config{_exe}");

# A command run in a directory, with all it says.
sub ran {
    my ($in, @command) = @_;
    my $pid = open my $from, '-|';
    die "cannot run $command[0]: $!" unless defined $pid;
    if (!$pid) {
        open STDERR, '>&', \*STDOUT or exit 127;
        chdir $in or exit 127;
        exec { $command[0] } @command or exit 127;
    }
    local $/;
    my $said = <$from>;
    close $from;
    return ($said // '', $?);
}

# The harness and what the engine stands on are compiled with no counters and
# no sanitizer, each tree in a directory of its own: nothing of theirs is
# counted, and no file of counters is left beside the sources.
my @include = ("-I$here/include", "-I$symprim/../include", "-I$imgpix/../include");
my @made;
for my $part ([ harness => "$here/ctest/main.c" ], [ symprim => sort glob "$symprim/*.c" ], [ imgpix => sort glob "$imgpix/*.c" ]) {
    my ($name, @from) = @$part;
    my $dir = File::Spec->catdir($work, $name);
    mkdir $dir or die "cannot make $dir: $!";
    my ($said, $ended) = ran($dir, $cc, @include, '-c', @from);
    is($ended, 0, $name eq 'harness' ? 'ctest/main.c compiles by itself' : 'and so do the ' . scalar(@from) . " sources of $name")
        or BAIL_OUT("the compiler said: $said");
    push @made, sort glob File::Spec->catfile($dir, "*$Config{_o}");
}

# What the objects ask of the link: nothing, the counters' runtime, or a
# sanitizer's.
my ($linked, @said);
for my $with ([], ['--coverage'], ['-fsanitize=address'], [ '-fsanitize=address', '--coverage' ], ['-fsanitize=address,undefined']) {
    unlink $exe;
    my ($said, $ended) = ran($here, $cc, @$with, '-o', $exe, @made, @objects);
    if ($ended == 0 && -x $exe) {
        $linked = $with;
        last;
    }
    push @said, $said;
}
SKIP: {
    skip 'the objects of this build link with nothing that was tried: ' . join(' ', split ' ', substr $said[0] // '', 0, 300), 4 unless $linked;
    pass('and they link with the ' . scalar(@objects) . ' objects the module was built from' . (@$linked ? ", which ask for @$linked" : ''));

    my ($tap, $harness_ended) = ran($here, $exe);
    my @ok   = $tap =~ /^ok \d+/mg;
    my @not  = $tap =~ /^(not ok \d+.*)$/mg;
    my ($planned) = $tap =~ /^1\.\.(\d+)\s*$/m;
    is_deeply(\@not, [], 'not one check of the harness fails on them');
    cmp_ok(scalar @ok, '>=', 550, scalar(@ok) . ' checks pass') and is(scalar(@ok) + scalar(@not), $planned, 'which is every check it has');
    is($harness_ended, 0, 'and it ends well') or diag(substr $tap, -600);
}

done_testing;
