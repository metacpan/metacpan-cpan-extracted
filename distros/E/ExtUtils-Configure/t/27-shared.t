use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Compiler ();

Fixture::compiler_or_skip();
my $dir = Fixture::dist();

sub ask {
    my ($os, %probe) = @_;
    my $compiler = ExtUtils::Configure::Compiler->new(log => "$dir/log", fresh => 1);
    my $answer = Fixture::probe({ name => 'lto', flag => '-O1', depth => 'shared', %probe },
        compiler => $compiler, (defined $os ? (os => $os) : ()))->{answers}{lto};
    my @commands = Fixture::read_file("$dir/log") =~ /^command: (.*)$/mg;
    return ($answer, @commands);
}

SKIP: {
    skip "at depth shared the answer on $^O is no and nothing is run", 7 if $^O =~ /\A(?:MSWin32|cygwin)\z/;

    my ($answer, @commands) = ask(undef, to => 'OPTIMIZE');
    ok($answer->{found}, 'a plain flag passes at depth shared');
    is(scalar @commands, 2, 'in two steps');
    like($commands[0], qr/ -Werror -O1 /, 'the step that compiles has the flag');
    unlike($commands[1], qr/-O1/, 'the step that links has no trace of it');

    ($answer, @commands) = ask(undef, to => [ 'OPTIMIZE', 'link' ]);
    ok($answer->{found}, 'with the link named under to, it passes');
    like($commands[1], qr/ -O1 /, 'and the step that links has the flag too');

    ok(!(ask(undef, flag => q{-fno-such-flag-euc}))[0]->{found}, 'a made-up flag does not pass');
}

for my $os (qw(MSWin32 cygwin)) {
    my ($answer, @commands) = ask($os);
    ok(!$answer->{found}, "on $os the answer is no");
    is(scalar @commands, 0, 'and nothing is run');
}

done_testing;
