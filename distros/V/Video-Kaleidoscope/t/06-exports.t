#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Video::Kaleidoscope ();

# Nothing is put in a caller's namespace unless it is asked for. The one
# function can be asked for by name, and :all asks for it.

my @public = qw(kaleidoscope);

{
    no warnings 'once';
    is_deeply([ sort @Video::Kaleidoscope::EXPORT_OK ], [ sort @public ], 'one name may be asked for');
    is_deeply([@Video::Kaleidoscope::EXPORT], [], 'and none comes unasked');
    is_deeply([ sort keys %Video::Kaleidoscope::EXPORT_TAGS ], ['all'], 'there is one tag');
    is_deeply([ sort @{ $Video::Kaleidoscope::EXPORT_TAGS{all} } ], [ sort @public ], 'which is the one name');
}

my $nth = 0;
sub asked {
    my ($asks) = @_;
    my $package = 'Video::Kaleidoscope::Asker' . ++$nth;
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, @_ };
    my $lived = eval "package $package; use Video::Kaleidoscope $asks; 1";
    my $why = $@ . join '', @warned;
    no strict 'refs';
    return ($lived, $why, [ grep { defined &{"${package}::$_"} } @public, qw(_kaleidoscope _scene _errors _allocator_hook about frame write play writer) ]);
}

my @cases = (
    [ '',                  [],        'nothing asked for' ],
    [ '()',                [],        'an empty list' ],
    [ 'qw(kaleidoscope)',  [@public], 'kaleidoscope' ],
    [ 'qw(:all)',          [@public], ':all' ],
);
for my $case (@cases) {
    my ($asks, $want, $what) = @$case;
    my ($lived, $why, $got) = asked($asks);
    ok($lived, "$what: the module loads") or diag $why;
    is_deeply([ sort @$got ], [ sort @$want ], 'and the caller has exactly what it asked for');
}
for my $asks ('qw(_kaleidoscope)', 'qw(frame)', 'qw(writer)', 'qw(nothing_of_the_kind)', 'qw(:none)') {
    my ($lived, $why) = asked($asks);
    ok(!$lived, "$asks is not given") and like($why, qr/\S/, 'and the reason is said');
}

# The methods are where a kaleidoscope looks for them.
ok(Video::Kaleidoscope->can($_), "a kaleidoscope can $_") for qw(about frame write play mirrors_hold decodes);
ok(Video::Kaleidoscope->CLONE_SKIP, 'and is not copied into a new thread');

done_testing;
