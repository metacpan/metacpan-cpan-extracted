use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Compiler ();

my $dir = Fixture::dist();
my $log = "$dir/the.log";
my $calls = 0;
my $compiler = ExtUtils::Configure::Compiler->new(
    log    => $log,
    fresh  => 1,
    runner => sub { $calls++; return (1, 'the stub was called') },
);

my $plain = "int main(void) { return 0; }\n";

sub ask {
    my ($env, %probe) = @_;
    return Fixture::probe({ name => 'zlib', code => $plain, define => 'HAVE_Z', absent => 'NO_Z', %probe },
        compiler => $compiler, env => $env);
}

{
    my $got = ask({ MY_NO_ZLIB => 1 }, off => 'MY_NO_ZLIB');
    my $answer = $got->{answers}{zlib};
    ok(!$answer->{found}, 'off: the answer is no');
    is($answer->{why}, 'off', 'why is off');
    is($answer->{define}, 'NO_Z', 'the absent name is set, as for any no');
    is($calls, 0, 'the compiler is not called');
    like($got->{said}, qr/probe zlib \.+ no \(off: MY_NO_ZLIB\)/, 'the screen names the switch');
    like(Fixture::read_file($log), qr/== probe zlib ==\nanswer: no \(off\)/, 'the log says so');
}

{
    ask({ MY_NO_ZLIB => 0 }, off => 'MY_NO_ZLIB');
    is($calls, 1, 'a switch that is set and false does not turn it off');
}

for my $without ('zlib', 'http3,zlib', 'http3, zlib', ' zlib ') {
    $calls = 0;
    my $got = ask({ EXTUTILS_CONFIGURE_WITHOUT => $without });
    is($got->{answers}{zlib}{why}, 'off', "EXTUTILS_CONFIGURE_WITHOUT='$without' turns it off");
    is($calls, 0, 'and the compiler is not called');
    like($got->{said}, qr/off: EXTUTILS_CONFIGURE_WITHOUT/, 'and the screen names it');
}

{
    $calls = 0;
    my $got = ask({ EXTUTILS_CONFIGURE_WITHOUT => 'zlibber,http3' });
    is($got->{answers}{zlib}{why}, 'failed', 'a name that only begins the same does not');
    is($calls, 1, 'and the compiler is called');
}

done_testing;
