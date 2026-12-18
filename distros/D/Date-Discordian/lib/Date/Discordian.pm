package Date::Discordian;
use strict;
use warnings;
use vars qw($VERSION @ISA @EXPORT @EXPORT_OK @SEASONS @DAYS @HOLYDAYS);
require Exporter;
use Carp;
use Scalar::Util qw(blessed);

# print $date gives the Discordian date. <, ==, sort and the rest compare
# instants, with another Date::Discordian or anything that has
# utc_rd_values, such as a DateTime. eq and cmp compare with a plain
# string as text.
use overload
  '""'     => sub { $_[0]->discordian },
  '<=>'    => \&_compare_instants,
  'cmp'    => \&_compare_text,
  'bool'   => sub { 1 },
  fallback => 1;

@ISA       = qw(Exporter);
@EXPORT    = qw( discordian inverse_discordian );
@EXPORT_OK = qw( @SEASONS @DAYS );
$VERSION   = '2.14';

@SEASONS = qw(Chaos Discord Confusion Bureaucracy Aftermath);
@DAYS =
  ( 'Sweetmorn', 'Boomtime', 'Pungenday', 'Prickle Prickle', 'Setting Orange' );

@HOLYDAYS = (
    [ 'Mungday', 'Chaoflux' ],
    [ 'Mojoday',  'Discoflux' ],
    [ 'Syaday',   'Confuflux' ],
    [ 'Zaraday',  'Bureflux' ],
    [ 'Maladay',  'Afflux' ],
);

# Days in each month of a normal year, and the days before each month.
my @MONTH_DAYS = ( 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 );
my @DAYS_BEFORE_MONTH;
{
    my $sum = 0;
    for my $m ( 0 .. 11 ) {
        $DAYS_BEFORE_MONTH[$m] = $sum;
        $sum += $MONTH_DAYS[$m];
    }
}

# Each season's patron apostle, honored on the day-5 holyday.
my %APOSTLES = (
    Chaos       => 'Hung Mung',
    Discord     => 'Dr. Van Van Mojo',
    Confusion   => 'Sri Syadasti',
    Bureaucracy => 'Zarathud',
    Aftermath   => 'The Elder Malaclypse',
);

