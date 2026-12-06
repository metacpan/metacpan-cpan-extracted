use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();
use ExtUtils::Configure::Rules ();

Fixture::compiler_or_skip();

my $dir = Fixture::xs_dist();
my @call = (
    NAME         => 'Some::Dist',
    VERSION_FROM => 'lib/Some/Dist.pm',
    INC          => '-Iinclude',
    objects      => ['src/*.c'],
);
Fixture::configure($dir, @call);

my ($exit, $said) = Fixture::make($dir);
is($exit, 0, 'with nothing changed make runs') or diag $said;
is_deeply([ Fixture::in_dir($dir, sub { ExtUtils::Configure::Rules::stale('Makefile') }) ], [], 'and nothing is stale');

my $module = Fixture::read_file("$dir/lib/Some/Dist.pm");
(my $bumped = $module) =~ s/0\.01/0.02/ or die;
Fixture::write_file("$dir/lib/Some/Dist.pm", $bumped);
($exit, $said) = Fixture::make($dir);
isnt($exit, 0, 'after the version is changed make stops');
like($said, qr/^ExtUtils::Configure: lib\/Some\/Dist\.pm is now 0\.02 and the Makefile was written for 0\.01$/m,
    'and prints the file and both versions');
like($said, qr/^ExtUtils::Configure: run perl Makefile\.PL$/m, 'and what to do');
unlike($said, qr/Cleaning current config|rebuilt/, 'and cleans nothing and rebuilds no Makefile');
ok(-d "$dir/blib", 'blib is still there');

($exit, $said) = Fixture::make($dir, 'distdir');
isnt($exit, 0, 'make distdir stops too, so no tarball is named for the old version');

Fixture::configure($dir, @call);
($exit, $said) = Fixture::make($dir);
is($exit, 0, 'after perl Makefile.PL it runs') or diag $said;

Fixture::write_file("$dir/include/added.h", "\n");
($exit, $said) = Fixture::make($dir);
isnt($exit, 0, 'after a header is added make stops');
like($said, qr/^ExtUtils::Configure: include\/added\.h is new since the Makefile was written$/m, "and prints the header's name");

unlink "$dir/include/added.h", "$dir/src/b.c" or die $!;
Fixture::write_file("$dir/include/another.h", "\n");
is_deeply([ Fixture::in_dir($dir, sub { ExtUtils::Configure::Rules::stale('Makefile') }) ],
    [ 'include/another.h is new since the Makefile was written', 'src/b.c is gone since the Makefile was written' ],
    'stale gives a sentence for each file that is new and each that is gone');
unlink "$dir/include/another.h" or die $!;
($exit, $said) = Fixture::make($dir);
isnt($exit, 0, 'after a source is gone make stops');
like($said, qr/^ExtUtils::Configure: src\/b\.c is gone since the Makefile was written$|^\S*make\S*: .*src\/b\.c/m,
    'and the source is named, by the check or by a make that looks for its sources first');

SKIP: {
    my @lines = eval {
        require ExtUtils::MM_Win32;
        map {
            my $mm = bless { MAKE => $_ }, 'ExtUtils::MM_Win32';
            ExtUtils::Configure::Rules::postamble($mm, { objects => [], stale => 1, lib => 'C:\\some\\lib' });
        } qw(gmake dmake nmake);
    };
    skip "MakeMaker $ExtUtils::MakeMaker::VERSION does not write a Windows one-liner here", 2 unless @lines == 3;
    unlike("@lines", qr/[\^@]/, 'on Windows the check is written with no character the command prompt escapes');
    like($lines[0], qr/-MExtUtils::Configure::Rules -e "?ExtUtils::Configure::Rules::fresh"? -- \$\(FIRST_MAKEFILE\)/,
        'and takes the Makefile from its arguments');
}

my $pure = Fixture::dist('lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'),
    'MANIFEST' => "MANIFEST\n", 'Makefile.PL' => "1;\n");
Fixture::configure($pure, NAME => 'Some::Dist', VERSION_FROM => 'lib/Some/Dist.pm');
($exit, $said) = Fixture::make($pure);
is($exit, 0, 'a pure-Perl dist builds') or diag $said;
Fixture::write_file("$pure/lib/Some/Dist.pm", Fixture::module('Some::Dist', '0.03'));
($exit, $said) = Fixture::make($pure);
isnt($exit, 0, 'and stops for a changed version as well');
like($said, qr/is now 0\.03 and the Makefile was written for 0\.01/, 'with both versions');

is_deeply([ ExtUtils::Configure::Rules::stale("$dir/no-such-makefile") ], [], 'no Makefile to read, nothing said');

{
    my ($status, $printed) = Fixture::child($pure, sub { ExtUtils::Configure::Rules::fresh('Makefile') });
    is($status, 1, 'fresh, which the Makefile calls, exits 1 where the dist no longer fits');
    like($printed, qr/^ExtUtils::Configure: lib\/Some\/Dist\.pm is now 0\.03.*\nExtUtils::Configure: run perl Makefile\.PL$/m, 'after printing each sentence and what to do');
    Fixture::configure($pure, NAME => 'Some::Dist', VERSION_FROM => 'lib/Some/Dist.pm');
    ($status, $printed) = Fixture::child($pure, sub { print 'returned ', ExtUtils::Configure::Rules::fresh('Makefile') });
    is($status, 7, 'and returns where it does');
    is($printed, 'returned 1', 'true, with nothing printed');
    ($status, $printed) = Fixture::child($pure, sub { local @ARGV = ('Makefile'); print 'returned ', ExtUtils::Configure::Rules::fresh() });
    is($printed, 'returned 1', 'and with no argument it reads the Makefile named first in @ARGV');
}

done_testing;
