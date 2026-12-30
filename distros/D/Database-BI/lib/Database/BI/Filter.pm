package Database::BI::Filter;

use strict;
use warnings;
# lc of a Latin-1 cell (\x{C9}) must fold as it does in the controllers, which
# get this feature from Mojo::Base -strict.
use feature 'unicode_strings';

our $VERSION = '0.028.1';

use Mojo::JSON qw(from_json);
use Readonly;
use Scalar::Util qw(blessed looks_like_number);
use Database::BI::Util qw(iso_datetime is_iso_date date_key to_iso_date parse_number);

use overload '""' => sub { $_[0]{spec} }, fallback => 1;

# The operators an f= filter may name, as written: an operator in capitals is
# refused with the rest, not read as another one.  differ (the Delta button)
# is the one whose value is another column's name.
Readonly my @OPERATORS => qw(eq ne contains starts lt le gt ge empty notempty between in differ);
Readonly my %OPERATOR  => map { $_ => 1 } @OPERATORS;

# The precision, in characters of an ISO key, of a day and of a second.
Readonly my $DAY_PRECISION    => 10;
Readonly my $SECOND_PRECISION => 19;

# Colons a between value is searched for a split: a time bound holds three.
Readonly my $MAX_BOUND_COLONS => 4;

# The operators SQL LIKE stands in for, and the pattern each makes.
Readonly my %LIKE => (
	eq       => sub { +{ -like     => $_[0] } },
	ne       => sub { +{ -not_like => $_[0] } },
	contains => sub { +{ -like     => "%$_[0]%" } },
	starts   => sub { +{ -like     => "$_[0]%" } },
);
Readonly my %ORDER_SQL => (lt => '<', le => '<=', gt => '>', ge => '>=');

sub operators { return @OPERATORS }