my %SEASON_NUMBER;
@SEASON_NUMBER{ map { lc } @SEASONS } = ( 0 .. $#SEASONS );

# Calendar arithmetic. Everything below works on the proleptic Gregorian
# calendar and on UTC, with no help from any other module.

sub _isleap {
    my $y = shift;
    return ( $y % 4 == 0 && ( $y % 100 != 0 || $y % 400 == 0 ) ) ? 1 : 0;
}

sub _month_length {
    my ( $y, $m ) = @_;
    return $MONTH_DAYS[ $m - 1 ] + ( $m == 2 && _isleap($y) ? 1 : 0 );
}

# Days since 1970-01-01 for a year, month (1..12) and day.
sub _days_from_civil {
    my ( $y, $m, $d ) = @_;
    $y -= 1 if $m <= 2;
    my $era = int( ( $y >= 0 ? $y : $y - 399 ) / 400 );
    my $yoe = $y - $era * 400;
    my $doy = int( ( 153 * ( $m + ( $m > 2 ? -3 : 9 ) ) + 2 ) / 5 ) + $d - 1;
    my $doe = $yoe * 365 + int( $yoe / 4 ) - int( $yoe / 100 ) + $doy;
    return $era * 146097 + $doe - 719468;
}

# The reverse: year, month and day for a count of days since 1970-01-01.
sub _civil_from_days {
    my $z = shift;
    $z += 719468;
    my $era = int( ( $z >= 0 ? $z : $z - 146096 ) / 146097 );
    my $doe = $z - $era * 146097;
    my $yoe =
      int( ( $doe - int( $doe / 1460 ) + int( $doe / 36524 ) -
          int( $doe / 146096 ) ) / 365 );
    my $y   = $yoe + $era * 400;
    my $doy = $doe - ( 365 * $yoe + int( $yoe / 4 ) - int( $yoe / 100 ) );
    my $mp  = int( ( 5 * $doy + 2 ) / 153 );
    my $d   = $doy - int( ( 153 * $mp + 2 ) / 5 ) + 1;
    my $m   = $mp + ( $mp < 10 ? 3 : -9 );
    $y += 1 if $m <= 2;
    return ( $y, $m, $d );
}

# Dies unless the argument looks like a number of seconds.
sub _check_epoch {
    my $e = shift;
    croak "Not an epoch time: '$e'" unless $e =~ /^-?\d+(?:\.\d+)?$/;
}

# Year, month, day, hour, minute and second for an epoch time, in UTC.
sub _parts_from_epoch {
    my $epoch = shift;

    # Round down to a whole second. In Perl, % on a positive right side
    # is never negative, so this also works before 1970.
    my $e = int($epoch);
    $e -= 1 if $e > $epoch;
    my $secs = $e % 86400;
    my $days = ( $e - $secs ) / 86400;
    my ( $y, $m, $d ) = _civil_from_days($days);
    return ( $y, $m, $d, int( $secs / 3600 ), int( $secs % 3600 / 60 ),
        $secs % 60 );
}

sub _epoch_from_parts {
    my ( $y, $m, $d, $hh, $mm, $ss ) = @_;
    return _days_from_civil( $y, $m, $d ) * 86400 + $hh * 3600 + $mm * 60 + $ss;
}

# Epoch time for a date and time, after checking that they exist.
sub _checked_epoch {
    my ( $y, $m, $d, $hh, $mm, $ss ) = @_;
    croak "Month $m is out of range 1..12" unless $m >= 1 && $m <= 12;
    croak "Day $d is out of range for $y-$m"
      unless $d >= 1 && $d <= _month_length( $y, $m );
    croak "Time $hh:$mm:$ss is out of range"
      unless $hh <= 23 && $mm <= 59 && $ss <= 59;
    return _epoch_from_parts( $y, $m, $d, $hh, $mm, $ss );
}

# The Julian calendar: a leap year every four years, no exceptions.
sub _julian_isleap { return $_[0] % 4 == 0 ? 1 : 0 }

# Days since 1970-01-01 for a Julian year, month and day. This goes by way
# of the Julian Day Number, which is 2440588 on 1970-01-01.
sub _days_from_julian {
    my ( $y, $m, $d ) = @_;
    my $a  = int( ( 14 - $m ) / 12 );
    my $yy = $y + 4800 - $a;
    my $mm = $m + 12 * $a - 3;
    my $jdn =
      $d + int( ( 153 * $mm + 2 ) / 5 ) + 365 * $yy + int( $yy / 4 ) - 32083;
    return $jdn - 2440588;
}

# The reverse: Julian year, month and day for a count of days since 1970.
sub _julian_from_days {
    my $c = shift() + 2440588 + 32082;
    my $d = int( ( 4 * $c + 3 ) / 1461 );
    my $e = $c - int( 1461 * $d / 4 );
    my $m = int( ( 5 * $e + 2 ) / 153 );
    return (
        $d - 4800 + int( $m / 10 ),
        $m + 3 - 12 * int( $m / 10 ),
        $e - int( ( 153 * $m + 2 ) / 5 ) + 1
    );
}

# The first Gregorian day, October 15, 1582. The day before was Julian
# October 4, 1582.
my $GREGORIAN_START = _days_from_civil( 1582, 10, 15 );

my %CALENDARS = map { $_ => 1 } qw(gregorian julian historical);

# Epoch time for a date in the given calendar, after checking it exists.
sub _checked_epoch_in {
    my ( $calendar, $y, $m, $d, $hh, $mm, $ss ) = @_;
    if ( $calendar eq 'historical' ) {
        my $ymd = sprintf( '%05d%02d%02d', $y, $m, $d );
        croak "October 5-14, 1582 do not exist in the historical calendar"
          if $ymd ge '015821005' && $ymd le '015821014';
        $calendar = $ymd lt '015821005' ? 'julian' : 'gregorian';
    }
    return _checked_epoch( $y, $m, $d, $hh, $mm, $ss )
      if $calendar eq 'gregorian';

    croak "Month $m is out of range 1..12" unless $m >= 1 && $m <= 12;
    my $length = $MONTH_DAYS[ $m - 1 ] + ( $m == 2 && _julian_isleap($y) ? 1 : 0 );
    croak "Day $d is out of range for Julian $y-$m"
      unless $d >= 1 && $d <= $length;
    croak "Time $hh:$mm:$ss is out of range"
      unless $hh <= 23 && $mm <= 59 && $ss <= 59;
    return _days_from_julian( $y, $m, $d ) * 86400 + $hh * 3600 + $mm * 60 + $ss;
}

# sub new  {{{

sub new {    # There is nothing new under the sun.
    my $class = shift;
    my %args  = @_;

    $args{discordian} = delete $args{disco} if defined $args{disco};
    $args{epoch}      = delete $args{EPOCH} if defined $args{EPOCH};

    my $calendar = defined $args{calendar} ? lc $args{calendar} : 'gregorian';
    croak "Unknown calendar '$args{calendar}': use gregorian, julian or historical"
      unless $CALENDARS{$calendar};

    my $epoch;
    if ( defined $args{discordian} ) {
        $epoch = from_discordian( $args{discordian} );
    } elsif ( defined $args{ical} ) {
        $args{ical} =~ /^(\d{4})(\d\d)(\d\d)(?:T(\d\d)(\d\d)(\d\d))?Z?$/
          or croak "Not an iCalendar date: '$args{ical}'";
        $epoch = _checked_epoch( $1, $2, $3, $4 || 0, $5 || 0, $6 || 0 );
    } elsif ( defined $args{year} ) {
        $epoch = _checked_epoch_in(
            $calendar,
            $args{year},
            $args{month} || 1,
            $args{day}   || 1,
            $args{hour}  || 0,
            $args{min}   || 0,
            $args{sec}   || 0
        );
    } else {
        $epoch = defined $args{epoch} ? $args{epoch} : time;
        _check_epoch($epoch);
    }

    # local => 1 reads an epoch time in the computer's time zone. A date
    # given as a date is already a date, so local makes no sense there.
    if ( $args{local} ) {
        croak "local only works with an epoch time"
          if grep { defined $args{$_} } qw(discordian ical year);
    }

    return bless {
        epoch    => $epoch,
        local    => $args{local} ? 1 : 0,
        calendar => $calendar,
    }, $class;
}    #}}}

# Year, month, day, hour, minute and second in the object's own calendar.
# The Discordian date always comes from the Gregorian parts instead.
sub _parts {
    my $self = shift;
    my @p    = $self->_greg_parts;
    my $cal  = $self->{calendar} || 'gregorian';
    return @p if $cal eq 'gregorian';
    my $days = _days_from_civil( @p[ 0 .. 2 ] );
    return @p if $cal eq 'historical' && $days >= $GREGORIAN_START;
    return ( _julian_from_days($days), @p[ 3 .. 5 ] );
}

sub calendar { return $_[0]->{calendar} || 'gregorian' }

# DateTime support {{{
#
# DateTime's calendar protocol: an object that has utc_rd_values can be
# passed to DateTime->from_object, and from_object here takes any object
# that has utc_rd_values, such as a DateTime. Rata Die day 1 is January 1,
# 1 AD (Gregorian), and 1970-01-01 is Rata Die day 719163.

my $RD_1970 = 719163;

sub utc_rd_values {
    my $self  = shift;
    my $epoch = $self->{epoch};
    my $whole = int($epoch);
    $whole -= 1 if $whole > $epoch;
    my $nanos = int( ( $epoch - $whole ) * 1e9 + 0.5 );
    if ( $nanos >= 1e9 ) { $whole++; $nanos -= 1e9 }
    my $secs = $whole % 86400;
    my $days = ( $whole - $secs ) / 86400;
    return ( $days + $RD_1970, $secs, $nanos );
}

sub _is_date { return blessed( $_[0] ) && $_[0]->can('utc_rd_values') }

sub _compare_instants {
    my ( $self, $other, $swapped ) = @_;
    croak "Can only compare a Date::Discordian with another date object, not '"
      . ( defined $other ? $other : 'undef' ) . "'"
      unless _is_date($other);
    my @a = $self->utc_rd_values;
    my @b = $other->utc_rd_values;
    my $r = $a[0] <=> $b[0] || $a[1] <=> $b[1] || ( $a[2] || 0 ) <=> ( $b[2] || 0 );
    return $swapped ? -$r : $r;
}

sub _compare_text {
    my ( $self, $other, $swapped ) = @_;
    return _compare_instants(@_) if _is_date($other);
    my $r = $self->discordian cmp( defined $other ? $other : '' );
    return $swapped ? -$r : $r;
}

sub from_object {
    my ( $class, %args ) = @_;
    my $object = delete $args{object};
    croak "from_object needs an object with utc_rd_values"
      unless ref $object && eval { $object->can('utc_rd_values') };
    croak "from_object takes an object, so it cannot also take $_"
      for grep { defined $args{$_} } qw(epoch ical year discordian disco EPOCH);

    my ( $days, $secs, $nanos ) = $object->utc_rd_values;
    my $epoch = ( $days - $RD_1970 ) * 86400 + $secs;
    $epoch += $nanos / 1e9 if $nanos;
    return $class->new( %args, epoch => $epoch );
}

# DateTime->from_object asks for a time zone, and uses it if there is one.
# DateTime::TimeZone is loaded only when DateTime asks, so this module
# does not need it.
sub time_zone {
    my $self = shift;
    require DateTime::TimeZone;
    return DateTime::TimeZone->new( name => $self->{local} ? 'local' : 'UTC' );
}

#}}}

# Year, month, day, hour, minute and second for this object: in UTC, or
# in the computer's time zone if the object was made with local => 1.
sub _greg_parts {
    my $self = shift;
    return _parts_from_epoch( $self->{epoch} ) unless $self->{local};
    my $e = int( $self->{epoch} );
    $e -= 1 if $e > $self->{epoch};
    my @t = localtime($e);
    return ( $t[5] + 1900, $t[4] + 1, $t[3], $t[2], $t[1], $t[0] );
}

# Date and time components
sub epoch    { return $_[0]->{epoch} }
sub is_local { return $_[0]->{local} }
sub year     { return ( $_[0]->_parts )[0] }
sub month    { return ( $_[0]->_parts )[1] }
sub day      { return ( $_[0]->_parts )[2] }
sub hour     { return ( $_[0]->_parts )[3] }
sub minute   { return ( $_[0]->_parts )[4] }
sub second   { return ( $_[0]->_parts )[5] }

# The iCalendar form: 20010103Z at midnight, 20010103T120000Z otherwise.
sub ical {
    my ( $y, $m, $d, $hh, $mm, $ss ) = _parts_from_epoch( $_[0]->{epoch} );
    my $date = sprintf( '%04d%02d%02d', $y, $m, $d );
    return "${date}Z" unless $hh || $mm || $ss;
    return sprintf( '%sT%02d%02d%02dZ', $date, $hh, $mm, $ss );
}

# sub discordian {{{

sub discordian {    # Not to be confused with sub genius.
    return _hash_for( $_[0] )->{disco};

    # Fnord!
}    #}}}

# sub to_discordian {{{

sub to_discordian {    # Be careful. It's hard to get back.
    return _hash_for( $_[0] )->{disco};
}    #}}}

# Returns the discohash for an object, or for an epoch time (default now).
sub _hash_for {
    my $d = shift;
    my ( $year, $month, $day );
    if ( ref $d ) {
        ( $year, $month, $day ) = $d->_greg_parts;
    } else {
        my $epoch = defined $d ? $d : time;
        _check_epoch($epoch);
        ( $year, $month, $day ) = _parts_from_epoch($epoch);
    }
    return discohash( $year, $month, $day );
}

sub discohash {    # Is that something you smoke at a disco?
    my ( $year, $month, $d ) = @_;

    my ( $season, $day, $dow, $yold, $holyday, $datestring, $tibbs );

    my $yday = $DAYS_BEFORE_MONTH[ $month - 1 ] + $d;
    $yday++ if $month > 2 && _isleap($year);

    if ( _isleap($year) ) {
        if ( $yday <= 59 ) {

            # nothing changes
        } elsif ( $yday == 60 ) {

            # leap day!
            $datestring = "St. Tib's Day";
            $tibbs      = 1;
        } else {

            # The rest of the year after leap day
            $yday--;
        }
    }    # End leap year stuff

    $season = int( ( $yday - 1 ) / 73 );
    $day  = ( $yday % 73 ) || 73;
    $dow  = $yday % 5;
    $yold = $year + 1166;

    if    ( $day == 5 )  { $holyday = $HOLYDAYS[$season][0]; }
    elsif ( $day == 50 ) { $holyday = $HOLYDAYS[$season][1]; }
    else                 { $holyday = undef; }

    unless ($datestring) {
        if ($holyday) {
            $datestring =
                $DAYS[ $dow - 1 ] . ' (' 
              . $holyday . '), '
              . $SEASONS[$season] . ' '
              . $day;
        } else {
            $datestring =
              $DAYS[ $dow - 1 ] . ', ' . $SEASONS[$season] . ' ' . $day;
        }
    }

    $datestring .= " YOLD $yold";

    my $discohash = {
        disco     => $datestring,
        season    => $SEASONS[$season],
        yold      => $yold,
        holyday   => $holyday,
        seasonday => $day,
        discoday  => $DAYS[ $dow - 1 ],
    };

    # St. Tib's Day belongs to no season, no week and no holyday.
    if ($tibbs) {
        @$discohash{qw(season seasonday discoday holyday)} = (undef) x 4;
    }

    return $discohash;
}    #}}}

# sub inverse_discordian {{{

sub inverse_discordian {    # Sounds like a wrestling hold.
    if ( ref $_[0] ) {
        my $self = shift;
        return $self->epoch;
    } else {
        return from_discordian( $_[0] );
    }
}    #}}}

# sub from_discordian {{{

sub from_discordian {    # You only think it's possible.
    my $input = shift;
    my $epoch;

    croak "No Discordian date given"
      unless defined $input && $input =~ /\S/;

    my $discordian = $input;

    # The weekday and holyday are optional, but if given they must be right.
    my ($weekday) =
      $discordian =~ /(sweetmorn|boomtime|setting orange|prickle[ -]prickle|pungenday)/i;
    my ($holyname) = $discordian =~ /\(\s*([^)]*?)\s*\)/;

    for ($discordian) {
        s/sweetmorn|boomtime|setting orange|prickle[ -]prickle|pungenday//i;
        s/,//g;
        s/YOLD//i;
        s/\s+/ /g;
        s/\(.*?\)//;     # Holydays
        s/^\s+//;
        s/\s+$//;
    }

    # Special case - St. Tib's Day
    if ( $discordian =~ /^st\.? tibb?'?s day\s+(\d+)$/i ) {
        my $yold = $1;
        my $year = $yold - 1166;
        croak "St. Tib's Day does not exist in YOLD $yold (not a leap year)"
          unless _isleap($year);
        $epoch = _days_from_civil( $year, 2, 29 ) * 86400;
    } else {

        # With any luck, we now have "season day year"
        my ( $season, $day, $year, @extra ) = split / /, $discordian;
        croak "Not a Discordian date: '$input'"
          unless defined $year && !@extra && $day =~ /^\d+$/ && $year =~ /^\d+$/;

        croak "Unknown season '$season' in '$input'"
          unless exists $SEASON_NUMBER{ lc $season };
        croak "Day $day is out of range 1..73 in '$input'"
          unless $day >= 1 && $day <= 73;

        $year -= 1166;
        my $doy = $SEASON_NUMBER{ lc $season } * 73 + $day;
        $doy++ if ( $doy >= 60 && _isleap($year) );
        $epoch = ( _days_from_civil( $year, 1, 1 ) + $doy - 1 ) * 86400;
    }

    my $h = discohash( ( _parts_from_epoch($epoch) )[ 0 .. 2 ] );
    if ( defined $weekday ) {
        ( my $want = lc $weekday ) =~ s/-/ /;
        croak "St. Tib's Day has no weekday, but '$input' names one"
          unless defined $h->{discoday};
        croak "'$input' is a $h->{discoday}, not a $weekday"
          unless lc $h->{discoday} eq $want;
    }
    if ( defined $holyname ) {
        my $want = lc $holyname;
        $want = 'mungday' if $want eq 'mungoday';    # the old spelling
        croak "'$input' is not a holyday, but names $holyname"
          unless defined $h->{holyday};
        croak "'$input' is $h->{holyday}, not $holyname"
          unless lc $h->{holyday} eq $want;
    }

    return $epoch;
}    #}}}

