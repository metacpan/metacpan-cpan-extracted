package App::Baphomet::App::Command::banished;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Ref::Util  qw( is_plain_arrayref is_plain_hashref );
use List::Util qw( any );
use App::Baphomet::App -command;
use Log::Gate::IP qw( compile_networks ip_in_networks );
use JSON::MaybeXS ();

=head1 NAME

App::Baphomet::App::Command::banished - Show who Kur holds, seen from the watcher's seat.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    baphomet banished
    baphomet banished sshd
    baphomet banished --ip 1.2.3.4

=head1 DESCRIPTION

Asks the Baphomet manager, over its socket, for who Kur holds via the
C<banished> command. The manager is the one that talks to Ereshkigal, the
source of truth... it pares the banned lists to the kurs this Baphomet
feeds and merges in each galla's pending bans, banishments spoken but not
yet heard, marked C<pending>, so this command reaches only the one manager
socket rather than around it.

A kur this Baphomet targets that is a fan_out kur on the Ereshkigal side
has no ban list of its own... the banishments land on its members, so
such a kur is shown with its member list and each member's holdings.

The recidive kur, when configured, is included alongside the watched kurs.

Banned networks are shown beside the IPs, under C<banned_cidr> and
C<cidr_expires>, and those pending under C<pending_cidr>. A kur Ereshkigal
could not read has a C<error>, and one whose galla could not be asked what it
has pending a C<pending_error>.

C<--ip> shows only the kurs holding that IP, on its own or by a network it is
in, and any that could not say.

The manager must be running... with it down there is nothing to ask, and
the command errors rather than falling back to Ereshkigal.

=head1 METHODS

Standard L<App::Cmd::Command> methods... abstract, description, usage_desc,
opt_spec, validate_args, and execute.

=cut

# the subs below with out a comment block are App::Cmd::Command hooks the
# framework calls... abstract and description for the help, usage_desc and
# opt_spec for the usage line and option parsing, validate_args to vet the
# args ahead of execute, and execute for the work itself. their contract is
# App::Cmd's, so they are not documented one by one here

sub abstract { return 'show who Kur holds for the kurs this Baphomet feeds' }

sub description {
	return
		  'Asks the Baphomet manager for the banned lists of the kurs this '
		. 'Baphomet feeds, expanding fan_out kurs to their members, and merging '
		. 'in each galla\'s pending bans. With a kur name, just that one. With '
		. '--ip, only the kurs holding that IP, or a network it is in, are shown, '
		. 'and any that could not say.';
}

sub usage_desc { return '%c banished %o [kur]'; }

sub opt_spec {
	return ( [ 'ip=s', 'only show the kurs holding this IP' ], );
}

sub validate_args {
	my ( $self, $opt, $args ) = @_;

	if ( @{$args} > 1 ) {
		$self->usage_error('banished takes at most one arg, a kur name');
	}

	return;
}

sub execute {
	my ( $self, $opt, $args ) = @_;

	# the manager does the whole gathering now... the Ereshkigal ask, the
	# fan_out expansion, and the pending merge. this side just asks it, over
	# the one socket, and shapes the answer for the eye
	my $call_args = {};
	if ( @{$args} ) {
		$call_args->{name} = $args->[0];
	}

	my $result = $self->app->manager_call( 'banished', $call_args );

	if ( defined( $opt->ip ) ) {
		$result = _pare_to_ip( $result, $opt->ip );
	}

	print JSON::MaybeXS->new( 'pretty' => 1, 'canonical' => 1 )->encode($result);

	return;
} ## end sub execute

