#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use Monitoring::Sneck::DangerNoodle::App;

# inventory history's changes, with the call to the daemon and the
# printing stood in for.
my $app = Monitoring::Sneck::DangerNoodle::App->new;
my ($inventory) = $app->prepare_command('inventory');

my @rows = (
	{
		id         => 1,
		type       => 'poudriere_jails',
		key        => 'poudriere_jails|builder',
		time       => '2026-11-01 00:00:00+00',
		changed_by => 'agent:www:build:builder-01',
		old        =>
			{ key => 'poudriere_jails|builder', data => { name => 'builder', version => '14.1' }, raw => { a => 1 } },
		new =>
			{ key => 'poudriere_jails|builder', data => { name => 'builder', version => '14.2' }, raw => { a => 2 } },
	},
	{
		id         => 2,
		type       => 'services',
		key        => 'nginx',
		time       => '2026-11-01 00:00:01+00',
		changed_by => 'agent:www:build:builder-01',
		old        => { name => 'nginx', running => 1, vars => { nginx_enable => 'YES' } },
		new        => { name => 'nginx', running => 0, vars => { nginx_enable => 'YES', nginx_flags => '-q' } },
	},
);

my %table;
{
	no warnings qw(redefine once);
	local *Monitoring::Sneck::DangerNoodle::App::Command::inventory::call        = sub { return { rows => [@rows] } };
	local *Monitoring::Sneck::DangerNoodle::App::Command::inventory::print_table = sub {
		my ( $self, %args ) = @_;
		%table = %args;
	};
	$inventory->action_history( {}, 'www:build:builder-01' );
}
is( $table{rows}[0]{changes}, 'data.version: 14.1 -> 14.2', 'a area row diffed field by field, raw left out' );
is( $table{rows}[1]{changes}, "running: 1 -> 0\nvars.nginx_flags:  -> -q", 'a hash field diffed key by key' );

done_testing;
