#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::App;

# vuln list's columns, with the call to the daemon and the printing
# stood in for.

my $app = Monitoring::Sneck::DangerNoodle::App->new;
my ($vuln) = $app->prepare_command('vuln');
isa_ok( $vuln, 'Monitoring::Sneck::DangerNoodle::App::Command::vuln' );

my @rows = (
	{
		full_name => 'web:freebsd:web01',
		package   => 'py311-setuptools',
		vuln_id   => '690144e9-4f88-11f1-982e-00a098b42aeb',
		cves      => 'CVE-2025-47273',
		source    => 'pkg audit',
		age       => 60,
	}
);
my %table;
{
	no warnings 'redefine';
	local *Monitoring::Sneck::DangerNoodle::App::Command::vuln::call        = sub { return { rows => [@rows] } };
	local *Monitoring::Sneck::DangerNoodle::App::Command::vuln::print_table = sub {
		my ( $self, %args ) = @_;
		%table = %args;
	};

	$vuln->action_list( {} );
	ok( !grep( { $_ eq 'cves' } @{ $table{columns} } ), 'no cves column by default' );

	$vuln->action_list( { show_cves => 1 } );
	my @columns = @{ $table{columns} };
	my ($at) = grep { $columns[$_] eq 'cves' } 0 .. $#columns;
	ok( defined($at), 'cves column with --show-cves' );
	is( $columns[ $at - 1 ],   'vuln_id',        'right after vuln_id' );
	is( $table{rows}[0]{cves}, 'CVE-2025-47273', 'rows carry the CVEs' );
	ok( grep( { $_ eq 'exposure' } @{ $table{columns} } ),   'exposure column' );
	ok( grep( { $_ eq 'exposed_on' } @{ $table{columns} } ), 'exposed_on column' );

	is_deeply( $vuln->_args( { exposed => 1 } )->{exposure}, ['listening'], '--exposed' );
	is_deeply( $vuln->_args( { exposed => 0 } )->{exposure}, [qw(local running installed unknown)], '--no-exposed' );
	is_deeply( $vuln->_args( { running => 1 } )->{exposure}, [qw(listening local running)], '--running' );
	is_deeply( $vuln->_args( { exposure => ['local,running'] } )->{exposure}, [qw(local running)], '--exposure' );
	ok( !exists( $vuln->_args( {} )->{exposure} ), 'none by default' );
}

done_testing;
