#!perl
# the shipped sshd rule takes a line of any parser of the syslog shape, the
# JSON ones included
use 5.006;
use strict;
use warnings;
use Test::More;

use App::Baphomet::Rules ();
use Log::Parser          ();

if ( !-d 'share/rules' ) {
	plan skip_all => 'no rules dir found... not running from the dist root?';
}

my $rules = App::Baphomet::Rules->new( rules_dir => 'share/rules', shipped => 0 );
my $sshd  = $rules->load('syslog/sshd');

my %lines = (
	'journal' =>
		'{"_HOSTNAME":"mail01","SYSLOG_IDENTIFIER":"sshd-session","_PID":"66891","PRIORITY":"6","MESSAGE":"Invalid user moth3r from 216.137.179.214 port 34640"}',
	'json_syslog' =>
		'{"PROGRAM":"sshd-session","PRIORITY":"info","PID":"66891","MESSAGE":"Invalid user moth3r from 216.137.179.214 port 34640","HOST":"mail01"}',
);

foreach my $parser ( sort( keys(%lines) ) ) {
	my $found = $sshd->check( Log::Parser::parse( $parser, $lines{$parser} ) );
	ok( defined($found), 'syslog/sshd matches a ' . $parser . ' line' );
	is( $found->{data}{SRC}, '216.137.179.214', '... and captures the offender' );
}

done_testing;
