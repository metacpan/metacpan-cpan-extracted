=head1 NAME

Vertigan::Date - Date parsing, arithmetic and formatting for Vertigan

=head1 VERSION

Version 0.0.7

=head1 SYNOPSIS

  use Vertigan::Date;                 # initialise Time::Piece at startup

  my $today = get_date('ymd');
  my $later = get_date({ day => 1 });
  my $iso   = Vertigan::Date->get('iso8601', { from => time });

  use Vertigan::Date qw(:fatal);      # get_date croaks on a bad date

=head1 DESCRIPTION

This module contains the date functions formerly provided by
L<Vertigan::String>. Loading it deliberately initialises C<Time::Piece>
with C<strptime()> at module load time. Applications should load this module
at startup before calling C<get_date>; the String compatibility wrapper
checks that this has happened and will not load it implicitly.

=head1 EXPORTS

  use Vertigan::Date;                          # get_date
  use Vertigan::Date qw(:fatal);               # get_date, made fatal
  use Vertigan::Date qw(iso8601_to_epoch);     # on request

C<:default>, C<:std> and C<:all> are all C<get_date>. C<:fatal>, added to any
import list, makes the functions imported in it croak at the caller's line with
the reason instead of reporting an error and returning undef (see
L<Vertigan::Logging/fatal_import>).

=head1 FUNCTIONS

=cut

package Vertigan::Date;
use v5.16;
use warnings;
no warnings 'uninitialized';
use Carp qw(croak);
use Exporter ();
use Scalar::Util ();
use Time::Local ();
use Vertigan::Logging qw(error warning);
# Encode is loaded here, not when a date is refused, which may be after a chroot
use Vertigan::Encode qw(lckeys safe);
use Vertigan::String qw(zeropad ordinal);
use Time::Piece;

our $VERSION = '0.0.7';
our @EXPORT = qw(get_date);
our @EXPORT_OK = qw(get_date iso8601_to_epoch);
# iso8601_to_epoch is a helper, so :all, which "use Vertigan" imports, omits it
our %EXPORT_TAGS = (map { $_ => [ @EXPORT ] } qw(default std all));
{ no warnings 'once'; *import = Vertigan::Logging::fatal_import(qw(get_date iso8601_to_epoch)); }

# Time::Piece's strptime initialisation is intentionally performed while
# this module is loading. Do not move this into get_date().
eval { Time::Piece->strptime("1970-01-01", "%Y-%m-%d"); };

# For the forms that must be in English
my @DAY   = qw(Sun Mon Tue Wed Thu Fri Sat);
my @MONTH = qw(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec);

=head2 get_date

  my $t = get_date();                         # Time::Piece for now
  my $t = get_date({ day => -1 });            # Time::Piece for yesterday
  say get_date('text');                       # "Mon, Jan 15th 2024 02:30 PM"
  say get_date('text', '%Wday %mday %Month'); # Tuesday 21st October
  say get_date('local', '%A %e %B');          # strftime format
  say get_date('gmt', '%A %e %B GMT');        # strftime format & GMT
  get_date('text', { from => $date });        # an epoch or ISO 8601 date
  get_date('text', undef, $date);             # the same, by position

  # Parse a custom format for supplied date
  get_date('text', '%mday %Month', '15/01/2024', '%d/%m/%Y')
  get_date('ymd', { from => '15/01/2024', format => '%d/%m/%Y' });

  get_date('ymd');                            # "2024-01-15"
  get_date('cookie', { week => 1 });          # HTTP cookie expires next week
  get_date('iso');                            # ISO8601 (or '8601' / 'iso8601')
  get_date('syslog');                         # Oct 21 01:06:42
  get_date('apache');                         # [21/Oct/2026:01:06:42 +0800]
  get_date('stamp');                          # 20261021
  get_date('stamp', '*');                     # 2026*10*21

  # Parse ISO 8601 with timezone
  get_date('text', { from => '2024-06-01T09:00:00+10:00' });

  # Read a timestamp without an offset as UTC rather than local time
  get_date('epoch', { from => '2024-06-01 09:00:00', utc => 1 });

  # A date with no time: midnight UTC, and the same date read back
  get_date('epoch', { from => '2026-02-26', utc => 1 });         # 1772064000
  get_date('ymd', { from => '2026-02-26', utc => 1, gmt => 1 }); # 2026-02-26

  # A date that does not exist is refused, not moved to the next month
  get_date('ymd', { from => '2026-02-30' });                # undef, reported

