#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Video::Frames ();

# Nothing is put in a caller's namespace unless it is asked for. Each of the
# eight functions can be asked for by name, and :all asks for the eight.

my @public = qw(writer reader player planes rgba coded meta amend);

{
    no warnings 'once';
    is_deeply([ sort @Video::Frames::EXPORT_OK ], [ sort @public ], 'eight names may be asked for');
    is_deeply([@Video::Frames::EXPORT], [], 'and none comes unasked');
    is_deeply([ sort keys %Video::Frames::EXPORT_TAGS ], ['all'], 'there is one tag');
    is_deeply([ sort @{ $Video::Frames::EXPORT_TAGS{all} } ], [ sort @public ], 'which is the eight');
}

my $nth = 0;
sub asked {
    my ($asks) = @_;
    my $package = 'Video::Frames::Asker' . ++$nth;
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, @_ };
    my $lived = eval "package $package; use Video::Frames $asks; 1";
    my $why = $@ . join '', @warned;
    no strict 'refs';
    return ($lived, $why, [ grep { defined &{"${package}::$_"} } @public, qw(_planes _errors _allocator_hook _abi_ptr _abi_items) ]);
}

my @cases = (
    [ '',                [],               'nothing asked for' ],
    [ '()',              [],               'an empty list' ],
    (map { [ "qw($_)", [$_], $_ ] } @public),
    [ 'qw(writer reader)', [qw(writer reader)], 'two of them' ],
    [ 'qw(coded planes rgba)', [qw(planes rgba coded)], 'the three of colour, in any order' ],
    [ 'qw(meta amend)', [qw(meta amend)], 'the two of metadata' ],
    [ 'qw(:all)',        [@public],        ':all' ],
);
for my $case (@cases) {
    my ($asks, $want, $what) = @$case;
    my ($lived, $why, $got) = asked($asks);
    ok($lived, "$what: the module loads") or diag $why;
    is_deeply([ sort @$got ], [ sort @$want ], 'and the caller has exactly what it asked for');
}
for my $asks ('qw(_planes)', 'qw(frame)', 'qw(nothing_of_the_kind)', 'qw(:none)') {
    my ($lived, $why) = asked($asks);
    ok(!$lived, "$asks is not given") and like($why, qr/\S/, 'and the reason is said');
}

# The methods are where the handles look for them, and nowhere else.
ok(Video::Frames::Writer->can($_), "a writer can $_") for qw(frame end abandon);
ok(Video::Frames::Reader->can($_), "a reader can $_") for qw(info frame planes meta data data_all);
ok(Video::Frames::Player->can($_), "a player can $_") for qw(kind size frame key end);
ok($_->can('CLONE_SKIP') && $_->CLONE_SKIP, "$_ is not copied into a new thread")
    for qw(Video::Frames::Writer Video::Frames::Reader Video::Frames::Player);

done_testing;
