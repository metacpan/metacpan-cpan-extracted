use strict;
use warnings;
use Test::More;
use ExtUtils::Configure ();

my %base = (
    NAME               => 'Some::Dist',
    AUTHOR             => [ 'One <one@example.com>', 'Two <two@example.com>' ],
    LICENSE            => 'artistic_2',
    MIN_PERL_VERSION   => '5.008003',
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '0' },
    BUILD_REQUIRES     => { 'Build::Thing' => '1.5' },
    TEST_REQUIRES      => { 'Test::More' => '0.88', 'Shared::Thing' => '2' },
    PREREQ_PM          => { 'Shared::Thing' => '3' },
    META_MERGE         => {
        'meta-spec' => { version => 2 },
        prereqs     => { runtime => { recommends => { 'Nice::Thing' => '0' } } },
    },
);

sub at { return ExtUtils::Configure::fold({ %base, @_[1 .. $#_] }, $_[0]) }

{
    my $new = at('7.70');
    is_deeply($new, \%base, 'a new MakeMaker is handed every key as it was given');
    isnt($new->{PREREQ_PM}, $base{PREREQ_PM}, 'the fold works on a copy of PREREQ_PM');
}

ok(exists at('6.64')->{TEST_REQUIRES}, 'TEST_REQUIRES stays at 6.64');
{
    my $old = at('6.63_02');
    ok(!exists $old->{TEST_REQUIRES}, 'TEST_REQUIRES is gone just below 6.64');
    is($old->{PREREQ_PM}{'Test::More'}, '0.88', 'and its modules are in PREREQ_PM');
    is($old->{PREREQ_PM}{'Shared::Thing'}, '3', 'a higher floor already in PREREQ_PM is kept');
    is($base{PREREQ_PM}{'Test::More'}, undef, 'the PREREQ_PM that was given is not written to');
}

is(ref at('6.57_05')->{AUTHOR}, 'ARRAY', 'an AUTHOR array stays an array at 6.57_05');
is(at('6.56')->{AUTHOR}, 'One <one@example.com>, Two <two@example.com>',
    'an AUTHOR array is one string at 6.56');
is(at('6.56', AUTHOR => 'One')->{AUTHOR}, 'One', 'an AUTHOR string is left as it is');

ok(exists at('6.55_03')->{BUILD_REQUIRES}, 'BUILD_REQUIRES stays at 6.55_03');
{
    my $old = at('6.55_02');
    ok(!exists $old->{BUILD_REQUIRES}, 'BUILD_REQUIRES is gone at 6.55_02');
    is($old->{PREREQ_PM}{'Build::Thing'}, '1.5', 'and its module is in PREREQ_PM');
}

ok(exists at('6.52')->{CONFIGURE_REQUIRES}, 'CONFIGURE_REQUIRES stays at 6.52');
ok(!exists at('6.51')->{CONFIGURE_REQUIRES}, 'CONFIGURE_REQUIRES is gone at 6.51');

ok(exists at('6.48')->{MIN_PERL_VERSION}, 'MIN_PERL_VERSION stays at 6.48');
ok(!exists at('6.47')->{MIN_PERL_VERSION}, 'MIN_PERL_VERSION is gone at 6.47');

ok(exists at('6.68')->{META_MERGE}, 'a META_MERGE of meta-spec 2 stays at 6.68');
ok(!exists at('6.66')->{META_MERGE}, 'a META_MERGE of meta-spec 2 is gone at 6.66');
{
    my %plain = (META_MERGE => { resources => { repository => 'https://example.com/r' } });
    ok(exists at('6.46', %plain)->{META_MERGE}, 'a META_MERGE with no meta-spec stays at 6.46');
    ok(!exists at('6.45', %plain)->{META_MERGE}, 'and is gone at 6.45');
}

ok(exists at('6.31')->{LICENSE}, 'LICENSE stays at 6.31');
ok(!exists at('6.30')->{LICENSE}, 'LICENSE is gone at 6.30');

{
    my @stopped;
    no warnings 'redefine';
    local *ExtUtils::Configure::stop = sub { push @stopped, @_; return };
    at('7.12', XSMULTI => 1);
    is(scalar @stopped, 0, 'XSMULTI passes at 7.12');
    at('7.10_02', XSMULTI => 1);
    is(scalar @stopped, 1, 'XSMULTI is refused at 7.10_02');
    like($stopped[0], qr/XSMULTI.*7\.12.*7\.10_02/s, 'and the sentence names both versions');
    at('7.10');
    is(scalar @stopped, 1, 'a dist with no XSMULTI is not refused at 7.10');
}

done_testing;
