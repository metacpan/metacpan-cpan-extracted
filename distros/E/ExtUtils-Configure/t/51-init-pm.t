use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

my %files = (
    'lib/A.pm'            => Fixture::module('A', '0.03'),
    'lib/A/B.pod'         => "=head1 NAME\n\nA::B - a page\n\n=cut\n",
    'include/a_abi.h'     => "#define A_ABI_VERSION 1\n",
    'include/deep/more.h' => "#define MORE 1\n",
    'MANIFEST'            => "MANIFEST\n",
    'Makefile.PL'         => "1;\n",
);

my $dir = Fixture::dist(%files);
Fixture::configure($dir, NAME => 'A', VERSION_FROM => 'lib/A.pm',
    provides => [ 'include/a_abi.h', 'include/deep/*.h' ]);
my $makefile = Fixture::read_file("$dir/Makefile");

my ($to_inst) = $makefile =~ /^TO_INST_PM = ((?:.*\\\n)*.*)$/m;
my %pm = map { $_ => 1 } grep { $_ ne '\\' } split ' ', $to_inst;
ok($pm{'lib/A.pm'}, "PM holds the module MakeMaker's scan found");
ok($pm{'lib/A/B.pod'}, 'and the page');
ok($pm{'include/a_abi.h'}, 'and the header');
ok($pm{'include/deep/more.h'}, 'and the header a glob named');
ok($pm{'Install/Configure.txt'}, 'and the record');

like($makefile, qr{'?include/a_abi\.h'? '?\$\(INST_ARCHLIB\)/\$\(FULLEXT\)/Install/a_abi\.h},
    'the header goes under $(INST_ARCHLIB)/$(FULLEXT)/Install/');
like($makefile, qr{'?include/deep/more\.h'? '?\$\(INST_ARCHLIB\)/\$\(FULLEXT\)/Install/more\.h},
    'a header under a subdirectory goes there by its base name');
like($makefile, qr{'?Install/Configure\.txt'? '?\$\(INST_ARCHLIB\)/\$\(FULLEXT\)/Install/Configure\.txt},
    'and the record beside them');
like($makefile, qr/Install\/Configure\.txt/, 'the record is in the clean list');

is(Fixture::read_file("$dir/Install/Configure.txt"),
    "ExtUtils::Configure 1\nname A\nversion 0.03\nheader a_abi.h\nheader more.h\nlink 0\nlibs \n",
    'the record is written when the call runs, with the version read from the module');

my ($exit, $said) = Fixture::make($dir);
is($exit, 0, 'make runs') or diag $said;
ok(-f "$dir/blib/arch/A/Install/a_abi.h", 'the header is in blib/arch/A/Install/');
ok(-f "$dir/blib/arch/A/Install/more.h", 'and the second');
ok(-f "$dir/blib/arch/A/Install/Configure.txt", 'and the record');
ok(-f "$dir/blib/lib/A.pm", 'and the module is where it always was');
ok(!-e "$dir/blib/arch/A/Install/Files.pm", 'and no Files.pm is written');

my $two = Fixture::dist(%files, 'other/a_abi.h' => "\n");
ok(!eval { Fixture::configure($two, NAME => 'A', provides => [ 'include/a_abi.h', 'other/a_abi.h' ]); 1 },
    'two headers of one base name are refused');
like($@, qr/two headers named a_abi\.h/, 'and named');

ok(!eval { Fixture::configure($two, NAME => 'A', provides => ['include/gone.h']); 1 }, 'a header that is not there is refused');
like($@, qr/provides names 'include\/gone\.h', which is not there/, 'and named');

my $with_libs = Fixture::dist(%files);
Fixture::configure($with_libs, NAME => 'A', VERSION => '1.5',
    provides => { headers => ['include/a_abi.h'], libs => '-lz', link => 1 },
    uses     => [ { name => 'No::Such::Provider::Here', optional => 1 } ]);
is(Fixture::read_file("$with_libs/Install/Configure.txt"),
    "ExtUtils::Configure 1\nname A\nversion 1.5\nheader a_abi.h\nlink 1\nlibs -lz\n",
    'provides as a hash: libs and link are written, and an optional provider that was not found is not');

done_testing;
