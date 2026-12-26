#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

BEGIN {
	use_ok('Net::Firewall::BlockerHelper') || print "Bail out!\n";
}

# A failed operation must leave the backend's ban list as it was, so that trying
# again actually does the work again rather than being taken for already done.

my $dir         = tempdir( CLEANUP => 1 );
my $log         = $dir . '/log';
my $broken_flag = $dir . '/broken';
my $blocklist   = $dir . '/blocklist';
my $hosts_deny  = $dir . '/hosts.deny';

# Stands in for the commands. Logs each call, then fails anything not a read
# while the broken flag exists. The output keeps blank_reload_error happy and
# gives aws_wafv2 a lock token.
my $command = $dir . '/command';
open( my $command_fh, '>', $command ) || die( 'could not write "' . $command . '"... ' . $! );
print $command_fh '#!/bin/sh
echo "$*" >> "' . $log . '"
case "$*" in
	*get-ip-set*|*describe*|*"rule show"*) ;;
	*) if [ -e "' . $broken_flag . '" ]; then echo broken; exit 1; fi ;;
esac
echo "\"LockToken\": \"abc\""
';
close($command_fh);
chmod( 0755, $command );

# Stands in for LWP::UserAgent, logging and failing the same way.
{

	package FakeUserAgent;

	sub new { return bless( {}, 'FakeUserAgent' ); }

	sub request {
		my ( $self, $request ) = @_;
		open( my $fh, '>>', $log ) || die( 'could not write "' . $log . '"... ' . $! );
		print $fh $request->method . ' ' . $request->uri . "\n";
		close($fh);
		if ( -e $broken_flag ) {
			return HTTP::Response->new( 500, 'broken' );
		}
		return HTTP::Response->new( 200, 'OK', [ 'X-auth-access-token' => 'token' ], '{}' );
	}
}

# hosts_deny runs nothing, so it is broken by a directory sitting where its lock
# file goes, which works as root as well unlike permissions would
sub break_it {
	open( my $fh, '>', $broken_flag ) || die( 'could not write "' . $broken_flag . '"... ' . $! );
	close($fh);
	unlink( $hosts_deny . '.lock' );
	mkdir( $hosts_deny . '.lock' );
}

sub fix_it {
	unlink($broken_flag);
	rmdir( $hosts_deny . '.lock' );
}

sub slurp {
	my ($file) = @_;
	open( my $fh, '<', $file ) || return '';
	local $/;
	my $content = <$fh>;
	return defined($content) ? $content : '';
}

my @backends = (
	{
		name    => 'azure',
		options => { resource_group => 'rg', nsg => 'nsg', rule => 'rule', az_cmd => $command },
	},
	{ name => 'aws_wafv2',   options => { name4 => 'v4', id4 => 'id4', aws_cmd => $command } },
	{ name => 'cloud_armor', options => { policy => 'policy', gcloud_cmd => $command } },
	{
		name    => 'cisco_fmc',
		options => { host => 'fmc.example.org', user => 'user', password => 'pass', group_id => '005056A7' },
		http    => 1,
	},
	{
		name    => 'f5_bigip',
		options => { host => 'bigip.example.org', user => 'user', password => 'pass' },
		http    => 1,
	},
	{ name => 'file_reload', options => { file => $blocklist, reload => $command }, file => $blocklist },
	{
		name    => 'file_reload',
		options => { file => $blocklist, reload => $command, remove_on_teardown => 0 },
		file    => $blocklist,
	},
	{ name => 'hosts_deny', options => { file => $hosts_deny }, file => $hosts_deny, no_calls => 1 },
);

my @kinds = (
	{ ban => 'ban',      unban => 'unban',      item => '192.0.2.4' },
	{ ban => 'ban_cidr', unban => 'unban_cidr', item => '198.51.100.0/24' },
);

