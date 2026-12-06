use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

my $compiler = Fixture::compiler_or_skip();

my $needs_define = "#ifndef EUC_RUNG\n#error not this rung\n#endif\nint main(void) { return 0; }\n";
my $maths = "#include <math.h>\nint main(int argc, char **argv) { (void)argv; return (int)(log((double)argc) * 0.0); }\n";

{
    my $answer = Fixture::probe(
        { name => 'p', code => $needs_define, try => [ '', '-DEUC_OTHER', '-DEUC_RUNG', '-DEUC_LATER -DEUC_RUNG' ] },
        compiler => $compiler,
    )->{answers}{p};
    ok($answer->{found}, 'a later rung passes');
    is($answer->{rung}, '-DEUC_RUNG', 'the first rung that passes is the one kept');
    is($answer->{cflags}, '-DEUC_RUNG', 'a rung that is not a library is a compiler flag');
    is($answer->{libs}, '', 'and no library');
}

{
    my $got = Fixture::probe(
        { name => 'p', code => $maths, try => [ '-leuc_no_such_library', '-lm' ] },
        compiler => $compiler,
    );
    my $answer = $got->{answers}{p};
    ok($answer->{found}, 'the rung after a library that is not there passes');
    is($answer->{rung}, '-lm', 'the rung');
    is($answer->{libs}, '-lm', 'a rung that is a library is a library');
    like($got->{said}, qr/probe p \.+ yes \(-lm\)/, 'the line on the screen names the rung');
}

{
    my $answer = Fixture::probe(
        { name => 'p', code => $needs_define, try => [ '', '-DEUC_OTHER' ] },
        compiler => $compiler,
    )->{answers}{p};
    ok(!$answer->{found}, 'no rung passes, no');
    is($answer->{rung}, '', 'and no rung is kept');
}

{
    my $answer = Fixture::probe(
        { name => 'p', code => $needs_define, cflags => '-DEUC_RUNG', libs => '-lm' },
        compiler => $compiler,
    )->{answers}{p};
    ok($answer->{found}, 'cflags of the probe are on every rung');
    is($answer->{cflags}, '-DEUC_RUNG', 'and are in the answer');
    is($answer->{libs}, '-lm', 'as its libs are');
}

my $dir = Fixture::dist('lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'));
Fixture::in_dir($dir, sub {
    my (undef, $args) = Fixture::quietly(sub {
        ExtUtils::Configure::arguments(
            NAME   => 'Some::Dist',
            LIBS   => ['-lz'],
            probes => [
                { name => 'one', code => $maths, try => ['-lm'], define => 'HAVE_ONE' },
                { name => 'two', code => $maths, try => ['-lm'], define => 'HAVE_TWO' },
                { name => 'not', code => $needs_define, absent => 'NO_RUNG' },
            ],
        );
    });
    is_deeply($args->{LIBS}, ['-lz -lm'], 'the rung reaches LIBS once, after what the file gave');
    is($args->{DEFINE}, '-DHAVE_ONE -DHAVE_TWO -DNO_RUNG', 'names found and names absent reach DEFINE');
    like($args->{clean}{FILES}, qr/\bconfigure\.log\b/, 'the log is in the clean list');
    ok(ExtUtils::Configure->answer('one')->{found}, 'answer gives a probe back by name');
    ok(!ExtUtils::Configure->answer('not')->{found}, 'and a no');
    is(ExtUtils::Configure->answer('nothing'), undef, 'and nothing for a name that was not asked');
});

opendir my $dh, $dir or die $!;
my @left = sort grep { !/\A\.\.?\z/ } readdir $dh;
closedir $dh;
is_deeply(\@left, [ 'configure.log', 'lib' ], 'the dist holds the log and nothing else new');

done_testing;
