package Date::DayOfWeek::Cycle;
use strict;
use warnings;
use Carp;
use Storable ();
use Date::DayOfWeek ();
use Date::DayOfWeek::DataFile qw( find_data_files read_data_file );

require Exporter;
our @ISA       = qw(Exporter);
our @EXPORT_OK = qw( cycle_names cycle_info cycle_position rd_from_date );
our $VERSION   = '2.032';

our @CARP_NOT = qw( Date::DayOfWeek::Lore );

# The seven-day week, built in. 1 January, 1 AD (Rata Die 1) was a Monday.
my %WEEKDAY = (
    name   => 'weekday',
    title  => 'The seven-day week',
    length => 7,
    names  => [qw( sunday monday tuesday wednesday thursday friday saturday )],
    anchor => { rd => 1, position => 'monday' },
);

my %REQUIRED = map { $_ => 1 } qw( name title length names anchor sources );
my %OPTIONAL = map { $_ => 1 } qw( summary region era notes verified );
my %GRADE    = map { $_ => 1 } qw( A B C );

my %cache;

sub cycle_names {
    return sort( 'weekday', grep { $_ ne 'weekday' } keys %{ find_data_files('Cycle') } );
}

sub cycle_info {
    my $name = shift;
    return Storable::dclone( _cycle($name) );
}

sub cycle_position {
    my $name  = shift;
    my $cycle = _cycle($name);
    my $rd    = rd_from_date(@_);
    my $index = ( $rd - $cycle->{anchor}{rd} + $cycle->{anchor}{index} ) % $cycle->{length};
    my $pos   = $cycle->{names}[$index];
    return wantarray ? ( $pos, $index ) : $pos;
}

# Rata Die day for a Gregorian date (day 1 is 1 January, 1 AD; proleptic
# Gregorian, so year 0 and negative years work). Howard Hinnant's
# days_from_civil, counted from 1 March of year 0.
sub rd_from_date {
    my ( $day, $month, $year );
    if ( @_ == 1 && ref $_[0] ) {
        ( $day, $month, $year ) = Date::DayOfWeek::_from_object( $_[0] );
    }
    else {
        croak "rd_from_date() takes a day, a month and a year, or a date object"
            unless @_ == 3;
        ( $day, $month, $year ) = @_;
        croak "Not a real date: " . join( '-', map { defined ? $_ : 'undef' } $year, $month, $day )
            unless Date::DayOfWeek::valid_date( $day, $month, $year );
    }
    $year -= 1 if $month <= 2;
    my $era = _floor_div( $year, 400 );
    my $yoe = $year - $era * 400;
    my $doy = int( ( 153 * ( $month > 2 ? $month - 3 : $month + 9 ) + 2 ) / 5 ) + $day - 1;
    my $doe = $yoe * 365 + int( $yoe / 4 ) - int( $yoe / 100 ) + $doy;
    return $era * 146097 + $doe - 305;
}

sub _floor_div {
    my ( $a, $b ) = @_;
    my $q = int( $a / $b );
    $q-- if $q * $b > $a;
    return $q;
}

sub _cycle {
    my $name = shift;
    croak "A cycle name is needed" unless defined $name;
    croak "Cycle names are lower-case letters, digits and underscores, not '$name'"
        unless $name =~ /^[a-z0-9_]+$/;
    return $cache{$name} if $cache{$name};

    my $data;
    if ( $name eq 'weekday' ) {
        $data = Storable::dclone( \%WEEKDAY );
    }
    else {
        my $path = find_data_files('Cycle')->{$name}
            or croak "No cycle named '$name'. Known: " . join( ', ', cycle_names() );
        $data = read_data_file($path);
        _validate( $data, $path, $name );
        my ( $y, $m, $d ) = $data->{anchor}{date} =~ /^(-?\d+)-(\d\d)-(\d\d)$/;
        $data->{anchor}{rd} = rd_from_date( $d + 0, $m + 0, $y + 0 );
    }
    my %index;
    @index{ @{ $data->{names} } } = 0 .. $#{ $data->{names} };
    $data->{anchor}{index} = $index{ $data->{anchor}{position} };
    return $cache{$name} = $data;
}

