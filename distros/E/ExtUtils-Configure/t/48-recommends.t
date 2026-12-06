use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

sub args {
    my (@more) = @_;
    return Fixture::as_new_makemaker(sub { ExtUtils::Configure::arguments(NAME => 'Some::Dist', @more) });
}

{
    my $meta = args(recommends => { 'Term::ReadKey' => '0' })->{META_MERGE};
    is($meta->{'meta-spec'}{version}, 2, 'meta-spec 2');
    is_deeply($meta->{prereqs}, { runtime => { recommends => { 'Term::ReadKey' => '0' } } },
        'a bare hash is runtime recommends');
}

{
    my %given = (
        'meta-spec' => { version => 2 },
        resources   => { repository => { url => 'https://example.com/r.git' } },
        prereqs     => { runtime => { recommends => { 'Old::One' => '1' }, suggests => { 'S' => '0' } } },
    );
    my $meta = args(
        META_MERGE => \%given,
        recommends => { runtime => { 'New::One' => '2' }, test => { 'Test::Thing' => '0' } },
    )->{META_MERGE};
    is($meta->{resources}{repository}{url}, 'https://example.com/r.git', 'a META_MERGE the file gave keeps its other keys');
    is_deeply($meta->{prereqs}{runtime}{recommends}, { 'Old::One' => '1', 'New::One' => '2' }, 'runtime recommends are added to');
    is_deeply($meta->{prereqs}{runtime}{suggests}, { 'S' => '0' }, 'other relations are kept');
    is_deeply($meta->{prereqs}{test}{recommends}, { 'Test::Thing' => '0' }, 'test recommends are written');
    ok(!exists $given{prereqs}{test}, 'the hash that was given is not written to');
}

ok(!exists args()->{META_MERGE}, 'no recommends, no META_MERGE');
ok(!exists args(recommends => {})->{META_MERGE}, 'nor for an empty one');

my $dir = Fixture::dist('lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'), 'MANIFEST' => "MANIFEST\n");
Fixture::configure($dir, NAME => 'Some::Dist', VERSION_FROM => 'lib/Some/Dist.pm',
    recommends => { 'Term::ReadKey' => '2.30' });
SKIP: {
    my $meta = Fixture::mymeta($dir);
    skip "MakeMaker $ExtUtils::MakeMaker::VERSION writes no MYMETA.json of meta-spec 2", 1
        unless defined $meta && eval { ExtUtils::MakeMaker->VERSION('6.68'); 1 };
    like($meta, qr/"recommends"\s*:\s*\{\s*"Term::ReadKey"\s*:\s*"2\.30"/, 'and MYMETA.json holds it');
}

done_testing;
