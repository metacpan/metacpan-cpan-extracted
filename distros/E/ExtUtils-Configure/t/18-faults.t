use strict;
use warnings;
use Test::More;
use ExtUtils::Configure ();
use ExtUtils::Configure::Probe ();

sub fault {
    my ($like, $said, @probes) = @_;
    my $ok = eval { ExtUtils::Configure::Probe::check(\@probes); 1 };
    ok(!$ok, $said);
    like($@, $like, 'and it is named');
}

my %good = (name => 'good', code => 'x');

ok(ExtUtils::Configure::Probe::check([ \%good ]), 'a good probe passes');
ok(ExtUtils::Configure::Probe::check([]), 'as does none');

fault(qr/probe number 2: it has no name/, 'no name', \%good, { code => 'x' });
fault(qr/probe number 1: it is not a hash/, 'not a hash', 'code');
fault(qr/probe 'good': the name is used twice/, 'a name twice', \%good, { %good });
fault(qr/probe 'p': it has no kind/, 'no kind', { name => 'p', depth => 'link' });
fault(qr/probe 'p': it has more than one kind: code header/, 'two kinds',
    { name => 'p', code => 'x', header => 'a.h' });
fault(qr/probe 'p': 'defin' is not a key of a probe/, 'an unknown key',
    { name => 'p', code => 'x', defin => 'X' });
fault(qr/probe 'p': 'linked' is not a depth/, 'an unknown depth',
    { name => 'p', code => 'x', depth => 'linked' });
fault(qr/probe 'p': 'xs' is not a way to build/, 'an unknown as',
    { name => 'p', code => 'x', as => 'xs' });
fault(qr/probe 'p': 'LIBS' is not a place a flag goes/, 'an unknown to',
    { name => 'p', flag => '-x', to => 'LIBS' });
fault(qr/probe 'p': 'needs' names 'later', which is not an earlier probe/, 'needs a later probe',
    { name => 'p', code => 'x', needs => 'later' }, { name => 'later', code => 'x' });
fault(qr/probe 'p': 'with' names 'nobody'/, 'with nobody',
    { name => 'p', code => 'x', with => [ 'nobody' ] });
fault(qr/probe 'p': 'needs' names 'p'/, 'needs itself', { name => 'p', code => 'x', needs => 'p' });
fault(qr/probe 'p': 'sub' is not a code reference/, 'a sub that is not code',
    { name => 'p', sub => 'x' });
fault(qr/probe 'p': 'member' is not a struct and a member/, 'a member of one word',
    { name => 'p', member => 'st_mtim' });
fault(qr/probe 'p': 'first' is not a list of probes/, 'a first of nothing',
    { name => 'p', first => [] });
fault(qr/probe 'p', choice 2: it has no kind/, 'a choice with no kind',
    { name => 'p', first => [ { code => 'x' }, { define => 'X' } ] });
fault(qr/probe 'p', choice 1: 'first' is inside 'first'/, 'a first inside a first',
    { name => 'p', first => [ { first => [ { code => 'x' } ] } ] });

ok(ExtUtils::Configure::Probe::check([
    \%good,
    { name => 'after', code => 'x', needs => 'good', with => [ 'good' ] },
    { name => 'choice', first => [ { code => 'x', define => 'A' }, { header => 'b.h', define => 'B' } ] },
]), 'needs and with of an earlier probe, and a first, pass');

ok(ExtUtils::Configure::Probe::check([ { name => q{p}, lib => q{z}, code => q{x}, libs => q{-lz} } ]),
    q{a lib probe may have a source of its own});
fault(qr/probe .p.: it has more than one kind: header lib/, q{a lib probe may not be another kind too},
    { name => q{p}, lib => q{z}, header => q{z.h} });

ok(!eval { ExtUtils::Configure::arguments(NAME => 'A::B', probes => [ { name => 'p' } ]); 1 },
    'the call dies for a malformed probe');
like($@, qr/probe 'p': it has no kind/, 'and names it');
ok(!-e 'configure.log', 'before anything is written or built');

done_testing;