sub _validate {
    my ( $data, $where, $expect ) = @_;
    my $fail = sub { croak "Cycle file $where: $_[0]" };

    for my $key ( sort keys %REQUIRED ) {
        $fail->("missing '$key'") unless exists $data->{$key};
    }
    for my $key ( sort keys %$data ) {
        $fail->("unknown key '$key'") unless $REQUIRED{$key} || $OPTIONAL{$key};
    }
    $fail->("'name' is '$data->{name}' but the file is named '$expect'")
        if !defined $data->{name} || ref $data->{name} || $data->{name} ne $expect;
    $fail->("'weekday' is built in and cannot be replaced") if $expect eq 'weekday';
    $fail->("'title' must be text")
        if !defined $data->{title} || ref $data->{title} || $data->{title} !~ /\S/;

    my $length = $data->{length};
    $fail->("'length' must be a whole number from 2 up")
        unless defined $length && !ref $length && $length =~ /^\d+$/ && $length >= 2;

    my $names = $data->{names};
    $fail->("'names' must be a list") unless ref $names eq 'ARRAY';
    $fail->( "'names' has " . scalar(@$names) . " entries but 'length' is $length" )
        unless @$names == $length;
    my %seen;
    for my $n (@$names) {
        $fail->("every name must be lower-case letters, digits and underscores")
            unless defined $n && !ref $n && $n =~ /^[a-z0-9_]+$/;
        $fail->("'$n' is in 'names' twice") if $seen{$n}++;
    }

    my $anchor = $data->{anchor};
    $fail->("'anchor' must be an object with 'date' and 'position'")
        unless ref $anchor eq 'HASH' && defined $anchor->{date} && defined $anchor->{position};
    my ( $y, $m, $d ) = $anchor->{date} =~ /^(-?\d+)-(\d\d)-(\d\d)$/
        or $fail->("anchor date must be YYYY-MM-DD, not '$anchor->{date}'");
    $fail->("anchor date '$anchor->{date}' is not a real date")
        unless Date::DayOfWeek::valid_date( $d + 0, $m + 0, $y + 0 );
    $fail->("anchor position '$anchor->{position}' is not in 'names'")
        unless $seen{ $anchor->{position} };

    my $sources = $data->{sources};
    $fail->("'sources' must be a list with at least one source")
        unless ref $sources eq 'ARRAY' && @$sources;
    for my $i ( 0 .. $#$sources ) {
        my $s = $sources->[$i];
        my $n = $i + 1;
        $fail->("source $n must be an object") unless ref $s eq 'HASH';
        $fail->("source $n needs a 'url' or a 'citation'")
            unless grep { defined $s->{$_} && !ref $s->{$_} && $s->{$_} =~ /\S/ } qw( url citation );
        $fail->("source $n: 'url' must start with http:// or https://")
            if defined $s->{url} && $s->{url} !~ m{^https?://\S+$};
        $fail->("source $n: 'grade' must be A, B or C")
            if exists $s->{grade} && !( defined $s->{grade} && $GRADE{ $s->{grade} } );
    }
    return 1;
}

1;

__END__

=head1 NAME

Date::DayOfWeek::Cycle - where a date falls in a repeating cycle of days

=head1 SYNOPSIS

    use Date::DayOfWeek::Cycle qw( cycle_names cycle_info cycle_position rd_from_date );

    my $day = cycle_position( 'weekday', 18, 12, 2026 );   # 'friday'
    my ( $day, $index ) = cycle_position( 'weekday', 18, 12, 2026 );   # ('friday', 5)

    cycle_names();                  # ('weekday', and any cycle files installed)
    cycle_info('weekday')->{length};   # 7
    rd_from_date( 1, 1, 1 );        # 1: Rata Die day 1 is 1 January, 1 AD

=head1 DESCRIPTION

Many traditions name days by a repeating cycle: the seven-day week, the
Javanese five-day market week, the Aztec 260-day count. This module turns
a date into a position in such a cycle.

Every date is first turned into its Rata Die day number, the count of days
from 1 January, 1 AD (day 1) in the proleptic Gregorian calendar. A cycle
has a length, an ordered list of position names, and an anchor: one date
and the position it has. Then

    position = ( rd(date) - rd(anchor) + index(anchor position) ) mod length

The seven-day week is built in as the cycle C<weekday>, with positions
C<sunday> to C<saturday>. It always agrees with
L<Date::DayOfWeek/dayofweek>.

Other cycles are JSON data files in C<Date/DayOfWeek/Cycle/> on C<@INC>
(see L<Date::DayOfWeek::DataFile>):

    {
      "name":    "pasaran",
      "title":   "Javanese five-day market week",
      "length":  5,
      "names":   [ "legi", "pahing", "pon", "wage", "kliwon" ],
      "anchor":  { "date": "2008-05-06", "position": "wage" },
      "sources": [ { "url": "https://...", "grade": "B" } ]
    }

C<name>, C<title>, C<length>, C<names>, C<anchor> and C<sources> are
required; C<summary>, C<region>, C<era>, C<notes> and C<verified> are
optional. The anchor date is C<YYYY-MM-DD> in the Gregorian calendar, with a
leading C<-> for years before year 0. No cycle files ship yet; they come
with the traditions that use them. Cycles made of two or more cycles at once
(such as the 35-day Javanese weton) are planned in issue #57.

=head1 FUNCTIONS

=head2 cycle_position

    my $name = cycle_position( $cycle, $day, $month, $year );
    my ( $name, $index ) = cycle_position( $cycle, $datetime );

The position name of the date in the cycle, and in list context its index
(0 for the first name). The date is a day, month and year, or a date object
read the same way as L<Date::DayOfWeek/dayofweek> reads one.

=head2 cycle_names

    my @cycles = cycle_names();

Every cycle, sorted: C<weekday> and every cycle file found.

=head2 cycle_info

    my $info = cycle_info('weekday');

A copy of the cycle's data: C<name>, C<title>, C<length>, C<names>, the
C<anchor> (with its Rata Die day as C<rd> and its index as C<index>), and
any other fields from its file.

=head2 rd_from_date

    my $rd = rd_from_date( $day, $month, $year );
    my $rd = rd_from_date( $datetime );

The Rata Die day number of a Gregorian date: 1 for 1 January, 1 AD, 0 for
31 December of year 0 (1 BC), and so on.

=head1 ERRORS

=over 4

=item A cycle name is needed

=item Cycle names are lower-case letters, digits and underscores, not '...'

=item No cycle named '...'. Known: ...

=item rd_from_date() takes a day, a month and a year, or a date object

=item Not a real date: ...

The day, month and year do not make a Gregorian date (for example
2001-02-29).

=item Cannot get a date from ...

The one argument is a reference but not a date object. See
L<Date::DayOfWeek/ERRORS>.

=item Cycle file ...: ...

A cycle file breaks the format. The message names the problem, for example
C<'names' has 4 entries but 'length' is 5>, C<anchor position 'x' is not in
'names'>, or C<'weekday' is built in and cannot be replaced>.

=back

=head1 SEE ALSO

L<Date::DayOfWeek>, L<Date::DayOfWeek::Lore>, L<Date::DayOfWeek::DataFile>

=head1 AUTHOR

Rich Bowen (rbowen@rcbowen.com)

=head1 LICENSE

Copyright 2001-2026 Rich Bowen.

Licensed under the Apache License, Version 2.0 (the "License"); you may
not use this file except in compliance with the License. You may obtain a
copy of the License in the F<LICENSE> file, or at
L<https://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
License for the specific language governing permissions and limitations
under the License.

=cut
