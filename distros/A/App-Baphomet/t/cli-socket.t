#!perl
# which manager stop and status talk to... the one of the config they are given,
# and never some other one because that config could not be read. the client is
# stood in for whole, so nothing here can reach a manager running on this host
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );

BEGIN {
	eval { require App::Cmd::Tester; };
	if ($@) {
		plan skip_all => 'App::Cmd::Tester not available';
	}
}

use App::Baphomet::App ();

my @called;
{
	no warnings 'redefine';
	*POE::Component::Server::JSONUnix::BlockingClient::new = sub {
		my ( $class, %args ) = @_;
		return bless( {%args}, $class );
	};
	*POE::Component::Server::JSONUnix::BlockingClient::authenticate = sub { return { 'status' => 'ok' }; };
	*POE::Component::Server::JSONUnix::BlockingClient::call         = sub {
		my ( $self, %args ) = @_;
		push( @called, $args{command} . ' ' . $self->{socket_path} );
		return { 'status' => 'ok', 'result' => {} };
	};
}

my $dir = tempdir( CLEANUP => 1 );

sub config_of {
	my ( $name, $toml ) = @_;

	open( my $fh, '>', $dir . '/' . $name ) || die($!);
	print $fh $toml;
	close($fh);
	return $dir . '/' . $name;
}

# runs the CLI, returning what was called and the result
sub ran {
	my (@argv) = @_;

	@called = ();
	my $result = App::Cmd::Tester->test_app( 'App::Baphomet::App', [@argv] );
	return ( join( ', ', @called ), $result );
}

my $default = '/var/run/baphomet/socket';
my $other   = config_of( 'other.toml',   "run_base_dir = \"$dir/other\"\n" );
my $plain   = config_of( 'plain.toml',   "timeout = 5\n" );
my $invalid = config_of( 'invalid.toml', "run_base_dir = \"$dir/other\"\nmax_score = \"lots\"\n[kur.x]\nnope = 1\n" );
my $broken  = config_of( 'broken.toml',  "run_base_dir = \n[[[\n" );
my $listed  = config_of( 'listed.toml',  "run_base_dir = [ \"$dir/other\" ]\n" );
my $empty   = config_of( 'empty.toml',   "run_base_dir = \"\"\n" );

foreach my $command ( 'stop', 'status' ) {
	is(
		( ran( $command, '--config', $other ) )[0],
		"$command $dir/other/socket",
		$command . ' goes by the run_base_dir of its config'
	);
	is( ( ran( $command, '--config', $plain ) )[0], "$command $default", '... the default one when it sets none' );
	is(
		( ran( $command, '--config', $invalid ) )[0],
		"$command $dir/other/socket",
		'... even of a config start would refuse'
	);
	is( ( ran( '-s', '/x/sock', $command, '--config', $other ) )[0], "$command /x/sock", '... a -s going over it' );
	is(
		( ran( '-s', '/x/sock', $command, '--config', $dir . '/none.toml' ) )[0],
		"$command /x/sock",
		'... and needing no config'
	);
	is(
		( ran( '-s', $default, $command, '--config', $other ) )[0],
		"$command $default",
		'... the default one named as well'
	);

	foreach my $unusable ( $dir . '/none.toml', $broken, $listed, $empty ) {
		my ( $called, $result ) = ran( $command, '--config', $unusable );
		is( $called, '', $command . ' calls nobody for a config it can not use, ' . $unusable );
		isnt( $result->exit_code, 0, '... and fails' );
		like( $result->error, qr/can not tell the manager socket from the config "\Q$unusable\E"/, '... saying so' );
	}
} ## end foreach my $command ( 'stop', 'status' )

is(
	( ran( 'status', '--config', $other, '--all' ) )[0],
	"status_all $dir/other/socket",
	'status --all goes the same way'
);
is( ( ran( 'status', '--config', $other, 'sshd' ) )[0], "status_galla $dir/other/socket", 'and status of one galla' );
is( ( ran('watching') )[0],                    "watching $default", 'a command with no --config goes by -s alone' );
is( ( ran( '-s', '/x/sock', 'watching' ) )[0], 'watching /x/sock',  '... as ever' );

# with no --config the default one is read, which on this host may be anything,
# so its path is swapped for ones that are known
{
	require App::Baphomet::App::Command::stop;
	my $spec = \&App::Baphomet::App::Command::stop::opt_spec;
	my $path;
	no warnings 'redefine';
	local *App::Baphomet::App::Command::stop::opt_spec = sub {
		my @spec = $spec->();
		$spec[0][2] = { 'default' => $path };
		return @spec;
	};
	$path = $other;
	is( ( ran('stop') )[0], "stop $dir/other/socket", 'with no --config the default config is gone by' );
	$path = $dir . '/none.toml';
	is( ( ran('stop') )[0], "stop $default", 'and with none there, the default socket' );
	$path = $broken;
	is( ( ran('stop') )[0], "stop $default", 'as with one that does not parse' );
}

done_testing();
