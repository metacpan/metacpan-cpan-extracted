package DBD::ClickHouse::Format;

# Wire formats for DBD::ClickHouse 0.11:
#   * TabSeparated text: escape and unescape, line splitting, and the fast
#     row builder used by clickhouse_insert.
#   * RowBinary: header parsing and a compiled per-statement decoder.
# Everything here is pure Perl and has no server dependency, so it is unit
# tested directly (t/04-tsv.t, t/05-rowbinary.t, t/09-insert-build.t).

use 5.016;
use strict;
use warnings;

use POSIX ();
use Time::Local ();
use DBD::ClickHouse::Types ();

# Platform capabilities (0.12; 0.13 checks the clock). Both are probed once at load time.
#   $HAS_QUAD  : pack/unpack template q/Q (64-bit integers). Missing on
#                32-bit perls built without 64-bit integers.
#   $HAS_TZSET : POSIX::tzset(). Not implemented on Windows.
our $HAS_QUAD  = do { my $ok = eval { my $a = pack(q{q<}, 0); my $b = unpack(q{Q<}, pack(q{Q<}, 0)); 1 }; $ok ? 1 : 0 };
our $HAS_TZSET = ($^O ne 'MSWin32') && eval { POSIX::tzset(); 1 } ? 1 : 0;

our $VERSION = '0.15';

# -------------------------------------------------------------------------
# TSV
# -------------------------------------------------------------------------

# ClickHouse escapes these in TabSeparated output. Any other "\x" decodes
# to "x", which is what the server's own TSV reader does.
our %UNESC = (
    'b' => "\b", 'f' => "\f", 'r' => "\r", 'n' => "\n", 't' => "\t",
    '0' => "\0", "'" => "'", '\\' => '\\', 'a' => "\a", 'v' => "\x0B",
    'e' => "\e",
);
our %ESC = (
    "\\" => "\\\\", "\t" => "\\t", "\n" => "\\n", "\r" => "\\r",
    "\0" => "\\0", "\b" => "\\b", "\f" => "\\f",
);

sub tsv_unescape {
    my ($v) = @_;
    return undef if !defined $v || $v eq '\\N';
    return $v if index($v, '\\') < 0;
    $v =~ s/\\(.)/exists $UNESC{$1} ? $UNESC{$1} : $1/ges;
    return $v;
}

sub tsv_escape {
    my ($v) = @_;
    return '\\N' if !defined $v;
    $v = "$v" if ref $v;
    $v =~ s/([\\\t\n\r\0\b\f])/$ESC{$1}/g;
    return $v;
}

# Split one TSV line into fields, unescaping only when needed and decoding
# UTF-8 only when the line has high bytes. Returns an array reference.
sub tsv_split {
    my ($line) = @_;
    my @f = split /\t/, $line, -1;
    @f = ('') unless @f;
    if (index($line, '\\') >= 0) {
        for (@f) {
            next if index($_, '\\') < 0;
            if ($_ eq '\\N') { $_ = undef; next; }
            s/\\(.)/exists $UNESC{$1} ? $UNESC{$1} : $1/ges;
        }
    }
    if ($line =~ tr/\x80-\xff//) {
        for (@f) { utf8::decode($_) if defined $_; }
    }
    return \@f;
}

# Decode many complete lines at once. Same rules as tsv_split, but one call
# per batch: a Perl sub call per row costs more than the split itself.
sub tsv_split_lines {
    my ($lines) = @_;
    my @rows;
    $#rows = $#$lines;
    my $i = 0;
    for my $line (@$lines) {
        my @f = split /\t/, $line, -1;
        @f = ('') unless @f;
        if (index($line, '\\') >= 0) {
            for (@f) {
                next if index($_, '\\') < 0;
                if ($_ eq '\\N') { $_ = undef; next; }
                s/\\(.)/exists $UNESC{$1} ? $UNESC{$1} : $1/ges;
            }
        }
        if ($line =~ tr/\x80-\xff//) {
            for (@f) { utf8::decode($_) if defined $_; }
        }
        $rows[$i++] = \@f;
    }
    return \@rows;
}

# Compiled TSV line decoder: split, lazy unescape, UTF-8, and in-place
# numify of numeric columns in one pass. Returns undef (and caches 0 on
# $infos->[0]{_tsvcode}) when a column cannot use the straight-line kinds;
# the caller then uses tsv_split_lines plus Types::coerce_rows.