This is essentially an ISO8601 parser in front of L<Time::Piece> with some QOL
presets for oft-used formats like cookies or timestamps plus a human readable
language for specifying your own dates. Download now and we'll throw in
ordinal suffixes (3rd, 21st) at NO EXTRA COST!!!

Input may be a Unix epoch integer (negative for dates before 1970), an ISO
8601 date with an optional time and timezone offset (e.g.
C<2024-01-15T10:30:00+10:00>), or any string paired with a C<strptime>
format. The ISO time may follow a C<T> or a space, and its seconds and
fractional seconds are optional; the offset may be C<Z>, C<+hh:mm>, C<+hhmm>
or C<+hh>. Input without an offset (and a C<strptime> format without C<%z> or
C<%s>) is read as local time, or as UTC with the C<utc> option. Dates are read
from the year 1900 on, and seconds up to 59; only an epoch can be earlier.
Optional arithmetic offsets may be applied before the result is returned.

Input that cannot be parsed, including text left over after a C<strptime>
format, reports an error and returns undef. So does an offset beyond 23:59, a
result out of range, and a date that does not exist, such as C<2026-02-30> or
C<31/04/2026>: it is not moved to the next month, so C<get_date> can check a
date typed by a person (see L</Impossible dates>). A reference given as the
date croaks, unless it is an object that stringifies to one.

=head3 Positional parameters

Give undef for one that is not wanted before one that is, or use the named
options instead.

=over 4

=item C<$form>

Output format. Case-insensitive; a leading C<as_> or C<_> prefix is stripped.
See L</Output forms> below. If omitted, a raw L<Time::Piece> object is
returned.

=item C<$tmpl>

For C<text>: a C<%placeholder> template string.
For C<gmt> and C<local>: a C<strftime> format string.

=item C<$epoch>

Starting date/time as a Unix epoch or ISO 8601 string. Defaults to now.
May also be supplied via C<< { from => ... } >>.

=item C<$format>

A C<strptime> format for parsing C<$epoch> when it is not a plain integer or
ISO 8601. May also be supplied via C<< { format => ... } >>.

=back

=head3 Named options (trailing hashref)

Names are not case-sensitive. An unknown one is ignored, with a warning.

=over 4

=item C<from>

Source epoch or date string. Defaults to now, if undef too.

=item C<format>

C<strptime> parse format.

=item C<week>, C<day>

Integer offsets in calendar days, applied first. May be negative. The time of
day is kept, also where the clocks change in between.

=item C<hour>, C<minute>, C<second>

Integer offsets applied to the epoch. May be negative.

=item C<month>, C<year>

Integer offsets in calendar months and years, applied after the others. The
time of day is kept, and a day the target month lacks becomes its last day:
Jan 31 plus one month is Feb 29 in a leap year, and Feb 29 plus one year is
Feb 28.

=item C<gmt>

Force UTC output regardless of C<$form>.

=item C<utc>

Read input that has no timezone offset as UTC instead of local time. This
affects parsing only; use C<gmt> for UTC output. A date with no time, such
as C<2026-02-26>, is then midnight UTC, and C<< { utc => 1, gmt => 1 } >> reads
it back as the same date with C<ymd> wherever the program runs.

=back

=head3 Impossible dates

A day the month does not have (C<2026-02-30>, C<2026-04-31>, C<2026-02-29>
in a year that is not a leap year, C<2026-02-00>) reports an error and returns
undef, with the message C<get_date: cannot parse date '...'>, like text that is
not a date at all. It applies to ISO 8601 input and to a C<strptime> format made
of C<%d %e %m %b %B %h %y %Y %H %M %S %T %F %D %R>; a format with another
directive, such as C<%z>, is not checked. To validate a date that was typed,
look at its shape as well, because undef means now and a number is an epoch:

  my $ok = $typed =~ /^\d{4}-/ && defined get_date('ymd', { from => $typed });

The reason is in C<last_error>, which L<Vertigan::Logging> exports on
request; with C<:fatal> the call croaks with it instead.