# what of a kur's holdings cover the one IP... the ban on the IP itself and
# those on the networks it is in, as either has the firewall drop it
#
# args:
#   $held :: hashref of what is held, as the manager answers for a kur or a
#       member of one... banned (arrayref of IPs), expires (hashref of IP to
#       epoch, 0 meaning never), banned_cidr (arrayref of networks), and
#       cidr_expires (hashref of network to epoch), or error
#   $ip :: the IP string, compared with banned as a exact string
#
# returns:
#   hashref of what covers it, empty when nothing does... banned => 1 and
#   expires, the epoch, for the IP itself, banned_cidr and cidr_expires, the
#   same shape as they came but of the networks it is in alone, and error
#   when there was one
#
# example:
#   _holding_ip( { 'banned' => ['192.0.2.7'], 'expires' => { '192.0.2.7' => 0 },
#       'banned_cidr' => [ '192.0.2.0/24', '198.51.100.0/24' ],
#       'cidr_expires' => { '192.0.2.0/24' => 1763300000, '198.51.100.0/24' => 0 } }, '192.0.2.7' );
#   # { 'banned' => 1, 'expires' => 0, 'banned_cidr' => ['192.0.2.0/24'],
#   #   'cidr_expires' => { '192.0.2.0/24' => 1763300000 } }
sub _holding_ip {
	my ( $held, $ip ) = @_;

	my $found = {};
	if ( defined( $held->{error} ) ) {
		$found->{error} = $held->{error};
	}

	if ( is_plain_arrayref( $held->{banned} ) && any { $_ eq $ip } @{ $held->{banned} } ) {
		$found->{banned} = 1;
		if ( is_plain_hashref( $held->{expires} ) && defined( $held->{expires}{$ip} ) ) {
			$found->{expires} = $held->{expires}{$ip};
		}
	}

	my @networks = _networks_of( $held->{banned_cidr}, $ip );
	if (@networks) {
		$found->{banned_cidr} = \@networks;
		if ( is_plain_hashref( $held->{cidr_expires} ) ) {
			$found->{cidr_expires} = { map { $_ => $held->{cidr_expires}{$_} } @networks };
		}
	}

	return $found;
} ## end sub _holding_ip

# which of a list of networks a IP is in
#
# args:
#   $networks :: arrayref of networks, such as '192.0.2.0/24', or undef for
#       none
#   $ip :: the IP string
#
# returns:
#   the list of those it is in, as they were written and in the same order
#
# example:
#   my @networks = _networks_of( [ '192.0.2.0/24', '198.51.100.0/24' ], '192.0.2.7' );    # ('192.0.2.0/24')
sub _networks_of {
	my ( $networks, $ip ) = @_;

	if ( !is_plain_arrayref($networks) ) {
		return ();
	}

	return grep { ip_in_networks( compile_networks( [$_], 'a held network' ), $ip ) } @{$networks};
}

# pares the manager's banished answer down to the one IP for --ip... each
# kur reduced to whether it holds it, outright, by a network it is in, on a
# fan_out kur's members, or pending, and kurs not holding it at all dropped.
# one that could not say is kept with its error, as it may well hold it
#
# args:
#   $result :: hashref, the manager's banished answer... kurs is a hash of
#       kur name to entry, each as _holding_ip takes it, or with members
#       (hashref of member kur name to the same), plus pending (arrayref of
#       IPs not yet heard by Kur), pending_cidr (the same of networks), and
#       pending_error (why the galla could not say)
#   $ip :: the IP string to pare to
#
# returns:
#   hashref... ip, the IP; kurs, a hash of kur name to a hashref of what was
#   found, what _holding_ip gives for it, members => { member => the same }
#   when members hold it or could not say, pending => 1 when pending,
#   pending_cidr, a arrayref of the pending networks it is in, and
#   pending_error. a kur with none of these is left out, so kurs may be empty
#
# example:
#   my $pared = _pare_to_ip( $result, '192.0.2.7' );
#   # { 'ip' => '192.0.2.7',
#   #   'kurs' => { 'sshd' => { 'banned' => 1, 'expires' => 1763300000 } } }
sub _pare_to_ip {
	my ( $result, $ip ) = @_;

	my $pared = { 'ip' => $ip, 'kurs' => {} };

	foreach my ( $kur, $entry ) ( %{ $result->{kurs} } ) {
		my $found = _holding_ip( $entry, $ip );

		if ( is_plain_hashref( $entry->{members} ) ) {
			foreach my ( $member, $held ) ( %{ $entry->{members} } ) {
				my $member_found = _holding_ip( $held, $ip );
				if ( keys( %{$member_found} ) ) {
					$found->{members}{$member} = $member_found;
				}
			}
		}

		if ( is_plain_arrayref( $entry->{pending} ) && any { $_ eq $ip } @{ $entry->{pending} } ) {
			$found->{pending} = 1;
		}
		my @pending_networks = _networks_of( $entry->{pending_cidr}, $ip );
		if (@pending_networks) {
			$found->{pending_cidr} = \@pending_networks;
		}
		if ( defined( $entry->{pending_error} ) ) {
			$found->{pending_error} = $entry->{pending_error};
		}

		if ( keys( %{$found} ) ) {
			$pared->{kurs}{$kur} = $found;
		}
	} ## end foreach my ( $kur, $entry ) ( %{ $result->{kurs...}})

	return $pared;
} ## end sub _pare_to_ip

1;