# Unescape TSV fields in place. Kept out of the generated decoder so the
# replacement regex is a real Perl statement, not a string-eval puzzle.
sub _tsv_unescape_fields {
    for (@_) {
        next if !defined $_ || index($_, "\\") < 0;
        if ($_ eq "\\N") { $_ = undef; next; }
        s/\\(.)/exists $UNESC{$1} ? $UNESC{$1} : $1/ges;
    }
    return;
}

sub tsv_decoder {
    my ($infos, $opt) = @_;
    $opt ||= {};
    return undef if ref($infos) ne 'ARRAY' || !@$infos;
    return undef if ($opt->{nested} || 'perl') ne 'perl';
    return undef if $opt->{chop_blanks};
    return undef if ref($infos->[0]) ne 'HASH';
    my $cached = $infos->[0]{_tsvcode};
    return $cached if ref $cached;
    return undef if defined $cached;

    my $ncol = @$infos;
    my @kinds;
    my @nulls;
    for my $info (@$infos) {
        if (ref($info) ne 'HASH') {
            return $infos->[0]{_tsvcode} = 0;
        }
        my $k = $info->{fast};
        $k = $info->{fast} = DBD::ClickHouse::Types::_fast_kind($info->{base}) if !defined $k;
        if ($k ne 'str' && $k ne 'date' && $k ne 'i32' && $k ne 'f32'
            && $k ne 'f64' && $k ne 'int' && $k ne 'bool') {
            return $infos->[0]{_tsvcode} = 0;
        }
        push @kinds, $k;
        push @nulls, $info->{nullable} ? 1 : 0;
    }

    require Config;
    my $FAST = (($Config::Config{ivsize} || 4) >= 8) ? 18 : 9;
    my $last = $ncol - 1;

    my @src = (
        'sub {',
        'my ($lines, $max) = @_;',
        'my @rows;',
        '$#rows = $#$lines;',
        'my $i = 0;',
        'for my $line (@$lines) {',
        'my @f = split /\t/, $line, -1;',
        "\$#f = $last if \@f < $ncol;",
        'if (index($line, chr(92)) >= 0) {',
        'DBD::ClickHouse::Format::_tsv_unescape_fields(@f);',
        '}',
        'if ($line =~ tr/\x80-\xff//) {',
        'for (@f) { utf8::decode($_) if defined $_; }',
        '}',
    );

    for my $i (0 .. $last) {
        my $k = $kinds[$i];
        my $null = $nulls[$i];
        next if $k eq 'str' || $k eq 'date';
        if ($k eq 'i32') {
            if ($null) {
                push @src, "\$f[$i] = defined \$f[$i] ? 0 + \$f[$i] : undef;";
            }
            else {
                push @src, "\$f[$i] = 0 + \$f[$i];";
            }
        }
        elsif ($k eq 'int') {
            push @src, "if (defined \$f[$i]) { my \$a = \$f[$i]; \$f[$i] = (!ref(\$a) && length(\$a) <= $FAST) ? 0 + \$a : DBD::ClickHouse::Types::_fast_wide_int(\$a); }";
        }
        elsif ($k eq 'f32') {
            if ($null) {
                push @src, "\$f[$i] = defined \$f[$i] ? unpack('f', pack('f', 0 + \$f[$i])) : undef;";
            }
            else {
                push @src, "\$f[$i] = unpack('f', pack('f', 0 + \$f[$i]));";
            }
        }
        elsif ($k eq 'f64') {
            if ($null) {
                push @src, "\$f[$i] = defined \$f[$i] ? 0 + \$f[$i] : undef;";
            }
            else {
                push @src, "\$f[$i] = 0 + \$f[$i];";
            }
        }
        elsif ($k eq 'bool') {
            push @src, "\$f[$i] = defined \$f[$i] ? DBD::ClickHouse::Types::_fast_bool(\$f[$i]) : undef;";
        }
    }

    my @len_i = grep { $kinds[$_] eq 'str' || $kinds[$_] eq 'date' } 0 .. $last;
    if (@len_i) {
        push @src, 'if ($max) {';
        for my $i (@len_i) {
            if ($nulls[$i]) {
                push @src, "if (defined \$f[$i] && !ref \$f[$i]) { my \$n = length \$f[$i]; \$max->[$i] = \$n if \$n > \$max->[$i] }";
            }
            else {
                push @src, "{ my \$n = length \$f[$i]; \$max->[$i] = \$n if \$n > \$max->[$i]; }";
            }
        }
        push @src, '}';
    }
    push @src, '$rows[$i++] = \@f;', '}', 'return \@rows;', '}';

    my $code = join "\n", @src;
    my $sub = eval $code;
    if (!$sub) {
        warn "DBD::ClickHouse: TSV decoder failed to compile: $@";
        return $infos->[0]{_tsvcode} = 0;
    }
    return $infos->[0]{_tsvcode} = $sub;
}


