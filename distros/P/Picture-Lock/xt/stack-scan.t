#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Temp ();

# What a call that works with a click or a key leaves on its stack.
# tools/stack-scan/stackscan.c runs each such call on a stack that was
# painted first, and then searches the whole of it for the clicks, their
# corners, the keys and what the seal makes of them. A whole lock and a whole
# unlock are run that way too, with every piece of memory they gave back
# kept as it was and searched as well. The engine wipes the
# stack below every such call (include/piclock/wipe.h), and this holds it to
# that: nothing is left, built with no optimisation and with all of it, and
# the work of the deepest call fits well inside what is wiped. tools/ is
# kept beside the source and is not in the tarball.

my $scanner = 'tools/stack-scan/stackscan.c';
plan skip_all => "$scanner is not here" unless -f $scanner;
plan skip_all => 'a stack of its own for a thread is not to be had here' if $^O eq 'MSWin32';

my ($symprim) = grep { -f "$_/symprim.c" } grep { defined } $ENV{SYMPRIM_SRC}, '../Crypt-Symmetric-Primitives/src';
my ($imgpix)  = grep { -f "$_/../include/imgpix/abi.h" } grep { defined } $ENV{IMGPIX_SRC}, '../Image-Pixels/src';
plan skip_all => 'the sources of Crypt::Symmetric::Primitives are not beside this: SYMPRIM_SRC says where they are' unless $symprim;
plan skip_all => 'the headers of Image::Pixels are not beside this: IMGPIX_SRC says where its src is' unless $imgpix;

my $cc  = $ENV{CC} || $Config{cc} || 'cc';
my $dir = File::Temp::tempdir(CLEANUP => 1);

# One build of the scanner with the engine and the primitives, and one run.
sub scanned {
    my ($name, @flags) = @_;
    my @build = ($cc, '-std=c99', @flags, '-Iinclude', "-I$symprim/../include", "-I$imgpix/../include",
        '-o', "$dir/$name", $scanner, glob('src/*.c'), glob("$symprim/*.c"));
    my $built = `@build 2>&1`;
    return { built => 0, said => $built } if $?;
    my $said = `"$dir/$name" 2>&1`;
    my ($calls, $kinds) = $said =~ /^(\d+) calls, (\d+) kinds of secret left behind in all$/m;
    my ($deepest, $wiped) = $said =~ /^the deepest call used (\d+) bytes of stack, and the stack is wiped for (\d+) below each$/m;
    return { built => 1, status => $?, said => $said, calls => $calls, kinds => $kinds, deepest => $deepest, wiped => $wiped,
        seen => scalar($said =~ /^the control: a key left on purpose\s+seen, as it must be/m),
        seen_given_back => scalar($said =~ /^the control: a key in memory that was given back\s+seen, as it must be/m),
        wrong => scalar(() = $said =~ /WRONG ANSWER|\bNOT [A-Z]|DID NOT/g) };
}

my $probe = scanned('probe', '-O0');
plan skip_all => "the scanner does not build here with $cc" unless $probe->{built};

for my $level ('-O0', '-O3') {
    my $run = $level eq '-O0' ? $probe : scanned('scan' . substr($level, 1), $level);
    ok($run->{built} && $run->{status} == 0, "the scanner builds and runs at $level") or diag $run->{said};
    ok($run->{seen}, "$level: a key that is left on the stack on purpose is found there, so the search is not blind");
    ok($run->{seen_given_back}, "$level: and so is one left in memory that was given back");
    is($run->{wrong}, 0, "$level: every one of the $run->{calls} calls answered as it should");
    is($run->{kinds}, 0, "$level: and none of them left a click, a corner or a key on its stack, or in memory it gave back")
        or diag join "\n", grep { /LEFT after|SECRETS LEFT/ } split /\n/, $run->{said};
}

# The work alone: the same with next to nothing wiped, which is how deep the
# deepest call goes by itself, and which shows what the wipe is there for.
{
    my $bare = scanned('bare', '-O3', '-DPICLOCK_STACK_DEAD=64');
    my $kept = scanned('kept', '-O0', '-DPICLOCK_STACK_DEAD=64');
    open my $header, '<', 'include/piclock/wipe.h' or die "cannot read include/piclock/wipe.h: $!";
    my ($wiped) = join('', <$header>) =~ /^#define PICLOCK_STACK_DEAD (\d+)$/m;
    close $header;
    ok($bare->{built} && $kept->{built}, 'the scanner builds with the wipe made next to nothing');
    my ($deepest) = sort { $b <=> $a } $bare->{deepest} // 0, $kept->{deepest} // 0;
    cmp_ok($deepest, '<=', $wiped * 3 / 4, "the work of the deepest call uses $deepest bytes of stack, inside three quarters of the $wiped that are wiped");
    note "with next to nothing wiped, $bare->{kinds} kinds of secret are left at -O3 and $kept->{kinds} at -O0: that is what the wipe takes away";
}

done_testing;