# sub format {{{

my %DAY_ABBR = (
    'Sweetmorn'       => 'SM',
    'Boomtime'        => 'BT',
    'Pungenday'       => 'PD',
    'Prickle Prickle' => 'PP',
    'Setting Orange'  => 'SO',
);
my %SEASON_ABBR = (
    'Chaos'       => 'Chs',
    'Discord'     => 'Dsc',
    'Confusion'   => 'Cfn',
    'Bureaucracy' => 'Bcy',
    'Aftermath'   => 'Afm',
);

sub _ordinal {
    my $n = shift;
    return "${n}th" if $n % 100 >= 11 && $n % 100 <= 13;
    my $last = $n % 10;
    return $n . ( $last == 1 ? 'st' : $last == 2 ? 'nd' : $last == 3 ? 'rd' : 'th' );
}

sub format {    # Like ddate(1), only almost completely differently.
    my ( $self, $format ) = @_;
    croak "format() needs a format string" unless defined $format;

    my $h     = _hash_for($self);
    my $tibbs = !defined $h->{season};
    my ( $y, $m, $d ) = $self->_greg_parts;
    my $xday = _days_from_civil( 8661, 7, 5 ) - _days_from_civil( $y, $m, $d );

    my %field = (
        A => $h->{discoday},
        a => defined $h->{discoday} ? $DAY_ABBR{ $h->{discoday} } : undef,
        B => $h->{season},
        b => defined $h->{season} ? $SEASON_ABBR{ $h->{season} } : undef,
        d => $h->{seasonday},
        e => defined $h->{seasonday} ? _ordinal( $h->{seasonday} ) : undef,
        H => $h->{holyday},
        Y => $h->{yold},
        X => $xday,
        n => "\n",
        t => "\t",
        '%' => '%',
        '.' => 'Or is it?',
    );

    my ( $out, $skipping ) = ( '', 0 );
    while ( $format =~ /\G(?:%(.)|([^%]+)|(%))/gs ) {
        if ( defined $3 ) {
            croak "Format ends with a lone %";
        } elsif ( defined $2 ) {
            $out .= $2 unless $skipping;
        } elsif ( $1 eq '{' ) {

            # On St. Tib's Day, everything up to %} becomes its name.
            if ($tibbs) {
                $out .= "St. Tib's Day";
                $skipping = 1;
            }
        } elsif ( $1 eq '}' ) {
            $skipping = 0;
        } elsif ( $1 eq 'N' ) {

            # Print the rest only on a holyday.
            last unless defined $h->{holyday};
        } elsif ( exists $field{$1} ) {
            $out .= $field{$1} // '' unless $skipping;
        } else {
            croak "Unknown format code %$1";
        }
    }
    return $out;
}    #}}}