# ClickHouse "quoted" text for Array/Map/Tuple values inside TSV input.
sub _quoted {
    my ($v, $info) = @_;
    return 'NULL' if !defined $v;
    if (DBD::ClickHouse::Types::is_boolean_ref($v)) {
        return $$v ? 'true' : 'false';
    }
    my $base = $info ? $info->{base} : '';
    if (ref $v eq 'ARRAY') {
        if ($base eq 'Tuple') {
            my $tt = $info->{tuple_types} || [];
            return '(' . join(',', map { _quoted($v->[$_], $tt->[$_]) } 0 .. $#$v) . ')';
        }
        my $el = $base eq 'Array' ? $info->{element} : undef;
        return '[' . join(',', map { _quoted($_, $el) } @$v) . ']';
    }
    if (ref $v eq 'HASH') {
        my ($kt, $vt) = $base eq 'Map' ? ($info->{key_type}, $info->{value_type}) : ();
        return '{' . join(',', map { _quoted("$_", $kt) . ':' . _quoted($v->{$_}, $vt) } sort keys %$v) . '}';
    }
    $v = "$v" if ref $v;
    if ($info && (DBD::ClickHouse::Types::is_numeric_base($base) || $base eq 'Bool')
        && $v =~ /\A[+\-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+\-]?\d+)?\z/) {
        return $v;
    }
    if (!$info && DBD::ClickHouse::Types::is_perl_number($v)) {
        return "$v";
    }
    (my $s = $v) =~ s/([\\'])/\\$1/g;
    $s =~ s/\n/\\n/g; $s =~ s/\t/\\t/g; $s =~ s/\r/\\r/g; $s =~ s/\0/\\0/g;
    return "'$s'";
}

# Text for one TSV insert cell. Refs become ClickHouse quoted literals;
# booleans become true/false; undef becomes \N.
sub tsv_cell {
    my ($v, $info) = @_;
    return '\\N' if !defined $v;
    if (ref $v) {
        return $$v ? 'true' : 'false' if DBD::ClickHouse::Types::is_boolean_ref($v);
        # Composite values use ClickHouse's quoted-literal syntax inside TSV
        # (no second TSV escaping layer); _quoted escapes \t \n \r \0.
        return _quoted($v, $info) if ref $v eq 'ARRAY' || ref $v eq 'HASH';
        $v = "$v";
    }
    if ($info && $info->{base} eq 'Bool' && $v !~ /\A(?:true|false)\z/) {
        return $v ? 'true' : 'false';
    }
    return tsv_escape($v);
}

# Build the TSV body for rows [$from .. $to] of $rows. $ncol is the column
# count; $infos (optional) are parsed types. The fast path joins the row and
# proves with tr/// that no cell needed escaping and none was undef or a
# ref; only rows that fail take the per-cell path.
sub tsv_build {
    my ($rows, $from, $to, $ncol, $infos) = @_;
    my $want = $ncol - 1;
    my $body = '';
    my $typed = ($infos && grep { $_ && ($_->{base} eq 'Bool' || DBD::ClickHouse::Types::is_complex_base($_->{base})) } @$infos) ? 1 : 0;
    no warnings 'uninitialized';
    for my $r (@$rows[$from .. $to]) {
        if (!$typed) {
            my $line = join "\t", @$r;
            if (($line =~ tr/\t//) == $want && $line !~ tr/\\\n\r\0\b\f//) {
                my $ok = 1;
                for (@$r) { if (!defined $_ || ref $_) { $ok = 0; last } }
                if ($ok) { $body .= $line . "\n"; next; }
            }
        }
        $body .= join("\t", map { tsv_cell($r->[$_], $infos ? $infos->[$_] : undef) } 0 .. $#$r) . "\n";
    }
    return $body;
}

# -------------------------------------------------------------------------
# RowBinary
# -------------------------------------------------------------------------

# LEB128 varint at $pos. Returns (value, newpos) or () when the buffer ends.
sub read_varint {
    my ($bufref, $pos, $end) = @_;
    my ($v, $shift) = (0, 0);
    while (1) {
        return () if $pos >= $end;
        my $b = ord substr($$bufref, $pos++, 1);
        $v |= ($b & 0x7f) << $shift;
        return ($v, $pos) if $b < 0x80;
        $shift += 7;
        die "RowBinary varint is too long\n" if $shift > 63;
    }
}

sub write_varint {
    my ($n) = @_;
    my $out = '';
    while ($n >= 0x80) { $out .= chr(($n & 0x7f) | 0x80); $n >>= 7; }
    return $out . chr($n);
}

# Parse the RowBinaryWithNamesAndTypes header. Returns
# ({ names => [...], types => [...] }, newpos) or () when more bytes are needed.
sub rowbinary_header {
    my ($bufref, $pos, $end) = @_;
    my ($n, $p) = read_varint($bufref, $pos, $end) or return ();
    die "RowBinary header has $n columns\n" if $n > 100_000;
    my @strs;
    for (1 .. 2 * $n) {
        my ($l, $q) = read_varint($bufref, $p, $end) or return ();
        return () if $q + $l > $end;
        push @strs, substr($$bufref, $q, $l);
        $p = $q + $l;
    }
    my @names = @strs[0 .. $n - 1];
    my @types = @strs[$n .. 2 * $n - 1];
    utf8::decode($_) for @names;
    return ({ names => \@names, types => \@types }, $p);
}

# Per-type wire layout. 'tmpl' is the unpack code; 'post' is Perl that
# turns $x (the unpacked value) into what 0.02 returned for this type.
my %FIXED = (
    Int8 => ['c', 1], UInt8 => ['C', 1], Int16 => ['s<', 2], UInt16 => ['S<', 2],
    Int32 => ['l<', 4], UInt32 => ['L<', 4], Int64 => ['q<', 8], UInt64 => ['Q<', 8],
    Float32 => ['f<', 4], Float64 => ['d<', 8], Bool => ['C', 1],
    Date => ['S<', 2], Date32 => ['l<', 4], DateTime => ['L<', 4], DateTime64 => ['q<', 8],
    UUID => ['a16', 16], IPv4 => ['L<', 4], Enum8 => ['c', 1], Enum16 => ['s<', 2],
    Decimal32 => ['l<', 4], Decimal64 => ['q<', 8],
);

# Returns a column plan or undef when RowBinary cannot decode this type
# (the caller then falls back to TSV/JSON for the statement).
sub rowbinary_column {
    my ($type, $opt) = @_;
    my $info = DBD::ClickHouse::Types::parse_type($type);
    my $base = $info->{base};
    my $args = $info->{args} || [];
    my %c = (info => $info, nullable => $info->{nullable}, base => $base);
    if ($base eq 'String') {
        $c{kind} = 'str';
        return \%c;
    }
    if ($base eq 'FixedString') {
        return undef unless @$args && $args->[0] =~ /\A\d+\z/;
        @c{qw(kind tmpl width)} = ('fixed', 'a' . $args->[0], $args->[0] + 0);
        return \%c;
    }
    if ($base eq 'Decimal') {
        return undef unless @$args == 2;
        my ($p, $s) = map { $_ + 0 } @$args;
        $base = $p <= 9 ? 'Decimal32' : $p <= 18 ? 'Decimal64' : return undef;
        $c{scale} = $s;
    }
    elsif ($base =~ /\ADecimal(32|64)\z/) {
        return undef unless @$args == 1;
        $c{scale} = $args->[0] + 0;
    }
    my $f = $FIXED{$base} or return undef;
    # 64-bit wire types need the q/Q unpack templates.
    return undef if !$HAS_QUAD && $f->[0] =~ /\A[qQ]</;
    @c{qw(kind tmpl width)} = ('fixed', @$f);
    $c{wire} = $base;
    if ($base =~ /\AEnum/) {
        my %map;
        for my $a (@$args) {
            return undef unless $a =~ /\A'((?:[^'\\]|\\.)*)'\s*=\s*(-?\d+)\z/s;
            my ($label, $num) = ($1, $2);
            $label =~ s/\\(.)/$1/gs;
            utf8::decode($label);
            $map{$num} = $label;
        }
        $c{enum} = \%map;
    }
    if ($base eq 'DateTime') {
        $c{tz} = (@$args && $args->[0] =~ /\A'(.*)'\z/) ? $1 : undef;
    }
    if ($base eq 'DateTime64') {
        $c{scale} = (@$args && $args->[0] =~ /\A\d+\z/) ? $args->[0] + 0 : 3;
        $c{tz} = (@$args > 1 && $args->[1] =~ /\A'(.*)'\z/) ? $1 : undef;
    }
    return \%c;
}

# --- date and time formatting (same strings as ClickHouse text output) ---

our %OFFSET;          # "$tz\0$bucket" => seconds east of UTC
our %TZ_OK;           # zone name => 1 usable / 0 not usable on this host
our $IGNORE_ZONES = 0;        # test hook: pretend libc ignores TZ (every zone acts as UTC)
our $TZ_FALLBACK;             # cached [winter, summer] offsets for sentinel zone No/Such_Zone
our $TZ_FALLBACK_KEY;         # hook state under which $TZ_FALLBACK was computed
our $TZ_TEST_FALLBACK;        # test hook: { fallback => [w, s], zones => { name => [w, s] } }

# Zone names that mean UTC and need no zone data.
sub _tz_is_utc {
    my ($tz) = @_;
    return 1 if !defined $tz || $tz eq '';
    return $tz =~ /\A(?:UTC|Etc\/UTC|GMT|Etc\/GMT|UTC0|GMT0)\z/ ? 1 : 0;
}

# POSIX TZ rule strings (for example "CST6CDT,M3.2.0,M11.1.0") carry their
# own rules and need no zoneinfo file, but not every C library honours them
# (Windows, Haiku, and Android Bionic do not), so tz_usable() checks the
# clock for every zone.

# 1 when this host can turn $tz into the right UTC offset, 0 when it cannot.
# A zone is usable only when the clock really moves to offsets that differ
# from both UTC (0, 0) and the host's fallback pair for an unrecognized zone
# (probed once via No/Such_Zone). On UTC-fallback libcs (Linux/glibc, musl,
# macOS, BSD, Windows, Haiku) the fallback pair is (0, 0). On Android Bionic,
# unrecognized TZ values fall back to the device's system timezone instead
# of UTC; comparing against the sentinel fallback pair detects those too so
# RowBinary declines and falls back to TSV. A valid zone whose winter and
# summer offsets match either (0, 0) (for example Africa/Abidjan) or a
# non-UTC host fallback pair also declines to TSV, which is still correct.
# Tests that change $IGNORE_ZONES or $TZ_TEST_FALLBACK should localize
# %TZ_OK and %OFFSET.
sub tz_usable {
    my ($tz) = @_;
    if (_tz_is_utc($tz)) {
        return 1;
    }
    if (!$HAS_TZSET) {
        return 0;
    }
    my $c = $TZ_OK{$tz};
    if (defined $c) {
        return $c;
    }

    my $hook_key = join("\0",
        ($IGNORE_ZONES ? 1 : 0),
        (ref($TZ_TEST_FALLBACK) ? "$TZ_TEST_FALLBACK" : ''),
    );
    if (!keys(%TZ_OK) || !defined $TZ_FALLBACK || !defined $TZ_FALLBACK_KEY || $TZ_FALLBACK_KEY ne $hook_key) {
        $TZ_FALLBACK = [
            _tz_offset('No/Such_Zone', 1768478400),
            _tz_offset('No/Such_Zone', 1782885600),
        ];
        $TZ_FALLBACK_KEY = $hook_key;
    }

    my $w = _tz_offset($tz, 1768478400);    # 2026-01-15
    my $s = _tz_offset($tz, 1782885600);    # 2026-07-01
    my $usable;
    if ($w == 0 && $s == 0) {
        $usable = 0;
    }
    elsif ($w == $TZ_FALLBACK->[0] && $s == $TZ_FALLBACK->[1]) {
        $usable = 0;
    }
    else {
        $usable = 1;
    }
    return $TZ_OK{$tz} = $usable;
}

sub _tz_offset {
    my ($tz, $epoch) = @_;
    return 0 if _tz_is_utc($tz);
    return 0 if !$HAS_TZSET;
    # Zones change offset on quarter-hour boundaries, so one lookup per
    # 15-minute bucket is exact and keeps tzset() off the per-row path.
    my $key = $tz . "\0" . int($epoch / 900);
    my $off = $OFFSET{$key};
    return $off if defined $off;
    %OFFSET = () if keys(%OFFSET) > 200_000;
    if (ref($TZ_TEST_FALLBACK) eq 'HASH') {
        my $zones = $TZ_TEST_FALLBACK->{zones} || {};
        my $pair  = exists $zones->{$tz} ? $zones->{$tz} : $TZ_TEST_FALLBACK->{fallback};
        my $month = (gmtime($epoch))[4];
        my $idx   = ($month >= 3 && $month <= 9) ? 1 : 0;
        $off = $pair->[$idx] || 0;
        return $OFFSET{$key} = $off;
    }
    my $had = exists $ENV{TZ};
    my $saved = $ENV{TZ};
    $ENV{TZ} = $tz;
    POSIX::tzset();
    my @l = $IGNORE_ZONES ? gmtime($epoch) : localtime($epoch);
    if ($had) {
        $ENV{TZ} = $saved;
    }
    else {
        delete $ENV{TZ};
    }
    POSIX::tzset();
    $off = Time::Local::timegm($l[0], $l[1], $l[2], $l[3], $l[4], $l[5] + 1900) - $epoch;
    return $OFFSET{$key} = $off;
}


# Civil date from a Unix epoch (UTC). Avoids gmtime() on the per-row path.
sub _civil_ymd_hms {
    my ($epoch) = @_;
    my $days = POSIX::floor($epoch / 86400);
    my $rem  = $epoch - $days * 86400;
    my $z = $days + 719468;
    my $era = int(($z >= 0 ? $z : $z - 146096) / 146097);
    my $doe = $z - $era * 146097;
    my $yoe = int(($doe - int($doe / 1460) + int($doe / 36524) - int($doe / 146096)) / 365);
    my $y = $yoe + $era * 400;
    my $doy = $doe - (365 * $yoe + int($yoe / 4) - int($yoe / 100));
    my $mp = int((5 * $doy + 2) / 153);
    my $d = $doy - int((153 * $mp + 2) / 5) + 1;
    my $m = $mp + ($mp < 10 ? 3 : -9);
    $y++ if $m <= 2;
    my $hh = int($rem / 3600);
    my $mm = int(($rem % 3600) / 60);
    my $ss = $rem % 60;
    return ($y, $m, $d, $hh, $mm, $ss);
}

sub format_datetime {
    my ($epoch, $tz) = @_;
    my ($y, $m, $d, $hh, $mm, $ss) = _civil_ymd_hms($epoch + _tz_offset($tz, $epoch));
    return sprintf('%04d-%02d-%02d %02d:%02d:%02d', $y, $m, $d, $hh, $mm, $ss);
}

sub format_date {
    my ($days) = @_;
    my ($y, $m, $d) = _civil_ymd_hms($days * 86400);
    return sprintf('%04d-%02d-%02d', $y, $m, $d);
}

sub format_datetime64 {
    my ($ticks, $scale, $tz, $epoch_mode) = @_;
    my $div = 10 ** $scale;
    my $sec = POSIX::floor($ticks / $div);
    my $frac = $ticks - $sec * $div;
    if ($epoch_mode) {
        return $scale ? sprintf('%d.%0*d', $sec, $scale, $frac) : $sec;
    }
    my $s = format_datetime($sec, $tz);
    return $scale ? sprintf('%s.%0*d', $s, $scale, $frac) : $s;
}

sub format_decimal_int {
    my ($n, $scale) = @_;
    return "$n" if !$scale;
    my $neg = $n < 0 ? '-' : '';
    my $d = $neg ? substr("$n", 1) : "$n";
    $d = ('0' x ($scale + 1 - length $d)) . $d if length($d) <= $scale;
    return $neg . substr($d, 0, length($d) - $scale) . '.' . substr($d, -$scale);
}

sub format_uuid {
    my ($b) = @_;
    my $h = unpack('H*', reverse(substr($b, 0, 8)) . reverse(substr($b, 8, 8)));
    return join '-', substr($h, 0, 8), substr($h, 8, 4), substr($h, 12, 4), substr($h, 16, 4), substr($h, 20);
}

sub format_ipv4 { my ($n) = @_; return join '.', unpack('C4', pack('N', $n)); }

# Build the decoder for a result. Returns a code ref:
#   $decode->(\$buf, $pos, $end, $max_rows, $at_eof) -> (\@rows, $newpos)
# It stops before a row that is not fully in the buffer. $opt:
#   server_tz         zone for DateTime columns without their own zone
#   epoch_dates       DateTime/DateTime64 come back as epoch seconds
#   keep_fixed_padding  keep trailing NULs on FixedString
#   max_length        array ref updated with string widths (like 0.02)
sub rowbinary_decoder {
    my ($types, $opt) = @_;
    $opt ||= {};
    my @cols;
    for my $t (@$types) {
        my $c = rowbinary_column($t, $opt) or return undef;
        push @cols, $c;
    }
    my $server_tz = $opt->{server_tz};
    my $epoch = $opt->{epoch_dates} ? 1 : 0;
    # DateTime values are stored as UTC seconds; turning them into the
    # wall-clock string of a zone needs tzset and zone data. When this host
    # cannot do that, decline RowBinary so the statement is re-run as TSV,
    # where the server formats the time. Epoch mode needs no zone.
    if (!$epoch) {
        for my $c (@cols) {
            next unless ($c->{wire} // '') =~ /\ADateTime(?:64)?\z/;
            my $tz = defined $c->{tz} ? $c->{tz} : $server_tz;
            return undef if !tz_usable($tz);
        }
    }
    my $keep = $opt->{keep_fixed_padding} ? 1 : 0;
    my $any_null = grep { $_->{nullable} } @cols;

    # Post-processing for column $i holding $x; returns Perl source or ''.
    my (%env, $envn);
    my $post = sub {
        my ($c, $var) = @_;
        my $w = $c->{wire} // '';
        if ($c->{kind} eq 'str') {
            return "utf8::decode($var) if $var =~ tr/\\x80-\\xff//;";
        }
        if ($w eq 'Bool') { return ''; }
        if ($w eq 'Date' || $w eq 'Date32') {
            my $h = '$dc' . (++$envn);
            $env{$h} = {};
            return "$var = (${h}->{$var} //= DBD::ClickHouse::Format::format_date($var));";
        }
        if ($w eq 'DateTime') {
            return '' if $epoch;
            my $h = '$tc' . (++$envn);
            $env{$h} = {};
            my $tz = defined $c->{tz} ? $c->{tz} : $server_tz;
            my $tzs = defined $tz ? "'" . _q($tz) . "'" : 'undef';
            return "$var = (${h}->{$var} //= do { %$h = () if keys(%$h) > 100000; DBD::ClickHouse::Format::format_datetime($var, $tzs) });";
        }
        if ($w eq 'DateTime64') {
            my $tz = defined $c->{tz} ? $c->{tz} : $server_tz;
            my $tzs = defined $tz ? "'" . _q($tz) . "'" : 'undef';
            return "$var = DBD::ClickHouse::Format::format_datetime64($var, $c->{scale}, $tzs, $epoch);";
        }
        if ($w eq 'UUID') { return "$var = DBD::ClickHouse::Format::format_uuid($var);"; }
        if ($w eq 'IPv4') { return "$var = DBD::ClickHouse::Format::format_ipv4($var);"; }
        if ($w =~ /\AEnum/) {
            my $h = '$em' . (++$envn);
            $env{$h} = $c->{enum};
            return "$var = exists ${h}->{$var} ? ${h}->{$var} : $var;";
        }
        if ($w =~ /\ADecimal/) {
            return "$var = DBD::ClickHouse::Format::format_decimal_int($var, $c->{scale});";
        }
        if ($c->{base} eq 'FixedString') {
            my $s = $keep ? '' : "$var =~ s/\\x00+\\z//;";
            return $s . " utf8::decode($var) if $var =~ tr/\\x80-\\xff//;";
        }
        return '';
    };

    my @len_i = grep { $cols[$_]{kind} eq 'str' || $cols[$_]{base} eq 'FixedString'
        || ($cols[$_]{wire} // '') =~ /\A(?:Date|Date32|DateTime|DateTime64|UUID|IPv4|Enum8|Enum16)\z/ } 0 .. $#cols;
    my $len_src = join "\n", map {
        "if (defined \$o[$_]) { my \$n = length \$o[$_]; \$max->[$_] = \$n if \$n > (\$max->[$_] || 0) }"
    } @len_i;

    my @src = ('sub {', 'my ($bufref, $pos, $end, $limit, $eof, $max) = @_;',
        'my @rows; my $nrows = 0;');
    # Fast path: no Nullable columns. One unpack per row with a literal
    # template (C/a strings), valid while every string is shorter than
    # 128 bytes (single-byte varint) and the row lies well inside the buffer.
    if (!$any_null) {
        my $tmpl = join ' ', map { $_->{kind} eq 'str' ? 'C/a' : $_->{tmpl} } @cols;
        # 256 bytes per string: C/a can consume 1+255, and we need that
        # many bytes in the substr so a length byte of 128-255 finishes
        # and trips the >= 128 fallback. 128 would truncate the peek and
        # accept a corrupted short field.
        my $maxfixed = 0;
        $maxfixed += ($_->{kind} eq 'str' ? 256 : $_->{width}) for @cols;
        my @str_i = grep { $cols[$_]{kind} eq 'str' } 0 .. $#cols;
        my $check = @str_i ? join(' || ', map { "length(\$o[$_]) >= 128" } @str_i) : '0';
        # Consumed width of a fast-path row (single-byte string varints).
        my $consumed = join ' + ', map {
            $cols[$_]{kind} eq 'str' ? "(1 + length \$o[$_])" : $cols[$_]{width}
        } 0 .. $#cols;
        $consumed = '0' if $consumed eq '';
        # Literal unpack TEMPLATE so perl compiles it once, not once per row.
        # substr is capped at the worst-case fast-path row so we do not copy
        # the rest of the buffer. '.' is avoided; it was an extra SV per row.
        push @src,
            "my \$margin = $maxfixed;",
            'while ($nrows < $limit && $end - $pos > $margin) {',
            "  my \@o = unpack('$tmpl', substr(\$\$bufref, \$pos, $maxfixed));",
            "  last if $check;",
            "  \$pos += $consumed;",
            (map { my $p = $post->($cols[$_], "\$o[$_]"); $p ? "  $p" : () } 0 .. $#cols),
            ($len_src ne '' ? "  if (\$max) { $len_src }" : ()),
            '  $rows[$nrows++] = \@o;',
            '}';
    }
    # General path: column by column with bounds checks. Handles Nullable,
    # long strings, and the last rows of the body.
    push @src, 'while ($nrows < $limit) {', '  my $p = $pos; my @o;';
    for my $i (0 .. $#cols) {
        my $c = $cols[$i];
        my @col;
        if ($c->{kind} eq 'str') {
            push @col,
                'my ($l, $q) = DBD::ClickHouse::Format::read_varint($bufref, $p, $end); last ROW if !defined $q;',
                'last ROW if $q + $l > $end;',
                "\$o[$i] = substr(\$\$bufref, \$q, \$l); \$p = \$q + \$l;";
        }
        else {
            push @col,
                "last ROW if \$p + $c->{width} > \$end;",
                "\$o[$i] = unpack('$c->{tmpl}', substr(\$\$bufref, \$p, $c->{width})); \$p += $c->{width};";
        }
        my $pp = $post->($c, "\$o[$i]");
        push @col, $pp if $pp;
        if ($c->{nullable}) {
            push @src, '  last ROW if $p >= $end;',
                "  if (ord substr(\$\$bufref, \$p++, 1)) { \$o[$i] = undef } else {", (map { "    $_" } @col), '  }';
        }
        else {
            push @src, '  {', (map { "    $_" } @col), '  }';
        }
    }
    push @src, '  $pos = $p;',
        ($len_src ne '' ? "  if (\$max) { $len_src }" : ()),
        '  $rows[$nrows++] = \@o;', '}';
    # "last ROW" leaves the general loop with the partial row discarded.
    my $code = join "\n", @src;
    $code =~ s/while \(\$nrows < \$limit\) \{\n  my \$p = \$pos; my \@o;/ROW: while (\$nrows < \$limit) {\n  my \$p = \$pos; my \@o;/;
    $code .= "\nreturn (\\\@rows, \$pos);\n}";
    my $prelude = join '', map { "my $_ = \$env{'$_'};\n" } sort keys %env;
    my $sub = eval "no warnings; $prelude $code";
    die "RowBinary decoder failed to compile: $@" if !$sub;
    return $sub;
}

sub _q { my ($s) = @_; $s =~ s/([\\'])/\\$1/g; return $s; }

1;

__END__

=head1 NAME

DBD::ClickHouse::Format - TabSeparated and RowBinary codecs for DBD::ClickHouse

=head1 DESCRIPTION

Internal helpers for L<DBD::ClickHouse>.

=over 4

=item tsv_unescape, tsv_escape, tsv_split, tsv_split_lines

ClickHouse TabSeparated escaping. C<\N> is NULL. Fields are UTF-8 decoded
when they contain high bytes; bytes that are not valid UTF-8 are kept as
bytes (JSON output would have replaced them).

=item tsv_cell, tsv_build

Insert body construction. Plain rows are joined with tabs and checked with
one C<tr///>; rows with NULLs, references, or characters that need escaping
take the per-cell path. Array and hash references are written as ClickHouse
quoted literals (C<[1,'a']>, C<{'k':1}>, tuples as C<(1,'a')> when typed).

=item rowbinary_header, rowbinary_decoder

C<RowBinaryWithNamesAndTypes> results. Supported column types: (U)Int8-64,
Float32/64, Bool, String, FixedString, Date, Date32, DateTime, DateTime64,
UUID, IPv4, Enum8/16, Decimal32/64 (and Decimal(P,S) with P <= 18), with
Nullable and LowCardinality wrappers. Anything else returns undef so the
driver falls back to TabSeparated or JSON.

DateTime values are formatted in the column's zone, or the server zone, to
the same C<YYYY-MM-DD hh:mm:ss> strings the text formats return, unless
C<epoch_dates> is set.

=item tz_usable

Probes whether the host C library can convert timestamps in a given time
zone by comparing winter and summer offsets against both UTC C<(0, 0)> and
the host's fallback offsets for an unrecognized zone (C<No/Such_Zone>).
Handles both UTC-fallback libcs and non-UTC fallback libcs such as Android
Bionic.

=back

=cut
