package System::InvAndConf::Storage::Inventory::SAN::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                                       qw(-no_match_vars);
use System::InvAndConf::Util                                                      qw();
use System::InvAndConf::Sysctl                                                    qw();
use System::InvAndConf::Storage::Inventory::SAN                                   qw();
use System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD qw();
use XML::LibXML                                                                   qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::SAN::backends::FreeBSD - FreeBSD iSCSI sessions and Fibre Channel ports

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# FC HBA drivers whose dev. sysctls give the port's WWNs.
our @FC_DRIVERS = qw(isp ocs_fc);

# Where ctld is set up.
our $CTL_CONF = '/etc/ctl.conf';

# The port ctld listens on when a listen line gives none.
our $ISCSI_PORT = 3260;

=head1 DESCRIPTION

- iscsi.sessions :: C<iscsictl --libxo json -L -v>, see
L</parse_iscsictl>. None if iscsictl fails, as it does when iscsid is
not running.

- fc.ports :: The local ports only, from the C<wwpn>, C<wwnn>, and
C<speed> sysctls under C<dev.isp.N> and C<dev.ocs_fc.N>.

- iscsi.targets, iscsi.luns, iscsi.target_sessions :: ctld, see
L</ctld>. None if CTL is not loaded, as there is then no
C</dev/cam/ctl>.

=head1 METHODS

=head2 collect

Returns a hash ref of C<iscsi>, with C<sessions>, C<targets>, C<luns>,
and C<target_sessions>, and C<fc>, with C<ports>, see
L<System::InvAndConf::Storage::Inventory::SAN>.

=cut

sub collect {
	my $iscsictl = System::InvAndConf::Util::libxo_json( 'iscsictl', '-L', '-v' );

	my @ports;
	foreach my $driver (@FC_DRIVERS) {
		my $tree = System::InvAndConf::Sysctl::sysctl_tree( 'dev.' . $driver );
		push( @ports, @{ fc_local_ports( $driver, $tree ) } ) if defined($tree);
	}

	my $iscsi = System::InvAndConf::Storage::Inventory::SAN::sort_target_items(
		{ sessions => parse_iscsictl($iscsictl), %{ ctld() } } );

	return { iscsi => $iscsi, fc => { ports => \@ports } };
} ## end sub collect

=head2 ctld

Returns a hash ref of C<targets>, C<luns>, and
C<target_sessions> for the targets ctld serves. What runs comes
from CTL itself, the iSCSI ports from C<ctladm portlist -x>, the LUNs
from C<ctladm devlist -x>, and who is logged in from
C<ctladm islist -x>. The portals, auth, allowed initiators, and
C<raw.portal_groups> are only in C</etc/ctl.conf>, see
L</parse_ctl_conf>, so are undef if it can not be read or parsed, as for
the UCL form, and so is C<persisted>. The three keys are all undef if a
ctladm command fails.

=cut

sub ctld {
	my %ctld = ( targets => [], luns => [], target_sessions => [] );
	return \%ctld if !-e System::InvAndConf::Util::root_path('/dev/cam/ctl');

	my %xml_of;
	foreach my $list (qw(portlist devlist islist)) {
		$xml_of{$list} = System::InvAndConf::Util::run_command( 'ctladm', $list, '-x' );
		return { targets => undef, luns => undef, target_sessions => undef }
			if !defined( $xml_of{$list} );
	}
	my $config;
	my $config_text = System::InvAndConf::Util::read_root($CTL_CONF);
	$config = parse_ctl_conf($config_text) if defined($config_text);

	return ctld_items(
		ports    => parse_ctladm_ports( $xml_of{portlist} ),
		luns     => parse_ctladm_luns( $xml_of{devlist} ),
		sessions => parse_ctladm_sessions( $xml_of{islist} ),
		config   => $config,
	);
} ## end sub ctld

=head2 ctld_items

Builds the target side items from what CTL and C<ctl.conf> say.

- ports :: As from L</parse_ctladm_ports>.

- luns :: As from L</parse_ctladm_luns>.