# sub apostle {{{

sub apostle {    # Hail Hung Mung, or whoever is on duty.
    my $season = _hash_for( $_[0] )->{season};
    return defined $season ? $APOSTLES{$season} : undef;
}    #}}}

# sub holyday_type {{{

sub holyday_type {    # Apostle or season. Or, mostly, neither.
    my $h = _hash_for( $_[0] );
    return undef unless defined $h->{holyday};
    return $h->{seasonday} == 5 ? 'apostle' : 'season';
}    #}}}

# sub season {{{

sub season {    # For everything, there is a season.
    return _hash_for( $_[0] )->{season};    # turn, turn, turn
}    #}}}

# sub discoday {{{

sub discoday {    # Stayin' alive
    return _hash_for( $_[0] )->{discoday};
}    # }}}

# sub yold {{{

sub yold {

    # Some folks say the epoch begins in 4000 BC. This is heresy. Spurn
    # these people. Or at least make strange chicken noises at them.

    return _hash_for( $_[0] )->{yold};
}    #}}}

# sub holyday {{{

sub holyday {    # Eat a hot dog
    return _hash_for( $_[0] )->{holyday};
}    #}}}

'Hail Eris!';

# Docs {{{

=head1 NAME

Date::Discordian - Convert dates to and from the Discordian calendar

