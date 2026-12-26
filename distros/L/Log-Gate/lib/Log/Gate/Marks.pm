package Log::Gate::Marks;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Exporter   qw( import );
use List::Util qw( max );

our @EXPORT_OK
	= qw( join_key split_key mark_key live_mark mark_hosts value_verdict mark_set mark_unset bound_expiring_store );

=head1 NAME

Log::Gate::Marks - The mark store, named brands on a key that expire.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Gate::Marks qw( mark_key live_mark mark_set mark_unset );

    my %marks;
    my $key = mark_key( $entry, $data, $ip );
    mark_set( \%marks, 'failed_login', $key, undef, 3600, $now );
    my $mark = live_mark( \%marks, 'failed_login', $key, $now );
    mark_unset( \%marks, 'failed_login', $key );

=head1 DESCRIPTION

This is the mark machinery, over any store hashref. A mark is a brand of some
name on a key, an address or a account most often, that lasts for a while, so
one rule can leave word for another. Nothing here knows of files, buses, or
wall clocks... state in, verdicts and brands out. Keeping the store past the
life of the process, or sharing it between hosts, is for what holds it.

The store shape is per mark name a hash of branded keys, each
C<< { expires, set?, value?, here?, hosts? } >>... C<here> is true for a
brand set on this host, and C<hosts> is a hash keyed by the other hosts
that have set it, for a store shared between hosts.

=head1 FUNCTIONS

=head2 join_key

Joins the parts of a key into the one string a store keeps it under, on the
unit separator, C<\x1f>. A log value can hold one of those, so one in a part
is escaped, and two different lists of parts never come to the one key... with
out that a account named for the parts of another key would be taken for it. A
part that has none is in the key as it is.

Every key of a mark, a tracked record, and a window of the C<limit> gate and
its kin is made by this, a key of the one part included. L</split_key> is the
way back.

    my $key = join_key( '192.0.2.7', 'neti' );    # "192.0.2.7\x1fneti"

=cut

sub join_key {
	my (@parts) = @_;

	# \x1e leads a escape, so has to be escaped as well
	return join( "\x1f", map { s/([\x1e\x1f])/$1 eq "\x1f" ? "\x1es" : "\x1ee"/ger } @parts );
}

=head2 split_key

Returns the list of parts a key was joined from, each as it was.

    my @parts = split_key($key);    # ( '192.0.2.7', 'neti' )

=cut

sub split_key {
	my ($key) = @_;

	# split makes no parts at all of a empty string, which is a key of one
	my @parts = $key eq '' ? ('') : split( /\x1f/, $key, -1 );

	return map { s/\x1e([es])/$1 eq 's' ? "\x1f" : "\x1e"/ger } @parts;
}

=head2 mark_key

Resolves a mark entry's key against a line... C<vars> joins each named
capture's value into one compound key, C<var> takes that capture alone, and
neither takes the passed offender IP, L</join_key> making the key of whichever
it is. Any piece missing means no key at all, a undef... never a partial join.

    my $key = mark_key( $entry, $data, $ip );

=cut

sub mark_key {
	my ( $entry, $data, $ip ) = @_;

	if ( defined( $entry->{vars} ) ) {
		my @parts;
		foreach my $var ( @{ $entry->{vars} } ) {
			if ( !defined( $data->{$var} ) ) {
				return undef;
			}
			push( @parts, $data->{$var} );
		}
		return join_key(@parts);
	} ## end if ( defined( $entry->{vars} ) )

	my $value = defined( $entry->{var} ) ? $data->{ $entry->{var} } : $ip;

	return defined($value) ? join_key($value) : undef;
} ## end sub mark_key

=head2 live_mark

Looks a brand up in a store, live ones only. Returns the mark's hash ref,
C<< { expires, set?, value?, here?, hosts? } >>, or undef when the key is not branded under
the name or the brand has expired.

    my $mark = live_mark( $store, 'brute_force', '192.0.2.7', $now );

=cut

sub live_mark {
	my ( $store_all, $mark_name, $key, $now ) = @_;

	my $mark = $store_all->{$mark_name}{$key};
	if ( !defined($mark) || $mark->{expires} <= $now ) {
		return undef;
	}
	return $mark;
}

=head2 mark_hosts

Returns how many hosts have set a brand, this one when it has and each
other host the brand says did.

    if ( mark_hosts($mark) >= 3 ) { ... }

=cut