- sessions :: As from L</parse_ctladm_sessions>.

- config :: As from L</parse_ctl_conf>, or undef if not known.

A target is enabled if any of its ports is online. Its LUNs are those
its ports map, or failing that, the CTL LUNs whose C<ctld_name> is
C<TARGET,lun,N>.

    my $items = ctld_items( ports => $ports, luns => $luns, sessions => $sessions, config => $config );

=cut

sub ctld_items {
	my (%opts) = @_;

	my %targets;
	foreach my $port ( @{ $opts{ports} } ) {
		my $target = $targets{ $port->{target} } //= { enabled => 0, luns => {}, portal_group_tags => {} };
		$target->{enabled}                                        = 1 if $port->{online};
		$target->{portal_group_tags}{ $port->{portal_group_tag} } = 1 if defined( $port->{portal_group_tag} );
		foreach my $lun ( keys( %{ $port->{luns} } ) ) {
			$target->{luns}{$lun} = $port->{luns}{$lun};
		}
	}
	foreach my $global_id ( keys( %{ $opts{luns} } ) ) {
		my $ctld_name = $opts{luns}{$global_id}{ctld_name} // '';
		next if $ctld_name !~ /\A(.+),lun,([0-9]+)\z/;
		my $target = $targets{$1};
		next if !defined($target);
		$target->{luns}{$2} //= $global_id;
	}

	my %items  = ( targets => [], luns => [], target_sessions => [] );
	my $config = $opts{config};
	foreach my $name ( keys(%targets) ) {
		my $setup = defined($config) ? $config->{$name} : undef;
		push(
			@{ $items{targets} },
			{
				target     => $name,
				kind       => 'ctld',
				portals    => ( defined($setup) ? join( ',', @{ $setup->{portals} } )    : undef ),
				auth       => ( defined($setup) ? $setup->{auth}                         : undef ),
				initiators => ( defined($setup) ? join( ',', @{ $setup->{initiators} } ) : undef ),
				enabled    => $targets{$name}{enabled},
				persisted  => ( defined($config) ? ( defined($setup) ? 1 : 0 ) : undef ),
				raw        => {
					portal_groups     => ( defined($setup) ? $setup->{portal_groups} : undef ),
					portal_group_tags => [ sort { $a <=> $b } keys( %{ $targets{$name}{portal_group_tags} } ) ],
				},
			}
		);
		foreach my $lun ( keys( %{ $targets{$name}{luns} } ) ) {
			my $global_id = $targets{$name}{luns}{$lun};
			my $details   = $opts{luns}{$global_id} // {};
			my $lun_name  = $details->{ctld_name};
			$lun_name = undef if defined($lun_name) && $lun_name =~ /,lun,[0-9]+\z/;
			push(
				@{ $items{luns} },
				{
					target  => $name,
					lun     => $lun + 0,
					backend => $details->{backend},
					path    => $details->{path},
					size    => $details->{size},
					serial  => $details->{serial},
					name    => $lun_name,
				}
			);
		} ## end foreach my $lun ( keys( %{ $targets{$name}{luns...}}))
	} ## end foreach my $name ( keys(%targets) )
	my %seen;
	foreach my $session ( @{ $opts{sessions} } ) {
		next if $seen{ join( "\0", map { $_ // '' } @{$session}{qw(target initiator address)} ) }++;
		push( @{ $items{target_sessions} }, { %{$session} } );
	}

	return \%items;
} ## end sub ctld_items

=head2 parse_ctladm_ports

Parses C<ctladm portlist -x> into an array ref of hash refs, one per
iSCSI port, of C<target>, the IQN, C<online>, 1 or 0,
C<portal_group_tag>, and C<luns>, a hash ref of the LUN numbers the
target shows to CTL's global LUN IDs, from its C<lun> elements. Dies if
it is not valid XML.

    parse_ctladm_ports($xml);
    # [ { target => 'iqn.2012-06.org.example:tank', online => 1, portal_group_tag => 257, luns => { 0 => 3 } } ]

=cut

sub parse_ctladm_ports {
	my ($xml) = @_;

	my $document = XML::LibXML->load_xml( string => $xml );
	my @ports;
	foreach my $port_node ( $document->findnodes('//targ_port') ) {
		my %value_of = _child_values($port_node);
		next if ( $value_of{frontend_type} // '' ) ne 'iscsi';
		my $target = $value_of{cfiscsi_target} // $value_of{target};
		next if !defined($target) || $target eq '';
		my %luns;
		foreach my $lun_node ( $port_node->findnodes('./lun') ) {
			my $lun       = $lun_node->getAttribute('id');
			my $global_id = $lun_node->textContent;
			$global_id =~ s/\A\s+|\s+\z//g;
			next if !defined($lun) || $lun !~ /\A[0-9]+\z/ || $global_id !~ /\A[0-9]+\z/;
			$luns{$lun} = $global_id;
		}
		my $tag = $value_of{cfiscsi_portal_group_tag};
		push(
			@ports,
			{
				target           => $target,
				online           => ( ( $value_of{online} // '' ) =~ /\AYES\z/i   ? 1        : 0 ),
				portal_group_tag => ( defined($tag) && $tag       =~ /\A[0-9]+\z/ ? $tag + 0 : undef ),
				luns             => \%luns,
			}
		);
	} ## end foreach my $port_node ( $document->findnodes('//targ_port'...))

	return \@ports;
} ## end sub parse_ctladm_ports

=head2 parse_ctladm_luns

Parses C<ctladm devlist -x> into a hash ref of CTL's global LUN IDs to
hash refs of C<backend>, such as C<block> or C<ramdisk>, C<path>, the
C<file> option, C<size>, the blocks times the block size, C<serial>,
and C<ctld_name>, the name ctld gave it, C<TARGET,lun,N> for a LUN set
up in a target. Dies if it is not valid XML.

    parse_ctladm_luns($xml);
    # { 3 => { backend => 'block', path => '/dev/zvol/tank/vol0', size => 10737418240, ... } }

=cut

sub parse_ctladm_luns {
	my ($xml) = @_;

	my $document = XML::LibXML->load_xml( string => $xml );
	my %luns;
	foreach my $lun_node ( $document->findnodes('//lun') ) {
		my $id = $lun_node->getAttribute('id');
		next if !defined($id) || $id !~ /\A[0-9]+\z/;
		my %value_of = _child_values($lun_node);
		my $size;
		if ( ( $value_of{size} // '' ) =~ /\A[0-9]+\z/ && ( $value_of{blocksize} // '' ) =~ /\A[0-9]+\z/ ) {
			$size = $value_of{size} * $value_of{blocksize};
		}
		$luns{$id} = {
			backend   => $value_of{backend_type},
			path      => $value_of{file},
			size      => $size,
			serial    => $value_of{serial_number},
			ctld_name => $value_of{ctld_name},
		};
	} ## end foreach my $lun_node ( $document->findnodes('//lun'...))

	return \%luns;
} ## end sub parse_ctladm_luns

=head2 parse_ctladm_sessions

Parses C<ctladm islist -x> into an array ref of hash refs of C<target>,
C<initiator>, lower cased, and C<address>, one per C<connection>. Dies
if it is not valid XML.

    parse_ctladm_sessions($xml);
    # [ { target => 'iqn.2012-06.org.example:tank', initiator => 'iqn.1994-09.org.freebsd:db1', address => '192.0.2.30' } ]

=cut

sub parse_ctladm_sessions {
	my ($xml) = @_;

	my $document = XML::LibXML->load_xml( string => $xml );
	my @sessions;
	foreach my $connection_node ( $document->findnodes('//connection') ) {
		my %value_of = _child_values($connection_node);
		next if !defined( $value_of{target} ) || !defined( $value_of{initiator} );
		push(
			@sessions,
			{
				target    => $value_of{target},
				initiator => lc( $value_of{initiator} ),
				address   => $value_of{initiator_addr},
			}
		);
	} ## end foreach my $connection_node ( $document->findnodes...)

	return \@sessions;
} ## end sub parse_ctladm_sessions

=head2 parse_ctl_conf

Parses the classic C<ctl.conf> syntax, statements of words on a line
or ended by C<;>, with C<{ ... }> blocks, into a hash ref of target
IQNs to hash refs of...

- portals :: Array ref of the C<listen> addresses of its portal groups,
with C<:3260> added where no port is given, sorted. With no
C<portal-group> line it is in C<default>, which listens on C<0.0.0.0>
and C<[::]> unless set up otherwise.

- portal_groups :: Array ref of their names.

- auth :: The first of these that applies...

=over 4

- The target's own C<auth-type>, C<chap>, C<chap-mutual>,
C<initiator-name>, and C<initiator-portal> lines, if it has any, as
ctld then gives it an auth group of its own.

- Its C<auth-group>.

- The one named on a C<portal-group> line, such as
C<portal-group pg0 no-authentication>. Where portal groups name
different auth groups, the first is used.

- C<default>.

=back

C<auth-type> is used as is. Otherwise C<chap-mutual> makes it
C<mutual>, C<chap> makes it C<chap>, and with neither it is C<deny>, as
ctld refuses a group without them. Of the built in groups,
C<no-authentication> is C<none>, and C<no-access> and C<default>, unless
set up otherwise, are C<deny>. Only the auth type is kept, never the
secrets.

- initiators :: Array ref of its C<initiator-name> and
C<initiator-portal> values, lower cased and sorted, the group's if it
has none of its own, or C<*> if neither has any and it is not C<deny>.

Returns undef for the UCL form, or anything else it can not follow.

    my $targets = parse_ctl_conf($text);
    # { 'iqn.2012-06.org.example:tank' => { portals => [ '192.0.2.10:3260' ], portal_groups => [ 'pg0' ],
    #     auth => 'chap', initiators => [ 'iqn.1994-09.org.freebsd:db1' ] } }

=cut

sub parse_ctl_conf {
	my ($text) = @_;

	my $tree = _parse_ctl_conf_tree($text);
	return undef if !defined($tree);

	my %auth_groups = (
		'default'           => { auth => 'deny', initiators => [] },
		'no-authentication' => { auth => 'none', initiators => [] },
		'no-access'         => { auth => 'deny', initiators => [] },
	);
	my %portal_groups = ( 'default' => [ '0.0.0.0', '[::]' ] );
	my @target_nodes;
	foreach my $node ( @{$tree} ) {
		my ( $keyword, $name ) = @{ $node->{words} };
		next if !defined($name);
		if ( $keyword eq 'auth-group' ) {
			$auth_groups{$name} = _ctl_auth( $node->{block} );
		} elsif ( $keyword eq 'portal-group' ) {
			$portal_groups{$name} = [
				map  { $_->{words}[1] }
				grep { $_->{words}[0] =~ /\Alisten(?:-iser)?\z/ && defined( $_->{words}[1] ) }
					@{ $node->{block} // [] }
			];
		} elsif ( $keyword eq 'target' ) {
			push( @target_nodes, $node );
		}
	} ## end foreach my $node ( @{$tree} )

	my %targets;
	foreach my $node (@target_nodes) {
		my $name  = $node->{words}[1];
		my @block = @{ $node->{block} // [] };
		my @groups;
		my $auth_group_name;
		my $portal_auth_group_name;
		foreach my $statement (@block) {
			my @words = @{ $statement->{words} };
			if ( $words[0] eq 'portal-group' && defined( $words[1] ) ) {
				push( @groups, $words[1] );
				$portal_auth_group_name //= $words[2];
			} elsif ( $words[0] eq 'auth-group' && defined( $words[1] ) ) {
				$auth_group_name = $words[1];
			}
		}
		$auth_group_name //= $portal_auth_group_name // 'default';
		@groups = ('default') if !@groups;

		my $own  = _ctl_auth( \@block );
		my $auth = $own->{set} ? $own : ( $auth_groups{$auth_group_name} // { auth => 'deny', initiators => [] } );
		my @initiators = @{ $auth->{initiators} };
		if ( !@initiators && $own->{set} ) {
			@initiators = @{ ( $auth_groups{$auth_group_name} // {} )->{initiators} // [] };
		}
		@initiators = ('*') if !@initiators && $auth->{auth} ne 'deny';

		my %portals;
		foreach my $group (@groups) {
			foreach my $listen ( @{ $portal_groups{$group} // [] } ) {
				$portals{ _ctl_portal($listen) } = 1;
			}
		}
		$targets{$name} = {
			portals       => [ sort( keys(%portals) ) ],
			portal_groups => \@groups,
			auth          => $auth->{auth},
			initiators    => [ sort(@initiators) ],
		};
	} ## end foreach my $node (@target_nodes)

	return \%targets;
} ## end sub parse_ctl_conf

# _child_values
#
# Gets the text of each child element of an XML element, by name, for
# the flat elements ctladm prints.
#
# Args...
#   - node :: An XML::LibXML::Element, such as a targ_port.
#
# Returns a hash of child element names to their text, trimmed. Of
# repeated names, the first is kept.
#
# Example...
#   my %value_of = _child_values($port_node);    # ( frontend_type => 'iscsi', online => 'YES', ... )
sub _child_values {
	my ($node) = @_;

	my %value_of;
	foreach my $child ( $node->childNodes ) {
		next if $child->nodeType != XML::LibXML::XML_ELEMENT_NODE();
		next if exists( $value_of{ $child->nodeName } );
		my $value = $child->textContent;
		$value =~ s/\A\s+|\s+\z//g;
		$value_of{ $child->nodeName } = $value;
	}

	return %value_of;
} ## end sub _child_values

# _parse_ctl_conf_tree
#
# Splits ctl.conf text into statements, a statement ending at a newline,
# a ;, a {, or a }, with comments from # left out and double quotes
# grouping words. A { gives the statement before it a block of the
# statements up to its }.
#
# Args...
#   - text :: The ctl.conf text.
#
# Returns an array ref of hash refs of words, an array ref, and block, a
# array ref of the same or undef, or undef if the braces or quotes do
# not match or it looks like UCL, with a = between a key and its value.
#
# Example...
#   _parse_ctl_conf_tree("target iqn.x {\n\tlun 0 { path /dev/zvol/tank/x }\n}\n");
#   # [ { words => [ 'target', 'iqn.x' ], block => [ { words => [ 'lun', '0' ], block => [ ... ] } ] } ]
sub _parse_ctl_conf_tree {
	my ($text) = @_;

	return undef if !defined($text);
	my @stack = ( [] );
	my @words;
	my $last;
	my $end_statement = sub {
		return if !@words;
		$last = { words => [@words], block => undef };
		push( @{ $stack[-1] }, $last );
		@words = ();
		return;
	};
	while ( $text =~ /\G(?:([ \t\r]+)|(#[^\n]*)|(\n|;)|(\{)|(\})|"([^"]*)"|([^\s;{}"#]+))/gc ) {
		if ( defined($3) ) {
			$end_statement->();
		} elsif ( defined($4) ) {
			$end_statement->();
			return undef if !defined($last);
			$last->{block} = [];
			push( @stack, $last->{block} );
			$last = undef;
		} elsif ( defined($5) ) {
			$end_statement->();
			return undef if @stack == 1;
			pop(@stack);
			$last = undef;
		} elsif ( defined($6) ) {
			push( @words, $6 );
		} elsif ( defined($7) ) {
			# UCL sets keys with =, which the classic form never has outside quotes.
			return undef if $7 =~ /=/;
			push( @words, $7 );
		}
	} ## end while ( $text =~ /\G(?:([ \t\r]+)|(#[^\n]*)|(\n|;)|(\{)|(\})|"([^"]*)"|([^\s;{}"#]+))/gc)
	# Stopped short, such as at a quote never closed.
	return undef if ( pos($text) // 0 ) < length($text);
	$end_statement->();
	return undef if @stack != 1;

	return $stack[0];
} ## end sub _parse_ctl_conf_tree

# _ctl_auth
#
# Works out the auth of an auth-group or target block, from its
# auth-type, chap, chap-mutual, initiator-name, and initiator-portal
# lines.
#
# Args...
#   - block :: Array ref of statements, as from _parse_ctl_conf_tree.
#
# Returns a hash ref of auth, 'none', 'chap', 'mutual', or 'deny', the
# last if it has no auth-type, chap, or chap-mutual, initiators, an array
# ref of the names and portals lower cased, and set, 1 if any of the
# lines above was there, as ctld then gives a target an auth group of its
# own, so they win over its group.
#
# Example...
#   _ctl_auth( [ { words => [ 'chap', 'user', 'secret' ] } ] );    # { auth => 'chap', initiators => [], set => 1 }
sub _ctl_auth {
	my ($block) = @_;

	# deny without a type, as ctld refuses a group with no auth-type, chap,
	# or chap-mutual
	my %auth = ( auth => 'deny', initiators => [], set => 0 );
	my $type;
	my $chap   = 0;
	my $mutual = 0;
	foreach my $statement ( @{ $block // [] } ) {
		my ( $keyword, $value ) = @{ $statement->{words} };
		if ( $keyword eq 'auth-type' && defined($value) ) {
			$type = $value;
			$auth{set} = 1;
		} elsif ( $keyword eq 'chap' ) {
			$chap = 1;
			$auth{set} = 1;
		} elsif ( $keyword eq 'chap-mutual' ) {
			$mutual = 1;
			$auth{set} = 1;
		} elsif ( ( $keyword eq 'initiator-name' || $keyword eq 'initiator-portal' ) && defined($value) ) {
			push( @{ $auth{initiators} }, lc($value) );
			$auth{set} = 1;
		}
	} ## end foreach my $statement ( @{ $block // [] } )
	if ( defined($type) ) {
		$auth{auth} = $type eq 'chap-mutual' ? 'mutual' : $type;
	} elsif ($mutual) {
		$auth{auth} = 'mutual';
	} elsif ($chap) {
		$auth{auth} = 'chap';
	}

	return \%auth;
} ## end sub _ctl_auth

# _ctl_portal
#
# Adds the default iSCSI port to a ctl.conf listen address without one,
# bracketing a bare IPv6 address.
#
# Args...
#   - listen :: Such as '0.0.0.0', '192.0.2.10:3261', '[::]', or '::'.
#
# Returns it as address:port.
#
# Example...
#   _ctl_portal('[::]');    # '[::]:3260'
sub _ctl_portal {
	my ($listen) = @_;

	return $listen                            if $listen =~ /\A\[.*\]:[0-9]+\z/;
	return $listen . ':' . $ISCSI_PORT        if $listen =~ /\A\[.*\]\z/;
	return '[' . $listen . ']:' . $ISCSI_PORT if ( $listen =~ tr/:// ) > 1;
	return $listen                            if $listen =~ /:[0-9]+\z/;

	return $listen . ':' . $ISCSI_PORT;
} ## end sub _ctl_portal

=head2 parse_iscsictl

Parses the decoded C<iscsictl --libxo json -L -v> output into iSCSI
session items. Each C<session> has C<sessionId>, C<state>, and the
C<initiator> and C<target> containers, each with C<name>, and the
target's C<portal>. The devices are the C<device> values in its
C<devices> container, with the C<pass> ones left out.

iscsictl opens a C<lun> list per CAM target, so a session with LUNs on
more than one target repeats the C<lun> key, of which JSON keeps the
last. A single C<lun>, as a hash ref, and a C<device> given as an array
ref are taken too.

    my $sessions = parse_iscsictl( { iscsictl => { session => [ { sessionId => 1, ... } ] } } );
    # [ { target => 'iqn.2005-10.org.example:tank', portal => '192.0.2.20:3260',
    #     initiator => 'iqn.1994-09.org.freebsd:db1', state => 'connected', devices => 'da3',
    #     raw => { session => 1 } } ]

=cut

sub parse_iscsictl {
	my ($data) = @_;

	my $listed = ref($data) eq 'HASH' && ref( $data->{iscsictl} ) eq 'HASH' ? $data->{iscsictl}{session} : undef;
	return [] if ref($listed) ne 'ARRAY';

	# Undef for missing or empty, so a blank field is not kept as ''.
	my $text_of = sub { return defined( $_[0] ) && !ref( $_[0] ) && $_[0] ne '' ? $_[0] : undef };
	my @sessions;
	foreach my $session ( grep { ref($_) eq 'HASH' } @{$listed} ) {
		my $initiator = ref( $session->{initiator} ) eq 'HASH' ? $session->{initiator} : {};
		my $target    = ref( $session->{target} ) eq 'HASH'    ? $session->{target}    : {};
		my $devices   = ref( $session->{devices} ) eq 'HASH'   ? $session->{devices}   : {};
		my @luns      = ref( $devices->{lun} ) eq 'ARRAY' ? @{ $devices->{lun} } : ( $devices->{lun} );
		my @names;
		foreach my $lun ( grep { ref($_) eq 'HASH' } @luns ) {
			push( @names, ref( $lun->{device} ) eq 'ARRAY' ? @{ $lun->{device} } : $lun->{device} );
		}
		my $id    = $session->{sessionId} // '';
		push(
			@sessions,
			{
				target    => $text_of->( $target->{name} ),
				portal    => $text_of->( $target->{portal} ),
				initiator => $text_of->( $initiator->{name} ),
				state     => System::InvAndConf::Storage::Inventory::SAN::state_word( $text_of->( $session->{state} ) ),
				devices   => join( ',', sort( grep { defined($_) && $_ ne '' && !/\Apass[0-9]+\z/ } @names ) ),
				raw       => { session => ( $id =~ /\A([0-9]+)/ ? $1 + 0 : undef ) },
			}
		);
	} ## end foreach my $session ( grep { ref($_) eq 'HASH' } @{$listed} )

	return \@sessions;
} ## end sub parse_iscsictl

=head2 fc_local_ports

Turns the sysctls of an FC driver, as from
L<System::InvAndConf::Sysctl/sysctl_tree>, into local FC port items, one
per unit with a WWPN, sorted by unit. The WWNs are read as
L<System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD/sysctl_wwn>
does, and C<speed>, in Gbit, if above 0.

- driver :: Such as C<isp>.

- tree :: Hash ref of sysctl names to values.

    fc_local_ports( 'isp', { 'dev.isp.0.wwpn' => '2377900762149827670', ... } );
    # [ { kind => 'local', host => 'isp0', wwpn => '21000024ff123456', ... } ]

=cut

sub fc_local_ports {
	my ( $driver, $tree ) = @_;

	my %units;
	foreach my $name ( keys( %{ $tree // {} } ) ) {
		next if $name !~ /\Adev\.\Q$driver\E\.([0-9]+)\.wwpn\z/;
		$units{$1} = 1;
	}

	my @ports;
	foreach my $unit ( sort { $a <=> $b } keys(%units) ) {
		my $prefix = 'dev.' . $driver . '.' . $unit . '.';
		my $wwpn   = System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD::sysctl_wwn(
			$tree->{ $prefix . 'wwpn' } );
		next if !defined($wwpn);
		my $speed = $tree->{ $prefix . 'speed' };
		$speed = undef if !defined($speed) || $speed !~ /\A[0-9]+\z/ || $speed == 0;
		push(
			@ports,
			{
				kind => 'local',
				host => $driver . $unit,
				wwpn => $wwpn,
				wwnn => System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD::sysctl_wwn(
					$tree->{ $prefix . 'wwnn' }
				),
				port_id => undef,
				roles   => undef,
				state   => undef,
				speed   => ( defined($speed) ? $speed . ' Gbit' : undef ),
				fabric  => undef,
			}
		);
	} ## end foreach my $unit ( sort { $a <=> $b } keys(%units...))

	return \@ports;
} ## end sub fc_local_ports

1;
