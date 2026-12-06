use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $dir = Fixture::xs_dist();
Fixture::configure($dir,
    NAME         => 'Some::Dist',
    VERSION_FROM => 'lib/Some/Dist.pm',
    INC          => '-Iinclude',
    objects      => ['src/*.c'],
);

my ($exit, $said) = Fixture::make($dir);
is($exit, 0, 'the dist builds') or diag $said;
ok(-f "$dir/src/a$Config{_o}", 'src/a.o is in src/');
ok(-f "$dir/src/b$Config{_o}", 'src/b.o is in src/');
ok(!-f "$dir/a$Config{_o}", 'and not at the top');
is(Fixture::answer($dir), '42', 'the module loads and calls into both objects');

sleep 2;
my $header = Fixture::read_file("$dir/include/engine.h");
$header =~ s/ENGINE_BASE 40/ENGINE_BASE 50/ or die;
Fixture::write_file("$dir/include/engine.h", $header);
($exit, $said) = Fixture::make($dir);
is($exit, 0, 'after a header is changed it builds again') or diag $said;
like($said, qr{src/a\.c}, 'src/a is compiled again');
like($said, qr{src/b\.c}, 'and src/b, which does not use what changed');
like($said, qr{\bDist\.c\b}i, "and the dist's own object, in whichever case make prints its name");
is(Fixture::answer($dir), '52', 'and it is linked again: the new value is what comes back');

($exit, $said) = Fixture::make($dir);
unlike($said, qr{src/a\.c}, 'with nothing changed nothing is compiled');

($exit, $said) = Fixture::make($dir, 'clean');
ok(!-f "$dir/src/a$Config{_o}", 'make clean removes the objects under src/');

done_testing;
