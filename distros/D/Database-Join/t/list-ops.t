#!perl -w

# IN / NOT IN (SQL spelling) and -in / -not_in (Database::Abstraction
# spelling) both work on the array and SQLite backends, and the caller's
# criteria hashref is never modified.

use strict;
use warnings;

use Test::Most;

use lib 't/lib';

BEGIN {
	eval { require Database::Abstraction; 1 }
		or plan(skip_all => 'Database::Abstraction needed');
}

use Database::Join;

# Honours -in / -not_in like Database::Abstraction, and nothing else
{
	package LODA;
	sub new { my ($c, %a) = @_; return bless {%a}, $c }
	sub columns { return $_[0]{cols} }
	sub updated { return 0 }
	sub selectall_arrayref {
		my ($self, $crit) = @_;
		my @rows = @{ $self->{rows} };
		for my $col (keys %{ $crit // {} }) {
			my $v = $crit->{$col};
			if (ref $v eq 'HASH') {
				for my $op (keys %{$v}) {
					my %set = map { $_ => 1 } @{ $v->{$op} };
					if    ($op eq '-in')     { @rows = grep { $set{ $_->{$col} } } @rows }
					elsif ($op eq '-not_in') { @rows = grep { !$set{ $_->{$col} } } @rows }
					else { die "Unknown operator '$op'" }
				}
			} else {
				@rows = grep { $_->{$col} eq $v } @rows;
			}
		}
		return [ map { {%{$_}} } @rows ];
	}
	sub DESTROY {}
}

sub make {
	my $backend = shift;
	my $a = LODA->new(cols => [qw(entry tier)], rows => [
		{ entry => 'k1', tier => 'gold' },
		{ entry => 'k2', tier => 'silver' },
		{ entry => 'k3', tier => 'bronze' },
	]);
	my $b = LODA->new(cols => [qw(entry score)], rows => [
		{ entry => 'k1', score => 1 }, { entry => 'k2', score => 2 }, { entry => 'k3', score => 3 },
	]);
	return Database::Join->new(databases => [$a, $b], join_column => 'entry', backend => $backend);
}

sub keys_of { return join ',', sort map { $_->{entry} } @{ $_[0] } }

for my $backend (qw(array sqlite)) {
	my $j = make($backend);

	is(keys_of($j->selectall_arrayref(tier => { IN => ['gold', 'silver'] })), 'k1,k2', "$backend: IN");
	is(keys_of($j->selectall_arrayref(tier => { '-in' => ['gold', 'silver'] })), 'k1,k2', "$backend: -in");
	is(keys_of($j->selectall_arrayref(tier => { 'NOT IN' => ['bronze'] })), 'k1,k2', "$backend: NOT IN");
	is(keys_of($j->selectall_arrayref(tier => { '-not_in' => ['bronze'] })), 'k1,k2', "$backend: -not_in");
	is(keys_of($j->selectall_arrayref(entry => { IN => ['k3'] })), 'k3', "$backend: IN on the join column");

	my %crit = (tier => { IN => ['gold'] });
	$j->selectall_arrayref(%crit);
	is_deeply(\%crit, { tier => { IN => ['gold'] } }, "$backend: caller's criteria unchanged");
}

done_testing();
