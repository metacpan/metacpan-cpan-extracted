package System::InvAndConf::Network::Inventory::Resolver;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Slurp              qw(read_file);
use POSIX                    qw();
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Network::Inventory::Resolver - name resolution, the nameservers and search domains, nsswitch, and the hosts file

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where systemd-resolved writes the upstream servers, for its stub.
our $RESOLVED_UPSTREAM = '/run/systemd/resolve/resolv.conf';

# The addresses of systemd-resolved's stub.
our %STUB_ADDRESSES = map { $_ => 1 } qw(127.0.0.53 127.0.0.54);

# What comes in a hosts file out of the box, beyond the localhost
# names, which go by L</is_default_name>.
our %DEFAULT_NAMES
	= map { $_ => 1 }
	qw(ip6-localhost ip6-loopback ip6-localnet ip6-mcastprefix ip6-allnodes ip6-allrouters ip6-allhosts);

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::Resolver;

    my $resolver = System::InvAndConf::Network::Inventory::Resolver->collect;

=head1 DESCRIPTION

Reads how the host resolves names, from C</etc/resolv.conf>,
C</etc/nsswitch.conf>, and C</etc/hosts>, for Linux and FreeBSD. When
C</etc/resolv.conf> points at systemd-resolved's stub, the servers it
forwards to are reported, from C<resolvectl dns>, or failing that
C</run/systemd/resolve/resolv.conf>.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- manager :: What writes C</etc/resolv.conf>, C<systemd-resolved>,
C<resolvconf>, C<NetworkManager>, or C<netconfig>, or undef for a file
nothing claims, see L</manager>.

- stub :: 1 if it points at systemd-resolved's stub, else 0.

- nameservers :: Array ref of hash refs of C<address>, C<link>, the
interface systemd-resolved has it for, undef for global or without it,
and C<position>, from 1, in the order used.

- search :: Array ref of the search domains, C<domain> included.

- options :: Array ref of the C<options>, such as C<ndots:2>.

- nsswitch_hosts :: The C<hosts:> line of C</etc/nsswitch.conf>, such
as C<files dns>, or undef without one.

- hosts :: Array ref of hash refs of C<address> and C<names>, an array
ref, for the C</etc/hosts> entries other than those that come with it,
see L</parse_hosts>. An address on more than one line is merged.

Takes C<hostname>, the host's name, as from C<uname -n>, and
C<resolvectl_text>, the output of C<resolvectl dns>, for tests.
C<resolvectl> is not run when C<$System::InvAndConf::Util::ROOT> is set.

    my $resolver = System::InvAndConf::Network::Inventory::Resolver->collect;
    # { manager => 'systemd-resolved', stub => 1, nameservers => [ { address => '192.0.2.53', link => 'eth0', position => 1 } ],
    #   search => ['example.com'], options => [ 'edns0', 'trust-ad' ], nsswitch_hosts => 'files dns',
    #   hosts => [ { address => '192.0.2.10', names => [ 'db1.example.com', 'db1' ] } ] }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $path   = System::InvAndConf::Util::root_path('/etc/resolv.conf');
	my $text   = read_file( $path, err_mode => 'quiet' );
	my $target = readlink($path);
	my $conf   = parse_resolv_conf($text);
	my $stub   = ( grep { $STUB_ADDRESSES{$_} } @{ $conf->{nameservers} } ) ? 1 : 0;

	my $nameservers = [ map { { address => $_, link => undef } } @{ $conf->{nameservers} } ];
	if ($stub) {
		my $resolvectl = $opts{resolvectl_text};
		if ( !defined($resolvectl) && $System::InvAndConf::Util::ROOT eq '' ) {
			$resolvectl = System::InvAndConf::Util::run_command( 'resolvectl', 'dns' );
		}
		my $upstream = parse_resolvectl_dns($resolvectl);
		if ( !@{$upstream} ) {
			my $upstream_text = System::InvAndConf::Util::read_raw($RESOLVED_UPSTREAM);
			$upstream
				= [ map { { address => $_, link => undef } } @{ parse_resolv_conf($upstream_text)->{nameservers} } ];
		}
		$nameservers = $upstream;
	} ## end if ($stub)
	my %seen;
	my @nameservers = grep { !$seen{ $_->{address} }++ } @{$nameservers};
	my $position    = 0;
	foreach my $nameserver (@nameservers) {
		$nameserver->{position} = ++$position;
	}

	my $nsswitch = System::InvAndConf::Util::read_raw('/etc/nsswitch.conf');
	my $hosts    = System::InvAndConf::Util::read_raw('/etc/hosts');

	return {
		manager        => manager( $text, $target, $stub ),
		stub           => $stub,
		nameservers    => \@nameservers,
		search         => $conf->{search},
		options        => $conf->{options},
		nsswitch_hosts => nsswitch_hosts($nsswitch),
		hosts          => parse_hosts( $hosts, $opts{hostname} // ( POSIX::uname() )[1] ),
	};
} ## end sub collect

=head2 parse_resolv_conf

Parses resolv.conf text into a hash ref of C<nameservers>, C<search>,
and C<options>, each an array ref. As the resolver does, the last of
C<search> and C<domain> wins.

    parse_resolv_conf("nameserver 192.0.2.53\nsearch example.com lab.example.com\noptions ndots:2\n");
    # { nameservers => ['192.0.2.53'], search => [ 'example.com', 'lab.example.com' ], options => ['ndots:2'] }

=cut