=head3 Output forms

=over 4

=item C<text>

Human-readable string using C<%placeholder> substitution.
Default template: C<%wday, %month %mday %Y %TIME>. The longest matching
placeholder name is used, so text may follow a placeholder directly
(C<%Y_%M_%D>, C<%hourh>); a C<%> that starts no placeholder is left as is.

Available placeholders:

  %sec    seconds (00-59)
  %min    minutes (00-59)
  %hour   hours, 24-hour (00-23)
  %D      day of month (numeric)
  %M      month (numeric)
  %Y      4-digit year (or %year)
  %yr     2-digit year
  %mday   ordinal day ("15th")
  %wday   abbreviated weekday ("Mon")
  %Wday   full weekday ("Monday")
  %month  abbreviated month name ("Jan")
  %Month  full month name ("January")
  %TIME   12-hour time, uppercase AM/PM ("02:30 PM")
  %time   12-hour time, lowercase am/pm ("02:30 pm")
  %times  full 12-hour with seconds ("02:30:00 PM")
  %time24 24-hour HH:MM ("14:30")

=item C<gmt>

UTC-based L<Time::Piece> object, or C<strftime>-formatted string if C<$tmpl>
is given. Printed, the object doesn't say that it is GMT.

=item C<local>

Local-time L<Time::Piece> object, or C<strftime>-formatted string if C<$tmpl>
is given.

=item C<cookie>

HTTP cookie-compatible date string (RFC 7231 format, always UTC):
C<Mon, 15 Jan 2024 00:30:00 GMT>.

=item I<anything else>

Treated as a L<Time::Piece> method name called on the object with C<$tmpl>
as its argument. Gives access to any method such as C<ymd>, C<epoch>,
C<datetime>, C<strftime>, etc. A name that is not a L<Time::Piece> method
croaks.

B<NB:> Don't take C<$form> from outside the program: with an argument, some
methods, such as C<day_list> and C<date_separator>, change every later date in
the process.

=back

=cut

