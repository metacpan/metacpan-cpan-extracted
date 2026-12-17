#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(write_file);
use Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust;

my $T     = 'Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust';
my $key   = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGzH7efwD326eZsNjfaDTIZP1oLFQ4bJO+ZrmvaPQhYa';
my $print = 'SHA256:5CnBPDbl0fw2VpWt4EMK3Y8JbYyE9Dac0oL6jN8jgj4';

is_deeply(
	$T->can('parse_allowed_signers')->(
			  "# signers\n\n"
			. qq{jdoe,asmith namespaces="dangernoodle-job",valid-before="20270101Z" $key jdoe\@laptop\n}
			. "ops $key\n"
			. qq{*\@example.com cert-authority $key\n}
			. "broken line\n"
	),
	[
		{
			fingerprint    => $print,
			algorithm      => 'ssh-ed25519',
			principals     => 'asmith,jdoe',
			namespaces     => 'dangernoodle-job',
			valid_after    => undef,
			valid_before   => '20270101Z',
			cert_authority => 0,
		},
		{
			fingerprint    => $print,
			algorithm      => 'ssh-ed25519',
			principals     => 'ops',
			namespaces     => undef,
			valid_after    => undef,
			valid_before   => undef,
			cert_authority => 0,
		},
		{
			fingerprint    => $print,
			algorithm      => 'ssh-ed25519',
			principals     => '*@example.com',
			namespaces     => undef,
			valid_after    => undef,
			valid_before   => undef,
			cert_authority => 1,
		},
	],
	'parsed, the fingerprint as ssh-keygen gives it, comments and junk skipped'
);

my $dir     = tempdir( CLEANUP => 1 );
my $signers = "$dir/allowed_signers";
write_file( $signers, "jdoe $key\n" );
my $keyring = {
	job_id    => 41,
	not_after => 2000,
	keys      => [ { user => 'asmith', public_key => $key, valid_before => '2027-01-01T00:00:00Z' } ],
};
my %settings = (
	required_signatures => 2,
	job_types           => [ 'inventory', 'package' ],
	file_paths          => ['/etc/motd'],
	file_checks         => 1,
	inventory           => { bmc => 0, packages => 1 },
);

my $report   = {};
my %versions = ( library => '0.0.1', areas => { cpu => '0.0.1' }, sections => { cpus => '55c357087510ef8e' } );
$T->can('add')->(
	$report,
	allowed_signers => $signers,
	keyring         => $keyring,
	settings        => \%settings,
	versions        => \%versions,
	now             => 1000
);
is_deeply(
	[ map { [ @{$_}{qw(source principals active valid_before namespaces)} ] } @{ $report->{trust_keys} } ],
	[
		[ 'allowed_signers', 'jdoe',   1, undef,             undef ],
		[ 'keyring',         'asmith', 1, '20270101000000Z', undef ],
	],
	'the file\'s and the keyring\'s'
);
is_deeply(
	$report->{agent_settings},
	[
		{
			signing_enforced    => 1,
			allowed_signers     => $signers,
			required_signatures => 2,
			unsigned_job_types  => 'inventory,sneck_fetch,cmdb_push',
			job_types           => 'inventory,package',
			file_paths          => ['/etc/motd'],
			file_checks         => 1,
			signing_name        => undef,
			keyring_job_id      => 41,
			keyring_not_after   => 2000,
			inventory           => { bmc => 0, packages => 1 },
			versions            => \%versions,
		}
	],
	'settings, defaults filled in'
);

$report = {};
$T->can('add')->( $report, allowed_signers => $signers, keyring => $keyring, settings => {}, now => 3000 );
is( $report->{trust_keys}[1]{active}, 0, 'a keyring that ran out' );

$report = {};
$T->can('add')->( $report, allowed_signers => undef, keyring => $keyring, settings => {} );
is_deeply( $report->{trust_keys}, [], 'nothing trusted without allowed_signers' );
is( $report->{agent_settings}[0]{signing_enforced}, 0,     'not enforced' );
is( $report->{agent_settings}[0]{job_types},        undef, 'all job types' );
is( $report->{agent_settings}[0]{versions},         undef, 'no versions unless given' );

$report = {};
$T->can('add')->( $report, allowed_signers => "$dir/nope", settings => {} );
is_deeply( $report->{skipped}, ['trust_keys'], 'skipped when it can not be read' );
like( $report->{system}{raw}{errors}{trust_keys}, qr/failed to read/, 'with why' );
ok( $report->{agent_settings}, 'settings still sent' );

done_testing;
