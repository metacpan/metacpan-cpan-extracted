use v5.40;
use Test2::V1 -ipP;
use blib;
use Parataxis;
#
Parataxis::run sub {
    my $fiber = Parataxis->spawn(
        sub {
            my $val = 'hello world';
            Parataxis->yield('yielding');
            return 'matched' if $val =~ /hello/;
            return 'not matched';
        }
    );
    my $res = $fiber->await();
    is $res, 'matched', 'Regex match after yield works';
    Parataxis::stop();
};
Parataxis::run(
    sub {
        Parataxis->spawn(
            sub {
                my $str = 'hello world';
                ok $str =~ /hello/, 'Regex match in fiber';
            }
        )->await;
    }
);
#
done_testing();