foreach my $backend (@backends) {
SKIP: {
		if ( $backend->{http} && !eval { require HTTP::Request; require HTTP::Response; 1 } ) {
			skip( 'HTTP::Request and HTTP::Response are needed for ' . $backend->{name}, 1 );
		}

		fix_it();
		unlink( $blocklist, $hosts_deny );

		# inited in testing mode so the fake user agent can be put in place first
		my $fw = Net::Firewall::BlockerHelper->new(
			backend   => $backend->{name},
			name      => 'ssh',
			self_heal => 0,
			testing   => 1,
			options   => $backend->{options},
		);
		$fw->init_backend;
		$fw->{testing} = undef;
		$fw->{backend_obj}{testing} = undef;
		if ( $backend->{http} ) {
			$fw->{backend_obj}{ua} = FakeUserAgent->new;
		}

		my $banned = sub { return [ sort( $fw->list, $fw->list_cidr ) ]; };

		# runs the operation while broken, then again once fixed, checking the ban
		# list, and the file for those that have one, after each
		my $fail_then_retry = sub {
			my ( $operation, $args, $before, $after ) = @_;
			my $what = $backend->{name} . ' ' . $operation . ( $args->{ban} ? ' ' . $args->{ban} : '' );

			break_it();
			eval { $fw->$operation( %{$args} ); };
			ok( $@, $what . ' failure is raised' );
			is_deeply( $banned->(), $before, $what . ' failure leaves the ban list as it was' );
			if ( $backend->{file} && $operation ne 'teardown' ) {
				my @in_file = grep { index( slurp( $backend->{file} ), $_ ) >= 0 } map { $_->{item} } @kinds;
				is_deeply( [ sort(@in_file) ], $before, $what . ' failure leaves the file as it was' );
			}

			fix_it();
			my $calls_before = length( slurp($log) );
			eval { $fw->$operation( %{$args} ); };
			is( $@, '', $what . ' retry works' );
			if ( !$backend->{no_calls} ) {
				cmp_ok( length( slurp($log) ), '>', $calls_before, $what . ' retry did the work again' );
			}
			is_deeply( $banned->(), $after, $what . ' retry leaves the expected ban list' );
		};

		my @usable = grep { $_->{ban} eq 'ban' || $fw->{backend_obj}{cidr_supported} } @kinds;
		my @items  = sort( map { $_->{item} } @usable );

		foreach my $kind (@usable) {
			$fail_then_retry->( $kind->{ban},   { ban => $kind->{item} }, [], [ $kind->{item} ] );
			$fail_then_retry->( $kind->{unban}, { ban => $kind->{item} }, [ $kind->{item} ], [] );
		}

		my $ban_all = sub {
			foreach my $kind (@usable) {
				my $ban = $kind->{ban};
				$fw->$ban( ban => $kind->{item} );
			}
		};

		$ban_all->();
		$fail_then_retry->( 'flush', {}, \@items, [] );

		# teardown keeps the ban list, so that a re_init can bring it back
		$ban_all->();
		$fail_then_retry->( 'teardown', {}, \@items, \@items );
		$fw->re_init;
		is_deeply( $banned->(), \@items, $backend->{name} . ' re_init after teardown has the bans' );

		# and a failed re_init, which runs teardown itself, must not lose it either
		break_it();
		eval { $fw->re_init; };
		is_deeply( $banned->(), \@items, $backend->{name} . ' failed re_init leaves the ban list as it was' );
		fix_it();
	} ## end SKIP:
} ## end foreach my $backend (@backends)

# a file that can not be opened rolls back as well
{
	my $fw = Net::Firewall::BlockerHelper->new(
		backend   => 'file_reload',
		name      => 'ssh',
		self_heal => 0,
		options   => { file => $blocklist },
	);
	$fw->init_backend;
	$fw->{backend_obj}{options}{file} = $dir . '/missing/blocklist';
	eval { $fw->ban( ban => '192.0.2.4' ); };
	ok( $@, 'file_reload unwritable file is raised' );
	is_deeply( [ $fw->list ], [], 'file_reload unwritable file leaves the ban list as it was' );
}

done_testing();
