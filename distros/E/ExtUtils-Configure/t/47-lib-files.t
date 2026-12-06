use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

my %files = (
    'lib/Some/Dist.pm'        => Fixture::module('Some::Dist', '0.01'),
    'lib/Some/Dist/Guide.pod' => "=head1 NAME\n\nSome::Dist::Guide - a page\n\n=cut\n",
    'lib/Some/Dist/words.txt' => "words\n",
    'lib/Some/Dist/table.c'   => "int kept;\n",
    'lib/Some/Dist/XS.xs'     => "MODULE = Some::Dist::XS  PACKAGE = Some::Dist::XS\n",
    'lib/Some/Dist/XS.c'      => "int made_from_the_xs;\n",
    'lib/Some/Dist/XS.o'      => "object\n",
    'lib/Some/Dist/XS.bs'     => "bootstrap\n",
    'lib/Some/Dist/XS.gcda'   => "counters\n",
    'lib/Some/Dist/XS.gcno'   => "notes\n",
    'MANIFEST'                => "MANIFEST\n",
    'Makefile.PL'             => "1;\n",
);

sub installed {
    my (@more) = @_;
    my $dir = Fixture::dist(%files);
    Fixture::configure($dir, NAME => 'Some::Dist', VERSION_FROM => 'lib/Some/Dist.pm', @more);
    my ($to_inst) = Fixture::read_file("$dir/Makefile") =~ /^TO_INST_PM = ((?:.*\\\n)*.*)$/m;
    return { map { $_ => 1 } grep { $_ ne '\\' } split ' ', $to_inst };
}

{
    my $pm = installed();
    ok($pm->{'lib/Some/Dist.pm'}, "MakeMaker's own scan: the module");
    ok($pm->{'lib/Some/Dist/Guide.pod'}, 'the page');
    ok($pm->{'lib/Some/Dist/words.txt'}, 'and every other file under lib/, which is what its scan takes');
    ok($pm->{'lib/Some/Dist/table.c'}, 'a .c file with no .xs beside it among them');
    ok(!$pm->{"lib/Some/Dist/XS.$_"}, "the module takes .$_ out") for qw(o bs gcda gcno);
    ok(!$pm->{'lib/Some/Dist/XS.c'}, 'and a .c that was made from the .xs beside it');
}

{
    my $pm = installed(PM => {
        'lib/Some/Dist.pm'      => '$(INST_LIB)/Some/Dist.pm',
        'lib/Some/Dist/XS.gcda' => '$(INST_LIB)/Some/Dist/XS.gcda',
    });
    ok($pm->{'lib/Some/Dist.pm'}, 'a PM the file gave keeps its module');
    ok(!$pm->{'lib/Some/Dist/XS.gcda'}, 'and loses a counter file that was listed in it');
    ok(!$pm->{'lib/Some/Dist/words.txt'}, 'and is not scanned for more, as MakeMaker has it');
}

done_testing;
