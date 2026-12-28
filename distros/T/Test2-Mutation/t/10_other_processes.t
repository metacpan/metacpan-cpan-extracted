use v5.38;
use Test2::V0;
use lib 't/lib';
use Project qw(mutate statuses);

subtest 'a test that starts another perl' => sub {
    local $ENV{PERL5LIB} = join ':', grep { length } '/from/the/user', $ENV{PERL5LIB} // '';
    my $result           = mutate(
        'lib/My.pm' => "package My;\nsub f { return \$_[0] > 1 ? 'big' : 'small' }\n1;",
        't/my.t'    => <<~'PERL',
            use Test2::V0;
            use My;
            is My::f(2), 'big';
            chdir '/';    # so it has to be the whole path
            is scalar(`$^X -MMy -e 'print My::f(2)'`), 'big';
            like $ENV{PERL5LIB}, qr{/lib:/from/the/user}, 'after the ones of the distribution';
            done_testing;
            PERL
    );
    is $result->{broken}, [], 'it finds the module, as with prove';
    is statuses($result), [ '2:21 > -> >= survived', '2:21 > -> <= killed', '2:25 ? -> not ? killed' ], 'the mutants';
};

subtest 'an operator that only another process reaches' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    # Slow enough to start again, with what the first run has seen
    my $result = mutate(
        'lib/My.pm' => "package My;\nsub here { return \$_[0] > 1 ? 1 : 0 }\nsub there { return \$_[0] > 1 ? 1 : 0 }\n1;",
        't/my.t'    => <<~'PERL',
            use Test2::V0;
            use My;
            my $pid = fork // die;
            if (!$pid) { My::there(5); require POSIX; POSIX::_exit(0) }
            waitpid $pid, 0;
            is My::here(5), 1;
            my $end = 0.3 + (times)[0]; 1 while (times)[0] < $end;
            ok 1;
            done_testing;
            PERL
    );
    is \@warnings, [], 'no warnings';
    is $result->{broken}, [], 'the test can be used';
    is [ grep { /\A3:/ } statuses($result)->@* ], [ map { "$_ not tried" } '3:25 > -> >=', '3:25 > -> <=', '3:29 ? -> not ?' ], 'it says what it could not try';
};

done_testing;