sub parse {
	my ($class, $spec) = @_;
	return $spec if blessed($spec) && $spec->isa(__PACKAGE__);
	return undef unless defined $spec && !ref $spec;
	my ($col, $op, $val) = split /:/, $spec, 3;
	return undef unless length($col // '') && defined $op && length $op;
	return bless { spec => $spec, column => $col, op => $op, value => $val // '' }, $class;
}

sub parse_all {
	my ($class, @specs) = @_;
	return map { $class->parse($_) // () } @specs;
}

sub spec   { return $_[0]{spec} }
sub column { return $_[0]{column} }
sub op     { return $_[0]{op} }
sub value  { return $_[0]{value} }
sub known  { return $OPERATOR{ $_[0]{op} } ? 1 : 0 }

sub columns {
	my ($self) = @_;
	return $self->{op} eq 'differ' ? ($self->{column}, $self->{value}) : ($self->{column});
}

sub bounds {
	my ($self) = @_;
	return () unless $self->{op} eq 'between';
	return between_bounds($self->{value});
}

sub in_list {
	my ($self) = @_;
	return () unless $self->{op} eq 'in';
	return in_values($self->{value});
}

sub criterion {
	my ($self) = @_;
	my ($op, $val) = @{$self}{qw(op value)};
	if (my $like = $LIKE{$op}) {
		return undef if $val =~ /[%_]/;
		# A date compares by the day in Perl (a timestamp cell is on the day it
		# names); LIKE would want the cell to be the date exactly.
		return undef if ($op eq 'eq' || $op eq 'ne') && is_iso_date($val);
		return $like->($val);
	}
	if (my $sql = $ORDER_SQL{$op}) {
		return looks_like_number($val) ? { $sql => $val } : undef;
	}
	return undef;
}

sub apply {
	my ($self, $records) = @_;
	my $test = $self->_matcher or return [ @{$records} ];
	return [ grep { $test->($_) } @{$records} ];
}

sub matches {
	my ($self, $row) = @_;
	my $test = $self->_matcher or return 1;
	return $test->($row) ? 1 : 0;
}

# The test for one row, worked out once per filter: whether the value is a
# time, at what precision, the ordered bounds of a between, the set of an in.
sub _matcher {
	my ($self) = @_;
	return $self->{_matcher} if exists $self->{_matcher};
	return $self->{_matcher} = $self->_build_matcher;
}

sub _build_matcher {
	my ($self) = @_;
	my ($col, $op, $val) = @{$self}{qw(column op value)};
	return undef unless $OPERATOR{$op};

	# differ: a row stays when its two cells do not hold identical text.  A row
	# that lacks a column counts as empty there, which also keeps a locked SQL
	# row from croaking on a key it does not have.
	if ($op eq 'differ') {
		my $text = sub { exists $_[0]{ $_[1] } ? ($_[0]{ $_[1] } // '') : '' };
		return sub { $text->($_[0], $col) ne $text->($_[0], $val) };
	}
	if ($op eq 'empty')    { return sub { ($_[0]{$col} // '') eq '' } }
	if ($op eq 'notempty') { return sub { ($_[0]{$col} // '') ne '' } }
	if ($op eq 'contains') { my $l = lc $val; return sub { index(lc($_[0]{$col} // ''), $l) != -1 } }
	if ($op eq 'starts')   { my $l = lc $val; return sub { index(lc($_[0]{$col} // ''), $l) == 0 } }
	if ($op eq 'in') {
		my %in = map { lc($_) => 1 } in_values($val);
		return sub { $in{ lc($_[0]{$col} // '') } };
	}
	return $self->_between_matcher if $op eq 'between';

	# eq ne lt le gt ge.  Compare at the precision the bound names: a bound with
	# a time in it asks about the second, a bare date asks about the day.
	# Without this, a date bound compared against a column of timestamps drops
	# every row on the boundary day, because "2026-10-27T09:15:00" sorts after
	# "2026-10-27".
	if (is_iso_date($val)) {
		my $prec = defined((iso_datetime($val))[1]) ? $SECOND_PRECISION : $DAY_PRECISION;
		my $key  = date_key($val, $prec) // $val;
		my $cmp  = {
			eq => sub { $_[0] eq $key }, ne => sub { $_[0] ne $key },
			lt => sub { $_[0] lt $key }, le => sub { $_[0] le $key },
			gt => sub { $_[0] gt $key }, ge => sub { $_[0] ge $key },
		}->{$op};
		return sub { $cmp->(_cell_date_key($_[0]{$col} // '', $prec)) };
	}
	if ($op eq 'eq') { my $l = lc $val; return sub { lc($_[0]{$col} // '') eq $l } }
	if ($op eq 'ne') { my $l = lc $val; return sub { lc($_[0]{$col} // '') ne $l } }

	# An order is a statement about numbers.  A blank or a word has no place in
	# one, so it matches none of the four, rather than counting as zero.
	my $bound = parse_number($val);
	return sub { 0 } unless defined $bound;
	my $cmp = {
		lt => sub { $_[0] <  $bound }, le => sub { $_[0] <= $bound },
		gt => sub { $_[0] >  $bound }, ge => sub { $_[0] >= $bound },
	}->{$op};
	return sub {
		my $n = parse_number($_[0]{$col} // '');
		defined $n && $cmp->($n);
	};
}

# A between of two numbers (a range of years, of prices) compares as numbers,
# inclusive at both ends and whichever bound is written first; "9" sorts after
# "10" as text.  Two times compare as date keys, anything else as lower-cased
# text.  The bounds are put in order first, so "2026-12-31:2026-01-01" is the
# year, not nothing.
sub _between_matcher {
	my ($self) = @_;
	my $col = $self->{column};
	my ($lo, $hi) = between_bounds($self->{value});
	return sub { 0 } unless defined $lo;
	if (is_iso_date($lo) && is_iso_date($hi)) {
		my $prec = (grep { defined((iso_datetime($_))[1]) } $lo, $hi) ? $SECOND_PRECISION : $DAY_PRECISION;
		($lo, $hi) = map { date_key($_, $prec) // $_ } $lo, $hi;
		($lo, $hi) = ($hi, $lo) if $lo gt $hi;
		return sub {
			my $key = _cell_date_key($_[0]{$col} // '', $prec);
			$key ge $lo && $key le $hi;
		};
	}
	my ($nlo, $nhi) = (parse_number($lo), parse_number($hi));
	if (defined $nlo && defined $nhi) {
		($nlo, $nhi) = ($nhi, $nlo) if $nlo > $nhi;
		return sub {
			my $n = parse_number($_[0]{$col} // '');
			defined $n && $n >= $nlo && $n <= $nhi;
		};
	}
	($lo, $hi) = (lc $lo, lc $hi);
	($lo, $hi) = ($hi, $lo) if $lo gt $hi;
	return sub {
		my $key = lc($_[0]{$col} // '');
		$key ge $lo && $key le $hi;
	};
}

sub between_bounds {
	my ($val) = @_;
	return () unless defined $val;
	# A bound that is a time holds at most three colons (hh:mm:ss, and the
	# offset's), so only the first four colons can end one.  Trying every colon
	# copied the text again for each, which took seconds on a value of a
	# hundred thousand colons.
	my @at;
	my $pos = -1;
	while (@at < $MAX_BOUND_COLONS && ($pos = index($val, ':', $pos + 1)) != -1) { push @at, $pos }
	return () unless @at;
	for my $i (@at) {
		my ($lo, $hi) = (substr($val, 0, $i), substr($val, $i + 1));
		return ($lo, $hi) if is_iso_date($lo) && is_iso_date($hi);
	}
	my ($lo, $hi) = (substr($val, 0, $at[0]), substr($val, $at[0] + 1));
	return () unless length $lo && length $hi;
	return ($lo, $hi);
}

sub in_values {
	my ($val) = @_;
	local $@;
	my $list;
	return () unless eval { $list = from_json($val // q{}); 1 };
	return () unless ref($list) eq 'ARRAY';
	return map { $_ // '' } grep { !ref } @{$list};
}

# The comparable form of a cell in a date filter: an ISO cell keyed as it is,
# a M/D/YYYY or D-Mon-YYYY cell rewritten as ISO first, and anything else as itself.
sub _cell_date_key {
	my ($cell, $precision) = @_;
	my $iso = to_iso_date($cell);
	my @part = defined $iso ? iso_datetime($iso) : ();
	return $cell unless @part;
	my ($day, $hour, $min, $sec) = @part;
	return $day if $precision < $SECOND_PRECISION;
	return sprintf '%sT%s:%s:%s', $day, $hour // '00', $min // '00', $sec // '00';
}

1;

__END__

=encoding utf8

=head1 NAME

Database::BI::Filter - one f= row filter, read once

=head1 SYNOPSIS

    use Database::BI::Filter;

    my $f = Database::BI::Filter->parse('amount:between:10:20') or next;
    $f->column;                     # 'amount'
    $f->known or refuse($f->op);
    my $kept = $f->apply(\@rows);   # a new array

    my @filters = Database::BI::Filter->parse_all(@{ $c->every_param('f') });

=head1 DESCRIPTION

A filter is written C<column:operator:value> wherever it travels: the f= and
cf= parameters, a canvas card's stored filters, the relative time range's
bounds and the h= limits of a pivot.  This class is the one reading of that
text: C<parse> splits it once, and every rule about what it means (which
operators there are, which columns it names, how dates, numbers, ranges and
lists compare, what may go to SQL) is a method here, so the table, the charts,
the canvas and the exports cannot read one spec two ways.

The object stringifies to the spec it was parsed from, so it can stand
wherever the text did.

The operators: C<eq ne contains starts lt le gt ge empty notempty between in
differ>.  Text comparisons ignore case.  A value that is a date or timestamp
compares as a time, at the day or the second the value names, and a cell in
M/D/YYYY is read as that date.  The four orders compare numbers, read by
C<Database::BI::Util::parse_number>, and match no row for a value that is not
one.  C<between> takes C<lo:hi> (see C<between_bounds>), C<in> a JSON list
(see C<in_values>), and C<differ> a second column's name.

=head1 METHODS

=head2 parse

    my $f = Database::BI::Filter->parse($spec);

=head3 API SPECIFICATION

=head4 INPUT

    $spec: a 'column:operator:value' string, or a Database::BI::Filter

=head4 OUTPUT

A Database::BI::Filter (the argument itself when it already is one), or undef
when the spec has no column or no operator, or is not a string.  Such a spec
has never filtered anything, and every reader skips it.  An operator that is
not one of C<operators> is parsed (see C<known>).

=head2 parse_all

    my @filters = Database::BI::Filter->parse_all(@specs);

=head3 API SPECIFICATION

=head4 INPUT

    @specs: strings or Database::BI::Filter objects

=head4 OUTPUT

The filters C<parse> returns, in order, without the undefined ones.

=head2 operators

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

The list of operators, in the order the refusal message names them.

=head2 spec, column, op, value

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

The text parsed, and its three parts.  C<value> is the empty string when the
spec has none; it may hold colons.

=head2 known

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

1 when the operator is one of C<operators>, else 0.  An unknown operator is
refused for a request (a 400) and keeps every row when applied.

=head2 columns

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

The columns the filter reads: its column, and for C<differ> the column its
value names as well.

=head2 bounds

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

For C<between>, C<between_bounds> of the value; otherwise the empty list.

=head2 in_list

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

For C<in>, C<in_values> of the value; otherwise the empty list.

=head2 criterion

=head3 API SPECIFICATION

=head4 INPUT

None.

=head4 OUTPUT

The Database::Abstraction criterion for the filter's column, or undef when it
must be applied in Perl:

    eq / ne                 -like / -not_like the value, unless it holds % or _
                            or is a date (a date compares by the day)
    contains / starts       -like '%value%' / 'value%', unless it holds % or _
    lt / le / gt / ge       < <= > >= the value, when it looks like a number
    anything else           undef

=head2 apply

    my $kept = $f->apply(\@records);

=head3 API SPECIFICATION

=head4 INPUT

    $records: arrayref of hashrefs

=head4 OUTPUT

A new arrayref of the records the filter keeps, in order; all of them for an
unknown operator.  Neither the arrayref given nor its records are changed.

=head2 matches

=head3 API SPECIFICATION

=head4 INPUT

    $row: hashref

=head4 OUTPUT

1 when C<apply> would keep the row, else 0.

=head1 FUNCTIONS

=head2 between_bounds

    Database::BI::Filter::between_bounds('2026-01-01 09:00:2026-01-31');

The separator is a colon and a timestamp holds colons of its own, so the
value is split where both sides read as dates or timestamps if there is such
a place, and at the first colon otherwise.

=head3 API SPECIFICATION

=head4 INPUT

    $val: string, optional

=head4 OUTPUT

The two bounds, both non-empty, in the order written; the empty list when
there is no colon or either side is empty.

=head2 in_values

=head3 API SPECIFICATION

=head4 INPUT

    $val: a JSON array, as text

=head4 OUTPUT

Its plain scalars, a null as the empty string.  Anything else lists nothing,
so a damaged link matches no row rather than every row.

=head1 AUTHOR

Nigel Horne C<< <njh@nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.

=cut