sub mark_hosts {
	my ($mark) = @_;

	return ( $mark->{here} ? 1 : 0 ) + scalar( keys( %{ $mark->{hosts} // {} } ) );
}

=head2 value_verdict

Judges a marked or not_marked gate's value compares against a live mark...
C<value_is> wants the mark's value to equal the found var it names,
C<value_not> wants it to differ. Returns C<fails> when a compare provably
fails, both sides present and disagreeing, else C<unknown> when a compare
could not be judged for a side missing, else C<holds>, which is also the
answer with no compares at all.

    if ( value_verdict( $gate, $mark, $data ) eq 'holds' ) { ... }

=cut

sub value_verdict {
	my ( $entry, $mark, $data ) = @_;

	my $verdict = 'holds';
	foreach my $compare ( 'value_is', 'value_not' ) {
		if ( !defined( $entry->{$compare} ) ) {
			next;
		}
		my $against = $data->{ $entry->{$compare} };
		if ( !defined( $mark->{value} ) || !defined($against) ) {
			$verdict = 'unknown';
			next;
		}
		my $same = $mark->{value} eq $against;
		if ( ( $compare eq 'value_is' && !$same ) || ( $compare eq 'value_not' && $same ) ) {
			return 'fails';
		}
	} ## end foreach my $compare ( 'value_is', 'value_not' )

	return $verdict;
} ## end sub value_verdict

=head2 bound_expiring_store

Bounds a store of expiring entries at the shared 10000 cap ahead of
inserting a new key... expired entries are pruned first, then the soonest
to expire is evicted, found by a linear min-scan rather than a sort, as
this can run per line under a deliberate key flood. It is not specific to
marks, and will bound any hash of hashes with a C<expires>.

    bound_expiring_store( $store, $key, $now );

=cut

sub bound_expiring_store {
	my ( $store, $key_value, $now ) = @_;

	if ( defined( $store->{$key_value} ) || scalar( keys( %{$store} ) ) < 10000 ) {
		return;
	}

	foreach my $key ( keys( %{$store} ) ) {
		if ( $store->{$key}{expires} <= $now ) {
			delete( $store->{$key} );
		}
	}
	if ( scalar( keys( %{$store} ) ) >= 10000 ) {
		my $soonest;
		foreach my $key ( keys( %{$store} ) ) {
			if ( !defined($soonest) || $store->{$key}{expires} < $store->{$soonest}{expires} ) {
				$soonest = $key;
			}
		}
		delete( $store->{$soonest} );
	}

	return;
} ## end sub bound_expiring_store

=head2 mark_set

Brands a key into a mark name's store... setting refreshes the expiry, but
never to sooner than a live brand already has. The set time stays first-seen, so the
sequence gate orders by when each stage first fired rather than when it was
last touched. A full store first drops the expired, then the
soonest-expiring. The optional
C<$on_set> callback hears C<< ( $name, $key, $value, $expires, $set ) >>
after the brand lands, for sharing it with other hosts and the like.

    mark_set( $store, $name, $key, $value, $ttl, $now, $on_set );

=cut

sub mark_set {
	my ( $store_all, $name, $key, $value, $ttl, $now, $on_set ) = @_;

	my $store = $store_all->{$name};
	$store //= $store_all->{$name} = {};

	bound_expiring_store( $store, $key, $now );

	# a live brand keeps when it was first set, a new or lapsed one starts now
	my $held    = live_mark( $store_all, $name, $key, $now );
	my $set     = $now;
	my $expires = $now + $ttl;
	if ( defined($held) ) {
		$set     = $held->{set} // $now;
		$expires = max( $expires, $held->{expires} );
	}
	# set here, and still set by whichever other hosts a live brand says
	my $hosts = defined($held) ? $held->{hosts} : undef;
	$store->{$key} = {
		'expires' => $expires,
		'set'     => $set,
		'here'    => 1,
		defined($value) ? ( 'value' => $value ) : (),
		defined($hosts) ? ( 'hosts' => $hosts ) : (),
	};

	if ( defined($on_set) ) {
		$on_set->( $name, $key, $value, $expires, $set );
	}

	return;
} ## end sub mark_set

=head2 mark_unset

Lifts a brand from a key, and drops the mark name's store with it once that
leaves it empty. Returns 1 when there was such a brand to lift, else 0. The
optional C<$on_unset> callback hears C<< ( $name, $key ) >> after a lift...
for sharing it with other hosts and the like.

    if ( mark_unset( $store, $name, $key, $on_unset ) ) { ... }

=cut

sub mark_unset {
	my ( $store_all, $name, $key, $on_unset ) = @_;

	my $store = $store_all->{$name};
	if ( !defined($store) || !defined( $store->{$key} ) ) {
		return 0;
	}

	delete( $store->{$key} );
	if ( !%{$store} ) {
		delete( $store_all->{$name} );
	}
	if ( defined($on_unset) ) {
		$on_unset->( $name, $key );
	}

	return 1;
} ## end sub mark_unset

1;
