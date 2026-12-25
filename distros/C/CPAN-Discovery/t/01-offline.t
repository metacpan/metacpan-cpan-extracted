use strict;
use warnings;
use Test::More;
use JSON::PP ();
use CPAN::Discovery;
my $all = CPAN::Discovery->search;
ok(@$all >= 15, 'catalogue');
is(CPAN::Discovery->lookup('HTTP::Tiny')->{version}, '0.096', 'distribution version');
ok(!defined CPAN::Discovery->lookup('JSON::PP')->{minimum_perl},'unknown preserved');
ok(!defined CPAN::Discovery->lookup('json::pp'),'case sensitive');
is_deeply(CPAN::Discovery->search('.*'), [], 'literal search');
my $first = CPAN::Discovery->search('json')->[0];
$first->{module}='changed';
is(CPAN::Discovery->lookup('JSON::PP')->{module}, 'JSON::PP','fresh record');
for my $m (@$all) {
    like($m->{release_source},qr{^https://metacpan.org/},$m->{module});
    ok($m->{sampled_reports} >= $m->{sampled_passes},'sample counts');
}
open my $cmd, '-|', $^X, '-Ilib', 'bin/cpan-discovery', '--json', 'json::pp' or die $!;
my $rows = JSON::PP::decode_json(do {local $/; <$cmd>});
ok(close($cmd),'CLI success');
is_deeply($rows,[CPAN::Discovery->lookup('JSON::PP')],'CLI matches API');
done_testing;