=head1 SYNOPSIS

  use Date::Discordian;

  # Functions
  my $text  = discordian(time);        # 'Sweetmorn, Aftermath 59 YOLD 3192'
  my $epoch = inverse_discordian('Sweetmorn, Chaos 1 YOLD 3166');

  # Objects
  my $date = Date::Discordian->new( local => 1 );    # today, here
  print $date->discordian;             # the whole date as text
  print $date->season;                 # 'Aftermath'
  print $date->discoday;               # 'Sweetmorn'
  print $date->yold;                   # 3192
  print $date->holyday // 'none';      # a holyday name, or undef
  print $date->apostle;                # 'The Elder Malaclypse'

  # Your own layout, with the codes from ddate(1)
  print $date->format('%{%A, the %e of %B%}, %Y YOLD');

  # Print and compare
  print "Today is $date\n";
  my @in_order = sort { $a <=> $b } @dates;

  # Other ways to make an object
  $date = Date::Discordian->new( epoch => time );
  $date = Date::Discordian->new( ical => '17760704Z' );
  $date = Date::Discordian->new( year => 1776, month => 7, day => 4 );
  $date = Date::Discordian->new( discordian => 'Bureaucracy 47, 3166' );

  # Dates as they were written before 1582
  $date = Date::Discordian->new(
      year => 1066, month => 10, day => 14, calendar => 'julian' );

  # Gregorian values back out
  print $date->ical;                   # '10661020Z'
  print $date->epoch;

  # To and from DateTime
  my $disco = Date::Discordian->from_object( object => DateTime->now );
  my $dt    = DateTime->from_object( object => $disco );

And from the shell:

  $ pddate
  Today is Sweetmorn, the 59th day of Aftermath in the YOLD 3192

