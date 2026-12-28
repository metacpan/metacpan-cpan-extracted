#!perl
# the gallas asked with out a JSONUnix context to defer through, as at shutdown,
# and how the answer to a command is read, be it from a galla or Ereshkigal
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Path qw( make_path );

BEGIN {
	eval { require Ereshkigal::Client; };
	if ($@) {
		plan skip_all => 'Ereshkigal::Client not available';
	}
}

use POE;
use POE::Component::Server::JSONUnix ();
use App::Baphomet                    ();

# short, AF_UNIX paths being bound at 104
my $dir = tempdir( 'bphXXXXXX', TMPDIR => 1, CLEANUP => 1 );
make_path( $dir . '/rules/syslog', $dir . '/run' );
open( my $rule_fh, '>', $dir . '/rules/syslog/bad.yaml' ) || die($!);
print $rule_fh "---\nrule_gates:\n  - daemons: [ sshd ]\n  - message_regexp:\n      - 'bad from %%%%SRC%%%%'\n  - ban_var: [ SRC ]\n";
close($rule_fh);
my $group = getgrgid( ( split( /\s+/, $) ) )[0] );

open( my $config_fh, '>', $dir . '/config.toml' ) || die($!);
print $config_fh qq{run_base_dir = "$dir/run"\nrules_dir = "$dir/rules"\nsocket_group = "$group"\ntimeout = 2\n};
foreach my $name ( 'sshd', 'web', 'wedged', 'gone' ) {
	print $config_fh qq{[kur.$name.auth]\nlog = "$dir/log"\nrule = "syslog/bad"\n};
}
close($config_fh);

my $baphomet = App::Baphomet->new( 'config' => $dir . '/config.toml' );
foreach my $name ( 'sshd', 'web', 'wedged', 'gone' ) {
	$baphomet->{gallas}{$name}{pid} = $$;
}

# there being no sessions yet, this only keeps POE from warning that it never was
POE::Kernel->run;

# in a child, as a blocking ask holds up the loop of the process it is in. wedged
# takes the command and never answers
my $server_pid = fork();
die( 'fork failed... ' . $! ) if !defined($server_pid);
if ( !$server_pid ) {
	foreach my $name ( 'sshd', 'web', 'wedged' ) {
		POE::Component::Server::JSONUnix->spawn(
			'socket_path' => $baphomet->galla_socket_path($name),
			'alias'       => 'fake_galla_' . $name,
			'commands'    => {
				'accused' => sub {
					if ( $name eq 'wedged' ) { return; }
					if ( $name eq 'web' )    { die("not today\n"); }
					return { 'accused' => { '9.9.9.9' => { 'galla' => $name } } };
				},
			},
		);
	}
	POE::Kernel->run;
	exit(0);
} ## end if ( !$server_pid )

END {
	if ($server_pid) {
		local $?;
		kill( 'KILL', $server_pid );
		waitpid( $server_pid, 0 );
	}
}

foreach ( 1 .. 100 ) {
	last if 3 == grep { -S $baphomet->galla_socket_path($_) } ( 'sshd', 'web', 'wedged' );
	select( undef, undef, undef, 0.1 );
}

my $started = time;
my $gallas  = $baphomet->_cmd_fanout( {}, 'accused' )->{gallas};
my $took    = time - $started;
is( $gallas->{sshd}{accused}{'9.9.9.9'}{galla}, 'sshd', 'a galla is asked and answers' );
ok( !exists( $gallas->{sshd}{error} ), 'with no error' );
like( $gallas->{web}{error},  qr/not today/,        'one that refuses has why' );
is( $gallas->{wedged}{error}, 'request timed out',  'one that does not answer times out' );
like( $gallas->{gone}{error}, qr/^cannot connect to '\Q$dir\E\/run\/galla\/gone\.sock'/, 'one that is not there names the socket' );
cmp_ok( $took, '<', 5, 'the timeout being shared' );

is_deeply( $baphomet->_galla_call_many( [], 'accused' ), {}, 'none to ask gives none' );

#
# reading a answer
#

my @read = (
	[ { 'status' => 'ok', 'result' => 7 }, [ 7, undef ], 'a ok one gives its result' ],
	[ { 'status' => 'ok' }, [ undef, undef ], 'a ok one with no result is no error' ],
	[ { 'status' => 'error', 'error' => 'no', 'result' => 7 }, [ undef, 'no' ], 'one that is not gives only its error' ],
	[ { 'status' => 'error' }, [ undef, 'no answer' ], 'or that there was none' ],
	[ {}, [ undef, 'no answer' ], 'as does a empty one' ],
	[ undef, [ undef, 'no answer' ], 'one that never came' ],
	[ 'text', [ undef, 'no answer' ], 'and one that is no envelope' ],
);
foreach my $case (@read) {
	my ( $response, $wanted, $says ) = @{$case};
	is_deeply( [ App::Baphomet::_envelope_answer($response) ], $wanted, $says );

	my $client = bless( { 'response' => $response }, 'MockEreshkigal' );
	my $got    = eval { App::Baphomet::_ereshkigal_call( $client, 'banned' ); };
	if ( defined( $wanted->[1] ) ) {
		is( $@, 'Ereshkigal refused "banned"... ' . $wanted->[1] . "\n", 'and from Ereshkigal it dies with that' );
	} else {
		is_deeply( [ $got, $@ ], [ $wanted->[0], '' ], 'and from Ereshkigal the same' );
	}
} ## end foreach my $case (@read)

sub MockEreshkigal::call { return $_[0]{response}; }

done_testing;