sub get_date {
local $@;    # Time::Piece changes it
my $opt = ( ref $_[-1] eq 'HASH' ) ? lckeys(pop) : {};
my ($form,$tmpl,$epoch,$format) = @_;
state $known = { map { $_ => 1 } qw(from format week day hour minute second month year gmt utc) };
my @odd = sort grep { !$known->{$_} } keys %{$opt};
warning 'get_date: ignored unknown option ' . join(', ', map { "'" . safe('log', $_) . "'" } @odd) if (@odd);
$epoch = (defined $opt->{'from'})   ? $opt->{'from'}   : $epoch;
$format = (defined $opt->{'format'}) ? $opt->{'format'} : $format;
_not_ref('get_date', $epoch);
if (defined $epoch) {
	# Input without a timezone is local time, or UTC with the utc option. A
	# strptime format using %z or %s carries its own zone.
	if (defined $format && $format =~ /%/) {
		$epoch = _strptime_epoch('get_date', $epoch, $format, undef, !$opt->{'utc'} && $format !~ /%[zs]/);
	}
	elsif ($epoch !~ /^\s*-?[0-9]+\s*$/) { $epoch = _iso_epoch('get_date', $epoch, $opt->{'utc'}); }
	return undef unless defined $epoch;    # unparseable: error() has been called
	$epoch += 0;    # a number, without any spaces or line end around it
} else { $epoch = time; }

if (defined $form) { $form = lc $form; $form =~ s/^(as)?_?//; }
my $gmt = ((defined $form && ($form eq 'gmt' || $form eq 'cookie')) || $opt->{'gmt'});

# Calendar days and weeks, then hours and less, then calendar months and years
my $days   = int($opt->{'day'} || 0) + 7 * int($opt->{'week'} || 0);
my $months = int($opt->{'month'} || 0) + 12 * int($opt->{'year'} || 0);
$epoch = _move($epoch, $gmt, $days, 0) if ($days);
if (defined $epoch) {
	if (defined $opt->{'hour'})   { $epoch += (int $opt->{'hour'}   * 3600); }
	if (defined $opt->{'minute'}) { $epoch += (int $opt->{'minute'} * 60); }
	if (defined $opt->{'second'}) { $epoch += int $opt->{'second'}; }
	$epoch = _move($epoch, $gmt, 0, $months) if ($months);
}
unless (defined $epoch && _fields($epoch, $gmt)) { error 'get_date: the date is out of range'; return undef; }
my $t = $gmt ? Time::Piece->gmtime($epoch) : Time::Piece->localtime($epoch);

if (defined $form) {
	if ($form eq 'text') {
		my %tv;
		$tv{'sec'} = zeropad($t->sec); $tv{'min'} = zeropad($t->min); $tv{'hour'} = zeropad($t->hour);
		$tv{'D'} = $t->mday; $tv{'M'} = $t->mon; $tv{'Y'} = $t->year; $tv{'yr'} = $t->yy; $tv{'year'} = $tv{'Y'};
		$tv{'mday'} = &ordinal($tv{'D'}); $tv{'wday'} = $t->day; $tv{'Wday'} = $t->fullday;
		$tv{'month'} = $t->month; $tv{'Month'} = $t->fullmonth;
		# Built from the fields rather than strftime: %P is GNU-only, and %p/%r
		# follow the system locale
		my $h12 = zeropad($t->hour % 12 || 12);
		my $ampm = ($t->hour < 12) ? 'AM' : 'PM';
		$tv{'TIME'}   = "$h12:$tv{'min'} $ampm";
		$tv{'time'}   = "$h12:$tv{'min'} " . lc $ampm;
		$tv{'times'}  = "$h12:$tv{'min'}:$tv{'sec'} $ampm";
		$tv{'time24'} = "$tv{'hour'}:$tv{'min'}";
		my $now = (defined $tmpl) ? $tmpl : '%wday, %month %mday %Y %TIME';
		# Longest name first, so %time24 beats %time and %Y_%M needs no separator
		state $names = 'time24|Month|month|times|Wday|wday|mday|year|TIME|time|hour|sec|min|yr|D|M|Y';
		$now =~ s/%($names)/$tv{$1}/g; return $now;

	}
	elsif ($form eq 'stamp') { return join($tmpl,$t->year,zeropad($t->mon,2),zeropad($t->mday,2)); }
	elsif ($form eq 'gmt' || $form eq 'local') { return (defined $tmpl) ? _strftime($t, $tmpl) : $t; }
	# These three have English names, whatever the locale. Cookie is RFC 7231's
	# IMF-fixdate, with a two-digit day
	elsif ($form eq 'cookie') {
		return sprintf('%s, %02d %s %04d %02d:%02d:%02d GMT', $DAY[$t->_wday], $t->mday, $MONTH[$t->_mon], $t->year, $t->hour, $t->min, $t->sec);
	}
	elsif ($form eq 'syslog') { return sprintf('%s %2d %02d:%02d:%02d', $MONTH[$t->_mon], $t->mday, $t->hour, $t->min, $t->sec); }
	elsif ($form eq 'apache') {
		return sprintf('[%02d/%s/%04d:%02d:%02d:%02d %s]', $t->mday, $MONTH[$t->_mon], $t->year, $t->hour, $t->min, $t->sec, _offset($t));
	}

	elsif ($form =~ /^(?:iso[-_]?(?:8601)?|8601)$/i) { return _strftime($t, '%Y-%m-%dT%H:%M:%S%z'); }
	else {
		# Any other name is a Time::Piece method; refuse anything that is not one
		unless ($form =~ /^[a-z]\w*$/ && $t->can($form)) { croak "get_date: unknown form '$form'"; }
		return (defined $tmpl) ? $t->$form($tmpl) : $t->$form;
	}
} else { return $t; }
}

sub iso8601_to_epoch {
my ($date_str, $utc) = @_;
_not_ref('iso8601_to_epoch', $date_str);
return _iso_epoch('iso8601_to_epoch', $date_str, $utc);
}

=head2 get

  my $iso = Vertigan::Date->get('iso8601');

L</get_date> as a class method, with the same arguments and result. It isn't
exported.

=cut

sub get {
shift if (@_ && defined $_[0] && !ref $_[0] && $_[0] eq __PACKAGE__);
goto &get_date;
}

sub END {
}

# In the helpers below $who is the public function, for messages.

# A plain reference given as a date is a mistake in the calling code. Objects
# are let through, as they may stringify.
sub _not_ref {
my ($who, $date) = @_;
croak "$who: the date can't be a reference (" . ref($date) . ')' if (ref $date && !Scalar::Util::blessed($date));
}

# The epoch of an ISO 8601 date, or undef after reporting that it isn't one
sub _iso_epoch {
my ($who, $date_str, $utc) = @_;
# A date, optionally followed by a time (T or space separator; seconds and a
# fraction optional), then an optional Z or +hh[:mm] / -hh[:mm] offset. The
# spaces before the offset are inside its group, as two \s* in a row would make
# a long run of spaces slow to refuse.
my ($tz, @f);
if (defined $date_str && $date_str =~ m{^\s*([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})
	(?: [T\ ] ([0-9]{1,2}) : ([0-9]{1,2}) (?: : ([0-9]{1,2}) (?:[.,][0-9]+)? )? )?
	(?: \s* (Z | [+-][0-9]{2} (?: :?[0-9]{2} )? ) )? \s*$}xi) {
	($tz, @f) = ($7, $1, $2, $3, $4 || 0, $5 || 0, $6 || 0);
}
my ($sign, $h, $m) = (defined $tz) ? $tz =~ /^([+-])([0-9]{2}):?([0-9]{2})?$/ : ();
return _unparsed($who, $date_str) if (!@f || (defined $h && $h > 23) || (defined $m && $m > 59));
# With no Z or offset the time is local, unless $utc says to read it as UTC.
my $epoch = _strptime_epoch($who, sprintf('%04d-%02d-%02d %02d:%02d:%02d', @f), '%Y-%m-%d %H:%M:%S',
	$date_str, !defined $tz && !$utc);
return undef unless defined $epoch;
# An explicit offset: the fields are that zone's time, so convert to UTC.
$epoch -= ($h * 3600 + ($m || 0) * 60) * ($sign eq '+' ? 1 : -1) if (defined $sign);
return $epoch;
}

# strptime() that fails instead of guessing: Time::Piece croaks on some bad
# input but only warns (and returns a partial parse) on trailing garbage.
# $shown is the text to name in the error, when it differs from $str. With
# $local true the parsed fields are read as local time rather than UTC.
sub _strptime_epoch {
my ($who, $str, $fmt, $shown, $local) = @_;
local $@;    # the evals below must not clobber the caller's $@
$fmt =~ s/%([%F])/$1 eq 'F' ? '%Y-%m-%d' : '%%'/ge;    # Perl 5.16's has no %F
my ($t, $warned, $epoch);
{
	local ($SIG{__DIE__}, $SIG{__WARN__}) = (undef, sub { $warned = 1 });
	# Some versions read a 60th second and then die when asked for the epoch
	$t = eval { my $p = Time::Piece->strptime($str, $fmt); $epoch = $p->epoch; $p };
}
if (!defined $t || $warned || _date_rolled($t, $str, $fmt)) { $epoch = undef; }
elsif ($local) { $epoch = _to_epoch(0, $t->sec, $t->min, $t->hour, $t->mday, $t->_mon, $t->year); }
return defined $epoch ? $epoch : _unparsed($who, defined $shown ? $shown : $str);
}

# Reports a date that can't be read, and returns undef
sub _unparsed {
my ($who, $date) = @_;
error "$who: cannot parse date '" . safe('log', $date) . "'";
return undef;
}

# strptime() moves a date that does not exist (30 February) to the next month,
# and day 0 to the one before, instead of refusing it. This puts the parsed date
# back into the format's own terms, and says whether it differs from what was
# typed. Only formats made of the directives below can be checked; any other is
# let through unchecked.
sub _date_rolled {
my ($t, $str, $fmt) = @_;
return 0 if ($t->mday > 3 && $t->mday < 28);    # one moved lands on the 1st to 3rd, or a last day
return 0 if ($fmt =~ /%[^demBbhyYHMSTDR%]/);    # a directive not covered: unchecked
my %f = (
	d => sub { sprintf '%02d', $t->mday },  e => sub { $t->mday },  m => sub { sprintf '%02d', $t->mon },
	b => sub { $t->monname },  h => sub { $t->monname },  B => sub { $t->fullmonth },
	y => sub { sprintf '%02d', $t->year % 100 },  Y => sub { $t->year },
	H => sub { sprintf '%02d', $t->hour },  M => sub { sprintf '%02d', $t->min },  S => sub { sprintf '%02d', $t->sec },
	T => sub { sprintf '%02d:%02d:%02d', $t->hour, $t->min, $t->sec },
	R => sub { sprintf '%02d:%02d', $t->hour, $t->min },
	D => sub { sprintf '%02d/%02d/%02d', $t->mon, $t->mday, $t->year % 100 },
	'%' => sub { '%' },
);
(my $back = $fmt) =~ s/%(.)/exists $f{$1} ? $f{$1}->() : ''/ge;
# case, zero padding and spacing do not matter
my $norm = sub { my $x = lc shift; $x =~ s/(?<!\d)0+(?=\d)//g; $x =~ s/\s+//g; return $x; };
return $norm->($back) ne $norm->($str) ? 1 : 0;
}

# An epoch as Perl's gmtime or localtime list, or an empty list, without Perl's
# warning, for one too large to be a date
sub _fields {
my ($epoch, $gmt) = @_;
no warnings;
return $gmt ? CORE::gmtime($epoch) : CORE::localtime($epoch);
}

# Moves an epoch by calendar days and months, keeping the time of day; undef if
# that is out of range. A day the target month lacks becomes its last one, where
# Time::Piece's add_months goes on into the next month (Jan 31 + 1 = Mar 2).
sub _move {
my ($epoch, $gmt, $days, $months) = @_;
my @f = _fields($epoch, $gmt) or return undef;
my ($d, $m, $y) = ($f[3], $f[4], $f[5] + 1900);
if ($days) {
	my $noon = _to_epoch(1, 0, 0, 12, $d, $m, $y);
	my @g = defined $noon ? _fields($noon + 86400 * $days, 1) : ();
	return undef unless (@g);
	($d, $m, $y) = ($g[3], $g[4], $g[5] + 1900);
}
if ($months) {
	my $total = $m + $months;
	$m = $total % 12;                    # 0..11 even when $total < 0
	$y += ($total - $m) / 12;
	my $last = (31,28,31,30,31,30,31,31,30,31,30,31)[$m];
	$last++ if ($m == 1 && (($y % 4 == 0 && $y % 100 != 0) || $y % 400 == 0));
	$d = $last if ($d > $last);
}
return _to_epoch($gmt, @f[0 .. 2], $d, $m, $y);
}

# Time::Local for a full year, or undef if it is out of range. Time::Local takes
# a year below 1000 for a short one (68 is 2068), but not a negative one, which
# it counts from 1900.
sub _to_epoch {
my ($gmt, @f) = @_;
local ($@, $SIG{__DIE__});
$f[5] -= 1900 if ($f[5] < 1000);
return scalar eval { $gmt ? Time::Local::timegm(@f) : Time::Local::timelocal(@f) };
}

# The offset from UTC, as strftime's %z has it on Unix. Perl 5.16's %z is the
# local zone's even for a UTC time, and leaves out daylight saving.
sub _offset {
my ($t) = @_;
my $min = $t->tzoffset / 60;
return sprintf('%s%02d%02d', $min < 0 ? '-' : '+', abs($min) / 60, abs($min) % 60);
}

sub _strftime {
my ($t, $fmt) = @_;
$fmt =~ s/%([%z])/$1 eq 'z' ? _offset($t) : '%%'/ge;
return $t->strftime($fmt);
}

1;

__END__

=head2 iso8601_to_epoch

  my $epoch = iso8601_to_epoch('2026-02-26T09:00:00+08:00');
  my $epoch = iso8601_to_epoch('2026-02-26', 1);   # no offset: read as UTC

Takes an ISO 8601 date and an optional true value to read one without an offset
as UTC rather than local time; returns the epoch, or reports an error and
returns undef. A helper for L</get_date>, exported on request.

=head1 AUTHOR

Steven Vertigan. C<steve@vertigan.au>

=head1 ACKNOWLEDGEMENTS

=over 4

=item *

Although originally coded by hand most parts of this module have been reviewed
for security and improved by Claude Opus & Sonnet 4.8 to 5.6.

=back

=head1 LICENSE

This library is free software. You may distribute it under the same terms
as Perl itself.

=cut