=head1 DESCRIPTION

The Discordian calendar comes from the I<Principia Discordia>. A year has
five seasons of 73 days each: Chaos, Discord, Confusion, Bureaucracy and
Aftermath. A week has five days: Sweetmorn, Boomtime, Pungenday, Prickle
Prickle and Setting Orange. The year count is called YOLD, Year of Our
Lady of Discord, and equals the Gregorian year plus 1166. The calendar
has 365 days, so it lines up with the Gregorian calendar day for day,
except in leap years (see L</"ST. TIB'S DAY">).
The Wikipedia article on the L<Discordian
calendar|https://en.wikipedia.org/wiki/Discordian_calendar> has more.

This module turns a Gregorian date into the Discordian date, and back.
It knows the ten holydays and the five apostles, prints dates in any
layout with the codes of the Unix C<ddate> command, and works with
L<DateTime>. It comes with L<pddate>, a C<ddate> command in Perl.

By default it uses the Gregorian calendar for all years, including years
before it was adopted, and it uses UTC. Both can be changed: see
L</CALENDARS> and L</"TIME ZONES">. It needs only modules that come with
Perl.

I'm really not sure how this would ever be used, so if you actually use
this, send me a note.

=head1 FUNCTIONS

Both functions are exported by default.

=over 4

=item discordian( [$epoch] )

Returns the Discordian date for an epoch time, as a string. Without an
argument it uses the current time. Throws an error if the argument is not
a number.

  discordian(946684800);    # 'Sweetmorn, Chaos 1 YOLD 3166'

=item inverse_discordian( $string )

Returns the epoch time of midnight UTC at the start of the day named by
a Discordian date. It accepts the strings that C<discordian()> returns,
and also:

=over 4

=item *

Any combination of upper and lower case.

=item *

A missing weekday, comma, C<YOLD>, or holyday in parentheses. A weekday
or holyday that is given must be right for the date, so
C<'Boomtime, Chaos 1 YOLD 3166'> is an error: Chaos 1 is a Sweetmorn.
C<ddate>'s spelling C<Prickle-Prickle>, and the old spellings
C<Mungoday> and C<St. Tibb's Day>, are accepted.

=item *

Extra spaces.

=back

Anything else is an error. See L</ERRORS>.

  inverse_discordian('Chaos 1, 3166');    # 946684800

=back

C<to_discordian> and C<from_discordian> are the same functions under
older names. They are not exported.

=head1 METHODS

=over 4

=item new( %args )

Makes a date object. Give one of these:

=over 4

=item epoch => $seconds

Seconds since 1970-01-01 00:00:00 UTC. Fractions of a second are kept.
This is the default, and the current time is used if you give nothing.

=item ical => $string

A Gregorian date in iCalendar form: C<YYYYMMDD>, optionally followed by
C<THHMMSS>, and optionally ending with C<Z>.

=item year => $y, month => $m, day => $d, hour => $h, min => $mi, sec => $s

A date in the object's calendar, Gregorian unless you say otherwise.
C<month> and C<day> default to 1, and the time to midnight UTC.

=item discordian => $string

A Discordian date, in any form C<inverse_discordian()> accepts. The
older spelling C<disco> works too.

=back

And, if you like, these:

=over 4

=item local => 1

Read an epoch time, or now, in the computer's time zone. See
L</"TIME ZONES">.

=item calendar => 'julian' or 'historical'

Read and show C<year>, C<month> and C<day> in an older calendar. See
L</CALENDARS>.

=back

=item from_object( object => $object, %args )

Makes a date object from any object that has a C<utc_rd_values> method,
such as a L<DateTime>. C<local> and C<calendar> may be added. See
L</DATETIME>.

=item discordian

The date as a string, such as C<Setting Orange (Mungday), Chaos 5 YOLD
3167>.

=item format( $string )

The date in your own layout. See L</FORMATTING>.

An object also prints as C<discordian> does, and compares with other
dates. See L</"PRINTING AND COMPARING">.

=item season

One of Chaos, Discord, Confusion, Bureaucracy or Aftermath. Returns
C<undef> on St. Tib's Day.

=item discoday

The weekday: Sweetmorn, Boomtime, Pungenday, Prickle Prickle or Setting
Orange. Returns C<undef> on St. Tib's Day.

=item yold

The year, as a number.

=item holyday

The name of the holyday, or C<undef> on any other day. See L</HOLYDAYS>.

=item holyday_type

C<apostle> on an Apostle holyday (day 5), C<season> on a Season holyday
(day 50), and C<undef> on any other day.

=item apostle

The patron apostle of the season, on every day of it. Returns C<undef>
on St. Tib's Day, which has no season.

=item year, month, day, hour, minute, second

The Gregorian date and time, in UTC. For a C<local> object they are in
local time, and for a C<julian> or C<historical> object the year, month
and day are in that calendar. C<second> rounds down.

=item epoch

Seconds since 1970-01-01 00:00:00 UTC.

=item ical

The Gregorian date in UTC, in iCalendar form: C<20010103Z> at midnight,
and C<20010103T123456Z> at any other time. It is the same whatever the
object's calendar and time zone.

=item is_local

True if the object was made with C<< local => 1 >>.

=item calendar

The object's calendar: C<gregorian>, C<julian> or C<historical>.

=item utc_rd_values, time_zone

For L<DateTime>. See L</DATETIME>.

