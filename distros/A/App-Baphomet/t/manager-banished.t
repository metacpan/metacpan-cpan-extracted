#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Path qw( make_path );
use App::Baphomet ();

# the manager's banished answer, what Ereshkigal holds and what the gallas have
# pending, and what it logs of a galla that died

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/syslog' );
open( my $fh, '>', $dir . '/rules/syslog/sshd.yaml' ) || die($!);
print $fh "---\nrule_gates:\n  - daemons: [ sshd ]\n  - message_regexp: [ 'bad thing from %%%%SRC%%%%' ]\n  - ban_var: [ SRC ]\n";
close($fh);

my $group = getgrgid( ( split( /\s+/, $) ) )[0] );
open( $fh, '>', $dir . '/config.toml' ) || die($!);
print $fh "run_base_dir = \"$dir/run\"\nrules_dir = \"$dir/rules\"\nsocket_group = \"$group\"\n";
foreach my $kur ( 'sshd', 'smtp', 'ftp', 'web' ) {
	print $fh "[kur.$kur]\n[kur.$kur.log]\nlog = \"$dir/log\"\nparser = \"bsd_syslog\"\nrule = \"syslog/sshd\"\n";
}
close($fh);

my $baphomet = App::Baphomet->new( 'config' => $dir . '/config.toml' );

# Ereshkigal, answering banned with four lists and status_kur with a gate
my %lists = (
	'sshd' => {
		'banned'             => ['192.0.2.7'],
		'expires'            => { '192.0.2.7' => 0 },
		'banned_cidr'        => ['198.51.100.0/24'],
		'cidr_expires'       => { '198.51.100.0/24' => 1784070000 },
		'unban_retries'      => 0,
		'cidr_unban_retries' => 0,
	},
	'smtp'   => { 'error' => 'timed out' },
	'ftp'    => { 'banned' => [], 'expires' => {}, 'banned_cidr' => [], 'cidr_expires' => {} },
	'nginx'  => { 'banned' => [], 'expires' => {}, 'banned_cidr' => ['203.0.113.0/24'], 'cidr_expires' => { '203.0.113.0/24' => 0 } },
	'apache' => { 'error' => 'not running' },
);

package MockEreshkigal;

sub call {
	my ( $self, %call ) = @_;
	return {
		'status' => 'ok',
		'result' => $call{command} eq 'banned' ? { 'kurs' => \%lists } : { 'fan_out' => [ 'nginx', 'apache', 'caddy' ] },
	};
}

package main;

# the gallas... sshd and web answer, ftp does not, and smtp is not running
my %answers = (
	'sshd' => [ { 'pending_bans' => ['192.0.2.8'], 'pending_cidr_bans' => ['192.0.2.128/25'] } ],
	'web'  => [ { 'pending_bans' => [],            'pending_cidr_bans' => [] } ],
	'ftp'  => [ undef, 'no answer' ],
);
foreach my $name ( keys(%answers) ) {
	$baphomet->{gallas}{$name}{pid} = $$;
}

no warnings 'redefine';
local *App::Baphomet::_ereshkigal_client = sub { return bless( {}, 'MockEreshkigal' ); };
local *App::Baphomet::_galla_ask         = sub {
	my ( $self, $names, $command, $ctx, $fold, $reply ) = @_;
	foreach my $name ( @{$names} ) {
		$fold->( $name, @{ $answers{$name} } );
	}
	return $reply->();
};

my $kurs = $baphomet->_cmd_banished( {}, undef )->{kurs};
is_deeply(
	$kurs->{sshd},
	{
		'banned'       => ['192.0.2.7'],
		'expires'      => { '192.0.2.7' => 0 },
		'banned_cidr'  => ['198.51.100.0/24'],
		'cidr_expires' => { '198.51.100.0/24' => 1784070000 },
		'pending'      => ['192.0.2.8'],
		'pending_cidr' => ['192.0.2.128/25'],
	},
	'a kur has the networks it holds and those pending beside the IPs'
);
is_deeply(
	$kurs->{smtp},
	{ 'error' => 'timed out', 'pending_error' => 'not running' },
	'one Ereshkigal could not read says so, and that its galla is not running'
);
is_deeply(
	$kurs->{ftp},
	{ 'banned' => [], 'expires' => {}, 'banned_cidr' => [], 'cidr_expires' => {}, 'pending_error' => 'no answer' },
	'as does one whose galla did not answer'
);
is_deeply(
	$kurs->{web},
	{
		'fan_out' => [ 'nginx', 'apache', 'caddy' ],
		'members' => {
			'nginx'  => { 'banned' => [], 'expires' => {}, 'banned_cidr' => ['203.0.113.0/24'], 'cidr_expires' => { '203.0.113.0/24' => 0 } },
			'apache' => { 'error'  => 'not running' },
			'caddy'  => { 'error'  => 'not among the banned lists' },
		},
		'pending'      => [],
		'pending_cidr' => [],
	},
	'and the members of a gate the same'
);

#
# how a galla ended
#

my @logged;
local *App::Baphomet::log_drek = sub { push( @logged, $_[1] ); return; };

# reaps a child ending as the passed sub has it, with it not to be restarted, and
# returns what was logged
sub reaped {
	my ($ending) = @_;

	my $pid = fork();
	if ( !defined($pid) ) {
		die( 'fork failed... ' . $! );
	}
	if ( !$pid ) {
		$ending->();
	}
	waitpid( $pid, 0 );

	@logged = ();
	$baphomet->_galla_exited( 'sshd', $pid, $?, undef );
	return $logged[0] =~ s/PID $pid/PID/r;
} ## end sub reaped

is( reaped( sub { kill( 'KILL', $$ ); sleep(10); } ), 'galla "sshd" PID was killed by signal 9', 'a galla a signal killed is logged as that' );
is( reaped( sub { require POSIX; POSIX::_exit(3); } ), 'galla "sshd" PID exited with 3', 'one that exited by its code' );
is( reaped( sub { require POSIX; POSIX::_exit(0); } ), 'galla "sshd" PID exited with 0', 'zero included' );

done_testing;