sub parse_resolv_conf {
	my ($text) = @_;

	my %conf = ( nameservers => [], search => [], options => [] );
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/[#;].*//;
		my ( $keyword, @values ) = split( ' ', $line );
		next if !defined($keyword);
		if ( $keyword eq 'nameserver' && defined( $values[0] ) ) {
			push( @{ $conf{nameservers} }, $values[0] );
		} elsif ( $keyword eq 'search' || $keyword eq 'domain' ) {
			$conf{search} = \@values;
		} elsif ( $keyword eq 'options' ) {
			push( @{ $conf{options} }, @values );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%conf;
} ## end sub parse_resolv_conf

=head2 parse_resolvectl_dns

Parses C<resolvectl dns> into an array ref of hash refs of C<address>
and C<link>, undef for C<Global>, in the order given, global first.

    parse_resolvectl_dns("Global:\nLink 2 (eth0): 192.0.2.53 2001:db8::53\n");
    # [ { address => '192.0.2.53', link => 'eth0' }, { address => '2001:db8::53', link => 'eth0' } ]

=cut

sub parse_resolvectl_dns {
	my ($text) = @_;

	my @servers;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my ( $link, $addresses );
		if ( $line =~ /\A\s*Global\s*:\s*(.*)\z/ ) {
			$addresses = $1;
		} elsif ( $line =~ /\A\s*Link\s+\d+\s+\(([^)]+)\)\s*:\s*(.*)\z/ ) {
			( $link, $addresses ) = ( $1, $2 );
		} else {
			next;
		}
		foreach my $address ( split( ' ', $addresses ) ) {
			# a server name for DNS over TLS follows a #
			$address =~ s/#.*//;
			push( @servers, { address => $address, link => $link } );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@servers;
} ## end sub parse_resolvectl_dns

=head2 manager

Returns what writes resolv.conf, from its text, where it links to, if a
link, and 1 if it points at systemd-resolved's stub, or undef if nothing
claims it.

    manager( "# Generated by NetworkManager\nnameserver 192.0.2.53\n", undef, 0 );    # 'NetworkManager'
    manager( '', '../run/systemd/resolve/stub-resolv.conf', 1 );                     # 'systemd-resolved'

=cut

sub manager {
	my ( $text, $target, $stub ) = @_;

	$target //= '';
	$text   //= '';
	return 'systemd-resolved' if $target =~ m{/systemd/resolve/} || $stub;
	return 'resolvconf'       if $target =~ m{/resolvconf/};
	return 'NetworkManager'   if $target =~ m{/NetworkManager/};
	return 'systemd-resolved' if $text   =~ /^#.*\bsystemd-resolved\b/m;
	return 'NetworkManager'   if $text   =~ /^#.*\bGenerated by NetworkManager\b/m;
	return 'resolvconf'       if $text   =~ /^#.*\bresolvconf\b/m;
	return 'netconfig'        if $text   =~ /^#.*\bnetconfig\b/m;

	return undef;
} ## end sub manager

=head2 nsswitch_hosts

Returns the C<hosts:> line of nsswitch.conf text, its spaces squeezed,
or undef without one.

    nsswitch_hosts("passwd: files\nhosts:   files  mdns4_minimal [NOTFOUND=return] dns\n");
    # 'files mdns4_minimal [NOTFOUND=return] dns'

=cut

sub nsswitch_hosts {
	my ($text) = @_;

	my $hosts;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/#.*//;
		next if $line !~ /\A\s*hosts\s*:\s*(.*?)\s*\z/;
		$hosts = join( ' ', split( ' ', $1 ) );
	}

	return $hosts;
} ## end sub nsswitch_hosts

=head2 parse_hosts

Parses hosts file text into an array ref of hash refs of C<address> and
C<names>, leaving out names that come with it, see
L</is_default_name>, and those of the host itself, its short name and
any name starting with it and a dot. A line with no names left is
dropped. Takes the text and the host's name.

    parse_hosts( "127.0.0.1 localhost\n127.0.1.1 web1.example.com web1\n192.0.2.10 db1 db1.example.com\n", 'web1' );
    # [ { address => '192.0.2.10', names => [ 'db1', 'db1.example.com' ] } ]

=cut

sub parse_hosts {
	my ( $text, $hostname ) = @_;

	my $short = lc( $hostname // '' );
	$short =~ s/\..*//;

	my ( @order, %names, %seen );
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/#.*//;
		my ( $address, @line_names ) = split( ' ', $line );
		next if !defined($address);
		foreach my $name (@line_names) {
			my $lower = lc($name);
			next                     if is_default_name($lower);
			next                     if $short ne '' && ( $lower eq $short || index( $lower, $short . '.' ) == 0 );
			next                     if $seen{$address}{$lower}++;
			push( @order, $address ) if !$names{$address};
			push( @{ $names{$address} }, $name );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return [ map { { address => $_, names => $names{$_} } } @order ];
} ## end sub parse_hosts

=head2 is_default_name

Returns 1 if a lower cased hosts file name is one that comes with it,
C<localhost> and its forms, such as C<localhost.localdomain>,
C<localhost6>, and FreeBSD's C<localhost.my.domain>, or Debian's
C<ip6-*> names, else 0.

    is_default_name('localhost4.localdomain4');    # 1
    is_default_name('db1');                        # 0

=cut

sub is_default_name {
	my ($name) = @_;

	return 1 if $name =~ /\Alocalhost[46]?(?:\.|\z)/;
	return 1 if $DEFAULT_NAMES{$name};

	return 0;
}

1;