=back

C<season>, C<discoday>, C<yold>, C<holyday>, C<holyday_type> and
C<apostle> also work as functions that take an epoch time, in UTC:

  Date::Discordian::holyday(966038400);    # 'Zaraday'

=head1 FORMATTING

C<< $date->format($string) >> returns the date in your own layout. The
codes follow the Unix C<ddate> command:

  %A   weekday              Sweetmorn
  %a   short weekday        SM
  %B   season               Chaos
  %b   short season         Chs
  %d   day of the season    23
  %e   day, as an ordinal   23rd
  %H   holyday, if any      Mungday
  %Y   year                 3167
  %X   days until X-Day     2432696
  %n   newline
  %t   tab
  %%   a percent sign
  %.   try it and see

Two codes change what is printed:

=over 4

=item %{ ... %}

On St. Tib's Day, everything between them becomes C<St. Tib's Day>. On
other days they print nothing and the text between them is printed as
usual.

=item %N

Stops the output here unless the day is a holyday.

=back

  $date->format("Today is %{%A, the %e of %B%}, %Y.%N%nCelebrate %H");
  # Today is Sweetmorn, the 6th of Chaos, 3167.
  # Today is Setting Orange, the 5th of Chaos, 3167.
  # Celebrate Mungday

On St. Tib's Day, the weekday, season, day and holyday codes print
nothing. An unknown code, or a C<%> at the end of the string, is an error.

X-Day is July 5, 8661. C<%X> is negative after it.

The module differs from C<ddate> in two spellings: Prickle Prickle (not
Prickle-Prickle) and Aftermath (not The Aftermath).

=head1 PRINTING AND COMPARING

A date object prints as its Discordian date:

  my $date = Date::Discordian->new( ical => '20010105Z' );
  print "Today is $date\n";
  # Today is Setting Orange (Mungday), Chaos 5 YOLD 3167

Dates compare as instants, with C<< < >>, C<< > >>, C<==>, C<< <=> >>
and the rest, so they sort:

  my @in_order = sort { $a <=> $b } @dates;
  print "Not yet\n" if $date < $deadline;

Noon is after midnight on the same day, so two dates on the same day are
C<==> only if they are the same instant. The calendar and time zone of an
object do not change its instant.

A date also compares with any object that has C<utc_rd_values>, such as
a L<DateTime>, in either order. Comparing with a number or a plain
string with C<< < >> or C<==> is an error.

C<eq>, C<ne> and C<cmp> compare two dates as instants too, but compare a
date and a plain string as text:

  print "Hail Eris\n" if $date eq 'Setting Orange (Mungday), Chaos 5 YOLD 3167';

=head1 HOLYDAYS

Each season has two holydays. Day 5 is an Apostle holyday, for the
season's patron apostle. Day 50 is a Season holyday.

  Season       Apostle               Day 5      Day 50     Gregorian dates
  Chaos        Hung Mung             Mungday    Chaoflux   Jan 5, Feb 19
  Discord      Dr. Van Van Mojo      Mojoday    Discoflux  Mar 19, May 3
  Confusion    Sri Syadasti          Syaday     Confuflux  May 31, Jul 15
  Bureaucracy  Zarathud              Zaraday    Bureflux   Aug 12, Sep 26
  Aftermath    The Elder Malaclypse  Maladay    Afflux     Oct 24, Dec 8

The Gregorian dates are the same in leap years. C<holyday_type> tells
the two kinds apart, and C<apostle> names the patron.

=head1 ST. TIB'S DAY

In a leap year, the extra day is St. Tib's Day, February 29. It sits
between Chaos 59 and Chaos 60. It belongs to no season and no week, and
it is not a holyday. The module treats it like this:

=over 4

=item *

C<discordian()> returns C<St. Tib's Day YOLD 3166>, with no weekday.

=item *

C<season>, C<discoday>, C<holyday>, C<holyday_type> and C<apostle>
return C<undef>.

=item *

C<yold> returns the year.

=item *

The day after it is Setting Orange, Chaos 60, and the weekday cycle
continues from there.

=item *

C<inverse_discordian("St. Tib's Day YOLD 3167")> is an error, because
YOLD 3167 is not a leap year. So is a weekday or holyday given with it.

=back

The leap years are the Gregorian leap years: every year divisible by 4,
except years divisible by 100 and not by 400.

=head1 CALENDARS

By default, dates are read and shown in the Gregorian calendar for all
years, even before 1582 when it began. The C<ddate> command does the
same. For older dates as people wrote them at the time, pass a
C<calendar>:

=over 4

=item gregorian

The default. The modern calendar, for every year.

=item julian

The older calendar, which has a leap year every four years. Julian
October 14, 1066, the Battle of Hastings, is Gregorian October 20.

=item historical

Julian up to October 4, 1582, then Gregorian from October 15, 1582. The
ten days between never happened, so they are an error.

=back

  my $hastings = Date::Discordian->new(
      year => 1066, month => 10, day => 14, calendar => 'julian' );
  print $hastings->discordian;    # Pungenday, Aftermath 1 YOLD 2232

The calendar changes how C<year>, C<month> and C<day> read and show a
date. It does not change the Discordian date: the same day is the same
Discordian date in every calendar. The Discordian calendar follows the
Gregorian one, so St. Tib's Day is Gregorian February 29, and Julian
February 29 in a year like 1900 is an ordinary day. C<ical> and C<epoch>
are always Gregorian and UTC.

