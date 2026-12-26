#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

BEGIN {
	use_ok('Net::Firewall::BlockerHelper') || print "Bail out!\n";
}

# Backends with no bulk removal flush by removing each ban in turn. If one of
# those fails, the ones already removed must be off the ban list, as most things
# fail when told to remove something not there and so flushing again would never
# get past them.

my $dir     = tempdir( CLEANUP => 1 );
my $bin     = $dir . '/bin';
my $removed = $dir . '/removed';
my $armed   = $dir . '/armed';
my $keyfile = $dir . '/key';
mkdir($bin);

sub touch {
	my ($file) = @_;
	open( my $fh, '>', $file ) || die( 'could not write "' . $file . '"... ' . $! );
	close($fh);
}

sub removed_lines {
	open( my $fh, '<', $removed ) || return ();
	my @lines = <$fh>;
	chomp(@lines);
	return @lines;
}

# Stands in for the commands. A removal fails if it was already done, and the
# second removal fails while the armed file exists. The rest just work.
my $command = $bin . '/exabgpcli';
open( my $command_fh, '>', $command ) || die( 'could not write "' . $command . '"... ' . $! );
print $command_fh '#!/bin/sh
removed="' . $removed . '"
[ "$(basename "$0")" = nsupdate ] && call="$(tr "\n" " ")" || call="$*"
case "$call" in
	*withdraw*|*"route del"*|*allow*|*delete*|*" -r") ;;
	*) exit 0 ;;
esac
touch "$removed"
if grep -qxF -e "$call" "$removed"; then echo "already gone"; exit 1; fi
if [ -e "' . $armed . '" ] && [ -s "$removed" ]; then echo "broken"; exit 1; fi
echo "$call" >> "$removed"
';
close($command_fh);
chmod( 0755, $command );
foreach my $name (qw(ip nsupdate shorewall shorewall6 ufw xdp-filter)) {
	symlink( $command, $bin . '/' . $name ) || die( 'could not symlink "' . $name . '"... ' . $! );
}
$ENV{PATH} = $bin . ':' . $ENV{PATH};
touch($keyfile);

# Stands in for LWP::UserAgent, with the same rules. Lookups answer with an ID
# made from what was looked up, so that each removal is distinct.
{

	package FakeUserAgent;

	sub new { return bless( {}, 'FakeUserAgent' ); }

	sub request {
		my ( $self, $request ) = @_;
		my $url     = $request->uri . '';
		my $content = defined( $request->content ) ? $request->content : '';
		my $ok      = sub { return HTTP::Response->new( 200, 'OK', [], $_[0] ); };

		if ( $request->method eq 'GET' ) {
			if ( $url =~ /fastly/ ) {
				my @entries = map { '{"id":"' . $_ . '","ip":"' . $_ . '","subnet":32}' } map { '192.0.2.' . $_ } ( 4 .. 6 );
				push( @entries, '{"id":"range","ip":"198.51.100.0","subnet":24}' );
				return $ok->( '[' . join( ',', @entries ) . ']' );
			}
			my ($id) = $url =~ /(?:address|configuration\.value)=([^&]+)/;
			$id =~ s/[^0-9.]/-/g;
			return $ok->( '[{".id":"' . $id . '"}]' ) if ( $url =~ /address-list/ );
			return $ok->( '{"success":true,"result":[{"id":"' . $id . '"}]}' );
		} ## end if ( $request->method eq 'GET' )

		my $answer = '{"success":true}';
		$answer = '<response status="success"></response>' if ( $url =~ m!/api/\z! );
		return $ok->($answer) if ( $url =~ /publish/ || $content =~ /commit-configuration/ );

		my $call = $request->method . ' ' . $url . ' ' . $content;
		$call =~ s/\s+/ /g;

		# fortigate makes two removals per ban, the first of which is what counts
		return $ok->($answer) if ( $url =~ m!cmdb/firewall/address6?/! );

		my @done = main::removed_lines();
		if ( grep { $_ eq $call } @done ) {
			return HTTP::Response->new( 404, 'already gone' );
		}
		if ( -e $armed && @done ) {
			return HTTP::Response->new( 500, 'broken' );
		}
		open( my $fh, '>>', $removed ) || die( 'could not write "' . $removed . '"... ' . $! );
		print $fh $call . "\n";
		close($fh);
		return $ok->($answer);
	} ## end sub request
}

my %login = ( host => 'fw.example.org', user => 'user', password => 'pass' );

my %command_backends = (
	bgp_rtbh       => {},
	dns_rpz        => { zone => 'rpz.example.org', keyfile => $keyfile },
	linux_ip_route => {},
	nsupdate       => { domain => 'rbl.example.org', keyfile => $keyfile },
	shorewall      => {},
	ufw            => {},
	xdp            => { interfaces => ['eth0'] },
);
my %http_backends = (
	akamai => {
		host            => 'akamai.example.org',
		client_token    => 'a',
		client_secret   => 'b',
		access_token    => 'c',
		network_list_id => '1_LIST',
	},
	checkpoint   => {%login},
	cloudflare   => { token => 'token' },
	fastly       => { token => 'token', service => 'service', acl => 'acl' },
	fortigate    => { host => 'fw.example.org', token => 'token' },
	juniper_srx  => {%login},
	netscaler    => { host => 'fw.example.org', user => 'user', pass => 'pass' },
	panos        => { host => 'fw.example.org', key => 'key' },
	routeros_api => {%login},
	vyos         => { host => 'fw.example.org', key => 'key' },
);

foreach my $backend ( sort( keys(%command_backends), keys(%http_backends) ) ) {
SKIP: {
		my $is_http = defined( $http_backends{$backend} );
		if ( $is_http && !eval { require HTTP::Request; require HTTP::Response; 1 } ) {
			skip( 'HTTP::Request and HTTP::Response are needed for ' . $backend, 1 );
		}

		unlink( $removed, $armed );

		# the bans are done in testing mode, as only the removals are of interest
		my $fw = Net::Firewall::BlockerHelper->new(
			backend   => $backend,
			name      => 'ssh',
			self_heal => 0,
			testing   => 1,
			options   => $is_http ? $http_backends{$backend} : $command_backends{$backend},
		);
		$fw->init_backend;
		my @items = ( '192.0.2.4', '192.0.2.5', '192.0.2.6' );
		foreach my $item (@items) {
			$fw->ban( ban => $item );
		}
		if ( $fw->{backend_obj}{cidr_supported} ) {
			$fw->ban_cidr( ban => '198.51.100.0/24' );
			push( @items, '198.51.100.0/24' );
		}
		$fw->{testing} = undef;
		$fw->{backend_obj}{testing} = undef;
		$fw->{backend_obj}{ua} = FakeUserAgent->new if ($is_http);

		touch($armed);
		eval { $fw->flush; };
		ok( $@, $backend . ' flush failing part way through is raised' );
		my @left = ( $fw->list, $fw->list_cidr );
		is( scalar(@left), @items - 1, $backend . ' only the removed ban is off the ban list' );

		unlink($armed);
		eval { $fw->flush; };
		is( $@, '', $backend . ' flushing again works' );
		is_deeply( [ $fw->list, $fw->list_cidr ], [], $backend . ' flushing again empties the ban list' );
		is( scalar( removed_lines() ), scalar(@items), $backend . ' every ban was removed once' );
	} ## end SKIP:
} ## end foreach my $backend ( sort( keys...))

done_testing();
