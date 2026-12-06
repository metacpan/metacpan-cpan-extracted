use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $dir = Fixture::xs_dist();
my @call = (NAME => 'Some::Dist', VERSION_FROM => 'lib/Some/Dist.pm', objects => ['src/*.c']);

Fixture::configure($dir, @call, postamble => "from_the_key :\n\t\$(NOECHO) \$(NOOP)\n");
my $makefile = Fixture::read_file("$dir/Makefile");
like($makefile, qr/^from_the_key :$/m, 'text under the key is in the Makefile');
ok(index($makefile, 'configure_fresh :') < index($makefile, 'from_the_key :'), "after the module's own");

Fixture::configure($dir, @call, postamble => sub { return 'from_the_code : ' . ref($_[0]) =~ /PACK|MM|MY/ ? "from_the_code :\n" : "wrong :\n" });
like(Fixture::read_file("$dir/Makefile"), qr/^from_the_code :$/m, 'a code reference is called with the MakeMaker object');

{
    no warnings qw(once redefine);
    *MY::postamble = sub { return "from_the_file :\n\t\$(NOECHO) \$(NOOP)\n" };
}
Fixture::configure($dir, @call, postamble => "from_the_key :\n");
$makefile = Fixture::read_file("$dir/Makefile");
my @at = map { index $makefile, $_ } 'configure_fresh :', 'from_the_key :', 'from_the_file :';
ok($at[0] > 0 && $at[0] < $at[1] && $at[1] < $at[2],
    "the module's rules, then the key's text, then the text of a MY::postamble the file defined");

Fixture::configure($dir, @call);
$makefile = Fixture::read_file("$dir/Makefile");
my @times = $makefile =~ /^configure_fresh :$/mg;
is(scalar @times, 1, "a later call in the same process writes the module's rules once");
unlike($makefile, qr/^from_the_file :$/m, 'and a MY::postamble is spent by the call that used it, as MakeMaker has it');

{
    no warnings qw(once redefine);
    *MY::postamble = sub { return "from_a_later_file :\n" };
}
Fixture::configure($dir, @call);
$makefile = Fixture::read_file("$dir/Makefile");
like($makefile, qr/^from_a_later_file :$/m, 'a MY::postamble defined later is the one called');

Fixture::configure($dir, @call, postamble => { SOME => 'thing' });
like(Fixture::read_file("$dir/Makefile"), qr/^configure_fresh :$/m, "a postamble hash is MakeMaker's, and the module's rules are still written");

done_testing;
