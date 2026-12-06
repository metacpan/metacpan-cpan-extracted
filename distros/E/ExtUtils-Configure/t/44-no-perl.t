use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $dir = Fixture::xs_dist();
Fixture::configure($dir,
    NAME         => 'Some::Dist',
    VERSION_FROM => 'lib/Some/Dist.pm',
    INC          => '-Iinclude',
    objects      => {
        'src/a.c' => { perl => 0, ccflags => '-DENGINE_EXTRA=5' },
        'src/b.c' => { ccflags => '-DENGINE_UNUSED=1' },
    },
);
my $makefile = Fixture::read_file("$dir/Makefile");

my ($plain) = $makefile =~ /^src\/a\$\(OBJ_EXT\) : .*\n\t(.*)$/m;
like($plain, qr/\A\$\(CC\) -c /, 'an object with no perl in it is built by the compiler');
unlike($plain, qr/CCCMD|PERL_INC|CCFLAGS/, "with none of perl's flags");
like($plain, qr/\$\(INC\).*\$\(DEFINE\)/, "with the dist's INC and DEFINE");
like($plain, qr/ -DENGINE_EXTRA=5 src\/a\.c -o src\/a\$\(OBJ_EXT\)\z/, 'and with flags of its own');

my ($perl) = $makefile =~ /^src\/b\$\(OBJ_EXT\) : .*\n\t(.*)$/m;
like($perl, qr/\A\$\(CCCMD\) .* -DENGINE_UNUSED=1 src\/b\.c -o /, "an object with perl in it keeps MakeMaker's command and takes its flags too");

my ($exit, $said) = Fixture::make($dir);
is($exit, 0, 'it builds') or diag $said;
is(Fixture::answer($dir), '47', 'and the flag reached the one object it was given to');

done_testing;