=head1 TIME ZONES

By default everything is UTC. An epoch time names one instant, and the
date changes at midnight UTC, whatever the time zone of the computer.
Someone in Kentucky, five hours behind UTC, sees tomorrow's Discordian
date from 7pm local time in winter.

To use the computer's time zone instead, pass C<< local => 1 >>:

  my $today = Date::Discordian->new( local => 1 );
  my $then  = Date::Discordian->new( epoch => $epoch, local => 1 );

Then the date and every method that comes from it (C<discordian>,
C<season>, C<format>, C<year>, C<hour> and the rest) follow the local
date and time, daylight saving time included. The zone comes from Perl's
C<localtime>, so the C<TZ> environment variable changes it. C<epoch> is
the same instant either way, and C<ical> is always UTC, since it ends
in C<Z>.

C<local> works only with an epoch time. A date given as C<ical>,
C<year>, or C<discordian> is already a date, so combining them is an
error.

The functions C<discordian()>, C<season()> and the rest, called with an
epoch time, always use UTC. L<pddate> uses the local time zone, like
C<ddate>.

=head1 DATETIME

The module speaks the calendar protocol of L<DateTime>, so dates go back
and forth with no loss, nanoseconds included:

  use DateTime;
  use Date::Discordian;

  my $disco = Date::Discordian->from_object( object => DateTime->now );
  print $disco->discordian;

  my $dt = DateTime->from_object( object => $disco );
  print $dt->ymd;

C<from_object> takes any object with a C<utc_rd_values> method, which
includes every DateTime calendar. A DateTime names an instant, so a
DateTime at 9pm in New York becomes the next day in UTC. Add
C<< local => 1 >> to keep the local day:

  my $here = Date::Discordian->from_object( object => $dt, local => 1 );

C<utc_rd_values> returns the Rata Die day (January 1, 1 AD is day 1),
the seconds into that day, and the nanoseconds, all in UTC.
C<time_zone> returns a L<DateTime::TimeZone>, C<UTC>, or C<local> for a
local object. It loads DateTime::TimeZone only when it is called, so the
module does not need DateTime to be installed.

=head1 ERRORS

The module stops with an error (C<croak>) and a message when it is given:

=over 4

=item *

An empty string, C<undef>, or text that is not a Discordian date.

=item *

An unknown season, or a day outside 1 to 73.

=item *

A weekday or holyday that does not match the date. This includes any
weekday on St. Tib's Day.

=item *

A date with no year, or with extra words.

=item *

St. Tib's Day in a year that is not a leap year.

=item *

An epoch time that is not a number.

=item *

A date that does not exist in its calendar, such as February 30, or
October 10, 1582 in the historical calendar.

=item *

An unknown calendar, C<local> with a date, a format code it does not
know, or C<from_object> with something that is not a date object.

=back

Earlier versions returned a made-up date for most of these.

=head1 EXPORTS

C<discordian> and C<inverse_discordian> by default. C<@SEASONS> and
C<@DAYS>, the lists of season and weekday names in calendar order, on
request.

=head1 BUGS AND LIMITATIONS

There are no bugs. Only misinterpretation of the documentation. These
are the things the module does not do:

=over 4

=item *

The historical calendar switches on October 15, 1582, as Rome did.
Britain and its colonies switched in 1752, and Russia in 1918. For those
places, use C<< calendar => 'julian' >> for dates before their switch.

=item *

The year count starts at 1166 BC. Some people count from 4000 BC. This
module does not.

=back

Report misinterpretations at
L<https://github.com/rbowen/date-discordian/issues>.

=head1 GENERAL COMMENTS

When I first started working on this module, it was purely as an
exercise to get started on Date:: modules in general. Since that time, I
have become alarmingly aware of how the events of real life seem to
follow the Discordian calendrical rhythm. Perhaps this is just because
everything sucks all of the time, but it seems to be a little deeper
than this.

You can find out more about the Discordian calendar at
L<https://en.wikipedia.org/wiki/Discordian_calendar> and at a plethora of
other sites on the Internet.

It is related to the I<Principia Discordia> and the "religion" of
Discordianism. I suppose that there are people that actually take this
sort of thing seriously. But then, there are people that collect Beanie
Babies, so what do you expect?

=head1 SEE ALSO

L<pddate>, the C<ddate> command in Perl, which comes with this module.

The Unix C<ddate> command.

L<DateTime>, and L<DateTime::Calendar::Discordian>, another Discordian
calendar for it.

The L<Discordian calendar article|https://en.wikipedia.org/wiki/Discordian_calendar>
on Wikipedia.

The source is at L<https://github.com/rbowen/date-discordian>.

=head1 AUTHOR

Rich Bowen (DrBacchus) <rbowen@rcbowen.com>

Matt Cashner <eek@eekeek.org> (Sungo the Funky) wrote the original holyday
handling.

Jean Forget reported several fence-post bugs in the early versions.

=head1 LICENSE

Copyright 2000-2026 Rich Bowen.

Licensed under the Apache License, Version 2.0 (the "License"); you may
not use this file except in compliance with the License. You may obtain a
copy of the License in the F<LICENSE> file, or at
L<https://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
License for the specific language governing permissions and limitations
under the License.

Hail Eris. All Hail Discordia.

=cut

#}}}
